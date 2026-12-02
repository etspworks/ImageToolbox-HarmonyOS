// Port of feature/multi-frame-fusion data/MultiFrameFusionEngine (OpenCV in the source): alignment to the first
// frame (ORB-like oriented FAST + rotated BRIEF features, Hamming knn matching with Lowe's ratio, RANSAC homography,
// warpPerspective, crop to the common area), exposure fusion (Mertens: contrast / saturation / well-exposedness
// weights blended through Laplacian pyramids), focus stacking (Laplacian sharpness weights), median stack, long
// exposure, light trails and motion trails. Frames are RGB bytes (w * h * 3) of the same size.
import { hilog } from '@kit.PerformanceAnalysisKit';

export const MODE_EXPOSURE = 0;
export const MODE_FOCUS = 1;
export const MODE_MEDIAN = 2;
export const MODE_LONG_EXPOSURE = 3;
export const MODE_LIGHT_TRAILS = 4;
export const MODE_MOTION_TRAILS = 5;

export class FusionParams {
  mode: number = MODE_EXPOSURE;
  alignImages: boolean = true;
  cropToOverlap: boolean = true;
  contrastWeight: number = 1;
  saturationWeight: number = 1;
  exposureWeight: number = 1;
  focusRadius: number = 7;
  focusStrength: number = 2;
  lightTrailThreshold: number = 0.08;
  trailStrength: number = 1;
  trailPersistence: number = 0.7;

  copy(): FusionParams {
    const p = new FusionParams();
    p.mode = this.mode;
    p.alignImages = this.alignImages;
    p.cropToOverlap = this.cropToOverlap;
    p.contrastWeight = this.contrastWeight;
    p.saturationWeight = this.saturationWeight;
    p.exposureWeight = this.exposureWeight;
    p.focusRadius = this.focusRadius;
    p.focusStrength = this.focusStrength;
    p.lightTrailThreshold = this.lightTrailThreshold;
    p.trailStrength = this.trailStrength;
    p.trailPersistence = this.trailPersistence;
    return p;
  }

  key(): string {
    return [this.mode, this.alignImages, this.cropToOverlap, this.contrastWeight, this.saturationWeight,
      this.exposureWeight, this.focusRadius, this.focusStrength, this.lightTrailThreshold, this.trailStrength,
      this.trailPersistence].join('|');
  }

  // FusionParams.normalized
  normalized(): FusionParams {
    const p = this.copy();
    const c = (v: number, lo: number, hi: number): number => Math.max(lo, Math.min(hi, v));
    p.contrastWeight = c(p.contrastWeight, 0, 2);
    p.saturationWeight = c(p.saturationWeight, 0, 2);
    p.exposureWeight = c(p.exposureWeight, 0, 2);
    let r = Math.round(c(p.focusRadius, 1, 21));
    if (r % 2 === 0) {
      r += 1;
    }
    p.focusRadius = Math.min(21, r);
    p.focusStrength = c(p.focusStrength, 1, 6);
    p.lightTrailThreshold = c(p.lightTrailThreshold, 0, 0.5);
    p.trailStrength = c(p.trailStrength, 0, 1);
    p.trailPersistence = c(p.trailPersistence, 0.1, 1);
    return p;
  }
}

export const MIN_IMAGES = 2;
export const MAX_IMAGES = 12;

const MAX_FEATURES = 1800;
const MIN_FEATURE_MATCHES = 12;
const LOWE_RATIO = 0.76;
const RANSAC_THRESHOLD = 3.0;
const MIN_VALID_ALIGNMENT_FRACTION = 0.45;
const MIN_TRANSFORM_SCALE = 0.55;
const MAX_TRANSFORM_SCALE = 1.8;
const MIN_CROP_SIDE = 64;
const MIN_CROP_AREA_FRACTION = 0.25;
const FOCUS_WEIGHT_EPSILON = 0.5;
const MIN_BRIGHTNESS = 1.0;
const MIN_EXPOSURE_SCALE = 0.25;
const MAX_EXPOSURE_SCALE = 4.0;
const LINEAR_GAMMA = 2.2;

export class FusionResult {
  data: ArrayBuffer = new ArrayBuffer(0);
  width: number = 0;
  height: number = 0;
}

class Frame {
  px: Uint8Array;
  w: number;
  h: number;

  constructor(px: Uint8Array, w: number, h: number) {
    this.px = px;
    this.w = w;
    this.h = h;
  }
}

function sat(v: number): number {
  return v <= 0 ? 0 : (v >= 255 ? 255 : Math.round(v));
}

// ---------------------------------------------------------------- features

class Features {
  x: Float64Array;
  y: Float64Array;
  desc: Uint32Array;
  count: number;

  constructor(n: number) {
    this.x = new Float64Array(n);
    this.y = new Float64Array(n);
    this.desc = new Uint32Array(n * 8);
    this.count = n;
  }
}

function toGray(f: Frame): Uint8Array {
  const n = f.w * f.h;
  const g = new Uint8Array(n);
  for (let i = 0; i < n; i++) {
    g[i] = sat(0.299 * f.px[i * 3] + 0.587 * f.px[i * 3 + 1] + 0.114 * f.px[i * 3 + 2]);
  }
  return g;
}

// the BRIEF test pattern: 256 point pairs, Gaussian around the centre (sigma = patch / 5), fixed seed
const PATTERN: Int8Array = makePattern();

function makePattern(): Int8Array {
  const p = new Int8Array(256 * 4);
  let s = 0x2545F491;
  const rnd = (): number => {
    s ^= s << 13;
    s ^= s >>> 17;
    s ^= s << 5;
    return ((s >>> 0) % 1000000) / 1000000;
  };
  const gauss = (): number => {
    const u = Math.max(1e-9, rnd());
    const v = rnd();
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v);
  };
  for (let i = 0; i < 256 * 4; i++) {
    p[i] = Math.max(-13, Math.min(13, Math.round(gauss() * 31 / 5)));
  }
  return p;
}

const FAST_CIRCLE_X: number[] = [0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1];
const FAST_CIRCLE_Y: number[] = [-3, -3, -2, -1, 0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3];

function boxBlur5(g: Uint8Array, w: number, h: number): Uint8Array {
  const tmp = new Float32Array(w * h);
  const out = new Uint8Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let k = -2; k <= 2; k++) {
        const xx = Math.min(w - 1, Math.max(0, x + k));
        s += g[y * w + xx];
      }
      tmp[y * w + x] = s / 5;
    }
  }
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let k = -2; k <= 2; k++) {
        const yy = Math.min(h - 1, Math.max(0, y + k));
        s += tmp[yy * w + x];
      }
      out[y * w + x] = Math.round(s / 5);
    }
  }
  return out;
}

