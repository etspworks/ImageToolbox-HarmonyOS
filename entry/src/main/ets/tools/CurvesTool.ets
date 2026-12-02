import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, formatForExt, ImageFormatInfo, loadImage, LoadedImage,
  saveManyWithProgress, SaveProgress, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { showFailureToast, toasts } from '../common/Toast';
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
import { CompareSheet } from '../components/CompareSheet';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EditOptionTopBar } from '../components/EditOptionTopBar';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { CurvesEditor } from '../components/CurvesEditor';
import {
  ARCHIVE_EXTENSIONS, buildFilterData, CurvesFilterData, CurvesState, decodePresetBytes, encodePreset,
  filterIsIdentity, looksLikeZip, MAX_PRESET_SIZE
} from '../common/Curves';
import { runCurves } from '../common/CurvesTask';
import { extractArchive, ExtractOptions } from '../common/ArchiveEngine';
import { showConfetti } from '../common/Confetti';
import { timestamp } from '../settings/SettingsActions';

// ImageFormat.canWriteExif
const EXIF_EXTS = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'avif', 'jxl', 'jp2', 'tiff', 'tif'];
// the preview is rendered at most this many pixels on the long side (scaleUntilCanShow + the live GPU preview)
const PREVIEW_MAX = 1280;

class CurvesSnapshot {
  state: CurvesState;
  format: ImageFormatInfo;
  keepExif: boolean;

  constructor(state: CurvesState, format: ImageFormatInfo, keepExif: boolean) {
    this.state = state;
    this.format = format;
    this.keepExif = keepExif;
  }
}

function decodeUtf8(b: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(b, { stream: false });
}

