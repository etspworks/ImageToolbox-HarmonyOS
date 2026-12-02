// Pixel kernels for the filters in FilterSpecs (pure functions, run in a TaskPool worker by FilterTask).
// The source's implementations (GPUImage shaders, Aire, JH Labs, Dithering library) are not in ./source; these
// follow the published algorithms of those libraries. Images are straight RGBA floats 0..1. `scale` = this image's
// width / the original width, so pixel-sized parameters look the same on the preview and the saved image.

import { jhNoise1 } from '../texture/TextureNoise';
import { seamCarve, SeamImage } from './SeamCarver';
import native from 'libitbnative.so';

export class Img {
  w: number;
  h: number;
  d: Float32Array;

  constructor(w: number, h: number, d?: Float32Array) {
    this.w = w;
    this.h = h;
    this.d = d ?? new Float32Array(w * h * 4);
  }
}

const clamp01 = (v: number): number => v < 0 ? 0 : (v > 1 ? 1 : v);
const lumW = (r: number, g: number, b: number): number => r * 0.2125 + g * 0.7154 + b * 0.0721;

function argbR(c: number): number {
  return ((c >>> 16) & 0xff) / 255;
}

function argbG(c: number): number {
  return ((c >>> 8) & 0xff) / 255;
}

function argbB(c: number): number {
  return (c & 0xff) / 255;
}

function argbA(c: number): number {
  return ((c >>> 24) & 0xff) / 255;
}

// 4x5 colour matrix (row major, offsets in 0..1)
function colorMatrix(img: Img, m: number[]): Img {
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const r = d[i];
    const g = d[i + 1];
    const b = d[i + 2];
    const a = d[i + 3];
    d[i] = clamp01(m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4]);
    d[i + 1] = clamp01(m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9]);
    d[i + 2] = clamp01(m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14]);
    if (m.length >= 20) {
      d[i + 3] = clamp01(m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19]);
    }
  }
  return img;
}

function m3(r0: number, r1: number, r2: number, g0: number, g1: number, g2: number, b0: number, b1: number,
  b2: number): number[] {
  return [r0, r1, r2, 0, 0, g0, g1, g2, 0, 0, b0, b1, b2, 0, 0];
}

function perPixel(img: Img, fn: (px: number[]) => void): Img {
  const d = img.d;
  const px: number[] = [0, 0, 0, 0];
  for (let i = 0; i < d.length; i += 4) {
    px[0] = d[i];
    px[1] = d[i + 1];
    px[2] = d[i + 2];
    px[3] = d[i + 3];
    fn(px);
    d[i] = clamp01(px[0]);
    d[i + 1] = clamp01(px[1]);
    d[i + 2] = clamp01(px[2]);
    d[i + 3] = clamp01(px[3]);
  }
  return img;
}

// ---- sampling helpers
function sample(img: Img, x: number, y: number, out: number[]): void {
  // bilinear, clamped
  const w = img.w;
  const h = img.h;
  const fx = Math.min(w - 1, Math.max(0, x));
  const fy = Math.min(h - 1, Math.max(0, y));
  const x0 = Math.floor(fx);
  const y0 = Math.floor(fy);
  const x1 = Math.min(w - 1, x0 + 1);
  const y1 = Math.min(h - 1, y0 + 1);
  const tx = fx - x0;
  const ty = fy - y0;
  const d = img.d;
  const i00 = (y0 * w + x0) * 4;
  const i10 = (y0 * w + x1) * 4;
  const i01 = (y1 * w + x0) * 4;
  const i11 = (y1 * w + x1) * 4;
  for (let c = 0; c < 4; c++) {
    const a = d[i00 + c] + (d[i10 + c] - d[i00 + c]) * tx;
    const b = d[i01 + c] + (d[i11 + c] - d[i01 + c]) * tx;
    out[c] = a + (b - a) * ty;
  }
}

// remap with a (u, v) -> source (u, v) function in normalized coordinates
function remap(img: Img, fn: (u: number, v: number, out: number[]) => boolean): Img {
  const res = new Img(img.w, img.h);
  const uv: number[] = [0, 0];
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      const u = (x + 0.5) / img.w;
      const v = (y + 0.5) / img.h;
      const o = (y * img.w + x) * 4;
      if (fn(u, v, uv)) {
        sample(img, uv[0] * img.w - 0.5, uv[1] * img.h - 0.5, px);
        res.d[o] = px[0];
        res.d[o + 1] = px[1];
        res.d[o + 2] = px[2];
        res.d[o + 3] = px[3];
      } else {
        res.d[o] = 0;
        res.d[o + 1] = 0;
        res.d[o + 2] = 0;
        res.d[o + 3] = 0;
      }
    }
  }
  return res;
}

// JH Labs TransformFilter: transformInverse(x, y) -> source pixel, bilinear, EDGE_ZERO (transparent outside)
function transformPx(img: Img, fn: (x: number, y: number, out: number[]) => void): Img {
  const res = new Img(img.w, img.h);
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const o: number[] = [0, 0];
  const px = (xi: number, yi: number, c: number): number =>
    xi < 0 || yi < 0 || xi >= w || yi >= h ? 0 : d[(yi * w + xi) * 4 + c];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      fn(x, y, o);
      const sx = Math.floor(o[0]);
      const sy = Math.floor(o[1]);
      const fx = o[0] - sx;
      const fy = o[1] - sy;
      const k = (y * w + x) * 4;
      if (sx < -1 || sy < -1 || sx >= w || sy >= h) {
        continue;
      }
      for (let c = 0; c < 4; c++) {
        const a = px(sx, sy, c) + (px(sx + 1, sy, c) - px(sx, sy, c)) * fx;
        const b = px(sx, sy + 1, c) + (px(sx + 1, sy + 1, c) - px(sx, sy + 1, c)) * fx;
        res.d[k + c] = a + (b - a) * fy;
      }
    }
  }
  return res;
}

export function edgeIndex(i: number, n: number, mode: number): number {
  if (i >= 0 && i < n) {
    return i;
  }
  if (n === 1) {
    return 0;
  }
  switch (mode) {
    case 1: // wrap
      return ((i % n) + n) % n;
    case 2: { // reflect (edge pixel repeated)
      const p = 2 * n;
      let k = ((i % p) + p) % p;
      return k < n ? k : p - 1 - k;
    }
    case 3: { // reflect 101
      const p = 2 * n - 2;
      let k = ((i % p) + p) % p;
      return k < n ? k : p - k;
    }
    default:
      return i < 0 ? 0 : n - 1;
  }
}

// separable convolution with a 1-D kernel (horizontal then vertical)
function convolveSeparable(img: Img, k: number[], mode: number = 0): Img {
  const w = img.w;
  const h = img.h;
  const r = (k.length - 1) / 2;
  const tmp = new Float32Array(img.d.length);
  const src = img.d;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s0 = 0;
      let s1 = 0;
      let s2 = 0;
      let s3 = 0;
      for (let j = -r; j <= r; j++) {
        const xx = edgeIndex(x + j, w, mode);
        const i = (y * w + xx) * 4;
        const kv = k[j + r];
        s0 += src[i] * kv;
        s1 += src[i + 1] * kv;
        s2 += src[i + 2] * kv;
        s3 += src[i + 3] * kv;
      }
      const o = (y * w + x) * 4;
      tmp[o] = s0;
      tmp[o + 1] = s1;
      tmp[o + 2] = s2;
      tmp[o + 3] = s3;
    }
  }
  const out = new Float32Array(img.d.length);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s0 = 0;
      let s1 = 0;
      let s2 = 0;
      let s3 = 0;
      for (let j = -r; j <= r; j++) {
        const yy = edgeIndex(y + j, h, mode);
        const i = (yy * w + x) * 4;
        const kv = k[j + r];
        s0 += tmp[i] * kv;
        s1 += tmp[i + 1] * kv;
        s2 += tmp[i + 2] * kv;
        s3 += tmp[i + 3] * kv;
      }
      const o = (y * w + x) * 4;
      out[o] = s0;
      out[o + 1] = s1;
      out[o + 2] = s2;
      out[o + 3] = s3;
    }
  }
  return new Img(w, h, out);
}

function gaussianKernel(radius: number, sigma: number): number[] {
  const r = Math.max(0, Math.round(radius));
  const k: number[] = [];
  let sum = 0;
  const s = Math.max(0.1, sigma);
  for (let i = -r; i <= r; i++) {
    const v = Math.exp(-(i * i) / (2 * s * s));
    k.push(v);
    sum += v;
  }
  return k.map((v: number) => v / sum);
}

// running-sum box blur (one pass each way), radius in px
function boxBlur(img: Img, radius: number): Img {
  const r = Math.max(0, Math.round(radius));
  if (r === 0) {
    return img;
  }
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const tmp = new Float32Array(src.length);
  const out = new Float32Array(src.length);
  const n = 2 * r + 1;
  for (let y = 0; y < h; y++) {
    for (let c = 0; c < 4; c++) {
      let s = 0;
      for (let j = -r; j <= r; j++) {
        s += src[(y * w + Math.min(w - 1, Math.max(0, j))) * 4 + c];
      }
      for (let x = 0; x < w; x++) {
        tmp[(y * w + x) * 4 + c] = s / n;
        const xo = Math.max(0, x - r);
        const xi = Math.min(w - 1, x + r + 1);
        s += src[(y * w + xi) * 4 + c] - src[(y * w + xo) * 4 + c];
      }
    }
  }
  for (let x = 0; x < w; x++) {
    for (let c = 0; c < 4; c++) {
      let s = 0;
      for (let j = -r; j <= r; j++) {
        s += tmp[(Math.min(h - 1, Math.max(0, j)) * w + x) * 4 + c];
      }
      for (let y = 0; y < h; y++) {
        out[(y * w + x) * 4 + c] = s / n;
        const yo = Math.max(0, y - r);
        const yi = Math.min(h - 1, y + r + 1);
        s += tmp[(yi * w + x) * 4 + c] - tmp[(yo * w + x) * 4 + c];
      }
    }
  }
  return new Img(w, h, out);
}

function resizeNearestish(img: Img, w: number, h: number): Img {
  const res = new Img(w, h);
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      sample(img, (x + 0.5) * img.w / w - 0.5, (y + 0.5) * img.h / h - 0.5, px);
      const o = (y * w + x) * 4;
      res.d[o] = px[0];
      res.d[o + 1] = px[1];
      res.d[o + 2] = px[2];
      res.d[o + 3] = px[3];
    }
  }
  return res;
}

// 3x3 convolution on rgb (alpha kept), kernel row major
function convolve3(img: Img, k: number[], step: number = 1, bias: number = 0): Img {
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Float32Array(src.length);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let r = 0;
      let g = 0;
      let b = 0;
      let ki = 0;
      for (let j = -1; j <= 1; j++) {
        const yy = Math.min(h - 1, Math.max(0, Math.round(y + j * step)));
        for (let i = -1; i <= 1; i++) {
          const xx = Math.min(w - 1, Math.max(0, Math.round(x + i * step)));
          const s = (yy * w + xx) * 4;
          const kv = k[ki++];
          r += src[s] * kv;
          g += src[s + 1] * kv;
          b += src[s + 2] * kv;
        }
      }
      const o = (y * w + x) * 4;
      out[o] = clamp01(r + bias);
      out[o + 1] = clamp01(g + bias);
      out[o + 2] = clamp01(b + bias);
      out[o + 3] = src[o + 3];
    }
  }
  return new Img(w, h, out);
}

function sobelMagnitude(img: Img, step: number): Float32Array {
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const lum = new Float32Array(w * h);
  for (let i = 0; i < w * h; i++) {
    lum[i] = lumW(src[i * 4], src[i * 4 + 1], src[i * 4 + 2]);
  }
  const mag = new Float32Array(w * h);
  const at = (x: number, y: number): number => lum[Math.min(h - 1, Math.max(0, y)) * w + Math.min(w - 1, Math.max(0, x))];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const tl = at(x - step, y - step);
      const t = at(x, y - step);
      const tr = at(x + step, y - step);
      const l = at(x - step, y);
      const r = at(x + step, y);
      const bl = at(x - step, y + step);
      const b = at(x, y + step);
      const br = at(x + step, y + step);
      const gx = -tl - 2 * l - bl + tr + 2 * r + br;
      const gy = -tl - 2 * t - tr + bl + 2 * b + br;
      mag[y * w + x] = Math.sqrt(gx * gx + gy * gy);
    }
  }
  return mag;
}

// ---- dithering (Dithering library: binary per channel or on luminance)
const DIFFUSION: Map<string, number[][]> = new Map([
  // [dx, dy, weight] ... , divisor last
  ['FloydSteinbergDithering', [[1, 0, 7], [-1, 1, 3], [0, 1, 5], [1, 1, 1], [16]]],
  ['FalseFloydSteinbergDithering', [[1, 0, 3], [0, 1, 3], [1, 1, 2], [8]]],
  ['JarvisJudiceNinkeDithering', [[1, 0, 7], [2, 0, 5], [-2, 1, 3], [-1, 1, 5], [0, 1, 7], [1, 1, 5], [2, 1, 3],
    [-2, 2, 1], [-1, 2, 3], [0, 2, 5], [1, 2, 3], [2, 2, 1], [48]]],
  ['SierraDithering', [[1, 0, 5], [2, 0, 3], [-2, 1, 2], [-1, 1, 4], [0, 1, 5], [1, 1, 4], [2, 1, 2], [-1, 2, 2],
    [0, 2, 3], [1, 2, 2], [32]]],
  ['TwoRowSierraDithering', [[1, 0, 4], [2, 0, 3], [-2, 1, 1], [-1, 1, 2], [0, 1, 3], [1, 1, 2], [2, 1, 1], [16]]],
  ['SierraLiteDithering', [[1, 0, 2], [-1, 1, 1], [0, 1, 1], [4]]],
  ['AtkinsonDithering', [[1, 0, 1], [2, 0, 1], [-1, 1, 1], [0, 1, 1], [1, 1, 1], [0, 2, 1], [8]]],
  ['StuckiDithering', [[1, 0, 8], [2, 0, 4], [-2, 1, 2], [-1, 1, 4], [0, 1, 8], [1, 1, 4], [2, 1, 2], [-2, 2, 1],
    [-1, 2, 2], [0, 2, 4], [1, 2, 2], [2, 2, 1], [42]]],
  ['BurkesDithering', [[1, 0, 8], [2, 0, 4], [-2, 1, 2], [-1, 1, 4], [0, 1, 8], [1, 1, 4], [2, 1, 2], [32]]],
  ['LeftToRightDithering', [[1, 0, 1], [1]]],
]);

const BAYER2: number[] = [0, 2, 3, 1];
const BAYER3: number[] = [0, 7, 3, 6, 5, 2, 4, 1, 8];
const BAYER4: number[] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];

function bayer8(): number[] {
  const res: number[] = [];
  for (let y = 0; y < 8; y++) {
    for (let x = 0; x < 8; x++) {
      const b4 = BAYER4[(y % 4) * 4 + (x % 4)];
      const b2 = BAYER2[(Math.floor(y / 4)) * 2 + Math.floor(x / 4)];
      res.push(4 * b4 + b2);
    }
  }
  return res;
}

