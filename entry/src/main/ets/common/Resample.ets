// Scale modes of ImageScaleMode (the source resamples with its native "aire"/pic-scale library). This is a
// separable convolution resampler with the same kernel family; the EWA (elliptical) and Jinc variants use their
// separable counterparts, the colour spaces other than Linear/sRGB/gamma curves use linear light.
import { image } from '@kit.ImageKit';
import { resampleInWorker } from './ResampleTask';

export class ScaleModeInfo {
  value: number;
  titleKey: string;

  constructor(value: number, titleKey: string) {
    this.value = value;
    this.titleKey = titleKey;
  }
}

// ImageScaleMode.entries order (simpleEntries + complexEntries) with ImageScaleMode values and title resources
export const SCALE_MODES: ScaleModeInfo[] = [
  new ScaleModeInfo(-3, 'basic'),
  new ScaleModeInfo(35, 'ewa_quadric'), new ScaleModeInfo(13, 'quadric'), new ScaleModeInfo(0, 'bilinear'),
  new ScaleModeInfo(1, 'nearest'), new ScaleModeInfo(2, 'cubic'), new ScaleModeInfo(3, 'mitchell'),
  new ScaleModeInfo(4, 'catmull'), new ScaleModeInfo(5, 'hermite'), new ScaleModeInfo(6, 'bspline'),
  new ScaleModeInfo(8, 'bicubic'), new ScaleModeInfo(24, 'box'), new ScaleModeInfo(26, 'lanczos2'),
  new ScaleModeInfo(27, 'lanczos3'), new ScaleModeInfo(28, 'lanczos4'), new ScaleModeInfo(29, 'lanczos2_jinc'),
  new ScaleModeInfo(30, 'lanczos3_jinc'), new ScaleModeInfo(31, 'lanczos4_jinc'), new ScaleModeInfo(9, 'hamming'),
  new ScaleModeInfo(10, 'hanning'), new ScaleModeInfo(32, 'ewa_hanning'), new ScaleModeInfo(33, 'ewa_robidoux'),
  new ScaleModeInfo(17, 'robidoux'), new ScaleModeInfo(18, 'robidoux_sharp'),
  new ScaleModeInfo(40, 'ewa_lanczos_sharp'), new ScaleModeInfo(41, 'ewa_lanczos_4_sharpest'),
  new ScaleModeInfo(42, 'ewa_lanczos_soft'), new ScaleModeInfo(36, 'ewa_robidoux_sharp'),
  new ScaleModeInfo(37, 'ewa_lanczos3_jinc'), new ScaleModeInfo(44, 'lagrange_2'), new ScaleModeInfo(45, 'lagrange_3'),
  new ScaleModeInfo(46, 'lanczos_6'), new ScaleModeInfo(47, 'lanczos_6_jinc'), new ScaleModeInfo(48, 'area'),
  new ScaleModeInfo(11, 'blackman'), new ScaleModeInfo(12, 'welch'), new ScaleModeInfo(14, 'gaussian'),
  new ScaleModeInfo(15, 'sphinx'), new ScaleModeInfo(16, 'bartlett'), new ScaleModeInfo(19, 'spline16'),
  new ScaleModeInfo(20, 'spline36'), new ScaleModeInfo(21, 'spline64'), new ScaleModeInfo(22, 'kaiser'),
  new ScaleModeInfo(23, 'bartlett_hann'), new ScaleModeInfo(25, 'bohman'), new ScaleModeInfo(34, 'ewa_blackman'),
  new ScaleModeInfo(38, 'ginseng'), new ScaleModeInfo(39, 'ewa_ginseng'), new ScaleModeInfo(43, 'haasn_soft'),
  new ScaleModeInfo(7, 'hann'), new ScaleModeInfo(49, 'magic_kernel'), new ScaleModeInfo(50, 'magic_kernel_sharp_2013'),
  new ScaleModeInfo(51, 'magic_kernel_sharp_2021'),
];

