import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { generateBarcode, scanBarcode, scanCore, detectBarcode } from '@kit.ScanKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { LinkPreviewList } from '../components/LinkPreviewList';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, ImageFormatInfo, loadImage, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { appToast, showFailureToast, toasts } from '../common/Toast';
import { showConfetti } from '../common/Confetti';
import { Logger } from '../common/Logger';
import { openOneTimeSave } from '../common/OneTimeSave';
import { parseHex } from '../common/ColorUtil';
import { containerBorder, motion } from '../common/Container';
import { selectedFontKey } from '../common/AppFont';
import { iconShapeEntries, scaledCommands } from '../common/IconShapes';
import {
  BALL_CIRCLE, BALL_SHAPED, BALL_SQUARE, BARCODE_TYPES, BarcodeType, FRAME_SHAPES, FrameShape, iconShapeCount,
  PX_CIRCLE, PX_HORIZONTAL, PX_RANDOM, PX_ROUND_SQUARE, PX_SQUARE, PX_VERTICAL, QrParams, rectD, renderBarcode,
  renderBarcodeSvg, renderQr, renderQrSvg, SHAPED
} from '../common/QrPainter';
import { FormatSelector } from '../components/FormatSelector';
import { DataSelector } from '../components/DataSelector';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { ImageSelector, imageModelSrc } from '../components/ImageSelector';
import { MarkupFontSelector } from './markup/MarkupEditSheet';
import { ShareActions } from '../components/ShareActions';
import { IconBox } from '../components/IconBox';
import { parseQrType, QR_URL, QrType, qrTypeName } from '../common/QrTypes';
import { mixedContainer, onMixedContainer, QrTypeEditSheet, QrTypeInfoItem } from './qr/QrEditor';
import { addTemplateFilterFromString, isValidTemplateFilter } from '../common/filters/FilterTemplates';
import { showToast } from '../common/Toast';

const MAX_LEN = 2500;
const PREVIEW_ID = 'qr_code_preview';
const PREVIEW_MAX = 400;
const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];

// one EnhancedButtonGroup item: an icon (optionally turned), a filled icon shape, a frame outline or a text
export class QrChoice {
  kind: number = 0; // 0 icon, 1 shape, 2 frame, 3 text
  icon: string = '';
  angle: number = 0;
  shape: number = -1;
  frame: FrameShape = FRAME_SHAPES[0];
  text: string = '';

  static icon(name: string, angle: number = 0): QrChoice {
    const c = new QrChoice();
    c.icon = name;
    c.angle = angle;
    return c;
  }

  static shape(index: number): QrChoice {
    const c = new QrChoice();
    c.kind = 1;
    c.shape = index;
    return c;
  }

  static frameOf(f: FrameShape): QrChoice {
    const c = new QrChoice();
    c.kind = 2;
    c.frame = f;
    return c;
  }

  static text(t: string): QrChoice {
    const c = new QrChoice();
    c.kind = 3;
    c.text = t;
    return c;
  }
}

