// Filter catalogue, batch 4: GlitchTool.anaglyph (ported from ./source) and filters of libraries that are not in
// ./source (Aire, Trickle), rebuilt from the published algorithms they are named after: Perona-Malik diffusion,
// dark-channel dehaze, percentile white balance, the Mobius tone curve, oil painting, noise displacements (marble,
// Perlin, fractal glass), CRT / VHS / old TV looks, glitches, pixel melt, polka dots, sand painting, pencil sketch,
// local-contrast HDR, Gotham, colour poster, crop to content, median-cut quantisation and wind stagger.
import { Img, tfDecode, tfEncode } from './FilterKernels';
import { crystallize } from './FilterExtra';
import { jhNoise2 } from '../texture/TextureNoise';

function c01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

class Rng {
  private s: number;

  constructor(seed: number) {
    this.s = (seed | 0) ^ 0x2545F491;
  }

  next(): number {
    this.s = (this.s + 0x6D2B79F5) | 0;
    let t = this.s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  }
}

function lum(d: Float32Array, i: number): number {
  return d[i] * 0.299 + d[i + 1] * 0.587 + d[i + 2] * 0.114;
}

function boxBlurGray(src: Float32Array, w: number, h: number, r: number): Float32Array {
  const tmp = new Float32Array(src.length);
  const out = new Float32Array(src.length);
  const win = 2 * r + 1;
  for (let y = 0; y < h; y++) {
    let s = 0;
    for (let k = -r; k <= r; k++) {
      s += src[y * w + Math.min(w - 1, Math.max(0, k))];
    }
    for (let x = 0; x < w; x++) {
      tmp[y * w + x] = s / win;
      s += src[y * w + Math.min(w - 1, x + r + 1)] - src[y * w + Math.max(0, x - r)];
    }
  }
  for (let x = 0; x < w; x++) {
    let s = 0;
    for (let k = -r; k <= r; k++) {
      s += tmp[Math.min(h - 1, Math.max(0, k)) * w + x];
    }
    for (let y = 0; y < h; y++) {
      out[y * w + x] = s / win;
      s += tmp[Math.min(h - 1, y + r + 1) * w + x] - tmp[Math.max(0, y - r) * w + x];
    }
  }
  return out;
}

function sampleClamp(img: Img, x: number, y: number, o: number[]): void {
  const w = img.w;
  const h = img.h;
  const xx = Math.min(w - 1, Math.max(0, Math.round(x)));
  const yy = Math.min(h - 1, Math.max(0, Math.round(y)));
  const i = (yy * w + xx) * 4;
  o[0] = img.d[i];
  o[1] = img.d[i + 1];
  o[2] = img.d[i + 2];
  o[3] = img.d[i + 3];
}

function displace(img: Img, f: (x: number, y: number, o: number[]) => void): Img {
  const out = new Img(img.w, img.h);
  const pt: number[] = [0, 0];
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      f(x, y, pt);
      sampleClamp(img, pt[0], pt[1], px);
      const o = (y * img.w + x) * 4;
      out.d[o] = px[0];
      out.d[o + 1] = px[1];
      out.d[o + 2] = px[2];
      out.d[o + 3] = px[3];
    }
  }
  return out;
}

// GlitchTool.anaglyph: (image shifted left, red only) ADD (shifted right, green + blue) ADD the image (premultiplied)
function anaglyph(img: Img, shift: number): Img {
  const w = img.w;
  const h = img.h;
  const s = img.d;
  const out = new Img(w, h);
  const wrap = (x: number): number => ((x % w) + w) % w;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      const l = (y * w + wrap(x + shift)) * 4;
      const r = (y * w + wrap(x - shift)) * 4;
      const a = Math.min(1, s[l + 3] + s[r + 3] + s[o + 3]);
      const pr = s[l] * s[l + 3] + s[o] * s[o + 3];
      const pg = s[r + 1] * s[r + 3] + s[o + 1] * s[o + 3];
      const pb = s[r + 2] * s[r + 3] + s[o + 2] * s[o + 3];
      out.d[o + 3] = a;
      out.d[o] = a > 0 ? c01(pr / a) : 0;
      out.d[o + 1] = a > 0 ? c01(pg / a) : 0;
      out.d[o + 2] = a > 0 ? c01(pb / a) : 0;
    }
  }
  return out;
}

