// Port of feature/filters UiFilterMask + AndroidFilterMaskApplier: a mask = the paths drawn on the picture (in the
// coordinates of the canvas they were drawn on), the filters for that area and the inverse fill type. Applying it:
// the filters over the whole picture, clipped to the drawn area (SRC_IN, or SRC_OUT when inverse), drawn over the
// picture; several masks fold one after another.
import { drawing } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import { PathPaint } from '../draw/DrawTypes';
import { drawPathPaint, DrawResources, newPixelMap, pixelMapFromBgra, readBgra } from '../draw/DrawEngine';
import { FilterInstance, toSteps } from './FilterModel';
import { applyChain } from './FilterTask';

export class FilterMask {
  paths: PathPaint[];
  filters: FilterInstance[];
  inverse: boolean;

  constructor(paths: PathPaint[], filters: FilterInstance[], inverse: boolean) {
    this.paths = paths;
    this.filters = filters;
    this.inverse = inverse;
  }

  copy(): FilterMask {
    return new FilterMask(this.paths.slice(), this.filters.map((f: FilterInstance) => f.snapshot()), this.inverse);
  }

  // the mask colour = the colour of its paths
  color(fallback: number): number {
    for (const p of this.paths) {
      if (!p.isErasing) {
        return p.drawColor;
      }
    }
    return fallback;
  }
}

const res: DrawResources = new DrawResources();

// the coverage of the mask paths on a w x h canvas (alpha 0..255 per pixel)
async function maskCoverage(paths: PathPaint[], w: number, h: number): Promise<Uint8Array> {
  const pm = await newPixelMap(w, h);
  const canvas = new drawing.Canvas(pm);
  for (const pp of paths) {
    drawPathPaint(canvas, pp, w, h, res);
  }
  const buf = new Uint8Array(readBgra(pm));
  pm.release();
  const out = new Uint8Array(w * h);
  for (let i = 0, j = 3; i < out.length; i++, j += 4) {
    out[i] = buf[j];
  }
  return out;
}

// filterByMask: picture + (filtered clipped to the mask) on top; the picture itself is not changed
export async function applyMask(picture: image.PixelMap, mask: FilterMask, scale: number): Promise<image.PixelMap> {
  const steps = toSteps(mask.filters);
  if (steps.length === 0 || mask.paths.length === 0 && !mask.inverse) {
    return picture;
  }
  const info = picture.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const filtered = await applyChain(picture, steps, scale);
  const cov = await maskCoverage(mask.paths, w, h);
  const o = new Uint8Array(readBgra(picture));
  const f = new Uint8Array(readBgra(filtered));
  // readPixels always gives BGRA_8888, whatever the PixelMap's own format
  if (filtered !== picture) {
    filtered.release();
  }
  // premultiplied: clipped = f * a; out = clipped + o * (1 - clippedAlpha)
  for (let i = 0, j = 0; i < cov.length; i++, j += 4) {
    let a = cov[i] / 255;
    if (mask.inverse) {
      a = 1 - a;
    }
    if (a <= 0) {
      continue;
    }
    const ca = f[j + 3] * a;
    const keep = 1 - ca / 255;
    o[j] = Math.min(255, Math.round(f[j] * a + o[j] * keep));
    o[j + 1] = Math.min(255, Math.round(f[j + 1] * a + o[j + 1] * keep));
    o[j + 2] = Math.min(255, Math.round(f[j + 2] * a + o[j + 2] * keep));
    o[j + 3] = Math.min(255, Math.round(ca + o[j + 3] * keep));
  }
  return pixelMapFromBgra(o.buffer as ArrayBuffer, w, h);
}

// filterByMasks: the masks applied in order
export async function applyMasks(picture: image.PixelMap, masks: FilterMask[], scale: number): Promise<image.PixelMap> {
  let cur = picture;
  for (const m of masks) {
    const next = await applyMask(cur, m, scale);
    if (cur !== picture && next !== cur) {
      cur.release();
    }
    cur = next;
  }
  return cur;
}

// a BGRA copy of a picture (the source of a mask preview must not be released by the fold)
export async function copyPicture(pm: image.PixelMap): Promise<image.PixelMap> {
  const info = pm.getImageInfoSync();
  return pixelMapFromBgra(readBgra(pm), info.size.width, info.size.height);
}