// oriented FAST-9 corners (Harris-ranked, max 1800) with rotated BRIEF descriptors
function extractFeatures(f: Frame): Features | undefined {
  const w = f.w;
  const h = f.h;
  const g = toGray(f);
  const border = 31;
  if (w <= border * 2 || h <= border * 2) {
    return undefined;
  }
  const thr = 20;
  const score = new Float32Array(w * h);
  // the Sobel gradient products (Harris)
  const gxx = new Float32Array(w * h);
  const gyy = new Float32Array(w * h);
  const gxy = new Float32Array(w * h);
  for (let y = 1; y < h - 1; y++) {
    for (let x = 1; x < w - 1; x++) {
      const j = y * w + x;
      const ix = (g[j - w + 1] + 2 * g[j + 1] + g[j + w + 1]) - (g[j - w - 1] + 2 * g[j - 1] + g[j + w - 1]);
      const iy = (g[j + w - 1] + 2 * g[j + w] + g[j + w + 1]) - (g[j - w - 1] + 2 * g[j - w] + g[j - w + 1]);
      gxx[j] = ix * ix;
      gyy[j] = iy * iy;
      gxy[j] = ix * iy;
    }
  }
  const offs: number[] = FAST_CIRCLE_X.map((dx: number, i: number) => FAST_CIRCLE_Y[i] * w + dx);
  const candX: number[] = [];
  const candY: number[] = [];
  for (let y = border; y < h - border; y++) {
    for (let x = border; x < w - border; x++) {
      const i = y * w + x;
      const c = g[i];
      // quick test on 4 compass points
      const p0 = g[i + offs[0]];
      const p8 = g[i + offs[8]];
      const p4 = g[i + offs[4]];
      const p12 = g[i + offs[12]];
      let bright = 0;
      let dark = 0;
      if (p0 > c + thr) {
        bright++;
      } else if (p0 < c - thr) {
        dark++;
      }
      if (p8 > c + thr) {
        bright++;
      } else if (p8 < c - thr) {
        dark++;
      }
      if (p4 > c + thr) {
        bright++;
      } else if (p4 < c - thr) {
        dark++;
      }
      if (p12 > c + thr) {
        bright++;
      } else if (p12 < c - thr) {
        dark++;
      }
      if (bright < 2 && dark < 2) {
        continue;
      }
      // 9 contiguous of 16
      let run = 0;
      let best = 0;
      let type = 0;
      for (let k = 0; k < 25; k++) {
        const v = g[i + offs[k % 16]];
        const t = v > c + thr ? 1 : (v < c - thr ? -1 : 0);
        if (t !== 0 && t === type) {
          run++;
        } else {
          type = t;
          run = t !== 0 ? 1 : 0;
        }
        if (run > best) {
          best = run;
        }
      }
      if (best < 9) {
        continue;
      }
      // Harris response (3x3 Sobel products summed over a 7x7 window)
      let sxx = 0;
      let syy = 0;
      let sxy = 0;
      for (let dy = -3; dy <= 3; dy++) {
        let j = i + dy * w - 3;
        for (let dx = 0; dx < 7; dx++, j++) {
          sxx += gxx[j];
          syy += gyy[j];
          sxy += gxy[j];
        }
      }
      const r = sxx * syy - sxy * sxy - 0.04 * (sxx + syy) * (sxx + syy);
      score[i] = r > 0 ? r : 1e-6;
      candX.push(x);
      candY.push(y);
    }
  }
  // 3x3 non-maximum suppression, then the strongest MAX_FEATURES
  const keep: number[] = [];
  for (let k = 0; k < candX.length; k++) {
    const i = candY[k] * w + candX[k];
    const s = score[i];
    let isMax = true;
    for (let dy = -1; dy <= 1 && isMax; dy++) {
      for (let dx = -1; dx <= 1; dx++) {
        if ((dx !== 0 || dy !== 0) && score[i + dy * w + dx] > s) {
          isMax = false;
          break;
        }
      }
    }
    if (isMax) {
      keep.push(k);
    }
  }
  keep.sort((a: number, b: number) => score[candY[b] * w + candX[b]] - score[candY[a] * w + candX[a]]);
  const n = Math.min(MAX_FEATURES, keep.length);
  if (n === 0) {
    return undefined;
  }
  const smooth = boxBlur5(g, w, h);
  const feats = new Features(n);
  for (let k = 0; k < n; k++) {
    const x = candX[keep[k]];
    const y = candY[keep[k]];
    feats.x[k] = x;
    feats.y[k] = y;
    // orientation by the intensity centroid (radius 15)
    let m10 = 0;
    let m01 = 0;
    for (let dy = -15; dy <= 15; dy++) {
      const rx = Math.floor(Math.sqrt(225 - dy * dy));
      for (let dx = -rx; dx <= rx; dx++) {
        const v = g[(y + dy) * w + x + dx];
        m10 += dx * v;
        m01 += dy * v;
      }
    }
    const a = Math.atan2(m01, m10);
    const ca = Math.cos(a);
    const sa = Math.sin(a);
    for (let b = 0; b < 256; b++) {
      const x1 = PATTERN[b * 4];
      const y1 = PATTERN[b * 4 + 1];
      const x2 = PATTERN[b * 4 + 2];
      const y2 = PATTERN[b * 4 + 3];
      const rx1 = Math.round(x1 * ca - y1 * sa);
      const ry1 = Math.round(x1 * sa + y1 * ca);
      const rx2 = Math.round(x2 * ca - y2 * sa);
      const ry2 = Math.round(x2 * sa + y2 * ca);
      if (smooth[(y + ry1) * w + x + rx1] < smooth[(y + ry2) * w + x + rx2]) {
        feats.desc[k * 8 + (b >> 5)] |= (1 << (b & 31));
      }
    }
  }
  return feats;
}

// bit counts of 16-bit values (Hamming distances of the descriptors)
const POP16: Uint8Array = makePop16();

function makePop16(): Uint8Array {
  const t = new Uint8Array(65536);
  for (let i = 1; i < 65536; i++) {
    t[i] = (i & 1) + t[i >> 1];
  }
  return t;
}

// ---------------------------------------------------------------- homography

// solve A x = b (n x n, in place) by Gaussian elimination with partial pivoting
function solve(A: number[][], b: number[]): number[] | undefined {
  const n = b.length;
  for (let c = 0; c < n; c++) {
    let piv = c;
    for (let r = c + 1; r < n; r++) {
      if (Math.abs(A[r][c]) > Math.abs(A[piv][c])) {
        piv = r;
      }
    }
    if (Math.abs(A[piv][c]) < 1e-12) {
      return undefined;
    }
    const tr = A[c];
    A[c] = A[piv];
    A[piv] = tr;
    const tb = b[c];
    b[c] = b[piv];
    b[piv] = tb;
    for (let r = c + 1; r < n; r++) {
      const f = A[r][c] / A[c][c];
      for (let k = c; k < n; k++) {
        A[r][k] -= f * A[c][k];
      }
      b[r] -= f * b[c];
    }
  }
  const x: number[] = new Array<number>(n).fill(0);
  for (let r = n - 1; r >= 0; r--) {
    let s = b[r];
    for (let k = r + 1; k < n; k++) {
      s -= A[r][k] * x[k];
    }
    x[r] = s / A[r][r];
  }
  return x;
}

