// Filter catalogue, continued: OpenCV colour maps, Aire morphology / histogram equalisation / edge kernels, OpenCV
// Canny and a set of JH Labs filters (High Pass, Offset, Polar, Ripple, Twirl, Diffuse, Dissolve, Levels, Equalize,
// Weave, Color Halftone, Pointillize), re-implemented from the published algorithms (the libraries are not in
// ./source). Same contract as FilterKernels.applyFilter: straight RGBA floats 0..1, `scale` = this image's width / the
// original width. applyMore returns undefined for other ids.
import native from 'libitbnative.so';
import { Img } from './FilterKernels';
import { crystallize } from './FilterExtra';

function c01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

function smoothStep(a: number, b: number, x: number): number {
  if (x < a) {
    return 0;
  }
  if (x >= b) {
    return 1;
  }
  const t = (x - a) / (b - a);
  return t * t * (3 - 2 * t);
}

function jmod(a: number, b: number): number {
  const n = Math.trunc(a / b);
  const r = a - n * b;
  return r < 0 ? r + b : r;
}

function reflect101(i: number, n: number): number {
  if (n === 1) {
    return 0;
  }
  while (i < 0 || i >= n) {
    if (i < 0) {
      i = -i;
    }
    if (i >= n) {
      i = 2 * n - 2 - i;
    }
  }
  return i;
}

// a deterministic java.util.Random (48-bit LCG) for the JH filters that seed with 0
class JRandom {
  private hi: number;
  private lo: number;

  // seed: 0 .. 2^24 - 1; the scrambled seed (seed ^ 0x5DEECE66D) kept as two 24-bit halves
  constructor(seed: number) {
    this.hi = 0x5DE;
    this.lo = (0xECE66D ^ (seed & 0xFFFFFF)) >>> 0;
  }

  private next(bits: number): number {
    // seed = seed * 0x5DEECE66D + 0xB mod 2^48 with 24-bit limbs
    const aHi = 0x5DE;
    const aLo = 0xECE66D;
    const lo = this.lo * aLo + 0xB;
    const loCarry = Math.floor(lo / 0x1000000);
    const newLo = lo - loCarry * 0x1000000;
    const hi = (this.hi * aLo + this.lo * aHi + loCarry) % 0x1000000;
    this.hi = hi;
    this.lo = newLo;
    // the top `bits` of the 48-bit seed
    const top = this.hi * 0x1000000 + this.lo;
    return Math.floor(top / Math.pow(2, 48 - bits));
  }

  nextFloat(): number {
    return this.next(24) / 16777216;
  }
}

// ------------------------------------------------------------------------------------------ colour maps

function lerpStops(stops: number[][], x: number, out: number[]): void {
  for (let i = 1; i < stops.length; i++) {
    if (x <= stops[i][0] || i === stops.length - 1) {
      const a = stops[i - 1];
      const b = stops[i];
      const t = b[0] > a[0] ? c01((x - a[0]) / (b[0] - a[0])) : 0;
      out[0] = a[1] + (b[1] - a[1]) * t;
      out[1] = a[2] + (b[2] - a[2]) * t;
      out[2] = a[3] + (b[3] - a[3]) * t;
      return;
    }
  }
}

function poly6(c: number[][], x: number, out: number[]): void {
  for (let ch = 0; ch < 3; ch++) {
    let v = c[6][ch];
    for (let k = 5; k >= 0; k--) {
      v = v * x + c[k][ch];
    }
    out[ch] = c01(v);
  }
}

const VIRIDIS: number[][] = [[0.2777273272234177, 0.005407344544966578, 0.3340998053353061],
  [0.1050930431085774, 1.404613529898575, 1.384590162594685],
  [-0.3308618287255563, 0.214847559468213, 0.09509516302823659],
  [-4.634230498983486, -5.799100973351585, -19.33244095627987],
  [6.228269936347081, 14.17993336680509, 56.69055260068105],
  [4.776384997670288, -13.74514537774601, -65.35303263337234],
  [-5.435455855934631, 4.645852612178535, 26.3124352495832]];
const PLASMA: number[][] = [[0.05873234392399702, 0.02333670892565664, 0.5433401826748754],
  [2.176514634195958, 0.2383834171260182, 0.7539604599784036],
  [-2.689460476458034, -7.455851135738909, 3.110799939717086],
  [6.130348345893603, 42.3461881477227, -28.51885465332158],
  [-11.10743619062271, -82.66631109428045, 60.13984767418263],
  [10.02306557647065, 71.41361770095349, -54.07218655560067],
  [-3.658713842777788, -22.93153465461149, 18.19190778539828]];
