// Port of androidx.palette (Palette.from(bitmap).maximumColorCount(n).generate(): bitmap scaled to an area of
// 112 x 112 without filtering, ColorCutQuantizer with the default filter) and lib/colors extractImageColorPalette
// (swatches named by ColorNameParser, distinct by name, sorted by luminance then hue).
import { image } from '@kit.ImageKit';
import { colorName } from '../ColorNames';
import { luminance, toHsv } from '../ColorUtil';

export class PaletteData {
  color: number;
  name: string;
  percent: number;

  constructor(color: number, name: string, percent: number) {
    this.color = color;
    this.name = name;
    this.percent = percent;
  }

  // ColorUtil.colorToHex: #rrggbb
  get hexText(): string {
    const h = (v: number): string => v.toString(16).padStart(2, '0');
    return `#${h((this.color >>> 16) & 0xFF)}${h((this.color >>> 8) & 0xFF)}${h(this.color & 0xFF)}`;
  }
}

class Swatch {
  rgb: number;
  population: number;

  constructor(rgb: number, population: number) {
    this.rgb = rgb;
    this.population = population;
  }
}

const QUANTIZE_WORD_WIDTH = 5;
const QUANTIZE_WORD_MASK = (1 << QUANTIZE_WORD_WIDTH) - 1;
const COMPONENT_RED = -3;
const COMPONENT_GREEN = -2;
const COMPONENT_BLUE = -1;

function modifyWordWidth(value: number, current: number, target: number): number {
  const v = target > current ? value << (target - current) : value >> (current - target);
  return v & ((1 << target) - 1);
}

function quantizedRed(c: number): number {
  return (c >> (QUANTIZE_WORD_WIDTH + QUANTIZE_WORD_WIDTH)) & QUANTIZE_WORD_MASK;
}

function quantizedGreen(c: number): number {
  return (c >> QUANTIZE_WORD_WIDTH) & QUANTIZE_WORD_MASK;
}

function quantizedBlue(c: number): number {
  return c & QUANTIZE_WORD_MASK;
}

function quantizeFromRgb888(c: number): number {
  const r = modifyWordWidth((c >>> 16) & 0xFF, 8, QUANTIZE_WORD_WIDTH);
  const g = modifyWordWidth((c >>> 8) & 0xFF, 8, QUANTIZE_WORD_WIDTH);
  const b = modifyWordWidth(c & 0xFF, 8, QUANTIZE_WORD_WIDTH);
  return (r << (QUANTIZE_WORD_WIDTH + QUANTIZE_WORD_WIDTH)) | (g << QUANTIZE_WORD_WIDTH) | b;
}

function approximateToRgb888(r: number, g: number, b: number): number {
  return (0xFF000000 | (modifyWordWidth(r, QUANTIZE_WORD_WIDTH, 8) << 16) |
    (modifyWordWidth(g, QUANTIZE_WORD_WIDTH, 8) << 8) | modifyWordWidth(b, QUANTIZE_WORD_WIDTH, 8)) >>> 0;
}

function approximate(c: number): number {
  return approximateToRgb888(quantizedRed(c), quantizedGreen(c), quantizedBlue(c));
}

// ColorUtils.RGBToHSL (float maths)
function rgbToHsl(c: number): number[] {
  const f = Math.fround;
  const rf = f(((c >>> 16) & 0xFF) / 255);
  const gf = f(((c >>> 8) & 0xFF) / 255);
  const bf = f((c & 0xFF) / 255);
  const max = Math.max(rf, gf, bf);
  const min = Math.min(rf, gf, bf);
  const delta = f(max - min);
  let h: number;
  let s: number;
  const l = f(f(max + min) / 2);
  if (max === min) {
    h = 0;
    s = 0;
  } else {
    if (max === rf) {
      h = f(f(f(gf - bf) / delta) % 6);
    } else if (max === gf) {
      h = f(f(f(bf - rf) / delta) + 2);
    } else {
      h = f(f(f(rf - gf) / delta) + 4);
    }
    s = f(delta / f(1 - Math.abs(f(2 * l - 1))));
  }
  h = f(f(h * 60) % 360);
  if (h < 0) {
    h += 360;
  }
  return [Math.min(360, Math.max(0, h)), Math.min(1, Math.max(0, s)), Math.min(1, Math.max(0, l))];
}

