import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha, mixColors, blendArgb } from '../common/Theme';
import { elevationShadow, motion, noShadow, switchShadow } from '../common/Container';
import { AppIcon } from './AppIcon';
import { CIRCLE, plainCorners, shaped } from './Shapes';

// SwitchType (settings 'SWITCH_TYPE'): MaterialYou, Compose, Pixel, Fluent, Cupertino, LiquidGlass, HyperOS, OneUI
export const SW_MATERIAL_YOU = 0;
export const SW_COMPOSE = 1;
export const SW_PIXEL = 2;
export const SW_FLUENT = 3;
export const SW_CUPERTINO = 4;
export const SW_LIQUID = 5;
export const SW_HYPER_OS = 6;
export const SW_ONE_UI = 7;

class SwitchColors {
  thumb: string = '';
  track: string = '';
  border: string = '';
}

class Geometry {
  width: number = 0;
  height: number = 0;
  // the track inside the box
  trackX: number = 0;
  trackW: number = 0;
  trackH: number = 0;
  border: number = 0;
  thumbW: number = 0;
  thumbH: number = 0;
  thumbX: number = 0;
  // OneUI: the stroke drawn around the thumb
  thumbStroke: number = 0;
}

// Port of core/ui widget/switches (M3Switch/ComposeSwitch, PixelSwitch, FluentSwitch, CupertinoSwitch,
// LiquidGlassSwitch fallback, HyperOSSwitch, OneUISwitch) behind EnhancedSwitch: sizes, colours, pressed state
// and drag-to-toggle as in the source.
@ComponentV2
export struct AppSwitch {
  @Param checked: boolean = false;
  @Param isEnabled: boolean = true;
  // false: the row handles the tap (hit test passes through), as most PreferenceRowSwitch rows here
  @Param interactive: boolean = false;
  // settingsState.drawSwitchShadows (EnhancedSwitch container shadow)
  @Param withShadow: boolean = true;
  @Event onChange: (v: boolean) => void = () => {
  };
  @Local pressed: boolean = false;
  // drag progress 0..1 while dragging, -1 otherwise
  @Local drag: number = -1;
  // Liquid Glass: the press / release played when the value changes
  @Local pulse: boolean = false;
  colors: ColorScheme = appSettings.colors;
  private dragStart: number = 0;
  private pulseTimer: number = -1;

  type(): number {
    return appSettings.num('SWITCH_TYPE', SW_COMPOSE);
  }

  progress(): number {
    return this.drag >= 0 ? this.drag : (this.checked ? 1 : 0);
  }

  // SwitchDefaults.colors(disabledUncheckedThumbColor = onSurface 12 % over surface)
  m3Colors(): SwitchColors {
    const c = new SwitchColors();
    const s = this.colors;
    const t = this.type();
    if (this.isEnabled) {
      if (this.checked) {
        c.thumb = s.onPrimary;
        c.track = s.primary;
        c.border = hexAlpha(s.primary, 0);
      } else {
        c.thumb = s.outline;
        // HyperOS: uncheckedTrackColor = surfaceContainerHigh
        c.track = t === SW_HYPER_OS ? s.surfaceContainerHigh : s.surfaceContainerHighest;
        c.border = s.outline;
      }
    } else {
      if (this.checked) {
        c.thumb = s.surface;
        c.track = hexAlpha(s.onSurface, 0.12);
        c.border = hexAlpha(s.onSurface, 0);
      } else {
        c.thumb = mixColors(s.onSurface, s.surface, 0.12);
        c.track = hexAlpha(t === SW_HYPER_OS ? s.surfaceContainerHigh : s.surfaceContainerHighest, 0.12);
        c.border = hexAlpha(s.onSurface, 0.12);
      }
    }
    return c;
  }

