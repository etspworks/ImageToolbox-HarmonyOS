// 2D port of FastNoiseLite (Jordan Peck, MIT) as used by ImageToolboxLibs fast-noise (FastNoise.generateNoiseImage):
// noise types, fractals, cellular, domain warp. The gradient table is FastNoiseLite's (24 directions every 15 deg
// from 82.5 deg, x5, plus 8 diagonal ones); the random-vector table (cellular jitter, warp) is generated here with a
// fixed seed because the original constants are not available in this project.

export class NoiseParams {
  seed: number = 1337;
  frequency: number = 0.01;
  noiseType: number = 0; // OpenSimplex2, OpenSimplex2S, Cellular, Perlin, ValueCubic, Value
  rotationType3D: number = 0; // None, ImproveXYPlanes, ImproveXZPlanes (3D only: no effect on images)
  fractalType: number = 0; // None, FBm, Ridged, PingPong, DomainWarpProgressive, DomainWarpIndependent
  fractalOctaves: number = 3;
  fractalLacunarity: number = 2;
  fractalGain: number = 0.5;
  fractalWeightedStrength: number = 0;
  fractalPingPongStrength: number = 2;
  cellularDistanceFunction: number = 1; // Euclidean, EuclideanSq, Manhattan, Hybrid
  cellularReturnType: number = 1; // CellValue, Distance, Distance2, Distance2Add, Distance2Sub, Distance2Mul, Distance2Div
  cellularJitter: number = 1;
  domainWarpType: number = 0; // OpenSimplex2, OpenSimplex2Reduced, BasicGrid
  domainWarpAmp: number = 1;

  copy(): NoiseParams {
    const p = new NoiseParams();
    p.seed = this.seed;
    p.frequency = this.frequency;
    p.noiseType = this.noiseType;
    p.rotationType3D = this.rotationType3D;
    p.fractalType = this.fractalType;
    p.fractalOctaves = this.fractalOctaves;
    p.fractalLacunarity = this.fractalLacunarity;
    p.fractalGain = this.fractalGain;
    p.fractalWeightedStrength = this.fractalWeightedStrength;
    p.fractalPingPongStrength = this.fractalPingPongStrength;
    p.cellularDistanceFunction = this.cellularDistanceFunction;
    p.cellularReturnType = this.cellularReturnType;
    p.cellularJitter = this.cellularJitter;
    p.domainWarpType = this.domainWarpType;
    p.domainWarpAmp = this.domainWarpAmp;
    return p;
  }

  key(): string {
    return [this.seed, this.frequency, this.noiseType, this.rotationType3D, this.fractalType, this.fractalOctaves,
      this.fractalLacunarity, this.fractalGain, this.fractalWeightedStrength, this.fractalPingPongStrength,
      this.cellularDistanceFunction, this.cellularReturnType, this.cellularJitter, this.domainWarpType,
      this.domainWarpAmp].join('|');
  }

  toArray(): number[] {
    return [this.seed, this.frequency, this.noiseType, this.rotationType3D, this.fractalType, this.fractalOctaves,
      this.fractalLacunarity, this.fractalGain, this.fractalWeightedStrength, this.fractalPingPongStrength,
      this.cellularDistanceFunction, this.cellularReturnType, this.cellularJitter, this.domainWarpType,
      this.domainWarpAmp];
  }
}

export const NOISE_TYPES: string[] = ['OpenSimplex2', 'OpenSimplex2S', 'Cellular', 'Perlin', 'ValueCubic', 'Value'];
export const FRACTAL_TYPES: string[] = ['None', 'FBm', 'Ridged', 'PingPong', 'DomainWarpProgressive',
  'DomainWarpIndependent'];
export const CELLULAR_DISTANCE: string[] = ['Euclidean', 'EuclideanSq', 'Manhattan', 'Hybrid'];
export const CELLULAR_RETURN: string[] = ['CellValue', 'Distance', 'Distance2', 'Distance2Add', 'Distance2Sub',
  'Distance2Mul', 'Distance2Div'];
