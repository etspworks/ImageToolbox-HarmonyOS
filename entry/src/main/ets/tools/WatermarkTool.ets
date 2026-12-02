// Port of feature/watermarking WatermarkingContent / WatermarkingComponent: sticky preview (show original, swipes
// between images), image counter, hidden watermark check of the selected image, watermark type (Text / Image /
// Stamp / Timestamp), its data (text with the {filename} placeholder, image selector, date format pattern), the
// Properties group (offsets, angle, paint alpha, repeat, overlay mode, font, size, colours, invisible mode + LSB,
// stamp position and padding), Keep EXIF, quality, image format; compare + zoom in the top bar; share / copy /
// edit, reset properties, show original and undo / redo in the bottom bar; pick and save (long press = one-time
// save location). The engine is common/Watermark.ets.
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { AppIcon } from '../components/AppIcon';
import {
  copyImageToClipboard, encodeFormat, FORMATS, formatForExt, ImageFormatInfo, loadImage, LoadedImage,
  SaveProgress, saveManyWithProgress, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { showFailureToast, toasts } from '../common/Toast';
import { markChanged } from '../common/ToolGuard';
import { autoContentColors } from '../common/ContentColors';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { ButtonGroup } from '../components/ButtonGroup';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { IconBox } from '../components/IconBox';
import { AppSwitch } from '../components/AppSwitch';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { AlertOverlay } from '../components/AlertOverlay';
import { ImageCounter } from '../components/ImageCounter';
import { CompareSheet } from '../components/CompareSheet';
import { ZoomView } from '../components/ZoomView';
import { TransparencyChecker } from '../components/Checker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { pickImages } from '../common/Picker';
import { emojiUri } from '../common/Emoji';
import { BLEND_NAMES, blendSelectorEntries } from '../common/Blending';
import { showConfetti } from '../common/Confetti';
import { JAVA_FORMAT_SPECIFICATION, openUrl } from '../settings/SettingsActions';
import { MarkupFontSelector, R_BOTTOM, R_CENTER, R_LARGE, R_TOP, SwitchCard } from './markup/MarkupEditSheet';
import { PNG_OXI, assemblePng, preparePng } from '../common/PngEncoder';
import {
  applyWatermark, copyPixelMap, detectFd, detectLsb, embedFd, embedLsb, FD_MAGIC, LSB_TEXT_MAGIC, HiddenWatermark, lsbImageMessage, lsbTextMessage, pixelMapOf, POSITION_KEYS, readPngStraight, resolvedText, StraightPixels, straightPixels,
  WatermarkingType, WatermarkParams, WT_IMAGE, WT_STAMP_TEXT, WT_STAMP_TIME, WT_TEXT
} from '../common/Watermark';
import { loadBrushImage } from '../common/draw/DrawEngine';

const EXIF_EXTS = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'avif', 'jxl', 'jp2', 'tiff', 'tif'];
const PREVIEW_MAX = 1024;
const TYPE_TITLES: string[] = ['text', 'image', 'stamp', 'timestamp'];

class WatermarkSnapshot {
  params: WatermarkParams;
  format: ImageFormatInfo;
  quality: number;
  keepExif: boolean;

  constructor(params: WatermarkParams, format: ImageFormatInfo, quality: number, keepExif: boolean) {
    this.params = params;
    this.format = format;
    this.quality = quality;
    this.keepExif = keepExif;
  }
}

function round2(v: number): number {
  return Math.round(v * 100) / 100;
}

