// Filter catalogue, batch 2: JH Labs (Smart Blur, Mask, Chrome, Feedback, Java L&F, Reduce Noise, DoG, Solarize,
// Rays, Despeckle, Glow, Sphere lens), GPUImage (CGA colour space, Non-maximum suppression, Weak pixel inclusion,
// Smooth toon), the Aire box / stack / "fast gaussian" / linear-light blurs and the Uchimura / Aldridge / Drago tone
// mappers - re-implemented from the published algorithms. Same contract as FilterKernels.applyFilter.
import { Img, tfDecode, tfEncode } from './FilterKernels';

function c01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

function to8(v: number): number {
  return Math.round(c01(v) * 255);
}

// ------------------------------------------------------------------------------------------ box blurs

// one horizontal + one vertical running-sum box pass of radius r on all four channels (edges clamped)
function boxPass(src: Float32Array, w: number, h: number, r: number): Float32Array {
  if (r < 1) {
    return src;
  }
  const tmp = new Float32Array(src.length);
  const out = new Float32Array(src.length);
  const win = 2 * r + 1;
  const run = (from: Float32Array, to: Float32Array, n: number, lines: number, step: number, lineStep: number):
    void => {
    for (let l = 0; l < lines; l++) {
      const base = l * lineStep;
      for (let c = 0; c < 4; c++) {
        let s = 0;
        for (let k = -r; k <= r; k++) {
          const i = k < 0 ? 0 : (k >= n ? n - 1 : k);
          s += from[base + i * step + c];
        }
        for (let x = 0; x < n; x++) {
          to[base + x * step + c] = s / win;
          const outI = x - r < 0 ? 0 : x - r;
          const inI = x + r + 1 >= n ? n - 1 : x + r + 1;
          s += from[base + inI * step + c] - from[base + outI * step + c];
        }
      }
    }
  };
  run(src, tmp, w, h, 4, w * 4);
  run(tmp, out, h, w, w * 4, 4);
  return out;
}

// three box passes approximating a gaussian of the given sigma ("boxes for gauss")
function gaussBoxes(img: Img, sigma: number): Img {
  if (sigma < 0.5) {
    return img;
  }
  const n = 3;
  const wIdeal = Math.sqrt((12 * sigma * sigma / n) + 1);
  let wl = Math.floor(wIdeal);
  if (wl % 2 === 0) {
    wl--;
  }
  const wu = wl + 2;
  const mIdeal = (12 * sigma * sigma - n * wl * wl - 4 * n * wl - 3 * n) / (-4 * wl - 4);
  const m = Math.round(mIdeal);
  let d = img.d;
  for (let i = 0; i < n; i++) {
    const size = i < m ? wl : wu;
    d = boxPass(d, img.w, img.h, Math.floor(size / 2));
  }
  return new Img(img.w, img.h, d);
}

function inLinear(img: Img, tf: number, f: (i: Img) => Img): Img {
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    d[i] = tfDecode(d[i], tf);
    d[i + 1] = tfDecode(d[i + 1], tf);
    d[i + 2] = tfDecode(d[i + 2], tf);
  }
  const r = f(img);
  const o = r.d;
  for (let i = 0; i < o.length; i += 4) {
    o[i] = tfEncode(o[i], tf);
    o[i + 1] = tfEncode(o[i + 1], tf);
    o[i + 2] = tfEncode(o[i + 2], tf);
  }
  return r;
}

// JH BoxBlurFilter(radius, radius, 3) with a fractional radius: the integer part as boxes plus a blend
function jhBox3(img: Img, radius: number): Img {
  const ri = Math.floor(radius);
  const frac = radius - ri;
  let d = img.d;
  for (let i = 0; i < 3; i++) {
    const a = boxPass(d, img.w, img.h, ri);
    if (frac > 0) {
      const b = boxPass(d, img.w, img.h, ri + 1);
      for (let k = 0; k < a.length; k++) {
        a[k] = a[k] + (b[k] - a[k]) * frac;
      }
    }
    d = a;
  }
  return new Img(img.w, img.h, d);
}

