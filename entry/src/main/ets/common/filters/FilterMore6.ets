// Filter catalogue, batch 6: LookupFilter (GPUImageLookupFilter without a lookup texture), NeonFilter (Sharpen ->
// Sobel -> RGB chain), LowPolyFilter (Trickle.lowPoly: edge points + Delaunay triangles, filled or outlined) and
// ShuffleBlurFilter (Trickle.shuffleBlur: random pixel scatter). Trickle is a native library outside ./source: the two
// Trickle ones are rebuilt from what the original shows (edge-only points, outlines on transparent when Fill is off).
import { applyFilter, Img } from './FilterKernels';

function c01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

// GPUImageLookupFilter: mix(colour, lookup(colour), intensity); the second texture is never set by
// GPUFilterTransformation, so the lookup reads black (measured: intensity -1 doubles every channel)
function lookup(img: Img, intensity: number): Img {
  const d = img.d;
  const k = 1 - intensity;
  for (let i = 0; i < d.length; i += 4) {
    d[i] = c01(d[i] * k);
    d[i + 1] = c01(d[i + 1] * k);
    d[i + 2] = c01(d[i + 2] * k);
  }
  return img;
}

class Rng {
  private s: number;

  constructor(seed: number) {
    this.s = seed >>> 0;
  }

  next(): number {
    // xorshift32
    let x = this.s;
    x ^= x << 13;
    x >>>= 0;
    x ^= x >>> 17;
    x ^= x << 5;
    x >>>= 0;
    this.s = x;
    return x / 4294967296;
  }
}

// ---- Delaunay (Bowyer-Watson with neighbour walking; triangles kept counter-clockwise in screen coordinates)
class Mesh {
  px: Float64Array;
  py: Float64Array;
  tv: number[] = [];
  tn: number[] = [];
  alive: number[] = [];
  stamp: number[] = [];

  constructor(px: Float64Array, py: Float64Array) {
    this.px = px;
    this.py = py;
  }

  orient(a: number, b: number, cx: number, cy: number): number {
    const ax = this.px[a];
    const ay = this.py[a];
    return (this.px[b] - ax) * (cy - ay) - (this.py[b] - ay) * (cx - ax);
  }

  inCircle(t: number, x: number, y: number): boolean {
    const a = this.tv[t * 3];
    const b = this.tv[t * 3 + 1];
    const c = this.tv[t * 3 + 2];
    const adx = this.px[a] - x;
    const ady = this.py[a] - y;
    const bdx = this.px[b] - x;
    const bdy = this.py[b] - y;
    const cdx = this.px[c] - x;
    const cdy = this.py[c] - y;
    const det = (adx * adx + ady * ady) * (bdx * cdy - cdx * bdy) -
      (bdx * bdx + bdy * bdy) * (adx * cdy - cdx * ady) +
      (cdx * cdx + cdy * cdy) * (adx * bdy - bdx * ady);
    return det > 0;
  }

  add(a: number, b: number, c: number): number {
    const t = this.alive.length;
    this.tv.push(a, b, c);
    this.tn.push(-1, -1, -1);
    this.alive.push(1);
    this.stamp.push(0);
    return t;
  }

  locate(start: number, x: number, y: number): number {
    let t = start;
    for (let step = 0; step < 100000; step++) {
      let moved = false;
      for (let i = 0; i < 3; i++) {
        const a = this.tv[t * 3 + i];
        const b = this.tv[t * 3 + (i + 1) % 3];
        if (this.orient(a, b, x, y) < 0) {
          const nb = this.tn[t * 3 + i];
          if (nb < 0) {
            return this.scan(x, y);
          }
          t = nb;
          moved = true;
          break;
        }
      }
      if (!moved) {
        return t;
      }
    }
    return this.scan(x, y);
  }

  scan(x: number, y: number): number {
    for (let t = this.alive.length - 1; t >= 0; t--) {
      if (this.alive[t] === 0) {
        continue;
      }
      const a = this.tv[t * 3];
      const b = this.tv[t * 3 + 1];
      const c = this.tv[t * 3 + 2];
      if (this.orient(a, b, x, y) >= 0 && this.orient(b, c, x, y) >= 0 && this.orient(c, a, x, y) >= 0) {
        return t;
      }
    }
    return -1;
  }

