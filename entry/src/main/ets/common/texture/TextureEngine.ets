// AndroidTextureGenerator.generateTexture: JH Labs filters (BrushedMetal, Caustics, Cellular, Check, FBM, Marble,
// Plasma, Quilt, Wood - ported from the JH Labs filter sources), the three G'MIC textures (OrganicFibers,
// ReactionDiffusion, Truchet: re-implemented, there is no G'MIC on HarmonyOS) and the fast-noise textures
// (TextureFastNoise.ets). Runs inside TaskPool workers: everything here is plain data.
import {
  argb, biasF, cb, cg, clamp01, clampI, cr, gainF, JRandom, jhNoise2, noise3, jhTurbulence2, mix, modF, ramp,
  smoothPulse, smoothStep
} from './TextureNoise';
import {
  isFastNoise, T_BRUSHED_METAL, T_CAUSTICS, T_CELLULAR, T_CHECK, T_FBM, T_GMIC_RD, T_MARBLE, T_ORGANIC_FIBERS,
  T_PLASMA, T_QUILT, T_TRUCHET, T_WOOD, TextureParamsT
} from './TextureModel';
import { fastPixelFn, PixFn } from './TextureFastNoise';
import { organicPalette } from './TexturePalettes';

export class TexJob {
  type: number = 0;
  // the texture's size and the rendered size (a preview / thumbnail samples the texture of w x h)
  w: number = 1;
  h: number = 1;
  ow: number = 1;
  oh: number = 1;
  y0: number = 0;
  y1: number = 0;
  p: TextureParamsT = new TextureParamsT();
}

// whole-image algorithms (a pass over the full image): rendered at the output size in one task
export function isWholeImage(t: number): boolean {
  return t === T_BRUSHED_METAL || t === T_CAUSTICS || t === T_PLASMA || t === T_QUILT || t === T_ORGANIC_FIBERS ||
    t === T_GMIC_RD;
}

function put(out: Uint8Array, i: number, c: number): void {
  out[i] = (c >>> 16) & 255;
  out[i + 1] = (c >>> 8) & 255;
  out[i + 2] = c & 255;
  out[i + 3] = (c >>> 24) & 255;
}

// --- per-pixel filters ---------------------------------------------------------------------------------------

class Matrix {
  m00: number = 1;
  m01: number = 0;
  m10: number = 0;
  m11: number = 1;

  // JH Labs setAngle (radians)
  constructor(angle: number) {
    const c = Math.cos(angle);
    const s = Math.sin(angle);
    this.m00 = c;
    this.m01 = s;
    this.m10 = -s;
    this.m11 = c;
  }
}

// LinearColormap / Gradient default: black -> white
function grey(f: number): number {
  const v = Math.round(clamp01(f) * 255);
  return argb(255, v, v, v);
}

function linear2(c1: number, c2: number, f: number): number {
  return mix(c1, c2, f);
}

function checkFn(p: TextureParamsT): PixFn {
  const m = new Matrix(p.angle);
  return (x: number, y: number): number => {
    const nx = (m.m00 * x + m.m01 * y) / p.xScale;
    const ny = (m.m10 * x + m.m11 * y) / p.yScale;
    let f = (Math.trunc(nx + 100000) % 2) !== (Math.trunc(ny + 100000) % 2) ? 1 : 0;
    if (p.fuzziness !== 0) {
      const fuzz = p.fuzziness / 100;
      const fx = smoothPulse(0, fuzz, 1 - fuzz, 1, modF(nx, 1));
      const fy = smoothPulse(0, fuzz, 1 - fuzz, 1, modF(ny, 1));
      f *= fx * fy;
    }
    return mix(p.backgroundColor, p.foregroundColor, f);
  };
}

// Noise.findRange over the basis (sampled like JH Labs)
function noiseRange(): number[] {
  let min = 0;
  let max = 0;
  for (let x = -100; x < 100; x += 1.27139) {
    for (let y = -100; y < 100; y += 1.27139) {
      const n = jhNoise2(x, y);
      min = Math.min(min, n);
      max = Math.max(max, n);
    }
  }
  return [min, max];
}

let RANGE: number[] = [];