function dither(img: Img, id: string, threshold: number, gray: boolean): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const t = threshold / 255;
  const channels = gray ? 1 : 3;
  // working planes
  const planes: Float32Array[] = [];
  for (let c = 0; c < channels; c++) {
    const p = new Float32Array(w * h);
    for (let i = 0; i < w * h; i++) {
      p[i] = gray ? lumW(d[i * 4], d[i * 4 + 1], d[i * 4 + 2]) : d[i * 4 + c];
    }
    planes.push(p);
  }
  const diff = DIFFUSION.get(id);
  let seed = 12345;
  const rnd = (): number => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  for (const p of planes) {
    if (diff !== undefined) {
      const div = diff[diff.length - 1][0];
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const i = y * w + x;
          const old = p[i];
          const nv = old < t ? 0 : 1;
          p[i] = nv;
          const err = old - nv;
          for (let k = 0; k < diff.length - 1; k++) {
            const xx = x + diff[k][0];
            const yy = y + diff[k][1];
            if (xx >= 0 && xx < w && yy < h) {
              p[yy * w + xx] += err * diff[k][2] / div;
            }
          }
        }
      }
    } else if (id === 'RandomDithering') {
      for (let i = 0; i < w * h; i++) {
        p[i] = p[i] + (rnd() - 0.5) * (1 - t) < t * 0.5 + 0.25 ? 0 : 1;
      }
    } else if (id === 'SimpleThresholdDithering') {
      for (let i = 0; i < w * h; i++) {
        p[i] = p[i] < t ? 0 : 1;
      }
    } else {
      const m = id === 'BayerTwoDithering' ? BAYER2 : id === 'BayerThreeDithering' ? BAYER3 :
        id === 'BayerFourDithering' ? BAYER4 : bayer8();
      const n = Math.round(Math.sqrt(m.length));
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const i = y * w + x;
          const bias = (m[(y % n) * n + (x % n)] + 0.5) / m.length - 0.5;
          p[i] = p[i] + bias * (t * 2) < 0.5 ? 0 : 1;
        }
      }
    }
  }
  for (let i = 0; i < w * h; i++) {
    for (let c = 0; c < 3; c++) {
      d[i * 4 + c] = clamp01(planes[gray ? 0 : c][i]);
    }
  }
  return img;
}

// ---- tone mapping (exposure as 2^v pre-scale)
function toneMap(img: Img, v: number, f: (x: number) => number): Img {
  const e = Math.pow(2, v - 1) * 1.0;
  return perPixel(img, (p: number[]) => {
    p[0] = f(p[0] * e);
    p[1] = f(p[1] * e);
    p[2] = f(p[2] * e);
  });
}

const hableCurve = (x: number): number => {
  const A = 0.15;
  const B = 0.5;
  const C = 0.1;
  const D = 0.2;
  const E = 0.02;
  const F = 0.3;
  return ((x * (A * x + C * B) + D * E) / (x * (A * x + B) + D * F)) - E / F;
};

function kuwahara(img: Img, radius: number): Img {
  const r = Math.max(1, Math.round(radius));
  const w = img.w;
  const h = img.h;
  const src = img.d;
  // integral images of rgb and luminance^2
  const W1 = w + 1;
  const S = new Float64Array(W1 * (h + 1) * 3);
  const L = new Float64Array(W1 * (h + 1));
  const L2 = new Float64Array(W1 * (h + 1));
  for (let y = 1; y <= h; y++) {
    let rs = 0;
    let gs = 0;
    let bs = 0;
    let ls = 0;
    let l2s = 0;
    for (let x = 1; x <= w; x++) {
      const i = ((y - 1) * w + (x - 1)) * 4;
      rs += src[i];
      gs += src[i + 1];
      bs += src[i + 2];
      const l = lumW(src[i], src[i + 1], src[i + 2]);
      ls += l;
      l2s += l * l;
      const o = y * W1 + x;
      const up = (y - 1) * W1 + x;
      S[o * 3] = S[up * 3] + rs;
      S[o * 3 + 1] = S[up * 3 + 1] + gs;
      S[o * 3 + 2] = S[up * 3 + 2] + bs;
      L[o] = L[up] + ls;
      L2[o] = L2[up] + l2s;
    }
  }
  const rect = (arr: Float64Array, x0: number, y0: number, x1: number, y1: number, st: number, c: number): number =>
    arr[(y1 * W1 + x1) * st + c] - arr[(y0 * W1 + x1) * st + c] - arr[(y1 * W1 + x0) * st + c] +
    arr[(y0 * W1 + x0) * st + c];
  const out = new Float32Array(src.length);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let best = Number.MAX_VALUE;
      let br = 0;
      let bg = 0;
      let bb = 0;
      for (let q = 0; q < 4; q++) {
        const x0 = Math.max(0, q % 2 === 0 ? x - r : x);
        const x1 = Math.min(w, q % 2 === 0 ? x + 1 : x + r + 1);
        const y0 = Math.max(0, q < 2 ? y - r : y);
        const y1 = Math.min(h, q < 2 ? y + 1 : y + r + 1);
        const n = (x1 - x0) * (y1 - y0);
        const ml = rect(L, x0, y0, x1, y1, 1, 0) / n;
        const varl = rect(L2, x0, y0, x1, y1, 1, 0) / n - ml * ml;
        if (varl < best) {
          best = varl;
          br = rect(S, x0, y0, x1, y1, 3, 0) / n;
          bg = rect(S, x0, y0, x1, y1, 3, 1) / n;
          bb = rect(S, x0, y0, x1, y1, 3, 2) / n;
        }
      }
      const o = (y * w + x) * 4;
      out[o] = br;
      out[o + 1] = bg;
      out[o + 2] = bb;
      out[o + 3] = src[o + 3];
    }
  }
  return new Img(w, h, out);
}

function medianBlur(img: Img, radius: number): Img {
  const r = Math.max(0, Math.round(radius));
  if (r === 0) {
    return img;
  }
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Float32Array(src.length);
  const hist = new Int32Array(256 * 3);
  const area = (2 * r + 1) * (2 * r + 1);
  const half = Math.floor(area / 2);
  for (let y = 0; y < h; y++) {
    hist.fill(0);
    for (let j = -r; j <= r; j++) {
      const yy = Math.min(h - 1, Math.max(0, y + j));
      for (let i = -r; i <= r; i++) {
        const xx = Math.min(w - 1, Math.max(0, i));
        const s = (yy * w + xx) * 4;
        for (let c = 0; c < 3; c++) {
          hist[c * 256 + Math.round(src[s + c] * 255)]++;
        }
      }
    }
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        let acc = 0;
        let v = 0;
        for (; v < 256; v++) {
          acc += hist[c * 256 + v];
          if (acc > half) {
            break;
          }
        }
        out[o + c] = v / 255;
      }
      out[o + 3] = src[o + 3];
      // slide: remove column x - r, add column x + r + 1
      const xo = Math.min(w - 1, Math.max(0, x - r));
      const xi = Math.min(w - 1, Math.max(0, x + r + 1));
      for (let j = -r; j <= r; j++) {
        const yy = Math.min(h - 1, Math.max(0, y + j));
        const so = (yy * w + xo) * 4;
        const si = (yy * w + xi) * 4;
        for (let c = 0; c < 3; c++) {
          hist[c * 256 + Math.round(src[so + c] * 255)]--;
          hist[c * 256 + Math.round(src[si + c] * 255)]++;
        }
      }
    }
  }
  return new Img(w, h, out);
}

function pixelate(img: Img, size: number, shape: number): Img {
  const s = Math.max(2, Math.round(size));
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Float32Array(src.length);
  for (let by = 0; by < h; by += s) {
    for (let bx = 0; bx < w; bx += s) {
      let r = 0;
      let g = 0;
      let b = 0;
      let a = 0;
      let n = 0;
      for (let y = by; y < Math.min(h, by + s); y++) {
        for (let x = bx; x < Math.min(w, bx + s); x++) {
          const i = (y * w + x) * 4;
          r += src[i];
          g += src[i + 1];
          b += src[i + 2];
          a += src[i + 3];
          n++;
        }
      }
      r /= n;
      g /= n;
      b /= n;
      a /= n;
      const cx = bx + s / 2;
      const cy = by + s / 2;
      for (let y = by; y < Math.min(h, by + s); y++) {
        for (let x = bx; x < Math.min(w, bx + s); x++) {
          const i = (y * w + x) * 4;
          let inside = true;
          if (shape === 1) {
            inside = Math.hypot(x + 0.5 - cx, y + 0.5 - cy) <= s / 2;
          } else if (shape === 2) {
            inside = Math.abs(x + 0.5 - cx) + Math.abs(y + 0.5 - cy) <= s / 2;
          }
          if (inside) {
            out[i] = r;
            out[i + 1] = g;
            out[i + 2] = b;
            out[i + 3] = a;
          } else {
            out[i] = 0;
            out[i + 1] = 0;
            out[i + 2] = 0;
            out[i + 3] = 0;
          }
        }
      }
    }
  }
  return new Img(w, h, out);
}

const COLOR_BLIND: Map<string, number[]> = new Map([
  ['Protonomaly', m3(0.817, 0.183, 0, 0.333, 0.667, 0, 0, 0.125, 0.875)],
  ['Deutaromaly', m3(0.8, 0.2, 0, 0.258, 0.742, 0, 0, 0.142, 0.858)],
  ['Tritonomaly', m3(0.967, 0.033, 0, 0, 0.733, 0.267, 0, 0.183, 0.817)],
  ['Protanopia', m3(0.567, 0.433, 0, 0.558, 0.442, 0, 0, 0.242, 0.758)],
  ['Deuteranopia', m3(0.625, 0.375, 0, 0.7, 0.3, 0, 0, 0.3, 0.7)],
  ['Tritanopia', m3(0.95, 0.05, 0, 0, 0.433, 0.567, 0, 0.475, 0.525)],
  ['Achromatomaly', m3(0.618, 0.32, 0.062, 0.163, 0.775, 0.062, 0.163, 0.32, 0.516)],
  ['Achromatopsia', m3(0.299, 0.587, 0.114, 0.299, 0.587, 0.114, 0.299, 0.587, 0.114)],
  // ColorMatrixFilter presets (PixiJS values, offsets / 255)
  ['Polaroid', [1.438, -0.062, -0.062, 0, 0, -0.122, 1.378, -0.122, 0, 0, -0.016, -0.016, 1.483, 0, 0]],
  ['Browni', [0.5997, 0.3455, -0.2708, 0, 0.186, -0.0377, 0.8610, 0.1506, 0, -0.145, 0.2411, -0.0744, 0.4497, 0,
    -0.0297]],
  ['CodaChrome', [1.1286, -0.3967, -0.0399, 0, 0.2499, -0.1640, 1.0835, -0.0550, 0, 0.0970, -0.1679, -0.5603, 1.6015,
    0, 0.1397]],
  ['Vintage', [0.6279, 0.3202, -0.0397, 0, 0.0378, 0.0258, 0.6441, 0.0326, 0, 0.0293, 0.0466, -0.0851, 0.5242, 0,
    0.0202]],
  ['Cool', m3(0.9, 0, 0, 0, 0.95, 0, 0, 0, 1.15)],
  ['Warm', m3(1.15, 0, 0, 0, 1.0, 0, 0, 0, 0.85)],
  ['NightVision', m3(0.1, 0.4, 0, 0.3, 1, 0.3, 0, 0.4, 0.1)],
  ['Sepia', m3(0.393, 0.769, 0.189, 0.349, 0.686, 0.168, 0.272, 0.534, 0.131)],
  ['BlackAndWhite', m3(0.299, 0.587, 0.114, 0.299, 0.587, 0.114, 0.299, 0.587, 0.114)],
  ['Negative', [-1, 0, 0, 0, 1, 0, -1, 0, 0, 1, 0, 0, -1, 0, 1]],
  // Aire ColorMatrices.* presets used through ColorMatrix3x3Filter (AutumnTonesFilter.kt ...). The constants live in
  // the aire 0.18.1 binary, not in ./source: measured on the original (Filter tool eyedropper on patches
  // (128,64,64)/(64,128,64)/(64,64,128) and half of them; linear in sRGB, no offset, every sample reproduced).
  ['AutumnTones', m3(0.9, 0.3, 0.1, 0.2, 0.8, 0.2, 0.1, 0.1, 0.8)],
  ['CaramelDarkness', m3(0.8, 0.3, 0.2, 0.1, 0.7, 0.1, 0.2, 0.1, 0.8)],
  ['ColorExplosion', m3(1.0, 0.5, 0.2, 0.2, 0.8, 0.3, 0.1, 0.2, 1.0)],
  ['ColorfulSwirl', m3(0.6, 0.4, 0.1, 0.1, 0.7, 0.4, 0.2, 0.1, 0.8)],
  ['Cyberpunk', m3(0.8, 0.2, 0.5, 0.1, 0.9, 0.3, 0.1, 0.3, 0.9)],
  ['DeepPurple', m3(0.9, 0.2, 0.5, 0.1, 0.8, 0.1, 0.3, 0.5, 1.0)],
  ['DigitalCode', m3(0.1, 0.8, 0.1, 0.5, 0.2, 0.5, 0.1, 0.8, 0.1)],
  ['ElectricGradient', m3(1.0, 0.1, 0.1, 0.1, 1.0, 0.1, 0.1, 0.1, 1.0)],
  ['FantasyLandscape', m3(0.8, 0.3, 0.2, 0.1, 0.8, 0.2, 0.1, 0.2, 0.9)],
  ['FuturisticGradient', m3(0.9, 0.1, 0.3, 0.2, 0.8, 0.1, 0.1, 0.3, 1.0)],
  ['GoldenHour', m3(1.2, 0.5, 0.1, 0.1, 0.8, 0.2, 0.1, 0.1, 1.0)],
  ['GreenSun', m3(0.7, 0.2, 0.1, 0.1, 1.1, 0.1, 0.1, 0.3, 0.9)],
  ['HotSummer', m3(1.2, 0.2, 0.1, 0.1, 1.1, 0.1, 0.1, 0.2, 1.0)],
  ['LavenderDream', m3(0.8, 0.2, 0.2, 0.1, 0.7, 0.3, 0.1, 0.2, 0.9)],
  ['LemonadeLight', m3(1.0, 0.3, 0.1, 0.1, 1.0, 0.1, 0.2, 0.2, 1.0)],
  ['NightMagic', m3(0.7, 0.1, 0.2, 0.2, 0.7, 0.1, 0.1, 0.2, 0.8)],
  ['OrangeHaze', m3(0.6, 0.3, 0.1, 0.1, 0.4, 0.5, 0.1, 0.1, 0.7)],
  ['Pastel', m3(0.9, 0.3, 0.1, 0.2, 0.7, 0.2, 0.1, 0.2, 0.8)],
  ['PinkDream', m3(1.1, 0.1, 0.1, 0.1, 0.8, 0.1, 0.2, 0.2, 1.1)],
  ['PurpleMist', m3(0.7, 0.3, 0.8, 0.3, 0.6, 0.2, 0.1, 0.1, 1.0)],
  ['RainbowWorld', m3(1.0, 0, 0, 0.8, 0.8, 0, 0, 0, 1.0)],
  ['RedSwirl', m3(1.0, 0.5, 0.2, 0.2, 0.3, 0.8, 0.1, 0.8, 0.5)],
  ['SoftSpringLight', m3(1.1, 0.1, 0.1, 0.1, 1.1, 0.1, 0.1, 0.1, 1.1)],
  ['SpacePortal', m3(0.2, 0.1, 0.8, 0.1, 1.0, 0.1, 0.8, 0.1, 0.2)],
  ['SpectralFire', m3(0.9, 0.2, 0.1, 0.1, 0.8, 0.2, 0.1, 0.2, 0.9)],
  ['Sunrise', m3(1.0, 0.2, 0.1, 0.1, 0.8, 0.2, 0.1, 0.2, 1.1)],
]);

let noiseSeed = 1;

function rand(): number {
  noiseSeed = (noiseSeed * 16807) % 2147483647;
  return noiseSeed / 2147483647;
}

// Trickle.applyLut / GPUImageLookupFilter: the 512 x 512 lookup (8 x 8 tiles of 64 x 64, blue picks the tile, red
// and green the position inside it, the two nearest blue tiles mixed), then mix(original, lookup, intensity)
function applyLut(img: Img, lut: Uint8Array, intensity: number): Img {
  const d = img.d;
  const px1: number[] = [0, 0, 0];
  const px2: number[] = [0, 0, 0];
  const lutSample = (x: number, y: number, out: number[]): void => {
    // bilinear over the BGRA lookup, x/y in 0..1
    const fx = Math.min(511, Math.max(0, x * 512 - 0.5));
    const fy = Math.min(511, Math.max(0, y * 512 - 0.5));
    const x0 = Math.floor(fx);
    const y0 = Math.floor(fy);
    const x1 = Math.min(511, x0 + 1);
    const y1 = Math.min(511, y0 + 1);
    const tx = fx - x0;
    const ty = fy - y0;
    const i00 = (y0 * 512 + x0) * 4;
    const i10 = (y0 * 512 + x1) * 4;
    const i01 = (y1 * 512 + x0) * 4;
    const i11 = (y1 * 512 + x1) * 4;
    for (let c = 0; c < 3; c++) {
      const ch = 2 - c; // BGRA -> r, g, b
      const a = lut[i00 + ch] + (lut[i10 + ch] - lut[i00 + ch]) * tx;
      const b = lut[i01 + ch] + (lut[i11 + ch] - lut[i01 + ch]) * tx;
      out[c] = (a + (b - a) * ty) / 255;
    }
  };
  const k = 0.125 - 1 / 512;
  const o = 0.5 / 512;
  for (let i = 0; i < d.length; i += 4) {
    const r = d[i];
    const g = d[i + 1];
    const b = d[i + 2];
    const blue = b * 63;
    const q1 = Math.floor(blue);
    const q2 = Math.min(63, Math.ceil(blue));
    const q1y = Math.floor(q1 / 8);
    const q1x = q1 - q1y * 8;
    const q2y = Math.floor(q2 / 8);
    const q2x = q2 - q2y * 8;
    lutSample(q1x * 0.125 + o + k * r, q1y * 0.125 + o + k * g, px1);
    lutSample(q2x * 0.125 + o + k * r, q2y * 0.125 + o + k * g, px2);
    const f = blue - q1;
    for (let c = 0; c < 3; c++) {
      const nv = px1[c] + (px2[c] - px1[c]) * f;
      d[i + c] = clamp01(d[i + c] + (nv - d[i + c]) * intensity);
    }
  }
  return img;
}

