// Ports of feature/pdf-tools presentation/page_numbers (PageNumbersPdfToolContent + PageNumbersPreview +
// PageNumbersPdfToolComponent).
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { cssColor } from '../../common/ColorUtil';
import { containerBorder, motion } from '../../common/Container';
import { ColorRowSelector } from '../../components/ColorRowSelector';
import { DataSelector } from '../../components/DataSelector';
import { EnhancedSliderItem } from '../../components/EnhancedSliderItem';
import {
  addPageNumbers, addWatermark, openDocument, PageNumbersParams, POSITION_KEYS, positionColumn, positionRow,
  renderPage, WatermarkParams
} from '../../common/PdfOps';
import { ensurePdfFontLoaded, measurePdfText, PDF_FONT_FAMILY } from '../../common/PdfFont';
import { PdfScaffold } from './PdfScaffold';
import { PageSelectionItem, PageSwitcher } from './PdfWidgets';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';

export function stackAlign(position: number): Alignment {
  const c = positionColumn(position);
  const r = positionRow(position);
  if (r < 0) {
    return c < 0 ? Alignment.TopStart : (c > 0 ? Alignment.TopEnd : Alignment.Top);
  }
  if (r > 0) {
    return c < 0 ? Alignment.BottomStart : (c > 0 ? Alignment.BottomEnd : Alignment.Bottom);
  }
  return c < 0 ? Alignment.Start : (c > 0 ? Alignment.End : Alignment.Center);
}

// RoundedTextField(label, multi-line) in a large container
@ComponentV2
export struct LabeledTextArea {
  @Param label: string = '';
  @Param value: string = '';
  @Event onChange: (v: string) => void = () => {
  };
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Column() {
        Text(this.label)
          .fontSize(12)
          .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
          .margin({ left: 16, top: 8 })
        TextArea({ text: this.value })
          .fontSize(16)
          .fontColor(this.colors.onSurface)
          .backgroundColor(Color.Transparent)
          .enterKeyType(EnterKeyType.Done)
          .padding({ left: 16, right: 16, top: 2, bottom: 10 })
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onChange((v: string) => this.onChange(v))
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .borderRadius(16)
      .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }
}

