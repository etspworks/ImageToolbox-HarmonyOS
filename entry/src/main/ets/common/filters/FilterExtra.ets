// More filter kernels (the source's JH Labs / Aire / Trickle / OpenCV based filters, re-implemented from the
// published algorithms; the libraries are not in ./source). Same contract as FilterKernels.applyFilter: straight RGBA
// floats 0..1, `scale` = this image's width / the original width. applyExtra returns undefined for other ids.
import { edgeIndex, Img, linearBlur } from './FilterKernels';
import { jhNoise2 } from '../texture/TextureNoise';

const TWO_PI = Math.PI * 2;

function c01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

function colA(c: number): number {
  return ((c >>> 24) & 0xff) / 255;
}

function colR(c: number): number {
  return ((c >>> 16) & 0xff) / 255;
}

function colG(c: number): number {
  return ((c >>> 8) & 0xff) / 255;
}

function colB(c: number): number {
  return (c & 0xff) / 255;
}

// a small deterministic generator standing in for java.util.Random (nextInt = signed 32 bits)
class Rnd {
  private s: number;
  private spare: number = Number.NaN;

  constructor(seed: number) {
    this.s = (seed | 0) ^ 0x5DEECE6;
  }

  nextInt(): number {
    this.s = (this.s + 0x6D2B79F5) | 0;
    let t = this.s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return (t ^ (t >>> 14)) | 0;
  }

  nextFloat(): number {
    return (this.nextInt() >>> 8) / 16777216;
  }

  nextBelow(n: number): number {
    return n <= 0 ? 0 : Math.floor(this.nextFloat() * n);
  }

  nextGaussian(): number {
    if (!isNaN(this.spare)) {
      const v = this.spare;
      this.spare = Number.NaN;
      return v;
    }
    let u = 0;
    let v = 0;
    let s = 0;
    do {
      u = this.nextFloat() * 2 - 1;
      v = this.nextFloat() * 2 - 1;
      s = u * u + v * v;
    } while (s >= 1 || s === 0);
    const m = Math.sqrt(-2 * Math.log(s) / s);
    this.spare = v * m;
    return u * m;
  }
}

// bilinear sample; edge: 0 = transparent outside, 1 = clamp
function sampleAt(img: Img, x: number, y: number, out: number[], clamp: boolean): void {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const x0 = Math.floor(x);
  const y0 = Math.floor(y);
  const fx = x - x0;
  const fy = y - y0;
  for (let c = 0; c < 4; c++) {
    out[c] = 0;
  }
  const add = (xi: number, yi: number, k: number): void => {
    if (k === 0) {
      return;
    }
    if (xi < 0 || yi < 0 || xi >= w || yi >= h) {
      if (!clamp) {
        return;
      }
      xi = xi < 0 ? 0 : (xi >= w ? w - 1 : xi);
      yi = yi < 0 ? 0 : (yi >= h ? h - 1 : yi);
    }
    const i = (yi * w + xi) * 4;
    out[0] += d[i] * k;
    out[1] += d[i + 1] * k;
    out[2] += d[i + 2] * k;
    out[3] += d[i + 3] * k;
  };
  add(x0, y0, (1 - fx) * (1 - fy));
  add(x0 + 1, y0, fx * (1 - fy));
  add(x0, y0 + 1, (1 - fx) * fy);
  add(x0 + 1, y0 + 1, fx * fy);
}

// JH TransformFilter: every output pixel of an ow x oh image from transformInverse
function transform(img: Img, ow: number, oh: number, clamp: boolean,
  fn: (x: number, y: number, out: number[]) => void): Img {
  const res = new Img(ow, oh);
  const o: number[] = [0, 0];
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < oh; y++) {
    for (let x = 0; x < ow; x++) {
      fn(x, y, o);
      sampleAt(img, o[0], o[1], px, clamp);
      const k = (y * ow + x) * 4;
      res.d[k] = px[0];
      res.d[k + 1] = px[1];
      res.d[k + 2] = px[2];
      res.d[k + 3] = px[3];
    }
  }
  return res;
}

// ImageMath.mixColors(t, a, b) on a pixel: dst = dst + t * (src - dst)
function mixInto(d: Float32Array, i: number, t: number, r: number, g: number, b: number, a: number): void {
  d[i] += (r - d[i]) * t;
  d[i + 1] += (g - d[i + 1]) * t;
  d[i + 2] += (b - d[i + 2]) * t;
  d[i + 3] += (a - d[i + 3]) * t;
}

// ------------------------------------------------------------------------------------------ geometry

// JH ShearFilter (angles in degrees here, radians there): shx = sin(x angle), the resized space uses tan
function shear(img: Img, v: number[]): Img {
  const xa = (v[0] ?? 15) * Math.PI / 180;
  const ya = (v[1] ?? 0) * Math.PI / 180;
  const resize = (v[2] ?? 1) > 0.5;
  const shx = Math.sin(xa);
  const shy = Math.sin(ya);
  let xoff = 0;
  let yoff = 0;
  if (resize) {
    // transformSpace's offsets; the transformation keeps the bitmap size (seen on Android), so only the offsets
    // apply
    let t = Math.tan(xa);
    xoff = -img.h * t;
    const ww = Math.trunc(img.h * Math.abs(t) + img.w + 0.999999);
    t = Math.tan(ya);
    yoff = -ww * t;
  }
  return transform(img, img.w, img.h, false, (x: number, y: number, out: number[]) => {
    out[0] = x + xoff + y * shx;
    out[1] = y + yoff + x * shy;
  });
}

