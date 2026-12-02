// Port of feature/draw: DrawContent (+ DrawComponent, DrawContentControls / SecondaryControls / NoDataControls and the
// mode / path-mode / line-style selectors with their parameter cards).
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, formatForExt, ImageFormatInfo, loadImage, LoadedImage, saveWithPicker,
  shareData, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { showFailureToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { IconBox } from '../components/IconBox';
import { LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ModalSheet } from '../components/ModalSheet';
import { InfoSheetList, PathModeParams } from '../components/PathModeParams';
import { ColorRowSelector, COLOR_LIST } from '../components/ColorRowSelector';
import { PickColorFromImageSheet } from '../components/PickColorFromImageSheet';
import { FilterItemView } from '../components/FilterItemView';
import { AddFiltersSheet } from '../components/AddFiltersSheet';
import { FilterInstance } from '../common/filters/FilterModel';
import { showConfetti } from '../common/Confetti';
import { byIndex, CIRCLE, corner, sBg, sBorder, shaped, sRadius, sShadow } from '../components/Shapes';
import { BottomScaffold, sheetContentColor } from '../components/BottomScaffold';
import { BitmapDrawer, HelperGrid } from '../components/BitmapDrawer';
import { IconButtonGroup } from '../components/IconButtonGroup';
import { iconShapeEntries, scaledCommands } from '../common/IconShapes';
import { customFonts, defaultFonts, FontEntry } from '../common/AppFont';
import { emojiUri } from '../common/Emoji';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { lockDrawOrientation, unlockDrawOrientation } from '../common/WindowUtil';
import { TransparencyChecker } from '../components/Checker';
import {
  DEFAULT_DRAW_IMAGE, DM_CUSTOM, DM_HIGHLIGHTER, DM_IMAGE, DM_NEON, DM_PEN, DM_PIXELATION, DM_PRIVACY_BLUR,
  DM_SPOT_HEAL, DM_TEXT, DM_WARP, DrawLineStyle, DrawMode, drawModeEntries, drawModeIcon, drawModeSubtitle,
  drawModeTitle, DrawPathMode, LINE_STYLE_ORDER, lineStyleIcon, lineStyleTitle, LS_DASHED, LS_NONE, LS_STAMPED,
  LS_ZIGZAG, OUTLINED_ORDER, PATH_MODE_ORDER, pathModeFromOrdinal, pathModeIcon, pathModeSubtitle, pathModeTitle,
  PathPaint, PM_FLOOD_FILL, PM_FREE, PM_LINE, PM_SPRAY, PM_DOUBLE_LINE_POINTING_ARROW, PM_DOUBLE_POINTING_ARROW,
  PM_LINE_POINTING_ARROW, PM_POINTING_ARROW, PM_OUTLINED_OVAL, PM_OUTLINED_TRIANGLE, WARP_MODE_TITLES
} from '../common/draw/DrawTypes';
import { applyDrawToImage } from '../common/draw/DrawEngine';

const BEHAVIOR_NONE = 0;
const BEHAVIOR_IMAGE = 1;
const BEHAVIOR_BACKGROUND = 2;
const EXIF_EXTS = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'avif', 'jxl', 'jp2', 'tiff', 'tif'];
const K_GRID = 'fast_HelperGridParams';
const K_BG_PARAMS = 'fast_DrawOnBackgroundParams';
const K_MAGNIFIER = 'MAGNIFIER_ENABLED';
const PREVIEW_MAX = 2500;

class GridJson {
  color: number = 0x80000000;
  cellWidth: number = 20;
  cellHeight: number = 20;
  linesWidth: number = 0;
  enabled: boolean = false;
  withPrimaryLines: boolean = false;
}

class BgJson {
  width: number = -1;
  height: number = -1;
  color: number | null = null;
}

// CloverShape (200 x 200 path) scaled to size vp, in px
function cloverPath(size: number): string {
  const k = vp2px(size) / 200;
  const p = (x: number, y: number): string => `${(x * k).toFixed(2)} ${(y * k).toFixed(2)}`;
  return `M${p(12, 100)} C${p(12, 76)} ${p(0, 77.6142)} ${p(0, 50)} C${p(0, 22.3858)} ${p(22.3858, 0)} ${p(50, 0)} ` +
    `C${p(77.6142, 0)} ${p(76, 12)} ${p(100, 12)} C${p(124, 12)} ${p(122.3858, 0)} ${p(150, 0)} ` +
    `C${p(177.6142, 0)} ${p(200, 22.3858)} ${p(200, 50)} C${p(200, 77.6142)} ${p(188, 76)} ${p(188, 100)} ` +
    `C${p(188, 124)} ${p(200, 122.3858)} ${p(200, 150)} C${p(200, 177.6142)} ${p(177.6142, 200)} ${p(150, 200)} ` +
    `C${p(122.3858, 200)} ${p(124, 188)} ${p(100, 188)} C${p(76, 188)} ${p(77.6142, 200)} ${p(50, 200)} ` +
    `C${p(22.3858, 200)} ${p(0, 177.6142)} ${p(0, 150)} C${p(0, 122.3858)} ${p(12, 124)} ${p(12, 100)} Z`;
}

