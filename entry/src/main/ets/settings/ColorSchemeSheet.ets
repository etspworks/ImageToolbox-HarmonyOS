import { LengthMetrics } from '@kit.ArkUI';
import {
  appSettings, ColorTuple, defaultColorTuple, K_INVERT_THEME, K_THEME_CONTRAST, K_THEME_STYLE, K_USE_EMOJI_AS_PRIMARY,
  sameTuple, SettingsState
} from '../common/Settings';
import { tr } from '../common/Strings';
import {
  argbToLch, calculateErrorColor, calculateSecondaryColor, calculateSurfaceColor, calculateTertiaryColor,
  ColorScheme, hexAlpha, STYLE_TONAL_SPOT, surfaceVariantFor
} from '../common/Theme';
import { cssColor, parseHex } from '../common/ColorUtil';
import { AppIcon } from '../components/AppIcon';
import { buttonShadow } from '../common/Container';
import { IconBox } from '../components/IconBox';
import { AppSwitch } from '../components/AppSwitch';
import { ModalSheet } from '../components/ModalSheet';
import { byIndex, sBg, shaped, sRadius } from '../components/Shapes';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { materialStarPath } from '../components/ColorSelection';
import { ColorSelectionPanel, HexEditDialog, inverseOf } from '../components/ColorSelectionPanel';
import { refreshEmojiColor } from '../common/ContentColors';
import { applyStatusBarContent } from '../common/WindowUtil';

const PRESETS: number[] = [0xFFF8130D, 0xFF7A000B, 0xFF8A3A00, 0xFFFF7900, 0xFFFCF721, 0xFF88DD20, 0xFF16B16E,
  0xFF01A0A3, 0xFF005FFF, 0xFFFA64E1, 0xFFD7036A, 0xFFDB94FE, 0xFF7B2BEC, 0xFF022B6D, 0xFFFFFFFF, 0xFF000000];

// ColorTupleDefaults.defaultColorTuples
export function defaultColorTuples(): ColorTuple[] {
  return PRESETS.map((c: number) => {
    const t = new ColorTuple();
    t.primary = c >>> 0;
    t.secondary = calculateSecondaryColor(c);
    t.tertiary = calculateTertiaryColor(c);
    t.surface = calculateSurfaceColor(c);
    t.neutralVariant = calculateSurfaceColor(c);
    t.error = calculateErrorColor(c);
    return t;
  });
}

const STYLE_KEYS: string[] = ['tonal_spot', 'neutral', 'vibrant', 'expressive', 'rainbow', 'fruit_salad', 'monochrome',
  'fidelity', 'content'];
const STYLE_SUBS: string[] = ['tonal_spot_sub', 'neutral_sub', 'vibrant_sub', 'playful_scheme', 'playful_scheme',
  'playful_scheme', 'monochrome_sub', 'fidelity_sub', 'content_sub'];

export function paletteStyleTitle(style: number): string {
  return tr(STYLE_KEYS[Math.max(0, Math.min(8, style))]);
}

// ColorTupleItem: circle with primary on top, tertiary bottom-start, secondary bottom-end, on a star-shaped
// container in the tuple's own surfaceVariant (ColorTuplePreview)
@ComponentV2
export struct ColorTuplePreview {
  @Param tuple: ColorTuple = new ColorTuple();
  @Param selected: boolean = false;
  @Param itemSize: number = 64;
  @Param secondaryAsPrimary: boolean = false;
  @Param containerColor: string = '';
  colors: ColorScheme = appSettings.colors;

