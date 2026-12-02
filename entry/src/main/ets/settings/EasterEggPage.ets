// Screen.EasterEgg (EasterEggContent): a centered top bar of 11 random emojis (two replaced every 700 ms), a wall of
// tool icons, and the app-icon star with the version bouncing around; every 10th bounce gives the app a random
// colour, a tap changes the speed.
import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { navTransitions } from '../common/Container';
import { tr } from '../common/Strings';
import { AppIcon } from '../components/AppIcon';
import { EmojiItem } from '../components/EmojiItem';
import { allEmojis } from '../common/Emoji';
import { ALL_ENTRIES, ScreenInfo } from '../common/Screens';
import { materialStarPath } from '../components/ColorSelection';
import { APP_VERSION, VERSION_CODE } from './SettingsActions';
import { handleOverlayBack } from '../common/ToolGuard';
import { showConfetti } from '../common/Confetti';

@Builder
export function EasterEggPageBuilder(name: string, param: Object) {
  EasterEggPage()
}

// ic_launcher_foreground (viewport 108, group scale 0.8 translate 12,11)
export const LAUNCHER_PATHS: string[] = [
  'M57.74,43.82V47.67C57.74,48.33 57.97,48.89 58.42,49.33C58.87,49.78 59.43,50 60.1,50H64C64.32,50 64.62,49.95 64.92,49.83C65.21,49.71 65.48,49.54 65.71,49.3L78,37.17C78.35,36.82 78.61,36.42 78.76,35.97C78.92,35.52 79,35.09 79,34.66C79,34.23 78.91,33.8 78.73,33.38C78.56,32.95 78.31,32.56 78,32.21L75.81,30.05C75.46,29.7 75.06,29.44 74.63,29.26C74.2,29.09 73.74,29 73.27,29C72.84,29 72.41,29.08 71.97,29.23C71.54,29.39 71.15,29.64 70.79,29.99L58.45,42.13C58.21,42.36 58.04,42.62 57.92,42.92C57.8,43.21 57.74,43.51 57.74,43.82ZM63.53,46.5H61.28V44.29L68.49,37.23L70.67,39.39L63.53,46.5Z',
  'M69.89,56.22C69.89,53.33 69.89,50.99 69.83,49.03L73.81,45.1C74.11,47.9 74.11,51.47 74.11,56.22C74.11,65.82 74.11,70.61 71.6,73.95C70.86,74.92 69.99,75.79 69,76.51C65.63,79 60.77,79 51.06,79C41.35,79 36.49,79 33.11,76.51C32.13,75.79 31.25,74.92 30.52,73.95C28,70.61 28,65.82 28,56.22C28,46.62 28,41.83 30.52,38.49C31.25,37.52 32.13,36.65 33.11,35.93C36.49,33.44 41.35,33.44 51.06,33.44C56.32,33.44 60.16,33.44 63.1,33.84L59.19,37.7C57.05,37.61 54.42,37.61 51.06,37.61C46.11,37.61 42.74,37.62 40.17,37.9C37.69,38.17 36.47,38.65 35.63,39.27C34.98,39.75 34.39,40.33 33.9,40.98C33.27,41.81 32.78,43.01 32.51,45.47C32.23,48 32.22,51.33 32.22,56.22C32.22,61.11 32.23,64.44 32.51,66.97C32.57,67.53 32.64,68.01 32.73,68.45L32.77,68.42C36.59,65.67 40.54,62.82 43.92,64.75L46.82,66.5C49.64,68.23 52.89,65.29 56.42,62.08C58.8,59.93 61.31,57.65 63.89,56.62C66.26,55.68 67.84,56.49 69.89,58.17C69.89,57.55 69.89,56.9 69.89,56.22Z',
  'M38.98,48.81C38.98,51.54 41.18,53.71 43.94,53.71C46.71,53.71 48.91,51.45 48.91,48.81C48.91,46.07 46.71,43.9 43.94,43.9C41.18,43.9 38.98,46.07 38.98,48.81Z'
];

// the vector's absolute commands scaled to a square of sizeVp (px, as Path commands are)
export function launcherPath(d: string, sizeVp: number): string {
  const k = vp2px(sizeVp) / 108;
  const tx = (x: number): string => ((x * 0.8 + 12) * k).toFixed(2);
  const ty = (y: number): string => ((y * 0.8 + 11) * k).toFixed(2);
  let out = '';
  let cmd = 'M';
  let idx = 0;
  const re = /([MLHVCZ])|(-?\d+(?:\.\d+)?)/g;
  let m = re.exec(d);
  while (m !== null) {
    if (m[1] !== undefined) {
      cmd = m[1];
      idx = 0;
      out += cmd;
    } else {
      const v = parseFloat(m[2]);
      if (cmd === 'H') {
        out += `${tx(v)} `;
      } else if (cmd === 'V') {
        out += `${ty(v)} `;
      } else {
        out += idx % 2 === 0 ? `${tx(v)},` : `${ty(v)} `;
      }
      idx++;
    }
    m = re.exec(d);
  }
  return out;
}

function randomEmoji(list: string[]): string {
  return list.length > 0 ? list[Math.floor(Math.random() * list.length)] : '';
}