// Trickle.applyCubeLut: trilinear lookup in the n^3 cube (inputs mapped through DOMAIN_MIN..MAX), then
// mix(original, lookup, intensity). cube = [n, min rgb, max rgb, data (red fastest)].
function applyCube(img: Img, cube: Float32Array, intensity: number): Img {
  const n = Math.round(cube[0]);
  const d = img.d;
  const at = (r: number, g: number, b: number, c: number): number => cube[7 + ((b * n + g) * n + r) * 3 + c];
  for (let i = 0; i < d.length; i += 4) {
    const pos: number[] = [0, 0, 0];
    for (let c = 0; c < 3; c++) {
      const span = cube[4 + c] - cube[1 + c];
      const t = span !== 0 ? (d[i + c] - cube[1 + c]) / span : d[i + c];
      pos[c] = Math.min(n - 1, Math.max(0, t * (n - 1)));
    }
    const r0 = Math.floor(pos[0]);
    const g0 = Math.floor(pos[1]);
    const b0 = Math.floor(pos[2]);
    const r1 = Math.min(n - 1, r0 + 1);
    const g1 = Math.min(n - 1, g0 + 1);
    const b1 = Math.min(n - 1, b0 + 1);
    const fr = pos[0] - r0;
    const fg = pos[1] - g0;
    const fb = pos[2] - b0;
    for (let c = 0; c < 3; c++) {
      const c00 = at(r0, g0, b0, c) * (1 - fr) + at(r1, g0, b0, c) * fr;
      const c10 = at(r0, g1, b0, c) * (1 - fr) + at(r1, g1, b0, c) * fr;
      const c01 = at(r0, g0, b1, c) * (1 - fr) + at(r1, g0, b1, c) * fr;
      const c11 = at(r0, g1, b1, c) * (1 - fr) + at(r1, g1, b1, c) * fr;
      const c0 = c00 * (1 - fg) + c10 * fg;
      const c1 = c01 * (1 - fg) + c11 * fg;
      const nv = c0 * (1 - fb) + c1 * fb;
      d[i + c] = clamp01(d[i + c] + (nv - d[i + c]) * intensity);
    }
  }
  return img;
}

export function applyFilter(src: Img, id: string, v: number[], scale: number, aux?: ArrayBuffer): Img {
  let img = src;
  const preset = COLOR_BLIND.get(id);
  if (preset !== undefined) {
    return colorMatrix(img, preset);
  }
  if (id === 'Displacement') {
    return aux !== undefined ? displace(img, v, aux) : img;
  }
  if (id === 'SeamCarving') {
    return seamCarving(img, v, scale, aux);
  }
  if (aux !== undefined && id === 'CubeLut') {
    return applyCube(img, new Float32Array(aux), v.length > 0 ? v[0] : 1);
  }
  if (aux !== undefined && aux.byteLength >= 512 * 512 * 4) {
    // LUT presets (and LUT512x512): v[0] = strength
    return applyLut(img, new Uint8Array(aux), v.length > 0 ? v[0] : 1);
  }
  switch (id) {
    case 'Arc': {
      // ArcFilter (JH Labs CircleFilter): radius / height in half the longer side, angles in degrees
      const half = Math.max(src.w, src.h) / 2;
      const radius = v[0] * half;
      const height = v[1] * half;
      const angle = v[2] * Math.PI / 180;
      const spread = v[3] * Math.PI / 180;
      const cx = src.w * v[4];
      const cy = src.h * v[5];
      const W = src.w;
      const H = src.h;
      return transformPx(src, (x: number, y: number, out: number[]) => {
        const dx = x - cx;
        const dy = y - cy;
        let theta = Math.atan2(-dy, -dx) + angle;
        const r = Math.sqrt(dx * dx + dy * dy);
        theta = theta - Math.PI * 2 * Math.floor(theta / (Math.PI * 2));
        out[0] = W * theta / (spread + 0.00001);
        out[1] = H * (1 - (r - radius) / (height + 0.00001));
      });
    }
    case 'Laplacian':
      return convolve3(img, [0, 1, 0, 1, -4, 1, 0, 1, 0]);
    case 'Hue': {
      const a = v[0] * Math.PI / 180;
      const c = Math.cos(a);
      const s = Math.sin(a);
      return colorMatrix(img, [
        0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0,
        0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
        0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0]);
    }
    case 'Saturation': {
      const k = v[0];
      const tonemap = v[1] > 0.5;
      return perPixel(img, (p: number[]) => {
        const l = lumW(p[0], p[1], p[2]);
        for (let c = 0; c < 3; c++) {
          let x = l + (p[c] - l) * k;
          if (tonemap && x > 1) {
            x = x / (1 + (x - 1));
          }
          p[c] = x;
        }
      });
    }
    case 'Vibrance': {
      const vib = v[0];
      return perPixel(img, (p: number[]) => {
        const avg = (p[0] + p[1] + p[2]) / 3;
        const mx = Math.max(p[0], Math.max(p[1], p[2]));
        const amt = (mx - avg) * (-vib * 3);
        for (let c = 0; c < 3; c++) {
          p[c] = p[c] + (mx - p[c]) * amt;
        }
      });
    }
    case 'Solarize': {
      const t = v[0];
      return perPixel(img, (p: number[]) => {
        const l = lumW(p[0], p[1], p[2]);
        const st = l <= t ? 1 : 0;
        p[0] = Math.abs(st - p[0]);
        p[1] = Math.abs(st - p[1]);
        p[2] = Math.abs(st - p[2]);
      });
    }
    case 'Opacity':
      return perPixel(img, (p: number[]) => {
        p[3] = p[3] * v[0];
      });
    case 'Posterize': {
      const n = Math.max(1, Math.round(v[0]));
      return perPixel(img, (p: number[]) => {
        for (let c = 0; c < 3; c++) {
          p[c] = Math.floor(p[c] * n + 0.5) / n;
        }
      });
    }
    case 'Grayscale':
      return perPixel(img, (p: number[]) => {
        const l = p[0] * v[0] + p[1] * v[1] + p[2] * v[2];
        p[0] = l;
        p[1] = l;
        p[2] = l;
      });
    case 'Monochrome': {
      const k = v[0];
      const fr = argbR(v[1]);
      const fg = argbG(v[1]);
      const fb = argbB(v[1]);
      return perPixel(img, (p: number[]) => {
        const l = lumW(p[0], p[1], p[2]);
        const dr = l < 0.5 ? 2 * l * fr : 1 - 2 * (1 - l) * (1 - fr);
        const dg = l < 0.5 ? 2 * l * fg : 1 - 2 * (1 - l) * (1 - fg);
        const db = l < 0.5 ? 2 * l * fb : 1 - 2 * (1 - l) * (1 - fb);
        p[0] = p[0] + (dr - p[0]) * k;
        p[1] = p[1] + (dg - p[1]) * k;
        p[2] = p[2] + (db - p[2]) * k;
      });
    }
    case 'RGB':
      return perPixel(img, (p: number[]) => {
        p[0] *= argbR(v[0]);
        p[1] *= argbG(v[0]);
        p[2] *= argbB(v[0]);
      });
    case 'ColorOverlay': {
      const a = argbA(v[0]);
      return perPixel(img, (p: number[]) => {
        p[0] = p[0] + (argbR(v[0]) - p[0]) * a;
        p[1] = p[1] + (argbG(v[0]) - p[1]) * a;
        p[2] = p[2] + (argbB(v[0]) - p[2]) * a;
      });
    }
    case 'FalseColor':
      return perPixel(img, (p: number[]) => {
        const l = lumW(p[0], p[1], p[2]);
        p[0] = argbR(v[0]) + (argbR(v[1]) - argbR(v[0])) * l;
        p[1] = argbG(v[0]) + (argbG(v[1]) - argbG(v[0])) * l;
        p[2] = argbB(v[0]) + (argbB(v[1]) - argbB(v[0])) * l;
      });
    case 'Brightness':
      return perPixel(img, (p: number[]) => {
        p[0] += v[0];
        p[1] += v[0];
        p[2] += v[0];
      });
    case 'Contrast':
      return perPixel(img, (p: number[]) => {
        for (let c = 0; c < 3; c++) {
          p[c] = (p[c] - 0.5) * v[0] + 0.5;
        }
      });
    case 'Exposure': {
      const k = Math.pow(2, v[0]);
      return perPixel(img, (p: number[]) => {
        p[0] *= k;
        p[1] *= k;
        p[2] *= k;
      });
    }
    case 'Gamma':
      return perPixel(img, (p: number[]) => {
        for (let c = 0; c < 3; c++) {
          p[c] = Math.pow(p[c], v[0]);
        }
      });
    case 'HighlightsAndShadows': {
      const shadows = v[0];
      return perPixel(img, (p: number[]) => {
        const l = lumW(p[0], p[1], p[2]);
        const sh = clamp01((Math.pow(l, 1 / (shadows + 1)) + (-0.76) * Math.pow(l, 2 / (shadows + 1))) - l);
        const hl = clamp01(1 - ((Math.pow(1 - l, 1 / (2 - 1)) + (-0.8) * Math.pow(1 - l, 2 / (2 - 1))) - (1 - l)) - l);
        const nl = l + sh + hl - 1 + 1 - 1;
        const k = l > 0 ? (nl + 0) / l : 1;
        p[0] *= k;
        p[1] *= k;
        p[2] *= k;
      });
    }
    case 'Haze': {
      const dist = v[0];
      const slope = v[1];
      const w = img.w;
      const h = img.h;
      const d = img.d;
      for (let y = 0; y < h; y++) {
        const dd = (y / h) * slope + dist;
        for (let x = 0; x < w; x++) {
          const i = (y * w + x) * 4;
          for (let c = 0; c < 3; c++) {
            d[i + c] = clamp01((d[i + c] - dd) / (1 - dd));
          }
        }
      }
      return img;
    }
    case 'WhiteBalance': {
      const temp = v[0] < 5000 ? 0.0004 * (v[0] - 5000) : 0.00006 * (v[0] - 5000);
      const tint = v[1] / 100;
      return perPixel(img, (p: number[]) => {
        // GPUImage white balance: YIQ tint, then warm filter mix by temperature
        const Y = 0.299 * p[0] + 0.587 * p[1] + 0.114 * p[2];
        let I = 0.596 * p[0] - 0.274 * p[1] - 0.322 * p[2];
        let Q = 0.212 * p[0] - 0.523 * p[1] + 0.311 * p[2];
        Q = Math.min(0.5226, Math.max(-0.5226, Q + tint * 0.5226 * 0.1));
        I = Math.min(0.5957, Math.max(-0.5957, I));
        let r = Y + 0.956 * I + 0.621 * Q;
        let g = Y - 0.272 * I - 0.647 * Q;
        let b = Y - 1.105 * I + 1.702 * Q;
        const wr = r < 0.5 ? 2 * r * 0.93 : 1 - 2 * (1 - r) * (1 - 0.93);
        const wg = g < 0.5 ? 2 * g * 0.54 : 1 - 2 * (1 - g) * (1 - 0.54);
        const wb = b < 0.5 ? 2 * b * 0.0 : 1 - 2 * (1 - b) * (1 - 0.0);
        p[0] = r + (wr - r) * temp;
        p[1] = g + (wg - g) * temp;
        p[2] = b + (wb - b) * temp;
      });
    }
    case 'Vignette': {
      const start = v[0];
      const end = v[1];
      const cr = argbR(v[2]);
      const cg = argbG(v[2]);
      const cb = argbB(v[2]);
      const w = img.w;
      const h = img.h;
      const d = img.d;
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const dist = Math.hypot(x / w - 0.5, y / h - 0.5);
          const t = end === start ? (dist < start ? 0 : 1) :
            Math.min(1, Math.max(0, (dist - start) / (end - start)));
          const k = t * t * (3 - 2 * t);
          const i = (y * w + x) * 4;
          d[i] = d[i] + (cr - d[i]) * k;
          d[i + 1] = d[i + 1] + (cg - d[i + 1]) * k;
          d[i + 2] = d[i + 2] + (cb - d[i + 2]) * k;
        }
      }
      return img;
    }
    case 'AcesFilmicToneMapping':
      return toneMap(img, v[0], (x: number) => clamp01((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14)));
    case 'AcesHillToneMapping':
      return toneMap(img, v[0], (x: number) => {
        const a = x * (x + 0.0245786) - 0.000090537;
        const b = x * (0.983729 * x + 0.4329510) + 0.238081;
        return clamp01(a / b);
      });
    case 'HableFilmicToneMapping':
      return toneMap(img, v[0], (x: number) => clamp01(hableCurve(x * 2) / hableCurve(11.2)));
    case 'HejlBurgessToneMapping':
      return toneMap(img, v[0], (x: number) => {
        const t = Math.max(0, x - 0.004);
        return clamp01(Math.pow((t * (6.2 * t + 0.5)) / (t * (6.2 * t + 1.7) + 0.06), 2.2));
      });
    case 'LogarithmicToneMapping':
      return toneMap(img, v[0], (x: number) => clamp01(Math.log(1 + x) / Math.log(2)));
    case 'Sharpen': {
      const s = v[0];
      return convolve3(img, [0, -s, 0, -s, 1 + 4 * s, -s, 0, -s, 0]);
    }
    case 'Unsharp': {
      const blurred = convolveSeparable(new Img(img.w, img.h, new Float32Array(img.d)),
        gaussianKernel(Math.max(1, 5 * scale), Math.max(1, 2.5 * scale)));
      const d = img.d;
      for (let i = 0; i < d.length; i += 4) {
        for (let c = 0; c < 3; c++) {
          d[i + c] = clamp01(d[i + c] + (d[i + c] - blurred.d[i + c]) * v[0] * 2);
        }
      }
      return img;
    }
    case 'Kuwahara':
      return kuwahara(img, Math.max(1, v[0] * Math.max(scale, 0.25)));
    case 'Sketch': {
      const mag = sobelMagnitude(img, Math.max(1, (v[0] - 2) * scale * 0.5));
      const d = img.d;
      for (let i = 0; i < img.w * img.h; i++) {
        const l = clamp01(1 - mag[i]);
        d[i * 4] = l;
        d[i * 4 + 1] = l;
        d[i * 4 + 2] = l;
      }
      return img;
    }
    case 'Toon': {
      const mag = sobelMagnitude(img, Math.max(1, scale));
      const t = v[0];
      const q = Math.max(1, v[1]);
      const d = img.d;
      for (let i = 0; i < img.w * img.h; i++) {
        const edge = mag[i] > t ? 0 : 1;
        for (let c = 0; c < 3; c++) {
          d[i * 4 + c] = Math.floor(d[i * 4 + c] * q + 0.5) / q * edge;
        }
      }
      return img;
    }
    case 'Emboss': {
      const k = v[0];
      return convolve3(img, [-2 * k, -k, 0, -k, 1, k, 0, k, 2 * k]);
    }
    case 'SobelEdgeDetection': {
      const mag = sobelMagnitude(img, Math.max(1, v[0] * scale));
      const d = img.d;
      for (let i = 0; i < img.w * img.h; i++) {
        const l = clamp01(mag[i]);
        d[i * 4] = l;
        d[i * 4 + 1] = l;
        d[i * 4 + 2] = l;
      }
      return img;
    }
    case 'Threshold': {
      const t = v[0] / 255;
      return perPixel(img, (p: number[]) => {
        const l = lumW(p[0], p[1], p[2]) < t ? 0 : 1;
        p[0] = l;
        p[1] = l;
        p[2] = l;
      });
    }
    case 'Noise': {
      noiseSeed = 1;
      const amp = v[0] / 255;
      return perPixel(img, (p: number[]) => {
        for (let c = 0; c < 3; c++) {
          p[c] += (rand() - 0.5) * amp;
        }
      });
    }
    case 'Grain': {
      noiseSeed = 7;
      const amt = v[0] * 0.12;
      return perPixel(img, (p: number[]) => {
        const n = (rand() + rand() + rand() - 1.5) * amt;
        p[0] += n;
        p[1] += n;
        p[2] += n;
      });
    }
    case 'GaussianBlur': {
      const r = v[0] * scale;
      if (r < 0.5) {
        return img;
      }
      return convolveSeparable(img, gaussianKernel(Math.min(r, 120), Math.max(0.5, v[1] * scale)), Math.round(v[2]));
    }
    case 'BoxBlur':
      return boxBlur(img, v[0] * scale);
    case 'StackBlur':
    case 'FastBlur': {
      const k = Math.min(1, Math.max(0.1, v[0]));
      const small = resizeNearestish(img, Math.max(1, Math.round(img.w * k)), Math.max(1, Math.round(img.h * k)));
      let b = small;
      const r = v[1] * scale * k;
      for (let pass = 0; pass < 3; pass++) {
        b = boxBlur(b, r / 2);
      }
      return resizeNearestish(b, img.w, img.h);
    }
    case 'MedianBlur':
      return medianBlur(img, Math.min(v[0] * scale, 60));
    case 'TentBlur':
      return boxBlur(boxBlur(img, v[0] * scale / 4), v[0] * scale / 4);
    case 'ZoomBlur': {
      const cx = v[0] * img.w;
      const cy = v[1] * img.h;
      const size = v[2] * scale;
      const res = new Img(img.w, img.h);
      const px: number[] = [0, 0, 0, 0];
      const weights = [0.18, 0.15, 0.12, 0.09, 0.05];
      for (let y = 0; y < img.h; y++) {
        for (let x = 0; x < img.w; x++) {
          const dx = (cx - x) * size / 100;
          const dy = (cy - y) * size / 100;
          let r = 0;
          let g = 0;
          let b = 0;
          let a = 0;
          for (let k = -4; k <= 4; k++) {
            const wgt = weights[Math.abs(k)];
            sample(img, x + dx * k, y + dy * k, px);
            r += px[0] * wgt;
            g += px[1] * wgt;
            b += px[2] * wgt;
            a += px[3] * wgt;
          }
          const o = (y * img.w + x) * 4;
          res.d[o] = r;
          res.d[o + 1] = g;
          res.d[o + 2] = b;
          res.d[o + 3] = a;
        }
      }
      return res;
    }
    case 'Pixelation':
      return pixelate(img, v[0] * scale, 0);
    case 'CirclePixelation':
      return pixelate(img, v[0] * scale, 1);
    case 'DiamondPixelation':
      return pixelate(img, v[0] * scale, 2);
    case 'SwirlDistortion': {
      const radius = v[0];
      const angle = v[1];
      const cx = v[2];
      const cy = v[3];
      const ar = img.h / img.w;
      return remap(img, (u: number, vv: number, out: number[]) => {
        const tx = u - cx;
        const ty = (vv - cy) * ar;
        const dist = Math.sqrt(tx * tx + ty * ty);
        let nx = tx;
        let ny = ty;
        if (dist < radius) {
          const pct = (radius - dist) / radius;
          const theta = pct * pct * angle * 8;
          const s = Math.sin(theta);
          const c = Math.cos(theta);
          nx = tx * c - ty * s;
          ny = tx * s + ty * c;
        }
        out[0] = nx + cx;
        out[1] = ny / ar + cy;
        return true;
      });
    }
    case 'BulgeDistortion': {
      const radius = v[0];
      const sc = v[1];
      const ar = img.h / img.w;
      return remap(img, (u: number, vv: number, out: number[]) => {
        const tx = u - 0.5;
        const ty = (vv - 0.5) * ar;
        const dist = Math.sqrt(tx * tx + ty * ty);
        let k = 1;
        if (dist < radius) {
          const pct = dist / radius;
          k = 1 - ((1 - pct * pct) * sc);
        }
        out[0] = tx * k + 0.5;
        out[1] = ty * k / ar + 0.5;
        return true;
      });
    }
    case 'SphereRefraction':
    case 'GlassSphereRefraction': {
      const radius = v[0];
      const ri = v[1];
      const ar = img.h / img.w;
      const glass = id === 'GlassSphereRefraction';
      const res = remap(img, (u: number, vv: number, out: number[]) => {
        const tx = u - 0.5;
        const ty = (vv - 0.5) * ar;
        const dist = Math.sqrt(tx * tx + ty * ty);
        if (dist > radius) {
          return false;
        }
        const nd = dist / radius;
        const z = Math.sqrt(Math.max(0, 1 - nd * nd));
        // refract(-z axis, normal, ri)
        const nx = tx / radius;
        const ny = ty / radius;
        const nz = z;
        const dot = -nz;
        const kk = 1 - ri * ri * (1 - dot * dot);
        if (kk < 0) {
          return false;
        }
        const rx = -(ri * dot + Math.sqrt(kk)) * nx;
        const ry = -(ri * dot + Math.sqrt(kk)) * ny;
        out[0] = (rx + 1) * 0.5;
        out[1] = (ry + 1) * 0.5;
        return true;
      });
      if (glass) {
        // light reflection highlight
        for (let y = 0; y < res.h; y++) {
          for (let x = 0; x < res.w; x++) {
            const tx = (x + 0.5) / res.w - 0.5;
            const ty = ((y + 0.5) / res.h - 0.5) * ar;
            const dist = Math.sqrt(tx * tx + ty * ty);
            if (dist <= radius) {
              const nd = dist / radius;
              const nz = Math.sqrt(Math.max(0, 1 - nd * nd));
              const lx = -0.5;
              const ly = 0.5;
              const lz = 1;
              const ll = Math.sqrt(lx * lx + ly * ly + lz * lz);
              const ndl = ((tx / radius) * lx + (-ty / radius) * ly + nz * lz) / ll;
              const light = Math.pow(Math.max(0, ndl), 4) * 0.5;
              const i = (y * res.w + x) * 4;
              for (let c = 0; c < 3; c++) {
                res.d[i + c] = clamp01(res.d[i + c] + light);
              }
            }
          }
        }
      }
      return res;
    }
    case 'Halftone': {
      const frac = v[0];
      const w = img.w;
      const h = img.h;
      const cell = Math.max(2, frac * w);
      const res = new Img(w, h);
      const px: number[] = [0, 0, 0, 0];
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const cx = (Math.floor(x / cell) + 0.5) * cell;
          const cy = (Math.floor(y / cell) + 0.5) * cell;
          sample(img, cx, cy, px);
          const l = lumW(px[0], px[1], px[2]);
          const dist = Math.hypot(x - cx, y - cy) / (cell * 0.5);
          const inside = dist < (1 - l) * 1.1;
          const o = (y * w + x) * 4;
          const c = inside ? 0 : 1;
          res.d[o] = c;
          res.d[o + 1] = c;
          res.d[o + 2] = c;
          res.d[o + 3] = 1;
        }
      }
      return res;
    }
    case 'Crosshatch': {
      const spacing = v[0] * img.w;
      const lw = Math.max(1, v[1] * img.w);
      const w = img.w;
      return perPixelXY(img, (p: number[], x: number, y: number) => {
        const l = lumW(p[0], p[1], p[2]);
        const m = (a: number): boolean => ((a % spacing) + spacing) % spacing <= lw;
        let c = 1;
        if (l < 1 && m(x + y)) {
          c = 0;
        }
        if (l < 0.75 && m(x - y)) {
          c = 0;
        }
        if (l < 0.5 && m(x + y - spacing / 2)) {
          c = 0;
        }
        if (l < 0.3 && m(x - y - spacing / 2)) {
          c = 0;
        }
        p[0] = c;
        p[1] = c;
        p[2] = c;
        if (w < 0) {
          p[3] = 0;
        }
      });
    }
    default:
      if (DIFFUSION.has(id) || id.endsWith('Dithering')) {
        return dither(img, id, v[0], v[1] > 0.5);
      }
      return applyMore(img, id, v, scale);
  }
}

