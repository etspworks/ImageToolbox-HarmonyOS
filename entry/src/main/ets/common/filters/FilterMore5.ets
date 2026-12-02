// Filter catalogue, batch 5: ports of the source's own compositions (GradientMapFilter, BorderFrameFilter,
// RemoveColorFilter = ReplaceColor to transparent, OldTvFilter = Grain + Haze + Monochrome, ColorAnomalyFilter =
// Aldridge(0.5, value)) and rebuilds of the opencv-tools ones (expand, auto crop, deskew, red eyes, moire, image
// forensics, seam-carving distortion), JH LightFilter and the adaptive histogram equalisations (CLAHE kernels).
import native from 'libitbnative.so';
import { applyFilter, Img, linearBlur } from './FilterKernels';
import { applyExtra } from './FilterExtra';
import { applyMore2 } from './FilterMore2';

function c01(v: number): number {
  return v < 0 ? 0 : (v > 1 ? 1 : v);
}

function lum(d: Float32Array, i: number): number {
  return d[i] * 0.299 + d[i + 1] * 0.587 + d[i + 2] * 0.114;
}

function gradientMap(img: Img, colors: number[]): Img {
  if (colors.length < 256) {
    return img;
  }
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const r = Math.round(c01(d[i]) * 255);
    const g = Math.round(c01(d[i + 1]) * 255);
    const b = Math.round(c01(d[i + 2]) * 255);
    const c = colors[(r * 77 + g * 150 + b * 29) >>> 8] >>> 0;
    d[i] = ((c >>> 16) & 0xff) / 255;
    d[i + 1] = ((c >>> 8) & 0xff) / 255;
    d[i + 2] = (c & 0xff) / 255;
  }
  return img;
}

function pad(img: Img, left: number, top: number, right: number, bottom: number,
  fillPx: (x: number, y: number, o: Float32Array, i: number) => void): Img {
  const w = img.w + left + right;
  const h = img.h + top + bottom;
  const out = new Img(w, h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      const sx = x - left;
      const sy = y - top;
      if (sx >= 0 && sy >= 0 && sx < img.w && sy < img.h) {
        const s = (sy * img.w + sx) * 4;
        out.d[o] = img.d[s];
        out.d[o + 1] = img.d[s + 1];
        out.d[o + 2] = img.d[s + 2];
        out.d[o + 3] = img.d[s + 3];
      } else {
        fillPx(sx, sy, out.d, o);
      }
    }
  }
  return out;
}

function borderFrame(img: Img, hz: number, vt: number, color: number): Img {
  const a = ((color >>> 24) & 0xff) / 255;
  const r = ((color >>> 16) & 0xff) / 255;
  const g = ((color >>> 8) & 0xff) / 255;
  const b = (color & 0xff) / 255;
  return pad(img, hz, vt, hz, vt, (x: number, y: number, o: Float32Array, i: number) => {
    o[i] = r;
    o[i + 1] = g;
    o[i + 2] = b;
    o[i + 3] = a;
  });
}

// ImageExpander: the image extended on each side; the new area continues the edges (mirrored), softened
function expandImage(img: Img, top: number, start: number, end: number, bottom: number): Img {
  const w = img.w;
  const h = img.h;
  const reflect = (v: number, n: number): number => {
    if (n === 1) {
      return 0;
    }
    const p = 2 * n - 2;
    let m = ((v % p) + p) % p;
    if (m >= n) {
      m = p - m;
    }
    return m;
  };
  const out = pad(img, start, top, end, bottom, (x: number, y: number, o: Float32Array, i: number) => {
    const s = (reflect(y, h) * w + reflect(x, w)) * 4;
    o[i] = img.d[s];
    o[i + 1] = img.d[s + 1];
    o[i + 2] = img.d[s + 2];
    o[i + 3] = img.d[s + 3];
  });
  const blurred = linearBlur(new Img(out.w, out.h, out.d.slice()), 12, 6, 3, 0);
  for (let y = 0; y < out.h; y++) {
    for (let x = 0; x < out.w; x++) {
      const sx = x - start;
      const sy = y - top;
      if (sx >= 0 && sy >= 0 && sx < w && sy < h) {
        continue;
      }
      const o = (y * out.w + x) * 4;
      for (let c = 0; c < 4; c++) {
        out.d[o + c] = blurred.d[o + c];
      }
    }
  }
  return out;
}

