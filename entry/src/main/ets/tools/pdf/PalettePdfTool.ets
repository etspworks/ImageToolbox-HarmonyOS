// Palette PDF (79): PalettePdfToolContent, PalettePdfControls and PalettePdfToolComponent of feature/palette-pdf.
// Opened from Palette Tools with [imageUri] or ['palette-file:FORMAT', paletteUri].
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import { containerBorder } from '../../common/Container';
import { AppSwitch } from '../../components/AppSwitch';
import { IconBox } from '../../components/IconBox';
import { EnhancedSliderItem } from '../../components/EnhancedSliderItem';
import { loadImage } from '../../common/ImageCore';
import { pickImages } from '../../common/Picker';
import { showFailureToast } from '../../common/Toast';
import { displayName } from '../../common/PdfOps';
import {
  detectSourceType, exportPalettePdf, PalettePdfParams, SOURCE_IMAGE, SOURCE_PALETTE_FILE
} from '../../common/palette/PalettePdf';
import { PdfScaffold } from './PdfScaffold';

function timestamp(): string {
  const d = new Date();
  const p = (n: number) => `${n}`.padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}-` +
    `${p(d.getSeconds())}`;
}

const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };

@ComponentV2
export struct PalettePdfTool {
  @Param initialUris: string[] = [];
  @Local sourceUri: string = '';
  // -1 = none, SOURCE_IMAGE, SOURCE_PALETTE_FILE
  @Local sourceType: number = -1;
  @Local params: PalettePdfParams = new PalettePdfParams();
  @Local preview: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local loading: boolean = false;
  private sourceFormat: string | undefined = undefined;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    const a = this.initialUris;
    if (a.length >= 2 && a[0].startsWith('palette-file:')) {
      this.sourceFormat = a[0].substring('palette-file:'.length);
      this.sourceUri = a[1];
      this.sourceType = SOURCE_PALETTE_FILE;
      const p = new PalettePdfParams();
      p.includeSourceImage = false;
      this.params = p;
    } else if (a.length >= 1) {
      // Screen.PalettePdfTool(uri, isPaletteFile = false)
      this.applySource(a[0], SOURCE_IMAGE);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  hasSource(): boolean {
    return this.sourceUri.length > 0 && this.sourceType >= 0;
  }

  hasSourceImage(): boolean {
    return this.sourceType === SOURCE_IMAGE;
  }

  // applySource: the type's defaults for the image and file name switches
  applySource(uri: string, type: number): void {
    this.sourceUri = uri;
    this.sourceType = type;
    this.sourceFormat = undefined;
    const p = this.params.copy();
    p.includeSourceImage = type === SOURCE_IMAGE;
    p.showSourceFilename = type === SOURCE_PALETTE_FILE;
    this.params = p;
    this.preview = undefined;
    if (type === SOURCE_IMAGE) {
      loadImage(uri).then((li) => {
        this.preview = li.pixelMap;
        this.aspect = li.width / Math.max(1, li.height);
      }).catch(() => {
      });
    }
  }

  async updateSourceUri(uri: string): Promise<void> {
    this.loading = true;
    const t = await detectSourceType(uri);
    this.loading = false;
    if (t !== undefined) {
      this.applySource(uri, t);
    } else {
      showFailureToast(tr('file_is_corrupted_or_unsupported'));
    }
  }

  async pickFile(): Promise<string | undefined> {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    try {
      const r = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      return r.length > 0 ? r[0] : undefined;
    } catch (e) {
      return undefined;
    }
  }

  async pick(): Promise<void> {
    if (this.sourceType === SOURCE_IMAGE) {
      const r = await pickImages(1);
      if (r.length > 0) {
        this.applySource(r[0], SOURCE_IMAGE);
      }
    } else if (this.sourceType === SOURCE_PALETTE_FILE) {
      const u = await this.pickFile();
      if (u !== undefined) {
        this.applySource(u, SOURCE_PALETTE_FILE);
      }
    } else {
      const u = await this.pickFile();
      if (u !== undefined) {
        this.updateSourceUri(u);
      }
    }
  }

  // outputFilename: "<name>.pdf" for palette files, "<name>_<timestamp>.pdf" for images
  outputFilename(): string {
    const n = displayName(this.sourceUri);
    let base = n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n;
    if (base.trim().length === 0) {
      base = 'Palette';
    }
    return this.sourceType === SOURCE_PALETTE_FILE ? `${base}.pdf` : `${base}_${timestamp()}.pdf`;
  }

  async produce(): Promise<string[]> {
    return [await exportPalettePdf(this.sourceUri, this.sourceType, this.sourceFormat, this.params,
      this.outputFilename())];
  }

  update(f: (p: PalettePdfParams) => void): void {
    const p = this.params.copy();
    f(p);
    this.params = p;
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, checked: () => boolean, radius: BorderRadiuses,
    toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        if (sub.length > 0) {
          Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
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
  Controls() {
    if (this.hasSourceImage()) {
      if (this.preview) {
        Row() {
          Image(this.preview)
            .height(240)
            .aspectRatio(this.aspect)
            .objectFit(ImageFit.Fill)
            .borderRadius(12)
        }
        .padding(4)
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainerLow)
        .margin({ bottom: 12 })
      }
      EnhancedSliderItem({
        value: this.params.maximumColorCount,
        title: tr('max_colors_count'),
        icon: 'Rounded.Palette',
        min: 4,
        max: 64,
        steps: 59,
        decimals: 0,
        onValue: (v: number) => this.update((p: PalettePdfParams) => p.maximumColorCount = Math.round(v))
      })
    } else {
      Row() {
        IconBox({ name: 'Rounded.FileOpen' })
        Column() {
          Text(displayName(this.sourceUri)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('palette_pdf_selected_file')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
    }
    Column({ space: 4 }) {
      EnhancedSliderItem({
        value: this.params.columns,
        title: tr('columns_count'),
        icon: 'Rounded.ViewColumn',
        min: 1,
        max: 6,
        steps: 4,
        decimals: 0,
        radius: R_TOP,
        onValue: (v: number) => this.update((p: PalettePdfParams) => p.columns = Math.round(v))
      })
      EnhancedSliderItem({
        value: this.params.margin,
        title: tr('palette_pdf_page_margin'),
        icon: 'Rounded.Stream',
        min: 0,
        max: 72,
        decimals: 0,
        valueSuffix: ' pt',
        radius: R_CENTER,
        onValue: (v: number) => this.update((p: PalettePdfParams) => p.margin = v)
      })
      EnhancedSliderItem({
        value: this.params.spacing,
        title: tr('palette_pdf_color_spacing'),
        icon: 'Rounded.FormatLineSpacing',
        min: 0,
        max: 36,
        decimals: 0,
        valueSuffix: ' pt',
        radius: R_BOTTOM,
        onValue: (v: number) => this.update((p: PalettePdfParams) => p.spacing = v)
      })
    }
    .width('100%')

    Column({ space: 4 }) {
      if (this.hasSourceImage()) {
        this.SwitchRow('Rounded.Image', tr('palette_pdf_include_image'), tr('palette_pdf_include_image_sub'),
          () => this.params.includeSourceImage, R_TOP,
          () => this.update((p: PalettePdfParams) => p.includeSourceImage = !p.includeSourceImage))
      }
      this.SwitchRow('Rounded.FileOpen', tr('palette_pdf_show_filename'), tr('palette_pdf_show_filename_sub'),
        () => this.params.showSourceFilename, this.hasSourceImage() ? R_CENTER : R_TOP,
        () => this.update((p: PalettePdfParams) => p.showSourceFilename = !p.showSourceFilename))
      if (!this.hasSourceImage()) {
        this.SwitchRow('Rounded.Palette', tr('palette_pdf_show_palette_name'), tr('palette_pdf_show_palette_name_sub'),
          () => this.params.showPaletteName, R_CENTER,
          () => this.update((p: PalettePdfParams) => p.showPaletteName = !p.showPaletteName))
      }
      this.SwitchRow('Rounded.TextFields', tr('palette_pdf_show_names'), '', () => this.params.showColorNames,
        R_CENTER, () => this.update((p: PalettePdfParams) => p.showColorNames = !p.showColorNames))
      this.SwitchRow('Rounded.HashTag', tr('palette_pdf_show_hex'), '', () => this.params.showHexValues,
        R_BOTTOM, () => this.update((p: PalettePdfParams) => p.showHexValues = !p.showHexValues))
    }
    .width('100%')
  }

  build() {
    Stack() {
      PdfScaffold({
        title: tr('palette_pdf'),
        noDataIcon: 'TwoTone.GridOn',
        canShowScreenData: this.hasSource(),
        haveChanges: false,
        secondaryIcon: this.hasSourceImage() ? 'Rounded.AddPhotoAlt' : 'Rounded.FileOpen',
        secondaryText: this.hasSourceImage() ? tr('pick_image_alt') : tr('pick_file'),
        onPick: () => {
          this.pick();
        },
        targetName: () => this.outputFilename(),
        produce: () => this.produce(),
        controls: () => {
          this.Controls()
        }
      })
      if (this.loading) {
        Stack() {
          LoadingProgress().width(56).height(56).color(this.colors.primary)
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
      }
    }
    .width('100%')
    .height('100%')
  }
}
