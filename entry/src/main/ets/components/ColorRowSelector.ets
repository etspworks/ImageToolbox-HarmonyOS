import { appSettings } from '../common/Settings';
import { motion } from '../common/Container';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { iconContainerColor, iconContentColor } from './IconBox';
import { ColorPickerSheet } from './ColorPickerSheet';
import { TransparencyChecker } from './Checker';
import { cssColor, luminance, parseHex } from '../common/ColorUtil';
import { pasteboard } from '@kit.BasicServicesKit';
import { toasts } from '../common/Toast';

// ColorSelectionRowDefaults.colorList
export const COLOR_LIST: number[] = [
  0xFF7a000b, 0xFF8a000b, 0xFF97000c, 0xFFa5000d, 0xFFb2070d, 0xFFbf100e, 0xFFca120e, 0xFFd8150e, 0xFFf8130d,
  0xFFff3306, 0xFFff4f05, 0xFFff6b02, 0xFFff7900, 0xFFf89c08, 0xFFf8b40c, 0xFFfcf721, 0xFFe0e11c, 0xFFc9e11a,
  0xFFc0dc18, 0xFFaee020, 0xFF96df20, 0xFF88dd20, 0xFF50cbb5, 0xFF36c0b3, 0xFF1eb0b0, 0xFF01a0a3, 0xFF05bfc0,
  0xFF07cfd3, 0xFF59cbf0, 0xFF3b9df0, 0xFF1c7fff, 0xFF005FFF, 0xFF034087, 0xFF022b6d, 0xFF2d1d9c, 0xFF3f1f9a,
  0xFF642bec, 0xFF7b2bec, 0xFF8e36f4, 0xFF9836f5, 0xFFaa3ef8, 0xFFb035f8, 0xFFc78afe, 0xFFd294fe, 0xFFdb94fe,
  0xFFe76cd9, 0xFFfa64e1, 0xFFfc50a6, 0xFFe10076, 0xFFd7036a, 0xFFFFFFFF, 0xFF768484, 0xFF333333, 0xFF000000,
];
// colorListVariant = takeLast(4) + dropLast(4)
export const COLOR_LIST_VARIANT: number[] = COLOR_LIST.slice(COLOR_LIST.length - 4)
  .concat(COLOR_LIST.slice(0, COLOR_LIST.length - 4));

const ITEM = 42;