// MirrorFilter: the half on the chosen side of the centre line, mirrored onto the other side (width / height = twice
// the shorter half)
function mirror(img: Img, v: number[]): Img {
  const value = v[0] ?? 0.5;
  const side = Math.round(v[1] ?? 0);
  if (value <= 0 || value >= 1) {
    return img;
  }
  const w = img.w;
  const h = img.h;
  const d = img.d;
  if (side <= 1) {
    const cx = Math.min(w - 1, Math.max(1, Math.trunc(w * value)));
    const half = Math.min(cx, w - cx);
    const res = new Img(half * 2, h);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < half * 2; x++) {
        let sx: number;
        if (side === 0) {
          // left part, then the flipped left part
          sx = x < half ? cx - half + x : cx - 1 - (x - half);
        } else {
          // the flipped right part, then the right part
          sx = x < half ? cx + half - 1 - x : cx + (x - half);
        }
        const si = (y * w + sx) * 4;
        const di = (y * half * 2 + x) * 4;
        res.d[di] = d[si];
        res.d[di + 1] = d[si + 1];
        res.d[di + 2] = d[si + 2];
        res.d[di + 3] = d[si + 3];
      }
    }
    return res;
  }
  const cy = Math.min(h - 1, Math.max(1, Math.trunc(h * value)));
  const half = Math.min(cy, h - cy);
  const res = new Img(w, half * 2);
  for (let y = 0; y < half * 2; y++) {
    let sy: number;
    if (side === 2) {
      sy = y < half ? cy - half + y : cy - 1 - (y - half);
    } else {
      sy = y < half ? cy + half - 1 - y : cy + (y - half);
    }
    res.d.set(d.subarray(sy * w * 4, (sy + 1) * w * 4), y * w * 4);
  }
  return res;
}

// JH WaterFilter (EDGE clamp): rings around the centre inside the radius
function waterDrop(img: Img, v: number[]): Img {
  const ir = Math.max(img.w, img.h) / 2;
  const wavelength = Math.max(0.0001, (v[0] ?? 0.1) * ir);
  const amplitude = (v[1] ?? 0.05) * ir;
  const phase = (v[2] ?? 0) * Math.PI / 180;
  const icx = img.w * (v[3] ?? 0.5);
  const icy = img.h * (v[4] ?? 0.5);
  const radius = Math.max(0.0001, (v[5] ?? 0.5) * ir);
  const r2 = radius * radius;
  return transform(img, img.w, img.h, true, (x: number, y: number, out: number[]) => {
    const dx = x - icx;
    const dy = y - icy;
    const d2 = dx * dx + dy * dy;
    if (d2 > r2) {
      out[0] = x;
      out[1] = y;
      return;
    }
    const dist = Math.sqrt(d2);
    let amount = amplitude * Math.sin(dist / wavelength * TWO_PI - phase);
    amount *= (radius - dist) / radius;
    if (dist !== 0) {
      amount *= wavelength / dist;
    }
    out[0] = x + dx * amount;
    out[1] = y + dy * amount;
  });
}

// Aire.waterEffect: sine displacement - x moves with a wave along y and y with a wave along x; the wave length is
// fractionSize of the image side, frequencies and amplitudes per axis (amplitude in units of that wave length)
function waterEffect(img: Img, v: number[]): Img {
  const fraction = 0.2 * (v[0] ?? 0.2);
  const fx = v[1] ?? 2;
  const fy = v[2] ?? 2;
  const ax = v[3] ?? 0.5;
  const ay = v[4] ?? 0.5;
  const w = img.w;
  const h = img.h;
  // tuned against Android (defaults: about one wave over the picture, ~5 % of the side displacement)
  const sx = fraction * 2.5 * w;
  const sy = fraction * 2.5 * h;
  return transform(img, w, h, true, (x: number, y: number, out: number[]) => {
    out[0] = x + ax * sx * Math.sin(Math.PI * fx * y / h);
    out[1] = y + ay * sy * Math.sin(Math.PI * fy * x / w);
  });
}

// OpenCV fisheye.undistortImage with Knew = K (the profile's matrix scaled to the picture), D = -coeffs * strength;
// outside the source the pixels are black, the result is opaque (RGB -> RGBA)
function lensCorrection(img: Img, v: number[], aux?: ArrayBuffer): Img {
  if (aux === undefined || aux.byteLength < 15 * 8) {
    return img;
  }
  const p = new Float64Array(aux);
  const strength = v[0] ?? 1;
  const sx = img.w / p[13];
  const sy = img.h / p[14];
  const fx = p[0] * sx;
  const cx = p[2] * sx;
  const fy = p[4] * sy;
  const cy = p[5] * sy;
  const k1 = -p[9] * strength;
  const k2 = -p[10] * strength;
  const k3 = -p[11] * strength;
  const k4 = -p[12] * strength;
  const res = transform(img, img.w, img.h, false, (x: number, y: number, out: number[]) => {
    const nx = (x - cx) / fx;
    const ny = (y - cy) / fy;
    const r = Math.sqrt(nx * nx + ny * ny);
    const th = Math.atan(r);
    const t2 = th * th;
    const td = th * (1 + t2 * (k1 + t2 * (k2 + t2 * (k3 + t2 * k4))));
    const s = r > 1e-8 ? td / r : 1;
    out[0] = fx * nx * s + cx;
    out[1] = fy * ny * s + cy;
  });
  const d = res.d;
  for (let i = 0; i < d.length; i += 4) {
    d[i + 3] = 1;
  }
  return res;
}

// ------------------------------------------------------------------------------------------ frames

// SideFade (Relative): the alpha multiplied by a linear ramp over `strength` of the side's length
function sideFade(img: Img, v: number[]): Img {
  const side = Math.round(v[1] ?? 1);
  const w = img.w;
  const h = img.h;
  const l = Math.round((side <= 1 ? w : h) * (v[0] ?? 0.5));
  if (l <= 0) {
    // LinearGradient with zero length: the end colour everywhere past the start - nothing changes
    return img;
  }
  const d = img.d;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let t: number;
      switch (side) {
        case 0:
          t = x / l;
          break;
        case 1:
          t = (w - x) / l;
          break;
        case 2:
          t = y / l;
          break;
        default:
          t = (h - y) / l;
          break;
      }
      d[(y * w + x) * 4 + 3] *= c01(t);
    }
  }
  return img;
}

