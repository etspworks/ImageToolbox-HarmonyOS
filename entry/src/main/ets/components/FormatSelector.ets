import { appSettings } from '../common/Settings';
import { corner, sBg, sBorder, shaped, sRadius, sShadow } from './Shapes';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { containerBorder, containerShadow, noShadow } from '../common/Container';
import {
  backgroundForNoAlpha, formatGroups, formatVariants, ImageFormatInfo, isNonAlphaMime, K_BG_COLOR_ALPHA, K_BG_COLOR_NA,
  PngParams, pngParams
} from '../common/ImageCore';
import { ColorRowSelector } from './ColorRowSelector';
import { PNG_LOSSY, PNG_OXI, PNG_QUANT } from '../common/PngEncoder';
import { EnhancedSliderItem } from './EnhancedSliderItem';
import { showToast } from '../common/Toast';

// ImageFormatSelector: "Image Format" card with the group chips in an inner container and, for a group with
// several compression types (PNG), a second inner container "Compression Type". Below it, for the PNG compression
// types, the QualitySelector card of that type (the other formats keep their tool's own quality slider):
// Lossy = Effort 0..9 + Max colors count 2..1024, OxiPNG = Effort 0..6, ImageQuant = Quality 0..100.
@ComponentV2
export struct FormatSelector {
  @Param formats: ImageFormatInfo[] = [];
  @Param selected: ImageFormatInfo | undefined = undefined;
  // extra padding of the outer card (tools differ)
  @Param cardPadding: Padding = { left: 12, right: 12, bottom: 12 };
  @Param bordered: boolean = false;
  // outer card colour ('' = surfaceContainerLow)
  @Param cardColor: string = '';
  // ImageFormatSelector(forceEnabled): tools that create a new image may change the format even when saving
  // overwrites the originals
  @Param forceEnabled: boolean = false;
  @Event onSelect: (f: ImageFormatInfo) => void = () => {
  };
  // onAutoClick / autoText: an extra first chip, selected while `selected` is undefined (QR: "SVG")
  @Param autoText: string = '';
  @Event onAuto: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  // enabled = filenameBehavior !is Overwrite || forceEnabled; a tap on the disabled chips explains why
  locked(): boolean {
    appSettings.ver;
    // K_FILENAME_BEHAVIOR (settings/SettingsModel)
    return !this.forceEnabled && appSettings.str('FILENAME_BEHAVIOR', '') === 'Overwrite';
  }

  pick(f: ImageFormatInfo): void {
    if (this.locked()) {
      showToast(tr('cannot_change_image_format'), 'Outlined.FileReplace');
      return;
    }
    this.onSelect(f);
  }
  png: PngParams = pngParams;
  @Local bgColor: number = backgroundForNoAlpha();

  showBackground(): boolean {
    return this.selected !== undefined &&
      (isNonAlphaMime(this.selected.mime) || appSettings.getBool(K_BG_COLOR_ALPHA, false));
  }

  isSel(f: ImageFormatInfo): boolean {
    return this.selected !== undefined && f === this.selected;
  }

  isGroupSel(f: ImageFormatInfo): boolean {
    return this.selected !== undefined && f.title === this.selected.title;
  }

  @Builder
  Chip(title: string, on: boolean, action: () => void) {
    Text(title)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .fontColor(on ? this.colors.onTertiary : this.colors.onSurface)
      .padding({ left: 16, right: 16, top: 10, bottom: 10 })
      .margin(4)
      .borderRadius(sRadius(corner(12)))
      .backgroundColor(sBg(on ? this.colors.tertiary : this.colors.surfaceContainerHigh))
      .drawModifier(shaped(corner(12), on ? this.colors.tertiary : this.colors.surfaceContainerHigh))
      .opacity(this.locked() ? 0.38 : 1)
      .onClick(action)
  }

  @Builder
  EffortSub(min: number, max: number) {
    Text(tr('effort_sub', min, max))
      .fontSize(12)
      .lineHeight(12)
      .textAlign(TextAlign.Center)
      .fontColor(this.colors.onSurface)
      .opacity(0.5)
      .padding(6)
      .margin({ left: 4, right: 4, bottom: 4 })
      .borderRadius(sRadius(corner(16)))
      .backgroundColor(sBg(this.colors.surface))
      .drawModifier(shaped(corner(16), this.colors.surface))
  }

