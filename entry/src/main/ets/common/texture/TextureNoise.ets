// Shared maths for the texture engine: java.util.Random (exact, 48-bit LCG split in two 24-bit halves), JH Labs
// ImageMath helpers, gradient noise (2D/3D), fBm / turbulence, Voronoi, and ARGB colour helpers.

const TWO24 = 16777216;
const M_HI = 0x5DE;
const M_LO = 0xECE66D;

// java.util.Random
export class JRandom {
  hi: number = 0;
  lo: number = 0;

  constructor(seed: number) {
    this.setSeed(seed);
  }

  setSeed(seed: number): void {
    // (seed ^ 0x5DEECE66D) & ((1 << 48) - 1) with seed a Java long (here an int or a double integer)
    const s = Math.trunc(seed);
    let lo = ((s % TWO24) + TWO24) % TWO24;
    let hi = Math.floor((s - (s % TWO24)) / TWO24);
    hi = ((hi % TWO24) + TWO24) % TWO24;
    if (s < 0 && (s % TWO24) !== 0) {
      hi = (hi + TWO24 - 1) % TWO24;
      lo = ((s % TWO24) + TWO24) % TWO24;
    }
    this.lo = (lo ^ M_LO) & 0xFFFFFF;
    this.hi = (hi ^ M_HI) & 0xFFFFFF;
  }

  next(bits: number): number {
    const lo = this.lo * M_LO + 0xB;
    const carry = Math.floor(lo / TWO24);
    const newLo = lo - carry * TWO24;
    const hiSum = this.hi * M_LO + this.lo * M_HI + carry;
    const newHi = hiSum % TWO24;
    this.lo = newLo;
    this.hi = newHi;
    // (int)(seed >>> (48 - bits))
    const v = newHi * TWO24 + newLo;
    const shifted = Math.floor(v / Math.pow(2, 48 - bits));
    return shifted | 0;
  }

  nextFloat(): number {
    return (this.next(24) >>> 0) / TWO24;
  }

  nextInt(): number {
    return this.next(32);
  }
}

// ImageMath
export function clamp01(x: number): number {
  return x < 0 ? 0 : (x > 1 ? 1 : x);
}

export function clampI(x: number, lo: number, hi: number): number {
  return x < lo ? lo : (x > hi ? hi : x);
}

export function smoothStep(a: number, b: number, x: number): number {
  if (x < a) {
    return 0;
  }
  if (x >= b) {
    return 1;
  }
  const t = (x - a) / (b - a);
  return t * t * (3 - 2 * t);
}

export function smoothPulse(a1: number, a2: number, b1: number, b2: number, x: number): number {
  if (x < a1 || x >= b2) {
    return 0;
  }
  if (x >= a2) {
    if (x < b1) {
      return 1;
    }
    const t = (x - b1) / (b2 - b1);
    return 1 - t * t * (3 - 2 * t);
  }
  const t = (x - a1) / (a2 - a1);
  return t * t * (3 - 2 * t);
}

export function gainF(a: number, b: number): number {
  const c = (1 / b - 2) * (1 - 2 * a);
  if (a < 0.5) {
    return a / (c + 1);
  }
  return (c - a) / (c - 1);
}

export function biasF(a: number, b: number): number {
  return a / ((1 / b - 2) * (1 - a) + 1);
}

export function modF(a: number, b: number): number {
  const n = Math.floor(a / b);
  const r = a - n * b;
  return r < 0 ? r + b : r;
}

export function fract(x: number): number {
  return x - Math.floor(x);
}

// integer hash -> [0, 1)
export function hash2(ix: number, iy: number, seed: number): number {
  let h = Math.imul(ix | 0, 374761393) ^ Math.imul(iy | 0, 668265263) ^ Math.imul(seed | 0, 1274126177);
  h = Math.imul(h ^ (h >>> 13), 1103515245);
  h ^= h >>> 16;
  return (h >>> 0) / 4294967296;
}

export function hash1(i: number, seed: number): number {
  return hash2(i, 0x51ED27, seed);
}

// gradient noise (improved Perlin, 2D / 3D) on a fixed permutation
const PERM: Int32Array = buildPerm();

