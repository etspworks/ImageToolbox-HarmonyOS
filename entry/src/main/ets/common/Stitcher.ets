// Port of feature/image-stitch: CombiningParams / StitchMode / SavableCombiningParams, AndroidImageCombiner
// (horizontal, vertical, grids, spacing, fading edges, blending, alignment, scale small images to large) and
// CvStitchHelper (Auto, Panorama, Screenshot: drops, seam blending, crop to content).
// CvStitchHelper aligns images with OpenCV SIFT + homography; there is no OpenCV here, so Auto and Panorama
// find the best translation between neighbouring images (normalised cross-correlation on an image pyramid) and
// composite them with the same eroded masks, exposure compensation and feather blending. The Screenshot mode is
// the source's template-matching algorithm (Sobel rows, fixed top/bottom bars, probe matching), ported as is.
import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { BLEND_SRC_OVER, toDrawingBlend } from './Blending';

export const MODE_AUTO = -1;
export const MODE_HORIZONTAL = 0;
export const MODE_VERTICAL = 1;
export const MODE_HGRID = 2;
export const MODE_VGRID = 3;
export const MODE_PANORAMA = 4;
export const MODE_SCREENSHOT = 5;
// StitchMode.entries order
export const STITCH_MODES: number[] = [0, 1, 2, 3, 5, 4, -1];
export const STITCH_MODE_KEYS: string[] = ['horizontal', 'vertical', 'horizontal_grid', 'vertical_grid',
  'screenshot', 'panorama', 'auto'];
// StitchFadeSide / StitchAlignment
export const FADE_NONE = 0;
export const FADE_START = 1;
export const FADE_END = 2;
export const FADE_BOTH = 3;
export const FADE_NAMES: string[] = ['None', 'Start', 'End', 'Both'];
export const ALIGN_NAMES: string[] = ['Start', 'Center', 'End'];

export class StitchParams {
  mode: number = MODE_HORIZONTAL;
  cells: number = 2;
  topDrop: number = 0;
  bottomDrop: number = 0;
  startDrop: number = 0;
  endDrop: number = 0;
  cropToContent: boolean = false;
  blendRadius: number = 0;
  hSpacing: number = 0;
  vSpacing: number = 0;
  scaleSmall: boolean = false;
  bg: number = 0x00000000;
  fade: number = FADE_START;
  alignment: number = 0;
  outputScale: number = 0.5;
  blend: number = BLEND_SRC_OVER;
  fadeStrength: number = 1;

  copy(): StitchParams {
    const p = new StitchParams();
    p.mode = this.mode;
    p.cells = this.cells;
    p.topDrop = this.topDrop;
    p.bottomDrop = this.bottomDrop;
    p.startDrop = this.startDrop;
    p.endDrop = this.endDrop;
    p.cropToContent = this.cropToContent;
    p.blendRadius = this.blendRadius;
    p.hSpacing = this.hSpacing;
    p.vSpacing = this.vSpacing;
    p.scaleSmall = this.scaleSmall;
    p.bg = this.bg;
    p.fade = this.fade;
    p.alignment = this.alignment;
    p.outputScale = this.outputScale;
    p.blend = this.blend;
    p.fadeStrength = this.fadeStrength;
    return p;
  }

  isAuto(): boolean {
    return this.mode === MODE_AUTO || this.mode === MODE_PANORAMA || this.mode === MODE_SCREENSHOT;
  }

  isGrid(): boolean {
    return this.mode === MODE_HGRID || this.mode === MODE_VGRID;
  }

  isHorizontal(): boolean {
    return this.mode === MODE_HORIZONTAL || this.mode === MODE_HGRID;
  }

  gridCells(): number {
    return this.isGrid() ? this.cells : 0;
  }

  spacingFor(horizontal: boolean): number {
    return horizontal ? this.hSpacing : this.vSpacing;
  }

  hasNegativeSpacing(): boolean {
    return this.hSpacing < 0 || this.vSpacing < 0;
  }

  // StitchMode.drops()
  drops(): number[] {
    return this.isAuto() ? [this.topDrop, this.bottomDrop, this.startDrop, this.endDrop, this.cropToContent ? 1 : 0,
      this.blendRadius] : [];
  }

  // SavableCombiningParams (ObjectSaver JSON)
  toJson(): string {
    const mode = `${this.mode}_${this.gridCells()}_${this.drops().join('_')}`;
    return `{"stitchMode":"${mode}","horizontalSpacing":${this.hSpacing},"verticalSpacing":${this.vSpacing},` +
      `"scaleSmallImagesToLarge":${this.scaleSmall},"backgroundColor":${this.bg | 0},` +
      `"fadingEdgesMode":"${FADE_NAMES[this.fade]}","alignment":"${ALIGN_NAMES[this.alignment]}",` +
      `"outputScale":${this.outputScale},"blendingMode":${this.blend},"fadeStrength":${this.fadeStrength}}`;
  }

  static fromJson(json: string): StitchParams {
    const p = new StitchParams();
    try {
      const o = JSON.parse(json) as Record<string, Object>;
      const mode = (o['stitchMode'] as string | undefined) ?? '';
      const parts = mode.split('_');
      if (parts.length >= 2) {
        const m = parseInt(parts[0]);
        p.mode = STITCH_MODES.indexOf(m) >= 0 ? m : MODE_HORIZONTAL;
        const cells = parseInt(parts[1]);
        p.cells = isNaN(cells) || cells < 2 ? 2 : cells;
        if (p.isAuto()) {
          const d = parts.slice(2).map((s: string) => {
            const v = parseInt(s);
            return isNaN(v) ? 0 : v;
          });
          p.topDrop = d.length > 0 ? d[0] : 0;
          p.bottomDrop = d.length > 1 ? d[1] : 0;
          p.startDrop = d.length > 2 ? d[2] : 0;
          p.endDrop = d.length > 3 ? d[3] : 0;
          p.cropToContent = d.length > 4 && d[4] === 1;
          p.blendRadius = d.length > 5 ? d[5] : 0;
        }
      }
      p.hSpacing = (o['horizontalSpacing'] as number | undefined) ?? 0;
      p.vSpacing = (o['verticalSpacing'] as number | undefined) ?? 0;
      p.scaleSmall = (o['scaleSmallImagesToLarge'] as boolean | undefined) ?? false;
      p.bg = ((o['backgroundColor'] as number | undefined) ?? 0) >>> 0;
      const f = FADE_NAMES.indexOf((o['fadingEdgesMode'] as string | undefined) ?? 'Start');
      p.fade = f >= 0 ? f : FADE_START;
      const a = ALIGN_NAMES.indexOf((o['alignment'] as string | undefined) ?? 'Start');
      p.alignment = a >= 0 ? a : 0;
      p.outputScale = (o['outputScale'] as number | undefined) ?? 0.5;
      p.blend = (o['blendingMode'] as number | undefined) ?? BLEND_SRC_OVER;
      p.fadeStrength = (o['fadeStrength'] as number | undefined) ?? 1;
    } catch (e) {
    }
    return p;
  }
}