// ColorRowSelector + ColorSelectionRow: title row (icon + title), then a row of colour items: custom colour
// (palette icon, tap = colour picker sheet, long press = paste a colour from the clipboard), then the defaults;
// the selected one becomes a 1.5x wide rounded rectangle with a check.
@ComponentV2
export struct ColorRowSelector {
  @Param value: number = 0;
  @Param title: string = '';
  @Param icon: string = 'Outlined.Palette';
  @Param allowAlpha: boolean = true;
  @Param defaultColors: number[] = COLOR_LIST_VARIANT;
  @Event onChange: (c: number) => void = () => {
  };
  // topEndIcon pin button (Color Tools): -1 = none, 0 = not pinned, 1 = pinned
  @Param pinned: number = -1;
  // false: no custom-colour item (BasicColorsCard)
  @Param allowCustom: boolean = true;
  @Event onPin: () => void = () => {
  };
  // onNullClick != null: a first "no colour" item (Block icon over the transparency checker); isNull = value is null
  @Param nullable: boolean = false;
  @Param isNull: boolean = false;
  @Event onNullClick: () => void = () => {
  };
  @Local custom: number = -1;
  private scroller: Scroller = new Scroller();
  @Local showPicker: boolean = false;
  @Local showTooltip: boolean = false;
  private tooltipTimer: number = -1;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.allowCustom && !this.isNull && this.defaultColors.indexOf(this.value) < 0) {
      this.custom = this.value;
    }
    // LaunchedEffect(Unit) { delay(250); custom -> item 0, a default -> animateScrollToItem(its index) }
    setTimeout(() => {
      const i = this.defaultColors.indexOf(this.value);
      if (!this.isNull && this.custom < 0 && i > 0) {
        this.scroller.scrollTo({ xOffset: i * (ITEM + 8), yOffset: 0, animation: true });
      } else {
        this.scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: true });
      }
    }, 250);
  }

  // the value can change from outside (typed codes): the custom item follows it
  @Monitor('value', 'isNull')
  onValueChanged(): void {
    // LaunchedEffect(value) { if (value !in defaultColors) customColor = value } (cleared only by a default tap)
    if (this.allowCustom && !this.isNull && this.defaultColors.indexOf(this.value) < 0) {
      this.custom = this.value;
    }
  }

  setCustom(c: number): void {
    const v = this.allowAlpha ? c : ((c | 0xFF000000) >>> 0);
    this.custom = v;
    this.onChange(v);
  }

  paste(): void {
    try {
      const data = pasteboard.getSystemPasteboard().getDataSync();
      const text = data.getRecordCount() > 0 ? data.getPrimaryText() : '';
      const c = text ? parseHex(text.trim()) : undefined;
      if (c !== undefined) {
        this.setCustom(c);
        return;
      }
    } catch (e) {
    }
    toasts.showToast({ message: tr('clipboard_paste_invalid_color_code') });
  }

  inverse(c: number): string {
    return luminance(c) < 0.3 ? '#CCFFFFFF' : '#99000000';
  }

  @Builder
  Picker() {
    Stack() {
      ColorPickerSheet({
        color: this.custom >= 0 ? this.custom : 0xFF000000,
        allowAlpha: this.allowAlpha,
        onSelected: (c: number) => {
          this.setCustom(c);
          this.showPicker = false;
        },
        onDismiss: () => {
          this.showPicker = false;
        }
      })
    }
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
    // RichTooltip: tertiaryContainer, title + the colour as a 24 dp circle
    Column({ space: 4 }) {
      Text(this.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onTertiaryContainer)
      Column()
        .width(24)
        .height(24)
        .borderRadius(12)
        .backgroundColor(cssColor(this.value))
        .border({ width: 1, color: this.colors.outlineVariant })
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.colors.tertiaryContainer)
  }

  @Builder
  PinButton() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: this.pinned === 1 ? 'Rounded.PushPin' : 'Outlined.PushPin', color: this.colors.onSurface })
    }
    .width(40)
    .height(40)
    .backgroundColor(Color.Transparent)
    .onClick(() => this.onPin())
  }

  build() {
    if (this.compact()) {
      // isCompactLayout: [icon (tooltip) | title] colours [pin]
      Row() {
        if (this.icon.length > 0) {
          Stack() {
            AppIcon({ name: this.icon, color: iconContentColor(this.colors) })
          }
          .padding(6)
          .borderRadius(10)
          .backgroundColor(iconContainerColor(this.colors))
          .margin({ left: 12, right: 12 })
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
            .margin({ left: 12, right: 12 })
        }
        Column() {
          this.Colors(0)
        }
        .layoutWeight(1)

        if (this.pinned >= 0) {
          this.PinButton()
        }
      }
      .width('100%')
    } else {
      this.Normal()
    }
  }

  @Builder
  Normal() {
    Column() {
      if (this.title.length > 0) {
        Row() {
          if (this.icon.length > 0) {
            Stack() {
              AppIcon({ name: this.icon, color: iconContentColor(this.colors) })
            }
            .padding(6)
            .borderRadius(10)
            .backgroundColor(iconContainerColor(this.colors))
          }

          Text(this.title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: this.icon.length > 0 ? 14 : 0 })
            .layoutWeight(1)
          if (this.pinned >= 0) {
            this.PinButton()
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12 })
      }
      this.Colors(12)
    }
    .width('100%')
  }

  @Builder
  Colors(startPadding: number) {
      Scroll(this.scroller) {
        Row({ space: 8 }) {
          if (this.nullable) {
            Stack() {
              TransparencyChecker({ cell: 8 }).width('100%').height('100%')
              Column()
                .width('100%')
                .height('100%')
                .backgroundColor(this.colors.surfaceVariant)
              AppIcon({ name: 'Rounded.Block', color: this.colors.onSurfaceVariant, iconSize: 24 })
            }
            .clip(true)
            .height(ITEM)
            .width(this.isNull ? ITEM * 1.5 : ITEM)
            .borderRadius(this.isNull ? 12 : ITEM / 2)
            .animation({ duration: motion(400) })
            .onClick(() => {
              this.custom = -1;
              this.onNullClick();
            })
          }
          // custom colour (over the transparency checker, the icon on an opaque copy of the colour)
          if (this.allowCustom) {
          Stack() {
            if (this.custom >= 0 && ((this.custom >>> 24) & 255) < 255) {
              TransparencyChecker({ cell: 8 }).width('100%').height('100%')
              Column()
                .width('100%')
                .height('100%')
                .backgroundColor(cssColor(this.custom))
            }
            AppIcon({
              name: 'Rounded.Palette',
              color: this.custom >= 0 ? this.inverse(this.custom) : this.inverse(0xFF000000),
              iconSize: 24
            })
              .padding(4)
              .borderRadius(this.custom >= 0 ? 12 : 16)
              .backgroundColor(this.custom >= 0 ? cssColor((this.custom | 0xFF000000) >>> 0) : this.colors.primary)
          }
          .clip(true)
          .height(ITEM)
          .width(this.custom >= 0 ? ITEM * 1.5 : ITEM)
          .borderRadius(this.custom >= 0 ? 12 : ITEM / 2)
          .backgroundColor(this.custom >= 0 ? cssColor(this.custom) : this.colors.primary)
          .animation({ duration: motion(400) })
          .gesture(
            GestureGroup(GestureMode.Exclusive,
              LongPressGesture().onAction(() => this.paste()),
              TapGesture().onAction(() => {
                this.showPicker = true;
              })
            )
          )
          .bindContentCover($$this.showPicker, this.Picker(), {
            modalTransition: ModalTransition.NONE,
            backgroundColor: Color.Transparent
          })
          }

          ForEach(this.defaultColors, (c: number) => {
            Stack() {
              if (this.value === c && this.custom < 0 && !this.isNull) {
                AppIcon({ name: 'Rounded.Done', color: this.inverse(c), iconSize: 20 })
              }
            }
            .height(ITEM)
            .width(this.value === c && this.custom < 0 && !this.isNull ? ITEM * 1.5 : ITEM)
            .borderRadius(this.value === c && this.custom < 0 && !this.isNull ? 12 : ITEM / 2)
            .backgroundColor(cssColor(c))
            .border({ width: 1, color: this.colors.outlineVariant })
            .animation({ duration: motion(400) })
            .onClick(() => {
              this.custom = -1;
              this.onChange(c);
            })
          }, (c: number) => `${c}`)
        }
        .padding({ left: startPadding, right: 12 })
        .height(64)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
  }
}