function buildPerm(): Int32Array {
  const p = new Int32Array(512);
  const r = new JRandom(1337);
  const base: number[] = [];
  for (let i = 0; i < 256; i++) {
    base.push(i);
  }
  for (let i = 255; i > 0; i--) {
    const j = Math.floor(r.nextFloat() * (i + 1));
    const t = base[i];
    base[i] = base[j];
    base[j] = t;
  }
  for (let i = 0; i < 512; i++) {
    p[i] = base[i & 255];
  }
  return p;
}

function fade(t: number): number {
  return t * t * t * (t * (t * 6 - 15) + 10);
}

function grad2(h: number, x: number, y: number): number {
  switch (h & 7) {
    case 0:
      return x + y;
    case 1:
      return -x + y;
    case 2:
      return x - y;
    case 3:
      return -x - y;
    case 4:
      return x * 1.4142;
    case 5:
      return -x * 1.4142;
    case 6:
      return y * 1.4142;
    default:
      return -y * 1.4142;
  }
}

// ~[-1, 1]
export function noise2(x: number, y: number): number {
  const fx = Math.floor(x);
  const fy = Math.floor(y);
  const X = fx & 255;
  const Y = fy & 255;
  const xf = x - fx;
  const yf = y - fy;
  const u = fade(xf);
  const v = fade(yf);
  const aa = PERM[PERM[X] + Y];
  const ab = PERM[PERM[X] + Y + 1];
  const ba = PERM[PERM[X + 1] + Y];
  const bb = PERM[PERM[X + 1] + Y + 1];
  const x1 = grad2(aa, xf, yf) + u * (grad2(ba, xf - 1, yf) - grad2(aa, xf, yf));
  const x2 = grad2(ab, xf, yf - 1) + u * (grad2(bb, xf - 1, yf - 1) - grad2(ab, xf, yf - 1));
  return (x1 + v * (x2 - x1)) * 0.75;
}

function grad3(h: number, x: number, y: number, z: number): number {
  const hh = h & 15;
  const u = hh < 8 ? x : y;
  const v = hh < 4 ? y : (hh === 12 || hh === 14 ? x : z);
  return ((hh & 1) === 0 ? u : -u) + ((hh & 2) === 0 ? v : -v);
}

export function noise3(x: number, y: number, z: number): number {
  const fx = Math.floor(x);
  const fy = Math.floor(y);
  const fz = Math.floor(z);
  const X = fx & 255;
  const Y = fy & 255;
  const Z = fz & 255;
  x -= fx;
  y -= fy;
  z -= fz;
  const u = fade(x);
  const v = fade(y);
  const w = fade(z);
  const A = PERM[X] + Y;
  const AA = PERM[A] + Z;
  const AB = PERM[A + 1] + Z;
  const B = PERM[X + 1] + Y;
  const BA = PERM[B] + Z;
  const BB = PERM[B + 1] + Z;
  const l1 = grad3(PERM[AA], x, y, z) + u * (grad3(PERM[BA], x - 1, y, z) - grad3(PERM[AA], x, y, z));
  const l2 = grad3(PERM[AB], x, y - 1, z) + u * (grad3(PERM[BB], x - 1, y - 1, z) - grad3(PERM[AB], x, y - 1, z));
  const l3 = grad3(PERM[AA + 1], x, y, z - 1) +
    u * (grad3(PERM[BA + 1], x - 1, y, z - 1) - grad3(PERM[AA + 1], x, y, z - 1));
  const l4 = grad3(PERM[AB + 1], x, y - 1, z - 1) +
    u * (grad3(PERM[BB + 1], x - 1, y - 1, z - 1) - grad3(PERM[AB + 1], x, y - 1, z - 1));
  const m1 = l1 + v * (l2 - l1);
  const m2 = l3 + v * (l4 - l3);
  return m1 + w * (m2 - m1);
}

// seeded 2D noise: the seed moves the sampling window
export function snoise(x: number, y: number, seed: number): number {
  const ox = hash1(seed, 11) * 4096;
  const oy = hash1(seed, 23) * 4096;
  return noise2(x + ox, y + oy);
}