  // inserts point p; returns one of the new triangles (or `last` when the point was skipped)
  insert(p: number, last: number, iter: number): number {
    const x = this.px[p];
    const y = this.py[p];
    const t0 = this.locate(last, x, y);
    if (t0 < 0 || !this.inCircle(t0, x, y)) {
      return last;
    }
    const bad: number[] = [t0];
    this.stamp[t0] = iter;
    for (let k = 0; k < bad.length; k++) {
      const t = bad[k];
      for (let i = 0; i < 3; i++) {
        const nb = this.tn[t * 3 + i];
        if (nb >= 0 && this.stamp[nb] !== iter && this.stamp[nb] !== -iter) {
          if (this.inCircle(nb, x, y)) {
            this.stamp[nb] = iter;
            bad.push(nb);
          } else {
            this.stamp[nb] = -iter;
          }
        }
      }
    }
    const byA: Map<number, number> = new Map();
    const byB: Map<number, number> = new Map();
    const made: number[] = [];
    for (let k = 0; k < bad.length; k++) {
      const t = bad[k];
      for (let i = 0; i < 3; i++) {
        const nb = this.tn[t * 3 + i];
        if (nb >= 0 && this.stamp[nb] === iter) {
          continue;
        }
        const a = this.tv[t * 3 + i];
        const b = this.tv[t * 3 + (i + 1) % 3];
        const nt = this.add(a, b, p);
        this.tn[nt * 3] = nb;
        if (nb >= 0) {
          for (let j = 0; j < 3; j++) {
            if (this.tn[nb * 3 + j] === t) {
              this.tn[nb * 3 + j] = nt;
            }
          }
        }
        byA.set(a, nt);
        byB.set(b, nt);
        made.push(nt);
      }
    }
    for (let k = 0; k < made.length; k++) {
      const nt = made[k];
      const a = this.tv[nt * 3];
      const b = this.tv[nt * 3 + 1];
      this.tn[nt * 3 + 1] = byA.get(b) ?? -1;
      this.tn[nt * 3 + 2] = byB.get(a) ?? -1;
    }
    for (let k = 0; k < bad.length; k++) {
      this.alive[bad[k]] = 0;
    }
    return made.length > 0 ? made[0] : last;
  }
}

function pixelAt(img: Img, x: number, y: number): number[] {
  const xi = Math.max(0, Math.min(img.w - 1, Math.round(x)));
  const yi = Math.max(0, Math.min(img.h - 1, Math.round(y)));
  const i = (yi * img.w + xi) * 4;
  return [img.d[i], img.d[i + 1], img.d[i + 2], img.d[i + 3]];
}

function fillTriangle(out: Img, x0: number, y0: number, x1: number, y1: number, x2: number, y2: number,
  c: number[]): void {
  const minX = Math.max(0, Math.floor(Math.min(x0, x1, x2)));
  const maxX = Math.min(out.w - 1, Math.ceil(Math.max(x0, x1, x2)));
  const minY = Math.max(0, Math.floor(Math.min(y0, y1, y2)));
  const maxY = Math.min(out.h - 1, Math.ceil(Math.max(y0, y1, y2)));
  const area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
  if (Math.abs(area) < 1e-9) {
    return;
  }
  const eps = -0.5 * Math.abs(area) / Math.max(1, Math.hypot(x1 - x0, y1 - y0) + Math.hypot(x2 - x1, y2 - y1) +
    Math.hypot(x0 - x2, y0 - y2));
  for (let y = minY; y <= maxY; y++) {
    const py = y + 0.5;
    for (let x = minX; x <= maxX; x++) {
      const px = x + 0.5;
      let w0 = (x1 - px) * (y2 - py) - (y1 - py) * (x2 - px);
      let w1 = (x2 - px) * (y0 - py) - (y2 - py) * (x0 - px);
      let w2 = (x0 - px) * (y1 - py) - (y0 - py) * (x1 - px);
      if (area < 0) {
        w0 = -w0;
        w1 = -w1;
        w2 = -w2;
      }
      if (w0 >= eps && w1 >= eps && w2 >= eps) {
        const i = (y * out.w + x) * 4;
        out.d[i] = c[0];
        out.d[i + 1] = c[1];
        out.d[i + 2] = c[2];
        out.d[i + 3] = c[3];
      }
    }
  }
}