function fbmFn(p: TextureParamsT): PixFn {
  const m = new Matrix(p.angle);
  const octaves = p.octaves;
  const exps: number[] = [];
  let freq = 1;
  for (let i = 0; i <= Math.trunc(octaves); i++) {
    exps.push(Math.pow(freq, -p.h));
    freq *= p.lacunarity;
  }
  if (RANGE.length === 0) {
    RANGE = noiseRange();
  }
  const min = RANGE[0];
  const max = RANGE[1];
  return (x: number, y: number): number => {
    let nx = m.m00 * x + m.m01 * y;
    let ny = m.m10 * x + m.m11 * y;
    nx /= p.scale;
    ny /= p.scale * p.stretch;
    nx += 371;
    ny += 529;
    let v = 0;
    let i = 0;
    for (; i < Math.trunc(octaves); i++) {
      v += jhNoise2(nx, ny) * exps[i];
      nx *= p.lacunarity;
      ny *= p.lacunarity;
    }
    const rem = octaves - Math.trunc(octaves);
    if (rem !== 0) {
      v += rem * jhNoise2(nx, ny) * exps[i];
    }
    // FBMFilter: the octave sum normalized by the basis range (Noise.findRange)
    let f = (v - min) / (max - min);
    f = gainF(f, p.gain);
    f = biasF(f, p.bias);
    f *= p.amount;
    return grey(f);
  };
}

function marbleFn(p: TextureParamsT): PixFn {
  const m = new Matrix(p.angle);
  return (x: number, y: number): number => {
    let nx = m.m00 * x + m.m01 * y;
    let ny = m.m10 * x + m.m11 * y;
    nx /= p.scale * p.stretch;
    ny /= p.scale;
    const chaos = p.turbulenceFactor * jhTurbulence2(nx, ny, p.turbulence);
    const t = Math.sin(Math.sin(8 * chaos + 7 * nx + 3 * ny));
    return grey(t);
  };
}

const WOOD_RING_K = 2;

function woodFn(p: TextureParamsT): PixFn {
  const m = new Matrix(p.angle);
  const light = 0xFFE5C494;
  const dark = 0xFF987B51;
  const fibres = 0.5;
  return (x: number, y: number): number => {
    let nx = m.m00 * x + m.m01 * y;
    let ny = m.m10 * x + m.m11 * y;
    nx /= p.scale;
    ny /= p.scale * p.stretch;
    let f = jhNoise2(nx, ny);
    f += 0.1 * p.turbulence * jhNoise2(nx * 0.05, ny * 20);
    f = f * 0.5 + 0.5;
    // (JH Labs multiplies by rings * 50; the Android library's bands at Rings 2 are a few per noise blob)
    f *= p.rings * WOOD_RING_K;
    f = f - Math.trunc(f);
    f *= 1 - smoothStep(p.gain, 1, f);
    f += fibres * jhNoise2(nx * p.scale, ny * 50);
    f = biasF(clamp01(f), Math.max(0.001, Math.min(0.999, p.bias)));
    return linear2(light, dark, f);
  };
}

// CellularFilter (useColor = true over an image filled with `color`)
class CellPoint {
  distance: number = Infinity;
  dx: number = 0;
  dy: number = 0;
  x: number = 0;
  y: number = 0;
}

let PROBS: Int8Array | undefined = undefined;

function probabilities(): Int8Array {
  if (PROBS) {
    return PROBS;
  }
  const pr = new Int8Array(8192);
  let factorial = 1;
  let total = 0;
  const mean = 2.5;
  for (let i = 0; i < 10; i++) {
    if (i > 1) {
      factorial *= i;
    }
    const probability = Math.pow(mean, i) * Math.exp(-mean) / factorial;
    const start = Math.trunc(total * 8192);
    total += probability;
    const end = Math.trunc(total * 8192);
    for (let j = start; j < end; j++) {
      pr[j] = i;
    }
  }
  PROBS = pr;
  return pr;
}