// least squares homography (h33 = 1) from point pairs src -> dst
function fitHomography(sx: number[], sy: number[], dx: number[], dy: number[]): number[] | undefined {
  const AtA: number[][] = [];
  const Atb: number[] = new Array<number>(8).fill(0);
  for (let i = 0; i < 8; i++) {
    AtA.push(new Array<number>(8).fill(0));
  }
  for (let i = 0; i < sx.length; i++) {
    const x = sx[i];
    const y = sy[i];
    const u = dx[i];
    const v = dy[i];
    const r1: number[] = [x, y, 1, 0, 0, 0, -u * x, -u * y];
    const r2: number[] = [0, 0, 0, x, y, 1, -v * x, -v * y];
    for (let a = 0; a < 8; a++) {
      for (let b = 0; b < 8; b++) {
        AtA[a][b] += r1[a] * r1[b] + r2[a] * r2[b];
      }
      Atb[a] += r1[a] * u + r2[a] * v;
    }
  }
  const h = solve(AtA, Atb);
  return h ? h.concat([1]) : undefined;
}

function project(H: number[], x: number, y: number): number[] {
  const d = H[6] * x + H[7] * y + H[8];
  return [(H[0] * x + H[1] * y + H[2]) / d, (H[3] * x + H[4] * y + H[5]) / d];
}

// findHomography(RANSAC, 3 px), then a least-squares refit on the inliers
function ransacHomography(sx: number[], sy: number[], dx: number[], dy: number[]): number[] | undefined {
  const n = sx.length;
  let best: number[] = [];
  let seed = 12345;
  const rnd = (m: number): number => {
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
    return seed % m;
  };
  let iters = 2000;
  for (let it = 0; it < iters; it++) {
    const idx: number[] = [];
    while (idx.length < 4) {
      const r = rnd(n);
      if (idx.indexOf(r) < 0) {
        idx.push(r);
      }
    }
    const H = fitHomography(idx.map((i: number) => sx[i]), idx.map((i: number) => sy[i]),
      idx.map((i: number) => dx[i]), idx.map((i: number) => dy[i]));
    if (!H) {
      continue;
    }
    const inl: number[] = [];
    for (let i = 0; i < n; i++) {
      const p = project(H, sx[i], sy[i]);
      const ex = p[0] - dx[i];
      const ey = p[1] - dy[i];
      if (ex * ex + ey * ey < RANSAC_THRESHOLD * RANSAC_THRESHOLD) {
        inl.push(i);
      }
    }
    if (inl.length > best.length) {
      best = inl;
      // adaptive iteration count (confidence 0.995)
      const ratio = inl.length / n;
      const k = Math.log(1 - 0.995) / Math.log(Math.max(1e-9, 1 - Math.pow(ratio, 4)));
      iters = Math.min(iters, Math.max(it + 1, Math.ceil(k)));
    }
  }
  if (best.length < 4) {
    return undefined;
  }
  return fitHomography(best.map((i: number) => sx[i]), best.map((i: number) => sy[i]),
    best.map((i: number) => dx[i]), best.map((i: number) => dy[i]));
}

function isSane(H: number[], w: number, h: number): boolean {
  const c = [project(H, 0, 0), project(H, w, 0), project(H, w, h), project(H, 0, h)];
  if (c.some((p: number[]) => !isFinite(p[0]) || !isFinite(p[1]))) {
    return false;
  }
  const d = (a: number[], b: number[]): number => Math.hypot(a[0] - b[0], a[1] - b[1]);
  const width = Math.max(d(c[0], c[1]), d(c[2], c[3]));
  const height = Math.max(d(c[0], c[3]), d(c[1], c[2]));
  return width >= w * MIN_TRANSFORM_SCALE && width <= w * MAX_TRANSFORM_SCALE &&
    height >= h * MIN_TRANSFORM_SCALE && height <= h * MAX_TRANSFORM_SCALE;
}

function findHomography(src: Frame, ref: Features): number[] | undefined {
  const t0 = Date.now();
  const sf = extractFeatures(src);
  if (!sf) {
    return undefined;
  }
  const t1 = Date.now();
  const sx: number[] = [];
  const sy: number[] = [];
  const dx: number[] = [];
  const dy: number[] = [];
  for (let i = 0; i < sf.count; i++) {
    let b1 = 1e9;
    let b2 = 1e9;
    let bi = -1;
    const si = i * 8;
    const sd = sf.desc;
    const rd = ref.desc;
    for (let j = 0; j < ref.count; j++) {
      let d = 0;
      const rj = j * 8;
      for (let k = 0; k < 8 && d < b2; k++) {
        const x = (sd[si + k] ^ rd[rj + k]) >>> 0;
        d += POP16[x & 0xFFFF] + POP16[x >>> 16];
      }
      if (d < b1) {
        b2 = b1;
        b1 = d;
        bi = j;
      } else if (d < b2) {
        b2 = d;
      }
    }
    if (bi >= 0 && b1 < LOWE_RATIO * b2) {
      sx.push(sf.x[i]);
      sy.push(sf.y[i]);
      dx.push(ref.x[bi]);
      dy.push(ref.y[bi]);
    }
  }
  const t2 = Date.now();
  if (sx.length < MIN_FEATURE_MATCHES) {
    return undefined;
  }
  const H = ransacHomography(sx, sy, dx, dy);
  hilog.info(0, 'Fusion', 'features %{public}d ms (%{public}d), match %{public}d ms (%{public}d), ransac %{public}d ms',
    t1 - t0, sf.count, t2 - t1, sx.length, Date.now() - t2);
  if (!H || !isSane(H, src.w, src.h)) {
    return undefined;
  }
  return H;
}

function invert3(m: number[]): number[] | undefined {
  const a = m[0];
  const b = m[1];
  const c = m[2];
  const d = m[3];
  const e = m[4];
  const f = m[5];
  const g = m[6];
  const h = m[7];
  const i = m[8];
  const A = e * i - f * h;
  const B = -(d * i - f * g);
  const C = d * h - e * g;
  const det = a * A + b * B + c * C;
  if (Math.abs(det) < 1e-15) {
    return undefined;
  }
  return [A / det, -(b * i - c * h) / det, (b * f - c * e) / det, B / det, (a * i - c * g) / det,
    -(a * f - c * d) / det, C / det, -(a * h - b * g) / det, (a * e - b * d) / det];
}