const MAGMA: number[][] = [[-0.002136485053939582, -0.000749655052795221, -0.005386127855323933],
  [0.2516605407371642, 0.6775232436837668, 2.494026599312351],
  [8.353717279216625, -3.577719514958484, 0.3144679030132573],
  [-27.66873308576866, 14.26473078096533, -13.64921318813922],
  [52.17613981234068, -27.94360607168351, 12.94416944238394],
  [-50.76852536473588, 29.04658282127291, 4.23415299384598],
  [18.65570506591883, -11.48977351997711, -5.601961508734096]];
const INFERNO: number[][] = [[0.0002189403691192265, 0.001651004631001012, -0.01948089843709184],
  [0.1065134194856116, 0.5639564367884091, 3.932712388889277],
  [11.60249308247187, -3.972853965665698, -15.9423941062914],
  [-41.70399613139459, 17.43639888205313, 44.35414519872813],
  [77.162935699427, -33.40235894210092, -81.80730925738993],
  [-71.31942824499214, 32.62606426397723, 73.20951985803202],
  [25.13112622477341, -12.24266895238567, -23.07032500287172]];
const PARULA: number[][] = [[0, 0.2081, 0.1663, 0.5292], [0.125, 0.0265, 0.3829, 0.8810], [0.25, 0.0780, 0.5208, 0.8286],
  [0.375, 0.0592, 0.6309, 0.7524], [0.5, 0.2081, 0.7108, 0.6086], [0.625, 0.4935, 0.7505, 0.4396],
  [0.75, 0.7867, 0.7300, 0.3157], [0.875, 0.9932, 0.7461, 0.2369], [1, 0.9763, 0.9831, 0.0538]];
const CIVIDIS: number[][] = [[0, 0, 0.1262, 0.3015], [0.25, 0.2627, 0.3101, 0.4238], [0.5, 0.4874, 0.4826, 0.4711],
  [0.75, 0.7374, 0.6795, 0.4228], [1, 0.9932, 0.9062, 0.1439]];
const TWILIGHT: number[][] = [[0, 0.8858, 0.8500, 0.8880], [0.125, 0.6265, 0.7031, 0.7932],
  [0.25, 0.3789, 0.4987, 0.7414], [0.375, 0.3615, 0.2680, 0.6159], [0.5, 0.1882, 0.0712, 0.2313],
  [0.625, 0.4784, 0.1502, 0.2876], [0.75, 0.7016, 0.3756, 0.3071], [0.875, 0.8203, 0.6389, 0.5788],
  [1, 0.8858, 0.8500, 0.8880]];
const DEEP_GREEN: number[][] = [[0, 0.01, 0.08, 0.05], [0.3, 0.0, 0.35, 0.25], [0.55, 0.05, 0.55, 0.35],
  [0.8, 0.35, 0.78, 0.6], [1, 0.75, 0.95, 0.85]];

function hsvRgb(h: number, out: number[]): void {
  const hh = (h - Math.floor(h)) * 6;
  const i = Math.floor(hh);
  const f = hh - i;
  const q = 1 - f;
  switch (i % 6) {
    case 0: out[0] = 1; out[1] = f; out[2] = 0; break;
    case 1: out[0] = q; out[1] = 1; out[2] = 0; break;
    case 2: out[0] = 0; out[1] = 1; out[2] = f; break;
    case 3: out[0] = 0; out[1] = q; out[2] = 1; break;
    case 4: out[0] = f; out[1] = 0; out[2] = 1; break;
    default: out[0] = 1; out[1] = 0; out[2] = q; break;
  }
}

function hot(x: number, out: number[]): void {
  out[0] = c01(x / 0.375);
  out[1] = c01((x - 0.375) / 0.375);
  out[2] = c01((x - 0.75) / 0.25);
}

