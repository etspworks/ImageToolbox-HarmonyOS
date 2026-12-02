// Port of lib/opencv-tools seam_carving/SeamCarver.kt (carve): seams are removed to shrink a side and inserted
// (in batches of 15 % of the side) to grow it; width first, then the height on the transposed picture. Energy:
// forward energy (default) or Sobel gradient magnitude (backward). An optional mask protects pixels, or with
// useMaskAsRemoval is carved away first. Works on straight RGBA floats (FilterKernels.Img data) + a 0/1 mask.

import { taskpool } from '@kit.ArkTS';

// ensureActive(): a cancelled preview task stops between seams
function ensureActive(): void {
  let canceled = false;
  try {
    canceled = taskpool.Task.isCanceled();
  } catch (e) {
    canceled = false;
  }
  if (canceled) {
    throw new Error('canceled');
  }
}

const PROTECTED_MASK_ENERGY = 1000000000;
const REMOVAL_MASK_ENERGY = -1000000000;
const INSERTION_BATCH_RATIO = 0.15;

export class SeamImage {
  w: number;
  h: number;
  d: Float32Array;

  constructor(w: number, h: number, d: Float32Array) {
    this.w = w;
    this.h = h;
    this.d = d;
  }
}

class Plane {
  w: number;
  h: number;
  m: Uint8Array;

  constructor(w: number, h: number, m: Uint8Array) {
    this.w = w;
    this.h = h;
    this.m = m;
  }
}

function gray(img: SeamImage): Float64Array {
  const g = new Float64Array(img.w * img.h);
  for (let i = 0; i < g.length; i++) {
    // COLOR_RGBA2GRAY on 8-bit values
    g[i] = (0.299 * img.d[i * 4] + 0.587 * img.d[i * 4 + 1] + 0.114 * img.d[i * 4 + 2]) * 255;
  }
  return g;
}

function transposeImg(img: SeamImage): SeamImage {
  const out = new Float32Array(img.d.length);
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      const s = (y * img.w + x) * 4;
      const t = (x * img.h + y) * 4;
      out[t] = img.d[s];
      out[t + 1] = img.d[s + 1];
      out[t + 2] = img.d[s + 2];
      out[t + 3] = img.d[s + 3];
    }
  }
  return new SeamImage(img.h, img.w, out);
}

function transposePlane(p: Plane): Plane {
  const out = new Uint8Array(p.m.length);
  for (let y = 0; y < p.h; y++) {
    for (let x = 0; x < p.w; x++) {
      out[x * p.h + y] = p.m[y * p.w + x];
    }
  }
  return new Plane(p.h, p.w, out);
}

function removeSeamImg(img: SeamImage, seam: Int32Array): SeamImage {
  const nw = img.w - 1;
  const out = new Float32Array(nw * img.h * 4);
  for (let y = 0; y < img.h; y++) {
    let o = y * nw * 4;
    for (let x = 0; x < img.w; x++) {
      if (x === seam[y]) {
        continue;
      }
      const s = (y * img.w + x) * 4;
      out[o++] = img.d[s];
      out[o++] = img.d[s + 1];
      out[o++] = img.d[s + 2];
      out[o++] = img.d[s + 3];
    }
  }
  return new SeamImage(nw, img.h, out);
}

function removeSeamPlane(p: Plane, seam: Int32Array): Plane {
  const nw = p.w - 1;
  const out = new Uint8Array(nw * p.h);
  for (let y = 0; y < p.h; y++) {
    let o = y * nw;
    for (let x = 0; x < p.w; x++) {
      if (x !== seam[y]) {
        out[o++] = p.m[y * p.w + x];
      }
    }
  }
  return new Plane(nw, p.h, out);
}

// insertVerticalSeams: after each seam column a new pixel = the average of it and its right neighbour (8-bit)
function insertSeamsImg(img: SeamImage, seams: Int32Array[]): SeamImage {
  const nw = img.w + seams.length;
  const out = new Float32Array(nw * img.h * 4);
  for (let y = 0; y < img.h; y++) {
    const rowSeams = seams.map((s: Int32Array) => Math.min(img.w - 1, Math.max(0, s[y]))).sort((a, b) => a - b);
    let o = y * nw * 4;
    let k = 0;
    for (let x = 0; x < img.w; x++) {
      const s = (y * img.w + x) * 4;
      for (let c = 0; c < 4; c++) {
        out[o++] = img.d[s + c];
      }
      while (k < rowSeams.length && rowSeams[k] === x) {
        const n = (y * img.w + (x < img.w - 1 ? x + 1 : Math.max(0, x - 1))) * 4;
        for (let c = 0; c < 4; c++) {
          out[o++] = Math.floor((Math.round(img.d[s + c] * 255) + Math.round(img.d[n + c] * 255)) / 2) / 255;
        }
        k++;
      }
    }
  }
  return new SeamImage(nw, img.h, out);
}