// warpPerspective (bilinear, constant 0 border) + the warped validity mask
function warp(src: Frame, H: number[], mask: Uint8Array): Frame | undefined {
  const inv = invert3(H);
  if (!inv) {
    return undefined;
  }
  const w = src.w;
  const h = src.h;
  const out = new Uint8Array(w * h * 3);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dd = inv[6] * x + inv[7] * y + inv[8];
      const fx = (inv[0] * x + inv[1] * y + inv[2]) / dd;
      const fy = (inv[3] * x + inv[4] * y + inv[5]) / dd;
      const o = y * w + x;
      if (fx < 0 || fy < 0 || fx > w - 1 || fy > h - 1 || !isFinite(fx) || !isFinite(fy)) {
        mask[o] = 0;
        continue;
      }
      mask[o] = 255;
      const x0 = Math.floor(fx);
      const y0 = Math.floor(fy);
      const x1 = Math.min(w - 1, x0 + 1);
      const y1 = Math.min(h - 1, y0 + 1);
      const ax = fx - x0;
      const ay = fy - y0;
      for (let c = 0; c < 3; c++) {
        const v = (src.px[(y0 * w + x0) * 3 + c] * (1 - ax) + src.px[(y0 * w + x1) * 3 + c] * ax) * (1 - ay) +
          (src.px[(y1 * w + x0) * 3 + c] * (1 - ax) + src.px[(y1 * w + x1) * 3 + c] * ax) * ay;
        out[o * 3 + c] = sat(v);
      }
    }
  }
  return new Frame(out, w, h);
}

// the largest all-valid rectangle of the mask (histogram method): [x, y, w, h]
function largestValidRectangle(mask: Uint8Array, w: number, h: number): number[] | undefined {
  const hist = new Int32Array(w);
  const stack = new Int32Array(w + 1);
  let best: number[] | undefined = undefined;
  let bestArea = 0;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      hist[x] = mask[y * w + x] !== 0 ? hist[x] + 1 : 0;
    }
    let sp = 0;
    for (let x = 0; x <= w; x++) {
      const cur = x === w ? 0 : hist[x];
      while (sp > 0 && hist[stack[sp - 1]] > cur) {
        const bar = stack[--sp];
        const rh = hist[bar];
        const left = sp === 0 ? 0 : stack[sp - 1] + 1;
        const rw = x - left;
        if (rw * rh > bestArea) {
          bestArea = rw * rh;
          best = [left, y - rh + 1, rw, rh];
        }
      }
      stack[sp++] = x;
    }
  }
  return best;
}

function alignToFirst(frames: Frame[], cropToOverlap: boolean): Frame[] {
  const ref = frames[0];
  const w = ref.w;
  const h = ref.h;
  const common = new Uint8Array(w * h).fill(255);
  const refFeatures = extractFeatures(ref);
  const out: Frame[] = [ref];
  for (let i = 1; i < frames.length; i++) {
    const src = frames[i];
    const H = refFeatures ? findHomography(src, refFeatures) : undefined;
    let next = src;
    if (H) {
      const m = new Uint8Array(w * h);
      const warped = warp(src, H, m);
      if (warped) {
        let valid = 0;
        for (let k = 0; k < m.length; k++) {
          if (m[k] !== 0) {
            valid++;
          }
        }
        if (valid / Math.max(1, m.length) >= MIN_VALID_ALIGNMENT_FRACTION) {
          next = warped;
          for (let k = 0; k < m.length; k++) {
            common[k] = common[k] & m[k];
          }
        }
      }
    }
    out.push(next);
  }
  if (cropToOverlap) {
    const r = largestValidRectangle(common, w, h);
    if (r && r[2] >= MIN_CROP_SIDE && r[3] >= MIN_CROP_SIDE && r[2] * r[3] >= w * h * MIN_CROP_AREA_FRACTION) {
      return out.map((f: Frame) => crop(f, r[0], r[1], r[2], r[3]));
    }
  }
  return out;
}

function crop(f: Frame, x0: number, y0: number, cw: number, ch: number): Frame {
  const out = new Uint8Array(cw * ch * 3);
  for (let y = 0; y < ch; y++) {
    out.set(f.px.subarray(((y0 + y) * f.w + x0) * 3, ((y0 + y) * f.w + x0 + cw) * 3), y * cw * 3);
  }
  return new Frame(out, cw, ch);
}

// ---------------------------------------------------------------- pyramids (OpenCV pyrDown / pyrUp, reflect-101)

class Plane {
  d: Float32Array;
  w: number;
  h: number;
  ch: number;

  constructor(w: number, h: number, ch: number) {
    this.w = w;
    this.h = h;
    this.ch = ch;
    this.d = new Float32Array(w * h * ch);
  }
}

function refl(i: number, n: number): number {
  if (n === 1) {
    return 0;
  }
  let k = i;
  while (k < 0 || k >= n) {
    k = k < 0 ? -k : 2 * n - 2 - k;
  }
  return k;
}

// reflect-101 index table for -2..n+1
function reflTable(n: number): Int32Array {
  const t = new Int32Array(n + 4);
  for (let i = -2; i < n + 2; i++) {
    t[i + 2] = refl(i, n);
  }
  return t;
}

// pyrDown: [1 4 6 4 1] / 16 separable, every second sample (only the even columns / rows are computed)
function pyrDown(p: Plane): Plane {
  const w = p.w;
  const h = p.h;
  const c = p.ch;
  const ow = Math.floor((w + 1) / 2);
  const oh = Math.floor((h + 1) / 2);
  const rx = reflTable(w);
  const ry = reflTable(h);
  const src = p.d;
  // horizontal pass at the even columns only
  const tmp = new Float32Array(ow * h * c);
  for (let y = 0; y < h; y++) {
    const row = y * w;
    for (let x = 0; x < ow; x++) {
      const cx = 2 * x;
      // rx[i + 2] = reflect(i): the taps cx - 2 .. cx + 2
      const im2 = (row + rx[cx]) * c;
      const im1 = (row + rx[cx + 1]) * c;
      const i0 = (row + rx[cx + 2]) * c;
      const ip1 = (row + rx[cx + 3]) * c;
      const ip2 = (row + rx[cx + 4]) * c;
      const o = (y * ow + x) * c;
      for (let k = 0; k < c; k++) {
        tmp[o + k] = (src[im2 + k] + 4 * src[im1 + k] + 6 * src[i0 + k] + 4 * src[ip1 + k] + src[ip2 + k]) / 16;
      }
    }
  }
  const out = new Plane(ow, oh, c);
  const od = out.d;
  for (let y = 0; y < oh; y++) {
    const cy = 2 * y;
    const r0 = ry[cy] * ow;
    const r1 = ry[cy + 1] * ow;
    const r2 = ry[cy + 2] * ow;
    const r3 = ry[cy + 3] * ow;
    const r4 = ry[cy + 4] * ow;
    for (let x = 0; x < ow; x++) {
      const o = (y * ow + x) * c;
      for (let k = 0; k < c; k++) {
        od[o + k] = (tmp[(r0 + x) * c + k] + 4 * tmp[(r1 + x) * c + k] + 6 * tmp[(r2 + x) * c + k] +
          4 * tmp[(r3 + x) * c + k] + tmp[(r4 + x) * c + k]) / 16;
      }
    }
  }
  return out;
}

