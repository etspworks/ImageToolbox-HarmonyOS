// Port of feature/erase-background: EraseBackgroundContent + EraseBackgroundComponent (BitmapEraser through the shared
// BitmapDrawer in erase mode, RecoverModeCard / RecoverModeButton, AutoEraseBackgroundCard,
// OriginalImagePreviewAlphaSelector, TrimImageToggle) and Single Edit's EraseBackgroundEditOption (embedded).
// The automatic removal uses HarmonyOS Core Vision subject segmentation: the source's ONNX background models
// (U2NetP, RMBG, ...) cannot run here.
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { subjectSegmentation } from '@kit.CoreVisionKit';
import { drawing } from '@kit.ArkGraphics2D';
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
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ModalSheet } from '../components/ModalSheet';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { showConfetti } from '../common/Confetti';
import { byIndex } from '../components/Shapes';
import { BottomScaffold, sheetContentColor } from '../components/BottomScaffold';
import { BitmapDrawer, HelperGrid } from '../components/BitmapDrawer';
import { IconButtonGroup } from '../components/IconButtonGroup';
import { EditOptionTopBar } from '../components/EditOptionTopBar';
import { MarqueeRow } from '../components/Marquee';
import { lockDrawOrientation, unlockDrawOrientation } from '../common/WindowUtil';
import {
  DrawPathMode, PathPaint, pathModeIcon, pathModeSubtitle, pathModeTitle, PM_FLOOD_FILL, PM_FREE, PM_LASSO, PM_LINE,
  PM_OVAL, PM_RECT, PM_SPRAY
} from '../common/draw/DrawTypes';
import { eraseComposite, eraseShader, newPixelMap, pixelMapFromBgra, readBgra } from '../common/draw/DrawEngine';

const EXIF_EXTS = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'avif', 'jxl', 'jp2', 'tiff', 'tif'];
const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];
const K_GRID = 'fast_HelperGridParams';
const K_MAGNIFIER = 'MAGNIFIER_ENABLED';
// DrawPathModeSelector values of the eraser
const ERASE_PATH_MODES: number[] = [PM_FREE, PM_FLOOD_FILL, PM_SPRAY, PM_LINE, PM_LASSO, PM_RECT, PM_OVAL];
// BgModelType.entries of the FOSS flavour (MlKit removed), Default = U2NetP
const BG_MODELS: string[] = ['U2NetP', 'U2Net', 'RMBG', 'InSPyReNet', 'BiRefNet', 'ISNet', 'YOLO', 'MODNet'];

class GridJson {
  color: number = 0x80000000;
  cellWidth: number = 20;
  cellHeight: number = 20;
  linesWidth: number = 0;
  enabled: boolean = false;
  withPrimaryLines: boolean = false;
}