// ------------------------------------------------------------------------------------------ JH

// SmartBlurFilter: a gaussian whose taps differing more than `threshold` from the centre use the centre instead
function smartBlur(img: Img, radius: number, threshold: number): Img {
  const r = Math.ceil(radius);
  if (r < 1) {
    return img;
  }
  const kernel = new Float32Array(2 * r + 1);
  const sigma = radius / 3;
  const sigma22 = 2 * sigma * sigma;
  let total = 0;
  for (let k = -r; k <= r; k++) {
    kernel[k + r] = k * k > radius * radius ? 0 : Math.exp(-k * k / sigma22);
    total += kernel[k + r];
  }
  for (let k = 0; k <= 2 * r; k++) {
    kernel[k] /= total;
  }
  const t = threshold / 255;
  const pass = (src: Float32Array, w: number, h: number): Float32Array => {
    const dst = new Float32Array(src.length);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const ci = (y * w + x) * 4;
        const o = (x * h + y) * 4;
        for (let c = 0; c < 4; c++) {
          const v1 = src[ci + c];
          let s = 0;
          for (let k = -r; k <= r; k++) {
            const f = kernel[k + r];
            if (f === 0) {
              continue;
            }
            let ix = x + k;
            if (ix < 0 || ix >= w) {
              ix = x;
            }
            const v2 = src[(y * w + ix) * 4 + c];
            const dd = v1 - v2;
            s += f * (dd >= -t && dd <= t ? v2 : v1);
          }
          dst[o + c] = s;
        }
      }
    }
    return dst;
  };
  const a = pass(img.d, img.w, img.h);
  return new Img(img.w, img.h, pass(a, img.h, img.w));
}

// ChromeFilter: LightFilter (bumps from the image, constant grey material, one distant light) + a sine transfer
function chrome(img: Img, amount: number, exposure: number, scale: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const lum = new Img(w, h);
  for (let i = 0; i < d.length; i += 4) {
    const l = (d[i] + d[i + 1] + d[i + 2]) / 3;
    lum.d[i] = l;
    lum.d[i + 1] = l;
    lum.d[i + 2] = l;
    lum.d[i + 3] = 1;
  }
  const bump = gaussBoxes(lum, 5 * scale / 2).d;
  // the default light: azimuth 270, elevation 30 degrees
  const az = 270 * Math.PI / 180;
  const el = 30 * Math.PI / 180;
  const lx = Math.cos(az) * Math.cos(el);
  const ly = Math.sin(az) * Math.cos(el);
  const lz = Math.sin(el);
  const transfer = (v: number): number => {
    const x = v + amount * Math.sin(v * 2 * Math.PI);
    return 1 - Math.exp(-x * exposure);
  };
  const lut = new Float32Array(256);
  for (let i = 0; i < 256; i++) {
    lut[i] = c01(transfer(i / 255));
  }
  const H = (x: number, y: number): number => {
    const xx = x < 0 ? 0 : (x >= w ? w - 1 : x);
    const yy = y < 0 ? 0 : (y >= h ? h - 1 : y);
    return bump[(yy * w + xx) * 4];
  };
  const out = new Img(w, h);
  const base = 0x88 / 255;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const nx = -(H(x + 1, y) - H(x - 1, y)) * 6;
      const ny = -(H(x, y + 1) - H(x, y - 1)) * 6;
      const nz = 1;
      const len = Math.sqrt(nx * nx + ny * ny + nz * nz);
      const ndl = Math.max(0, (nx * lx + ny * ly + nz * lz) / len);
      // Phong: ambient 0.5, diffuse, a white highlight (shininess 3)
      const rz = 2 * ndl * (nz / len) - lz;
      const spec = Math.pow(Math.max(0, rz), 3);
      const v = c01(base * (0.5 + ndl) + spec * 0.5);
      const o = (y * w + x) * 4;
      const t = lut[to8(v)];
      out.d[o] = t;
      out.d[o + 1] = t;
      out.d[o + 2] = t;
      out.d[o + 3] = d[o + 3];
    }
  }
  return out;
}

