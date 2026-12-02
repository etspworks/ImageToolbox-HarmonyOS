// Port of feature/photomosaic: PhotomosaicParams, AdaptiveTileLayout (rows of tiles whose height follows the
// target's detail, tiles chosen by Lab distance with a repeat distance) and AndroidPhotomosaicMaker (tile
// sampling, Lab averages, drawing, colour blend of the target over the tiles).
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { fileIo as fs } from '@kit.CoreFileKit';

export const MIN_COLUMNS = 10;
export const MAX_COLUMNS = 100;
export const MIN_TILES = 10;
export const MAX_TILES = 500;
export const DEFAULT_COLOR_BLEND = 0.12;
export const MAX_COLOR_BLEND = 0.6;
export const MAX_REPEAT_DISTANCE = 10;

const PREVIEW_TILE_SIZE = 48;
export const PREVIEW_TARGET_SIZE = 1024;
export const MAX_OUTPUT_SIZE = 4096;
const MIN_TILE_SIZE = 32;
const MAX_TILE_SIZE = 192;
const MAX_TILE_MEMORY_BYTES = 24 * 1024 * 1024;
const MIN_VISIBLE_ALPHA = 16;
const COLOR_SAMPLE_DIVISOR = 256;
const DETAIL_SAMPLE_COUNT = 24;
const DETAIL_OFFSET_DIVISOR = 128;
const DETAIL_GAIN = 4;
const MIN_ROW_SCALE = 0.65;
const MAX_ROW_SCALE = 1.5;
const MIN_ASPECT_RATIO = 0.05;

export class PhotomosaicParams {
  columns: number = 40;
  colorBlend: number = DEFAULT_COLOR_BLEND;
  repeatDistance: number = 2;
  maxTiles: number = 300;

  copy(): PhotomosaicParams {
    const p = new PhotomosaicParams();
    p.columns = this.columns;
    p.colorBlend = this.colorBlend;
    p.repeatDistance = this.repeatDistance;
    p.maxTiles = this.maxTiles;
    return p;
  }

  equals(o: PhotomosaicParams): boolean {
    return this.columns === o.columns && this.colorBlend === o.colorBlend &&
      this.repeatDistance === o.repeatDistance && this.maxTiles === o.maxTiles;
  }

  normalized(): PhotomosaicParams {
    const p = this.copy();
    p.columns = Math.min(MAX_COLUMNS, Math.max(MIN_COLUMNS, p.columns));
    p.colorBlend = Math.min(MAX_COLOR_BLEND, Math.max(0, p.colorBlend));
    p.repeatDistance = Math.min(MAX_REPEAT_DISTANCE, Math.max(0, p.repeatDistance));
    p.maxTiles = Math.min(MAX_TILES, Math.max(MIN_TILES, p.maxTiles));
    return p;
  }
}

class Lab {
  l: number;
  a: number;
  b: number;

  constructor(l: number, a: number, b: number) {
    this.l = l;
    this.a = a;
    this.b = b;
  }

  dist(o: Lab): number {
    return (this.l - o.l) * (this.l - o.l) + (this.a - o.a) * (this.a - o.a) + (this.b - o.b) * (this.b - o.b);
  }
}

function rgbToLab(red: number, green: number, blue: number): Lab {
  const lin = (c: number): number => {
    const v = c / 255;
    return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  };
  const r = lin(red);
  const g = lin(green);
  const b = lin(blue);
  const x = (r * 0.4124564 + g * 0.3575761 + b * 0.1804375) / 0.95047;
  const y = r * 0.2126729 + g * 0.7151522 + b * 0.0721750;
  const z = (r * 0.0193339 + g * 0.1191920 + b * 0.9503041) / 1.08883;
  const f = (v: number): number => v > 0.008856 ? Math.cbrt(v) : 7.787 * v + 16 / 116;
  const fx = f(x);
  const fy = f(y);
  const fz = f(z);
  return new Lab(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz));
}

// RGBA pixels of a picture
class Pixels {
  w: number;
  h: number;
  px: Uint8Array;

  constructor(w: number, h: number, px: Uint8Array) {
    this.w = w;
    this.h = h;
    this.px = px;
  }

  static async of(pm: image.PixelMap): Promise<Pixels> {
    const info = pm.getImageInfoSync();
    const buf = new ArrayBuffer(info.size.width * info.size.height * 4);
    await pm.readPixelsToBuffer(buf);
    return new Pixels(info.size.width, info.size.height, new Uint8Array(buf));
  }
}