  @Builder
  SpeedSub() {
    Text(tr('speed_sub', 1, 10))
      .fontSize(12)
      .lineHeight(12)
      .textAlign(TextAlign.Center)
      .fontColor(this.colors.onSurface)
      .opacity(0.5)
      .padding(6)
      .margin({ left: 4, right: 4, bottom: 4 })
      .borderRadius(sRadius(corner(16)))
      .backgroundColor(sBg(this.colors.surface))
      .drawModifier(shaped(corner(16), this.colors.surface))
  }

  @Builder
  LossyEffortSub() {
    this.EffortSub(0, 9)
  }

  @Builder
  OxiEffortSub() {
    this.EffortSub(0, 6)
  }

  build() {
    Column({ space: 8 }) {
      Column() {
        Text(tr('image_format'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ top: 12, bottom: 12 })
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          // keyed by the selection so the chip is rebuilt when it changes (builder arguments are not reactive)
          ForEach(this.autoText.length > 0 ? [this.autoText] : [], (t: string) => {
            this.Chip(t, this.selected === undefined, () => {
              if (this.selected !== undefined) {
                if (this.locked()) {
                  showToast(tr('cannot_change_image_format'), 'Outlined.FileReplace');
                } else {
                  this.onAuto();
                }
              }
            })
          }, (t: string) => t + (this.selected === undefined ? '1' : '0'))
          ForEach(formatGroups(this.formats), (f: ImageFormatInfo) => {
            this.Chip(f.title, this.isGroupSel(f), () => {
              if (!this.isGroupSel(f)) {
                this.pick(f);
              }
            })
          }, (f: ImageFormatInfo) => f.title + (this.isGroupSel(f) ? '1' : '0'))
        }
        .width('100%')
        .padding(12)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.surfaceContainerLowest))
        .drawModifier(shaped(corner(16), this.colors.surfaceContainerLowest))