// FeedbackFilter: three copies drawn over the image, each transformed once more around the centre
function feedback(img: Img, v: number[], scale: number): Img {
  const w = img.w;
  const h = img.h;
  const cx = w * 0.5;
  const cy = h * 0.5;
  const distance = (v[0] ?? 10) * scale;
  const angle = (v[1] ?? 0) * Math.PI / 180;
  const rotation = (v[2] ?? 3) * Math.PI / 180;
  const zoomS = Math.exp(v[3] ?? 0.05);
  const tx = distance * Math.cos(angle);
  const ty = -distance * Math.sin(angle);
  const out = new Img(w, h, img.d.slice());
  // M = T(cx + tx, cy + ty) S R T(-cx, -cy), accumulated
  let a = 1;
  let b = 0;
  let c = 0;
  let dd = 1;
  let e = 0;
  let f = 0;
  const cs = Math.cos(rotation) * zoomS;
  const sn = Math.sin(rotation) * zoomS;
  for (let it = 0; it < 3; it++) {
    // step: p -> (cs * (x - cx) - sn * (y - cy) + cx + tx, sn * (x - cx) + cs * (y - cy) + cy + ty)
    const sa = cs;
    const sb = sn;
    const sc = -sn;
    const sd = cs;
    const se = -cs * cx + sn * cy + cx + tx;
    const sf = -sn * cx - cs * cy + cy + ty;
    // total = total * step
    const na = a * sa + c * sb;
    const nb = b * sa + dd * sb;
    const nc = a * sc + c * sd;
    const nd = b * sc + dd * sd;
    const ne = a * se + c * sf + e;
    const nf = b * se + dd * sf + f;
    a = na;
    b = nb;
    c = nc;
    dd = nd;
    e = ne;
    f = nf;
    const det = a * dd - b * c;
    if (Math.abs(det) < 1e-9) {
      continue;
    }
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const px = x - e;
        const py = y - f;
        const sx = (dd * px - c * py) / det;
        const sy = (-b * px + a * py) / det;
        const ix = Math.floor(sx);
        const iy = Math.floor(sy);
        if (ix < 0 || iy < 0 || ix >= w || iy >= h) {
          continue;
        }
        const s = (iy * w + ix) * 4;
        const o = (y * w + x) * 4;
        const al = img.d[s + 3];
        for (let k = 0; k < 3; k++) {
          out.d[o + k] = img.d[s + k] * al + out.d[o + k] * (1 - al);
        }
        out.d[o + 3] = al + out.d[o + 3] * (1 - al);
      }
    }
  }
  return out;
}

function reduceNoise(img: Img, despeckle: boolean): Img {
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Img(w, h);
  const at = (x: number, y: number, c: number): number => {
    const xx = x < 0 ? 0 : (x >= w ? w - 1 : x);
    const yy = y < 0 ? 0 : (y >= h ? h - 1 : y);
    return to8(src[(yy * w + xx) * 4 + c]);
  };
  const ps = (c: number, v1: number, v2: number): number => {
    if (c < v1) {
      c++;
    }
    if (c < v2) {
      c++;
    }
    if (c > v1) {
      c--;
    }
    if (c > v2) {
      c--;
    }
    return c;
  };
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        const center = at(x, y, c);
        let res = center;
        if (despeckle) {
          res = ps(res, at(x - 1, y, c), at(x + 1, y, c));
          res = ps(res, at(x, y - 1, c), at(x, y + 1, c));
          res = ps(res, at(x - 1, y - 1, c), at(x + 1, y + 1, c));
          res = ps(res, at(x + 1, y - 1, c), at(x - 1, y + 1, c));
        } else {
          let mn = 999;
          let mx = -1;
          for (let j = -1; j <= 1; j++) {
            for (let i = -1; i <= 1; i++) {
              if (i === 0 && j === 0) {
                continue;
              }
              const v = at(x + i, y + j, c);
              mn = Math.min(mn, v);
              mx = Math.max(mx, v);
            }
          }
          if (center < mn) {
            res = mn;
          } else if (center > mx) {
            res = mx;
          }
        }
        out.d[o + c] = res / 255;
      }
      out.d[o + 3] = src[o + 3];
    }
  }
  return out;
}