function anisotropic(img: Img, iterations: number, kappa: number, lambda: number): Img {
  const w = img.w;
  const h = img.h;
  let cur = img.d.slice();
  const k2 = Math.max(1e-4, kappa * kappa) * 0.01;
  const lam = Math.min(0.25, lambda * 0.25);
  for (let it = 0; it < iterations; it++) {
    const nxt = new Float32Array(cur.length);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        const n = (Math.max(0, y - 1) * w + x) * 4;
        const so = (Math.min(h - 1, y + 1) * w + x) * 4;
        const e = (y * w + Math.min(w - 1, x + 1)) * 4;
        const we = (y * w + Math.max(0, x - 1)) * 4;
        for (let c = 0; c < 3; c++) {
          const v = cur[i + c];
          const dn = cur[n + c] - v;
          const ds = cur[so + c] - v;
          const de = cur[e + c] - v;
          const dw = cur[we + c] - v;
          nxt[i + c] = v + lam * (Math.exp(-dn * dn / k2) * dn + Math.exp(-ds * ds / k2) * ds +
            Math.exp(-de * de / k2) * de + Math.exp(-dw * dw / k2) * dw);
        }
        nxt[i + 3] = cur[i + 3];
      }
    }
    cur = nxt;
  }
  return new Img(w, h, cur);
}

// He et al. dark channel prior: dark channel over a radius, atmospheric light from its brightest 0.1 %, transmission
// 1 - omega * dark(I / A) (smoothed), J = (I - A) / max(t, 0.1) + A
function dehaze(img: Img, radius: number, omega: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const n = w * h;
  const mn = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    mn[i] = Math.min(d[i * 4], d[i * 4 + 1], d[i * 4 + 2]);
  }
  const r = Math.max(1, Math.round(radius));
  const erode = (src: Float32Array): Float32Array => {
    const tmp = new Float32Array(n);
    const out = new Float32Array(n);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let m = 1;
        for (let k = Math.max(0, x - r); k <= Math.min(w - 1, x + r); k++) {
          m = Math.min(m, src[y * w + k]);
        }
        tmp[y * w + x] = m;
      }
    }
    for (let x = 0; x < w; x++) {
      for (let y = 0; y < h; y++) {
        let m = 1;
        for (let k = Math.max(0, y - r); k <= Math.min(h - 1, y + r); k++) {
          m = Math.min(m, tmp[k * w + x]);
        }
        out[y * w + x] = m;
      }
    }
    return out;
  };
  const dark = erode(mn);
  const idx: number[] = [];
  for (let i = 0; i < n; i++) {
    idx.push(i);
  }
  idx.sort((a: number, b: number) => dark[b] - dark[a]);
  const top = Math.max(1, Math.floor(n * 0.001));
  let ar = 0;
  let ag = 0;
  let ab = 0;
  for (let k = 0; k < top; k++) {
    const i = idx[k] * 4;
    ar = Math.max(ar, d[i]);
    ag = Math.max(ag, d[i + 1]);
    ab = Math.max(ab, d[i + 2]);
  }
  ar = Math.max(ar, 0.05);
  ag = Math.max(ag, 0.05);
  ab = Math.max(ab, 0.05);
  const nm = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    nm[i] = Math.min(d[i * 4] / ar, d[i * 4 + 1] / ag, d[i * 4 + 2] / ab);
  }
  const t = boxBlurGray(erode(nm), w, h, r);
  for (let i = 0; i < n; i++) {
    const tt = Math.max(0.1, 1 - omega * t[i]);
    const o = i * 4;
    d[o] = c01((d[o] - ar) / tt + ar);
    d[o + 1] = c01((d[o + 1] - ag) / tt + ag);
    d[o + 2] = c01((d[o + 2] - ab) / tt + ab);
  }
  return img;
}

function autoWhiteBalance(img: Img, strength: number, clip: number): Img {
  const d = img.d;
  const n = img.w * img.h;
  const lo: number[] = [0, 0, 0];
  const hi: number[] = [1, 1, 1];
  for (let c = 0; c < 3; c++) {
    const hist = new Float64Array(256);
    for (let i = 0; i < n; i++) {
      hist[Math.round(c01(d[i * 4 + c]) * 255)]++;
    }
    const cut = n * clip / 100;
    let acc = 0;
    let a = 0;
    while (a < 255 && acc + hist[a] <= cut) {
      acc += hist[a];
      a++;
    }
    acc = 0;
    let b = 255;
    while (b > 0 && acc + hist[b] <= cut) {
      acc += hist[b];
      b--;
    }
    lo[c] = a / 255;
    hi[c] = Math.max(lo[c] + 1 / 255, b / 255);
  }
  for (let i = 0; i < d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      const v = d[i + c];
      const s = c01((v - lo[c]) / (hi[c] - lo[c]));
      d[i + c] = v + (s - v) * strength;
    }
  }
  return img;
}

