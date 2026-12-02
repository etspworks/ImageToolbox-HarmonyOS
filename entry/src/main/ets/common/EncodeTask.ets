// BMP / TIFF / QOI / GIF writing in a TaskPool worker: on the UI thread a 3000 x 2000 image blocked it for over
// 6 s and HarmonyOS killed the app (THREAD_BLOCK_6S). Only the pixel read stays on the caller's thread.
import { taskpool } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import {
  bmpFromRgba, gifFromRgba, qoiFromRgba, rgbaFromBgra, tiffContainer, tiffFromRgba, tiffLzw, tiffPackBits
} from './Encoders';

@Concurrent
function encodeRawTask(kind: string, buf: ArrayBuffer, w: number, h: number, premul: boolean): ArrayBuffer {
  const p = rgbaFromBgra(buf, w, h, premul);
  if (kind === 'bmp') {
    return bmpFromRgba(p);
  } else if (kind === 'tiff') {
    return tiffFromRgba(p);
  } else if (kind === 'tiff-lzw') {
    return tiffContainer(w, h, 4, tiffLzw(p.data), 5, 2);
  } else if (kind === 'tiff-packbits') {
    return tiffContainer(w, h, 4, tiffPackBits(p.data, w * 4), 32773, 2);
  } else if (kind === 'rgba') {
    const raw = new Uint8Array(p.data.length);
    raw.set(p.data);
    return raw.buffer as ArrayBuffer;
  } else if (kind === 'qoi') {
    return qoiFromRgba(p);
  }
  return gifFromRgba(p);
}

export async function encodeRawAsync(pm: image.PixelMap, kind: string): Promise<ArrayBuffer> {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(w * h * 4);
  pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  const task = new taskpool.Task(encodeRawTask, kind, buf, w, h, info.alphaType === image.AlphaType.PREMUL);
  return await taskpool.execute(task) as ArrayBuffer;
}
