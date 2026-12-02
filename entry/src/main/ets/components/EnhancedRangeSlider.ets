import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { borderWidthSetting, containerBorder } from '../common/Container';
import { K_SLIDER_TYPE_KEY, snapValue, starPath } from './EnhancedSlider';
import { IconBox } from './IconBox';
import { filterDecimal, trimTrailingZero } from './EnhancedSliderItem';
import { AlertOverlay } from './AlertOverlay';
import { tr } from '../common/Strings';

@Builder
function noContent() {
}

// EnhancedRangeSliderItem: title row (icon, title, "start ·· end" value chips), a two-thumb slider in the
// SLIDER_TYPE style (Fancy star thumbs by default) and optional additional content below.
@ComponentV2
export struct EnhancedRangeSliderItem {
  @Param start: number = 0;
  @Param end: number = 1;
  @Param min: number = 0;
  @Param max: number = 1;
  @Param steps: number = 0;
  @Param title: string = '';
  @Param icon: string = '';
  @Param decimals: number = 3;
  @Param containerColor: string = '';
  @Event onRange: (s: number, e: number) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  @BuilderParam additional: () => void = noContent;
  colors: ColorScheme = appSettings.colors;
  @Local w: number = 0;
  @Local showTooltip: boolean = false;
  private tooltipTimer: number = -1;
  private active: number = -1; // 0 start thumb, 1 end thumb

  type(): number {
    return appSettings.num(K_SLIDER_TYPE_KEY, 1);
  }

  frac(v: number): number {
    return this.max <= this.min ? 0 : Math.max(0, Math.min(1, (v - this.min) / (this.max - this.min)));
  }

  inset(): number {
    return 6 + 13;
  }

  span(): number {
    return Math.max(1, this.w - this.inset() * 2);
  }

  valueAt(x: number): number {
    const f = Math.max(0, Math.min(1, (x - this.inset()) / this.span()));
    const v = snapValue(this.min + f * (this.max - this.min), this.min, this.max, this.steps);
    const p = Math.pow(10, this.decimals);
    return Math.round(v * p) / p;
  }

  pick(x: number): void {
    const xs = this.inset() + this.frac(this.start) * this.span();
    const xe = this.inset() + this.frac(this.end) * this.span();
    if (Math.abs(x - xs) === Math.abs(x - xe)) {
      this.active = x < xs ? 0 : 1;
    } else {
      this.active = Math.abs(x - xs) < Math.abs(x - xe) ? 0 : 1;
    }
  }

  move(x: number): void {
    const v = this.valueAt(x);
    if (this.active === 0) {
      this.onRange(Math.min(v, this.end), this.end);
    } else {
      this.onRange(this.start, Math.max(v, this.start));
    }
  }

  base(): string {
    return this.containerColor.length > 0 ? this.containerColor : this.colors.surfaceContainer;
  }

  fmt(v: number): string {
    return trimTrailingZero(v.toFixed(this.decimals));
  }

  @Local dialogFor: number = -1; // 0 start, 1 end
  @Local input: string = '';
  private resetStart: number = 0;
  private resetEnd: number = 1;

  aboutToAppear(): void {
    this.resetStart = this.start;
    this.resetEnd = this.end;
  }