function mobius(img: Img, exposure: number, j: number, peak: number): Img {
  const p = Math.max(1.0001, peak);
  const jj = Math.min(Math.max(j, 0), 0.999);
  const a = -jj * jj * (p - 1) / (jj * jj - 2 * jj + p);
  const b = (jj * jj - 2 * jj * p + p) / Math.max(p - 1, 1e-6);
  const f = (x: number): number => x <= jj ? x : (b * b + 2 * b * jj + jj * jj) / (b - a) * (x + a) / (x + b);
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      d[i + c] = tfEncode(f(tfDecode(d[i + c], 0) * exposure), 0);
    }
  }
  return img;
}

// oil painting: in a radius, the mean colour of the most frequent intensity level
function oil(img: Img, radius: number, levels: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  const r = Math.max(1, Math.round(radius));
  const L = Math.max(2, Math.round(levels));
  const lv = new Int32Array(w * h);
  for (let i = 0; i < w * h; i++) {
    lv[i] = Math.min(L - 1, Math.floor(lum(d, i * 4) * L));
  }
  const cnt = new Int32Array(L);
  const sr = new Float32Array(L);
  const sg = new Float32Array(L);
  const sb = new Float32Array(L);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      cnt.fill(0);
      sr.fill(0);
      sg.fill(0);
      sb.fill(0);
      for (let yy = Math.max(0, y - r); yy <= Math.min(h - 1, y + r); yy += (r > 4 ? 2 : 1)) {
        for (let xx = Math.max(0, x - r); xx <= Math.min(w - 1, x + r); xx += (r > 4 ? 2 : 1)) {
          const k = yy * w + xx;
          const l = lv[k];
          cnt[l]++;
          sr[l] += d[k * 4];
          sg[l] += d[k * 4 + 1];
          sb[l] += d[k * 4 + 2];
        }
      }
      let best = 0;
      for (let l = 1; l < L; l++) {
        if (cnt[l] > cnt[best]) {
          best = l;
        }
      }
      const o = (y * w + x) * 4;
      out.d[o] = sr[best] / cnt[best];
      out.d[o + 1] = sg[best] / cnt[best];
      out.d[o + 2] = sb[best] / cnt[best];
      out.d[o + 3] = d[o + 3];
    }
  }
  return out;
}

function turbulence(x: number, y: number, octaves: number): number {
  let t = 0;
  let f = 1;
  for (let i = 0; i < octaves; i++) {
    t += Math.abs(jhNoise2(x * f, y * f)) / f;
    f *= 2;
  }
  return t;
}

function crtCurvature(img: Img, curvature: number, vignette: number, chroma: number): Img {
  const w = img.w;
  const h = img.h;
  const out = new Img(w, h);
  const px: number[] = [0, 0, 0, 0];
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const u = (x + 0.5) / w * 2 - 1;
      const v = (y + 0.5) / h * 2 - 1;
      const r2 = u * u + v * v;
      const k = 1 + curvature * r2 * 0.5;
      const o = (y * w + x) * 4;
      const su = u * k;
      const sv = v * k;
      if (Math.abs(su) > 1 || Math.abs(sv) > 1) {
        out.d[o + 3] = 1;
        continue;
      }
      for (let c = 0; c < 3; c++) {
        const off = (c - 1) * chroma;
        const cu = su * (1 + off);
        const cv = sv * (1 + off);
        sampleClamp(img, (cu + 1) / 2 * w - 0.5, (cv + 1) / 2 * h - 0.5, px);
        out.d[o + c] = px[c];
      }
      const vig = 1 - vignette * Math.pow(Math.min(1, r2 / 2), 1.5) * 1.5;
      for (let c = 0; c < 3; c++) {
        out.d[o + c] = c01(out.d[o + c] * vig);
      }
      out.d[o + 3] = 1;
    }
  }
  return out;
}