export const DOMAIN_WARP_TYPES: string[] = ['OpenSimplex2', 'OpenSimplex2Reduced', 'BasicGrid'];

const PRIME_X = 501125321;
const PRIME_Y = 1136930381;
const SQRT3 = 1.7320508075688772;
const G2 = (3 - SQRT3) / 6;
const F2 = 0.5 * (SQRT3 - 1);

function buildGradients(): Float32Array {
  const g = new Float32Array(256);
  let k = 0;
  for (let r = 0; r < 5; r++) {
    for (let i = 0; i < 24; i++) {
      const a = (82.5 - 15 * i) * Math.PI / 180;
      g[k++] = Math.cos(a);
      g[k++] = Math.sin(a);
    }
  }
  const d = [0.38268343236509, 0.923879532511287, 0.923879532511287, 0.38268343236509, 0.923879532511287,
    -0.38268343236509, 0.38268343236509, -0.923879532511287, -0.38268343236509, -0.923879532511287,
    -0.923879532511287, -0.38268343236509, -0.923879532511287, 0.38268343236509, -0.38268343236509,
    0.923879532511287];
  for (let i = 0; i < 16; i++) {
    g[k++] = d[i];
  }
  return g;
}

function buildRandVecs(): Float32Array {
  const v = new Float32Array(512);
  let s = 0x9E3779B9 | 0;
  for (let i = 0; i < 256; i++) {
    s = (Math.imul(s, 1664525) + 1013904223) | 0;
    const a = ((s >>> 0) / 4294967296) * Math.PI * 2;
    v[i * 2] = Math.cos(a);
    v[i * 2 + 1] = Math.sin(a);
  }
  return v;
}

const GRAD2D: Float32Array = buildGradients();
const RAND2D: Float32Array = buildRandVecs();

function fastFloor(f: number): number {
  return f >= 0 ? Math.trunc(f) : Math.trunc(f) - 1;
}

function fastRound(f: number): number {
  return f >= 0 ? Math.trunc(f + 0.5) : Math.trunc(f - 0.5);
}

function lerp(a: number, b: number, t: number): number {
  return a + t * (b - a);
}

function interpHermite(t: number): number {
  return t * t * (3 - 2 * t);
}

function interpQuintic(t: number): number {
  return t * t * t * (t * (t * 6 - 15) + 10);
}

function cubicLerp(a: number, b: number, c: number, d: number, t: number): number {
  const p = (d - c) - (a - b);
  return t * t * t * p + t * t * ((a - b) - p) + t * (c - a) + b;
}

function pingPong(t: number): number {
  t -= Math.trunc(t * 0.5) * 2;
  return t < 1 ? t : 2 - t;
}

function hash(seed: number, xp: number, yp: number): number {
  return Math.imul(seed ^ xp ^ yp, 0x27d4eb2d);
}

function valCoord(seed: number, xp: number, yp: number): number {
  let h = hash(seed, xp, yp);
  h = Math.imul(h, h);
  h ^= h << 19;
  return h * (1 / 2147483648.0);
}

function gradCoord(seed: number, xp: number, yp: number, xd: number, yd: number): number {
  let h = hash(seed, xp, yp);
  h ^= h >> 15;
  h &= 127 << 1;
  return xd * GRAD2D[h] + yd * GRAD2D[h | 1];
}

function mulPrime(v: number, p: number): number {
  return Math.imul(v, p);
}

export class FastNoiseLite {
  private p: NoiseParams;
  private bounding: number = 1 / 1.75;

  constructor(p: NoiseParams) {
    this.p = p;
    const gain = Math.abs(p.fractalGain);
    let amp = gain;
    let ampFractal = 1;
    for (let i = 1; i < p.fractalOctaves; i++) {
      ampFractal += amp;
      amp *= gain;
    }
    this.bounding = 1 / ampFractal;
  }

