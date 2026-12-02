// Ports of feature/pdf-tools presentation: crop (CropPdfToolContent + CropPreview + CropPdfToolComponent).
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme, hexAlpha } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { AppIcon } from '../../components/AppIcon';
import { EnhancedRangeSliderItem } from '../../components/EnhancedRangeSlider';
import { QualitySelector } from '../../components/PresetSelector';
import { EnhancedSliderItem } from '../../components/EnhancedSliderItem';
import { DataSelector } from '../../components/DataSelector';
import { ButtonGroup } from '../../components/ButtonGroup';
import {
  ANNOTATION_KEYS, convertToZip, CropFractions, cropPdf, extractImagesFromPdf, PAGE_SIZES, PageSizeInfo,
  RESIZE_FIT, resizePdfPages, ORIENT_ORIGINAL, PAGES_PER_SHEET, printPdf, PrintParams, flattenPdf, openDocument, removeAnnotations,
  renderPage,
  transformPdfImages, extractPagesFromPdf, pdfTextFile
} from '../../common/PdfOps';
import { AppNav } from '../../common/Nav';
import { showFailureToast } from '../../common/Toast';
import { IconBox } from '../../components/IconBox';
import { containerBorder, motion } from '../../common/Container';
import { LengthMetrics } from '@kit.ArkUI';
import { PdfPreviewItem, PdfScaffold } from './PdfScaffold';
import { CropFrameBorder, PageSelectionItem, PageSwitcher } from './PdfWidgets';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';

// Spacer(8.dp) where the controls column already puts 8 vp between items -> 16 in all
@Builder
function Gap() {
  Column().width('100%').height(0)
}

// InfoContainer: Outlined.Info + 12 sp semi-bold centred text, onSecondaryContainer 50 % on secondaryContainer 20 %
@Builder
export function InfoContainer(text: string, colors: ColorScheme) {
  Row() {
    AppIcon({ name: 'Outlined.Info', color: hexAlpha(colors.onSecondaryContainer, 0.5) })
      .margin({ right: 8 })
    Text(text)
      .fontSize(12)
      .lineHeight(14)
      .fontWeight(600)
      .textAlign(TextAlign.Center)
      .fontColor(hexAlpha(colors.onSecondaryContainer, 0.5))
      .flexShrink(1)
  }
  .width('100%')
  .padding(12)
  .justifyContent(FlexAlign.Center)
  .borderRadius(16)
  .backgroundColor(hexAlpha(colors.secondaryContainer, 0.2))
}

// ------------------------------------------------------------------------------------------- Compress / Grayscale /
// Flatten: CompressPdfToolContent, GrayscalePdfToolContent, FlattenPdfToolContent - the picked PDF (PdfPreviewItem),
// then a JPG QualitySelector (compress 80 %, flatten 85 %) or the grayscale info

export const MODE_COMPRESS = 'compressed';
export const MODE_GRAYSCALE = 'grayscale';
export const MODE_FLATTEN = 'flattened';
// ExtractImagesPdfToolContent: the picked PDF + extract_images_info; the result is a ZIP
export const MODE_EXTRACT = 'extracted';

@ComponentV2
export struct SimplePdfTool {
  @Param initialUris: string[] = [];
  @Param mode: string = MODE_COMPRESS;
  @Local input: PdfInput = new PdfInput();
  @Local quality: number = 80;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.quality = this.mode === MODE_FLATTEN ? 85 : 80;
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  title(): string {
    return this.mode === MODE_COMPRESS ? tr('compress_pdf') :
      (this.mode === MODE_FLATTEN ? tr('flatten_pdf') : (this.mode === MODE_EXTRACT ? tr('extract_images') :
      tr('grayscale')));
  }