// JH LightFilter (bumps from the image brightness, the image colours, one distant light)
function lightEffects(img: Img, bumpHeight: number, softness: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const hm = new Img(w, h);
  for (let i = 0; i < d.length; i += 4) {
    const l = (d[i] + d[i + 1] + d[i + 2]) / 3;
    hm.d[i] = l;
    hm.d[i + 1] = l;
    hm.d[i + 2] = l;
    hm.d[i + 3] = 1;
  }
  const bump = softness > 0 ? linearBlur(hm, Math.ceil(softness), softness / 2, 0, 2).d : hm.d;
  const az = 270 * Math.PI / 180;
  const el = 30 * Math.PI / 180;
  const lx = Math.cos(az) * Math.cos(el);
  const ly = Math.sin(az) * Math.cos(el);
  const lz = Math.sin(el);
  const H = (x: number, y: number): number => bump[(Math.min(h - 1, Math.max(0, y)) * w +
    Math.min(w - 1, Math.max(0, x))) * 4];
  const out = new Img(w, h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const nx = -(H(x + 1, y) - H(x - 1, y)) * bumpHeight * 6;
      const ny = -(H(x, y + 1) - H(x, y - 1)) * bumpHeight * 6;
      const len = Math.sqrt(nx * nx + ny * ny + 1);
      const ndl = Math.max(0, (nx * lx + ny * ly + lz) / len);
      const rz = 2 * ndl / len - lz;
      const spec = Math.pow(Math.max(0, rz), 3) * 0.5;
      const o = (y * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        out.d[o + c] = c01(d[o + c] * (0.5 + ndl) + spec);
      }
      out.d[o + 3] = d[o + 3];
    }
  }
  return out;
}