        if (this.selected !== undefined && formatVariants(this.formats, this.selected.title).length > 1) {
          Column() {
            Text(tr('compression_type'))
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ top: 4, bottom: 8 })
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
              ForEach(formatVariants(this.formats, this.selected.title), (f: ImageFormatInfo) => {
                this.Chip(f.variantTitle, this.isSel(f), () => {
                  if (!this.isSel(f)) {
                    this.pick(f);
                  }
                })
              }, (f: ImageFormatInfo) => f.variantTitle + (this.isSel(f) ? '1' : '0'))
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .margin({ top: 4 })
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.surfaceContainerLowest))
          .drawModifier(shaped(corner(16), this.colors.surfaceContainerLowest))
        }

        // showBackgroundSelector: a format without alpha, or enableBackgroundColorForAlphaFormats - the colour
        // transparent pixels become on saving (backgroundForNoAlphaImageFormats)
        if (this.selected !== undefined && this.showBackground()) {
          Column() {
            ColorRowSelector({
              value: this.bgColor,
              title: tr('background_color'),
              icon: 'Outlined.ImagesearchRoller',
              allowAlpha: !isNonAlphaMime(this.selected.mime) && appSettings.getBool(K_BG_COLOR_ALPHA, false),
              onChange: (c: number) => {
                this.bgColor = c >>> 0;
                appSettings.put(K_BG_COLOR_NA, this.bgColor);
              }
            })
          }
          .width('100%')
          .padding(8)
          .margin({ top: 4 })
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.surfaceContainerLowest))
          .drawModifier(shaped(corner(16), this.colors.surfaceContainerLowest))
        }
      }
      .width('100%')
      .padding(this.cardPadding)
      .borderRadius(sRadius(corner(24)))
      .border(sBorder(this.bordered ? containerBorder(this.colors) : { width: 0 }))
      .shadow(sShadow(this.bordered ? containerShadow() : noShadow()))
      .backgroundColor(sBg(this.cardColor.length > 0 ? this.cardColor : this.colors.surfaceContainerLow))
      .drawModifier(shaped(corner(24), this.cardColor.length > 0 ? this.cardColor : this.colors.surfaceContainerLow,
        this.bordered ? containerBorder(this.colors) : undefined, this.bordered ? containerShadow() : undefined))

      if (this.selected !== undefined && this.selected.variant === PNG_LOSSY) {
        Column() {
          EnhancedSliderItem({
            value: this.png.lossyEffort,
            title: tr('effort'),
            icon: 'Rounded.Stream',
            min: 0,
            max: 9,
            steps: 8,
            behaveAsContainer: false,
            onValue: (v: number) => {
              this.png.lossyEffort = Math.round(v);
            },
            additional: () => {
              this.LossyEffortSub()
            }
          })
          EnhancedSliderItem({
            value: this.png.lossyColors,
            title: tr('max_colors_count'),
            icon: 'Outlined.Palette',
            min: 2,
            max: 1024,
            behaveAsContainer: false,
            onValue: (v: number) => {
              this.png.lossyColors = Math.round(v);
            }
          })
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .backgroundColor(sBg(this.colors.surfaceContainerLow))
        .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
      } else if (this.selected !== undefined && this.selected.variant === PNG_OXI) {
        Column() {
          EnhancedSliderItem({
            value: this.png.oxiEffort,
            title: tr('effort'),
            icon: 'Rounded.Stream',
            min: 0,
            max: 6,
            steps: 5,
            behaveAsContainer: false,
            onValue: (v: number) => {
              this.png.oxiEffort = Math.round(v);
            },
            additional: () => {
              this.OxiEffortSub()
            }
          })
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .backgroundColor(sBg(this.colors.surfaceContainerLow))
        .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
      } else if (this.selected !== undefined && this.selected.variant === PNG_QUANT) {
        Column() {
          EnhancedSliderItem({
            value: this.png.quantQuality,
            title: tr('quality'),
            icon: this.png.quantQuality > 80 ? 'Outlined.QualityHigh' :
              (this.png.quantQuality > 40 ? 'Outlined.QualityMedium' : 'Outlined.QualityLow'),
            min: 0,
            max: 100,
            steps: 99,
            valueSuffix: ' %',
            behaveAsContainer: false,
            onValue: (v: number) => {
              this.png.quantQuality = Math.round(v);
            }
          })
          // QualitySelector (Png.ImageQuant): speed 1..10 with its hint, max colors 2..1024
          EnhancedSliderItem({
            value: this.png.quantSpeed,
            title: tr('speed'),
            icon: 'Outlined.Speed',
            min: 1,
            max: 10,
            steps: 8,
            behaveAsContainer: false,
            onValue: (v: number) => {
              this.png.quantSpeed = Math.max(1, Math.min(10, Math.round(v)));
            },
            additional: () => {
              this.SpeedSub()
            }
          })
          EnhancedSliderItem({
            value: this.png.quantColors,
            title: tr('max_colors_count'),
            icon: 'Outlined.Palette',
            min: 2,
            max: 1024,
            behaveAsContainer: false,
            onValue: (v: number) => {
              this.png.quantColors = Math.max(2, Math.min(1024, Math.round(v)));
            }
          })
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .backgroundColor(sBg(this.colors.surfaceContainerLow))
        .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
      } else if (this.selected !== undefined && this.selected.title === 'TIFF') {
        // TiffCompressionSchemeSelector: the schemes the platform can write (CCITT RLE / FAX3 / FAX4 are bilevel
        // only and need libtiff, so they are left out)
        Column() {
          Text(tr('tiff_compression_scheme'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ top: 12, bottom: 8 })
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
            ForEach(TIFF_SCHEMES, (s: TiffScheme) => {
              this.Chip(s.title, this.png.tiffScheme === s.id, () => {
                this.png.tiffScheme = s.id;
              })
            }, (s: TiffScheme) => s.title + (this.png.tiffScheme === s.id ? '1' : '0'))
          }
          .width('100%')
          .padding(8)
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.surface))
          .drawModifier(shaped(corner(16), this.colors.surface))
        }
        .padding({ left: 8, right: 8, bottom: 8 })
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .backgroundColor(sBg(this.colors.surfaceContainerLow))
        .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
      }
    }
    .width('100%')
  }
}

class TiffScheme {
  id: number;
  title: string;

  constructor(id: number, title: string) {
    this.id = id;
    this.title = title;
  }
}

const TIFF_SCHEMES: TiffScheme[] = [
  new TiffScheme(0, 'NONE'), new TiffScheme(4, 'LZW'), new TiffScheme(5, 'JPEG'),
  new TiffScheme(6, 'PACKBITS'), new TiffScheme(7, 'DEFLATE'), new TiffScheme(8, 'ADOBE DEFLATE')
];
