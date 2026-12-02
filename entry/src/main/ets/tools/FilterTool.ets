import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, formatForExt, ImageFormatInfo, loadImage, LoadedImage,
  saveManyWithProgress, SaveProgress, shareUris, writeCache
} from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { FormatSelector } from '../components/FormatSelector';
import { showFailureToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { EditOptionTopBar } from '../components/EditOptionTopBar';
import { TransparencyChecker } from '../components/Checker';
import { BottomScaffold } from '../components/BottomScaffold';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { IconBox } from '../components/IconBox';
import { ImageCounter } from '../components/ImageCounter';
import { ZoomView } from '../components/ZoomView';
import { CompareSheet } from '../components/CompareSheet';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { computeHistogram, HistogramChart, HistogramData } from '../components/Histogram';
import { ModalSheet } from '../components/ModalSheet';
import { FilterItemView } from '../components/FilterItemView';
import { AddFiltersSheet } from '../components/AddFiltersSheet';
import { renderSeamMask, SeamCarvingMaskSheet } from '../components/SeamCarvingMask';
import { PathPaint } from '../common/draw/DrawTypes';
import { TemplateCreationSheet, TemplateInfoSheet, TemplateManagerPage } from '../components/FilterTemplateSheets';
import { TemplateFilter } from '../common/filters/FilterTemplates';
import { applyMasks, FilterMask } from '../common/filters/FilterMask';
import { AddEditMaskSheet, MaskItemView, PathPaintPreview } from '../components/MaskSheets';
import { FILTER_SPECS } from '../common/filters/FilterSpecs';
import { FilterInstance, toSteps } from '../common/filters/FilterModel';
import { applyChain, cancelPreviewChain, setShaderRenderer } from '../common/filters/FilterTask';
import { ShaderRendererController, ShaderWebHost } from '../components/ShaderRenderer';
import { showConfetti } from '../common/Confetti';
import { byIndex, CIRCLE, corner, sBg, sBorder, shaped, sRadius, sShadow } from '../components/Shapes';
import { PickColorFromImageSheet } from '../components/PickColorFromImageSheet';
import { humanSize } from '../common/ImageCore';
import { OneTimePickContent } from '../components/OneTimePickDialog';

const EXIF_EXTS = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'avif', 'jxl', 'jp2', 'tiff', 'tif'];
// the live preview is rendered from a copy at most this many pixels on the long side
const PREVIEW_MAX = 900;

const TYPE_NONE = 0;
const TYPE_BASIC = 1;
// Screen.Filter.Type.Masking: one image, a list of masks each with its own filters
const TYPE_MASK = 2;
const NO_SHEET = -2;
const NEW_MASK = -1;

class FiltersSnapshot {
  filters: FilterInstance[];
  masks: FilterMask[];
  format: ImageFormatInfo;
  quality: number;
  keepExif: boolean;

  constructor(filters: FilterInstance[], masks: FilterMask[], format: ImageFormatInfo, quality: number,
    keepExif: boolean) {
    this.filters = filters;
    this.masks = masks;
    this.format = format;
    this.quality = quality;
    this.keepExif = keepExif;
  }
}