// ------------------------------------------------------------------------------------------ more filters

function applyMore(img: Img, id: string, v: number[], scale: number): Img {
  if (id.startsWith('Clahe')) {
    return claheIn(img, id, v[0], Math.max(1, Math.round(v[1])), Math.max(1, Math.round(v[2])),
      v.length > 3 ? Math.max(2, Math.round(v[3])) : 256);
  }
  switch (id) {
    case 'CropOrPerspective':
      return cropOrPerspective(img, v);
    case 'DistortPerspective':
      return distortPerspective(img, v);
    case 'DropShadow':
      return dropShadow(img, v, scale);
    case 'ColorBalance':
      return colorBalance(img, v);
    case 'ColorMatrix4x4':
      return colorMatrixN(img, v, 4);
    case 'ColorMatrix3x3':
      return colorMatrixN(img, v, 3);
    case 'Convolution3x3':
      return convolve3(img, v);
    case 'Flare':
      return flare(img, v);
    case 'EnhancedGlitch':
      return enhancedGlitch(img, v);
    case 'Kaleidoscope':
      return kaleidoscope(img, v);
    case 'LinearGaussianBlur': {
      // kernel size rounded to the nearest odd number
      const k = Math.max(1, Math.round(((v[0] ?? 25) - 1) / 2) * 2 + 1);
      return linearBlur(img, (k - 1) / 2 * scale, (v[1] ?? 10) * scale, Math.round(v[2] ?? 3), Math.round(v[3] ?? 0));
    }
    case 'VHSNtsc':
      return ntsc(img, v);
    case 'Pinch':
      return pinch(img, v);
    case 'RubberStamp':
      return rubberStamp(img, v);
    case 'LinearTiltShift':
      return tiltShift(img, v, scale, true);
    case 'RadialTiltShift':
      return tiltShift(img, v, scale, false);
    case 'LinearGaussianBoxBlur': {
      const sigma = (v[0] ?? 10) * scale;
      return linearBlur(img, Math.ceil(sigma * 3), sigma, 0, Math.round(v[1] ?? 0));
    }
    case 'EnhancedZoomBlur':
      return enhancedZoomBlur(img, v);
    case 'BilaterialBlur':
      return bilateral(img, Math.max(1, Math.round(v[0] * scale)), v[1] * scale, v[2], Math.round(v[3]));
    case 'Bloom':
      return bloom(img, v[0], v[1], Math.max(1, Math.round(v[2] * scale)), v[3], v[4], v[5]);
    case 'ChannelMix': {
      // JH Labs ChannelMixFilter (0..255 integer mixing)
      const bg = v[0];
      const rb = v[1];
      const gr = v[2];
      const ir = v[3];
      const ig = v[4];
      const ib = v[5];
      return perPixel(img, (p: number[]) => {
        const r = p[0] * 255;
        const g = p[1] * 255;
        const b = p[2] * 255;
        p[0] = Math.trunc((ir * Math.trunc((bg * g + (255 - bg) * b) / 255) + (255 - ir) * r) / 255) / 255;
        p[1] = Math.trunc((ig * Math.trunc((rb * b + (255 - rb) * r) / 255) + (255 - ig) * g) / 255) / 255;
        p[2] = Math.trunc((ib * Math.trunc((gr * r + (255 - gr) * g) / 255) + (255 - ib) * b) / 255) / 255;
      });
    }
    default:
      return img;
  }
}

// Aire.bilateralBlur: kernel (2r+1)^2, spatial gaussian x range gaussian on the 0..255 colour distance
function bilateral(img: Img, r: number, spatialSigma: number, rangeSigma: number, mode: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Float32Array(d.length);
  const ss = Math.max(0.1, spatialSigma);
  const rs = Math.max(0.1, rangeSigma);
  const spatial: number[] = [];
  for (let j = -r; j <= r; j++) {
    for (let i = -r; i <= r; i++) {
      spatial.push(Math.exp(-(i * i + j * j) / (2 * ss * ss)));
    }
  }
  const rangeLut = new Float32Array(256 * 3 + 1);
  for (let k = 0; k < rangeLut.length; k++) {
    const dd = k / 3;
    rangeLut[k] = Math.exp(-(dd * dd) / (2 * rs * rs));
  }
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const c = (y * w + x) * 4;
      const cr = d[c];
      const cg = d[c + 1];
      const cb = d[c + 2];
      let s0 = 0;
      let s1 = 0;
      let s2 = 0;
      let s3 = 0;
      let ws = 0;
      let k = 0;
      for (let j = -r; j <= r; j++) {
        const yy = edgeIndex(y + j, h, mode);
        for (let i = -r; i <= r; i++, k++) {
          const xx = edgeIndex(x + i, w, mode);
          const q = (yy * w + xx) * 4;
          const diff = Math.abs(d[q] - cr) + Math.abs(d[q + 1] - cg) + Math.abs(d[q + 2] - cb);
          const wgt = spatial[k] * rangeLut[Math.min(rangeLut.length - 1, Math.round(diff * 255))];
          s0 += d[q] * wgt;
          s1 += d[q + 1] * wgt;
          s2 += d[q + 2] * wgt;
          s3 += d[q + 3] * wgt;
          ws += wgt;
        }
      }
      out[c] = s0 / ws;
      out[c + 1] = s1 / ws;
      out[c + 2] = s2 / ws;
      out[c + 3] = s3 / ws;
    }
  }
  return new Img(w, h, out);
}

// Trickle.bloom: soft-knee bright pass, gaussian blurred, added back with the intensity, then exposure + gamma
function bloom(img: Img, threshold: number, intensity: number, radius: number, softKnee: number, exposure: number,
  gamma: number): Img {
  const d = img.d;
  const bright = new Img(img.w, img.h);
  const b = bright.d;
  const knee = threshold * softKnee + 1e-5;
  for (let i = 0; i < d.length; i += 4) {
    const l = Math.max(d[i], d[i + 1], d[i + 2]);
    let soft = Math.min(2 * knee, Math.max(0, l - threshold + knee));
    soft = soft * soft / (4 * knee);
    const contrib = Math.max(soft, l - threshold) / Math.max(l, 1e-5);
    b[i] = d[i] * contrib;
    b[i + 1] = d[i + 1] * contrib;
    b[i + 2] = d[i + 2] * contrib;
    b[i + 3] = d[i + 3];
  }
  const blurred = convolveSeparable(bright, gaussianKernel(radius, radius / 3), 0);
  const bl = blurred.d;
  const ex = Math.pow(2, exposure);
  const g = 1 / Math.max(0.01, gamma);
  for (let i = 0; i < d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      const v = (d[i + c] + bl[i + c] * intensity) * ex;
      d[i + c] = clamp01(Math.pow(clamp01(v), g));
    }
  }
  return img;
}

function perPixelXY(img: Img, fn: (px: number[], x: number, y: number) => void): Img {
  const d = img.d;
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      const i = (y * img.w + x) * 4;
      px[0] = d[i];
      px[1] = d[i + 1];
      px[2] = d[i + 2];
      px[3] = d[i + 3];
      fn(px, x, y);
      d[i] = clamp01(px[0]);
      d[i + 1] = clamp01(px[1]);
      d[i + 2] = clamp01(px[2]);
      d[i + 3] = clamp01(px[3]);
    }
  }
  return img;
}

