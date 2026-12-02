// PNG Lossy / OxiPNG / ImageQuant: the pixel work (quantise, map, filter) runs in a TaskPool worker - on the UI
// thread large images trip the 6 s THREAD_BLOCK watchdog (see GifTask.ets).
import { taskpool } from '@kit.ArkTS';
import { zlib } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { rgbaBytes } from './Encoders';
import { assemblePng, preparePng } from './PngEncoder';

@Concurrent
function pngTask(buf: ArrayBuffer, w: number, h: number, mode: number, maxColors: number, effort: number,
  quality: number): ArrayBuffer {
  return preparePng(buf, w, h, mode, maxColors, effort, quality);
}

export async function encodePngVariant(pm: image.PixelMap, mode: number, maxColors: number, effort: number,
  quality: number, level?: zlib.CompressLevel): Promise<ArrayBuffer> {
  const s = pm.getImageInfoSync().size;
  const prepared = await taskpool.execute(new taskpool.Task(pngTask, rgbaBytes(pm), s.width, s.height, mode,
    maxColors, effort, quality)) as ArrayBuffer;
  return assemblePng(prepared, s.width, s.height, mode, effort, level);
}