// ---------- helpers ----------

function sizeOf(pm: image.PixelMap): image.Size {
  return pm.getImageInfoSync().size;
}

async function newPm(w: number, h: number): Promise<image.PixelMap> {
  return image.createPixelMap(new ArrayBuffer(w * h * 4), {
    size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
  });
}

async function scaledCopy(src: image.PixelMap, w: number, h: number): Promise<image.PixelMap> {
  const out = await newPm(Math.max(1, w), Math.max(1, h));
  const r: common2D.Rect = { left: 0, top: 0, right: Math.max(1, w), bottom: Math.max(1, h) };
  new drawing.Canvas(out).drawImageRect(src, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  return out;
}

function argb(c: number): common2D.Color {
  return {
    alpha: (c >>> 24) & 0xFF, red: (c >>> 16) & 0xFF, green: (c >>> 8) & 0xFF, blue: c & 0xFF
  };
}

// SideFadePaint: DST_IN with a linear gradient from transparent to black over `length` px of one side
// side: 0 start, 1 end, 2 top, 3 bottom
function sideFade(pm: image.PixelMap, side: number, length: number, strength: number): void {
  const s = sizeOf(pm);
  const w = s.width;
  const h = s.height;
  const l = length;
  const gs = l * (1 - Math.max(strength, 0.001));
  let p1: common2D.Point = { x: gs, y: h / 2 };
  let p2: common2D.Point = { x: l, y: h / 2 };
  if (side === 2) {
    p1 = { x: w / 2, y: gs };
    p2 = { x: w / 2, y: l };
  } else if (side === 1) {
    p1 = { x: w - gs, y: h / 2 };
    p2 = { x: w - l, y: h / 2 };
  } else if (side === 3) {
    p1 = { x: w / 2, y: h - gs };
    p2 = { x: w / 2, y: h - l };
  }
  const shader = drawing.ShaderEffect.createLinearGradient(p1, p2, [0x00000000, 0xFF000000], drawing.TileMode.CLAMP);
  const brush = new drawing.Brush();
  brush.setShaderEffect(shader);
  brush.setBlendMode(drawing.BlendMode.DST_IN);
  const c = new drawing.Canvas(pm);
  c.attachBrush(brush);
  c.drawRect({ left: 0, top: 0, right: w, bottom: h });
  c.detachBrush();
}

function shouldUpscale(w: number, h: number, horizontal: boolean, tw: number, th: number): boolean {
  return horizontal ? h !== th : w !== tw;
}

// calculateCombinedImageDimensionsAndBitmaps (sizes only)
function lineDims(sizes: number[][], horizontal: boolean, p: StitchParams, spacing: number, scale: number): number[] {
  let w = 0;
  let h = 0;
  let maxW = 0;
  let maxH = 0;
  const scaled = sizes.map((s: number[]) => [Math.round(s[0] * scale), Math.round(s[1] * scale)]);
  for (const s of scaled) {
    maxW = Math.max(maxW, s[0]);
    maxH = Math.max(maxH, s[1]);
  }
  scaled.forEach((s: number[], i: number) => {
    const sp = i !== scaled.length - 1 ? spacing : 0;
    if (p.scaleSmall && shouldUpscale(s[0], s[1], horizontal, maxW, maxH)) {
      const ar = s[0] / s[1];
      if (horizontal) {
        w += Math.max(1, Math.trunc(maxH * ar) + sp);
      } else {
        h += Math.max(1, Math.trunc(maxW / ar) + sp);
      }
    } else if (horizontal) {
      w += Math.max(1, s[0] + sp);
    } else {
      h += Math.max(1, s[1] + sp);
    }
  });
  if (horizontal) {
    h = maxH;
  } else {
    w = maxW;
  }
  return [Math.max(1, w), Math.max(1, h)];
}

// distributeImages
function distribute<T>(items: T[], cells: number): T[][] {
  const per = Math.floor(items.length / cells);
  const rest = items.length % cells;
  const res: T[][] = [];
  let offset = 0;
  for (let i = 0; i < cells; i++) {
    const count = per + (i < rest ? 1 : 0);
    res.push(items.slice(offset, offset + count));
    offset += count;
  }
  return res;
}

// calculateCombinedImageDimensions
export function combinedDims(sizes: number[][], p: StitchParams): number[] {
  const horizontal = p.isHorizontal();
  const cells = p.gridCells();
  if (cells === 0 || cells > sizes.length) {
    return lineDims(sizes, horizontal, p, p.spacingFor(horizontal), p.outputScale);
  }
  const outerH = !horizontal;
  const outerSpacing = p.spacingFor(outerH);
  let w = 0;
  let h = 0;
  const groups = distribute(sizes, cells);
  groups.forEach((g: number[][], i: number) => {
    const d = lineDims(g, horizontal, p, p.spacingFor(horizontal), p.outputScale);
    const sp = i !== groups.length - 1 ? outerSpacing : 0;
    if (outerH) {
      w += Math.max(1, d[0] + sp);
      h = Math.max(h, d[1]);
    } else {
      w = Math.max(w, d[0]);
      h += Math.max(1, d[1] + sp);
    }
  });
  return [Math.max(1, w), Math.max(1, h)];
}

// getImageData: one row / column
async function combineLine(srcs: image.PixelMap[], horizontal: boolean, p: StitchParams, spacing: number,
  scale: number, onProgress: () => void): Promise<image.PixelMap> {
  const bmps: image.PixelMap[] = [];
  let maxW = 0;
  let maxH = 0;
  for (const s of srcs) {
    const sz = sizeOf(s);
    const w = Math.max(1, Math.round(sz.width * scale));
    const h = Math.max(1, Math.round(sz.height * scale));
    bmps.push(await scaledCopy(s, w, h));
    maxW = Math.max(maxW, w);
    maxH = Math.max(maxH, h);
  }
  const dims = lineDims(srcs.map((s: image.PixelMap) => [sizeOf(s).width, sizeOf(s).height]), horizontal, p,
    spacing, scale);
  const W = dims[0];
  const H = dims[1];
  for (let i = 0; i < bmps.length; i++) {
    const s = sizeOf(bmps[i]);
    if (p.scaleSmall && shouldUpscale(s.width, s.height, horizontal, W, H)) {
      const ar = s.width / s.height;
      bmps[i] = horizontal ? await scaledCopy(bmps[i], Math.trunc(H * ar), H) :
        await scaledCopy(bmps[i], W, Math.trunc(W / ar));
    }
  }
  const out = await newPm(W, H);
  const canvas = new drawing.Canvas(out);
  if (((p.bg >>> 24) & 0xFF) !== 0) {
    canvas.drawColor(argb(p.bg), drawing.BlendMode.SRC_OVER);
  }
  let pos = 0;
  const full = Math.abs(spacing);
  const half = Math.floor(full / 2);
  const last = bmps.length - 1;
  const startSide = horizontal ? 0 : 2;
  const endSide = horizontal ? 1 : 3;
  for (let i = 0; i < bmps.length; i++) {
    const b = bmps[i];
    if (spacing < 0 && p.fade !== FADE_NONE) {
      if (p.fade === FADE_START && i !== 0) {
        sideFade(b, startSide, full, p.fadeStrength);
      } else if (p.fade === FADE_END && i !== last) {
        sideFade(b, endSide, full, p.fadeStrength);
      } else if (p.fade === FADE_BOTH) {
        if (i === 0) {
          sideFade(b, endSide, half, p.fadeStrength);
        } else if (i === last) {
          sideFade(b, startSide, half, p.fadeStrength);
        } else {
          sideFade(b, startSide, half, p.fadeStrength);
          sideFade(b, endSide, half, p.fadeStrength);
        }
      }
    }
    const s = sizeOf(b);
    let x = 0;
    let y = 0;
    if (horizontal) {
      x = pos;
      y = p.alignment === 0 ? 0 : (p.alignment === 1 ? (H - s.height) / 2 : H - s.height);
    } else {
      x = p.alignment === 0 ? 0 : (p.alignment === 1 ? (W - s.width) / 2 : W - s.width);
      y = pos;
    }
    if (pos > 0) {
      const brush = new drawing.Brush();
      brush.setBlendMode(toDrawingBlend(p.blend));
      canvas.attachBrush(brush);
      canvas.drawImage(b, x, y);
      canvas.detachBrush();
    } else {
      canvas.drawImage(b, x, y);
    }
    pos += Math.max(1, (horizontal ? s.width : s.height) + spacing);
    onProgress();
  }
  return out;
}

async function combineNormal(srcs: image.PixelMap[], p: StitchParams, scale: number,
  onProgress: () => void): Promise<image.PixelMap> {
  const horizontal = p.isHorizontal();
  const cells = p.gridCells();
  if (cells !== 0 && cells <= srcs.length) {
    const rows: image.PixelMap[] = [];
    for (const g of distribute(srcs, cells)) {
      rows.push(await combineLine(g, horizontal, p, p.spacingFor(horizontal), scale, onProgress));
    }
    return combineLine(rows, !horizontal, p, p.spacingFor(!horizontal), 1, () => {
    });
  }
  return combineLine(srcs, horizontal, p, p.spacingFor(horizontal), scale, onProgress);
}

// ---------- pixel images for the automatic modes ----------

class Img {
  w: number = 0;
  h: number = 0;
  data: Uint8Array = new Uint8Array(0);

  constructor(w: number, h: number, data?: Uint8Array) {
    this.w = w;
    this.h = h;
    this.data = data ?? new Uint8Array(w * h * 4);
  }

  gray(): Float32Array {
    const g = new Float32Array(this.w * this.h);
    const d = this.data;
    for (let i = 0, j = 0; i < g.length; i++, j += 4) {
      g[i] = 0.299 * d[j] + 0.587 * d[j + 1] + 0.114 * d[j + 2];
    }
    return g;
  }

  hasAlpha(): boolean {
    const d = this.data;
    for (let j = 3; j < d.length; j += 4) {
      if (d[j] !== 255) {
        return true;
      }
    }
    return false;
  }

  transposed(): Img {
    const t = new Img(this.h, this.w);
    for (let y = 0; y < this.h; y++) {
      for (let x = 0; x < this.w; x++) {
        const s = (y * this.w + x) * 4;
        const d = (x * this.h + y) * 4;
        t.data[d] = this.data[s];
        t.data[d + 1] = this.data[s + 1];
        t.data[d + 2] = this.data[s + 2];
        t.data[d + 3] = this.data[s + 3];
      }
    }
    return t;
  }

  rows(start: number, end: number): Img {
    return new Img(this.w, end - start, this.data.slice(start * this.w * 4, end * this.w * 4));
  }

  crop(x: number, y: number, w: number, h: number): Img {
    const out = new Img(w, h);
    for (let r = 0; r < h; r++) {
      const s = ((y + r) * this.w + x) * 4;
      out.data.set(this.data.subarray(s, s + w * 4), r * w * 4);
    }
    return out;
  }
}

async function toImg(pm: image.PixelMap): Promise<Img> {
  const s = sizeOf(pm);
  const buf = new ArrayBuffer(s.width * s.height * 4);
  await pm.readPixelsToBuffer(buf);
  return new Img(s.width, s.height, new Uint8Array(buf));
}

async function fromImg(img: Img): Promise<image.PixelMap> {
  const buf = img.data.buffer.slice(img.data.byteOffset, img.data.byteOffset + img.w * img.h * 4) as ArrayBuffer;
  return image.createPixelMap(buf, {
    size: { width: img.w, height: img.h }, srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
  });
}

// String.toBitmap(imageScale, stitchMode): scaled, then the drops cut off
async function autoInput(src: image.PixelMap, scale: number, p: StitchParams): Promise<Img> {
  const s = sizeOf(src);
  const w = Math.max(1, Math.round(s.width * scale));
  const h = Math.max(1, Math.round(s.height * scale));
  const nw = w - p.startDrop - p.endDrop;
  const nh = h - p.topDrop - p.bottomDrop;
  if (nw < 1 || nh < 1) {
    return toImg(await scaledCopy(src, w, h));
  }
  const out = await newPm(nw, nh);
  const r: common2D.Rect = { left: -p.startDrop, top: -p.topDrop, right: w - p.startDrop, bottom: h - p.topDrop };
  new drawing.Canvas(out).drawImageRect(src, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  return toImg(out);
}

// ---------- translation search (stands in for SIFT + findHomography) ----------

class Gray {
  w: number;
  h: number;
  v: Float32Array;

  constructor(w: number, h: number, v: Float32Array) {
    this.w = w;
    this.h = h;
    this.v = v;
  }

  // area average down by an integer factor
  down(f: number): Gray {
    if (f <= 1) {
      return this;
    }
    const w = Math.max(1, Math.floor(this.w / f));
    const h = Math.max(1, Math.floor(this.h / f));
    const out = new Float32Array(w * h);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let s = 0;
        for (let j = 0; j < f; j++) {
          const row = (y * f + j) * this.w + x * f;
          for (let i = 0; i < f; i++) {
            s += this.v[row + i];
          }
        }
        out[y * w + x] = s / (f * f);
      }
    }
    return new Gray(w, h, out);
  }

  // filter2D(CV_8U) with the source's kernel [1 1 1; 1 -8 1; 1 1 1] (the `diff` pre-processing)
  diff(): Gray {
    const out = new Float32Array(this.w * this.h);
    const w = this.w;
    const h = this.h;
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        let s = 0;
        for (let j = -1; j <= 1; j++) {
          const yy = Math.max(0, Math.min(h - 1, y + j));
          for (let i = -1; i <= 1; i++) {
            const xx = Math.max(0, Math.min(w - 1, x + i));
            s += (i === 0 && j === 0 ? -8 : 1) * this.v[yy * w + xx];
          }
        }
        out[y * w + x] = Math.max(0, Math.min(255, s));
      }
    }
    return new Gray(w, h, out);
  }
}

