// Images to PDF (65) and PDF to Images (66): feature/pdf-tools presentation/images_to_pdf and extract_pages.
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { AppIcon } from '../../components/AppIcon';
import { AppSwitch } from '../../components/AppSwitch';
import { IconBox } from '../../components/IconBox';
import { containerBorder } from '../../common/Container';
import { ImageReorderCarousel } from '../../components/ImageReorderCarousel';
import { PresetSelector, QualitySelector } from '../../components/PresetSelector';
import { FormatSelector } from '../../components/FormatSelector';
import { pickImages } from '../../common/Picker';
import { encodeFormat, FORMATS, ImageFormatInfo, loadImage } from '../../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../../common/Filename';
import { resampleTo } from '../../common/Resample';
import {
  openDocument, outPath, pdfFromPixelMaps, renderPageScaled, tempName, writeBytes
} from '../../common/PdfOps';
import { PdfPreviewItem, PdfScaffold } from './PdfScaffold';
import { PageSelectionItem, PdfPagesSelection, toggleIn } from './PdfWidgets';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';

// ScaleSmallImagesToLargeToggle: PreferenceRowSwitch (LinearScale icon, title, subtitle) in a container
// (a component, not a @Builder: builder parameters are copies and the switch would not follow the state)
@ComponentV2
struct ScaleSmallToggle {
  @Param checked: boolean = false;
  @Event onToggle: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      IconBox({ name: 'Rounded.LinearScale' })
      Column() {
        Text(tr('scale_small_images_to_large'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Text(tr('scale_small_images_to_large_sub'))
          .fontSize(12)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: this.checked, interactive: true, onChange: () => this.onToggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(() => this.onToggle())
  }
}

// Spacer(8.dp) in the controls column (whose items are already 8 apart)
@Builder
function Gap() {
  Column().width('100%').height(0)
}

// ------------------------------------------------------------------------------------------- Images to PDF

@ComponentV2
export struct ImagesToPdfTool {
  @Param initialUris: string[] = [];
  @Local uris: string[] = [];
  @Local preset: number = 100;
  @Local quality: number = 85;
  @Local scaleSmall: boolean = false;
  @Local changed: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.uris = this.initialUris.slice();
      this.changed = true;
    }
  }

  setUris(list: string[]): void {
    this.uris = list;
    this.changed = list.length > 0;
  }

  async pick(): Promise<void> {
    const r = await pickImages(500);
    if (r.length > 0) {
      this.setUris(r);
    }
  }

  // addUris: the new images after the current ones, without repeats
  async add(): Promise<void> {
    const r = await pickImages(500);
    if (r.length > 0) {
      const all = this.uris.concat(r);
      this.setUris(all.filter((u: string, i: number) => all.indexOf(u) === i));
    }
  }

  // prepareImagesForPdf + createPdfFromPreparedImages: each image scaled by the preset, the narrower ones
  // widened to the widest when scaleSmallImagesToLarge; one page per image, the page size = the image size
  async produce(): Promise<string[]> {
    const k = this.preset / 100;
    const mode = appSettings.getNum('IMAGE_SCALE_MODE', 0);
    const space = appSettings.getNum('IMAGE_SCALE_COLOR_SPACE', 0);
    const images: image.PixelMap[] = [];
    for (const u of this.uris) {
      try {
        const li = await loadImage(u);
        const w = Math.max(1, Math.round(li.width * k));
        const h = Math.max(1, Math.round(li.height * k));
        images.push(await resampleTo(li.pixelMap!, w, h, mode, space));
      } catch (e) {
        // getImage(...) == null: skipped
      }
    }
    if (images.length === 0) {
      throw new Error('No PDF created');
    }
    let maxWidth = 0;
    for (const im of images) {
      maxWidth = Math.max(maxWidth, im.getImageInfoSync().size.width);
    }
    const pages: image.PixelMap[] = [];
    const sizes: number[][] = [];
    for (const im of images) {
      const s = im.getImageInfoSync().size;
      if (this.scaleSmall && s.width !== maxWidth) {
        const h = Math.max(1, Math.floor(maxWidth / (s.width / s.height)));
        pages.push(await resampleTo(im, maxWidth, h, 1, 0));
        sizes.push([maxWidth, h]);
      } else {
        pages.push(im);
        sizes.push([s.width, s.height]);
      }
    }
    return [await pdfFromPixelMaps(tempName(''), pages, sizes, this.quality)];
  }