// fills a closed polygon (even-odd, sampled at pixel centres) with transparency
function clearPolygon(img: Img, pts: number[]): void {
  const w = img.w;
  const h = img.h;
  const n = pts.length / 2;
  const xs: number[] = [];
  let minY = h;
  let maxY = 0;
  for (let i = 0; i < n; i++) {
    minY = Math.min(minY, pts[i * 2 + 1]);
    maxY = Math.max(maxY, pts[i * 2 + 1]);
  }
  const y0 = Math.max(0, Math.floor(minY));
  const y1 = Math.min(h - 1, Math.ceil(maxY));
  for (let y = y0; y <= y1; y++) {
    const sy = y + 0.5;
    xs.length = 0;
    for (let i = 0; i < n; i++) {
      const ax = pts[i * 2];
      const ay = pts[i * 2 + 1];
      const bx = pts[((i + 1) % n) * 2];
      const by = pts[((i + 1) % n) * 2 + 1];
      if ((ay <= sy && by > sy) || (by <= sy && ay > sy)) {
        xs.push(ax + (sy - ay) / (by - ay) * (bx - ax));
      }
    }
    xs.sort((a: number, b: number) => a - b);
    for (let k = 0; k + 1 < xs.length; k += 2) {
      const xa = Math.max(0, Math.ceil(xs[k] - 0.5));
      const xb = Math.min(w - 1, Math.floor(xs[k + 1] - 0.5));
      for (let x = xa; x <= xb; x++) {
        const i = (y * w + x) * 4;
        img.d[i] = 0;
        img.d[i + 1] = 0;
        img.d[i + 2] = 0;
        img.d[i + 3] = 0;
      }
    }
  }
}

// TornEdgeFilter: on each chosen side a polygon with random teeth (1..toothHeight px deep, one per tooth range) is
// cleared
function tornEdge(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  const th = Math.max(1, Math.min(Math.round(v[0] ?? 16), Math.max(1, Math.min(w, h))));
  const hr = Math.max(2, Math.round(v[1] ?? 22));
  const vr = Math.max(2, Math.round(v[2] ?? 22));
  const hRegions = Math.max(2, Math.ceil(w / hr));
  const vRegions = Math.max(2, Math.ceil(h / vr));
  const rnd = new Rnd((31 * w + h) * 31 + th * 961 + hr * 31 + vr);
  const tooth = (): number => rnd.nextBelow(th) + 1;
  if ((v[3] ?? 1) > 0.5) {
    const p: number[] = [0, 0, w, 0, w, tooth()];
    for (let i = hRegions - 1; i >= 1; i--) {
      p.push(w * i / hRegions, tooth());
    }
    p.push(0, tooth());
    clearPolygon(img, p);
  }
  if ((v[4] ?? 1) > 0.5) {
    const p: number[] = [w, 0, w, h, w - tooth(), h];
    for (let i = vRegions - 1; i >= 1; i--) {
      p.push(w - tooth(), h * i / vRegions);
    }
    p.push(w - tooth(), 0);
    clearPolygon(img, p);
  }
  if ((v[5] ?? 1) > 0.5) {
    const p: number[] = [w, h, 0, h, 0, h - tooth()];
    for (let i = 1; i < hRegions; i++) {
      p.push(w * i / hRegions, h - tooth());
    }
    p.push(w, h - tooth());
    clearPolygon(img, p);
  }
  if ((v[6] ?? 1) > 0.5) {
    const p: number[] = [0, h, 0, 0, tooth(), 0];
    for (let i = 1; i < vRegions; i++) {
      p.push(tooth(), h * i / vRegions);
    }
    p.push(tooth(), h);
    clearPolygon(img, p);
  }
  return img;
}

// ------------------------------------------------------------------------------------------ light / pixelation

// JH SparkleFilter: rays of random length (gaussian around the radius) from the centre, mixed with the colour
function sparkle(img: Img, v: number[]): Img {
  const amount = Math.round(v[0] ?? 50);
  const rays = Math.max(1, Math.round(v[1] ?? 50));
  const radius = Math.round((v[2] ?? 0.3) * Math.max(img.w, img.h) / 2);
  const randomness = Math.round(v[3] ?? 25);
  const cx = Math.round((v[4] ?? 0.5) * img.w);
  const cy = Math.round((v[5] ?? 0.5) * img.h);
  const color = (v[6] ?? 0xFFFFFFFF) >>> 0;
  const rnd = new Rnd(371);
  const lens: number[] = [];
  for (let i = 0; i < rays; i++) {
    lens.push(radius + randomness / 100 * radius * rnd.nextGaussian());
  }
  const pw = (100 - amount) / 50;
  const cr = colR(color);
  const cg = colG(color);
  const cb = colB(color);
  const ca = colA(color);
  const d = img.d;
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      const dx = x - cx;
      const dy = y - cy;
      const dist = dx * dx + dy * dy;
      const ang = Math.atan2(dy, dx);
      const dd = (ang + Math.PI) / TWO_PI * rays;
      const i = Math.trunc(dd);
      let f = dd - i;
      if (radius !== 0) {
        const len = lens[i % rays] + f * (lens[(i + 1) % rays] - lens[i % rays]);
        let g = len * len / (dist + 0.0001);
        g = Math.pow(g, pw);
        f -= 0.5;
        f = 1 - f * f;
        f *= g;
      }
      mixInto(d, (y * img.w + x) * 4, c01(f), cr, cg, cb, ca);
    }
  }
  return img;
}