// ColorMapType entries (MATLAB / matplotlib / OpenCV definitions)
function colorMapAt(name: string, x: number, o: number[]): void {
  switch (name) {
    case 'Autumn': o[0] = 1; o[1] = x; o[2] = 0; break;
    case 'Bone': {
      hot(x, o);
      const r = o[2];
      const g = o[1];
      const b = o[0];
      o[0] = (7 * x + r) / 8;
      o[1] = (7 * x + g) / 8;
      o[2] = (7 * x + b) / 8;
      break;
    }
    case 'Jet':
      o[0] = c01(1.5 - Math.abs(4 * x - 3));
      o[1] = c01(1.5 - Math.abs(4 * x - 2));
      o[2] = c01(1.5 - Math.abs(4 * x - 1));
      break;
    case 'Winter': o[0] = 0; o[1] = x; o[2] = 1 - 0.5 * x; break;
    case 'Rainbow': hsvRgb(x * 0.78, o); break;
    case 'Ocean': o[0] = c01((x - 2 / 3) * 3); o[1] = c01((x - 1 / 3) * 1.5); o[2] = x; break;
    case 'Summer': o[0] = x; o[1] = 0.5 + 0.5 * x; o[2] = 0.4; break;
    case 'Spring': o[0] = 1; o[1] = x; o[2] = 1 - x; break;
    case 'CoolVariant': o[0] = x; o[1] = 1 - x; o[2] = 1; break;
    case 'Hsv': hsvRgb(x, o); break;
    case 'Pink': {
      hot(x, o);
      o[0] = Math.sqrt((2 * x + o[0]) / 3);
      o[1] = Math.sqrt((2 * x + o[1]) / 3);
      o[2] = Math.sqrt((2 * x + o[2]) / 3);
      break;
    }
    case 'Hot': hot(x, o); break;
    case 'Parula': lerpStops(PARULA, x, o); break;
    case 'Magma': poly6(MAGMA, x, o); break;
    case 'Inferno': poly6(INFERNO, x, o); break;
    case 'Plasma': poly6(PLASMA, x, o); break;
    case 'Viridis': poly6(VIRIDIS, x, o); break;
    case 'Cividis': lerpStops(CIVIDIS, x, o); break;
    case 'Twilight': lerpStops(TWILIGHT, x, o); break;
    case 'TwilightShifted': lerpStops(TWILIGHT, jmod(1 - x + 0.5, 1), o); break;
    case 'Turbo':
      o[0] = c01(0.13572138 + x * (4.61539260 + x * (-42.66032258 + x * (132.13108234 + x * (-152.94239396 +
        x * 59.28637943)))));
      o[1] = c01(0.09140261 + x * (2.19418839 + x * (4.84296658 + x * (-14.18503333 + x * (4.27729857 +
        x * 2.82956604)))));
      o[2] = c01(0.10667330 + x * (12.64194608 + x * (-60.58204836 + x * (110.36276771 + x * (-89.90310912 +
        x * 27.34824973)))));
      break;
    default: lerpStops(DEEP_GREEN, x, o); break;
  }
}

export const COLOR_MAP_IDS: string[] = ['Autumn', 'Bone', 'Jet', 'Winter', 'Rainbow', 'Ocean', 'Summer', 'Spring',
  'CoolVariant', 'Hsv', 'Pink', 'Hot', 'Parula', 'Magma', 'Inferno', 'Plasma', 'Viridis', 'Cividis', 'Twilight',
  'TwilightShifted', 'Turbo', 'DeepGreen'];

// ColorMap.apply: the grey value (OpenCV weights, 8 bits) looked up in the 256-entry map
function colorMap(img: Img, name: string): Img {
  const lut = new Float32Array(768);
  const o: number[] = [0, 0, 0];
  for (let i = 0; i < 256; i++) {
    colorMapAt(name, i / 255, o);
    lut[i * 3] = o[0];
    lut[i * 3 + 1] = o[1];
    lut[i * 3 + 2] = o[2];
  }
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const g = Math.round(c01(d[i] * 0.299 + d[i + 1] * 0.587 + d[i + 2] * 0.114) * 255) * 3;
    d[i] = lut[g];
    d[i + 1] = lut[g + 1];
    d[i + 2] = lut[g + 2];
  }
  return img;
}

// ------------------------------------------------------------------------------------------ native kernels

function nativeOp(img: Img, name: string, params: number[]): Img {
  try {
    const src = img.d.buffer.slice(img.d.byteOffset, img.d.byteOffset + img.d.byteLength) as ArrayBuffer;
    const res = native.imageOp(name, src, img.w, img.h, params);
    if (res !== undefined && res.byteLength === img.d.byteLength) {
      return new Img(img.w, img.h, new Float32Array(res));
    }
  } catch (e) {
    // the module is missing: leave the image as it is
  }
  return img;
}

const MORPH_OPS: string[] = ['Dilation', 'Erode', 'Opening', 'Closing', 'TopHat', 'BlackHat', 'MorphologicalGradient'];

// ------------------------------------------------------------------------------------------ helpers

function bilinear(img: Img, x: number, y: number, clamp: boolean, out: number[]): void {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const fx = x - x0;
  const fy = y - y0;
  out[0] = 0;
  out[1] = 0;
  out[2] = 0;
  out[3] = 0;
  const add = (xx: number, yy: number, wt: number): void => {
    if (wt === 0) {
      return;
    }
    if (xx < 0 || yy < 0 || xx >= w || yy >= h) {
      if (!clamp) {
        return;
      }
      xx = xx < 0 ? 0 : (xx >= w ? w - 1 : xx);
      yy = yy < 0 ? 0 : (yy >= h ? h - 1 : yy);
    }
    const i = (yy * w + xx) * 4;
    out[0] += d[i] * wt;
    out[1] += d[i + 1] * wt;
    out[2] += d[i + 2] * wt;
    out[3] += d[i + 3] * wt;
  };
  add(x0, y0, (1 - fx) * (1 - fy));
  add(x0 + 1, y0, fx * (1 - fy));
  add(x0, y0 + 1, (1 - fx) * fy);
  add(x0 + 1, y0 + 1, fx * fy);
}

