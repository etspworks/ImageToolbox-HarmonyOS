// Palette Tools (12): PaletteToolsContent, PaletteToolsScreenControls, DefaultPaletteControls, ImageColorPalette,
// MaterialYouPaletteControls / MaterialYouPalette / Group / Item, EditPaletteControls, PaletteColorNameField and
// PaletteToolsComponent of feature/palette-tools.
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr, trPlural } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors, STYLE_TONAL_SPOT, ThemeOptions } from '../common/Theme';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { AppNav } from '../common/Nav';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { fileNameOf, loadImage, saveWithPicker, shareUris, writeCache } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { showConfetti } from '../common/Confetti';
import { showFailureToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { colorHex, luminance, parseHex } from '../common/ColorUtil';
import { initColorNames } from '../common/ColorNames';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { IconBox } from '../components/IconBox';
import { LargeTopBar } from '../components/LargeTopBar';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { ModalSheet } from '../components/ModalSheet';
import { ZoomView } from '../components/ZoomView';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { CopyColorDialog } from '../components/CopyColorDialog';
import { ColorPickerSheet } from '../components/ColorPickerSheet';
import { ColorSelectionPanel, HexEditDialog, inverseOf } from '../components/ColorSelectionPanel';
import { PickColorFromImageSheet } from '../components/PickColorFromImageSheet';
import { AlertOverlay } from '../components/AlertOverlay';
import { blendArgb } from '../components/ColorWithNameItem';
import { byIndex } from '../components/Shapes';
import { paletteStyleTitle } from '../settings/ColorSchemeSheet';
import { extractImageColorPalette, extractPrimaryColorOf, PaletteData } from '../common/palette/ImagePalette';
import {
  entriesFor, getCoder, HELPER_FORMATS, NamedColor, NamedPalette, PaletteFormat, toNamed, toPalette
} from '../common/palette/PaletteFormats';

export const PT_DEFAULT = 0;
export const PT_MATERIAL_YOU = 1;
export const PT_EDIT = 2;

const PALETTE_STYLES: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8];