// readPixels BGRA (premultiplied or not) -> Img, and back
export function imgFromBgra(buf: ArrayBuffer, w: number, h: number, premul: boolean): Img {
  const s = new Uint8Array(buf);
  const img = new Img(w, h);
  const d = img.d;
  for (let i = 0; i < w * h * 4; i += 4) {
    const a = s[i + 3] / 255;
    let r = s[i + 2] / 255;
    let g = s[i + 1] / 255;
    let b = s[i] / 255;
    if (premul && a > 0 && a < 1) {
      r /= a;
      g /= a;
      b /= a;
    }
    d[i] = clamp01(r);
    d[i + 1] = clamp01(g);
    d[i + 2] = clamp01(b);
    d[i + 3] = a;
  }
  return img;
}

// ---- colour spaces (sRGB <-> linear, Lab D65, Oklab)
function toLin(c: number): number {
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

function toSrgb(c: number): number {
  return c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(Math.max(0, c), 1 / 2.4) - 0.055;
}

function labF(t: number): number {
  return t > 0.008856 ? Math.cbrt(t) : 7.787 * t + 16 / 116;
}

function labFi(t: number): number {
  return t > 0.206893 ? t * t * t : (t - 16 / 116) / 7.787;
}

// CLAHE on one 0..1 channel: gx x gy tiles, `bins` histogram bins, clip limit from the threshold (<= 0: none),
// tile mappings interpolated bilinearly
function claheChannel(L: Float32Array, w: number, h: number, gxIn: number, gyIn: number, bins: number,
  threshold: number): void {
  const gx = Math.min(gxIn, w);
  const gy = Math.min(gyIn, h);
  const tw = w / gx;
  const th = h / gy;
  const maps = new Float32Array(gx * gy * bins);
  const hist = new Float32Array(bins);
  for (let ty = 0; ty < gy; ty++) {
    for (let tx = 0; tx < gx; tx++) {
      hist.fill(0);
      const x0 = Math.floor(tx * tw);
      const x1 = Math.max(x0 + 1, Math.floor((tx + 1) * tw));
      const y0 = Math.floor(ty * th);
      const y1 = Math.max(y0 + 1, Math.floor((ty + 1) * th));
      let total = 0;
      for (let y = y0; y < y1 && y < h; y++) {
        for (let x = x0; x < x1 && x < w; x++) {
          hist[Math.min(bins - 1, Math.floor(L[y * w + x] * bins))]++;
          total++;
        }
      }
      const clip = Math.max(1, total / bins * (1 + Math.max(0, threshold)));
      let excess = 0;
      for (let b = 0; b < bins; b++) {
        if (hist[b] > clip) {
          excess += hist[b] - clip;
          hist[b] = clip;
        }
      }
      const add = excess / bins;
      let cdf = 0;
      const base = (ty * gx + tx) * bins;
      for (let b = 0; b < bins; b++) {
        cdf += hist[b] + add;
        maps[base + b] = total > 0 ? cdf / total : b / (bins - 1);
      }
    }
  }
  for (let y = 0; y < h; y++) {
    const fy = Math.min(gy - 1, Math.max(0, (y + 0.5) / th - 0.5));
    const y0 = Math.floor(fy);
    const y1 = Math.min(gy - 1, y0 + 1);
    const wy = fy - y0;
    for (let x = 0; x < w; x++) {
      const fx = Math.min(gx - 1, Math.max(0, (x + 0.5) / tw - 0.5));
      const x0 = Math.floor(fx);
      const x1 = Math.min(gx - 1, x0 + 1);
      const wx = fx - x0;
      const b = Math.min(bins - 1, Math.floor(L[y * w + x] * bins));
      const m00 = maps[(y0 * gx + x0) * bins + b];
      const m10 = maps[(y0 * gx + x1) * bins + b];
      const m01 = maps[(y1 * gx + x0) * bins + b];
      const m11 = maps[(y1 * gx + x1) * bins + b];
      const top = m00 + (m10 - m00) * wx;
      const bot = m01 + (m11 - m01) * wx;
      L[y * w + x] = top + (bot - top) * wy;
    }
  }
}

// Aire.clahe (luma) / claheHSL / claheHSV / claheLAB / LUV / Oklab / Oklch / Jzazbz: CLAHE on the lightness channel
function claheIn(img: Img, id: string, threshold: number, gx: number, gy: number, bins: number): Img {
  const n = img.w * img.h;
  const d = img.d;
  const L = new Float32Array(n);
  const A = new Float32Array(n);
  const B = new Float32Array(n);
  const space = id === 'ClaheHSV' ? 1 : (id === 'ClaheHSL' ? 2 : (id === 'ClaheOklab' || id === 'ClaheOklch' ? 4 :
    (id === 'Clahe' ? 0 : 3)));
  for (let i = 0; i < n; i++) {
    const r = d[i * 4];
    const g = d[i * 4 + 1];
    const b = d[i * 4 + 2];
    if (space === 0) {
      const yv = 0.299 * r + 0.587 * g + 0.114 * b;
      L[i] = yv;
      A[i] = b - yv;
      B[i] = r - yv;
    } else if (space === 1 || space === 2) {
      const mx = Math.max(r, g, b);
      const mn = Math.min(r, g, b);
      const dd = mx - mn;
      let hue = 0;
      if (dd > 0) {
        hue = mx === r ? ((g - b) / dd) % 6 : (mx === g ? (b - r) / dd + 2 : (r - g) / dd + 4);
      }
      A[i] = hue;
      if (space === 1) {
        L[i] = mx;
        B[i] = mx > 0 ? dd / mx : 0;
      } else {
        const l = (mx + mn) / 2;
        L[i] = l;
        B[i] = dd === 0 ? 0 : dd / (1 - Math.abs(2 * l - 1));
      }
    } else if (space === 3) {
      const lr = toLin(r);
      const lg = toLin(g);
      const lb = toLin(b);
      const X = (0.4124 * lr + 0.3576 * lg + 0.1805 * lb) / 0.95047;
      const Y = 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
      const Z = (0.0193 * lr + 0.1192 * lg + 0.9505 * lb) / 1.08883;
      const fx = labF(X);
      const fy = labF(Y);
      const fz = labF(Z);
      L[i] = (116 * fy - 16) / 100;
      A[i] = 500 * (fx - fy);
      B[i] = 200 * (fy - fz);
    } else {
      const lr = toLin(r);
      const lg = toLin(g);
      const lb = toLin(b);
      const l = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
      const m = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
      const s = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
      L[i] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
      A[i] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
      B[i] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    }
    L[i] = clamp01(L[i]);
  }
  claheChannel(L, img.w, img.h, gx, gy, bins, threshold);
  for (let i = 0; i < n; i++) {
    let r = 0;
    let g = 0;
    let b = 0;
    if (space === 0) {
      r = L[i] + B[i];
      b = L[i] + A[i];
      g = (L[i] - 0.299 * r - 0.114 * b) / 0.587;
    } else if (space === 1 || space === 2) {
      let c = 0;
      let m = 0;
      if (space === 1) {
        c = L[i] * B[i];
        m = L[i] - c;
      } else {
        c = (1 - Math.abs(2 * L[i] - 1)) * B[i];
        m = L[i] - c / 2;
      }
      const hh = ((A[i] % 6) + 6) % 6;
      const xx = c * (1 - Math.abs(hh % 2 - 1));
      const seg = Math.floor(hh);
      r = seg === 0 || seg === 5 ? c : (seg === 1 || seg === 4 ? xx : 0);
      g = seg === 1 || seg === 2 ? c : (seg === 0 || seg === 3 ? xx : 0);
      b = seg === 3 || seg === 4 ? c : (seg === 2 || seg === 5 ? xx : 0);
      r += m;
      g += m;
      b += m;
    } else if (space === 3) {
      const fy = (L[i] * 100 + 16) / 116;
      const fx = fy + A[i] / 500;
      const fz = fy - B[i] / 200;
      const X = labFi(fx) * 0.95047;
      const Y = labFi(fy);
      const Z = labFi(fz) * 1.08883;
      r = toSrgb(3.2406 * X - 1.5372 * Y - 0.4986 * Z);
      g = toSrgb(-0.9689 * X + 1.8758 * Y + 0.0415 * Z);
      b = toSrgb(0.0557 * X - 0.2040 * Y + 1.0570 * Z);
    } else {
      const l = Math.pow(L[i] + 0.3963377774 * A[i] + 0.2158037573 * B[i], 3);
      const m = Math.pow(L[i] - 0.1055613458 * A[i] - 0.0638541728 * B[i], 3);
      const s = Math.pow(L[i] - 0.0894841775 * A[i] - 1.2914855480 * B[i], 3);
      r = toSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s);
      g = toSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s);
      b = toSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
    }
    d[i * 4] = clamp01(r);
    d[i * 4 + 1] = clamp01(g);
    d[i * 4 + 2] = clamp01(b);
  }
  return img;
}

// solves the 8 unknowns of the homography taking (0,0),(W,0),(0,H),(W,H) to the four source points
function homography(W: number, H: number, src: number[][]): number[] {
  return homographyMap([[0, 0], [W, 0], [0, H], [W, H]], src);
}

// the homography [a..h] taking each dst[k] to src[k]: x = (a u + b v + c) / (g u + h v + 1), y = (d u + e v + f) / (...)
function homographyMap(dst: number[][], src: number[][]): number[] {
  const a: number[][] = [];
  for (let k = 0; k < 4; k++) {
    const u = dst[k][0];
    const v = dst[k][1];
    const x = src[k][0];
    const y = src[k][1];
    a.push([u, v, 1, 0, 0, 0, -u * x, -v * x, x]);
    a.push([0, 0, 0, u, v, 1, -u * y, -v * y, y]);
  }
  for (let c = 0; c < 8; c++) {
    let p = c;
    for (let r = c + 1; r < 8; r++) {
      if (Math.abs(a[r][c]) > Math.abs(a[p][c])) {
        p = r;
      }
    }
    const t = a[c];
    a[c] = a[p];
    a[p] = t;
    const piv = a[c][c] === 0 ? 1e-12 : a[c][c];
    for (let k = c; k < 9; k++) {
      a[c][k] /= piv;
    }
    for (let r = 0; r < 8; r++) {
      if (r !== c) {
        const f = a[r][c];
        for (let k = c; k < 9; k++) {
          a[r][k] -= f * a[c][k];
        }
      }
    }
  }
  return a.map((row: number[]) => row[8]);
}

// AutoStraighten.process(Manual(corners)): the quad warped to a rectangle sized by its longer sides
function cropOrPerspective(img: Img, v: number[]): Img {
  const abs = (v[8] ?? 0) > 0.5;
  const pts: number[][] = [];
  for (let k = 0; k < 4; k++) {
    pts.push(abs ? [v[k * 2], v[k * 2 + 1]] : [v[k * 2] * img.w, v[k * 2 + 1] * img.h]);
  }
  const dist = (p: number[], q: number[]): number => Math.hypot(p[0] - q[0], p[1] - q[1]);
  const W = Math.max(1, Math.round(Math.max(dist(pts[0], pts[1]), dist(pts[2], pts[3]))));
  const H = Math.max(1, Math.round(Math.max(dist(pts[0], pts[2]), dist(pts[1], pts[3]))));
  const m = homography(W, H, pts);
  const res = new Img(W, H);
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const u = x + 0.5;
      const vv = y + 0.5;
      const den = m[6] * u + m[7] * vv + 1;
      const sx = (m[0] * u + m[1] * vv + m[2]) / den - 0.5;
      const sy = (m[3] * u + m[4] * vv + m[5]) / den - 0.5;
      if (sx < -0.5 || sy < -0.5 || sx > img.w - 0.5 || sy > img.h - 0.5) {
        continue;
      }
      sample(img, sx, sy, px);
      const o = (y * W + x) * 4;
      res.d[o] = px[0];
      res.d[o + 1] = px[1];
      res.d[o + 2] = px[2];
      res.d[o + 3] = px[3];
    }
  }
  return res;
}

// JH Labs PerspectiveFilter (setCorners in pixels, TransformFilter: bilinear, EDGE_ZERO). Unclipped, the result is
// the corners' bounding box; clipped, it keeps the picture's size.
function distortPerspective(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  // TL, TR, BL, BR
  const quad: number[][] = [];
  for (let k = 0; k < 4; k++) {
    quad.push([(v[k * 2] ?? 0) * w, (v[k * 2 + 1] ?? 0) * h]);
  }
  const clip = (v[8] ?? 0) > 0.5;
  let ox = 0;
  let oy = 0;
  let ow = w;
  let oh = h;
  if (!clip) {
    const xs = quad.map((p: number[]) => p[0]);
    const ys = quad.map((p: number[]) => p[1]);
    ox = Math.trunc(Math.min(...xs));
    oy = Math.trunc(Math.min(...ys));
    ow = Math.max(1, Math.trunc(Math.max(...xs)) - ox);
    oh = Math.max(1, Math.trunc(Math.max(...ys)) - oy);
  }
  // output (world) point -> picture point
  const m = homographyMap(quad, [[0, 0], [w, 0], [0, h], [w, h]]);
  const res = new Img(ow, oh);
  const d = img.d;
  const px = (xi: number, yi: number, c: number): number =>
    xi < 0 || yi < 0 || xi >= w || yi >= h ? 0 : d[(yi * w + xi) * 4 + c];
  for (let y = 0; y < oh; y++) {
    for (let x = 0; x < ow; x++) {
      const X = x + ox;
      const Y = y + oy;
      const den = m[6] * X + m[7] * Y + 1;
      if (den === 0) {
        continue;
      }
      const fx0 = (m[0] * X + m[1] * Y + m[2]) / den;
      const fy0 = (m[3] * X + m[4] * Y + m[5]) / den;
      const sx = Math.floor(fx0);
      const sy = Math.floor(fy0);
      if (sx < -1 || sy < -1 || sx >= w || sy >= h) {
        continue;
      }
      const fx = fx0 - sx;
      const fy = fy0 - sy;
      const k = (y * ow + x) * 4;
      for (let c = 0; c < 4; c++) {
        const a = px(sx, sy, c) + (px(sx + 1, sy, c) - px(sx, sy, c)) * fx;
        const b = px(sx, sy + 1, c) + (px(sx + 1, sy + 1, c) - px(sx, sy + 1, c)) * fx;
        res.d[k + c] = a + (b - a) * fy;
      }
    }
  }
  return res;
}

// DropShadowFilter: the canvas grows by (blur - offset) / (blur + offset) per side; extractAlpha with a
// BlurMaskFilter(blur, NORMAL) (sigma = blur * 0.57735 + 0.5), tinted SRC_IN with the colour, drawn at the offset,
// then the picture on top
function dropShadow(img: Img, v: number[], scale: number): Img {
  const color = (v[0] ?? 0xFF000000) >>> 0;
  const offX = (v[1] ?? 0) * scale;
  const offY = (v[2] ?? 8) * scale;
  const blur = Math.max(0, (v[3] ?? 18) * scale);
  const padL = Math.ceil(Math.max(0, blur - offX));
  const padT = Math.ceil(Math.max(0, blur - offY));
  const padR = Math.ceil(Math.max(0, blur + offX));
  const padB = Math.ceil(Math.max(0, blur + offY));
  const w = img.w;
  const h = img.h;
  const ow = w + padL + padR;
  const oh = h + padT + padB;
  const sigma = blur > 0 ? blur * 0.57735 + 0.5 : 0;
  const m = blur > 0 ? Math.ceil(3 * sigma) : 0;
  const aw = w + 2 * m;
  const ah = h + 2 * m;
  let alpha = new Float32Array(aw * ah);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      alpha[(y + m) * aw + x + m] = img.d[(y * w + x) * 4 + 3];
    }
  }
  if (m > 0) {
    const k = gaussianKernel(m, sigma);
    const tmp = new Float32Array(aw * ah);
    for (let y = 0; y < ah; y++) {
      for (let x = 0; x < aw; x++) {
        let s = 0;
        for (let j = -m; j <= m; j++) {
          const xx = x + j;
          if (xx >= 0 && xx < aw) {
            s += alpha[y * aw + xx] * k[j + m];
          }
        }
        tmp[y * aw + x] = s;
      }
    }
    const out = new Float32Array(aw * ah);
    for (let y = 0; y < ah; y++) {
      for (let x = 0; x < aw; x++) {
        let s = 0;
        for (let j = -m; j <= m; j++) {
          const yy = y + j;
          if (yy >= 0 && yy < ah) {
            s += tmp[yy * aw + x] * k[j + m];
          }
        }
        out[y * aw + x] = s;
      }
    }
    alpha = out;
  }
  const cr = argbR(color);
  const cg = argbG(color);
  const cb = argbB(color);
  const ca = argbA(color);
  // the shadow's top-left in the output
  const sx0 = Math.round(padL + offX) - m;
  const sy0 = Math.round(padT + offY) - m;
  const res = new Img(ow, oh);
  const d = res.d;
  for (let y = 0; y < oh; y++) {
    for (let x = 0; x < ow; x++) {
      const ax = x - sx0;
      const ay = y - sy0;
      const sa = ax >= 0 && ay >= 0 && ax < aw && ay < ah ? alpha[ay * aw + ax] * ca : 0;
      const ix = x - padL;
      const iy = y - padT;
      const o = (y * ow + x) * 4;
      if (ix >= 0 && iy >= 0 && ix < w && iy < h) {
        const i = (iy * w + ix) * 4;
        const ta = img.d[i + 3];
        const oa = ta + sa * (1 - ta);
        if (oa > 0) {
          d[o] = (img.d[i] * ta + cr * sa * (1 - ta)) / oa;
          d[o + 1] = (img.d[i + 1] * ta + cg * sa * (1 - ta)) / oa;
          d[o + 2] = (img.d[i + 2] * ta + cb * sa * (1 - ta)) / oa;
        }
        d[o + 3] = oa;
      } else {
        d[o] = cr;
        d[o + 1] = cg;
        d[o + 2] = cb;
        d[o + 3] = sa;
      }
    }
  }
  return res;
}

