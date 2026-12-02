import { ChannelMap, channelMap, combineMaps, DiffResult, highlightDifferences } from './ImageDiff';

// ImageDiffTool runs off the UI thread; SSIM / NCC (20 Gaussian passes) are split into one task per channel
@Concurrent
export function diffTask(first: ArrayBuffer, second: ArrayBuffer, w: number, h: number, type: string, color: number,
  threshold: number): DiffResult {
  return highlightDifferences(new Uint8Array(first), new Uint8Array(second), w, h, type, color, threshold, true);
}

@Concurrent
export function channelTask(first: ArrayBuffer, second: ArrayBuffer, w: number, h: number, c: number,
  type: string): ChannelMap {
  return channelMap(new Uint8Array(first), new Uint8Array(second), w, h, c, type);
}

@Concurrent
export function combineTask(first: ArrayBuffer, maps: ArrayBuffer[], scores: number[], w: number, h: number,
  type: string, color: number, threshold: number): DiffResult {
  return combineMaps(new Uint8Array(first), maps.map((m: ArrayBuffer) => new Float32Array(m)), scores, w, h, type,
    color, threshold, true);
}
