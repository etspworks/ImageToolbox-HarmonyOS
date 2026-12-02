// Filter catalogue, batch 3: the source's PixelationTool layers (feature/filters data/utils/pixelation, ported 1:1:
// rows / columns of circles, squares and diamonds coloured from the sampled pixel and drawn over each other), the
// Aire shaped-kernel blurs and JH LensBlur (native "shapeblur"), Fast bilateral blur and the Trickle clustered /
// Yliluoma ordered dithers.
import native from 'libitbnative.so';
import { applyFilter, Img } from './FilterKernels';

const SHAPE_SQUARE = 0;
const SHAPE_CIRCLE = 1;
const SHAPE_DIAMOND = 2;

class Layer {
  shape: number;
  resolution: number;
  size: number;
  offset: number = 0;
  alpha: number = 1;

  constructor(shape: number, resolution: number, size?: number, offset?: number, alpha?: number) {
    this.shape = shape;
    this.resolution = resolution;
    this.size = size ?? resolution;
    this.offset = offset ?? 0;
    this.alpha = alpha ?? 1;
  }
}

const L = (shape: number, res: number, size?: number, offset?: number, alpha?: number): Layer =>
  new Layer(shape, res, size, offset, alpha);

// PixelationCommands
function layersFor(id: string, v: number): Layer[] | undefined {
  switch (id) {
    case 'Pixelation':
      return [L(SHAPE_SQUARE, v - 4, v)];
    case 'CirclePixelation':
      return [L(SHAPE_CIRCLE, v), L(SHAPE_CIRCLE, v, v / 3, v / 2)];
    case 'DiamondPixelation':
      return [L(SHAPE_DIAMOND, v, v + 1), L(SHAPE_DIAMOND, v, undefined, v / 2), L(SHAPE_SQUARE, v, undefined, 0, 0.6)];
    case 'EnhancedDiamondPixelation':
      return [L(SHAPE_SQUARE, v), L(SHAPE_DIAMOND, v, undefined, v / 4, 0.5), L(SHAPE_DIAMOND, v, undefined, v, 0.5),
        L(SHAPE_CIRCLE, v / 3, v / 6, v / 12)];
    case 'EnhancedCirclePixelation':
      return [L(SHAPE_SQUARE, v), L(SHAPE_CIRCLE, v, undefined, v / 2), L(SHAPE_CIRCLE, v, v / 1.2, v / 2.5),
        L(SHAPE_CIRCLE, v, v / 1.8, v / 3), L(SHAPE_CIRCLE, v, v / 2.7, v / 4)];
    case 'EnhancedPixelation':
      return [L(SHAPE_SQUARE, v), L(SHAPE_DIAMOND, v / 4, v / 6), L(SHAPE_DIAMOND, v / 4, v / 6, v / 8)];
    case 'StrokePixelation':
      return [L(SHAPE_CIRCLE, v, v / 5, v / 4), L(SHAPE_CIRCLE, v, v / 4, v / 2), L(SHAPE_CIRCLE, v, v / 3, v / 1.3),
        L(SHAPE_CIRCLE, v, v / 4, 0)];
    case 'SimpleWeavePixelization':
      return [L(SHAPE_SQUARE, v), L(SHAPE_SQUARE, v, v / 2, v / 2, 0.5), L(SHAPE_DIAMOND, v, v / 3, v / 4, 0.4)];
    case 'StaggeredPixelization':
      return [L(SHAPE_SQUARE, v), L(SHAPE_SQUARE, v, v * 0.85, v / 2), L(SHAPE_SQUARE, v * 2, undefined, 0, 0.35)];
    case 'CrossPixelization':
      return [L(SHAPE_SQUARE, v), L(SHAPE_DIAMOND, v, v * 0.7), L(SHAPE_SQUARE, v / 2, v / 3, 0, 0.45)];
    case 'MicroMacroPixelization':
      return [L(SHAPE_SQUARE, v * 2), L(SHAPE_SQUARE, v / 2, v / 3)];
    case 'OrbitalPixelization':
      return [L(SHAPE_SQUARE, v), L(SHAPE_CIRCLE, v, v * 0.9, v / 3), L(SHAPE_CIRCLE, v, v * 0.6, v / 1.5)];
    case 'VortexPixelization':
      return [L(SHAPE_SQUARE, v), L(SHAPE_CIRCLE, v, v * 0.85, v / 3), L(SHAPE_CIRCLE, v * 1.4, v * 0.6, v / 1.1),
        L(SHAPE_CIRCLE, v / 2, v / 3)];
    case 'PulseGridPixelization':
      return [L(SHAPE_SQUARE, v * 1.5), L(SHAPE_CIRCLE, v, v * 0.7), L(SHAPE_CIRCLE, v / 1.8, v / 2.8, v / 2),
        L(SHAPE_SQUARE, v / 2.5, undefined, 0, 0.35)];
    case 'NucleusPixelization':
      return [L(SHAPE_CIRCLE, v, v), L(SHAPE_CIRCLE, v, v * 0.6, v / 2), L(SHAPE_CIRCLE, v / 2, v / 3),
        L(SHAPE_SQUARE, v * 2, undefined, 0, 0.25)];
    case 'RadialWeavePixelization':
      return [L(SHAPE_SQUARE, v), L(SHAPE_CIRCLE, v, v * 0.9, v / 3), L(SHAPE_CIRCLE, v, v * 0.6, v / 1.5),
        L(SHAPE_CIRCLE, v / 2, v / 3, v / 4), L(SHAPE_DIAMOND, v / 3, v / 5, v / 6, 0.35),
        L(SHAPE_SQUARE, v / 4, undefined, 0, 0.25)];
    default:
      return undefined;
  }
}