export function scaleModeTitleKey(value: number): string {
  const m = SCALE_MODES.find((s: ScaleModeInfo) => s.value === value);
  return m ? m.titleKey : '';
}

// ScaleColorSpace.entries titles
export const COLOR_SPACES: string[] = ['Linear', 'sRGB', 'F32 sRGB', 'XYZ', 'LAB', 'LUV', 'Sigmoidal', 'F32 Rec.709',
  'F32 Gamma 2.2', 'F32 Gamma 2.8', 'LCH', 'Oklab sRGB', 'Oklab Rec.709', 'Oklab Gamma 2.2', 'Oklab Gamma 2.8',
  'Jzazbz sRGB', 'Jzazbz Rec.709', 'Jzazbz Gamma 2.2', 'Jzazbz Gamma 2.8'];

class Kernel {
  radius: number;
  f: (x: number) => number;

  constructor(radius: number, f: (x: number) => number) {
    this.radius = radius;
    this.f = f;
  }
}

function sinc(x: number): number {
  if (x === 0) {
    return 1;
  }
  const px = Math.PI * x;
  return Math.sin(px) / px;
}

// Mitchell-Netravali family
function bc(b: number, c: number): Kernel {
  return new Kernel(2, (t: number) => {
    const x = Math.abs(t);
    if (x < 1) {
      return ((12 - 9 * b - 6 * c) * x * x * x + (-18 + 12 * b + 6 * c) * x * x + (6 - 2 * b)) / 6;
    }
    if (x < 2) {
      return ((-b - 6 * c) * x * x * x + (6 * b + 30 * c) * x * x + (-12 * b - 48 * c) * x + (8 * b + 24 * c)) / 6;
    }
    return 0;
  });
}

function windowed(radius: number, w: (x: number) => number): Kernel {
  return new Kernel(radius, (t: number) => {
    const x = Math.abs(t);
    return x < radius ? sinc(x) * w(x / radius) : 0;
  });
}

function besselI0(x: number): number {
  let sum = 1;
  let term = 1;
  for (let k = 1; k < 20; k++) {
    term *= (x / (2 * k)) * (x / (2 * k));
    sum += term;
  }
  return sum;
}

function lagrange(order: number): Kernel {
  const r = order / 2 + 0.5;
  return new Kernel(r, (t: number) => {
    const x = Math.abs(t);
    if (x >= r) {
      return 0;
    }
    const n = Math.floor(r * 2);
    const half = n / 2;
    let res = 1;
    for (let i = 0; i < n; i++) {
      const xi = i - half + 0.5 - (n % 2 === 0 ? 0 : 0.5);
      if (Math.abs(xi - 0) > 1e-9) {
        res *= (x - xi) / (0 - xi);
      }
    }
    return res;
  });
}