// AutoCropper: the borders whose colour stays within the tolerance of the corner colour are cut off
function autoCrop(img: Img, tolerance: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const t = tolerance / 100 + 0.02;
  const ref = [d[0], d[1], d[2], d[3]];
  const same = (i: number): boolean => Math.abs(d[i] - ref[0]) <= t && Math.abs(d[i + 1] - ref[1]) <= t &&
    Math.abs(d[i + 2] - ref[2]) <= t && Math.abs(d[i + 3] - ref[3]) <= t;
  let top = 0;
  let bottom = h - 1;
  let left = 0;
  let right = w - 1;
  const row = (y: number): boolean => {
    for (let x = 0; x < w; x++) {
      if (!same((y * w + x) * 4)) {
        return false;
      }
    }
    return true;
  };
  const col = (x: number): boolean => {
    for (let y = top; y <= bottom; y++) {
      if (!same((y * w + x) * 4)) {
        return false;
      }
    }
    return true;
  };
  while (top < bottom && row(top)) {
    top++;
  }
  while (bottom > top && row(bottom)) {
    bottom--;
  }
  while (left < right && col(left)) {
    left++;
  }
  while (right > left && col(right)) {
    right--;
  }
  if (left === 0 && top === 0 && right === w - 1 && bottom === h - 1) {
    return img;
  }
  const nw = right - left + 1;
  const nh = bottom - top + 1;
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

function rotate(img: Img, angle: number, crop: boolean): Img {
  const w = img.w;
  const h = img.h;
  const cs = Math.cos(angle);
  const sn = Math.sin(angle);
  let ow = w;
  let oh = h;
  if (!crop) {
    ow = Math.ceil(Math.abs(w * cs) + Math.abs(h * sn));
    oh = Math.ceil(Math.abs(w * sn) + Math.abs(h * cs));
  } else {
    // the largest axis-aligned rectangle inside the rotated image (same aspect)
    const k = 1 / (Math.abs(cs) + Math.abs(sn) * Math.max(w / h, h / w));
    ow = Math.max(1, Math.floor(w * k));
    oh = Math.max(1, Math.floor(h * k));
  }
  const out = new Img(ow, oh);
  for (let y = 0; y < oh; y++) {
    for (let x = 0; x < ow; x++) {
      const dx = x + 0.5 - ow / 2;
      const dy = y + 0.5 - oh / 2;
      const sx = Math.floor(cs * dx + sn * dy + w / 2);
      const sy = Math.floor(-sn * dx + cs * dy + h / 2);
      if (sx < 0 || sy < 0 || sx >= w || sy >= h) {
        continue;
      }
      const s = (sy * w + sx) * 4;
      const o = (y * ow + x) * 4;
      out.d[o] = img.d[s];
      out.d[o + 1] = img.d[s + 1];
      out.d[o + 2] = img.d[s + 2];
      out.d[o + 3] = img.d[s + 3];
    }
  }
  return out;
}

// AutoStraighten: the skew angle (within +-max degrees) whose row projection of the edge map is the sharpest
function deskew(img: Img, maxDeg: number, crop: boolean): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const step = Math.max(1, Math.floor(Math.max(w, h) / 400));
  const pts: number[] = [];
  for (let y = 1; y < h - 1; y += step) {
    for (let x = 1; x < w - 1; x += step) {
      const g = Math.abs(lum(d, (y * w + x + 1) * 4) - lum(d, (y * w + x - 1) * 4)) +
        Math.abs(lum(d, ((y + 1) * w + x) * 4) - lum(d, ((y - 1) * w + x) * 4));
      if (g > 0.25) {
        pts.push(x, y);
      }
    }
  }
  if (pts.length < 40 || maxDeg <= 0) {
    return img;
  }
  let best = 0;
  let bestScore = -1;
  const bins = new Float64Array(Math.ceil(Math.hypot(w, h)) + 2);
  for (let a10 = -Math.round(maxDeg * 4); a10 <= Math.round(maxDeg * 4); a10++) {
    const a = a10 / 4 * Math.PI / 180;
    const cs = Math.cos(a);
    const sn = Math.sin(a);
    bins.fill(0);
    for (let k = 0; k < pts.length; k += 2) {
      const r = Math.round(-pts[k] * sn + pts[k + 1] * cs + w);
      if (r >= 0 && r < bins.length) {
        bins[r]++;
      }
    }
    let score = 0;
    for (let k = 0; k < bins.length; k++) {
      score += bins[k] * bins[k];
    }
    if (score > bestScore) {
      bestScore = score;
      best = a;
    }
  }
  return Math.abs(best) < 1e-4 ? img : rotate(img, best, crop);
}

function redEyes(img: Img, threshold: number): Img {
  const d = img.d;
  const t = threshold / 255;
  for (let i = 0; i < d.length; i += 4) {
    const r = d[i];
    const g = d[i + 1];
    const b = d[i + 2];
    const redness = r - (g + b) / 2;
    if (r > t && redness > 0.25 && r > g * 1.6 && r > b * 1.6) {
      d[i] = (g + b) / 2;
    }
  }
  return img;
}

function averageDistance(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      for (let c = 0; c < 3; c++) {
        let s = 0;
        let n = 0;
        for (let j = -1; j <= 1; j++) {
          for (let i = -1; i <= 1; i++) {
            if (i === 0 && j === 0) {
              continue;
            }
            const xx = Math.min(w - 1, Math.max(0, x + i));
            const yy = Math.min(h - 1, Math.max(0, y + j));
            s += d[(yy * w + xx) * 4 + c];
            n++;
          }
        }
        out.d[o + c] = c01(Math.abs(d[o + c] - s / n) * 8);
      }
      out.d[o + 3] = 1;
    }
  }
  return out;
}