// pyrUp: zero injection + 4 * [1 4 6 4 1] / 16, as even (1 6 1) / 8 and odd (4 4) / 8 phases per axis
function pyrUp(p: Plane, ow: number, oh: number): Plane {
  const c = p.ch;
  const w = p.w;
  const h = p.h;
  const src = p.d;
  const cl = (i: number, n: number): number => i < 0 ? -i : (i >= n ? 2 * n - 2 - i : i);
  const tmp = new Float32Array(ow * h * c);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < ow; x++) {
      const i = x >> 1;
      const o = (y * ow + x) * c;
      if ((x & 1) === 0) {
        const a = (y * w + cl(i - 1, w)) * c;
        const b = (y * w + Math.min(i, w - 1)) * c;
        const d = (y * w + cl(i + 1, w)) * c;
        for (let k = 0; k < c; k++) {
          tmp[o + k] = (src[a + k] + 6 * src[b + k] + src[d + k]) / 8;
        }
      } else {
        const b = (y * w + Math.min(i, w - 1)) * c;
        const d = (y * w + cl(i + 1, w)) * c;
        for (let k = 0; k < c; k++) {
          tmp[o + k] = (4 * src[b + k] + 4 * src[d + k]) / 8;
        }
      }
    }
  }
  const up = new Plane(ow, oh, c);
  const ud = up.d;
  for (let y = 0; y < oh; y++) {
    const i = y >> 1;
    const even = (y & 1) === 0;
    const ra = cl(i - 1, h) * ow;
    const rb = Math.min(i, h - 1) * ow;
    const rd = cl(i + 1, h) * ow;
    for (let x = 0; x < ow; x++) {
      const o = (y * ow + x) * c;
      for (let k = 0; k < c; k++) {
        ud[o + k] = even ? (tmp[(ra + x) * c + k] + 6 * tmp[(rb + x) * c + k] + tmp[(rd + x) * c + k]) / 8 :
          (4 * tmp[(rb + x) * c + k] + 4 * tmp[(rd + x) * c + k]) / 8;
      }
    }
  }
  return up;
}

// ---------------------------------------------------------------- modes

// MergeMertens(contrast, saturation, exposure)
function exposureFusion(frames: Frame[], p: FusionParams): Frame {
  const w = frames[0].w;
  const h = frames[0].h;
  const n = w * h;
  const weights: Float32Array[] = [];
  const sum = new Float32Array(n);
  for (const f of frames) {
    const wt = new Float32Array(n);
    const gray = new Float32Array(n);
    for (let i = 0; i < n; i++) {
      const r = f.px[i * 3] / 255;
      const g = f.px[i * 3 + 1] / 255;
      const b = f.px[i * 3 + 2] / 255;
      gray[i] = 0.299 * r + 0.587 * g + 0.114 * b;
    }
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = y * w + x;
        // Laplacian (ksize 1) with reflect-101 borders
        const lap = gray[refl(y - 1, h) * w + x] + gray[refl(y + 1, h) * w + x] + gray[y * w + refl(x - 1, w)] +
          gray[y * w + refl(x + 1, w)] - 4 * gray[i];
        const contrast = Math.abs(lap);
        const r = f.px[i * 3] / 255;
        const g = f.px[i * 3 + 1] / 255;
        const b = f.px[i * 3 + 2] / 255;
        const mean = (r + g + b) / 3;
        const saturation = Math.sqrt(((r - mean) * (r - mean) + (g - mean) * (g - mean) + (b - mean) * (b - mean)) / 3);
        const wellExposed = Math.exp(-((r - 0.5) * (r - 0.5) + (g - 0.5) * (g - 0.5) + (b - 0.5) * (b - 0.5)) / 0.08);
        const v = Math.pow(contrast, p.contrastWeight) * Math.pow(saturation, p.saturationWeight) *
          Math.pow(wellExposed, p.exposureWeight) + 1e-12;
        wt[i] = v;
        sum[i] += v;
      }
    }
    weights.push(wt);
  }
  const levels = Math.max(0, Math.floor(Math.log(Math.min(w, h)) / Math.log(2)));
  let result: Plane[] = [];
  frames.forEach((f: Frame, fi: number) => {
    const img = new Plane(w, h, 3);
    for (let i = 0; i < n * 3; i++) {
      img.d[i] = f.px[i] / 255;
    }
    const wp = new Plane(w, h, 1);
    for (let i = 0; i < n; i++) {
      wp.d[i] = weights[fi][i] / sum[i];
    }
    const ip: Plane[] = [img];
    const wpyr: Plane[] = [wp];
    for (let l = 0; l < levels; l++) {
      ip.push(pyrDown(ip[l]));
      wpyr.push(pyrDown(wpyr[l]));
    }
    for (let l = 0; l < levels; l++) {
      const up = pyrUp(ip[l + 1], ip[l].w, ip[l].h);
      for (let i = 0; i < ip[l].d.length; i++) {
        ip[l].d[i] -= up.d[i];
      }
    }
    if (result.length === 0) {
      result = ip.map((q: Plane) => new Plane(q.w, q.h, 3));
    }
    for (let l = 0; l <= levels; l++) {
      const q = ip[l];
      const ww = wpyr[l];
      const r = result[l];
      const m = q.w * q.h;
      for (let i = 0; i < m; i++) {
        const k = ww.d[i];
        r.d[i * 3] += q.d[i * 3] * k;
        r.d[i * 3 + 1] += q.d[i * 3 + 1] * k;
        r.d[i * 3 + 2] += q.d[i * 3 + 2] * k;
      }
    }
  });
  for (let l = levels; l > 0; l--) {
    const up = pyrUp(result[l], result[l - 1].w, result[l - 1].h);
    for (let i = 0; i < up.d.length; i++) {
      result[l - 1].d[i] += up.d[i];
    }
  }
  const out = new Uint8Array(n * 3);
  for (let i = 0; i < n * 3; i++) {
    out[i] = sat(result[0].d[i] * 255);
  }
  return new Frame(out, w, h);
}

function gaussianKernel(size: number): number[] {
  const sigma = 0.3 * ((size - 1) * 0.5 - 1) + 0.8;
  const k: number[] = [];
  let s = 0;
  const half = Math.floor(size / 2);
  for (let i = -half; i <= half; i++) {
    const v = Math.exp(-(i * i) / (2 * sigma * sigma));
    k.push(v);
    s += v;
  }
  return k.map((v: number) => v / s);
}