function cellularFn(p: TextureParamsT, w: number, h: number): PixFn {
  const m = new Matrix(p.angle);
  const results: CellPoint[] = [new CellPoint(), new CellPoint(), new CellPoint()];
  const rnd = new JRandom(0);
  const probs = probabilities();
  const coef = [p.f1, p.f2, p.f3, p.f4];
  const checkCube = (x: number, y: number, cubeX: number, cubeY: number): number => {
    rnd.setSeed(571 * cubeX + 23 * cubeY);
    let numPoints = 1;
    switch (p.gridType) {
      case 1:
      case 2:
        numPoints = 1;
        break;
      case 3:
      case 4:
        numPoints = 2;
        break;
      default:
        numPoints = probs[rnd.nextInt() & 0x1fff];
        break;
    }
    for (let i = 0; i < numPoints; i++) {
      let px = 0;
      let py = 0;
      let weight = 1;
      switch (p.gridType) {
        case 1:
          px = 0.5;
          py = 0.5;
          if (p.randomness !== 0) {
            px += p.randomness * (rnd.nextFloat() - 0.5);
            py += p.randomness * (rnd.nextFloat() - 0.5);
          }
          break;
        case 2:
          if ((cubeX & 1) === 0) {
            px = 0.75;
            py = 0;
          } else {
            px = 0.75;
            py = 0.5;
          }
          if (p.randomness !== 0) {
            px += p.randomness * jhNoise2(271 * (cubeX + px), 271 * (cubeY + py));
            py += p.randomness * jhNoise2(271 * (cubeX + px) + 89, 271 * (cubeY + py) + 137);
          }
          break;
        case 3:
          if (i === 0) {
            px = 0.207;
            py = 0.207;
          } else {
            px = 0.707;
            py = 0.707;
            weight = 1.6;
          }
          if (p.randomness !== 0) {
            px += p.randomness * jhNoise2(271 * (cubeX + px), 271 * (cubeY + py));
            py += p.randomness * jhNoise2(271 * (cubeX + px) + 89, 271 * (cubeY + py) + 137);
          }
          break;
        case 4:
          if (i === 0) {
            px = 0.25;
            py = 0.25;
          } else {
            px = 0.75;
            py = 0.75;
          }
          if (p.randomness !== 0) {
            px += p.randomness * jhNoise2(271 * (cubeX + px), 271 * (cubeY + py));
            py += p.randomness * jhNoise2(271 * (cubeX + px) + 89, 271 * (cubeY + py) + 137);
          }
          break;
        default:
          px = rnd.nextFloat();
          py = rnd.nextFloat();
          break;
      }
      let dx = Math.abs(x - px);
      let dy = Math.abs(y - py);
      dx *= weight;
      dy *= weight;
      let d = 0;
      if (p.distancePower === 1) {
        d = dx + dy;
      } else if (p.distancePower === 2) {
        d = Math.sqrt(dx * dx + dy * dy);
      } else {
        d = Math.pow(Math.pow(dx, p.distancePower) + Math.pow(dy, p.distancePower), 1 / p.distancePower);
      }
      let q: CellPoint | undefined = undefined;
      if (d < results[0].distance) {
        q = results[2];
        results[2] = results[1];
        results[1] = results[0];
        results[0] = q;
      } else if (d < results[1].distance) {
        q = results[2];
        results[2] = results[1];
        results[1] = q;
      } else if (d < results[2].distance) {
        q = results[2];
      }
      if (q) {
        q.distance = d;
        q.dx = dx;
        q.dy = dy;
        q.x = cubeX + px;
        q.y = cubeY + py;
      }
    }
    return results[2].distance;
  };
  const evaluate = (x: number, y: number): number => {
    for (let i = 0; i < 3; i++) {
      results[i].distance = Infinity;
    }
    const ix = Math.trunc(x);
    const iy = Math.trunc(y);
    const fx = x - ix;
    const fy = y - iy;
    let d = checkCube(fx, fy, ix, iy);
    if (d > fy) {
      d = checkCube(fx, fy + 1, ix, iy - 1);
    }
    if (d > 1 - fy) {
      d = checkCube(fx, fy - 1, ix, iy + 1);
    }
    if (d > fx) {
      checkCube(fx + 1, fy, ix - 1, iy);
      if (d > fy) {
        d = checkCube(fx + 1, fy + 1, ix - 1, iy - 1);
      }
      if (d > 1 - fy) {
        d = checkCube(fx + 1, fy - 1, ix - 1, iy + 1);
      }
    }
    if (d > 1 - fx) {
      d = checkCube(fx - 1, fy, ix + 1, iy);
      if (d > fy) {
        d = checkCube(fx - 1, fy + 1, ix + 1, iy - 1);
      }
      if (d > 1 - fy) {
        d = checkCube(fx - 1, fy - 1, ix + 1, iy + 1);
      }
    }
    let t = 0;
    for (let i = 0; i < 3; i++) {
      t += coef[i] * results[i].distance;
    }
    if (p.angleCoefficient !== 0) {
      let angle = Math.atan2(y - results[0].y, x - results[0].x);
      if (angle < 0) {
        angle += 2 * Math.PI;
      }
      angle /= 4 * Math.PI;
      t += p.angleCoefficient * angle;
    }
    if (p.gradientCoefficient !== 0) {
      const a = 1 / (results[0].dy + results[0].dx);
      t += p.gradientCoefficient * a;
    }
    return t;
  };
  return (x: number, y: number): number => {
    let nx = m.m00 * x + m.m01 * y;
    let ny = m.m10 * x + m.m11 * y;
    nx /= p.scale;
    ny /= p.scale * p.stretch;
    nx += 1000;
    ny += 1000;
    let f = 0;
    if (p.turbulence === 1) {
      f = evaluate(nx, ny);
    } else {
      for (let fr = 1; fr <= p.turbulence; fr *= 2) {
        f += evaluate(fr * nx, fr * ny) / fr;
      }
    }
    f *= 2 * p.amount;
    f = biasF(gainF(clamp01(f), p.gain), Math.max(0.001, Math.min(0.999, p.bias)));
    // useColor: the source pixel (the filled colour) mixed with black by the F1/F2 edge ratio
    let e = (results[1].distance - results[0].distance) / (results[1].distance + results[0].distance);
    e = smoothStep(coef[1], coef[0], e);
    return mix(0xFF000000, p.color, e);
  };
}