// NCC of b placed at (dx, dy) in a's coordinates, over the overlap (every `step`-th pixel)
function ncc(a: Gray, b: Gray, dx: number, dy: number, step: number, minOverlap: number): number {
  const x0 = Math.max(0, dx);
  const y0 = Math.max(0, dy);
  const x1 = Math.min(a.w, dx + b.w);
  const y1 = Math.min(a.h, dy + b.h);
  const ow = x1 - x0;
  const oh = y1 - y0;
  if (ow <= 0 || oh <= 0 || ow * oh < minOverlap) {
    return -2;
  }
  let sa = 0;
  let sb = 0;
  let saa = 0;
  let sbb = 0;
  let sab = 0;
  let n = 0;
  for (let y = y0; y < y1; y += step) {
    const ra = y * a.w;
    const rb = (y - dy) * b.w - dx;
    for (let x = x0; x < x1; x += step) {
      const va = a.v[ra + x];
      const vb = b.v[rb + x];
      sa += va;
      sb += vb;
      saa += va * va;
      sbb += vb * vb;
      sab += va * vb;
      n++;
    }
  }
  if (n < 16) {
    return -2;
  }
  const cov = sab - sa * sb / n;
  const va2 = saa - sa * sa / n;
  const vb2 = sbb - sb * sb / n;
  if (va2 <= 1e-6 || vb2 <= 1e-6) {
    return -2;
  }
  return cov / Math.sqrt(va2 * vb2);
}

