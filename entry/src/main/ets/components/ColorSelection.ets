import { LengthMetricsUnit } from '@kit.ArkUI';
import { appSettings } from '../common/Settings';
import { luminance } from '../common/ColorUtil';

const STAR = 'M403.3913 8.7356C421.0787 -2.9119 444.002 -2.9119 461.6894 8.7356L518.743 46.3066' +
  'C528.2839 52.5895 539.5995 55.6215 551.0036 54.9508L619.1989 50.9402C640.3404 49.6968 660.1926 61.1585 669.6865 80.0892' +
  'L700.3109 141.1534C705.4321 151.365 713.7157 159.6486 723.9273 164.7699L784.9915 195.3942' +
  'C803.9222 204.8881 815.3839 224.7403 814.1406 245.8818L810.1299 314.0771C809.4593 325.4812 812.4913 336.7969 818.7742 346.3378' +
  'L856.3451 403.3913C867.9926 421.0787 867.9927 444.002 856.3452 461.6894L818.7742 518.743' +
  'C812.4913 528.2839 809.4593 539.5995 810.1299 551.0036L814.1406 619.1989C815.3839 640.3404 803.9223 660.1926 784.9916 669.6865' +
  'L723.9274 700.3109C713.7158 705.4321 705.4321 713.7157 700.3109 723.9273L669.6866 784.9915' +
  'C660.1926 803.9222 640.3404 815.3839 619.1989 814.1406L551.0036 810.1299C539.5995 809.4593 528.2839 812.4913 518.743 818.7742' +
  'L461.6894 856.3451C444.0021 867.9926 421.0787 867.9927 403.3914 856.3452L346.3378 818.7742' +
  'C336.7969 812.4913 325.4812 809.4593 314.0771 810.1299L245.8818 814.1406C224.7404 815.3839 204.8882 803.9223 195.3942 784.9916' +
  'L164.7699 723.9274C159.6486 713.7158 151.365 705.4321 141.1534 700.3109L80.0892 669.6866' +
  'C61.1585 660.1926 49.6968 640.3404 50.9402 619.199L54.9508 551.0036C55.6215 539.5995 52.5895 528.2839 46.3066 518.743' +
  'L8.7356 461.6894C-2.9119 444.0021 -2.9119 421.0787 8.7356 403.3914L46.3066 346.3378' +
  'C52.5895 336.7969 55.6215 325.4813 54.9508 314.0771L50.9402 245.8818C49.6968 224.7404 61.1585 204.8882 80.0892 195.3942' +
  'L141.1534 164.7699C151.365 159.6486 159.6486 151.365 164.7699 141.1534L195.3942 80.0892' +
  'C204.8882 61.1585 224.7403 49.6968 245.8818 50.9402L314.0771 54.9508C325.4813 55.6215 336.7969 52.5895 346.3378 46.3066' +
  'L403.3913 8.7356Z';
const BASE = 865.0807;

// MaterialStarShape as SVG path commands for a square of sizeVp (in px, as Path/clipShape commands are)
export function materialStarPath(sizeVp: number): string {
  const k = vp2px(sizeVp) / BASE;
  return STAR.replace(/-?\d+(\.\d+)?/g, (n: string) => `${(parseFloat(n) * k).toFixed(2)}`);
}
const RADIUS = 9;
const BOX = 40;

// Port of ColorSelectionDrawing (lib/colors/ImageColorDetector.kt): material-star selector with an animated
// dashed outer ring, colours primaryFixedDim / onPrimaryFixed swapped by the picked colour's luminance.
@ComponentV2
export struct ColorSelection {
  @Param selected: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  // everything in px (Path2D from an SVG string is in px), d = px per vp
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private d: number = vp2px(1);
  private timer: number = -1;
  private phase: number = 0;
  private ready: boolean = false;

  aboutToAppear(): void {
    const dash = 7.8;
    const gap = 8;
    const full = (dash + gap) * 3;
    // 4000 ms per cycle like rememberAnimatedBorder(repeatDuration = 4000)
    this.timer = setInterval(() => {
      this.phase = (this.phase + full * 50 / 4000) % full;
      this.paint();
    }, 50);
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
  }

  @Monitor('selected')
  onSel(): void {
    this.paint();
  }

  star(c: CanvasRenderingContext2D, size: number, fill: boolean, color: string, width: number,
    dashed: boolean): void {
    const d = this.d;
    const k = size * d / BASE;
    const off = (BOX - size) / 2 * d;
    c.save();
    c.setTransform(k, 0, 0, k, off, off);
    const p = new Path2D(STAR);
    if (fill) {
      c.fillStyle = color;
      c.fill(p);
    } else {
      // stroke in path units: widths/dashes divided by the path scale
      c.strokeStyle = color;
      c.lineWidth = width * d / k;
      c.setLineDash(dashed ? [7.8 * d / k, 8 * d / k] : []);
      c.lineDashOffset = dashed ? -this.phase * d / k : 0;
      c.stroke(p);
      c.setLineDash([]);
    }
    c.restore();
  }

  paint(): void {
    if (!this.ready) {
      return;
    }
    const s = appSettings.colors;
    const isDark = luminance(this.selected) <= 0.3;
    const outer = isDark ? s.primaryFixedDim : s.onPrimaryFixed;
    const inner = isDark ? s.onPrimaryFixed : s.primaryFixedDim;
    const c = this.ctx;
    c.clearRect(0, 0, BOX * this.d, BOX * this.d);
    const r = RADIUS;
    this.star(c, r * 3.25, false, outer, r * 0.4, false);
    this.star(c, r * 3.25, false, inner, r * 0.3, true);
    this.star(c, r, true, outer, 0, false);
    this.star(c, r * 0.9, true, inner, 0, false);
    this.star(c, r * 0.5, true, outer, 0, false);
  }

  build() {
    Canvas(this.ctx)
      .width(BOX)
      .height(BOX)
      .hitTestBehavior(HitTestMode.Transparent)
      .onReady(() => {
        this.ready = true;
        this.paint();
      })
  }
}

export const COLOR_SELECTION_BOX = BOX;