// JH TransformFilter: every output pixel samples the source at transformInverse(x, y)
function warp(img: Img, clamp: boolean, inv: (x: number, y: number, o: number[]) => void): Img {
  const out = new Img(img.w, img.h);
  const pt: number[] = [0, 0];
  const px: number[] = [0, 0, 0, 0];
  let o = 0;
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      inv(x, y, pt);
      bilinear(img, pt[0], pt[1], clamp, px);
      out.d[o] = px[0];
      out.d[o + 1] = px[1];
      out.d[o + 2] = px[2];
      out.d[o + 3] = px[3];
      o += 4;
    }
  }
  return out;
}

// JH GaussianFilter.makeKernel + two convolveAndTranspose passes (CLAMP_EDGES), alpha included
function jhGaussian(img: Img, radius: number): Img {
  if (radius <= 0) {
    return new Img(img.w, img.h, img.d.slice());
  }
  const r = Math.ceil(radius);
  const rows = r * 2 + 1;
  const kernel = new Float32Array(rows);
  const sigma = radius / 3;
  const sigma22 = 2 * sigma * sigma;
  const sqrtSigmaPi2 = Math.sqrt(2 * Math.PI) * sigma;
  const radius2 = radius * radius;
  let total = 0;
  for (let row = -r; row <= r; row++) {
    const distance = row * row;
    kernel[row + r] = distance > radius2 ? 0 : Math.exp(-distance / sigma22) / sqrtSigmaPi2;
    total += kernel[row + r];
  }
  for (let i = 0; i < rows; i++) {
    kernel[i] /= total;
  }
  const pass = (src: Float32Array, w: number, h: number): Float32Array => {
    // convolve rows of src (w x h) and write transposed (h x w)
    const dst = new Float32Array(src.length);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let a = 0;
        let rr = 0;
        let g = 0;
        let b = 0;
        for (let k = -r; k <= r; k++) {
          const f = kernel[k + r];
          if (f === 0) {
            continue;
          }
          let ix = x + k;
          ix = ix < 0 ? 0 : (ix >= w ? w - 1 : ix);
          const i = (y * w + ix) * 4;
          rr += src[i] * f;
          g += src[i + 1] * f;
          b += src[i + 2] * f;
          a += src[i + 3] * f;
        }
        const o = (x * h + y) * 4;
        dst[o] = rr;
        dst[o + 1] = g;
        dst[o + 2] = b;
        dst[o + 3] = a;
      }
    }
    return dst;
  };
  const t = pass(img.d, img.w, img.h);
  return new Img(img.w, img.h, pass(t, img.h, img.w));
}

// a 3x3 kernel per RGB channel (REFLECT_101), alpha kept
function kernel3(img: Img, k: number[], post: (v: number) => number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        let s = 0;
        for (let j = -1; j <= 1; j++) {
          const yy = reflect101(y + j, h);
          for (let i = -1; i <= 1; i++) {
            const kv = k[(j + 1) * 3 + i + 1];
            if (kv !== 0) {
              s += d[(yy * w + reflect101(x + i, w)) * 4 + c] * kv;
            }
          }
        }
        out.d[o + c] = post(s);
      }
      out.d[o + 3] = d[o + 3];
    }
  }
  return out;
}

function sobel(img: Img): Img {
  const gx = kernel3(img, [-1, 0, 1, -2, 0, 2, -1, 0, 1], (v: number) => v);
  const gy = kernel3(img, [-1, -2, -1, 0, 0, 0, 1, 2, 1], (v: number) => v);
  const out = new Img(img.w, img.h);
  for (let i = 0; i < out.d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      out.d[i + c] = c01(Math.sqrt(gx.d[i + c] * gx.d[i + c] + gy.d[i + c] * gy.d[i + c]));
    }
    out.d[i + 3] = img.d[i + 3];
  }
  return out;
}

// ------------------------------------------------------------------------------------------ histograms

function rgbToHsv(r: number, g: number, b: number, o: number[]): void {
  const mx = Math.max(r, g, b);
  const mn = Math.min(r, g, b);
  const dd = mx - mn;
  let h = 0;
  if (dd > 0) {
    if (mx === r) {
      h = ((g - b) / dd) % 6;
    } else if (mx === g) {
      h = (b - r) / dd + 2;
    } else {
      h = (r - g) / dd + 4;
    }
    h /= 6;
    if (h < 0) {
      h += 1;
    }
  }
  o[0] = h;
  o[1] = mx > 0 ? dd / mx : 0;
  o[2] = mx;
}