@ComponentV2
export struct EraseBgTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  // Single Edit's EraseBackgroundEditOption: close / "Erase background" / Done (after erasing), no save/share
  @Param embedded: boolean = false;
  @Event onEmbeddedDone: (pm: image.PixelMap) => void = () => {
  };
  @Event onEmbeddedClose: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local img?: LoadedImage = undefined;
  // internalBitmap: the picture as loaded; bitmap: the picture after the automatic removal (or the original)
  @Local original?: image.PixelMap = undefined;
  @Local bitmap?: image.PixelMap = undefined;
  @Local imageW: number = 1;
  @Local imageH: number = 1;
  @Local loading: boolean = false;
  @Local paths: PathPaint[] = [];
  @Local lastPaths: PathPaint[] = [];
  @Local undonePaths: PathPaint[] = [];
  @Local pathMode: DrawPathMode = new DrawPathMode(PM_FREE);
  @Local strokeWidth: number = 20;
  @Local brushSoftness: number = 0;
  @Local originalAlpha: number = 0.2;
  @Local isRecoveryOn: boolean = false;
  @Local panEnabled: boolean = false;
  @Local trimImage: boolean = true;
  @Local saveExif: boolean = false;
  @Local grid: HelperGrid = new HelperGrid();
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local selectedModel: number = 0;
  @Local sheetOpen: boolean = false;
  @Local busy: boolean = false;
  @Local erasing: boolean = false;
  @Local showExit: boolean = false;
  @Local showPathInfo: boolean = false;
  @Local navBarHeight: number = 0;
  @Local statusBarHeight: number = 0;
  @Local haveChanges: boolean = false;
  // Single Edit: autoErased shows Done and guards the close button
  @Local autoErased: boolean = false;
  private autoEraseCount: number = 0;
  private cancelled: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };
  private embeddedBack: () => void = () => this.closeEmbedded();
  private backPushed: boolean = false;

  aboutToAppear(): void {
    lockDrawOrientation();
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.strokeWidth = appSettings.num('DEFAULT_DRAW_LINE_WIDTH', 20);
    this.loadGrid();
    if (this.embedded) {
      pushBackHandler(this.embeddedBack);
    }
    if (this.uris.length > 0) {
      this.setUri(this.uris[0]);
    }
  }

  aboutToDisappear(): void {
    unlockDrawOrientation();
    if (this.embedded) {
      popBackHandler(this.embeddedBack);
    }
    if (this.backPushed) {
      popBackHandler(this.backHandler);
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

  // ------------------------------------------------------------------ state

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

  async setUri(uri: string): Promise<void> {
    this.autoEraseCount = 0;
    this.loading = true;
    this.paths = [];
    this.lastPaths = [];
    this.undonePaths = [];
    try {
      const li = await loadImage(uri);
      this.img = li;
      const pm = li.pixelMap!;
      const info = pm.getImageInfoSync();
      this.imageW = info.size.width;
      this.imageH = info.size.height;
      this.original = pm;
      this.bitmap = pm;
      this.format = formatForExt(li.ext);
      autoContentColors(pm);
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.loading = false;
  }

  addPath(pp: PathPaint): void {
    this.paths = this.paths.concat([pp]);
    this.undonePaths = [];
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

  resetImage(): void {
    this.autoEraseCount = 0;
    this.bitmap = this.original;
    this.paths = [];
    this.lastPaths = [];
    if (this.embedded) {
      // EraseBackgroundEditOption onReset: bitmapState = bitmap; autoErased = true
      this.autoErased = true;
    }
  }

  canWriteExif(): boolean {
    return EXIF_EXTS.indexOf(this.format.ext) >= 0;
  }

  // ------------------------------------------------------------------ output

  // getErasedBitmap: the paths applied to the full picture (after the automatic removal when there was one); the
  // recovery shader is always the original
  async erasedBitmap(canTrim: boolean): Promise<image.PixelMap | undefined> {
    const base = this.autoEraseCount === 0 ? this.original : this.bitmap;
    if (!base) {
      return undefined;
    }
    const info = base.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    const out = await eraseComposite(base, eraseShader(this.original, w, h), this.paths, w, h);
    if (this.trimImage && canTrim) {
      await trimTransparent(out);
    }
    return out;
  }

  async output(): Promise<ArrayBuffer | undefined> {
    this.cancelled = false;
    const pm = await this.erasedBitmap(true);
    if (!pm || this.cancelled) {
      return undefined;
    }
    let data = await encodeFormat(pm, this.format, 100);
    pm.release();
    if (this.saveExif && this.canWriteExif() && this.img) {
      try {
        data = await withExif(this.ctx(), data, await readExif(this.img.uri));
      } catch (e) {
      }
    }
    return data;
  }

  outName(data: ArrayBuffer): string {
    let w = this.imageW;
    let h = this.imageH;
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
      const uri = await saveWithPicker(this.ctx(), this.outName(data), data, this.img ? this.img.uri : undefined);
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
      }
      showConfetti();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async copy(): Promise<void> {
    this.busy = true;
    this.cancelled = false;
    try {
      const pm = await this.erasedBitmap(true);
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

  // autoEraseBackground: the subject of the current erased picture, its alpha healed with the source's
  async autoErase(): Promise<void> {
    this.sheetOpen = false;
    let src: image.PixelMap | undefined = undefined;
    try {
      src = await this.erasedBitmap(false);
    } catch (e) {
      src = undefined;
    }
    if (!src) {
      return;
    }
    this.erasing = true;
    try {
      const res = await subjectSegmentation.doSegmentation({ pixelMap: await rgbaCopy(src) },
        { maxCount: 1, enableSubjectDetails: false, enableSubjectForegroundImage: true });
      const out = await placeSubject(src, res.fullSubject.foregroundImage, res.fullSubject.subjectRectangle);
      this.bitmap = out;
      this.paths = [];
      this.lastPaths = [];
      this.undonePaths = [];
      this.erasing = false;
      showConfetti();
      this.autoEraseCount++;
      this.autoErased = true;
      this.setChanges(true);
    } catch (e) {
      this.erasing = false;
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? `${e}`));
    }
  }

  // Single Edit: FullscreenEditOption(canGoBack = paths.isEmpty() && !autoErased)
  closeEmbedded(): void {
    if (this.showExit) {
      this.showExit = false;
    } else if (this.paths.length > 0 || this.autoErased) {
      this.showExit = true;
    } else {
      this.onEmbeddedClose();
    }
  }

  async finishEmbedded(): Promise<void> {
    this.busy = true;
    this.cancelled = false;
    try {
      const pm = await this.erasedBitmap(true);
      this.busy = false;
      if (pm && !this.cancelled) {
        this.onEmbeddedDone(pm);
      }
    } catch (e) {
      this.busy = false;
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
  }

  leave(): void {
    if (this.embedded) {
      this.closeEmbedded();
    } else if (this.haveChanges) {
      this.showExit = true;
    } else {
      AppNav.forceBack();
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

  // PanModeButton / undo / redo + RecoverModeButton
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
        name: 'Rounded.Healing',
        color: this.isRecoveryOn ? mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4) :
        this.colors.onSurface
      })
    }
    .width(48)
    .height(48)
    .enabled(!this.panEnabled)
    .opacity(this.panEnabled ? 0.38 : 1)
    .backgroundColor(this.isRecoveryOn ? mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4) :
    Color.Transparent)
    .animation({ duration: motion(200) })
    .accessibilityText('Brush')
    .onClick(() => {
      this.isRecoveryOn = !this.isRecoveryOn;
    })
  }

  @Builder
  TopBar() {
    Row() {
      this.IconBtn('Rounded.ArrowBack', tr('exit'), () => true, () => this.leave())
      // TopAppBarTitle: a marquee title
      Column() {
        MarqueeRow() {
          Text(this.loading ? tr('loading') : tr('background_remover'))
            .fontSize(22)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .margin({ left: 8 })
      .clip(true)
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
      this.IconBtn('Outlined.Delete', tr('delete'), () => this.paths.length > 0, () => this.clearDrawing())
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
    .borderRadius(16)
    .backgroundColor(color)
    .shadow(fabShadow())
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
        this.IconBtn('Rounded.Tune', tr('properties'), () => true, () => {
          this.sheetOpen = !this.sheetOpen;
        })
      } else {
        this.Fab('Rounded.AddPhotoAlt', tr('pick_image_alt'), this.colors.tertiaryContainer,
          this.colors.onTertiaryContainer, () => this.onPickMore(), () => this.onPickMoreLong())
        Blank().width(8).layoutWeight(0)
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
      picture: this.bitmap,
      imageW: this.imageW,
      imageH: this.imageH,
      fullW: this.imageW,
      paths: this.paths,
      strokeWidth: this.strokeWidth,
      brushSoftness: this.brushSoftness,
      pathMode: this.pathMode,
      panEnabled: this.panEnabled,
      grid: this.grid,
      eraseMode: true,
      recoveryOn: this.isRecoveryOn,
      shaderPicture: this.original,
      originalAlpha: this.originalAlpha,
      onAddPath: (pp: PathPaint) => this.addPath(pp)
    })
  }

  // ------------------------------------------------------------------ controls

  @Builder
  SwitchRow(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void,
    radius: BorderRadiuses | number = 24, bg: string = '', enabled: boolean = true) {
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

      AppSwitch({ checked: on(), interactive: enabled, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(bg.length > 0 ? bg : sheetContentColor(this.colors))
    .opacity(enabled ? 1 : 0.5)
    .onClick(() => {
      if (enabled) {
        toggle();
      }
    })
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

  // AutoEraseBackgroundCard
  @Builder
  ModelChip(t: string, i: number) {
    Row() {
      Text(t)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(i === this.selectedModel ? this.colors.onSecondaryContainer : this.colors.onSurface)
      // the default (bundled) model has no download icon; the others cannot be downloaded and run here (ONNX)
      if (i > 0) {
        AppIcon({
          name: 'Rounded.DownloadForOffline',
          color: i === this.selectedModel ? this.colors.onSecondaryContainer : this.colors.onSurface
        })
          .margin({ left: 8 })
      }
    }
    .height(40)
    .padding({ left: 16, right: 16 })
    .borderRadius(i === this.selectedModel ? 20 : {
      topLeft: i === 0 ? 20 : 8, bottomLeft: i === 0 ? 20 : 8,
      topRight: i === BG_MODELS.length - 1 ? 20 : 8, bottomRight: i === BG_MODELS.length - 1 ? 20 : 8
    })
    .backgroundColor(i === this.selectedModel ? this.colors.secondaryContainer : this.colors.surface)
    .onClick(() => {
      if (i !== this.selectedModel) {
        // downloadModel(type) fails here: the selection falls back to the default model
        showFailureToast(tr('smth_went_wrong', `${t}: ONNX models are not available on HarmonyOS`));
      }
    })
  }

  @Builder
  AutoEraseCard() {
    Column() {
      Scroll() {
        Row({ space: 2 }) {
          ForEach(BG_MODELS, (t: string, i: number) => {
            this.ModelChip(t, i)
          }, (t: string, i: number) => `${t}-${i === this.selectedModel}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      Row() {
        Text(tr('auto_erase_background'))
          .fontSize(16)
          .layoutWeight(1)
          .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
        AppIcon({
          name: 'Rounded.AutoFixHigh',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
        })
      }
      .width('100%')
      .padding(16)
      .margin({ top: 8 })
      .borderRadius(16)
      .backgroundColor(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.7))
      .accessibilityText(tr('auto_erase_background'))
      .onClick(() => {
        this.autoErase();
      })

      Row() {
        AppIcon({ name: 'Rounded.SettingsBackupRestore', color: this.colors.onErrorContainer })
        Text(tr('restore_image'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onErrorContainer)
          .margin({ left: 8 })
      }
      .width('100%')
      .height(40)
      .justifyContent(FlexAlign.Center)
      .margin({ top: 8 })
      .borderRadius(20)
      .backgroundColor(hexAlpha(this.colors.errorContainer, 0.2))
      .onClick(() => this.resetImage())
    }
    .width('100%')
    .padding(8)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
  }

  @Builder
  PathParams() {
    if (this.pathMode.ordinal === PM_RECT) {
      Column({ space: 4 }) {
        this.SliderIn(() => this.pathMode.rotationDegrees, tr('angle'), 0, 360, 0, 0, '',
          { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
            const p = this.pathMode.copy();
            p.rotationDegrees = Math.round(v);
            this.pathMode = p;
          })
        this.SliderIn(() => this.pathMode.cornerRadius, tr('radius'), 0, 0.5, 0, 2, '',
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
            const p = this.pathMode.copy();
            p.cornerRadius = Math.round(v * 100) / 100;
            this.pathMode = p;
          })
      }
      .padding({ bottom: 8 })
    } else if (this.pathMode.ordinal === PM_FLOOD_FILL) {
      Column() {
        this.SliderIn(() => this.pathMode.tolerance, tr('tolerance'), 0, 1, 0, 2, '',
          { topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 16 }, (v: number) => {
            const p = this.pathMode.copy();
            p.tolerance = Math.round(v * 100) / 100;
            this.pathMode = p;
          })
      }
      .padding({ bottom: 8 })
    } else if (this.pathMode.ordinal === PM_SPRAY) {
      Column({ space: 4 }) {
        this.SliderIn(() => this.pathMode.density, tr('density'), 1, 500, 0, 0, '',
          { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
            const p = this.pathMode.copy();
            p.density = Math.round(v);
            this.pathMode = p;
          })
        this.SliderIn(() => this.pathMode.pixelSize, tr('pixel_size'), 0.5, 20, 0, 2, '',
          { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 }, (v: number) => {
            const p = this.pathMode.copy();
            p.pixelSize = Math.round(v * 100) / 100;
            this.pathMode = p;
          })
        Column() {
          this.SwitchRow('Rounded.Square', tr('square_particles'), tr('square_particles_sub'),
            () => this.pathMode.isSquareShaped, () => {
              const p = this.pathMode.copy();
              p.isSquareShaped = !p.isSquareShaped;
              this.pathMode = p;
            }, { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, this.colors.surface)
        }
        .padding({ left: 8, right: 8 })
      }
      .padding({ bottom: 8 })
    }
  }

  @Builder
  PathModeCard() {
    Column() {
      IconButtonGroup({
        title: tr('draw_path_mode'),
        icons: ERASE_PATH_MODES.map((o: number) => pathModeIcon(o)),
        selected: ERASE_PATH_MODES.indexOf(this.pathMode.ordinal),
        active: this.colors.surfaceContainerHighest,
        activeContent: this.colors.onSurface,
        onSelect: (i: number) => {
          this.pathMode = new DrawPathMode(ERASE_PATH_MODES[i]).saveState(this.pathMode);
        },
        onInfo: () => {
          this.showPathInfo = true;
        }
      })
      this.PathParams()
    }
    .width('100%')
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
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
          .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
          .backgroundColor(this.colors.surface)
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
    .width('100%')
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      // RecoverModeCard
      this.SwitchRow('Rounded.Healing', tr('restore_background'), tr('restore_background_sub'),
        () => this.isRecoveryOn, () => {
          this.isRecoveryOn = !this.isRecoveryOn;
        }, 24, '', !this.panEnabled)
      this.AutoEraseCard()
      // OriginalImagePreviewAlphaSelector
      EnhancedSliderItem({
        value: this.originalAlpha,
        title: tr('original_image_preview_alpha'),
        icon: 'Rounded.ImageSearch',
        min: 0,
        max: 1,
        decimals: 2,
        radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
        containerColor: sheetContentColor(this.colors),
        onValue: (v: number) => {
          this.originalAlpha = Math.round(v * 100) / 100;
        }
      })
      this.PathModeCard()
      if (this.pathMode.canChangeStrokeWidth()) {
        EnhancedSliderItem({
          value: this.strokeWidth,
          title: tr('line_width'),
          icon: 'Rounded.LineWeight',
          min: 1,
          max: 100,
          decimals: 2,
          valueSuffix: ' Pt',
          radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => {
            this.strokeWidth = Math.round(v * 100) / 100;
          }
        })
      }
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
      // TrimImageToggle
      this.SwitchRow('Outlined.ScissorsSmall', tr('trim_image'), tr('trim_image_sub'), () => this.trimImage, () => {
        this.trimImage = !this.trimImage;
        this.setChanges(true);
      })
      this.GridCard()
      this.SwitchRow('Outlined.ZoomIn', tr('magnifier'), tr('magnifier_sub'), () => appSettings.bool(K_MAGNIFIER, false),
        () => {
          appSettings.put(K_MAGNIFIER, !appSettings.getBool(K_MAGNIFIER, false));
        })
      if (!this.embedded) {
        Column() {
          this.SwitchRow('Outlined.Exif', tr('keep_exif'),
            appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? tr('always_clear_exif_sub') :
              (this.canWriteExif() ? tr('keep_exif_sub') : tr('image_exif_warning', this.format.title)),
            () => this.saveExif, () => {
              if (this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
                this.saveExif = !this.saveExif;
                this.setChanges(true);
              }
            })
        }
        .opacity(this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? 1 : 0.5)

        // ImageFormatSelector(entries = ImageFormatGroup.alphaContainedEntries)
        FormatSelector({
          formats: FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0),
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
  InfoSheetContent(titles: string[], subs: string[], icons: string[]) {
    Column({ space: 4 }) {
      ForEach(titles, (t: string, i: number) => {
        Column() {
          Row() {
            IconBox({ name: icons[i] })
            Text(tr(t))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ left: 16 })
          }
          .padding(16)

          Text(tr(subs[i]))
            .fontSize(14)
            .lineHeight(18)
            .fontColor(this.colors.onSurface)
            .padding({ left: 16, right: 16, bottom: 16 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .borderRadius(byIndex(i, titles.length))
        .backgroundColor(sheetContentColor(this.colors))
        .border(containerBorder(this.colors))
      }, (t: string) => t)
    }
    .padding(8)
  }

  build() {
    Stack() {
      Column() {
        if (this.embedded) {
          EditOptionTopBar({
            title: tr('erase_background'),
            showDone: this.paths.length > 0 || this.autoErased,
            onClose: () => this.closeEmbedded(),
            onDone: () => {
              this.finishEmbedded();
            }
          })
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
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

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
            this.InfoSheetContent(ERASE_PATH_MODES.map((o: number) => pathModeTitle(o)),
              ERASE_PATH_MODES.map((o: number) => pathModeSubtitle(o)),
              ERASE_PATH_MODES.map((o: number) => pathModeIcon(o)))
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
              this.setChanges(false);
              AppNav.forceBack();
            }
          }
        })
      }
      // LoadingDialog(isSaving || isImageLoading || isErasingBG, canCancel = isSaving)
      if (this.busy || this.loading || this.erasing) {
        SavingOverlay({
          done: 0,
          total: 0,
          canCancel: this.busy,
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

// the segmentation service takes RGBA_8888 pixel maps only (a BGRA canvas fails with "Failed to run")
async function rgbaCopy(pm: image.PixelMap): Promise<image.PixelMap> {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = readBgra(pm);
  const px = new Uint8Array(buf);
  for (let i = 0; i < px.length; i += 4) {
    const b = px[i];
    px[i] = px[i + 2];
    px[i + 2] = b;
  }
  return image.createPixelMap(buf, {
    size: { width: w, height: h },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
}

// AndroidAutoBackgroundRemover.removeBackgroundFromImage + healAlpha: the segmented subject placed on a transparent
// canvas of the source's size; where the source was already translucent its alpha is kept
async function placeSubject(src: image.PixelMap, fg: image.PixelMap,
  rect: subjectSegmentation.Rectangle): Promise<image.PixelMap> {
  const si = src.getImageInfoSync();
  const w = si.size.width;
  const h = si.size.height;
  const fi = fg.getImageInfoSync();
  const placed = await newPixelMap(w, h);
  const canvas = new drawing.Canvas(placed);
  if (fi.size.width === w && fi.size.height === h) {
    canvas.drawImage(fg, 0, 0);
  } else {
    canvas.drawImageRect(fg, {
      left: rect.left, top: rect.top, right: rect.left + rect.width, bottom: rect.top + rect.height
    }, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  }
  // healAlpha(original = src)
  const ob = new Uint8Array(readBgra(src));
  const pbuf = readBgra(placed);
  const pb = new Uint8Array(pbuf);
  for (let i = 3; i < pb.length; i += 4) {
    if (ob[i] < 255) {
      pb[i] = ob[i];
    }
  }
  placed.release();
  return pixelMapFromBgra(pbuf, w, h);
}

// TrickleUtils.trimEmptyParts: crop away fully transparent borders (in place)
export async function trimTransparent(pm: image.PixelMap): Promise<void> {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(pm.getPixelBytesNumber());
  await pm.readPixelsToBuffer(buf);
  const px = new Uint8Array(buf);
  const stride = pm.getBytesNumberPerRow();
  let minX = w;
  let minY = h;
  let maxX = -1;
  let maxY = -1;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      if (px[y * stride + x * 4 + 3] !== 0) {
        if (x < minX) {
          minX = x;
        }
        if (x > maxX) {
          maxX = x;
        }
        if (y < minY) {
          minY = y;
        }
        if (y > maxY) {
          maxY = y;
        }
      }
    }
  }
  if (maxX >= minX && maxY >= minY && (minX > 0 || minY > 0 || maxX < w - 1 || maxY < h - 1)) {
    await pm.crop({ x: minX, y: minY, size: { width: maxX - minX + 1, height: maxY - minY + 1 } });
  }
}