// Aire.zoomBlur(kernelSize = radius * 2 + 1, sigma, centre, strength, angle): a gaussian-weighted blur along the
// angle's line whose length grows with the distance from the centre (checked against the Android app: angle 0
// softens concentric rings left and right only). Aire is a native library outside ./source, so the exact taps may
// differ.
function enhancedZoomBlur(img: Img, v: number[]): Img {
  // taps along a line whose length is relative to the picture, so the same at preview and full size
  const r = Math.max(1, Math.round(v[0] ?? 25));
  const sigma = Math.max(0.1, v[1] ?? 5);
  const cx = (v[2] ?? 0.5) * img.w;
  const cy = (v[3] ?? 0.5) * img.h;
  const strength = v[4] ?? 1;
  const ang = (v[5] ?? 135) * Math.PI / 180;
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const res = new Img(w, h);
  const norm = Math.max(1, Math.hypot(w, h) / 2);
  const ca = Math.cos(ang);
  const sa = Math.sin(ang);
  // the line spans 2 r f px; it's sampled about once per px (at most 2 r + 1 taps), with the gaussian stretched to it
  const kernels: Map<number, number[]> = new Map<number, number[]>();
  const kernelFor = (n: number): number[] => {
    let k = kernels.get(n);
    if (k === undefined) {
      k = [];
      let sum = 0;
      for (let t = -n; t <= n; t++) {
        const u = t * r / n;
        const g = Math.exp(-(u * u) / (2 * sigma * sigma));
        k.push(g);
        sum += g;
      }
      for (let i = 0; i < k.length; i++) {
        k[i] /= sum;
      }
      kernels.set(n, k);
    }
    return k;
  };
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dx = x - cx;
      const dy = y - cy;
      // along the angle's line (as Aire: angle 0 blurs horizontally), the step growing with the distance from the
      // centre and the strength
      const f = strength * Math.hypot(dx, dy) / norm;
      const o = (y * w + x) * 4;
      const n = Math.min(r, Math.ceil(f * r));
      if (n < 1) {
        res.d[o] = d[o];
        res.d[o + 1] = d[o + 1];
        res.d[o + 2] = d[o + 2];
        res.d[o + 3] = d[o + 3];
        continue;
      }
      const k = kernelFor(n);
      const step = f * r / n;
      let s0 = 0;
      let s1 = 0;
      let s2 = 0;
      let s3 = 0;
      for (let t = -n; t <= n; t++) {
        const wt = k[t + n];
        // bilinear, clamped
        const fx = Math.min(w - 1, Math.max(0, x + ca * t * step));
        const fy = Math.min(h - 1, Math.max(0, y + sa * t * step));
        const x0 = Math.floor(fx);
        const y0 = Math.floor(fy);
        const x1 = Math.min(w - 1, x0 + 1);
        const y1 = Math.min(h - 1, y0 + 1);
        const tx = fx - x0;
        const ty = fy - y0;
        const w00 = (1 - tx) * (1 - ty) * wt;
        const w10 = tx * (1 - ty) * wt;
        const w01 = (1 - tx) * ty * wt;
        const w11 = tx * ty * wt;
        const i00 = (y0 * w + x0) * 4;
        const i10 = (y0 * w + x1) * 4;
        const i01 = (y1 * w + x0) * 4;
        const i11 = (y1 * w + x1) * 4;
        const a00 = d[i00 + 3] * w00;
        const a10 = d[i10 + 3] * w10;
        const a01 = d[i01 + 3] * w01;
        const a11 = d[i11 + 3] * w11;
        s0 += d[i00] * a00 + d[i10] * a10 + d[i01] * a01 + d[i11] * a11;
        s1 += d[i00 + 1] * a00 + d[i10 + 1] * a10 + d[i01 + 1] * a01 + d[i11 + 1] * a11;
        s2 += d[i00 + 2] * a00 + d[i10 + 2] * a10 + d[i01 + 2] * a01 + d[i11 + 2] * a11;
        s3 += a00 + a10 + a01 + a11;
      }
      if (s3 > 0) {
        res.d[o] = s0 / s3;
        res.d[o + 1] = s1 / s3;
        res.d[o + 2] = s2 / s3;
      }
      res.d[o + 3] = s3;
    }
  }
  return res;
}

// GPUImageColorBalanceFilter (preserveLuminosity on). ColorBalanceFilter passes highlights = v[0..2],
// midtones = (v[3], v[4], v[6]) (sic), shadows = v[6..8].
function colorBalance(img: Img, v: number[]): Img {
  const hi = [v[0] ?? 0, v[1] ?? 0, v[2] ?? 0];
  const mid = [v[3] ?? 0, v[4] ?? 0, v[6] ?? 0];
  const sh = [v[6] ?? 0, v[7] ?? 0, v[8] ?? 0];
  const a = 0.25;
  const b = 0.333;
  const sc = 0.7;
  const c = (x: number): number => x < 0 ? 0 : (x > 1 ? 1 : x);
  const hue2rgb = (f1: number, f2: number, hh: number): number => {
    let hue = hh;
    if (hue < 0) {
      hue += 1;
    } else if (hue > 1) {
      hue -= 1;
    }
    if (6 * hue < 1) {
      return f1 + (f2 - f1) * 6 * hue;
    }
    if (2 * hue < 1) {
      return f2;
    }
    if (3 * hue < 2) {
      return f1 + (f2 - f1) * (2 / 3 - hue) * 6;
    }
    return f1;
  };
  const d = img.d;
  const n: number[] = [0, 0, 0];
  for (let i = 0; i < d.length; i += 4) {
    for (let k = 0; k < 3; k++) {
      const l = d[i + k];
      const s = sh[k] * (c((l - b) / -a + 0.5) * sc);
      const m = mid[k] * (c((l - b) / a + 0.5) * c((l + b - 1) / -a + 0.5) * sc);
      const hgh = hi[k] * (c((l + b - 1) / a + 0.5) * sc);
      n[k] = c(l + s + m + hgh);
    }
    // RGBToHSL(newColor) with the old colour's lightness
    const mn = Math.min(n[0], n[1], n[2]);
    const mx = Math.max(n[0], n[1], n[2]);
    const delta = mx - mn;
    const l2 = (mx + mn) / 2;
    let hh = 0;
    let ss = 0;
    if (delta !== 0) {
      ss = l2 < 0.5 ? delta / (mx + mn) : delta / (2 - mx - mn);
      const dr = ((mx - n[0]) / 6 + delta / 2) / delta;
      const dg = ((mx - n[1]) / 6 + delta / 2) / delta;
      const db = ((mx - n[2]) / 6 + delta / 2) / delta;
      if (n[0] === mx) {
        hh = db - dg;
      } else if (n[1] === mx) {
        hh = 1 / 3 + dr - db;
      } else {
        hh = 2 / 3 + dg - dr;
      }
      if (hh < 0) {
        hh += 1;
      } else if (hh > 1) {
        hh -= 1;
      }
    }
    const oldL = (Math.max(d[i], d[i + 1], d[i + 2]) + Math.min(d[i], d[i + 1], d[i + 2])) / 2;
    if (ss === 0) {
      d[i] = oldL;
      d[i + 1] = oldL;
      d[i + 2] = oldL;
    } else {
      const f2 = oldL < 0.5 ? oldL * (1 + ss) : (oldL + ss) - ss * oldL;
      const f1 = 2 * oldL - f2;
      d[i] = c(hue2rgb(f1, f2, hh + 1 / 3));
      d[i + 1] = c(hue2rgb(f1, f2, hh));
      d[i + 2] = c(hue2rgb(f1, f2, hh - 1 / 3));
    }
  }
  return img;
}

// GPUImageColorMatrixFilter(1, m) (out = m x rgba, row major) / Aire.colorMatrix (out = m x rgb)
function colorMatrixN(img: Img, m: number[], n: number): Img {
  const d = img.d;
  const p: number[] = [0, 0, 0, 0];
  for (let i = 0; i < d.length; i += 4) {
    p[0] = d[i];
    p[1] = d[i + 1];
    p[2] = d[i + 2];
    p[3] = d[i + 3];
    for (let k = 0; k < n; k++) {
      let s = 0;
      for (let j = 0; j < n; j++) {
        s += (m[k * n + j] ?? 0) * p[j];
      }
      d[i + k] = clamp01(s);
    }
  }
  return img;
}

// JH Labs FlareFilter (centre and radius set in pixels by FlareFilter.kt: radius x max(w, h) / 2)
function flare(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  const radius = Math.round((v[0] ?? 0.3) * Math.max(w, h) / 2);
  const baseAmount = v[1] ?? 1;
  const ringAmount = v[2] ?? 0.2;
  const rayAmount = v[3] ?? 0.1;
  const ringWidth = v[4] ?? 1.6;
  const icx = Math.round((v[5] ?? 0.5) * w);
  const icy = Math.round((v[6] ?? 0.5) * h);
  const color = (v[7] ?? 0xFFFFFFFF) >>> 0;
  const cr = argbR(color);
  const cg = argbG(color);
  const cb = argbB(color);
  const ca = argbA(color);
  const linear = 0.03;
  const gauss = 0.006;
  const mix = 0.5;
  const falloff = 6;
  const d = img.d;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dx = x - icx;
      const dy = y - icy;
      const distance = Math.sqrt(dx * dx + dy * dy);
      let a = Math.exp(-distance * distance * gauss) * mix + Math.exp(-distance * linear) * (1 - mix);
      a *= baseAmount;
      if (distance > radius + ringWidth) {
        a = a + (distance - (radius + ringWidth)) / falloff * (0 - a);
      }
      let ring = 0;
      if (!(distance < radius - ringWidth || distance > radius + ringWidth)) {
        ring = Math.abs(distance - radius) / ringWidth;
        ring = 1 - ring * ring * (3 - 2 * ring);
        ring *= ringAmount;
      }
      a += ring;
      let angle = Math.atan2(dx, dy) + Math.PI;
      const t = angle / Math.PI * 17 + 1 + jhNoise1(angle * 10);
      angle = ((t - Math.floor(t)) - 0.5) * 2;
      angle = Math.pow(Math.abs(angle), 5);
      a += rayAmount * angle / (1 + distance * 0.1);
      a = clamp01(a);
      // ImageMath.mixColors(a, rgb, color) on ARGB: alpha mixes too
      const i = (y * w + x) * 4;
      const sa = d[i + 3];
      const oa = sa + (ca - sa) * a;
      if (oa > 0) {
        d[i] = (d[i] * sa * (1 - a) + cr * ca * a) / oa;
        d[i + 1] = (d[i + 1] * sa * (1 - a) + cg * ca * a) / oa;
        d[i + 2] = (d[i + 2] * sa * (1 - a) + cb * ca * a) / oa;
      }
      d[i + 3] = oa;
    }
  }
  return img;
}

// Aire.glitch (native, outside ./source): the red / blue channels shifted against each other, then random horizontal
// slices of the picture shifted. EnhancedGlitchFilter passes channelsShiftY = corruptionShiftY and corruptionShiftX
// = channelsShiftX (sic), kept here.
function enhancedGlitch(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  const chX = v[0] ?? -0.08;
  const chY = v[5] ?? 0;
  const size = v[2] ?? 0.01;
  const count = Math.max(0, Math.round(v[3] ?? 60));
  const coX = v[0] ?? -0.08;
  const coY = v[5] ?? 0;
  const src = img.d;
  const res = new Img(w, h);
  const d = res.d;
  // only red moves (Android shows cyan / red fringes of a few % at the defaults)
  const sx = Math.round(chX * w / 2);
  const sy = Math.round(chY * h / 2);
  const at = (x: number, y: number): number =>
    (Math.min(h - 1, Math.max(0, y)) * w + Math.min(w - 1, Math.max(0, x))) * 4;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      d[o] = src[at(x + sx, y + sy)];
      d[o + 1] = src[o + 1];
      d[o + 2] = src[o + 2];
      d[o + 3] = src[o + 3];
    }
  }
  // slices: a fixed-seed LCG so the result is stable between previews
  let seed = 0x2545F491;
  const rnd = (): number => {
    seed = (Math.imul(seed, 1103515245) + 12345) >>> 0;
    return (seed >>> 8) / 16777216;
  };
  const copy = new Float32Array(d);
  for (let k = 0; k < count; k++) {
    const y0 = Math.floor(rnd() * h);
    const bh = Math.max(1, Math.round(size * h * (0.5 + rnd())));
    const ox = Math.round(coX * w * (rnd() * 2 - 1));
    const oy = Math.round(coY * h * (rnd() * 2 - 1));
    for (let y = y0; y < Math.min(h, y0 + bh); y++) {
      for (let x = 0; x < w; x++) {
        const o = (y * w + x) * 4;
        const s = at(x - ox, y - oy);
        d[o] = copy[s];
        d[o + 1] = copy[s + 1];
        d[o + 2] = copy[s + 2];
        d[o + 3] = copy[s + 3];
      }
    }
  }
  return res;
}

// JH Labs KaleidoscopeFilter (TransformFilter, EDGE CLAMP, bilinear). KaleidoscopeFilter.kt hands the angles over as
// they are (the slider's degrees go into JH's radian fields), kept here.
function kaleidoscope(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  const angle = v[0] ?? 0;
  const angle2 = v[1] ?? 0;
  const icx = (v[2] ?? 0.5) * w;
  const icy = (v[3] ?? 0.5) * h;
  const sides = Math.round(v[4] ?? 5);
  const radius = v[5] ?? 0;
  const tri = (x: number): number => {
    let r = x - Math.trunc(x);
    if (r < 0) {
      r += 1;
    }
    return 2 * (r < 0.5 ? r : 1 - r);
  };
  const res = new Img(w, h);
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dx = x - icx;
      const dy = y - icy;
      let r = Math.sqrt(dx * dx + dy * dy);
      let theta = Math.atan2(dy, dx) - angle - angle2;
      theta = tri(theta / Math.PI * sides * 0.5);
      if (radius !== 0) {
        const radiusc = radius / Math.cos(theta);
        r = radiusc * tri(r / radiusc);
      }
      theta += angle;
      sample(img, icx + r * Math.cos(theta), icy + r * Math.sin(theta), px);
      const o = (y * w + x) * 4;
      res.d[o] = px[0];
      res.d[o + 1] = px[1];
      res.d[o + 2] = px[2];
      res.d[o + 3] = px[3];
    }
  }
  return res;
}

// TransferFunc (SRGB, REC709, GAMMA2P2, GAMMA2P8): encoded -> linear and back
export function tfDecode(v: number, tf: number): number {
  switch (tf) {
    case 1:
      return v < 0.081 ? v / 4.5 : Math.pow((v + 0.099) / 1.099, 1 / 0.45);
    case 2:
      return Math.pow(v, 2.2);
    case 3:
      return Math.pow(v, 2.8);
    default:
      return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  }
}

