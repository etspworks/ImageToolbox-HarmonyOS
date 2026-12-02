import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { buttonShadow, containerShadow } from '../common/Container';
import { ColorScheme, mixColors } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { TransparencyChecker } from './Checker';
import { materialStarPath } from './ColorSelection';
import { alphaOf, colorHex, cssColor, fromHsv, luminance, parseHex, toHsv } from '../common/ColorUtil';
import { pasteboard } from '@kit.BasicServicesKit';
import { showCopiedToast } from '../common/Toast';

const THUMB_H = 12;
const THUMB_BORDER = 2;

// hsv(deg, 1, 0.8) for 0..358 (Color.colorList)
const HUE_STOPS: Array<[ResourceColor, number]> = [0, 60, 120, 180, 240, 300, 359].map(
  (d: number): [ResourceColor, number] => [cssColor(fromHsv(d, 1, 0.8, 1)), d / 359]);

// Color.inverse(fraction = { if (it) 0.8f else 0.5f }, darkMode = luminance < 0.3)
export function inverseOf(c: number): string {
  const opaque = cssColor((c | 0xFF000000) >>> 0);
  return luminance(c) < 0.3 ? mixColors('#FFFFFFFF', opaque, 0.8) : mixColors('#FF000000', opaque, 0.5);
}

