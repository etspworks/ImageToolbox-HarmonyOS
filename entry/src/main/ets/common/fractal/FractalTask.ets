// FractalRenderer: a FractalParams render request split over TaskPool workers (row bands for escape-time and
// ray-marched formulas, sample batches for the density ones), assembled into an RGBA PixelMap.
import { taskpool } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import {
  FractalJob, isDensityType, isEscapeClassicType, isRayMarchType, renderDensityPart, renderRows2D, renderRows3D,
  shadeDensity
} from './FractalEngine';
import { distanceIterations, FractalParams, rayMarchSteps, resolvePlan } from './FractalModel';
import { GRADIENT_PALETTES } from '../Gradients';
import { referenceOrbit } from './DeepZoom';
import BuildProfile from 'BuildProfile';
import native from 'libitbnative.so';

@Concurrent
function rowsTask(job: FractalJob, threeD: boolean): ArrayBuffer {
  // the Mandelbrot family (escape time, not deep zoom) in C++ (cpp/fractal.cpp, the same maths pixel for pixel):
  // the ArkTS loop made a full-size Save take far too long
  if (!threeD && isEscapeClassicType(job.type) && !(job.deep && job.ref.byteLength >= 32)) {
    try {
      const rows = native.fractalRows([job.type, job.width, job.height, job.rowStart, job.rowEnd, job.cx, job.cy,
        job.span, job.aspect, job.maxIter, job.power, job.bailout, job.ss, job.coloring, job.cycles, job.offset,
        job.inside, job.juliaRe, job.juliaIm, job.phoenixRe, job.phoenixIm], job.stops);
      if (rows !== undefined) {
        return rows;
      }
    } catch (e) {
      // fall back to the ArkTS engine
    }
  }
  return threeD ? renderRows3D(job) : renderRows2D(job);
}

@Concurrent
function referenceTask(cre: string, cim: string, julia: boolean, jre: number, jim: number, maxIter: number,
  span: number): ArrayBuffer {
  return referenceOrbit(cre, cim, julia, jre, jim, maxIter, span);
}

// below this span doubles get too coarse for the pixel grid: Mandelbrot / Julia power 2 switch to perturbation
const DEEP_RENDER_SPAN = 1e-9;

@Concurrent
function densityTask(job: FractalJob): ArrayBuffer {
  return renderDensityPart(job);
}

@Concurrent
function shadeTask(job: FractalJob, hist: ArrayBuffer): ArrayBuffer {
  return shadeDensity(job, new Float32Array(hist));
}

const PARTS = 8;
const DENSITY_PARTS = 4;

export class FractalCancel {
  cancelled: boolean = false;
  tasks: taskpool.Task[] = [];

  cancel(): void {
    this.cancelled = true;
    this.tasks.forEach((t: taskpool.Task) => {
      try {
        taskpool.cancel(t);
      } catch (e) {
      }
    });
  }
}

function baseJob(p: FractalParams, w: number, h: number, aspect: number): FractalJob {
  const f = p.info();
  const plan = resolvePlan(p, w, h);
  const n = p.normalized();
  const j = new FractalJob();
  j.type = f.id;
  j.width = w;
  j.height = h;
  j.rowStart = 0;
  j.rowEnd = h;
  j.cx = n.cx;
  j.cy = n.cy;
  j.span = n.span;
  j.aspect = aspect;
  j.maxIter = plan.iterations;
  // (the native request maps coefficients A/B/C/D onto julia / power / phoenix; this engine reads them directly)
  j.power = n.power;
  j.bailout = n.bailout;
  j.ss = plan.ss;
  j.coloring = n.coloring;
  j.stops = GRADIENT_PALETTES[Math.max(0, Math.min(GRADIENT_PALETTES.length - 1, n.palette))].stops.slice();
  j.cycles = n.cycles;
  j.offset = n.offset;
  j.inside = n.inside >>> 0;
  j.juliaRe = n.juliaRe;
  j.juliaIm = n.juliaIm;
  j.phoenixRe = n.phoenixRe;
  j.phoenixIm = n.phoenixIm;
  j.nova = n.nova;
  j.yaw = n.yaw * Math.PI / 180;
  j.pitch = n.pitch * Math.PI / 180;
  j.distance = n.distance;
  j.qx = n.quat[0];
  j.qy = n.quat[1];
  j.qz = n.quat[2];
  j.qw = n.quat[3];
  j.ca = n.coefs[0];
  j.cb = n.coefs[1];
  j.cc = n.coefs[2];
  j.cd = n.coefs[3];
  j.showFloor = n.showFloor;
  j.floor1 = n.floor1 >>> 0;
  j.floor2 = n.floor2 >>> 0;
  j.steps = plan.steps;
  j.deIter = distanceIterations(f.name, plan.iterations);
  j.marchSteps = rayMarchSteps(plan.iterations);
  return j;
}