// imageGetter.getImage(uri, size): the picture fitting in size x size (never upscaled), RGBA
export async function loadFitted(uri: string, size: number): Promise<image.PixelMap | undefined> {
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const src = image.createImageSource(f.fd);
      try {
        const info = await src.getImageInfo();
        let w = info.size.width;
        let h = info.size.height;
        if (w > size || h > size) {
          const k = Math.min(size / w, size / h);
          w = Math.max(1, Math.round(w * k));
          h = Math.max(1, Math.round(h * k));
        }
        return await src.createPixelMap({
          desiredSize: { width: w, height: h }, desiredPixelFormat: image.PixelMapFormat.RGBA_8888
        });
      } finally {
        await src.release();
      }
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
    return undefined;
  }
}

class Tile {
  pm: image.PixelMap;
  color: Lab;
  aspect: number;

  constructor(pm: image.PixelMap, color: Lab, aspect: number) {
    this.pm = pm;
    this.color = color;
    this.aspect = aspect;
  }
}

function averageLab(p: Pixels): Lab {
  let r = 0;
  let g = 0;
  let b = 0;
  let n = 0;
  for (let i = 0; i < p.px.length; i += 4) {
    if (p.px[i + 3] > MIN_VISIBLE_ALPHA) {
      r += p.px[i];
      g += p.px[i + 1];
      b += p.px[i + 2];
      n++;
    }
  }
  if (n === 0) {
    return new Lab(0, 0, 0);
  }
  return rgbToLab(Math.floor(r / n), Math.floor(g / n), Math.floor(b / n));
}

function averageLabAt(p: Pixels, x: number, y: number, radius: number): Lab {
  let r = 0;
  let g = 0;
  let b = 0;
  let n = 0;
  for (let sy = Math.max(0, y - radius); sy <= Math.min(p.h - 1, y + radius); sy++) {
    for (let sx = Math.max(0, x - radius); sx <= Math.min(p.w - 1, x + radius); sx++) {
      const i = (sy * p.w + sx) * 4;
      r += p.px[i];
      g += p.px[i + 1];
      b += p.px[i + 2];
      n++;
    }
  }
  return rgbToLab(Math.floor(r / n), Math.floor(g / n), Math.floor(b / n));
}

function lum(p: Pixels, x: number, y: number): number {
  const i = (y * p.w + x) * 4;
  return Math.round(p.px[i] * 0.2126 + p.px[i + 1] * 0.7152 + p.px[i + 2] * 0.0722);
}

function detailAt(p: Pixels, y: number): number {
  const step = Math.max(1, Math.floor(p.w / DETAIL_SAMPLE_COUNT));
  const offset = Math.max(1, Math.floor(Math.min(p.w, p.h) / DETAIL_OFFSET_DIVISOR));
  const sy = Math.min(p.h - 1, Math.max(0, y));
  let diff = 0;
  let count = 0;
  for (let x = 0; x < p.w; x += step) {
    const c = lum(p, x, sy);
    const hz = lum(p, Math.min(p.w - 1, x + offset), sy);
    const v = lum(p, x, Math.min(p.h - 1, sy + offset));
    diff += Math.abs(c - hz) + Math.abs(c - v);
    count += 2;
  }
  return Math.min(1, Math.max(0, diff / (count * 255) * DETAIL_GAIN));
}

class Placement {
  tile: number = 0;
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;
}

// AdaptiveTileLayout.selectTile
function selectTile(target: Lab, tiles: Tile[], lastUsed: number[], index: number, repeatDistance: number): number {
  const d = Math.max(0, repeatDistance);
  let candidates: number[] = [];
  for (let i = 0; i < tiles.length; i++) {
    if (index - lastUsed[i] > d) {
      candidates.push(i);
    }
  }
  if (candidates.length === 0) {
    let safest = -Infinity;
    for (let i = 0; i < tiles.length; i++) {
      safest = Math.max(safest, index - lastUsed[i]);
    }
    for (let i = 0; i < tiles.length; i++) {
      if (index - lastUsed[i] === safest) {
        candidates.push(i);
      }
    }
  }
  let best = candidates[0];
  let bestD = Infinity;
  for (const i of candidates) {
    const dd = target.dist(tiles[i].color);
    if (dd < bestD) {
      bestD = dd;
      best = i;
    }
  }
  return best;
}