  // CupertinoSwitchDefaults.colors()
  cupertinoColors(): SwitchColors {
    const c = new SwitchColors();
    const s = this.colors;
    const dark = appSettings.isDark();
    c.thumb = dark ? s.onSurface : s.surfaceContainerLowest;
    const checkedTrack = dark ? blendArgb(s.primary, '#FF000000', 0.5) : s.primary;
    const uncheckedTrack = hexAlpha(s.outline, 0.33);
    c.track = this.checked ? (this.isEnabled ? checkedTrack : hexAlpha(checkedTrack, 0.33)) : uncheckedTrack;
    c.border = hexAlpha(c.track, 0);
    return c;
  }

  // OneUISwitch ActualSwitchColors.forConfig with uncheckedTrackColor = surfaceContainerLow
  oneUiColors(): SwitchColors {
    const c = new SwitchColors();
    const s = this.colors;
    if (this.isEnabled && this.checked) {
      c.thumb = s.onPrimary;
      c.track = s.primary;
      c.border = s.primary;
    } else if (!this.isEnabled && this.checked) {
      c.thumb = s.surface;
      c.track = hexAlpha(s.onSurface, 0.12);
      c.border = c.track;
    } else if (this.isEnabled) {
      c.thumb = s.surfaceContainerLow;
      c.track = s.outline;
      c.border = s.outline;
    } else {
      c.thumb = hexAlpha(s.surfaceContainerLow, 0.12);
      c.track = mixColors(s.onSurface, s.surface, 0.12);
      c.border = c.track;
    }
    return c;
  }

  colorsFor(): SwitchColors {
    const t = this.type();
    if (t === SW_CUPERTINO || t === SW_LIQUID) {
      return this.cupertinoColors();
    }
    if (t === SW_ONE_UI) {
      return this.oneUiColors();
    }
    return this.m3Colors();
  }

  geometry(): Geometry {
    const g = new Geometry();
    const p = this.progress();
    const big = this.pressed || this.drag >= 0;
    switch (this.type()) {
      case SW_PIXEL: {
        // 56 x 28, outline 1.8, handle 20, offset 4 .. 56 - 10 - 14
        g.width = 56;
        g.height = 28;
        g.trackX = 0;
        g.trackW = 56;
        g.trackH = 28;
        g.border = 1.8;
        g.thumbW = 20;
        g.thumbH = 20;
        g.thumbX = 4 + p * (32 - 4);
        break;
      }
      case SW_FLUENT: {
        // 48 x 24, border 1, padding 4; thumb 12 x 12 (pressed 17 x 14), translation 2 .. 32 - w / 2
        g.width = 48;
        g.height = 24;
        g.trackW = 48;
        g.trackH = 24;
        g.border = 1;
        g.thumbW = big ? 17 : 12;
        g.thumbH = big ? 14 : 12;
        g.thumbX = 4 + 2 + p * (32 - g.thumbW / 2 - 2);
        break;
      }
      case SW_LIQUID: {
        // LiquidToggle: 64 x 28 track, 40 x 24 thumb at 2 .. 22 (the press grows it 1.5x around its centre)
        g.width = 64;
        g.height = 28;
        g.trackW = 64;
        g.trackH = 28;
        g.thumbW = 40;
        g.thumbH = 24;
        g.thumbX = 2 + p * 20;
        break;
      }
      case SW_CUPERTINO: {
        g.width = 51;
        g.height = 31;
        g.trackW = g.width;
        g.trackH = g.height;
        g.thumbH = g.height - 4;
        g.thumbW = g.thumbH * (big ? 1.25 : 1);
        g.thumbX = 2 + p * (g.width - 4 - g.thumbW);
        break;
      }
      case SW_HYPER_OS: {
        // 50 x 28.5; thumb 20 (pressed 23) at 4 .. 26 (pressed 3 .. 24)
        g.width = 50;
        g.height = 28.5;
        g.trackW = 50;
        g.trackH = 28.5;
        g.thumbW = big ? 23 : 20;
        g.thumbH = g.thumbW;
        const start = big ? 3 : 4;
        const end = big ? 24 : 26;
        g.thumbX = start + p * (end - start);
        break;
      }
      case SW_ONE_UI: {
        // track 35 x 18.5 (+2 overshoot each side), thumb 22 with a 2 vp stroke
        g.width = 39;
        g.height = 22;
        g.trackX = 2;
        g.trackW = 35;
        g.trackH = 18.5;
        g.thumbW = 22;
        g.thumbH = 22;
        g.thumbStroke = 2;
        g.thumbX = p * (39 - 22);
        break;
      }
      default: {
        // M3 / Compose: 52 x 32, outline 2; thumb 16 unchecked, 24 checked, 28 pressed
        g.width = 52;
        g.height = 32;
        g.trackW = 52;
        g.trackH = 32;
        g.border = 2;
        const size = big ? 28 : (this.checked || (this.drag >= 0 && this.drag > 0.5) ? 24 : 16);
        g.thumbW = size;
        g.thumbH = size;
        const centre = 16 + p * (52 - 32);
        g.thumbX = centre - size / 2;
        break;
      }
    }
    return g;
  }