// Port of ColorSelection: ColorInfo (shuffle swatch, hex code -> edit dialog, copy, paste) and ColorPicker
// (saturation/value rectangle with a star thumb, vertical hue and alpha sliders with pill thumbs).
// The hex edit dialog belongs to the screen (onEditHex), so it is not clipped by a scrolling parent.
@ComponentV2
export struct ColorSelectionPanel {
  @Param value: number = 0xFF000000;
  @Param allowAlpha: boolean = true;
  @Param infoContainerColor: string = '';
  @Event onChange: (c: number) => void = () => {
  };
  @Event onEditHex: (hex: string) => void = () => {
  };
  @Local h: number = 0;
  @Local s: number = 0;
  @Local v: number = 0;
  @Local a: number = 1;
  @Local pasteError: string = '';
  @Local rectW: number = 1;
  @Local rectH: number = 1;
  @Local sliderH: number = 1;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.setHsv(this.value);
  }

  // LaunchedEffect(selectedColor): a new colour from outside moves the thumbs
  @Monitor('value')
  onValue(): void {
    if (this.value !== this.current()) {
      this.setHsv(this.value);
    }
  }

  current(): number {
    return fromHsv(this.h, this.s, this.v, this.allowAlpha ? this.a : 1);
  }

  setHsv(c: number): void {
    const hsv = toHsv(c);
    this.h = hsv.h;
    this.s = hsv.s;
    this.v = hsv.v;
    this.a = this.allowAlpha ? alphaOf(c) / 255 : 1;
  }

  emit(): void {
    this.onChange(this.current());
  }

  container(): string {
    return this.infoContainerColor.length > 0 ? this.infoContainerColor : this.colors.surfaceContainer;
  }

  copyHex(): void {
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, colorHex(this.value)))
      .then(() => showCopiedToast(tr('color_copied')));
  }

  pasteHex(): void {
    pasteboard.getSystemPasteboard().getData().then((d: pasteboard.PasteData) => {
      const text = d.getRecordCount() > 0 ? (d.getPrimaryText() ?? '') : '';
      const c = parseHex(text.trim());
      if (c !== undefined) {
        this.onChange(this.allowAlpha ? c : (c | 0xFF000000) >>> 0);
      } else {
        // the error replaces the hex code in the card for 1.5 s
        this.pasteError = tr('clipboard_paste_invalid_color_code');
        setTimeout(() => {
          this.pasteError = '';
        }, 1500);
      }
    });
  }

  // HueSliderThumbConfig: a 12 vp pill outlined twice (outer onPrimaryFixed, inner primaryFixed in light theme)
  @Builder
  Thumb(isHue: boolean) {
    Stack() {
      Column()
        .width('100%')
        .height(THUMB_H)
        .borderRadius(THUMB_H / 2)
        .border({ width: THUMB_BORDER, color: this.colors.isDark ? this.colors.primaryFixed : this.colors.onPrimaryFixed })
      Column()
        .width(36 - px2vp(8))
        .height(THUMB_H - px2vp(8))
        .borderRadius(THUMB_H / 2)
        .border({ width: THUMB_BORDER, color: this.colors.isDark ? this.colors.onPrimaryFixed : this.colors.primaryFixed })
    }
    .width(36)
    .height(THUMB_H)
    // @Builder arguments are copied: the position is read from the state here so it follows it
    .position({ x: 0, y: (isHue ? this.h / 359 : 1 - this.a) * Math.max(0, (this.sliderH > 1 ? this.sliderH : 200) - THUMB_H) })
    .hitTestBehavior(HitTestMode.None)
  }

  // drawHueSelectionCircle: a MaterialStar outlined in primaryFixedDim with a thin onPrimaryFixed edge
  @Builder
  SvThumb() {
    Stack() {
      Path()
        .commands(materialStarPath(22))
        .width(22)
        .height(22)
        .fillOpacity(0)
        .stroke(this.colors.primaryFixedDim)
        .strokeWidth(22 / 4)
      Path()
        .commands(materialStarPath(25))
        .width(25)
        .height(25)
        .fillOpacity(0)
        .stroke(this.colors.onPrimaryFixed)
        .strokeWidth(25 / 8)
    }
    .width(25)
    .height(25)
    .position({ x: this.s * this.rectW - 12.5, y: (1 - this.v) * this.rectH - 12.5 })
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Column() {
      // ColorInfo
      Row() {
        Stack() {
          if (alphaOf(this.value) < 255) {
            TransparencyChecker({ cell: 8 }).width('100%').height('100%')
          }
          Column().width('100%').height('100%').backgroundColor(cssColor(this.value))
          AppIcon({ name: 'Rounded.Shuffle', color: inverseOf(this.value), iconSize: 24 })
            .padding(2)
            .borderRadius(6)
            .backgroundColor(cssColor((this.value | 0xFF000000) >>> 0))
        }
        .width(56)
        .height(56)
        .borderRadius(16)
        .clip(true)
        .border({ width: 1, color: this.colors.outlineVariant })
        .onClick(() => {
          // Color(Random.nextInt()).copy(alpha = color.alpha)
          const rnd = Math.floor(Math.random() * 0xFFFFFF);
          this.onChange(((alphaOf(this.value) << 24) | rnd) >>> 0);
        })

        Row() {
          if (this.pasteError.length > 0) {
            Text(this.pasteError)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .textAlign(TextAlign.Center)
              .width('100%')
          } else {
            Row() {
              Text(colorHex(this.value))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .maxLines(1)
                .minFontSize(10)
                .maxFontSize(16)
                .padding(4)
                .borderRadius(12)
                .onClick(() => this.onEditHex(colorHex(this.value)))
            }
            .layoutWeight(1)

            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurface })
            }
            .width(40)
            .height(40)
            .backgroundColor(Color.Transparent)
            .accessibilityText(tr('copy'))
            .onClick(() => this.copyHex())

            // reading the clipboard needs the PasteButton security component on HarmonyOS
            PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Circle })
              .width(40)
              .height(40)
              .iconSize(22)
              .iconColor(this.colors.onSurface)
              .backgroundColor(this.container())
              .onClick((_e: ClickEvent, r: PasteButtonOnClickResult) => {
                if (r === PasteButtonOnClickResult.SUCCESS) {
                  this.pasteHex();
                }
              })
          }
        }
        .layoutWeight(1)
        .height(60)
        .margin({ left: 16 })
        .padding({ left: 8, right: 8 })
        .borderRadius(16)
        .backgroundColor(this.container())
      }
      .width('100%')
      .margin({ bottom: 16 })

      // ColorPicker
      Row() {
        Stack() {
          Column().width('100%').height('100%')
            .linearGradient({
              angle: 90,
              colors: [[cssColor(fromHsv(this.h, 0, 1, 1)), 0], [cssColor(fromHsv(this.h, 1, 1, 1)), 1]]
            })
          Column().width('100%').height('100%')
            .linearGradient({ angle: 180, colors: [['#00000000', 0], ['#FF000000', 1]] })
          this.SvThumb()
        }
        .layoutWeight(1)
        .height('100%')
        .borderRadius(4)
        .onAreaChange((_o: Area, n: Area) => {
          this.rectW = Number(n.width);
          this.rectH = Number(n.height);
        })
        .onTouch((e: TouchEvent) => {
          const t = e.touches[0];
          this.s = Math.max(0, Math.min(1, t.x / this.rectW));
          this.v = Math.max(0, Math.min(1, 1 - t.y / this.rectH));
          this.emit();
        })

        // HueSlider
        Stack({ alignContent: Alignment.Top }) {
          Column()
            .width(36 - THUMB_BORDER * 2)
            .height('100%')
            .borderRadius(4)
            .linearGradient({ angle: 180, colors: HUE_STOPS })
          this.Thumb(true)
        }
        .width(36)
        .height('100%')
        .margin({ left: 8 })
        .onAreaChange((_o: Area, n: Area) => {
          this.sliderH = Number(n.height);
        })
        .onTouch((e: TouchEvent) => {
          const maxY = this.sliderH - THUMB_H;
          const y = Math.max(0, Math.min(maxY, e.touches[0].y));
          this.h = Math.max(0, Math.min(359, y / maxY * 359));
          this.emit();
        })

        if (this.allowAlpha) {
          // AlphaSlider
          Stack({ alignContent: Alignment.Top }) {
            Stack() {
              TransparencyChecker({ cell: 32 / 3.3 }).width('100%').height('100%')
              Column().width('100%').height('100%')
                .linearGradient({
                  angle: 180, colors: [[cssColor(fromHsv(this.h, this.s, this.v, 1)), 0],
                    [cssColor(fromHsv(this.h, this.s, this.v, 0)), 1]]
                })
            }
            .width(36 - THUMB_BORDER * 2)
            .height('100%')
            .borderRadius(4)
            .clip(true)
            this.Thumb(false)
          }
          .width(36)
          .height('100%')
          .margin({ left: 8 })
          .onTouch((e: TouchEvent) => {
            const maxY = this.sliderH - THUMB_H;
            const y = Math.max(0, Math.min(maxY, e.touches[0].y));
            this.a = Math.max(0, Math.min(1, (maxY - y) / maxY));
            this.emit();
          })
        }
      }
      .width('100%')
      .height(200)
      .margin({ bottom: 16 })
    }
    .width('100%')
  }
}