// core/domain timestamp(): yyyy-MM-dd_HH-mm-ss
function timestamp(): string {
  const d = new Date();
  const p = (n: number) => `${n}`.padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}-` +
    `${p(d.getSeconds())}`;
}

function readUriBytes(uri: string): Uint8Array {
  const f = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const size = fileIo.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    let off = 0;
    while (off < size) {
      const n = fileIo.readSync(f.fd, buf, { offset: off, length: size - off });
      if (n <= 0) {
        break;
      }
      off += n;
    }
    return new Uint8Array(buf, 0, off);
  } finally {
    fileIo.closeSync(f);
  }
}

function bytesBuffer(b: Uint8Array): ArrayBuffer {
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
}

// ColorScheme.contentColorFor (MaterialYouPaletteItem)
function contentFor(s: ColorScheme, c: string): string {
  const pairs: string[][] = [
    [s.primary, s.onPrimary], [s.secondary, s.onSecondary], [s.tertiary, s.onTertiary],
    [s.background, s.onBackground], [s.error, s.onError], [s.primaryContainer, s.onPrimaryContainer],
    [s.secondaryContainer, s.onSecondaryContainer], [s.tertiaryContainer, s.onTertiaryContainer],
    [s.errorContainer, s.onErrorContainer], [s.inverseSurface, s.inverseOnSurface], [s.surface, s.onSurface],
    [s.inversePrimary, s.primary], [s.surfaceVariant, s.onSurfaceVariant], [s.surfaceBright, s.onSurface],
    [s.surfaceContainer, s.onSurface], [s.surfaceContainerHigh, s.onSurface],
    [s.surfaceContainerHighest, s.onSurface], [s.surfaceContainerLow, s.onSurface],
    [s.surfaceContainerLowest, s.onSurface], [s.onPrimary, s.primary], [s.onSecondary, s.secondary],
    [s.onTertiary, s.tertiary], [s.onBackground, s.background], [s.onError, s.error],
    [s.onPrimaryContainer, s.primaryContainer], [s.onSecondaryContainer, s.secondaryContainer],
    [s.onTertiaryContainer, s.tertiaryContainer], [s.onErrorContainer, s.errorContainer],
    [s.inverseOnSurface, s.inverseSurface], [s.onSurface, s.surface], [s.outline, s.surfaceContainerLow],
    [s.outlineVariant, s.onSurfaceVariant], [s.onSurfaceVariant, s.surfaceVariant]
  ];
  const hit = pairs.find((p: string[]) => p[0].toUpperCase() === c.toUpperCase());
  return hit !== undefined ? hit[1] : s.onSurface;
}

function argbOf(hex: string): number {
  return Number.parseInt(hex.replace('#', ''), 16) >>> 0;
}

// Color.toHex(): #RRGGBB
function hex6(c: number): string {
  return colorHex(((c | 0xFF000000) >>> 0)).toUpperCase();
}

class SchemeCell {
  name: string;
  color: string;

  constructor(name: string, color: string) {
    this.name = name;
    this.color = color;
  }
}

function schemeRows(s: ColorScheme): SchemeCell[][] {
  const c = (n: string, v: string): SchemeCell => new SchemeCell(n, v);
  return [
    [c('Primary', s.primary), c('On Primary', s.onPrimary), c('Primary Container', s.primaryContainer),
      c('On Primary Container', s.onPrimaryContainer)],
    [c('Secondary', s.secondary), c('On Secondary', s.onSecondary), c('Secondary Container', s.secondaryContainer),
      c('On Secondary Container', s.onSecondaryContainer)],
    [c('Tertiary', s.tertiary), c('On Tertiary', s.onTertiary), c('Tertiary Container', s.tertiaryContainer),
      c('On Tertiary Container', s.onTertiaryContainer)],
    [c('Error', s.error), c('On Error', s.onError), c('Error Container', s.errorContainer),
      c('On Error Container', s.onErrorContainer)],
    [c('Inverse Primary', s.inversePrimary), c('Surface Tint', s.primary), c('Surface Dim', s.surfaceDim),
      c('Surface Bright', s.surfaceBright)],
    [c('Surface Variant', s.surfaceVariant), c('On Surface Variant', s.onSurfaceVariant),
      c('Inverse Surface', s.inverseSurface), c('Inverse On Surface', s.inverseOnSurface)],
    [c('On Surface', s.onSurface), c('Surface', s.surface), c('Surface Lowest', s.surfaceContainerLowest),
      c('Surface Low', s.surfaceContainerLow)],
    [c('Surface Container', s.surfaceContainer), c('Surface High', s.surfaceContainerHigh),
      c('Surface Highest', s.surfaceContainerHighest)],
    [c('Outline', s.outline), c('Outline Variant', s.outlineVariant)]
  ];
}

// ColorScheme.asCodeString
function codeString(s: ColorScheme, dark: boolean): string {
  const cc = (h: string): string => `Color(0xff${h.replace('#', '').substring(2).toLowerCase()})`;
  const fields: string[][] = [
    ['background', s.background], ['error', s.error], ['errorContainer', s.errorContainer],
    ['inverseOnSurface', s.inverseOnSurface], ['inversePrimary', s.inversePrimary],
    ['inverseSurface', s.inverseSurface], ['onBackground', s.onBackground], ['onError', s.onError],
    ['onErrorContainer', s.onErrorContainer], ['onPrimary', s.onPrimary], ['onPrimaryContainer', s.onPrimaryContainer],
    ['onSecondary', s.onSecondary], ['onSecondaryContainer', s.onSecondaryContainer], ['onSurface', s.onSurface],
    ['onSurfaceVariant', s.onSurfaceVariant], ['onTertiary', s.onTertiary],
    ['onTertiaryContainer', s.onTertiaryContainer], ['outline', s.outline], ['outlineVariant', s.outlineVariant],
    ['primary', s.primary], ['primaryContainer', s.primaryContainer], ['scrim', s.scrim], ['secondary', s.secondary],
    ['secondaryContainer', s.secondaryContainer], ['surface', s.surface], ['surfaceTint', s.primary],
    ['surfaceVariant', s.surfaceVariant], ['tertiary', s.tertiary], ['tertiaryContainer', s.tertiaryContainer],
    ['surfaceBright', s.surfaceBright], ['surfaceDim', s.surfaceDim], ['surfaceContainer', s.surfaceContainer],
    ['surfaceContainerHigh', s.surfaceContainerHigh], ['surfaceContainerHighest', s.surfaceContainerHighest],
    ['surfaceContainerLow', s.surfaceContainerLow], ['surfaceContainerLowest', s.surfaceContainerLowest]
  ];
  return `val ${dark ? 'dark' : 'light'}ColorScheme = ColorScheme(\n` +
  fields.map((f: string[]) => `    ${f[0]} = ${cc(f[1])},`).join('\n') + '\n)';
}

function buildScheme(key: number, dark: boolean, style: number, contrast: number, invert: boolean): ColorScheme {
  const s = new ColorScheme();
  const o = new ThemeOptions();
  o.style = style;
  s.apply(key, dark, false, contrast, invert, o);
  return s;
}

@ComponentV2
export struct PaletteTool {
  @Param initialUris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local paletteType: number = -1;
  @Local uri: string = '';
  @Local bitmap: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local loading: boolean = false;
  @Local saving: boolean = false;
  @Local paletteFormat: PaletteFormat | undefined = undefined;
  @Local palette: NamedPalette = new NamedPalette();
  @Local showPrefSheet: boolean = false;
  @Local showExit: boolean = false;
  @Local showZoom: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local showPipette: boolean = false;
  @Local pipetteColor: number = 0xFF000000;
  @Local copyTarget: number = -1;
  @Local copyName: string = '';
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  // Default
  @Local count: number = 32;
  @Local paletteData: PaletteData[] = [];
  // Material You
  @Local keyColor: number = 0xFF000000;
  @Local style: number = STYLE_TONAL_SPOT;
  @Local dark: boolean = false;
  @Local isInvert: boolean = false;
  @Local contrastLevel: number = 0;
  @Local showKeyPicker: boolean = false;
  @Local editHex: boolean = false;
  @Local nameFieldFocused: boolean = false;
  @Local scheme: ColorScheme = new ColorScheme();
  // Edit
  @Local pickerFor: number = -2;
  @Local nameFocus: number = -1;
  private scroller: Scroller = new Scroller();
  private backHandler: () => void = () => this.onBack();
  private gen: number = 0;

  aboutToAppear(): void {
    initColorNames(this.ctx());
    this.dark = this.colors.isDark;
    pushBackHandler(this.backHandler);
    if (this.initialUris.length > 0) {
      this.showPrefSheet = true;
      setTimeout(() => this.setUri(this.initialUris[0]), 100);
    } else if (appSettings.getBool('SKIP_IMAGE_PICKER', false)) {
      // AutoFilePicker(onAutoPick = imagePicker::pickImage)
      setTimeout(() => this.pickMain(), 300);
    }
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
    markChanged(false);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // onGoBack: exit dialog for an edited palette, back to the start for a type, else leave
  onBack(): void {
    if (this.showPrefSheet) {
      this.showPrefSheet = false;
      return;
    }
    if (this.paletteType === PT_EDIT && this.palette.isNotEmpty()) {
      this.showExit = true;
    } else if (this.paletteType < 0) {
      AppNav.forceBack();
    } else {
      this.setUri('');
    }
  }

  get canOpenPalettePdf(): boolean {
    if (this.paletteType === PT_EDIT) {
      return this.palette.colors.length > 0 || this.palette.groups.some((g) => g.colors.length > 0);
    }
    return this.uri.length > 0;
  }

  setPaletteType(t: number): void {
    this.paletteType = t;
    if (t !== PT_EDIT) {
      this.palette = new NamedPalette();
      this.paletteFormat = undefined;
    }
    this.syncChanges();
  }

  syncChanges(): void {
    markChanged(this.paletteType === PT_EDIT && this.palette.isNotEmpty());
  }

  async setUri(u: string): Promise<void> {
    this.getUIContext().getFocusController().clearFocus();
    this.uri = u;
    const id = ++this.gen;
    if (u.length === 0) {
      this.paletteType = -1;
      this.paletteFormat = undefined;
      this.palette = new NamedPalette();
      this.bitmap = undefined;
      this.paletteData = [];
      this.syncChanges();
      return;
    }
    this.loading = true;
    let bmp: image.PixelMap | undefined = undefined;
    try {
      const li = await loadImage(u);
      bmp = li.pixelMap;
      this.aspect = li.width / Math.max(1, li.height);
    } catch (e) {
      bmp = undefined;
    }
    if (id !== this.gen) {
      return;
    }
    this.bitmap = bmp;
    if (bmp === undefined || this.paletteType === PT_EDIT) {
      this.bitmap = undefined;
      const name = fileNameOf(u);
      let data: Uint8Array | undefined = undefined;
      try {
        data = readUriBytes(u);
      } catch (e) {
        data = undefined;
      }
      if (data !== undefined) {
        for (const fmt of entriesFor(name)) {
          try {
            const named = toNamed(await getCoder(fmt).decode(data));
            if (named !== undefined) {
              this.palette = named;
              this.paletteFormat = fmt;
              break;
            }
          } catch (e) {
            // the next format
          }
        }
      }
    } else {
      autoContentColors(bmp);
      await this.refreshDefault();
      try {
        this.keyColor = await extractPrimaryColorOf(bmp);
      } catch (e) {
        this.keyColor = 0;
      }
      this.rebuildScheme();
    }
    this.loading = false;
    this.syncChanges();
  }

  async refreshDefault(): Promise<void> {
    const bmp = this.bitmap;
    if (bmp === undefined) {
      this.paletteData = [];
      return;
    }
    try {
      this.paletteData = await extractImageColorPalette(bmp, this.count);
    } catch (e) {
      this.paletteData = [];
    }
  }

  rebuildScheme(): void {
    this.scheme = buildScheme(this.keyColor, this.dark, this.style, this.contrastLevel, this.isInvert);
    // MaterialYouPalette: the app takes the generated colours (updateColorTuple)
    appSettings.setContentColor(argbOf(this.scheme.primary));
  }

  // pickers -------------------------------------------------------------------------------------------------

  async pickMain(mode?: number): Promise<void> {
    const r = await pickImages(1, mode);
    if (r.length > 0) {
      this.showPrefSheet = true;
      this.setUri(r[0]);
    }
  }

  async pickFor(type: number): Promise<void> {
    const r = await pickImages(1);
    if (r.length > 0) {
      this.setPaletteType(type);
      this.setUri(r[0]);
    }
  }

  async pickPaletteFile(): Promise<void> {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    try {
      const r = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (r.length > 0) {
        this.setPaletteType(PT_EDIT);
        this.setUri(r[0]);
      }
    } catch (e) {
      // cancelled
    }
  }

  pickCurrent(): void {
    if (this.paletteType === PT_MATERIAL_YOU) {
      this.pickFor(PT_MATERIAL_YOU);
    } else if (this.paletteType === PT_DEFAULT) {
      this.pickFor(PT_DEFAULT);
    } else if (this.paletteType === PT_EDIT) {
      this.pickPaletteFile();
    } else {
      this.pickMain();
    }
  }

  // saving / sharing ----------------------------------------------------------------------------------------

  format(): PaletteFormat {
    return this.paletteFormat ?? HELPER_FORMATS[0];
  }

  createPaletteFilename(): string {
    const name = this.palette.name.trim().length > 0 ? this.palette.name : 'Palette_Export';
    return `${name}_${timestamp()}.${this.format().longestExtension()}`;
  }

  async encoded(): Promise<Uint8Array> {
    return await getCoder(this.format()).encode(toPalette(this.palette));
  }

  async savePalette(): Promise<void> {
    this.saving = true;
    try {
      const data = await this.encoded();
      this.saving = false;
      const u = await saveWithPicker(this.ctx(), this.createPaletteFilename(), bytesBuffer(data));
      if (u.length > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.saving = false;
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  async sharePalette(): Promise<void> {
    this.saving = true;
    try {
      const data = await this.encoded();
      const path = writeCache(this.ctx(), this.createPaletteFilename(), bytesBuffer(data));
      this.saving = false;
      await shareUris(this.ctx(), [fileUriOf(path)], 'application/octet-stream');
      showConfetti();
    } catch (e) {
      this.saving = false;
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  async openPalettePdf(): Promise<void> {
    if (this.paletteType !== PT_EDIT) {
      if (this.uri.length === 0) {
        return;
      }
      AppNav.openToolWith(79, [this.uri]);
      return;
    }
    this.saving = true;
    try {
      const data = await this.encoded();
      const path = writeCache(this.ctx(), this.createPaletteFilename(), bytesBuffer(data));
      this.saving = false;
      AppNav.openToolWith(79, [`palette-file:${this.format().name}`, fileUriOf(path)]);
    } catch (e) {
      this.saving = false;
      showFailureToast(tr('something_went_wrong'));
    }
  }

  copyComposeCode(): void {
    const light = codeString(buildScheme(this.keyColor, false, this.style, this.contrastLevel, this.isInvert), false);
    const dark = codeString(buildScheme(this.keyColor, true, this.style, this.contrastLevel, this.isInvert), true);
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
      `${light}\n\n${dark}`)).then(() => toasts.showToast({ message: tr('copied') }));
  }

  title(): string {
    if (this.paletteType === PT_MATERIAL_YOU) {
      return tr('material_you');
    }
    if (this.paletteType === PT_DEFAULT) {
      return tr('generate_palette');
    }
    if (this.paletteType === PT_EDIT) {
      const n = this.palette.colors.length;
      return tr('edit_palette') + (n > 0 ? `: ${trPlural('color_count', n, n)}` : '');
    }
    return tr('palette_tools');
  }

  canShowScreenData(): boolean {
    return this.paletteType >= 0 && (this.paletteType === PT_EDIT || this.bitmap !== undefined);
  }

  // builders ------------------------------------------------------------------------------------------------

  @Builder
  PrefItem(icon: string, title: string, sub: string, bg: string, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .border(containerBorder(this.colors))
    .backgroundColor(bg)
    .onClick(action)
  }

  @Builder
  Preferences(inSheet: boolean) {
    Column({ space: 8 }) {
      this.PrefItem('Outlined.PaletteSwatch', tr('generate_palette'), tr('palette_sub'),
        inSheet ? this.colors.surfaceContainerHigh : this.colors.surfaceContainerLow, () => {
        this.showPrefSheet = false;
        if (this.bitmap === undefined) {
          this.pickFor(PT_DEFAULT);
        } else {
          this.setPaletteType(PT_DEFAULT);
        }
      })
      this.PrefItem('Outlined.PaletteBox', tr('material_you'), tr('material_you_sub'),
        inSheet ? this.colors.surfaceContainerHigh : this.colors.surfaceContainerLow, () => {
        this.showPrefSheet = false;
        if (this.bitmap === undefined) {
          this.pickFor(PT_MATERIAL_YOU);
        } else {
          this.setPaletteType(PT_MATERIAL_YOU);
          this.rebuildScheme();
        }
      })
      this.PrefItem('Outlined.ContractEdit', tr('edit_palette'), tr('edit_palette_sub'),
        inSheet ? this.colors.surfaceContainerHigh : this.colors.surfaceContainerLow, () => {
        this.showPrefSheet = false;
        this.setPaletteType(PT_EDIT);
      })
    }
    .width('100%')
  }

  // PreferenceItem with an end icon in a tinted container
  @Builder
  ActionItem(title: string, sub: string, endIcon: string, bg: string, fg: string, radius: BorderRadiuses,
    action: () => void) {
    Row() {
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(fg)
        Text(sub).fontSize(12).fontColor(fg).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      AppIcon({ name: endIcon, color: fg }).margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(bg)
    .onClick(action)
  }

  @Builder
  ColorRowItem(d: PaletteData, i: number, n: number) {
    Row() {
      Column()
        .width(38)
        .height(38)
        .borderRadius(19)
        .backgroundColor(colorHex(d.color))
        .border(containerBorder(this.colors))
      Text(d.name)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 12, right: 12 })
      Text(d.hexText.toUpperCase()).fontSize(16).fontColor(this.colors.onSurface)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8, left: 8, right: 16 })
    .borderRadius(byIndex(i, n))
    .backgroundColor(this.colors.surface)
    .onClick(() => {
      this.copyName = d.name;
      this.copyTarget = d.color;
    })
  }

  @Builder
  DefaultControls() {
    EnhancedSliderItem({
      value: this.count,
      title: tr('max_colors_count'),
      icon: 'Rounded.Palette',
      min: 1,
      max: 128,
      steps: 127,
      decimals: 0,
      radius: { topLeft: 28, topRight: 28, bottomLeft: 28, bottomRight: 28 },
      onValue: (v: number) => {
        this.count = Math.round(v);
      },
      onFinished: (v: number) => {
        this.count = Math.round(v);
        this.refreshDefault();
      }
    })
    Column().height(8)
    this.ActionItem(tr('export'), tr('export_palette_sub'), 'Rounded.FileExport',
      hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.5),
      mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
      { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, () => {
        this.setPaletteType(PT_EDIT);
        this.palette = new NamedPalette('', this.paletteData.map((d: PaletteData) => new NamedColor(d.color, d.name)));
        this.syncChanges();
      })
    this.ActionItem(tr('palette_pdf'), tr('palette_pdf_sub'), 'Outlined.GridOn',
      hexAlpha(this.colors.secondaryContainer, 0.5), this.colors.onSecondaryContainer,
      { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, () => {
        this.openPalettePdf();
      })
    Column() {
      if (this.paletteData.length === 0) {
        Column() {
          AppIcon({ name: 'Rounded.PaletteSwatch', color: this.colors.onSurfaceVariant, iconSize: 48 })
          Text(tr('no_palette')).fontSize(16).fontColor(this.colors.onSurface).margin({ top: 16 })
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(24)
        .borderRadius(16)
        .backgroundColor(this.colors.surface)
      } else {
        Column({ space: 4 }) {
          ForEach(this.paletteData, (d: PaletteData, i: number) => {
            this.ColorRowItem(d, i, this.paletteData.length)
          }, (d: PaletteData, i: number) => `${i}_${d.color}_${this.paletteData.length}`)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(4)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ top: 4 })
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, checked: () => boolean, radius: BorderRadiuses,
    toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: checked(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .onClick(() => toggle())
  }

  @Builder
  SchemeCellView(cell: SchemeCell) {
    Column() {
      Text(cell.name)
        .fontSize(14)
        .lineHeight(16)
        .maxLines(cell.name.length < 11 ? 1 : 2)
        .minFontSize(8)
        .maxFontSize(14)
        .fontColor(contentFor(this.scheme, cell.color))
        .width('100%')
      Text(cell.color.replace('#FF', '#'))
        .fontSize(12)
        .maxLines(1)
        .minFontSize(6)
        .maxFontSize(12)
        .textAlign(TextAlign.End)
        .width('100%')
        .margin({ top: 6 })
        .fontColor(hexAlpha(contentFor(this.scheme, cell.color), 0.5))
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.SpaceBetween)
    .padding(12)
    .backgroundColor(cell.color)
    .animation({ duration: motion(300) })
    .onClick(() => {
      this.copyName = cell.name;
      this.copyTarget = argbOf(cell.color);
    })
  }

  @Builder
  MaterialYouControls() {
    Column().height(16)
    // ColorInfo (key colour, MiniEdit opens the picker) + the image
    Row() {
      // ColorInfo(supportButtonIcon = MiniEdit): the swatch opens the picker sheet
      Stack() {
        AppIcon({ name: 'Rounded.MiniEdit', color: inverseOf(this.keyColor), iconSize: 24 })
          .padding(2)
          .borderRadius(6)
          .backgroundColor(colorHex((this.keyColor | 0xFF000000) >>> 0))
      }
      .width(56)
      .height(56)
      .borderRadius(16)
      .backgroundColor(colorHex(this.keyColor))
      .border({ width: 1, color: this.colors.outlineVariant })
      .accessibilityText(tr('edit'))
      .onClick(() => {
        this.showKeyPicker = true;
      })

      Row() {
        Text(colorHex(this.keyColor))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .maxLines(1)
          .padding(4)
          .layoutWeight(1)
          .onClick(() => {
            this.editHex = true;
          })
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('copy'))
        .onClick(() => {
          pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
            colorHex(this.keyColor))).then(() => toasts.showToast({ message: tr('color_copied') }));
        })
        PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Circle })
          .width(40)
          .height(40)
          .iconSize(22)
          .iconColor(this.colors.onSurface)
          .backgroundColor(this.colors.surfaceContainerLow)
          .onClick((_e: ClickEvent, r: PasteButtonOnClickResult) => {
            if (r === PasteButtonOnClickResult.SUCCESS) {
              pasteboard.getSystemPasteboard().getData().then((d: pasteboard.PasteData) => {
                const c = parseHex((d.getRecordCount() > 0 ? (d.getPrimaryText() ?? '') : '').trim());
                if (c !== undefined) {
                  this.keyColor = c;
                  this.rebuildScheme();
                }
              });
            }
          })
      }
      .layoutWeight(1)
      .height(60)
      .margin({ left: 16 })
      .padding({ left: 8, right: 8 })
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)

      if (this.bitmap) {
        Image(this.bitmap)
          .width(56)
          .height(56)
          .objectFit(ImageFit.Cover)
          .borderRadius(4)
          .margin({ left: 16 })
      }
    }
    .width('100%')

    Column().height(16)
    Column({ space: 4 }) {
      ForEach(schemeRows(this.scheme), (row: SchemeCell[]) => {
        Row() {
          ForEach(row, (cell: SchemeCell) => {
            this.SchemeCellView(cell)
          }, (cell: SchemeCell) => `${cell.name}_${cell.color}`)
        }
        .width('100%')
        .height(88)
        .alignItems(VerticalAlign.Top)
      }, (row: SchemeCell[]) => row.map((c: SchemeCell) => c.name + c.color).join(','))
    }
    .width('100%')
    .borderRadius(16)
    .clip(true)

    Column().height(16)
    Row() {
      AppIcon({ name: 'Outlined.Cube', color: this.colors.onTertiary })
      Text(tr('copy_as_compose_code')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onTertiary)
        .margin({ left: 8 })
    }
    .height(40)
    .padding({ left: 24, right: 24 })
    .borderRadius(24)
    .backgroundColor(this.colors.tertiary)
    .onClick(() => this.copyComposeCode())

    Column().height(16)
    this.SwitchRow('Rounded.DarkMode', tr('dark_colors'), tr('dark_colors_sub'), () => this.dark,
      { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, () => {
        this.dark = !this.dark;
        this.rebuildScheme();
      })
    Column().height(4)
    this.SwitchRow('Rounded.InvertColors', tr('invert_colors'), tr('invert_colors_sub'), () => this.isInvert,
      { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 }, () => {
        this.isInvert = !this.isInvert;
        this.rebuildScheme();
      })
    Column().height(4)
    EnhancedSliderItem({
      value: this.contrastLevel,
      title: tr('contrast'),
      icon: 'Rounded.Contrast',
      min: -1,
      max: 1,
      steps: 198,
      decimals: 2,
      radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
      onValue: (v: number) => {
        this.contrastLevel = Math.round(v * 100) / 100;
      },
      onFinished: (v: number) => {
        this.contrastLevel = Math.round(v * 100) / 100;
        this.rebuildScheme();
      }
    })
    Column().height(4)
    Column() {
      Row() {
        IconBox({ name: 'Rounded.Swatch' })
        Text(tr('palette_style')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          .margin({ left: 16 })
      }
      .padding({ top: 16, left: 16 })

      Scroll() {
        Row({ space: 4 }) {
          ForEach(PALETTE_STYLES, (s: number) => {
            Text(paletteStyleTitle(s))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(s === this.style ? this.colors.onSecondary : this.colors.onSurface)
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor(s === this.style ? this.colors.secondary : this.colors.surfaceContainerHigh)
              .onClick(() => {
                this.style = s;
                this.rebuildScheme();
              })
          }, (s: number) => `${s}`)
        }
        .padding(8)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .margin({ top: 8 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  // PaletteColorNameField
  @Builder
  NameField(c: NamedColor, i: number) {
    Stack({ alignContent: Alignment.Start }) {
      TextArea({ text: c.name })
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.colors.onSurface)
        .backgroundColor(Color.Transparent)
        .maxLines(3)
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })
        .onFocus(() => {
          this.nameFocus = i;
        })
        .onBlur(() => {
          if (this.nameFocus === i) {
            this.nameFocus = -1;
          }
        })
        .onChange((v: string) => {
          if (v !== c.name) {
            c.name = v;
            this.palette = new NamedPalette(this.palette.name, this.palette.colors.slice(), this.palette.groups);
            this.syncChanges();
          }
        })
      if (c.name.length === 0) {
        Text(tr('color_name'))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.colors.outline)
          .margin({ left: 16 })
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 40 })
    .borderRadius(16)
    .border({
      width: this.nameFocus === i ? 2 : 1,
      color: this.nameFocus === i ? this.colors.primary : hexAlpha(this.colors.outline, 0.5)
    })
    .backgroundColor(this.colors.surfaceContainerHighest)
  }

  @Builder
  EditColorRow(c: NamedColor, i: number, n: number) {
    Row({ space: 8 }) {
      Row() {
        Column()
          .width(32)
          .height(32)
          .borderRadius(16)
          .backgroundColor(colorHex(c.color))
        Text(hex6(c.color))
          .fontSize(15)
          .fontColor(colorHex(c.color))
          .margin({ left: 8, right: 8 })
          .constraintSize({ minWidth: 70 })
      }
      .borderRadius(20)
      .backgroundColor(colorHex(blendArgb(c.color, luminance(c.color) < 0.3 ? 0xFFFFFFFF : 0xFF000000, 0.8)))
      .onClick(() => {
        this.pickerFor = i;
      })

      this.NameField(c, i)

      Button({ type: ButtonType.Normal }) {
        AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer, iconSize: 20 })
      }
      .width(28)
      .height(40)
      .borderRadius(14)
      .backgroundColor(hexAlpha(this.colors.errorContainer, 0.5))
      .accessibilityText(tr('delete'))
      .onClick(() => {
        const list = this.palette.colors.slice();
        list.splice(i, 1);
        this.palette = new NamedPalette(this.palette.name, list, this.palette.groups);
        this.syncChanges();
      })
    }
    .width('100%')
    .padding(8)
    .borderRadius(byIndex(i, n))
    .backgroundColor(this.colors.surface)
  }

  @Builder
  EditControls() {
    Column().height(16)
    // RoundedTextField(palette_name), disabled with an error text for formats without a palette name
    Column() {
      Row() {
        AppIcon({ name: 'Rounded.Swatch', color: this.format().withPaletteName ? this.colors.onSurfaceVariant :
        this.colors.error })
          .margin({ left: 12 })
        // OutlinedTextField label: the placeholder while empty and unfocused, floated above otherwise
        Stack({ alignContent: Alignment.TopStart }) {
          TextInput({ text: this.palette.name })
            .enabled(this.format().withPaletteName)
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding({ left: 12, right: 12, top: 22, bottom: 6 })
            .height(56)
            .onFocus(() => {
              this.nameFieldFocused = true;
            })
            .onBlur(() => {
              this.nameFieldFocused = false;
            })
            .onChange((v: string) => {
              if (v !== this.palette.name) {
                this.palette = new NamedPalette(v, this.palette.colors, this.palette.groups);
                this.syncChanges();
              }
            })
          Text(tr('palette_name'))
            .fontSize(this.palette.name.length === 0 && !this.nameFieldFocused ? 16 : 12)
            .fontColor(!this.format().withPaletteName ? this.colors.error :
              (this.nameFieldFocused ? this.colors.primary : this.colors.onSurfaceVariant))
            .margin({ left: 12, top: this.palette.name.length === 0 && !this.nameFieldFocused ? 17 : 6 })
            .hitTestBehavior(HitTestMode.None)
            .animation({ duration: motion(150) })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .borderRadius(16)
      .border({ width: 1, color: this.format().withPaletteName ? this.colors.outline : this.colors.error })
      .backgroundColor(this.colors.surfaceContainerHighest)
      .opacity(this.format().withPaletteName ? 1 : 0.6)

      if (!this.format().withPaletteName) {
        Text(tr('palette_name_not_supported', this.format().name.toUpperCase().replace(/_/g, ' ')))
          .fontSize(12)
          .fontColor(this.colors.error)
          .alignSelf(ItemAlign.Start)
          .margin({ left: 16, top: 4 })
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)

    Column().height(4)
    DataSelector({
      title: tr('palette_format'),
      icon: 'Rounded.File',
      entries: HELPER_FORMATS.map((f: PaletteFormat) => f.name.toUpperCase().replace(/_/g, ' ')),
      selected: HELPER_FORMATS.indexOf(this.format()),
      badge: `${HELPER_FORMATS.length}`,
      // DataSelector default spanCount = 3: the chevron expands the formats into 3 rows
      spanCount: 3,
      behaveAsContainer: true,
      radius: { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 },
      onSelect: (i: number) => {
        this.paletteFormat = HELPER_FORMATS[i];
      }
    })
    Column().height(12)
    if (this.canOpenPalettePdf) {
      Row() {
        Column() {
          Text(tr('palette_pdf')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('palette_pdf_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        AppIcon({ name: 'Outlined.GridOn', color: this.colors.onSurface }).margin({ left: 16 })
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
      .onClick(() => {
        this.openPalettePdf();
      })

      Column().height(12)
    }
    Column({ space: 4 }) {
      ForEach(this.palette.colors, (c: NamedColor, i: number) => {
        this.EditColorRow(c, i, this.palette.colors.length)
      }, (c: NamedColor, i: number) => `${i}_${c.color}_${this.palette.colors.length}`)
      // PreferenceItem(add_color)
      Row() {
        IconBox({ name: 'Rounded.Palette' })
        Column() {
          Text(tr('add_color')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('add_color_palette_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })

        AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSurface })
      }
      .width('100%')
      .padding(16)
      .margin({ top: 4 })
      .borderRadius(16)
      .backgroundColor(this.colors.surface)
      .onClick(() => {
        this.pickerFor = -1;
      })
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    Column().height(16)
  }

  @Builder
  PrefSheetContent() {
    Column() {
      this.Preferences(true)
    }
    .padding(12)
  }

  @Builder
  KeyPickerContent() {
    Column() {
      ColorSelectionPanel({
        value: this.keyColor,
        allowAlpha: false,
        onChange: (c: number) => {
          this.keyColor = c;
          this.rebuildScheme();
        }
      })
    }
    .padding({ left: 36, right: 36, top: 36, bottom: 24 })
  }

  @Builder
  NotPicked() {
    this.Preferences(false)
  }

  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showPickDialog = false;
          this.pickMain(mode);
        },
        onClose: () => {
          this.showPickDialog = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.bitmap, onClose: () => {
        this.showZoom = false;
      }
    })
  }

  @Builder
  IconBtn(icon: string, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  // BottomButtonsBlock: the secondary button is tertiary while the primary (save) one shows
  secondaryTertiary(): boolean {
    return this.paletteType === PT_EDIT && this.palette.isNotEmpty();
  }

  @Builder
  PickFab(extended: boolean) {
    Row() {
      AppIcon({
        name: this.paletteType === PT_EDIT ? 'Rounded.FileOpen' : 'Rounded.AddPhotoAlt',
        color: this.secondaryTertiary() ? this.colors.onTertiaryContainer : this.colors.onPrimaryContainer
      })
      if (extended) {
        Text(this.paletteType === PT_EDIT ? tr('pick_file') : tr('pick_image_alt'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onPrimaryContainer)
          .margin({ left: 16 })
      }
    }
    .height(extended ? 64 : 64)
    .width(extended ? undefined : 64)
    .justifyContent(FlexAlign.Center)
    .padding({ left: extended ? 20 : 0, right: extended ? 24 : 0 })
    .borderRadius(18)
    .backgroundColor(this.secondaryTertiary() ? this.colors.tertiaryContainer : this.colors.primaryContainer)
    .shadow(fabShadow())
    .accessibilityText(this.paletteType === PT_EDIT ? tr('pick_file') : tr('pick_image_alt'))
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        if (this.paletteType !== PT_EDIT) {
          this.showPickDialog = true;
        }
      }),
      TapGesture().onAction(() => {
        this.pickCurrent();
      })))
  }

  @Builder
  BottomBar() {
    if (!this.canShowScreenData() && !(this.paletteType === PT_EDIT)) {
      // BottomButtonsBlock(isNoData): the extended secondary button in a container
      Row() {
        this.PickFab(true)
      }
      .width('100%')
      .height(96 + (AppStorage.get<number>('navBarHeight') ?? 0))
      .justifyContent(FlexAlign.Center)
      .padding({ bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
      .backgroundColor(this.colors.surfaceContainer)
    } else if (this.paletteType === PT_EDIT && !this.palette.isNotEmpty()) {
      Row() {
        this.PickFab(true)
      }
      .width('100%')
      .height(96 + (AppStorage.get<number>('navBarHeight') ?? 0))
      .justifyContent(FlexAlign.Center)
      .padding({ bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
      .backgroundColor(this.colors.surfaceContainer)
    } else {
      Row() {
        if (this.bitmap !== undefined) {
          this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => {
            this.showZoom = true;
          })
          this.IconBtn('Outlined.Eyedropper', tr('pipette'), () => {
            this.showPipette = true;
          })
        }
        if (this.paletteType === PT_EDIT && this.palette.isNotEmpty()) {
          this.IconBtn('Outlined.Share', tr('share'), () => {
            this.sharePalette();
          })
        }
        Blank()
        this.PickFab(false)
        if (this.paletteType === PT_EDIT && this.palette.isNotEmpty()) {
          Row() {
            AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
          }
          .width(64)
          .height(64)
          .margin({ left: 8 })
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .backgroundColor(this.colors.primaryContainer)
          .shadow(fabShadow())
          .accessibilityText(tr('save'))
          .onClick(() => {
            this.savePalette();
          })
        }
      }
      .width('100%')
      .height(96 + (AppStorage.get<number>('navBarHeight') ?? 0))
      .padding({ left: 12, right: 16, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
      .backgroundColor(this.colors.surfaceContainer)
    }
  }

  // SimplePicture: the picture in container() with 4 dp padding
  @Builder
  PalettePreview() {
    if (this.bitmap) {
      Column() {
        Image(this.bitmap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .borderRadius(12)
      }
      .height('100%')
      .aspectRatio(this.aspect)
      .padding(4)
      .borderRadius(16)
      .backgroundColor(this.colors.surfaceContainerLow)
    }
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.title(),
          collapse: this.collapse,
          emoji: this.bitmap === undefined ? 'show' : '',
          onBack: () => this.onBack()
        })
        // AdaptiveLayoutScreen imagePreview: the sticky (lockable, resizable) image header in portrait
        if (this.canShowScreenData() && this.paletteType === PT_DEFAULT && this.bitmap && this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState, expanded: false }) {
            this.PalettePreview()
          }
        }
        Scroll(this.scroller) {
          Column() {
            if (!this.canShowScreenData()) {
              Column() {
                this.NotPicked()
              }
              .padding(12)
            } else {
              if (this.paletteType === PT_DEFAULT && this.bitmap && !this.headerState.isBlocked) {
                ImageStickyHeader({ state: this.headerState, expanded: false }) {
                  this.PalettePreview()
                }
              }
              Column() {
                if (this.paletteType === PT_DEFAULT) {
                  this.DefaultControls()
                } else if (this.paletteType === PT_MATERIAL_YOU) {
                  this.MaterialYouControls()
                } else {
                  this.EditControls()
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              .padding(20)
            }
          }
          .width('100%')
          .padding({ bottom: 24 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .onDidScroll(() => {
          this.collapse = Math.max(0, Math.min(88, this.scroller.currentOffset().yOffset));
        })

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
      .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

      if (this.loading || this.saving) {
        Stack() {
          LoadingProgress().width(56).height(56).color(this.colors.primary)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
      }
      if (this.showPrefSheet) {
        ModalSheet({
          titleIcon: 'Rounded.Palette',
          title: tr('palette'),
          confirmText: tr('close'),
          confirmPrimary: true,
          onConfirm: () => {
            this.showPrefSheet = false;
          },
          onDismiss: () => {
            this.showPrefSheet = false;
          },
          content: () => {
            this.PrefSheetContent()
          }
        })
      }
      if (this.copyTarget !== -1) {
        CopyColorDialog({
          color: this.copyTarget,
          name: this.copyName,
          onClose: () => {
            this.copyTarget = -1;
          }
        })
      }
      if (this.showPipette) {
        PickColorFromImageSheet({
          bitmap: this.bitmap,
          color: this.pipetteColor,
          onColorChange: (c: number) => {
            this.pipetteColor = c;
          },
          onDismiss: () => {
            this.showPipette = false;
          }
        })
      }
      if (this.showKeyPicker) {
        ModalSheet({
          titleIcon: 'Rounded.Palette',
          title: tr('color'),
          confirmText: tr('close'),
          onConfirm: () => {
            this.showKeyPicker = false;
          },
          onDismiss: () => {
            this.showKeyPicker = false;
          },
          content: () => {
            this.KeyPickerContent()
          }
        })
      }
      if (this.editHex) {
        HexEditDialog({
          initial: colorHex(this.keyColor),
          onApply: (c: number) => {
            this.keyColor = c;
            this.rebuildScheme();
          },
          onDismiss: () => {
            this.editHex = false;
          }
        })
      }
      if (this.pickerFor !== -2) {
        ColorPickerSheet({
          color: this.pickerFor >= 0 && this.pickerFor < this.palette.colors.length ?
          this.palette.colors[this.pickerFor].color : 0xFF000000,
          allowAlpha: false,
          onSelected: (c: number) => {
            const list = this.palette.colors.slice();
            if (this.pickerFor === -1) {
              list.push(new NamedColor(c, ''));
            } else if (this.pickerFor >= 0 && this.pickerFor < list.length) {
              list[this.pickerFor] = new NamedColor((c | 0xFF000000) >>> 0, list[this.pickerFor].name);
            }
            this.palette = new NamedPalette(this.palette.name, list, this.palette.groups);
            this.syncChanges();
          },
          onDismiss: () => {
            this.pickerFor = -2;
          }
        })
      }
      if (this.showExit) {
        AlertOverlay({
          icon: 'Outlined.Save',
          title: tr('image_not_saved'),
          text: tr('image_not_saved_sub'),
          confirmText: tr('exit'),
          dismissText: tr('stay'),
          onConfirm: () => {
            this.showExit = false;
            if (this.paletteType >= 0) {
              this.setUri('');
            } else {
              AppNav.forceBack();
            }
          },
          onDismissButton: () => {
            this.showExit = false;
          },
          onDismiss: () => {
            this.showExit = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}

function fileUriOf(path: string): string {
  return fileUri.getUriFromPath(path);
}