// JH SmearFilter: crosses / lines / circles / squares of each sampled pixel's colour mixed over the picture
function smear(img: Img, v: number[]): Img {
  const angle = (v[0] ?? 45) * Math.PI / 180;
  const density = v[1] ?? 1;
  const mix = v[2] ?? 1;
  const distance = Math.max(1, Math.round(v[3] ?? 100));
  const shape = Math.round(v[4] ?? 0);
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Float32Array(src);
  const rnd = new Rnd(567);
  const pick = (): number => {
    const x = (rnd.nextInt() & 0x7fffffff) % w;
    const y = (rnd.nextInt() & 0x7fffffff) % h;
    return y * w + x;
  };
  const put = (x: number, y: number, s: number): void => {
    mixInto(out, (y * w + x) * 4, mix, src[s], src[s + 1], src[s + 2], src[s + 3]);
  };
  if (shape === 0) {
    const num = Math.trunc(2 * density * w * h / (distance + 1));
    for (let i = 0; i < num; i++) {
      const p = pick();
      const x = p % w;
      const y = Math.trunc(p / w);
      const length = (rnd.nextInt() % distance) + 1;
      const s = p * 4;
      for (let x1 = x - length; x1 < x + length + 1; x1++) {
        if (x1 >= 0 && x1 < w) {
          put(x1, y, s);
        }
      }
      for (let y1 = y - length; y1 < y + length + 1; y1++) {
        if (y1 >= 0 && y1 < h) {
          put(x, y1, s);
        }
      }
    }
  } else if (shape === 1) {
    const sin = Math.sin(angle);
    const cos = Math.cos(angle);
    const num = Math.trunc(2 * density * w * h / 2);
    for (let i = 0; i < num; i++) {
      const p = pick();
      const sx = p % w;
      const sy = Math.trunc(p / w);
      const s = p * 4;
      const length = (rnd.nextInt() & 0x7fffffff) % distance;
      const dx = Math.trunc(length * cos);
      const dy = Math.trunc(length * sin);
      // Bresenham from (sx - dx, sy - dy) to (sx + dx, sy + dy)
      let x0 = sx - dx;
      let y0 = sy - dy;
      const x1 = sx + dx;
      const y1 = sy + dy;
      const ddx = Math.abs(x1 - x0);
      const ddy = -Math.abs(y1 - y0);
      const stx = x0 < x1 ? 1 : -1;
      const sty = y0 < y1 ? 1 : -1;
      let err = ddx + ddy;
      for (; ;) {
        if (x0 >= 0 && x0 < w && y0 >= 0 && y0 < h) {
          put(x0, y0, s);
        }
        if (x0 === x1 && y0 === y1) {
          break;
        }
        const e2 = 2 * err;
        if (e2 >= ddy) {
          err += ddy;
          x0 += stx;
        }
        if (e2 <= ddx) {
          err += ddx;
          y0 += sty;
        }
      }
    }
  } else {
    const radius = distance + 1;
    const r2 = radius * radius;
    const num = Math.trunc(2 * density * w * h / radius);
    for (let i = 0; i < num; i++) {
      const p = pick();
      const sx = p % w;
      const sy = Math.trunc(p / w);
      const s = p * 4;
      const xa = Math.max(0, sx - radius);
      const xb = Math.min(w - 1, sx + radius);
      const ya = Math.max(0, sy - radius);
      const yb = Math.min(h - 1, sy + radius);
      for (let x = xa; x <= xb; x++) {
        for (let y = ya; y <= yb; y++) {
          if (shape === 2 && (x - sx) * (x - sx) + (y - sy) * (y - sy) > r2) {
            continue;
          }
          put(x, y, s);
        }
      }
    }
  }
  img.d = out;
  return img;
}

// JH CellularFilter's Poisson table (mean 2.5) for the RANDOM grid
const POISSON: Uint8Array = ((): Uint8Array => {
  const t = new Uint8Array(8192);
  let fact = 1;
  let total = 0;
  for (let i = 0; i < 10; i++) {
    if (i > 1) {
      fact *= i;
    }
    const p = Math.pow(2.5, i) * Math.exp(-2.5) / fact;
    const start = Math.trunc(total * 8192);
    total += p;
    const end = Math.trunc(total * 8192);
    for (let j = start; j < end; j++) {
      t[j] = i;
    }
  }
  return t;
})();

class CellPoint {
  distance: number = Infinity;
  x: number = 0;
  y: number = 0;
}