function blurPlane(src: Float32Array, w: number, h: number, size: number): Float32Array {
  const k = gaussianKernel(size);
  const half = Math.floor(size / 2);
  const tmp = new Float32Array(w * h);
  const out = new Float32Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let t = -half; t <= half; t++) {
        s += k[t + half] * src[y * w + refl(x + t, w)];
      }
      tmp[y * w + x] = s;
    }
  }
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let t = -half; t <= half; t++) {
        s += k[t + half] * tmp[refl(y + t, h) * w + x];
      }
      out[y * w + x] = s;
    }
  }
  return out;
}

function focusStack(frames: Frame[], p: FusionParams): Frame {
  const w = frames[0].w;
  const h = frames[0].h;
  const n = w * h;
  const acc = new Float32Array(n * 3);
  const wsum = new Float32Array(n);
  const brightness = frames.map((f: Frame) => {
    let s = 0;
    for (let i = 0; i < n * 3; i++) {
      s += f.px[i];
    }
    return Math.max(MIN_BRIGHTNESS, s / (n * 3));
  });
  const target = brightness.slice().sort((a: number, b: number) => a - b)[Math.floor(brightness.length / 2)];
  frames.forEach((f: Frame, idx: number) => {
    const g = toGray(f);
    // Laplacian ksize 3: [2 0 2; 0 -8 0; 2 0 2]
    const sharp = new Float32Array(n);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const xm = refl(x - 1, w);
        const xp = refl(x + 1, w);
        const ym = refl(y - 1, h);
        const yp = refl(y + 1, h);
        const v = 2 * (g[ym * w + xm] + g[ym * w + xp] + g[yp * w + xm] + g[yp * w + xp]) - 8 * g[y * w + x];
        sharp[y * w + x] = Math.abs(v);
      }
    }
    const weight = blurPlane(sharp, w, h, p.focusRadius);
    const scale = Math.max(MIN_EXPOSURE_SCALE, Math.min(MAX_EXPOSURE_SCALE, target / brightness[idx])) / 255;
    for (let i = 0; i < n; i++) {
      const wt = Math.pow(weight[i] + FOCUS_WEIGHT_EPSILON, p.focusStrength);
      acc[i * 3] += f.px[i * 3] * scale * wt;
      acc[i * 3 + 1] += f.px[i * 3 + 1] * scale * wt;
      acc[i * 3 + 2] += f.px[i * 3 + 2] * scale * wt;
      wsum[i] += wt;
    }
  });
  const out = new Uint8Array(n * 3);
  for (let i = 0; i < n; i++) {
    for (let c = 0; c < 3; c++) {
      out[i * 3 + c] = sat(acc[i * 3 + c] / wsum[i] * 255);
    }
  }
  return new Frame(out, w, h);
}

function medianStack(frames: Frame[]): Frame {
  const len = frames[0].px.length;
  const out = new Uint8Array(len);
  const k = frames.length;
  const vals = new Uint8Array(k);
  for (let i = 0; i < len; i++) {
    for (let j = 0; j < k; j++) {
      vals[j] = frames[j].px[i];
    }
    vals.sort();
    out[i] = k % 2 === 1 ? vals[k >> 1] : sat(vals[k / 2 - 1] * 0.5 + vals[k / 2] * 0.5);
  }
  return new Frame(out, frames[0].w, frames[0].h);
}

const LIN: Float32Array = makeLinear();

function makeLinear(): Float32Array {
  const t = new Float32Array(256);
  for (let i = 0; i < 256; i++) {
    t[i] = Math.pow(i / 255, LINEAR_GAMMA);
  }
  return t;
}

function linearAverage(frames: Frame[]): Float32Array {
  const len = frames[0].px.length;
  const acc = new Float32Array(len);
  for (const f of frames) {
    for (let i = 0; i < len; i++) {
      acc[i] += LIN[f.px[i]];
    }
  }
  for (let i = 0; i < len; i++) {
    acc[i] /= frames.length;
  }
  return acc;
}

function toRgb8(lin: Float32Array, w: number, h: number): Frame {
  const out = new Uint8Array(lin.length);
  for (let i = 0; i < lin.length; i++) {
    out[i] = sat(Math.pow(Math.max(0, lin[i]), 1 / LINEAR_GAMMA) * 255);
  }
  return new Frame(out, w, h);
}

function lightTrails(frames: Frame[], p: FusionParams): Frame {
  const w = frames[0].w;
  const h = frames[0].h;
  const n = w * h;
  const base = linearAverage(frames);
  const brightest = new Float32Array(n * 3);
  const bI = new Float32Array(n);
  const f0 = frames[0];
  for (let i = 0; i < n; i++) {
    brightest[i * 3] = LIN[f0.px[i * 3]];
    brightest[i * 3 + 1] = LIN[f0.px[i * 3 + 1]];
    brightest[i * 3 + 2] = LIN[f0.px[i * 3 + 2]];
    bI[i] = Math.max(brightest[i * 3], brightest[i * 3 + 1], brightest[i * 3 + 2]);
  }
  for (let k = 1; k < frames.length; k++) {
    const f = frames[k];
    for (let i = 0; i < n; i++) {
      const r = LIN[f.px[i * 3]];
      const g = LIN[f.px[i * 3 + 1]];
      const b = LIN[f.px[i * 3 + 2]];
      const it = Math.max(r, g, b);
      if (it > bI[i]) {
        brightest[i * 3] = r;
        brightest[i * 3 + 1] = g;
        brightest[i * 3 + 2] = b;
        bI[i] = it;
      }
    }
  }
  const res = new Float32Array(n * 3);
  const thr = p.lightTrailThreshold;
  for (let i = 0; i < n; i++) {
    const baseI = Math.max(base[i * 3], base[i * 3 + 1], base[i * 3 + 2]);
    let m = Math.max(0, bI[i] - baseI - thr) * (1 / (1 - thr));
    m = Math.sqrt(Math.min(1, m)) * p.trailStrength;
    for (let c = 0; c < 3; c++) {
      res[i * 3 + c] = base[i * 3 + c] + (brightest[i * 3 + c] - base[i * 3 + c]) * m;
    }
  }
  return toRgb8(res, w, h);
}

function motionTrails(frames: Frame[], p: FusionParams): Frame {
  const len = frames[0].px.length;
  const acc = new Float32Array(len);
  let wsum = 0;
  frames.forEach((f: Frame, idx: number) => {
    const wt = Math.pow(p.trailPersistence, frames.length - 1 - idx);
    for (let i = 0; i < len; i++) {
      acc[i] += LIN[f.px[i]] * wt;
    }
    wsum += wt;
  });
  const latest = frames[frames.length - 1];
  const res = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    res[i] = LIN[latest.px[i]] * (1 - p.trailStrength) + acc[i] / wsum * p.trailStrength;
  }
  return toRgb8(res, frames[0].w, frames[0].h);
}