// the offset of b in a's coordinates, or undefined when nothing matches well (findHomography returning null)
function findTranslation(a: Img, b: Img): number[] | undefined {
  const ga = new Gray(a.w, a.h, a.gray());
  const gb = new Gray(b.w, b.h, b.gray());
  return searchTranslation(ga, gb, true) ?? searchTranslation(ga, gb, false);
}

function searchTranslation(ga: Gray, gb: Gray, useDiff: boolean): number[] | undefined {
  const maxDim = Math.max(ga.w, ga.h, gb.w, gb.h);
  const f1 = Math.max(1, Math.floor(maxDim / 128));
  const f2 = Math.max(1, Math.floor(maxDim / 384));
  const a1 = useDiff ? ga.down(f1).diff() : ga.down(f1);
  const b1 = useDiff ? gb.down(f1).diff() : gb.down(f1);
  const minArea1 = 0.2 * Math.min(a1.w * a1.h, b1.w * b1.h);
  let best = -2;
  let bx = 0;
  let by = 0;
  for (let dy = -b1.h + 1; dy < a1.h; dy++) {
    for (let dx = -b1.w + 1; dx < a1.w; dx++) {
      const s = ncc(a1, b1, dx, dy, 1, minArea1);
      if (s > best) {
        best = s;
        bx = dx;
        by = dy;
      }
    }
  }
  if (best < (useDiff ? 0.3 : 0.5)) {
    return undefined;
  }
  // refine on the finer level, then on the full size
  const a2 = useDiff ? ga.down(f2).diff() : ga.down(f2);
  const b2 = useDiff ? gb.down(f2).diff() : gb.down(f2);
  const minArea2 = 0.2 * Math.min(a2.w * a2.h, b2.w * b2.h);
  let cx = Math.round(bx * f1 / f2);
  let cy = Math.round(by * f1 / f2);
  const r2 = Math.ceil(f1 / f2) + 1;
  best = -2;
  let rx = cx;
  let ry = cy;
  for (let dy = cy - r2; dy <= cy + r2; dy++) {
    for (let dx = cx - r2; dx <= cx + r2; dx++) {
      const s = ncc(a2, b2, dx, dy, 1, minArea2);
      if (s > best) {
        best = s;
        rx = dx;
        ry = dy;
      }
    }
  }
  cx = rx * f2;
  cy = ry * f2;
  if (f2 > 1) {
    const fa = useDiff ? ga.diff() : ga;
    const fb = useDiff ? gb.diff() : gb;
    const minArea = 0.2 * Math.min(ga.w * ga.h, gb.w * gb.h);
    const step = Math.max(1, Math.floor(maxDim / 512));
    let bestF = -2;
    let fx = cx;
    let fy = cy;
    for (let dy = cy - f2; dy <= cy + f2; dy++) {
      for (let dx = cx - f2; dx <= cx + f2; dx++) {
        const s = ncc(fa, fb, dx, dy, step, minArea);
        if (s > bestF) {
          bestF = s;
          fx = dx;
          fy = dy;
        }
      }
    }
    cx = fx;
    cy = fy;
    best = bestF;
  }
  return best < (useDiff ? 0.35 : 0.6) ? undefined : [cx, cy];
}

// ---------- masks, compositing (copyWithoutBorderSeam, featherBlend, compensateExposure) ----------

function contentMask(img: Img): Uint8Array {
  const m = new Uint8Array(img.w * img.h);
  for (let i = 0, j = 3; i < m.length; i++, j += 4) {
    m[i] = img.data[j] > 0 ? 1 : 0;
  }
  return m;
}

// erode with a 5x5 kernel, border = 0
function erode5(m: Uint8Array, w: number, h: number): Uint8Array {
  const tmp = new Uint8Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let v = 1;
      for (let k = -2; k <= 2 && v; k++) {
        const xx = x + k;
        if (xx < 0 || xx >= w || !m[y * w + xx]) {
          v = 0;
        }
      }
      tmp[y * w + x] = v;
    }
  }
  const out = new Uint8Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let v = 1;
      for (let k = -2; k <= 2 && v; k++) {
        const yy = y + k;
        if (yy < 0 || yy >= h || !tmp[yy * w + x]) {
          v = 0;
        }
      }
      out[y * w + x] = v;
    }
  }
  return out;
}

