// The automatic stitching modes (Auto / Panorama / Screenshot) work pixel by pixel; on the UI thread they trip
// the 6 s THREAD_BLOCK watchdog, so they run in a TaskPool worker (the source runs them on a background dispatcher).
import { taskpool } from '@kit.ArkTS';
import { autoStitchBuffers } from './Stitcher';

@Concurrent
function autoStitchTask(mode: number, bufs: ArrayBuffer[], ws: number[], hs: number[], blendRadius: number,
  cropToContent: boolean): ArrayBuffer {
  return autoStitchBuffers(mode, bufs, ws, hs, blendRadius, cropToContent);
}

export async function runAutoStitch(mode: number, bufs: ArrayBuffer[], ws: number[], hs: number[],
  blendRadius: number, cropToContent: boolean): Promise<ArrayBuffer> {
  const task = new taskpool.Task(autoStitchTask, mode, bufs, ws, hs, blendRadius, cropToContent);
  return await taskpool.execute(task) as ArrayBuffer;
}