function vhs(img: Img, seed: number, strength: number): Img {
  const w = img.w;
  const h = img.h;
  const out = new Img(w, h);
  const rnd = new Rng(Math.round(seed * 1000));
  const px: number[] = [0, 0, 0, 0];
  const shift = strength * w / 300;
  for (let y = 0; y < h; y++) {
    const jitter = (rnd.next() - 0.5) * strength * 0.6 + Math.sin(y / h * 12 + seed * 4) * strength * 0.4;
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      sampleClamp(img, x + jitter + shift, y, px);
      out.d[o] = px[0];
      sampleClamp(img, x + jitter, y, px);
      out.d[o + 1] = px[1];
      out.d[o + 3] = px[3];
      sampleClamp(img, x + jitter - shift, y, px);
      out.d[o + 2] = px[2];
      const noise = (rnd.next() - 0.5) * 0.04 * strength;
      const scan = (y & 1) === 0 ? 0.97 : 1;
      for (let c = 0; c < 3; c++) {
        out.d[o + c] = c01((out.d[o + c] + noise) * scan);
      }
    }
  }
  return out;
}

function simpleOldTv(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const rnd = new Rng(7);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const g = lum(d, i);
      const u = x / w - 0.5;
      const v = y / h - 0.5;
      const vig = 1 - (u * u + v * v) * 1.2;
      const n = (rnd.next() - 0.5) * 0.15;
      const scan = (y % 3) === 0 ? 0.85 : 1;
      const val = c01((g * 0.9 + 0.05 + n) * vig * scan);
      d[i] = val;
      d[i + 1] = val;
      d[i + 2] = val;
    }
  }
  return img;
}

function glitchVariant(img: Img, iterations: number, maxOffset: number, channelShift: number): Img {
  const w = img.w;
  const h = img.h;
  const out = new Img(w, h, img.d.slice());
  const rnd = new Rng(42);
  for (let it = 0; it < iterations; it++) {
    const y0 = Math.floor(rnd.next() * h);
    const bh = Math.max(1, Math.floor(rnd.next() * h / 20));
    const off = Math.round((rnd.next() * 2 - 1) * maxOffset * w);
    for (let y = y0; y < Math.min(h, y0 + bh); y++) {
      for (let x = 0; x < w; x++) {
        const sx = ((x - off) % w + w) % w;
        const s = (y * w + sx) * 4;
        const o = (y * w + x) * 4;
        out.d[o] = img.d[s];
        out.d[o + 1] = img.d[s + 1];
        out.d[o + 2] = img.d[s + 2];
        out.d[o + 3] = img.d[s + 3];
      }
    }
  }
  const cs = Math.round(channelShift * w * 0.05);
  if (cs !== 0) {
    const src = out.d.slice();
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const o = (y * w + x) * 4;
        out.d[o] = src[(y * w + Math.min(w - 1, Math.max(0, x + cs))) * 4];
        out.d[o + 2] = src[(y * w + Math.min(w - 1, Math.max(0, x - cs))) * 4 + 2];
      }
    }
  }
  return out;
}

function blockGlitch(img: Img, blockSize: number, strength: number): Img {
  const w = img.w;
  const h = img.h;
  const out = new Img(w, h, img.d.slice());
  const bs = Math.max(2, Math.round(blockSize * Math.max(w, h)));
  const rnd = new Rng(13);
  for (let by = 0; by < h; by += bs) {
    for (let bx = 0; bx < w; bx += bs) {
      if (rnd.next() > strength) {
        continue;
      }
      const dx = Math.round((rnd.next() * 2 - 1) * bs * 2);
      const dy = Math.round((rnd.next() * 2 - 1) * bs);
      const ch = Math.floor(rnd.next() * 3);
      for (let y = by; y < Math.min(h, by + bs); y++) {
        for (let x = bx; x < Math.min(w, bx + bs); x++) {
          const sx = Math.min(w - 1, Math.max(0, x + dx));
          const sy = Math.min(h - 1, Math.max(0, y + dy));
          const o = (y * w + x) * 4;
          out.d[o + ch] = img.d[(sy * w + sx) * 4 + ch];
        }
      }
    }
  }
  return out;
}

