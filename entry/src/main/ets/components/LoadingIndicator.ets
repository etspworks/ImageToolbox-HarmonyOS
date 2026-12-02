import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { borderWidthSetting, motion } from '../common/Container';
import { starPath } from './EnhancedSlider';

// Port of core/ui widget/enhanced/EnhancedLoadingIndicator:
// EnhancedLoadingIndicatorContainer = a MaterialStarShape rotating once per 1.3 s (RotationEasing) filled with
// surfaceContainerHighest.blend(primaryContainer, 0.1); content = either the Material 3 LoadingIndicator (a primary
// shape cycling through rounded polygons, approximated here: ArkUI has no shape-morphing indicator) or, with
// done / left (left > 1), a 60 dp progress ring with "done / left".

// a regular polygon with rounded corners (quadratic corners), centred in a size x size box, in px
function roundedPolygon(n: number, sizePx: number, round: number, phase: number): string {
  const c = sizePx / 2;
  const pts: number[][] = [];
  for (let i = 0; i < n; i++) {
    const a = -Math.PI / 2 + phase + i * 2 * Math.PI / n;
    pts.push([c + c * Math.cos(a), c + c * Math.sin(a)]);
  }
  const f = (v: number): string => v.toFixed(2);
  let d = '';
  for (let i = 0; i < n; i++) {
    const p = pts[i];
    const prev = pts[(i - 1 + n) % n];
    const next = pts[(i + 1) % n];
    const a1x = p[0] + (prev[0] - p[0]) * round;
    const a1y = p[1] + (prev[1] - p[1]) * round;
    const a2x = p[0] + (next[0] - p[0]) * round;
    const a2y = p[1] + (next[1] - p[1]) * round;
    d += `${i === 0 ? 'M' : 'L'}${f(a1x)} ${f(a1y)} Q${f(p[0])} ${f(p[1])} ${f(a2x)} ${f(a2y)} `;
  }
  return d + 'Z';
}

// LoadingIndicator shape sequence (soft burst, cookie 9, pentagon, pill-like, sunny, cookie 4, oval)
const SHAPES: number[][] = [[10, 0.25], [9, 0.4], [5, 0.3], [2, 0.5], [8, 0.2], [4, 0.45], [24, 0.5]];

@ComponentV2
export struct EnhancedLoadingIndicator {
  // container size (vp); the source uses 108 dp in dialogs
  @Param boxSize: number = 108;
  @Param done: number = 0;
  @Param left: number = -1;
  // EnhancedLoadingIndicator(progress, loaderSize, additionalContent): a determinate ring (-1 = not used) with a
  // small caption inside
  @Param progress: number = -1;
  @Param loaderSize: number = 60;
  @Param caption: string = '';
  @Local rotation: number = 0;
  @Local shapeIndex: number = 0;
  @Local spin: number = 0;
  colors: ColorScheme = appSettings.colors;
  private timer: number = -1;

  aboutToAppear(): void {
    this.timer = setInterval(() => {
      this.shapeIndex = (this.shapeIndex + 1) % SHAPES.length;
      this.spin += 90;
    }, 650);
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
  }

  showsProgress(): boolean {
    return this.left > 1 && this.done >= 0;
  }

  containerColor(): string {
    return mixColors(this.colors.primaryContainer, this.colors.surfaceContainerHighest, 0.1);
  }

  build() {
    Stack() {
      Path()
        .commands(starPath(this.boxSize))
        .width(this.boxSize)
        .height(this.boxSize)
        .fill(this.containerColor())
        .stroke(borderWidthSetting() > 0 ?
          mixColors(this.colors.onSecondaryContainer, this.containerColor(), 0.1) : Color.Transparent)
        .strokeWidth(Math.max(0, borderWidthSetting()))
        .rotate({ angle: this.rotation })
        .onAppear(() => {
          // the motion scale stretches the spin too; at 0 (animations off) the shape stays still
          const spin = motion(1300);
          if (spin <= 0) {
            return;
          }
          this.getUIContext().animateTo({
            duration: spin,
            curve: Curve.FastOutSlowIn,
            iterations: -1
          }, () => {
            this.rotation = 360;
          });
        })

      if (this.progress >= 0) {
        Stack() {
          Progress({ value: this.progress * 100, total: 100, type: ProgressType.Ring })
            .width(this.loaderSize)
            .height(this.loaderSize)
            .color(this.colors.primary)
            .backgroundColor(hexAlpha(this.colors.secondary, 0.3))
            .style({ strokeWidth: 4 })
          Text(this.caption)
            .fontSize(10)
            .lineHeight(10)
            .maxLines(1)
            .fontColor(this.colors.onSurface)
            .textAlign(TextAlign.Center)
            .width(this.loaderSize - 16)
        }
        .width(this.loaderSize)
        .height(this.loaderSize)
      } else if (this.showsProgress()) {
        Stack() {
          Progress({ value: this.done, total: Math.max(1, this.left), type: ProgressType.Ring })
            .width(60)
            .height(60)
            .color(this.colors.primary)
            .backgroundColor(hexAlpha(this.colors.secondary, 0.3))
            .style({ strokeWidth: 4 })
          Text(`${this.done} / ${this.left}`)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .fontColor(this.colors.onSurface)
            .textAlign(TextAlign.Center)
            .width(42)
            .maxFontSize(16)
            .minFontSize(6)
        }
        .width(60)
        .height(60)
      } else {
        Path()
          .commands(roundedPolygon(SHAPES[this.shapeIndex][0], vp2px(this.boxSize * 0.52),
            SHAPES[this.shapeIndex][1], 0))
          .width(this.boxSize * 0.52)
          .height(this.boxSize * 0.52)
          .fill(this.colors.primary)
          .stroke(Color.Transparent)
          .rotate({ angle: this.spin })
          .animation({ duration: motion(650), curve: Curve.FastOutSlowIn })
      }
    }
    .width(this.boxSize)
    .height(this.boxSize)
  }
}