function drawLine(out: Img, xa: number, ya: number, xb: number, yb: number, c: number[]): void {
  let x0 = Math.round(xa);
  let y0 = Math.round(ya);
  const x1 = Math.round(xb);
  const y1 = Math.round(yb);
  const dx = Math.abs(x1 - x0);
  const dy = -Math.abs(y1 - y0);
  const sx = x0 < x1 ? 1 : -1;
  const sy = y0 < y1 ? 1 : -1;
  let err = dx + dy;
  for (let guard = 0; guard < 100000; guard++) {
    if (x0 >= 0 && y0 >= 0 && x0 < out.w && y0 < out.h) {
      const i = (y0 * out.w + x0) * 4;
      out.d[i] = c[0];
      out.d[i + 1] = c[1];
      out.d[i + 2] = c[2];
      out.d[i + 3] = c[3];
    }
    if (x0 === x1 && y0 === y1) {
      break;
    }
    const e2 = 2 * err;
    if (e2 >= dy) {
      err += dy;
      x0 += sx;
    }
    if (e2 <= dx) {
      err += dx;
      y0 += sy;
    }
  }
}

// Trickle.lowPoly(alphaOrPointCount, fill): Sobel edge pixels as candidate points, `count` of them picked at random
// (a value <= 1 is a fraction of the candidates), image corners and border points added, Delaunay triangles painted with
// the colour under their centroid: filled, or as outlines on a transparent bitmap
function lowPoly(img: Img, alphaOrCount: number, fill: boolean): Img {
  const w = img.w;
  const h = img.h;
  if (w < 3 || h < 3) {
    return img;
  }
  const d = img.d;
  const lumA = new Float32Array(w * h);
  for (let i = 0, p = 0; p < w * h; i += 4, p++) {
    lumA[p] = (d[i] * 0.299 + d[i + 1] * 0.587 + d[i + 2] * 0.114) * 255;
  }
  const cand: number[] = [];
  for (let y = 1; y < h - 1; y++) {
    for (let x = 1; x < w - 1; x++) {
      const p = y * w + x;
      const gx = lumA[p - w + 1] + 2 * lumA[p + 1] + lumA[p + w + 1] - lumA[p - w - 1] - 2 * lumA[p - 1] -
        lumA[p + w - 1];
      const gy = lumA[p + w - 1] + 2 * lumA[p + w] + lumA[p + w + 1] - lumA[p - w - 1] - 2 * lumA[p - w] -
        lumA[p - w + 1];
      if (gx * gx + gy * gy > 1600) {
        cand.push(p);
      }
    }
  }
  const rng = new Rng(0x9E3779B9);
  const want = alphaOrCount <= 1 ? Math.round(cand.length * Math.max(0, alphaOrCount)) : Math.round(alphaOrCount);
  const n = Math.min(want, cand.length);
  for (let i = 0; i < n; i++) {
    const j = i + Math.floor(rng.next() * (cand.length - i));
    const t = cand[i];
    cand[i] = cand[j];
    cand[j] = t;
  }
  const xs: number[] = [0, w - 1, 0, w - 1];
  const ys: number[] = [0, 0, h - 1, h - 1];
  const stepX = Math.max(8, Math.floor(w / 10));
  const stepY = Math.max(8, Math.floor(h / 10));
  for (let x = stepX; x < w - 1; x += stepX) {
    xs.push(x, x);
    ys.push(0, h - 1);
  }
  for (let y = stepY; y < h - 1; y += stepY) {
    xs.push(0, w - 1);
    ys.push(y, y);
  }
  for (let i = 0; i < n; i++) {
    xs.push(cand[i] % w);
    ys.push(Math.floor(cand[i] / w));
  }
  // grid-bucket serpentine order keeps the walk short
  const cell = Math.max(8, Math.ceil(Math.sqrt(w * h / Math.max(1, xs.length)) * 4));
  const order: number[] = xs.map((_x: number, i: number) => i);
  const key = (i: number): number => {
    const row = Math.floor(ys[i] / cell);
    const col = Math.floor(xs[i] / cell);
    return row * 100000 + ((row & 1) === 0 ? col : 99999 - col);
  };
  order.sort((a: number, b: number) => key(a) - key(b));
  const total = xs.length;
  const px = new Float64Array(total + 3);
  const py = new Float64Array(total + 3);
  for (let k = 0; k < total; k++) {
    const i = order[k];
    // a tiny deterministic jitter avoids exactly collinear / cocircular pixel points
    px[k] = xs[i] + (rng.next() - 0.5) * 1e-3;
    py[k] = ys[i] + (rng.next() - 0.5) * 1e-3;
  }
  const m = Math.max(w, h) * 20;
  px[total] = -m;
  py[total] = -m;
  px[total + 1] = m;
  py[total + 1] = -m;
  px[total + 2] = 0;
  py[total + 2] = m;
  const mesh = new Mesh(px, py);
  let last = mesh.add(total, total + 1, total + 2);
  for (let k = 0; k < total; k++) {
    last = mesh.insert(k, last, k + 1);
  }
  const out = new Img(w, h);
  if (fill) {
    out.d.set(d);
  }
  for (let t = 0; t < mesh.alive.length; t++) {
    if (mesh.alive[t] === 0) {
      continue;
    }
    const a = mesh.tv[t * 3];
    const b = mesh.tv[t * 3 + 1];
    const c = mesh.tv[t * 3 + 2];
    if (a >= total || b >= total || c >= total) {
      continue;
    }
    const col = pixelAt(img, (px[a] + px[b] + px[c]) / 3, (py[a] + py[b] + py[c]) / 3);
    if (fill) {
      fillTriangle(out, px[a], py[a], px[b], py[b], px[c], py[c], col);
    } else {
      drawLine(out, px[a], py[a], px[b], py[b], col);
      drawLine(out, px[b], py[b], px[c], py[c], col);
      drawLine(out, px[c], py[c], px[a], py[a], col);
    }
  }
  return out;
}