// distanceTransform(DIST_L2, DIST_MASK_3): two-pass chamfer with a = 0.955, b = 1.3693
function distance(m: Uint8Array, w: number, h: number): Float32Array {
  const A = 0.955;
  const B = 1.3693;
  const INF = 1e9;
  const d = new Float32Array(w * h);
  for (let i = 0; i < d.length; i++) {
    d[i] = m[i] ? INF : 0;
  }
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * w + x;
      if (d[i] === 0) {
        continue;
      }
      let v = d[i];
      v = Math.min(v, x > 0 ? d[i - 1] + A : A);
      v = Math.min(v, y > 0 ? d[i - w] + A : A);
      v = Math.min(v, (x > 0 && y > 0) ? d[i - w - 1] + B : B);
      v = Math.min(v, (x < w - 1 && y > 0) ? d[i - w + 1] + B : B);
      d[i] = v;
    }
  }
  for (let y = h - 1; y >= 0; y--) {
    for (let x = w - 1; x >= 0; x--) {
      const i = y * w + x;
      if (d[i] === 0) {
        continue;
      }
      let v = d[i];
      v = Math.min(v, x < w - 1 ? d[i + 1] + A : A);
      v = Math.min(v, y < h - 1 ? d[i + w] + A : A);
      v = Math.min(v, (x < w - 1 && y < h - 1) ? d[i + w + 1] + B : B);
      v = Math.min(v, (x > 0 && y < h - 1) ? d[i + w - 1] + B : B);
      d[i] = v;
    }
  }
  return d;
}

// copies `src` (placed at ox, oy) into `dst`, with occupied mask `occ` of dst (same size as dst)
function copyWithoutBorderSeam(src: Img, ox: number, oy: number, dst: Img, occ: Uint8Array, blendRadius: number): void {
  const eroded = erode5(contentMask(src), src.w, src.h);
  const W = dst.w;
  // overlap in dst coordinates
  let overlapCount = 0;
  const sMean = [0, 0, 0];
  const dMean = [0, 0, 0];
  for (let y = 0; y < src.h; y++) {
    for (let x = 0; x < src.w; x++) {
      if (eroded[y * src.w + x] && occ[(y + oy) * W + x + ox]) {
        const s = (y * src.w + x) * 4;
        const d = ((y + oy) * W + x + ox) * 4;
        for (let c = 0; c < 3; c++) {
          sMean[c] += src.data[s + c];
          dMean[c] += dst.data[d + c];
        }
        overlapCount++;
      }
    }
  }
  // compensateExposure
  const gains = [1, 1, 1];
  if (blendRadius > 0 && overlapCount > 0) {
    const strength = Math.max(0, Math.min(1, blendRadius / 32));
    for (let c = 0; c < 3; c++) {
      const sv = sMean[c] / overlapCount;
      if (sv > 1) {
        const target = Math.max(0.75, Math.min(1.33, (dMean[c] / overlapCount) / sv));
        gains[c] = 1 + (target - 1) * strength;
      }
    }
  }
  let srcDist: Float32Array | undefined = undefined;
  let dstDist: Float32Array | undefined = undefined;
  let power = 1;
  if (blendRadius > 0 && overlapCount > 0) {
    srcDist = distance(eroded, src.w, src.h);
    dstDist = distance(occ, dst.w, dst.h);
    power = Math.max(0.25, Math.min(32, 32 / blendRadius));
  }
  for (let y = 0; y < src.h; y++) {
    for (let x = 0; x < src.w; x++) {
      const si = y * src.w + x;
      if (!eroded[si]) {
        continue;
      }
      const di = (y + oy) * W + x + ox;
      const s = si * 4;
      const d = di * 4;
      const r = Math.min(255, Math.round(src.data[s] * gains[0]));
      const g = Math.min(255, Math.round(src.data[s + 1] * gains[1]));
      const b = Math.min(255, Math.round(src.data[s + 2] * gains[2]));
      const a = src.data[s + 3];
      if (!occ[di] || srcDist === undefined || dstDist === undefined) {
        dst.data[d] = r;
        dst.data[d + 1] = g;
        dst.data[d + 2] = b;
        dst.data[d + 3] = a;
      } else {
        const sw = Math.pow(srcDist[si], power);
        const dw = Math.pow(dstDist[di], power);
        let al = sw / (sw + dw + 0.001);
        al = al * al * (3 - 2 * al);
        const ia = 1 - al;
        dst.data[d] = Math.round(r * al + dst.data[d] * ia);
        dst.data[d + 1] = Math.round(g * al + dst.data[d + 1] * ia);
        dst.data[d + 2] = Math.round(b * al + dst.data[d + 2] * ia);
        dst.data[d + 3] = Math.round(a * al + dst.data[d + 3] * ia);
      }
    }
  }
  for (let y = 0; y < src.h; y++) {
    for (let x = 0; x < src.w; x++) {
      if (eroded[y * src.w + x]) {
        occ[(y + oy) * W + x + ox] = 1;
      }
    }
  }
}

// largestFilledRectangle: [x, y, w, h]
function largestFilledRect(mask: Uint8Array, w: number, h: number): number[] | undefined {
  const heights = new Int32Array(w);
  const stack = new Int32Array(w + 1);
  let bestArea = 0;
  let best: number[] | undefined = undefined;
  for (let row = 0; row < h; row++) {
    for (let c = 0; c < w; c++) {
      heights[c] = mask[row * w + c] ? heights[c] + 1 : 0;
    }
    let size = 0;
    for (let c = 0; c <= w; c++) {
      const cur = c < w ? heights[c] : 0;
      while (size > 0 && heights[stack[size - 1]] > cur) {
        const hh = heights[stack[--size]];
        const start = size === 0 ? 0 : stack[size - 1] + 1;
        const area = hh * (c - start);
        if (area > bestArea) {
          bestArea = area;
          best = [start, row - hh + 1, c - start, hh];
        }
      }
      stack[size++] = c;
    }
  }
  return best;
}

function cropToFilled(img: Img, mask: Uint8Array): Img {
  const r = largestFilledRect(mask, img.w, img.h);
  if (!r || (r[0] === 0 && r[1] === 0 && r[2] === img.w && r[3] === img.h)) {
    return img;
  }
  return img.crop(r[0], r[1], r[2], r[3]);
}

function cropToOpaque(img: Img): Img {
  const m = new Uint8Array(img.w * img.h);
  for (let i = 0, j = 3; i < m.length; i++, j += 4) {
    m[i] = img.data[j] > 254 ? 1 : 0;
  }
  return cropToFilled(img, m);
}

// stitchHomography with a translation: mat1 placed at (dx, dy) of mat0
function stitchPair(mat0: Img, mat1: Img, blendRadius: number): Img | undefined {
  const t = findTranslation(mat0, mat1);
  if (!t) {
    return undefined;
  }
  const minX = Math.min(0, t[0]);
  const minY = Math.min(0, t[1]);
  const maxX = Math.max(mat0.w, t[0] + mat1.w);
  const maxY = Math.max(mat0.h, t[1] + mat1.h);
  const canvas = new Img(maxX - minX, maxY - minY);
  const occ = new Uint8Array(canvas.w * canvas.h);
  copyWithoutBorderSeam(mat1, t[0] - minX, t[1] - minY, canvas, occ, blendRadius);
  copyWithoutBorderSeam(mat0, -minX, -minY, canvas, occ, blendRadius);
  return canvas;
}