  // GetNoise(x, y): TransformNoiseCoordinate + fractal
  getNoise(x: number, y: number): number {
    const p = this.p;
    x *= p.frequency;
    y *= p.frequency;
    if (p.noiseType === 0 || p.noiseType === 1) {
      const t = (x + y) * F2;
      x += t;
      y += t;
    }
    switch (p.fractalType) {
      case 1:
        return this.genFBm(x, y);
      case 2:
        return this.genRidged(x, y);
      case 3:
        return this.genPingPong(x, y);
      default:
        return this.single(p.seed | 0, x, y);
    }
  }

  private single(seed: number, x: number, y: number): number {
    switch (this.p.noiseType) {
      case 0:
        return this.simplex(seed, x, y);
      case 1:
        return this.simplexS(seed, x, y);
      case 2:
        return this.cellular(seed, x, y);
      case 3:
        return this.perlin(seed, x, y);
      case 4:
        return this.valueCubic(seed, x, y);
      default:
        return this.value(seed, x, y);
    }
  }

  private genFBm(x: number, y: number): number {
    const p = this.p;
    let seed = p.seed | 0;
    let sum = 0;
    let amp = this.bounding;
    for (let i = 0; i < p.fractalOctaves; i++) {
      const noise = this.single(seed++, x, y);
      sum += noise * amp;
      amp *= lerp(1, Math.min(noise + 1, 2) * 0.5, p.fractalWeightedStrength);
      x *= p.fractalLacunarity;
      y *= p.fractalLacunarity;
      amp *= p.fractalGain;
    }
    return sum;
  }

  private genRidged(x: number, y: number): number {
    const p = this.p;
    let seed = p.seed | 0;
    let sum = 0;
    let amp = this.bounding;
    for (let i = 0; i < p.fractalOctaves; i++) {
      const noise = Math.abs(this.single(seed++, x, y));
      sum += (noise * -2 + 1) * amp;
      amp *= lerp(1, 1 - noise, p.fractalWeightedStrength);
      x *= p.fractalLacunarity;
      y *= p.fractalLacunarity;
      amp *= p.fractalGain;
    }
    return sum;
  }

  private genPingPong(x: number, y: number): number {
    const p = this.p;
    let seed = p.seed | 0;
    let sum = 0;
    let amp = this.bounding;
    for (let i = 0; i < p.fractalOctaves; i++) {
      const noise = pingPong((this.single(seed++, x, y) + 1) * p.fractalPingPongStrength);
      sum += (noise - 0.5) * 2 * amp;
      amp *= lerp(1, noise, p.fractalWeightedStrength);
      x *= p.fractalLacunarity;
      y *= p.fractalLacunarity;
      amp *= p.fractalGain;
    }
    return sum;
  }

  private simplex(seed: number, x: number, y: number): number {
    let i = fastFloor(x);
    let j = fastFloor(y);
    const xi = x - i;
    const yi = y - j;
    const t = (xi + yi) * G2;
    const x0 = xi - t;
    const y0 = yi - t;
    i = mulPrime(i, PRIME_X);
    j = mulPrime(j, PRIME_Y);
    let n0 = 0;
    let n1 = 0;
    let n2 = 0;
    const a = 0.5 - x0 * x0 - y0 * y0;
    if (a > 0) {
      n0 = (a * a) * (a * a) * gradCoord(seed, i, j, x0, y0);
    }
    const c = (2 * (1 - 2 * G2) * (1 / G2 - 2)) * t + ((-2 * (1 - 2 * G2) * (1 - 2 * G2)) + a);
    if (c > 0) {
      const x2 = x0 + (2 * G2 - 1);
      const y2 = y0 + (2 * G2 - 1);
      n2 = (c * c) * (c * c) * gradCoord(seed, (i + PRIME_X) | 0, (j + PRIME_Y) | 0, x2, y2);
    }
    if (y0 > x0) {
      const x1 = x0 + G2;
      const y1 = y0 + (G2 - 1);
      const b = 0.5 - x1 * x1 - y1 * y1;
      if (b > 0) {
        n1 = (b * b) * (b * b) * gradCoord(seed, i, (j + PRIME_Y) | 0, x1, y1);
      }
    } else {
      const x1 = x0 + (G2 - 1);
      const y1 = y0 + G2;
      const b = 0.5 - x1 * x1 - y1 * y1;
      if (b > 0) {
        n1 = (b * b) * (b * b) * gradCoord(seed, (i + PRIME_X) | 0, j, x1, y1);
      }
    }
    return (n0 + n1 + n2) * 99.83685446303647;
  }