// fBm, ~[-1, 1]
export function fbm(x: number, y: number, seed: number, octaves: number, lac: number = 2, gain: number = 0.5): number {
  let sum = 0;
  let amp = 1;
  let norm = 0;
  let f = 1;
  for (let i = 0; i < octaves; i++) {
    sum += snoise(x * f, y * f, seed + i * 31) * amp;
    norm += amp;
    amp *= gain;
    f *= lac;
  }
  return sum / norm;
}

// 0..1 fBm
export function fbm01(x: number, y: number, seed: number, octaves: number): number {
  return clamp01(fbm(x, y, seed, octaves) * 0.5 + 0.5);
}

// ridged multifractal 0..1 (1 on the ridges)
export function ridged(x: number, y: number, seed: number, octaves: number): number {
  let sum = 0;
  let amp = 0.5;
  let f = 1;
  let norm = 0;
  for (let i = 0; i < octaves; i++) {
    const n = 1 - Math.abs(snoise(x * f, y * f, seed + i * 17));
    sum += n * n * amp;
    norm += amp;
    amp *= 0.5;
    f *= 2;
  }
  return sum / norm;
}

// JH Labs com.jhlabs.math.Noise: classic Perlin noise (random unit gradients, s-curve, * 1.5). JH seeds its tables
// from an unseeded java.util.Random, so every Android run differs in detail; a fixed seed is used here.
const JB = 0x100;
const JBM = 0xff;
const JN = 0x1000;
const JP: Int32Array = new Int32Array(JB + JB + 2);
const JG1: Float64Array = new Float64Array(JB + JB + 2);
const JG2: Float64Array = new Float64Array((JB + JB + 2) * 2);
const JG3: Float64Array = new Float64Array((JB + JB + 2) * 3);
let jhReady = false;

function jhInit(): void {
  jhReady = true;
  const r = new JRandom(0x1D5EED);
  const rnd = (): number => r.nextInt() & 0x7fffffff;
  for (let i = 0; i < JB; i++) {
    JP[i] = i;
    JG1[i] = ((rnd() % (JB + JB)) - JB) / JB;
    let a = ((rnd() % (JB + JB)) - JB) / JB;
    let b = ((rnd() % (JB + JB)) - JB) / JB;
    let s = Math.sqrt(a * a + b * b);
    JG2[i * 2] = s === 0 ? 0 : a / s;
    JG2[i * 2 + 1] = s === 0 ? 0 : b / s;
    a = ((rnd() % (JB + JB)) - JB) / JB;
    b = ((rnd() % (JB + JB)) - JB) / JB;
    const c = ((rnd() % (JB + JB)) - JB) / JB;
    s = Math.sqrt(a * a + b * b + c * c);
    JG3[i * 3] = s === 0 ? 0 : a / s;
    JG3[i * 3 + 1] = s === 0 ? 0 : b / s;
    JG3[i * 3 + 2] = s === 0 ? 0 : c / s;
  }
  for (let i = JB - 1; i >= 0; i--) {
    const k = JP[i];
    const j = rnd() % JB;
    JP[i] = JP[j];
    JP[j] = k;
  }
  for (let i = 0; i < JB + 2; i++) {
    JP[JB + i] = JP[i];
    JG1[JB + i] = JG1[i];
    JG2[(JB + i) * 2] = JG2[i * 2];
    JG2[(JB + i) * 2 + 1] = JG2[i * 2 + 1];
    for (let j = 0; j < 3; j++) {
      JG3[(JB + i) * 3 + j] = JG3[i * 3 + j];
    }
  }
}

function sCurve(t: number): number {
  return t * t * (3 - 2 * t);
}

// Noise.noise1: 1D Perlin noise (* 2.3)
export function jhNoise1(x: number): number {
  if (!jhReady) {
    jhInit();
  }
  const t = x + JN;
  const bx0 = Math.trunc(t) & JBM;
  const bx1 = (bx0 + 1) & JBM;
  const rx0 = t - Math.trunc(t);
  const rx1 = rx0 - 1;
  const sx = sCurve(rx0);
  const u = rx0 * JG1[JP[bx0]];
  const v = rx1 * JG1[JP[bx1]];
  return 2.3 * (u + sx * (v - u));
}