  submit(): void {
    const p = parseFloat(this.input);
    if (isNaN(p) || !isFinite(p)) {
      return;
    }
    const v = Math.max(this.min, Math.min(this.max, p));
    if (this.dialogFor === 0) {
      this.onRange(Math.min(v, this.end), this.end);
    } else {
      this.onRange(this.start, Math.max(v, this.start));
    }
    this.onFinished();
    this.dialogFor = -1;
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
        this.dialogFor = -1;
      },
      content: () => {
        this.DialogContent()
      }
    })
  }

  @Builder
  DialogContent() {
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

  // ValueText chips: tap = value dialog, long press = reset to the initial value
  @Builder
  Chip(text: () => string, which: number) {
    Text(text())
      .fontSize(14)
      .lineHeight(18)
      .fontColor(hexAlpha(this.colors.onSurface, 0.5))
      .maxLines(1)
      .padding({ left: 16, right: 16, top: 6, bottom: 6 })
      .border(containerBorder(this.colors))
      .borderRadius(16)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.25))
      .shadow({ radius: 1.5, color: '#22000000', offsetY: 0.5 })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500 }).onAction(() => {
          if (which === 0) {
            this.onRange(Math.min(this.resetStart, this.end), this.end);
          } else {
            this.onRange(this.start, Math.max(this.resetEnd, this.start));
          }
          this.onFinished();
        }),
        TapGesture().onAction(() => {
          this.input = trimTrailingZero(Math.round((which === 0 ? this.start : this.end) * 1000) / 1000);
          this.dialogFor = which;
        })))
  }

  @Builder
  Track() {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width('100%')
        .height(38)
        .borderRadius(19)
        .backgroundColor(hexAlpha(this.colors.onSurface, 0.12))
      // active part between the thumbs
      Row()
        .width((this.frac(this.end) - this.frac(this.start)) * this.span() + 38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(this.colors.primaryContainer)
        .position({ x: this.frac(this.start) * this.span() - 6, y: 0 })
      if (this.type() === 1) {
        Path()
          .commands(starPath(26))
          .width(26)
          .height(26)
          .fill(this.colors.onPrimaryContainer)
          .rotate({ angle: 1080 * this.frac(this.start) })
          .position({ x: this.frac(this.start) * this.span(), y: 6 })
        Path()
          .commands(starPath(26))
          .width(26)
          .height(26)
          .fill(this.colors.onPrimaryContainer)
          .rotate({ angle: 1080 * this.frac(this.end) })
          .position({ x: this.frac(this.end) * this.span(), y: 6 })
      } else {
        Circle()
          .width(24)
          .height(24)
          .fill(this.colors.primary)
          .position({ x: this.frac(this.start) * this.span() + 1, y: 7 })
        Circle()
          .width(24)
          .height(24)
          .fill(this.colors.primary)
          .position({ x: this.frac(this.end) * this.span() + 1, y: 7 })
      }
    }
    .width('100%')
    .height(38)
    .padding({ left: 6, right: 6 })
    .clip(true)
    .borderRadius(19)
    .backgroundColor(mixColors(this.base(), this.colors.surface, 0.5))
    .border(borderWidthSetting() > 0 ? containerBorder(this.colors) :
      { width: 0.5, color: hexAlpha(this.colors.outlineVariant, 0.3) })
    .onAreaChange((_o: Area, n: Area) => {
      this.w = Number(n.width);
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart((e: GestureEvent) => {
          if (e.fingerList.length > 0) {
            this.pick(e.fingerList[0].localX);
            this.move(e.fingerList[0].localX);
          }
        })
        .onActionUpdate((e: GestureEvent) => {
          if (e.fingerList.length > 0) {
            this.move(e.fingerList[0].localX);
          }
        })
        .onActionEnd(() => this.onFinished())
        .onActionCancel(() => this.onFinished()),
      TapGesture().onAction((e: GestureEvent) => {
        if (e.fingerList.length > 0) {
          this.pick(e.fingerList[0].localX);
          this.move(e.fingerList[0].localX);
          this.onFinished();
        }
      })))
  }

  compact(): boolean {
    return appSettings.bool('USE_COMPACT_SELECTORS_LAYOUT', false);
  }

  openTooltip(): void {
    this.showTooltip = true;
    clearTimeout(this.tooltipTimer);
    this.tooltipTimer = setTimeout(() => {
      this.showTooltip = false;
    }, 1500);
  }

  @Builder
  Tooltip() {
    Column({ space: 4 }) {
      Text(this.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onTertiaryContainer)
      Text(`${this.fmt(this.start)}..${this.fmt(this.end)}`)
        .fontSize(14)
        .fontColor(hexAlpha(this.colors.onTertiaryContainer, 0.5))
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.colors.tertiaryContainer)
  }

  @Builder
  CompactBody() {
    // isCompactLayout: [icon (tooltip) | title] slider [start ·· end]
    Row() {
      if (this.icon.length > 0) {
        IconBox({ name: this.icon })
          .margin({ left: 12 })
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
          .margin({ left: 12 })
      }
      Column() {
        this.Track()
      }
      .layoutWeight(1)
      .padding({ left: 12, right: 12 })

      Column() {
        Row() {
          this.Chip(() => this.fmt(this.start), 0)
        }.width(72).justifyContent(FlexAlign.Center)
        Text('··').fontColor(this.colors.onSurface)
        Row() {
          this.Chip(() => this.fmt(this.end), 1)
        }.width(72).justifyContent(FlexAlign.Center)
      }
      .margin({ right: 8 })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .bindContentCover(this.dialogFor >= 0, this.ValueDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  build() {
    if (this.compact()) {
      Column() {
        this.CompactBody()
        this.additional()
      }
      .width('100%')
      .borderRadius(24)
      .border(containerBorder(this.colors))
      .backgroundColor(this.base())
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
        }
        Text(this.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
          .margin({ left: this.icon.length > 0 ? 16 : 0 })
        this.Chip(() => this.fmt(this.start), 0)
        Text('··').fontColor(this.colors.onSurface).margin({ left: 2, right: 2 })
        this.Chip(() => this.fmt(this.end), 1)
      }
      .bindContentCover(this.dialogFor >= 0, this.ValueDialog(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
      .width('100%')
      .padding({ left: 12, right: 12, top: 12 })

      Column() {
        this.Track()
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 14, bottom: 10 })

      this.additional()
    }
    .width('100%')
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(this.base())
  }
}