// Palette.DEFAULT_FILTER
function isAllowed(rgb: number): boolean {
  const hsl = rgbToHsl(rgb);
  const isWhite = hsl[2] >= 0.95;
  const isBlack = hsl[2] <= 0.05;
  const nearRedILine = hsl[0] >= 10 && hsl[0] <= 37 && hsl[1] <= 0.82;
  return !isWhite && !isBlack && !nearRedILine;
}

class Vbox {
  lower: number;
  upper: number;
  population: number = 0;
  minR: number = 0;
  maxR: number = 0;
  minG: number = 0;
  maxG: number = 0;
  minB: number = 0;
  maxB: number = 0;
  private q: Quantizer;

  constructor(q: Quantizer, lower: number, upper: number) {
    this.q = q;
    this.lower = lower;
    this.upper = upper;
    this.fitBox();
  }

  volume(): number {
    return (this.maxR - this.minR + 1) * (this.maxG - this.minG + 1) * (this.maxB - this.minB + 1);
  }

  canSplit(): boolean {
    return this.upper + 1 - this.lower > 1;
  }

  fitBox(): void {
    const colors = this.q.colors;
    const hist = this.q.hist;
    let minR = Number.MAX_SAFE_INTEGER;
    let minG = minR;
    let minB = minR;
    let maxR = Number.MIN_SAFE_INTEGER;
    let maxG = maxR;
    let maxB = maxR;
    let count = 0;
    for (let i = this.lower; i <= this.upper; i++) {
      const c = colors[i];
      count += hist[c];
      const r = quantizedRed(c);
      const g = quantizedGreen(c);
      const b = quantizedBlue(c);
      maxR = Math.max(maxR, r);
      minR = Math.min(minR, r);
      maxG = Math.max(maxG, g);
      minG = Math.min(minG, g);
      maxB = Math.max(maxB, b);
      minB = Math.min(minB, b);
    }
    this.minR = minR;
    this.maxR = maxR;
    this.minG = minG;
    this.maxG = maxG;
    this.minB = minB;
    this.maxB = maxB;
    this.population = count;
  }

  splitBox(): Vbox {
    const split = this.findSplitPoint();
    const nb = new Vbox(this.q, split + 1, this.upper);
    this.upper = split;
    this.fitBox();
    return nb;
  }

  longestDimension(): number {
    const r = this.maxR - this.minR;
    const g = this.maxG - this.minG;
    const b = this.maxB - this.minB;
    if (r >= g && r >= b) {
      return COMPONENT_RED;
    }
    if (g >= r && g >= b) {
      return COMPONENT_GREEN;
    }
    return COMPONENT_BLUE;
  }

  findSplitPoint(): number {
    const dim = this.longestDimension();
    const colors = this.q.colors;
    const hist = this.q.hist;
    modifySignificantOctet(colors, dim, this.lower, this.upper);
    const part = colors.slice(this.lower, this.upper + 1).sort((a: number, b: number) => a - b);
    for (let i = 0; i < part.length; i++) {
      colors[this.lower + i] = part[i];
    }
    modifySignificantOctet(colors, dim, this.lower, this.upper);
    const mid = this.population / 2;
    let count = 0;
    for (let i = this.lower; i <= this.upper; i++) {
      count += hist[colors[i]];
      if (count >= mid) {
        return Math.min(this.upper - 1, i);
      }
    }
    return this.lower;
  }

  averageColor(): Swatch {
    const colors = this.q.colors;
    const hist = this.q.hist;
    let r = 0;
    let g = 0;
    let b = 0;
    let total = 0;
    for (let i = this.lower; i <= this.upper; i++) {
      const c = colors[i];
      const pop = hist[c];
      total += pop;
      r += pop * quantizedRed(c);
      g += pop * quantizedGreen(c);
      b += pop * quantizedBlue(c);
    }
    // Math.round(sum / (float) total)
    const rm = Math.round(Math.fround(r / total));
    const gm = Math.round(Math.fround(g / total));
    const bm = Math.round(Math.fround(b / total));
    return new Swatch(approximateToRgb888(rm, gm, bm), total);
  }
}