function dog(img: Img, r1: number, r2: number): Img {
  const a = jhBox3(new Img(img.w, img.h, img.d.slice()), r1);
  const b = jhBox3(new Img(img.w, img.h, img.d.slice()), r2);
  const out = new Img(img.w, img.h);
  let max = 0;
  for (let i = 0; i < out.d.length; i += 4) {
    for (let c = 0; c < 3; c++) {
      const v = Math.max(0, b.d[i + c] - a.d[i + c]);
      out.d[i + c] = v;
      max = Math.max(max, v);
    }
    out.d[i + 3] = b.d[i + 3];
  }
  if (r1 !== r2 && max > 0) {
    for (let i = 0; i < out.d.length; i += 4) {
      for (let c = 0; c < 3; c++) {
        out.d[i + c] = out.d[i + c] / max;
      }
    }
  }
  return out;
}

function rays(img: Img, opacity: number, threshold: number, strength: number): Img {
  const d = img.d;
  const t3 = Math.trunc(threshold * 3 * 255);
  for (let i = 0; i < d.length; i += 4) {
    const l = to8(d[i]) + to8(d[i + 1]) + to8(d[i + 2]);
    let ray = 0;
    if (l >= t3) {
      ray = Math.min(255, Math.trunc(Math.trunc(l / 3) * strength)) / 255;
    }
    const add = ray * opacity * d[i + 3];
    d[i] = c01(d[i] + add);
    d[i + 1] = c01(d[i + 1] + add);
    d[i + 2] = c01(d[i + 2] + add);
  }
  return img;
}

// SphereFilter (refraction through a sphere of the given radius around the centre)
function sphereLens(img: Img, v: number[]): Img {
  const w = img.w;
  const h = img.h;
  const ri = Math.max(1, v[0] ?? 2.5);
  const radius = Math.max(1, (v[1] ?? 0.5) * (Math.max(w, h) / 2));
  const icx = w * (v[2] ?? 0.5);
  const icy = h * (v[3] ?? 0.5);
  const a = radius;
  const b = radius;
  const a2 = a * a;
  const b2 = b * b;
  const rr = 1 / ri;
  const out = new Img(w, h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const dx = x - icx;
      const dy = y - icy;
      const x2 = dx * dx;
      const y2 = dy * dy;
      let sx = x;
      let sy = y;
      if (y2 < b2 - (b2 * x2) / a2) {
        const z = Math.sqrt((1 - x2 / a2 - y2 / b2) * (a * b));
        const z2 = z * z;
        const xAngle = Math.acos(dx / Math.sqrt(x2 + z2));
        let angle1 = Math.PI / 2 - xAngle;
        let angle2 = Math.asin(Math.sin(angle1) * rr);
        angle2 = Math.PI / 2 - xAngle - angle2;
        sx = x - Math.tan(angle2) * z;
        const yAngle = Math.acos(dy / Math.sqrt(y2 + z2));
        angle1 = Math.PI / 2 - yAngle;
        angle2 = Math.asin(Math.sin(angle1) * rr);
        angle2 = Math.PI / 2 - yAngle - angle2;
        sy = y - Math.tan(angle2) * z;
      }
      const ix = Math.min(w - 1, Math.max(0, Math.round(sx)));
      const iy = Math.min(h - 1, Math.max(0, Math.round(sy)));
      const s = (iy * w + ix) * 4;
      const o = (y * w + x) * 4;
      out.d[o] = img.d[s];
      out.d[o + 1] = img.d[s + 1];
      out.d[o + 2] = img.d[s + 2];
      out.d[o + 3] = img.d[s + 3];
    }
  }
  return out;
}

// ------------------------------------------------------------------------------------------ GPUImage

