// OCR (17): port of feature/recognize-text - RecognizeTextContent, RecognizeTextControls, RecognizeTextButtons,
// RecognizeTextNoDataControls, OCRTextPreviewItem, FilterSelectionBar and RecognizeTextComponent (extraction,
// Write To File / Metadata / Searchable PDF, share, contrast / sharpen / threshold transformations, rotate, flip,
// crop, camera). The recognition engine is HarmonyOS Core Vision text recognition: the source's Tesseract /
// PaddleOCR engines, their language data and their tuning options have no HarmonyOS runtime.
import { textRecognition } from '@kit.CoreVisionKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { containerBorder, motion } from '../common/Container';
import { fileNameOf, loadImage, saveWithPicker, shareUris, transform } from '../common/ImageCore';
import { ExifTag, writeExifCopy } from '../common/Exif';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { showCopiedToast, showFailureToast, showSavedToFolderToast } from '../common/Toast';
import { showConfetti } from '../common/Confetti';
import { pickImages } from '../common/Picker';
import { autoContentColors } from '../common/ContentColors';
import { applyChain, ChainStep } from '../common/filters/FilterTask';
import { OcrLine, pdfFromPixelMaps, searchablePdf, uriOfPath } from '../common/PdfOps';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { LinkPreviewList } from '../components/LinkPreviewList';
import { PreviewItem, UrisPreview } from '../components/UrisPreview';
import { PdfScaffold } from './pdf/PdfScaffold';
import { CropTool } from './CropTool';

class OcrType {
  key: string;
  titleKey: string;
  subtitleKey: string;
  icon: string;

  constructor(key: string, title: string, subtitle: string, icon: string) {
    this.key = key;
    this.titleKey = title;
    this.subtitleKey = subtitle;
    this.icon = icon;
  }
}

const TYPES: OcrType[] = [
  new OcrType('extract', 'recognize_text', 'recognize_text_sub', 'Outlined.TextSearch'),
  new OcrType('file', 'ocr_write_to_file', 'ocr_write_to_file_sub', 'Outlined.FilePresent'),
  new OcrType('meta', 'ocr_write_to_metadata', 'ocr_write_to_metadata_sub', 'Outlined.Exif'),
  new OcrType('pdf', 'ocr_write_to_searchable_pdf', 'ocr_write_to_searchable_pdf_sub', 'Outlined.Pdf'),
];