// Port of CurvesContent / CurvesComponent (Tone Curves): live preview, image counter, the curves editor,
// preset import / export, Keep EXIF, image format; top bar compare + zoom; bottom bar share/copy/edit, reset,
// undo/redo, pick, save. Several images get the same curves.
@ComponentV2
export struct CurvesTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  // Single Edit's ToneCurvesEditOption: close / "Tone curves" / Done, the editor only, reset curves + show
  // original in the bottom bar and the emoji where the FAB would be
  @Param embedded: boolean = false;
  @Event onEmbeddedDone: (pm: image.PixelMap) => void = () => {
  };
  @Event onEmbeddedClose: () => void = () => {
  };
  @Local showOriginal: boolean = false;
  private embeddedBack: () => void = () => this.closeEmbedded();
  colors: ColorScheme = appSettings.colors;
  @Local selected: number = 0;
  @Local img: LoadedImage | undefined = undefined;
  @Local base: image.PixelMap | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local loading: boolean = true;
  @Local state: CurvesState = new CurvesState();
  @Local revision: number = 0;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local keepExif: boolean = false;
  @Local undoStack: CurvesSnapshot[] = [];
  @Local redoStack: CurvesSnapshot[] = [];
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local showZoom: boolean = false;
  @Local showCompare: boolean = false;
  @Local showReset: boolean = false;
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
  private baseBuf: ArrayBuffer | undefined = undefined;
  @Local baseW: number = 0;
  @Local baseH: number = 0;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };
  private backPushed: boolean = false;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    this.keepExif = appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false) &&
      !appSettings.getBool('ALWAYS_CLEAR_EXIF', false);
    if (this.embedded) {
      pushBackHandler(this.embeddedBack);
    }
    this.onUris();
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    if (this.embedded) {
      popBackHandler(this.embeddedBack);
    }
  }

  // FullscreenEditOption(canGoBack = editorState.isDefault())
  closeEmbedded(): void {
    if (this.showExit) {
      this.showExit = false;
    } else if (this.haveChanges) {
      this.showExit = true;
    } else {
      this.onEmbeddedClose();
    }
  }

  // ImageCurvesEditor imageObtainingTrigger: the curves over the full image
  async finishEmbedded(): Promise<void> {
    if (this.uris.length === 0) {
      return;
    }
    this.busy = true;
    this.saveTotal = 0;
    try {
      const filter = buildFilterData(this.state);
      const li = await loadImage(this.uris[0]);
      const pm = li.pixelMap!;
      const info = pm.getImageInfoSync();
      const w = info.size.width;
      const h = info.size.height;
      let out = pm;
      if (!filterIsIdentity(filter)) {
        const buf = new ArrayBuffer(w * h * 4);
        pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
        const res = await runCurves(buf, filter);
        out = await image.createPixelMap(res, {
          size: { width: w, height: h },
          srcPixelFormat: image.PixelMapFormat.BGRA_8888,
          pixelFormat: image.PixelMapFormat.BGRA_8888,
          alphaType: info.alphaType,
          editable: true
        });
        pm.release();
      }
      this.busy = false;
      this.setChanges(false);
      this.onEmbeddedDone(out);
    } catch (e) {
      this.busy = false;
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // setUris: the first image is loaded, its format taken, the history cleared
  @Monitor('uris')
  onUris(): void {
    this.selected = 0;
    if (this.uris.length > 0) {
      this.loadUri(0, true);
    }
  }

  setChanges(v: boolean): void {
    this.haveChanges = v;
    if (this.embedded) {
      return;
    }
    markChanged(v);
    if (v && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!v && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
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
    try {
      const li = await loadImage(this.uris[i]);
      if (!li.pixelMap) {
        throw new Error('unreadable');
      }
      this.img = li;
      if (initial) {
        this.format = formatForExt(li.ext);
      }
      // scaleUntilCanShow + the display copy the live preview is rendered from
      const pm = li.pixelMap;
      const k = Math.min(1, PREVIEW_MAX / Math.max(li.width, li.height));
      const w = Math.max(1, Math.round(li.width * k));
      const h = Math.max(1, Math.round(li.height * k));
      let small = pm;
      if (k < 1) {
        const info = pm.getImageInfoSync();
        const buf = new ArrayBuffer(pm.getPixelBytesNumber());
        await pm.readPixelsToBuffer(buf);
        small = await image.createPixelMap(buf, {
          size: { width: info.size.width, height: info.size.height },
          srcPixelFormat: info.pixelFormat,
          pixelFormat: info.pixelFormat,
          editable: true
        });
        await small.scale(w / info.size.width, h / info.size.height);
      }
      const si = small.getImageInfoSync();
      this.baseW = si.size.width;
      this.baseH = si.size.height;
      const buf = new ArrayBuffer(this.baseW * this.baseH * 4);
      small.readPixelsSync({
        pixels: buf, offset: 0, stride: this.baseW * 4,
        region: { size: { width: this.baseW, height: this.baseH }, x: 0, y: 0 }
      });
      this.baseBuf = buf;
      this.base = small;
      if (!this.embedded) {
        autoContentColors(pm);
      }
      if (initial) {
        this.undoStack = [];
        this.redoStack = [];
        this.setChanges(false);
      }
      await this.renderPreview();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.loading = false;
  }

  // the live preview: the curves over the display copy, latest state wins
  async renderPreview(): Promise<void> {
    if (this.rendering) {
      this.renderAgain = true;
      return;
    }
    if (this.baseBuf === undefined) {
      return;
    }
    this.rendering = true;
    do {
      this.renderAgain = false;
      const d = buildFilterData(this.state);
      const gen = ++this.renderGen;
      try {
        const copy = this.baseBuf.slice(0);
        const out = filterIsIdentity(d) ? copy : await runCurves(copy, d);
        const pm = await image.createPixelMap(out, {
          size: { width: this.baseW, height: this.baseH },
          srcPixelFormat: image.PixelMapFormat.BGRA_8888,
          pixelFormat: image.PixelMapFormat.BGRA_8888,
          editable: false
        });
        if (gen === this.renderGen) {
          this.preview = pm;
        }
      } catch (e) {
      }
    } while (this.renderAgain);
    this.rendering = false;
  }

  snapshot(): CurvesSnapshot {
    return new CurvesSnapshot(this.state.copy(), this.format, this.keepExif);
  }

  // beginPendingHistoryTransaction / schedulePendingHistoryCommit: one entry per burst of changes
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

  // commitHistoryFrom: an immediate single entry
  commit(): void {
    clearTimeout(this.pendingTimer);
    this.pendingTimer = -1;
    this.undoStack = this.undoStack.concat([this.snapshot()]).slice(-50);
    this.redoStack = [];
    this.setChanges(true);
  }

  applySnapshot(s: CurvesSnapshot): void {
    const st = s.state.copy();
    st.activeEditor = this.state.activeEditor;
    st.activeType = this.state.activeType;
    this.state = st;
    this.last = st.copy();
    this.revision++;
    this.format = s.format;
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

  // setCurvesState: a change of the control points. The editor changes `state` in place, so the entry before
  // the burst comes from `last` (lastControlPoints).
  onEditorChange(s: CurvesState): void {
    if (s.sameControlPoints(this.last)) {
      return;
    }
    if (this.pendingTimer < 0) {
      this.undoStack = this.undoStack.concat([new CurvesSnapshot(this.last.copy(), this.format, this.keepExif)])
        .slice(-50);
      this.redoStack = [];
    }
    clearTimeout(this.pendingTimer);
    this.pendingTimer = setTimeout(() => {
      this.pendingTimer = -1;
    }, 500);
    this.setChanges(true);
    this.last = s.copy();
    this.renderPreview();
  }

  private last: CurvesState = new CurvesState();

  resetValues(): void {
    const def = new CurvesState();
    if (this.state.sameControlPoints(def)) {
      return;
    }
    this.commit();
    def.activeEditor = this.state.activeEditor;
    def.activeType = this.state.activeType;
    this.state = def;
    this.last = def.copy();
    this.revision++;
    this.renderPreview();
  }

  // ------------------------------------------------------------------------------------------ presets

  async importPreset(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (uris.length === 0) {
        return;
      }
      const f = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      let bytes: Uint8Array;
      try {
        const size = fs.statSync(f.fd).size;
        if (size > MAX_PRESET_SIZE) {
          throw new Error('The curve preset is too large');
        }
        const buf = new ArrayBuffer(size);
        fs.readSync(f.fd, buf);
        bytes = new Uint8Array(buf);
      } finally {
        fs.closeSync(f);
      }
      const imported = await this.decodePreset(bytes);
      this.commit();
      imported.activeEditor = this.state.activeEditor;
      imported.activeType = this.state.activeType;
      this.state = imported;
      this.last = imported.copy();
      this.revision++;
      this.renderPreview();
      showConfetti();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  async decodePreset(bytes: Uint8Array): Promise<CurvesState> {
    if (bytes.length === 0) {
      throw new Error('The curve preset is empty');
    }
    if (!looksLikeZip(bytes)) {
      return decodePresetBytes(bytes, decodeUtf8);
    }
    // decodeZip: the first entry by extension priority (itcurve, xmp, lrtemplate, acv)
    let best: Uint8Array | undefined = undefined;
    let bestPriority = Number.MAX_VALUE;
    let count = 0;
    const options = new ExtractOptions();
    options.createSubfolder = false;
    await extractArchive(bytes, 'preset.zip', '', options, (segments: string[], isDir: boolean, data: Uint8Array) => {
      count++;
      if (count > 128) {
        throw new Error('The preset archive has too many files');
      }
      const name = segments.join('/');
      const fileName = segments[segments.length - 1] ?? '';
      const dot = fileName.lastIndexOf('.');
      const ext = dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
      const priority = ARCHIVE_EXTENSIONS.indexOf(ext);
      if (!isDir && !name.startsWith('__MACOSX/') && !fileName.startsWith('._') && priority >= 0) {
        if (data.length > 2 * 1024 * 1024) {
          throw new Error('A preset in the archive is too large');
        }
        if (priority < bestPriority) {
          bestPriority = priority;
          best = data;
        }
      }
    }, () => false);
    if (best === undefined) {
      throw new Error('No supported curve preset was found in the archive');
    }
    return this.decodePreset(best);
  }

  async exportPreset(): Promise<void> {
    try {
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [`ImageToolbox_Curves_${timestamp()}.itcurve`];
      const uris = await new picker.DocumentViewPicker(this.ctx()).save(opts);
      if (uris.length === 0) {
        return;
      }
      const data = new util.TextEncoder().encodeInto(encodePreset(this.state));
      const f = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
      } finally {
        fs.closeSync(f);
      }
      showConfetti();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  // ------------------------------------------------------------------------------------------ output

  // renderFullImage: the curves over the full-size image, encoded in the chosen format
  async produce(uri: string, filter: CurvesFilterData): Promise<ArrayBuffer> {
    const li = await loadImage(uri);
    const pm = li.pixelMap!;
    const info = pm.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    let out = pm;
    if (!filterIsIdentity(filter)) {
      const buf = new ArrayBuffer(w * h * 4);
      pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
      const res = await runCurves(buf, filter);
      out = await image.createPixelMap(res, {
        size: { width: w, height: h },
        srcPixelFormat: image.PixelMapFormat.BGRA_8888,
        pixelFormat: image.PixelMapFormat.BGRA_8888,
        alphaType: info.alphaType,
        editable: true
      });
    }
    let data = await encodeFormat(out, this.format, 100);
    if (out !== pm) {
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
    const filter = buildFilterData(this.state);
    const list = this.uris.slice();
    const names = list.map((u: string, i: number) => constructImageFilename(SaveTarget.of(u, 0, 0, this.format.ext,
      i + 1)));
    this.progress = new SaveProgress();
    this.progress.onProgress = (done: number, total: number) => {
      this.busy = true;
      this.saveDone = done;
      this.saveTotal = total;
    };
    try {
      const n = await saveManyWithProgress(this.ctx(), names, (i: number) => this.produce(list[i], filter),
        this.progress, list);
      this.busy = false;
      if (n > 0) {
        this.setChanges(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.busy = false;
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
  }

  async cacheAll(all: boolean): Promise<string[]> {
    const filter = buildFilterData(this.state);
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
        const data = await this.produce(list[i], filter);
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
    const filter = buildFilterData(this.state);
    this.busy = true;
    this.saveTotal = 0;
    try {
      const data = await this.produce(this.uris[this.selected], filter);
      const src = image.createImageSource(data);
      const pm = await src.createPixelMap();
      await copyImageToClipboard(pm);
      src.release();
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
    } finally {
      this.busy = false;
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
      if (this.preview !== undefined) {
        Image(this.showOriginal && this.base !== undefined ? this.base : this.preview)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          // ImageCurvesEditor(Separate) in Single Edit: shapes.extraSmall, no container
          .borderRadius(this.embedded ? 4 : 12)
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(this.baseW > 0 ? Math.max(0.01, this.baseW / Math.max(1, this.baseH)) : 1)
    .padding(this.embedded ? 0 : 4)
    .borderRadius(16)
    .backgroundColor(this.embedded ? Color.Transparent : this.colors.surfaceContainerLow)
    .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
      // detectSwipes: right = the image on the left, left = the image on the right (wrapping)
      if (this.uris.length > 1) {
        if (e.offsetX < -40) {
          this.loadUri((this.selected + 1) % this.uris.length, false);
        } else if (e.offsetX > 40) {
          this.loadUri((this.selected - 1 + this.uris.length) % this.uris.length, false);
        }
      }
    }))
  }

  // CurvesPresetImportExport
  @Builder
  PresetButton(icon: string, title: string, left: boolean, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
    }
    .layoutWeight(1)
    .height('100%')
    .padding(16)
    .borderRadius(left ? { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 } :
      { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
    .backgroundColor(this.colors.surface)
    .onClick(action)
  }

  @Builder
  PresetCard() {
    Row({ space: 4 }) {
      this.PresetButton('Rounded.FileImport', tr('import_word'), true, () => {
        this.importPreset();
      })
      this.PresetButton('Rounded.FileExport', tr('export'), false, () => {
        this.exportPreset();
      })
    }
    .width('100%')
    .height(80)
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  // SaveExifWidget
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

  toggleExif(): void {
    if (!this.canWriteExif() || appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
      return;
    }
    this.commit();
    this.keepExif = !this.keepExif;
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
            const list = this.uris.slice();
            list.splice(i, 1);
            this.onUrisChanged(list);
          }
        })
          .margin({ bottom: 8 })
      }
      Column() {
        CurvesEditor({
          state: this.state,
          revision: this.revision,
          scopeImage: this.preview,
          edgePadding: this.embedded ? 0 : 16,
          onChange: (s: CurvesState) => this.onEditorChange(s)
        })
      }
      .width('100%')
      .borderRadius(28)
      .border(this.embedded ? { width: 0 } : containerBorder(this.colors))
      .backgroundColor(this.embedded ? Color.Transparent : this.colors.surfaceContainerLow)

      if (!this.embedded) {
        Blank().height(16)
        this.PresetCard()
        Blank().height(16)
        this.ExifRow()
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
    }
    .width('100%')
  }

  // FullscreenEditOption bottom bar: reset curves + ShowOriginalButton, the emoji in the FAB slot
  @Builder
  EmbeddedBottomBar() {
    Row() {
      this.IconBtn('Rounded.ImageReset', tr('reset_image'), () => true, () => {
        this.showReset = true;
      })
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.History', color: this.showOriginal ? this.colors.onSecondaryContainer :
        this.colors.onSurface })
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
      Blank()
      TopAppBarEmoji({ allowMultiple: false, endPadding: 0 })
        .margin({ top: 8 })
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  BottomBar() {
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
      this.IconBtn('Rounded.ImageReset', tr('reset_image'), () => this.preview !== undefined, () => {
        this.showReset = true;
      })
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
        LongPressGesture({ duration: 400 }).onAction(() => {
          openOneTimeSave(() => this.save());
        }),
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
      pixelMap: this.preview,
      onClose: () => {
        this.showZoom = false;
      }
    })
  }

  build() {
    Stack() {
      Column() {
        if (this.embedded) {
          EditOptionTopBar({
            title: tr('tone_curves'),
            showDone: !this.showOriginal,
            onClose: () => this.closeEmbedded(),
            onDone: () => {
              this.finishEmbedded();
            }
          })
        } else {
        Column() {
          LargeTopBar({
            title: tr('tone_curves'),
            collapse: this.collapse,
            emoji: this.preview === undefined ? 'show' : '',
            onBack: () => {
              if (this.haveChanges) {
                this.showExit = true;
              } else {
                AppNav.forceBack();
              }
            }
          }) {
            if (this.img !== undefined) {
              this.IconBtn('Outlined.Compare', tr('compare'), () => this.preview !== undefined, () => {
                this.showCompare = true;
              })
              this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => this.preview !== undefined, () => {
                this.showZoom = true;
              })
            }
          }
        }
        .width('100%')
        .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })
        }

        if (this.embedded) {
          // ImageCurvesEditor(layout = Separate): the picture over the curves editor, 36 dp sides
          Column({ space: 16 }) {
            Stack() {
              this.Preview()
            }
            .width('100%')
            .layoutWeight(1)
            Column() {
              this.Controls()
            }
            .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 36, right: 36, top: 16, bottom: 16 })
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

        if (this.embedded) {
          this.EmbeddedBottomBar()
        } else {
          this.BottomBar()
        }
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
          // ToneCurvesEditOption: ResetDialog(reset_curves / reset_curves_sub)
          title: this.embedded ? tr('reset_curves') : tr('reset_image'),
          text: this.embedded ? tr('reset_curves_sub') : tr('reset_image_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.showReset = false;
          },
          onDismissButton: () => {
            this.showReset = false;
            this.resetValues();
          },
          onDismiss: () => {
            this.showReset = false;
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
            if (this.embedded) {
              this.onEmbeddedClose();
            } else {
              AppNav.forceBack();
            }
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
  }
}