export function jhNoise2(x: number, y: number): number {
  if (!jhReady) {
    jhInit();
  }
  let t = x + JN;
  const bx0 = Math.trunc(t) & JBM;
  const bx1 = (bx0 + 1) & JBM;
  const rx0 = t - Math.trunc(t);
  const rx1 = rx0 - 1;
  t = y + JN;
  const by0 = Math.trunc(t) & JBM;
  const by1 = (by0 + 1) & JBM;
  const ry0 = t - Math.trunc(t);
  const ry1 = ry0 - 1;
  const i = JP[bx0];
  const j = JP[bx1];
  const b00 = JP[i + by0];
  const b10 = JP[j + by0];
  const b01 = JP[i + by1];
  const b11 = JP[j + by1];
  const sx = sCurve(rx0);
  const sy = sCurve(ry0);
  let u = rx0 * JG2[b00 * 2] + ry0 * JG2[b00 * 2 + 1];
  let v = rx1 * JG2[b10 * 2] + ry0 * JG2[b10 * 2 + 1];
  const a = u + sx * (v - u);
  u = rx0 * JG2[b01 * 2] + ry1 * JG2[b01 * 2 + 1];
  v = rx1 * JG2[b11 * 2] + ry1 * JG2[b11 * 2 + 1];
  const b = u + sx * (v - u);
  return 1.5 * (a + sy * (b - a));
}

export function jhNoise3(x: number, y: number, z: number): number {
  if (!jhReady) {
    jhInit();
  }
  let t = x + JN;
  const bx0 = Math.trunc(t) & JBM;
  const bx1 = (bx0 + 1) & JBM;
  const rx0 = t - Math.trunc(t);
  const rx1 = rx0 - 1;
  t = y + JN;
  const by0 = Math.trunc(t) & JBM;
  const by1 = (by0 + 1) & JBM;
  const ry0 = t - Math.trunc(t);
  const ry1 = ry0 - 1;
  t = z + JN;
  const bz0 = Math.trunc(t) & JBM;
  const bz1 = (bz0 + 1) & JBM;
  const rz0 = t - Math.trunc(t);
  const rz1 = rz0 - 1;
  const i = JP[bx0];
  const j = JP[bx1];
  const b00 = JP[i + by0];
  const b10 = JP[j + by0];
  const b01 = JP[i + by1];
  const b11 = JP[j + by1];
  const st = sCurve(rx0);
  const sy = sCurve(ry0);
  const sz = sCurve(rz0);
  const dot = (q: number, rx: number, ry: number, rz: number): number =>
    rx * JG3[q * 3] + ry * JG3[q * 3 + 1] + rz * JG3[q * 3 + 2];
  let u = dot(b00 + bz0, rx0, ry0, rz0);
  let v = dot(b10 + bz0, rx1, ry0, rz0);
  let a = u + st * (v - u);
  u = dot(b01 + bz0, rx0, ry1, rz0);
  v = dot(b11 + bz0, rx1, ry1, rz0);
  let b = u + st * (v - u);
  const c = a + sy * (b - a);
  u = dot(b00 + bz1, rx0, ry0, rz1);
  v = dot(b10 + bz1, rx1, ry0, rz1);
  a = u + st * (v - u);
  u = dot(b01 + bz1, rx0, ry1, rz1);
  v = dot(b11 + bz1, rx1, ry1, rz1);
  b = u + st * (v - u);
  const d = a + sy * (b - a);
  return 1.5 * (c + sz * (d - c));
}

// JH Labs Noise.turbulence2
export function jhTurbulence2(x: number, y: number, octaves: number): number {
  let t = 0;
  for (let f = 1; f <= octaves; f *= 2) {
    t += Math.abs(jhNoise2(f * x, f * y)) / f;
  }
  return t;
}

// Voronoi: results in the module fields
export let VF1: number = 0;
export let VF2: number = 0;
export let VCX: number = 0;
export let VCY: number = 0;
export let VID: number = 0;