function hsvToRgb(h: number, s: number, v: number, o: number[]): void {
  hsvRgb(h, o);
  for (let c = 0; c < 3; c++) {
    o[c] = v * (1 - s + s * o[c]);
  }
}

// a cumulative-histogram LUT (bins levels) over the values in [from, to) of `vals`
function equalizeLut(vals: Float32Array, bins: number, from: number, to: number, stride: number,
  pick: (i: number) => boolean): Float32Array {
  const hist = new Float64Array(bins);
  let n = 0;
  for (let i = from; i < to; i += stride) {
    if (!pick(i)) {
      continue;
    }
    hist[Math.min(bins - 1, Math.floor(c01(vals[i]) * bins))]++;
    n++;
  }
  const lut = new Float32Array(bins);
  let acc = 0;
  let first = -1;
  for (let b = 0; b < bins; b++) {
    if (first < 0 && hist[b] > 0) {
      first = b;
    }
  }
  const minCount = first >= 0 ? hist[first] : 0;
  for (let b = 0; b < bins; b++) {
    acc += hist[b];
    lut[b] = n - minCount > 0 ? c01((acc - minCount) / (n - minCount)) : b / Math.max(1, bins - 1);
  }
  return lut;
}

// Aire.equalizeHist (luma, YCbCr) / equalizeHistSquares (each grid tile on its own) / equalizeHistHSV (V, bins)
function equalizeY(img: Img, gx: number, gy: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const n = w * h;
  const y = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    y[i] = d[i * 4] * 0.299 + d[i * 4 + 1] * 0.587 + d[i * 4 + 2] * 0.114;
  }
  const tw = Math.max(1, Math.ceil(w / gx));
  const th = Math.max(1, Math.ceil(h / gy));
  const hist = new Float64Array(256);
  const lut = new Float32Array(256);
  for (let ty = 0; ty < h; ty += th) {
    for (let tx = 0; tx < w; tx += tw) {
      const x1 = Math.min(w, tx + tw);
      const y1 = Math.min(h, ty + th);
      hist.fill(0);
      for (let py = ty; py < y1; py++) {
        for (let px = tx; px < x1; px++) {
          hist[Math.min(255, Math.floor(c01(y[py * w + px]) * 256))]++;
        }
      }
      const cnt = (x1 - tx) * (y1 - ty);
      let first = 0;
      while (first < 255 && hist[first] === 0) {
        first++;
      }
      const minCount = hist[first];
      let acc = 0;
      for (let b = 0; b < 256; b++) {
        acc += hist[b];
        lut[b] = cnt - minCount > 0 ? c01((acc - minCount) / (cnt - minCount)) : b / 255;
      }
      for (let py = ty; py < y1; py++) {
        for (let px = tx; px < x1; px++) {
          const i = py * w + px;
          const ny = lut[Math.min(255, Math.floor(c01(y[i]) * 256))];
          const o = i * 4;
          const cb = -0.168736 * d[o] - 0.331264 * d[o + 1] + 0.5 * d[o + 2];
          const cr = 0.5 * d[o] - 0.418688 * d[o + 1] - 0.081312 * d[o + 2];
          d[o] = c01(ny + 1.402 * cr);
          d[o + 1] = c01(ny - 0.344136 * cb - 0.714136 * cr);
          d[o + 2] = c01(ny + 1.772 * cb);
        }
      }
    }
  }
  return img;
}

function equalizeHsv(img: Img, bins: number): Img {
  const d = img.d;
  const n = img.w * img.h;
  const v = new Float32Array(n);
  const hsv: number[] = [0, 0, 0];
  for (let i = 0; i < n; i++) {
    v[i] = Math.max(d[i * 4], d[i * 4 + 1], d[i * 4 + 2]);
  }
  const b = Math.max(2, Math.round(bins));
  const lut = equalizeLut(v, b, 0, n, 1, () => true);
  const rgb: number[] = [0, 0, 0];
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    rgbToHsv(d[o], d[o + 1], d[o + 2], hsv);
    hsvToRgb(hsv[0], hsv[1], lut[Math.min(b - 1, Math.floor(c01(hsv[2]) * b))], rgb);
    d[o] = rgb[0];
    d[o + 1] = rgb[1];
    d[o + 2] = rgb[2];
  }
  return img;
}