@ComponentV2
export struct WatermarkTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local selected: number = 0;
  @Local img: LoadedImage | undefined = undefined;
  @Local base: image.PixelMap | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local baseW: number = 0;
  @Local baseH: number = 0;
  @Local loading: boolean = false;
  @Local params: WatermarkParams = new WatermarkParams();
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local keepExif: boolean = false;
  @Local undoStack: WatermarkSnapshot[] = [];
  @Local redoStack: WatermarkSnapshot[] = [];
  @Local propsExpanded: boolean = false;
  @Local hidden: HiddenWatermark | undefined = undefined;
  @Local hiddenPixelMap: image.PixelMap | undefined = undefined;
  @Local checkingHidden: boolean = false;
  @Local showOriginal: boolean = false;
  @Local showCompare: boolean = false;
  @Local showZoom: boolean = false;
  @Local showHiddenImage: boolean = false;
  @Local showReset: boolean = false;
  @Local showPlaceholderInfo: boolean = false;
  @Local showImagePickDialog: boolean = false;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private cancelled: boolean = false;
  private pendingTimer: number = -1;
  private renderGen: number = 0;
  private rendering: boolean = false;
  private renderAgain: boolean = false;
  private hiddenGen: number = 0;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    this.keepExif = appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false) &&
      !appSettings.getBool('ALWAYS_CLEAR_EXIF', false);
    this.loadUri(0, true);
  }

  // setUris: a new pick clears the history
  @Monitor('uris')
  onUris(): void {
    this.undoStack = [];
    this.redoStack = [];
    markChanged(false);
    this.loadUri(0, true);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  canWriteExif(): boolean {
    return EXIF_EXTS.indexOf(this.format.ext) >= 0;
  }

  async loadUri(i: number, initial: boolean): Promise<void> {
    if (i < 0 || i >= this.uris.length) {
      return;
    }
    this.selected = i;
    this.loading = true;
    const uri = this.uris[i];
    try {
      const li = await loadImage(uri);
      if (!li.pixelMap) {
        throw new Error('unreadable');
      }
      this.img = li;
      // updateSelectedUri: the format follows the picked image
      this.format = formatForExt(li.ext);
      const k = Math.min(1, PREVIEW_MAX / Math.max(li.width, li.height));
      let small = li.pixelMap;
      if (k < 1) {
        small = await copyPixelMap(li.pixelMap);
        await small.scale(k, k);
      }
      const si = small.getImageInfoSync();
      this.baseW = si.size.width;
      this.baseH = si.size.height;
      this.base = small;
      autoContentColors(li.pixelMap);
      this.checkHidden(uri, li.pixelMap);
      await this.renderPreview();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.loading = false;
  }

  // checkHiddenWatermark of the selected image (PNGs are read byte-exact, other formats through the decoder)
  async checkHidden(uri: string, pm: image.PixelMap): Promise<void> {
    const gen = ++this.hiddenGen;
    this.hidden = undefined;
    this.hiddenPixelMap = undefined;
    this.checkingHidden = true;
    let res: HiddenWatermark | undefined = undefined;
    try {
      let px: StraightPixels | undefined = await readPngStraight(uri);
      if (px === undefined) {
        px = await straightPixels(pm);
      }
      res = detectLsb(px);
      if (res === undefined) {
        res = detectFd(px);
      }
      if (res !== undefined && res.kind === 'image' && res.imageBytes !== undefined) {
        const src = image.createImageSource(res.imageBytes);
        const hp = await src.createPixelMap();
        src.release();
        if (gen === this.hiddenGen) {
          this.hiddenPixelMap = hp;
        }
      }
    } catch (e) {
      res = undefined;
    }
    if (gen === this.hiddenGen) {
      this.hidden = res;
      this.checkingHidden = false;
    }
  }

  // the live preview: the watermark over the display copy, the latest state wins
  async renderPreview(): Promise<void> {
    if (this.rendering) {
      this.renderAgain = true;
      return;
    }
    if (this.base === undefined) {
      return;
    }
    this.rendering = true;
    do {
      this.renderAgain = false;
      const gen = ++this.renderGen;
      try {
        const p = this.params.copy();
        const uri = this.uris[this.selected] ?? '';
        let pm: image.PixelMap;
        if (p.type.isInvisible()) {
          // the preview is the real output at preview size (FD leaves visible block patterns, as on the source)
          const px = await straightPixels(this.base);
          const msg = await this.hiddenMessage(p, uri, px.width, px.height);
          if (p.type.digital.isLSB ? embedLsb(px, msg) : embedFd(px, msg)) {
            pm = await pixelMapOf(px);
          } else {
            pm = await applyWatermark(this.base, p, uri);
          }
        } else {
          pm = await applyWatermark(this.base, p, uri);
        }
        if (gen === this.renderGen) {
          this.preview = pm;
        }
      } catch (e) {
      }
    } while (this.renderAgain);
    this.rendering = false;
  }

  // ------------------------------------------------------------------------------------------ history

  snapshot(): WatermarkSnapshot {
    return new WatermarkSnapshot(this.params.copy(), this.format, this.quality, this.keepExif);
  }

  // one entry per burst of changes (beginPendingHistoryTransaction / schedulePendingHistoryCommit)
  remember(): void {
    if (this.pendingTimer < 0) {
      this.undoStack = this.undoStack.concat([this.snapshot()]).slice(-50);
      this.redoStack = [];
    } else {
      clearTimeout(this.pendingTimer);
    }
    this.pendingTimer = setTimeout(() => {
      this.pendingTimer = -1;
    }, 500);
    markChanged(true);
  }

  update(p: WatermarkParams): void {
    if (p.same(this.params)) {
      return;
    }
    this.remember();
    this.params = p;
    this.renderPreview();
  }

  edit(fn: (p: WatermarkParams) => void): void {
    const p = this.params.copy();
    fn(p);
    this.update(p);
  }

  applySnapshot(s: WatermarkSnapshot): void {
    this.params = s.params.copy();
    this.format = s.format;
    this.quality = s.quality;
    this.keepExif = s.keepExif;
    this.renderPreview();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    clearTimeout(this.pendingTimer);
    this.pendingTimer = -1;
    const prev = this.undoStack[this.undoStack.length - 1];
    this.redoStack = this.redoStack.concat([this.snapshot()]);
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.applySnapshot(prev);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    clearTimeout(this.pendingTimer);
    this.pendingTimer = -1;
    const next = this.redoStack[this.redoStack.length - 1];
    this.undoStack = this.undoStack.concat([this.snapshot()]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.applySnapshot(next);
  }

  // ------------------------------------------------------------------------------------------ output

  // the hidden message: the resolved text, or the picture fitted into (width * size, height * size) as PNG
  async hiddenMessage(p: WatermarkParams, uri: string, w: number, h: number): Promise<Uint8Array> {
    const magic = p.type.digital.isLSB ? LSB_TEXT_MAGIC : FD_MAGIC;
    if (p.type.kind !== WT_IMAGE) {
      return lsbTextMessage(resolvedText(p, uri), magic);
    }
    const bw = Math.max(1, w * p.type.size);
    const bh = Math.max(1, h * p.type.size);
    const pic = await loadBrushImage(p.type.imageData, Math.max(1, Math.round(Math.max(bw, bh))));
    if (pic === undefined) {
      throw new Error('image');
    }
    const ps = pic.getImageInfoSync().size;
    const fit = Math.min(1, Math.min(bw / Math.max(1, ps.width), bh / Math.max(1, ps.height)));
    if (fit < 1) {
      await pic.scale(fit, fit);
    }
    const packer = image.createImagePacker();
    const png = await packer.packToData(pic, { format: 'image/png', quality: 100 });
    packer.release();
    pic.release();
    return lsbImageMessage(new Uint8Array(png), magic);
  }

  // getWatermarkedBitmap(originalSize = true) + compress; an invisible watermark goes through the exact pixels
  async produce(uri: string, p: WatermarkParams): Promise<ArrayBuffer> {
    const li = await loadImage(uri);
    const pm = li.pixelMap!;
    let data: ArrayBuffer;
    if (p.type.isInvisible()) {
      let px: StraightPixels | undefined = li.ext === 'png' ? await readPngStraight(uri) : undefined;
      if (px === undefined) {
        px = await straightPixels(pm);
      }
      const msg = await this.hiddenMessage(p, uri, px.width, px.height);
      const fits = p.type.digital.isLSB ? embedLsb(px, msg) : embedFd(px, msg);
      if (!fits) {
        // ERROR_PIXELS_NOT_ENOUGH: the source's applier returns null -> the save fails
        throw new Error('');
      }
      if (this.format.mime === 'image/png' && this.format.variant === 0) {
        const prepared = preparePng(px.rgba.slice(0).buffer as ArrayBuffer, px.width, px.height, PNG_OXI, 256, 0, 100);
        data = await assemblePng(prepared, px.width, px.height, PNG_OXI, 0);
      } else {
        const out = await pixelMapOf(px);
        data = await encodeFormat(out, this.format, this.format.canChangeQuality ? this.quality : 100);
        out.release();
      }
    } else {
      const out = await applyWatermark(pm, p, uri);
      data = await encodeFormat(out, this.format, this.format.canChangeQuality ? this.quality : 100);
      out.release();
    }
    pm.release();
    if (this.keepExif && this.canWriteExif()) {
      try {
        data = await withExif(this.ctx(), data, await readExif(uri));
      } catch (e) {
      }
    }
    return data;
  }

  nameFor(uri: string, data: ArrayBuffer, seq: number): string {
    let w = 0;
    let h = 0;
    try {
      const src = image.createImageSource(data);
      const info = src.getImageInfoSync();
      w = info.size.width;
      h = info.size.height;
      src.release();
    } catch (e) {
    }
    return constructImageFilename(SaveTarget.of(uri, w, h, this.format.ext, seq));
  }

  async save(): Promise<void> {
    const p = this.params.copy();
    const list = this.uris.slice();
    const names = list.map((u: string, i: number) => constructImageFilename(SaveTarget.of(u,
      i === this.selected && this.img ? this.img.width : 0, i === this.selected && this.img ? this.img.height : 0,
      this.format.ext, i + 1)));
    this.progress = new SaveProgress();
    this.progress.onProgress = (done: number, total: number) => {
      this.busy = true;
      this.saveDone = done;
      this.saveTotal = total;
    };
    try {
      const n = await saveManyWithProgress(this.ctx(), names, (i: number) => this.produce(list[i], p),
        this.progress, list);
      this.busy = false;
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.busy = false;
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
  }

  async cacheAll(all: boolean): Promise<string[]> {
    const p = this.params.copy();
    this.cancelled = false;
    this.busy = true;
    this.saveDone = 0;
    const list = all ? this.uris : [this.uris[this.selected]];
    this.saveTotal = all ? list.length : 0;
    const res: string[] = [];
    try {
      for (let i = 0; i < list.length; i++) {
        if (this.cancelled) {
          break;
        }
        const data = await this.produce(list[i], p);
        res.push(writeCache(this.ctx(), this.nameFor(list[i], data, i + 1), data));
        this.saveDone = i + 1;
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    } finally {
      this.busy = false;
    }
    return this.cancelled ? [] : res;
  }

  async share(): Promise<void> {
    const uris = await this.cacheAll(true);
    if (uris.length > 0) {
      await shareUris(this.ctx(), uris, this.format.mime);
      showConfetti();
    }
  }

  async copy(): Promise<void> {
    this.busy = true;
    this.saveTotal = 0;
    try {
      const data = await this.produce(this.uris[this.selected], this.params.copy());
      const src = image.createImageSource(data);
      const pm = await src.createPixelMap();
      await copyImageToClipboard(pm);
      src.release();
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    } finally {
      this.busy = false;
    }
  }

  async pickWatermarkImage(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length > 0) {
      this.edit((p: WatermarkParams) => {
        p.type.imageData = res[0];
      });
    }
  }

  // ------------------------------------------------------------------------------------------ UI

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

  @Builder
  Preview() {
    Stack() {
      if (this.preview !== undefined || this.base !== undefined) {
        Image(this.showOriginal ? this.base : (this.preview ?? this.base))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .borderRadius(12)
      }
      if (!previewsEnabled() && !this.loading && !this.showOriginal) {
        // ImageContainer with generatePreviews off draws the BadImageWidget over the picture
        BadImageWidget()
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(this.baseW > 0 ? Math.max(0.01, this.baseW / Math.max(1, this.baseH)) : 1)
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
    .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
      // detectSwipes: right = the previous image, left = the next one
      if (this.uris.length > 1) {
        if (e.offsetX < -40) {
          this.loadUri((this.selected + 1) % this.uris.length, false);
        } else if (e.offsetX > 40) {
          this.loadUri((this.selected - 1 + this.uris.length) % this.uris.length, false);
        }
      }
    }))
  }

  // HiddenWatermarkInfo: loading card, then the found text (tap copies) or image (tap opens it)
  @Builder
  HiddenInfo() {
    if (this.checkingHidden || this.hidden !== undefined) {
      Row() {
        AppIcon({ name: 'Outlined.Info', color: this.colors.onSecondaryContainer })
        Column() {
          Text(this.checkingHidden ? tr('loading') : (this.hidden?.kind === 'image' ?
          tr('hidden_watermark_image_detected') : tr('hidden_watermark_text_detected')))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSecondaryContainer)
          Text(this.checkingHidden ? tr('checking_for_hidden_watermarks') : (this.hidden?.kind === 'image' ?
          tr('this_image_was_hidden') : (this.hidden?.text ?? '')))
            .fontSize(12)
            .lineHeight(16)
            .fontColor(this.colors.onSecondaryContainer)
            .opacity(0.7)
            .maxLines(6)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        if (this.checkingHidden) {
          LoadingProgress().width(28).height(28).color(this.colors.primary)
        } else if (this.hidden?.kind === 'image') {
          Image(this.hiddenPixelMap)
            .width(48)
            .height(48)
            .borderRadius(16)
            .objectFit(ImageFit.Cover)
        } else {
          AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSecondaryContainer })
        }
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.35))
      .margin({ bottom: 8 })
      .onClick(() => {
        if (this.checkingHidden || this.hidden === undefined) {
          return;
        }
        if (this.hidden.kind === 'image') {
          this.showHiddenImage = true;
        } else {
          const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.hidden.text);
          pasteboard.getSystemPasteboard().setData(data).then(() => {
            toasts.showToast({ message: tr('copied') });
          });
        }
      })
    }
  }

  // WatermarkingTypeSelector
  @Builder
  TypeSelector() {
    Column() {
      ButtonGroup({
        title: tr('watermark_type'),
        entries: TYPE_TITLES.map((k: string) => tr(k)),
        selected: this.params.type.kind,
        onSelect: (i: number) => {
          if (i !== this.params.type.kind) {
            this.edit((p: WatermarkParams) => {
              p.type = WatermarkingType.defaultOf(i);
            });
          }
        }
      })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ bottom: 8 })
  }

  @Builder
  InfoButton(action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface })
    }
    .width(40)
    .height(40)
    .backgroundColor(Color.Transparent)
    .onClick(action)
  }

  // RoundedTextField (label, multi-line) with the info button at the end
  @Builder
  TextFieldCard(label: string, value: () => string, onValue: (v: string) => void, info: () => void) {
    Column() {
      Row() {
        Column() {
          Text(label)
            .fontSize(12)
            .fontColor(this.colors.onSurfaceVariant)
            .margin({ left: 16, top: 8 })
          TextArea({ text: value() })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding({ left: 16, right: 8, top: 2, bottom: 10 })
            .onChange((v: string) => onValue(v))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        this.InfoButton(info)
      }
      .width('100%')
      .padding({ right: 8 })
      .borderRadius(16)
      .border({ width: 1, color: this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHigh)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ bottom: 8 })
  }

  // ImageSelector (watermarking_image_sub): the picture in a rounded box, MiniEdit at the end
  @Builder
  ImageSelectorCard() {
    Row() {
      Stack() {
        TransparencyChecker()
        Image(this.params.type.imageData.startsWith('emoji_svg/') ? emojiUri(this.params.type.imageData) :
          this.params.type.imageData)
          .width(48)
          .height(48)
          .objectFit(ImageFit.Cover)
      }
      .width(48)
      .height(48)
      .borderRadius(16)
      .clip(true)

      Column() {
        Text(tr('image')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr('watermarking_image_sub'))
          .fontSize(12)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ bottom: 8 })
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        this.showImagePickDialog = true;
      }),
      TapGesture().onAction(() => {
        this.pickWatermarkImage();
      })))
  }

  // WatermarkDataSelector
  @Builder
  DataCard() {
    if (this.params.type.kind === WT_IMAGE) {
      this.ImageSelectorCard()
    } else if (this.params.type.kind === WT_STAMP_TIME) {
      this.TextFieldCard(tr('format_pattern'), () => this.params.type.format, (v: string) => {
        this.edit((p: WatermarkParams) => {
          p.type.format = v;
        });
      }, () => openUrl(JAVA_FORMAT_SPECIFICATION))
    } else {
      this.TextFieldCard(tr('text'), () => this.params.type.text, (v: string) => {
        this.edit((p: WatermarkParams) => {
          p.type.text = v;
        });
      }, () => {
        this.showPlaceholderInfo = true;
      })
    }
  }

  @Builder
  Slider(value: () => number, title: string, icon: string, min: number, max: number, decimals: number,
    radius: BorderRadiuses, apply: (p: WatermarkParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      decimals: decimals,
      radius: radius,
      containerColor: this.colors.surface,
      onValue: (v: number) => this.edit((p: WatermarkParams) => apply(p, v))
    })
  }

  @Builder
  ColorCard(title: string, value: () => number, radius: BorderRadiuses, apply: (p: WatermarkParams, c: number) =>
  void) {
    Column() {
      ColorRowSelector({
        value: value(),
        title: title,
        onChange: (c: number) => this.edit((p: WatermarkParams) => apply(p, c))
      })
    }
    .width('100%')
    .borderRadius(radius)
    .backgroundColor(this.colors.surface)
  }

  // CommonParamsContent
  @Builder
  CommonParams() {
    if (!this.params.isRepeated && !this.params.type.isStamp() && !this.params.type.isInvisible()) {
      this.Slider(() => this.params.positionX, tr('offset_x'), '', 0, 1, 2, R_TOP, (p: WatermarkParams, v: number) => {
        p.positionX = round2(v);
      })
      this.Slider(() => this.params.positionY, tr('offset_y'), '', 0, 1, 2, R_CENTER,
        (p: WatermarkParams, v: number) => {
          p.positionY = round2(v);
        })
    }
    if (!this.params.type.isStamp() && !this.params.type.isInvisible()) {
      this.Slider(() => this.params.rotation, tr('angle'), 'Rounded.TextRotationAngleup', 0, 360, 0,
        this.params.isRepeated ? R_TOP : R_CENTER, (p: WatermarkParams, v: number) => {
          p.rotation = Math.round(v);
        })
    }
    if (!this.params.type.isInvisible()) {
      this.Slider(() => this.params.alpha, tr('paint_alpha'), 'Rounded.Opacity', 0, 1, 2,
        this.params.type.isStamp() ? R_TOP : R_CENTER, (p: WatermarkParams, v: number) => {
          p.alpha = round2(v);
        })
    }
    if (!this.params.type.isStamp() && !this.params.type.isInvisible()) {
      SwitchCard({
        icon: 'Rounded.Repeat',
        title: tr('repeat_watermark'),
        subtitle: tr('repeat_watermark_sub'),
        checked: this.params.isRepeated,
        radius: R_CENTER,
        onToggle: (v: boolean) => this.edit((p: WatermarkParams) => {
          p.isRepeated = v;
        })
      })
      Column() {
        DataSelector({
          title: tr('overlay_mode'),
          icon: 'Outlined.Layers',
          entries: blendSelectorEntries().map((b: number) => BLEND_NAMES[b]),
          selected: blendSelectorEntries().indexOf(this.params.overlayMode),
          spanCount: 2,
          onSelect: (k: number) => this.edit((p: WatermarkParams) => {
            p.overlayMode = blendSelectorEntries()[k];
          })
        })
      }
      .padding(8)
      .borderRadius(R_CENTER)
      .backgroundColor(this.colors.surface)
    }
  }

  // TextParamsContent (Text, visible) and StampParamsContent share these rows
  @Builder
  TextParamsRows(stamp: boolean) {
    MarkupFontSelector({
      value: this.params.type.params.font,
      radius: R_CENTER,
      onSelect: (key: string) => this.edit((p: WatermarkParams) => {
        p.type.params.font = key;
      })
    })
    if (stamp) {
      Column() {
        DataSelector({
          title: tr('position'),
          icon: 'Outlined.Place',
          entries: POSITION_KEYS.map((k: string) => tr(k)),
          selected: this.params.type.position,
          spanCount: 2,
          selectedColor: this.colors.primary,
          selectedContentColor: this.colors.onPrimary,
          onSelect: (k: number) => this.edit((p: WatermarkParams) => {
            p.type.position = k;
          })
        })
      }
      .padding(8)
      .borderRadius(R_CENTER)
      .backgroundColor(this.colors.surface)

      this.Slider(() => this.params.type.padding, tr('padding'), '', 0, 50, 2, R_CENTER,
        (p: WatermarkParams, v: number) => {
          p.type.padding = round2(v);
        })
    }
    this.Slider(() => this.params.type.params.size, tr('watermark_size'), '', 0.01, 1, 2, R_CENTER,
      (p: WatermarkParams, v: number) => {
        p.type.params.size = round2(v);
      })
    this.ColorCard(tr('text_color'), () => this.params.type.params.color, R_CENTER,
      (p: WatermarkParams, c: number) => {
        p.type.params.color = c;
      })
    this.ColorCard(tr('background_color'), () => this.params.type.params.backgroundColor,
      stamp ? R_BOTTOM : R_CENTER, (p: WatermarkParams, c: number) => {
        p.type.params.backgroundColor = c;
      })
  }

  // DigitalParamsContent
  @Builder
  DigitalParams() {
    SwitchCard({
      icon: 'Rounded.DisabledVisible',
      title: tr('invisible_mode'),
      subtitle: tr('invisible_mode_sub'),
      checked: this.params.type.digital.isInvisible,
      radius: this.params.type.digital.isInvisible ? R_LARGE : R_BOTTOM,
      onToggle: (v: boolean) => this.edit((p: WatermarkParams) => {
        p.type.digital.isInvisible = v;
      })
    })
    if (this.params.type.digital.isInvisible) {
      SwitchCard({
        icon: 'Outlined.GraphicEq',
        title: tr('use_lsb'),
        subtitle: tr('use_lsb_sub'),
        checked: this.params.type.digital.isLSB,
        radius: R_LARGE,
        onToggle: (v: boolean) => this.edit((p: WatermarkParams) => {
          p.type.digital.isLSB = v;
        })
      })
        .margin({ top: 4 })
    }
  }

  // WatermarkParamsSelectionGroup: ExpandableItem "Properties"
  @Builder
  PropertiesGroup() {
    Column() {
      Row() {
        IconBox({ name: 'Rounded.Tune' })
        Text(tr('properties'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
          .margin({ left: 16 })
        AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
          .rotate({ angle: this.propsExpanded ? 180 : 0 })
          .animation({ duration: motion(200) })
      }
      .width('100%')
      .padding(16)
      .onClick(() => {
        this.propsExpanded = !this.propsExpanded;
      })

      if (this.propsExpanded) {
        Column({ space: 4 }) {
          this.CommonParams()
          if (this.params.type.kind === WT_TEXT && !this.params.type.isInvisible()) {
            this.TextParamsRows(false)
          }
          if (this.params.type.kind === WT_IMAGE && !this.params.type.isInvisible()) {
            this.Slider(() => this.params.type.size, tr('watermark_size'), '', 0.01, 1, 2, R_CENTER,
              (p: WatermarkParams, v: number) => {
                p.type.size = round2(v);
              })
          }
          if (!this.params.type.isStamp()) {
            this.DigitalParams()
          }
          if (this.params.type.isStamp()) {
            this.TextParamsRows(true)
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 12 })
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
    }
    .width('100%')
    .borderRadius(28)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
    .margin({ bottom: 8 })
  }

  toggleExif(): void {
    if (!this.canWriteExif() || appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
      return;
    }
    this.remember();
    this.keepExif = !this.keepExif;
  }

  @Builder
  ExifRow() {
    Row() {
      IconBox({ name: 'Outlined.Exif' })
      Column() {
        Text(tr('keep_exif')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? tr('always_clear_exif_sub') :
          (this.canWriteExif() ? tr('keep_exif_sub') : tr('image_exif_warning', this.format.title)))
          .fontSize(12)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({
        checked: this.keepExif,
        isEnabled: this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false),
        interactive: true,
        onChange: () => this.toggleExif()
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .opacity(this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? 1 : 0.5)
    .onClick(() => this.toggleExif())
  }

  @Builder
  QualityCard() {
    if (this.format.canChangeQuality) {
      Column() {
        EnhancedSliderItem({
          value: this.quality,
          title: tr('quality'),
          icon: this.quality > 80 ? 'Outlined.QualityHigh' :
            (this.quality > 40 ? 'Outlined.QualityMedium' : 'Outlined.QualityLow'),
          min: 1,
          max: 100,
          steps: 98,
          valueSuffix: ' %',
          decimals: 0,
          behaveAsContainer: false,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            this.remember();
            this.quality = Math.round(v);
          }
        })
      }
      .width('100%')
      .padding({ bottom: 6 })
      .margin({ top: 8 })
      .borderRadius(Sh.sRadius(Sh.corner(24)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    }
  }

  @Builder
  Controls() {
    Column() {
      if (this.uris.length > 1) {
        ImageCounter({
          uris: this.uris,
          selected: this.selected,
          onSelect: (i: number) => {
            this.loadUri(i, false);
          },
          onRemove: (i: number) => {
            this.onUrisChanged(this.uris.filter((_u: string, k: number) => k !== i));
          }
        })
          .margin({ bottom: 8 })
      }
      this.HiddenInfo()
      this.TypeSelector()
      this.DataCard()
      this.PropertiesGroup()
      this.ExifRow()
      this.QualityCard()
      Blank().height(8)
      FormatSelector({
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.format) {
            this.remember();
            this.format = f;
          }
        }
      })
    }
    .width('100%')
  }

  @Builder
  BottomBar() {
    Row() {
      Scroll() {
        Row() {
          ShareActions({
            canShare: this.preview !== undefined,
            onShare: () => {
              this.share();
            },
            onCopy: () => {
              this.copy();
            },
            prepareEdit: () => this.cacheAll(true)
          })
          // reset properties (ImageReset)
          this.IconBtn('Rounded.ImageReset', tr('reset_image'), () => this.base !== undefined, () => {
            this.showReset = true;
          })
          // ShowOriginalButton: hold to see the original
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.History', color: this.colors.onSurface })
          }
          .width(44)
          .height(44)
          .backgroundColor(this.showOriginal ? this.colors.secondaryContainer : Color.Transparent)
          .accessibilityText(tr('original'))
          .onTouch((e: TouchEvent) => {
            if (e.type === TouchType.Down) {
              this.showOriginal = true;
            } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
              this.showOriginal = false;
            }
          })
          Row() {
            this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
            this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
          }
          .padding(2)
          .margin({ left: 4 })
          .borderRadius(28)
          .backgroundColor(this.colors.surface)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .layoutWeight(1)
      .margin({ right: 8 })

      Row() {
        AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
      }
      .width(42)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(21)
      .backgroundColor(this.colors.tertiaryContainer)
      .shadow(fabShadow())
      .margin({ right: 8 })
      .accessibilityText(tr('pick_image_alt'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
        TapGesture().onAction(() => this.onPickMore())))

      Row() {
        AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
      }
      .width(56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(Sh.sRadius(Sh.corner(16)))
      .backgroundColor(Sh.sBg(this.colors.primaryContainer))
      .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
      .shadow(Sh.sShadow(fabShadow()))
      .accessibilityText(tr('save'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => openOneTimeSave(() => this.save())),
        TapGesture().onAction(() => {
          this.save();
        })))
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.showHiddenImage ? this.hiddenPixelMap : this.preview,
      onClose: () => {
        this.showZoom = false;
        this.showHiddenImage = false;
      }
    })
  }

  build() {
    Stack() {
      Column() {
        Column() {
          LargeTopBar({
            // TopAppBarTitle: "Loading..." while the image loads
            title: this.loading ? tr('loading') : tr('watermarking'),
            collapse: this.collapse,
            emoji: this.preview === undefined ? 'show' : ''
          }) {
            if (this.preview !== undefined) {
              this.IconBtn('Outlined.Compare', tr('compare'), () => true, () => {
                this.showCompare = true;
              })
              this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => true, () => {
                this.showZoom = true;
              })
            }
          }
        }
        .width('100%')
        .bindContentCover(this.showZoom || this.showHiddenImage, this.ZoomCover(),
          { modalTransition: ModalTransition.DEFAULT })

        if (this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState, expanded: false }) {
            this.Preview()
          }
        }
        Scroll(this.scroller) {
          Column() {
            if (!this.headerState.isBlocked) {
              ImageStickyHeader({ state: this.headerState, expanded: false }) {
                this.Preview()
              }
            }
            Column() {
              this.Controls()
            }
            .padding({ left: 20, right: 20, top: 20 })
          }
          .padding({ bottom: 100 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showCompare) {
        CompareSheet({
          before: this.base,
          after: this.preview,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }
      if (this.showReset) {
        AlertOverlay({
          icon: 'Rounded.ImageReset',
          title: tr('reset_properties'),
          text: tr('reset_properties_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.showReset = false;
          },
          onDismiss: () => {
            this.showReset = false;
          },
          onDismissButton: () => {
            this.showReset = false;
            this.update(new WatermarkParams());
          }
        })
      }
      if (this.showPlaceholderInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('watermark_filename_placeholder'),
          text: tr('watermark_filename_placeholder_sub'),
          confirmText: tr('close'),
          onConfirm: () => {
            this.showPlaceholderInfo = false;
          },
          onDismiss: () => {
            this.showPlaceholderInfo = false;
          }
        })
      }
      if (this.busy) {
        SavingOverlay({
          done: this.saveDone,
          total: this.saveTotal,
          onCancel: () => {
            this.cancelled = true;
            this.progress.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showImagePickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  // OneTimeImagePickingDialog of the ImageSelector (long press)
  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showImagePickDialog = false;
          this.pickWatermarkImage(mode);
        },
        onClose: () => {
          this.showImagePickDialog = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }
}
