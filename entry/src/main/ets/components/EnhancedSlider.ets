import { appSettings } from '../common/Settings';
import { blendArgb, ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { borderWidthSetting, containerBorder } from '../common/Container';
import {
  CIRCLE, cornerStrength, sBg, sBorder, SHAPE_CUT, SHAPE_NOTCH, SHAPE_SCOOP, shapeClip, shaped, shapedAs, shapeType,
  sRadius
} from './Shapes';

// Port of core/ui widget/enhanced/EnhancedSlider + widget/sliders (FancySlider, M3Slider, M2Slider, HyperOSSlider).
// The style follows the SLIDER_TYPE setting: 0 Material You, 1 Fancy (default), 2 Material 2, 3 HyperOS.
// steps = number of stops between min and max (Compose `steps`).

export const MATERIAL_STAR_PATH: string =
  'M403.3913 8.7356C421.0787 -2.9119 444.002 -2.9119 461.6894 8.7356L518.743 46.3066C528.2839 52.5895 539.5995 ' +
    '55.6215 551.0036 54.9508L619.1989 50.9402C640.3404 49.6968 660.1926 61.1585 669.6865 80.0892L700.3109 ' +
    '141.1534C705.4321 151.365 713.7157 159.6486 723.9273 164.7699L784.9915 195.3942C803.9222 204.8881 815.3839 ' +
    '224.7403 814.1406 245.8818L810.1299 314.0771C809.4593 325.4812 812.4913 336.7969 818.7742 346.3378L856.3451 ' +
    '403.3913C867.9926 421.0787 867.9927 444.002 856.3452 461.6894L818.7742 518.743C812.4913 528.2839 809.4593 ' +
    '539.5995 810.1299 551.0036L814.1406 619.1989C815.3839 640.3404 803.9223 660.1926 784.9916 669.6865L723.9274 ' +
    '700.3109C713.7158 705.4321 705.4321 713.7157 700.3109 723.9273L669.6866 784.9915C660.1926 803.9222 640.3404 ' +
    '815.3839 619.1989 814.1406L551.0036 810.1299C539.5995 809.4593 528.2839 812.4913 518.743 818.7742L461.6894 ' +
    '856.3451C444.0021 867.9926 421.0787 867.9927 403.3914 856.3452L346.3378 818.7742C336.7969 812.4913 325.4812 ' +
    '809.4593 314.0771 810.1299L245.8818 814.1406C224.7404 815.3839 204.8882 803.9223 195.3942 784.9916L164.7699 ' +
    '723.9274C159.6486 713.7158 151.365 705.4321 141.1534 700.3109L80.0892 669.6866C61.1585 660.1926 49.6968 ' +
    '640.3404 50.9402 619.199L54.9508 551.0036C55.6215 539.5995 52.5895 528.2839 46.3066 518.743L8.7356 ' +
    '461.6894C-2.9119 444.0021 -2.9119 421.0787 8.7356 403.3914L46.3066 346.3378C52.5895 336.7969 55.6215 325.4813 ' +
    '54.9508 314.0771L50.9402 245.8818C49.6968 224.7404 61.1585 204.8882 80.0892 195.3942L141.1534 164.7699C151.365 ' +
    '159.6486 159.6486 151.365 164.7699 141.1534L195.3942 80.0892C204.8882 61.1585 224.7403 49.6968 245.8818 ' +
    '50.9402L314.0771 54.9508C325.4813 55.6215 336.7969 52.5895 346.3378 46.3066L403.3913 8.7356Z';

const starCache: Map<number, string> = new Map<number, string>();

// MaterialStarShape scaled to a size in vp, as Path commands (px)
export function starPath(sizeVp: number): string {
  const cached = starCache.get(sizeVp);
  if (cached !== undefined) {
    return cached;
  }
  const k = vp2px(sizeVp) / 865.0807;
  const res = MATERIAL_STAR_PATH.replace(/-?\d+(\.\d+)?/g, (m: string) => (parseFloat(m) * k).toFixed(2));
  starCache.set(sizeVp, res);
  return res;
}

export const K_SLIDER_TYPE_KEY = 'SLIDER_TYPE';
export const K_SLIDER_SHADOWS_KEY = 'DRAW_SLIDER_SHADOWS';

export function snapValue(v: number, min: number, max: number, steps: number): number {
  const c = Math.max(min, Math.min(max, v));
  if (steps <= 0 || max <= min) {
    return c;
  }
  const seg = (max - min) / (steps + 1);
  return min + Math.round((c - min) / seg) * seg;
}

@ComponentV2
export struct EnhancedSlider {
  @Param value: number = 0;
  @Param min: number = 0;
  @Param max: number = 1;
  @Param steps: number = 0;
  @Param isEnabled: boolean = true;
  @Param drawContainer: boolean = true;
  // SafeLocalContainerColor: the colour of the container the slider sits on
  @Param containerColor: string = '';
  // SliderDefaults.colors(...) overrides ('' = the style's default colour)
  @Param activeTrackColor: string = '';
  @Param inactiveTrackColor: string = '';
  @Param thumbColor: string = '';
  @Param activeTickColor: string = '';
  @Param inactiveTickColor: string = '';
  @Event onValue: (v: number) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  @Local w: number = 0;
  @Local dragging: boolean = false;
  colors: ColorScheme = appSettings.colors;

  type(): number {
    return appSettings.num(K_SLIDER_TYPE_KEY, 1);
  }

  shadows(): boolean {
    return appSettings.bool(K_SLIDER_SHADOWS_KEY, true);
  }

  fraction(): number {
    if (this.max <= this.min) {
      return 0;
    }
    return Math.max(0, Math.min(1, (this.value - this.min) / (this.max - this.min)));
  }

  // horizontal inset of the thumb centre's travel inside the slider
  inset(): number {
    const t = this.type();
    if (t === 1) {
      return 6 + 13;
    }
    if (t === 0) {
      return this.drawContainer ? 12 + 2 : 2;
    }
    if (t === 2) {
      return this.drawContainer ? 12 + 10 : 10;
    }
    return 0;
  }

  setFromX(x: number): void {
    if (!this.isEnabled || this.w <= 0) {
      return;
    }
    const ins = this.inset();
    const span = Math.max(1, this.w - ins * 2);
    const f = Math.max(0, Math.min(1, (x - ins) / span));
    const v = snapValue(this.min + f * (this.max - this.min), this.min, this.max, this.steps);
    if (v !== this.value) {
      this.onValue(v);
    }
  }

  base(): string {
    return this.containerColor.length > 0 ? this.containerColor : this.colors.surfaceContainer;
  }

  // Fancy container: container.copy(0.5) over surface
  fancyContainer(): string {
    return mixColors(this.base(), this.colors.surface, 0.5);
  }

  // M3 / HyperOS container: container.copy(0.3) over (secondaryContainer blend tertiaryContainer)
  m3Container(): string {
    const tint = this.colors.isDark ?
      hexAlpha(blendArgb(this.colors.tertiaryContainer, this.colors.secondaryContainer, 0.5), 0.1) :
      hexAlpha(blendArgb(this.colors.secondaryContainer, this.colors.tertiaryContainer, 0.3), 0.2);
    const under = mixColors(tint.substring(0, 1) + 'FF' + tint.substring(3), this.colors.surface,
      parseInt(tint.substring(1, 3), 16) / 255);
    return mixColors(this.base(), under, 0.3);
  }

  disabledTrack(): string {
    return hexAlpha(this.colors.onSurface, 0.12);
  }

  or(custom: string, fallback: string): string {
    return custom.length > 0 ? custom : fallback;
  }

  tickFractions(): number[] {
    const res: number[] = [];
    if (this.steps > 0 && this.steps < 200) {
      for (let i = 0; i <= this.steps + 1; i++) {
        res.push(i / (this.steps + 1));
      }
    }
    return res;
  }

  fancyInactive(): string {
    return this.isEnabled ? this.or(this.inactiveTrackColor, this.disabledTrack()) :
    hexAlpha(this.colors.onSurface, 0.06);
  }

  fancyActive(): string {
    return this.isEnabled ? this.or(this.activeTrackColor, this.colors.primaryContainer) :
    hexAlpha(this.colors.onSurface, 0.38);
  }

  fancyThumb(): string {
    return this.isEnabled ? this.or(this.thumbColor, this.colors.onPrimaryContainer) :
    hexAlpha(this.colors.onSurface, 0.38);
  }

  shapedThumb(): boolean {
    const t = shapeType();
    return t === SHAPE_CUT || t === SHAPE_SCOOP || t === SHAPE_NOTCH;
  }

  @Builder
  Fancy() {
    // FancyTrack: inactive pill + active pill reaching the thumb (+ cap radius); 26 dp star thumb rotating 1080° * f
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width('100%')
        .height(38)
        .borderRadius(sRadius(19))
        .backgroundColor(sBg(this.fancyInactive()))
        .drawModifier(shaped(CIRCLE, this.fancyInactive()))
      Row()
        .width(this.inset() - 6 + this.fraction() * Math.max(0, this.w - this.inset() * 2) + 38)
        .height(38)
        .borderRadius(sRadius(19))
        .backgroundColor(sBg(this.fancyActive()))
        .drawModifier(shaped(CIRCLE, this.fancyActive()))
        .position({ x: -19, y: 0 })
      ForEach(this.tickFractions(), (t: number) => {
        Circle()
          .width(2)
          .height(2)
          .fill(t <= this.fraction() ? this.or(this.activeTickColor, this.colors.inverseSurface) :
          this.or(this.inactiveTickColor, this.colors.surface))
          .position({ x: 13 + t * Math.max(0, this.w - this.inset() * 2) - 1, y: 18 })
      }, (t: number, i: number) => `${i}`)
      if (this.shapedThumb()) {
        // fancyThumbShape: Cut / Scoop / Notch draw AutoCircleShape (strength at least 0.5) instead of the star
        Column()
          .width(26)
          .height(26)
          .drawModifier(shapedAs(shapeType(), cornerStrength() >= 1 ? CIRCLE : 13 * Math.max(0.5, cornerStrength()),
            this.fancyThumb()))
          .rotate({ angle: 1080 * this.fraction() })
          .position({ x: this.fraction() * Math.max(0, this.w - this.inset() * 2), y: 6 })
      } else {
        Path()
          .commands(starPath(26))
          .width(26)
          .height(26)
          .fill(this.fancyThumb())
          .stroke(Color.Transparent)
          .rotate({ angle: 1080 * this.fraction() })
          .position({ x: this.fraction() * Math.max(0, this.w - this.inset() * 2), y: 6 })
      }
    }
    .width('100%')
    .height(38)
    .padding({ left: 6, right: 6 })
    .clip(true)
    .borderRadius(sRadius(19))
    .clipShape(shapeClip(CIRCLE, this.w, 38))
    .backgroundColor(sBg(this.drawContainer ? this.fancyContainer() : Color.Transparent))
    .drawModifier(this.drawContainer ? shaped(CIRCLE, this.fancyContainer(), borderWidthSetting() > 0 ?
      containerBorder(this.colors) : { width: 0.5, color: hexAlpha(this.colors.outlineVariant, 0.3) }) : undefined)
    .border(sBorder(this.drawContainer ? (borderWidthSetting() > 0 ? containerBorder(this.colors) :
      { width: 0.5, color: hexAlpha(this.colors.outlineVariant, 0.3) }) : { width: 0 }))
    .shadow(this.drawContainer && this.shadows() ? { radius: 2, color: '#26000000', offsetY: 1 } :
      { radius: 0, color: Color.Transparent })
  }

  @Builder
  MaterialYou() {
    // Material 3 slider: 16 dp track with a 6 dp gap around a 4 x 44 dp handle, stop indicator at the end
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width(Math.max(0, this.fraction() * (this.w - this.inset() * 2) - 6 + 2))
        .height(16)
        .borderRadius({ topLeft: 8, bottomLeft: 8, topRight: 2, bottomRight: 2 })
        .backgroundColor(this.isEnabled ? this.or(this.activeTrackColor, this.colors.primary) :
        hexAlpha(this.colors.onSurface, 0.38))
        .position({ x: 0, y: 14 })
      Row()
        .width(Math.max(0, (1 - this.fraction()) * (this.w - this.inset() * 2) - 6 + 2))
        .height(16)
        .borderRadius({ topLeft: 2, bottomLeft: 2, topRight: 8, bottomRight: 8 })
        .backgroundColor(this.isEnabled ? this.or(this.inactiveTrackColor, this.colors.secondaryContainer) :
        hexAlpha(this.colors.onSurface, 0.12))
        .position({ x: this.fraction() * (this.w - this.inset() * 2) + 8, y: 14 })
      Circle()
        .width(4)
        .height(4)
        .fill(this.colors.primary)
        .position({ x: Math.max(0, this.w - this.inset() * 2) - 4, y: 20 })
      // tick marks (steps): onPrimary-ish on the active part, onSecondaryContainer on the rest
      ForEach(this.tickFractions(), (t: number) => {
        if (Math.abs(t - this.fraction()) * (this.w - this.inset() * 2) > 8) {
          Circle()
            .width(2)
            .height(2)
            .fill(t <= this.fraction() ? this.or(this.activeTickColor, this.colors.secondaryContainer) :
            this.or(this.inactiveTickColor, this.colors.onSecondaryContainer))
            .position({ x: 2 + t * Math.max(0, this.w - this.inset() * 2) - 1, y: 21 })
        }
      }, (t: number, i: number) => `${i}`)
      Row()
        .width(4)
        .height(44)
        .borderRadius(2)
        .backgroundColor(this.isEnabled ? this.or(this.thumbColor, this.colors.primary) :
        hexAlpha(this.colors.onSurface, 0.38))
        .position({ x: this.fraction() * (this.w - this.inset() * 2) - 2 + 2, y: 0 })
    }
    .width('100%')
    .height(44)
    .padding({ left: this.inset() - 2, right: this.inset() - 2 })
    .margin({ top: this.drawContainer ? 2 : 0, bottom: this.drawContainer ? 2 : 0 })
    .borderRadius(this.drawContainer ? 12 : 0)
    .backgroundColor(this.drawContainer ? this.m3Container() : Color.Transparent)
    .border(this.drawContainer ? (borderWidthSetting() > 0 ? containerBorder(this.colors) :
      { width: 0.5, color: hexAlpha(this.colors.outlineVariant, 0.3) }) : { width: 0 })
  }

  @Builder
  Material2() {
    // Material 2 slider: 4 dp track, 20 dp round thumb
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width('100%')
        .height(4)
        .borderRadius(2)
        .backgroundColor(this.isEnabled ?
          this.or(this.inactiveTrackColor, hexAlpha(this.colors.primary, 0.24)) : hexAlpha(this.colors.onSurface, 0.24))
        .position({ x: 0, y: 18 })
      Row()
        .width(this.fraction() * (this.w - this.inset() * 2))
        .height(4)
        .borderRadius(2)
        .backgroundColor(this.isEnabled ? this.or(this.activeTrackColor, this.colors.primary) :
        hexAlpha(this.colors.onSurface, 0.32))
        .position({ x: 0, y: 18 })
      // M2 tick marks: onPrimary 54 % on the active part, primary 54 % on the rest
      ForEach(this.tickFractions(), (t: number) => {
        Circle()
          .width(2)
          .height(2)
          .fill(hexAlpha(t <= this.fraction() ? this.colors.onPrimary : this.colors.primary, 0.54))
          .position({ x: t * Math.max(0, this.w - this.inset() * 2) - 1, y: 19 })
      }, (t: number, i: number) => `${i}`)
      Circle()
        .width(20)
        .height(20)
        .fill(this.isEnabled ? this.or(this.thumbColor, this.colors.primary) :
        mixColors(this.colors.onSurface, this.colors.surface, 0.38))
        .position({ x: this.fraction() * (this.w - this.inset() * 2) - 10, y: 10 })
    }
    .width('100%')
    .height(40)
    .padding({ left: this.inset(), right: this.inset() })
    .margin({ top: this.drawContainer ? 2 : 0, bottom: this.drawContainer ? 2 : 0 })
    .borderRadius(this.drawContainer ? 12 : 0)
    .backgroundColor(this.drawContainer ? this.m3Container() : Color.Transparent)
    .border(this.drawContainer ? (borderWidthSetting() > 0 ? containerBorder(this.colors) :
      { width: 0.5, color: hexAlpha(this.colors.outlineVariant, 0.3) }) : { width: 0 })
  }

  @Builder
  HyperOS() {
    // HyperOS: 30 dp pill track, the active part fills from the start, no thumb
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width(this.fraction() * this.w)
        .height(30)
        .backgroundColor(this.isEnabled ? this.or(this.activeTrackColor, this.colors.primary) :
        hexAlpha(this.colors.onSurface, 0.38))
      ForEach(this.tickFractions(), (t: number) => {
        Circle()
          .width(2)
          .height(2)
          .fill(t <= this.fraction() ? this.colors.secondaryContainer : this.colors.onSecondaryContainer)
          .position({ x: t * this.w - 1, y: 14 })
      }, (t: number, i: number) => `${i}`)
    }
    .width('100%')
    .height(30)
    .clip(true)
    .borderRadius(15)
    .backgroundColor(this.drawContainer ? this.m3Container() : this.colors.secondaryContainer)
    .border(this.drawContainer ? (borderWidthSetting() > 0 ? containerBorder(this.colors) :
      { width: 0.5, color: hexAlpha(this.colors.outlineVariant, 0.3) }) : { width: 0 })
  }

  build() {
    Stack() {
      if (this.type() === 1) {
        this.Fancy()
      } else if (this.type() === 0) {
        this.MaterialYou()
      } else if (this.type() === 2) {
        this.Material2()
      } else {
        this.HyperOS()
      }
    }
    .width('100%')
    .opacity(this.isEnabled ? 1 : 0.9)
    .onAreaChange((o: Area, n: Area) => {
      this.w = Number(n.width);
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart((e: GestureEvent) => {
          this.dragging = true;
          if (e.fingerList.length > 0) {
            this.setFromX(e.fingerList[0].localX);
          }
        })
        .onActionUpdate((e: GestureEvent) => {
          if (e.fingerList.length > 0) {
            this.setFromX(e.fingerList[0].localX);
          }
        })
        .onActionEnd(() => {
          this.dragging = false;
          this.onFinished();
        })
        .onActionCancel(() => {
          this.dragging = false;
          this.onFinished();
        }),
      TapGesture()
        .onAction((e: GestureEvent) => {
          if (e.fingerList.length > 0) {
            this.setFromX(e.fingerList[0].localX);
            this.onFinished();
          }
        })
    ))
  }
}
