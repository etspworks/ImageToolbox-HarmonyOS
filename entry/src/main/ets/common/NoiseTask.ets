// Noise generation runs in a TaskPool worker (the source generates on the default dispatcher); a full 8192 px
// image on the UI thread would trip the THREAD_BLOCK watchdog.
import { taskpool } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { NoiseParams, noiseRgba } from './FastNoise';

@Concurrent
function noiseTask(arr: number[], w: number, h: number, outW: number, outH: number): ArrayBuffer {
  return noiseRgba(arr, w, h, outW, outH);
}

// the noise image of w x h, rendered at outW x outH (the full size when omitted)
export async function generateNoise(p: NoiseParams, w: number, h: number, outW?: number,
  outH?: number): Promise<image.PixelMap> {
  const ow = Math.max(1, Math.round(outW ?? w));
  const oh = Math.max(1, Math.round(outH ?? h));
  const task = new taskpool.Task(noiseTask, p.toArray(), Math.max(1, w), Math.max(1, h), ow, oh);
  const buf = await taskpool.execute(task) as ArrayBuffer;
  return image.createPixelMap(buf, {
    size: { width: ow, height: oh },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
}