  private simplexS(seed: number, x: number, y: number): number {
    let i = fastFloor(x);
    let j = fastFloor(y);
    const xi = x - i;
    const yi = y - j;
    i = mulPrime(i, PRIME_X);
    j = mulPrime(j, PRIME_Y);
    const i1 = (i + PRIME_X) | 0;
    const j1 = (j + PRIME_Y) | 0;
    const t = (xi + yi) * G2;
    const x0 = xi - t;
    const y0 = yi - t;
    const a0 = (2 / 3) - x0 * x0 - y0 * y0;
    let value = (a0 * a0) * (a0 * a0) * gradCoord(seed, i, j, x0, y0);
    const a1 = (2 * (1 - 2 * G2) * (1 / G2 - 2)) * t + ((-2 * (1 - 2 * G2) * (1 - 2 * G2)) + a0);
    const x1 = x0 - (1 - 2 * G2);
    const y1 = y0 - (1 - 2 * G2);
    value += (a1 * a1) * (a1 * a1) * gradCoord(seed, i1, j1, x1, y1);
    const xmyi = xi - yi;
    const add = (xp: number, yp: number, xx: number, yy: number): void => {
      const aa = (2 / 3) - xx * xx - yy * yy;
      if (aa > 0) {
        value += (aa * aa) * (aa * aa) * gradCoord(seed, xp, yp, xx, yy);
      }
    };
    if (t > G2) {
      if (xi + xmyi > 1) {
        add((i + (PRIME_X << 1)) | 0, j1, x0 + (3 * G2 - 2), y0 + (3 * G2 - 1));
      } else {
        add(i, j1, x0 + G2, y0 + (G2 - 1));
      }
      if (yi - xmyi > 1) {
        add(i1, (j + (PRIME_Y << 1)) | 0, x0 + (3 * G2 - 1), y0 + (3 * G2 - 2));
      } else {
        add(i1, j, x0 + (G2 - 1), y0 + G2);
      }
    } else {
      if (xi + xmyi < 0) {
        add((i - PRIME_X) | 0, j, x0 + (1 - G2), y0 - G2);
      } else {
        add(i1, j, x0 + (G2 - 1), y0 + G2);
      }
      if (yi < xmyi) {
        add(i, (j - PRIME_Y) | 0, x0 - G2, y0 - (G2 - 1));
      } else {
        add(i, j1, x0 + G2, y0 + (G2 - 1));
      }
    }
    return value * 18.24196194486065;
  }

