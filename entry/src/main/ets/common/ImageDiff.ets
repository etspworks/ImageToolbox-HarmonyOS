// Port of lib/opencv-tools ImageDiffTool.highlightDifferences (OpenCV Mat code rewritten on Float32Arrays):
// the second image is resized to fit the first one and padded with zeros at the end, all 4 channels take part,
// Gaussian windows are 11 x 11 with sigma 1.5 (BORDER_REFLECT_101), threshold 0..100.
import { image } from '@kit.ImageKit';

export const COMPARISON_TYPES: string[] = ['SSIM', 'AE', 'MAE', 'NCC', 'PSNR', 'RMSE'];

const SSIM_C1 = 6.5025;
const SSIM_C2 = 58.5225;
const EPSILON = 1e-6;
const SIGMA = 1.5;

export class DiffResult {
  score: number = 0;
  pixels: ArrayBuffer = new ArrayBuffer(0);
  width: number = 0;
  height: number = 0;
}

function gaussianKernel(size: number): Float32Array {
  const k = new Float32Array(size);
  const c = (size - 1) / 2;
  let sum = 0;
  for (let i = 0; i < size; i++) {
    const x = i - c;
    k[i] = Math.exp(-(x * x) / (2 * SIGMA * SIGMA));
    sum += k[i];
  }
  for (let i = 0; i < size; i++) {
    k[i] /= sum;
  }
  return k;
}

function reflect101(i: number, n: number): number {
  if (n === 1) {
    return 0;
  }
  let p = i;
  while (p < 0 || p >= n) {
    p = p < 0 ? -p : 2 * n - 2 - p;
  }
  return p;
}

function oddAtMost(v: number): number {
  const c = Math.min(11, Math.max(1, v));
  return c % 2 === 0 ? Math.max(1, c - 1) : c;
}

// separable Gaussian blur of a single-channel map
function blur(src: Float32Array, w: number, h: number): Float32Array {
  const kx = gaussianKernel(oddAtMost(w));
  const ky = gaussianKernel(oddAtMost(h));
  const rx = (kx.length - 1) / 2;
  const ry = (ky.length - 1) / 2;
  const kxl = kx.length;
  const kyl = ky.length;
  // border columns / rows go through reflect101 tables, the interior is read directly
  const bx = new Int32Array(w * kxl);
  for (let x = 0; x < w; x++) {
    for (let t = 0; t < kxl; t++) {
      bx[x * kxl + t] = reflect101(x + t - rx, w);
    }
  }
  const tmp = new Float32Array(w * h);
  for (let y = 0; y < h; y++) {
    const row = y * w;
    for (let x = 0; x < w; x++) {
      let s = 0;
      if (x >= rx && x < w - rx) {
        const base = row + x - rx;
        for (let t = 0; t < kxl; t++) {
          s += src[base + t] * kx[t];
        }
      } else {
        const o = x * kxl;
        for (let t = 0; t < kxl; t++) {
          s += src[row + bx[o + t]] * kx[t];
        }
      }
      tmp[row + x] = s;
    }
  }
  const out = new Float32Array(w * h);
  // vertical pass row by row: out[y] = sum_t ky[t] * tmp[reflect(y + t - ry)]
  for (let y = 0; y < h; y++) {
    const orow = y * w;
    for (let t = 0; t < kyl; t++) {
      const sy = reflect101(y + t - ry, h) * w;
      const kt = ky[t];
      for (let x = 0; x < w; x++) {
        out[orow + x] += tmp[sy + x] * kt;
      }
    }
  }
  return out;
}

function channel(px: Uint8Array, n: number, c: number): Float32Array {
  const res = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    res[i] = px[i * 4 + c];
  }
  return res;
}

function mean(a: Float32Array): number {
  let s = 0;
  for (let i = 0; i < a.length; i++) {
    s += a[i];
  }
  return a.length > 0 ? s / a.length : 0;
}

function ssimMap(a: Float32Array, b: Float32Array, w: number, h: number): Float32Array {
  const n = w * h;
  const aa = new Float32Array(n);
  const bb = new Float32Array(n);
  const ab = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    aa[i] = a[i] * a[i];
    bb[i] = b[i] * b[i];
    ab[i] = a[i] * b[i];
  }
  const ma = blur(a, w, h);
  const mb = blur(b, w, h);
  const va = blur(aa, w, h);
  const vb = blur(bb, w, h);
  const cov = blur(ab, w, h);
  const res = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const ma2 = ma[i] * ma[i];
    const mb2 = mb[i] * mb[i];
    const mab = ma[i] * mb[i];
    const sa = Math.max(0, va[i] - ma2);
    const sb = Math.max(0, vb[i] - mb2);
    const sab = cov[i] - mab;
    const num = (2 * mab + SSIM_C1) * (2 * sab + SSIM_C2);
    const den = (ma2 + mb2 + SSIM_C1) * (sa + sb + SSIM_C2) + EPSILON;
    res[i] = Math.min(1, Math.max(0, num / den));
  }
  return res;
}