// JH CrystallizeFilter (CellularFilter.evaluate with F1 / F2): each pixel takes the colour of its cell's feature
// point, the cell borders (F2 - F1 < thickness) are mixed with the border colour
export function crystallize(img: Img, v: number[], pointillize: boolean = false): Img {
  const edge = v[0] ?? 0.4;
  const scale = Math.max(0.0001, v[1] ?? 32);
  const randomness = v[2] ?? 5;
  const gridType = Math.round(v[3] ?? 0);
  const angle = (v[5] ?? 0) * Math.PI / 180;
  const stretch = Math.max(0.0001, v[6] ?? 1);
  const edgeColor = (v[8] ?? 0xFF000000) >>> 0;
  const er = colR(edgeColor);
  const eg = colG(edgeColor);
  const eb = colB(edgeColor);
  const ea = colA(edgeColor);
  const m00 = Math.cos(angle);
  const m01 = Math.sin(angle);
  const m10 = -Math.sin(angle);
  const m11 = Math.cos(angle);
  const res: CellPoint[] = [new CellPoint(), new CellPoint(), new CellPoint()];
  const check = (x: number, y: number, cubeX: number, cubeY: number): number => {
    const rnd = new Rnd(571 * cubeX + 23 * cubeY);
    let num = 1;
    if (gridType === 0) {
      num = POISSON[rnd.nextInt() & 0x1fff];
    } else if (gridType === 3 || gridType === 4) {
      num = 2;
    }
    for (let i = 0; i < num; i++) {
      let px = 0;
      let py = 0;
      let weight = 1;
      switch (gridType) {
        case 1:
          px = 0.5;
          py = 0.5;
          if (randomness !== 0) {
            px += randomness * (rnd.nextFloat() - 0.5);
            py += randomness * (rnd.nextFloat() - 0.5);
          }
          break;
        case 2:
          px = 0.75;
          py = (cubeX & 1) === 0 ? 0 : 0.5;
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
          break;
        case 4:
          if ((cubeY & 1) === 0) {
            px = i === 0 ? 0.25 : 0.75;
            py = i === 0 ? 0.35 : 0.65;
          } else {
            px = i === 0 ? 0.75 : 0.25;
            py = i === 0 ? 0.35 : 0.65;
          }
          break;
        default:
          px = rnd.nextFloat();
          py = rnd.nextFloat();
          break;
      }
      if (gridType >= 2 && randomness !== 0) {
        const ox = randomness * jhNoise2(271 * (cubeX + px), 271 * (cubeY + py));
        const oy = randomness * jhNoise2(271 * (cubeX + px) + 89, 271 * (cubeY + py) + 137);
        px += ox;
        py += oy;
      }
      const dx = Math.abs(x - px) * weight;
      const dy = Math.abs(y - py) * weight;
      const d = Math.sqrt(dx * dx + dy * dy);
      if (d < res[0].distance) {
        const p = res[2];
        res[2] = res[1];
        res[1] = res[0];
        res[0] = p;
        p.distance = d;
        p.x = cubeX + px;
        p.y = cubeY + py;
      } else if (d < res[1].distance) {
        const p = res[2];
        res[2] = res[1];
        res[1] = p;
        p.distance = d;
        p.x = cubeX + px;
        p.y = cubeY + py;
      } else if (d < res[2].distance) {
        const p = res[2];
        p.distance = d;
        p.x = cubeX + px;
        p.y = cubeY + py;
      }
    }
    return res[2].distance;
  };
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Img(w, h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let nx = m00 * x + m01 * y;
      let ny = m10 * x + m11 * y;
      nx = nx / scale + 1000;
      ny = ny / (scale * stretch) + 1000;
      res[0].distance = Infinity;
      res[1].distance = Infinity;
      res[2].distance = Infinity;
      const ix = Math.trunc(nx);
      const iy = Math.trunc(ny);
      const fx = nx - ix;
      const fy = ny - iy;
      let d = check(fx, fy, ix, iy);
      if (d > fy) {
        d = check(fx, fy + 1, ix, iy - 1);
      }
      if (d > 1 - fy) {
        d = check(fx, fy - 1, ix, iy + 1);
      }
      if (d > fx) {
        check(fx + 1, fy, ix - 1, iy);
        if (d > fy) {
          d = check(fx + 1, fy + 1, ix - 1, iy - 1);
        }
        if (d > 1 - fy) {
          d = check(fx + 1, fy - 1, ix - 1, iy + 1);
        }
      }
      if (d > 1 - fx) {
        d = check(fx - 1, fy, ix + 1, iy);
        if (d > fy) {
          d = check(fx - 1, fy + 1, ix + 1, iy - 1);
        }
        if (d > 1 - fy) {
          check(fx - 1, fy - 1, ix + 1, iy + 1);
        }
      }
      const sx = Math.min(w - 1, Math.max(0, Math.trunc((res[0].x - 1000) * scale)));
      const sy = Math.min(h - 1, Math.max(0, Math.trunc((res[0].y - 1000) * scale)));
      const si = (sy * w + sx) * 4;
      const o0 = (y * w + x) * 4;
      if (pointillize) {
        // JH PointillizeFilter: dots of the cell colour (F1 < edgeThickness), fuzziness 0.1, edge colour around
        const t0 = (res[0].distance - edge) / 0.1;
        const t = t0 < 0 ? 0 : (t0 > 1 ? 1 : t0);
        const f = t * t * (3 - 2 * t);
        out.d[o0] = src[si] + (er - src[si]) * f;
        out.d[o0 + 1] = src[si + 1] + (eg - src[si + 1]) * f;
        out.d[o0 + 2] = src[si + 2] + (eb - src[si + 2]) * f;
        out.d[o0 + 3] = src[si + 3] + (ea - src[si + 3]) * f;
        continue;
      }
      let f = edge !== 0 ? (res[1].distance - res[0].distance) / edge : Infinity;
      // ImageMath.smoothStep(0, edgeThickness, f)
      if (f < 0) {
        f = 0;
      } else if (f >= edge) {
        f = 1;
      } else {
        const t = f / edge;
        f = t * t * (3 - 2 * t);
      }
      const o = (y * w + x) * 4;
      // mixColors(f, edgeColor, v)
      out.d[o] = er + (src[si] - er) * f;
      out.d[o + 1] = eg + (src[si + 1] - eg) * f;
      out.d[o + 2] = eb + (src[si + 2] - eb) * f;
      out.d[o + 3] = ea + (src[si + 3] - ea) * f;
    }
  }
  return out;
}

// ------------------------------------------------------------------------------------------ colour

function lumOf(d: Float32Array, i: number): number {
  return d[i] * 0.2126 + d[i + 1] * 0.7152 + d[i + 2] * 0.0722;
}

// Trickle.tritone: luminance mapped through shadows -> midtones -> highlights
function triTone(img: Img, v: number[]): Img {
  const cs = [(v[0] ?? 0xFFFF003B) >>> 0, (v[1] ?? 0xFF831111) >>> 0, (v[2] ?? 0xFFFF0099) >>> 0];
  const r = cs.map(colR);
  const g = cs.map(colG);
  const b = cs.map(colB);
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const l = lumOf(d, i);
    const k = l < 0.5 ? 0 : 1;
    const t = l < 0.5 ? l * 2 : (l - 0.5) * 2;
    d[i] = r[k] + (r[k + 1] - r[k]) * t;
    d[i + 1] = g[k] + (g[k + 1] - g[k]) * t;
    d[i + 2] = b[k] + (b[k + 1] - b[k]) * t;
  }
  return img;
}

// Trickle.replaceColor: pixels whose RGB distance to the source colour is within the tolerance get the target colour
function replaceColor(img: Img, v: number[]): Img {
  const tol = v[0] ?? 0;
  const s = (v[1] ?? 0xFF000000) >>> 0;
  const t = (v[2] ?? 0xFFFFFFFF) >>> 0;
  const sr = colR(s);
  const sg = colG(s);
  const sb = colB(s);
  const tr = colR(t);
  const tg = colG(t);
  const tb = colB(t);
  const ta = colA(t);
  const lim = tol * Math.sqrt(3);
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const dr = d[i] - sr;
    const dg = d[i + 1] - sg;
    const db = d[i + 2] - sb;
    const dist = Math.sqrt(dr * dr + dg * dg + db * db);
    if (dist <= lim + 1e-6) {
      d[i] = tr;
      d[i + 1] = tg;
      d[i + 2] = tb;
      d[i + 3] = ta * d[i + 3];
    }
  }
  return img;
}