// EnhancedAlertDialog of ColorInfo: hex field (#AARRGGBB), the icon shows the typed colour when it is valid
@ComponentV2
export struct HexEditDialog {
  @Param initial: string = '';
  @Event onApply: (c: number) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Local hexText: string = '';
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.hexText = this.initial;
  }

  valid(): boolean {
    return /^#([0-9A-F]{6}|[0-9A-F]{8})$/.test(this.hexText);
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
        .onClick(() => this.onDismiss())
      Column({ space: 16 }) {
        Stack() {
          if (this.valid()) {
            Column()
              .width(28)
              .height(28)
              .borderRadius(14)
              .backgroundColor(cssColor(parseHex(this.hexText) ?? 0))
              .border({ width: 1, color: this.colors.outlineVariant })
          } else {
            AppIcon({ name: 'Outlined.Palette', color: this.colors.onSurfaceVariant })
          }
        }
        .padding(4)
        .borderRadius(8)
        .backgroundColor(this.colors.surfaceContainerLowest)

        Text(tr('color')).fontSize(24).fontColor(this.colors.onSurface).textAlign(TextAlign.Center)
        TextInput({ text: this.hexText, placeholder: '#AARRGGBB' })
          .textAlign(TextAlign.Center)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .maxLength(9)
          .fontColor(this.colors.onSurface)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: this.colors.outline })
          .borderRadius(16)
          .height(56)
          .onChange((t: string) => {
            const hex = t.replace(/#/g, '');
            if (hex.length <= 8 && /^[0-9a-fA-F]*$/.test(hex)) {
              this.hexText = '#' + hex.toUpperCase();
            }
          })
        Row() {
          Blank()
          Button(tr('apply'))
            .fontColor(this.colors.onSecondaryContainer)
            .backgroundColor(this.colors.secondaryContainer)
            .height(40)
            .shadow(buttonShadow(0.5))
            .onClick(() => {
              if (this.valid()) {
                const c = parseHex(this.hexText);
                if (c !== undefined) {
                  this.onApply(c);
                }
              }
              this.onDismiss();
            })
        }
        .width('100%')
      }
      .width('86%')
      .constraintSize({ maxWidth: 420 })
      .padding(24)
      .borderRadius(28)
      .backgroundColor(this.colors.surfaceContainerHigh)
      .shadow(containerShadow(16))
    }
    .width('100%')
    .height('100%')
  }
}