function luminanceGradient(img: Img): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h);
  const L = (x: number, y: number): number => lum(d, (Math.min(h - 1, Math.max(0, y)) * w +
    Math.min(w - 1, Math.max(0, x))) * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const gx = L(x + 1, y) - L(x - 1, y);
      const gy = L(x, y + 1) - L(x, y - 1);
      const mag = c01(Math.sqrt(gx * gx + gy * gy) * 2);
      const ang = Math.atan2(gy, gx);
      const o = (y * w + x) * 4;
      // the direction as hue, the magnitude as brightness
      out.d[o] = c01(mag * (0.5 + 0.5 * Math.cos(ang)));
      out.d[o + 1] = c01(mag * (0.5 + 0.5 * Math.cos(ang - 2.094)));
      out.d[o + 2] = c01(mag * (0.5 + 0.5 * Math.cos(ang + 2.094)));
      out.d[o + 3] = 1;
    }
  }
  return out;
}

// copy-move detection: 8x8 blocks with the same quantised mean / gradients are marked (retain = how many of the
// most repeated groups stay marked)
function copyMove(img: Img, retain: number, q: number): Img {
  const w = img.w;
  const h = img.h;
  const d = img.d;
  const out = new Img(w, h, d.slice());
  const bs = 8;
  const levels = Math.max(4, Math.round(16 + q * 48));
  const groups = new Map<string, number[]>();
  for (let by = 0; by + bs <= h; by += bs / 2) {
    for (let bx = 0; bx + bs <= w; bx += bs / 2) {
      let m = 0;
      let gx = 0;
      let gy = 0;
      for (let y = 0; y < bs; y++) {
        for (let x = 0; x < bs; x++) {
          const v = lum(d, ((by + y) * w + bx + x) * 4);
          m += v;
          gx += x < bs / 2 ? -v : v;
          gy += y < bs / 2 ? -v : v;
        }
      }
      m /= bs * bs;
      if (Math.abs(gx) + Math.abs(gy) < 0.5) {
        continue;
      }
      const key = `${Math.round(m * levels)}:${Math.round(gx / 4)}:${Math.round(gy / 4)}`;
      const g = groups.get(key);
      if (g === undefined) {
        groups.set(key, [bx, by]);
      } else {
        g.push(bx, by);
      }
    }
  }
  const dup = Array.from(groups.values()).filter((g: number[]) => g.length >= 4)
    .sort((a: number[], b: number[]) => b.length - a.length).slice(0, Math.max(1, Math.round(retain)) * 8);
  for (const g of dup) {
    for (let k = 0; k < g.length; k += 2) {
      for (let y = g[k + 1]; y < g[k + 1] + bs; y++) {
        for (let x = g[k]; x < g[k] + bs; x++) {
          const o = (y * w + x) * 4;
          out.d[o] = c01(out.d[o] * 0.5 + 0.5);
          out.d[o + 1] *= 0.5;
          out.d[o + 2] *= 0.5;
        }
      }
    }
  }
  return out;
}

// SeamCarver.distort: carve the given percent of seams in both directions, then scale back to the size
function distortion(img: Img, percent: number): Img {
  const p = Math.max(0, Math.min(95, percent)) / 100;
  const tw = Math.max(1, Math.round(img.w * (1 - p)));
  const th = Math.max(1, Math.round(img.h * (1 - p)));
  let carved: Img = img;
  try {
    const src = img.d.buffer.slice(img.d.byteOffset, img.d.byteOffset + img.d.byteLength) as ArrayBuffer;
    const res = native.seamCarve(src, img.w, img.h, tw, th, undefined, false, false);
    if (res !== undefined && res.byteLength >= 8) {
      const dims = new Int32Array(res, 0, 2);
      carved = new Img(dims[0], dims[1], new Float32Array(res.slice(8)));
    }
  } catch (e) {
    return img;
  }
  const out = new Img(img.w, img.h);
  for (let y = 0; y < img.h; y++) {
    const sy = Math.min(carved.h - 1, Math.floor(y * carved.h / img.h));
    for (let x = 0; x < img.w; x++) {
      const sx = Math.min(carved.w - 1, Math.floor(x * carved.w / img.w));
      const s = (sy * carved.w + sx) * 4;
      const o = (y * img.w + x) * 4;
      out.d[o] = carved.d[s];
      out.d[o + 1] = carved.d[s + 1];
      out.d[o + 2] = carved.d[s + 2];
      out.d[o + 3] = carved.d[s + 3];
    }
  }
  return out;
}