  private cellular(seed: number, x: number, y: number): number {
    const p = this.p;
    const xr = fastRound(x);
    const yr = fastRound(y);
    let d0 = 1e10;
    let d1 = 1e10;
    let closestHash = 0;
    const jitter = 0.43701595 * p.cellularJitter;
    let xPrimed = mulPrime(xr - 1, PRIME_X);
    const yPrimedBase = mulPrime(yr - 1, PRIME_Y);
    for (let xi = xr - 1; xi <= xr + 1; xi++) {
      let yPrimed = yPrimedBase;
      for (let yi = yr - 1; yi <= yr + 1; yi++) {
        const h = hash(seed, xPrimed, yPrimed);
        const idx = h & (255 << 1);
        const vx = (xi - x) + RAND2D[idx] * jitter;
        const vy = (yi - y) + RAND2D[idx | 1] * jitter;
        let nd: number;
        switch (p.cellularDistanceFunction) {
          case 2:
            nd = Math.abs(vx) + Math.abs(vy);
            break;
          case 3:
            nd = Math.abs(vx) + Math.abs(vy) + (vx * vx + vy * vy);
            break;
          default:
            nd = vx * vx + vy * vy;
        }
        d1 = Math.max(Math.min(d1, nd), d0);
        if (nd < d0) {
          d0 = nd;
          closestHash = h;
        }
        yPrimed = (yPrimed + PRIME_Y) | 0;
      }
      xPrimed = (xPrimed + PRIME_X) | 0;
    }
    if (p.cellularDistanceFunction === 0 && p.cellularReturnType >= 1) {
      d0 = Math.sqrt(d0);
      if (p.cellularReturnType >= 2) {
        d1 = Math.sqrt(d1);
      }
    }
    switch (p.cellularReturnType) {
      case 0:
        return closestHash * (1 / 2147483648.0);
      case 1:
        return d0 - 1;
      case 2:
        return d1 - 1;
      case 3:
        return (d1 + d0) * 0.5 - 1;
      case 4:
        return d1 - d0 - 1;
      case 5:
        return d1 * d0 * 0.5 - 1;
      default:
        return d0 / d1 - 1;
    }
  }

  private perlin(seed: number, x: number, y: number): number {
    let x0 = fastFloor(x);
    let y0 = fastFloor(y);
    const xd0 = x - x0;
    const yd0 = y - y0;
    const xd1 = xd0 - 1;
    const yd1 = yd0 - 1;
    const xs = interpQuintic(xd0);
    const ys = interpQuintic(yd0);
    x0 = mulPrime(x0, PRIME_X);
    y0 = mulPrime(y0, PRIME_Y);
    const x1 = (x0 + PRIME_X) | 0;
    const y1 = (y0 + PRIME_Y) | 0;
    const xf0 = lerp(gradCoord(seed, x0, y0, xd0, yd0), gradCoord(seed, x1, y0, xd1, yd0), xs);
    const xf1 = lerp(gradCoord(seed, x0, y1, xd0, yd1), gradCoord(seed, x1, y1, xd1, yd1), xs);
    return lerp(xf0, xf1, ys) * 1.4247691104677813;
  }

  private valueCubic(seed: number, x: number, y: number): number {
    let x1 = fastFloor(x);
    let y1 = fastFloor(y);
    const xs = x - x1;
    const ys = y - y1;
    x1 = mulPrime(x1, PRIME_X);
    y1 = mulPrime(y1, PRIME_Y);
    const x0 = (x1 - PRIME_X) | 0;
    const y0 = (y1 - PRIME_Y) | 0;
    const x2 = (x1 + PRIME_X) | 0;
    const y2 = (y1 + PRIME_Y) | 0;
    const x3 = (x1 + (PRIME_X << 1)) | 0;
    const y3 = (y1 + (PRIME_Y << 1)) | 0;
    const row = (yy: number): number => cubicLerp(valCoord(seed, x0, yy), valCoord(seed, x1, yy),
      valCoord(seed, x2, yy), valCoord(seed, x3, yy), xs);
    return cubicLerp(row(y0), row(y1), row(y2), row(y3), ys) * (1 / (1.5 * 1.5));
  }

  private value(seed: number, x: number, y: number): number {
    let x0 = fastFloor(x);
    let y0 = fastFloor(y);
    const xs = interpHermite(x - x0);
    const ys = interpHermite(y - y0);
    x0 = mulPrime(x0, PRIME_X);
    y0 = mulPrime(y0, PRIME_Y);
    const x1 = (x0 + PRIME_X) | 0;
    const y1 = (y0 + PRIME_Y) | 0;
    const xf0 = lerp(valCoord(seed, x0, y0), valCoord(seed, x1, y0), xs);
    const xf1 = lerp(valCoord(seed, x0, y1), valCoord(seed, x1, y1), xs);
    return lerp(xf0, xf1, ys);
  }

  // ------------------------------------------------------------------ domain warp