function truchetFn(p: TextureParamsT): PixFn {
  const g = p.gmic;
  const s = Math.max(1, g.trScale);
  const r = Math.max(1, g.trRadius) / 2;
  const soft = 0.5 + g.trSmoothness;
  return (x: number, y: number): number => {
    const tx = Math.floor(x / s);
    const ty = Math.floor(y / s);
    const fx = x - tx * s;
    const fy = y - ty * s;
    const flip = ((Math.imul(tx * 73856093 ^ ty * 19349663, 0x45d9f3b) >>> 16) & 1) === 1;
    const lx = flip ? s - fx : fx;
    let d = 0;
    if (g.trType === 1) {
      const d1 = Math.abs(Math.hypot(lx, fy) - s / 2);
      const d2 = Math.abs(Math.hypot(lx - s, fy - s) - s / 2);
      d = Math.min(d1, d2);
    } else {
      // two diagonal-ish straight segments joining the edge midpoints
      const d1 = Math.abs(lx + fy - s / 2) / Math.SQRT2;
      const d2 = Math.abs(lx + fy - 1.5 * s) / Math.SQRT2;
      d = Math.min(d1, d2);
    }
    const line = 1 - smoothStep(r - soft / 2, r + soft / 2, d);
    switch (g.trColorMode) {
      case 1:
        return mix(0xFFFFFFFF, 0xFF000000, line);
      case 2:
        return argb(255 * line, 255, 255, 255);
      case 3:
        return argb(255 * line, 0, 0, 0);
      case 4:
        return argb(255 * (1 - line), 255, 255, 255);
      case 5:
        return argb(255 * (1 - line), 0, 0, 0);
      case 6: {
        const hue = (Math.imul(tx * 2654435761 ^ ty * 40503, 0x27d4eb2d) >>> 8) & 0xFFFFFF;
        const c = (0xFF000000 | hue) >>> 0;
        return mix(0xFF000000, c, line);
      }
      default:
        return mix(0xFF000000, 0xFFFFFFFF, line);
    }
  };
}

function pixelFn(job: TexJob): PixFn {
  const p = job.p;
  const t = job.type;
  if (t === T_CHECK) {
    return checkFn(p);
  }
  if (t === T_FBM) {
    return fbmFn(p);
  }
  if (t === T_MARBLE) {
    return marbleFn(p);
  }
  if (t === T_WOOD) {
    return woodFn(p);
  }
  if (t === T_CELLULAR) {
    return cellularFn(p, job.w, job.h);
  }
  if (t === T_TRUCHET) {
    return truchetFn(p);
  }
  if (isFastNoise(t)) {
    return fastPixelFn(t, p, job.w, job.h);
  }
  return (x: number, y: number): number => 0xFF000000;
}

// rows y0..y1 of the ow x oh rendering
export function renderRows(job: TexJob): ArrayBuffer {
  const out = new Uint8Array(job.ow * (job.y1 - job.y0) * 4);
  const f = pixelFn(job);
  const kx = job.w / job.ow;
  const ky = job.h / job.oh;
  let i = 0;
  for (let oy = job.y0; oy < job.y1; oy++) {
    const y = oy * ky;
    for (let ox = 0; ox < job.ow; ox++) {
      put(out, i, f(ox * kx, y));
      i += 4;
    }
  }
  return out.buffer;
}

// --- whole-image filters (rendered at ow x oh) ------------------------------------------------------------------