function kernelFor(mode: number): Kernel {
  switch (mode) {
    case 1:
      return new Kernel(0.5, (x: number) => Math.abs(x) <= 0.5 ? 1 : 0);
    case 24:
    case 48:
      return new Kernel(0.5, (x: number) => Math.abs(x) <= 0.5 ? 1 : 0);
    case 0:
      return new Kernel(1, (x: number) => Math.max(0, 1 - Math.abs(x)));
    case 2:
      return bc(0, 0.75);
    case 3:
      return bc(1 / 3, 1 / 3);
    case 4:
      return bc(0, 0.5);
    case 5:
      return bc(0, 0);
    case 6:
      return bc(1, 0);
    case 8:
      return bc(0, 0.5);
    case 17:
    case 33:
      return bc(0.37821575509399867, 0.31089212245300067);
    case 18:
    case 36:
      return bc(0.2620145123990142, 0.3689927438004929);
    case 13:
    case 35:
    case 49:
      return new Kernel(1.5, (t: number) => {
        const x = Math.abs(t);
        if (x <= 0.5) {
          return 0.75 - x * x;
        }
        return x <= 1.5 ? 0.5 * (x - 1.5) * (x - 1.5) : 0;
      });
    case 50:
    case 51:
      return new Kernel(2.5, (t: number) => {
        const x = Math.abs(t);
        if (x <= 0.5) {
          return 17 / 16 - 7 / 4 * x * x;
        }
        if (x <= 1.5) {
          return (1 - x) * (7 / 4 - x);
        }
        return x <= 2.5 ? -1 / 8 * (x - 2.5) * (x - 2.5) : 0;
      });
    case 26:
    case 29:
      return windowed(2, (x: number) => sinc(x));
    case 27:
    case 30:
    case 37:
    case 40:
    case 42:
      return windowed(3, (x: number) => sinc(x));
    case 28:
    case 31:
    case 41:
      return windowed(4, (x: number) => sinc(x));
    case 46:
    case 47:
      return windowed(6, (x: number) => sinc(x));
    case 9:
      return windowed(3, (x: number) => 0.54 + 0.46 * Math.cos(Math.PI * x));
    case 7:
    case 10:
    case 32:
      return windowed(3, (x: number) => 0.5 + 0.5 * Math.cos(Math.PI * x));
    case 11:
    case 34:
      return windowed(3, (x: number) => 0.42 + 0.5 * Math.cos(Math.PI * x) + 0.08 * Math.cos(2 * Math.PI * x));
    case 12:
      return windowed(3, (x: number) => 1 - x * x);
    case 16:
      return windowed(3, (x: number) => 1 - Math.abs(x));
    case 23:
      return windowed(3, (x: number) => 0.62 - 0.48 * Math.abs(x / 2) + 0.38 * Math.cos(Math.PI * x));
    case 25:
      return windowed(3, (x: number) => (1 - Math.abs(x)) * Math.cos(Math.PI * Math.abs(x)) +
        Math.sin(Math.PI * Math.abs(x)) / Math.PI);
    case 22:
      return windowed(3, (x: number) => besselI0(6.33 * Math.sqrt(Math.max(0, 1 - x * x))) / besselI0(6.33));
    case 14:
      return new Kernel(2, (x: number) => Math.exp(-2 * x * x) * Math.sqrt(2 / Math.PI));
    case 15:
      return new Kernel(2, (t: number) => {
        const x = Math.abs(t) * Math.PI;
        return x === 0 ? 1 : 3 * (Math.sin(x) - x * Math.cos(x)) / (x * x * x);
      });
    case 19:
      return new Kernel(2, (t: number) => {
        const x = Math.abs(t);
        if (x < 1) {
          return ((x - 9 / 5) * x - 1 / 5) * x + 1;
        }
        return x < 2 ? ((-1 / 3 * (x - 1) + 4 / 5) * (x - 1) - 7 / 15) * (x - 1) : 0;
      });
    case 20:
      return new Kernel(3, (t: number) => {
        const x = Math.abs(t);
        if (x < 1) {
          return ((13 / 11 * x - 453 / 209) * x - 3 / 209) * x + 1;
        }
        if (x < 2) {
          return ((-6 / 11 * (x - 1) + 270 / 209) * (x - 1) - 156 / 209) * (x - 1);
        }
        return x < 3 ? ((1 / 11 * (x - 2) - 45 / 209) * (x - 2) + 26 / 209) * (x - 2) : 0;
      });
    case 21:
      return new Kernel(4, (t: number) => {
        const x = Math.abs(t);
        if (x < 1) {
          return ((49 / 41 * x - 6387 / 2911) * x - 3 / 2911) * x + 1;
        }
        if (x < 2) {
          return ((-24 / 41 * (x - 1) + 4032 / 2911) * (x - 1) - 2328 / 2911) * (x - 1);
        }
        if (x < 3) {
          return ((6 / 41 * (x - 2) - 1008 / 2911) * (x - 2) + 582 / 2911) * (x - 2);
        }
        return x < 4 ? ((-1 / 41 * (x - 3) + 168 / 2911) * (x - 3) - 97 / 2911) * (x - 3) : 0;
      });
    case 38:
    case 39:
    case 43:
      return windowed(3, (x: number) => sinc(x));
    case 44:
      return lagrange(2);
    case 45:
      return lagrange(3);
    default:
      return new Kernel(1, (x: number) => Math.max(0, 1 - Math.abs(x)));
  }
}

