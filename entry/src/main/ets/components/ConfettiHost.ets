import { LengthMetricsUnit } from '@kit.ArkUI';
import { motion } from '../common/Container';
import { appSettings } from '../common/Settings';
import {
  buildParties, ConfettiState, ConfettiSystem, confettiState, K_CONFETTI_HARMONIZER, K_CONFETTI_LEVEL, K_CONFETTI_TYPE,
  SHAPE_CIRCLE, SHAPE_ICON, SHAPE_RECT, showConfetti
} from '../common/Confetti';
import { LAUNCHER_PATHS, launcherPath } from '../settings/EasterEggPage';

// ConfettiHostState.showConfetti(duration = 4500 ms)
const CONFETTI_DURATION = 4500;

function argbToRgba(c: string, alpha: number): string {
  const h = c.replace('#', '');
  const a = h.length === 8 ? parseInt(h.substring(0, 2), 16) / 255 : 1;
  const rgb = h.length === 8 ? h.substring(2) : h;
  const r = parseInt(rgb.substring(0, 2), 16);
  const g = parseInt(rgb.substring(2, 4), 16);
  const b = parseInt(rgb.substring(4, 6), 16);
  return `rgba(${r},${g},${b},${(a * alpha).toFixed(3)})`;
}

// ConfettiHost: a full-screen KonfettiView inside a ToastHost (fade in/out, no touches)
@ComponentV2
export struct ConfettiHost {
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private system: ConfettiSystem | undefined = undefined;
  private timer: number = -1;
  private hideTimer: number = -1;
  private last: number = 0;
  private w: number = 0;
  private h: number = 0;
  private iconPaths: Path2D[] = [];
  @Local shownOpacity: number = 0;
  // the canvas exists only while confetti plays: an idle full-screen canvas "covers" security components
  // (PasteButton clicks are refused: SecurityComponentCheckFail ... covered by another component)
  @Local active: boolean = false;

  aboutToDisappear(): void {
    this.stop();
  }

  @Local cs: ConfettiState = confettiState;

  @Monitor('cs.token')
  onToken(): void {
    if (confettiState.visible) {
      this.start();
    }
  }

  @Monitor('cs.visible')
  onVisible(): void {
    if (!confettiState.visible) {
      this.finish();
    }
  }

  harmonizer(): string {
    const v = appSettings.num(K_CONFETTI_HARMONIZER, 1);
    const c = appSettings.colors;
    if (v === 1) {
      return c.primary;
    }
    if (v === 2) {
      return c.secondary;
    }
    if (v === 3) {
      return c.tertiary;
    }
    // ColorHarmonizer.Custom(argb int)
    return '#' + ((v >>> 0).toString(16).padStart(8, '0')).toUpperCase();
  }

  start(): void {
    this.stop();
    const type = appSettings.num(K_CONFETTI_TYPE, 0);
    const level = appSettings.num(K_CONFETTI_LEVEL, 0.5);
    this.system = new ConfettiSystem(buildParties(type, this.harmonizer(), level), vp2px(1));
    this.last = Date.now();
    this.active = true;
    this.shownOpacity = 1;
    this.timer = setInterval(() => this.frame(), 16);
    this.hideTimer = setTimeout(() => {
      confettiState.visible = false;
    }, CONFETTI_DURATION);
  }

  stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
  }

  // the toast leaves (fadeOut), then the next queued confetti starts
  finish(): void {
    this.shownOpacity = 0;
    setTimeout(() => {
      if (!confettiState.visible) {
        this.stop();
        this.system = undefined;
        this.ctx.clearRect(0, 0, this.w, this.h);
        this.active = false;
        if (confettiState.pending > 0) {
          confettiState.pending--;
          showConfetti();
        }
      }
    }, 300);
  }

  frame(): void {
    if (this.system === undefined || this.w <= 0) {
      return;
    }
    const now = Date.now();
    const dt = Math.min(50, now - this.last);
    this.last = now;
    const alive = this.system.step(dt, this.w, this.h);
    this.draw();
    if (!alive) {
      this.stop();
    }
  }

  icon(): Path2D[] {
    if (this.iconPaths.length === 0) {
      // ic_launcher_monochrome_24 at 1 unit = 1 px of a 24 vp box, scaled per particle
      this.iconPaths = LAUNCHER_PATHS.map((d: string) => new Path2D(launcherPath(d, 24)));
    }
    return this.iconPaths;
  }

  draw(): void {
    const c = this.ctx;
    c.clearRect(0, 0, this.w, this.h);
    if (this.system === undefined) {
      return;
    }
    for (const q of this.system.particles) {
      const a = Math.max(0, q.alpha) / 255;
      if (a <= 0) {
        continue;
      }
      c.save();
      c.translate(q.x, q.y);
      c.rotate(q.rotation * Math.PI / 180);
      c.scale(Math.max(0.05, Math.abs(Math.cos(q.rotation3D))), 1);
      c.fillStyle = argbToRgba(q.color, a);
      const s = q.size;
      if (q.shape === SHAPE_CIRCLE) {
        c.beginPath();
        c.arc(0, 0, s / 2, 0, Math.PI * 2);
        c.fill();
      } else if (q.shape === SHAPE_RECT) {
        c.fillRect(-s / 2, -s * 0.1, s, s * 0.2);
      } else if (q.shape === SHAPE_ICON) {
        const k = s * 2 / vp2px(24);
        c.scale(k, k);
        c.translate(-vp2px(12), -vp2px(12));
        for (const p of this.icon()) {
          c.fill(p);
        }
      } else {
        c.fillRect(-s / 2, -s / 2, s, s);
      }
      c.restore();
    }
  }

  build() {
    if (this.active) {
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .opacity(this.shownOpacity)
        .animation({ duration: motion(250) })
        .hitTestBehavior(HitTestMode.Transparent)
        .onAreaChange((_o: Area, n: Area) => {
          this.w = vp2px(Number(n.width));
          this.h = vp2px(Number(n.height));
        })
    }
  }
}
