import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { image } from '@kit.ImageKit';
import { PickColorFromImageSheet } from './PickColorFromImageSheet';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { ModalSheet } from './ModalSheet';
import { ColorRowSelector } from './ColorRowSelector';
import { TransparencyChecker } from './Checker';
import { ColorSelectionPanel, HexEditDialog, inverseOf } from './ColorSelectionPanel';
import { alphaOf, cssColor } from '../common/ColorUtil';

// Port of ColorPickerSheet (EnhancedModalBottomSheet): BasicColorsCard, RecentAndFavoriteColorsCard and
// ColorSelection; bottom bar with the "Color" title, the favourite toggle and OK. Show it in a transparent
// content cover.
@ComponentV2
export struct ColorPickerSheet {
  @Param color: number = 0xFF000000;
  @Param allowAlpha: boolean = true;
  @Event onSelected: (c: number) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  // image for the "Pipette" row (GradientMakerColorPickerAdditionalContent)
  @Param pipetteImage: image.PixelMap | undefined = undefined;
  // simple: the sheet of ConfettiHarmonizationColorSettingItem - RecentAndFavoriteColorsCard + ColorSelection,
  // tonal OK, no basic colours, no favourite toggle, not added to the recent colours
  @Param simple: boolean = false;
  @Local value: number = 0xFF000000;
  @Local editHex: string = '';
  @Local showPipette: boolean = false;
  @Local pipetteColor: number = 0xFF000000;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.value = this.allowAlpha ? this.color : (this.color | 0xFF000000) >>> 0;
  }

  set(c: number): void {
    this.value = this.allowAlpha ? (c >>> 0) : (c | 0xFF000000) >>> 0;
  }

  recent(): number[] {
    const _v = appSettings.colorsVersion;
    return appSettings.recentColors();
  }

  favorites(): number[] {
    const _v = appSettings.colorsVersion;
    return appSettings.favoriteColors();
  }

  @Builder
  ColorDot(c: number) {
    Stack() {
      if (alphaOf(c) < 255) {
        TransparencyChecker({ cell: 8 }).width('100%').height('100%')
      }
      Column().width('100%').height('100%').backgroundColor(cssColor(c))
      AppIcon({ name: 'Rounded.ContentPasteGo', color: inverseOf(c), iconSize: 18 })
        .padding(3)
        .borderRadius(12)
        .backgroundColor(cssColor((c | 0xFF000000) >>> 0))
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .clip(true)
    .border({ width: 1, color: this.colors.outlineVariant })
    .onClick(() => this.set(c))
  }

  @Builder
  ColorRow(isRecent: boolean) {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(isRecent ? this.recent() : this.favorites(), (c: number) => {
          this.ColorDot(c)
        }, (c: number) => `${c}`)
        // placeholders up to the row width
        ForEach(new Array<number>(Math.max(0, 7 - (isRecent ? this.recent() : this.favorites()).length)).fill(0),
          (_x: number, i: number) => {
            TransparencyChecker({ cell: 8 })
              .width(40)
              .height(40)
              .borderRadius(20)
              .clip(true)
              .opacity(0.4)
          }, (_x: number, i: number) => `e${i}`)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  TitleItem(icon: string, title: string) {
    Row() {
      // TitleItem(iconContainerColor = surfaceContainerHigh)
      IconBox({ name: icon })
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        .margin({ left: 12 }).layoutWeight(1)
    }
  }

  @Builder
  Body() {
    Column() {
      // BasicColorsCard
      if (!this.simple) {
      ColorRowSelector({
        value: this.value,
        title: tr('basic'),
        icon: 'Outlined.Palette',
        allowAlpha: this.allowAlpha,
        allowCustom: false,
        onChange: (c: number) => this.set(c)
      })
        .padding({ bottom: 4 })
        .borderRadius(24)
        .backgroundColor(this.colors.surfaceContainer)
        .margin({ bottom: 8 })
      }

      // RecentAndFavoriteColorsCard
      if (this.recent().length > 0 || this.favorites().length > 0) {
        Column({ space: 16 }) {
          if (this.recent().length > 0) {
            Column({ space: 12 }) {
              Row() {
                this.TitleItem('Rounded.History', tr('recently_used'))
                Button({ type: ButtonType.Circle }) {
                  AppIcon({
                    name: 'Outlined.DeleteSweep',
                    color: mixColors(this.colors.error, this.colors.primary, 0.8)
                  })
                }
                .width(40)
                .height(40)
                .backgroundColor(Color.Transparent)
                .margin({ right: -8 })
                .onClick(() => appSettings.clearRecentColors())
              }
              .width('100%')

              this.ColorRow(true)
            }
          }
          if (this.favorites().length > 0) {
            Column({ space: 12 }) {
              Row() {
                this.TitleItem('Outlined.Bookmark', tr('favorite'))
              }
              .width('100%')
              .height(40)

              this.ColorRow(false)
            }
          }
        }
        .padding({ left: 16, right: 16, bottom: 16, top: 8 })
        .borderRadius(24)
        .backgroundColor(this.colors.surfaceContainer)
        .margin({ bottom: 16 })
      }

      // GradientMakerColorPickerAdditionalContent: "Pipette" row when an image is given
      if (this.pipetteImage) {
        Row() {
          Text(tr('pipette'))
            .fontSize(16)
            .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
            .layoutWeight(1)
          AppIcon({
            name: 'Outlined.Eyedropper',
            color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
          })
        }
        .width('100%')
        .padding(16)
        .borderRadius(24)
        .backgroundColor(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.7))
        .margin({ bottom: 16 })
        .accessibilityText(tr('pipette'))
        .onClick(() => {
          this.showPipette = true;
        })
      }

      ColorSelectionPanel({
        value: this.value,
        allowAlpha: this.allowAlpha,
        onChange: (c: number) => this.set(c),
        onEditHex: (hex: string) => {
          this.editHex = hex;
        }
      })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 24, bottom: 8 })
  }

  @Builder
  FavoriteButton() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({
        name: this.favorites().indexOf(this.value) >= 0 ? 'Rounded.BookmarkRemove' : 'Rounded.Bookmark',
        color: this.favorites().indexOf(this.value) >= 0 ? this.colors.onTertiaryContainer :
        this.colors.onBackground
      })
    }
    .width(40)
    .height(40)
    .margin({ right: 4 })
    .backgroundColor(this.favorites().indexOf(this.value) >= 0 ? this.colors.tertiaryContainer :
    this.colors.surfaceContainer)
    .onClick(() => appSettings.toggleFavoriteColor(this.value))
  }

  build() {
    Stack() {
      ModalSheet({
        titleIcon: 'Rounded.Palette',
        title: tr('color'),
        confirmText: tr('ok'),
        confirmPrimary: !this.simple,
        maxContentHeight: 640,
        onDismiss: () => this.onDismiss(),
        onConfirm: () => {
          if (!this.simple) {
            appSettings.addRecentColor(this.value);
          }
          this.onSelected(this.value);
          this.onDismiss();
        },
        content: () => {
          this.Body()
        },
        actions: () => {
          if (!this.simple) {
            this.FavoriteButton()
          }
        }
      })
      if (this.showPipette && this.pipetteImage) {
        PickColorFromImageSheet({
          bitmap: this.pipetteImage,
          color: this.pipetteColor,
          onColorChange: (c: number) => {
            this.pipetteColor = c;
            this.set(c);
          },
          onDismiss: () => {
            this.showPipette = false;
          }
        })
      }
      if (this.editHex.length > 0) {
        HexEditDialog({
          initial: this.editHex,
          onApply: (c: number) => this.set(c),
          onDismiss: () => {
            this.editHex = '';
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