function insertSeamsPlane(p: Plane, seams: Int32Array[]): Plane {
  const nw = p.w + seams.length;
  const out = new Uint8Array(nw * p.h);
  for (let y = 0; y < p.h; y++) {
    const rowSeams = seams.map((s: Int32Array) => Math.min(p.w - 1, Math.max(0, s[y]))).sort((a, b) => a - b);
    let o = y * nw;
    let k = 0;
    for (let x = 0; x < p.w; x++) {
      out[o++] = p.m[y * p.w + x];
      while (k < rowSeams.length && rowSeams[k] === x) {
        const n = x < p.w - 1 ? x + 1 : Math.max(0, x - 1);
        out[o++] = (p.m[y * p.w + x] + p.m[y * p.w + n]) >= 1 ? 1 : 0;
        k++;
      }
    }
  }
  return new Plane(nw, p.h, out);
}

function hasMaskPixels(p: Plane): boolean {
  for (let i = 0; i < p.m.length; i++) {
    if (p.m[i] > 0) {
      return true;
    }
  }
  return false;
}

// Sobel(3) gradient magnitude, BORDER_DEFAULT (reflect 101)
function backwardEnergy(img: SeamImage, gp?: Float64Array): Float64Array {
  const g = gp ?? gray(img);
  const w = img.w;
  const h = img.h;
  const at = (x: number, y: number): number => {
    const xx = w === 1 ? 0 : (x < 0 ? -x : (x >= w ? 2 * w - 2 - x : x));
    const yy = h === 1 ? 0 : (y < 0 ? -y : (y >= h ? 2 * h - 2 - y : y));
    return g[yy * w + xx];
  };
  const e = new Float64Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const gx = (at(x + 1, y - 1) + 2 * at(x + 1, y) + at(x + 1, y + 1)) -
        (at(x - 1, y - 1) + 2 * at(x - 1, y) + at(x - 1, y + 1));
      const gy = (at(x - 1, y + 1) + 2 * at(x, y + 1) + at(x + 1, y + 1)) -
        (at(x - 1, y - 1) + 2 * at(x, y - 1) + at(x + 1, y - 1));
      e[y * w + x] = Math.sqrt(gx * gx + gy * gy);
    }
  }
  return e;
}

function lowestSeam(energy: Float64Array, w: number, h: number, protectedPx?: Uint8Array): Int32Array | undefined {
  let prev = new Float64Array(w);
  let cur = new Float64Array(w);
  const back = new Int32Array(w * h);
  for (let x = 0; x < w; x++) {
    prev[x] = protectedPx !== undefined && protectedPx[x] > 0 ? Infinity : energy[x];
  }
  for (let y = 1; y < h; y++) {
    for (let x = 0; x < w; x++) {
      if (protectedPx !== undefined && protectedPx[y * w + x] > 0) {
        cur[x] = Infinity;
        back[y * w + x] = x;
        continue;
      }
      let mp = prev[x];
      let bi = x;
      if (x > 0 && prev[x - 1] < mp) {
        mp = prev[x - 1];
        bi = x - 1;
      }
      if (x < w - 1 && prev[x + 1] < mp) {
        mp = prev[x + 1];
        bi = x + 1;
      }
      cur[x] = mp === Infinity ? Infinity : energy[y * w + x] + mp;
      back[y * w + x] = bi;
    }
    const t = prev;
    prev = cur;
    cur = t;
  }
  let minCol = -1;
  let minVal = Infinity;
  for (let x = 0; x < w; x++) {
    if (prev[x] < minVal) {
      minVal = prev[x];
      minCol = x;
    }
  }
  if (minCol < 0) {
    if (protectedPx !== undefined) {
      return undefined;
    }
    minCol = 0;
  }
  const seam = new Int32Array(h);
  let c = minCol;
  for (let y = h - 1; y >= 0; y--) {
    seam[y] = c;
    if (y > 0) {
      c = back[y * w + c];
    }
  }
  return seam;
}