function rgbToHsl(r: number, g: number, b: number, out: number[]): void {
  const mx = Math.max(r, g, b);
  const mn = Math.min(r, g, b);
  const l = (mx + mn) / 2;
  let h = 0;
  let s = 0;
  if (mx !== mn) {
    const dd = mx - mn;
    s = l > 0.5 ? dd / (2 - mx - mn) : dd / (mx + mn);
    if (mx === r) {
      h = (g - b) / dd + (g < b ? 6 : 0);
    } else if (mx === g) {
      h = (b - r) / dd + 2;
    } else {
      h = (r - g) / dd + 4;
    }
    h /= 6;
  }
  out[0] = h;
  out[1] = s;
  out[2] = l;
}

function hue2rgb(p: number, q: number, t: number): number {
  let tt = t;
  if (tt < 0) {
    tt += 1;
  }
  if (tt > 1) {
    tt -= 1;
  }
  if (tt < 1 / 6) {
    return p + (q - p) * 6 * tt;
  }
  if (tt < 1 / 2) {
    return q;
  }
  if (tt < 2 / 3) {
    return p + (q - p) * (2 / 3 - tt) * 6;
  }
  return p;
}

function hslToRgb(h: number, s: number, l: number, out: number[]): void {
  if (s === 0) {
    out[0] = l;
    out[1] = l;
    out[2] = l;
    return;
  }
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  out[0] = hue2rgb(p, q, h + 1 / 3);
  out[1] = hue2rgb(p, q, h);
  out[2] = hue2rgb(p, q, h - 1 / 3);
}

// Trickle.popArt (seen on Android): a 2 x 2 grid of half-size copies, each blended with the colour turned by
// 0 / 150 / 180 / 30 degrees of hue (Multiply, Color Burn, Soft Light, HSL colour / hue, Difference) over that
// colour, mixed with the plain copy by the strength
function popArt(img: Img, v: number[]): Img {
  const strength = c01(v[0] ?? 1);
  const c = (v[1] ?? 0xFFFF0000) >>> 0;
  const mode = Math.round(v[2] ?? 0);
  const base: number[] = [0, 0, 0];
  rgbToHsl(colR(c), colG(c), colB(c), base);
  const turns = [0, 150, 180, 30];
  const tiles: number[][] = turns.map((t: number) => {
    const o: number[] = [0, 0, 0];
    hslToRgb((base[0] + t / 360) % 1, base[1], base[2], o);
    return o;
  });
  const w = img.w;
  const h = img.h;
  const hw = Math.max(1, Math.floor(w / 2));
  const hh = Math.max(1, Math.floor(h / 2));
  const src = img.d;
  const out = new Img(w, h);
  const hsl: number[] = [0, 0, 0];
  const ch: number[] = [0, 0, 0];
  const o: number[] = [0, 0, 0];
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < h; y++) {
    const ty = y < hh ? 0 : 1;
    const ly = ty === 0 ? y : y - hh;
    for (let x = 0; x < w; x++) {
      const tx = x < hw ? 0 : 1;
      const lx = tx === 0 ? x : x - hw;
      const cc = tiles[ty * 2 + tx];
      // the half-size copy: the picture sampled at twice the position
      sampleAt(img, Math.min(w - 1, (lx + 0.5) * w / hw - 0.5), Math.min(h - 1, (ly + 0.5) * h / hh - 0.5), px,
        true);
      const a = px[3];
      const r = a > 0 ? px[0] : 0;
      const g = a > 0 ? px[1] : 0;
      const b = a > 0 ? px[2] : 0;
      const s = [r, g, b];
      switch (mode) {
        case 1:
          for (let k = 0; k < 3; k++) {
            o[k] = cc[k] <= 0 ? 0 : 1 - Math.min(1, (1 - s[k]) / cc[k]);
          }
          break;
        case 2:
          for (let k = 0; k < 3; k++) {
            const bl = cc[k];
            const l = s[k];
            o[k] = bl < 0.5 ? l - (1 - 2 * bl) * l * (1 - l) :
              l + (2 * bl - 1) * ((l <= 0.25 ? ((16 * l - 12) * l + 4) * l : Math.sqrt(l)) - l);
          }
          break;
        case 3:
          rgbToHsl(cc[0], cc[1], cc[2], ch);
          hslToRgb(ch[0], ch[1], lumOf(new Float32Array(s.concat([1])), 0), o);
          break;
        case 4:
          rgbToHsl(cc[0], cc[1], cc[2], ch);
          rgbToHsl(r, g, b, hsl);
          hslToRgb(ch[0], hsl[1], hsl[2], o);
          break;
        case 5:
          for (let k = 0; k < 3; k++) {
            o[k] = Math.abs(s[k] - cc[k]);
          }
          break;
        default:
          for (let k = 0; k < 3; k++) {
            o[k] = s[k] * cc[k];
          }
          break;
      }
      const i = (y * w + x) * 4;
      for (let k = 0; k < 3; k++) {
        // over the tile colour where the copy is transparent
        const blended = cc[k] + (o[k] - cc[k]) * a;
        out.d[i + k] = c01(s[k] + (blended - s[k]) * strength);
      }
      out.d[i + 3] = a + (1 - a) * strength;
    }
  }
  return out;
}

// JH ContourFilter: brightness quantised into `levels` (shifted by offset); where a pixel's neighbours fall into
// other levels the contour colour is mixed in by `scale`
function contour(img: Img, v: number[]): Img {
  const levels = Math.max(1.0001, v[0] ?? 5);
  const scale = v[1] ?? 1;
  const offset = v[2] ?? 0;
  const color = (v[3] ?? 0xFF000000) >>> 0;
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const offl = Math.trunc(offset * 256 / levels);
  const table = new Int16Array(256);
  for (let i = 0; i < 256; i++) {
    table[i] = Math.max(0, Math.min(255, Math.trunc(255 * Math.floor(levels * (i + offl) / 256) / (levels - 1) - offl)));
  }
  const q = new Int16Array(w * h);
  for (let i = 0; i < w * h; i++) {
    const b = Math.round((d[i * 4] + d[i * 4 + 1] + d[i * 4 + 2]) / 3 * 255);
    q[i] = table[Math.max(0, Math.min(255, b))];
  }
  const out = new Float32Array(d);
  const cr = colR(color);
  const cg = colG(color);
  const cb = colB(color);
  const ca = colA(color);
  for (let y = 1; y < h - 1; y++) {
    for (let x = 1; x < w - 1; x++) {
      const k = y * w + x;
      const t = q[k];
      if (q[k - w - 1] !== t || q[k - w] !== t || q[k - w + 1] !== t || q[k - 1] !== t || q[k + 1] !== t ||
        q[k + w - 1] !== t || q[k + w] !== t || q[k + w + 1] !== t) {
        mixInto(out, k * 4, scale, cr, cg, cb, ca);
      }
    }
  }
  img.d = out;
  return img;
}

