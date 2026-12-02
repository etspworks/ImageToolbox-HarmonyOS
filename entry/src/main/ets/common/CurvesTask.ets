// Curves pixel work in a TaskPool worker (the source renders with GPUImage off the main thread)
import { taskpool } from '@kit.ArkTS';
import { applyCurvesBgra, computeScopes, CurvesFilterData, renderScope, ScopeData } from './Curves';

@Concurrent
function curvesTask(buf: ArrayBuffer, d: CurvesFilterData): ArrayBuffer {
  applyCurvesBgra(new Uint8Array(buf), d);
  return buf;
}

@Concurrent
function scopesTask(buf: ArrayBuffer, w: number, h: number, waveform: boolean, vector: boolean): ScopeData {
  return computeScopes(new Uint8Array(buf), w, h, waveform, vector);
}

@Concurrent
function renderScopeTask(type: number, data: Uint8Array, W: number, H: number, density: number,
  waveColors: number[], hueColors: number[], neutral: number): ArrayBuffer {
  return renderScope(type, data, W, H, density, waveColors, hueColors, neutral);
}

export async function runCurves(buf: ArrayBuffer, d: CurvesFilterData): Promise<ArrayBuffer> {
  const task = new taskpool.Task(curvesTask, buf, d);
  return await taskpool.execute(task) as ArrayBuffer;
}

export async function runScopes(buf: ArrayBuffer, w: number, h: number, waveform: boolean,
  vector: boolean): Promise<ScopeData> {
  const task = new taskpool.Task(scopesTask, buf, w, h, waveform, vector);
  return await taskpool.execute(task) as ScopeData;
}

export async function runRenderScope(type: number, data: Uint8Array, W: number, H: number, density: number,
  waveColors: number[], hueColors: number[], neutral: number): Promise<ArrayBuffer> {
  const task = new taskpool.Task(renderScopeTask, type, data, W, H, density, waveColors, hueColors, neutral);
  return await taskpool.execute(task) as ArrayBuffer;
}