// JH EqualizeFilter: each of R, G, B through its own cumulative histogram
function jhEqualize(img: Img): Img {
  const d = img.d;
  const n = img.w * img.h;
  for (let c = 0; c < 3; c++) {
    const hist = new Float64Array(256);
    for (let i = 0; i < n; i++) {
      hist[Math.round(c01(d[i * 4 + c]) * 255)]++;
    }
    const lut = new Float32Array(256);
    let acc = 0;
    const scale = 255 / n;
    for (let j = 0; j < 256; j++) {
      acc += hist[j];
      lut[j] = Math.round(acc * scale) / 255;
    }
    for (let i = 0; i < n; i++) {
      d[i * 4 + c] = lut[Math.round(c01(d[i * 4 + c]) * 255)];
    }
  }
  return img;
}

// ------------------------------------------------------------------------------------------ JH filters

function highPass(img: Img, radius: number): Img {
  const blur = jhGaussian(img, radius);
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      const b = Math.round(c01(blur.d[i + c]) * 255);
      const o = Math.round(c01(d[i + c]) * 255);
      d[i + c] = Math.trunc((b + 255 - o) / 2) / 255;
    }
  }
  return img;
}

function polar(img: Img, type: number): Img {
  const w = img.w;
  const h = img.h;
  const cx = w / 2;
  const cy = h / 2;
  const radius = Math.max(cy, cx);
  return warp(img, true, (x: number, y: number, o: number[]) => {
    if (type === 0) {
      let theta = 0;
      let r = 0;
      if (x >= cx) {
        if (y > cy) {
          theta = Math.PI - Math.atan((x - cx) / (y - cy));
          r = Math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
        } else if (y < cy) {
          theta = Math.atan((x - cx) / (cy - y));
          r = Math.sqrt((x - cx) * (x - cx) + (cy - y) * (cy - y));
        } else {
          theta = Math.PI / 2;
          r = x - cx;
        }
      } else {
        if (y < cy) {
          theta = 2 * Math.PI - Math.atan((cx - x) / (cy - y));
          r = Math.sqrt((cx - x) * (cx - x) + (cy - y) * (cy - y));
        } else if (y > cy) {
          theta = Math.PI + Math.atan((cx - x) / (y - cy));
          r = Math.sqrt((cx - x) * (cx - x) + (y - cy) * (y - cy));
        } else {
          theta = 1.5 * Math.PI;
          r = cx - x;
        }
      }
      o[0] = (w - 1) - (w - 1) / (2 * Math.PI) * theta;
      o[1] = h * r / radius;
    } else if (type === 1) {
      const theta = x / w * 2 * Math.PI;
      let theta2: number;
      if (theta >= 1.5 * Math.PI) {
        theta2 = 2 * Math.PI - theta;
      } else if (theta >= Math.PI) {
        theta2 = theta - Math.PI;
      } else if (theta >= 0.5 * Math.PI) {
        theta2 = Math.PI - theta;
      } else {
        theta2 = theta;
      }
      const r = radius * (y / h);
      const nx = -r * Math.sin(theta2);
      const ny = r * Math.cos(theta2);
      if (theta >= 1.5 * Math.PI) {
        o[0] = cx - nx;
        o[1] = cy - ny;
      } else if (theta >= Math.PI) {
        o[0] = cx - nx;
        o[1] = cy + ny;
      } else if (theta >= 0.5 * Math.PI) {
        o[0] = cx + nx;
        o[1] = cy + ny;
      } else {
        o[0] = cx + nx;
        o[1] = cy - ny;
      }
    } else {
      const dx = x - cx;
      const dy = y - cy;
      const d2 = dx * dx + dy * dy;
      o[0] = d2 === 0 ? cx : cx + cx * cx * dx / d2;
      o[1] = d2 === 0 ? cy : cy + cy * cy * dy / d2;
    }
  });
}

function twirl(img: Img, v: number[]): Img {
  const angle = (v[0] ?? 45) * Math.PI / 180;
  const icx = img.w * (v[1] ?? 0.5);
  const icy = img.h * (v[2] ?? 0.5);
  let radius = (v[3] ?? 0.5) * (Math.max(img.w, img.h) / 2);
  if (radius === 0) {
    radius = Math.min(icx, icy);
  }
  const r2 = radius * radius;
  return warp(img, true, (x: number, y: number, o: number[]) => {
    const dx = x - icx;
    const dy = y - icy;
    let dist = dx * dx + dy * dy;
    if (dist > r2) {
      o[0] = x;
      o[1] = y;
    } else {
      dist = Math.sqrt(dist);
      const a = Math.atan2(dy, dx) + angle * (radius - dist) / radius;
      o[0] = icx + dist * Math.cos(a);
      o[1] = icy + dist * Math.sin(a);
    }
  });
}