function modifySignificantOctet(a: number[], dim: number, lower: number, upper: number): void {
  if (dim === COMPONENT_GREEN) {
    for (let i = lower; i <= upper; i++) {
      const c = a[i];
      a[i] = (quantizedGreen(c) << (QUANTIZE_WORD_WIDTH + QUANTIZE_WORD_WIDTH)) |
        (quantizedRed(c) << QUANTIZE_WORD_WIDTH) | quantizedBlue(c);
    }
  } else if (dim === COMPONENT_BLUE) {
    for (let i = lower; i <= upper; i++) {
      const c = a[i];
      a[i] = (quantizedBlue(c) << (QUANTIZE_WORD_WIDTH + QUANTIZE_WORD_WIDTH)) |
        (quantizedGreen(c) << QUANTIZE_WORD_WIDTH) | quantizedRed(c);
    }
  }
}

// java.util.PriorityQueue with VBOX_COMPARATOR_VOLUME (rhs.volume - lhs.volume)
class VboxQueue {
  items: Vbox[] = [];

  private cmp(a: Vbox, b: Vbox): number {
    return b.volume() - a.volume();
  }

  offer(x: Vbox): void {
    let k = this.items.length;
    this.items.push(x);
    while (k > 0) {
      const parent = (k - 1) >>> 1;
      const e = this.items[parent];
      if (this.cmp(x, e) >= 0) {
        break;
      }
      this.items[k] = e;
      k = parent;
    }
    this.items[k] = x;
  }

  poll(): Vbox | undefined {
    if (this.items.length === 0) {
      return undefined;
    }
    const result = this.items[0];
    const x = this.items.pop()!;
    const n = this.items.length;
    if (n > 0) {
      let k = 0;
      const half = n >>> 1;
      while (k < half) {
        let child = 2 * k + 1;
        let c = this.items[child];
        const right = child + 1;
        if (right < n && this.cmp(c, this.items[right]) > 0) {
          child = right;
          c = this.items[child];
        }
        if (this.cmp(x, c) <= 0) {
          break;
        }
        this.items[k] = c;
        k = child;
      }
      this.items[k] = x;
    }
    return result;
  }

  get size(): number {
    return this.items.length;
  }
}

class Quantizer {
  colors: number[] = [];
  hist: Int32Array = new Int32Array(1 << (QUANTIZE_WORD_WIDTH * 3));
  swatches: Swatch[] = [];

  constructor(pixels: Uint32Array, maxColors: number) {
    const hist = this.hist;
    for (let i = 0; i < pixels.length; i++) {
      const q = quantizeFromRgb888(pixels[i]);
      pixels[i] = q;
      hist[q]++;
    }
    let distinct = 0;
    for (let c = 0; c < hist.length; c++) {
      if (hist[c] > 0 && !isAllowed(approximate(c))) {
        hist[c] = 0;
      }
      if (hist[c] > 0) {
        distinct++;
      }
    }
    for (let c = 0; c < hist.length; c++) {
      if (hist[c] > 0) {
        this.colors.push(c);
      }
    }
    if (distinct <= maxColors) {
      this.colors.forEach((c: number) => this.swatches.push(new Swatch(approximate(c), hist[c])));
    } else {
      const pq = new VboxQueue();
      pq.offer(new Vbox(this, 0, this.colors.length - 1));
      while (pq.size < maxColors) {
        const v = pq.poll();
        if (v !== undefined && v.canSplit()) {
          pq.offer(v.splitBox());
          pq.offer(v);
        } else {
          // splitBoxes returns here: the polled box is not put back
          break;
        }
      }
      pq.items.forEach((v: Vbox) => {
        const s = v.averageColor();
        if (isAllowed(s.rgb)) {
          this.swatches.push(s);
        }
      });
    }
  }
}

const RESIZE_AREA = 112 * 112;