function brushedMetal(p: TextureParamsT, w: number, h: number, out: Uint8Array): void {
  const rnd = new JRandom(0);
  const a = (p.color >>> 24) & 255;
  const r = cr(p.color);
  const g = cg(p.color);
  const b = cb(p.color);
  const inPx = new Int32Array(w * 3);
  const radius = Math.max(0, Math.round(p.radius));
  const rand = (x: number): number => {
    x += Math.trunc(255 * (2 * rnd.nextFloat() - 1) * p.amount);
    return clampI(x, 0, 255);
  };
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let tr = r;
      let tg = g;
      let tb = b;
      if (p.shine !== 0) {
        const f = Math.trunc(255 * p.shine * Math.sin(x / w * Math.PI));
        tr += f;
        tg += f;
        tb += f;
      }
      if (p.monochrome) {
        const n = Math.trunc(255 * (2 * rnd.nextFloat() - 1) * p.amount);
        inPx[x * 3] = clampI(tr + n, 0, 255);
        inPx[x * 3 + 1] = clampI(tg + n, 0, 255);
        inPx[x * 3 + 2] = clampI(tb + n, 0, 255);
      } else {
        inPx[x * 3] = rand(tr);
        inPx[x * 3 + 1] = rand(tg);
        inPx[x * 3 + 2] = rand(tb);
      }
    }
    const row = y * w * 4;
    if (radius !== 0) {
      // BrushedMetalFilter.blur: a horizontal box blur that wraps around
      const r2 = 2 * radius + 1;
      let sr = 0;
      let sg = 0;
      let sb = 0;
      for (let i = -radius; i <= radius; i++) {
        const k = modF(i, w) * 3;
        sr += inPx[k];
        sg += inPx[k + 1];
        sb += inPx[k + 2];
      }
      for (let x = 0; x < w; x++) {
        const o = row + x * 4;
        out[o] = Math.trunc(sr / r2);
        out[o + 1] = Math.trunc(sg / r2);
        out[o + 2] = Math.trunc(sb / r2);
        out[o + 3] = 255;
        let i1 = x + radius + 1;
        if (i1 > w - 1) {
          i1 = modF(i1, w);
        }
        let i2 = x - radius;
        if (i2 < 0) {
          i2 = modF(i2, w);
        }
        sr += inPx[i1 * 3] - inPx[i2 * 3];
        sg += inPx[i1 * 3 + 1] - inPx[i2 * 3 + 1];
        sb += inPx[i1 * 3 + 2] - inPx[i2 * 3 + 2];
      }
    } else {
      for (let x = 0; x < w; x++) {
        const o = row + x * 4;
        out[o] = inPx[x * 3];
        out[o + 1] = inPx[x * 3 + 1];
        out[o + 2] = inPx[x * 3 + 2];
        out[o + 3] = a;
      }
    }
  }
}

const CAUSTICS_K = 0.5;

function caustics(p: TextureParamsT, w: number, h: number, sc: number, out: Uint8Array): void {
  const rnd = new JRandom(0);
  const px = new Int32Array(w * h * 3);
  const bg = p.backgroundColor;
  for (let i = 0; i < w * h; i++) {
    px[i * 3] = cr(bg);
    px[i * 3 + 1] = cg(bg);
    px[i * 3 + 2] = cb(bg);
  }
  const samples = Math.max(1, p.samples);
  let v = Math.trunc(p.brightness / samples);
  if (v === 0) {
    v = 1;
  }
  const scale = p.scale / sc;
  const rs = 1 / scale;
  const d = 0.95;
  const s = Math.sin(0.1);
  const c = Math.cos(0.1);
  const evaluate = (x: number, y: number): number => {
    const xt = s * x + c * p.time;
    const tt = c * x - c * p.time;
    if (p.turbulence === 0) {
      return noise3(xt, y, tt);
    }
    let value = 0;
    let f = 1;
    let xx = xt + 371;
    let yy = y + 529;
    let i = 0;
    for (; i < Math.trunc(p.turbulence); i++) {
      value += noise3(xx, yy, tt) / f;
      xx *= 2;
      yy *= 2;
      f *= 2;
    }
    const rem = p.turbulence - Math.trunc(p.turbulence);
    if (rem !== 0) {
      value += rem * noise3(xx, yy, tt) / f;
    }
    return value;
  };
  // CAUSTICS_K: the Android library's output (smooth ridges, no folds) shows a weaker displacement than the
  // JH Labs formula gives with this noise basis; matched by eye against the Android preview
  const focus = (0.1 + p.amount) * CAUSTICS_K;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      for (let k = 0; k < samples; k++) {
        const sx = x + rnd.nextFloat();
        const sy = y + rnd.nextFloat();
        const nx = sx * rs;
        const ny = sy * rs;
        const xd = evaluate(nx - d, ny) - evaluate(nx + d, ny);
        const yd = evaluate(nx, ny + d) - evaluate(nx, ny - d);
        if (p.dispersion > 0) {
          for (let ch = 0; ch < 3; ch++) {
            const caf = 1 + ch * p.dispersion;
            const srcX = sx + scale * focus * xd * caf;
            const srcY = sy + scale * focus * yd * caf;
            if (srcX >= 0 && srcX < w - 1 && srcY >= 0 && srcY < h - 1) {
              const i = (Math.trunc(srcY) * w + Math.trunc(srcX)) * 3;
              const o = ch === 2 ? 0 : (ch === 1 ? 1 : 2);
              px[i + o] = Math.min(255, px[i + o] + v);
            }
          }
        } else {
          const srcX = sx + scale * focus * xd;
          const srcY = sy + scale * focus * yd;
          if (srcX >= 0 && srcX < w - 1 && srcY >= 0 && srcY < h - 1) {
            const i = (Math.trunc(srcY) * w + Math.trunc(srcX)) * 3;
            px[i] = Math.min(255, px[i] + v);
            px[i + 1] = Math.min(255, px[i + 1] + v);
            px[i + 2] = Math.min(255, px[i + 2] + v);
          }
        }
      }
    }
  }
  for (let i = 0; i < w * h; i++) {
    out[i * 4] = px[i * 3];
    out[i * 4 + 1] = px[i * 3 + 1];
    out[i * 4 + 2] = px[i * 3 + 2];
    out[i * 4 + 3] = 255;
  }
}