export function tfEncode(v: number, tf: number): number {
  const c = v < 0 ? 0 : (v > 1 ? 1 : v);
  switch (tf) {
    case 1:
      return c < 0.018 ? c * 4.5 : 1.099 * Math.pow(c, 0.45) - 0.099;
    case 2:
      return Math.pow(c, 1 / 2.2);
    case 3:
      return Math.pow(c, 1 / 2.8);
    default:
      return c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
  }
}

// Aire.linearGaussianBlur / linearGaussianBoxBlur: a gaussian blur done in linear light (the transfer function
// decodes before and encodes after)
export function linearBlur(img: Img, radius: number, sigma: number, edge: number, tf: number): Img {
  if (radius < 0.5) {
    return img;
  }
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    d[i] = tfDecode(d[i], tf);
    d[i + 1] = tfDecode(d[i + 1], tf);
    d[i + 2] = tfDecode(d[i + 2], tf);
  }
  const res = convolveSeparable(img, gaussianKernel(Math.min(radius, 150), Math.max(0.3, sigma)), edge);
  const o = res.d;
  for (let i = 0; i < o.length; i += 4) {
    o[i] = tfEncode(o[i], tf);
    o[i + 1] = tfEncode(o[i + 1], tf);
    o[i + 2] = tfEncode(o[i + 2], tf);
  }
  return res;
}

// Aire.tiltShift / horizontalTiltShift: a gaussian blur mixed in by the distance (normalised coordinates) from the
// anchor point (radial) or from the line through it at the angle (linear); sharp inside tiltRadius, fully blurred
// at twice it
function tiltShift(img: Img, v: number[], scale: number, linear: boolean): Img {
  const w = img.w;
  const h = img.h;
  const r = Math.round((v[0] ?? 25) * scale);
  const sigma = Math.max(0.3, (v[1] ?? 10) * scale);
  const ax = v[2] ?? 0.5;
  const ay = v[3] ?? 0.5;
  const hole = v[4] ?? 0.2;
  const ang = (v[5] ?? 45) * Math.PI / 180;
  const copy = new Img(w, h, new Float32Array(img.d));
  const blurred = r >= 1 ? convolveSeparable(copy, gaussianKernel(Math.min(r, 150), sigma), 3) : copy;
  const s = Math.sin(ang);
  const c = Math.cos(ang);
  const d = img.d;
  const b = blurred.d;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const u = x / w - ax;
      const vv = y / h - ay;
      // the line runs at the angle counter-clockwise (45 = bottom-left to top-right, as on Android)
      const dist = linear ? Math.abs(u * s + vv * c) : Math.sqrt(u * u + vv * vv);
      let m = hole > 0 ? (dist - hole) / hole : (dist > 0 ? 1 : 0);
      m = m < 0 ? 0 : (m > 1 ? 1 : m);
      m = m * m * (3 - 2 * m);
      const o = (y * w + x) * 4;
      for (let k = 0; k < 4; k++) {
        d[o + k] = d[o + k] + (b[o + k] - d[o + k]) * m;
      }
    }
  }
  return img;
}

// ---- VHS / NTSC (Trickle.ntsc = ntsc-rs, native and outside ./source; this follows ntsc-rs' pipeline: YIQ planes,
// input filters, chroma modulated onto a 4-samples-per-cycle subcarrier, composite noise / sharpening / ringing /
// snow / head switching / tracking noise on the composite signal, demodulation, luma / chroma noise, phase noise and
// error, chroma delay, VHS tape emulation, output chroma lowpass. Values: NtscParams in template order.)