  build() {
    Stack() {
      Path()
        .commands(materialStarPath(this.itemSize))
        .width(this.itemSize)
        .height(this.itemSize)
        .fill(this.containerColor.length > 0 ? this.containerColor :
        hexAlpha(surfaceVariantFor(this.tuple.primary, this.colors.isDark), 0.8))
        .stroke(hexAlpha(this.colors.outlineVariant, 0.6))
        .strokeWidth(1)
      Stack() {
        Column() {
          Column().width('100%').layoutWeight(1).backgroundColor(cssColor(this.tuple.primary))
          Row() {
            Column().layoutWeight(1).height('100%')
              .backgroundColor(cssColor(this.secondaryAsPrimary ? this.tuple.primary :
                (this.tuple.tertiary ?? calculateTertiaryColor(this.tuple.primary))))
            Column().layoutWeight(1).height('100%')
              .backgroundColor(cssColor(this.secondaryAsPrimary ? this.tuple.primary :
                (this.tuple.secondary ?? calculateSecondaryColor(this.tuple.primary))))
          }
          .width('100%')
          .layoutWeight(1)
        }
        .width('100%')
        .height('100%')
        .borderRadius(this.itemSize)
        .clip(true)

        if (this.selected) {
          Stack() {
            AppIcon({ name: 'Rounded.Done', color: cssColor(this.tuple.primary), iconSize: this.itemSize / 3 })
          }
          .width((this.itemSize - 22) * 5 / 9)
          .height((this.itemSize - 22) * 5 / 9)
          .borderRadius(this.itemSize)
          .backgroundColor(inverseOf(this.tuple.primary))
        }
      }
      .width(this.itemSize - 22)
      .height(this.itemSize - 22)
    }
    .width(this.itemSize)
    .height(this.itemSize)
  }
}

// AvailableColorTuplesSheet (+ ColorSchemeSettingItem's picker): palette style, invert colours, emoji as colour,
// contrast, simple variants, the saved schemes and "add"; bottom bar delete / edit + Close.
@ComponentV2
export struct ColorSchemeSheet {
  @Event onDismiss: () => void = () => {
  };
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;
  @Local showStyles: boolean = false;
  @Local showDelete: boolean = false;
  // editor: 0 closed, 1 edit the current scheme, 2 add a scheme
  @Local editor: number = 0;
  @Local contrastDrag: number = NaN;
  private defaults: ColorTuple[] = defaultColorTuples();

  current(): ColorTuple {
    const _v = this.settings.ver;
    const _t = this.settings.appColorTuple;
    return this.settings.currentTuple();
  }

  list(): ColorTuple[] {
    return this.settings.colorTupleList();
  }

  isDefault(t: ColorTuple): boolean {
    return this.defaults.some((d: ColorTuple) => sameTuple(d, t));
  }

  pick(t: ColorTuple): void {
    this.settings.setAppColorTuple(t);
  }

  setStyle(i: number): void {
    this.settings.themeStyle = i;
    this.settings.put(K_THEME_STYLE, i);
    this.settings.applyTheme();
  }

  pickersEnabled(): boolean {
    return !this.settings.useEmojiAsPrimaryColor;
  }

  // nearestFor: the scheme whose primary is closest in hue/chroma/tone
  nearest(list: ColorTuple[], t: ColorTuple): ColorTuple | undefined {
    const a = argbToLch(t.primary);
    let best: ColorTuple | undefined = undefined;
    let bestD = Number.MAX_VALUE;
    for (const x of list) {
      const b = argbToLch(x.primary);
      const dh = Math.min(Math.abs(a.h - b.h), 360 - Math.abs(a.h - b.h));
      const d = dh * dh + (a.c - b.c) * (a.c - b.c) + (a.l - b.l) * (a.l - b.l);
      if (d < bestD) {
        bestD = d;
        best = x;
      }
    }
    return best;
  }

  deleteCurrent(): void {
    const cur = this.current();
    const rest = this.list().filter((x: ColorTuple) => !sameTuple(x, cur));
    if (rest.length === 0) {
      this.pick(defaultColorTuple());
    } else {
      const n = this.nearest(rest, cur);
      if (n) {
        this.pick(n);
      }
    }
    this.settings.setColorTupleList(rest);
  }