function pixelMelt(img: Img, maxDrop: number, strength: number): Img {
  const w = img.w;
  const h = img.h;
  const out = new Img(w, h, img.d.slice());
  const rnd = new Rng(99);
  for (let x = 0; x < w; x++) {
    if (rnd.next() > strength) {
      continue;
    }
    const drop = Math.round(rnd.next() * maxDrop);
    for (let y = h - 1; y >= 0; y--) {
      const sy = Math.max(0, y - drop);
      const s = (sy * w + x) * 4;
      const o = (y * w + x) * 4;
      out.d[o] = img.d[s];
      out.d[o + 1] = img.d[s + 1];
      out.d[o + 2] = img.d[s + 2];
      out.d[o + 3] = img.d[s + 3];
    }
  }
  return out;
}

function fill(img: Img, color: number): Img {
  const out = new Img(img.w, img.h);
  const a = ((color >>> 24) & 0xff) / 255;
  const r = ((color >>> 16) & 0xff) / 255;
  const g = ((color >>> 8) & 0xff) / 255;
  const b = (color & 0xff) / 255;
  for (let i = 0; i < out.d.length; i += 4) {
    out.d[i] = r;
    out.d[i + 1] = g;
    out.d[i + 2] = b;
    out.d[i + 3] = a;
  }
  return out;
}

function disc(out: Img, cx: number, cy: number, rad: number, r: number, g: number, b: number, a: number): void {
  const w = out.w;
  const h = out.h;
  for (let y = Math.max(0, Math.floor(cy - rad - 1)); y <= Math.min(h - 1, Math.ceil(cy + rad + 1)); y++) {
    for (let x = Math.max(0, Math.floor(cx - rad - 1)); x <= Math.min(w - 1, Math.ceil(cx + rad + 1)); x++) {
      const dd = Math.sqrt((x + 0.5 - cx) * (x + 0.5 - cx) + (y + 0.5 - cy) * (y + 0.5 - cy));
      const cov = c01(rad - dd + 0.5) * a;
      if (cov <= 0) {
        continue;
      }
      const o = (y * w + x) * 4;
      out.d[o] = out.d[o] + (r - out.d[o]) * cov;
      out.d[o + 1] = out.d[o + 1] + (g - out.d[o + 1]) * cov;
      out.d[o + 2] = out.d[o + 2] + (b - out.d[o + 2]) * cov;
      out.d[o + 3] = out.d[o + 3] + (1 - out.d[o + 3]) * cov;
    }
  }
}

function polkaDot(img: Img, radius: number, spacing: number, bg: number): Img {
  const out = fill(img, bg);
  const step = radius * 2 + spacing;
  for (let cy = radius; cy < img.h + radius; cy += step) {
    for (let cx = radius; cx < img.w + radius; cx += step) {
      const i = (Math.min(img.h - 1, Math.round(cy)) * img.w + Math.min(img.w - 1, Math.round(cx))) * 4;
      disc(out, cx, cy, radius, img.d[i], img.d[i + 1], img.d[i + 2], img.d[i + 3]);
    }
  }
  return out;
}

function sandPainting(img: Img, points: number, threshold: number, bg: number): Img {
  const out = fill(img, bg);
  const rnd = new Rng(5);
  const t = threshold / 100;
  for (let k = 0; k < points * 4; k++) {
    const x = rnd.next() * img.w;
    const y = rnd.next() * img.h;
    const i = (Math.floor(y) * img.w + Math.floor(x)) * 4;
    if (lum(img.d, i) < t * rnd.next() * 1.5) {
      continue;
    }
    disc(out, x, y, 0.8 + rnd.next() * 1.4, img.d[i], img.d[i + 1], img.d[i + 2], 0.9);
  }
  return out;
}

function simpleSketch(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const g = new Float32Array(w * h);
  const inv = new Float32Array(w * h);
  for (let i = 0; i < w * h; i++) {
    g[i] = lum(d, i * 4);
    inv[i] = 1 - g[i];
  }
  const r = Math.max(2, Math.round(Math.min(w, h) / 120));
  const blur = boxBlurGray(boxBlurGray(inv, w, h, r), w, h, r);
  for (let i = 0; i < w * h; i++) {
    const v = blur[i] >= 1 ? 1 : c01(g[i] / (1 - blur[i]));
    d[i * 4] = v;
    d[i * 4 + 1] = v;
    d[i * 4 + 2] = v;
  }
  return img;
}