function plasma(p: TextureParamsT, w: number, h: number, out: Uint8Array): void {
  const rnd = new JRandom(567);
  const pix = new Int32Array(w * h);
  const base = p.color;
  const getP = (x: number, y: number): number => pix[y * w + x];
  const setP = (x: number, y: number, c: number): void => {
    pix[y * w + x] = c;
  };
  // useImageColors: the corners take the image colour
  const start = (): number => {
    const d = Math.trunc(255 * rnd.nextFloat() * p.turbulence * 0.8);
    return (0xFF000000 | (clampI(cr(base) + d, 0, 255) << 16) | (clampI(cg(base) + d, 0, 255) << 8) |
    clampI(cb(base) + d, 0, 255)) | 0;
  };
  const avg = (a: number, b: number): number => {
    const r = (((a >> 16) & 255) + ((b >> 16) & 255)) >> 1;
    const g = (((a >> 8) & 255) + ((b >> 8) & 255)) >> 1;
    const bb = ((a & 255) + (b & 255)) >> 1;
    return (0xFF000000 | (r << 16) | (g << 8) | bb) | 0;
  };
  const displace = (c: number, amount: number): number => {
    const d = Math.trunc(amount * (rnd.nextFloat() - 0.5));
    const r = clampI(((c >> 16) & 255) + d, 0, 255);
    const g = clampI(((c >> 8) & 255) + d, 0, 255);
    const bb = clampI((c & 255) + d, 0, 255);
    return (0xFF000000 | (r << 16) | (g << 8) | bb) | 0;
  };
  const w1 = w - 1;
  const h1 = h - 1;
  setP(0, 0, start());
  setP(w1, 0, start());
  setP(0, h1, start());
  setP(w1, h1, start());
  setP(w1 >> 1, h1 >> 1, start());
  setP(w1 >> 1, 0, start());
  setP(w1, h1 >> 1, start());
  setP(w1 >> 1, h1, start());
  setP(0, h1 >> 1, start());
  const doPixel = (x1: number, y1: number, x2: number, y2: number, depth: number, scale: number): boolean => {
    if (depth === 0) {
      const tl = getP(x1, y1);
      const bl = getP(x1, y2);
      const tr = getP(x2, y1);
      const br = getP(x2, y2);
      const amount = (512 / (2 * Math.pow(scale + 1, 1 - p.scaling * 0.9))) * p.turbulence;
      const mx = (x1 + x2) >> 1;
      const my = (y1 + y2) >> 1;
      if (mx === x1 && mx === x2 && my === y1 && my === y2) {
        return true;
      }
      if (mx !== x1 || mx !== x2) {
        setP(x1, my, displace(avg(tl, bl), amount));
        if (x1 !== x2) {
          setP(x2, my, displace(avg(tr, br), amount));
        }
      }
      if (my !== y1 || my !== y2) {
        if (x1 !== mx || my !== y2) {
          setP(mx, y2, displace(avg(bl, br), amount));
        }
        if (y1 !== y2) {
          setP(mx, y1, displace(avg(tl, tr), amount));
        }
      }
      if (y1 !== y2 || x1 !== x2) {
        setP(mx, my, displace(avg(avg(tl, br), avg(bl, tr)), amount));
      }
      return !(x2 - x1 < 3 && y2 - y1 < 3);
    }
    const mx = (x1 + x2) >> 1;
    const my = (y1 + y2) >> 1;
    doPixel(x1, y1, mx, my, depth - 1, scale + 1);
    doPixel(x1, my, mx, y2, depth - 1, scale + 1);
    doPixel(mx, y1, x2, my, depth - 1, scale + 1);
    return doPixel(mx, my, x2, y2, depth - 1, scale + 1);
  };
  let depth = 1;
  while (doPixel(0, 0, w1, h1, depth, 0) && depth < 30) {
    depth++;
  }
  for (let i = 0; i < w * h; i++) {
    const c = pix[i];
    out[i * 4] = (c >> 16) & 255;
    out[i * 4 + 1] = (c >> 8) & 255;
    out[i * 4 + 2] = c & 255;
    out[i * 4 + 3] = 255;
  }
}