  @Builder
  SwitchRow(index: number, icon: string, title: string, sub: string, isInvert: boolean, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      // @Builder arguments are copied: the state is read here
      AppSwitch({
        checked: isInvert ? this.settings.isInvertThemeColors : this.settings.useEmojiAsPrimaryColor,
        interactive: true,
        onChange: () => action()
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(index, 4)))
    .backgroundColor(sBg(this.colors.surfaceContainer))
    .drawModifier(shaped(byIndex(index, 4), this.colors.surfaceContainer))
    .onClick(action)
  }

  @Builder
  Body() {
    Column({ space: 4 }) {
      // PaletteStyleSelection
      Row() {
        IconBox({ name: 'Rounded.Swatch' })
        Column() {
          Text(tr('palette_style')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(paletteStyleTitle(this.settings.themeStyle)).fontSize(12).fontColor(this.colors.onSurface)
            .opacity(0.5).margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurfaceVariant })
      }
      .width('100%')
      .padding(16)
      .borderRadius(sRadius(byIndex(0, 4)))
      .backgroundColor(sBg(this.colors.surfaceContainer))
      .drawModifier(shaped(byIndex(0, 4), this.colors.surfaceContainer))
      .onClick(() => {
        this.showStyles = true;
      })

      this.SwitchRow(1, 'Rounded.InvertColors', tr('invert_colors'), tr('invert_colors_sub'),
        true, () => {
          this.settings.isInvertThemeColors = !this.settings.isInvertThemeColors;
          this.settings.put(K_INVERT_THEME, this.settings.isInvertThemeColors);
          this.settings.applyTheme();
          applyStatusBarContent();
        })
      this.SwitchRow(2, 'Outlined.EmojiEmotions', tr('emoji_as_color_scheme'), tr('emoji_as_color_scheme_sub'),
        false, () => {
          this.settings.useEmojiAsPrimaryColor = !this.settings.useEmojiAsPrimaryColor;
          this.settings.put(K_USE_EMOJI_AS_PRIMARY, this.settings.useEmojiAsPrimaryColor);
          refreshEmojiColor();
          this.settings.applyTheme();
        })

      EnhancedSliderItem({
        value: Number.isNaN(this.contrastDrag) ? this.settings.themeContrastLevel : this.contrastDrag,
        title: tr('contrast'),
        icon: 'Rounded.Contrast',
        min: -1,
        max: 1,
        steps: 198,
        decimals: 2,
        containerColor: this.colors.surfaceContainer,
        radius: byIndex(3, 4),
        onValue: (v: number) => {
          this.contrastDrag = Math.round(v * 100) / 100;
        },
        onFinished: (v: number) => {
          const r = Number.isNaN(this.contrastDrag) ? Math.round(v * 100) / 100 : this.contrastDrag;
          this.settings.themeContrastLevel = r;
          this.settings.put(K_THEME_CONTRAST, r);
          this.contrastDrag = NaN;
          this.settings.applyTheme();
        }
      })
        .margin({ bottom: 4 })

      // simple variants (ColorTupleDefaults)
      Column() {
        Text(tr('simple_variants'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ top: 16 })
        Scroll() {
          Row({ space: 4 }) {
            ForEach(this.defaults, (t: ColorTuple, i: number) => {
              ColorTuplePreview({
                tuple: t,
                itemSize: 60,
                selected: sameTuple(t, this.current()),
                secondaryAsPrimary: this.settings.themeStyle !== STYLE_TONAL_SPOT
              })
                .onClick(() => this.pick(t))
            }, (t: ColorTuple, i: number) => `d${i}`)
          }
          .padding(16)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      .width('100%')
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainer)
      .margin({ top: 12, bottom: 16 })
      .opacity(this.pickersEnabled() ? 1 : 0.5)
      .enabled(this.pickersEnabled())

      // the saved schemes + add (LazyVerticalGrid Adaptive(64))
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, space: { main: LengthMetrics.vp(4), cross: LengthMetrics.vp(4) } }) {
        ForEach(this.list(), (t: ColorTuple, i: number) => {
          ColorTuplePreview({
            tuple: t,
            itemSize: 64,
            // a default scheme is marked in the simple variants row only (isDefaultItem)
            selected: sameTuple(t, this.current()) && !this.isDefault(t),
            secondaryAsPrimary: this.settings.themeStyle !== STYLE_TONAL_SPOT
          })
            .onClick(() => this.pick(t))
        }, (t: ColorTuple, i: number) => `l${i}_${t.primary}`)

        // add: ColorTupleItem in secondary with an AddCircle icon
        Stack() {
          ColorTuplePreview({
            tuple: tupleOf(parseHex(this.colors.secondary) ?? 0),
            itemSize: 64,
            secondaryAsPrimary: true,
            containerColor: this.colors.surfaceVariant
          })
          AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSecondary })
        }
        .accessibilityText(tr('add'))
        .onClick(() => {
          this.editor = 2;
        })
      }
      .width('100%')
      .opacity(this.pickersEnabled() ? 1 : 0.5)
      .enabled(this.pickersEnabled())
    }
    .width('100%')
    .padding({ top: 16, bottom: 16 })
  }

  @Builder
  Leading() {
    Row({ space: 8 }) {
      if (!this.isDefault(this.current()) && !this.settings.useEmojiAsPrimaryColor) {
        Button({ type: ButtonType.Capsule }) {
          AppIcon({ name: 'Rounded.Delete', color: this.colors.onErrorContainer })
        }
        .height(44)
        .padding({ left: 16, right: 16 })
        .backgroundColor(this.colors.errorContainer)
        .accessibilityText(tr('delete'))
        .onClick(() => {
          this.showDelete = true;
        })
      }
      Button({ type: ButtonType.Capsule }) {
        AppIcon({ name: 'Rounded.EditAlt', color: this.colors.onSecondaryContainer })
      }
      .height(44)
      .padding({ left: 16, right: 16 })
      .backgroundColor(this.colors.secondaryContainer)
      .accessibilityText(tr('edit'))
      .onClick(() => {
        this.editor = 1;
      })
    }
  }

  @Builder
  StyleSheet() {
    ModalSheet({
      titleIcon: 'Rounded.Swatch',
      title: tr('palette_style'),
      confirmText: tr('close'),
      confirmPrimary: true,
      onDismiss: () => {
        this.showStyles = false;
      },
      onConfirm: () => {
        this.showStyles = false;
      },
      content: () => {
        this.StyleList()
      }
    })
  }

  @Builder
  StyleList() {
        Column({ space: 8 }) {
          ForEach(STYLE_KEYS, (k: string, i: number) => {
            Row() {
              Column() {
                Text(tr(k)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
                Text(tr(STYLE_SUBS[i])).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              AppIcon({
                name: this.settings.themeStyle === i ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
                color: this.colors.onSurfaceVariant
              })
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor(this.settings.themeStyle === i ? this.colors.secondaryContainer :
            this.colors.surfaceContainer)
            // border(width = settingsState.borderWidth): none unless a border width is set
            .border({
              width: Math.max(0, this.settings.num('borderWidth', -1)),
              color: this.settings.themeStyle === i ? hexAlpha(this.colors.onSecondaryContainer, 0.5) : Color.Transparent
            })
            .onClick(() => this.setStyle(i))
          }, (k: string) => k)
        }
        .padding({ top: 16, bottom: 16 })
  }

  @Builder
  DeleteDialog() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
        .onClick(() => {
          this.showDelete = false;
        })
      Column({ space: 16 }) {
        Stack() {
          AppIcon({ name: 'Outlined.Delete', color: this.colors.onSurfaceVariant })
        }
        .padding(4)
        .borderRadius(8)
        .backgroundColor(this.colors.surfaceContainerLowest)

        Text(tr('delete_color_scheme_title')).fontSize(24).fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
        ColorTuplePreview({ tuple: this.current(), itemSize: 64 })
        Text(tr('delete_color_scheme_warn')).fontSize(14).fontColor(this.colors.onSurfaceVariant)
          .textAlign(TextAlign.Center)
        Row({ space: 8 }) {
          Blank()
          Button(tr('delete'))
            .fontColor(this.colors.onSecondaryContainer)
            .backgroundColor(this.colors.secondaryContainer)
            .height(40)
            .shadow(buttonShadow(0.5))
            .onClick(() => {
              this.showDelete = false;
              this.deleteCurrent();
            })
          Button(tr('cancel'))
            .fontColor(this.colors.onPrimary)
            .backgroundColor(this.colors.primary)
            .height(40)
            .shadow(buttonShadow(0.5))
            .onClick(() => {
              this.showDelete = false;
            })
        }
        .width('100%')
      }
      .width('86%')
      .constraintSize({ maxWidth: 420 })
      .padding(24)
      .borderRadius(28)
      .backgroundColor(this.colors.surfaceContainerHigh)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      ModalSheet({
        headerTitle: tr('color_scheme'),
        headerIcon: 'Outlined.PaletteBox',
        title: '',
        confirmText: tr('close'),
        confirmPrimary: true,
        maxContentHeight: 600,
        onDismiss: () => this.onDismiss(),
        onConfirm: () => this.onDismiss(),
        content: () => {
          this.Body()
        },
        leading: () => {
          this.Leading()
        }
      })
      if (this.showStyles) {
        this.StyleSheet()
      }
      if (this.showDelete) {
        this.DeleteDialog()
      }
      if (this.editor > 0) {
        ColorTupleEditor({
          tuple: this.current(),
          onSave: (t: ColorTuple) => {
            const cur = this.current();
            const list = this.editor === 1 ? this.list().filter((x: ColorTuple) => !sameTuple(x, cur)) : this.list();
            if (!list.some((x: ColorTuple) => sameTuple(x, t))) {
              list.push(t);
            }
            this.settings.setColorTupleList(list);
            this.pick(t);
          },
          onDismiss: () => {
            this.editor = 0;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

function tupleOf(c: number): ColorTuple {
  const t = new ColorTuple();
  t.primary = c >>> 0;
  return t;
}


// ColorTuplePicker: "Monet colors" (take the current scheme's colours), primary and - for TonalSpot - secondary,
// tertiary, surface, neutral variant and error, each with ColorSelection; Save.
@ComponentV2
export struct ColorTupleEditor {
  @Param tuple: ColorTuple = new ColorTuple();
  @Event onSave: (t: ColorTuple) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Local primary: number = 0;
  @Local secondary: number = 0;
  @Local tertiary: number = 0;
  @Local surface: number = 0;
  @Local neutralVariant: number = 0;
  @Local error: number = 0;
  @Local editHex: string = '';
  @Local editTarget: number = 0;
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    const t = this.tuple;
    this.primary = t.primary;
    this.secondary = t.secondary ?? calculateSecondaryColor(t.primary);
    this.tertiary = t.tertiary ?? calculateTertiaryColor(t.primary);
    this.surface = t.surface ?? calculateSurfaceColor(t.primary);
    this.neutralVariant = t.neutralVariant ?? calculateSurfaceColor(t.primary);
    this.error = t.error ?? calculateErrorColor(t.primary);
  }

  setPrimary(c: number): void {
    if (c !== this.primary && this.settings.themeStyle === STYLE_TONAL_SPOT) {
      this.secondary = calculateSecondaryColor(c);
      this.tertiary = calculateTertiaryColor(c);
      this.surface = calculateSurfaceColor(c);
      this.neutralVariant = calculateSurfaceColor(c);
      this.error = calculateErrorColor(c);
    }
    this.primary = c;
  }

  setTarget(i: number, c: number): void {
    const v = (c | 0xFF000000) >>> 0;
    switch (i) {
      case 0:
        this.setPrimary(v);
        break;
      case 1:
        this.secondary = v;
        break;
      case 2:
        this.tertiary = v;
        break;
      case 3:
        this.surface = v;
        break;
      case 4:
        this.neutralVariant = v;
        break;
      default:
        this.error = v;
        break;
    }
  }

  colorAt(i: number): number {
    switch (i) {
      case 0:
        return this.primary;
      case 1:
        return this.secondary;
      case 2:
        return this.tertiary;
      case 3:
        return this.surface;
      case 4:
        return this.neutralVariant;
      default:
        return this.error;
    }
  }

  @Builder
  Panel(i: number, titleKey: string) {
    Column() {
      Text(tr(titleKey))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ top: 16, bottom: 16 })
      ColorSelectionPanel({
        value: this.colorAt(i),
        allowAlpha: false,
        infoContainerColor: this.colors.surface,
        onChange: (c: number) => this.setTarget(i, c),
        onEditHex: (hex: string) => {
          this.editTarget = i;
          this.editHex = hex;
        }
      })
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .borderRadius(24)
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Body() {
    Column({ space: 16 }) {
      Row() {
        AppIcon({ name: 'Rounded.FormatColorFill', color: this.colors.onSurface })
        Text(tr('monet_colors')).fontSize(16).fontColor(this.colors.onSurface).margin({ left: 8 }).layoutWeight(1)
        Button({ type: ButtonType.Capsule }) {
          AppIcon({ name: 'Rounded.ContentPaste', color: this.colors.onSecondaryContainer })
        }
        .height(40)
        .padding({ left: 16, right: 16 })
        .backgroundColor(this.colors.secondaryContainer)
        .accessibilityText(tr('pastel'))
        .onClick(() => {
          // the app's current (light) scheme colours
          const c = this.colors;
          this.primary = parseHex(c.primary) ?? this.primary;
          if (this.settings.themeStyle === STYLE_TONAL_SPOT) {
            this.secondary = parseHex(c.secondary) ?? this.secondary;
            this.tertiary = parseHex(c.tertiary) ?? this.tertiary;
            this.surface = parseHex(c.surface) ?? this.surface;
            this.neutralVariant = parseHex(c.surfaceVariant) ?? this.neutralVariant;
            this.error = parseHex(c.error) ?? this.error;
          }
        })
      }
      .width('100%')
      .padding(16)
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainer)

      this.Panel(0, 'primary')
      if (this.settings.themeStyle === STYLE_TONAL_SPOT) {
        this.Panel(1, 'secondary')
        this.Panel(2, 'tertiary')
        this.Panel(3, 'surface')
        this.Panel(4, 'neutral_variant')
        this.Panel(5, 'error')
      }
    }
    .width('100%')
    .padding({ top: 16, bottom: 16 })
  }

  build() {
    Stack() {
      ModalSheet({
        titleIcon: 'Outlined.Palette',
        title: tr('color_scheme'),
        confirmText: tr('save'),
        confirmPrimary: true,
        maxContentHeight: 640,
        onDismiss: () => this.onDismiss(),
        onConfirm: () => {
          const t = new ColorTuple();
          t.primary = this.primary;
          t.secondary = this.secondary;
          t.tertiary = this.tertiary;
          t.surface = this.surface;
          t.neutralVariant = this.neutralVariant;
          t.error = this.error;
          this.onSave(t);
          this.onDismiss();
        },
        content: () => {
          this.Body()
        }
      })
      if (this.editHex.length > 0) {
        HexEditDialog({
          initial: this.editHex,
          onApply: (c: number) => this.setTarget(this.editTarget, c),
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