function hdr(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const l = new Float32Array(w * h);
  for (let i = 0; i < w * h; i++) {
    l[i] = lum(d, i * 4);
  }
  const r = Math.max(3, Math.round(Math.min(w, h) / 30));
  const b = boxBlurGray(boxBlurGray(l, w, h, r), w, h, r);
  for (let i = 0; i < w * h; i++) {
    const nl = c01(l[i] + (l[i] - b[i]) * 1.2 + (0.5 - b[i]) * 0.25);
    const k = l[i] > 0.001 ? nl / l[i] : 1;
    for (let c = 0; c < 3; c++) {
      const v = d[i * 4 + c] * k;
      d[i * 4 + c] = c01(nl + (v - nl) * 1.25);
    }
  }
  return img;
}

function gotham(img: Img): Img {
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const g = lum(d, i);
    let r = g + (d[i] - g) * 0.2;
    let gg = g + (d[i + 1] - g) * 0.2;
    let b = g + (d[i + 2] - g) * 0.2;
    r = (r - 0.5) * 1.3 + 0.5;
    gg = (gg - 0.5) * 1.3 + 0.5;
    b = (b - 0.5) * 1.3 + 0.5 + 0.06;
    d[i] = c01(r * 0.92);
    d[i + 1] = c01(gg * 0.96);
    d[i + 2] = c01(b);
  }
  return img;
}

function colorPoster(img: Img, strength: number, color: number): Img {
  const r0 = ((color >>> 16) & 0xff) / 255;
  const g0 = ((color >>> 8) & 0xff) / 255;
  const b0 = (color & 0xff) / 255;
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const l = lum(d, i);
    const q = Math.round(l * 3) / 3;
    const pr = q < 0.5 ? r0 * q * 2 : r0 + (1 - r0) * (q - 0.5) * 2;
    const pg = q < 0.5 ? g0 * q * 2 : g0 + (1 - g0) * (q - 0.5) * 2;
    const pb = q < 0.5 ? b0 * q * 2 : b0 + (1 - b0) * (q - 0.5) * 2;
    d[i] = d[i] + (pr - d[i]) * strength;
    d[i + 1] = d[i + 1] + (pg - d[i + 1]) * strength;
    d[i + 2] = d[i + 2] + (pb - d[i + 2]) * strength;
  }
  return img;
}

function cropToContent(img: Img, tolerance: number, color: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const r0 = ((color >>> 16) & 0xff) / 255;
  const g0 = ((color >>> 8) & 0xff) / 255;
  const b0 = (color & 0xff) / 255;
  const a0 = ((color >>> 24) & 0xff) / 255;
  const isBg = (i: number): boolean => {
    if (a0 === 0) {
      return d[i + 3] <= tolerance;
    }
    return Math.abs(d[i] - r0) <= tolerance && Math.abs(d[i + 1] - g0) <= tolerance &&
      Math.abs(d[i + 2] - b0) <= tolerance;
  };
  let top = 0;
  let bottom = h - 1;
  let left = 0;
  let right = w - 1;
  const rowBg = (y: number): boolean => {
    for (let x = 0; x < w; x++) {
      if (!isBg((y * w + x) * 4)) {
        return false;
      }
    }
    return true;
  };
  const colBg = (x: number): boolean => {
    for (let y = top; y <= bottom; y++) {
      if (!isBg((y * w + x) * 4)) {
        return false;
      }
    }
    return true;
  };
  while (top < bottom && rowBg(top)) {
    top++;
  }
  while (bottom > top && rowBg(bottom)) {
    bottom--;
  }
  while (left < right && colBg(left)) {
    left++;
  }
  while (right > left && colBg(right)) {
    right--;
  }
  const nw = right - left + 1;
  const nh = bottom - top + 1;
  if (nw === w && nh === h) {
    return img;
  }
  const out = new Img(nw, nh);
  for (let y = 0; y < nh; y++) {
    for (let x = 0; x < nw; x++) {
      const s = ((y + top) * w + x + left) * 4;
      const o = (y * nw + x) * 4;
      out.d[o] = d[s];
      out.d[o + 1] = d[s + 1];
      out.d[o + 2] = d[s + 2];
      out.d[o + 3] = d[s + 3];
    }
  }
  return out;
}