function cvStitch(images: Img[], p: StitchParams): Img | undefined {
  if (images.length < 2) {
    return undefined;
  }
  let current = images[0];
  for (let i = 1; i < images.length; i++) {
    const stitched = stitchPair(current, images[i], p.blendRadius);
    if (!stitched) {
      return undefined;
    }
    current = stitched;
  }
  return p.cropToContent ? cropToOpaque(current) : current;
}

function cvPanorama(images: Img[], p: StitchParams): Img | undefined {
  if (images.length < 2) {
    return undefined;
  }
  const center = Math.floor(images.length / 2);
  const offs: number[][] = images.map(() => [0, 0]);
  for (let i = center - 1; i >= 0; i--) {
    // images[i] in images[i + 1]'s coordinates
    const t = findTranslation(images[i + 1], images[i]);
    if (!t) {
      return undefined;
    }
    offs[i] = [offs[i + 1][0] + t[0], offs[i + 1][1] + t[1]];
  }
  for (let i = center + 1; i < images.length; i++) {
    const t = findTranslation(images[i - 1], images[i]);
    if (!t) {
      return undefined;
    }
    offs[i] = [offs[i - 1][0] + t[0], offs[i - 1][1] + t[1]];
  }
  let minX = 0;
  let minY = 0;
  let maxX = 0;
  let maxY = 0;
  images.forEach((im: Img, i: number) => {
    minX = Math.min(minX, offs[i][0]);
    minY = Math.min(minY, offs[i][1]);
    maxX = Math.max(maxX, offs[i][0] + im.w);
    maxY = Math.max(maxY, offs[i][1] + im.h);
  });
  const canvas = new Img(maxX - minX, maxY - minY);
  const occ = new Uint8Array(canvas.w * canvas.h);
  const order = images.map((_im: Img, i: number) => i)
    .sort((a: number, b: number) => Math.abs(b - center) - Math.abs(a - center));
  for (const i of order) {
    copyWithoutBorderSeam(images[i], offs[i][0] - minX, offs[i][1] - minY, canvas, occ, p.blendRadius);
  }
  return p.cropToContent ? cropToFilled(canvas, occ) : canvas;
}

// ---------- screenshot stitching (CvStitchHelper.cvScreenshotStitch) ----------

const MATCH_WIDTH = 160;
const MATCH_HORIZONTAL_INSET_RATIO = 0.08;
const MAX_FIXED_TOP_RATIO = 0.25;
const MAX_FIXED_BOTTOM_RATIO = 0.18;
const SCREENSHOT_BOTTOM_SAFE_INSET_RATIO = 0.045;
const FIXED_ROW_MAX_ERROR = 4.0;
const FIXED_EDGE_TOLERANCE = 3;
const MIN_FIXED_EDGE_HEIGHT = 6;
const MIN_MATCH_CONTENT_HEIGHT = 48;
const MIN_SCROLL_OFFSET = 4;
const MIN_SCROLL_OFFSET_RATIO = 0.015;
const MIN_SCREENSHOT_OVERLAP = 24;
const MIN_SCREENSHOT_OVERLAP_RATIO = 0.1;
const PROBE_HEIGHT_RATIO = 0.12;
const MIN_PROBE_HEIGHT = 16;
const MAX_PROBE_HEIGHT = 56;
const MIN_PROBE_DEVIATION = 6.0;
const OFFSET_CLUSTER_RADIUS = 2;
const MIN_TEMPLATE_SCORE = 0.6;
const MIN_OVERLAP_SCORE = 0.45;
const MAX_SCREENSHOT_ORDER_CANDIDATES = 256;
const PROBE_POSITIONS: number[] = [0.02, 0.14, 0.28, 0.44];

class Overlap {
  previousContentEnd: number = 0;
  nextOverlapEnd: number = 0;
  score: number = 0;
}

class Order {
  indices: number[] = [];
  overlaps: Overlap[] = [];

  minimumScore(): number {
    return this.overlaps.length === 0 ? 1 : Math.min(...this.overlaps.map((o: Overlap) => o.score));
  }

  score(): number {
    if (this.overlaps.length === 0) {
      return 0;
    }
    let s = 0;
    for (const o of this.overlaps) {
      s += o.score;
    }
    return s / this.overlaps.length;
  }
}

// gray of the inset area, INTER_AREA resize to 160 px wide, Sobel dy (CV_8U: negatives saturate to 0)
function prepareForMatching(img: Img): Gray {
  const inset = Math.round(img.w * MATCH_HORIZONTAL_INSET_RATIO);
  const rw = img.w - inset * 2;
  const g = img.gray();
  const th = Math.max(1, Math.round(img.h * MATCH_WIDTH / rw));
  const res = new Float32Array(MATCH_WIDTH * th);
  const sx = rw / MATCH_WIDTH;
  const sy = img.h / th;
  for (let y = 0; y < th; y++) {
    const y0 = y * sy;
    const y1 = (y + 1) * sy;
    for (let x = 0; x < MATCH_WIDTH; x++) {
      const x0 = x * sx;
      const x1 = (x + 1) * sx;
      let sum = 0;
      let area = 0;
      for (let yy = Math.floor(y0); yy < Math.ceil(y1) && yy < img.h; yy++) {
        const wy = Math.min(y1, yy + 1) - Math.max(y0, yy);
        for (let xx = Math.floor(x0); xx < Math.ceil(x1) && xx < rw; xx++) {
          const wx = Math.min(x1, xx + 1) - Math.max(x0, xx);
          const wgt = wx * wy;
          sum += g[yy * img.w + xx + inset] * wgt;
          area += wgt;
        }
      }
      res[y * MATCH_WIDTH + x] = Math.round(area > 0 ? sum / area : 0);
    }
  }
  const out = new Float32Array(MATCH_WIDTH * th);
  const W = MATCH_WIDTH;
  const at = (x: number, y: number): number => {
    const xx = x < 0 ? -x : (x >= W ? 2 * W - x - 2 : x);
    const yy = y < 0 ? -y : (y >= th ? 2 * th - y - 2 : y);
    return res[Math.max(0, Math.min(th - 1, yy)) * W + Math.max(0, Math.min(W - 1, xx))];
  };
  for (let y = 0; y < th; y++) {
    for (let x = 0; x < W; x++) {
      const v = (at(x - 1, y + 1) + 2 * at(x, y + 1) + at(x + 1, y + 1)) -
        (at(x - 1, y - 1) + 2 * at(x, y - 1) + at(x + 1, y - 1));
      out[y * W + x] = Math.max(0, Math.min(255, Math.round(v)));
    }
  }
  return new Gray(W, th, out);
}