function mulberry(seed: number): () => number {
  let a = seed >>> 0;
  return (): number => {
    a = (a + 0x6D2B79F5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

// 1D value-noise fBm in -1..1 at x (frequency already applied), `detail` octaves
function fbm1(x: number, detail: number, seed: number): number {
  let sum = 0;
  let amp = 1;
  let norm = 0;
  let f = 1;
  const oct = Math.max(1, Math.round(detail));
  for (let o = 0; o < oct; o++) {
    const xx = x * f + o * 31.7;
    const i0 = Math.floor(xx);
    const t = xx - i0;
    const h = (n: number): number => {
      let k = Math.imul(n ^ Math.imul(seed + o * 1013, 0x27d4eb2d), 0x165667b1);
      k ^= k >>> 15;
      k = Math.imul(k, 0x85ebca6b);
      k ^= k >>> 13;
      return ((k >>> 0) / 4294967296) * 2 - 1;
    };
    const s = t * t * (3 - 2 * t);
    sum += (h(i0) + (h(i0 + 1) - h(i0)) * s) * amp;
    norm += amp;
    amp *= 0.5;
    f *= 2;
  }
  return sum / norm;
}

// one-pole lowpass along a row; cutoff in MHz at the 4 x fsc (14.318 MHz) sample rate; `order` passes
function lowpassRow(row: Float32Array, cutoffMHz: number, order: number): void {
  if (cutoffMHz <= 0) {
    return;
  }
  const a = 1 - Math.exp(-2 * Math.PI * cutoffMHz / 14.31818);
  for (let p = 0; p < order; p++) {
    let y = row[0];
    for (let x = 0; x < row.length; x++) {
      y += a * (row[x] - y);
      row[x] = y;
    }
    // backwards too, so the filter doesn't shift the picture
    y = row[row.length - 1];
    for (let x = row.length - 1; x >= 0; x--) {
      y += a * (row[x] - y);
      row[x] = y;
    }
  }
}

function ntsc(img: Img, v: number[]): Img {
  const amount = v[0] ?? 1;
  if (amount <= 0) {
    return img;
  }
  const sfX = Math.max(0.1, v[55] ?? 1);
  const sfY = Math.max(0.1, v[56] ?? 1);
  // scale factors: the effect runs on the picture resized by 1 / factor, then back
  const work = sfX !== 1 || sfY !== 1 ?
    resizeNearestish(img, Math.max(4, Math.round(img.w / sfX)), Math.max(4, Math.round(img.h / sfY))) : img;
  const w = work.w;
  const h = work.h;
  const chromaBleed = (v[1] ?? 1) * amount;
  const tapeWear = (v[2] ?? 1) * amount;
  const noiseAmt = (v[3] ?? 1) * amount;
  const tracking = (v[4] ?? 1) * amount;
  const seed = Math.round(v[5] ?? 0);
  const lumaSmear = (v[6] ?? 0.5) * amount;
  const sharpening = (v[7] ?? 1) * amount;
  const ringingAmt = (v[8] ?? 4) * amount;
  const snowAmt = (v[9] ?? 1) * amount;
  const useField = Math.round(v[10] ?? 4);
  const filterOrder = Math.round(v[11] ?? 1) === 1 ? 3 : 1;
  const lumaIn = Math.round(v[12] ?? 2);
  const chromaIn = Math.round(v[13] ?? 2);
  const demod = Math.round(v[14] ?? 1);
  const phaseShift = Math.round(v[15] ?? 2);
  const phaseOffset = Math.round(v[16] ?? 0);
  const scaleOn = (v[64] ?? 1) > 0.5;
  const sH = scaleOn ? Math.max(0.1, v[53] ?? 1) : 1;
  const sV = scaleOn ? Math.max(0.1, v[54] ?? 1) : 1;
  const rnd = mulberry(seed * 7919 + 17);
  // YIQ planes
  const Y = new Float32Array(w * h);
  const I = new Float32Array(w * h);
  const Q = new Float32Array(w * h);
  const d = work.d;
  for (let p = 0; p < w * h; p++) {
    const r = d[p * 4];
    const g = d[p * 4 + 1];
    const b = d[p * 4 + 2];
    Y[p] = 0.299 * r + 0.587 * g + 0.114 * b;
    I[p] = 0.5959 * r - 0.2746 * g - 0.3213 * b;
    Q[p] = 0.2115 * r - 0.5227 * g + 0.3112 * b;
  }
  // which rows are processed (fields); the others are filled from their neighbours at the end
  const rowOn = (y: number): boolean => {
    switch (useField) {
      case 1:
      case 0:
        return y % 2 === 0;
      case 2:
        return y % 2 === 1;
      default:
        return true;
    }
  };
  const row = new Float32Array(w);
  const rowI = new Float32Array(w);
  const rowQ = new Float32Array(w);
  const comp = new Float32Array(w * h);
  const prevComp = new Float32Array(w);
  const lineShift = phaseShift; // quarter cycles per line
  const hsOn = (v[57] ?? 1) > 0.5;
  const tnOn = (v[58] ?? 1) > 0.5;
  const cnOn = (v[59] ?? 1) > 0.5;
  const ringOn = (v[60] ?? 1) > 0.5;
  const lnOn = (v[61] ?? 1) > 0.5;
  const chnOn = (v[62] ?? 1) > 0.5;
  const vhsOn = (v[63] ?? 1) > 0.5;
  const hsHeight = Math.round((v[17] ?? 8) * Math.max(tracking, tapeWear * 0.7) * sV);
  const hsOffset = Math.round((v[18] ?? 3) * tracking * sV);
  const hsShift = (v[19] ?? 72) * Math.max(tracking, tapeWear * 0.7) * sH;
  const hsMid = v[20] ?? 0.95;
  const hsJitter = (v[21] ?? 0.03) * tracking;
  const tnHeight = Math.round((v[22] ?? 12) * tracking * sV);
  const tnWave = (v[23] ?? 15) * tracking * sH;
  const tnSnow = (v[24] ?? 0.025) * tracking;
  const tnAniso = v[25] ?? 0.25;
  const tnNoise = (v[26] ?? 0.25) * tracking;
  const cnFreq = v[27] ?? 0.5;
  const cnInt = (v[28] ?? 0.05) * noiseAmt;
  const cnDetail = v[29] ?? 1;
  const ringFreq = v[30] ?? 0.45;
  const ringPower = v[31] ?? 4;
  const lnFreq = v[32] ?? 0.5;
  const lnInt = (v[33] ?? 0.01) * noiseAmt;
  const lnDetail = v[34] ?? 1;
  const chnFreq = v[35] ?? 0.05;
  const chnInt = (v[36] ?? 0.1) * chromaBleed;
  const chnDetail = v[37] ?? 2;
  const snowInt = (v[38] ?? 0.00025) * snowAmt;
  const snowAniso = v[39] ?? 0.5;
  const phaseNoise = (v[40] ?? 0.001) * chromaBleed;
  const phaseError = (v[41] ?? 0) * chromaBleed;
  const delayH = (v[42] ?? 0) * chromaBleed * sH;
  const delayV = Math.round((v[43] ?? 0) * chromaBleed * sV);
  const tape = (v[2] ?? 1) * amount > 0.03 ? Math.round(v[44] ?? 2) : 0;
  const chromaLoss = (v[45] ?? 0.000025) * tapeWear;
  const vhsSharpen = (v[46] ?? 0.25) * amount;
  const vhsSharpenFreq = v[47] ?? 1;
  const edgeInt = (v[48] ?? 0.5) * tapeWear * sH;
  const edgeSpeed = v[49] ?? 4;
  const edgeFreq = v[50] ?? 0.05;
  const edgeDetail = v[51] ?? 2;
  const chromaOut = Math.round(v[52] ?? 2);
  const midLine = Math.round(h * (hsMid + (rnd() * 2 - 1) * hsJitter * 0.05));
  for (let y = 0; y < h; y++) {
    if (!rowOn(y)) {
      continue;
    }
    const base = y * w;
    for (let x = 0; x < w; x++) {
      row[x] = Y[base + x];
      rowI[x] = I[base + x];
      rowQ[x] = Q[base + x];
    }
    // input luma filter: box (4 samples) or notch at the subcarrier
    if (lumaIn === 1 || lumaIn === 2) {
      const src = row.slice(0);
      for (let x = 0; x < w; x++) {
        const at = (k: number): number => src[Math.min(w - 1, Math.max(0, k))];
        row[x] = lumaIn === 1 ? (at(x - 1) + at(x) + at(x + 1) + at(x + 2)) / 4 :
          0.5 * at(x) + 0.25 * (at(x - 2) + at(x + 2));
      }
    }
    // chroma lowpass in: light 2.6 MHz both, full 1.3 / 0.6 MHz
    if (chromaIn === 1) {
      lowpassRow(rowI, 2.6, filterOrder);
      lowpassRow(rowQ, 2.6, filterOrder);
    } else if (chromaIn === 2) {
      lowpassRow(rowI, 1.3, filterOrder);
      lowpassRow(rowQ, 0.6, filterOrder);
    }
    // luma smear
    if (lumaSmear > 0) {
      lowpassRow(row, 4.2 / (1 + lumaSmear * 2), 1);
    }
    // modulate: composite = Y + [I, Q, -I, -Q][phase]
    const ph0 = (y * lineShift + phaseOffset) & 3;
    for (let x = 0; x < w; x++) {
      const ph = (x + ph0) & 3;
      const c = ph === 0 ? rowI[x] : (ph === 1 ? rowQ[x] : (ph === 2 ? -rowI[x] : -rowQ[x]));
      row[x] += c;
    }
    // composite sharpening (preemphasis)
    if (sharpening > 0) {
      const lp = row.slice(0);
      lowpassRow(lp, 1.5, 1);
      for (let x = 0; x < w; x++) {
        row[x] += (row[x] - lp[x]) * sharpening * 0.5;
      }
    }
    // composite noise
    if (cnOn && cnInt > 0) {
      for (let x = 0; x < w; x++) {
        row[x] += fbm1(x * cnFreq / sH + y * 101.3, cnDetail, seed + 1) * cnInt;
      }
    }
    // ringing: a decaying oscillation after edges
    if (ringOn && ringingAmt > 0) {
      const src = row.slice(0);
      const decay = Math.exp(-1 / Math.max(0.5, ringPower));
      let osc = 0;
      let vel = 0;
      const omega = 2 * Math.PI * Math.max(0.01, ringFreq) / 4 / sH;
      for (let x = 1; x < w; x++) {
        const edge = src[x] - src[x - 1];
        vel = vel * decay - osc * omega * omega + edge;
        osc = osc * decay + vel;
        row[x] += osc * ringingAmt * 0.01;
      }
    }
    // snow: bright streaks with a random length
    if (snowInt > 0) {
      for (let x = 0; x < w; x++) {
        if (rnd() < snowInt) {
          const len = Math.max(1, Math.round(-Math.log(1 - rnd() + 1e-9) * (1 + snowAniso * 10) * sH));
          const amp = rnd() * 0.75 + 0.25;
          for (let k = 0; k < len && x + k < w; k++) {
            row[x + k] += amp * (1 - k / len);
          }
        }
      }
    }
    // head switching: the bottom lines shift sideways (more towards the bottom), the mid line jumps
    if (hsOn && hsHeight > 0) {
      const start = h - hsHeight - hsOffset;
      if (y >= start && y < h - hsOffset) {
        const t = (y - start) / Math.max(1, hsHeight);
        const sh = Math.round(hsShift * t * t * (w / 720));
        const src = row.slice(0);
        for (let x = 0; x < w; x++) {
          row[x] = src[Math.min(w - 1, Math.max(0, x - sh))];
        }
      } else if (y === midLine && hsShift !== 0) {
        const src = row.slice(0);
        const sh = Math.round(hsShift * 0.25 * (w / 720));
        for (let x = 0; x < w; x++) {
          row[x] = src[Math.min(w - 1, Math.max(0, x - sh))];
        }
      }
    }
    // tracking noise at the bottom: waves, snow and noise
    if (tnOn && tnHeight > 0 && y >= h - tnHeight) {
      const t = (y - (h - tnHeight)) / tnHeight;
      const sh = Math.round(fbm1(y * 0.5, 2, seed + 7) * tnWave * t * (w / 720));
      const src = row.slice(0);
      for (let x = 0; x < w; x++) {
        row[x] = src[Math.min(w - 1, Math.max(0, x - sh))] + (rnd() * 2 - 1) * tnNoise * t * 0.25;
        if (rnd() < tnSnow * t * (1 - tnAniso * 0.5)) {
          row[x] += rnd();
        }
      }
    }
    // demodulate: the chroma estimate = composite - luma estimate (box / notch / 1-line / 2-line comb)
    const lumaEst = new Float32Array(w);
    for (let x = 0; x < w; x++) {
      const at = (k: number): number => row[Math.min(w - 1, Math.max(0, k))];
      if (demod === 0) {
        lumaEst[x] = (at(x - 1) + at(x) + at(x + 1) + at(x + 2)) / 4;
      } else if (demod === 1 || y === 0) {
        lumaEst[x] = 0.5 * at(x) + 0.25 * (at(x - 2) + at(x + 2));
      } else {
        lumaEst[x] = demod === 2 ? (row[x] + prevComp[x]) / 2 : 0.5 * row[x] + 0.5 * prevComp[x];
      }
    }
    for (let x = 0; x < w; x++) {
      prevComp[x] = row[x];
      const c = row[x] - lumaEst[x];
      const ph = (x + ph0) & 3;
      rowI[x] = ph === 0 ? c : (ph === 2 ? -c : 0);
      rowQ[x] = ph === 1 ? c : (ph === 3 ? -c : 0);
      row[x] = lumaEst[x];
    }
    // the demodulated samples are every other one: box over 4 x 2
    const sI = rowI.slice(0);
    const sQ = rowQ.slice(0);
    for (let x = 0; x < w; x++) {
      let a = 0;
      let bq = 0;
      for (let k = -1; k <= 2; k++) {
        const xx = Math.min(w - 1, Math.max(0, x + k));
        a += sI[xx];
        bq += sQ[xx];
      }
      rowI[x] = a / 2;
      rowQ[x] = bq / 2;
    }
    // luma / chroma noise
    if (lnOn && lnInt > 0) {
      for (let x = 0; x < w; x++) {
        row[x] += fbm1(x * lnFreq / sH + y * 57.1, lnDetail, seed + 3) * lnInt;
      }
    }
    if (chnOn && chnInt > 0) {
      for (let x = 0; x < w; x++) {
        rowI[x] += fbm1(x * chnFreq / sH + y * 13.7, chnDetail, seed + 5) * chnInt;
        rowQ[x] += fbm1(x * chnFreq / sH + y * 13.7, chnDetail, seed + 11) * chnInt;
      }
    }
    // chroma phase noise (per line) and error (constant)
    const angle = (phaseError + (rnd() * 2 - 1) * phaseNoise) * Math.PI * 2;
    if (angle !== 0) {
      const ca = Math.cos(angle);
      const sa = Math.sin(angle);
      for (let x = 0; x < w; x++) {
        const ii = rowI[x];
        const qq = rowQ[x];
        rowI[x] = ii * ca - qq * sa;
        rowQ[x] = ii * sa + qq * ca;
      }
    }
    // VHS: tape speed bandwidths, sharpening, edge wave, chroma loss
    if (vhsOn) {
      if (tape > 0) {
        const lumaCut = tape === 1 ? 2.4 : (tape === 2 ? 1.9 : 1.4);
        const chromaCut = tape === 1 ? 0.32 : (tape === 2 ? 0.3 : 0.28);
        lowpassRow(row, lumaCut / sH, 1);
        lowpassRow(rowI, chromaCut / sH, 1);
        lowpassRow(rowQ, chromaCut / sH, 1);
        const cd = Math.round((tape === 1 ? 9 : (tape === 2 ? 12 : 14)) * sH);
        const ci = rowI.slice(0);
        const cq = rowQ.slice(0);
        for (let x = 0; x < w; x++) {
          const xx = Math.max(0, x - cd);
          rowI[x] = ci[xx];
          rowQ[x] = cq[xx];
        }
      }
      if (vhsSharpen > 0) {
        const lp = row.slice(0);
        lowpassRow(lp, Math.max(0.1, 1.5 * vhsSharpenFreq / sH), 1);
        for (let x = 0; x < w; x++) {
          row[x] += (row[x] - lp[x]) * vhsSharpen * 2;
        }
      }
      if (edgeInt > 0) {
        const sh = fbm1(y * edgeFreq / sV + edgeSpeed * 0.1, edgeDetail, seed + 13) * edgeInt * 4;
        const iy = Math.floor(sh);
        const fr = sh - iy;
        const a = row.slice(0);
        const ai = rowI.slice(0);
        const aq = rowQ.slice(0);
        for (let x = 0; x < w; x++) {
          const x0 = Math.min(w - 1, Math.max(0, x - iy));
          const x1 = Math.min(w - 1, Math.max(0, x - iy - 1));
          row[x] = a[x0] + (a[x1] - a[x0]) * fr;
          rowI[x] = ai[x0] + (ai[x1] - ai[x0]) * fr;
          rowQ[x] = aq[x0] + (aq[x1] - aq[x0]) * fr;
        }
      }
      if (chromaLoss > 0 && rnd() < chromaLoss * 1000) {
        rowI.fill(0);
        rowQ.fill(0);
      }
    }
    // chroma delay (horizontal)
    if (delayH !== 0) {
      const ci = rowI.slice(0);
      const cq = rowQ.slice(0);
      for (let x = 0; x < w; x++) {
        const sx = Math.min(w - 1, Math.max(0, Math.round(x - delayH)));
        rowI[x] = ci[sx];
        rowQ[x] = cq[sx];
      }
    }
    // chroma lowpass out
    if (chromaOut === 1) {
      lowpassRow(rowI, 2.6, filterOrder);
      lowpassRow(rowQ, 2.6, filterOrder);
    } else if (chromaOut === 2) {
      lowpassRow(rowI, 1.3, filterOrder);
      lowpassRow(rowQ, 0.6, filterOrder);
    }
    for (let x = 0; x < w; x++) {
      comp[base + x] = row[x];
      I[base + x] = rowI[x];
      Q[base + x] = rowQ[x];
    }
  }
  // fill the rows of the other field
  for (let y = 0; y < h; y++) {
    if (rowOn(y)) {
      continue;
    }
    const a = y > 0 ? y - 1 : y + 1;
    const b = y + 1 < h ? y + 1 : a;
    for (let x = 0; x < w; x++) {
      comp[y * w + x] = (comp[a * w + x] + comp[b * w + x]) / 2;
      I[y * w + x] = (I[a * w + x] + I[b * w + x]) / 2;
      Q[y * w + x] = (Q[a * w + x] + Q[b * w + x]) / 2;
    }
  }
  const res = new Img(w, h);
  for (let y = 0; y < h; y++) {
    const sy = Math.min(h - 1, Math.max(0, y - delayV));
    for (let x = 0; x < w; x++) {
      const p = y * w + x;
      const q = sy * w + x;
      const yy = comp[p];
      const ii = I[q];
      const qq = Q[q];
      res.d[p * 4] = clamp01(yy + 0.956 * ii + 0.619 * qq);
      res.d[p * 4 + 1] = clamp01(yy - 0.272 * ii - 0.647 * qq);
      res.d[p * 4 + 2] = clamp01(yy - 1.106 * ii + 1.703 * qq);
      res.d[p * 4 + 3] = d[p * 4 + 3];
    }
  }
  return work === img ? res : resizeNearestish(res, img.w, img.h);
}

// JH Labs PinchFilter ("whirl and pinch"; PinchFilter.kt: angle in degrees -> radians, radius x max(w, h) / 2),
// TransformFilter EDGE_ZERO
function pinch(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  const angle = (v[0] ?? 15) * Math.PI / 180;
  const icx = (v[1] ?? 0.5) * w;
  const icy = (v[2] ?? 0.5) * h;
  const radius = (v[3] ?? 1) * Math.max(w, h) / 2;
  const amount = v[4] ?? 0.5;
  const r2 = radius * radius;
  return transformPx(img, (x: number, y: number, out: number[]) => {
    let dx = x - icx;
    let dy = y - icy;
    const dist = dx * dx + dy * dy;
    if (dist > r2 || dist === 0) {
      out[0] = x;
      out[1] = y;
      return;
    }
    const d = Math.sqrt(dist / r2);
    const t = Math.pow(Math.sin(Math.PI * 0.5 * d), -amount);
    dx *= t;
    dy *= t;
    const e = 1 - d;
    const a = angle * e * e;
    const s = Math.sin(a);
    const c = Math.cos(a);
    out[0] = icx + c * dx - s * dy;
    out[1] = icy + s * dx + c * dy;
  });
}

// JH Labs StampFilter: GaussianFilter(radius), then smoothStep(lower, upper, (r + g + b) / 3) mixes the second
// colour (black) into the first (white). RubberStampFilter.kt: radius x max(w, h) / 64.
function rubberStamp(img: Img, v: number[]): Img {
  const threshold = v[0] ?? 0.3;
  const softness = v[1] ?? 0.1;
  const radius = Math.trunc((v[2] ?? 0.05) * Math.max(img.w, img.h) / 64);
  const white = (v[3] ?? 0xFF3FA08F) >>> 0;
  const black = (v[4] ?? 0xFF003027) >>> 0;
  const src = radius >= 1 ? convolveSeparable(img, gaussianKernel(radius, radius / 3), 0) : img;
  const lower = 255 * (threshold - softness * 0.5);
  const upper = 255 * (threshold + softness * 0.5);
  const d = src.d;
  const res = new Img(img.w, img.h);
  for (let i = 0; i < d.length; i += 4) {
    const l = Math.trunc((Math.round(d[i] * 255) + Math.round(d[i + 1] * 255) + Math.round(d[i + 2] * 255)) / 3);
    let f = l < lower ? 0 : (l >= upper ? 1 : (l - lower) / (upper - lower));
    if (f > 0 && f < 1) {
      f = f * f * (3 - 2 * f);
    }
    // mixColors(f, black, white) on ARGB
    const ba = argbA(black);
    const wa = argbA(white);
    const a = ba + (wa - ba) * f;
    res.d[i + 3] = a;
    if (a > 0) {
      res.d[i] = (argbR(black) * ba + (argbR(white) * wa - argbR(black) * ba) * f) / a;
      res.d[i + 1] = (argbG(black) * ba + (argbG(white) * wa - argbG(black) * ba) * f) / a;
      res.d[i + 2] = (argbB(black) * ba + (argbB(white) * wa - argbB(black) * ba) * f) / a;
    }
  }
  return res;
}

// SeamCarvingFilter: SeamCarver.carve to the size (0 x 0 = unchanged), the mask (aux: [w, h] + BGRA) protects or,
// with useMaskAsRemoval, is removed first
function seamCarving(img: Img, v: number[], scale: number, aux?: ArrayBuffer): Img {
  const tw = Math.round(v[0] ?? 0);
  const th = Math.round(v[1] ?? 0);
  if (tw <= 0 && th <= 0) {
    return img;
  }
  let mask: Uint8Array | undefined = undefined;
  if (aux !== undefined && aux.byteLength >= 8) {
    const head = new DataView(aux, 0, 8);
    const mw = head.getInt32(0, true);
    const mh = head.getInt32(4, true);
    if (mw === img.w && mh === img.h) {
      const px = new Uint8Array(aux, 8);
      mask = new Uint8Array(mw * mh);
      for (let i = 0; i < mask.length; i++) {
        const g = 0.299 * px[i * 4 + 2] + 0.587 * px[i * 4 + 1] + 0.114 * px[i * 4];
        mask[i] = Math.round(g) > 0 && px[i * 4 + 3] > 0 ? 1 : 0;
      }
    }
  }
  const targetW = Math.max(1, Math.round(tw * scale));
  const targetH = Math.max(1, Math.round(th * scale));
  const backward = (v[2] ?? 0) > 0.5;
  const removal = (v[3] ?? 0) > 0.5;
  // the native port (OpenCV-like speed); the ArkTS one only if the module isn't there
  try {
    const src = img.d.buffer.slice(img.d.byteOffset, img.d.byteOffset + img.d.byteLength) as ArrayBuffer;
    const mb = mask !== undefined ? mask.buffer.slice(0) as ArrayBuffer : undefined;
    const res = native.seamCarve(src, img.w, img.h, targetW, targetH, mb, backward, removal);
    if (res !== undefined && res.byteLength >= 8) {
      const dims = new Int32Array(res, 0, 2);
      return new Img(dims[0], dims[1], new Float32Array(res.slice(8)));
    }
  } catch (e) {
  }
  const r = seamCarve(new SeamImage(img.w, img.h, img.d), targetW, targetH, mask, backward, removal);
  return new Img(r.w, r.h, r.d);
}

// G'MIC displacement: offsets from the map luminance (0.5 = none) times strength x size; interpolation nearest /
// linear / cubic; boundary transparent / clamp / wrap / mirror
function displace(img: Img, v: number[], aux: ArrayBuffer): Img {
  const head = new DataView(aux, 0, 8);
  const mw = head.getInt32(0, true);
  const mh = head.getInt32(4, true);
  const map = new Uint8Array(aux, 8);
  const hasV = map.length >= mw * mh * 8;
  const w = img.w;
  const h = img.h;
  const sx = v[3] ?? 0.1;
  const sy = v[4] ?? 0.1;
  const interp = Math.round(v[5] ?? 1);
  const boundary = Math.round(v[6] ?? 1);
  const d = img.d;
  const res = new Img(w, h);
  const lumAt = (off: number, i: number): number =>
    (0.2126 * map[off + i * 4 + 2] + 0.7152 * map[off + i * 4 + 1] + 0.0722 * map[off + i * 4]) / 255;
  const mode = boundary === 2 ? 1 : (boundary === 3 ? 2 : 0);
  const pix = (xi: number, yi: number, c: number): number => {
    if (boundary === 0 && (xi < 0 || yi < 0 || xi >= w || yi >= h)) {
      return 0;
    }
    return d[(edgeIndex(yi, h, mode) * w + edgeIndex(xi, w, mode)) * 4 + c];
  };
  const cubicW = (t: number): number[] => {
    const t2 = t * t;
    const t3 = t2 * t;
    return [-0.5 * t3 + t2 - 0.5 * t, 1.5 * t3 - 2.5 * t2 + 1, -1.5 * t3 + 2 * t2 + 0.5 * t, 0.5 * t3 - 0.5 * t2];
  };
  for (let y = 0; y < h; y++) {
    const my = Math.min(mh - 1, Math.floor(y * mh / h));
    for (let x = 0; x < w; x++) {
      const mx = Math.min(mw - 1, Math.floor(x * mw / w));
      const mi = my * mw + mx;
      const hv = lumAt(0, mi);
      const vv = hasV ? lumAt(mw * mh * 4, mi) : hv;
      const fx = x + (hv - 0.5) * 2 * sx * w;
      const fy = y + (vv - 0.5) * 2 * sy * h;
      const o = (y * w + x) * 4;
      if (interp === 0) {
        const xi = Math.round(fx);
        const yi = Math.round(fy);
        for (let c = 0; c < 4; c++) {
          res.d[o + c] = pix(xi, yi, c);
        }
      } else if (interp === 1) {
        const x0 = Math.floor(fx);
        const y0 = Math.floor(fy);
        const tx = fx - x0;
        const ty = fy - y0;
        for (let c = 0; c < 4; c++) {
          const a = pix(x0, y0, c) + (pix(x0 + 1, y0, c) - pix(x0, y0, c)) * tx;
          const b = pix(x0, y0 + 1, c) + (pix(x0 + 1, y0 + 1, c) - pix(x0, y0 + 1, c)) * tx;
          res.d[o + c] = a + (b - a) * ty;
        }
      } else {
        const x0 = Math.floor(fx);
        const y0 = Math.floor(fy);
        const wxs = cubicW(fx - x0);
        const wys = cubicW(fy - y0);
        for (let c = 0; c < 4; c++) {
          let s = 0;
          for (let j = 0; j < 4; j++) {
            let row = 0;
            for (let i = 0; i < 4; i++) {
              row += pix(x0 - 1 + i, y0 - 1 + j, c) * wxs[i];
            }
            s += row * wys[j];
          }
          res.d[o + c] = clamp01(s);
        }
      }
    }
  }
  return res;
}

export function imgToBgra(img: Img, premul: boolean): ArrayBuffer {
  const out = new Uint8Array(img.w * img.h * 4);
  const d = img.d;
  for (let i = 0; i < out.length; i += 4) {
    const a = clamp01(d[i + 3]);
    const k = premul ? a : 1;
    out[i] = Math.round(clamp01(d[i + 2]) * k * 255);
    out[i + 1] = Math.round(clamp01(d[i + 1]) * k * 255);
    out[i + 2] = Math.round(clamp01(d[i]) * k * 255);
    out[i + 3] = Math.round(a * 255);
  }
  return out.buffer;
}