function layout(target: Pixels, columns: number, tiles: Tile[], repeatDistance: number, radius: number): Placement[] {
  const w = target.w;
  const h = target.h;
  const placements: Placement[] = [];
  const lastUsed: number[] = tiles.map(() => -2147483648);
  const baseRow = w / columns;
  let top = 0;
  while (top < h) {
    const detail = Math.min(1, Math.max(0, detailAt(target,
      Math.min(h - 1, Math.max(0, Math.round(top + baseRow / 2))))));
    const desired = baseRow * (MAX_ROW_SCALE - detail * (MAX_ROW_SCALE - MIN_ROW_SCALE));
    const targetSum = w / desired;
    const row: number[] = [];
    let sum = 0;
    while (sum < targetSum || row.length === 0) {
      const ex = Math.min(w - 1, Math.max(0, Math.round(sum / targetSum * w)));
      const ey = Math.min(h - 1, Math.max(0, Math.round(top + desired / 2)));
      const t = selectTile(averageLabAt(target, ex, ey, radius), tiles, lastUsed, placements.length + row.length,
        repeatDistance);
      row.push(t);
      lastUsed[t] = placements.length + row.length - 1;
      sum += Math.max(MIN_ASPECT_RATIO, tiles[t].aspect);
    }
    const rowH = w / sum;
    let left = 0;
    let acc = 0;
    row.forEach((t: number, i: number) => {
      acc += Math.max(MIN_ASPECT_RATIO, tiles[t].aspect);
      const right = i === row.length - 1 ? w : w * acc / sum;
      const p = new Placement();
      p.tile = t;
      p.left = left;
      p.top = top;
      p.right = right;
      p.bottom = top + rowH;
      placements.push(p);
      left = right;
    });
    top += rowH;
  }
  return placements;
}

export class MosaicProgress {
  cancelled: boolean = false;
  onProgress: (done: number, total: number) => void = () => {
  };
}

// PhotomosaicMaker.create(target, tileUris, params, preview)
export async function createPhotomosaic(target: image.PixelMap, tileUris: string[], params: PhotomosaicParams,
  preview: boolean, progress: MosaicProgress): Promise<image.PixelMap | undefined> {
  const p = params.normalized();
  const tp = await Pixels.of(target);
  const columns = Math.min(p.columns, tp.w);
  const requested = tileUris.filter((u: string, i: number) => tileUris.indexOf(u) === i).slice(0, p.maxTiles);
  let sample = PREVIEW_TILE_SIZE;
  if (!preview) {
    const desired = Math.min(MAX_TILE_SIZE, Math.max(MIN_TILE_SIZE, Math.floor(tp.w / columns)));
    const memorySafe = Math.floor(Math.sqrt(MAX_TILE_MEMORY_BYTES / (Math.max(1, requested.length) * 4)));
    sample = Math.min(desired, Math.max(MIN_TILE_SIZE, memorySafe));
  }
  const tiles: Tile[] = [];
  for (const u of requested) {
    if (progress.cancelled) {
      return undefined;
    }
    // getImage(size = sample * 2) then scaleImage(sample, sample, Flexible): fitted into sample x sample
    const big = await loadFitted(u, sample * 2);
    if (big === undefined) {
      continue;
    }
    const info = big.getImageInfoSync();
    const k = Math.min(sample / info.size.width, sample / info.size.height);
    const tw = Math.max(1, Math.round(info.size.width * k));
    const th = Math.max(1, Math.round(info.size.height * k));
    await big.scale(tw / info.size.width, th / info.size.height, image.AntiAliasingLevel.MEDIUM);
    const px = await Pixels.of(big);
    tiles.push(new Tile(big, averageLab(px), px.w / px.h));
  }
  if (tiles.length === 0) {
    return undefined;
  }
  const radius = Math.max(1, Math.floor(Math.min(tp.w, tp.h) / COLOR_SAMPLE_DIVISOR));
  const placements = layout(tp, columns, tiles, p.repeatDistance, radius);
  const total = requested.length + placements.length;
  progress.onProgress(requested.length, total);
  const out = await image.createPixelMap(new ArrayBuffer(tp.w * tp.h * 4), {
    size: { width: tp.w, height: tp.h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
  });
  const canvas = new drawing.Canvas(out);
  const sampling = new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR);
  canvas.drawImageRect(target, { left: 0, top: 0, right: tp.w, bottom: tp.h }, sampling);
  for (let i = 0; i < placements.length; i++) {
    if (progress.cancelled) {
      return undefined;
    }
    const pl = placements[i];
    canvas.drawImageRect(tiles[pl.tile].pm, { left: pl.left, top: pl.top, right: pl.right, bottom: pl.bottom },
      sampling);
    if (i % 50 === 0) {
      progress.onProgress(requested.length + i + 1, total);
    }
  }
  if (p.colorBlend > 0) {
    const brush = new drawing.Brush();
    brush.setAlpha(Math.round(p.colorBlend * 255));
    canvas.saveLayer(null, brush);
    canvas.drawImageRect(target, { left: 0, top: 0, right: tp.w, bottom: tp.h }, sampling);
    canvas.restore();
  }
  progress.onProgress(total, total);
  tiles.forEach((t: Tile) => t.pm.release());
  return out;
}