@ComponentV2
export struct EasterEggPage {
  colors: ColorScheme = appSettings.colors;
  @Local emojis: string[] = [];
  @Local navX: number = 0;
  @Local x: number = 0;
  @Local y: number = 0;
  @Local rotation: number = 0;
  @Local areaW: number = 0;
  @Local areaH: number = 0;
  @Local statusBarHeight: number = 0;
  @Local icons: string[] = [];
  private xSpeed: number = 10;
  private ySpeed: number = 10;
  private speed: number = 0.2;
  private bounces: number = 0;
  private counter: number = 0;
  private emojiTimer: number = -1;
  private moveTimer: number = -1;
  private placed: boolean = false;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    const all = allEmojis();
    this.emojis = Array.from<number>({ length: 11 }).map(() => randomEmoji(all));
    const tools = ALL_ENTRIES.map((s: ScreenInfo) => s.icon);
    this.icons = Array.from<number>({ length: 2000 }).map(() => tools[Math.floor(Math.random() * tools.length)]);
    this.emojiTimer = setInterval(() => {
      if (this.counter > 10) {
        this.counter = 0;
      }
      const next = this.emojis.slice();
      next[this.counter] = randomEmoji(all);
      next[10 - this.counter] = randomEmoji(all);
      this.emojis = next;
      this.counter++;
    }, 700);
    this.moveTimer = setInterval(() => this.step(), 10);
  }

  aboutToDisappear(): void {
    clearInterval(this.emojiTimer);
    clearInterval(this.moveTimer);
  }

  ballSize(): number {
    return Math.min(180, Math.min(this.areaW, this.areaH) * 0.3);
  }

  // the source moves in px per 10 ms: xSpeed * speed px
  step(): void {
    if (this.areaW <= 0) {
      return;
    }
    const ball = this.ballSize();
    const pxToVp = 1 / vp2px(1);
    if (!this.placed) {
      this.x = this.areaW - ball;
      this.y = this.areaH - ball;
      this.placed = true;
    }
    this.x += this.xSpeed * this.speed * pxToVp;
    this.y += this.ySpeed * this.speed * pxToVp;
    let bounced = false;
    if (this.x > this.areaW - ball || this.x < 0) {
      this.xSpeed = -this.xSpeed;
      bounced = true;
    }
    if (this.y > this.areaH - ball || this.y < 0) {
      this.ySpeed = -this.ySpeed;
      bounced = true;
    }
    if (bounced) {
      this.bounces++;
      // updateColorTuple(ColorTuple(Color(Random.nextInt()))) every 10 bounces (the app colours until going back)
      if (this.bounces % 10 === 0) {
        appSettings.setContentColor(Math.floor(Math.random() * 0xFFFFFF) | 0xFF000000);
      }
    }
    // rememberInfiniteTransition 0..360 in 2.5 s, reversed
    const t = (Date.now() % 5000) / 2500;
    this.rotation = (t <= 1 ? t : 2 - t) * 360;
  }

  @Builder
  TopBar() {
    Row() {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('exit'))
      .onClick(() => AppNav.back())
      Row() {
        ForEach(this.emojis, (e: string) => {
          EmojiItem({ path: e, fontSize: 22 })
        }, (e: string, i: number) => `${i}_${e}`)
      }
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .clip(true)
      Blank().width(48)
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  IconWall() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.icons.slice(0, Math.floor(this.areaW / 22) * Math.floor(this.areaH / 22)),
        (name: string) => {
          AppIcon({ name: name, color: hexAlpha(this.colors.secondary, 0.8), iconSize: 20 })
            .width(this.areaW / Math.max(1, Math.floor(this.areaW / 22)))
            .height(this.areaH / Math.max(1, Math.floor(this.areaH / 22)))
            .padding(1)
        }, (name: string, i: number) => `${i}`)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  Ball() {
    Stack() {
      Path()
        .commands(materialStarPath(this.ballSize()))
        .fill(this.colors.tertiaryContainer)
        .stroke(Color.Transparent)
        .width(this.ballSize())
        .height(this.ballSize())
      Column({ space: 4 }) {
        Stack() {
          ForEach(LAUNCHER_PATHS, (d: string) => {
            Path()
              .commands(launcherPath(d, this.ballSize() * 0.6))
              .fill(this.colors.onTertiaryContainer)
              .stroke(Color.Transparent)
              .width(this.ballSize() * 0.6)
              .height(this.ballSize() * 0.6)
              .position({ x: 0, y: 0 })
          }, (d: string, i: number) => `${i}`)
        }
        .width(this.ballSize() * 0.6)
        .height(this.ballSize() * 0.6)
        Column() {
          Text(tr('version'))
            .fontSize(16)
            .lineHeight(18)
            .maxLines(1)
            .fontColor(hexAlpha(this.colors.onTertiaryContainer, 0.9))
          Text(`${APP_VERSION}\n(${VERSION_CODE})`)
            .fontSize(12)
            .lineHeight(14)
            .maxLines(2)
            .textAlign(TextAlign.Center)
            .fontColor(hexAlpha(this.colors.onTertiaryContainer, 0.5))
        }
        .offset({ y: -this.ballSize() * 0.15 })
      }
      .rotate({ angle: -this.rotation })
    }
    .width(this.ballSize())
    .height(this.ballSize())
    .rotate({ angle: this.rotation })
    .position({ x: this.x, y: this.y })
    .onClick(() => {
      this.speed = this.speed === 0.2 ? Math.random() : 0.2;
      showConfetti();
    })
  }

  build() {
    NavDestination() {
      Column() {
        this.TopBar()
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.areaW > 0) {
            this.IconWall()
            this.Ball()
          }
        }
        .width('100%')
        .layoutWeight(1)
        .onAreaChange((_o: Area, n: Area) => {
          this.areaW = n.width as number;
          this.areaH = n.height as number;
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
    }
    .hideTitleBar(true)
    .translate({ x: `${this.navX}%` })
    .customTransition((op: NavigationOperation, isEnter: boolean) =>
      navTransitions(op, isEnter, (x: number) => {
        this.navX = x;
      }))
    .onBackPressed(() => {
      if (handleOverlayBack()) {
        return true;
      }
      AppNav.popped();
      return false;
    })
  }
}
