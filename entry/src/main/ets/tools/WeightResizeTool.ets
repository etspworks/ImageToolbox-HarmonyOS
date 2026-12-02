import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, formatForExt, humanSize, ImageFormatInfo, loadImage, LoadedImage,
  saveManyWithPicker, scaleByMaxBytes, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { showToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { containerBorder, fabShadow } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { IconBox } from '../components/IconBox';
import { ImageCounter } from '../components/ImageCounter';
import { ZoomView } from '../components/ZoomView';
import { ModalSheet } from '../components/ModalSheet';
import { ScaleModeSelector, ScaleModesInfo } from '../components/ScaleModeSelector';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { picker } from '@kit.CoreFileKit';
import { skippedImagesHost } from '../common/SkippedImages';

// ObjectSaver key of WeightResizeComponent.saveIfSmaller
const K_SAVE_IF_SMALLER = 'fast_WeightResizeComponentSaveIfSmaller';

// ImageFormatGroup.entries - Png + Custom("PNG Lossless", [Png.Lossless]) (at the end)
const PNG_LOSSLESS: ImageFormatInfo = new ImageFormatInfo('PNG Lossless', 'image/png', 'png', false, 0, 'PNG Lossless');
const WEIGHT_FORMATS: ImageFormatInfo[] = FORMATS.filter((f: ImageFormatInfo) => f.title !== 'PNG')
  .concat([PNG_LOSSLESS]);

function weightFormatFor(ext: string): ImageFormatInfo {
  const f = formatForExt(ext);
  return f.title === 'PNG' ? PNG_LOSSLESS : (WEIGHT_FORMATS.find((w: ImageFormatInfo) => w === f) ?? f);
}

// SettingsState.presets (default 100..50)
function presetValues(): number[] {
  const raw = appSettings.str('presets', '');
  const list = raw.split('*').map((s: string) => parseInt(s, 10)).filter((n: number) => !Number.isNaN(n));
  return list.length > 0 ? list : [100, 90, 80, 70, 60, 50];
}

class WeightSnapshot {
  scaleMode: number;
  colorSpace: number;
  preset: number;
  handMode: boolean;
  maxKb: number;
  format: ImageFormatInfo;
  keepExif: boolean;

  constructor(scaleMode: number, colorSpace: number, preset: number, handMode: boolean, maxKb: number,
    format: ImageFormatInfo, keepExif: boolean) {
    this.scaleMode = scaleMode;
    this.colorSpace = colorSpace;
    this.preset = preset;
    this.handMode = handMode;
    this.maxKb = maxKb;
    this.format = format;
    this.keepExif = keepExif;
  }
}

// Port of WeightResizeContent / WeightResizeComponent / AndroidWeightImageScaler: "Size X" title (the image encoded
// in the chosen format), preview (swipe between images), image counter, hand mode = "Max size in KB" field, else the
// percentage presets (of each file's size), "Save if smaller" (kept), Keep EXIF, the lossless-format warning, format
// selector (PNG = "PNG Lossless" only), scale mode; bottom bar: pan-mode toggle, share/copy/edit, undo/redo, pick,
// save (visible once a target is set). Files already under the target are skipped unless "Save if smaller".
@ComponentV2
export struct WeightResizeTool {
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
  @Local imageSize: number = 0;
  @Local loading: boolean = true;
  @Local handMode: boolean = true;
  @Local maxKb: number = 0;
  @Local maxText: string = '';
  @Local preset: number = -1;
  @Local saveIfSmaller: boolean = false;
  @Local keepExif: boolean = false;
  @Local format: ImageFormatInfo = PNG_LOSSLESS;
  @Local scaleMode: number = 2;
  @Local colorSpace: number = 0;
  @Local undoStack: WeightSnapshot[] = [];
  @Local redoStack: WeightSnapshot[] = [];
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local showZoom: boolean = false;
  @Local showPresetInfo: boolean = false;
  @Local showScaleInfo: boolean = false;
  @Local skipped: string[] = [];
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private cancelled: boolean = false;
  private pendingTimer: number = -1;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };
  private backPushed: boolean = false;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    // SaveExifWidget: exifWidgetInitialState turns "keep EXIF" on when the screen opens
    this.keepExif = appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false);
    this.saveIfSmaller = appSettings.getBool(K_SAVE_IF_SMALLER, false);
    this.scaleMode = appSettings.num('IMAGE_SCALE_MODE', 2);
    this.colorSpace = appSettings.num('IMAGE_SCALE_COLOR_SPACE', 0);
    this.onUris();
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // setUris: history and changes cleared, the first image loaded
  @Monitor('uris')
  onUris(): void {
    this.undoStack = [];
    this.redoStack = [];
    this.setChanges(false);
    this.selected = 0;
    if (this.uris.length > 0) {
      this.selectUri(0, true);
    }
  }

  setChanges(v: boolean): void {
    this.haveChanges = v;
    markChanged(v);
    // shouldDisableBackHandler = !haveChanges
    if (v && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!v && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  async selectUri(i: number, detectFormat: boolean = false): Promise<void> {
    if (i < 0 || i >= this.uris.length) {
      return;
    }
    this.selected = i;
    this.loading = true;
    try {
      const li = await loadImage(this.uris[i]);
      this.img = li;
      if (detectFormat) {
        this.format = weightFormatFor(li.ext);
      }
      autoContentColors(li.pixelMap);
      await this.updateImageSize();
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.loading = false;
  }

  // calculateImageSize(image, ImageInfo(imageFormat))
  async updateImageSize(): Promise<void> {
    if (!this.img?.pixelMap) {
      return;
    }
    try {
      const data = await encodeFormat(this.img.pixelMap, this.format, 100);
      this.imageSize = data.byteLength;
    } catch (e) {
      this.imageSize = this.img.size;
    }
  }

  // no picked image could be read (bitmap == null): the source shows its "Pick image to start" placeholder
  noImage(): boolean {
    return this.img === undefined && !this.loading;
  }

  @Builder
  Placeholder() {
    Column() {
      Stack() {
        Path()
          .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
          .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
          .stroke(Color.Transparent)
          .width(100)
          .height(100)
        AppIcon({
          name: 'TwoTone.ImageWeight',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(tr('pick_image'))
        .fontSize(16)
        .fontColor(this.colors.onSurfaceVariant)
        .padding(16)
    }
    .padding({ left: 4, right: 4, top: 20, bottom: 0 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
    .margin({ top: 20 })
    .onClick(() => this.onPickMore())
  }

  canSave(): boolean {
    return this.img !== undefined && ((this.maxKb !== 0 && this.handMode) || (!this.handMode && this.preset !== -1));
  }

  snapshot(): WeightSnapshot {
    return new WeightSnapshot(this.scaleMode, this.colorSpace, this.preset, this.handMode, this.maxKb, this.format,
      this.keepExif);
  }

  // beginPendingHistoryTransaction / schedulePendingHistoryCommit (one entry per burst)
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
    this.setChanges(true);
  }

  apply(s: WeightSnapshot): void {
    this.scaleMode = s.scaleMode;
    this.colorSpace = s.colorSpace;
    this.preset = s.preset;
    this.handMode = s.handMode;
    this.maxKb = s.maxKb;
    this.maxText = s.maxKb > 0 ? `${s.maxKb}` : '';
    const fmtChanged = s.format !== this.format;
    this.format = s.format;
    this.keepExif = s.keepExif;
    if (fmtChanged) {
      this.updateImageSize();
    }
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const prev = this.undoStack[this.undoStack.length - 1];
    this.redoStack = this.redoStack.concat([this.snapshot()]);
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.apply(prev);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const next = this.redoStack[this.redoStack.length - 1];
    this.undoStack = this.undoStack.concat([this.snapshot()]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(next);
  }

  fileSize(uri: string): number {
    try {
      const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const s = fs.statSync(f.fd).size;
      fs.closeSync(f);
      return s;
    } catch (e) {
      return 0;
    }
  }

  // scaleByMaxBytes for one picked image (hand mode: the typed KB; else preset % of the file size)
  async produce(uri: string): Promise<ArrayBuffer | undefined> {
    const li = await loadImage(uri);
    if (!li.pixelMap) {
      throw new Error('unreadable');
    }
    const maxBytes = this.handMode ? this.maxKb * 1024 : Math.trunc(this.fileSize(uri) * (this.preset / 100));
    let data = await scaleByMaxBytes(li.pixelMap, this.format, maxBytes, this.saveIfSmaller, this.scaleMode,
      this.colorSpace);
    li.pixelMap.release();
    if (data && this.keepExif) {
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

  // saveBitmaps: every image is made first (the loading dialog counts them), the skipped ones are listed in the
  // skipped-images sheet, the rest go through one system save dialog
  async save(): Promise<void> {
    this.cancelled = false;
    this.busy = true;
    this.saveDone = 0;
    this.saveTotal = this.uris.length;
    const outs: ArrayBuffer[] = [];
    const names: string[] = [];
    const originals: string[] = [];
    const skipped: string[] = [];
    let failures = 0;
    for (let i = 0; i < this.uris.length; i++) {
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 60));
      if (this.cancelled) {
        this.busy = false;
        return;
      }
      try {
        const data = await this.produce(this.uris[i]);
        if (data === undefined) {
          skipped.push(this.uris[i]);
        } else {
          outs.push(data);
          names.push(this.nameFor(this.uris[i], data, i + 1));
          originals.push(this.uris[i]);
        }
      } catch (e) {
        failures++;
      }
      this.saveDone = i + 1;
    }
    this.busy = false;
    if (failures > 0) {
      toasts.showToast({ message: tr('smth_went_wrong', '') });
    }
    if (outs.length > 0) {
      try {
        const n = await saveManyWithPicker(this.ctx(), names, async (i: number) => outs[i], originals);
        if (n > 0) {
          this.setChanges(false);
          toasts.showToast({ message: tr('saved_to_custom') });
        }
      } catch (e) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    }
    if (skipped.length > 0) {
      // parseSaveResults: "Files skipped: N" (one result: "Saving skipped") + the skipped-images sheet
      showToast(this.uris.length === 1 ? tr('skipped_saving') : tr('skipped_saving_count', `${skipped.length}`),
        'Outlined.Info');
      skippedImagesHost.show(skipped);
    }
  }

  async cacheAll(all: boolean): Promise<string[]> {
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
        const data = await this.produce(list[i]);
        if (data) {
          res.push(writeCache(this.ctx(), this.nameFor(list[i], data, i + 1), data));
        }
        this.saveDone = i + 1;
      }
    } catch (e) {
    } finally {
      this.busy = false;
    }
    return res;
  }

  async share(): Promise<void> {
    const uris = await this.cacheAll(true);
    if (uris.length > 0) {
      await shareUris(this.ctx(), uris, this.format.mime);
    }
  }

  async copy(): Promise<void> {
    this.busy = true;
    this.saveTotal = 0;
    try {
      const data = await this.produce(this.uris[this.selected]);
      if (data) {
        const src = image.createImageSource(data);
        const pm = await src.createPixelMap();
        await copyImageToClipboard(pm);
        src.release();
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
    } finally {
      this.busy = false;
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

  @Builder
  Preview() {
    Stack() {
      if (!previewsEnabled() && !this.loading) {
        // generatePreviews off: no preview bitmap, ImageContainer shows only the BadImageWidget
        BadImageWidget()
      } else if (this.img?.pixelMap) {
        Image(this.img.pixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .borderRadius(12)
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(this.img ? Math.max(0.01, this.img.width / Math.max(1, this.img.height)) : 1)
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
    .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
      // detectSwipes: right = left uri, left = right uri (wrapping)
      if (this.uris.length > 1) {
        if (e.offsetX < -40) {
          this.selectUri((this.selected + 1) % this.uris.length);
        } else if (e.offsetX > 40) {
          this.selectUri((this.selected - 1 + this.uris.length) % this.uris.length);
        }
      }
    }))
  }

  // ScaleModesInfo through a member @Builder: a global @Builder called straight from a @BuilderParam lambda
  // runs without its component (this === undefined) and throws, which opened the crash screen
  @Builder
  ScaleInfoContent() {
    ScaleModesInfo(this.colors)
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(toggle)
  }

  // PresetSelector(includeTelegramOption = false, isBytesResize = true)
  @Builder
  Presets() {
    Column({ space: 8 }) {
      Row() {
        Text(tr('presets'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Stack() {
          AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface, iconSize: 18 })
        }
        .width(28)
        .height(28)
        .borderRadius(14)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .margin({ left: 8 })
        .onClick(() => {
          this.showPresetInfo = true;
        })
      }

      Scroll() {
        Row({ space: 8 }) {
          ForEach(presetValues(), (p: number) => {
            Text(`${p}`)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.preset === p ? this.colors.onSecondary : this.colors.onSurface)
              .width(48)
              .height(48)
              .textAlign(TextAlign.Center)
              .borderRadius(12)
              .backgroundColor(this.preset === p ? this.colors.secondary : this.colors.surfaceContainerHigh)
              .onClick(() => {
                if (this.preset !== p) {
                  this.remember();
                  this.preset = p;
                }
              })
          }, (p: number) => `${p}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .padding(12)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  MaxField() {
    Column() {
      Column() {
        if (this.maxText.length > 0) {
          Text(tr('max_bytes'))
            .fontSize(12)
            .fontColor(this.colors.primary)
            .margin({ left: 16, top: 6 })
        }
        TextInput({ text: this.maxText, placeholder: tr('max_bytes') })
          .type(InputType.Number)
          .enabled(this.img !== undefined)
          .fontColor(this.colors.onSurface)
          .placeholderColor(this.colors.onSurfaceVariant)
          .backgroundColor(Color.Transparent)
          .height(this.maxText.length > 0 ? 40 : 64)
          .onChange((v: string) => {
            // restrict(1_000_000)
            const digits = v.replace(/[^0-9]/g, '');
            const n = Math.min(1000000, parseInt(digits) || 0);
            this.maxText = digits.length > 0 ? `${n}` : '';
            if (n !== this.maxKb) {
              this.remember();
              this.maxKb = n;
            }
          })
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .height(64)
      .borderRadius(16)
      .border({ width: 1, color: this.colors.outline })
      .backgroundColor(this.colors.surfaceContainer)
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
    Column({ space: 8 }) {
      if (this.uris.length > 1) {
        ImageCounter({
          uris: this.uris,
          selected: this.selected,
          onSelect: (i: number) => {
            this.selectUri(i);
          },
          onRemove: (i: number) => {
            const list = this.uris.slice();
            list.splice(i, 1);
            this.onUrisChanged(list);
          }
        })
      }
      if (this.handMode) {
        this.MaxField()
      } else {
        this.Presets()
      }
      this.SwitchRow('Outlined.PhotoSizeSelectSmall', tr('save_if_smaller'), tr('save_if_smaller_sub'),
        () => this.saveIfSmaller, () => {
          this.saveIfSmaller = !this.saveIfSmaller;
          appSettings.put(K_SAVE_IF_SMALLER, this.saveIfSmaller);
        })
      this.SwitchRow('Rounded.Exif', tr('keep_exif'), tr('keep_exif_sub'), () => this.keepExif, () => {
        this.remember();
        this.keepExif = !this.keepExif;
      })
      // ImageFormatAlert: formats without a compression value
      if (!this.format.canChangeQuality) {
        Text(tr('warning_bytes', this.format.title))
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .lineHeight(14)
          .textAlign(TextAlign.Center)
          .fontColor(hexAlpha(this.colors.onErrorContainer, 0.5))
          .width('100%')
          .padding(8)
          .borderRadius(16)
          .border({ width: 1, color: hexAlpha(this.colors.onErrorContainer, 0.4) })
          .backgroundColor(hexAlpha(this.colors.errorContainer, 0.7))
          .margin({ top: 8, bottom: 8 })
      }
      FormatSelector({
        formats: WEIGHT_FORMATS,
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.format) {
            this.remember();
            this.format = f;
            this.updateImageSize();
          }
        }
      })
      ScaleModeSelector({
        value: this.scaleMode,
        colorSpace: this.colorSpace,
        onChange: (v: number, c: number) => {
          if (v !== this.scaleMode || c !== this.colorSpace) {
            this.remember();
            this.scaleMode = v;
            this.colorSpace = c;
          }
        },
        onInfo: () => {
          this.showScaleInfo = true;
        }
      })
    }
    .width('100%')
  }

  @Builder
  BottomBar() {
    Row() {
      // PanModeButton (hand mode = the KB text field)
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: this.handMode ? 'Rounded.FrontHand' : 'Outlined.FrontHand',
          color: this.handMode ? this.colors.onPrimary : this.colors.onSurface
        })
      }
      .width(48)
      .height(48)
      .backgroundColor(this.handMode ? this.colors.primary : Color.Transparent)
      .border({ width: 1, color: this.colors.outlineVariant })
      .accessibilityText(tr('draw'))
      .onClick(() => {
        this.remember();
        this.handMode = !this.handMode;
      })
      if (!this.noImage()) {
        ShareActions({
          canShare: this.canSave(),
          onShare: () => {
            this.share();
          },
          onCopy: () => {
            this.copy();
          },
          prepareEdit: () => this.cacheAll(true)
        })
      }
      Row() {
        this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
        this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
      }
      .padding(2)
      .margin({ left: 4 })
      .borderRadius(28)
      .backgroundColor(this.colors.surface)

      Blank()
      Row() {
        AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
      }
      .width(this.canSave() ? 42 : 56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(Sh.sRadius(Sh.corner(16)))
      .backgroundColor(Sh.sBg(this.colors.tertiaryContainer))
      .drawModifier(Sh.shaped(Sh.corner(16), this.colors.tertiaryContainer, undefined, fabShadow()))
      .shadow(Sh.sShadow(fabShadow()))
      .margin({ right: this.canSave() ? 8 : 0 })
      .accessibilityText(tr('pick_image_alt'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
        TapGesture().onAction(() => this.onPickMore())))
      if (this.canSave()) {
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
          LongPressGesture({ duration: 400 }).onAction(() => {
            openOneTimeSave(() => this.save());
          }),
          TapGesture().onAction(() => {
            this.save();
          })))
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.img?.pixelMap,
      onClose: () => {
        this.showZoom = false;
      }
    })
  }

  // SkippedImagesSheet
  @Builder
  SkippedContent() {
    Column({ space: 4 }) {
      Text(tr('skipped_images_warning'))
        .fontSize(12)
        .fontColor(hexAlpha(this.colors.onSecondaryContainer, 0.8))
        .width('100%')
        .padding(12)
        .borderRadius(16)
        .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.8))
        .margin({ bottom: 4 })
      ForEach(this.skipped, (u: string) => {
        Row() {
          Image(u).width(68).height(68).objectFit(ImageFit.Cover).borderRadius(4)
          Text(decodeURIComponent(u).split('/').pop() ?? u)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
            .margin({ left: 12 })
        }
        .width('100%')
        .padding(10)
        .alignItems(VerticalAlign.Top)
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainer)
      }, (u: string) => u)
    }
    .padding(16)
  }

  build() {
    Stack() {
      Column() {
        Column() {
        LargeTopBar({
          title: this.noImage() ? tr('by_bytes_resize') : tr('size', humanSize(this.imageSize)),
          collapse: this.collapse,
          emoji: this.noImage() ? 'show' : '',
          onBack: () => {
            if (this.haveChanges) {
              this.showExit = true;
            } else {
              AppNav.forceBack();
            }
          }
        }) {
          if (!this.noImage()) {
            this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => this.img !== undefined, () => {
              this.showZoom = true;
            })
          }
        }
        }
        .width('100%')
        .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

        if (this.noImage()) {
          Column() {
            this.Placeholder()
          }
          .width('100%')
          .layoutWeight(1)
        } else {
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
        }

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showPresetInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('presets'),
          text: tr('presets_sub_bytes'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.showPresetInfo = false;
          },
          onDismiss: () => {
            this.showPresetInfo = false;
          }
        })
      }
      if (this.showScaleInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('scale_mode'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.showScaleInfo = false;
          },
          onDismiss: () => {
            this.showScaleInfo = false;
          },
          content: () => {
            this.ScaleInfoContent()
          }
        })
      }
      if (this.skipped.length > 0) {
        ModalSheet({
          titleIcon: 'Outlined.WarningAmber',
          title: tr('skipped_saving_count', `${this.skipped.length}`),
          confirmText: tr('close'),
          onConfirm: () => {
            this.skipped = [];
          },
          onDismiss: () => {
            this.skipped = [];
          },
          content: () => {
            this.SkippedContent()
          }
        })
      }
      if (this.showExit) {
        AlertOverlay({
          icon: 'Outlined.Save',
          title: tr('image_not_saved'),
          text: tr('image_not_saved_sub'),
          confirmText: tr('stay'),
          dismissText: tr('exit'),
          onConfirm: () => {
            this.showExit = false;
          },
          onDismiss: () => {
            this.showExit = false;
          },
          onDismissButton: () => {
            this.showExit = false;
            AppNav.forceBack();
          }
        })
      }
      if (this.busy) {
        SavingOverlay({
          done: this.saveDone,
          total: this.saveTotal,
          onCancel: () => {
            this.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