// Port of feature/filters FiltersContent / FiltersComponent: no data -> Filter / Mask Filter / Manage Templates
// cards; Basic type: preview with swipes between images, image counter, histogram, the filter list (FilterItem
// per filter, Add filter button, Create template), Keep EXIF, quality, image format; top bar compare + zoom;
// bottom bar share/copy/edit, show original, reorder (2+ filters), undo/redo, pick, save.
@ComponentV2
export struct FilterTool {
  @Param initialUris: string[] = [];
  // Single Edit's FilterEditOption: close / "Filter" / Done (with filters), the filter list only, "Add filter"
  // (or the pipette) in the bottom bar and the add filter FAB
  @Param embedded: boolean = false;
  @Event onEmbeddedDone: (pm: image.PixelMap) => void = () => {
  };
  @Event onEmbeddedClose: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local type: number = TYPE_NONE;
  @Local uris: string[] = [];
  @Local selected: number = 0;
  @Local img: LoadedImage | undefined = undefined;
  @Local base: image.PixelMap | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local histogram: HistogramData | undefined = undefined;
  @Local loading: boolean = false;
  @Local filters: FilterInstance[] = [];
  @Local masks: FilterMask[] = [];
  // the mask sheet: NO_SHEET, NEW_MASK or the index of the edited mask
  @Local maskSheet: number = NO_SHEET;
  // the mask whose "Add filter" sheet is open / whose removal is asked
  @Local maskAddFor: number = -1;
  @Local maskRemove: number = -1;
  @Local revision: number = 0;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local keepExif: boolean = false;
  @Local undoStack: FiltersSnapshot[] = [];
  @Local redoStack: FiltersSnapshot[] = [];
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local showZoom: boolean = false;
  @Local showCompare: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local showOriginal: boolean = false;
  @Local sheetOpen: boolean = false;
  @Local showAdd: boolean = false;
  @Local templatesVersion: number = 0;
  @Local templateInfo: TemplateFilter | undefined = undefined;
  @Local templateCreation: boolean = false;
  @Local templateInitial: TemplateFilter | undefined = undefined;
  @Local showTemplateManager: boolean = false;
  @Local showReorder: boolean = false;
  // the SeamCarving filter whose mask is being drawn (-1 = none)
  @Local seamMaskIndex: number = -1;
  @Local showSelectionPicker: boolean = false;
  @Local showPipette: boolean = false;
  @Local pipetteColor: number = 0xFF000000;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  @Local baseW: number = 0;
  @Local baseH: number = 0;
  private tempUris: string[] = [];
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private cancelled: boolean = false;
  private pendingTimer: number = -1;
  private renderGen: number = 0;
  private rendering: boolean = false;
  private renderAgain: boolean = false;
  private autoPicked: boolean = false;
  private qualityDragging: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };
  private typeBackHandler: () => void = () => this.clearType();
  private backPushed: boolean = false;
  private typePushed: boolean = false;

  private shaderRenderer: ShaderRendererController = new ShaderRendererController();

  aboutToAppear(): void {
    setShaderRenderer(this.shaderRenderer);
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    if (this.initialUris.length > 0) {
      this.setBasic(this.initialUris);
    }
    // FilterEditOption: LaunchedEffect(visible) { if (filterList.isEmpty()) showFilterSheet = true }
    if (this.embedded) {
      this.showAdd = true;
    }
  }

  aboutToDisappear(): void {
    setShaderRenderer(undefined);
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    if (this.typePushed) {
      popBackHandler(this.typeBackHandler);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // ------------------------------------------------------------------------------------------ type / images

  setBasic(uris: string[]): void {
    if (uris.length === 0) {
      return;
    }
    this.uris = uris;
    this.type = TYPE_BASIC;
    this.filters = [];
    this.undoStack = [];
    this.redoStack = [];
    this.keepExif = appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false) &&
      !appSettings.getBool('ALWAYS_CLEAR_EXIF', false);
    this.setChanges(false);
    if (!this.typePushed) {
      pushBackHandler(this.typeBackHandler);
      this.typePushed = true;
    }
    this.loadUri(0, true);
  }

  // Screen.Filter.Type.Masking(uri)
  setMask(uri: string): void {
    this.uris = [uri];
    this.type = TYPE_MASK;
    this.filters = [];
    this.masks = [];
    this.undoStack = [];
    this.redoStack = [];
    this.keepExif = appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false) &&
      !appSettings.getBool('ALWAYS_CLEAR_EXIF', false);
    this.setChanges(false);
    if (!this.typePushed) {
      pushBackHandler(this.typeBackHandler);
      this.typePushed = true;
    }
    this.loadUri(0, true);
  }

  async pickMask(mode?: number): Promise<void> {
    const res = mode === undefined ? await pickImages(1) : await pickImages(1, mode);
    if (res.length > 0) {
      this.setMask(res[0]);
    }
  }

  // ---------------------------------------------------------------------------------------------- masks

  addMask(m: FilterMask): void {
    this.commit();
    this.masks = this.masks.concat([m]);
    this.revision++;
    this.renderPreview();
  }

  updateMask(i: number, m: FilterMask, burst: boolean = false): void {
    if (burst) {
      this.remember();
    } else {
      this.commit();
    }
    const list = this.masks.slice();
    list[i] = m;
    this.masks = list;
    this.revision++;
    this.renderPreview();
  }

  removeMask(i: number): void {
    this.commit();
    this.masks = this.masks.filter((_m: FilterMask, k: number) => k !== i);
    this.revision++;
    this.renderPreview();
  }

  // clearType: back to the mode choice
  clearType(): void {
    if (this.haveChanges) {
      this.showExit = true;
      return;
    }
    if (this.embedded) {
      this.onEmbeddedClose();
      return;
    }
    this.type = TYPE_NONE;
    this.uris = [];
    this.img = undefined;
    this.base = undefined;
    this.preview = undefined;
    this.filters = [];
    this.masks = [];
    if (this.typePushed) {
      popBackHandler(this.typeBackHandler);
      this.typePushed = false;
    }
  }

  pickWith(mode: number | undefined): void {
    if (this.type === TYPE_NONE) {
      this.autoPick(mode);
    } else if (this.type === TYPE_MASK) {
      this.pickMask(mode);
    } else {
      this.pickBasic(mode);
    }
  }

  async pickBasic(mode?: number): Promise<void> {
    const res = mode === undefined ? await pickImages(50) : await pickImages(50, mode);
    if (res.length > 0) {
      if (this.type === TYPE_BASIC) {
        this.uris = res;
        this.loadUri(0, true);
      } else {
        this.setBasic(res);
      }
    }
  }

  // selectionFilterPicker (AutoFilePicker with "Skip file picking"): several images -> Basic, one -> the
  // Filter / Mask Filter choice sheet
  async autoPick(mode?: number): Promise<void> {
    const res = mode === undefined ? await pickImages(50) : await pickImages(50, mode);
    this.tempUris = res;
    if (res.length > 1) {
      this.setBasic(res);
    } else if (res.length === 1) {
      this.showSelectionPicker = true;
    }
  }

  setChanges(v: boolean): void {
    this.haveChanges = v;
    if (!this.embedded) {
      markChanged(v);
    }
    if (v && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!v && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  // canSave: an image and at least one filter
  canSave(): boolean {
    return this.img !== undefined && (this.type === TYPE_MASK ? this.masks.length > 0 : this.filters.length > 0);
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
      const pm = li.pixelMap;
      const k = Math.min(1, PREVIEW_MAX / Math.max(li.width, li.height));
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
        await small.scale(k, k);
      }
      const si = small.getImageInfoSync();
      this.baseW = si.size.width;
      this.baseH = si.size.height;
      this.base = small;
      if (!this.embedded) {
        autoContentColors(pm);
      }
      await this.renderPreview();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.loading = false;
  }

  // the live preview: the chain over the display copy, the latest state wins
  async renderPreview(): Promise<void> {
    if (this.rendering) {
      this.renderAgain = true;
      // the running preview is out of date: stop it (cancellable kernels stop between steps)
      cancelPreviewChain();
      return;
    }
    if (this.base === undefined || this.img === undefined) {
      return;
    }
    this.rendering = true;
    // FilterItemView sets a String / image param right after onChange (which lands here): read the chain after it
    await Promise.resolve();
    do {
      this.renderAgain = false;
      const gen = ++this.renderGen;
      try {
        const scale = this.baseW / Math.max(1, this.img.width);
        let pm: image.PixelMap;
        if (this.type === TYPE_MASK) {
          pm = await applyMasks(this.base, this.masks.map((m: FilterMask) => m.copy()), scale);
        } else {
          const steps = toSteps(this.filters);
          pm = steps.length === 0 ? this.base : await applyChain(this.base, steps, scale, true);
        }
        if (gen === this.renderGen) {
          this.preview = pm;
          this.histogram = await computeHistogram(pm);
        }
      } catch (e) {
      }
    } while (this.renderAgain);
    this.rendering = false;
  }

  // ------------------------------------------------------------------------------------------ history

  snapshot(): FiltersSnapshot {
    return new FiltersSnapshot(this.filters.map((f: FilterInstance) => f.snapshot()),
      this.masks.map((m: FilterMask) => m.copy()), this.format, this.quality, this.keepExif);
  }

  // one entry per burst of slider changes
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

  commit(): void {
    clearTimeout(this.pendingTimer);
    this.pendingTimer = -1;
    this.undoStack = this.undoStack.concat([this.snapshot()]).slice(-50);
    this.redoStack = [];
    this.setChanges(true);
  }

  applySnapshot(s: FiltersSnapshot): void {
    this.filters = s.filters.map((f: FilterInstance) => f.snapshot());
    this.masks = s.masks.map((m: FilterMask) => m.copy());
    this.format = s.format;
    this.quality = s.quality;
    this.keepExif = s.keepExif;
    this.revision++;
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

  // ------------------------------------------------------------------------------------------ filter list

  addFilter(f: FilterInstance): void {
    this.commit();
    this.filters = this.filters.concat([f]);
    this.renderPreview();
    if (this.embedded) {
      // FilterEditOption: the controls sheet expands with the new filter
      this.sheetOpen = true;
    }
  }

  // a template picked in the add-filter sheet: all its filters are appended
  addFilters(list: FilterInstance[]): void {
    this.commit();
    this.filters = this.filters.concat(list);
    this.renderPreview();
    if (this.embedded) {
      this.sheetOpen = true;
    }
  }

  // FilterTemplateCreationSheet(initialTemplateFilter): from a filter item the template starts with that filter
  // and its title as name; from the Add filter button it starts empty
  openTemplateCreation(f: FilterInstance | undefined): void {
    this.templateInitial = f === undefined ? undefined : new TemplateFilter(f.spec.title, [f.copy()]);
    this.templateCreation = true;
  }

  updateFilter(i: number, values: number[]): void {
    this.remember();
    this.filters[i].values = values;
    this.renderPreview();
  }

  setVisible(i: number, v: boolean): void {
    this.commit();
    this.filters[i].visible = v;
    this.renderPreview();
  }

  removeFilter(i: number): void {
    this.commit();
    this.filters = this.filters.filter((_: FilterInstance, j: number) => j !== i);
    this.renderPreview();
  }

  duplicateFilter(i: number): void {
    this.commit();
    const list = this.filters.slice();
    list.splice(i + 1, 0, this.filters[i].copy());
    this.filters = list;
    this.renderPreview();
  }

  moveFilter(from: number, to: number): void {
    if (from === to) {
      return;
    }
    this.commit();
    const list = this.filters.slice();
    const it = list.splice(from, 1)[0];
    list.splice(to, 0, it);
    this.filters = list;
    this.renderPreview();
  }

  // MaskReorderSheet onReorder
  moveMask(from: number, to: number): void {
    if (from === to) {
      return;
    }
    this.commit();
    const list = this.masks.slice();
    const it = list.splice(from, 1)[0];
    list.splice(to, 0, it);
    this.masks = list;
    this.revision++;
    this.renderPreview();
  }

  // ------------------------------------------------------------------------------------------ output

  // Done: the filters over the full image (onGetBitmap)
  async finishEmbedded(): Promise<void> {
    if (this.uris.length === 0) {
      return;
    }
    this.busy = true;
    this.saveTotal = 0;
    try {
      const li = await loadImage(this.uris[0]);
      const pm = li.pixelMap!;
      const chain = toSteps(this.filters.map((f: FilterInstance) => f.snapshot()));
      const out = chain.length === 0 ? pm : await applyChain(pm, chain, 1);
      if (out !== pm) {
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

  async produce(uri: string, steps: FilterInstance[]): Promise<ArrayBuffer> {
    const li = await loadImage(uri);
    const pm = li.pixelMap!;
    let out: image.PixelMap;
    if (this.type === TYPE_MASK) {
      out = await applyMasks(pm, this.masks.map((m: FilterMask) => m.copy()), 1);
    } else {
      const chain = toSteps(steps);
      out = chain.length === 0 ? pm : await applyChain(pm, chain, 1);
    }
    let data = await encodeFormat(out, this.format, this.format.canChangeQuality ? this.quality : 100);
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
    const chain = this.filters.map((f: FilterInstance) => f.snapshot());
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
      const n = await saveManyWithProgress(this.ctx(), names, (i: number) => this.produce(list[i], chain),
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
    const chain = this.filters.map((f: FilterInstance) => f.snapshot());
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
        const data = await this.produce(list[i], chain);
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
    const chain = this.filters.map((f: FilterInstance) => f.snapshot());
    this.busy = true;
    this.saveTotal = 0;
    try {
      const data = await this.produce(this.uris[this.selected], chain);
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

  // PreferenceItem (no-data cards)
  @Builder
  Pref(icon: string, title: string, sub: string, action: () => void, inSheet: boolean = false) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub)
          .fontSize(12)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(corner(20)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(inSheet ? this.colors.surfaceContainerHigh : this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(20), inSheet ? this.colors.surfaceContainerHigh : this.colors.surfaceContainerLow,
      containerBorder(this.colors)))
    .onClick(action)
  }

  @Builder
  NoData() {
    Column({ space: 8 }) {
      this.Pref('Rounded.AutoFixHigh', tr('filter'), tr('filter_sub'), () => {
        this.pickBasic();
      })
      this.Pref('Outlined.Texture', tr('mask_filter'), tr('mask_filter_sub'), () => {
        this.pickMask();
      })
      this.Pref('Outlined.Extension', tr('manage_filter_templates'), tr('manage_filter_templates_sub'), () => {
        this.showTemplateManager = true;
      })
    }
    .width('100%')
    .padding(12)
    .onAppear(() => {
      if (!this.autoPicked && this.initialUris.length === 0 && appSettings.getBool('SKIP_IMAGE_PICKER', false)) {
        this.autoPicked = true;
        setTimeout(() => this.autoPick(), 200);
      }
    })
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
    .borderRadius(sRadius(corner(16)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(16), this.colors.surfaceContainerLow))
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

  @Builder
  HistogramItem() {
    // PreferenceItemOverload: title, subtitle, the 100 x 65 histogram (extraLarge shape)
    Row() {
      Column() {
        Text(tr('histogram')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr('histogram_sub'))
          .fontSize(12)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ right: 16 })

      if (this.histogram !== undefined) {
        Column() {
          HistogramChart({ data: this.histogram })
        }
        .width(100)
        .height(65)
        .backgroundColor(this.colors.background)
      } else {
        LoadingProgress().width(56).height(56).color(this.colors.primary)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(corner(28)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ bottom: 8 })
  }

  @Builder
  AddFilterButton(withTemplate: boolean) {
    Row({ space: 8 }) {
      if (withTemplate) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Extension', color: this.colors.onTertiaryContainer })
        }
        .width(44)
        .height(44)
        .backgroundColor(this.colors.tertiaryContainer)
        .accessibilityText(tr('create_template'))
        .onClick(() => {
          // the whole chain, named after its first filter
          this.templateInitial = new TemplateFilter(
            this.filters.length > 0 ? this.filters[0].spec.title : tr('template_filter'),
            this.filters.map((f: FilterInstance) => f.copy()));
          this.templateCreation = true;
        })
      }
      Row() {
        AppIcon({
          name: 'Rounded.AutoFixHigh',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
        })
        Text(tr('add_filter'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
          .margin({ left: 8 })
      }
      .height(44)
      .padding({ left: 16, right: 24 })
      .borderRadius(sRadius(CIRCLE))
      .backgroundColor(sBg(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
      .drawModifier(shaped(CIRCLE, mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
      .onClick(() => {
        this.showAdd = true;
      })
    }
    .padding({ left: 16, right: 16 })
  }

  @Builder
  FilterList() {
    if (this.filters.length > 0) {
      Column() {
        // TitleItem
        Text(tr('filters'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding(16)
          .alignSelf(ItemAlign.Start)
        Column({ space: 8 }) {
          ForEach(this.filters, (f: FilterInstance, i: number) => {
            FilterItemView({
              item: f,
              revision: this.revision,
              bg: this.colors.surface,
              hasDuplicate: true,
              hasTemplate: true,
              onChange: (v: number[]) => this.updateFilter(i, v),
              onVisibility: (v: boolean) => this.setVisible(i, v),
              onRemove: () => this.removeFilter(i),
              onDuplicate: () => this.duplicateFilter(i),
              onCreateTemplate: () => this.openTemplateCreation(f),
              onLongPress: () => {
                this.showReorder = true;
              },
              hasSeamMask: true,
              onAddSeamMask: () => {
                this.seamMaskIndex = i;
              }
            })
          }, (f: FilterInstance, i: number) => `${f.uid}_${this.revision}`)
          // FilterEditOption (Single Edit) has the "Add filter" button only
          this.AddFilterButton(!this.embedded)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(8)
      }
      .width('100%')
      .borderRadius(sRadius(corner(28)))
      .border(sBorder(containerBorder(this.colors)))
      // container() inside the FullscreenEditOption sheet: surfaceContainer
      .backgroundColor(sBg(this.embedded ? this.colors.surfaceContainer : this.colors.surfaceContainerLow))
      .drawModifier(shaped(corner(28), this.embedded ? this.colors.surfaceContainer : this.colors.surfaceContainerLow,
        containerBorder(this.colors)))
      .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
    } else {
      this.AddFilterButton(false)
    }
  }

  @Builder
  AddMaskButton() {
    Row() {
      AppIcon({
        name: 'Outlined.Texture',
        color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
      })
      Text(tr('add_mask'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
        .margin({ left: 8 })
    }
    .height(44)
    .padding({ left: 16, right: 24 })
    .borderRadius(sRadius(CIRCLE))
    .backgroundColor(sBg(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
    .drawModifier(shaped(CIRCLE, mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
    .onClick(() => {
      this.maskSheet = NEW_MASK;
    })
  }

  // Masking: "Masks" container with a MaskItem per mask and Add Mask, or the Add Mask button alone
  @Builder
  MaskList() {
    if (this.masks.length > 0) {
      Column() {
        Text(tr('masks'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding(16)
          .alignSelf(ItemAlign.Start)
        Column({ space: 4 }) {
          ForEach(this.masks, (m: FilterMask, i: number) => {
            MaskItemView({
              item: m,
              title: tr('mask_indexed', `${i + 1}`),
              revision: this.revision,
              onChange: (nm: FilterMask) => this.updateMask(i, nm, true),
              onRemove: () => {
                this.maskRemove = i;
              },
              onEdit: () => {
                this.maskSheet = i;
              },
              onAddFilter: () => {
                this.maskAddFor = i;
              },
              onLongPress: () => {
                this.showReorder = true;
              }
            })
          }, (m: FilterMask, i: number) => `${i}_${this.revision}`)
          this.AddMaskButton()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(8)
      }
      .width('100%')
      .borderRadius(sRadius(corner(28)))
      .border(sBorder(containerBorder(this.colors)))
      .backgroundColor(sBg(this.colors.surfaceContainerLow))
      .drawModifier(shaped(corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    } else {
      this.AddMaskButton()
    }
  }

  @Builder
  MaskRemoveContent() {
    Column({ space: 8 }) {
      if (this.maskRemove >= 0 && this.maskRemove < this.masks.length) {
        PathPaintPreview({ paths: this.masks[this.maskRemove].paths, side: 80 })
      }
      Text(tr('delete_mask_warn'))
        .fontSize(14)
        .fontColor(this.colors.onSurfaceVariant)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
  }

  toggleExif(): void {
    if (!this.canWriteExif() || appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
      return;
    }
    this.commit();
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
    .borderRadius(sRadius(corner(28)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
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
            if (!this.qualityDragging) {
              this.qualityDragging = true;
              this.remember();
            }
            this.quality = Math.round(v);
          },
          onFinished: () => {
            this.qualityDragging = false;
          }
        })
      }
      .width('100%')
      .padding({ bottom: 6 })
      .margin({ top: 8 })
      .borderRadius(sRadius(corner(24)))
      .border(sBorder(containerBorder(this.colors)))
      .backgroundColor(sBg(this.colors.surfaceContainerLow))
      .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    }
  }

  // FullscreenEditOption bottom bar: "Add filter" text while empty, else the pipette; add filter FAB
  @Builder
  EmbeddedBottomBar() {
    Row() {
      if (this.filters.length === 0) {
        Text(tr('add_filter'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .onClick(() => {
            this.showAdd = true;
          })
      } else {
        this.IconBtn('Outlined.Eyedropper', tr('pipette'), () => this.preview !== undefined, () => {
          this.showPipette = true;
        })
      }
      if (this.filters.length > 0) {
        // showControls = filterList.isNotEmpty(): Tune after the actions
        this.IconBtn('Rounded.Tune', tr('properties'), () => true, () => {
          this.sheetOpen = !this.sheetOpen;
        })
      }
      Blank()
      Row() {
        AppIcon({ name: 'Rounded.AutoFixHigh', color: this.colors.onPrimaryContainer })
      }
      .width(56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(sRadius(corner(16)))
      .backgroundColor(sBg(this.colors.primaryContainer))
      .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
      .shadow(sShadow(fabShadow()))
      .accessibilityText(tr('add_filter'))
      .onClick(() => {
        this.showAdd = true;
      })
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Controls() {
    this.FullControls()
  }

  // FilterEditOption content: Picture(fillMaxSize) over the transparency checker
  @Builder
  EmbeddedPreview() {
    Stack() {
      TransparencyChecker()
      if (this.preview !== undefined) {
        Image(this.showOriginal && this.base !== undefined ? this.base : this.preview)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary)
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }

  @Builder
  EmbeddedControls() {
    Column() {
      this.FilterList()
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
  }

  @Builder
  EmbeddedBody() {
    Column() {
      EditOptionTopBar({
        title: tr('filter'),
        showDone: this.filters.length > 0 && this.preview !== undefined,
        onClose: () => this.clearType(),
        onDone: () => {
          this.finishEmbedded();
        }
      })
      BottomScaffold({
        expanded: this.sheetOpen && this.filters.length > 0,
        onExpandedChange: (v: boolean) => {
          this.sheetOpen = v;
        },
        main: () => {
          this.EmbeddedPreview()
        },
        buttons: () => {
          this.EmbeddedBottomBar()
        },
        controls: () => {
          this.EmbeddedControls()
        }
      })
        .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
  }

  @Builder
  FullControls() {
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
            this.uris = list;
            this.loadUri(Math.min(this.selected, list.length - 1), false);
          }
        })
          .margin({ bottom: 8 })
      }
      if (this.type === TYPE_MASK) {
        if (this.masks.length > 0) {
          this.HistogramItem()
        }
        this.MaskList()
        Blank().height(8)
        if (this.masks.length === 0) {
          this.HistogramItem()
        }
      } else {
        if (this.filters.length > 0) {
          this.HistogramItem()
        }
        this.FilterList()
        Blank().height(8)
        if (this.filters.length === 0) {
          this.HistogramItem()
        }
      }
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
      // the actions scroll sideways (fadingEdges + enhancedHorizontalScroll) when they don't fit
      Scroll() {
      Row() {
      if (this.type !== TYPE_NONE) {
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
        // CompareButton (visible with a preview)
        if (this.preview !== undefined) {
          this.IconBtn('Outlined.Compare', tr('compare'), () => true, () => {
            this.showCompare = true;
          })
        }
        // basicFilterState.filters.size >= 2 || maskingFilterState.masks.size >= 2
        if (this.filters.length >= 2 || (this.type === TYPE_MASK && this.masks.length >= 2)) {
          this.IconBtn('Rounded.Tune', tr('properties'), () => true, () => {
            this.showReorder = true;
          })
        }
        Row() {
          this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
          this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
        }
        .padding(2)
        .margin({ left: 4 })
        .borderRadius(sRadius(CIRCLE))
        .backgroundColor(sBg(this.colors.surface))
        .drawModifier(shaped(CIRCLE, this.colors.surface))
      }
      }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .layoutWeight(1)
      .margin({ right: 8 })
      .fadingEdge(true)

      // BottomButtonsBlock: the pick button takes the primary colours while there is no save button
      Row() {
        AppIcon({
          name: 'Rounded.AddPhotoAlt',
          color: this.canSave() ? this.colors.onTertiaryContainer : this.colors.onPrimaryContainer
        })
      }
      // with a save button: EnhancedFloatingActionButtonType.SecondaryHorizontal (42 x 56, circle shape)
      .width(this.canSave() ? 42 : 56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(this.canSave() ? 21 : 16)
      .backgroundColor(this.canSave() ? this.colors.tertiaryContainer : this.colors.primaryContainer)
      .shadow(fabShadow())
      .margin({ right: this.canSave() ? 8 : 0 })
      .accessibilityText(tr('pick_image_alt'))
      // tap picks; long press = OneTimeImagePickingDialog (onSecondaryButtonLongClick)
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => {
          this.showPickDialog = true;
        }),
        TapGesture().onAction(() => {
          this.pickWith(undefined);
        })))
      if (this.canSave()) {
        Row() {
          AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
        }
        .width(56)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.primaryContainer))
        .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
        .shadow(sShadow(fabShadow()))
        .accessibilityText(tr('save'))
        .onClick(() => {
          this.save();
        })
        .gesture(LongPressGesture({ duration: 400 }).onAction(() => openOneTimeSave(() => this.save())))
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
      pixelMap: this.preview,
      onClose: () => {
        this.showZoom = false;
      }
    })
  }

  @Builder
  ReorderContent() {
    // FilterReorderSheet: the filters as preview-only items with a drag handle, long press drags
    List({ space: 8 }) {
      ForEach(this.filters, (f: FilterInstance, i: number) => {
        ListItem() {
          FilterItemView({
            item: f,
            revision: this.revision,
            previewOnly: true,
            showDragHandle: true,
            bg: this.colors.surface,
            radius: 20
          })
            .borderRadius(byIndex(i, this.filters.length))
        }
      }, (f: FilterInstance, i: number) => `${f.uid}_${i}_${this.filters.length}`)
    }
    .width('100%')
    .height(Math.min(560, this.filters.length * 82 + 32))
    .padding({ top: 16, bottom: 16 })
    .scrollBar(BarState.Off)
    .onItemDragStart((_e: ItemDragInfo, index: number) => {
      return this.ReorderDragPreview(index);
    })
    .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
      if (ok && to >= 0 && from !== to) {
        this.moveFilter(from, Math.min(to, this.filters.length - 1));
      }
    })
  }

  // MaskReorderSheet: preview-only MaskItems ("Mask n") with the drag handle, long press drags
  @Builder
  MaskReorderContent() {
    List({ space: 4 }) {
      ForEach(this.masks, (m: FilterMask, i: number) => {
        ListItem() {
          MaskItemView({
            item: m,
            title: tr('mask_indexed', `${i + 1}`),
            revision: this.revision,
            previewOnly: true,
            showDragHandle: this.masks.length >= 2
          })
            .borderRadius(byIndex(i, this.masks.length))
        }
      }, (m: FilterMask, i: number) => `${i}_${this.revision}_${this.masks.length}`)
    }
    .width('100%')
    .height(Math.min(560, this.masks.length * 134 + 32))
    .padding(16)
    .scrollBar(BarState.Off)
    .onItemDragStart((_e: ItemDragInfo, index: number) => {
      return this.MaskDragPreview(index);
    })
    .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
      if (ok && to >= 0 && from !== to) {
        this.moveMask(from, Math.min(to, this.masks.length - 1));
      }
    })
  }

  @Builder
  MaskDragPreview(index: number) {
    Column() {
      if (index >= 0 && index < this.masks.length) {
        MaskItemView({
          item: this.masks[index],
          title: tr('mask_indexed', `${index + 1}`),
          previewOnly: true,
          showDragHandle: true,
          bg: this.colors.surfaceContainerHigh
        })
      }
    }
    .width('92%')
    .scale({ x: 1.05, y: 1.05 })
  }

  @Builder
  ReorderDragPreview(index: number) {
    Column() {
      if (index >= 0 && index < this.filters.length) {
        FilterItemView({
          item: this.filters[index],
          previewOnly: true,
          showDragHandle: true,
          bg: this.colors.surfaceContainerHigh,
          radius: 20
        })
      }
    }
    .width('92%')
  }

  @Builder
  SelectionPickerContent() {
    Column({ space: 12 }) {
      this.Pref('Rounded.AutoFixHigh', tr('filter'), tr('filter_sub'), () => {
        this.showSelectionPicker = false;
        this.setBasic(this.tempUris);
      }, true)
      this.Pref('Outlined.Texture', tr('mask_filter'), tr('mask_filter_sub'), () => {
        this.showSelectionPicker = false;
        if (this.tempUris.length > 0) {
          this.setMask(this.tempUris[0]);
        }
      }, true)
    }
    .padding({ top: 12, bottom: 12 })
  }

  build() {
    Stack() {
      // the hidden WebGL page that runs Shader filters
      ShaderWebHost({ ctrl: this.shaderRenderer })
        .position({ x: 0, y: 0 })
      if (this.embedded) {
        this.EmbeddedBody()
      } else {
      Column() {
        Column() {
          LargeTopBar({
            // TopAppBarTitle: "Loading..." while the image loads, then its size
            title: this.type === TYPE_NONE ? tr('filter') :
              (this.img === undefined ? tr('loading') : tr('size', humanSize(this.img.size))),
            collapse: this.collapse,
            emoji: this.type === TYPE_NONE ? 'show' : '',
            badge: this.type === TYPE_NONE ? `${FILTER_SPECS.length}` : '',
            onBadgeClick: () => showConfetti(),
            onBack: () => {
              if (this.haveChanges) {
                this.showExit = true;
              } else if (this.type !== TYPE_NONE) {
                this.clearType();
              } else {
                AppNav.forceBack();
              }
            }
          }) {
            // FiltersContentTopAppBarActions: pipette, zoom, add filter (mixedContainer)
            if (this.img !== undefined) {
              this.IconBtn('Outlined.Eyedropper', tr('pipette'), () => this.preview !== undefined, () => {
                this.showPipette = true;
              })
              this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => this.preview !== undefined, () => {
                this.showZoom = true;
              })
              Button({ type: ButtonType.Circle }) {
                AppIcon({
                  name: this.type === TYPE_MASK ? 'Outlined.Texture' : 'Rounded.AutoFixHigh',
                  color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
                })
              }
              .width(44)
              .height(44)
              .margin({ left: 4 })
              .backgroundColor(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4))
              .accessibilityText(this.type === TYPE_MASK ? tr('add_mask') : tr('add_filter'))
              .onClick(() => {
                if (this.type === TYPE_MASK) {
                  this.maskSheet = NEW_MASK;
                } else {
                  this.showAdd = true;
                }
              })
            }
          }
        }
        .width('100%')
        .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

        if (this.type === TYPE_NONE) {
          Scroll() {
            this.NoData()
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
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

        if (this.type !== TYPE_NONE) {
          this.BottomBar()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
      }

      if (this.type === TYPE_NONE && !this.embedded) {
        // the no-data screen's bottom bar with the extended "Pick Image" FAB (settingsState.fabAlignment);
        // long press = OneTimeImagePickingDialog
        Column() {
          Blank()
          Column() {
            Row() {
              AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
              Text(tr('pick_image_alt'))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onPrimaryContainer)
                .margin({ left: 16 })
            }
            .padding({ left: 16, right: 20 })
            .height(56)
            .borderRadius(sRadius(corner(16)))
            .backgroundColor(sBg(this.colors.primaryContainer))
            .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
            .shadow(sShadow(fabShadow()))
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ duration: 400 }).onAction(() => {
                this.showPickDialog = true;
              }),
              TapGesture().onAction(() => {
                this.autoPick();
              })))
          }
          .width('100%')
          .height(80 + this.navBarHeight)
          .justifyContent(FlexAlign.Center)
          .alignItems(appSettings.num('alignment', 1) === 0 ? HorizontalAlign.Start :
            (appSettings.num('alignment', 1) === 2 ? HorizontalAlign.End : HorizontalAlign.Center))
          .padding({ left: 16, right: 16, bottom: this.navBarHeight })
          .backgroundColor(this.colors.surfaceContainer)
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.showAdd) {
        AddFiltersSheet({
          previewImage: this.preview,
          templatesVersion: this.templatesVersion,
          onDismiss: () => {
            this.showAdd = false;
          },
          onPick: (f: FilterInstance) => this.addFilter(f),
          onPickMany: (list: FilterInstance[]) => this.addFilters(list),
          onOpenTemplateInfo: (t: TemplateFilter) => {
            this.templateInfo = t;
          },
          onCreateTemplate: () => this.openTemplateCreation(undefined)
        })
      }
      if (this.maskSheet !== NO_SHEET && this.base !== undefined) {
        AddEditMaskSheet({
          picture: this.base,
          previousMasks: this.maskSheet === NEW_MASK ? this.masks.slice() : this.masks.slice(0, this.maskSheet),
          initial: this.maskSheet >= 0 ? this.masks[this.maskSheet] : undefined,
          previewScale: this.baseW / Math.max(1, this.img?.width ?? 1),
          onDismiss: () => {
            this.maskSheet = NO_SHEET;
          },
          onSave: (m: FilterMask) => {
            if (this.maskSheet === NEW_MASK) {
              this.addMask(m);
            } else if (this.maskSheet >= 0) {
              this.updateMask(this.maskSheet, m);
            }
          }
        })
      }
      if (this.maskAddFor >= 0) {
        AddFiltersSheet({
          previewImage: undefined,
          onDismiss: () => {
            this.maskAddFor = -1;
          },
          onPick: (f: FilterInstance) => {
            const i = this.maskAddFor;
            if (i >= 0 && i < this.masks.length) {
              const m = this.masks[i].copy();
              m.filters.push(f);
              this.updateMask(i, m);
            }
          },
          onPickMany: (list: FilterInstance[]) => {
            const i = this.maskAddFor;
            if (i >= 0 && i < this.masks.length) {
              const m = this.masks[i].copy();
              m.filters = m.filters.concat(list);
              this.updateMask(i, m);
            }
          }
        })
      }
      if (this.maskRemove >= 0) {
        AlertOverlay({
          icon: 'Outlined.Delete',
          title: tr('delete_mask'),
          confirmText: tr('cancel'),
          dismissText: tr('delete'),
          onConfirm: () => {
            this.maskRemove = -1;
          },
          onDismiss: () => {
            this.maskRemove = -1;
          },
          onDismissButton: () => {
            const i = this.maskRemove;
            this.maskRemove = -1;
            this.removeMask(i);
          },
          content: () => {
            this.MaskRemoveContent()
          }
        })
      }
      if (this.templateInfo !== undefined) {
        TemplateInfoSheet({
          template: this.templateInfo,
          onDismiss: () => {
            this.templateInfo = undefined;
            this.templatesVersion++;
          },
          onUpdated: (t: TemplateFilter) => {
            this.templateInfo = t;
            this.templatesVersion++;
          }
        })
      }
      if (this.templateCreation) {
        TemplateCreationSheet({
          initial: this.templateInitial,
          onDismiss: () => {
            this.templateCreation = false;
            this.templatesVersion++;
          }
        })
      }
      if (this.showTemplateManager) {
        TemplateManagerPage({
          onBack: () => {
            this.showTemplateManager = false;
          }
        })
      }
      if (this.seamMaskIndex >= 0) {
        // SeamCarvingMaskSheet on the picture; Save renders the mask and sets the filter's mask file
        SeamCarvingMaskSheet({
          picture: this.base,
          onDismiss: () => {
            this.seamMaskIndex = -1;
          },
          onSave: (paths: PathPaint[], w: number, h: number) => {
            const idx = this.seamMaskIndex;
            renderSeamMask(paths, w, h).then((uri: string) => {
              const f = this.filters[idx];
              if (f !== undefined && f.spec.id === 'SeamCarving') {
                this.remember();
                f.strs = [uri];
                this.revision++;
                this.renderPreview();
              }
            });
          }
        })
      }
      if (this.showReorder) {
        ModalSheet({
          titleIcon: 'Rounded.Reorder',
          title: tr('reorder'),
          onDismiss: () => {
            this.showReorder = false;
          },
          onConfirm: () => {
            this.showReorder = false;
          },
          content: () => {
            if (this.type === TYPE_MASK) {
              this.MaskReorderContent()
            } else {
              this.ReorderContent()
            }
          }
        })
      }
      if (this.showSelectionPicker) {
        ModalSheet({
          titleIcon: 'Rounded.FileOpen',
          title: tr('pick_file'),
          onDismiss: () => {
            this.showSelectionPicker = false;
          },
          onConfirm: () => {
            this.showSelectionPicker = false;
          },
          content: () => {
            this.SelectionPickerContent()
          }
        })
      }
      if (this.showPipette) {
        PickColorFromImageSheet({
          bitmap: this.preview,
          color: this.pipetteColor,
          onColorChange: (c: number) => {
            this.pipetteColor = c;
          },
          onDismiss: () => {
            this.showPipette = false;
          }
        })
      }
      if (this.showPickDialog) {
        Column() {
          OneTimePickContent({
            onPick: (mode: number) => {
              this.showPickDialog = false;
              this.pickWith(mode);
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
        .onClick(() => {
          this.showPickDialog = false;
        })
      }
      if (this.showCompare) {
        CompareSheet({
          before: this.base,
          after: this.preview,
          onDismiss: () => {
            this.showCompare = false;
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
              this.setChanges(false);
              this.onEmbeddedClose();
            } else if (this.type !== TYPE_NONE) {
              this.setChanges(false);
              this.clearType();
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