// fuse RGBA frames of the same size; returns RGBA (BGRA order kept from the input)
export function fuseFrames(buffers: ArrayBuffer[], w: number, h: number, params: FusionParams): FusionResult {
  // (a TaskPool argument arrives without its methods: rebuild it)
  const q = new FusionParams();
  q.mode = params.mode;
  q.alignImages = params.alignImages;
  q.cropToOverlap = params.cropToOverlap;
  q.contrastWeight = params.contrastWeight;
  q.saturationWeight = params.saturationWeight;
  q.exposureWeight = params.exposureWeight;
  q.focusRadius = params.focusRadius;
  q.focusStrength = params.focusStrength;
  q.lightTrailThreshold = params.lightTrailThreshold;
  q.trailStrength = params.trailStrength;
  q.trailPersistence = params.trailPersistence;
  const p = q.normalized();
  // the PixelMap bytes are BGRA: work in RGB order
  let frames: Frame[] = buffers.map((b: ArrayBuffer) => {
    const src = new Uint8Array(b);
    const px = new Uint8Array(w * h * 3);
    for (let i = 0; i < w * h; i++) {
      px[i * 3] = src[i * 4 + 2];
      px[i * 3 + 1] = src[i * 4 + 1];
      px[i * 3 + 2] = src[i * 4];
    }
    return new Frame(px, w, h);
  });
  const t0 = Date.now();
  if (p.alignImages) {
    frames = alignToFirst(frames, p.cropToOverlap);
  }
  const t1 = Date.now();
  let out: Frame;
  switch (p.mode) {
    case MODE_FOCUS:
      out = focusStack(frames, p);
      break;
    case MODE_MEDIAN:
      out = medianStack(frames);
      break;
    case MODE_LONG_EXPOSURE:
      out = toRgb8(linearAverage(frames), frames[0].w, frames[0].h);
      break;
    case MODE_LIGHT_TRAILS:
      out = lightTrails(frames, p);
      break;
    case MODE_MOTION_TRAILS:
      out = motionTrails(frames, p);
      break;
    default:
      out = exposureFusion(frames, p);
  }
  hilog.info(0, 'Fusion', 'align %{public}d ms, fuse %{public}d ms (%{public}d x %{public}d)', t1 - t0,
    Date.now() - t1, w, h);
  const res = new FusionResult();
  res.width = out.w;
  res.height = out.h;
  const rgba = new Uint8Array(out.w * out.h * 4);
  for (let i = 0; i < out.w * out.h; i++) {
    rgba[i * 4] = out.px[i * 3 + 2];
    rgba[i * 4 + 1] = out.px[i * 3 + 1];
    rgba[i * 4 + 2] = out.px[i * 3];
    rgba[i * 4 + 3] = 255;
  }
  res.data = rgba.buffer as ArrayBuffer;
  return res;
}

// ---------------------------------------------------------------- staged entry points (one TaskPool task each)

export function plainParams(params: FusionParams): FusionParams {
  const q = new FusionParams();
  q.mode = params.mode;
  q.alignImages = params.alignImages;
  q.cropToOverlap = params.cropToOverlap;
  q.contrastWeight = params.contrastWeight;
  q.saturationWeight = params.saturationWeight;
  q.exposureWeight = params.exposureWeight;
  q.focusRadius = params.focusRadius;
  q.focusStrength = params.focusStrength;
  q.lightTrailThreshold = params.lightTrailThreshold;
  q.trailStrength = params.trailStrength;
  q.trailPersistence = params.trailPersistence;
  return q.normalized();
}

// PixelMap BGRA -> RGB
export function rgbOf(bgra: ArrayBuffer, w: number, h: number): ArrayBuffer {
  const src = new Uint8Array(bgra);
  const px = new Uint8Array(w * h * 3);
  for (let i = 0; i < w * h; i++) {
    px[i * 3] = src[i * 4 + 2];
    px[i * 3 + 1] = src[i * 4 + 1];
    px[i * 3 + 2] = src[i * 4];
  }
  return px.buffer as ArrayBuffer;
}

function bgraOf(f: Frame): ArrayBuffer {
  const rgba = new Uint8Array(f.w * f.h * 4);
  for (let i = 0; i < f.w * f.h; i++) {
    rgba[i * 4] = f.px[i * 3 + 2];
    rgba[i * 4 + 1] = f.px[i * 3 + 1];
    rgba[i * 4 + 2] = f.px[i * 3];
    rgba[i * 4 + 3] = 255;
  }
  return rgba.buffer as ArrayBuffer;
}

export class FeatureData {
  x: Float64Array = new Float64Array(0);
  y: Float64Array = new Float64Array(0);
  desc: Uint32Array = new Uint32Array(0);
  count: number = 0;
}

export function featuresOf(rgb: ArrayBuffer, w: number, h: number): FeatureData {
  const f = extractFeatures(new Frame(new Uint8Array(rgb), w, h));
  const d = new FeatureData();
  if (f) {
    d.x = f.x;
    d.y = f.y;
    d.desc = f.desc;
    d.count = f.count;
  }
  return d;
}

export class AlignedFrame {
  rgb: ArrayBuffer = new ArrayBuffer(0);
  // the warped validity mask (empty = the frame was kept as it is)
  mask: ArrayBuffer = new ArrayBuffer(0);
}

// findHomography to the reference features + warpPerspective (kept when 45 % of it stays valid)
export function alignFrame(rgb: ArrayBuffer, w: number, h: number, ref: FeatureData): AlignedFrame {
  const out = new AlignedFrame();
  out.rgb = rgb;
  if (ref.count === 0) {
    return out;
  }
  const feats = new Features(ref.count);
  feats.x = ref.x;
  feats.y = ref.y;
  feats.desc = ref.desc;
  const src = new Frame(new Uint8Array(rgb), w, h);
  const H = findHomography(src, feats);
  if (!H) {
    return out;
  }
  const m = new Uint8Array(w * h);
  const warped = warp(src, H, m);
  if (!warped) {
    return out;
  }
  let valid = 0;
  for (let k = 0; k < m.length; k++) {
    if (m[k] !== 0) {
      valid++;
    }
  }
  if (valid / Math.max(1, m.length) >= MIN_VALID_ALIGNMENT_FRACTION) {
    out.rgb = warped.px.buffer as ArrayBuffer;
    out.mask = m.buffer as ArrayBuffer;
  }
  return out;
}

export class FrameSet {
  frames: ArrayBuffer[] = [];
  w: number = 0;
  h: number = 0;
}