// colour spaces of Aire.copyPalette (PaletteTransferSpace: OKLAB, LAB, LUV, Lαβ)
function srgbLin(c: number): number {
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

function linSrgb(c: number): number {
  const v = c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(Math.max(0, c), 1 / 2.4) - 0.055;
  return c01(v);
}

const XN = 0.95047;
const YN = 1.0;
const ZN = 1.08883;

function toSpace(r: number, g: number, b: number, space: number, o: number[]): void {
  const lr = srgbLin(r);
  const lg = srgbLin(g);
  const lb = srgbLin(b);
  if (space === 0) {
    const l = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
    const m = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
    const s = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
    o[0] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
    o[1] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    o[2] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    return;
  }
  if (space === 3) {
    // Reinhard's lαβ: log LMS, decorrelated
    const L = Math.log10(Math.max(1e-6, 0.3811 * lr + 0.5783 * lg + 0.0402 * lb));
    const M = Math.log10(Math.max(1e-6, 0.1967 * lr + 0.7244 * lg + 0.0782 * lb));
    const S = Math.log10(Math.max(1e-6, 0.0241 * lr + 0.1288 * lg + 0.8444 * lb));
    o[0] = (L + M + S) / Math.sqrt(3);
    o[1] = (L + M - 2 * S) / Math.sqrt(6);
    o[2] = (L - M) / Math.sqrt(2);
    return;
  }
  const X = 0.4124564 * lr + 0.3575761 * lg + 0.1804375 * lb;
  const Y = 0.2126729 * lr + 0.7151522 * lg + 0.0721750 * lb;
  const Z = 0.0193339 * lr + 0.1191920 * lg + 0.9503041 * lb;
  const f = (t: number): number => t > 216 / 24389 ? Math.cbrt(t) : (24389 / 27 * t + 16) / 116;
  if (space === 1) {
    const fx = f(X / XN);
    const fy = f(Y / YN);
    const fz = f(Z / ZN);
    o[0] = 116 * fy - 16;
    o[1] = 500 * (fx - fy);
    o[2] = 200 * (fy - fz);
    return;
  }
  const L = 116 * f(Y / YN) - 16;
  const den = X + 15 * Y + 3 * Z;
  const up = den > 0 ? 4 * X / den : 0;
  const vp = den > 0 ? 9 * Y / den : 0;
  const dn = XN + 15 * YN + 3 * ZN;
  o[0] = L;
  o[1] = 13 * L * (up - 4 * XN / dn);
  o[2] = 13 * L * (vp - 9 * YN / dn);
}

function fromSpace(a: number, b: number, c: number, space: number, o: number[]): void {
  let lr = 0;
  let lg = 0;
  let lb = 0;
  if (space === 0) {
    const l = Math.pow(a + 0.3963377774 * b + 0.2158037573 * c, 3);
    const m = Math.pow(a - 0.1055613458 * b - 0.0638541728 * c, 3);
    const s = Math.pow(a - 0.0894841775 * b - 1.2914855480 * c, 3);
    lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
  } else if (space === 3) {
    const t1 = a / Math.sqrt(3);
    const t2 = b / Math.sqrt(6);
    const t3 = c / Math.sqrt(2);
    const L = Math.pow(10, t1 + t2 + t3);
    const M = Math.pow(10, t1 + t2 - t3);
    const S = Math.pow(10, t1 - 2 * t2);
    lr = 4.4679 * L - 3.5873 * M + 0.1193 * S;
    lg = -1.2186 * L + 2.3809 * M - 0.1624 * S;
    lb = 0.0497 * L - 0.2439 * M + 1.2045 * S;
  } else {
    const fi = (t: number): number => t * t * t > 216 / 24389 ? t * t * t : (116 * t - 16) / (24389 / 27);
    let X = 0;
    let Y = 0;
    let Z = 0;
    if (space === 1) {
      const fy = (a + 16) / 116;
      X = XN * fi(fy + b / 500);
      Y = YN * fi(fy);
      Z = ZN * fi(fy - c / 200);
    } else {
      Y = YN * fi((a + 16) / 116);
      if (a > 0) {
        const dn = XN + 15 * YN + 3 * ZN;
        const up = b / (13 * a) + 4 * XN / dn;
        const vp = c / (13 * a) + 9 * YN / dn;
        X = vp !== 0 ? Y * 9 * up / (4 * vp) : 0;
        Z = vp !== 0 ? Y * (12 - 3 * up - 20 * vp) / (4 * vp) : 0;
      }
    }
    lr = 3.2404542 * X - 1.5371385 * Y - 0.4985314 * Z;
    lg = -0.9692660 * X + 1.8760108 * Y + 0.0415560 * Z;
    lb = 0.0556434 * X - 0.2040259 * Y + 1.0572252 * Z;
  }
  o[0] = linSrgb(lr);
  o[1] = linSrgb(lg);
  o[2] = linSrgb(lb);
}

// Aire.copyPalette: Reinhard colour transfer - each channel's mean / deviation in the colour space moved to the
// reference image's, mixed with the original by the intensity. aux = [w, h as Int32] + the reference as BGRA
function paletteTransfer(img: Img, intensity: number, space: number, aux?: ArrayBuffer): Img {
  if (aux === undefined || aux.byteLength < 12) {
    return img;
  }
  const head = new DataView(aux, 0, 8);
  const rw = head.getInt32(0, true);
  const rh = head.getInt32(4, true);
  const ref = new Uint8Array(aux, 8);
  const o: number[] = [0, 0, 0];
  const statsRef = [0, 0, 0, 0, 0, 0];
  let n = 0;
  for (let i = 0; i < rw * rh; i++) {
    if (ref[i * 4 + 3] === 0) {
      continue;
    }
    toSpace(ref[i * 4 + 2] / 255, ref[i * 4 + 1] / 255, ref[i * 4] / 255, space, o);
    for (let k = 0; k < 3; k++) {
      statsRef[k] += o[k];
      statsRef[k + 3] += o[k] * o[k];
    }
    n++;
  }
  if (n === 0) {
    return img;
  }
  const d = img.d;
  const conv = new Float32Array((d.length / 4) * 3);
  const st = [0, 0, 0, 0, 0, 0];
  const cnt = d.length / 4;
  for (let i = 0; i < cnt; i++) {
    toSpace(d[i * 4], d[i * 4 + 1], d[i * 4 + 2], space, o);
    for (let k = 0; k < 3; k++) {
      conv[i * 3 + k] = o[k];
      st[k] += o[k];
      st[k + 3] += o[k] * o[k];
    }
  }
  const mr: number[] = [];
  const sr: number[] = [];
  const ms: number[] = [];
  const ss: number[] = [];
  for (let k = 0; k < 3; k++) {
    mr.push(statsRef[k] / n);
    sr.push(Math.sqrt(Math.max(0, statsRef[k + 3] / n - mr[k] * mr[k])));
    ms.push(st[k] / cnt);
    ss.push(Math.sqrt(Math.max(0, st[k + 3] / cnt - ms[k] * ms[k])));
  }
  const t = c01(intensity);
  for (let i = 0; i < cnt; i++) {
    const a = (conv[i * 3] - ms[0]) * (ss[0] > 1e-9 ? sr[0] / ss[0] : 1) + mr[0];
    const b = (conv[i * 3 + 1] - ms[1]) * (ss[1] > 1e-9 ? sr[1] / ss[1] : 1) + mr[1];
    const c = (conv[i * 3 + 2] - ms[2]) * (ss[2] > 1e-9 ? sr[2] / ss[2] : 1) + mr[2];
    fromSpace(a, b, c, space, o);
    d[i * 4] += (o[0] - d[i * 4]) * t;
    d[i * 4 + 1] += (o[1] - d[i * 4 + 1]) * t;
    d[i * 4 + 2] += (o[2] - d[i * 4 + 2]) * t;
  }
  return img;
}

// ------------------------------------------------------------------------------------------ blur

// Aire.motionBlur: a normalised line kernel (kernel size, nearest odd) at the angle through the centre, edges by
// the border mode
function motionBlur(img: Img, v: number[], scale: number): Img {
  const k0 = Math.max(1, Math.round(((v[0] ?? 25) - 1) / 2) * 2 + 1);
  const half = Math.round((k0 - 1) / 2 * scale);
  if (half < 1) {
    return img;
  }
  const ang = (v[1] ?? 45) * Math.PI / 180;
  const mode = Math.round(v[2] ?? 3);
  const dx = Math.cos(ang);
  const dy = Math.sin(ang);
  const offs: number[] = [];
  for (let t = -half; t <= half; t++) {
    offs.push(Math.round(t * dx), Math.round(t * dy));
  }
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Img(w, h);
  const n = offs.length / 2;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let r = 0;
      let g = 0;
      let b = 0;
      let a = 0;
      let cnt = 0;
      for (let j = 0; j < n; j++) {
        const xx = x + offs[j * 2];
        const yy = y + offs[j * 2 + 1];
        if (mode === 4 && (xx < 0 || yy < 0 || xx >= w || yy >= h)) {
          cnt++;
          continue;
        }
        const i = (edgeIndex(yy, h, mode) * w + edgeIndex(xx, w, mode)) * 4;
        r += src[i];
        g += src[i + 1];
        b += src[i + 2];
        a += src[i + 3];
        cnt++;
      }
      const o = (y * w + x) * 4;
      out.d[o] = r / cnt;
      out.d[o + 1] = g / cnt;
      out.d[o + 2] = b / cnt;
      out.d[o + 3] = a / cnt;
    }
  }
  return out;
}