// the bitmap's ARGB pixels after Palette.scaleBitmapDown (nearest neighbour, like createScaledBitmap(filter=false))
async function scaledPixels(pm: image.PixelMap): Promise<Uint32Array> {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(w * h * 4);
  await pm.readPixels({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  // readPixels(region) hands out BGRA_8888
  const src = new Uint8Array(buf);
  let dw = w;
  let dh = h;
  const area = w * h;
  if (area > RESIZE_AREA) {
    const ratio = Math.sqrt(RESIZE_AREA / area);
    dw = Math.ceil(w * ratio);
    dh = Math.ceil(h * ratio);
  }
  const out = new Uint32Array(dw * dh);
  for (let y = 0; y < dh; y++) {
    const sy = Math.min(h - 1, Math.floor((y + 0.5) * h / dh));
    for (let x = 0; x < dw; x++) {
      const sx = Math.min(w - 1, Math.floor((x + 0.5) * w / dw));
      const o = (sy * w + sx) * 4;
      out[y * dw + x] = ((src[o + 3] << 24) | (src[o + 2] << 16) | (src[o + 1] << 8) | src[o]) >>> 0;
    }
  }
  return out;
}

// androidx Target: [min, target, max] saturation and lightness; weights 0.24 / 0.52 / 0.24
class Target {
  sat: number[];
  light: number[];

  constructor(sat: number[], light: number[]) {
    this.sat = sat;
    this.light = light;
  }
}

const SAT_VIBRANT: number[] = [0.35, 1, 1];
const SAT_MUTED: number[] = [0, 0.3, 0.4];
const L_LIGHT: number[] = [0.55, 0.74, 1];
const L_NORMAL: number[] = [0.3, 0.5, 0.7];
const L_DARK: number[] = [0, 0.26, 0.45];
// Palette's default targets in order; each one is exclusive
const TARGETS: Target[] = [new Target(SAT_VIBRANT, L_LIGHT), new Target(SAT_VIBRANT, L_NORMAL),
  new Target(SAT_VIBRANT, L_DARK), new Target(SAT_MUTED, L_LIGHT), new Target(SAT_MUTED, L_NORMAL),
  new Target(SAT_MUTED, L_DARK)];

// Palette.generate(): the swatch chosen for every target (undefined = none)
function scoreTargets(swatches: Swatch[]): (Swatch | undefined)[] {
  let dominantPop = 0;
  swatches.forEach((s: Swatch) => dominantPop = Math.max(dominantPop, s.population));
  const used = new Set<number>();
  return TARGETS.map((t: Target) => {
    let best: Swatch | undefined = undefined;
    let bestScore = 0;
    swatches.forEach((s: Swatch) => {
      const hsl = rgbToHsl(s.rgb);
      if (!(hsl[1] >= t.sat[0] && hsl[1] <= t.sat[2] && hsl[2] >= t.light[0] && hsl[2] <= t.light[2]) ||
        used.has(s.rgb)) {
        return;
      }
      const score = 0.24 * (1 - Math.abs(hsl[1] - t.sat[1])) + 0.52 * (1 - Math.abs(hsl[2] - t.light[1])) +
        (dominantPop > 0 ? 0.24 * (s.population / dominantPop) : 0);
      if (best === undefined || score > bestScore) {
        best = s;
        bestScore = score;
      }
    });
    if (best !== undefined) {
      used.add((best as Swatch).rgb);
    }
    return best;
  });
}

// dynamic-theme Bitmap.extractPrimaryColor(default = 0, blendWithVibrant = true): the dominant swatch (most
// pixels) blended 50 % (ColorUtils.blendARGB) with the VIBRANT target's swatch, default 0 when missing
export async function extractPrimaryColorOf(pm: image.PixelMap): Promise<number> {
  const q = new Quantizer(await scaledPixels(pm), 16);
  let dominant: Swatch | undefined = undefined;
  q.swatches.forEach((s: Swatch) => {
    if (dominant === undefined || s.population > (dominant as Swatch).population) {
      dominant = s;
    }
  });
  const vibrant = scoreTargets(q.swatches)[1];
  const d = dominant !== undefined ? (dominant as Swatch).rgb : 0;
  const v = vibrant !== undefined ? vibrant.rgb : 0;
  const f = Math.fround(0.5);
  const inv = Math.fround(1 - f);
  const ch = (sh: number): number => Math.trunc(Math.fround(Math.fround(((d >>> sh) & 255) * inv) +
    Math.fround(((v >>> sh) & 255) * f)));
  return ((ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0)) >>> 0;
}

export async function extractImageColorPalette(pm: image.PixelMap, maximumColorCount: number):
  Promise<PaletteData[]> {
  const q = new Quantizer(await scaledPixels(pm), Math.max(1, maximumColorCount));
  let total = 0;
  q.swatches.forEach((s: Swatch) => total += s.population);
  const data = q.swatches.map((s: Swatch) => new PaletteData(s.rgb, colorName(s.rgb), s.population / total));
  const seen = new Set<string>();
  const distinct = data.filter((d: PaletteData) => {
    if (seen.has(d.name)) {
      return false;
    }
    seen.add(d.name);
    return true;
  });
  return distinct.sort((a: PaletteData, b: PaletteData) => {
    const la = luminance(a.color);
    const lb = luminance(b.color);
    if (la !== lb) {
      return la < lb ? -1 : 1;
    }
    return toHsv(a.color).h - toHsv(b.color).h;
  });
}