  // DomainWarp(ref x, ref y): returns the warped [x, y]
  domainWarp(x: number, y: number): number[] {
    const p = this.p;
    const out = [x, y];
    if (p.fractalType === 4) {
      let seed = p.seed | 0;
      let amp = p.domainWarpAmp * this.bounding;
      let freq = p.frequency;
      for (let i = 0; i < p.fractalOctaves; i++) {
        const c = this.transformWarp(out[0], out[1]);
        this.singleWarp(seed, amp, freq, c[0], c[1], out);
        seed++;
        amp *= p.fractalGain;
        freq *= p.fractalLacunarity;
      }
    } else if (p.fractalType === 5) {
      const c = this.transformWarp(x, y);
      let seed = p.seed | 0;
      let amp = p.domainWarpAmp * this.bounding;
      let freq = p.frequency;
      for (let i = 0; i < p.fractalOctaves; i++) {
        this.singleWarp(seed, amp, freq, c[0], c[1], out);
        seed++;
        amp *= p.fractalGain;
        freq *= p.fractalLacunarity;
      }
    } else {
      const c = this.transformWarp(x, y);
      this.singleWarp(p.seed | 0, p.domainWarpAmp * this.bounding, p.frequency, c[0], c[1], out);
    }
    return out;
  }

  private transformWarp(x: number, y: number): number[] {
    if (this.p.domainWarpType === 0 || this.p.domainWarpType === 1) {
      const t = (x + y) * F2;
      return [x + t, y + t];
    }
    return [x, y];
  }

  private singleWarp(seed: number, amp: number, freq: number, x: number, y: number, out: number[]): void {
    switch (this.p.domainWarpType) {
      case 0:
        this.warpSimplex(seed, amp * 38.283687591552734, freq, x, y, out, false);
        break;
      case 1:
        this.warpSimplex(seed, amp * 16.0, freq, x, y, out, true);
        break;
      default:
        this.warpBasicGrid(seed, amp, freq, x, y, out);
    }
  }

  private warpBasicGrid(seed: number, amp: number, freq: number, x: number, y: number, out: number[]): void {
    const xf = x * freq;
    const yf = y * freq;
    let x0 = fastFloor(xf);
    let y0 = fastFloor(yf);
    const xs = interpHermite(xf - x0);
    const ys = interpHermite(yf - y0);
    x0 = mulPrime(x0, PRIME_X);
    y0 = mulPrime(y0, PRIME_Y);
    const x1 = (x0 + PRIME_X) | 0;
    const y1 = (y0 + PRIME_Y) | 0;
    let h0 = hash(seed, x0, y0) & (255 << 1);
    let h1 = hash(seed, x1, y0) & (255 << 1);
    const lx0x = lerp(RAND2D[h0], RAND2D[h1], xs);
    const ly0x = lerp(RAND2D[h0 | 1], RAND2D[h1 | 1], xs);
    h0 = hash(seed, x0, y1) & (255 << 1);
    h1 = hash(seed, x1, y1) & (255 << 1);
    const lx1x = lerp(RAND2D[h0], RAND2D[h1], xs);
    const ly1x = lerp(RAND2D[h0 | 1], RAND2D[h1 | 1], xs);
    out[0] += lerp(lx0x, lx1x, ys) * amp;
    out[1] += lerp(ly0x, ly1x, ys) * amp;
  }

  private gradOut(seed: number, xp: number, yp: number, xd: number, yd: number, gradOnly: boolean): number[] {
    const h = hash(seed, xp, yp);
    if (gradOnly) {
      const i = h & (255 << 1);
      return [RAND2D[i], RAND2D[i | 1]];
    }
    const i1 = h & (127 << 1);
    const i2 = (h >> 7) & (255 << 1);
    const v = xd * GRAD2D[i1] + yd * GRAD2D[i1 | 1];
    return [v * RAND2D[i2], v * RAND2D[i2 | 1]];
  }

