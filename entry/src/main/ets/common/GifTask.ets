// Animated GIF encoding (colour quantization + LZW per frame) is pure computation: on the UI thread big frames
// trip the 6 s THREAD_BLOCK watchdog, so it runs in TaskPool workers (the source encodes on a background dispatcher).
// Every frame has its own local colour table, so the frames are independent: one task per frame, run in parallel,
// and the chunks are joined in order behind the header. Only the raw pixel read stays on the caller's thread.
import { taskpool } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { gifAnimHeader, gifFrameChunk } from './Encoders';

@Concurrent
function gifFrameTask(bgra: ArrayBuffer, w: number, h: number, premul: boolean, delayMs: number,
  dispose: number): ArrayBuffer {
  return gifFrameChunk(bgra, w, h, premul, delayMs, dispose);
}

export async function encodeGifAnimation(frames: image.PixelMap[], delaysMs: number[], loop: number,
  dispose: number): Promise<ArrayBuffer> {
  const s = frames[0].getImageInfoSync().size;
  const jobs: Promise<Object>[] = frames.map((pm: image.PixelMap, i: number) => {
    const info = pm.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    const buf = new ArrayBuffer(w * h * 4);
    pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
    const task = new taskpool.Task(gifFrameTask, buf, w, h, info.alphaType === image.AlphaType.PREMUL,
      delaysMs[i] ?? 100, dispose);
    // the pixel buffer moves to the worker instead of being copied
    task.setTransferList([buf]);
    return taskpool.execute(task);
  });
  const chunks = (await Promise.all(jobs)) as ArrayBuffer[];
  const header = gifAnimHeader(s.width, s.height, loop);
  let total = header.byteLength + 1;
  chunks.forEach((c: ArrayBuffer) => {
    total += c.byteLength;
  });
  const out = new Uint8Array(total);
  out.set(new Uint8Array(header), 0);
  let at = header.byteLength;
  chunks.forEach((c: ArrayBuffer) => {
    out.set(new Uint8Array(c), at);
    at += c.byteLength;
  });
  out[at] = 0x3b;
  return out.buffer as ArrayBuffer;
}