// cropToCommonArea of the warped masks
export function cropToCommon(frames: ArrayBuffer[], masks: ArrayBuffer[], w: number, h: number): FrameSet {
  const set = new FrameSet();
  set.frames = frames;
  set.w = w;
  set.h = h;
  const common = new Uint8Array(w * h).fill(255);
  masks.forEach((b: ArrayBuffer) => {
    if (b.byteLength > 0) {
      const m = new Uint8Array(b);
      for (let k = 0; k < m.length; k++) {
        common[k] = common[k] & m[k];
      }
    }
  });
  const r = largestValidRectangle(common, w, h);
  if (r && r[2] >= MIN_CROP_SIDE && r[3] >= MIN_CROP_SIDE && r[2] * r[3] >= w * h * MIN_CROP_AREA_FRACTION &&
    (r[2] !== w || r[3] !== h)) {
    set.frames = frames.map((b: ArrayBuffer) => crop(new Frame(new Uint8Array(b), w, h), r[0], r[1], r[2], r[3])
      .px.buffer as ArrayBuffer);
    set.w = r[2];
    set.h = r[3];
  }
  return set;
}

// Mertens weight of one frame (not normalized)
export function mertensWeight(rgb: ArrayBuffer, w: number, h: number, params: FusionParams): ArrayBuffer {
  const p = plainParams(params);
  const px = new Uint8Array(rgb);
  const n = w * h;
  const gray = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    gray[i] = (0.299 * px[i * 3] + 0.587 * px[i * 3 + 1] + 0.114 * px[i * 3 + 2]) / 255;
  }
  const wt = new Float32Array(n);
  for (let y = 0; y < h; y++) {
    const ym = y > 0 ? y - 1 : 1;
    const yp = y < h - 1 ? y + 1 : h - 2;
    for (let x = 0; x < w; x++) {
      const i = y * w + x;
      const xm = x > 0 ? x - 1 : 1;
      const xp = x < w - 1 ? x + 1 : w - 2;
      const lap = gray[ym * w + x] + gray[yp * w + x] + gray[y * w + xm] + gray[y * w + xp] - 4 * gray[i];
      const contrast = Math.abs(lap);
      const r = px[i * 3] / 255;
      const g = px[i * 3 + 1] / 255;
      const b = px[i * 3 + 2] / 255;
      const mean = (r + g + b) / 3;
      const saturation = Math.sqrt(((r - mean) * (r - mean) + (g - mean) * (g - mean) + (b - mean) * (b - mean)) / 3);
      const wellExposed = Math.exp(-((r - 0.5) * (r - 0.5) + (g - 0.5) * (g - 0.5) + (b - 0.5) * (b - 0.5)) / 0.08);
      wt[i] = (p.contrastWeight === 1 ? contrast : Math.pow(contrast, p.contrastWeight)) *
        (p.saturationWeight === 1 ? saturation : Math.pow(saturation, p.saturationWeight)) *
        (p.exposureWeight === 1 ? wellExposed : Math.pow(wellExposed, p.exposureWeight)) + 1e-12;
    }
  }
  return wt.buffer as ArrayBuffer;
}

export function mertensLevels(w: number, h: number): number {
  return Math.max(0, Math.floor(Math.log(Math.min(w, h)) / Math.log(2)));
}

// the Laplacian pyramid of the frame times the Gaussian pyramid of its normalized weight, all levels in one array
export function mertensPyramid(rgb: ArrayBuffer, w: number, h: number, weight: ArrayBuffer, levels: number): ArrayBuffer {
  const px = new Uint8Array(rgb);
  const n = w * h;
  const img = new Plane(w, h, 3);
  for (let i = 0; i < n * 3; i++) {
    img.d[i] = px[i] / 255;
  }
  const wp = new Plane(w, h, 1);
  wp.d.set(new Float32Array(weight));
  const ip: Plane[] = [img];
  const wpyr: Plane[] = [wp];
  for (let l = 0; l < levels; l++) {
    ip.push(pyrDown(ip[l]));
    wpyr.push(pyrDown(wpyr[l]));
  }
  for (let l = 0; l < levels; l++) {
    const up = pyrUp(ip[l + 1], ip[l].w, ip[l].h);
    const d = ip[l].d;
    for (let i = 0; i < d.length; i++) {
      d[i] -= up.d[i];
    }
  }
  let total = 0;
  ip.forEach((q: Plane) => {
    total += q.d.length;
  });
  const out = new Float32Array(total);
  let off = 0;
  for (let l = 0; l <= levels; l++) {
    const q = ip[l];
    const ww = wpyr[l].d;
    const m = q.w * q.h;
    for (let i = 0; i < m; i++) {
      const k = ww[i];
      out[off + i * 3] = q.d[i * 3] * k;
      out[off + i * 3 + 1] = q.d[i * 3 + 1] * k;
      out[off + i * 3 + 2] = q.d[i * 3 + 2] * k;
    }
    off += m * 3;
  }
  return out.buffer as ArrayBuffer;
}

// collapse the summed pyramid -> BGRA
export function mertensCollapse(sum: ArrayBuffer, w: number, h: number, levels: number): ArrayBuffer {
  const all = new Float32Array(sum);
  const planes: Plane[] = [];
  let pw = w;
  let ph = h;
  let off = 0;
  for (let l = 0; l <= levels; l++) {
    const q = new Plane(pw, ph, 3);
    q.d.set(all.subarray(off, off + pw * ph * 3));
    off += pw * ph * 3;
    planes.push(q);
    pw = Math.floor((pw + 1) / 2);
    ph = Math.floor((ph + 1) / 2);
  }
  for (let l = levels; l > 0; l--) {
    const up = pyrUp(planes[l], planes[l - 1].w, planes[l - 1].h);
    const d = planes[l - 1].d;
    for (let i = 0; i < d.length; i++) {
      d[i] += up.d[i];
    }
  }
  const out = new Uint8Array(w * h * 3);
  const d0 = planes[0].d;
  for (let i = 0; i < w * h * 3; i++) {
    out[i] = sat(d0[i] * 255);
  }
  return bgraOf(new Frame(out, w, h));
}

// focus / median / long exposure / light trails / motion trails on aligned RGB frames -> BGRA
export function fuseOther(frames: ArrayBuffer[], w: number, h: number, params: FusionParams): ArrayBuffer {
  const p = plainParams(params);
  const fs: Frame[] = frames.map((b: ArrayBuffer) => new Frame(new Uint8Array(b), w, h));
  let out: Frame;
  switch (p.mode) {
    case MODE_FOCUS:
      out = focusStack(fs, p);
      break;
    case MODE_MEDIAN:
      out = medianStack(fs);
      break;
    case MODE_LONG_EXPOSURE:
      out = toRgb8(linearAverage(fs), w, h);
      break;
    case MODE_LIGHT_TRAILS:
      out = lightTrails(fs, p);
      break;
    default:
      out = motionTrails(fs, p);
  }
  return bgraOf(out);
}