function quilt(p: TextureParamsT, w: number, h: number, out: Uint8Array): void {
  const cnt = new Int32Array(w * h);
  let max = 0;
  let x = 0.1;
  let y = 0.3;
  const step = (): void => {
    const mx = Math.PI * x;
    const my = Math.PI * y;
    const smx2 = Math.sin(2 * mx);
    const smy2 = Math.sin(2 * my);
    let x1 = p.a * smx2 + p.b * smx2 * Math.cos(2 * my) + p.c * Math.sin(4 * mx) +
      p.d * Math.sin(6 * mx) * Math.cos(4 * my) + p.k * x;
    x1 = x1 >= 0 ? x1 - Math.trunc(x1) : x1 - Math.trunc(x1) + 1;
    let y1 = p.a * smy2 + p.b * smy2 * Math.cos(2 * mx) + p.c * Math.sin(4 * my) +
      p.d * Math.sin(6 * my) * Math.cos(4 * mx) + p.k * y;
    y1 = y1 >= 0 ? y1 - Math.trunc(y1) : y1 - Math.trunc(y1) + 1;
    x = x1;
    y = y1;
  };
  for (let n = 0; n < 20; n++) {
    step();
  }
  for (let n = 0; n < p.iterations; n++) {
    const ix = Math.trunc(w * x);
    const iy = Math.trunc(h * y);
    if (ix >= 0 && ix < w && iy >= 0 && iy < h) {
      const t = cnt[w * iy + ix]++;
      if (t > max) {
        max = t;
      }
    }
    step();
  }
  for (let i = 0; i < w * h; i++) {
    const v = max > 0 ? Math.round(clamp01(cnt[i] / max) * 255) : 0;
    out[i * 4] = v;
    out[i * 4 + 1] = v;
    out[i * 4 + 2] = v;
    out[i * 4 + 3] = 255;
  }
}

// separable box blur (3 passes ~ gaussian) on a float field, wrapping around
function blurField(f: Float32Array, w: number, h: number, r: number): void {
  if (r < 1) {
    return;
  }
  const tmp = new Float32Array(w * h);
  const rr = Math.round(r);
  const k = 2 * rr + 1;
  for (let pass = 0; pass < 2; pass++) {
    for (let y = 0; y < h; y++) {
      let s = 0;
      for (let i = -rr; i <= rr; i++) {
        s += f[y * w + modF(i, w)];
      }
      for (let x = 0; x < w; x++) {
        tmp[y * w + x] = s / k;
        s += f[y * w + modF(x + rr + 1, w)] - f[y * w + modF(x - rr, w)];
      }
    }
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let i = -rr; i <= rr; i++) {
        s += tmp[modF(i, h) * w + x];
      }
      for (let y = 0; y < h; y++) {
        f[y * w + x] = s / k;
        s += tmp[modF(y + rr + 1, h) * w + x] - tmp[modF(y - rr, h) * w + x];
      }
    }
  }
}

// G'MIC reaction-diffusion look: a Turing pattern grown by difference-of-blurs + saturation, per channel
function reactionDiffusion(p: TextureParamsT, w: number, h: number, sc: number, out: Uint8Array): void {
  const g = p.gmic;
  const channels = g.rdMode >= 2 ? 3 : 1;
  const size = Math.max(0.5, g.rdSize / sc);
  const fields: Float32Array[] = [];
  for (let c = 0; c < channels; c++) {
    const f = new Float32Array(w * h);
    const r = new JRandom(1234 + c * 77);
    for (let i = 0; i < f.length; i++) {
      f[i] = r.nextFloat() * 2 - 1;
    }
    const steps = Math.max(1, g.rdIterations) * 3;
    for (let it = 0; it < steps; it++) {
      const a = f.slice();
      const b = f.slice();
      blurField(a, w, h, size * 0.5);
      blurField(b, w, h, size);
      for (let i = 0; i < f.length; i++) {
        f[i] = Math.tanh((a[i] - b[i]) * 12 + f[i] * 0.2);
      }
    }
    fields.push(f);
  }
  for (let i = 0; i < w * h; i++) {
    if (channels === 1) {
      const v = f01(fields[0][i]);
      if (g.rdMode === 1) {
        out[i * 4] = 255;
        out[i * 4 + 1] = 255;
        out[i * 4 + 2] = 255;
        out[i * 4 + 3] = Math.round(v * 255);
      } else {
        const k = Math.round(v * 255);
        out[i * 4] = k;
        out[i * 4 + 1] = k;
        out[i * 4 + 2] = k;
        out[i * 4 + 3] = 255;
      }
    } else {
      const rr = f01(fields[0][i]);
      const gg = f01(fields[1][i]);
      const bb = f01(fields[2][i]);
      out[i * 4] = Math.round(rr * 255);
      out[i * 4 + 1] = Math.round(gg * 255);
      out[i * 4 + 2] = Math.round(bb * 255);
      out[i * 4 + 3] = g.rdMode === 3 ? Math.round(Math.max(rr, gg, bb) * 255) : 255;
    }
  }
}