// WatermarkPdfToolContent + WatermarkPreview + WatermarkPdfToolComponent
@ComponentV2
export struct WatermarkPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local text: string = 'Watermark';
  @Local pages: number[] = [];
  @Local rotation: number = 315;
  @Local alphaValue: number = 0.3;
  @Local sizePct: number = 50;
  @Local color: number = 0x000000;
  @Local page: number = 0;
  @Local pageImage: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  @Local fontReady: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    ensurePdfFontLoaded().then(() => {
      this.fontReady = true;
    });
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  // LaunchedEffect(pagesCount, pages): all pages once the count is known and nothing is chosen
  setUri(u: string): void {
    this.input.set(u, false);
    this.page = 0;
    this.pages = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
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
      const pm = renderPage(doc, Math.min(this.page, this.input.pageCount - 1), 1000);
      doc.releaseDocument();
      const s = pm.getImageInfoSync().size;
      this.aspect = s.height > 0 ? s.width / s.height : 1;
      this.pageImage = pm;
    } catch (e) {
    }
  }

  changed(): void {
    this.input.changed = true;
  }

  async produce(): Promise<string[]> {
    const p = new WatermarkParams();
    p.text = this.text;
    p.pages = this.pages;
    p.rotation = this.rotation;
    p.opacity = this.alphaValue;
    p.fontSize = this.sizePct;
    p.color = this.color;
    return [await addWatermark(this.input.uri, p)];
  }

  pictureW(): number {
    const w = Math.max(1, this.boxW - 8);
    const h = Math.max(1, this.boxH - 8 - (this.input.pageCount > 1 ? 22 : 0));
    return Math.min(w, h * this.aspect);
  }

  previewFontSize(): number {
    if (!this.fontReady || this.text.length === 0) {
      return 1;
    }
    const m = measurePdfText(this.text);
    return Math.max(1, this.pictureW() * this.sizePct / 100 / m.widthEm);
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
        if (this.pages.indexOf(this.page) >= 0) {
          Text(this.text)
            .fontFamily(PDF_FONT_FAMILY)
            .fontWeight(FontWeight.Bold)
            .fontSize(`${this.previewFontSize()}vp`)
            .fontColor(cssColor((0xFF000000 | (this.color & 0xFFFFFF)) >>> 0))
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .width(this.pictureW() * this.sizePct / 100 + 8)
            .opacity(this.alphaValue)
            .rotate({ angle: this.rotation })
        }
      }
      .width(this.pictureW())
      .height(this.pictureW() / this.aspect)
      .borderRadius(12)
      .clip(true)
    }
    .padding(4)
    .borderRadius(16)
    .border(containerBorder(this.colors))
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
    LabeledTextArea({
      label: tr('text'),
      value: this.text,
      onChange: (v: string) => {
        this.changed();
        this.text = v;
      }
    })
    Column().width('100%').height(0)
    PageSelectionItem({
      value: this.pages,
      pageCount: this.input.pageCount,
      onValueChange: (p: number[]) => {
        this.changed();
        this.pages = p;
      }
    })
    EnhancedSliderItem({
      value: this.rotation,
      title: tr('angle'),
      icon: 'Rounded.TextRotationAngleup',
      min: 0,
      max: 360,
      decimals: 0,
      onValue: (v: number) => {
        this.changed();
        this.rotation = Math.round(v);
      }
    })
    // AlphaSelector
    EnhancedSliderItem({
      value: this.alphaValue,
      title: tr('paint_alpha'),
      icon: 'Rounded.Opacity',
      min: 0,
      max: 1,
      decimals: 2,
      onValue: (v: number) => {
        this.changed();
        this.alphaValue = Math.round(v * 100) / 100;
      }
    })
    EnhancedSliderItem({
      value: this.sizePct,
      title: tr('watermark_size'),
      min: 5,
      max: 100,
      decimals: 2,
      onValue: (v: number) => {
        this.changed();
        this.sizePct = Math.round(v * 100) / 100;
      }
    })
    Column() {
      ColorRowSelector({
        value: this.color,
        title: tr('text_color'),
        allowAlpha: false,
        onChange: (c: number) => {
          this.changed();
          this.color = c;
        }
      })
    }
    .padding(4)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  build() {
    PdfScaffold({
      title: tr('watermark_pdf'),
      noDataIcon: 'TwoTone.WatermarkAlt',
      canShowScreenData: this.input.uri.length > 0,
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
        this.pages = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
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

@ComponentV2
export struct PageNumbersTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local labelFormat: string = 'Page {n} of {total}';
  @Local pos: number = 7;
  @Local fontSize: number = 32;
  @Local color: number = 0xFF888888;
  @Local page: number = 0;
  @Local pageImage: image.PixelMap | undefined = undefined;
  @Local pageWidthPt: number = 1;
  @Local aspect: number = 1;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  @Local fontReady: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    ensurePdfFontLoaded().then(() => {
      this.fontReady = true;
    });
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, false);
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
      const idx = Math.min(this.page, this.input.pageCount - 1);
      const pm = renderPage(doc, idx, 1000);
      const p = doc.getPage(idx);
      const rot = p.getRotation();
      this.pageWidthPt = rot === 90 || rot === 270 ? p.getHeight() : p.getWidth();
      doc.releaseDocument();
      const s = pm.getImageInfoSync().size;
      this.aspect = s.height > 0 ? s.width / s.height : 1;
      this.pageImage = pm;
    } catch (e) {
    }
  }

  changed(): void {
    this.input.changed = true;
  }

  async produce(): Promise<string[]> {
    const p = new PageNumbersParams();
    p.labelFormat = this.labelFormat;
    p.position = this.pos;
    p.fontSize = this.fontSize;
    p.color = this.color;
    return [await addPageNumbers(this.input.uri, p)];
  }

  pictureW(): number {
    const w = Math.max(1, this.boxW - 8);
    const h = Math.max(1, this.boxH - 8 - (this.input.pageCount > 1 ? 22 : 0));
    return Math.min(w, h * this.aspect);
  }

  previewText(): string {
    return this.labelFormat.split('{n}').join(`${this.page + 1}`)
      .split('{total}').join(`${this.input.pageCount}`);
  }

  // the text scaled so that it is fontSize % of the picture wide
  previewFontSize(): number {
    if (!this.fontReady) {
      return 1;
    }
    const m = measurePdfText(this.previewText());
    return Math.max(1, this.pictureW() * this.fontSize / 100 / m.widthEm);
  }

  @Builder
  Picture() {
    Column() {
      Stack({ alignContent: stackAlign(this.pos) }) {
        if (this.pageImage !== undefined) {
          Image(this.pageImage)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
        }
        Text(this.previewText())
          .fontFamily(PDF_FONT_FAMILY)
          .fontWeight(FontWeight.Bold)
          .fontSize(`${this.previewFontSize()}vp`)
          .fontColor(cssColor(this.color))
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .width(this.pictureW() * this.fontSize / 100 + 8)
          .margin({
            left: 10 * this.pictureW() / this.pageWidthPt,
            right: 10 * this.pictureW() / this.pageWidthPt,
            top: 20 * this.pictureW() / this.pageWidthPt,
            bottom: 20 * this.pictureW() / this.pageWidthPt
          })
      }
      .width(this.pictureW())
      .height(this.pictureW() / this.aspect)
      .borderRadius(12)
      .clip(true)
    }
    .padding(4)
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .animation({ duration: motion(250), curve: Curve.EaseOut })
  }

  @Builder
  Preview() {
    Column() {
      PageSwitcher({
        page: this.page,
        pageCount: this.input.pageCount,
        activePages: undefined,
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
    LabeledTextArea({
      label: tr('label_format'),
      value: this.labelFormat,
      onChange: (v: string) => {
        this.changed();
        this.labelFormat = v;
      }
    })
    Column() {
      DataSelector({
        title: tr('position'),
        icon: 'Outlined.Place',
        entries: POSITION_KEYS.map((k: string) => tr(k)),
        selected: this.pos,
        spanCount: 2,
        selectedColor: this.colors.tertiary,
        selectedContentColor: this.colors.onTertiary,
        onSelect: (k: number) => {
          this.changed();
          this.pos = k;
        }
      })
    }
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    EnhancedSliderItem({
      value: this.fontSize,
      title: tr('just_size'),
      min: 5,
      max: 100,
      decimals: 2,
      onValue: (v: number) => {
        this.changed();
        this.fontSize = Math.round(v * 100) / 100;
      }
    })
    Column() {
      ColorRowSelector({
        value: this.color,
        title: tr('text_color'),
        onChange: (c: number) => {
          this.changed();
          this.color = c;
        }
      })
    }
    .padding(4)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  build() {
    PdfScaffold({
      title: tr('page_numbers'),
      noDataIcon: 'TwoTone.Counter',
      canShowScreenData: this.input.uri.length > 0,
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