// median cut to `count` colours (each pixel mapped to its box's mean)
function quantize(img: Img, count: number): Img {
  const d = img.d;
  const n = img.w * img.h;
  const target = Math.max(2, Math.min(4096, Math.round(count)));
  const step = Math.max(1, Math.floor(n / 60000));
  const samples: number[] = [];
  for (let i = 0; i < n; i += step) {
    samples.push(i);
  }
  let boxes: number[][] = [samples];
  while (boxes.length < target) {
    let bi = -1;
    let bestRange = -1;
    let bestCh = 0;
    for (let k = 0; k < boxes.length; k++) {
      const b = boxes[k];
      if (b.length < 2) {
        continue;
      }
      for (let c = 0; c < 3; c++) {
        let mn = 1;
        let mx = 0;
        for (const i of b) {
          const v = d[i * 4 + c];
          mn = Math.min(mn, v);
          mx = Math.max(mx, v);
        }
        if (mx - mn > bestRange) {
          bestRange = mx - mn;
          bi = k;
          bestCh = c;
        }
      }
    }
    if (bi < 0 || bestRange <= 0) {
      break;
    }
    const b = boxes[bi];
    b.sort((x: number, y: number) => d[x * 4 + bestCh] - d[y * 4 + bestCh]);
    const mid = b.length >> 1;
    boxes.splice(bi, 1, b.slice(0, mid), b.slice(mid));
  }
  const pal: number[][] = boxes.map((b: number[]) => {
    let r = 0;
    let g = 0;
    let bl = 0;
    for (const i of b) {
      r += d[i * 4];
      g += d[i * 4 + 1];
      bl += d[i * 4 + 2];
    }
    const k = Math.max(1, b.length);
    return [r / k, g / k, bl / k];
  });
  const cache = new Map<number, number>();
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    const key = (Math.round(d[o] * 63) << 12) | (Math.round(d[o + 1] * 63) << 6) | Math.round(d[o + 2] * 63);
    let best = cache.get(key);
    if (best === undefined) {
      let bd = Infinity;
      best = 0;
      for (let p = 0; p < pal.length; p++) {
        const dr = d[o] - pal[p][0];
        const dg = d[o + 1] - pal[p][1];
        const db = d[o + 2] - pal[p][2];
        const dist = dr * dr + dg * dg + db * db;
        if (dist < bd) {
          bd = dist;
          best = p;
        }
      }
      cache.set(key, best);
    }
    d[o] = pal[best][0];
    d[o + 1] = pal[best][1];
    d[o + 2] = pal[best][2];
  }
  return img;
}

function windStagger(img: Img, strength: number, rows: number, color: number): Img {
  const w = img.w;
  const h = img.h;
  const out = new Img(w, h);
  const a0 = ((color >>> 24) & 0xff) / 255;
  const rnd = new Rng(3);
  const bandH = Math.max(1, Math.round(h / Math.max(1, rows)));
  let shift = 0;
  for (let y = 0; y < h; y++) {
    if (y % bandH === 0) {
      shift = Math.round((rnd.next() * 2 - 1) * strength * w / 100);
    }
    for (let x = 0; x < w; x++) {
      const sx = x - shift;
      const o = (y * w + x) * 4;
      if (sx < 0 || sx >= w) {
        out.d[o] = ((color >>> 16) & 0xff) / 255;
        out.d[o + 1] = ((color >>> 8) & 0xff) / 255;
        out.d[o + 2] = (color & 0xff) / 255;
        out.d[o + 3] = a0;
        continue;
      }
      const s = (y * w + sx) * 4;
      out.d[o] = img.d[s];
      out.d[o + 1] = img.d[s + 1];
      out.d[o + 2] = img.d[s + 2];
      out.d[o + 3] = img.d[s + 3];
    }
  }
  return out;
}