function diffuse(img: Img, scaleV: number, scale: number): Img {
  const s = scaleV * scale;
  const sinT = new Float32Array(256);
  const cosT = new Float32Array(256);
  for (let i = 0; i < 256; i++) {
    const a = 2 * Math.PI * i / 256;
    sinT[i] = s * Math.sin(a);
    cosT[i] = s * Math.cos(a);
  }
  const rnd = new JRandom(7);
  return warp(img, true, (x: number, y: number, o: number[]) => {
    const a = Math.trunc(rnd.nextFloat() * 255);
    const dist = rnd.nextFloat();
    o[0] = x + dist * sinT[a];
    o[1] = y + dist * cosT[a];
  });
}

function dissolve(img: Img, density: number, softness: number): Img {
  const dd = (1 - density) * (1 + softness);
  const minD = dd - softness;
  const maxD = dd;
  const rnd = new JRandom(0);
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const v = rnd.nextFloat();
    d[i + 3] *= smoothStep(minD, maxD, v);
  }
  return img;
}

function levels(img: Img, v: number[]): Img {
  const low = (v[0] ?? 0) * 255;
  let high = (v[1] ?? 1) * 255;
  const lo = v[2] ?? 0;
  const ho = v[3] ?? 1;
  if (low === high) {
    high++;
  }
  const lut = new Float32Array(256);
  for (let j = 0; j < 256; j++) {
    lut[j] = Math.min(255, Math.max(0, Math.trunc(255 * (lo + (ho - lo) * (j - low) / (high - low))))) / 255;
  }
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      d[i + c] = lut[Math.round(c01(d[i + c]) * 255)];
    }
  }
  return img;
}

function weave(img: Img, v: number[], scale: number): Img {
  const xWidth = (v[0] ?? 16) * scale;
  const yWidth = (v[1] ?? 16) * scale;
  const xGap = (v[2] ?? 6) * scale;
  const yGap = (v[3] ?? 6) * scale;
  const matrix = [[0, 1, 0, 1], [1, 0, 1, 0], [0, 1, 0, 1], [1, 0, 1, 0]];
  const w = img.w;
  const d = img.d;
  const mixBlack = (t: number, i: number): void => {
    d[i] *= 1 - t;
    d[i + 1] *= 1 - t;
    d[i + 2] *= 1 - t;
    d[i + 3] = d[i + 3] + (1 - d[i + 3]) * t;
  };
  for (let yy = 0; yy < img.h; yy++) {
    for (let xx = 0; xx < w; xx++) {
      const i = (yy * w + xx) * 4;
      const x = xx + xWidth + xGap / 2;
      const y = yy + yWidth + yGap / 2;
      const nx = jmod(x, xWidth + xGap);
      const ny = jmod(y, yWidth + yGap);
      const ix = Math.trunc(x / (xWidth + xGap));
      const iy = Math.trunc(y / (yWidth + yGap));
      const inX = nx < xWidth;
      const inY = ny < yWidth;
      let cX = smoothStep(xWidth / 2, xWidth / 2 + xGap, Math.abs(xWidth / 2 - nx));
      let cY = smoothStep(yWidth / 2, yWidth / 2 + yGap, Math.abs(yWidth / 2 - ny));
      const m = matrix[iy % 4][ix % 4];
      if (inX) {
        if (!inY) {
          if (m !== matrix[(iy + 1) % 4][ix % 4]) {
            if (m === 0) {
              cY = 1 - cY;
            }
            mixBlack(cY * 0.5, i);
          } else if (m === 0) {
            mixBlack(0.5, i);
          }
        }
      } else if (inY) {
        if (m !== matrix[iy % 4][(ix + 1) % 4]) {
          if (m === 1) {
            cX = 1 - cX;
          }
          mixBlack(cX * 0.5, i);
        } else if (m === 1) {
          mixBlack(0.5, i);
        }
      } else {
        d[i] = 0;
        d[i + 1] = 0;
        d[i + 2] = 0;
        d[i + 3] = 0;
      }
    }
  }
  return img;
}