// PixelationTool.render: every layer's grid of anti-aliased shapes drawn (src-over) on a transparent canvas
function pixelate(img: Img, layers: Layer[]): Img {
  const w = img.w;
  const h = img.h;
  const src = img.d;
  const out = new Img(w, h);
  const o = out.d;
  const SQ2 = Math.SQRT2;
  for (const layer of layers) {
    const res = Math.max(1, layer.resolution);
    const size = layer.size;
    const half = size / 2;
    const halfDiamond = size / SQ2 / 2;
    const cols = Math.trunc(w / res + 1);
    const rows = Math.trunc(h / res + 1);
    for (let row = 0; row <= rows; row++) {
      const y = (row - 0.5) * res + layer.offset;
      const py = Math.trunc(Math.max(0, Math.min(h - 1, y)));
      for (let col = 0; col <= cols; col++) {
        const x = (col - 0.5) * res + layer.offset;
        const px = Math.trunc(Math.max(0, Math.min(w - 1, x)));
        const si = (py * w + px) * 4;
        const cr = src[si];
        const cg = src[si + 1];
        const cb = src[si + 2];
        const ca = src[si + 3] * layer.alpha;
        if (ca <= 0) {
          continue;
        }
        const ext = layer.shape === SHAPE_DIAMOND ? halfDiamond * SQ2 : half;
        const x0 = Math.max(0, Math.floor(x - ext - 1));
        const x1 = Math.min(w - 1, Math.ceil(x + ext + 1));
        const y0 = Math.max(0, Math.floor(y - ext - 1));
        const y1 = Math.min(h - 1, Math.ceil(y + ext + 1));
        for (let yy = y0; yy <= y1; yy++) {
          const dy = yy + 0.5 - y;
          for (let xx = x0; xx <= x1; xx++) {
            const dx = xx + 0.5 - x;
            let cov: number;
            if (layer.shape === SHAPE_CIRCLE) {
              cov = half - Math.sqrt(dx * dx + dy * dy) + 0.5;
            } else if (layer.shape === SHAPE_DIAMOND) {
              cov = halfDiamond - Math.max(Math.abs(dx + dy), Math.abs(dx - dy)) / SQ2 + 0.5;
            } else {
              const cx = Math.min(xx + 1, x + half) - Math.max(xx, x - half);
              const cy = Math.min(yy + 1, y + half) - Math.max(yy, y - half);
              cov = (cx > 0 ? Math.min(1, cx) : 0) * (cy > 0 ? Math.min(1, cy) : 0);
            }
            if (cov <= 0) {
              continue;
            }
            const a = ca * (cov > 1 ? 1 : cov);
            const i = (yy * w + xx) * 4;
            const da = o[i + 3];
            const na = a + da * (1 - a);
            if (na > 0) {
              o[i] = (cr * a + o[i] * da * (1 - a)) / na;
              o[i + 1] = (cg * a + o[i + 1] * da * (1 - a)) / na;
              o[i + 2] = (cb * a + o[i + 2] * da * (1 - a)) / na;
            }
            o[i + 3] = na;
          }
        }
      }
    }
  }
  return out;
}

// Trickle.drawColorBehind
function colorBehind(img: Img, color: number): Img {
  const a0 = ((color >>> 24) & 0xff) / 255;
  const r0 = ((color >>> 16) & 0xff) / 255;
  const g0 = ((color >>> 8) & 0xff) / 255;
  const b0 = (color & 0xff) / 255;
  const d = img.d;
  for (let i = 0; i < d.length; i += 4) {
    const a = d[i + 3];
    const na = a + a0 * (1 - a);
    if (na > 0) {
      d[i] = (d[i] * a + r0 * a0 * (1 - a)) / na;
      d[i + 1] = (d[i + 1] * a + g0 * a0 * (1 - a)) / na;
      d[i + 2] = (d[i + 2] * a + b0 * a0 * (1 - a)) / na;
    }
    d[i + 3] = na;
  }
  return img;
}

function nativeOp(img: Img, name: string, params: number[]): Img {
  try {
    const src = img.d.buffer.slice(img.d.byteOffset, img.d.byteOffset + img.d.byteLength) as ArrayBuffer;
    const res = native.imageOp(name, src, img.w, img.h, params);
    if (res !== undefined && res.byteLength === img.d.byteLength) {
      return new Img(img.w, img.h, new Float32Array(res));
    }
  } catch (e) {
    // no native module: unchanged
  }
  return img;
}

