import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AlertOverlay } from './AlertOverlay';
import { EnhancedSlider } from './EnhancedSlider';
import { IconBox } from './IconBox';
import { AppIcon } from './AppIcon';
import { containerBorder, motion } from '../common/Container';
import { CIRCLE, sBg, sBorder, shaped, sRadius, sShadow } from './Shapes';

@Builder
function noAdditional() {
}

// "1.50" -> "1.5", "4.0" -> "4" (String.trimTrailingZero)
export function trimTrailingZero(v: number | string): string {
  let s = typeof v === 'number' ? `${v}` : v;
  if (s.indexOf('.') >= 0 && s.indexOf('e') < 0) {
    while (s.endsWith('0')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
  }
  return s;
}

// String.filterDecimal of ValueDialog
export function filterDecimal(text: string): string {
  let t = text.replace(/,/g, '.').replace(/[^0-9.\-]/g, '');
  t = (t.startsWith('-') ? '-' : '') + t.replace(/-/g, '');
  const parts = t.split('.');
  if (parts.length <= 1) {
    return parts[0];
  }
  return parts[0] + '.' + parts.slice(1).join('');
}

// Port of core/ui widget/enhanced/EnhancedSliderItem (+ value/ValueText, value/ValueDialog):
// icon + title + value chip (tap: type a value, long press: back to the value it had when shown) above the slider.
@ComponentV2
export struct EnhancedSliderItem {
  @Param value: number = 0;
  @Param title: string = '';
  @Param icon: string = '';
  @Param min: number = 0;
  @Param max: number = 1;
  @Param steps: number = 0;
  @Param valueSuffix: string = '';
  // decimals shown in the value chip (internalStateTransformation), -1 = as is (2 decimals max)
  @Param decimals: number = -1;
  @Param customText: string = '';
  @Param isEnabled: boolean = true;
  @Param behaveAsContainer: boolean = true;
  @Param containerColor: string = '';
  @Param canInputValue: boolean = true;
  // a warning shown under the slider ('' = none)
  @Param warning: string = '';
  // corner radii of the container (ShapeDefaults.default = 20 by default; grouped items pass their own)
  @Param radius: BorderRadiuses = { topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20 };
  @Event onValue: (v: number) => void = () => {
  };
  @Event onFinished: (v: number) => void = () => {
  };
  // additionalContent under the slider
  @BuilderParam additional: () => void = noAdditional;
  @Local showDialog: boolean = false;
  @Local showTooltip: boolean = false;
  @Local chipPressed: boolean = false;
  private chipPressedAt: number = 0;
  @Local input: string = '';
  private resetValue: number = 0;
  private tooltipTimer: number = -1;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.resetValue = this.value;
  }

  shown(v: number): string {
    if (this.customText.length > 0) {
      return this.customText;
    }
    let n = v;
    if (this.decimals >= 0) {
      n = Math.round(v * Math.pow(10, this.decimals)) / Math.pow(10, this.decimals);
    } else {
      n = Math.round(v * 100) / 100;
    }
    return `${trimTrailingZero(n)}${this.valueSuffix}`;
  }

  bg(): string {
    return this.containerColor.length > 0 ? this.containerColor : this.colors.surfaceContainer;
  }

  reset(): void {
    this.onValue(this.resetValue);
    this.onFinished(this.resetValue);
  }

  submit(): void {
    const p = parseFloat(this.input);
    if (isNaN(p) || !isFinite(p)) {
      return;
    }
    this.showDialog = false;
    const v = Math.max(this.min, Math.min(this.max, p));
    this.onValue(v);
    this.onFinished(v);
  }

  @Builder
  ValueDialogContent() {
    TextInput({ text: this.input })
      .type(InputType.NUMBER_DECIMAL)
      .textAlign(TextAlign.Center)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .height(56)
      .borderRadius(20)
      .backgroundColor(Color.Transparent)
      .border({ width: 1, color: this.colors.outline })
      .defaultFocus(true)
      .selectAll(true)
      .enterKeyType(EnterKeyType.Done)
      .onChange((t: string) => {
        this.input = filterDecimal(t);
      })
      .onSubmit(() => this.submit())
  }

  @Builder
  ValueDialog() {
    AlertOverlay({
      icon: 'Outlined.Counter',
      title: tr('value_in_range', trimTrailingZero(this.min), trimTrailingZero(this.max)),
      confirmText: tr('ok'),
      confirmTonal: true,
      onConfirm: () => this.submit(),
      onDismiss: () => {
        this.showDialog = false;
      },
      content: () => {
        this.ValueDialogContent()
      }
    })
  }

  // TooltipState.show(): a non-persistent rich tooltip hides itself after 1.5 s
  openTooltip(): void {
    this.showTooltip = true;
    clearTimeout(this.tooltipTimer);
    this.tooltipTimer = setTimeout(() => {
      this.showTooltip = false;
    }, 1500);
  }

  compact(): boolean {
    return appSettings.bool('USE_COMPACT_SELECTORS_LAYOUT', false);
  }

  @Builder
  ValueChip(fill: boolean = false) {
    // ValueText: secondaryContainer 25 % chip, text at 50 % alpha (compact layout: Modifier.width(108.dp))
    Text(this.shown(this.value))
      .width(fill ? '100%' : undefined)
      .fontSize(14)
      .lineHeight(18)
      .fontColor(hexAlpha(this.colors.onSurface, 0.5))
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .padding({ left: 16, right: 16, top: 6, bottom: 6 })
      .border(sBorder(containerBorder(this.colors)))
      // shapeByInteraction(AutoCircleShape -> ButtonDefaults.pressedShape): the pressed shape stays at least the
      // "shape by interaction throttle" (settings, default 200 ms)
      .borderRadius(sRadius(this.chipPressed ? 8 : CIRCLE))
      .animation({ duration: motion(200), curve: Curve.FastOutSlowIn })
      .backgroundColor(sBg(hexAlpha(this.colors.secondaryContainer, 0.25)))
      .drawModifier(shaped(this.chipPressed ? 8 : CIRCLE, hexAlpha(this.colors.secondaryContainer, 0.25),
        containerBorder(this.colors), this.isEnabled ? { radius: 1.5, color: '#22000000', offsetY: 0.5 } : undefined))
      .shadow(sShadow(this.isEnabled ? { radius: 1.5, color: '#22000000', offsetY: 0.5 } :
        { radius: 0, color: Color.Transparent }))
      .onTouch((e: TouchEvent) => {
        if (e.type === TouchType.Down) {
          this.chipPressed = true;
          this.chipPressedAt = Date.now();
        } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
          const throttle = appSettings.num('SHAPE_BY_INTERACTION_THROTTLE', 200);
          const wait = Math.max(0, throttle - (Date.now() - this.chipPressedAt));
          setTimeout(() => {
            this.chipPressed = false;
          }, wait);
        }
      })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500 }).onAction(() => {
          if (this.isEnabled) {
            this.reset();
          }
        }),
        TapGesture().onAction(() => {
          if (this.isEnabled && this.canInputValue) {
            this.input = trimTrailingZero(Math.round(this.value * 1000) / 1000);
            this.showDialog = true;
          }
        })))
  }

  @Builder
  Tooltip() {
    // RichTooltip: tertiaryContainer, title + value
    Column({ space: 4 }) {
      Text(this.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onTertiaryContainer)
      Text(this.shown(this.value)).fontSize(14).fontColor(hexAlpha(this.colors.onTertiaryContainer, 0.5))
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.colors.tertiaryContainer)
  }

  @Builder
  CompactRow() {
    // isCompactLayout: [icon (tooltip) | title] slider value
    Row() {
      if (this.icon.length > 0) {
        IconBox({ name: this.icon })
          .margin({ left: 12, top: 8 })
          .bindPopup(this.showTooltip, {
            builder: () => {
              this.Tooltip()
            },
            placement: Placement.Top,
            popupColor: this.colors.tertiaryContainer,
            enableArrow: false,
            onStateChange: (e) => {
              if (!e.isVisible) {
                this.showTooltip = false;
              }
            }
          })
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture().onAction(() => this.openTooltip()),
            TapGesture().onAction(() => this.openTooltip())))
      } else {
        Text(this.title)
          .fontSize(14)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .constraintSize({ maxWidth: 100 })
          .margin({ left: 12, top: 8 })
      }
      Column() {
        EnhancedSlider({
          value: this.value,
          min: this.min,
          max: this.max,
          steps: this.steps,
          isEnabled: this.isEnabled,
          containerColor: this.bg(),
          onValue: (v: number) => this.onValue(v),
          onFinished: () => this.onFinished(this.value)
        })
      }
      .layoutWeight(1)
      .padding({ left: 12, right: 12, top: 8 })

      Column() {
        this.ValueChip(true)
      }
      .width(108)
      .padding({ top: 8, right: 8 })
    }
    .width('100%')
    .padding({ bottom: 8 })
  }

  build() {
    if (this.compact()) {
      Column() {
        this.CompactRow()
      }
      .width('100%')
      .border(sBorder(this.behaveAsContainer ? containerBorder(this.colors) : { width: 0 }))
      .borderRadius(this.behaveAsContainer ? sRadius(this.radius) : 0)
      .backgroundColor(sBg(this.behaveAsContainer ? this.bg() : Color.Transparent))
      .drawModifier(this.behaveAsContainer ? shaped(this.radius, this.bg(), containerBorder(this.colors)) : undefined)
      .opacity(this.isEnabled ? 1 : 0.5)
      .bindContentCover($$this.showDialog, this.ValueDialog(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
    } else {
      this.Normal()
    }
  }

  @Builder
  Normal() {
    Column() {
      Row() {
        if (this.icon.length > 0) {
          IconBox({ name: this.icon })
            .margin({ left: 12 })
        }
        Text(this.title)
          .fontSize(16)
          .fontWeight(this.behaveAsContainer ? FontWeight.Medium : FontWeight.Normal)
          .lineHeight(18)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
          .margin({ left: this.behaveAsContainer ? 16 : 6, right: this.behaveAsContainer ? 16 : 6 })
        Column() {
          this.ValueChip()
        }
        .margin({ right: 14 })
      }
      .width('100%')
      .padding({ top: 8 })
      .margin({ bottom: 8 })

      EnhancedSlider({
        value: this.value,
        min: this.min,
        max: this.max,
        steps: this.steps,
        isEnabled: this.isEnabled,
        containerColor: this.bg(),
        onValue: (v: number) => this.onValue(v),
        onFinished: () => this.onFinished(this.value)
      })
      .padding(6)

      this.additional()

      // additionalContent: a warning InfoContainer (errorContainer 40 %, onErrorContainer 70 %)
      if (this.warning.length > 0) {
        Row() {
          AppIcon({ name: 'Outlined.Info', color: hexAlpha(this.colors.onErrorContainer, 0.7) })
          Text(this.warning)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(hexAlpha(this.colors.onErrorContainer, 0.7))
            .layoutWeight(1)
            .margin({ left: 12 })
        }
        .width('100%')
        .padding(12)
        .margin({ left: 4, right: 4, bottom: 4 })
        .borderRadius(16)
        .backgroundColor(hexAlpha(this.colors.errorContainer, 0.4))
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
    }
    .width('100%')
    .border(sBorder(this.behaveAsContainer ? containerBorder(this.colors) : { width: 0 }))
    .borderRadius(this.behaveAsContainer ? sRadius(this.radius) : 0)
    .backgroundColor(sBg(this.behaveAsContainer ? this.bg() : Color.Transparent))
    .drawModifier(this.behaveAsContainer ? shaped(this.radius, this.bg(), containerBorder(this.colors)) : undefined)
    .opacity(this.isEnabled ? 1 : 0.5)
    .bindContentCover($$this.showDialog, this.ValueDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
