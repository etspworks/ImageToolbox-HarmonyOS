import { AppIcon } from './AppIcon';
import { ALL_ENTRIES, ScreenInfo } from '../common/Screens';

@ObservedV2
class FallingIcon {
  @Trace x: number = 0;
  @Trace y: number = 0;
  @Trace rot: number = 0;
  size: number = 24;
  speed: number = 1;
  spin: number = 0;
  drift: number = 0;
  name: string = '';
}

// MainContent's features fall (badge tap): Modifier.snowfall(FlakeType.Custom(the tools' icons),
// onSecondaryContainer at 50 %) over the whole main screen; flakes of random size fall, drift and turn and come
// back in at the top. The caller shows it for 5 s (fade + slide in/out over 1 s).
@ComponentV2
export struct FeaturesFall {
  @Param color: string = '#80000000';
  @Local icons: FallingIcon[] = [];
  private timer: number = -1;
  private w: number = 0;
  private h: number = 0;
  private last: number = 0;

  aboutToDisappear(): void {
    clearInterval(this.timer);
  }

  create(): void {
    const names: string[] = ALL_ENTRIES.map((s: ScreenInfo) => s.icon);
    // the source's density gives ~150 icons of ~20 dp on a phone screen
    const count = Math.max(20, Math.min(160, Math.round(this.w * this.h / 2300)));
    const list: FallingIcon[] = [];
    for (let i = 0; i < count; i++) {
      const f = new FallingIcon();
      f.size = 18 + Math.random() * 6;
      f.x = Math.random() * this.w;
      f.y = Math.random() * this.h * 1.2 - this.h * 0.2;
      f.speed = 1.5 + Math.random() * 3;
      f.spin = (Math.random() * 2 - 1) * 0.5;
      f.drift = (Math.random() * 2 - 1) * 0.3;
      f.rot = (Math.random() * 2 - 1) * 30;
      f.name = names[Math.floor(Math.random() * names.length)];
      list.push(f);
    }
    this.icons = list;
  }

  frame(): void {
    const now = Date.now();
    const k = this.last > 0 ? Math.min(100, now - this.last) / 16 : 1;
    this.last = now;
    for (const f of this.icons) {
      f.y += f.speed * k;
      f.x += f.drift * k;
      f.rot += f.spin * k;
      if (f.y > this.h + f.size) {
        f.y = -f.size * 2;
        f.x = Math.random() * this.w;
      }
    }
  }

  build() {
    Stack() {
      ForEach(this.icons, (f: FallingIcon) => {
        AppIcon({ name: f.name, color: this.color, iconSize: f.size })
          .position({ x: f.x, y: f.y })
          .rotate({ angle: f.rot })
      })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
    .onAreaChange((_o: Area, n: Area) => {
      const w = Number(n.width);
      const h = Number(n.height);
      if (w !== this.w || h !== this.h) {
        this.w = w;
        this.h = h;
        this.create();
        clearInterval(this.timer);
        this.timer = setInterval(() => this.frame(), 40);
      }
    })
  }
}