// the gray plane minus a seam (kept in step with the picture so it isn't recomputed for every seam)
function removeSeamGray(g: Float64Array, w: number, h: number, seam: Int32Array): Float64Array {
  const nw = w - 1;
  const out = new Float64Array(nw * h);
  for (let y = 0; y < h; y++) {
    const s = seam[y];
    const src = y * w;
    const dst = y * nw;
    for (let x = 0; x < s; x++) {
      out[dst + x] = g[src + x];
    }
    for (let x = s + 1; x < w; x++) {
      out[dst + x - 1] = g[src + x];
    }
  }
  return out;
}

function forwardSeamInternal(img: SeamImage, mask: Plane | undefined, removal: boolean,
  forbid: boolean, g?: Float64Array): Int32Array | undefined {
  const w = img.w;
  const h = img.h;
  const px = g ?? gray(img);
  const at = (y: number, x: number): number =>
    px[Math.min(h - 1, Math.max(0, y)) * w + Math.min(w - 1, Math.max(0, x))];
  const maskE = (i: number): number =>
    mask !== undefined && mask.m[i] > 0 ? (removal ? REMOVAL_MASK_ENERGY : PROTECTED_MASK_ENERGY) : 0;
  const isProt = (i: number): boolean => forbid && mask !== undefined && mask.m[i] > 0;
  let prev = new Float64Array(w);
  let cur = new Float64Array(w);
  const back = new Int32Array(w * h);
  for (let x = 0; x < w; x++) {
    prev[x] = isProt(x) ? Infinity : maskE(x);
  }
  for (let y = 1; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * w + x;
      if (isProt(i)) {
        cur[x] = Infinity;
        back[i] = x;
        continue;
      }
      const up = at(y - 1, x);
      const left = at(y, x - 1);
      const right = at(y, x + 1);
      const costUp = Math.abs(right - left);
      const costLeft = Math.abs(up - left) + costUp;
      const costRight = Math.abs(up - right) + costUp;
      let best = prev[x] + costUp;
      let bi = x;
      if (x > 0 && prev[x - 1] + costLeft < best) {
        best = prev[x - 1] + costLeft;
        bi = x - 1;
      }
      if (x < w - 1 && prev[x + 1] + costRight < best) {
        best = prev[x + 1] + costRight;
        bi = x + 1;
      }
      cur[x] = best === Infinity ? Infinity : best + maskE(i);
      back[i] = bi;
    }
    const t = prev;
    prev = cur;
    cur = t;
  }
  let minCol = -1;
  let minVal = Infinity;
  for (let x = 0; x < w; x++) {
    if (prev[x] < minVal) {
      minVal = prev[x];
      minCol = x;
    }
  }
  if (minCol < 0) {
    return undefined;
  }
  const seam = new Int32Array(h);
  let c = minCol;
  for (let y = h - 1; y >= 0; y--) {
    seam[y] = c;
    if (y > 0) {
      c = back[y * w + c];
    }
  }
  return seam;
}

function findSeam(img: SeamImage, mask: Plane | undefined, backward: boolean, removal: boolean,
  g?: Float64Array): Int32Array {
  if (img.w <= 1) {
    return new Int32Array(img.h);
  }
  if (backward) {
    const e = backwardEnergy(img, g);
    if (removal) {
      if (mask !== undefined) {
        for (let i = 0; i < e.length; i++) {
          if (mask.m[i] > 0) {
            e[i] = REMOVAL_MASK_ENERGY;
          }
        }
      }
      return lowestSeam(e, img.w, img.h) ?? new Int32Array(img.h);
    }
    if (mask !== undefined) {
      const s = lowestSeam(e, img.w, img.h, mask.m);
      if (s !== undefined) {
        return s;
      }
      for (let i = 0; i < e.length; i++) {
        if (mask.m[i] > 0) {
          e[i] += PROTECTED_MASK_ENERGY;
        }
      }
    }
    return lowestSeam(e, img.w, img.h) ?? new Int32Array(img.h);
  }
  const hard = !removal && mask !== undefined ? forwardSeamInternal(img, mask, false, true, g) : undefined;
  return hard ?? forwardSeamInternal(img, mask, removal, false, g) ?? new Int32Array(img.h);
}

class Pair {
  img: SeamImage;
  mask: Plane | undefined;

  constructor(img: SeamImage, mask: Plane | undefined) {
    this.img = img;
    this.mask = mask;
  }
}

