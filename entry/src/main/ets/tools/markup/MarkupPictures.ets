// Picture / sticker layer bitmaps: the source loads them with Coil at size(1600) (an SVG emoji is rasterised to
// 1600 px, a bigger photo is downsampled to fit 1600 px). Cached per source.
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { emojiBytes } from '../../common/Emoji';

export class PictureCache {
  pixelMap?: image.PixelMap;
  width: number = 0;
  height: number = 0;
}

const cache: Map<string, PictureCache> = new Map();
const MAX = 1600;

// Android projects store stickers as file:///android_asset/svg/<category>/<name>.svg; ours are rawfile paths
// emoji_svg/<category>/<name>.svg
export function stickerRawPath(data: string): string {
  const marker = '/android_asset/svg/';
  const i = data.indexOf(marker);
  if (i >= 0) {
    return 'emoji_svg/' + data.substring(i + marker.length);
  }
  return data;
}

export function stickerAndroidUri(data: string): string {
  if (data.startsWith('emoji_svg/')) {
    return 'file:///android_asset/svg/' + data.substring('emoji_svg/'.length);
  }
  return data;
}

// the image decoder needs width / height on the root <svg>: Coil rasterises an SVG to size(1600), so the viewBox
// is scaled to 1600 px on its longer side
function sizedSvg(bytes: Uint8Array): ArrayBuffer {
  let s = new util.TextDecoder('utf-8').decodeToString(bytes);
  const open = s.indexOf('<svg');
  const end = open >= 0 ? s.indexOf('>', open) : -1;
  if (open >= 0 && end > open) {
    let tag = s.substring(open, end);
    const vb = /viewBox\s*=\s*["']([^"']+)["']/.exec(tag);
    let w = MAX;
    let h = MAX;
    if (vb !== null) {
      const p = vb[1].trim().split(/[\s,]+/).map((v: string) => parseFloat(v));
      if (p.length === 4 && p[2] > 0 && p[3] > 0) {
        const k = MAX / Math.max(p[2], p[3]);
        w = Math.round(p[2] * k);
        h = Math.round(p[3] * k);
      }
    }
    tag = tag.replace(/\s(width|height)\s*=\s*["'][^"']*["']/g, '');
    tag = `${tag} width="${w}" height="${h}"`;
    s = s.substring(0, open) + tag + s.substring(end);
  }
  const out = new util.TextEncoder().encodeInto(s);
  return out.buffer.slice(out.byteOffset, out.byteOffset + out.byteLength) as ArrayBuffer;
}

async function decode(src: image.ImageSource, svg: boolean): Promise<PictureCache | undefined> {
  const info = await src.getImageInfo();
  let w = info.size.width;
  let h = info.size.height;
  if (w <= 0 || h <= 0) {
    w = MAX;
    h = MAX;
  }
  const k = svg ? MAX / Math.max(w, h) : Math.min(1, MAX / Math.max(w, h));
  const dw = Math.max(1, Math.round(w * k));
  const dh = Math.max(1, Math.round(h * k));
  const pm = await src.createPixelMap({ desiredSize: { width: dw, height: dh }, editable: true });
  const pi = pm.getImageInfoSync();
  const res = new PictureCache();
  res.pixelMap = pm;
  res.width = pi.size.width;
  res.height = pi.size.height;
  return res;
}

export async function loadPicture(data: string, sticker: boolean): Promise<PictureCache | undefined> {
  const hit = cache.get(data);
  if (hit !== undefined) {
    return hit;
  }
  let res: PictureCache | undefined = undefined;
  try {
    if (sticker || data.startsWith('emoji_svg/') || data.indexOf('/android_asset/svg/') >= 0) {
      const bytes = emojiBytes(stickerRawPath(data));
      if (bytes !== undefined) {
        const buf = sizedSvg(bytes);
        const src = image.createImageSource(buf);
        res = await decode(src, true);
        src.release();
      }
    } else {
      const f = fs.openSync(data, fs.OpenMode.READ_ONLY);
      try {
        const src = image.createImageSource(f.fd);
        res = await decode(src, false);
        src.release();
      } finally {
        fs.closeSync(f);
      }
    }
  } catch (e) {
    res = undefined;
  }
  if (res !== undefined) {
    cache.set(data, res);
  }
  return res;
}