function colorHalftone(img: Img, v: number[], scale: number): Img {
  const dotRadius = Math.max(0.01, (v[0] ?? 2) * scale);
  const angles = [(v[1] ?? 108) * Math.PI / 180, (v[2] ?? 162) * Math.PI / 180, (v[3] ?? 90) * Math.PI / 180];
  const gridSize = 2 * dotRadius * 1.414;
  const half = gridSize / 2;
  const mx = [0, -1, 1, 0, 0];
  const my = [0, 0, 0, -1, 1];
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Img(w, h);
  for (let i = 0; i < out.d.length; i += 4) {
    out.d[i] = 1;
    out.d[i + 1] = 1;
    out.d[i + 2] = 1;
    out.d[i + 3] = 1;
  }
  for (let ch = 0; ch < 3; ch++) {
    const sin = Math.sin(angles[ch]);
    const cos = Math.cos(angles[ch]);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let tx = x * cos + y * sin;
        let ty = -x * sin + y * cos;
        tx = tx - jmod(tx - half, gridSize) + half;
        ty = ty - jmod(ty - half, gridSize) + half;
        let f = 1;
        for (let k = 0; k < 5; k++) {
          const ttx = tx + mx[k] * gridSize;
          const tty = ty + my[k] * gridSize;
          const ntx = ttx * cos - tty * sin;
          const nty = ttx * sin + tty * cos;
          const nx = Math.min(w - 1, Math.max(0, Math.trunc(ntx)));
          const ny = Math.min(h - 1, Math.max(0, Math.trunc(nty)));
          let l = Math.round(c01(src[(ny * w + nx) * 4 + ch]) * 255) / 255;
          l = 1 - l * l;
          l *= half * 1.414;
          const dx = x - ntx;
          const dy = y - nty;
          const rr = Math.sqrt(dx * dx + dy * dy);
          f = Math.min(f, 1 - smoothStep(rr, rr + 1, l));
        }
        const o = (y * w + x) * 4 + ch;
        out.d[o] = Math.min(out.d[o], Math.trunc(255 * f) / 255);
      }
    }
  }
  return out;
}

// ------------------------------------------------------------------------------------------ dispatcher

export function applyMore(img: Img, id: string, v: number[], scale: number): Img | undefined {
  if (COLOR_MAP_IDS.indexOf(id) >= 0) {
    return colorMap(img, id);
  }
  const morph = MORPH_OPS.indexOf(id);
  if (morph >= 0) {
    const size = Math.max(1, Math.round((v[0] ?? 25) * scale));
    return nativeOp(img, 'morph', [morph, size, (v[1] ?? 1) !== 0 ? 1 : 0]);
  }
  switch (id) {
    case 'Canny':
      return nativeOp(img, 'canny', [v[0] ?? 100, v[1] ?? 200]);
    case 'LaplacianSimple':
      return kernel3(img, [0, 1, 0, 1, -4, 1, 0, 1, 0], (s: number) => c01(Math.abs(s)));
    case 'SobelSimple':
      return sobel(img);
    case 'HighPass':
      return highPass(img, (v[0] ?? 10) * scale);
    case 'Offset': {
      const xo = Math.round((v[0] ?? 0.25) * img.w);
      const yo = Math.round((v[1] ?? 0.25) * img.h);
      const w = img.w;
      const h = img.h;
      const out = new Img(w, h);
      for (let y = 0; y < h; y++) {
        const sy = jmod(y - yo, h);
        for (let x = 0; x < w; x++) {
          const sx = jmod(x - xo, w);
          const s = (sy * w + sx) * 4;
          const o = (y * w + x) * 4;
          out.d[o] = img.d[s];
          out.d[o + 1] = img.d[s + 1];
          out.d[o + 2] = img.d[s + 2];
          out.d[o + 3] = img.d[s + 3];
        }
      }
      return out;
    }
    case 'PolarCoordinates':
      return polar(img, Math.round(v[0] ?? 0));
    case 'Ripple': {
      const xa = (v[0] ?? 5) * scale;
      const xw = Math.max(0.0001, (v[1] ?? 16) * scale);
      const ya = (v[2] ?? 5) * scale;
      const yw = Math.max(0.0001, (v[3] ?? 16) * scale);
      return warp(img, true, (x: number, y: number, o: number[]) => {
        o[0] = x + xa * Math.sin(y / yw);
        o[1] = y + ya * Math.sin(x / xw);
      });
    }
    case 'Twirl':
      return twirl(img, v);
    case 'Diffuse':
      return diffuse(img, v[0] ?? 50, scale);
    case 'Dissolve':
      return dissolve(img, v[0] ?? 0.75, v[1] ?? 0.1);
    case 'Levels':
      return levels(img, v);
    case 'Equalize':
      return jhEqualize(img);
    case 'Weave':
      return weave(img, v, scale);
    case 'ColorHalftone':
      return colorHalftone(img, v, scale);
    case 'Pointillize': {
      const pv = v.slice();
      pv[1] = (pv[1] ?? 32) * scale;
      return crystallize(img, pv, true);
    }
    case 'EqualizeHistogram':
      return equalizeY(img, 1, 1);
    case 'EqualizeHistogramPixelation':
      return equalizeY(img, Math.max(1, Math.round(v[0] ?? 50)), Math.max(1, Math.round(v[1] ?? 50)));
    case 'EqualizeHistogramHSV':
      return equalizeHsv(img, v[0] ?? 128);
    default:
      return undefined;
  }
}
