import { LengthMetricsUnit } from '@kit.ArkUI';
import { appSettings } from '../common/Settings';
import { mixColors, surfaceAtElevation } from '../common/Theme';

// Port of Modifier.transparencyChecker (core/ui/widget/modifier/TransparencyChecker.kt):
// background = blend(elevated, surface, 0.5), cells alternate surface / surfaceColorAtElevation(20.dp), 10 vp
@ComponentV2
export struct TransparencyChecker {
  @Param cell: number = 10;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  @Local w: number = 0;
  @Local h: number = 0;

  @Monitor('w', 'h')
  onSize(): void {
    this.paint();
  }

  paint(): void {
    const s = appSettings.colors;
    const surface = s.surface;
    const elevated = surfaceAtElevation(s, 20);
    const bg = mixColors(elevated, surface, 0.5);
    const c = this.ctx;
    const d = vp2px(1);
    const w = this.w * d;
    const h = this.h * d;
    const cell = this.cell * d;
    c.clearRect(0, 0, w, h);
    c.fillStyle = bg;
    c.fillRect(0, 0, w, h);
    const nx = Math.floor(w / cell);
    const ny = Math.floor(h / cell);
    for (let y = 0; y <= ny; y++) {
      for (let x = 0; x <= nx; x++) {
        c.fillStyle = (x + y) % 2 === 1 ? elevated : surface;
        c.fillRect(x * cell, y * cell, cell, cell);
      }
    }
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .onReady(() => this.paint())
      .onAreaChange((_o: Area, n: Area) => {
        this.w = Number(n.width);
        this.h = Number(n.height);
      })
      .hitTestBehavior(HitTestMode.Transparent)
  }
}
