import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { image } from '@kit.ImageKit';
import { LengthMetricsUnit } from '@kit.ArkUI';

function maxOf(a: number[]): number {
  let m = 1;
  for (const v of a) {
    if (v > m) {
      m = v;
    }
  }
  return m;
}

// Canvas styles read 8-digit hex as CSS #RRGGBBAA: theme colours (#AARRGGBB) go through rgba()
function rgba(argbHex: string): string {
  const h = argbHex.replace('#', '');
  if (h.length !== 8) {
    return argbHex;
  }
  const v = (i: number): number => Number.parseInt(h.substring(i, i + 2), 16);
  return `rgba(${v(2)}, ${v(4)}, ${v(6)}, ${(v(0) / 255).toFixed(3)})`;
}

export const HIST_RGB = 0;
export const HIST_BRIGHTNESS = 1;
export const HIST_CAMERA = 2;

export class HistogramData {
  r: number[] = [];
  g: number[] = [];
  b: number[] = [];
  l: number[] = [];
}

// 256-bin histograms of the image (on a copy at most 512 px wide), luma = Rec. 601
export async function computeHistogram(src: image.PixelMap): Promise<HistogramData> {
  const info = src.getImageInfoSync();
  // raw pixel bytes in the map's own layout (RGBA_8888 or BGRA_8888)
  const raw = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(raw);
  const p = new Uint8Array(raw);
  const w = info.size.width;
  const h = info.size.height;
  const rowBytes = src.getBytesNumberPerRow();
  const bgra = info.pixelFormat === image.PixelMapFormat.BGRA_8888;
  const ri = bgra ? 2 : 0;
  const bi = bgra ? 0 : 2;
  const d = new HistogramData();
  d.r = new Array<number>(256).fill(0);
  d.g = new Array<number>(256).fill(0);
  d.b = new Array<number>(256).fill(0);
  d.l = new Array<number>(256).fill(0);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * rowBytes + x * 4;
      if (p[i + 3] === 0) {
        continue;
      }
      const r = p[i + ri];
      const g = p[i + 1];
      const b = p[i + bi];
    d.r[r]++;
    d.g[g]++;
    d.b[b]++;
      d.l[Math.min(255, Math.round(0.299 * r + 0.587 * g + 0.114 * b))]++;
    }
  }
  return d;
}

// ImageHistogram (com.t8rin.histogram) look: an outlined box with an 8 x 4 dotted grid and the curves as
// filled areas with a line on top, scaled to the highest bin
@ComponentV2
export struct HistogramChart {
  @Param data: HistogramData | undefined = undefined;
  @Param type: number = HIST_RGB;
  colors: ColorScheme = appSettings.colors;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private w: number = 0;
  private h: number = 0;

  @Monitor('data', 'type')
  onData(): void {
    this.draw();
  }

  curve(bins: number[], max: number, fill: string, stroke: string, lw: number): void {
    const c = this.ctx;
    const w = this.w;
    const h = this.h;
    // Path2D defaults to vp: the canvas works in px
    const path = new Path2D(LengthMetricsUnit.PX);
    path.moveTo(0, h);
    for (let i = 0; i < 256; i++) {
      path.lineTo(i / 255 * w, h - bins[i] / max * h);
    }
    path.lineTo(w, h);
    path.closePath();
    c.fillStyle = rgba(fill);
    c.fill(path);
    const line = new Path2D(LengthMetricsUnit.PX);
    for (let i = 0; i < 256; i++) {
      const x = i / 255 * w;
      const y = h - bins[i] / max * h;
      if (i === 0) {
        line.moveTo(x, y);
      } else {
        line.lineTo(x, y);
      }
    }
    c.strokeStyle = rgba(stroke);
    c.lineWidth = lw;
    c.stroke(line);
  }

  draw(): void {
    const c = this.ctx;
    const w = this.w;
    const h = this.h;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);
    // grid
    c.strokeStyle = rgba(this.colors.outlineVariant);
    c.lineWidth = vp2px(0.5);
    for (let i = 1; i < 8; i++) {
      c.beginPath();
      c.moveTo(i * w / 8, 0);
      c.lineTo(i * w / 8, h);
      c.stroke();
    }
    for (let i = 1; i < 4; i++) {
      c.beginPath();
      c.moveTo(0, i * h / 4);
      c.lineTo(w, i * h / 4);
      c.stroke();
    }
    const d = this.data;
    if (!d || d.r.length === 0) {
      return;
    }
    const lw = vp2px(1);
    if (this.type === HIST_BRIGHTNESS) {
      const max = maxOf(d.l);
      this.curve(d.l, max, '#0F888888', '#1A888888', lw);
    } else {
      const max = Math.max(maxOf(d.r), maxOf(d.g), maxOf(d.b));
      if (this.type === HIST_RGB) {
        this.curve(d.g, max, '#5543A047', '#FF43A047', lw);
        this.curve(d.r, max, '#55E53950', '#FFC62838', lw);
        this.curve(d.b, max, '#551E88E5', '#FF1E6FD9', lw);
      } else {
        this.curve(d.r, max, '#14FF4081', '#26FF4081', lw);
        this.curve(d.g, max, '#1400E676', '#2600E676', lw);
        this.curve(d.b, max, '#1400E5FF', '#2600E5FF', lw);
      }
    }
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .onReady(() => {
        this.draw();
      })
      .onAreaChange((_o: Area, n: Area) => {
        // the callback also fires on every scroll position change: redraw only for a new size
        const w = vp2px(Number(n.width));
        const h = vp2px(Number(n.height));
        if (w !== this.w || h !== this.h) {
          this.w = w;
          this.h = h;
          this.draw();
        }
      })
  }
}