// Trickle.shuffleBlur(threshold, strength): every pixel whose random draw in -1..1 is below the threshold takes the
// colour of a random pixel nearby
function shuffleBlur(img: Img, strength: number, threshold: number): Img {
  const w = img.w;
  const h = img.h;
  // scatter size matched to the original's preview (default radius 35 -> about 2.5 % of the longer side)
  const r = strength * Math.max(w, h) * 0.15;
  if (r <= 0) {
    return img;
  }
  const d = img.d;
  const out = new Img(w, h);
  out.d.set(d);
  const rng = new Rng(0x1234567);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      if (rng.next() * 2 - 1 > threshold) {
        rng.next();
        rng.next();
        continue;
      }
      const sx = Math.max(0, Math.min(w - 1, Math.round(x + (rng.next() * 2 - 1) * r)));
      const sy = Math.max(0, Math.min(h - 1, Math.round(y + (rng.next() * 2 - 1) * r)));
      const o = (y * w + x) * 4;
      const s = (sy * w + sx) * 4;
      out.d[o] = d[s];
      out.d[o + 1] = d[s + 1];
      out.d[o + 2] = d[s + 2];
      out.d[o + 3] = d[s + 3];
    }
  }
  return out;
}

const SHUFFLE_RAD_1 = 0.001;
const SHUFFLE_RAD_2 = 0.005;
const SHUFFLE_STEP = 0.005;

export function applyMore6(img: Img, id: string, v: number[], scale: number): Img | undefined {
  switch (id) {
    case 'Lookup':
      return lookup(img, v[0] ?? -1);
    case 'Neon': {
      let r = applyFilter(img, 'Sharpen', [v[1] ?? 0.26], scale);
      r = applyFilter(r, 'SobelEdgeDetection', [v[0] ?? 1], scale);
      return applyFilter(r, 'RGB', [(v[2] ?? 0xFFFF00FF) >>> 0], scale);
    }
    case 'LowPoly':
      // LowPolyFilter passes value.first.roundToInt() whatever the bitmap size
      return lowPoly(img, Math.round(v[0] ?? 2000), (v[1] ?? 1) !== 0);
    case 'ShuffleBlur': {
      const idx = Math.round(v[0] ?? 35);
      const strength = idx <= 0 ? 0 : (idx === 1 ? SHUFFLE_RAD_1 : SHUFFLE_RAD_2 + SHUFFLE_STEP * (idx - 2));
      return shuffleBlur(img, strength, v[1] ?? 1);
    }
    default:
      return undefined;
  }
}
