// The fast-noise textures (com.t8rin.fast_noise.texture.*TextureGenerator). That library's code is not part of
// ./source, so each texture is rebuilt here from its name, its parameters (FastNoiseParams.fastNoiseConfig: what
// each value means) and its default colours, to look like the original's output. Each returns a pixel function
// over the texture's own pixel space (w x h).
import {
  addRgb, argb, clamp01, contrastF, fbm, fbm01, fract, hash1, hash2, hsvToRgb, mix, modF, noise2, ramp, rgb,
  ridged, scaleRgb, screen, smoothStep, snoise, voronoi, VCX, VCY, VF1, VF2, VID
} from './TextureNoise';
import { TEXTURE_TYPES, TextureParamsT } from './TextureModel';

export type PixFn = (x: number, y: number) => number;

function lineMask(d: number, width: number, soft: number): number {
  return 1 - smoothStep(width, width + Math.max(0.0001, soft), d);
}

function mandelIter(cx: number, cy: number, maxIt: number, burning: boolean): number {
  let zx = 0;
  let zy = 0;
  let i = 0;
  while (i < maxIt) {
    if (burning) {
      zx = Math.abs(zx);
      zy = Math.abs(zy);
    }
    const nx = zx * zx - zy * zy + cx;
    zy = 2 * zx * zy + cy;
    zx = nx;
    if (zx * zx + zy * zy > 256) {
      break;
    }
    i++;
  }
  if (i >= maxIt) {
    return -1;
  }
  const lz = Math.log(zx * zx + zy * zy) / 2;
  const nu = Math.log(lz / Math.LN2) / Math.LN2;
  return i + 1 - nu;
}

function juliaIter(zx: number, zy: number, cx: number, cy: number, maxIt: number): number {
  let i = 0;
  while (i < maxIt) {
    const nx = zx * zx - zy * zy + cx;
    zy = 2 * zx * zy + cy;
    zx = nx;
    if (zx * zx + zy * zy > 256) {
      break;
    }
    i++;
  }
  if (i >= maxIt) {
    return -1;
  }
  const lz = Math.log(zx * zx + zy * zy) / 2;
  return i + 1 - Math.log(lz / Math.LN2) / Math.LN2;
}

function stars(x: number, y: number, seed: number, amount: number, color: number): number {
  const gx = Math.floor(x / 3);
  const gy = Math.floor(y / 3);
  const r = hash2(gx, gy, seed + 999);
  if (r > 1 - amount * 0.02) {
    return hash2(gx, gy, seed + 5) * 0.8 + 0.2;
  }
  return 0;
}