// filtersOrder: UiContrastFilter, UiSharpenFilter, UiThresholdFilter with their default values
const FILTER_STEPS: string[] = ['Contrast', 'Sharpen', 'Threshold'];
const FILTER_VALUES: number[][] = [[2], [1], [128]];
const FILTER_TITLES: string[] = ['contrast', 'sharpen', 'threshold'];

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// timestamp(): yyyy-MM-dd_HH-mm-ss
function timestamp(): string {
  const d = new Date();
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}_${pad2(d.getHours())}-` +
    `${pad2(d.getMinutes())}-${pad2(d.getSeconds())}`;
}

export async function recognize(pm: image.PixelMap): Promise<string> {
  const res = await textRecognition.recognizeText({ pixelMap: pm }, { isDirectionDetectionSupported: true });
  return res.value;
}

// the recognized lines with their boxes (the hOCR words of the source's searchable PDF)
async function recognizeLines(pm: image.PixelMap): Promise<[string, OcrLine[]]> {
  const res = await textRecognition.recognizeText({ pixelMap: pm }, { isDirectionDetectionSupported: true });
  const lines: OcrLine[] = [];
  res.blocks.forEach((b: textRecognition.TextBlock) => {
    b.lines.forEach((l: textRecognition.TextLine) => {
      if (l.cornerPoints.length === 0) {
        return;
      }
      const o = new OcrLine();
      o.text = l.value;
      o.left = Math.min(...l.cornerPoints.map((p: textRecognition.PixelPoint) => p.x));
      o.right = Math.max(...l.cornerPoints.map((p: textRecognition.PixelPoint) => p.x));
      o.top = Math.min(...l.cornerPoints.map((p: textRecognition.PixelPoint) => p.y));
      o.bottom = Math.max(...l.cornerPoints.map((p: textRecognition.PixelPoint) => p.y));
      lines.push(o);
    });
  });
  return [res.value, lines];
}

@ComponentV2
export struct OcrTool {
  colors: ColorScheme = appSettings.colors;
  // Screen.RecognizeText(type): opened with a type and its images (e.g. PDF to Text's Deep OCR: WriteToFile)
  @Param initialUris: string[] = [];
  @Param initialType: string = '';
  @Local type: string = '';
  @Local uris: string[] = [];
  // extraction: the picture (rotated / flipped / cropped) and its transformed preview
  @Local base?: image.PixelMap = undefined;
  @Local preview?: image.PixelMap = undefined;
  @Local filters: boolean[] = [false, false, false];
  // editedText: undefined = nothing recognized yet / no text
  @Local editedText?: string = undefined;
  @Local textLoading: boolean = false;
  @Local imageLoading: boolean = false;
  @Local expanded: boolean = true;
  @Local showCropper: boolean = false;
  @Local progressDone: number = 0;
  @Local progressTotal: number = 0;
  private cancelled: boolean = false;
  private gen: number = 0;

  aboutToAppear(): void {
    if (this.initialUris.length > 0 && this.initialType.length > 0) {
      this.updateType(this.initialType, this.initialUris);
    }
  }

  isExtraction(): boolean {
    return this.type === 'extract';
  }

  title(): string {
    if (this.type.length === 0) {
      return tr('recognize_text');
    }
    const t = TYPES.find((x: OcrType) => x.key === this.type);
    return t !== undefined ? tr(t.titleKey) : tr('recognize_text');
  }

  // updateType
  async updateType(type: string, uris: string[]): Promise<void> {
    this.type = type;
    if (type === 'extract') {
      this.uris = uris.slice(0, 1);
      this.imageLoading = true;
      try {
        const li = await loadImage(uris[0]);
        this.base = li.pixelMap;
        autoContentColors(li.pixelMap);
      } catch (e) {
        showFailureToast((e as Error).message ?? `${e}`);
      }
      this.imageLoading = false;
      this.startRecognition();
    } else {
      this.uris = uris.filter((u: string, i: number) => uris.indexOf(u) === i);
    }
  }

  steps(): ChainStep[] {
    const s: ChainStep[] = [];
    for (let i = 0; i < FILTER_STEPS.length; i++) {
      if (this.filters[i]) {
        s.push(new ChainStep(FILTER_STEPS[i], FILTER_VALUES[i]));
      }
    }
    return s;
  }

  async transformed(pm: image.PixelMap): Promise<image.PixelMap> {
    const s = this.steps();
    if (s.length === 0) {
      return pm;
    }
    // the filter chain gives BGRA pixels; the system OCR reads RGBA ones
    const filtered = await applyChain(pm, s, 1);
    const packer = image.createImagePacker();
    try {
      const data = await packer.packToData(filtered, { format: 'image/png', quality: 100 });
      const src = image.createImageSource(data);
      try {
        return await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
      } finally {
        await src.release();
      }
    } finally {
      filtered.release();
      await packer.release();
    }
  }

  // startRecognition: the transformed picture read by the system OCR
  async startRecognition(): Promise<void> {
    if (this.base === undefined) {
      return;
    }
    const id = ++this.gen;
    this.textLoading = true;
    try {
      const pm = await this.transformed(this.base);
      if (id !== this.gen) {
        return;
      }
      this.preview = pm;
      const text = await recognize(pm);
      if (id !== this.gen) {
        return;
      }
      this.editedText = text.length > 0 ? text : undefined;
    } catch (e) {
      if (id === this.gen) {
        this.editedText = undefined;
        showFailureToast((e as Error).message ?? `${e}`);
      }
    }
    if (id === this.gen) {
      this.textLoading = false;
    }
  }

  async turnImage(angle: number, flip: boolean): Promise<void> {
    if (this.base === undefined) {
      return;
    }
    this.base = await transform(this.base, 0, 0, angle, flip);
    this.startRecognition();
  }

  toggleFilter(i: number): void {
    const f = this.filters.slice();
    f[i] = !f[i];
    this.filters = f;
    this.startRecognition();
  }

  // RecognizeTextNoDataControls pickers: each type keeps its own page for any number of pictures
  async pickFor(type: string): Promise<void> {
    const l = await pickImages(type === 'extract' ? 1 : 100);
    if (l.length === 0) {
      return;
    }
    this.updateType(type, l);
  }

  // the main picker: a single picture opens Recognize Text, several the current batch type (or the type sheet)

  async pickMain(): Promise<void> {
    const l = await pickImages(this.isExtraction() || this.type.length === 0 ? 1 : 100);
    if (l.length === 0) {
      return;
    }
    if (this.isExtraction() || l.length === 1 || this.type.length === 0) {
      this.updateType('extract', l);
    } else {
      this.updateType(this.type, l);
    }
  }

  async addImages(): Promise<void> {
    const l = await pickImages(100);
    if (l.length > 0) {
      const all = this.uris.concat(l);
      this.uris = all.filter((u: string, i: number) => all.indexOf(u) === i);
    }
  }

  async capture(): Promise<void> {
    const l = await pickImages(1, 4);
    if (l.length > 0) {
      this.updateType('extract', l);
    }
  }

  removeUri(i: number): void {
    this.uris = this.uris.filter((_u: string, k: number) => k !== i);
  }

  copyText(): void {
    if (this.editedText === undefined) {
      return;
    }
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.editedText))
      .then(() => showCopiedToast(tr('copied')));
  }

  // shareEditedText: the text itself
  async shareEditedText(): Promise<void> {
    if (this.editedText === undefined) {
      return;
    }
    const data = new systemShare.SharedData({ utd: utd.UniformDataType.PLAIN_TEXT, content: this.editedText });
    const controller = new systemShare.ShareController(data);
    await controller.show(ctx(), {
      previewMode: systemShare.SharePreviewMode.DEFAULT,
      selectionMode: systemShare.SelectionMode.SINGLE
    });
    showConfetti();
  }

  textBytes(s: string): ArrayBuffer {
    const u8 = new util.TextEncoder().encodeInto(s);
    return u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength);
  }

  writeCacheFile(name: string, data: ArrayBuffer): string {
    const dir = `${ctx().cacheDir}/ocr`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
    const path = `${dir}/${name}`;
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, data);
    fs.closeSync(f);
    return path;
  }

  async readTextOf(uri: string): Promise<string> {
    const li = await loadImage(uri);
    const pm = await this.transformed(li.pixelMap!);
    return await recognize(pm);
  }

  // save(): Write To File = one txt of every picture's text; Write To Metadata = each picture with its text in
  // the EXIF UserComment (picture_has_no_text when empty)
  async produce(): Promise<string[]> {
    this.cancelled = false;
    this.progressDone = 0;
    this.progressTotal = this.uris.length;
    if (this.type === 'file') {
      let txt = '';
      for (let i = 0; i < this.uris.length; i++) {
        if (this.cancelled) {
          return [];
        }
        txt += `${await this.readTextOf(this.uris[i])}\n\n`;
        this.progressDone = i + 1;
      }
      return [this.writeCacheFile(`OCR_${timestamp()}.txt`, this.textBytes(txt))];
    }
    if (this.type === 'meta') {
      const out: string[] = [];
      for (let i = 0; i < this.uris.length; i++) {
        if (this.cancelled) {
          return [];
        }
        try {
          const uri = this.uris[i];
          const li = await loadImage(uri);
          let text = await recognize(await this.transformed(li.pixelMap!));
          if (text.length === 0) {
            text = tr('picture_has_no_text');
          }
          const t = new ExifTag();
          t.key = image.PropertyKey.USER_COMMENT;
          t.value = text;
          const data = await writeExifCopy(ctx(), uri, li.name, [t], []);
          const info = li.pixelMap!.getImageInfoSync();
          const st = SaveTarget.of(uri, info.size.width, info.size.height, li.ext.length > 0 ? li.ext : 'jpg');
          out.push(this.writeCacheFile(constructImageFilename(st), data));
        } catch (e) {
          showFailureToast((e as Error).message ?? `${e}`);
        }
        this.progressDone = i + 1;
      }
      return out;
    }
    if (this.type === 'pdf') {
      const p = await this.createSearchablePdf();
      if (p.length === 0) {
        return [];
      }
      // generateSearchablePdfFilename(): OCR_searchable_<timestamp>.pdf
      const f = fs.openSync(p, fs.OpenMode.READ_ONLY);
      const data = new ArrayBuffer(fs.statSync(f.fd).size);
      fs.readSync(f.fd, data);
      fs.closeSync(f);
      return [this.writeCacheFile(`OCR_searchable_${timestamp()}.pdf`, data)];
    }
    return [];
  }

  // createSearchablePdfUri: the pictures as pages with their recognized lines as an invisible text layer
  async createSearchablePdf(): Promise<string> {
    const pms: image.PixelMap[] = [];
    const sizes: number[][] = [];
    const lines: OcrLine[][] = [];
    for (let i = 0; i < this.uris.length; i++) {
      if (this.cancelled) {
        return '';
      }
      const li = await loadImage(this.uris[i]);
      const pm = li.pixelMap!;
      const r = await recognizeLines(await this.transformed(pm));
      const info = pm.getImageInfoSync();
      pms.push(pm);
      sizes.push([info.size.width, info.size.height]);
      lines.push(r[1]);
      this.progressDone = i + 1;
    }
    const base = await pdfFromPixelMaps(`OCR_searchable_${timestamp()}.pdf`, pms, sizes, 100);
    return await searchablePdf(base, lines);
  }

  // saveSearchablePdfTo: the system save dialog with the generated name
  async savePdf(): Promise<void> {
    this.cancelled = false;
    this.progressDone = 0;
    this.progressTotal = this.uris.length;
    try {
      const p = await this.createSearchablePdf();
      if (p.length === 0) {
        return;
      }
      const f = fs.openSync(p, fs.OpenMode.READ_ONLY);
      const data = new ArrayBuffer(fs.statSync(f.fd).size);
      fs.readSync(f.fd, data);
      fs.closeSync(f);
      const u = await saveWithPicker(ctx(), `OCR_searchable_${timestamp()}.pdf`, data);
      if (u.length > 0) {
        showSavedToFolderToast();
        showConfetti();
      }
    } catch (e) {
      showFailureToast((e as Error).message ?? `${e}`);
    }
    this.progressTotal = 0;
  }

  // saveContentToTxt (extraction): the edited text through the system save dialog
  async saveText(): Promise<void> {
    if (this.editedText === undefined) {
      return;
    }
    const u = await saveWithPicker(ctx(), `OCR_${timestamp()}.txt`, this.textBytes(this.editedText));
    if (u.length > 0) {
      showSavedToFolderToast();
    }
  }

  items(): PreviewItem[] {
    return this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u)));
  }

  @Builder
  TypeItem(t: OcrType) {
    Row() {
      IconBox({ name: t.icon })
      Column() {
        Text(tr(t.titleKey)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr(t.subtitleKey)).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(() => {
      this.pickFor(t.key);
    })
  }

  @Builder
  NoData() {
    Column({ space: 8 }) {
      ForEach(TYPES, (t: OcrType) => {
        this.TypeItem(t)
      }, (t: OcrType) => t.key)
    }
    .width('100%')
  }

  @Builder
  Preview() {
    if (this.isExtraction()) {
      Column() {
        Stack() {
          if (this.preview !== undefined || this.base !== undefined) {
            Image(this.preview ?? this.base)
              .width('100%')
              .objectFit(ImageFit.Contain)
              .borderRadius(12)
          }
          if (this.imageLoading) {
            LoadingProgress().width(48).height(48).color(this.colors.primary)
          }
        }
        .width('100%')
        .padding(4)
        .borderRadius(Sh.sRadius(Sh.corner(20)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 20, bottom: 8 })
    } else {
      Column() {
        UrisPreview({
          items: this.items(),
          addable: true,
          removable: true,
          onAdd: () => {
            this.addImages();
          },
          onRemove: (i: number) => this.removeUri(i)
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 20 })
    }
  }

  @Builder
  BarButton(icon: string, label: string, bg: string, fg: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: fg })
    }
    .width(40)
    .height(40)
    .backgroundColor(bg)
    .accessibilityText(label)
    .onClick(action)
  }

  // ImageTransformBar: camera, crop | rotate left, flip, rotate right
  @Builder
  TransformBar() {
    Row({ space: 4 }) {
      this.BarButton('Rounded.CameraAlt', tr('camera'), this.colors.tertiaryContainer,
        this.colors.onTertiaryContainer, () => {
          this.capture();
        })
      Blank()
      this.BarButton('Rounded.CropSmall', tr('crop'), mixColors(this.colors.primaryContainer,
        this.colors.tertiaryContainer, 0.4), mixColors(this.colors.onPrimaryContainer,
        this.colors.onTertiaryContainer, 0.4), () => {
        this.showCropper = true;
      })
      this.BarButton('Rounded.RotateLeft', tr('rotate'), '#00000000', this.colors.onSurface, () => {
        this.turnImage(270, false);
      })
      this.BarButton('Outlined.Flip', tr('flip'), '#00000000', this.colors.onSurface, () => {
        this.turnImage(0, true);
      })
      this.BarButton('Rounded.RotateRight', tr('rotate'), '#00000000', this.colors.onSurface, () => {
        this.turnImage(90, false);
      })
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  // FilterSelectionBar: EnhancedButtonGroup (multi-select, secondaryContainer) titled Transformations
  @Builder
  FilterBar() {
    Column() {
      Text(tr('transformations'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ top: 8, bottom: 8 })
      Row({ space: 2 }) {
        ForEach(FILTER_TITLES, (t: string, i: number) => {
          Text(tr(t))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .fontColor(this.filters[i] ? this.colors.onSecondaryContainer : this.colors.onSurface)
            .layoutWeight(1)
            .height(44)
            .borderRadius(this.filters[i] ? 22 : {
              topLeft: i === 0 ? 22 : 8, bottomLeft: i === 0 ? 22 : 8,
              topRight: i === 2 ? 22 : 8, bottomRight: i === 2 ? 22 : 8
            })
            .backgroundColor(this.filters[i] ? this.colors.secondaryContainer : this.colors.surfaceContainer)
            .animation({ duration: motion(200) })
            .onClick(() => this.toggleFilter(i))
        }, (t: string, i: number) => `${t}:${this.filters[i]}`)
      }
      .width('100%')
      .padding(8)
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  // OCRTextPreviewItem
  @Builder
  TextPreview() {
    Column() {
      if (this.textLoading) {
        Column() {
          LoadingProgress().width(72).height(72).color(this.colors.primary)
        }
        .width('100%')
        .padding(24)
        .borderRadius(12)
        .border({ width: 2, color: this.colors.outline })
      } else {
        Column() {
          if ((this.editedText ?? '').length >= 100) {
            Row() {
              Blank()
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
                  .rotate({ angle: this.expanded ? 180 : 0 })
              }
              .width(24)
              .height(24)
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.expanded = !this.expanded;
              })
            }
            .width('100%')
          }
          if (this.expanded && this.editedText !== undefined) {
            TextArea({ text: this.editedText })
              .width('100%')
              .padding(0)
              .fontSize(16)
              .fontColor(this.colors.onSurface)
              .backgroundColor(Color.Transparent)
              .borderRadius(0)
              .onChange((v: string) => {
                if (this.editedText !== undefined) {
                  this.editedText = v;
                }
              })
          } else {
            Text(this.editedText ?? tr('picture_has_no_text'))
              .width('100%')
              .fontSize(16)
              .fontColor(this.colors.onSurface)
              .maxLines(this.editedText === undefined ? 1000 : 3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .copyOption(CopyOptions.LocalDevice)
          }
        }
        .width('100%')
        .padding(16)
        .borderRadius(12)
        .border({ width: 2, color: this.colors.outline })
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Controls() {
    if (this.isExtraction()) {
      this.TransformBar()
    }
    this.FilterBar()
    if (this.isExtraction()) {
      LinkPreviewList({ text: this.editedText ?? '' })
        .margin({ top: 8 })
      this.TextPreview()
    }
  }

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  // actions: Share (extraction: the text; else the produced data) and, for extraction, Save as txt
  @Builder
  BottomActions() {
    Row() {
      this.IconBtn('Rounded.Share', tr('share'), () => this.editedText !== undefined || !this.isExtraction(),
        () => {
          if (this.isExtraction()) {
            this.shareEditedText();
          } else {
            this.shareBatch();
          }
        })
      if (this.isExtraction()) {
        this.IconBtn('Outlined.Save', tr('save'), () => this.editedText !== undefined, () => {
          this.saveText();
        })
      }
    }
  }

  // shareData: the txt / pictures / searchable PDF
  async shareBatch(): Promise<void> {
    const out = await this.produce();
    if (out.length === 0) {
      return;
    }
    const mime = this.type === 'file' ? 'text/plain' : (this.type === 'pdf' ? 'application/pdf' : 'image/*');
    await shareUris(ctx(), out.map((p: string) => uriOfPath(p)), mime);
    showConfetti();
    this.progressTotal = 0;
  }

  build() {
    Stack() {
      PdfScaffold({
        title: this.title(),
        canShowScreenData: this.type.length > 0,
        canSave: this.isExtraction() ? this.editedText !== undefined : this.uris.length > 0,
        canShare: false,
        showShare: false,
        shareWithEdit: false,
        hasNoDataControls: true,
        alwaysEmoji: false,
        stickyPreview: this.isExtraction(),
        secondaryIcon: 'Rounded.AddPhotoAlt',
        secondaryText: tr('pick_image_alt'),
        primaryIcon: this.isExtraction() ? 'Outlined.CopyAll' : 'Rounded.Save',
        primaryLabel: this.isExtraction() ? tr('copy') : tr('save'),
        outputKind: 'image',
        outputMime: this.type === 'file' ? 'text/plain' : 'image/*',
        progressDone: this.progressDone,
        progressTotal: this.progressTotal,
        onCancelRun: () => {
          this.cancelled = true;
        },
        onPick: () => {
          this.pickMain();
        },
        // extraction: Copy (also on long press); the batch types save through the scaffold
        usePrimary: this.isExtraction(),
        onPrimary: () => this.copyText(),
        produce: () => this.produce(),
        preview: () => {
          this.Preview()
        },
        controls: () => {
          this.Controls()
        },
        bottomActions: () => {
          this.BottomActions()
        },
        noDataControls: () => {
          this.NoData()
        }
      })
      if (this.showCropper && this.base !== undefined) {
        // CropEditOption over the screen
        CropTool({
          uris: this.uris,
          embedded: true,
          onEmbeddedDone: (pm: image.PixelMap) => {
            this.showCropper = false;
            this.base = pm;
            this.startRecognition();
          },
          onEmbeddedClose: () => {
            this.showCropper = false;
          }
        })
          .backgroundColor(this.colors.surface)
      }
    }
    .width('100%')
    .height('100%')
  }
}