export function voronoi(x: number, y: number, seed: number, jitter: number): void {
  const ix = Math.floor(x);
  const iy = Math.floor(y);
  let f1 = 1e9;
  let f2 = 1e9;
  let cx = 0;
  let cy = 0;
  let id = 0;
  for (let j = -1; j <= 1; j++) {
    for (let i = -1; i <= 1; i++) {
      const gx = ix + i;
      const gy = iy + j;
      const px = gx + 0.5 + (hash2(gx, gy, seed) - 0.5) * jitter;
      const py = gy + 0.5 + (hash2(gx, gy, seed + 7) - 0.5) * jitter;
      const dx = px - x;
      const dy = py - y;
      const d = Math.sqrt(dx * dx + dy * dy);
      if (d < f1) {
        f2 = f1;
        f1 = d;
        cx = px;
        cy = py;
        id = hash2(gx, gy, seed + 3);
      } else if (d < f2) {
        f2 = d;
      }
    }
  }
  VF1 = f1;
  VF2 = f2;
  VCX = cx;
  VCY = cy;
  VID = id;
}

// colours (ARGB numbers)
export function argb(a: number, r: number, g: number, b: number): number {
  return ((clampI(Math.round(a), 0, 255) << 24) | (clampI(Math.round(r), 0, 255) << 16) |
    (clampI(Math.round(g), 0, 255) << 8) | clampI(Math.round(b), 0, 255)) >>> 0;
}

export function rgb(r: number, g: number, b: number): number {
  return argb(255, r, g, b);
}

export function ca(c: number): number {
  return (c >>> 24) & 255;
}

export function cr(c: number): number {
  return (c >>> 16) & 255;
}

export function cg(c: number): number {
  return (c >>> 8) & 255;
}

export function cb(c: number): number {
  return c & 255;
}

export function mix(a: number, b: number, t: number): number {
  const k = clamp01(t);
  return argb(ca(a) + (ca(b) - ca(a)) * k, cr(a) + (cr(b) - cr(a)) * k, cg(a) + (cg(b) - cg(a)) * k,
    cb(a) + (cb(b) - cb(a)) * k);
}

// piecewise linear ramp over the colours, t in 0..1
export function ramp(cs: number[], t: number): number {
  if (cs.length === 0) {
    return 0xFF000000;
  }
  if (cs.length === 1) {
    return cs[0];
  }
  const k = clamp01(t) * (cs.length - 1);
  const i = Math.min(cs.length - 2, Math.floor(k));
  return mix(cs[i], cs[i + 1], k - i);
}

export function scaleRgb(c: number, k: number): number {
  return argb(ca(c), cr(c) * k, cg(c) * k, cb(c) * k);
}

export function addRgb(c: number, d: number, k: number): number {
  return argb(ca(c), cr(c) + cr(d) * k, cg(c) + cg(d) * k, cb(c) + cb(d) * k);
}

// screen blend of d onto c by k
export function screen(c: number, d: number, k: number): number {
  const kk = clamp01(k);
  const r = 255 - (255 - cr(c)) * (255 - cr(d) * kk) / 255;
  const g = 255 - (255 - cg(c)) * (255 - cg(d) * kk) / 255;
  const b = 255 - (255 - cb(c)) * (255 - cb(d) * kk) / 255;
  return argb(ca(c), r, g, b);
}

// a contrast curve around 0.5 (k = 1 identity)
export function contrastF(t: number, k: number): number {
  return clamp01((t - 0.5) * k + 0.5);
}

export function hsvToRgb(h: number, s: number, v: number): number {
  const hh = modF(h, 1) * 6;
  const i = Math.floor(hh);
  const f = hh - i;
  const p = v * (1 - s);
  const q = v * (1 - s * f);
  const t = v * (1 - s * (1 - f));
  let r = 0;
  let g = 0;
  let b = 0;
  switch (i) {
    case 0:
      r = v; g = t; b = p;
      break;
    case 1:
      r = q; g = v; b = p;
      break;
    case 2:
      r = p; g = v; b = t;
      break;
    case 3:
      r = p; g = q; b = v;
      break;
    case 4:
      r = t; g = p; b = v;
      break;
    default:
      r = v; g = p; b = q;
      break;
  }
  return rgb(r * 255, g * 255, b * 255);
}