  thumbShadow(): ShadowOptions {
    const t = this.type();
    if (t === SW_LIQUID) {
      // drawBackdrop shadow: 4 dp, black 5 %
      return { radius: 4, color: '#0D000000' };
    }
    if (t === SW_CUPERTINO && this.isEnabled && appSettings.bool('DRAW_SWITCH_SHADOWS', true)) {
      return elevationShadow(4);
    }
    return noShadow();
  }

  // LiquidToggle pressProgress: the thumb turns to glass while pressed / dragged and while the value animates
  // (animateToValue = press + move + release)
  glass(): boolean {
    return this.type() === SW_LIQUID && this.isEnabled && (this.pressed || this.drag >= 0 || this.pulse);
  }

  @Monitor('checked')
  onChecked(): void {
    if (this.type() !== SW_LIQUID) {
      return;
    }
    this.pulse = true;
    clearTimeout(this.pulseTimer);
    this.pulseTimer = setTimeout(() => {
      this.pulse = false;
    }, Math.max(1, motion(350)));
  }

  // the glass: clear surface showing the track through it, an inner shadow, the ambient highlight rim and a
  // red / blue fringe for the lens' chromatic aberration (backdrop lens itself has no ArkUI counterpart)
  @Builder
  GlassLayer() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.geometry().thumbH / 2)
        .radialGradient({
          center: ['50%', '50%'],
          radius: this.geometry().thumbW / 2,
          colors: [['#00000000', 0.55], ['#1F000000', 1.0]]
        })
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.geometry().thumbH / 2)
        .border({ width: 0.75, color: '#40FF3B30' })
        .translate({ x: -0.6 })
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.geometry().thumbH / 2)
        .border({ width: 0.75, color: '#400A84FF' })
        .translate({ x: 0.6 })
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.geometry().thumbH / 2)
        .border({ width: 1, color: '#A6FFFFFF' })
        .linearGradient({
          angle: 180,
          colors: [['#33FFFFFF', 0], ['#00FFFFFF', 0.45], ['#00FFFFFF', 0.8], ['#1AFFFFFF', 1]]
        })
    }
    .width('100%')
    .height('100%')
    .opacity(this.glass() ? 1 : 0)
    .animation({ duration: motion(200), curve: Curve.EaseOut })
  }

  finishDrag(): void {
    const v = this.drag > 0.5;
    this.drag = -1;
    this.pressed = false;
    if (v !== this.checked) {
      this.onChange(v);
    }
  }

  // the default ComposeSwitch follows the shape type; the other switch styles keep their own look
  shapedSwitch(): boolean {
    return !plainCorners() && this.type() === SW_COMPOSE;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // track
      Column()
        .width(this.geometry().trackW)
        .height(this.geometry().trackH)
        .position({ x: this.geometry().trackX, y: (this.geometry().height - this.geometry().trackH) / 2 })
        .borderRadius(this.shapedSwitch() ? 0 : this.geometry().trackH / 2)
        .backgroundColor(this.shapedSwitch() ? Color.Transparent : this.colorsFor().track)
        .border(this.shapedSwitch() ? { width: 0 } :
          { width: this.geometry().border, color: this.colorsFor().border })
        // ComposeSwitch: track and thumb in AutoCircleShape (the shape type)
        .drawModifier(this.shapedSwitch() ? shaped(CIRCLE, this.colorsFor().track,
          { width: this.geometry().border, color: this.colorsFor().border }) : undefined)
        .animation({ duration: motion(300), curve: Curve.EaseInOut })
      // thumb; PreferenceRowSwitch passes thumbIcon = Check while checked, which only ComposeSwitch draws
      // (SwitchDefaults.IconSize 16, checkedIconColor onPrimaryContainer / disabled onSurface 38 %)
      Column() {
        if (this.checked && this.type() === SW_COMPOSE) {
          AppIcon({
            name: 'Rounded.Done',
            color: this.isEnabled ? this.colors.onPrimaryContainer : hexAlpha(this.colors.onSurface, 0.38),
            iconSize: 16
          })
        }
        if (this.type() === SW_LIQUID) {
          this.GlassLayer()
        }
      }
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .width(this.geometry().thumbW)
        .height(this.geometry().thumbH)
        .position({ x: this.geometry().thumbX, y: (this.geometry().height - this.geometry().thumbH) / 2 })
        .borderRadius(this.shapedSwitch() ? 0 : this.geometry().thumbH / 2)
        // Liquid: onDrawSurface thumbColor * (1 - pressProgress); pressedScale 1.5
        .backgroundColor(this.shapedSwitch() ? Color.Transparent :
          (this.glass() ? hexAlpha(this.colorsFor().thumb, 0) : this.colorsFor().thumb))
        .drawModifier(this.shapedSwitch() ? shaped(CIRCLE, this.colorsFor().thumb,
          { width: this.geometry().thumbStroke, color: this.colorsFor().border }) : undefined)
        .scale(this.glass() ? { x: 1.5, y: 1.5 } : { x: 1, y: 1 })
        .border(this.shapedSwitch() ? { width: 0 } :
          { width: this.geometry().thumbStroke, color: this.colorsFor().border })
        .shadow(this.shapedSwitch() ? noShadow() : this.thumbShadow())
        .animation(this.drag >= 0 ? { duration: 0 } : { duration: motion(250), curve: Curve.EaseInOut })
    }
    .width(this.geometry().width)
    .height(this.geometry().height)
    .borderRadius(this.geometry().height / 2)
    .shadow(this.withShadow && this.isEnabled && !this.shapedSwitch() ? switchShadow() : noShadow())
    .opacity(1)
    .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
    .accessibilityRole(AccessibilityRoleType.SWITCH)
    .accessibilityChecked(this.checked)
    .onTouch((e: TouchEvent) => {
      if (!this.interactive || !this.isEnabled) {
        return;
      }
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      if (this.interactive && this.isEnabled) {
        this.onChange(!this.checked);
      }
    })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
        .onActionStart(() => {
          if (!this.interactive || !this.isEnabled) {
            return;
          }
          this.dragStart = this.checked ? 1 : 0;
          this.drag = this.dragStart;
        })
        .onActionUpdate((e: GestureEvent) => {
          if (this.drag < 0) {
            return;
          }
          const g = this.geometry();
          const range = Math.max(1, g.width - g.thumbW);
          this.drag = Math.max(0, Math.min(1, this.dragStart + e.offsetX / range));
        })
        .onActionEnd(() => {
          if (this.drag >= 0) {
            this.finishDrag();
          }
        })
        .onActionCancel(() => {
          if (this.drag >= 0) {
            this.finishDrag();
          }
        })
    )
  }
}