function resizeWidth(src: SeamImage, target: number, mask: Plane | undefined, backward: boolean): Pair {
  let cur = src;
  let m = mask;
  let g = gray(cur);
  while (cur.w > target) {
    ensureActive();
    const seam = findSeam(cur, m, backward, false, g);
    g = removeSeamGray(g, cur.w, cur.h, seam);
    cur = removeSeamImg(cur, seam);
    m = m !== undefined ? removeSeamPlane(m, seam) : undefined;
  }
  while (cur.w < target) {
    const remaining = target - cur.w;
    const batch = cur.w <= 1 ? 1 : Math.min(Math.max(1, Math.round(cur.w * INSERTION_BATCH_RATIO)), cur.w - 1);
    const count = Math.min(batch, remaining);
    const seams: Int32Array[] = [];
    if (cur.w <= 1) {
      for (let k = 0; k < count; k++) {
        seams.push(new Int32Array(cur.h));
      }
    } else {
      // seams found on a shrinking copy, mapped back to the original columns
      let work = cur;
      let wm = m;
      let wg = gray(cur);
      const cols: number[][] = [];
      for (let y = 0; y < cur.h; y++) {
        const r: number[] = [];
        for (let x = 0; x < cur.w; x++) {
          r.push(x);
        }
        cols.push(r);
      }
      for (let k = 0; k < Math.min(count, cur.w - 1); k++) {
        ensureActive();
        const seam = findSeam(work, wm, backward, false, wg);
        const mapped = new Int32Array(cur.h);
        for (let y = 0; y < cur.h; y++) {
          mapped[y] = cols[y][seam[y]];
          cols[y].splice(seam[y], 1);
        }
        seams.push(mapped);
        wg = removeSeamGray(wg, work.w, work.h, seam);
        work = removeSeamImg(work, seam);
        wm = wm !== undefined ? removeSeamPlane(wm, seam) : undefined;
      }
    }
    cur = insertSeamsImg(cur, seams);
    m = m !== undefined ? insertSeamsPlane(m, seams) : undefined;
    g = gray(cur);
  }
  return new Pair(cur, m);
}

function removeMaskVertical(src: SeamImage, mask: Plane, backward: boolean): Pair {
  let cur = src;
  let m = mask;
  while (cur.w > 1 && hasMaskPixels(m)) {
    ensureActive();
    const seam = findSeam(cur, m, backward, true);
    let hits = false;
    for (let y = 0; y < m.h; y++) {
      if (m.m[y * m.w + seam[y]] > 0) {
        hits = true;
        break;
      }
    }
    if (!hits) {
      break;
    }
    cur = removeSeamImg(cur, seam);
    m = removeSeamPlane(m, seam);
  }
  return new Pair(cur, m);
}

function removeMaskedArea(src: SeamImage, mask: Plane, backward: boolean): Pair {
  let left = mask.w;
  let right = -1;
  let top = mask.h;
  let bottom = -1;
  for (let y = 0; y < mask.h; y++) {
    for (let x = 0; x < mask.w; x++) {
      if (mask.m[y * mask.w + x] > 0) {
        left = Math.min(left, x);
        right = Math.max(right, x);
        top = Math.min(top, y);
        bottom = Math.max(bottom, y);
      }
    }
  }
  if (right < left || bottom < top) {
    return new Pair(src, mask);
  }
  const vertical = (right - left + 1) <= (bottom - top + 1) || src.h <= 1;
  if (vertical || src.w <= 1) {
    return removeMaskVertical(src, mask, backward);
  }
  const r = removeMaskVertical(transposeImg(src), transposePlane(mask), backward);
  return new Pair(transposeImg(r.img), r.mask !== undefined ? transposePlane(r.mask) : undefined);
}

// SeamCarver.carve; `mask` = 1 where the mask image is not black (threshold > 0 on gray), same size as the picture
export function seamCarve(src: SeamImage, targetW: number, targetH: number, mask: Uint8Array | undefined,
  backward: boolean, maskAsRemoval: boolean): SeamImage {
  let cur = src;
  let m: Plane | undefined = mask !== undefined ? new Plane(src.w, src.h, mask) : undefined;
  const tw = Math.max(1, targetW);
  const th = Math.max(1, targetH);
  if (maskAsRemoval && m !== undefined && hasMaskPixels(m)) {
    cur = removeMaskedArea(cur, m, backward).img;
    m = undefined;
  }
  let r = resizeWidth(cur, tw, m, backward);
  let t = transposeImg(r.img);
  const tm = r.mask !== undefined ? transposePlane(r.mask) : undefined;
  r = resizeWidth(t, th, tm, backward);
  t = transposeImg(r.img);
  return t;
}