function detectFixedEdge(prev: Gray, next: Gray, fromTop: boolean, limit: number): number {
  let lastMatching = -1;
  let misses = 0;
  for (let dist = 0; dist < limit; dist++) {
    const row = fromTop ? dist : prev.h - dist - 1;
    let diff = 0;
    for (let x = 0; x < prev.w; x++) {
      diff += Math.abs(prev.v[row * prev.w + x] - next.v[row * next.w + x]);
    }
    diff /= prev.w;
    if (diff <= FIXED_ROW_MAX_ERROR) {
      lastMatching = dist;
      misses = 0;
    } else if (++misses > FIXED_EDGE_TOLERANCE) {
      break;
    }
  }
  const size = lastMatching + 1;
  return size >= MIN_FIXED_EDGE_HEIGHT ? size : 0;
}

// TM_CCOEFF_NORMED of a full-width template (rows ty..ty+th of t) against rows sy.. of s
function ccoeff(s: Gray, sy: number, t: Gray, ty: number, th: number): number {
  const n = th * t.w;
  let st = 0;
  let ss = 0;
  for (let y = 0; y < th; y++) {
    for (let x = 0; x < t.w; x++) {
      st += t.v[(ty + y) * t.w + x];
      ss += s.v[(sy + y) * s.w + x];
    }
  }
  const mt = st / n;
  const ms = ss / n;
  let num = 0;
  let dt = 0;
  let ds = 0;
  for (let y = 0; y < th; y++) {
    for (let x = 0; x < t.w; x++) {
      const a = t.v[(ty + y) * t.w + x] - mt;
      const b = s.v[(sy + y) * s.w + x] - ms;
      num += a * b;
      dt += a * a;
      ds += b * b;
    }
  }
  const den = Math.sqrt(dt * ds);
  return den > 1e-9 ? num / den : 0;
}

function stdDev(g: Gray, y0: number, h: number): number {
  let s = 0;
  let s2 = 0;
  const n = h * g.w;
  for (let i = y0 * g.w; i < (y0 + h) * g.w; i++) {
    s += g.v[i];
    s2 += g.v[i] * g.v[i];
  }
  const m = s / n;
  return Math.sqrt(Math.max(0, s2 / n - m * m));
}

function offsetCandidate(prev: Gray, next: Gray, contentStart: number, contentEnd: number, minOffset: number,
  minOverlap: number, probe: number): number[] | undefined {
  const contentHeight = contentEnd - contentStart;
  const probeHeight = Math.max(MIN_PROBE_HEIGHT, Math.min(MAX_PROBE_HEIGHT, Math.round(contentHeight *
    PROBE_HEIGHT_RATIO)));
  const probeY = contentStart + Math.round((contentHeight - probeHeight) * probe);
  const searchStart = probeY + minOffset;
  const searchEnd = contentEnd - probeHeight;
  const maxOffset = contentHeight - minOverlap;
  if (searchEnd < searchStart || searchStart - probeY > maxOffset) {
    return undefined;
  }
  const actualEnd = Math.min(searchEnd, probeY + maxOffset);
  if (stdDev(next, probeY, probeHeight) < MIN_PROBE_DEVIATION) {
    return undefined;
  }
  let best = -2;
  let bestY = searchStart;
  for (let y = searchStart; y <= actualEnd; y++) {
    const v = ccoeff(prev, y, next, probeY, probeHeight);
    if (v > best) {
      best = v;
      bestY = y;
    }
  }
  return [bestY - probeY, best];
}

function findScreenshotOverlap(prevImg: Img, nextImg: Img, prev: Gray, next: Gray,
  safeEndInsetRatio: number): Overlap | undefined {
  if (prev.w !== next.w || prev.h !== next.h) {
    return undefined;
  }
  const fixedTop = detectFixedEdge(prev, next, true, Math.round(prev.h * MAX_FIXED_TOP_RATIO));
  const fixedBottom = detectFixedEdge(prev, next, false, Math.round(prev.h * MAX_FIXED_BOTTOM_RATIO));
  const contentEnd = prev.h - fixedBottom;
  const contentHeight = contentEnd - fixedTop;
  if (contentHeight < MIN_MATCH_CONTENT_HEIGHT) {
    return undefined;
  }
  const minOffset = Math.max(MIN_SCROLL_OFFSET, Math.round(contentHeight * MIN_SCROLL_OFFSET_RATIO));
  const minOverlap = Math.max(MIN_SCREENSHOT_OVERLAP, Math.round(contentHeight * MIN_SCREENSHOT_OVERLAP_RATIO));
  const cands: number[][] = [];
  for (const pos of PROBE_POSITIONS) {
    const c = offsetCandidate(prev, next, fixedTop, contentEnd, minOffset, minOverlap, pos);
    if (c) {
      cands.push(c);
    }
  }
  if (cands.length === 0) {
    return undefined;
  }
  let best = cands[0];
  let bestCluster = -1;
  for (const c of cands) {
    const cluster = cands.filter((o: number[]) => Math.abs(c[0] - o[0]) <= OFFSET_CLUSTER_RADIUS).length;
    if (cluster > bestCluster || (cluster === bestCluster && c[1] > best[1])) {
      best = c;
      bestCluster = cluster;
    }
  }
  if (best[1] < MIN_TEMPLATE_SCORE) {
    return undefined;
  }
  const overlapHeight = contentEnd - fixedTop - best[0];
  if (overlapHeight < MIN_SCREENSHOT_OVERLAP) {
    return undefined;
  }
  const overlapScore = ccoeff(prev, fixedTop + best[0], next, fixedTop, overlapHeight);
  if (overlapScore < MIN_OVERLAP_SCORE) {
    return undefined;
  }
  const scaleY = prevImg.h / prev.h;
  const originalOffset = Math.round(best[0] * scaleY);
  const assemblyFixedBottom = (fixedTop > 0 || fixedBottom > 0) ?
    Math.max(fixedBottom, Math.round(prev.h * safeEndInsetRatio)) : 0;
  const originalFixedBottom = Math.round(assemblyFixedBottom * scaleY);
  const o = new Overlap();
  o.previousContentEnd = prevImg.h - originalFixedBottom;
  o.nextOverlapEnd = Math.max(1, Math.min(nextImg.h - 1, o.previousContentEnd - originalOffset));
  o.score = overlapScore;
  return o;
}

