import { LengthMetricsUnit } from '@kit.ArkUI';
import { appSettings } from '../common/Settings';

class Flake {
  x: number = 0;
  y: number = 0;
  size: number = 20;
  inc: number = 0.5;
  angle: number = Math.PI / 2;
}

// SettingsState.snowfallMode: 0 Auto (22 Dec .. 11 Jan), 1 Enabled, 2 Disabled
export function showSnowfall(): boolean {
  appSettings.ver;
  const mode = appSettings.getNum('SNOWFALL_MODE', 0);
  if (mode === 1) {
    return true;
  }
  if (mode === 2) {
    return false;
  }
  const d = new Date();
  const m = d.getMonth() + 1;
  const day = d.getDate();
  return (m === 12 && day >= 22) || (m === 1 && day <= 11);
}

// Modifier.realisticSnowfall (lib snowfall, FallingSnowflake): density 0.05 -> area * 0.05 / 1000 flakes, sizes
// 40 * (0.3..1) px, radial gradient dots tinted with the colour at alpha 0.65, speed (0.2..0.8) * 5 px per 16 ms
// frame, angle PI/2 +- 0.05 with a small random walk; flakes re-enter at the top
@ComponentV2
export struct Snowfall {
  @Param color: string = '#FFFFFFFF';
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private flakes: Flake[] = [];
  private timer: number = -1;
  private w: number = 0;
  private h: number = 0;
  private last: number = 0;

  aboutToDisappear(): void {
    clearInterval(this.timer);
  }

  create(): void {
    const count = Math.round(this.w * this.h * 0.05 / 1000);
    this.flakes = [];
    for (let i = 0; i < count; i++) {
      const f = new Flake();
      f.x = Math.random() * this.w;
      f.y = Math.random() * this.h;
      f.size = 40 * (0.3 + Math.random() * 0.7);
      f.inc = 0.2 + Math.random() * 0.6;
      f.angle = (Math.random() * 2 - 1) * 0.1 + Math.PI / 2 - 0.05;
      this.flakes.push(f);
    }
  }

  frame(): void {
    const now = Date.now();
    const elapsed = this.last > 0 ? Math.min(100, now - this.last) : 16;
    this.last = now;
    const c = this.ctx;
    c.clearRect(0, 0, this.w, this.h);
    for (const f of this.flakes) {
      const inc = f.inc * (elapsed / 16) * 5;
      f.x += inc * Math.cos(f.angle);
      f.y += inc * Math.sin(f.angle);
      f.angle += (Math.random() * 200 - 100) / 10000;
      if (f.y > this.h + f.size) {
        f.x = Math.random() * this.w;
        f.y = -f.size * 2;
      }
      const r = f.size / 2;
      const g = c.createRadialGradient(f.x + r, f.y + r, 0, f.x + r, f.y + r, r);
      g.addColorStop(0, this.color);
      g.addColorStop(1, 'rgba(0,0,0,0)');
      c.globalAlpha = 0.65;
      c.fillStyle = g;
      c.beginPath();
      c.arc(f.x + r, f.y + r, r, 0, Math.PI * 2);
      c.fill();
    }
    c.globalAlpha = 1;
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
      .onReady(() => {
        this.w = this.ctx.width;
        this.h = this.ctx.height;
        this.create();
        clearInterval(this.timer);
        this.timer = setInterval(() => this.frame(), 16);
      })
      .onAreaChange(() => {
        if (this.ctx.width !== this.w || this.ctx.height !== this.h) {
          this.w = this.ctx.width;
          this.h = this.ctx.height;
          this.create();
        }
      })
  }
}