function copyJob(j: FractalJob): FractalJob {
  const c = new FractalJob();
  c.type = j.type;
  c.width = j.width;
  c.height = j.height;
  c.rowStart = j.rowStart;
  c.rowEnd = j.rowEnd;
  c.cx = j.cx;
  c.cy = j.cy;
  c.span = j.span;
  c.aspect = j.aspect;
  c.maxIter = j.maxIter;
  c.power = j.power;
  c.bailout = j.bailout;
  c.ss = j.ss;
  c.coloring = j.coloring;
  c.stops = j.stops;
  c.cycles = j.cycles;
  c.offset = j.offset;
  c.inside = j.inside;
  c.juliaRe = j.juliaRe;
  c.juliaIm = j.juliaIm;
  c.phoenixRe = j.phoenixRe;
  c.phoenixIm = j.phoenixIm;
  c.nova = j.nova;
  c.yaw = j.yaw;
  c.pitch = j.pitch;
  c.distance = j.distance;
  c.qx = j.qx;
  c.qy = j.qy;
  c.qz = j.qz;
  c.qw = j.qw;
  c.ca = j.ca;
  c.cb = j.cb;
  c.cc = j.cc;
  c.cd = j.cd;
  c.showFloor = j.showFloor;
  c.floor1 = j.floor1;
  c.floor2 = j.floor2;
  c.steps = j.steps;
  c.seed = j.seed;
  c.deIter = j.deIter;
  c.marchSteps = j.marchSteps;
  c.deep = j.deep;
  // a copy per band: TaskPool moves (detaches) the ArrayBuffers it sends
  c.ref = j.ref.slice(0);
  return c;
}

// render w x h (the framing of `aspect` = the output's width / height; the plan uses planW x planH)
export async function renderFractal(p: FractalParams, w: number, h: number, aspect: number, planW: number,
  planH: number, cancel?: FractalCancel): Promise<image.PixelMap> {
  const job = baseJob(p, w, h, aspect);
  // the plan of the full output size, applied to this (preview) size
  const plan = resolvePlan(p, planW, planH);
  job.maxIter = plan.iterations;
  job.ss = plan.ss;
  job.deIter = distanceIterations(p.info().name, plan.iterations);
  job.marchSteps = rayMarchSteps(plan.iterations);
  // density: the steps of this size
  job.steps = resolvePlan(p, w, h).steps;
  const out = new Uint8Array(w * h * 4);
  if (isDensityType(job.type)) {
    const parts: Promise<Object>[] = [];
    const tasks: taskpool.Task[] = [];
    for (let i = 0; i < DENSITY_PARTS; i++) {
      const j = copyJob(job);
      j.steps = Math.ceil(job.steps / DENSITY_PARTS);
      j.seed = i + 1;
      const t = new taskpool.Task(densityTask, j);
      tasks.push(t);
      parts.push(taskpool.execute(t));
    }
    if (cancel) {
      cancel.tasks = tasks;
    }
    const res = await Promise.all(parts);
    if (cancel?.cancelled) {
      throw new Error('cancelled');
    }
    const sum = new Float32Array(w * h);
    res.forEach((b: Object) => {
      const a = new Float32Array(b as ArrayBuffer);
      for (let i = 0; i < a.length; i++) {
        sum[i] += a[i];
      }
    });
    const shaded = await taskpool.execute(new taskpool.Task(shadeTask, job, sum.buffer)) as ArrayBuffer;
    out.set(new Uint8Array(shaded));
  } else {
    const n = p.normalized();
    if (n.isDeepZoomAvailable && n.span < DEEP_RENDER_SPAN) {
      // one exact reference orbit at the centre for every band
      job.deep = true;
      job.ref = await taskpool.execute(new taskpool.Task(referenceTask, n.centerRe(), n.centerIm(),
        n.info().id === 1, n.juliaRe, n.juliaIm, job.maxIter, n.span)) as ArrayBuffer;
      if (cancel?.cancelled) {
        throw new Error('cancelled');
      }
      if (BuildProfile.DEBUG) {
        const r = new Float64Array(job.ref);
        console.warn(`DeepZoom c=${n.centerRe()},${n.centerIm()} span=${n.span} len=${r.length / 2} ` +
          `z1=${r[2]},${r[3]} z5=${r[10]},${r[11]} last=${r[r.length - 2]},${r[r.length - 1]}`);
      }
    }
    const threeD = isRayMarchType(job.type);
    const parts: Promise<Object>[] = [];
    const tasks: taskpool.Task[] = [];
    // interleaved small bands so the slow (inside) rows spread over the workers
    const band = Math.max(1, Math.ceil(h / (PARTS * 4)));
    const starts: number[] = [];
    for (let y = 0; y < h; y += band) {
      const j = copyJob(job);
      j.rowStart = y;
      j.rowEnd = Math.min(h, y + band);
      starts.push(y);
      const t = new taskpool.Task(rowsTask, j, threeD);
      tasks.push(t);
      parts.push(taskpool.execute(t));
    }
    if (cancel) {
      cancel.tasks = tasks;
    }
    const res = await Promise.all(parts);
    if (cancel?.cancelled) {
      throw new Error('cancelled');
    }
    res.forEach((b: Object, i: number) => {
      out.set(new Uint8Array(b as ArrayBuffer), starts[i] * w * 4);
    });
  }
  return await image.createPixelMap(out.buffer, {
    size: { width: w, height: h },
    pixelFormat: image.PixelMapFormat.BGRA_8888,
    alphaType: image.AlphaType.OPAQUE,
    editable: true
  });
}