function f01(v: number): number {
  return smoothStep(-0.15, 0.15, v);
}

// G'MIC organic fibers look: a physarum-style agent simulation whose trail map is coloured by the palette
function organicFibers(p: TextureParamsT, w: number, h: number, sc: number, out: Uint8Array): void {
  const o = p.gmic.of;
  const rnd = new JRandom(4242);
  const trail = new Float32Array(w * h);
  const n = Math.max(1, Math.round(w * h * o.agentDensity / 100 / 8));
  const ax = new Float32Array(n);
  const ay = new Float32Array(n);
  const ad = new Float32Array(n);
  const orient = Math.max(2, o.orientations);
  const quant = Math.max(1, o.quantizedOrientations);
  for (let i = 0; i < n; i++) {
    ax[i] = rnd.nextFloat() * w;
    ay[i] = rnd.nextFloat() * h;
    ad[i] = Math.floor(rnd.nextFloat() * orient) * Math.PI * 2 / orient + rnd.nextFloat() * 0.3;
  }
  const sd = Math.max(1, o.sensorDistance / sc);
  const sa = o.sensorAngle * Math.PI / 180;
  const md = Math.max(0.5, o.motionDistance / sc);
  const ma = o.motionAngle * Math.PI / 180;
  const moment = o.motionMoment / 100;
  const sense = (x: number, y: number, a: number): number => {
    const sx = modF(Math.round(x + Math.cos(a) * sd), w);
    const sy = modF(Math.round(y + Math.sin(a) * sd), h);
    return trail[sy * w + sx];
  };
  const thick = Math.max(0.2, o.particleThickness / 10 / sc);
  const iters = Math.max(1, o.iterations) * 4;
  for (let it = 0; it < iters; it++) {
    for (let i = 0; i < n; i++) {
      const a = ad[i];
      const fl = sense(ax[i], ay[i], a - sa);
      const fc = sense(ax[i], ay[i], a);
      const fr = sense(ax[i], ay[i], a + sa);
      let na = a;
      if (fc >= fl && fc >= fr) {
        na = a;
      } else if (fl > fr) {
        na = a - ma;
      } else if (fr > fl) {
        na = a + ma;
      } else {
        na = a + (rnd.nextFloat() < 0.5 ? -ma : ma);
      }
      na = a * moment + na * (1 - moment);
      const qa = Math.round(na / (Math.PI * 2) * quant) * Math.PI * 2 / quant;
      ad[i] = na * 0.7 + qa * 0.3;
      ax[i] = modF(ax[i] + Math.cos(ad[i]) * md, w);
      ay[i] = modF(ay[i] + Math.sin(ad[i]) * md, h);
      const k = Math.trunc(ay[i]) * w + Math.trunc(ax[i]);
      trail[k] += thick;
    }
    if (o.trailBlur > 0 && it % 4 === 3) {
      blurField(trail, w, h, Math.max(1, o.trailBlur / sc));
    }
    for (let k = 0; k < trail.length; k++) {
      trail[k] *= 0.97;
    }
  }
  let max = 0;
  for (let k = 0; k < trail.length; k++) {
    max = Math.max(max, trail[k]);
  }
  const stops = organicPalette(o.palette);
  const op = o.opacity / 100;
  const sharp = 1 + o.sharpening / 25;
  for (let k = 0; k < trail.length; k++) {
    let v = max > 0 ? trail[k] / max : 0;
    v = clamp01(Math.pow(v, 1 / (0.5 + op)) * sharp);
    const c = ramp(stops, v);
    out[k * 4] = cr(c);
    out[k * 4 + 1] = cg(c);
    out[k * 4 + 2] = cb(c);
    out[k * 4 + 3] = 255;
  }
}

// the whole ow x oh image of a whole-image type (`sc` = w / ow, the texture size over the rendered size)
export function renderWhole(job: TexJob): ArrayBuffer {
  const w = job.ow;
  const h = job.oh;
  const out = new Uint8Array(w * h * 4);
  const sc = Math.max(0.0001, job.w / job.ow);
  const p = job.p;
  switch (job.type) {
    case T_BRUSHED_METAL:
      brushedMetal(p, w, h, out);
      break;
    case T_CAUSTICS:
      caustics(p, w, h, sc, out);
      break;
    case T_PLASMA:
      plasma(p, w, h, out);
      break;
    case T_QUILT:
      quilt(p, w, h, out);
      break;
    case T_GMIC_RD:
      reactionDiffusion(p, w, h, sc, out);
      break;
    case T_ORGANIC_FIBERS:
      organicFibers(p, w, h, sc, out);
      break;
    default:
      break;
  }
  return out.buffer;
}