  @Builder
  Controls() {
    ImageReorderCarousel({
      uris: this.uris,
      onReorder: (list: string[]) => this.setUris(list),
      onAdd: () => {
        this.add();
      },
      onRemoveAt: (i: number) => {
        const list = this.uris.slice();
        list.splice(i, 1);
        this.uris = list;
        this.changed = true;
      }
    })
    Gap()
    PresetSelector({
      value: this.preset,
      onValueChange: (v: number) => {
        this.preset = v;
        this.changed = true;
      }
    })
    QualitySelector({
      value: this.quality,
      onValueChange: (v: number) => {
        this.quality = v;
        this.changed = true;
      }
    })
    ScaleSmallToggle({
      checked: this.scaleSmall,
      onToggle: () => {
        this.scaleSmall = !this.scaleSmall;
        this.changed = true;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('images_to_pdf'),
      noDataIcon: 'TwoTone.Scanner',
      noDataText: tr('pick_image'),
      secondaryIcon: 'Rounded.AddPhotoAlt',
      secondaryText: tr('pick_image_alt'),
      canShowScreenData: this.uris.length > 0,
      haveChanges: this.changed,
      onSaved: () => {
        this.changed = false;
      },
      onPick: () => {
        this.pick();
      },
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- PDF to Images

@ComponentV2
export struct PdfToImagesTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local pages: number[] | undefined = undefined;
  @Local preset: number = 100;
  @Local quality: number = 100;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local done: number = 0;
  @Local total: number = 0;
  colors: ColorScheme = appSettings.colors;
  private cancelled: boolean = false;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, true);
    this.pages = undefined;
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  // selectPreset: a preset up to 100 is also the quality
  selectPreset(v: number): void {
    if (v <= 100) {
      this.quality = v;
    }
    this.preset = v;
    this.input.changed = true;
  }

  // extractPages: the pages rendered at 72 * preset / 100 dpi, saved in the chosen format with the app's
  // filename pattern (originalUri = the PDF)
  async produce(): Promise<string[]> {
    const doc = openDocument(this.input.uri);
    const list = this.pages ?? [];
    const k = this.preset / 100;
    this.cancelled = false;
    this.done = 0;
    this.total = list.length;
    const out: string[] = [];
    try {
      for (const i of list) {
        if (this.cancelled) {
          break;
        }
        await new Promise<void>((r: () => void) => setTimeout(r, 1));
        const rendered = renderPageScaled(doc, i, k);
        // applyPresetBy(preset) on the rendered page: its size times the percentage again (toInt), so a
        // 50 % preset gives a quarter of the page's point size, as the source does
        const r = rendered.getImageInfoSync().size;
        const pm = k === 1 ? rendered : await resampleTo(rendered, Math.max(1, Math.floor(r.width * k)),
          Math.max(1, Math.floor(r.height * k)), appSettings.getNum('IMAGE_SCALE_MODE', 0),
          appSettings.getNum('IMAGE_SCALE_COLOR_SPACE', 0));
        const s = pm.getImageInfoSync().size;
        const name = constructImageFilename(SaveTarget.of(this.input.uri, s.width, s.height, this.format.ext));
        const p = outPath(name);
        writeBytes(p, await encodeFormat(pm, this.format, this.quality));
        pm.release();
        out.push(p);
        this.done++;
      }
    } finally {
      doc.releaseDocument();
    }
    return out;
  }

  @Builder
  TopActions() {
    Row() {
      if ((this.pages?.length ?? 0) !== this.input.pageCount) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.SelectAll', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText('Select All')
        .onClick(() => {
          this.pages = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
          this.input.changed = true;
        })
      }
      if ((this.pages?.length ?? 0) !== 0) {
        Row() {
          Text(`${this.pages?.length ?? 0}`)
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 8 })
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('close'))
          .onClick(() => {
            this.pages = [];
            this.input.changed = true;
          })
        }
        .padding({ left: 12 })
        .margin(8)
        .borderRadius(24)
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
    }
  }

  @Builder
  Preview() {
    PdfPagesSelection({
      thumbs: this.input.thumbs,
      selected: this.pages ?? [],
      onToggle: (i: number) => {
        this.pages = toggleIn(this.pages ?? [], i).sort((a: number, b: number) => a - b);
        this.input.changed = true;
      }
    })
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.setUri('')
    })
    Gap()
    PageSelectionItem({
      value: this.pages,
      pageCount: this.input.pageCount,
      onValueChange: (p: number[]) => {
        this.pages = p;
        this.input.changed = true;
      }
    })
    PresetSelector({
      value: this.preset,
      onValueChange: (v: number) => this.selectPreset(v)
    })
    if (this.format.canChangeQuality) {
      QualitySelector({
        value: this.quality,
        onValueChange: (v: number) => {
          this.quality = v;
          this.input.changed = true;
        }
      })
    }
    FormatSelector({
      formats: FORMATS,
      selected: this.format,
      onSelect: (f: ImageFormatInfo) => {
        this.format = f;
        this.input.changed = true;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('pdf_to_images'),
      noDataIcon: 'TwoTone.ArtTrack',
      canShowScreenData: this.input.uri.length > 0,
      canSave: (this.pages?.length ?? 0) > 0,
      haveChanges: this.input.changed,
      outputKind: 'image',
      outputMime: this.format.mime,
      progressDone: this.done,
      progressTotal: this.total,
      onCancelRun: () => {
        this.cancelled = true;
      },
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(true),
      produce: () => this.produce(),
      topActions: () => {
        this.TopActions()
      },
      preview: () => {
        this.Preview()
      },
      controls: () => {
        this.Controls()
      }
    })
  }
}