function nearestOdd(v: number): number {
  const r = Math.round(v);
  return r % 2 === 0 ? r + 1 : r;
}

// clustered-dot / Yliluoma-style ordered dithering to black and white per channel (or on the grey value)
const CLUSTERED_2: number[][] = [[0, 2], [3, 1]];
const CLUSTERED_4: number[][] = [[12, 5, 6, 13], [4, 0, 1, 7], [11, 3, 2, 8], [15, 10, 9, 14]];
const CLUSTERED_8: number[][] = [[24, 10, 12, 26, 35, 47, 49, 37], [8, 0, 2, 14, 45, 59, 61, 51],
  [22, 6, 4, 16, 43, 57, 63, 53], [30, 20, 18, 28, 33, 41, 55, 39], [34, 46, 48, 36, 25, 11, 13, 27],
  [44, 58, 60, 50, 9, 1, 3, 15], [42, 56, 62, 52, 23, 7, 5, 17], [32, 40, 54, 38, 31, 21, 19, 29]];
const BAYER_8: number[][] = [[0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26],
  [12, 44, 4, 36, 14, 46, 6, 38], [60, 28, 52, 20, 62, 30, 54, 22], [3, 35, 11, 43, 1, 33, 9, 41],
  [51, 19, 59, 27, 49, 17, 57, 25], [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21]];

function ordered(img: Img, m: number[][], gray: boolean): Img {
  const n = m.length;
  const levels = n * n;
  const d = img.d;
  for (let y = 0; y < img.h; y++) {
    for (let x = 0; x < img.w; x++) {
      const i = (y * img.w + x) * 4;
      const t = (m[y % n][x % n] + 0.5) / levels;
      if (gray) {
        const g = d[i] * 0.299 + d[i + 1] * 0.587 + d[i + 2] * 0.114;
        const v = g > t ? 1 : 0;
        d[i] = v;
        d[i + 1] = v;
        d[i + 2] = v;
      } else {
        for (let c = 0; c < 3; c++) {
          d[i + c] = d[i + c] > t ? 1 : 0;
        }
      }
    }
  }
  return img;
}

const PIXEL_DEFAULTS: Map<string, number> = new Map([['Pixelation', 25], ['CirclePixelation', 24],
  ['DiamondPixelation', 24], ['EnhancedDiamondPixelation', 48], ['EnhancedCirclePixelation', 32],
  ['EnhancedPixelation', 48], ['StrokePixelation', 20]]);

export function applyMore3(img: Img, id: string, v: number[], scale: number): Img | undefined {
  const layers = layersFor(id, Math.max(1, (v[0] ?? PIXEL_DEFAULTS.get(id) ?? 25) * scale));
  if (layers !== undefined) {
    const res = pixelate(img, layers);
    return id === 'StrokePixelation' ? colorBehind(res, (v[1] ?? 0xFF000000) >>> 0) : res;
  }
  switch (id) {
    case 'CircleBlur':
      return nativeOp(img, 'shapeblur', [0, nearestOdd((v[0] ?? 25) * scale)]);
    case 'CrossBlur':
      return nativeOp(img, 'shapeblur', [1, nearestOdd((v[0] ?? 25) * scale)]);
    case 'RingBlur':
      return nativeOp(img, 'shapeblur', [2, nearestOdd((v[0] ?? 25) * scale)]);
    case 'StarBlur':
      return nativeOp(img, 'shapeblur', [3, nearestOdd((v[0] ?? 25) * scale)]);
    case 'PoissonBlur':
      return nativeOp(img, 'shapeblur', [0, Math.round((v[0] ?? 10) * scale)]);
    case 'Bokeh':
      return nativeOp(img, 'shapeblur', [4, Math.round((v[0] ?? 6) * 2 * scale), Math.round(v[1] ?? 6), 1.6, 200]);
    case 'LensBlur':
      return nativeOp(img, 'shapeblur', [4, Math.round((v[0] ?? 10) * 2 * scale) + 1, Math.round(v[1] ?? 5),
        v[2] ?? 2, v[3] ?? 255]);
    case 'FastBilaterialBlur':
      return applyFilter(img, 'BilaterialBlur', [Math.max(1, Math.floor(nearestOdd(v[0] ?? 11) / 2)), v[1] ?? 10,
        v[2] ?? 3, 3], scale);
    case 'Clustered2x2Dithering':
      return ordered(img, CLUSTERED_2, (v[0] ?? 0) !== 0);
    case 'Clustered4x4Dithering':
      return ordered(img, CLUSTERED_4, (v[0] ?? 0) !== 0);
    case 'Clustered8x8Dithering':
      return ordered(img, CLUSTERED_8, (v[0] ?? 0) !== 0);
    case 'YililomaDithering':
      return ordered(img, BAYER_8, (v[0] ?? 0) !== 0);
    default:
      return undefined;
  }
}