  // compressPdf: images again as JPEG at the quality; convertToGrayscale: images desaturated, quality 0.8;
  // flattenPdf: every page drawn at 72 + 228 * quality dpi into a page of its size
  async produce(): Promise<string[]> {
    const q = this.quality / 100;
    if (this.mode === MODE_EXTRACT) {
      const zip = await extractImagesFromPdf(this.input.uri);
      if (zip === undefined) {
        throw new Error(tr('pdf_no_embedded'));
      }
      return [zip];
    }
    if (this.mode === MODE_FLATTEN) {
      return [await flattenPdf(this.input.uri, q)];
    }
    return [await transformPdfImages(this.input.uri, this.mode === MODE_GRAYSCALE ? 0.8 : q,
      this.mode === MODE_GRAYSCALE, this.mode)];
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Gap()
    if (this.mode === MODE_GRAYSCALE) {
      InfoContainer(tr('grayscale_info'), this.colors)
    } else if (this.mode === MODE_EXTRACT) {
      InfoContainer(tr('extract_images_info'), this.colors)
    } else {
      QualitySelector({
        value: this.quality,
        onValueChange: (v: number) => {
          this.quality = Math.round(v);
        }
      })
    }
  }

  build() {
    PdfScaffold({
      title: this.title(),
      noDataIcon: this.mode === MODE_COMPRESS ? 'TwoTone.Bolt' : (this.mode === MODE_FLATTEN ? 'TwoTone.Panorama' :
        (this.mode === MODE_EXTRACT ? 'TwoTone.Unarchive' : 'TwoTone.FilterBAndW')),
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      outputKind: this.mode === MODE_EXTRACT ? 'file' : 'pdf',
      outputMime: this.mode === MODE_EXTRACT ? 'application/zip' : 'application/pdf',
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Resize pages
// ResizePdfPagesToolContent: the picked PDF, a Page Size DataSelector (3 rows, Receipt) and the Scale Mode group

@ComponentV2
export struct ResizePagesTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local sizeIndex: number = PAGE_SIZES.findIndex((p: PageSizeInfo) => p.name === 'A4');
  @Local mode: number = RESIZE_FIT;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Column() {
      DataSelector({
        title: tr('page_size'),
        icon: 'Outlined.Receipt',
        entries: PAGE_SIZES.map((p: PageSizeInfo) => p.name),
        selected: this.sizeIndex,
        spanCount: 3,
        onSelect: (i: number) => {
          this.input.changed = true;
          this.sizeIndex = i;
        }
      })
    }
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ top: 4 })

    Column() {
      ButtonGroup({
        title: tr('scale_mode'),
        entries: [tr('fit'), tr('fill'), tr('stretch')],
        selected: this.mode,
        onSelect: (i: number) => {
          this.input.changed = true;
          this.mode = i;
        }
      })
    }
    .width('100%')
    .padding({ left: 3, right: 2 })
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  build() {
    PdfScaffold({
      title: tr('resize_pdf_pages'),
      noDataIcon: 'TwoTone.ImageResize',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: async () => [resizePdfPages(this.input.uri, PAGE_SIZES[this.sizeIndex], this.mode)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Print
// PrintPdfToolContent: the picked PDF, JPG quality (85 %), pages per sheet (only the allowed values), page size
// (Auto + PageSize.entries, expanded), orientation and margin

@ComponentV2
export struct PrintPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local quality: number = 85;
  @Local perIndex: number = 0;
  // 0 = Auto, else PAGE_SIZES[i - 1]
  @Local sizeIndex: number = 0;
  @Local orientation: number = ORIENT_ORIGINAL;
  @Local marginPct: number = 0;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  changed(): void {
    this.input.changed = true;
  }

  async produce(): Promise<string[]> {
    const p = new PrintParams();
    p.quality = this.quality / 100;
    p.pagesPerSheet = PAGES_PER_SHEET[this.perIndex];
    p.pageSize = this.sizeIndex === 0 ? undefined : PAGE_SIZES[this.sizeIndex - 1];
    p.orientation = this.orientation;
    p.marginPercent = this.marginPct;
    return [await printPdf(this.input.uri, p)];
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Gap()
    QualitySelector({
      value: this.quality,
      onValueChange: (v: number) => {
        this.changed();
        this.quality = Math.round(v);
      }
    })
    // OnlyAllowedSliderItem(pages_per_sheet, ViewWeek): the slider moves over the allowed values
    EnhancedSliderItem({
      value: this.perIndex,
      title: tr('pages_per_sheet'),
      icon: 'Outlined.ViewWeek',
      min: 0,
      max: PAGES_PER_SHEET.length - 1,
      steps: PAGES_PER_SHEET.length - 2,
      decimals: 0,
      canInputValue: false,
      customText: `${PAGES_PER_SHEET[this.perIndex]}`,
      onValue: (v: number) => {
        const i = Math.max(0, Math.min(PAGES_PER_SHEET.length - 1, Math.round(v)));
        if (i !== this.perIndex) {
          this.changed();
          this.perIndex = i;
        }
      }
    })
    Column() {
      DataSelector({
        title: tr('page_size'),
        icon: 'Outlined.Receipt',
        entries: [tr('auto')].concat(PAGE_SIZES.map((p: PageSizeInfo) => p.name)),
        selected: this.sizeIndex,
        spanCount: 3,
        initialExpanded: true,
        onSelect: (i: number) => {
          this.changed();
          this.sizeIndex = i;
        }
      })
    }
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    Column() {
      ButtonGroup({
        title: tr('orientation'),
        entries: [tr('original'), tr('vertical'), tr('horizontal')],
        selected: this.orientation,
        onSelect: (i: number) => {
          this.changed();
          this.orientation = i;
        }
      })
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    EnhancedSliderItem({
      value: this.marginPct,
      title: tr('margin'),
      min: 0,
      max: 50,
      decimals: 0,
      valueSuffix: '%',
      onValue: (v: number) => {
        this.changed();
        this.marginPct = Math.round(v);
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('print_pdf'),
      noDataIcon: 'TwoTone.Print',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Zip PDF
// ZipConvertPdfToolContent: the picked PDF + an Interval slider (1..page count); the result is a ZIP

// ------------------------------------------------------------------------------------------- PDF to Text (OCR)
// OCRPdfToolContent: the picked PDF, then PreferenceItem(deep_ocr, deep_ocr_sub, FilePresent) which renders the
// pages (72 dpi PNGs) and opens Recognize Text in Write To File mode with them; save/share = the PDF's text layer
// as "<name>_extracted.txt"

@ComponentV2
export struct OcrPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local working: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  async deepOcr(): Promise<void> {
    if (this.working) {
      return;
    }
    this.working = true;
    try {
      const pages = await extractPagesFromPdf(this.input.uri);
      AppNav.openOcrWriteToFile(pages);
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
      this.input.set('', false);
    }
    this.working = false;
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Gap()
    Row() {
      IconBox({ name: 'Outlined.FilePresent' })
      Column() {
        Text(tr('deep_ocr')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr('deep_ocr_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 16 })

      if (this.working) {
        LoadingProgress().width(24).height(24).color(this.colors.primary)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(() => {
      this.deepOcr();
    })
  }

  build() {
    PdfScaffold({
      title: tr('pdf_to_text'),
      noDataIcon: 'TwoTone.FindInPage',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      outputKind: 'file',
      outputMime: 'text/plain',
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: async () => [pdfTextFile(this.input.uri)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

@ComponentV2
export struct ZipPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local interval: number = 1;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Gap()
    EnhancedSliderItem({
      value: this.interval,
      title: tr('interval'),
      min: 1,
      max: Math.max(1, this.input.pageCount),
      decimals: 0,
      onValue: (v: number) => {
        this.input.changed = true;
        this.interval = Math.round(v);
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('zip_pdf'),
      noDataIcon: 'TwoTone.FolderZip',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      outputKind: 'file',
      outputMime: 'application/zip',
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: async () => [await convertToZip(this.input.uri, this.interval)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Remove annotations
// RemoveAnnotationsPdfToolContent + RemoveAnnotationsPreview + PdfAnnotationTypeSelector

@ComponentV2
export struct RemoveAnnotationsTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local pages: number[] | undefined = undefined;
  // setOf(Link)
  @Local types: number[] = [0];
  @Local page: number = 0;
  @Local pageImage: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, false);
    this.pages = this.input.pageCount > 0 ?
      Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i) : undefined;
    this.page = 0;
    this.loadPage();
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  loadPage(): void {
    this.pageImage = undefined;
    if (this.input.uri.length === 0 || this.input.pageCount === 0) {
      return;
    }
    try {
      const doc = openDocument(this.input.uri);
      const pm = renderPage(doc, Math.min(this.page, this.input.pageCount - 1), 1200);
      doc.releaseDocument();
      const s = pm.getImageInfoSync().size;
      this.aspect = s.height > 0 ? s.width / s.height : 1;
      this.pageImage = pm;
    } catch (e) {
    }
  }

  async produce(): Promise<string[]> {
    return [removeAnnotations(this.input.uri, this.pages, this.types)];
  }

  pictureW(): number {
    const w = Math.max(1, this.boxW - 8);
    const h = Math.max(1, this.boxH - 8 - (this.input.pageCount > 1 ? 22 : 0));
    return Math.min(w, h * this.aspect);
  }

  @Builder
  Preview() {
    Column() {
      PageSwitcher({
        page: this.page,
        pageCount: this.input.pageCount,
        activePages: this.pages,
        onPage: (p: number) => {
          this.page = p;
          this.loadPage();
        }
      }) {
        Column() {
          Stack() {
            if (this.pageImage !== undefined) {
              Image(this.pageImage).width('100%').height('100%').objectFit(ImageFit.Fill)
            }
          }
          .width(this.pictureW())
          .height(this.pictureW() / this.aspect)
          .borderRadius(12)
          .clip(true)
        }
        .padding(4)
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainerLow)
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onAreaChange((_o: Area, n: Area) => {
      this.boxW = Number(n.width);
      this.boxH = Number(n.height);
    })
  }

  @Builder
  TypeSelector() {
    Column({ space: 4 }) {
      Text(tr('annotations'))
        .width('100%')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .textAlign(TextAlign.Center)
        .margin({ top: 4 })
        .padding({ bottom: 4 })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, space: { main: LengthMetrics.vp(8),
        cross: LengthMetrics.vp(8) } }) {
        ForEach(ANNOTATION_KEYS, (k: string, i: number) => {
          Text(tr(k))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .fontColor(this.types.indexOf(i) >= 0 ? this.colors.onPrimary : this.colors.onSurface)
            .height(36)
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .backgroundColor(this.types.indexOf(i) >= 0 ? this.colors.primary : this.colors.surfaceContainerHigh)
            .onClick(() => {
              this.input.changed = true;
              this.types = this.types.indexOf(i) >= 0 ? this.types.filter((t: number) => t !== i) :
              this.types.concat([i]);
            })
        }, (k: string, i: number) => `${k}-${this.types.indexOf(i) >= 0}`)
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 12, bottom: 12 })
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surface)
      .margin({ bottom: 4 })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Controls() {
    PageSelectionItem({
      value: this.pages,
      pageCount: this.input.pageCount,
      onValueChange: (p: number[]) => {
        this.input.changed = true;
        this.pages = p;
      }
    })
    Gap()
    this.TypeSelector()
  }

  build() {
    PdfScaffold({
      title: tr('remove_annotations'),
      noDataIcon: 'TwoTone.BubbleDelete',
      canShowScreenData: this.input.uri.length > 0,
      canSave: this.types.length > 0,
      haveChanges: this.input.changed,
      stickyPreview: true,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => {
        this.input.retry(false);
        this.pages = this.input.pageCount > 0 ?
          Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i) : undefined;
        this.loadPage();
      },
      produce: () => this.produce(),
      preview: () => {
        this.Preview()
      },
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Crop

@ComponentV2
export struct CropPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  // PdfCropParams: pages null until the page count is known (then all of them), rect 0.1 .. 0.9
  @Local pages: number[] | undefined = undefined;
  @Local left: number = 0.1;
  @Local top: number = 0.1;
  @Local right: number = 0.9;
  @Local bottom: number = 0.9;
  @Local page: number = 0;
  @Local pageImage: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, false);
    this.pages = this.input.pageCount > 0 ?
      Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i) : undefined;
    this.page = 0;
    this.loadPage();
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  // PdfImageRequest(uri, page): the page picture, its aspect ratio sizes the preview
  loadPage(): void {
    this.pageImage = undefined;
    if (this.input.uri.length === 0 || this.input.pageCount === 0) {
      return;
    }
    try {
      const doc = openDocument(this.input.uri);
      const pm = renderPage(doc, Math.min(this.page, this.input.pageCount - 1), 1200);
      doc.releaseDocument();
      const s = pm.getImageInfoSync().size;
      this.aspect = s.height > 0 ? s.width / s.height : 1;
      this.pageImage = pm;
    } catch (e) {
    }
  }

  rect(): CropFractions {
    const r = new CropFractions();
    r.left = this.left;
    r.top = this.top;
    r.right = this.right;
    r.bottom = this.bottom;
    return r;
  }

  isEmptyRect(): boolean {
    return this.right - this.left <= 0 || this.bottom - this.top <= 0;
  }

  async produce(): Promise<string[]> {
    return [cropPdf(this.input.uri, this.pages, this.rect())];
  }

  // the picture fitted into the room the sticky header leaves (container padding 4, the badge below)
  pictureW(): number {
    const w = Math.max(1, this.boxW - 8);
    const h = Math.max(1, this.boxH - 8 - (this.input.pageCount > 1 ? 22 : 0));
    return Math.min(w, h * this.aspect);
  }

  pictureH(): number {
    return this.pictureW() / this.aspect;
  }

  @Builder
  Picture() {
    Column() {
      Stack() {
        if (this.pageImage !== undefined) {
          Image(this.pageImage)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
        }
        if (this.pages === undefined || this.pages.indexOf(this.page) >= 0) {
          CropFrameBorder({ left: this.left, top: this.top, right: this.right, bottom: this.bottom })
        }
      }
      .width(this.pictureW())
      .height(this.pictureH())
      .borderRadius(8)
      .clip(true)
    }
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
    .animation({ duration: motion(250), curve: Curve.EaseOut })
  }

  @Builder
  Preview() {
    Column() {
      PageSwitcher({
        page: this.page,
        pageCount: this.input.pageCount,
        activePages: this.pages,
        onPage: (p: number) => {
          this.page = p;
          this.loadPage();
        }
      }) {
        this.Picture()
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onAreaChange((_o: Area, n: Area) => {
      this.boxW = Number(n.width);
      this.boxH = Number(n.height);
    })
  }

  @Builder
  Controls() {
    PageSelectionItem({
      value: this.pages,
      pageCount: this.input.pageCount,
      onValueChange: (p: number[]) => {
        this.pages = p;
      }
    })
    Gap()
    EnhancedRangeSliderItem({
      start: this.left,
      end: this.right,
      title: tr('vertical_pivot_line'),
      icon: 'Rounded.BorderVertical',
      decimals: 3,
      onRange: (s: number, e: number) => {
        this.left = Math.round(s * 1000) / 1000;
        this.right = Math.round(e * 1000) / 1000;
      }
    })
    EnhancedRangeSliderItem({
      start: this.top,
      end: this.bottom,
      title: tr('horizontal_pivot_line'),
      icon: 'Rounded.BorderHorizontal',
      decimals: 3,
      onRange: (s: number, e: number) => {
        this.top = Math.round(s * 1000) / 1000;
        this.bottom = Math.round(e * 1000) / 1000;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('crop_pdf'),
      noDataIcon: 'TwoTone.CropSmall',
      canShowScreenData: this.input.uri.length > 0,
      canSave: !this.isEmptyRect(),
      haveChanges: this.input.changed,
      stickyPreview: true,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => {
        this.input.retry(false);
        this.pages = this.input.pageCount > 0 ?
          Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i) : undefined;
        this.loadPage();
      },
      produce: () => this.produce(),
      preview: () => {
        this.Preview()
      },
      controls: () => {
        this.Controls()
      }
    })
  }
}