function localNccMap(a: Float32Array, b: Float32Array, w: number, h: number): Float32Array {
  const n = w * h;
  const aa = new Float32Array(n);
  const bb = new Float32Array(n);
  const ab = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    aa[i] = a[i] * a[i];
    bb[i] = b[i] * b[i];
    ab[i] = a[i] * b[i];
  }
  const ma = blur(a, w, h);
  const mb = blur(b, w, h);
  const va = blur(aa, w, h);
  const vb = blur(bb, w, h);
  const cov = blur(ab, w, h);
  const res = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const sa = Math.max(0, va[i] - ma[i] * ma[i]);
    const sb = Math.max(0, vb[i] - mb[i] * mb[i]);
    const c = cov[i] - ma[i] * mb[i];
    const den = Math.sqrt(Math.max(0, sa * sb));
    let v: number;
    if (den <= EPSILON) {
      // flat windows: similarity of the local means
      v = Math.min(1, Math.max(0, 1 - Math.abs(ma[i] - mb[i]) / 255));
    } else {
      v = c / (den + EPSILON);
    }
    res[i] = Math.min(1, Math.max(-1, v));
  }
  return res;
}

function globalNcc(a: Float32Array, b: Float32Array): number {
  const ma = mean(a);
  const mb = mean(b);
  let num = 0;
  let ea = 0;
  let eb = 0;
  let mse = 0;
  for (let i = 0; i < a.length; i++) {
    const da = a[i] - ma;
    const db = b[i] - mb;
    num += da * db;
    ea += da * da;
    eb += db * db;
    mse += (a[i] - b[i]) * (a[i] - b[i]);
  }
  const den = Math.sqrt(Math.max(0, ea) * Math.max(0, eb));
  if (den <= EPSILON) {
    return mse / Math.max(1, a.length) <= EPSILON ? 1 : 0;
  }
  return Math.min(1, Math.max(-1, num / den));
}

export class ChannelMap {
  map: ArrayBuffer = new ArrayBuffer(0);
  score: number = 0;
}

// SSIM / NCC map + per-channel score of one RGBA channel (run per channel in parallel)
export function channelMap(first: Uint8Array, second: Uint8Array, w: number, h: number, c: number,
  type: string): ChannelMap {
  const n = w * h;
  const a = channel(first, n, c);
  const b = channel(second, n, c);
  const map = type === 'SSIM' ? ssimMap(a, b, w, h) : localNccMap(a, b, w, h);
  const res = new ChannelMap();
  res.score = type === 'SSIM' ? mean(map) : globalNcc(a, b);
  const buf = new ArrayBuffer(n * 4);
  new Float32Array(buf).set(map);
  res.map = buf;
  return res;
}

// minimum over the channel maps -> mask -> highlight (SSIM / NCC)
export function combineMaps(first: Uint8Array, maps: Float32Array[], scores: number[], w: number, h: number,
  type: string, color: number, threshold: number, bgra: boolean): DiffResult {
  const n = w * h;
  const tolerance = Math.min(100, Math.max(0, threshold));
  const minimum = type === 'SSIM' ? 1 - tolerance / 100 : 1 - 2 * tolerance / 100;
  const outBuffer = new ArrayBuffer(n * 4);
  const out = new Uint8Array(outBuffer);
  out.set(first.subarray(0, n * 4));
  const ca = (color >>> 24) & 255;
  const cr = (color >>> 16) & 255;
  const cg = (color >>> 8) & 255;
  const cb = color & 255;
  for (let i = 0; i < n; i++) {
    let m = maps[0][i];
    for (let k = 1; k < maps.length; k++) {
      m = Math.min(m, maps[k][i]);
    }
    if (m < minimum) {
      const o = i * 4;
      out[o] = bgra ? cb : cr;
      out[o + 1] = cg;
      out[o + 2] = bgra ? cr : cb;
      out[o + 3] = ca;
    }
  }
  let total = 0;
  for (const s of scores) {
    total += s;
  }
  const res = new DiffResult();
  res.score = type === 'SSIM' ? Math.min(1, Math.max(0, total / scores.length)) :
    Math.min(1, Math.max(-1, total / scores.length));
  res.pixels = outBuffer;
  res.width = w;
  res.height = h;
  return res;
}