// transfer curves (ScaleColorSpace) -> to linear and back
function toLinearFn(cs: number): (v: number) => number {
  if (cs === 1 || cs === 2) {
    return (v: number) => v;
  }
  if (cs === 8 || cs === 13 || cs === 17) {
    return (v: number) => Math.pow(v, 2.2);
  }
  if (cs === 9 || cs === 14 || cs === 18) {
    return (v: number) => Math.pow(v, 2.8);
  }
  if (cs === 7 || cs === 12 || cs === 16) {
    return (v: number) => v < 0.081 ? v / 4.5 : Math.pow((v + 0.099) / 1.099, 1 / 0.45);
  }
  return (v: number) => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}

function fromLinearFn(cs: number): (v: number) => number {
  if (cs === 1 || cs === 2) {
    return (v: number) => v;
  }
  if (cs === 8 || cs === 13 || cs === 17) {
    return (v: number) => Math.pow(Math.max(0, v), 1 / 2.2);
  }
  if (cs === 9 || cs === 14 || cs === 18) {
    return (v: number) => Math.pow(Math.max(0, v), 1 / 2.8);
  }
  if (cs === 7 || cs === 12 || cs === 16) {
    return (v: number) => v < 0.018 ? v * 4.5 : 1.099 * Math.pow(Math.max(0, v), 0.45) - 0.099;
  }
  return (v: number) => v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(Math.max(0, v), 1 / 2.4) - 0.055;
}

class Weights {
  start: Int32Array;
  count: Int32Array;
  w: Float32Array;
  maxTaps: number;

  constructor(start: Int32Array, count: Int32Array, w: Float32Array, maxTaps: number) {
    this.start = start;
    this.count = count;
    this.w = w;
    this.maxTaps = maxTaps;
  }
}

function weights(srcLen: number, dstLen: number, k: Kernel, area: boolean): Weights {
  const scale = dstLen / srcLen;
  const filterScale = scale < 1 ? 1 / scale : 1;
  const radius = (area && scale < 1 ? 0.5 : k.radius) * filterScale;
  const maxTaps = Math.ceil(radius) * 2 + 2;
  const start = new Int32Array(dstLen);
  const count = new Int32Array(dstLen);
  const w = new Float32Array(dstLen * maxTaps);
  for (let i = 0; i < dstLen; i++) {
    const center = (i + 0.5) / scale - 0.5;
    const s = Math.max(0, Math.floor(center - radius + 0.5));
    const e = Math.min(srcLen - 1, Math.floor(center + radius + 0.5));
    let sum = 0;
    let n = 0;
    for (let j = s; j <= e && n < maxTaps; j++) {
      const v = area && scale < 1 ? (Math.abs((j - center) / filterScale) <= 0.5 ? 1 : 0) :
      k.f((j - center) / filterScale);
      w[i * maxTaps + n] = v;
      sum += v;
      n++;
    }
    if (sum !== 0) {
      for (let q = 0; q < n; q++) {
        w[i * maxTaps + q] /= sum;
      }
    } else if (n > 0) {
      w[i * maxTaps] = 1;
    }
    start[i] = s;
    count[i] = n;
  }
  return new Weights(start, count, w, maxTaps);
}