function cga(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  const cols: number[][] = [[0, 0, 0], [1, 1, 1], [85 / 255, 1, 1], [1, 85 / 255, 1]];
  for (let y = 0; y < h; y++) {
    const ty = (y + 0.5) / h;
    const sy = Math.min(h - 1, Math.floor((ty - ty % (1 / 320)) * h));
    for (let x = 0; x < w; x++) {
      const tx = (x + 0.5) / w;
      const sx = Math.min(w - 1, Math.floor((tx - tx % (1 / 200)) * w));
      const s = (sy * w + sx) * 4;
      let best = 0;
      let bd = Infinity;
      for (let k = 0; k < 4; k++) {
        const dr = d[s] - cols[k][0];
        const dg = d[s + 1] - cols[k][1];
        const db = d[s + 2] - cols[k][2];
        const da = d[s + 3] - 1;
        const dist = dr * dr + dg * dg + db * db + da * da;
        if (dist < bd) {
          bd = dist;
          best = k;
        }
      }
      const o = (y * w + x) * 4;
      out.d[o] = cols[best][0];
      out.d[o + 1] = cols[best][1];
      out.d[o + 2] = cols[best][2];
      out.d[o + 3] = 1;
    }
  }
  return out;
}

function nonMaxSuppression(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  const R = (x: number, y: number): number => {
    const xx = Math.min(w - 1, Math.max(0, Math.round(x)));
    const yy = Math.min(h - 1, Math.max(0, Math.round(y)));
    return d[(yy * w + xx) * 4];
  };
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const gx = d[i + 1] * 2 - 1;
      const gy = d[i + 2] * 2 - 1;
      const cur = d[i];
      const first = R(x + gx, y + gy);
      const second = R(x - gx, y - gy);
      let m = (cur >= first ? 1 : 0) * (cur >= second ? 1 : 0);
      const t = c01((cur - 0.1) / 0.3);
      m *= t * t * (3 - 2 * t);
      out.d[i] = m;
      out.d[i + 1] = m;
      out.d[i + 2] = m;
      out.d[i + 3] = 1;
    }
  }
  return out;
}

function weakPixel(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  const R = (x: number, y: number): number => {
    const xx = Math.min(w - 1, Math.max(0, x));
    const yy = Math.min(h - 1, Math.max(0, y));
    return d[(yy * w + xx) * 4];
  };
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let sum = 0;
      for (let j = -1; j <= 1; j++) {
        for (let i = -1; i <= 1; i++) {
          sum += R(x + i, y + j);
        }
      }
      const v = (sum >= 1.5 ? 1 : 0) * (R(x, y) >= 0.01 ? 1 : 0);
      const o = (y * w + x) * 4;
      out.d[o] = v;
      out.d[o + 1] = v;
      out.d[o + 2] = v;
      out.d[o + 3] = 1;
    }
  }
  return out;
}

// GPUImageSmoothToonFilter: a gaussian (blur size) then the toon pass (Sobel edges black, quantised colours)
function smoothToon(img: Img, blurSize: number, threshold: number, levels: number, scale: number): Img {
  const b = gaussBoxes(img, Math.max(0, blurSize * 2 * scale));
  const w = img.w;
  const h = img.h;
  const d = b.d;
  const out = new Img(w, h);
  const L = (x: number, y: number): number => {
    const xx = Math.min(w - 1, Math.max(0, x));
    const yy = Math.min(h - 1, Math.max(0, y));
    const i = (yy * w + xx) * 4;
    return d[i] * 0.2125 + d[i + 1] * 0.7154 + d[i + 2] * 0.0721;
  };
  const q = Math.max(1, levels);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const tl = L(x - 1, y - 1);
      const t = L(x, y - 1);
      const tr = L(x + 1, y - 1);
      const l = L(x - 1, y);
      const r = L(x + 1, y);
      const bl = L(x - 1, y + 1);
      const bo = L(x, y + 1);
      const br = L(x + 1, y + 1);
      const hz = -tl - 2 * t - tr + bl + 2 * bo + br;
      const vt = -bl - 2 * l - tl + br + 2 * r + tr;
      const mag = Math.sqrt(hz * hz + vt * vt);
      const thr = mag > threshold ? 0 : 1;
      const o = (y * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        out.d[o + c] = (Math.floor(d[o + c] * q + 0.5) / q) * thr;
      }
      out.d[o + 3] = img.d[o + 3];
    }
  }
  return out;
}