// first / second: 4 bytes per pixel in the same channel order; color = ARGB of the highlight; bgra tells the
// layout of the buffers
export function highlightDifferences(first: Uint8Array, second: Uint8Array, w: number, h: number, type: string,
  color: number, threshold: number, bgra: boolean): DiffResult {
  const n = w * h;
  const tolerance = Math.min(100, Math.max(0, threshold));
  const pixelThreshold = tolerance * 255 / 100;
  const mask = new Uint8Array(n);
  let score = 0;
  if (type === 'AE' || type === 'MAE' || type === 'RMSE' || type === 'PSNR') {
    const perPixel = new Float32Array(n);
    let sum = 0;
    for (let i = 0; i < n; i++) {
      const o = i * 4;
      if (type === 'AE') {
        let m = 0;
        for (let c = 0; c < 4; c++) {
          m = Math.max(m, Math.abs(first[o + c] - second[o + c]));
        }
        perPixel[i] = m;
      } else if (type === 'MAE') {
        let s = 0;
        for (let c = 0; c < 4; c++) {
          s += Math.abs(first[o + c] - second[o + c]);
        }
        perPixel[i] = s / 4;
      } else {
        let s = 0;
        for (let c = 0; c < 4; c++) {
          const d = first[o + c] - second[o + c];
          s += d * d;
        }
        perPixel[i] = s / 4;
      }
      sum += perPixel[i];
    }
    if (type === 'AE') {
      for (let i = 0; i < n; i++) {
        if (perPixel[i] > pixelThreshold) {
          mask[i] = 1;
          score++;
        }
      }
    } else if (type === 'MAE') {
      score = sum / n;
      for (let i = 0; i < n; i++) {
        mask[i] = perPixel[i] > pixelThreshold ? 1 : 0;
      }
    } else if (type === 'RMSE') {
      score = Math.sqrt(Math.max(0, sum / n));
      for (let i = 0; i < n; i++) {
        mask[i] = Math.sqrt(perPixel[i]) > pixelThreshold ? 1 : 0;
      }
    } else {
      const mse = Math.max(0, sum / n);
      score = mse <= EPSILON ? Number.POSITIVE_INFINITY : 10 * Math.log10(255 * 255 / mse);
      const local = blur(perPixel, w, h);
      for (let i = 0; i < n; i++) {
        mask[i] = Math.sqrt(Math.max(0, local[i])) > pixelThreshold ? 1 : 0;
      }
    }
  } else {
    const minimum = type === 'SSIM' ? 1 - tolerance / 100 : 1 - 2 * tolerance / 100;
    const weakest = new Float32Array(n).fill(type === 'SSIM' ? 1 : 1);
    let total = 0;
    for (let c = 0; c < 4; c++) {
      const a = channel(first, n, c);
      const b = channel(second, n, c);
      const map = type === 'SSIM' ? ssimMap(a, b, w, h) : localNccMap(a, b, w, h);
      total += type === 'SSIM' ? mean(map) : globalNcc(a, b);
      for (let i = 0; i < n; i++) {
        weakest[i] = c === 0 ? map[i] : Math.min(weakest[i], map[i]);
      }
    }
    score = type === 'SSIM' ? Math.min(1, Math.max(0, total / 4)) : Math.min(1, Math.max(-1, total / 4));
    for (let i = 0; i < n; i++) {
      mask[i] = weakest[i] < minimum ? 1 : 0;
    }
  }
  const outBuffer = new ArrayBuffer(n * 4);
  const out = new Uint8Array(outBuffer);
  out.set(first.subarray(0, n * 4));
  const a = (color >>> 24) & 255;
  const r = (color >>> 16) & 255;
  const g = (color >>> 8) & 255;
  const b = color & 255;
  for (let i = 0; i < n; i++) {
    if (mask[i] === 1) {
      const o = i * 4;
      out[o] = bgra ? b : r;
      out[o + 1] = g;
      out[o + 2] = bgra ? r : b;
      out[o + 3] = a;
    }
  }
  const res = new DiffResult();
  res.score = score;
  res.pixels = outBuffer;
  res.width = w;
  res.height = h;
  return res;
}

// Mat.resizeAndPad(first size) for the second image, then both as BGRA bytes
export async function pixelsForDiff(first: image.PixelMap, second: image.PixelMap): Promise<Uint8Array[]> {
  const fi = first.getImageInfoSync().size;
  const si = second.getImageInfoSync().size;
  const w = fi.width;
  const h = fi.height;
  const a = new Uint8Array(w * h * 4);
  first.readPixelsSync({ pixels: a.buffer, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  const aspect = si.width / si.height;
  let nw = w;
  let nh = h;
  if (aspect > w / h) {
    nh = Math.max(1, Math.trunc(w / aspect));
  } else {
    nw = Math.max(1, Math.trunc(h * aspect));
  }
  const sb = new ArrayBuffer(si.width * si.height * 4);
  second.readPixelsSync({ pixels: sb, offset: 0, stride: si.width * 4,
    region: { size: { width: si.width, height: si.height }, x: 0, y: 0 } });
  const copy = await image.createPixelMap(sb, {
    size: { width: si.width, height: si.height }, srcPixelFormat: image.PixelMapFormat.BGRA_8888,
    pixelFormat: image.PixelMapFormat.BGRA_8888, editable: true
  });
  await copy.scale(nw / si.width, nh / si.height);
  const ri = copy.getImageInfoSync().size;
  const rw = Math.min(w, ri.width);
  const rh = Math.min(h, ri.height);
  const rb = new Uint8Array(ri.width * ri.height * 4);
  copy.readPixelsSync({ pixels: rb.buffer, offset: 0, stride: ri.width * 4,
    region: { size: { width: ri.width, height: ri.height }, x: 0, y: 0 } });
  copy.release();
  const b = new Uint8Array(w * h * 4);
  for (let y = 0; y < rh; y++) {
    b.set(rb.subarray(y * ri.width * 4, y * ri.width * 4 + rw * 4), y * w * 4);
  }
  return [a, b];
}