function findScreenshotOrder(images: Img[], prepared: Gray[], safeEndInsetRatio: number): Order | undefined {
  const n = images.length;
  const cache = new Map<string, Overlap | null>();
  const overlap = (from: number, to: number): Overlap | undefined => {
    const k = `${from}-${to}`;
    if (!cache.has(k)) {
      cache.set(k, findScreenshotOverlap(images[from], images[to], prepared[from], prepared[to], safeEndInsetRatio) ??
        null);
    }
    return cache.get(k) ?? undefined;
  };
  const original: Overlap[] = [];
  let all = true;
  for (let i = 0; i < n - 1; i++) {
    const o = overlap(i, i + 1);
    if (!o) {
      all = false;
      break;
    }
    original.push(o);
  }
  if (all) {
    const r = new Order();
    r.indices = images.map((_i: Img, k: number) => k);
    r.overlaps = original;
    return r;
  }
  let cands: Order[] = images.map((_i: Img, k: number) => {
    const o = new Order();
    o.indices = [k];
    return o;
  });
  for (let step = 0; step < n - 1; step++) {
    const nextCands: Order[] = [];
    for (const c of cands) {
      for (let k = 0; k < n; k++) {
        if (c.indices.indexOf(k) >= 0) {
          continue;
        }
        const o = overlap(c.indices[c.indices.length - 1], k);
        if (!o) {
          continue;
        }
        const nc = new Order();
        nc.indices = c.indices.concat([k]);
        nc.overlaps = c.overlaps.concat([o]);
        nextCands.push(nc);
      }
    }
    nextCands.sort((a: Order, b: Order) => (b.minimumScore() - a.minimumScore()) || (b.score() - a.score()));
    cands = nextCands.slice(0, MAX_SCREENSHOT_ORDER_CANDIDATES);
    if (cands.length === 0) {
      return undefined;
    }
  }
  return cands.length > 0 ? cands[0] : undefined;
}

function vconcat(parts: Img[]): Img {
  const w = parts[0].w;
  let h = 0;
  for (const p of parts) {
    h += p.h;
  }
  const out = new Img(w, h);
  let off = 0;
  for (const p of parts) {
    out.data.set(p.data, off);
    off += p.data.length;
  }
  return out;
}

function stitchScreenshots(images: Img[], transpose: boolean, safeEndInsetRatio: number): Img[] | undefined {
  const oriented = transpose ? images.map((i: Img) => i.transposed()) : images;
  const prepared = oriented.map((i: Img) => prepareForMatching(i));
  const order = findScreenshotOrder(oriented, prepared, safeEndInsetRatio);
  if (!order) {
    return undefined;
  }
  const segments: Img[] = [];
  order.indices.forEach((imageIndex: number, index: number) => {
    const im = oriented[imageIndex];
    const start = index === 0 ? 0 : order.overlaps[index - 1].nextOverlapEnd;
    const end = index === order.indices.length - 1 ? im.h : order.overlaps[index].previousContentEnd;
    if (end > start) {
      segments.push(im.rows(start, end));
    }
  });
  if (segments.length < 2) {
    return undefined;
  }
  const combined = vconcat(segments);
  const result = transpose ? combined.transposed() : combined;
  // the score travels as a 1x1 image
  const score = new Img(1, 1);
  score.data[0] = Math.round(order.score() * 255);
  return [result, score];
}

function cvScreenshot(images: Img[], p: StitchParams): Img | undefined {
  if (images.length < 2) {
    return undefined;
  }
  if (images.some((i: Img) => i.w !== images[0].w || i.h !== images[0].h)) {
    return undefined;
  }
  const a = stitchScreenshots(images, false, SCREENSHOT_BOTTOM_SAFE_INSET_RATIO);
  const b = stitchScreenshots(images, true, 0);
  let best: Img[] | undefined = a;
  if (b && (!a || b[1].data[0] > a[1].data[0])) {
    best = b;
  }
  if (!best) {
    return undefined;
  }
  return p.cropToContent ? cropToOpaque(best[0]) : best[0];
}

// CvStitchHelper.cvCombine on raw RGBA buffers (runs in a TaskPool worker: see StitchTask.ets).
// Returns [w, h] (Int32) + RGBA, or an empty buffer when the images could not be stitched.
export function autoStitchBuffers(mode: number, bufs: ArrayBuffer[], ws: number[], hs: number[],
  blendRadius: number, cropToContent: boolean): ArrayBuffer {
  const p = new StitchParams();
  p.mode = mode;
  p.blendRadius = blendRadius;
  p.cropToContent = cropToContent;
  const images = bufs.map((b: ArrayBuffer, i: number) => new Img(ws[i], hs[i], new Uint8Array(b)));
  let res: Img | undefined = undefined;
  if (mode === MODE_SCREENSHOT) {
    res = cvScreenshot(images, p);
  } else if (mode === MODE_PANORAMA) {
    res = cvPanorama(images, p);
  } else {
    res = cvStitch(images, p);
  }
  if (!res) {
    return new ArrayBuffer(0);
  }
  const out = new ArrayBuffer(8 + res.w * res.h * 4);
  const head = new Int32Array(out, 0, 2);
  head[0] = res.w;
  head[1] = res.h;
  new Uint8Array(out, 8).set(res.data.subarray(0, res.w * res.h * 4));
  return out;
}

// runs autoStitchBuffers off the UI thread (the tool passes a TaskPool runner)
export type AutoRunner = (mode: number, bufs: ArrayBuffer[], ws: number[], hs: number[], blendRadius: number,
  cropToContent: boolean) => Promise<ArrayBuffer>;

async function combineAuto(srcs: image.PixelMap[], p: StitchParams, scale: number,
  onProgress: () => void, runner?: AutoRunner): Promise<image.PixelMap> {
  const inputs: Img[] = [];
  for (const s of srcs) {
    inputs.push(await autoInput(s, scale, p));
    onProgress();
  }
  const bufs = inputs.map((i: Img) => i.data.buffer.slice(i.data.byteOffset, i.data.byteOffset + i.w * i.h * 4) as
    ArrayBuffer);
  const ws = inputs.map((i: Img) => i.w);
  const hs = inputs.map((i: Img) => i.h);
  const out = runner ? await runner(p.mode, bufs, ws, hs, p.blendRadius, p.cropToContent) :
    autoStitchBuffers(p.mode, bufs, ws, hs, p.blendRadius, p.cropToContent);
  let pm: image.PixelMap;
  if (out.byteLength > 8) {
    const head = new Int32Array(out, 0, 2);
    pm = await fromImg(new Img(head[0], head[1], new Uint8Array(out, 8)));
  } else if (inputs.length > 0) {
    pm = await fromImg(inputs[0]);
  } else {
    pm = await newPm(1, 1);
  }
  // Trickle.drawColorBehind
  if (((p.bg >>> 24) & 0xFF) !== 0) {
    const s = sizeOf(pm);
    const out = await newPm(s.width, s.height);
    const c = new drawing.Canvas(out);
    c.drawColor(argb(p.bg), drawing.BlendMode.SRC_OVER);
    c.drawImage(pm, 0, 0);
    return out;
  }
  return pm;
}

// ImageCombiner.combineImages
export async function combineImages(srcs: image.PixelMap[], p: StitchParams, scale: number,
  onProgress: () => void = () => {
  }, runner?: AutoRunner): Promise<image.PixelMap> {
  if (p.isAuto()) {
    return combineAuto(srcs, p, scale, onProgress, runner);
  }
  return combineNormal(srcs, p, scale, onProgress);
}