export function applyMore5(img: Img, id: string, v: number[], scale: number): Img | undefined {
  switch (id) {
    case 'GradientMap':
      return gradientMap(img, v);
    case 'BorderFrame':
      return borderFrame(img, Math.round((v[0] ?? 20) * scale), Math.round((v[1] ?? 40) * scale),
        (v[2] ?? 0xFFFFFFFF) >>> 0);
    case 'RemoveColor':
      return applyExtra(img, 'ReplaceColor', [v[0] ?? 0, v[1] ?? 0xFF000000, 0], scale);
    case 'OldTv': {
      let r = applyFilter(img, 'Grain', [0.36], scale);
      r = applyFilter(r, 'Haze', [0, 0.3], scale);
      return applyFilter(r, 'Monochrome', [1, 0xFF1C3A00], scale);
    }
    case 'ColorAnomaly':
      return applyMore2(img, 'Aldridge', [0.5, v[0] ?? 0.56], scale);
    case 'ExpandImage':
      return expandImage(img, Math.round((v[0] ?? 64) * scale), Math.round((v[1] ?? 64) * scale),
        Math.round((v[2] ?? 64) * scale), Math.round((v[3] ?? 64) * scale));
    case 'LightEffects':
      return lightEffects(img, v[0] ?? 1, (v[1] ?? 5) * scale);
    case 'AutoCrop':
      return autoCrop(img, v[0] ?? 5);
    case 'Deskew':
      return deskew(img, v[0] ?? 15, (v[1] ?? 1) !== 0);
    case 'AutoPerspective':
      return deskew(img, 45, true);
    case 'AutoRemoveRedEyes':
      return redEyes(img, v[0] ?? 150);
    case 'Moire':
      return applyFilter(applyFilter(img, 'MedianBlur', [1], 1), 'GaussianBlur', [3, 1, 3], 1);
    case 'AverageDistance':
      return averageDistance(img);
    case 'LuminanceGradient':
      return luminanceGradient(img);
    case 'CopyMoveDetection':
      return copyMove(img, v[0] ?? 4, v[1] ?? 0);
    case 'Distortion':
      return distortion(img, v[0] ?? 50);
    case 'LinearFastGaussianBlurNext': {
      const r = Math.max(1, Math.round(v[0] ?? 10)) * scale;
      return linearBlur(img, Math.ceil(r), r / 2, Math.round(v[2] ?? 3), Math.round(v[1] ?? 0));
    }
    case 'EqualizeHistogramAdaptive':
      return applyFilter(img, 'Clahe', [0.5, v[0] ?? 3, v[1] ?? 3], scale);
    case 'EqualizeHistogramAdaptiveHSL':
      return applyFilter(img, 'ClaheHSL', [0.5, v[0] ?? 3, v[1] ?? 3, v[2] ?? 128], scale);
    case 'EqualizeHistogramAdaptiveHSV':
      return applyFilter(img, 'ClaheHSV', [0.5, v[0] ?? 3, v[1] ?? 3, v[2] ?? 128], scale);
    case 'EqualizeHistogramAdaptiveLAB':
      return applyFilter(img, 'ClaheLAB', [0.5, v[0] ?? 3, v[1] ?? 3, v[2] ?? 128], scale);
    case 'EqualizeHistogramAdaptiveLUV':
      return applyFilter(img, 'ClaheLUV', [0.5, v[0] ?? 3, v[1] ?? 3, v[2] ?? 128], scale);
    default:
      return undefined;
  }
}