// EnhancedButtonGroup (container surface, default shape): a centred title, then a scrolling row of connected
// buttons, the selected ones in `active`, the others in surfaceContainer
@ComponentV2
struct QrChoiceGroup {
  @Param title: string = '';
  @Param items: QrChoice[] = [];
  @Param selected: number[] = [];
  @Param active: string = '';
  @Param activeContent: string = '';
  // frame previews: the chosen corner sides
  @Param sides: boolean[] = [true, true, true, true];
  @Event onSelect: (i: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  isSel(i: number): boolean {
    return this.selected.indexOf(i) >= 0;
  }

  framePath(f: FrameShape): string {
    const s = vp2px(20);
    const sw = vp2px(2);
    const inner = s - sw;
    const r = f.percent * s;
    return rectD(sw / 2, sw / 2, inner, inner, [this.sides[0] ? r : 0, this.sides[1] ? r : 0, this.sides[2] ? r : 0,
      this.sides[3] ? r : 0], f.isCut);
  }

  @Builder
  Content(c: QrChoice, on: boolean) {
    if (c.kind === 0) {
      AppIcon({ name: c.icon, color: on ? this.activeContent : this.colors.onSurface })
        .rotate({ angle: c.angle })
    } else if (c.kind === 1) {
      Path()
        .width(20)
        .height(20)
        .commands(scaledCommands(iconShapeEntries()[c.shape], vp2px(20), vp2px(20)))
        .fill(on ? this.activeContent : this.colors.onSurface)
        .stroke(Color.Transparent)
    } else if (c.kind === 2) {
      Path()
        .width(20)
        .height(20)
        .commands(this.framePath(c.frame))
        .fill(Color.Transparent)
        .stroke(on ? this.activeContent : this.colors.onSurface)
        .strokeWidth(2)
    } else {
      Text(c.text)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .fontColor(on ? this.activeContent : this.colors.onSurface)
    }
  }

  build() {
    Column() {
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .textAlign(TextAlign.Center)
        .padding({ top: 8, bottom: 2 })
      Scroll() {
        Row({ space: 2 }) {
          ForEach(this.items, (c: QrChoice, i: number) => {
            Row() {
              this.Content(c, this.isSel(i))
            }
            .constraintSize({ minWidth: 56 })
            .height(44)
            .padding({ left: c.kind === 3 ? 16 : 0, right: c.kind === 3 ? 16 : 0 })
            .justifyContent(FlexAlign.Center)
            .borderRadius(this.isSel(i) ? 22 : {
              topLeft: i === 0 ? 22 : 8, bottomLeft: i === 0 ? 22 : 8,
              topRight: i === this.items.length - 1 ? 22 : 8, bottomRight: i === this.items.length - 1 ? 22 : 8
            })
            .border(containerBorder(this.colors))
            .backgroundColor(this.isSel(i) ? this.active : this.colors.surfaceContainer)
            .animation({ duration: motion(200) })
            .onClick(() => this.onSelect(i))
          }, (c: QrChoice, i: number) => `${i}-${c.kind}-${c.icon}-${c.shape}-${c.text}-${this.isSel(i)}-` +
            `${this.sides.join()}-${this.items.length}`)
        }
        .padding(8)
        .constraintSize({ minWidth: '100%' })
        .justifyContent(FlexAlign.Center)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .borderRadius(16)
    .backgroundColor(this.colors.surface)
  }
}

function pixelChoices(): QrChoice[] {
  const list: QrChoice[] = [QrChoice.icon('Rounded.Shuffle'), QrChoice.icon('Rounded.Square'),
    QrChoice.icon('Rounded.RoundedCorner'), QrChoice.icon('Rounded.Circle'), QrChoice.icon('Rounded.ViewColumn'),
    QrChoice.icon('Rounded.TableRows')];
  for (let i = 0; i < iconShapeCount(); i++) {
    list.push(QrChoice.shape(i));
  }
  return list;
}

// PixelShape.entries order <-> QrParams.pixelShape
function pixelValue(i: number): number {
  const fixed: number[] = [PX_RANDOM, PX_SQUARE, PX_ROUND_SQUARE, PX_CIRCLE, PX_VERTICAL, PX_HORIZONTAL];
  return i < fixed.length ? fixed[i] : SHAPED + (i - fixed.length);
}

function pixelIndex(v: number): number {
  const fixed: number[] = [PX_RANDOM, PX_SQUARE, PX_ROUND_SQUARE, PX_CIRCLE, PX_VERTICAL, PX_HORIZONTAL];
  const k = fixed.indexOf(v);
  return k >= 0 ? k : fixed.length + (v - SHAPED);
}

function ballChoices(): QrChoice[] {
  const list: QrChoice[] = [QrChoice.icon('Rounded.Square'), QrChoice.icon('Rounded.Circle')];
  BALL_SHAPED.forEach((s: number) => list.push(QrChoice.shape(s)));
  return list;
}

function ballValue(i: number): number {
  return i === 0 ? BALL_SQUARE : (i === 1 ? BALL_CIRCLE : SHAPED + BALL_SHAPED[i - 2]);
}

function ballIndex(v: number): number {
  return v === BALL_SQUARE ? 0 : (v === BALL_CIRCLE ? 1 : 2 + BALL_SHAPED.indexOf(v - SHAPED));
}

@ComponentV2
export struct QrTool {
  colors: ColorScheme = appSettings.colors;
  @Local content: string = '';
  // params.content: the typed / scanned content as its QrType (the raw text is `content`)
  @Local qrType: QrType = QrType.of('plain');
  @Local showEditSheet: boolean = false;
  @Local code?: image.PixelMap = undefined;
  @Local statusBarHeight: number = 0;
  @Local typeIdx: number = 0;
  @Local heightRatio: number = 2;
  @Local qp: QrParams = new QrParams();
  // QrCodeParams.foregroundColor / backgroundColor: undefined = defaultQrColors()
  @Local fgColor?: number = undefined;
  @Local bgColor?: number = undefined;
  @Local logoPm?: image.PixelMap = undefined;
  @Local imageUri: string = '';
  @Local description: string = '';
  @Local fontKey: string = selectedFontKey();
  @Local corners: number = 4;
  // outputFormat: undefined = SVG
  @Local format?: ImageFormatInfo = FORMATS.find((f: ImageFormatInfo) => f.ext === 'png' && f.variant === 0);
  @Local notScannable: boolean = false;
  @Local saveEnabled: boolean = false;
  @Local areaW: number = 360;
  @Local busy: boolean = false;
  private gen: number = 0;
  private checkTimer: number = -1;
  private lastError: string = '';
  // Screen.ScanQrCode(qrCodeContent): shared text opens the tool with it as the code content
  @Param initialText: string = '';

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    if (this.initialText.length > 0) {
      this.setContent(this.initialText);
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.checkTimer);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  type(): BarcodeType {
    return BARCODE_TYPES[this.typeIdx];
  }

  isQr(): boolean {
    return this.typeIdx === 0;
  }

  // the bars are 1 / heightRatio of the width for the non-square types and DATA_MATRIX
  usesRatio(): boolean {
    return !this.type().isSquare || this.type().name === 'DATA_MATRIX';
  }

  // defaultQrColors(): light theme onSurface on surfaceContainerHigh, dark theme surfaceContainer on onSurface
  defaultFg(): number {
    return parseHex(appSettings.isDark() ? this.colors.surfaceContainer : this.colors.onSurface) ?? 0xFF000000;
  }

  defaultBg(): number {
    return parseHex(appSettings.isDark() ? this.colors.onSurface : this.colors.surfaceContainerHigh) ?? 0xFFFFFFFF;
  }

  fg(): number {
    return this.fgColor ?? this.defaultFg();
  }

  bg(): number {
    return this.bgColor ?? this.defaultBg();
  }

  showLogo(): boolean {
    return this.format !== undefined;
  }

  logoFor(): image.PixelMap | undefined {
    return this.showLogo() ? this.logoPm : undefined;
  }

  targetW(): number {
    return Math.min(this.areaW, PREVIEW_MAX);
  }

  targetH(): number {
    return this.usesRatio() ? this.targetW() / this.heightRatio : this.targetW();
  }

  hasFrame(): boolean {
    return this.content.length > 0 && (this.imageUri.length > 0 || this.description.length > 0) &&
    this.format !== undefined;
  }

  // typing: content.copy(raw) keeps the current type until the code is read back
  setContent(v: string): void {
    this.content = v.substring(0, MAX_LEN);
    this.qrType = this.qrType.withRaw(this.content);
    this.redraw();
  }

  // a scanned / created content: its parsed type
  setQrType(q: QrType): void {
    this.content = q.raw.substring(0, MAX_LEN);
    this.qrType = q.withRaw(this.content);
    this.redraw();
  }

  // processFilterTemplateFromQrContent
  processFilterTemplate(): void {
    if (!isValidTemplateFilter(this.content)) {
      return;
    }
    const t = addTemplateFilterFromString(this.content);
    if (t !== undefined) {
      showToast(tr('added_filter_template', t.name, `${t.filters.length}`), 'Outlined.AutoFixHigh');
    } else {
      showFailureToast(tr('scanned_qr_code_isnt_filter_template'));
    }
  }

  // params changed: redraw the preview, then re-read the full-size code after 500 ms (syncReadBarcodeFromImage)
  // (not "rerender": that is the framework's own ViewV2 method)
  async redraw(): Promise<void> {
    const id = ++this.gen;
    clearTimeout(this.checkTimer);
    if (this.content.length === 0) {
      this.code = undefined;
      this.saveEnabled = false;
      this.notScannable = false;
      return;
    }
    // the preview card is narrower when framed (16 vp padding)
    const outer = this.targetW() - (this.hasFrame() ? 32 : 0);
    const innerW = Math.max(16, outer - 32);
    const innerH = Math.max(8, (this.usesRatio() ? outer / this.heightRatio : outer) - 32);
    try {
      let pm: image.PixelMap;
      if (this.isQr()) {
        pm = renderQr(this.content, this.qp, Math.round(vp2px(innerW)), this.fg(), this.bg(), this.logoFor());
      } else {
        pm = await renderBarcode(this.content, this.type(), vp2px(innerW), vp2px(innerH), this.fg(), this.bg());
      }
      if (id !== this.gen) {
        pm.release();
        return;
      }
      this.code = pm;
      this.saveEnabled = true;
      if (this.lastError.length > 0) {
        // onSuccess: AppToastHost.dismissToasts()
        this.lastError = '';
        appToast.dismiss();
      }
    } catch (e) {
      if (id !== this.gen) {
        return;
      }
      this.code = undefined;
      this.saveEnabled = false;
      const msg = (e as BusinessError).message ?? `${e}`;
      Logger.log('QrTool', `render failed: ${msg}`, 'Warn');
      if (msg !== this.lastError) {
        this.lastError = msg;
        appToast.dismiss();
        showFailureToast(tr('smth_went_wrong', msg));
      }
      return;
    }
    this.checkTimer = setTimeout(() => this.checkScannable(id), 500);
  }

  // mayBeNotScannable: the code as saved (1024 px) read back with the barcode reader
  async checkScannable(id: number): Promise<void> {
    try {
      let pm: image.PixelMap;
      if (this.isQr()) {
        pm = renderQr(this.content, this.qp, 1024, this.fg(), this.bg(), this.logoFor());
      } else {
        pm = await renderBarcode(this.content, this.type(), 1024, this.usesRatio() ? 1024 / this.heightRatio : 1024,
          this.fg(), this.bg());
      }
      const data = await encodeFormat(pm, FORMATS.find((f: ImageFormatInfo) => f.ext === 'png' && f.variant === 0)!,
        100);
      pm.release();
      const uri = writeCache(this.ctx(), 'qr_check.png', data);
      const list = await detectBarcode.decode({ uri: uri }, { scanTypes: [scanCore.ScanType.ALL] });
      if (id === this.gen) {
        this.notScannable = list.length === 0;
        // syncReadBarcodeFromImage onSuccess: the content becomes what the reader parsed
        if (list.length > 0 && list[0].originalValue === this.content) {
          this.qrType = parseQrType(this.content);
        }
      }
    } catch (e) {
      if (id === this.gen) {
        this.notScannable = true;
      }
    }
  }

  updateParams(f: (p: QrParams) => void): void {
    const p = this.qp.copy();
    f(p);
    this.qp = p;
    this.redraw();
  }

  async setLogo(uri: string): Promise<void> {
    this.qp.logo = uri;
    this.logoPm = undefined;
    if (uri.length > 0) {
      try {
        const li = await loadImage(uri);
        this.logoPm = li.pixelMap;
      } catch (e) {
      }
    }
    this.updateParams(() => {
    });
  }

  async scanCamera(): Promise<void> {
    try {
      const r = await scanBarcode.startScanForResult(this.ctx(), {
        scanTypes: [scanCore.ScanType.ALL],
        enableMultiMode: false,
        enableAlbum: true
      });
      this.setQrType(parseQrType(r.originalValue));
      this.processFilterTemplate();
    } catch (e) {
    }
  }

  async scanImage(): Promise<void> {
    const opts = new photoAccessHelper.PhotoSelectOptions();
    opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    opts.maxSelectNumber = 1;
    const res = await new photoAccessHelper.PhotoViewPicker().select(opts);
    if (res.photoUris.length === 0) {
      return;
    }
    try {
      const list = await detectBarcode.decode({ uri: res.photoUris[0] }, { scanTypes: [scanCore.ScanType.ALL] });
      if (list.length > 0) {
        this.setQrType(parseQrType(list[0].originalValue));
      } else {
        showFailureToast(tr('no_barcode_found'));
      }
    } catch (e) {
      showFailureToast(tr('no_barcode_found'));
    }
    this.processFilterTemplate();
  }

  // outputParams(): the SVG has no logo, image above or description
  async svgText(): Promise<string> {
    if (this.isQr()) {
      return renderQrSvg(this.content, this.qp, this.corners, this.fg(), this.bg());
    }
    return renderBarcodeSvg(this.content, this.type(), this.heightRatio, this.corners, this.fg(), this.bg());
  }

  // captureController.bitmap(): the preview composable as drawn
  async capture(): Promise<image.PixelMap> {
    return this.getUIContext().getComponentSnapshot().get(PREVIEW_ID, { waitUntilRenderFinished: true });
  }

  // the bytes to save / share and their file name
  async output(): Promise<[string, ArrayBuffer]> {
    if (this.format === undefined) {
      const svg = await this.svgText();
      const u8 = new util.TextEncoder().encodeInto(svg);
      const buf = u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength);
      return [constructImageFilename(SaveTarget.of('', 0, 0, 'svg')), buf];
    }
    const pm = await this.capture();
    const s = pm.getImageInfoSync().size;
    const data = await encodeFormat(pm, this.format, 100);
    pm.release();
    return [constructImageFilename(SaveTarget.of('', s.width, s.height, this.format.ext)), data];
  }

  mime(): string {
    return this.format !== undefined ? this.format.mime : 'image/svg+xml';
  }

  async save(): Promise<void> {
    if (!this.saveEnabled) {
      return;
    }
    try {
      this.busy = true;
      const out = await this.output();
      this.busy = false;
      const uri = await saveWithPicker(this.ctx(), out[0], out[1]);
      if (uri.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.busy = false;
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
  }

  async share(): Promise<void> {
    try {
      this.busy = true;
      const out = await this.output();
      const uri = writeCache(this.ctx(), out[0], out[1]);
      this.busy = false;
      await shareUris(this.ctx(), [uri], this.mime());
      showConfetti();
    } catch (e) {
      this.busy = false;
    }
  }

  async copy(): Promise<void> {
    try {
      if (this.format !== undefined) {
        const pm = await this.capture();
        await copyImageToClipboard(pm);
      } else {
        // Clipboard.copy(uri) of the cached SVG
        const out = await this.output();
        const uri = writeCache(this.ctx(), out[0], out[1]);
        await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_URI, uri));
        showConfetti();
      }
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
    }
  }

  @Builder
  Fab(icon: string, bg: ResourceColor, fg: ResourceColor, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      AppIcon({ name: icon, color: fg })
    }
    .width(56)
    .height(56)
    .borderRadius(16)
    .backgroundColor(bg)
    .onClick(action)
  }

  @Builder
  Preview() {
    Column() {
      Stack({ alignContent: Alignment.Top }) {
        Column() {
          if (this.content.length === 0) {
            Column() {
              Stack() {
                AppIcon({ name: 'TwoTone.QrCode', color: this.colors.onSurfaceVariant, iconSize: 56 })
              }
              .width(100)
              .height(100)
              .borderRadius(36)
              .backgroundColor(this.colors.primaryContainer)

              Text(tr('generated_barcode_will_be_here'))
                .fontSize(16)
                .fontColor(this.colors.onSurface)
                .margin({ top: 16 })
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 20, bottom: 24 })
            .borderRadius(Sh.sRadius(Sh.corner(20)))
            .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
            .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
            .onClick(() => this.scanCamera())
          } else {
            Stack() {
              if (this.code) {
                Image(this.code)
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Fill)
                  .interpolation(this.isQr() ? ImageInterpolation.High : ImageInterpolation.None)
              }
            }
            .width(this.targetW() - (this.hasFrame() ? 32 : 0))
            .height((this.usesRatio() ? (this.targetW() - (this.hasFrame() ? 32 : 0)) / this.heightRatio :
              this.targetW() - (this.hasFrame() ? 32 : 0)))
            .padding(16)
            .borderRadius(this.corners)
            .clip(true)
            .backgroundColor(this.code ? `#${(this.bg() >>> 0).toString(16).padStart(8, '0')}` : Color.Transparent)
            .margin({
              top: this.hasFrame() && this.imageUri.length > 0 ? 36 : 0,
              bottom: this.hasFrame() && this.description.length > 0 ? 16 : 0
            })
            .animation({ duration: motion(300) })

            if (this.hasFrame() && this.description.length > 0) {
              Text(this.description)
                .fontSize(24)
                .fontFamily(`itb_font_${this.fontKey.length > 0 ? this.fontKey : '0'}`)
                .fontColor(this.colors.onSurface)
                .textAlign(TextAlign.Center)
                .width(this.targetW() - 32)
            }
          }
        }
        .alignItems(HorizontalAlign.Center)
        .padding(this.hasFrame() ? 16 : 0)
        .borderRadius(this.hasFrame() ? 16 : 0)
        .backgroundColor(this.hasFrame() ? this.colors.surfaceContainerLow : Color.Transparent)

        if (this.hasFrame() && this.imageUri.length > 0) {
          Image(imageModelSrc(this.imageUri))
            .width(64)
            .height(64)
            .objectFit(ImageFit.Cover)
            .borderRadius(12)
            .offset({ y: -48 })
        }
      }
      .margin({ top: this.hasFrame() && this.imageUri.length > 0 ? 32 : 0 })
    }
    .id(PREVIEW_ID)
  }

  @Builder
  ContentField() {
    Column() {
      TextArea({ text: this.content, placeholder: tr('code_content') })
        .width('100%')
        .backgroundColor(this.colors.surfaceContainerHighest)
        .border({ width: 1, color: this.colors.outline })
        .borderRadius(this.content.length === 0 ? { topLeft: 12, topRight: 12, bottomLeft: 4, bottomRight: 4 } : 12)
        .fontColor(this.colors.onSurface)
        .maxLength(MAX_LEN)
        .onChange((v: string) => {
          if (v !== this.content) {
            this.setContent(v);
          }
        })
      if (this.content.length > 0) {
        Row() {
          Text(qrTypeName(this.qrType.kind))
            .fontSize(14)
            .fontColor(onMixedContainer(this.colors))
            .backgroundColor(mixedContainer(this.colors))
            .borderRadius(8)
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          Blank()
          Text(`${this.content.length} / ${MAX_LEN}`)
            .fontSize(14)
            .fontColor(this.colors.primary)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 6 })
      }
      // create / edit barcode (QrTypeEditSheet)
      Button({ type: ButtonType.Normal }) {
        Row() {
          AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
          Text(tr(this.qrType.isComplex() ? 'edit_barcode' : 'create_barcode'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 4 })
        }
      }
      .onClick(() => {
        this.showEditSheet = true;
      })
      .width('100%')
      .height(40)
      .margin({ top: this.content.length === 0 ? 4 : 6 })
      .borderRadius(this.content.length === 0 ? { topLeft: 4, topRight: 4, bottomLeft: 12, bottomRight: 12 } : 12)
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
  }

  @Builder
  Info(text: string, icon: string, bg: ResourceColor, fg: ResourceColor, alpha: number, mt: number, mb: number) {
    Row() {
      AppIcon({ name: icon, color: fg })
      Text(text)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(fg)
        .opacity(alpha)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .margin({ left: 12 })
    }
    .width('100%')
    .padding(16)
    .margin({ top: mt, bottom: mb })
    .borderRadius(20)
    .backgroundColor(bg)
  }

  @Builder
  DeleteBox(radius: BorderRadiuses | number, ml: number, action: () => void) {
    Column() {
      AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
    }
    .alignSelf(ItemAlign.Stretch)
    .margin({ left: ml })
    .padding({ left: 8, right: 8 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.errorContainer)
    .onClick(action)
  }

  @Builder
  ParamsSelector() {
    Column({ space: 8 }) {
      Row() {
        IconBox({ name: 'Rounded.Code' })
        Text(tr('code_customization'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 8 })
      }
      .width('100%')
      .padding({ left: 4, top: 4, bottom: 8 })

      Column({ space: 4 }) {
        Column() {
          ColorRowSelector({
            value: this.fg(),
            title: tr('dark_color'),
            icon: 'Outlined.DarkMode',
            onChange: (c: number) => {
              this.fgColor = c >>> 0;
              this.redraw();
            }
          })
        }
        .padding(8)
        .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
        .backgroundColor(this.colors.surface)

        Column() {
          ColorRowSelector({
            value: this.bg(),
            title: tr('light_color'),
            icon: 'Outlined.LightMode',
            onChange: (c: number) => {
              this.bgColor = c >>> 0;
              this.redraw();
            }
          })
        }
        .padding(8)
        .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
        .backgroundColor(this.colors.surface)
      }

      if (this.isQr()) {
        if (this.showLogo()) {
          Column({ space: 4 }) {
            Row() {
              ImageSelector({
                value: this.qp.logo,
                title: tr('logo'),
                subtitle: tr('qr_logo_image'),
                color: this.colors.surface,
                onValueChange: (uri: string) => {
                  this.setLogo(uri);
                }
              })
                .layoutWeight(1)
              if (this.qp.logo.length > 0) {
                this.DeleteBox({ topLeft: 4, topRight: 16, bottomLeft: 4, bottomRight: 4 }, 4, () => this.setLogo(''))
              }
            }

            if (this.qp.logo.length > 0) {
              EnhancedSliderItem({
                value: this.qp.logoPadding,
                title: tr('logo_padding'),
                icon: 'Outlined.Padding',
                min: 0,
                max: 1,
                decimals: 2,
                containerColor: this.colors.surface,
                radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
                onValue: (v: number) => this.updateParams((p: QrParams) => {
                  p.logoPadding = Math.round(v * 100) / 100;
                })
              })
              EnhancedSliderItem({
                value: this.qp.logoSize,
                title: tr('logo_size'),
                icon: 'Outlined.PhotoSizeSelectLarge',
                min: 0,
                max: 1,
                decimals: 2,
                containerColor: this.colors.surface,
                radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
                onValue: (v: number) => this.updateParams((p: QrParams) => {
                  p.logoSize = Math.round(v * 100) / 100;
                })
              })
              EnhancedSliderItem({
                value: this.qp.logoCorners,
                title: tr('logo_corners'),
                icon: 'Rounded.RoundedCorner',
                min: 0,
                max: 1,
                decimals: 2,
                containerColor: this.colors.surface,
                radius: { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 },
                onValue: (v: number) => this.updateParams((p: QrParams) => {
                  p.logoCorners = Math.round(v * 100) / 100;
                })
              })
            }
          }
        }

        QrChoiceGroup({
          title: tr('pixel_shape'),
          items: pixelChoices(),
          selected: [pixelIndex(this.qp.pixelShape)],
          active: this.colors.primary,
          activeContent: this.colors.onPrimary,
          onSelect: (i: number) => this.updateParams((p: QrParams) => {
            p.pixelShape = pixelValue(i);
          })
        })
        QrChoiceGroup({
          title: tr('frame_shape'),
          items: FRAME_SHAPES.map((f: FrameShape) => QrChoice.frameOf(f)),
          selected: [this.qp.frame],
          sides: this.qp.sides,
          active: this.colors.primary,
          activeContent: this.colors.onPrimary,
          onSelect: (i: number) => this.updateParams((p: QrParams) => {
            p.frame = i;
            if (FRAME_SHAPES[i].percent <= 0) {
              p.sides = [true, true, true, true];
            }
          })
        })
        if (FRAME_SHAPES[this.qp.frame].percent > 0) {
          QrChoiceGroup({
            title: tr('corners'),
            items: [0, 1, 2, 3].map((k: number) => QrChoice.icon('Outlined.TopLeft', 90 * k)),
            selected: [0, 1, 2, 3].filter((k: number) => this.qp.sides[k]),
            active: this.colors.tertiaryContainer,
            activeContent: this.colors.onTertiaryContainer,
            onSelect: (i: number) => {
              const next = this.qp.sides.slice();
              next[i] = !next[i];
              if (next.some((b: boolean) => b)) {
                this.updateParams((p: QrParams) => {
                  p.sides = next;
                });
              }
            }
          })
        }
        QrChoiceGroup({
          title: tr('ball_shape'),
          items: ballChoices(),
          selected: [ballIndex(this.qp.ballShape)],
          active: this.colors.primary,
          activeContent: this.colors.onPrimary,
          onSelect: (i: number) => this.updateParams((p: QrParams) => {
            p.ballShape = ballValue(i);
          })
        })
        QrChoiceGroup({
          title: tr('error_correction_level'),
          items: [tr('auto'), 'L', 'M', 'Q', 'H'].map((t: string) => QrChoice.text(t)),
          selected: [this.qp.ecc + 1],
          active: this.colors.secondaryContainer,
          activeContent: this.colors.onSecondaryContainer,
          onSelect: (i: number) => this.updateParams((p: QrParams) => {
            p.ecc = i - 1;
          })
        })
        QrChoiceGroup({
          title: tr('mask_pattern'),
          items: [tr('auto'), '000', '001', '010', '011', '100', '101', '110', '111'].map((t: string) =>
          QrChoice.text(t)),
          selected: [this.qp.mask + 1],
          active: this.colors.secondaryContainer,
          activeContent: this.colors.onSecondaryContainer,
          onSelect: (i: number) => this.updateParams((p: QrParams) => {
            p.mask = i - 1;
          })
        })
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
  }

  @Builder
  Controls() {
    Column() {
      // ScanQrCodeControls: LinkPreviewList(text = content.raw) above the controls
      LinkPreviewList({ text: this.content, externalLinks: this.qrType.kind === QR_URL ? [this.qrType.url] : [] })
        .margin({ bottom: 8 })
      QrTypeInfoItem({ qrType: this.qrType })

      if (this.content.length > 0 && this.notScannable) {
        this.Info(tr('code_may_be_not_scannable'), 'Rounded.WarningAmber',
          hexAlpha(this.colors.errorContainer, 0.4), this.colors.onErrorContainer, 0.7, 0, 8)
      }

      this.ContentField()

      this.Info(tr('scan_qr_code_to_replace_content'), 'Outlined.Info', this.colors.surfaceContainerLowest,
        this.colors.onSurface, 0.5, 16, 16)

      if (this.content.length > 0) {
        Column() {
          DataSelector({
            title: tr('barcode_type'),
            icon: 'Rounded.QrCode2',
            entries: BARCODE_TYPES.map((t: BarcodeType) => t.name.replace(/_/g, ' ')),
            selected: this.typeIdx,
            spanCount: 2,
            behaveAsContainer: true,
            onSelect: (i: number) => {
              this.typeIdx = i;
              this.lastError = '';
              this.redraw();
            }
          })
          if (this.usesRatio()) {
            EnhancedSliderItem({
              value: this.heightRatio,
              title: tr('height_ratio'),
              min: 1,
              max: 4,
              decimals: 2,
              onValue: (v: number) => {
                this.heightRatio = Math.round(v * 100) / 100;
              },
              onFinished: () => {
                this.redraw();
              }
            })
              .margin({ top: 8 })
          }
          Column() {
            this.ParamsSelector()
          }
          .margin({ top: 16 })

          if (this.format !== undefined) {
            Column() {
              Row() {
                ImageSelector({
                  value: this.imageUri,
                  subtitle: tr('qr_code_top_image'),
                  radius: 24,
                  onValueChange: (uri: string) => {
                    this.imageUri = uri;
                    this.redraw();
                  }
                })
                  .layoutWeight(1)
                if (this.imageUri.length > 0) {
                  this.DeleteBox(16, 8, () => {
                    this.imageUri = '';
                    this.redraw();
                  })
                }
              }

              Column() {
                TextArea({ text: this.description, placeholder: tr('qr_description') })
                  .width('100%')
                  .backgroundColor(this.colors.surfaceContainerHighest)
                  .border({ width: 1, color: this.colors.outline })
                  .borderRadius(12)
                  .fontColor(this.colors.onSurface)
                  .onChange((v: string) => {
                    if (v !== this.description) {
                      this.description = v;
                      this.redraw();
                    }
                  })
              }
              .width('100%')
              .padding(8)
              .margin({ top: 8 })
              .borderRadius(this.description.length > 0 ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
                16)
              .backgroundColor(this.colors.surfaceContainerLow)

              if (this.description.length > 0) {
                MarkupFontSelector({
                  value: this.fontKey === '0' ? '' : this.fontKey,
                  radius: { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 },
                  onSelect: (key: string) => {
                    this.fontKey = key.length > 0 ? key : '0';
                  }
                })
                  .margin({ top: 4 })
              }
            }
            .margin({ top: 16, bottom: 8 })
          }

          EnhancedSliderItem({
            value: this.corners,
            title: tr('corners'),
            icon: 'Rounded.RoundedCorner',
            min: 0,
            max: 42,
            steps: 41,
            onValue: (v: number) => {
              this.corners = Math.round(v);
            }
          })
            .margin({ top: this.format !== undefined ? 0 : 16 })

          FormatSelector({
            formats: FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0),
            selected: this.format,
            forceEnabled: true,
            autoText: 'SVG',
            onSelect: (f: ImageFormatInfo) => {
              this.format = f;
              this.redraw();
            },
            onAuto: () => {
              // onAutoClick: SVG keeps the colours as they are now
              this.fgColor = this.fg();
              this.bgColor = this.bg();
              this.format = undefined;
              this.redraw();
            }
          })
            .margin({ top: 8 })
        }
      }
    }
    .width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Column() {
      Column() {
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .onClick(() => AppNav.back())

          Blank()
          TopAppBarEmoji()
        }
        .width('100%')
        .height(64)
        .padding({ left: 4, right: 4 })

        Row() {
          Text(tr('qr_code'))
            .fontSize(28)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(`${BARCODE_TYPES.length}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onTertiary)
            .backgroundColor(this.colors.tertiary)
            .borderRadius(8)
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .margin({ left: 2, bottom: 12 })
            .onClick(() => showConfetti())
        }
        .padding({ left: 16, right: 16 })
        .margin({ top: 20 })
        .alignSelf(ItemAlign.Start)
      }
      .width('100%')
      .height(152 + this.statusBarHeight)
      .padding({ top: this.statusBarHeight })
      .backgroundColor(this.colors.surfaceContainer)

      Scroll() {
        Column() {
          Column() {
            this.Preview()
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .margin({ top: 20, bottom: 16 })
          .onAreaChange((o: Area, n: Area) => {
            const w = Number(n.width);
            if (Math.abs(w - this.areaW) > 0.5) {
              this.areaW = w;
              this.redraw();
            }
          })

          this.Controls()
        }
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)

      Row({ space: 12 }) {
        if (this.content.length === 0) {
          Blank()
          Button({ type: ButtonType.Normal }) {
            Row() {
              AppIcon({ name: 'Outlined.BarcodeScanner', color: this.colors.onPrimaryContainer })
              Text(tr('start_scanning'))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onPrimaryContainer)
                .margin({ left: 16 })
            }
            .padding({ left: 20, right: 24 })
          }
          .height(64)
          .borderRadius(18)
          .backgroundColor(this.colors.primaryContainer)
          .onClick(() => this.scanCamera())

          this.Fab('Rounded.ImageSearch', this.colors.tertiaryContainer, this.colors.onTertiaryContainer,
            () => this.scanImage())
          Blank()
        } else {
          // ShareButton(onShare, onCopy)
          ShareActions({
            withEdit: false,
            onShare: () => {
              this.share();
            },
            onCopy: () => {
              this.copy();
            }
          })

          Blank()
          this.Fab('Outlined.BarcodeScanner', this.colors.tertiaryContainer, this.colors.onTertiaryContainer,
            () => this.scanCamera())
          this.Fab('Rounded.ImageSearch', this.colors.secondaryContainer, this.colors.onSecondaryContainer,
            () => this.scanImage())
          Button({ type: ButtonType.Normal }) {
            AppIcon({
              name: 'Rounded.Save',
              color: this.notScannable ? this.colors.onError : this.colors.onPrimaryContainer
            })
          }
          .width(72)
          .height(56)
          .borderRadius(16)
          .backgroundColor(this.notScannable ? this.colors.error : this.colors.primaryContainer)
          .opacity(this.saveEnabled ? 1 : 0.5)
          .accessibilityText(tr('save'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              if (this.saveEnabled) {
                openOneTimeSave(() => this.save(), false);
              }
            }),
            TapGesture().onAction(() => {
              this.save();
            })
          ))
        }
      }
      .width('100%')
      .height(80 + (AppStorage.get<number>('navBarHeight') ?? 0))
      .padding({ left: 16, right: 16, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
      .backgroundColor(this.content.length > 0 ? this.colors.surfaceContainer : Color.Transparent)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)

      if (this.showEditSheet) {
        QrTypeEditSheet({
          qrType: this.qrType.isComplex() ? this.qrType : undefined,
          onSave: (q: QrType) => this.setQrType(q),
          onDismiss: () => {
            this.showEditSheet = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