export function applyMore4(img: Img, id: string, v: number[], scale: number): Img | undefined {
  switch (id) {
    case 'Anaglyph':
      return anaglyph(img, Math.round((v[0] ?? 20) * scale));
    case 'AnisotropicDiffusion':
      return anisotropic(img, Math.max(1, Math.round(v[0] ?? 20)), v[1] ?? 0.6, v[2] ?? 0.5);
    case 'Dehaze':
      return dehaze(img, (v[0] ?? 17) * scale, v[1] ?? 0.45);
    case 'AutoWhiteBalance':
      return autoWhiteBalance(img, v[0] ?? 1, v[1] ?? 0.05);
    case 'Mobius':
      return mobius(img, v[0] ?? 1, v[1] ?? 0.9, v[2] ?? 1);
    case 'Oil':
      return oil(img, (v[0] ?? 4) * scale, 4 + (v[1] ?? 1) * 8);
    case 'EnhancedOil':
      return oil(img, (v[0] ?? 10) * scale / 2, 20);
    case 'Marble': {
      const s = Math.max(0.0001, v[0] ?? 0.02) / scale;
      const t = v[1] ?? 1;
      const amp = (v[2] ?? 1) * 10 * scale;
      return displace(img, (x: number, y: number, o: number[]) => {
        const n = turbulence(x * s, y * s, 1 + Math.round(t * 5));
        const a = 2 * Math.PI * n;
        o[0] = x + Math.sin(a) * amp;
        o[1] = y + Math.cos(a) * amp;
      });
    }
    case 'PerlinDistortion': {
      const s = Math.max(0.0001, v[0] ?? 0.02) / scale;
      const t = v[1] ?? 1;
      const amp = (v[2] ?? 1) * 20 * scale;
      return displace(img, (x: number, y: number, o: number[]) => {
        o[0] = x + jhNoise2(x * s, y * s) * amp * t;
        o[1] = y + jhNoise2(x * s + 31.7, y * s + 17.3) * amp * t;
      });
    }
    case 'FractalGlass': {
      const strength = v[0] ?? 0.02;
      const amp = (v[1] ?? 0.02) * img.w;
      const f = Math.max(0.0005, strength) * 0.5 / scale;
      return displace(img, (x: number, y: number, o: number[]) => {
        o[0] = x + turbulence(x * f, y * f, 4) * amp - amp / 2;
        o[1] = y + turbulence(x * f + 9.1, y * f + 3.7, 4) * amp - amp / 2;
      });
    }
    case 'CrtCurvature':
      return crtCurvature(img, v[0] ?? 0.25, v[1] ?? 0.65, v[2] ?? 0.015);
    case 'VHS':
      return vhs(img, v[0] ?? 2, v[1] ?? 3);
    case 'SimpleOldTv':
      return simpleOldTv(img);
    case 'GlitchVariant':
      return glitchVariant(img, Math.round(v[0] ?? 30), v[1] ?? 0.25, v[2] ?? 0.3);
    case 'BlockGlitch':
      return blockGlitch(img, v[0] ?? 0.02, v[1] ?? 0.5);
    case 'PixelMelt':
      return pixelMelt(img, (v[0] ?? 20) * scale, v[1] ?? 0.5);
    case 'PolkaDot':
      return polkaDot(img, Math.max(1, (v[0] ?? 10) * scale), Math.max(0, (v[1] ?? 8) * scale),
        (v[2] ?? 0xFF000000) >>> 0);
    case 'SandPainting':
      return sandPainting(img, Math.round((v[0] ?? 5000) * scale * scale), v[1] ?? 50, (v[2] ?? 0xFF000000) >>> 0);
    case 'SimpleSketch':
      return simpleSketch(img);
    case 'HDR':
      return hdr(img);
    case 'Gotham':
      return gotham(img);
    case 'ColorPoster':
      return colorPoster(img, v[0] ?? 0.5, (v[1] ?? 0xFF4DFFE4) >>> 0);
    case 'CropToContent':
      return cropToContent(img, v[0] ?? 0, (v[1] ?? 0xFF000000) >>> 0);
    case 'Quantizier':
      return quantize(img, v[0] ?? 256);
    case 'HorizontalWindStagger':
      return windStagger(img, v[0] ?? 0.2, Math.round(v[1] ?? 90), (v[2] ?? 0) >>> 0);
    case 'Crystallize': {
      const amount = Math.max(0.01, v[0] ?? 1);
      const stroke = (v[1] ?? 0) >>> 0;
      return crystallize(img, [((stroke >>> 24) & 0xff) > 0 ? 0.15 : 0, 24 / amount * scale, 1, 0, 1, 0, 1, 1, stroke]);
    }
    case 'Convex': {
      const k = (v[0] ?? 3) / 10;
      const d = img.d;
      const f = (x: number): number => x + k * x * (1 - x) * (2 * x - 1) * -1;
      for (let i = 0; i < d.length; i += 4) {
        for (let c = 0; c < 3; c++) {
          d[i + c] = c01(f(d[i + c]));
        }
      }
      return img;
    }
    default:
      return undefined;
  }
}