export function fastPixelFn(t: number, p: TextureParamsT, w: number, h: number): PixFn {
  const fp = p.fast!;
  const s = fp.scale;
  const v = fp.values;
  const C = fp.colors;
  const sd = fp.seed;
  const minWH = Math.max(1, Math.min(w, h));
  const cxc = w / 2;
  const cyc = h / 2;
  // centred, aspect-correct coordinates in -1..1 over the shorter side
  const cx = (x: number): number => (x - cxc) / (minWH / 2);
  const cy = (y: number): number => (y - cyc) / (minWH / 2);
  const c0 = C.length > 0 ? C[0] : 0xFF000000;
  const c1 = C.length > 1 ? C[1] : c0;
  const c2 = C.length > 2 ? C[2] : c1;
  const c3 = C.length > 3 ? C[3] : c2;
  const pal3: number[] = [c0, c1, c2];
  const pal4: number[] = [c0, c1, c2, c3];
  // normalized textures: value1 density, value2 warp / variation, value3 sharpness, value4 glow, value5 contrast
  const a = v[0];
  const b = v[1];
  const sh = v[2];
  const gl = v[3];
  const k = v[4];
  // final colouring of the normalized textures: field f (0..1) on bg -> primary -> secondary, highlight `hl`
  const norm = (f: number, hl: number): number => {
    const base = ramp(pal3, contrastF(f, k));
    return screen(base, c3, hl * (0.4 + gl));
  };
  const sharpen = (f: number): number => {
    const e = 0.5 - sh * 0.48;
    return smoothStep(0.5 - e, 0.5 + e, f);
  };
  const warpAmt = (x: number, y: number, amt: number, fr: number): number[] => {
    const wx = x + amt * fbm(x * fr, y * fr, sd + 101, 3);
    const wy = y + amt * fbm(x * fr + 37, y * fr - 11, sd + 202, 3);
    return [wx, wy];
  };
  switch (TEXTURE_TYPES[t][0]) {
    case 'Brick':
      return (x: number, y: number): number => {
        const u = x * s;
        const vv = y * s;
        const row = Math.floor(vv);
        const aspect = Math.max(0.1, v[0]);
        const bx = (u + (row % 2 !== 0 ? 0.5 * aspect : 0)) / aspect;
        const col = Math.floor(bx);
        const fx = (bx - col) * aspect;
        const fy = vv - row;
        const de = Math.min(fx, aspect - fx, fy, 1 - fy);
        const mw = v[1] * 0.5;
        const n = fbm(u * 8, vv * 8, sd, 3);
        if (de < mw + n * 0.02 * v[3]) {
          return scaleRgb(c0, 0.9 + n * 0.2 * (1 + v[3]));
        }
        const r = hash2(col, row, sd);
        let c = mix(c1, c2, 0.5 + (r - 0.5) * v[2] * 4 + n * v[3]);
        const bev = v[4] * 0.12;
        if (de - mw < bev) {
          const kk = 1 - (de - mw) / Math.max(0.0001, bev);
          c = fy < 0.5 || fx < aspect / 2 ? mix(c, c3, kk * 0.6) : scaleRgb(c, 1 - kk * 0.3);
        }
        return c;
      };
    case 'Camouflage':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[3] * s * 0.6, 1.3);
        const soft = Math.max(0.002, v[4]);
        const n1 = fbm01(wv[0], wv[1], sd, 4);
        const n2 = fbm01(wv[0] + 41, wv[1] - 13, sd + 1, 4);
        const n3 = fbm01(wv[0] - 77, wv[1] + 29, sd + 2, 4);
        let c = c1;
        c = mix(c, c2, smoothStep(v[1] - soft, v[1] + soft, n2));
        c = mix(c, c0, smoothStep(1 - v[0] - soft, 1 - v[0] + soft, n1) * smoothStep(0.45, 0.5, n1));
        c = mix(c, c3, smoothStep(v[2] - soft, v[2] + soft, n3));
        return c;
      };
    case 'Cell':
    case 'Ice':
    case 'WaterRipple':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const isCell = name === 'Cell';
        const isIce = name === 'Ice';
        const freq = name === 'WaterRipple' ? v[0] / 22 : 1;
        const dist = isCell ? v[3] : (isIce ? v[3] : v[1]);
        const wv = warpAmt(x * s * freq, y * s * freq, dist * s * 0.5, 1);
        voronoi(wv[0], wv[1], sd, isCell ? v[0] : 1);
        const edge = VF2 - VF1;
        if (isCell) {
          const bw = v[1];
          const line = lineMask(edge, bw * 0.5, 0.06);
          const inner = mix(c0, c1, 0.6 + (VID - 0.5) * v[4]);
          let c = mix(inner, c2, line);
          c = screen(c, c3, v[2] * line * 0.8);
          return c;
        }
        if (isIce) {
          const line = lineMask(edge, v[0] * 0.5, 0.04);
          const n = fbm01(x * s * 3, y * s * 3, sd + 9, 4);
          let c = mix(c0, c1, 0.55 + n * v[2] * 0.6 + (VID - 0.5) * 0.2);
          c = mix(c, c2, v[1] * smoothStep(0.55, 0.9, n));
          c = mix(c, c3, line);
          if (hash2(Math.floor(x), Math.floor(y), sd) > 1 - v[4] * 0.01) {
            c = 0xFFFFFFFF;
          }
          return c;
        }
        const line = lineMask(edge, 0.05, 0.05 + v[2] * 0.05);
        const depth = mix(c0, c1, 0.5 + (VID - 0.5) * v[3] + VF1 * 0.4);
        return screen(depth, c2, line * (0.4 + v[4] * 0.8));
      };
    case 'Cloud':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[3] * s * 0.4, 1);
        const n = fbm01(wv[0], wv[1], sd, 3 + Math.round(v[2] * 4));
        const cov = smoothStep(1 - v[0] - v[1] * 0.5, 1 - v[0] + v[1] * 0.5, n);
        const sky = c0;
        const cloud = mix(c1, c2, smoothStep(0.3, 0.8, n) * v[4] + 0.3);
        return mix(sky, cloud, cov);
      };
    case 'Crack':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[2] * s * 0.4, 1);
        voronoi(wv[0] * (0.6 + v[1]), wv[1] * (0.6 + v[1]), sd, 1);
        const e1 = VF2 - VF1;
        voronoi(wv[0] * 2.3, wv[1] * 2.3, sd + 5, 1);
        const e2 = VF2 - VF1;
        const n = fbm01(x * s * 4, y * s * 4, sd + 3, 4);
        let c = mix(c0, c1, n);
        const crack = Math.max(lineMask(e1, v[0], 0.03), lineMask(e2, v[0] * 0.6, 0.03) * v[4]);
        c = mix(c, c3, smoothStep(0, 1, crack) * 0.5 * v[3] + lineMask(e1, v[0] * 2, 0.05) * 0.2);
        return mix(c, c2, crack);
      };
    case 'Fabric':
      return (x: number, y: number): number => {
        const u = x * s * v[0];
        const vv = y * s * v[1];
        const iu = Math.floor(u);
        const iv = Math.floor(vv);
        const fu = u - iu;
        const fv = vv - iv;
        const over = (iu + iv) % 2 === 0;
        const jit = (hash2(iu, iv, sd) - 0.5) * v[2];
        const thread = over ? Math.sin(fv * Math.PI) : Math.sin(fu * Math.PI);
        let c = over ? c0 : c1;
        c = mix(c, c2, (1 - thread) * v[3] * 1.2 + jit * 0.3);
        c = mix(c, c3, thread * 0.25 + v[4] * fbm01(x * 0.8, y * 0.8, sd, 2) * 0.3);
        const plaid = smoothStep(0.45, 0.5, fract(x * s * 0.6)) * 0.08;
        return scaleRgb(c, 1 - plaid);
      };
    case 'Foliage':
      return (x: number, y: number): number => {
        const d = 1 + v[0] * 1.5;
        voronoi(x * s * d, y * s * d, sd, 1);
        const edge = VF2 - VF1;
        const leaf = smoothStep(0, 0.1 + v[1] * 0.3, edge);
        const lx = x * s * d - VCX;
        const ly = y * s * d - VCY;
        const vein = lineMask(Math.abs(lx * 0.7 + ly * 0.7), 0.02, 0.04) * v[2];
        const light = clamp01(0.5 + (lx - ly) * v[3] * 0.8);
        let c = mix(c1, c2, light * (0.6 + (VID - 0.5) * v[4] * 1.2));
        c = mix(c, c3, vein * 0.6 + light * 0.15);
        return mix(c0, c, leaf);
      };
    case 'Honeycomb':
      return (x: number, y: number): number => {
        const sc = s * 1.0;
        let qx = x * sc * 2 / Math.sqrt(3);
        let qy = y * sc - qx * 0.5 * Math.sqrt(3) * 0 ;
        qx += snoise(x * s, y * s, sd) * v[2] * 0.3;
        qy += snoise(x * s + 5, y * s, sd) * v[2] * 0.3;
        const r = 1;
        // axial hex distance field
        const hx = qx;
        const hy = qy * 2 / Math.sqrt(3);
        const gx = Math.round(hx);
        const off = (gx & 1) * 0.5;
        const gy = Math.round(hy - off);
        let best = 1e9;
        let dmin = 1e9;
        for (let i = -1; i <= 1; i++) {
          for (let j = -1; j <= 1; j++) {
            const cxh = gx + i;
            const cyh = gy + j + ((cxh & 1) * 0.5);
            const dx = (hx - cxh) * Math.sqrt(3) / 2;
            const dy = (hy - cyh) * Math.sqrt(3) / 2;
            const d = Math.sqrt(dx * dx + dy * dy);
            if (d < best) {
              dmin = best;
              best = d;
            } else if (d < dmin) {
              dmin = d;
            }
          }
        }
        const edge = (dmin - best) * r;
        const border = lineMask(edge, v[0] * 1.2, 0.04);
        const bevel = smoothStep(v[0], v[0] + v[1] * 0.6, edge);
        let c = mix(c1, c2, bevel * (0.4 + v[3] * 0.8));
        c = screen(c, c3, (1 - best * 1.6) * v[4] * bevel);
        c = mix(c, c0, border * 0.9);
        return c;
      };
    case 'Lava':
      return (x: number, y: number): number => {
        const fr = 1 + v[1] * 0.3;
        const wv = warpAmt(x * s * fr, y * s * fr, v[0] * s * 0.12, 1);
        const n = ridged(wv[0], wv[1], sd, 3 + Math.round(v[2] * 4));
        const crust = smoothStep(1 - v[3], 1 - v[3] + 0.15, 1 - n);
        let c = ramp([c1, c2], smoothStep(0.5, 1, n));
        c = screen(c, c2, n * v[4] * 0.4);
        return mix(c, c0, crust);
      };
    case 'Nebula':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[0] * s * 0.08, 1.5);
        const n = fbm01(wv[0], wv[1], sd, 5);
        const m = fbm01(wv[0] + 7, wv[1] - 3, sd + 4, 4);
        const dens = contrastF(smoothStep(1 - v[1], 1, n), v[4]);
        let c = mix(c0, mix(c1, c2, m), dens);
        c = screen(c, c3, dens * dens * v[3] * 0.5);
        const st = stars(x, y, sd, v[2] * 3, 0xFFFFFFFF);
        return screen(c, 0xFFFFFFFF, st);
      };
    case 'Paper':
      return (x: number, y: number): number => {
        const fib = snoise(x * s * v[0] * 0.2, y * s * 2, sd);
        const fib2 = snoise(x * s * 2, y * s * v[0] * 0.2, sd + 1);
        const n = fbm01(x * s, y * s, sd + 2, 4);
        let c = mix(c0, c1, n * 0.8);
        c = mix(c, c2, smoothStep(0.5, 1, Math.abs(fib + fib2)) * v[1]);
        c = mix(c, c3, smoothStep(1 - v[3] * 0.6, 1, fbm01(x * s * 0.5, y * s * 0.5, sd + 9, 3)) * 0.6);
        const g = (hash2(Math.floor(x), Math.floor(y), sd) - 0.5) * v[2] * 40 * (0.5 + v[4]);
        return addRgb(c, 0xFFFFFFFF, g / 255);
      };
    case 'Rust':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[3] * s * 0.1, 1.2);
        const n = contrastF(fbm01(wv[0], wv[1], sd, 6), v[4]);
        const cor = smoothStep(1 - v[0] - 0.05, 1 - v[0] + 0.15, n);
        let c = mix(c0, mix(c1, c2, fbm01(wv[0] * 3, wv[1] * 3, sd + 3, 3)), cor);
        c = mix(c, c3, cor * smoothStep(0.6, 0.9, fbm01(x * s * 4, y * s * 4, sd + 5, 3)) * (0.3 + v[2]));
        if (hash2(Math.floor(x / 2), Math.floor(y / 2), sd) < v[1] * 0.05) {
          c = scaleRgb(c, 0.5);
        }
        return c;
      };
    case 'Sand':
      return (x: number, y: number): number => {
        const ang = v[1];
        // Android: the dune crests run along the wind angle, rising to the right (bands across x sin + y cos)
        const u = (x * Math.sin(ang) + y * Math.cos(ang)) * s;
        const vv = (x * Math.cos(ang) - y * Math.sin(ang)) * s;
        const dune = Math.sin(u * v[0] * 0.5 + fbm(u * 0.5, vv * 0.5, sd, 3) * 3);
        const rip = Math.sin(u * v[0] * 4 + fbm(u * 2, vv * 2, sd + 1, 2) * 2) * v[2] * 0.3;
        const f = contrastF(dune * 0.5 + 0.5 + rip, v[4]);
        const c = ramp(pal3, f);
        const g = (hash2(Math.floor(x), Math.floor(y), sd) - 0.5) * v[3] * 50;
        return addRgb(c, 0xFFFFFFFF, g / 255);
      };
    case 'Smoke':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[0] * s * 0.12, 1);
        const n = fbm01(wv[0], wv[1], sd, 3 + Math.round(v[4] * 4));
        const wisp = Math.pow(ridged(wv[0] * 1.5, wv[1] * 1.5, sd + 3, 3), 1 + v[2]);
        const f = contrastF(n * v[1] * 1.5 + wisp * 0.6, v[3]);
        return ramp(pal3, f);
      };
    case 'Stone':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[3] * s * 0.2, 1);
        const n = contrastF(fbm01(wv[0], wv[1], sd, 6), v[4]);
        let c = mix(c0, c1, n);
        const vein = ridged(x * v[2], y * v[2], sd + 7, 4);
        c = mix(c, c2, smoothStep(0.85, 0.98, vein) * v[1]);
        const g = (hash2(Math.floor(x), Math.floor(y), sd) - 0.5) * v[0] * 60;
        return addRgb(c, 0xFFFFFFFF, g / 255);
      };
    case 'Terrain':
      return (x: number, y: number): number => {
        const n = fbm01(x * s, y * s, sd, 3 + Math.round(v[3] * 5));
        const er = ridged(x * s * 2, y * s * 2, sd + 3, 3) * v[2] * 0.2;
        const hgt = n - er;
        if (hgt < v[0] * 0.6) {
          return mix(c0, c1, hgt / Math.max(0.01, v[0] * 0.6) * 0.3);
        }
        if (hgt > 1 - (1 - v[4]) * 0.5) {
          return c3;
        }
        return mix(c1, c2, smoothStep(v[1] * 0.6, v[1] * 0.9, hgt));
      };
    case 'Topography':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[3] * s * 0.1, 1);
        const n = contrastF(fbm01(wv[0], wv[1], sd, 4), v[4]);
        const bands = n * v[0];
        const d = Math.abs(fract(bands) - 0.5) * 2;
        const line = lineMask(1 - d, v[1] * 0.3, 0.05);
        const shade = mix(c0, c1, n * (0.5 + v[2]));
        return mix(shade, c2, line);
      };
    case 'AdvancedWood':
      return (x: number, y: number): number => {
        const u = x * s;
        const vv = y * s / Math.max(1, v[3]);
        const wv = warpAmt(u, vv, v[2] * s * 0.15, 1);
        const ring = fract(Math.sqrt(wv[0] * wv[0] * 0.01 + wv[1] * wv[1]) * v[0] * 0.3);
        let f = smoothStep(0, 0.8, ring);
        const grain = snoise(x * 0.4, y * 0.02, sd) * v[1];
        f = clamp01(f * v[4] * 1.5 + grain * 0.4 + 0.2);
        let c = mix(c0, c1, f);
        if (hash2(Math.floor(x / 2), Math.floor(y / 6), sd) > 0.985) {
          c = mix(c, c2, 0.6);
        }
        return c;
      };
    case 'Grass':
      return (x: number, y: number): number => {
        const n = fbm01(x * s * 0.3, y * s * 0.3, sd, 3);
        const patch = smoothStep(0.5 - v[3] * 0.3, 0.6, n);
        const bx = x * (0.4 + v[0] * 0.4) + snoise(x * 0.02, y * 0.02, sd) * v[2] * 6;
        const by = y / Math.max(1, v[1] * 0.08);
        const blade = hash2(Math.floor(bx), Math.floor(by), sd);
        let c = mix(c1, c2, blade);
        c = mix(c, c3, smoothStep(0.85, 1, blade) * v[4] * 2);
        return mix(c0, c, 0.6 + patch * 0.4);
      };
    case 'Dirt':
      return (x: number, y: number): number => {
        const n = fbm01(x * s, y * s, sd, 5);
        const cl = smoothStep(0.4, 0.7, fbm01(x * s * 3, y * s * 3, sd + 1, 3)) * v[0];
        let c = mix(c0, c1, n + cl * 0.3);
        c = mix(c, c2, smoothStep(1 - v[1] * 0.6, 1, n) * 0.6 + (1 - v[1]) * 0.1);
        voronoi(x * s * 5, y * s * 5, sd + 3, 1);
        if (VF1 < v[2] * 0.12) {
          c = mix(c, c3, 0.7);
        }
        const g = (hash2(Math.floor(x), Math.floor(y), sd) - 0.5) * v[3] * 40;
        return addRgb(c, 0xFFFFFFFF, g / 255 + (VID - 0.5) * v[4] * 0.05);
      };
    case 'Leather':
      return (x: number, y: number): number => {
        voronoi(x * s * 2, y * s * 2, sd, 1);
        const wr = smoothStep(0, 0.25 + v[3] * 0.3, VF2 - VF1);
        const n = fbm01(x * s, y * s, sd + 1, 4);
        let c = mix(c0, c1, 0.3 + wr * v[0] + n * 0.3);
        c = mix(c, c2, n * v[4] * 3);
        if (hash2(Math.floor(x / 2), Math.floor(y / 2), sd) < v[1] * 0.06) {
          c = mix(c, c3, 0.5);
        }
        const g = (hash2(Math.floor(x), Math.floor(y), sd + 2) - 0.5) * v[2] * 30;
        return addRgb(c, 0xFFFFFFFF, g / 255);
      };
    case 'Concrete':
    case 'Asphalt':
      return (x: number, y: number): number => {
        const n = contrastF(fbm01(x * s, y * s, sd, 5), v[4]);
        let c = ramp(pal3, n * 0.8 + 0.1);
        const agg = hash2(Math.floor(x / 2), Math.floor(y / 2), sd);
        if (agg > 1 - v[0] * 0.1) {
          c = mix(c, c2, 0.7);
        }
        c = mix(c, c0, smoothStep(1 - v[1] * 0.5, 1, fbm01(x * s * 0.4, y * s * 0.4, sd + 4, 3)) * 0.5);
        voronoi(x * s * 0.6, y * s * 0.6, sd + 5, 1);
        c = mix(c, c3, lineMask(VF2 - VF1, 0.01, 0.01) * v[3]);
        const g = (hash2(Math.floor(x), Math.floor(y), sd + 1) - 0.5) * v[2] * 50;
        return addRgb(c, 0xFFFFFFFF, g / 255);
      };
    case 'Moss':
      return (x: number, y: number): number => {
        const n = fbm01(x * s * 0.6, y * s * 0.6, sd, 5);
        const cl = smoothStep(0.5 - v[4] * 0.2, 0.7, n);
        const fib = hash2(Math.floor(x), Math.floor(y), sd);
        let c = mix(c1, c2, n * (0.6 + v[3] * 0.4) + (fib - 0.5) * v[1] * 0.4);
        c = mix(c, c3, smoothStep(0.92, 1, fib) * v[2]);
        return mix(c0, c, 0.4 + cl * v[0]);
      };
    case 'Fire':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[1] * s * 0.1, 1);
        const n = fbm01(wv[0] * (v[0] / 8), wv[1], sd, 3 + Math.round(v[4] * 4));
        const f = smoothStep(0.45, 0.9, n) * (0.5 + v[2]);
        let c = ramp(pal4, f);
        c = mix(c, c0, smoothStep(0.3, 0.5, 1 - n) * v[3]);
        return c;
      };
    case 'Aurora':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[1] * s * 0.1, 1);
        const band = Math.sin(wv[1] * v[0] * 0.6 + fbm(wv[0] * 0.5, wv[1] * 0.5, sd, 3) * 4);
        const rib = Math.pow(clamp01(1 - Math.abs(band)), 3);
        const f = contrastF(rib, v[4]);
        let c = mix(c0, mix(c1, c2, fbm01(wv[0], wv[1], sd + 3, 3)), f);
        c = mix(c, c3, f * smoothStep(0.6, 1, fbm01(wv[0] * 2, wv[1] * 2, sd + 5, 2)) * 0.5);
        c = screen(c, c2, f * v[2] * 0.3);
        return screen(c, 0xFFFFFFFF, stars(x, y, sd, v[3] * 2, 0));
      };
    case 'OilSlick':
    case 'HolographicFoil':
    case 'Opal':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const bands = name === 'Opal' ? v[2] : v[0];
        const dist = name === 'Opal' ? v[3] : (name === 'HolographicFoil' ? v[1] * 40 : v[1]);
        const wv = warpAmt(x * s, y * s, dist * s * 0.1, 1.4);
        const n = fbm01(wv[0], wv[1], sd, 4);
        const ph = n * bands * 0.25 + (name === 'HolographicFoil' ? (x * Math.cos(v[3]) + y * Math.sin(v[3])) *
          s * 0.5 : 0);
        const irid = hsvToRgb(ph, 0.6, 1);
        if (name === 'Opal') {
          const base = mix(c0, 0xFFFFFFFF, v[1] * 0.4);
          return mix(base, ramp([c1, c2, c3], fract(ph)), v[0] * 0.6 * smoothStep(0.3, 0.7, n));
        }
        if (name === 'HolographicFoil') {
          const base = mix(c0, ramp([c1, c2, c3], fract(ph)), v[2] * 0.5);
          return screen(base, irid, v[4] * 0.3);
        }
        const dark = mix(c0, ramp([c1, c2, c3], fract(ph)), v[2] * (1 - v[3] * 0.5));
        return mix(dark, irid, 0.15);
      };
    case 'Watercolor':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[4] * s * 30, 1);
        const n = fbm01(wv[0], wv[1], sd, 4);
        const m = fbm01(wv[0] + 9, wv[1] - 4, sd + 1, 4);
        const bloom = smoothStep(0.45 - v[0] * 0.2, 0.6, n);
        let c = mix(c0, mix(c1, c2, m), bloom * v[1] * 1.3);
        const edge = lineMask(Math.abs(n - 0.55), 0.01, 0.02) * v[2];
        c = mix(c, c3, edge * 0.5);
        return mix(c, c0, v[3] * 0.3);
      };
    case 'AbstractFlow':
    case 'InkMarbling':
    case 'DamascusSteel':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const freq = v[0];
        const dist = name === 'DamascusSteel' ? v[2] : v[1];
        const wv = warpAmt(x * s, y * s, dist * s * 0.1, 1);
        let f = Math.sin(wv[0] * freq * 0.5 + fbm(wv[0], wv[1], sd, 3) * 6) * 0.5 + 0.5;
        if (name === 'AbstractFlow') {
          f = smoothStep(0.5 - 0.5 / Math.max(0.2, v[3] * 2), 0.5 + 0.5 / Math.max(0.2, v[3] * 2), f);
          const c = ramp([c0, c1, c2], f);
          return screen(c, c3, lineMask(Math.abs(f - 0.5), 0.02, 0.05) * v[4]);
        }
        if (name === 'InkMarbling') {
          const g = contrastF(f, v[4]);
          const m = fbm01(wv[0] * 2, wv[1] * 2, sd + 3, 3);
          return ramp([c0, c1, c2, c3], g * (0.5 + v[3]) + m * v[2] * 0.3);
        }
        return ramp([c0, c1, c2], contrastF(f, v[4])) === 0 ? c0 :
        mix(ramp([c0, c1, c2], contrastF(f, v[4])), c3, (1 - v[3]) * 0.2);
      };
    case 'Lightning':
    case 'Bioluminescence':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const turb = name === 'Lightning' ? v[1] : v[2];
        const wv = warpAmt(x * s, y * s, turb * s * 0.1, 1);
        const r = ridged(wv[0] * (name === 'Lightning' ? v[0] / 7 : 1), wv[1], sd, 4);
        const width = name === 'Lightning' ? v[2] : v[0] * 0.1;
        const bolt = smoothStep(1 - width * 2 - 0.02, 1, r);
        const glow = smoothStep(0.6, 1, r) * v[3];
        let c = mix(c0, c1, glow);
        c = mix(c, c2, bolt);
        return screen(c, c3, bolt * bolt * (name === 'Lightning' ? v[4] : v[4] * 0.5));
      };
    case 'Velvet':
      return (x: number, y: number): number => {
        const d = v[1];
        const u = x * Math.cos(d) + y * Math.sin(d);
        const fold = Math.sin(u * s * 0.5 + fbm(x * s * 0.3, y * s * 0.3, sd, 3) * 3 * v[4]) * 0.5 + 0.5;
        const fib = (hash2(Math.floor(x), Math.floor(y), sd) - 0.5) * v[0] * 0.3;
        let c = mix(c0, c1, 0.5 + fold * 0.5 * (1 - v[2] * 0.5) + fib);
        c = mix(c, c2, smoothStep(0.7, 1, fold) * v[3]);
        return mix(c, c3, smoothStep(0.95, 1, fold) * 0.3);
      };
    case 'CosmicVortex':
    case 'FractalBloom':
    case 'ChromaticTunnel':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const ang = Math.atan2(py, px);
        if (name === 'CosmicVortex') {
          const sp = Math.sin(ang * v[0] + Math.log(r + 0.001) * v[1] + snoise(px * 3, py * 3, sd) * v[2] * 4);
          const arm = Math.pow(clamp01(sp * 0.5 + 0.5), 4) * clamp01(1.2 - r);
          let c = mix(c0, mix(c1, c2, r), arm);
          c = screen(c, c3, Math.exp(-r * 8) * (0.5 + v[4]));
          return screen(c, 0xFFFFFFFF, stars(x, y, sd, v[3] * 2, 0));
        }
        if (name === 'FractalBloom') {
          const petals = Math.abs(Math.cos(ang * v[0] / 2 + r * v[2]));
          const layers = fract(r * v[1] * 0.5);
          const f = clamp01(petals - r * 0.9) * (0.6 + layers * 0.4 * v[3]);
          let c = mix(c0, mix(c1, c2, 1 - r), smoothStep(0.05, 0.3, f));
          return screen(c, c3, Math.exp(-r * 6) * v[4]);
        }
        const tun = fract(1 / (r + 0.05) * v[0] * 0.1 + ang / (Math.PI * 2) * v[1]);
        const fac = Math.abs(Math.cos(ang * v[2] * 0.5));
        const f = clamp01(tun * (0.6 + fac * 0.4 * v[3]));
        let c = ramp([c0, c1, c2, c3], f);
        c = mix(c, c0, Math.exp(-r * 10));
        return screen(c, c3, f * v[4] * 0.3);
      };
    case 'LavaLamp':
      return (x: number, y: number): number => {
        const wv = warpAmt(x * s, y * s, v[2] * s * 0.1, 1);
        const n = fbm01(wv[0] * v[0] / 6, wv[1] * v[0] / 6, sd, 3);
        const blob = smoothStep(0.5 - v[1] * 0.2, 0.52, n);
        let c = mix(c0, mix(c1, c2, smoothStep(0.5, 0.8, n)), contrastF(blob, v[4]));
        return screen(c, c3, smoothStep(0.65, 0.9, n) * v[3]);
      };
    case 'EventHorizon':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const tilt = 0.1 + v[0] * 0.4;
        const rh = 0.15 + v[1] * 0.5;
        const r = Math.sqrt(px * px + py * py);
        const dr = Math.sqrt(px * px + (py / tilt) * (py / tilt));
        let c = c0;
        c = screen(c, 0xFFFFFFFF, stars(x, y, sd, v[4] * 2, 0));
        const disk = Math.exp(-Math.pow((dr - rh * 1.5) / Math.max(0.01, v[2] * 3), 2));
        c = screen(c, mix(c1, c2, disk), disk);
        const ring = Math.exp(-Math.pow((r - rh * 1.05) / 0.015, 2));
        c = screen(c, c3, ring * v[3]);
        if (r < rh && !(py > 0 && dr < rh * 1.5 + v[2])) {
          return 0xFF000000;
        }
        return c;
      };
    case 'EclipseCorona':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const ang = Math.atan2(py, px);
        const moon = 0.2 + v[0] * 0.6;
        if (r < moon) {
          return 0xFF000000;
        }
        const rays = 0.5 + 0.5 * Math.sin(ang * v[2] + snoise(ang * 3, r * 4, sd) * v[3] * 6);
        const cor = Math.exp(-(r - moon) / Math.max(0.01, v[1] * 0.5)) * (0.6 + rays * 0.4);
        let c = mix(c0, c1, cor * 0.8);
        c = mix(c, c2, Math.pow(cor, 1.5));
        c = screen(c, c3, Math.exp(-(r - moon) * 60) * 0.9);
        const dx = px - moon * 0.7;
        const dy = py + moon * 0.7;
        return screen(c, 0xFFFFFFFF, Math.exp(-(dx * dx + dy * dy) * 400) * v[4]);
      };
    case 'StrangeAttractor':
      return (x: number, y: number): number => {
        const px = cx(x) * 1.2;
        const py = cy(y) * 1.2;
        let acc = 0;
        const lobes = Math.max(1, Math.round(v[0]));
        for (let i = 0; i < lobes; i++) {
          const ang = i * Math.PI * 2 / lobes;
          const ox = Math.cos(ang) * 0.45;
          const oy = Math.sin(ang) * 0.45;
          const dx = px - ox;
          const dy = py - oy;
          const rr = Math.sqrt(dx * dx + dy * dy);
          const orbit = Math.abs(Math.sin(rr * v[1] + Math.atan2(dy, dx) * v[2] * 0.2));
          acc += Math.exp(-rr * 3) * smoothStep(1 - v[3] * 8, 1, orbit);
        }
        const f = clamp01(acc);
        let c = mix(c0, mix(c1, c2, f), smoothStep(0, 0.3, f));
        return screen(c, c3, f * f * v[4]);
      };
    case 'FerrofluidCrown':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const ang = Math.atan2(py, px);
        const body = 0.25 + v[2] * 0.6;
        const spike = Math.pow(Math.abs(Math.cos(ang * v[0] / 2)), 8) * v[1] * 0.6 * (1 + snoise(ang * 5, 0, sd) *
          v[4] * 0.3);
        const edge = body + spike;
        if (r > edge) {
          const sh = Math.exp(-(r - edge) * 10);
          return mix(c0, c1, sh * 0.25);
        }
        const lit = clamp01(1 - Math.sqrt((px + 0.3 * body) * (px + 0.3 * body) + (py + 0.3 * body) *
          (py + 0.3 * body)) / body);
        let c = mix(c1, c2, r / edge * 0.5);
        return screen(c, c3, Math.pow(lit, 6) * v[3]);
      };
    case 'Supernova':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const ang = Math.atan2(py, px);
        const rs = 0.3 + v[0] * 0.6;
        const n = snoise(Math.cos(ang) * 3, Math.sin(ang) * 3 + r * 4, sd) * v[3];
        const shell = Math.exp(-Math.pow((r - rs + n * 0.08) / Math.max(0.01, v[1] * 1.5), 2));
        const ej = Math.pow(clamp01(0.5 + 0.5 * Math.sin(ang * 40 + n * 6)), 4) * v[2] * clamp01(1 - r / rs);
        let c = screen(c0, 0xFFFFFFFF, stars(x, y, sd, v[4] * 2, 0));
        c = screen(c, c1, ej + clamp01(1 - r / rs) * 0.3);
        c = screen(c, c2, shell);
        return screen(c, c3, Math.exp(-r * 30));
      };
    case 'Iris':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const ang = Math.atan2(py, px);
        const pr = 0.1 + v[0] * 0.4;
        const ir = pr + 0.2 + v[1] * 0.5;
        if (r > ir) {
          return c0;
        }
        if (r < pr) {
          const dx = px + pr * 0.4;
          const dy = py + pr * 0.4;
          return screen(0xFF000000, 0xFFFFFFFF, Math.exp(-(dx * dx + dy * dy) * 900) * v[4]);
        }
        const fib = 0.5 + 0.5 * Math.sin(ang * v[2] + snoise(ang * 6, r * 10, sd) * 3);
        const tt = (r - pr) / (ir - pr);
        let c = mix(c3, mix(c2, c1, tt), smoothStep(0.05, 0.3, tt));
        c = scaleRgb(c, 0.6 + fib * 0.6 * (0.5 + v[3]));
        const dx = px + ir * 0.5;
        const dy = py + ir * 0.5;
        return screen(c, 0xFFFFFFFF, Math.exp(-(dx * dx + dy * dy) * 600) * v[4]);
      };
    case 'PeacockFeather':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y) + 0.1;
        const ex = px / 0.75;
        const ey = py;
        const r = Math.sqrt(ex * ex + ey * ey) / (0.3 + v[0]);
        const barb = 0.5 + 0.5 * Math.sin(Math.atan2(py, px) * v[1] + r * 10 * v[2]);
        let c = mix(c0, c1, clamp01(1.2 - r * 0.6) * (0.5 + barb * 0.5) * (1 - v[4] * 0.3));
        if (r < 1) {
          c = mix(c, c3, smoothStep(0.55, 0.62, r));
          c = mix(c, c2, 1 - smoothStep(0.5, 0.56, r));
          c = mix(c, scaleRgb(c2, 0.4), 1 - smoothStep(0.25, 0.3, r));
        }
        const shaft = lineMask(Math.abs(px - (py - 0.3) * 0.1), 0.005, 0.004) * (py > 0.3 ? 1 : 0);
        c = mix(c, c3, shaft);
        return screen(c, hsvToRgb(r * 0.5, 0.5, 1), v[3] * 0.1);
      };
    case 'NautilusShell':
      return (x: number, y: number): number => {
        const px = cx(x) / 0.9;
        const py = cy(y) / 0.75;
        const r = Math.sqrt(px * px + py * py);
        if (r > 1) {
          return c0;
        }
        const ang = Math.atan2(py, px);
        const sp = fract(Math.log(r + 0.001) / (Math.PI * 2 / v[0]) * 3 - ang / (Math.PI * 2));
        const ch = Math.abs(Math.sin(ang * v[1] / 2));
        let c = mix(c2, c1, smoothStep(0.8, 1, r) * 0.6);
        c = mix(c, c1, lineMask(Math.abs(sp - 0.5), 0.01, 0.02) * 0.5 * v[3] + lineMask(ch, 0.01, 0.02) * 0.2);
        const ox = px - 0.55;
        const oy = py;
        c = mix(c, c1, (1 - smoothStep(0.15, 0.2 + v[2] * 0.2, Math.sqrt(ox * ox + oy * oy))) * 0.7);
        return screen(c, c3, v[4] * 0.3 * (1 - r));
      };
    case 'RingedPlanet':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const pr = 0.2 + v[0] * 0.5;
        const tilt = 0.08 + v[1] * 0.4;
        const r = Math.sqrt(px * px + py * py);
        let c = screen(c0, 0xFFFFFFFF, stars(x, y, sd, v[4] * 2, 0));
        const rr = Math.sqrt(px * px + (py / tilt) * (py / tilt));
        const ring = rr > pr * 1.3 && rr < pr * (1.3 + v[2] * 2) ?
          (0.6 + 0.4 * Math.sin(rr * 120)) : 0;
        const front = py > 0;
        if (ring > 0 && (!front ? r > pr : true) && !(r < pr && !front)) {
          c = mix(c, c3, ring * 0.9);
        }
        if (r < pr && !(ring > 0 && front)) {
          const band = 0.5 + 0.5 * Math.sin(py / pr * 12 + snoise(px * 4, py * 10, sd) * 1.5);
          let pc = mix(c2, scaleRgb(c2, 0.7), band);
          pc = mix(pc, c1, smoothStep(0.2, 1, (px + py) / pr * 0.7));
          c = mix(pc, c1, smoothStep(pr * 0.85, pr, r) * 0.5);
        } else if (r < pr * (1 + v[3] * 0.1)) {
          c = screen(c, c2, (1 - (r - pr) / (pr * v[3] * 0.1 + 0.0001)) * 0.3);
        }
        return c;
      };
    case 'Geode':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py) + fbm(px * 3, py * 3, sd, 3) * b * 0.3;
        const f = fract(r * (4 + a * 14));
        const band = sharpen(Math.abs(f - 0.5) * 2);
        const spark = hash2(Math.floor(x / 2), Math.floor(y / 2), sd) > 0.995 ? gl : 0;
        return norm(band, spark + (r < 0.1 ? 0.5 : 0));
      };
    case 'PrismaticLight':
    case 'SpectralPrism':
    case 'KaleidoscopeCrystal':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        let ang = Math.atan2(py, px);
        const seg = Math.round(4 + a * 16);
        const sector = Math.PI * 2 / seg;
        ang = Math.abs(modF(ang, sector) - sector / 2);
        const star = r * (0.7 + Math.cos(ang * (name === 'KaleidoscopeCrystal' ? 4 : 2)) * 0.3 * (1 + b));
        const rings = fract(star * (name === 'KaleidoscopeCrystal' ? 22 : 8));
        const f = sharpen(rings);
        return norm(f, (1 - f) * Math.exp(-r * 3) * 0.6);
      };
    case 'StainedGlass':
    case 'VolcanicObsidian':
    case 'OrigamiFacets':
    case 'Terrazzo':
    case 'SnakeSkin':
    case 'Kintsugi':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = 0.6 + a * 2.5;
        const wv = warpAmt(x * s * d, y * s * d, b * 0.6, 1);
        voronoi(wv[0], wv[1], sd, 1);
        const edge = VF2 - VF1;
        const lead = lineMask(edge, 0.03 + (1 - sh) * 0.05, 0.03);
        if (name === 'Kintsugi') {
          const n = fbm01(x * s * 2, y * s * 2, sd, 4);
          let c = mix(c0, c1, n * 0.6);
          c = mix(c, c2, lineMask(edge, 0.015, 0.02));
          return screen(c, c3, lineMask(edge, 0.006, 0.01) * gl);
        }
        if (name === 'Terrazzo') {
          const size = 0.18 + VID * 0.15 * (0.5 + b) + a * 0.1;
          const chip = 1 - smoothStep(size - 0.02 - (1 - sh) * 0.04, size, VF1);
          const col = VID < 0.33 ? c1 : (VID < 0.66 ? c2 : c3);
          return mix(c0, col, chip);
        }
        if (name === 'SnakeSkin') {
          const sc = 1 - smoothStep(0.05, 0.4, edge);
          let c = ramp([c1, c2, c3], VID * (0.5 + b) + (1 - VF1) * 0.3);
          return mix(c, c0, sc * sh);
        }
        if (name === 'OrigamiFacets') {
          const shade = 0.4 + 0.6 * hash1(Math.floor(VID * 1000), sd);
          let c = ramp([c1, c2], shade);
          c = mix(c, c3, smoothStep(0.85, 1, shade) * gl);
          return mix(c, c0, lead * 0.6);
        }
        if (name === 'VolcanicObsidian') {
          let c = mix(c0, c1, VID * 0.6);
          c = mix(c, c2, smoothStep(0.6, 1, 1 - VF1) * 0.4);
          return screen(c, c3, lineMask(edge, 0.01, 0.015) * gl * fbm01(x * s, y * s, sd + 5, 2));
        }
        const col = ramp([c1, c2, c3], VID);
        return mix(screen(col, 0xFFFFFFFF, (1 - VF1) * gl * 0.3), c0, lead);
      };
    case 'KelpForest':
      return (x: number, y: number): number => {
        const u = x * s * (1 + a * 2) + Math.sin(y * s * 2 + snoise(x * s, y * s * 0.2, sd) * b * 4) * 0.5;
        const stem = Math.abs(fract(u * 0.5) - 0.5) * 2;
        const f = sharpen(1 - stem);
        const depth = y / h;
        let c = mix(c0, mix(c1, c2, f), f * (0.6 + depth * 0.4));
        const ray = smoothStep(0.7, 1, Math.sin((x - y * 0.3) * s * 3) * 0.5 + 0.5) * gl * (1 - depth);
        return screen(c, c3, ray * 0.4 + (hash2(Math.floor(x / 3), Math.floor(y / 3), sd) > 0.98 ? 0.6 : 0));
      };
    case 'FrostFern':
    case 'DendriticCrystal':
    case 'CrystalGrowth':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        if (name === 'FrostFern') {
          const wv = warpAmt(x * s, y * s, b * 0.8, 1);
          const r = ridged(wv[0] * (1 + a), wv[1] * (1 + a), sd, 4);
          const f = smoothStep(0.82, 0.82 + (1 - sh) * 0.15 + 0.02, r);
          return norm(0.15 + f * 0.75 + fbm01(x * s, y * s, sd + 3, 3) * 0.2, f * 0.5);
        }
        const tile = name === 'DendriticCrystal' ? 0.5 / Math.max(0.0001, s) : 1e9;
        const lx = name === 'DendriticCrystal' ? modF(x, tile * 2) - tile : x - w / 2;
        const ly = name === 'DendriticCrystal' ? modF(y, tile * 2) - tile : y - h / 2;
        const r = Math.sqrt(lx * lx + ly * ly) / (name === 'DendriticCrystal' ? tile : minWH / 2);
        let ang = Math.atan2(ly, lx);
        const arms = Math.round(4 + a * 8);
        const sector = Math.PI * 2 / arms;
        ang = Math.abs(modF(ang, sector) - sector / 2);
        const arm = lineMask(ang * r, 0.01 + (1 - sh) * 0.02, 0.01);
        const branch = lineMask(Math.abs(fract(r * (6 + b * 12)) - 0.5) * 2 * ang * r * 4, 0.02, 0.02) *
          clamp01(1 - r);
        if (name === 'CrystalGrowth') {
          const sp = clamp01(Math.abs(Math.sin(Math.atan2(ly, lx) * (10 + a * 30) + fbm(r * 4, 0, sd, 2) * b * 6)));
          return norm(sharpen(sp) * 0.7 + 0.15, Math.exp(-r * 8) * 0.5);
        }
        const f = clamp01(arm + branch) * clamp01(1.1 - r);
        return norm(f * 0.9, f * f * 0.8);
      };
    case 'LiquidCrystal':
    case 'SoapFilm':
    case 'TurbulentInk':
    case 'FluidVorticity':
    case 'OceanCurrents':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = 0.6 + a * 2;
        const wv = warpAmt(x * s * d, y * s * d, b * 3, 0.8);
        const n = fbm01(wv[0], wv[1], sd, 4);
        if (name === 'LiquidCrystal' || name === 'SoapFilm') {
          const bands = fract(n * (name === 'SoapFilm' ? 12 : 6));
          const f = sharpen(bands);
          const c = norm(f, 0);
          return screen(c, c3, lineMask(Math.abs(bands - 0.5), 0.05, 0.05) * gl);
        }
        if (name === 'OceanCurrents') {
          const sw = Math.sin(n * 30 + Math.atan2(wv[1] - y * s * d, wv[0] - x * s * d) * 2);
          return norm(sharpen(sw * 0.5 + 0.5), 0);
        }
        const f = sharpen(Math.sin(n * 20) * 0.5 + 0.5);
        return norm(f, lineMask(Math.abs(f - 0.5), 0.05, 0.05) * gl * 0.5);
      };
    case 'DragonScales':
    case 'MicroscopicDiatoms':
    case 'CellularEmbryo':
    case 'FiberOpticBundle':
    case 'PorousSponge':
    case 'RainOnGlass':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = (name === 'FiberOpticBundle' || name === 'PorousSponge' ? 4 : 2) * (0.5 + a);
        const ux = x * s * d + (name === 'FiberOpticBundle' ? snoise(x * s, y * s, sd) * b : 0);
        const uy = y * s * d + (name === 'RainOnGlass' ? snoise(x * s * 0.3, 0, sd) * b * 2 : 0);
        const iy = Math.floor(uy);
        const ix = Math.floor(ux + (iy % 2 !== 0 ? 0.5 : 0));
        const fx = ux + (iy % 2 !== 0 ? 0.5 : 0) - ix - 0.5;
        const fy = uy - iy - 0.5;
        const jit = name === 'RainOnGlass' || name === 'PorousSponge' ? (hash2(ix, iy, sd) - 0.5) * 0.4 : 0;
        const rr = Math.sqrt((fx + jit) * (fx + jit) + fy * fy);
        const size = name === 'RainOnGlass' ? 0.1 + hash2(ix, iy, sd + 1) * 0.3 : 0.38;
        const dot = 1 - smoothStep(size - 0.02 - (1 - sh) * 0.05, size, rr);
        if (name === 'DragonScales') {
          const sc = smoothStep(0.2, 0.5, rr) * (fy < 0 ? 1 : 0.5);
          return norm(1 - sc * 0.8, sc * gl * 0.3);
        }
        if (name === 'MicroscopicDiatoms' || name === 'CellularEmbryo') {
          const ring = lineMask(Math.abs(rr - size * 0.7), 0.03, 0.03);
          const pores = (0.5 + 0.5 * Math.sin(Math.atan2(fy, fx) * 12)) * dot;
          const f = clamp01(dot * 0.6 + ring * 0.4 + pores * b * 0.3);
          return norm(f, ring * gl);
        }
        if (name === 'PorousSponge') {
          return norm(1 - dot * 0.85 + fbm01(x * s, y * s, sd, 3) * 0.2, 0);
        }
        return norm(dot, dot * gl * 0.5);
      };
    case 'FireflySwarm':
    case 'EmberField':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const cell = 8 / (0.3 + a);
        const gx = Math.floor(x / cell);
        const gy = Math.floor(y / cell);
        let f = 0;
        for (let j = -1; j <= 1; j++) {
          for (let i = -1; i <= 1; i++) {
            const hx = gx + i;
            const hy = gy + j;
            if (hash2(hx, hy, sd + 2) > 0.6 + (1 - a) * 0.3) {
              continue;
            }
            const px = (hx + hash2(hx, hy, sd)) * cell;
            const py = (hy + hash2(hx, hy, sd + 1)) * cell;
            const dx = x - px;
            let dy = y - py;
            if (name === 'FireflySwarm') {
              dy = dy - dx * b * 2;
            }
            const len = name === 'FireflySwarm' ? Math.max(0, Math.abs(dy) - b * 4) : 0;
            const dd = Math.sqrt(dx * dx + len * len + (name === 'FireflySwarm' ? 0 : dy * dy));
            f = Math.max(f, Math.exp(-dd * (0.5 + sh)));
          }
        }
        const bg = name === 'EmberField' ? fbm01(x * s, y * s, sd, 3) * 0.3 : 0;
        return norm(clamp01(f + bg), f * gl);
      };
    case 'Mycelium':
    case 'NeuralGarden':
    case 'SlimeMold':
    case 'LichenColony':
    case 'GalaxyFilaments':
    case 'RiverDelta':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = 1 + a * 2;
        const wv = warpAmt(x * s * d, y * s * d, b * 0.8, 1);
        voronoi(wv[0], wv[1], sd, 1);
        const edge = VF2 - VF1;
        const fil = lineMask(edge, 0.02 + (1 - sh) * 0.06, 0.04);
        if (name === 'LichenColony' || name === 'SlimeMold') {
          const r = ridged(wv[0] * 1.5, wv[1] * 1.5, sd, 4);
          return norm(smoothStep(0.7, 0.72 + (1 - sh) * 0.15, r) * 0.85 + 0.08, 0);
        }
        if (name === 'NeuralGarden') {
          const node = 1 - smoothStep(0.08, 0.12, VF1);
          return norm(clamp01(fil + node), node * gl);
        }
        if (name === 'GalaxyFilaments') {
          const glow = fbm01(wv[0] * 0.5, wv[1] * 0.5, sd + 2, 3);
          return norm(clamp01(fil * 0.9 + smoothStep(0.6, 0.9, glow) * 0.5), fil * gl * 0.4);
        }
        return norm(fil * 0.95, fil * gl * 0.3);
      };
    case 'CarbonFiber':
    case 'CircuitBoard':
    case 'MotherboardHeatmap':
    case 'AncientRunes':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = (name === 'CarbonFiber' ? 12 : 2.5) * (0.4 + a);
        const ux = x * s * d;
        const uy = y * s * d;
        const ix = Math.floor(ux);
        const iy = Math.floor(uy);
        const fx = ux - ix;
        const fy = uy - iy;
        if (name === 'CarbonFiber') {
          const over = ((ix + iy + Math.floor(b * 3)) % 2) === 0;
          const fib = over ? Math.sin(fy * Math.PI) : Math.sin(fx * Math.PI);
          return norm(sharpen(fib * 0.7 + 0.15), fib * gl * 0.3);
        }
        const hx = lineMask(Math.abs(fy - 0.5), 0.04 + (1 - sh) * 0.04, 0.02) * (hash2(ix, iy, sd) < 0.6 + b * 0.3 ?
          1 : 0);
        const vx = lineMask(Math.abs(fx - 0.5), 0.04 + (1 - sh) * 0.04, 0.02) * (hash2(ix, iy, sd + 1) < 0.6 ? 1 : 0);
        let tr = Math.max(hx, vx);
        if (name === 'AncientRunes') {
          const diag = lineMask(Math.abs(fx - fy), 0.06, 0.03) * (hash2(ix, iy, sd + 2) < 0.5 ? 1 : 0);
          tr = Math.max(tr, diag) * (1 - b * fbm01(x * s, y * s, sd, 2) * 0.6);
          return norm(tr * 0.95, tr * gl * 0.4);
        }
        const pad = 1 - smoothStep(0.08, 0.12, Math.hypot(fx - 0.5, fy - 0.5));
        tr = Math.max(tr, pad * (hash2(ix, iy, sd + 4) < 0.3 ? 1 : 0));
        if (name === 'MotherboardHeatmap') {
          const heat = fbm01(x * s * 0.5, y * s * 0.5, sd + 9, 3);
          const base = mix(c0, c1, 0.6 + heat * 0.4);
          return screen(mix(base, c2, tr * (0.4 + heat * b)), c3, tr * heat * gl);
        }
        return norm(tr * 0.75 + 0.1 * fbm01(x * s, y * s, sd, 2), tr * gl);
      };
    case 'MoireGuilloche':
    case 'GildedFiligree':
    case 'MagneticField':
    case 'CymaticRosette':
    case 'Quasicrystal':
    case 'ChladniPlate':
    case 'SeismicInterference':
    case 'LichtenbergFigure':
    case 'MoebiusWeave':
    case 'HyperbolicTiling':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const ang = Math.atan2(py, px);
        let f = 0;
        if (name === 'MoireGuilloche') {
          const r1 = Math.sqrt((px - 0.3 * b) * (px - 0.3 * b) + py * py);
          const r2 = Math.sqrt((px + 0.3 * b) * (px + 0.3 * b) + py * py);
          f = 0.5 + 0.5 * Math.sin(ang * (20 + a * 40)) * Math.sin(r1 * 40 * (0.5 + a)) * Math.sin(r2 * 30);
        } else if (name === 'GildedFiligree') {
          f = 0.5 + 0.5 * Math.sin(r * (30 + a * 40) + ang * (2 + b * 6)) * Math.sin(r * 30 - ang * 6);
        } else if (name === 'MagneticField') {
          const p1 = Math.atan2(py, px - 0.4) - Math.atan2(py, px + 0.4);
          f = 0.5 + 0.5 * Math.sin(p1 * (6 + a * 14) + fbm(px * 2, py * 2, sd, 2) * b * 4);
        } else if (name === 'CymaticRosette') {
          f = 0.5 + 0.5 * Math.sin(ang * (8 + a * 24) + Math.sin(r * 30 * (0.5 + b)) * 2) * Math.cos(r * 8);
        } else if (name === 'Quasicrystal') {
          const n = Math.round(5 + a * 6);
          let q = 0;
          for (let i = 0; i < n; i++) {
            const th = i * Math.PI / n;
            q += Math.cos((px * Math.cos(th) + py * Math.sin(th)) * 40 + b * 6);
          }
          f = q / n * 0.5 + 0.5;
        } else if (name === 'ChladniPlate') {
          const m = 2 + Math.round(a * 6);
          const nn = 1 + Math.round(b * 5);
          f = Math.abs(Math.cos(m * Math.PI * px) * Math.cos(nn * Math.PI * py) -
            Math.cos(nn * Math.PI * px) * Math.cos(m * Math.PI * py));
          f = 1 - clamp01(f * 3);
        } else if (name === 'SeismicInterference') {
          const n = Math.round(2 + a * 6);
          let q = 0;
          for (let i = 0; i < n; i++) {
            const sx = (hash1(i, sd) - 0.5) * 2;
            const sy = (hash1(i, sd + 1) - 0.5) * 2;
            q += Math.sin(Math.hypot(px - sx, py - sy) * 40 + b * 6);
          }
          f = q / n * 0.5 + 0.5;
        } else if (name === 'LichtenbergFigure') {
          const wv = warpAmt(px * 4, py * 4, b * 2, 1);
          f = Math.pow(ridged(wv[0], wv[1], sd, 5), 2 + a * 2) * clamp01(1.3 - r);
        } else if (name === 'MoebiusWeave') {
          const u = Math.log(r + 0.001) * (4 + a * 8);
          const vv = ang * (4 + a * 8) / Math.PI + b * 3 * Math.sin(u);
          f = (Math.abs(Math.sin(u * Math.PI)) * Math.abs(Math.sin(vv * Math.PI)));
        } else {
          const sides = Math.round(5 + a * 5);
          const zr = r / (1 + b * (1 - r * r));
          const sector = Math.PI * 2 / sides;
          const aa = Math.abs(modF(ang, sector) - sector / 2);
          f = Math.abs(Math.sin(zr * 20) * Math.cos(aa * sides));
        }
        const g = sharpen(clamp01(f));
        return norm(g, g * g * gl * 0.3);
      };
    case 'ReactionDiffusion':
    case 'CoralGrowth':
    case 'QuantumFoam':
    case 'BacterialCulture':
    case 'Chromatophore':
    case 'BiomechanicalTissue':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = 1 + a * 3;
        const wv = warpAmt(x * s * d, y * s * d, b * 1.5, 1);
        if (name === 'ReactionDiffusion') {
          const n = Math.sin(fbm(wv[0] * 0.5, wv[1] * 0.5, sd, 2) * 14);
          return norm(sharpen(n * 0.5 + 0.5), 0);
        }
        if (name === 'CoralGrowth') {
          const r = ridged(wv[0] * 0.8, wv[1] * 0.8, sd, 3);
          return norm(smoothStep(0.8, 0.82 + (1 - sh) * 0.1, r), 0);
        }
        if (name === 'BacterialCulture') {
          const cell = 1.2;
          const gx = Math.floor(wv[0] / cell);
          const gy = Math.floor(wv[1] / cell);
          const lx = wv[0] / cell - gx - 0.5;
          const ly = wv[1] / cell - gy - 0.5;
          const th = hash2(gx, gy, sd) * Math.PI;
          const u = lx * Math.cos(th) + ly * Math.sin(th);
          const vv = -lx * Math.sin(th) + ly * Math.cos(th);
          const rod = (hash2(gx, gy, sd + 1) < 0.5) ? 1 - smoothStep(0.05, 0.08, Math.max(Math.abs(u) - 0.25, 0) +
            Math.abs(vv)) : 0;
          return norm(rod * 0.95, rod * gl);
        }
        if (name === 'CoralGrowth') {
          const r = ridged(wv[0] * 0.8, wv[1] * 0.8, sd, 3);
          return norm(sharpen(r), 0);
        }
        voronoi(wv[0], wv[1], sd, 1);
        if (name === 'QuantumFoam') {
          return norm(sharpen(1 - (VF2 - VF1) * 2), smoothStep(0.8, 1, 1 - VF1) * gl);
        }
        if (name === 'Chromatophore') {
          return norm(sharpen(smoothStep(0.05, 0.3, VF2 - VF1)), 0);
        }
        const rib = Math.sin((wv[0] + VID) * 20) * 0.5 + 0.5;
        return norm(sharpen(rib * smoothStep(0.02, 0.2, VF2 - VF1)), 0);
      };
    case 'ElectricArcField':
    case 'CloudChamber':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const n = Math.round(2 + a * 8);
        let f = 0;
        for (let i = 0; i < n; i++) {
          const base = (i + 0.5) / n;
          if (name === 'CloudChamber') {
            const yy = (y / h - base) + (x / w) * (hash1(i, sd) - 0.5) * (1 + b) +
              Math.sin(x / w * 6 * b + i) * 0.05;
            f = Math.max(f, lineMask(Math.abs(yy), 0.002 + (1 - sh) * 0.004, 0.003));
          } else {
            const xx = (x / w - base) + snoise(y / h * 6, i * 3.1, sd) * 0.15 * (0.5 + b) +
              snoise(y / h * 30, i * 7.7, sd + 2) * 0.03;
            f = Math.max(f, lineMask(Math.abs(xx), 0.003 + (1 - sh) * 0.004, 0.004));
          }
        }
        return norm(f, f * gl);
      };
    case 'GalacticWeb':
    case 'LunarEjecta':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const d = 1 + a * 2;
        voronoi(x * s * d, y * s * d, sd, 1);
        const node = 1 - smoothStep(0.05, 0.12 + (name === 'LunarEjecta' ? 0.1 : 0), VF1);
        const fil = lineMask(VF2 - VF1, 0.01 + (1 - sh) * 0.02, 0.02);
        if (name === 'LunarEjecta') {
          const crater = lineMask(Math.abs(VF1 - 0.18), 0.02, 0.02);
          const n = fbm01(x * s * 3, y * s * 3, sd, 4);
          return norm(clamp01(n * 0.5 + crater * 0.5 + fil * b * 0.4), crater * gl);
        }
        return norm(clamp01(fil * 0.8 + node), node * gl);
      };
    case 'VeinedLeaf':
    case 'XRayBotanical':
      return (x: number, y: number): number => {
        const name = TEXTURE_TYPES[t][0];
        const px = name === 'VeinedLeaf' ? cx(x) : modF(x * s * (1 + a), 1) * 2 - 1;
        const py = name === 'VeinedLeaf' ? cy(y) : modF(y * s * (1 + a) * 0.7, 1) * 2 - 1;
        const mid = lineMask(Math.abs(px), 0.02 + (1 - sh) * 0.02, 0.01);
        const vein = Math.abs(Math.sin((py * 1 + Math.abs(px) * (0.8 + b)) * (8 + a * 20)));
        let f = clamp01(mid + lineMask(vein, 0.08, 0.06) * 0.8);
        if (name === 'XRayBotanical') {
          const leaf = 1 - smoothStep(0.8, 0.85, Math.abs(px) * 1.3 + py * py * 0.4);
          f = f * leaf * 0.8 + (leaf * 0.2);
        }
        return norm(f, mid * gl);
      };
    case 'SolarGranulation':
    case 'RayleighBenard':
      return (x: number, y: number): number => {
        const d = 1.5 + a * 3;
        const wv = warpAmt(x * s * d, y * s * d, b * 0.6, 1);
        voronoi(wv[0], wv[1], sd, 1);
        const cell = clamp01(1 - VF1 * 1.4);
        const lane = lineMask(VF2 - VF1, 0.04 + (1 - sh) * 0.06, 0.05);
        return norm(clamp01(cell * 0.8 + 0.15 - lane * 0.5), cell * cell * gl * 0.5);
      };
    case 'InkWashMountains':
      return (x: number, y: number): number => {
        const u = x / w;
        const yy = y / h;
        const n = Math.round(2 + a * 5);
        let f = 0;
        for (let i = 0; i < n; i++) {
          const base = 0.15 + i * 0.7 / n;
          const ridge = base + fbm(u * 4 + i * 3.1, i * 1.7, sd, 4) * 0.12;
          if (yy > ridge) {
            f = (i + 1) / n * (1 - smoothStep(ridge, ridge + 0.15 + b * 0.2, yy) * b * 0.5);
          }
        }
        return norm(clamp01(f), 0);
      };
    case 'NeonCity':
      return (x: number, y: number): number => {
        const u = x / w;
        const yy = y / h;
        const bw = 0.02 + (1 - a) * 0.04;
        const col = Math.floor(u / bw);
        const top = 0.3 + hash1(col, sd) * 0.4 * (1 - b * 0.5);
        if (yy < top) {
          return norm(0.05 * yy, 0);
        }
        const win = (fract(u / bw * 4) > 0.5 && fract(yy * 60) > 0.5 && hash2(Math.floor(u / bw * 4),
          Math.floor(yy * 60), sd) > 0.5) ? 1 : 0;
        const edge = lineMask(Math.abs(yy - top), 0.002, 0.003) * sh;
        return norm(0.4 + win * 0.5, edge * gl + win * gl * 0.3);
      };
    case 'PhyllotaxisBloom':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const r = Math.sqrt(px * px + py * py);
        const golden = (137.5 + (b - 0.62) * 4) * Math.PI / 180;
        const nTotal = 200 + a * 800;
        const idx = Math.round(r * r * nTotal);
        let f = 0;
        for (let k = Math.max(0, idx - 30); k < idx + 30; k++) {
          const rr = Math.sqrt(k / nTotal);
          const th = k * golden;
          const dx = px - rr * Math.cos(th);
          const dy = py - rr * Math.sin(th);
          const dd = Math.sqrt(dx * dx + dy * dy);
          f = Math.max(f, 1 - smoothStep(0.012, 0.02 + (1 - sh) * 0.01, dd));
        }
        return norm(f * clamp01(1.1 - r), f * gl * 0.4);
      };
    case 'SierpinskiTriangle':
      return (x: number, y: number): number => {
        const rot = b * Math.PI;
        const px = cx(x) * Math.cos(rot) - cy(y) * Math.sin(rot);
        const py = cx(x) * Math.sin(rot) + cy(y) * Math.cos(rot);
        const depth = 3 + Math.round(a * 6);
        let ix = Math.floor((px + 1) * 0.5 * Math.pow(2, depth));
        let iy = Math.floor((py + 1) * 0.5 * Math.pow(2, depth));
        const inside = (ix & iy) === 0 && ix >= 0 && iy >= 0 ? 1 : 0;
        return norm(inside * 0.9, inside * gl * 0.3);
      };
    case 'ApollonianGasket':
      return (x: number, y: number): number => {
        let px = cx(x) * 1.1;
        let py = cy(y) * 1.1;
        let scale = 1;
        const it = 4 + Math.round(a * 8);
        for (let i = 0; i < it; i++) {
          px = modF(px + 1, 2) - 1;
          py = modF(py + 1, 2) - 1;
          const r2 = px * px + py * py;
          const kk = (1.2 + b * 0.3) / Math.max(0.0001, r2);
          px *= kk;
          py *= kk;
          scale *= kk;
        }
        const d = 0.25 * Math.abs(py) / scale;
        const f = 1 - smoothStep(0, 0.002 + (1 - sh) * 0.004, d);
        return norm(f, f * gl * 0.4);
      };
    case 'TopologicalKnot':
      return (x: number, y: number): number => {
        const px = cx(x);
        const py = cy(y);
        const turns = 2 + Math.round(a * 6);
        let best = 1e9;
        for (let i = 0; i < 200; i++) {
          const th = i / 200 * Math.PI * 2;
          const rr = 0.5 + 0.2 * Math.cos(turns * th + b * 2);
          const dx = px - rr * Math.cos(th);
          const dy = py - rr * Math.sin(th);
          best = Math.min(best, dx * dx + dy * dy);
        }
        const d = Math.sqrt(best);
        const f = 1 - smoothStep(0.03, 0.03 + 0.01 + (1 - sh) * 0.02, d);
        return norm(f, f * gl * 0.4);
      };
    case 'RorschachInkblot':
      return (x: number, y: number): number => {
        const px = Math.abs(cx(x));
        const py = cy(y);
        const wv = warpAmt(px * 2.5, py * 2.5, 0.5 + a * 0.5, 1);
        const n = fbm01(wv[0], wv[1], sd, 5);
        const blob = smoothStep(0.55 - b * 0.15, 0.6 - b * 0.15 + (1 - sh) * 0.1, n) * clamp01(1.2 - Math.hypot(px,
          py) * 0.9);
        return norm(blob, 0);
      };
    case 'Mandelbrot':
    case 'BurningShip':
      return (x: number, y: number): number => {
        const burning = TEXTURE_TYPES[t][0] === 'BurningShip';
        const zoom = burning ? 1.6 : 1.4;
        const ox = burning ? -0.45 + (b - 0.44) : -0.6 + (b - 0.36);
        const oy = burning ? -0.5 : 0;
        const re = cx(x) * zoom + ox;
        const im = cy(y) * zoom + oy;
        const it = mandelIter(re, im, 40 + Math.round(a * 200), burning);
        if (it < 0) {
          return c0;
        }
        const f = fract(it / 24);
        return norm(0.15 + f * 0.85, sharpen(smoothStep(0.8, 1, f)) * gl);
      };
    case 'JuliaSet':
      return (x: number, y: number): number => {
        const ph = b * Math.PI * 2;
        const ccx = 0.7885 * Math.cos(ph);
        const ccy = 0.7885 * Math.sin(ph);
        const it = juliaIter(cx(x) * 1.5, cy(y) * 1.5, ccx, ccy, 40 + Math.round(a * 200));
        if (it < 0) {
          return c0;
        }
        const f = fract(it / 24);
        return norm(0.15 + f * 0.85, sharpen(smoothStep(0.8, 1, f)) * gl);
      };
    default:
      return (x: number, y: number): number => {
        const n = fbm01(x * s, y * s, sd, 5);
        return norm(n, 0);
      };
  }
}