@ComponentV2
export struct DrawTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  // Single Edit's DrawEditOption (FullscreenEditOption): close X + centred title + Done (tertiary, once a path
  // exists) in the top bar, the secondary controls + Tune in the bottom bar, no format / EXIF / share
  @Param embedded: boolean = false;
  @Event onEmbeddedDone: (pm: image.PixelMap) => void = () => {
  };
  @Event onEmbeddedClose: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local behavior: number = BEHAVIOR_NONE;
  @Local img?: LoadedImage = undefined;
  @Local picture?: image.PixelMap = undefined;
  @Local imageW: number = 1;
  @Local imageH: number = 1;
  @Local loading: boolean = false;
  @Local bgColor: number = 0;
  @Local paths: PathPaint[] = [];
  @Local lastPaths: PathPaint[] = [];
  @Local undonePaths: PathPaint[] = [];
  @Local drawMode: DrawMode = new DrawMode(DM_PEN);
  @Local pathMode: DrawPathMode = new DrawPathMode(PM_FREE);
  @Local lineStyle: DrawLineStyle = new DrawLineStyle(LS_NONE);
  @Local strokeWidth: number = 20;
  @Local drawColor: number = 0xFF000000;
  @Local alpha: number = 1;
  @Local brushSoftness: number = 0;
  @Local isEraserOn: boolean = false;
  @Local panEnabled: boolean = false;
  @Local showLineAngle: boolean = false;
  @Local grid: HelperGrid = new HelperGrid();
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local keepExif: boolean = false;
  @Local sheetOpen: boolean = false;
  @Local busy: boolean = false;
  @Local healProgress: number = -1;
  @Local showExit: boolean = false;
  @Local showBgSetup: boolean = false;
  @Local showBrushPickDialog: boolean = false;
  @Local textFocused: boolean = false;
  @Local bgW: string = '';
  @Local bgH: string = '';
  @Local bgSheetColor: number = 0xFFFFFFFF;
  @Local showModeInfo: boolean = false;
  @Local showPathInfo: boolean = false;
  @Local showStyleInfo: boolean = false;
  @Local showPipette: boolean = false;
  @Local pipetteBitmap?: image.PixelMap = undefined;
  @Local pipetteColor: number = 0xFF000000;
  @Local showAddFilter: boolean = false;
  @Local fontsExpanded: boolean = false;
  @Local navBarHeight: number = 0;
  @Local statusBarHeight: number = 0;
  @Local haveChanges: boolean = false;
  @Local useLama: boolean = false;
  private cancelled: boolean = false;
  private bgWidth: number = 1;
  private bgHeight: number = 1;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };
  private behaviorBackHandler: () => void = () => this.resetDrawBehavior();
  private backPushed: boolean = false;
  private behaviorPushed: boolean = false;

  aboutToAppear(): void {
    lockDrawOrientation();
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    // SaveExifWidget: exifWidgetInitialState turns "keep EXIF" on when the screen opens
    if (appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false)) {
      this.keepExif = true;
    }
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.loadGrid();
    // drawPathMode = DrawPathMode.fromOrdinal(settingsState.defaultDrawPathMode)
    this.pathMode = pathModeFromOrdinal(appSettings.num('DEFAULT_DRAW_PATH_MODE', 0));
    this.useLama = appSettings.num('SPOT_HEAL_MODE', 0) === 1;
    if (this.uris.length > 0) {
      this.setUri(this.uris[0]);
    }
  }

  aboutToDisappear(): void {
    unlockDrawOrientation();
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    if (this.behaviorPushed) {
      popBackHandler(this.behaviorBackHandler);
    }
  }

  @Monitor('uris')
  onUris(): void {
    if (this.uris.length > 0) {
      this.setUri(this.uris[0]);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // ------------------------------------------------------------------ persisted params

  loadGrid(): void {
    try {
      const s = appSettings.str(K_GRID, '');
      if (s.length > 0) {
        const j = JSON.parse(s) as GridJson;
        const g = new HelperGrid();
        g.color = j.color ?? 0x80000000;
        g.cellWidth = j.cellWidth ?? 20;
        g.cellHeight = j.cellHeight ?? 20;
        g.linesWidth = j.linesWidth ?? 0;
        g.enabled = j.enabled ?? false;
        g.withPrimaryLines = j.withPrimaryLines ?? false;
        this.grid = g;
      }
    } catch (e) {
    }
  }

  saveGrid(): void {
    const j = new GridJson();
    j.color = this.grid.color;
    j.cellWidth = this.grid.cellWidth;
    j.cellHeight = this.grid.cellHeight;
    j.linesWidth = this.grid.linesWidth;
    j.enabled = this.grid.enabled;
    j.withPrimaryLines = this.grid.withPrimaryLines;
    appSettings.put(K_GRID, JSON.stringify(j));
  }

  bgParams(): BgJson {
    try {
      const s = appSettings.str(K_BG_PARAMS, '');
      if (s.length > 0) {
        return JSON.parse(s) as BgJson;
      }
    } catch (e) {
    }
    return new BgJson();
  }

  // ------------------------------------------------------------------ state

  // the values remembered per draw behaviour start again from the settings
  resetBrush(): void {
    this.strokeWidth = appSettings.num('DEFAULT_DRAW_LINE_WIDTH', 20);
    this.drawColor = appSettings.num('DEFAULT_DRAW_COLOR', 0xFF000000) >>> 0;
    this.isEraserOn = false;
    this.panEnabled = false;
    this.showLineAngle = false;
    this.alpha = this.drawMode.kind === DM_HIGHLIGHTER ? 0.4 : 1;
    this.brushSoftness = this.drawMode.kind === DM_NEON ? 35 : 0;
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

  setBehavior(b: number): void {
    const changed = b !== this.behavior;
    this.behavior = b;
    if (b !== BEHAVIOR_NONE && !this.behaviorPushed) {
      pushBackHandler(this.behaviorBackHandler);
      this.behaviorPushed = true;
    } else if (b === BEHAVIOR_NONE && this.behaviorPushed) {
      popBackHandler(this.behaviorBackHandler);
      this.behaviorPushed = false;
    }
    if (changed) {
      this.resetBrush();
    }
  }

  async setUri(uri: string): Promise<void> {
    this.paths = [];
    this.lastPaths = [];
    this.undonePaths = [];
    this.picture = undefined;
    this.loading = true;
    try {
      const li = await loadImage(uri);
      this.img = li;
      let pm = li.pixelMap!;
      // getImageData(size = 2500)
      const m = Math.max(li.width, li.height);
      if (m > PREVIEW_MAX) {
        await pm.scale(PREVIEW_MAX / m, PREVIEW_MAX / m);
      }
      const info = pm.getImageInfoSync();
      if (this.behavior !== BEHAVIOR_BACKGROUND) {
        this.setBehavior(BEHAVIOR_IMAGE);
        this.imageW = info.size.width;
        this.imageH = info.size.height;
        this.picture = pm;
      } else {
        this.picture = pm;
        this.imageW = info.size.width;
        this.imageH = info.size.height;
      }
      this.format = formatForExt(li.ext);
      autoContentColors(pm);
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.loading = false;
  }

  resetDrawBehavior(): void {
    if (this.haveChanges) {
      this.showExit = true;
      return;
    }
    if (this.embedded) {
      // FullscreenEditOption onDismiss
      this.onEmbeddedClose();
      return;
    }
    this.paths = [];
    this.lastPaths = [];
    this.undonePaths = [];
    this.picture = undefined;
    this.img = undefined;
    this.pathMode = new DrawPathMode(PM_FREE);
    this.bgColor = 0;
    this.setBehavior(BEHAVIOR_NONE);
    this.setChanges(false);
    appSettings.setContentColor(undefined);
  }

  openBgSetup(): void {
    const p = this.bgParams();
    const sw = Math.round(vp2px(AppStorage.get<number>('screenWidthVp') ?? 400));
    const sh = Math.round(vp2px(AppStorage.get<number>('screenHeightVp') ?? 800));
    this.bgW = `${p.width > 0 ? p.width : sw}`;
    this.bgH = `${p.height > 0 ? p.height : sh}`;
    this.bgSheetColor = p.color !== null && p.color !== undefined ? (p.color >>> 0) : 0xFFFFFFFF;
    this.showBgSetup = true;
  }

  startDrawOnBackground(): void {
    const w = parseInt(this.bgW);
    const h = parseInt(this.bgH);
    const width = isNaN(w) || w <= 0 ? 1 : w;
    const height = isNaN(h) || h <= 0 ? 1 : h;
    this.showBgSetup = false;
    this.bgWidth = width;
    this.bgHeight = height;
    this.imageW = width;
    this.imageH = height;
    this.picture = undefined;
    this.img = undefined;
    this.bgColor = this.bgSheetColor;
    this.format = FORMATS[0];
    this.setBehavior(BEHAVIOR_BACKGROUND);
    const j = new BgJson();
    j.width = width;
    j.height = height;
    j.color = this.bgSheetColor;
    appSettings.put(K_BG_PARAMS, JSON.stringify(j));
  }

  havePaths(): boolean {
    return this.paths.length > 0 || this.lastPaths.length > 0 || this.undonePaths.length > 0;
  }

  addPath(pp: PathPaint): void {
    this.paths = this.paths.concat([pp]);
    this.undonePaths = [];
    this.setChanges(true);
  }

  removePath(pp: PathPaint): void {
    this.paths = this.paths.filter((p: PathPaint) => p.id !== pp.id);
    this.setChanges(true);
  }

  clearDrawing(): void {
    if (this.paths.length > 0) {
      this.lastPaths = this.paths;
      this.paths = [];
      this.undonePaths = [];
      this.setChanges(true);
    }
  }

  undo(): void {
    if (this.paths.length === 0 && this.lastPaths.length > 0) {
      this.paths = this.lastPaths;
      this.lastPaths = [];
      return;
    }
    if (this.paths.length === 0) {
      return;
    }
    const last = this.paths[this.paths.length - 1];
    this.paths = this.paths.slice(0, this.paths.length - 1);
    this.undonePaths = this.undonePaths.concat([last]);
    this.setChanges(true);
  }

  redo(): void {
    if (this.undonePaths.length === 0) {
      return;
    }
    const last = this.undonePaths[this.undonePaths.length - 1];
    this.paths = this.paths.concat([last]);
    this.undonePaths = this.undonePaths.slice(0, this.undonePaths.length - 1);
    this.setChanges(true);
  }

  updateDrawMode(m: DrawMode): void {
    const kindChanged = m.kind !== this.drawMode.kind;
    this.drawMode = m;
    if (m.kind === DM_WARP) {
      this.pathMode = new DrawPathMode(PM_FREE);
      this.lineStyle = new DrawLineStyle(LS_NONE);
    }
    if (kindChanged) {
      // alpha / softness are remembered per draw mode
      this.alpha = m.kind === DM_HIGHLIGHTER ? 0.4 : 1;
      this.brushSoftness = m.kind === DM_NEON ? 35 : 0;
      // strokeWidth.coerceIn
      this.strokeWidth = m.kind === DM_IMAGE ? Math.max(10, Math.min(120, this.strokeWidth)) :
        Math.max(1, Math.min(100, this.strokeWidth));
    }
  }

  modeValues(): DrawMode[] {
    if (this.lineStyle.kind === LS_NONE) {
      return drawModeEntries();
    }
    return [new DrawMode(DM_PEN), new DrawMode(DM_HIGHLIGHTER), new DrawMode(DM_NEON)];
  }

  pathValues(): number[] {
    const outlined = OUTLINED_ORDER;
    if (this.drawMode.kind !== DM_TEXT && this.drawMode.kind !== DM_IMAGE) {
      if (this.lineStyle.kind === LS_NONE) {
        return PATH_MODE_ORDER;
      }
      if (this.lineStyle.kind !== LS_STAMPED) {
        return [PM_FREE, PM_LINE, PM_LINE_POINTING_ARROW, PM_POINTING_ARROW, PM_DOUBLE_POINTING_ARROW,
          PM_DOUBLE_LINE_POINTING_ARROW].concat(outlined);
      }
    }
    return [PM_FREE, PM_LINE].concat(outlined);
  }

  // LaunchedEffect(values, value): a mode not offered any more falls back to the first one
  @Monitor('lineStyle', 'drawMode')
  onSelectorValues(): void {
    const modes = this.modeValues();
    if (modes.findIndex((m: DrawMode) => m.kind === this.drawMode.kind) < 0) {
      this.updateDrawMode(modes[0]);
    }
    const pv = this.pathValues();
    if (pv.indexOf(this.pathMode.ordinal) < 0) {
      this.pathMode = new DrawPathMode(pv[0]).saveState(this.pathMode);
    }
  }

  effectiveColor(): number {
    return ((Math.round(Math.max(0, Math.min(1, this.alpha)) * 255) << 24) | (this.drawColor & 0xFFFFFF)) >>> 0;
  }

  canWriteExif(): boolean {
    return EXIF_EXTS.indexOf(this.format.ext) >= 0;
  }

  // ------------------------------------------------------------------ output

  async drawingBitmap(): Promise<image.PixelMap | undefined> {
    this.cancelled = false;
    if (this.behavior === BEHAVIOR_IMAGE && this.img) {
      const full = await loadImage(this.img.uri);
      const pm = full.pixelMap!;
      const info = pm.getImageInfoSync();
      return applyDrawToImage(pm, info.size.width, info.size.height, 0, this.paths, () => this.cancelled);
    }
    if (this.behavior === BEHAVIOR_BACKGROUND) {
      return applyDrawToImage(undefined, this.bgWidth, this.bgHeight, this.bgColor, this.paths, () => this.cancelled);
    }
    return undefined;
  }

  async output(): Promise<ArrayBuffer | undefined> {
    const pm = await this.drawingBitmap();
    if (!pm || this.cancelled) {
      return undefined;
    }
    let data = await encodeFormat(pm, this.format, 100);
    pm.release();
    if (this.keepExif && this.canWriteExif() && this.img) {
      try {
        data = await withExif(this.ctx(), data, await readExif(this.img.uri));
      } catch (e) {
      }
    }
    return data;
  }

  outName(data: ArrayBuffer): string {
    let w = this.bgWidth;
    let h = this.bgHeight;
    try {
      const src = image.createImageSource(data);
      const info = src.getImageInfoSync();
      w = info.size.width;
      h = info.size.height;
      src.release();
    } catch (e) {
    }
    const t = SaveTarget.of(this.img?.uri ?? '', w, h, this.format.ext);
    t.data = new Uint8Array(data);
    return constructImageFilename(t);
  }

  async save(): Promise<void> {
    this.busy = true;
    try {
      const data = await this.output();
      this.busy = false;
      if (!data || this.cancelled) {
        return;
      }
      const uri = await saveWithPicker(this.ctx(), this.outName(data), data,
        this.img ? this.img.uri : undefined);
      if (uri.length > 0) {
        this.setChanges(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async share(): Promise<void> {
    this.busy = true;
    try {
      const data = await this.output();
      this.busy = false;
      if (data && !this.cancelled) {
        await shareData(this.ctx(), this.outName(data), data, this.format.mime);
        showConfetti();
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async copy(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.drawingBitmap();
      if (pm && !this.cancelled) {
        await copyImageToClipboard(pm);
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async cacheCurrent(): Promise<string[]> {
    this.busy = true;
    try {
      const data = await this.output();
      if (!data || this.cancelled) {
        return [];
      }
      return [writeCache(this.ctx(), this.outName(data), data)];
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
      return [];
    } finally {
      this.busy = false;
    }
  }

  // Done: onGetBitmap(stateBitmap); onDismiss()
  async finishEmbedded(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.drawingBitmap();
      this.busy = false;
      if (pm && !this.cancelled) {
        this.setChanges(false);
        this.onEmbeddedDone(pm);
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async openColorPicker(): Promise<void> {
    this.pipetteBitmap = await this.drawingBitmap();
    this.showPipette = true;
  }

  async pickBrushImage(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length > 0) {
      const m = this.drawMode.copy();
      m.imageData = res[0];
      this.drawMode = m;
    }
  }

  // ------------------------------------------------------------------ UI pieces

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  // PreferenceItem (no-data cards)
  @Builder
  Pref(icon: string, title: string, sub: string, action: () => void) {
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
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(action)
  }

  @Builder
  NoData() {
    Column({ space: 12 }) {
      this.Pref('Outlined.ImagesMode', tr('draw_on_image'), tr('draw_on_image_sub'), () => this.onPickMore())
      this.Pref('Outlined.ImagesearchRoller', tr('draw_on_background'), tr('draw_on_background_sub'),
        () => this.openBgSetup())
    }
    .width('100%')
    .padding(12)
  }

  // PanModeButton / undo / redo / EraseModeButton
  @Builder
  SecondaryControls() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({
        name: this.panEnabled ? 'Rounded.FrontHand' : 'Outlined.FrontHand',
        color: this.panEnabled ? this.colors.onPrimary : this.colors.onSurface
      })
    }
    .width(48)
    .height(48)
    .backgroundColor(this.panEnabled ? this.colors.primary : Color.Transparent)
    .animation({ duration: motion(200) })
    .accessibilityText(tr('draw'))
    .onClick(() => {
      this.panEnabled = !this.panEnabled;
    })
    this.IconBtn('Rounded.Undo', 'Undo', () => this.lastPaths.length > 0 || this.paths.length > 0, () => this.undo())
    this.IconBtn('Rounded.Redo', 'Redo', () => this.undonePaths.length > 0, () => this.redo())
    Button({ type: ButtonType.Circle }) {
      AppIcon({
        name: 'Rounded.Eraser',
        color: this.isEraserOn ? mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4) :
        this.colors.onSurface
      })
    }
    .width(48)
    .height(48)
    .enabled(!this.panEnabled)
    .opacity(this.panEnabled ? 0.38 : 1)
    .backgroundColor(this.isEraserOn ? mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4) :
    Color.Transparent)
    .animation({ duration: motion(200) })
    .accessibilityText(tr('erase_mode'))
    .onClick(() => {
      this.isEraserOn = !this.isEraserOn;
    })
  }

  // EnhancedTopAppBar(Center): close button, "Draw", Done (tertiaryContainer) while paths exist
  @Builder
  EmbeddedTopBar() {
    Row() {
      this.IconBtn('Rounded.Close', tr('close'), () => true, () => this.resetDrawBehavior())
      Text(tr('draw'))
        .fontSize(22)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .textAlign(TextAlign.Center)
        .maxLines(1)
      Stack() {
        if (this.paths.length > 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Done', color: this.colors.onTertiaryContainer })
          }
          .width(40)
          .height(40)
          .backgroundColor(this.colors.tertiaryContainer)
          .accessibilityText('Done')
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0, y: 0 })))
          .onClick(() => {
            this.finishEmbedded();
          })
        }
      }
      .width(48)
      .height(48)
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  TopBar() {
    Row() {
      this.IconBtn('Rounded.ArrowBack', tr('exit'), () => true, () => {
        if (this.haveChanges) {
          this.showExit = true;
        } else {
          this.resetDrawBehavior();
        }
      })
      Text(this.loading ? tr('loading') : tr('draw'))
        .fontSize(22)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 8 })
        .maxLines(1)
      this.IconBtn('Rounded.Tune', tr('properties'), () => true, () => {
        this.sheetOpen = !this.sheetOpen;
      })
      ShareActions({
        onShare: () => {
          this.share();
        },
        onCopy: () => {
          this.copy();
        },
        prepareEdit: () => this.cacheCurrent()
      })
      this.IconBtn('Outlined.Delete', tr('delete'), () => this.havePaths(), () => this.clearDrawing())
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Fab(icon: string, label: string, color: string, content: string, action: () => void, long: () => void) {
    Row() {
      AppIcon({ name: icon, color: content })
    }
    .width(56)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(sRadius(corner(16)))
    .backgroundColor(sBg(color))
    .drawModifier(shaped(corner(16), color, undefined, fabShadow()))
    .shadow(sShadow(fabShadow()))
    .accessibilityText(label)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => long()),
      TapGesture().onAction(() => action())))
  }

  @Builder
  Buttons() {
    Row() {
      this.SecondaryControls()
      Blank()
      if (this.embedded) {
        // FullscreenEditOption bottom bar: actions + Tune (properties), no FABs
        this.IconBtn('Rounded.Tune', tr('properties'), () => true, () => {
          this.sheetOpen = !this.sheetOpen;
        })
      } else if (this.behavior !== BEHAVIOR_BACKGROUND) {
        this.Fab('Rounded.AddPhotoAlt', tr('pick_image_alt'), this.colors.tertiaryContainer,
          this.colors.onTertiaryContainer, () => this.onPickMore(), () => this.onPickMoreLong())
        Blank().width(8).layoutWeight(0)
      }
      if (!this.embedded) {
        // long press = OneTimeSaveLocationSelectionDialog; the system save dialog asks for the folder anyway
        this.Fab('Rounded.Save', tr('save'), this.colors.primaryContainer, this.colors.onPrimaryContainer,
          () => this.save(), () => openOneTimeSave(() => this.save()))
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Main() {
    BitmapDrawer({
      picture: this.picture,
      imageW: this.imageW,
      imageH: this.imageH,
      fullW: this.img ? this.img.width : this.bgWidth,
      paths: this.paths,
      strokeWidth: this.strokeWidth,
      brushSoftness: this.brushSoftness,
      drawColor: this.effectiveColor(),
      isEraserOn: this.isEraserOn,
      drawMode: this.drawMode,
      pathMode: this.pathMode,
      lineStyle: this.lineStyle,
      bgColor: this.behavior === BEHAVIOR_BACKGROUND ? this.bgColor : 0,
      panEnabled: this.panEnabled,
      grid: this.grid,
      showLineAngle: this.showLineAngle,
      onAddPath: (pp: PathPaint) => this.addPath(pp),
      onHealProgress: (p: number) => {
        this.healProgress = p;
      }
    })
  }

  // ------------------------------------------------------------------ controls

  @Builder
  OpenColorPickerCard() {
    Row() {
      Text(tr('pipette'))
        .fontSize(16)
        .layoutWeight(1)
        .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
      AppIcon({
        name: 'Outlined.Eyedropper',
        color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(corner(24)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.7)))
    .drawModifier(shaped(corner(24),
      hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.7),
      containerBorder(this.colors)))
    .onClick(() => {
      this.openColorPicker();
    })
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void,
    radius: BorderRadiuses | number = 24, bg: string = '') {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        if (sub.length > 0) {
          Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: icon.length > 0 ? 16 : 0, right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(radius))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(bg.length > 0 ? bg : sheetContentColor(this.colors)))
    .drawModifier(shaped(radius, bg.length > 0 ? bg : sheetContentColor(this.colors), containerBorder(this.colors)))
    .onClick(toggle)
  }

  @Builder
  InfoSheetContent(titles: string[], subs: string[], icons: string[]) {
    InfoSheetList({ titles: titles, subs: subs, icons: icons })
  }

  @Builder
  SliderIn(value: () => number, title: string, min: number, max: number, steps: number, decimals: number, suffix: string,
    radius: BorderRadiuses, onValue: (v: number) => void, icon: string = '') {
    Column() {
      EnhancedSliderItem({
        value: value(),
        title: title,
        icon: icon,
        min: min,
        max: max,
        steps: steps,
        decimals: decimals,
        valueSuffix: suffix,
        radius: radius,
        containerColor: this.colors.surface,
        onValue: onValue
      })
    }
    .padding({ left: 8, right: 8 })
  }

  // DrawModeSelector parameter cards
  @Builder
  ModeParams() {
    if (this.drawMode.kind === DM_WARP) {
      Column({ space: 4 }) {
        this.SliderIn(() => this.drawMode.strength, tr('strength'), 0, 1, 0, 2, '', { topLeft: 16, topRight: 16, bottomLeft: 4,
          bottomRight: 4 }, (v: number) => {
          const m = this.drawMode.copy();
          m.strength = Math.round(v * 100) / 100;
          this.drawMode = m;
        })
        this.SliderIn(() => this.drawMode.hardness, tr('hardness'), 0, 1, 0, 2, '', { topLeft: 4, topRight: 4, bottomLeft: 4,
          bottomRight: 4 }, (v: number) => {
          const m = this.drawMode.copy();
          m.hardness = Math.round(v * 100) / 100;
          this.drawMode = m;
        })
        Column() {
          Text(tr('warp_mode'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .padding({ top: 12 })
          Scroll() {
            Row({ space: 2 }) {
              ForEach(WARP_MODE_TITLES, (t: string, i: number) => {
                Text(tr(t))
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(i === this.drawMode.warpMode ? this.colors.onSecondary : this.colors.onSurface)
                  .height(40)
                  .padding({ left: 16, right: 16 })
                  .borderRadius(i === this.drawMode.warpMode ? 20 : {
                    topLeft: i === 0 ? 20 : 8, bottomLeft: i === 0 ? 20 : 8,
                    topRight: i === WARP_MODE_TITLES.length - 1 ? 20 : 8,
                    bottomRight: i === WARP_MODE_TITLES.length - 1 ? 20 : 8
                  })
                  .backgroundColor(i === this.drawMode.warpMode ? this.colors.secondary : this.colors.surfaceContainer)
                  .onClick(() => {
                    const m = this.drawMode.copy();
                    m.warpMode = i;
                    this.drawMode = m;
                  })
              }, (t: string, i: number) => `${t}-${i === this.drawMode.warpMode}`)
            }
            .padding(8)
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .borderRadius(sRadius(byIndex(1, 2)))
        .backgroundColor(sBg(this.colors.surface))
        .drawModifier(shaped(byIndex(1, 2), this.colors.surface))
        .margin({ left: 8, right: 8 })
        .width('auto')
      }
      .padding({ bottom: 8 })
    } else if (this.drawMode.kind === DM_SPOT_HEAL) {
      Column() {
        this.SwitchRow('', tr('generative_inpaint'), tr('generative_inpaint_sub'), () => this.useLama, () => {
          // LaMa needs its ONNX model, which cannot run on HarmonyOS: the classic inpainting stays in use
          showFailureToast(tr('generative_inpaint') + ': ONNX models are not available on HarmonyOS');
        }, 20, this.colors.surface)
      }
      .padding(8)
    } else if (this.drawMode.kind === DM_PRIVACY_BLUR) {
      Column() {
        EnhancedSliderItem({
          value: this.drawMode.blurRadius,
          title: tr('blur_radius'),
          icon: 'Rounded.BlurCircular',
          min: 5,
          max: 50,
          steps: 44,
          decimals: 0,
          containerColor: this.colors.surface,
          onValue: (v: number) => {
            const m = new DrawMode(DM_PRIVACY_BLUR);
            m.blurRadius = Math.round(v);
            this.drawMode = m;
          }
        })
      }
      .padding(8)
    } else if (this.drawMode.kind === DM_PIXELATION) {
      Column() {
        EnhancedSliderItem({
          value: this.drawMode.pixelSize,
          title: tr('pixel_size'),
          icon: 'Outlined.Cube',
          min: 10,
          max: 75,
          decimals: 2,
          containerColor: this.colors.surface,
          onValue: (v: number) => {
            const m = new DrawMode(DM_PIXELATION);
            m.pixelSize = Math.round(v * 100) / 100;
            this.drawMode = m;
          }
        })
      }
      .padding(8)
    } else if (this.drawMode.kind === DM_TEXT) {
      this.TextParams()
    } else if (this.drawMode.kind === DM_IMAGE) {
      this.ImageParams()
    } else if (this.drawMode.kind === DM_CUSTOM) {
      this.CustomParams()
    }
  }

  @Builder
  TextParams() {
    Column({ space: 4 }) {
      // RoundedTextField(label = text, singleLine = false): outlined, the label above the value
      Column() {
        Column() {
          Text(tr('text'))
            .fontSize(12)
            .fontColor(this.textFocused ? this.colors.primary : this.colors.onSurfaceVariant)
            .margin({ left: 16, top: 8 })
          TextArea({ text: this.drawMode.text })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding({ left: 16, right: 16, top: 2, bottom: 10 })
            .onFocus(() => {
              this.textFocused = true;
            })
            .onBlur(() => {
              this.textFocused = false;
            })
            .onChange((v: string) => {
              if (v !== this.drawMode.text) {
                const m = this.drawMode.copy();
                m.text = v;
                this.drawMode = m;
              }
            })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .borderRadius(16)
        .border({
          width: this.textFocused ? 2 : 1,
          color: this.textFocused ? this.colors.primary : this.colors.outline
        })
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
      .padding(8)
      .borderRadius(sRadius(byIndex(0, 2)))
      .backgroundColor(sBg(this.colors.surface))
      .drawModifier(shaped(byIndex(0, 2), this.colors.surface))
      .margin({ left: 8, right: 8 })

      this.FontSelector()
      Column() {
        this.SwitchRow('', tr('repeat_text'), tr('repeat_text_sub'), () => this.drawMode.isRepeated, () => {
          const m = this.drawMode.copy();
          m.isRepeated = !m.isRepeated;
          this.drawMode = m;
        }, this.drawMode.isRepeated ? 4 : { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 },
          this.colors.surface)
      }
      .padding({ left: 8, right: 8 })
      if (this.drawMode.isRepeated) {
        this.SliderIn(() => this.drawMode.repeatingInterval, tr('dash_size'), 0, 100, 0, 2, ' Pt',
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
            const m = this.drawMode.copy();
            m.repeatingInterval = v;
            this.drawMode = m;
          })
      }
    }
    .padding({ bottom: 8 })
  }

  fonts(): FontEntry[] {
    return defaultFonts().concat(customFonts());
  }

  // FontSelector: title + count badge + expand, chips in the font itself
  @Builder
  FontSelector() {
    Column() {
      Row() {
        IconBox({ name: 'Rounded.TextFields' })
        Text(tr('font'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 16 })
        Text(`${this.fonts().length}`)
          .fontSize(11)
          .fontColor(this.colors.onTertiary)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(8)
          .backgroundColor(this.colors.tertiary)
          .margin({ left: 2, bottom: 12 })
          .onClick(() => showConfetti())
        Blank()
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .rotate({ angle: this.fontsExpanded ? 180 : 0 })
        .animation({ duration: motion(200) })
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.fontsExpanded = !this.fontsExpanded;
        })
      }
      .width('100%')
      .padding({ left: 12, top: 12, right: 4 })

      Scroll() {
        Flex({ direction: FlexDirection.Column, wrap: FlexWrap.Wrap }) {
          ForEach(this.fonts(), (f: FontEntry) => {
            Text(f.name.length > 0 ? f.name : tr('system'))
              .fontFamily(f.family())
              .fontSize(14)
              .maxLines(1)
              .height(36)
              .padding({ left: 12, right: 12 })
              .margin(4)
              .borderRadius(10)
              .fontColor(this.drawMode.fontKey === f.key || (this.drawMode.fontKey === '' && f.key === '0') ?
              this.colors.onSecondary : this.colors.onSurface)
              .backgroundColor(this.drawMode.fontKey === f.key || (this.drawMode.fontKey === '' && f.key === '0') ?
              this.colors.secondary : this.colors.surfaceContainerHigh)
              .onClick(() => {
                const m = this.drawMode.copy();
                m.fontKey = f.key;
                this.drawMode = m;
              })
          }, (f: FontEntry) => `${f.key}-${this.drawMode.fontKey}`)
        }
        .height(this.fontsExpanded ? 132 : 44)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .height(this.fontsExpanded ? 140 : 52)
      .animation({ duration: motion(200) })
      .padding({ left: 4, right: 4 })
    }
    .borderRadius(sRadius(corner(4)))
    .backgroundColor(sBg(this.colors.surface))
    .drawModifier(shaped(corner(4), this.colors.surface))
    .margin({ left: 8, right: 8 })
  }

  @Builder
  ImageParams() {
    Column({ space: 4 }) {
      // ImageSelector: PreferenceItemOverload with the picture (CloverShape, 48 dp, over the transparency checker)
      // as the start icon and MiniEdit as the end icon; tap picks, long press opens the one-time picking dialog
      Row() {
        Stack() {
          TransparencyChecker()
          Image(this.drawMode.imageData.indexOf('://') < 0 ? emojiUri(this.drawMode.imageData) :
          this.drawMode.imageData)
            .width(48)
            .height(48)
            .objectFit(ImageFit.Cover)
        }
        .width(48)
        .height(48)
        .clipShape(new Path().commands(cloverPath(48)))
        .margin({ right: 16 })

        Column() {
          Text(tr('image')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('draw_image_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface, iconSize: 24 })
          .margin({ left: 8 })
          .accessibilityText(tr('edit'))
      }
      .width('100%')
      .padding(16)
      .borderRadius(sRadius(byIndex(0, 2)))
      .backgroundColor(sBg(this.colors.surface))
      .drawModifier(shaped(byIndex(0, 2), this.colors.surface))
      .margin({ left: 8, right: 8 })
      .width('auto')
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture().onAction(() => {
          this.showBrushPickDialog = true;
        }),
        TapGesture().onAction(() => {
          this.pickBrushImage();
        })))

      this.SliderIn(() => this.drawMode.repeatingInterval, tr('dash_size'), this.imageDashMin(), 100, 0, 2, ' Pt',
        { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
          const m = this.drawMode.copy();
          m.repeatingInterval = Math.max(this.imageDashMin(), Math.min(100, v));
          this.drawMode = m;
        })
    }
    .padding({ bottom: 8 })
  }

  imageDashMin(): number {
    return -Math.trunc((this.strokeWidth * 0.9) / 2);
  }

  @Builder
  CustomParams() {
    Column() {
      if (this.drawMode.filter !== undefined) {
        FilterItemView({
          item: this.drawMode.filter,
          revision: 0,
          canHide: false,
          bg: this.colors.surface,
          radius: 20,
          onChange: (v: number[]) => {
            const m = this.drawMode.copy();
            m.filter!.values = v;
            this.drawMode = m;
          },
          onRemove: () => {
            this.drawMode = new DrawMode(DM_CUSTOM);
          }
        })
        Row() {
          AppIcon({ name: 'Rounded.AutoFixHigh', color: mixColors(this.colors.onPrimaryContainer,
            this.colors.onTertiaryContainer, 0.4) })
          Text(tr('replace_filter'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
            .margin({ left: 8 })
        }
        .height(40)
        .padding({ left: 16, right: 24 })
        .margin({ top: 8 })
        .borderRadius(sRadius(CIRCLE))
        .backgroundColor(sBg(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
        .drawModifier(shaped(CIRCLE, mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
        .onClick(() => {
          this.showAddFilter = true;
        })
      } else {
        // InfoContainer(containerColor = surfaceContainerLow): Outlined.Info + 12 sp semi-bold text in
        // onSecondaryContainer at 50 %
        Row() {
          AppIcon({ name: 'Outlined.Info', color: hexAlpha(this.colors.onSecondaryContainer, 0.5) })
            .margin({ right: 8 })
          Text(tr('pick_filter_info'))
            .fontSize(12)
            .lineHeight(14)
            .fontWeight(FontWeight.Medium)
            .textAlign(TextAlign.Center)
            .fontColor(hexAlpha(this.colors.onSecondaryContainer, 0.5))
            .layoutWeight(1)
        }
        .width('100%')
        .padding(12)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.surfaceContainerLow))
        .drawModifier(shaped(corner(16), this.colors.surfaceContainerLow))
        // AddFilterButton (mixedContainer)
        Row() {
          AppIcon({ name: 'Rounded.AutoFixHigh', color: mixColors(this.colors.onPrimaryContainer,
            this.colors.onTertiaryContainer, 0.4) })
          Text(tr('add_filter'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
            .margin({ left: 8 })
        }
        .height(40)
        .padding({ left: 16, right: 24 })
        .margin({ top: 8 })
        .borderRadius(sRadius(CIRCLE))
        .backgroundColor(sBg(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
        .drawModifier(shaped(CIRCLE, mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4)))
        .onClick(() => {
          this.showAddFilter = true;
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 8, right: 8, bottom: 8 })
  }

  @Builder
  DrawModeCard() {
    Column() {
      IconButtonGroup({
        title: tr('draw_mode'),
        icons: this.modeValues().map((m: DrawMode) => drawModeIcon(m.kind)),
        selected: this.modeValues().findIndex((m: DrawMode) => m.kind === this.drawMode.kind),
        active: this.colors.secondary,
        activeContent: this.colors.onSecondary,
        onSelect: (i: number) => {
          this.updateDrawMode(this.modeValues()[i]);
        },
        onInfo: () => {
          this.showModeInfo = true;
        }
      })
      this.ModeParams()
    }
  }

  // PathModeSelector parameter cards
  canChangeFillColor(): boolean {
    return this.pathMode.isOutlined() && (this.drawMode.kind === DM_PEN || this.drawMode.kind === DM_HIGHLIGHTER ||
      this.drawMode.kind === DM_NEON);
  }

  setPath(p: DrawPathMode): void {
    this.pathMode = p;
  }

  @Builder
  PathParams() {
    PathModeParams({
      pathMode: this.pathMode,
      canChangeFillColor: this.canChangeFillColor(),
      onChange: (p: DrawPathMode) => this.setPath(p)
    })
  }

  @Builder
  PathModeCard() {
    Column() {
      IconButtonGroup({
        title: tr('draw_path_mode'),
        icons: this.pathValues().map((o: number) => pathModeIcon(o)),
        selected: this.pathValues().indexOf(this.pathMode.ordinal),
        active: this.colors.surfaceContainerHighest,
        activeContent: this.colors.onSurface,
        onSelect: (i: number) => {
          this.setPath(new DrawPathMode(this.pathValues()[i]).saveState(this.pathMode));
        },
        onInfo: () => {
          this.showPathInfo = true;
        }
      })
      this.PathParams()
    }
  }

  @Builder
  StampShapes() {
    Grid() {
      ForEach(iconShapeEntries().slice(0, iconShapeEntries().length - 1), (_d: Object, i: number) => {
        GridItem() {
          Stack() {
            Path()
              .commands(scaledCommands(iconShapeEntries()[i], vp2px(30), vp2px(30)))
              .fill(Color.Transparent)
              .stroke(this.colors.onSurfaceVariant)
              .strokeWidth(2)
              .width(30)
              .height(30)
          }
          .width(48)
          .height(48)
          .borderRadius(16)
          .border({
            width: 1,
            color: (this.lineStyle.shape < 0 ? 9 : this.lineStyle.shape) === i ?
            hexAlpha(this.colors.onPrimaryContainer, 0.7) : hexAlpha(this.colors.onSecondaryContainer, 0.1)
          })
          .backgroundColor((this.lineStyle.shape < 0 ? 9 : this.lineStyle.shape) === i ? this.colors.primaryContainer :
          Color.Transparent)
          .onClick(() => {
            const s = this.lineStyle.copy();
            s.shape = i;
            this.lineStyle = s;
          })
        }
      }, (_d: Object, i: number) => `${i}-${this.lineStyle.shape}`)
    }
    .rowsTemplate('1fr 1fr 1fr 1fr')
    .rowsGap(6)
    .columnsGap(6)
    .height(240)
    .padding(8)
  }

  @Builder
  LineStyleParams() {
    if (this.lineStyle.kind === LS_DASHED) {
      Column({ space: 4 }) {
        this.SliderIn(() => this.lineStyle.size, tr('dash_size'), 0, 100, 0, 2, ' Pt',
          { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
            const s = this.lineStyle.copy();
            s.size = v;
            this.lineStyle = s;
          })
        this.SliderIn(() => this.lineStyle.gap, tr('gap_size'), 0, 100, 0, 2, ' Pt',
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
            const s = this.lineStyle.copy();
            s.gap = v;
            this.lineStyle = s;
          })
      }
      .padding({ bottom: 8 })
    } else if (this.lineStyle.kind === LS_ZIGZAG) {
      Column() {
        this.SliderIn(() => 20.5 - this.lineStyle.heightRatio, tr('zigzag_ratio'), 0.5, 20, 0, 2, '',
          { topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
            const s = this.lineStyle.copy();
            s.heightRatio = 20.5 - v;
            this.lineStyle = s;
          })
      }
      .padding({ bottom: 8 })
    } else if (this.lineStyle.kind === LS_STAMPED) {
      Column({ space: 4 }) {
        Column() {
          Scroll() {
            this.StampShapes()
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
        }
        .borderRadius(sRadius(byIndex(0, 2)))
        .backgroundColor(sBg(this.colors.surface))
        .drawModifier(shaped(byIndex(0, 2), this.colors.surface))
        .margin({ left: 8, right: 8 })

        this.SliderIn(() => this.lineStyle.spacing, tr('spacing'), 0, 100, 0, 2, ' Pt',
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
            const s = this.lineStyle.copy();
            s.spacing = v;
            this.lineStyle = s;
          })
      }
      .padding({ bottom: 8 })
    }
  }

  @Builder
  LineStyleCard() {
    Column() {
      IconButtonGroup({
        title: tr('line_style'),
        icons: LINE_STYLE_ORDER.map((k: number) => lineStyleIcon(k)),
        selected: LINE_STYLE_ORDER.indexOf(this.lineStyle.kind),
        active: this.colors.secondaryContainer,
        activeContent: this.colors.onSecondaryContainer,
        onSelect: (i: number) => {
          this.lineStyle = new DrawLineStyle(LINE_STYLE_ORDER[i]);
        },
        onInfo: () => {
          this.showStyleInfo = true;
        }
      })
      this.LineStyleParams()
    }
  }

  @Builder
  GridCard() {
    Column() {
      this.SwitchRow('Outlined.GridOn', tr('helper_grid'), tr('helper_grid_sub'), () => this.grid.enabled, () => {
        this.grid.enabled = !this.grid.enabled;
        this.saveGrid();
      }, 24, '#00000000')
      if (this.grid.enabled) {
        Column({ space: 4 }) {
          Column() {
            ColorRowSelector({
              value: this.grid.color,
              title: tr('grid_color'),
              icon: 'Outlined.Palette',
              onChange: (c: number) => {
                this.grid.color = c;
                this.saveGrid();
              }
            })
          }
          .borderRadius(sRadius(byIndex(0, 2)))
          .backgroundColor(sBg(this.colors.surface))
          .drawModifier(shaped(byIndex(0, 2), this.colors.surface))
          .margin({ left: 8, right: 8 })

          this.SliderIn(() => this.grid.linesWidth, tr('line_width'), 0, 1.5, 0, 2, ' Pt',
            { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
              this.grid.linesWidth = v;
              this.saveGrid();
            }, 'Rounded.LineWeight')
          this.SliderIn(() => this.grid.cellWidth, tr('cell_width'), 1, 100, 0, 2, ' Pt',
            { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
              this.grid.cellWidth = v;
              this.saveGrid();
            }, 'Outlined.ViewColumn')
          this.SliderIn(() => this.grid.cellHeight, tr('cell_height'), 1, 100, 0, 2, ' Pt',
            { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
              this.grid.cellHeight = v;
              this.saveGrid();
            }, 'Outlined.TableRows')
          Column() {
            this.SwitchRow('Rounded.FormatLineSpacing', tr('primary_lines'), tr('primary_lines_sub'),
              () => this.grid.withPrimaryLines, () => {
                this.grid.withPrimaryLines = !this.grid.withPrimaryLines;
                this.saveGrid();
              }, { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, this.colors.surface)
          }
          .padding({ left: 8, right: 8 })
        }
        .padding({ top: 4, bottom: 8 })
      }
    }
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      if (this.drawMode.kind !== DM_SPOT_HEAL && this.drawMode.kind !== DM_WARP) {
        this.OpenColorPickerCard()
      }
      if (!this.drawMode.isPathEffect() && this.drawMode.kind !== DM_IMAGE && this.drawMode.kind !== DM_SPOT_HEAL &&
        this.drawMode.kind !== DM_WARP) {
        Column() {
          this.DrawColorRow()
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .border(sBorder(containerBorder(this.colors)))
        .backgroundColor(sBg(sheetContentColor(this.colors)))
        .drawModifier(shaped(corner(24), sheetContentColor(this.colors), containerBorder(this.colors)))
      }
      if (this.pathMode.canChangeStrokeWidth()) {
        EnhancedSliderItem({
          value: this.strokeWidth,
          title: tr(this.drawMode.kind === DM_TEXT ? 'font_size' : 'line_width'),
          icon: 'Rounded.LineWeight',
          min: this.drawMode.kind === DM_IMAGE ? 10 : 1,
          max: this.drawMode.kind === DM_IMAGE ? 120 : 100,
          decimals: 2,
          valueSuffix: ' Pt',
          radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => {
            this.strokeWidth = Math.round(v * 100) / 100;
          }
        })
      }
      if (this.drawMode.kind !== DM_HIGHLIGHTER && !this.drawMode.isPathEffect() &&
        this.drawMode.kind !== DM_SPOT_HEAL && this.drawMode.kind !== DM_WARP) {
        EnhancedSliderItem({
          value: this.brushSoftness,
          title: tr('brush_softness'),
          icon: 'Rounded.Dots',
          min: 0,
          max: 100,
          decimals: 2,
          valueSuffix: ' Pt',
          radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => {
            this.brushSoftness = Math.round(v * 100) / 100;
          }
        })
      }
      if (this.behavior === BEHAVIOR_BACKGROUND) {
        Column() {
          this.BgColorRow()
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .border(sBorder(containerBorder(this.colors)))
        .backgroundColor(sBg(sheetContentColor(this.colors)))
        .drawModifier(shaped(corner(24), sheetContentColor(this.colors), containerBorder(this.colors)))
      }
      if (this.drawMode.kind !== DM_NEON && !this.drawMode.isPathEffect() && this.drawMode.kind !== DM_SPOT_HEAL &&
        this.drawMode.kind !== DM_WARP) {
        EnhancedSliderItem({
          value: this.alpha,
          title: tr('paint_alpha'),
          icon: 'Rounded.Opacity',
          min: 0,
          max: 1,
          radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => {
            this.alpha = v;
          }
        })
      }
      Column() {
        this.DrawModeCard()
      }
      .width('100%')
      .borderRadius(sRadius(corner(24)))
      .border(sBorder(containerBorder(this.colors)))
      .backgroundColor(sBg(sheetContentColor(this.colors)))
      .drawModifier(shaped(corner(24), sheetContentColor(this.colors), containerBorder(this.colors)))

      if (this.drawMode.kind !== DM_WARP) {
        Column() {
          this.PathModeCard()
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .border(sBorder(containerBorder(this.colors)))
        .backgroundColor(sBg(sheetContentColor(this.colors)))
        .drawModifier(shaped(corner(24), sheetContentColor(this.colors), containerBorder(this.colors)))
      }
      if (this.pathMode.canShowLineAngle() && this.drawMode.kind !== DM_WARP) {
        this.SwitchRow('Rounded.Line', tr('show_line_angle'), tr('show_line_angle_sub'), () => this.showLineAngle,
          () => {
            this.showLineAngle = !this.showLineAngle;
          })
      }
      if (this.drawMode.kind !== DM_WARP) {
        Column() {
          this.LineStyleCard()
        }
        .width('100%')
        .borderRadius(sRadius(corner(24)))
        .border(sBorder(containerBorder(this.colors)))
        .backgroundColor(sBg(sheetContentColor(this.colors)))
        .drawModifier(shaped(corner(24), sheetContentColor(this.colors), containerBorder(this.colors)))
      }
      Column() {
        this.GridCard()
      }
      .width('100%')
      .borderRadius(sRadius(corner(24)))
      .border(sBorder(containerBorder(this.colors)))
      .backgroundColor(sBg(sheetContentColor(this.colors)))
      .drawModifier(shaped(corner(24), sheetContentColor(this.colors), containerBorder(this.colors)))
      this.SwitchRow('Outlined.ZoomIn', tr('magnifier'), tr('magnifier_sub'), () => appSettings.bool(K_MAGNIFIER, false),
        () => {
          appSettings.put(K_MAGNIFIER, !appSettings.getBool(K_MAGNIFIER, false));
        })
      if (!this.embedded) {
      Column() {
        this.SwitchRow('Outlined.Exif', tr('keep_exif'),
          appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? tr('always_clear_exif_sub') :
            (this.canWriteExif() ? tr('keep_exif_sub') : tr('image_exif_warning', this.format.title)),
          () => this.keepExif, () => {
            if (this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
              this.keepExif = !this.keepExif;
              this.setChanges(true);
            }
          })
      }
      .opacity(this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? 1 : 0.5)

      FormatSelector({
        // forceEnabled = drawBehavior is DrawBehavior.Background
        forceEnabled: this.behavior === BEHAVIOR_BACKGROUND,
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        cardColor: sheetContentColor(this.colors),
        onSelect: (f: ImageFormatInfo) => {
          this.format = f;
          this.setChanges(true);
        }
      })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
  }

  @Builder
  DrawColorRow() {
    ColorRowSelector({
      value: this.drawColor,
      title: tr('paint_color'),
      icon: 'Outlined.BrushColor',
      allowAlpha: false,
      defaultColors: COLOR_LIST,
      onChange: (c: number) => {
        this.drawColor = c;
      }
    })
  }

  @Builder
  BgColorRow() {
    ColorRowSelector({
      value: this.bgColor,
      title: tr('background_color'),
      icon: 'Outlined.BackgroundColor',
      onChange: (c: number) => {
        this.bgColor = c;
        this.setChanges(true);
      }
    })
  }

  // ------------------------------------------------------------------ sheets

  @Builder
  BgSetupContent() {
    Column({ space: 16 }) {
      Row({ space: 4 }) {
        this.SizeField(tr('width', ' '), this.bgW, (v: string) => {
          this.bgW = v;
        }, { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 })
        this.SizeField(tr('height', ' '), this.bgH, (v: string) => {
          this.bgH = v;
        }, { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
      }
      .width('100%')
      .padding(8)
      .borderRadius(sRadius(corner(24)))
      .backgroundColor(sBg(this.colors.surfaceContainerHigh))
      .drawModifier(shaped(corner(24), this.colors.surfaceContainerHigh))

      Column() {
        ColorRowSelector({
          value: this.bgSheetColor,
          title: tr('background_color'),
          icon: 'Outlined.BackgroundColor',
          onChange: (c: number) => {
            this.bgSheetColor = c;
          }
        })
      }
      .width('100%')
      .borderRadius(sRadius(corner(24)))
      .backgroundColor(sBg(this.colors.surfaceContainerHigh))
      .drawModifier(shaped(corner(24), this.colors.surfaceContainerHigh))
    }
    .padding(16)
  }

  // RoundedTextField (number, restrict 8192)
  @Builder
  SizeField(label: string, value: string, onChange: (v: string) => void, radius: BorderRadiuses) {
    Column() {
      Text(label.trim())
        .fontSize(12)
        .fontColor(this.colors.onSurfaceVariant)
        .padding({ left: 16, top: 8 })
      TextInput({ text: value })
        .type(InputType.Number)
        .fontSize(18)
        .fontColor(this.colors.onSurface)
        .backgroundColor(Color.Transparent)
        .onChange((v: string) => {
          const n = parseInt(v.replace(/[^0-9]/g, ''));
          const r = isNaN(n) ? '' : `${Math.min(8192, n)}`;
          if (r !== value) {
            onChange(r);
          }
        })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(radius)
    .border({ width: 1, color: this.colors.outline, radius: radius })
    .backgroundColor(this.colors.surfaceContainer)
  }

  build() {
    Stack() {
      Column() {
        if (this.behavior === BEHAVIOR_NONE) {
          LargeTopBar({
            title: tr('draw'),
            emoji: 'show',
            onBack: () => AppNav.forceBack()
          })
          Scroll() {
            this.NoData()
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)

          // BottomButtonsBlock(isNoData, showNullDataButtonAsContainer): the pick button in the bar
          Row() {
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
              LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
              TapGesture().onAction(() => this.onPickMore())))
          }
          .width('100%')
          .height(80 + this.navBarHeight)
          .justifyContent(appSettings.num('alignment', 1) === 0 ? FlexAlign.Start :
            (appSettings.num('alignment', 1) === 2 ? FlexAlign.End : FlexAlign.Center))
          .padding({ left: 16, right: 16, bottom: this.navBarHeight })
          .backgroundColor(this.colors.surfaceContainer)
        } else {
          if (this.embedded) {
            this.EmbeddedTopBar()
          } else {
            this.TopBar()
          }
          BottomScaffold({
            expanded: this.sheetOpen,
            onExpandedChange: (v: boolean) => {
              this.sheetOpen = v;
            },
            main: () => {
              this.Main()
            },
            buttons: () => {
              this.Buttons()
            },
            controls: () => {
              this.Controls()
            }
          })
            .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showBgSetup) {
        ModalSheet({
          titleIcon: 'Rounded.ImagesearchRoller',
          title: tr('draw'),
          confirmText: tr('ok'),
          onDismiss: () => {
            this.showBgSetup = false;
          },
          onConfirm: () => this.startDrawOnBackground(),
          content: () => {
            this.BgSetupContent()
          }
        })
      }
      if (this.showModeInfo) {
        ModalSheet({
          title: tr('draw_mode'),
          confirmText: tr('close'),
          onDismiss: () => {
            this.showModeInfo = false;
          },
          onConfirm: () => {
            this.showModeInfo = false;
          },
          content: () => {
            this.InfoSheetContent(this.modeValues().map((m: DrawMode) => drawModeTitle(m.kind)),
              this.modeValues().map((m: DrawMode) => drawModeSubtitle(m.kind)),
              this.modeValues().map((m: DrawMode) => drawModeIcon(m.kind)))
          }
        })
      }
      if (this.showPathInfo) {
        ModalSheet({
          title: tr('draw_path_mode'),
          confirmText: tr('close'),
          onDismiss: () => {
            this.showPathInfo = false;
          },
          onConfirm: () => {
            this.showPathInfo = false;
          },
          content: () => {
            this.InfoSheetContent(this.pathValues().map((o: number) => pathModeTitle(o)),
              this.pathValues().map((o: number) => pathModeSubtitle(o)),
              this.pathValues().map((o: number) => pathModeIcon(o)))
          }
        })
      }
      if (this.showStyleInfo) {
        ModalSheet({
          // the source's line style sheet is titled "Draw mode"
          title: tr('draw_mode'),
          confirmText: tr('close'),
          onDismiss: () => {
            this.showStyleInfo = false;
          },
          onConfirm: () => {
            this.showStyleInfo = false;
          },
          content: () => {
            this.InfoSheetContent(LINE_STYLE_ORDER.map((k: number) => lineStyleTitle(k)),
              LINE_STYLE_ORDER.map((k: number) => lineStyleTitle(k) + '_sub'),
              LINE_STYLE_ORDER.map((k: number) => lineStyleIcon(k)))
          }
        })
      }
      if (this.showAddFilter) {
        AddFiltersSheet({
          previewImage: undefined,
          canAddTemplates: false,
          onDismiss: () => {
            this.showAddFilter = false;
          },
          onPick: (f: FilterInstance) => {
            const m = new DrawMode(DM_CUSTOM);
            m.filter = f;
            this.drawMode = m;
            this.showAddFilter = false;
          }
        })
      }
      if (this.showPipette) {
        PickColorFromImageSheet({
          bitmap: this.pipetteBitmap,
          color: this.pipetteColor,
          onColorChange: (c: number) => {
            this.pipetteColor = c;
          },
          onDismiss: () => {
            this.showPipette = false;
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
            this.setChanges(false);
            this.resetDrawBehavior();
          }
        })
      }
      if (this.healProgress >= 0) {
        Stack() {
          Column().width('100%').height('100%').backgroundColor('#66000000')
          Column() {
            Stack() {
              Progress({ value: this.healProgress * 100, total: 100, type: ProgressType.Ring })
                .width(72)
                .height(72)
                .color(this.colors.primary)
                .style({ strokeWidth: 6 })
              Text(`${Math.round(this.healProgress * 100)}%`)
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
            }

            Text(tr('cancel'))
              .fontSize(14)
              .fontColor(this.colors.primary)
              .margin({ top: 16 })
              .onClick(() => {
                // cancel: the path is removed again
                if (this.paths.length > 0) {
                  this.removePath(this.paths[this.paths.length - 1]);
                }
                this.healProgress = -1;
              })
          }
          .padding(24)
          .borderRadius(sRadius(CIRCLE))
          .backgroundColor(sBg(this.colors.surfaceContainerHigh))
          .drawModifier(shaped(CIRCLE, this.colors.surfaceContainerHigh))
        }
        .width('100%')
        .height('100%')
      }
      if (this.busy) {
        SavingOverlay({
          done: 0,
          total: 0,
          onCancel: () => {
            this.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showBrushPickDialog, this.BrushPickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  // OneTimeImagePickingDialog of the brush ImageSelector
  @Builder
  BrushPickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showBrushPickDialog = false;
          this.pickBrushImage(mode);
        },
        onClose: () => {
          this.showBrushPickDialog = false;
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