  private warpSimplex(seed: number, amp: number, freq: number, x: number, y: number, out: number[],
    gradOnly: boolean): void {
    x *= freq;
    y *= freq;
    let i = fastFloor(x);
    let j = fastFloor(y);
    const xi = x - i;
    const yi = y - j;
    const t = (xi + yi) * G2;
    const x0 = xi - t;
    const y0 = yi - t;
    i = mulPrime(i, PRIME_X);
    j = mulPrime(j, PRIME_Y);
    let vx = 0;
    let vy = 0;
    const a = 0.5 - x0 * x0 - y0 * y0;
    if (a > 0) {
      const aaaa = (a * a) * (a * a);
      const g = this.gradOut(seed, i, j, x0, y0, gradOnly);
      vx += aaaa * g[0];
      vy += aaaa * g[1];
    }
    const c = (2 * (1 - 2 * G2) * (1 / G2 - 2)) * t + ((-2 * (1 - 2 * G2) * (1 - 2 * G2)) + a);
    if (c > 0) {
      const x2 = x0 + (2 * G2 - 1);
      const y2 = y0 + (2 * G2 - 1);
      const cccc = (c * c) * (c * c);
      const g = this.gradOut(seed, (i + PRIME_X) | 0, (j + PRIME_Y) | 0, x2, y2, gradOnly);
      vx += cccc * g[0];
      vy += cccc * g[1];
    }
    if (y0 > x0) {
      const x1 = x0 + G2;
      const y1 = y0 + (G2 - 1);
      const b = 0.5 - x1 * x1 - y1 * y1;
      if (b > 0) {
        const bbbb = (b * b) * (b * b);
        const g = this.gradOut(seed, i, (j + PRIME_Y) | 0, x1, y1, gradOnly);
        vx += bbbb * g[0];
        vy += bbbb * g[1];
      }
    } else {
      const x1 = x0 + (G2 - 1);
      const y1 = y0 + G2;
      const b = 0.5 - x1 * x1 - y1 * y1;
      if (b > 0) {
        const bbbb = (b * b) * (b * b);
        const g = this.gradOut(seed, (i + PRIME_X) | 0, j, x1, y1, gradOnly);
        vx += bbbb * g[0];
        vy += bbbb * g[1];
      }
    }
    out[0] += vx * amp;
    out[1] += vy * amp;
  }
}

// generateNoiseImage: a grey RGBA buffer (value (n + 1) / 2 * 255) of outW x outH pixels sampling a w x h noise
// image (outW = w for the real size; smaller for the preview, each output pixel taking the noise at its full-size
// position). Domain warp is applied to each coordinate before the noise.
export function noiseRgba(arr: number[], w: number, h: number, outW: number, outH: number): ArrayBuffer {
  const p = new NoiseParams();
  p.seed = arr[0];
  p.frequency = arr[1];
  p.noiseType = arr[2];
  p.rotationType3D = arr[3];
  p.fractalType = arr[4];
  p.fractalOctaves = arr[5];
  p.fractalLacunarity = arr[6];
  p.fractalGain = arr[7];
  p.fractalWeightedStrength = arr[8];
  p.fractalPingPongStrength = arr[9];
  p.cellularDistanceFunction = arr[10];
  p.cellularReturnType = arr[11];
  p.cellularJitter = arr[12];
  p.domainWarpType = arr[13];
  p.domainWarpAmp = arr[14];
  const n = new FastNoiseLite(p);
  const buf = new ArrayBuffer(outW * outH * 4);
  const px = new Uint8Array(buf);
  const sx = w / outW;
  const sy = h / outH;
  let k = 0;
  for (let y = 0; y < outH; y++) {
    const fy = Math.floor(y * sy);
    for (let x = 0; x < outW; x++) {
      const fx = Math.floor(x * sx);
      const c = n.domainWarp(fx, fy);
      const v = n.getNoise(c[0], c[1]);
      let g = Math.round((v + 1) * 0.5 * 255);
      g = g < 0 ? 0 : (g > 255 ? 255 : g);
      px[k++] = g;
      px[k++] = g;
      px[k++] = g;
      px[k++] = 255;
    }
  }
  return buf;
}