// the filters handled here (FilterTask asks this first)
export function applyExtra(img: Img, id: string, v: number[], scale: number, aux?: ArrayBuffer): Img | undefined {
  switch (id) {
    case 'Shear':
      return shear(img, v);
    case 'Mirror':
      return mirror(img, v);
    case 'WaterDrop':
      return waterDrop(img, v);
    case 'WaterEffect':
      return waterEffect(img, v);
    case 'LensCorrection':
      return lensCorrection(img, v, aux);
    case 'SideFade':
      return sideFade(img, v);
    case 'TornEdge':
      return tornEdge(img, v);
    case 'Sparkle':
      return sparkle(img, v);
    case 'Smear':
      return smear(img, v);
    case 'VoronoiCrystallize':
      return crystallize(img, v);
    case 'TriTone':
      return triTone(img, v);
    case 'ReplaceColor':
      return replaceColor(img, v);
    case 'PopArt':
      return popArt(img, v);
    case 'Contour':
      return contour(img, v);
    case 'PaletteTransfer':
      // Trickle.transferPalette: the same transfer in CIELAB
      return paletteTransfer(img, v[0] ?? 1, 1, aux);
    case 'PaletteTransferVariant':
      return paletteTransfer(img, v[0] ?? 1, Math.round(v[1] ?? 0), aux);
    case 'MotionBlur':
      return motionBlur(img, v, scale);
    case 'LinearFastGaussianBlur': {
      const r = Math.max(1, Math.round(v[0] ?? 10)) * scale;
      return linearBlur(img, Math.ceil(r), r / 2, Math.round(v[2] ?? 3), Math.round(v[1] ?? 0));
    }
    default:
      return undefined;
  }
}