// mode = ImageScaleMode value (-3 Basic = the system scaler), colorSpace = ScaleColorSpace ordinal
export async function resampleTo(src: image.PixelMap, dw: number, dh: number, mode: number,
  colorSpace: number): Promise<image.PixelMap> {
  const info = src.getImageInfoSync();
  const sw = info.size.width;
  const sh = info.size.height;
  if (mode === -3 || (sw === dw && sh === dh)) {
    if (sw !== dw || sh !== dh) {
      await src.scale(dw / sw, dh / sh);
    }
    return src;
  }
  const buf = new ArrayBuffer(sw * sh * 4);
  src.readPixelsSync({ pixels: buf, offset: 0, stride: sw * 4, region: { size: { width: sw, height: sh }, x: 0, y: 0 } });
  // large pictures in a TaskPool worker (the main thread would be blocked for seconds and the app killed)
  const out = sw * sh + dw * dh > 600000 ? await resampleInWorker(buf, sw, sh, dw, dh, mode, colorSpace) :
    resamplePixels(buf, sw, sh, dw, dh, mode, colorSpace);
  // readPixels(PositionArea) always hands out BGRA_8888, and the channel order is kept through the passes
  const fmt = image.PixelMapFormat.BGRA_8888;
  return image.createPixelMap(out, {
    size: { width: dw, height: dh },
    srcPixelFormat: fmt,
    pixelFormat: fmt,
    alphaType: info.alphaType,
    editable: true
  });
}

// the separable resample of BGRA bytes (sw x sh) to dw x dh; pure, so it also runs in a worker
export function resamplePixels(buf: ArrayBuffer, sw: number, sh: number, dw: number, dh: number, mode: number,
  colorSpace: number): ArrayBuffer {
  const s8 = new Uint8Array(buf);
  const toLin = toLinearFn(colorSpace);
  const fromLin = fromLinearFn(colorSpace);
  const lut = new Float32Array(256);
  for (let i = 0; i < 256; i++) {
    lut[i] = toLin(i / 255);
  }
  // channels as stored -> float linear through the LUT inside the horizontal pass (no full-size float copy)
  const k = kernelFor(mode);
  const area = mode === 48;
  const wx = weights(sw, dw, k, area);
  const wy = weights(sh, dh, k, area);
  // horizontal pass
  const tmp = new Float32Array(dw * sh * 4);
  for (let y = 0; y < sh; y++) {
    const row = y * sw * 4;
    for (let x = 0; x < dw; x++) {
      let b = 0;
      let g = 0;
      let r = 0;
      let a = 0;
      const st = wx.start[x];
      const base = x * wx.maxTaps;
      for (let t = 0; t < wx.count[x]; t++) {
        const wt = wx.w[base + t];
        const p = row + (st + t) * 4;
        b += lut[s8[p]] * wt;
        g += lut[s8[p + 1]] * wt;
        r += lut[s8[p + 2]] * wt;
        a += s8[p + 3] / 255 * wt;
      }
      const o = (y * dw + x) * 4;
      tmp[o] = b;
      tmp[o + 1] = g;
      tmp[o + 2] = r;
      tmp[o + 3] = a;
    }
  }
  // vertical pass
  const out = new Uint8Array(dw * dh * 4);
  const clamp = (v: number): number => v < 0 ? 0 : (v > 1 ? 255 : Math.round(v * 255));
  for (let y = 0; y < dh; y++) {
    const st = wy.start[y];
    const base = y * wy.maxTaps;
    for (let x = 0; x < dw; x++) {
      let b = 0;
      let g = 0;
      let r = 0;
      let a = 0;
      for (let t = 0; t < wy.count[y]; t++) {
        const wt = wy.w[base + t];
        const p = ((st + t) * dw + x) * 4;
        b += tmp[p] * wt;
        g += tmp[p + 1] * wt;
        r += tmp[p + 2] * wt;
        a += tmp[p + 3] * wt;
      }
      const o = (y * dw + x) * 4;
      out[o] = clamp(fromLin(Math.max(0, b)));
      out[o + 1] = clamp(fromLin(Math.max(0, g)));
      out[o + 2] = clamp(fromLin(Math.max(0, r)));
      out[o + 3] = clamp(a);
    }
  }
  return out.buffer;
}
