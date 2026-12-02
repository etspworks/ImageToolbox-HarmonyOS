// resamplePixels in a TaskPool worker (the source scales off the main thread)
import { taskpool } from '@kit.ArkTS';
import { resamplePixels } from './Resample';

@Concurrent
function resampleTask(buf: ArrayBuffer, sw: number, sh: number, dw: number, dh: number, mode: number,
  colorSpace: number): ArrayBuffer {
  return resamplePixels(buf, sw, sh, dw, dh, mode, colorSpace);
}

export async function resampleInWorker(buf: ArrayBuffer, sw: number, sh: number, dw: number, dh: number,
  mode: number, colorSpace: number): Promise<ArrayBuffer> {
  const task = new taskpool.Task(resampleTask, buf, sw, sh, dw, dh, mode, colorSpace);
  return await taskpool.execute(task) as ArrayBuffer;
}
