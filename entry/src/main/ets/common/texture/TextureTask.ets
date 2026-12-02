// TextureGenerator: renders a texture in TaskPool workers (per-pixel types in row bands, whole-image types in one
// task), assembled into an RGBA PixelMap.
import { taskpool } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { isWholeImage, renderRows, renderWhole, TexJob } from './TextureEngine';
import { TextureParamsT } from './TextureModel';

@Concurrent
function rowsTask(job: TexJob): ArrayBuffer {
  return renderRows(job);
}

@Concurrent
function wholeTask(job: TexJob): ArrayBuffer {
  return renderWhole(job);
}

const PARTS = 8;

export class TextureCancel {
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

function job(type: number, p: TextureParamsT, w: number, h: number, ow: number, oh: number, y0: number,
  y1: number): TexJob {
  const j = new TexJob();
  j.type = type;
  j.p = p;
  j.w = w;
  j.h = h;
  j.ow = ow;
  j.oh = oh;
  j.y0 = y0;
  j.y1 = y1;
  return j;
}

// the texture of w x h rendered at ow x oh (the full size when omitted)
export async function generateTexture(p: TextureParamsT, w: number, h: number, ow?: number, oh?: number,
  cancel?: TextureCancel): Promise<image.PixelMap> {
  const W = Math.max(1, Math.round(w));
  const H = Math.max(1, Math.round(h));
  const OW = Math.max(1, Math.round(ow ?? W));
  const OH = Math.max(1, Math.round(oh ?? H));
  const out = new Uint8Array(OW * OH * 4);
  if (isWholeImage(p.type)) {
    const t = new taskpool.Task(wholeTask, job(p.type, p, W, H, OW, OH, 0, OH));
    if (cancel) {
      cancel.tasks = [t];
    }
    const buf = await taskpool.execute(t) as ArrayBuffer;
    out.set(new Uint8Array(buf));
  } else {
    const band = Math.max(1, Math.ceil(OH / PARTS));
    const parts: Promise<Object>[] = [];
    const tasks: taskpool.Task[] = [];
    const starts: number[] = [];
    for (let y = 0; y < OH; y += band) {
      const t = new taskpool.Task(rowsTask, job(p.type, p, W, H, OW, OH, y, Math.min(OH, y + band)));
      tasks.push(t);
      starts.push(y);
      parts.push(taskpool.execute(t));
    }
    if (cancel) {
      cancel.tasks = tasks;
    }
    const res = await Promise.all(parts);
    res.forEach((b: Object, i: number) => {
      out.set(new Uint8Array(b as ArrayBuffer), starts[i] * OW * 4);
    });
  }
  if (cancel?.cancelled) {
    throw new Error('cancelled');
  }
  return await image.createPixelMap(out.buffer, {
    size: { width: OW, height: OH },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
}