// ------------------------------------------------------------------------------------------ tone mapping

function toneMap(img: Img, f: (r: number, g: number, b: number, o: number[]) => void): Img {
  const d = img.d;
  const o: number[] = [0, 0, 0];
  for (let i = 0; i < d.length; i += 4) {
    f(tfDecode(d[i], 0), tfDecode(d[i + 1], 0), tfDecode(d[i + 2], 0), o);
    d[i] = tfEncode(o[0], 0);
    d[i + 1] = tfEncode(o[1], 0);
    d[i + 2] = tfEncode(o[2], 0);
  }
  return img;
}

// Uchimura's GT operator (P 1, a 1, m 0.22, l 0.4, c 1.33, b 0)
function uchimura(x: number): number {
  const P = 1;
  const a = 1;
  const m = 0.22;
  const l = 0.4;
  const c = 1.33;
  const b = 0;
  const l0 = ((P - m) * l) / a;
  const S0 = m + l0;
  const S1 = m + a * l0;
  const C2 = (a * P) / (P - S1);
  const CP = -C2 / P;
  const w0 = 1 - (x < 0 ? 0 : (x > m ? 1 : (x / m) * (x / m) * (3 - 2 * (x / m))));
  const w2 = x < m + l0 ? 0 : 1;
  const w1 = 1 - w0 - w2;
  const T = m * Math.pow(Math.max(0, x / m), c) + b;
  const S = P - (P - S1) * Math.exp(CP * (x - S0));
  const L = m + a * (x - m);
  return T * w0 + L * w1 + S * w2;
}

// ------------------------------------------------------------------------------------------ dispatcher

export function applyMore2(img: Img, id: string, v: number[], scale: number): Img | undefined {
  switch (id) {
    case 'AdaptiveBlur':
      return smartBlur(img, Math.round(v[0] ?? 15) * scale, Math.round(v[1] ?? 35));
    case 'ColorMask': {
      const m = (v[0] ?? 0xFF00FFFF) >>> 0;
      const mr = ((m >>> 16) & 0xff) / 255;
      const mg = ((m >>> 8) & 0xff) / 255;
      const mb = (m & 0xff) / 255;
      const ma = ((m >>> 24) & 0xff) / 255;
      const d = img.d;
      for (let i = 0; i < d.length; i += 4) {
        // rgb & mask: exact for 0x00 / 0xFF channels, a scale for the others
        d[i] *= mr;
        d[i + 1] *= mg;
        d[i + 2] *= mb;
        d[i + 3] *= ma;
      }
      return img;
    }
    case 'Chrome':
      return chrome(img, v[0] ?? 0.5, v[1] ?? 1, scale);
    case 'Feedback':
      return feedback(img, v, scale);
    case 'JavaLookAndFeel': {
      const d = img.d;
      const g = 0x99 / 255;
      for (let y = 0; y < img.h; y++) {
        for (let x = 0; x < img.w; x++) {
          if ((x & 1) === (y & 1)) {
            continue;
          }
          const i = (y * img.w + x) * 4;
          d[i] = g + 0.25 * (d[i] - g);
          d[i + 1] = g + 0.25 * (d[i + 1] - g);
          d[i + 2] = g + 0.25 * (d[i + 2] - g);
          d[i + 3] = 1 + 0.25 * (d[i + 3] - 1);
        }
      }
      return img;
    }
    case 'ReduceNoise':
      return reduceNoise(img, false);
    case 'Despeckle':
      return reduceNoise(img, true);
    case 'DoG':
      return dog(img, (v[0] ?? 1) * scale, (v[1] ?? 2) * scale);
    case 'SimpleSolarize': {
      const d = img.d;
      for (let i = 0; i < d.length; i += 4) {
        for (let c = 0; c < 3; c++) {
          const x = d[i + c];
          d[i + c] = x > 0.5 ? 2 * (x - 0.5) : 2 * (0.5 - x);
        }
      }
      return img;
    }
    case 'Rays':
      return rays(img, v[0] ?? 0.75, v[1] ?? 0.25, v[2] ?? 1);
    case 'Glow': {
      const blur = gaussBoxes(new Img(img.w, img.h, img.d.slice()), 2 * scale / 3 + 0.5);
      const a = 4 * (v[0] ?? 0.5);
      const d = img.d;
      for (let i = 0; i < d.length; i += 4) {
        d[i] = c01(d[i] + a * blur.d[i]);
        d[i + 1] = c01(d[i + 1] + a * blur.d[i + 1]);
        d[i + 2] = c01(d[i + 2] + a * blur.d[i + 2]);
      }
      return img;
    }
    case 'SphereLensDistortion':
      return sphereLens(img, v);
    case 'CGAColorSpace':
      return cga(img);
    case 'NonMaximumSuppression':
      return nonMaxSuppression(img);
    case 'WeakPixel':
      return weakPixel(img);
    case 'SmoothToon':
      return smoothToon(img, v[0] ?? 0.5, v[1] ?? 0.2, v[2] ?? 10, scale);
    case 'GaussianBoxBlur':
      return gaussBoxes(img, (v[0] ?? 10) * scale);
    case 'FastGaussianBlur2D':
    case 'FastGaussianBlur3D':
    case 'FastGaussianBlur4D':
      return gaussBoxes(img, Math.max(1, Math.round(v[0] ?? 10)) * scale / 2);
    case 'NativeStackBlur':
      return gaussBoxes(img, Math.max(1, Math.trunc(v[0] ?? 25)) * scale / 2);
    case 'LinearBoxBlur': {
      const r = Math.max(1, Math.round((v[0] ?? 10) * scale));
      return inLinear(img, Math.round(v[1] ?? 0),
        (i: Img) => new Img(i.w, i.h, boxPass(i.d, i.w, i.h, r)));
    }
    case 'LinearTentBlur': {
      const r = Math.max(1, Math.round((v[0] ?? 11) * scale / 2));
      return inLinear(img, Math.round(v[1] ?? 0),
        (i: Img) => new Img(i.w, i.h, boxPass(boxPass(i.d, i.w, i.h, r), i.w, i.h, r)));
    }
    case 'LinearStackBlur': {
      const r = Math.max(1, Math.round((v[0] ?? 10) * scale));
      return inLinear(img, Math.round(v[1] ?? 0), (i: Img) => gaussBoxes(i, r / 2));
    }
    case 'Uchimura': {
      const e = v[0] ?? 1;
      return toneMap(img, (r: number, g: number, b: number, o: number[]) => {
        o[0] = uchimura(r * e);
        o[1] = uchimura(g * e);
        o[2] = uchimura(b * e);
      });
    }
    case 'Aldridge': {
      const e = v[0] ?? 1;
      const cut = v[1] ?? 0.025;
      const d = img.d;
      for (let i = 0; i < d.length; i += 4) {
        for (let c = 0; c < 3; c++) {
          const x = Math.max(0, tfDecode(d[i + c], 0) * e - cut);
          d[i + c] = c01((x * (6.2 * x + 0.5)) / (x * (6.2 * x + 1.7) + 0.06));
        }
      }
      return img;
    }
    case 'Drago': {
      const e = v[0] ?? 1;
      const lmax = Math.max(0.01, (v[1] ?? 250) / 100);
      const bias = Math.log(0.85) / Math.log(0.5);
      const denom = Math.log10(lmax + 1);
      return toneMap(img, (r: number, g: number, b: number, o: number[]) => {
        const lr = r * e;
        const lg = g * e;
        const lb = b * e;
        const L = 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
        if (L <= 0) {
          o[0] = 0;
          o[1] = 0;
          o[2] = 0;
          return;
        }
        const ld = (Math.log(L + 1) / Math.log(2 + 8 * Math.pow(L / lmax, bias))) / denom;
        const k = ld / L;
        o[0] = lr * k;
        o[1] = lg * k;
        o[2] = lb * k;
      });
    }
    default:
      return undefined;
  }
}
