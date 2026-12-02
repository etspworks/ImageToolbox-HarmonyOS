// Fractals (82): port of FractalGenerationContent, FractalPreview (pan / pinch / double-tap zoom, long press copies
// the coordinate, the 3D camera orbit with its gesture guide), FractalParamsSelection, FractalCameraGestureGuide and
// FractalGenerationComponent (output size, history, save / share / copy / edit with the loading dialog).
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { cssColor } from '../common/ColorUtil';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, ImageFormatInfo, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { QualitySelector } from '../components/PresetSelector';
import { showToast, toasts } from '../common/Toast';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { IconBox } from '../components/IconBox';
import { BottomScaffold } from '../components/BottomScaffold';
import { GRADIENT_PALETTES, GradientPalette } from '../common/Gradients';
import {
  CAP_BAILOUT, CAP_CAMERA, CAP_ITER, CAP_JULIA, CAP_NOVA, CAP_PHOENIX, CAP_POWER, CAP_QUAT, CoefSpec, COLORING_KEYS,
  defaultParams, fitOutput, formattedZoom, FormulaInfo, FractalParams, MAX_DISTANCE, MAX_ITERATIONS, MAX_NOVA,
  MAX_PITCH, MAX_POWER, MAX_SS, MAX_YAW, maxOutputPixels, MIN_DIRECT_RENDER_SPAN, MIN_DISTANCE, MIN_ITERATIONS,
  MIN_NOVA, MIN_PALETTE_CYCLES, MIN_PITCH, MIN_POWER, MIN_SS, MIN_YAW, ORBIT_DEGREES_PER_VIEWPORT, POLICY_FIXED,
  POLICY_KEYS, shortNumber, SUPPORTED_FORMULAS
} from '../common/fractal/FractalModel';
import { FractalCancel, renderFractal } from '../common/fractal/FractalTask';

const DEFAULT_OUTPUT = 1080;
const PREVIEW_2D = 1024;
const PREVIEW_3D = 480;
const PREVIEW_DENSITY = 900;
const PREVIEW_DEBOUNCE = 350;
const HISTORY_DEBOUNCE = 500;
const THUMB = 84;

const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };

class FractalSnapshot {
  params: FractalParams;
  outW: number;
  outH: number;
  specW: number;
  specH: number;
  format: ImageFormatInfo;
  quality: number;

  constructor(params: FractalParams, outW: number, outH: number, specW: number, specH: number,
    format: ImageFormatInfo, quality: number) {
    this.params = params.copy();
    this.outW = outW;
    this.outH = outH;
    this.specW = specW;
    this.specH = specH;
    this.format = format;
    this.quality = quality;
  }
}

function coefLabel(s: CoefSpec): string {
  switch (s.label) {
    case 'Sigma':
      return 'σ';
    case 'Rho':
      return 'ρ';
    case 'Beta':
      return 'β';
    case 'Scale':
      return tr('scale');
    case 'Fold':
      return tr('fractal_fold');
    case 'MinimumRadius':
      return tr('fractal_minimum_radius');
    default:
      return s.label;
  }
}

function signedDegrees(v: number): string {
  return v > 0 ? `+${v}°` : (v < 0 ? `−${Math.abs(v)}°` : '0°');
}

@ComponentV2
export struct FractalTool {
  colors: ColorScheme = appSettings.colors;
  @Local params: FractalParams = defaultParams();
  @Local outW: number = DEFAULT_OUTPUT;
  @Local outH: number = DEFAULT_OUTPUT;
  @Local specW: number = 0;
  @Local specH: number = 0;
  @Local wText: string = '';
  @Local hText: string = '';
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local loading: boolean = true;
  @Local undoStack: FractalSnapshot[] = [];
  @Local redoStack: FractalSnapshot[] = [];
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local busy: boolean = false;
  @Local sheetOpen: boolean = false;
  @Local showGuide: boolean = true;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  // the preview area and the preview box (vp)
  @Local areaW: number = 0;
  @Local areaH: number = 0;
  @Local boxW: number = 1;
  @Local boxH: number = 1;
  // the temporary transform while a 2D gesture runs (FractalPreview temporaryScale / temporaryOffset)
  @Local tmpScale: number = 1;
  @Local tmpX: number = 0;
  @Local tmpY: number = 0;
  @Local guideActive: boolean = false;
  @Local guideSX: number = 0;
  @Local guideSY: number = 0;
  @Local guideCX: number = 0;
  @Local guideCY: number = 0;
  @Local thumbs: (image.PixelMap | undefined)[] = [];
  private outputInitialized: boolean = false;
  private pendingTimer: number = -1;
  private renderTimer: number = -1;
  private renderId: number = 0;
  private renderCancel: FractalCancel | undefined = undefined;
  private exportCancel: FractalCancel | undefined = undefined;
  private gestureActive: boolean = false;
  private gestureChanged: boolean = false;
  private lastPanX: number = 0;
  private lastPanY: number = 0;
  private lastPinch: number = 1;
  private deepZoomWarned: boolean = false;
  private thumbsStarted: boolean = false;
  private disposed: boolean = false;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.thumbs = SUPPORTED_FORMULAS.map(() => undefined);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.renderCancel?.cancel();
    this.exportCancel?.cancel();
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    markChanged(false);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  formula(): FormulaInfo {
    return this.params.info();
  }

  setChanges(v: boolean): void {
    this.haveChanges = v;
    markChanged(v);
    if (v && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!v && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  // ---------------------------------------------------------------- history

  snapshot(): FractalSnapshot {
    return new FractalSnapshot(this.params, this.outW, this.outH, this.specW, this.specH, this.format, this.quality);
  }

  beginChange(): void {
    if (this.pendingTimer < 0) {
      this.undoStack = this.undoStack.concat([this.snapshot()]).slice(-50);
      this.redoStack = [];
    } else {
      clearTimeout(this.pendingTimer);
    }
    this.pendingTimer = setTimeout(() => {
      this.pendingTimer = -1;
    }, HISTORY_DEBOUNCE);
  }

  apply(s: FractalSnapshot): void {
    this.params = s.params.copy();
    this.outW = s.outW;
    this.outH = s.outH;
    this.specW = s.specW;
    this.specH = s.specH;
    this.wText = s.specW > 0 ? `${s.specW}` : '';
    this.hText = s.specH > 0 ? `${s.specH}` : '';
    this.format = s.format;
    this.quality = s.quality;
    this.updatePreview(0);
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

  // ---------------------------------------------------------------- params and size

  updateParams(f: (p: FractalParams) => void): void {
    const p = this.params.copy();
    f(p);
    const n = p.normalized();
    if (n.key() === this.params.key()) {
      return;
    }
    this.beginChange();
    this.params = n;
    this.resolveOutput();
    this.setChanges(true);
    this.updatePreview(PREVIEW_DEBOUNCE);
  }

  setFormula(id: number): void {
    if (id !== this.params.formula) {
      this.updateParams((p: FractalParams) => {
        const q = p.withFormula(id);
        p.formula = q.formula;
        p.cx = q.cx;
        p.cy = q.cy;
        p.hcx = q.hcx;
        p.hcy = q.hcy;
        p.span = q.span;
        p.power = q.power;
        p.iterations = q.iterations;
        p.bailout = q.bailout;
        p.juliaRe = q.juliaRe;
        p.juliaIm = q.juliaIm;
        p.phoenixRe = q.phoenixRe;
        p.phoenixIm = q.phoenixIm;
        p.nova = q.nova;
        p.yaw = q.yaw;
        p.pitch = q.pitch;
        p.distance = q.distance;
        p.quat = q.quat;
        p.coefs = q.coefs;
        p.showFloor = q.showFloor;
      });
    }
  }

  // availableOutputSize (the preview area in px) unless both width and height are specified
  resolveOutput(): void {
    const maxPx = maxOutputPixels(this.formula());
    if (this.specW > 0 && this.specH > 0) {
      const s = fitOutput(this.specW, this.specH, maxPx);
      this.outW = s[0];
      this.outH = s[1];
    } else if (this.areaW > 0 && this.areaH > 0) {
      const s = fitOutput(Math.round(vp2px(this.areaW)), Math.round(vp2px(this.areaH)), maxPx);
      this.outW = s[0];
      this.outH = s[1];
    }
  }

  onArea(w: number, h: number): void {
    if (w <= 0 || h <= 0 || (this.outputInitialized && w === this.areaW && h === this.areaH)) {
      return;
    }
    const oldW = this.outW;
    const oldH = this.outH;
    this.areaW = w;
    this.areaH = h;
    this.resolveOutput();
    const first = !this.outputInitialized;
    this.outputInitialized = true;
    if (first || oldW !== this.outW || oldH !== this.outH) {
      this.updatePreview(0);
    }
  }

  setSpecified(w: number, h: number): void {
    if (w === this.specW && h === this.specH) {
      return;
    }
    this.beginChange();
    this.specW = w;
    this.specH = h;
    const oldW = this.outW;
    const oldH = this.outH;
    this.resolveOutput();
    this.setChanges(true);
    if (oldW !== this.outW || oldH !== this.outH) {
      this.updatePreview(PREVIEW_DEBOUNCE);
    }
  }

  aspect(): number {
    return Math.max(1 / 8192, Math.min(8192, this.outW / Math.max(1, this.outH)));
  }

  previewSize(): number[] {
    const f = this.formula();
    const cap = f.dim3 && !f.isDensity ? PREVIEW_3D : (f.isDensity ? PREVIEW_DENSITY : PREVIEW_2D);
    const k = Math.min(1, cap / Math.max(this.outW, this.outH));
    return [Math.max(1, Math.round(this.outW * k)), Math.max(1, Math.round(this.outH * k))];
  }

  // ---------------------------------------------------------------- rendering

  updatePreview(delay: number): void {
    if (!this.outputInitialized) {
      return;
    }
    this.loading = true;
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      this.renderCancel?.cancel();
      const cancel = new FractalCancel();
      this.renderCancel = cancel;
      const size = this.previewSize();
      try {
        const pm = await renderFractal(this.params, size[0], size[1], this.aspect(), this.outW, this.outH, cancel);
        if (id === this.renderId && !this.disposed) {
          const old = this.preview;
          this.preview = pm;
          this.tmpScale = 1;
          this.tmpX = 0;
          this.tmpY = 0;
          this.loading = false;
          if (old) {
            setTimeout(() => old.release(), 500);
          }
          this.startThumbs();
        } else {
          pm.release();
        }
      } catch (e) {
        if (id === this.renderId) {
          this.loading = false;
        }
      }
    }, delay);
  }

  // getFractalPreviewTransformation: every type with the default params (64 / 160 / 128 iterations, fixed)
  async startThumbs(): Promise<void> {
    if (this.thumbsStarted) {
      return;
    }
    this.thumbsStarted = true;
    for (let i = 0; i < SUPPORTED_FORMULAS.length; i++) {
      if (this.disposed) {
        return;
      }
      const f = SUPPORTED_FORMULAS[i];
      const p = defaultParams().withFormula(f.id);
      p.iterations = f.dim3 && !f.isDensity ? 64 : (f.isDensity ? 160 : 128);
      p.policy = POLICY_FIXED;
      p.ss = 1;
      try {
        const pm = await renderFractal(p, THUMB, THUMB, 1, THUMB, THUMB);
        const list = this.thumbs.slice();
        list[i] = pm;
        this.thumbs = list;
      } catch (e) {
      }
    }
  }

  async renderOutput(): Promise<image.PixelMap> {
    this.exportCancel = new FractalCancel();
    return renderFractal(this.params, this.outW, this.outH, this.aspect(), this.outW, this.outH, this.exportCancel);
  }

  fileName(): string {
    return constructImageFilename(SaveTarget.of('', this.outW, this.outH, this.format.ext, -1));
  }

  async save(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.renderOutput();
      const data = await encodeFormat(pm, this.format, this.quality);
      pm.release();
      if (this.exportCancel?.cancelled) {
        return;
      }
      this.busy = false;
      const u = await saveWithPicker(this.ctx(), this.fileName(), data);
      if (u.length > 0) {
        this.setChanges(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      if (!this.exportCancel?.cancelled) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    } finally {
      this.busy = false;
    }
  }

  async cacheCurrent(): Promise<string[]> {
    this.busy = true;
    try {
      const pm = await this.renderOutput();
      const data = await encodeFormat(pm, this.format, this.quality);
      pm.release();
      if (this.exportCancel?.cancelled) {
        return [];
      }
      return [writeCache(this.ctx(), this.fileName(), data)];
    } catch (e) {
      return [];
    } finally {
      this.busy = false;
    }
  }

  async share(): Promise<void> {
    const uris = await this.cacheCurrent();
    if (uris.length > 0) {
      await shareUris(this.ctx(), uris, this.format.mime);
    }
  }

  async copy(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.renderOutput();
      if (!this.exportCancel?.cancelled) {
        await copyImageToClipboard(pm);
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
    } finally {
      this.busy = false;
    }
  }

  resetViewport(): void {
    const r = this.params.resetView();
    if (r.key() === this.params.key()) {
      return;
    }
    this.beginChange();
    this.params = r;
    this.setChanges(true);
    this.updatePreview(0);
  }

  // ---------------------------------------------------------------- gestures

  gestureStart(): void {
    if (this.gestureActive) {
      return;
    }
    this.gestureActive = true;
    this.gestureChanged = false;
    this.renderId++;
    this.renderCancel?.cancel();
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
      this.renderTimer = -1;
    }
    this.beginChange();
  }

  // onViewportGesture: anchor + pan in 0..1 of the box, zoom factor
  applyGesture(ax: number, ay: number, panX: number, panY: number, zoom: number): void {
    if (!this.gestureActive) {
      this.gestureStart();
    }
    const p = this.params.copy();
    if (this.formula().dim3) {
      p.orbit(panX * ORBIT_DEGREES_PER_VIEWPORT, panY * ORBIT_DEGREES_PER_VIEWPORT, zoom);
    } else {
      const before = p.span;
      p.zoomPan(zoom, ax, ay, panX, panY, this.aspect());
      if (!p.isDeepZoomAvailable && p.span < MIN_DIRECT_RENDER_SPAN && !this.deepZoomWarned) {
        this.deepZoomWarned = true;
        showToast(tr('fractal_deep_zoom_unavailable'));
      }
      if (!p.isDeepZoomAvailable && p.span < MIN_DIRECT_RENDER_SPAN && before <= MIN_DIRECT_RENDER_SPAN) {
        // at the limit the picture stops zooming
        this.tmpScale = this.tmpScale / Math.max(1e-9, zoom);
      }
    }
    this.params = p.normalized();
    this.gestureChanged = true;
  }

  gestureEnd(): void {
    if (!this.gestureActive) {
      return;
    }
    this.gestureActive = false;
    this.guideActive = false;
    if (this.gestureChanged) {
      this.setChanges(true);
    } else if (this.undoStack.length > 0) {
      // cancelPendingHistoryTransaction
      this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    }
    this.updatePreview(0);
  }

  copyCoordinate(x: number, y: number): void {
    const c = this.params.pointAt(x / this.boxW, y / this.boxH, this.aspect());
    const text = `${shortNumber(c[0])}, ${shortNumber(c[1])}i`;
    try {
      pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      toasts.showToast({ message: tr('copied_to_clipboard') });
    } catch (e) {
    }
  }

  // ---------------------------------------------------------------- UI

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
  TopBar() {
    Row() {
      this.IconBtn('Rounded.ArrowBack', tr('exit'), () => true, () => {
        if (this.haveChanges) {
          this.showExit = true;
        } else {
          AppNav.forceBack();
        }
      })
      Text(tr('fractal_generation'))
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
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Guide() {
    Stack({ alignContent: Alignment.TopStart }) {
      Line()
        .startPoint([this.guideSX, this.guideSY])
        .endPoint([this.guideCX, this.guideCY])
        .stroke('#8C000000')
        .strokeWidth(7)
        .strokeLineCap(LineCapStyle.Round)
        .width('100%')
        .height('100%')
      Line()
        .startPoint([this.guideSX, this.guideSY])
        .endPoint([this.guideCX, this.guideCY])
        .stroke(this.colors.primary)
        .strokeWidth(3)
        .strokeLineCap(LineCapStyle.Round)
        .width('100%')
        .height('100%')
      Circle().width(20).height(20).fill('#8C000000').position({ x: this.guideSX - 10, y: this.guideSY - 10 })
      Circle().width(14).height(14).fill(this.colors.primaryContainer)
        .position({ x: this.guideSX - 7, y: this.guideSY - 7 })
      Circle().width(5).height(5).fill(this.colors.primary).position({ x: this.guideSX - 2.5, y: this.guideSY - 2.5 })
      Circle().width(50).height(50).fill(hexAlpha(this.colors.primary, 0.2))
        .position({ x: this.guideCX - 25, y: this.guideCY - 25 })
      Circle().width(32).height(32).fill(Color.Transparent).stroke(this.colors.primary).strokeWidth(3)
        .position({ x: this.guideCX - 16, y: this.guideCY - 16 })
      Row() {
        AppIcon({ name: 'Rounded.RotateRight', color: this.colors.onPrimaryContainer, iconSize: 20 })
          .margin({ right: 6 })
        Text(`↔ ${signedDegrees(Math.round((this.guideCX - this.guideSX) / this.boxW * ORBIT_DEGREES_PER_VIEWPORT))}  ↕ ${
        signedDegrees(Math.round((this.guideCY - this.guideSY) / this.boxH * ORBIT_DEGREES_PER_VIEWPORT))}`)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.colors.onPrimaryContainer)
      }
      .height(40)
      .padding({ left: 12, right: 12 })
      .borderRadius(20)
      .backgroundColor(this.colors.primaryContainer)
      .shadow({ radius: 6, color: '#33000000', offsetY: 2 })
      .position({
        x: Math.max(0, Math.min(this.boxW - 156, this.guideCX - 78)),
        y: this.guideCY - 56 - 40 >= 0 ? this.guideCY - 96 : Math.min(this.boxH - 40, this.guideCY + 56)
      })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  PreviewBox() {
    Stack() {
      if (this.preview) {
        Image(this.preview)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.Low)
          .scale({ x: this.tmpScale, y: this.tmpScale, centerX: 0, centerY: 0 })
          .translate({ x: this.tmpX, y: this.tmpY })
      }
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Black)
        .opacity(this.loading ? 0.35 : 0)
        .animation({ duration: motion(160) })
      if (this.guideActive && this.showGuide && this.formula().dim3) {
        this.Guide()
      }
      if (this.loading) {
        LoadingProgress().width(56).height(56).color(this.colors.primary)
      }
      // EnhancedBadge: "Image zoom N×"
      Text(`${tr('zoom')} ${formattedZoom(this.params)}×`)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(4)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .position({ x: 8, y: 8 })
    }
    .width(this.specW > 0 && this.specH > 0 ? undefined : '100%')
    .height(this.specW > 0 && this.specH > 0 ? undefined : '100%')
    .constraintSize({ maxWidth: '100%', maxHeight: '100%' })
    .aspectRatio(this.specW > 0 && this.specH > 0 ? this.aspect() : undefined)
    .clip(true)
    .borderRadius(4)
    .backgroundColor(cssColor(this.params.inside))
    // drawBitmapBorder
    .border({ width: appSettings.bool('DRAW_BITMAP_BORDER', true) ? 1 : 0, color: this.colors.outlineVariant, radius: 4 })
    .onAreaChange((_o: Area, n: Area) => {
      this.boxW = Math.max(1, Number(n.width));
      this.boxH = Math.max(1, Number(n.height));
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      TapGesture({ count: 2 }).onAction((e: GestureEvent) => {
        const f = e.fingerList[0];
        const x = f ? f.localX : this.boxW / 2;
        const y = f ? f.localY : this.boxH / 2;
        if (!this.formula().dim3) {
          this.tmpX = this.tmpX * 2 + x * (1 - 2);
          this.tmpY = this.tmpY * 2 + y * (1 - 2);
          this.tmpScale *= 2;
        }
        this.gestureStart();
        this.applyGesture(x / this.boxW, y / this.boxH, 0, 0, 2);
        this.gestureEnd();
      }),
      LongPressGesture({ duration: 500 }).onAction((e: GestureEvent) => {
        if (this.formula().dim3) {
          return;
        }
        const f = e.fingerList[0];
        if (f) {
          this.copyCoordinate(f.localX, f.localY);
        }
      })))
    .parallelGesture(GestureGroup(GestureMode.Parallel,
      PanGesture({ fingers: 1, distance: 8 })
        .onActionStart((e: GestureEvent) => {
          this.lastPanX = e.offsetX;
          this.lastPanY = e.offsetY;
          this.gestureStart();
          const f = e.fingerList[0];
          if (f) {
            this.guideSX = f.localX - e.offsetX;
            this.guideSY = f.localY - e.offsetY;
            this.guideCX = f.localX;
            this.guideCY = f.localY;
          }
        })
        .onActionUpdate((e: GestureEvent) => {
          const dx = e.offsetX - this.lastPanX;
          const dy = e.offsetY - this.lastPanY;
          this.lastPanX = e.offsetX;
          this.lastPanY = e.offsetY;
          if (e.fingerList.length > 1) {
            this.guideActive = false;
            return;
          }
          if (!this.formula().dim3) {
            this.tmpX += dx;
            this.tmpY += dy;
          } else {
            const f = e.fingerList[0];
            if (f) {
              this.guideCX = f.localX;
              this.guideCY = f.localY;
              this.guideActive = true;
            }
          }
          this.applyGesture(0.5, 0.5, dx / this.boxW, dy / this.boxH, 1);
        })
        .onActionEnd(() => this.gestureEnd())
        .onActionCancel(() => this.gestureEnd()),
      PinchGesture({ fingers: 2 })
        .onActionStart(() => {
          this.lastPinch = 1;
          this.guideActive = false;
          this.gestureStart();
        })
        .onActionUpdate((e: GestureEvent) => {
          const k = e.scale / Math.max(1e-6, this.lastPinch);
          this.lastPinch = e.scale;
          if (!isFinite(k) || k <= 0) {
            return;
          }
          const cx = e.pinchCenterX;
          const cy = e.pinchCenterY;
          if (!this.formula().dim3) {
            this.tmpX = this.tmpX * k + cx * (1 - k);
            this.tmpY = this.tmpY * k + cy * (1 - k);
            this.tmpScale = Math.max(0.01, Math.min(100, this.tmpScale * k));
          }
          this.applyGesture(cx / this.boxW, cy / this.boxH, 0, 0, k);
        })
        .onActionEnd(() => this.gestureEnd())
        .onActionCancel(() => this.gestureEnd())))
  }

  @Builder
  Main() {
    Stack() {
      this.PreviewBox()
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .onAreaChange((_o: Area, n: Area) => {
      this.onArea(Math.max(1, Number(n.width) - 32), Math.max(1, Number(n.height) - 32));
    })
  }

  @Builder
  Buttons() {
    Row() {
      this.IconBtn('Rounded.CenterFocusStrong', tr('reset'), () => this.params.resetView().key() !== this.params.key(),
        () => this.resetViewport())
      this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
      this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
      Blank()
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
          openOneTimeSave(() => this.save(), false);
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

  // ResizeImageField (no original size): empty = the preview area
  @Builder
  SizeField() {
    Row({ space: 4 }) {
      ForEach([0, 1], (i: number) => {
        TextInput({ text: i === 0 ? this.wText : this.hText, placeholder: tr(i === 0 ? 'width' : 'height', '').trim() })
          .type(InputType.Number)
          .fontColor(this.colors.onSurface)
          .placeholderColor(this.colors.onSurfaceVariant)
          .backgroundColor(Color.Transparent)
          .height(64)
          .layoutWeight(1)
          .borderRadius(i === 0 ? { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 } :
            { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
          .border({ width: 1, color: this.colors.outline })
          .onChange((v: string) => {
            const digits = v.replace(/[^0-9]/g, '');
            const n = Math.min(8192, parseInt(digits) || 0);
            const shown = digits.length > 0 ? `${n}` : '';
            // the field keeps what was typed until the text state changes: show the raw digits, then the
            // clamped value
            if (i === 0) {
              this.wText = v;
              setTimeout(() => {
                this.wText = shown;
              }, 0);
              this.setSpecified(n, this.specH);
            } else {
              this.hText = v;
              setTimeout(() => {
                this.hText = shown;
              }, 0);
              this.setSpecified(this.specW, n);
            }
          })
      }, (i: number) => `${i}`)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Slider(title: string, value: () => number, min: number, max: number, decimals: number, suffix: string,
    set: (p: FractalParams, v: number) => void, steps: number = 0, radius: BorderRadiuses = R_CENTER) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      min: min,
      max: max,
      steps: steps,
      decimals: decimals,
      valueSuffix: suffix,
      containerColor: this.colors.surface,
      radius: radius,
      onValue: (v: number) => this.updateParams((p: FractalParams) => {
        const k = Math.pow(10, Math.max(0, decimals));
        set(p, Math.round(v * k) / k);
      })
    })
  }

  @Builder
  SwitchRow(title: string, sub: string, isOn: () => boolean, icon: string, radius: BorderRadiuses,
    toggle: () => void, container: string) {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.6).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: icon.length > 0 ? 16 : 0, right: 8 })

      AppSwitch({ checked: isOn(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .backgroundColor(container)
    .onClick(toggle)
  }

  @Builder
  ColorRow(title: () => string, value: () => number, defaults: () => number[],
    set: (p: FractalParams, c: number) => void) {
    Column() {
      ColorRowSelector({
        value: value(),
        title: title(),
        icon: '',
        allowAlpha: false,
        defaultColors: defaults(),
        onChange: (c: number) => this.updateParams((p: FractalParams) => set(p, c >>> 0))
      })
    }
    .width('100%')
    .borderRadius(4)
    .backgroundColor(this.colors.surface)
  }

  suggestedColors(): number[] {
    const pal = GRADIENT_PALETTES[this.params.palette];
    const res: number[] = [];
    for (let i = 0; i < 12; i++) {
      const c = pal.colorIntAt(i / 12) >>> 0;
      if (res.indexOf(c) < 0) {
        res.push(c);
      }
    }
    return res;
  }

  @Builder
  PaletteSelector() {
    Column() {
      Text(tr('palette'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ left: 8, right: 8, top: 8 })
      List({ space: 2 }) {
        ForEach(GRADIENT_PALETTES, (p: GradientPalette, i: number) => {
          ListItem() {
            Column({ space: 4 }) {
              Column()
                .width(64)
                .height(18)
                .borderRadius(4)
                .linearGradient({
                  angle: 90,
                  colors: p.stops.map((c: number, k: number): [ResourceColor, number] =>
                  [cssColor(c), k / Math.max(1, p.stops.length - 1)])
                })
              Text(p.label)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.params.palette === i ? this.colors.onTertiaryContainer : this.colors.onSurface)
                .maxLines(1)
            }
            .padding(8)
            .borderRadius(i === 0 ? { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 } :
              (i === GRADIENT_PALETTES.length - 1 ? { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 } : 4))
            .backgroundColor(this.params.palette === i ? this.colors.tertiaryContainer : this.colors.surfaceContainer)
            .onClick(() => this.updateParams((q: FractalParams) => {
              q.palette = i;
            }))
          }
        }, (p: GradientPalette) => p.name)
      }
      .listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(64)
      .contentStartOffset(8)
      .contentEndOffset(8)
      .margin({ top: 8, bottom: 8 })
      .fadingEdge(true)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(8)
    .borderRadius(4)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  CameraParams() {
    this.Slider(tr('fractal_camera_yaw'), () => this.params.yaw, MIN_YAW, MAX_YAW, 1, '°',
      (p: FractalParams, v: number) => {
        p.yaw = v;
      })
    this.Slider(tr('fractal_camera_pitch'), () => this.params.pitch, MIN_PITCH, MAX_PITCH, 1, '°',
      (p: FractalParams, v: number) => {
        p.pitch = v;
      })
    this.Slider(tr('fractal_camera_distance'), () => this.params.distance, MIN_DISTANCE, MAX_DISTANCE, 2, '',
      (p: FractalParams, v: number) => {
        p.distance = v;
      })
    if (this.formula().supportsFloor) {
      this.SwitchRow(tr('fractal_show_floor'), tr('fractal_show_floor_subtitle'), () => this.params.showFloor, '',
        R_CENTER, () => this.updateParams((p: FractalParams) => {
          p.showFloor = !p.showFloor;
        }), this.colors.surface)
      if (this.params.showFloor) {
        this.ColorRow(() => tr('fractal_floor_primary_color'), () => this.params.floor1,
          () => [0xFFFFFFFF, 0xFF000000].concat(this.suggestedColors()).filter((c: number, i: number, a: number[]) =>
          a.indexOf(c) === i), (p: FractalParams, c: number) => {
            p.floor1 = c;
          })
        this.ColorRow(() => tr('fractal_floor_secondary_color'), () => this.params.floor2,
          () => [0xFF000000, 0xFFFFFFFF].concat(this.suggestedColors()).filter((c: number, i: number, a: number[]) =>
          a.indexOf(c) === i), (p: FractalParams, c: number) => {
            p.floor2 = c;
          })
      }
    }
  }

  @Builder
  CoefficientParams() {
    ForEach([0, 1, 2, 3], (i: number) => {
      if (this.formula().coefs[i] !== undefined) {
        this.Slider(coefLabel(this.formula().coefs[i]!), () => this.params.coefs[i], this.formula().coefs[i]!.min,
          this.formula().coefs[i]!.max, 3, '', (p: FractalParams, v: number) => {
            p.coefs[i] = v;
          })
      }
    }, (i: number) => `${this.params.formula}-${i}`)
  }

  @Builder
  FormulaSpecific() {
    this.CoefficientParams()
    if (this.formula().has(CAP_JULIA)) {
      this.Slider(tr('fractal_julia_real'), () => this.params.juliaRe, -2, 2, 3, '', (p: FractalParams, v: number) => {
        p.juliaRe = v;
      })
      this.Slider(tr('fractal_julia_imaginary'), () => this.params.juliaIm, -2, 2, 3, '',
        (p: FractalParams, v: number) => {
          p.juliaIm = v;
        })
    }
    if (this.formula().has(CAP_PHOENIX)) {
      this.Slider(tr('fractal_phoenix_real'), () => this.params.phoenixRe, -2, 2, 3, '',
        (p: FractalParams, v: number) => {
          p.phoenixRe = v;
        })
      this.Slider(tr('fractal_phoenix_imaginary'), () => this.params.phoenixIm, -2, 2, 3, '',
        (p: FractalParams, v: number) => {
          p.phoenixIm = v;
        })
    }
    if (this.formula().has(CAP_NOVA)) {
      this.Slider(tr('fractal_nova_relaxation'), () => this.params.nova, MIN_NOVA, MAX_NOVA, 2, '',
        (p: FractalParams, v: number) => {
          p.nova = v;
        })
    }
    if (this.formula().has(CAP_QUAT)) {
      ForEach(['x', 'y', 'z', 'w'], (k: string, i: number) => {
        this.Slider(tr(`fractal_quaternion_${k}`), () => this.params.quat[i], -2, 2, 2, '',
          (p: FractalParams, v: number) => {
            p.quat[i] = v;
          })
      }, (k: string) => k)
    }
  }

  @Builder
  ParamsSelection() {
    Column({ space: 4 }) {
      Row() {
        IconBox({ name: 'Rounded.Build' })
        Text(tr('params'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 12 })
      }
      .width('100%')
      .margin({ bottom: 12 })

      Column() {
        DataSelector({
          title: tr('fractal_type'),
          entries: SUPPORTED_FORMULAS.map((f: FormulaInfo) => tr(f.key)),
          selected: SUPPORTED_FORMULAS.findIndex((f: FormulaInfo) => f.id === this.params.formula),
          spanCount: 3,
          minSpanCount: 2,
          chipHeight: 46,
          chipImages: this.thumbs,
          badge: `${SUPPORTED_FORMULAS.length}`,
          selectedColor: this.colors.tertiary,
          onSelect: (i: number) => this.setFormula(SUPPORTED_FORMULAS[i].id)
        })
      }
      .width('100%')
      .borderRadius(R_TOP)
      .backgroundColor(this.colors.surface)

      if (this.formula().has(CAP_POWER)) {
        this.Slider(tr('fractal_power'), () => this.params.power, MIN_POWER, MAX_POWER, 2, '',
          (p: FractalParams, v: number) => {
            p.power = v;
          })
      }
      if (this.formula().has(CAP_CAMERA)) {
        this.CameraParams()
      }
      this.FormulaSpecific()
      if (this.formula().has(CAP_ITER)) {
        this.Slider(tr('iterations'), () => this.params.iterations, MIN_ITERATIONS, MAX_ITERATIONS, 0, '',
          (p: FractalParams, v: number) => {
            p.iterations = v;
          })
        Column() {
          DataSelector({
            title: tr('fractal_iteration_policy'),
            entries: POLICY_KEYS.map((k: string) => tr(k)),
            selected: this.params.policy,
            onSelect: (i: number) => this.updateParams((p: FractalParams) => {
              p.policy = i;
            })
          })
        }
        .width('100%')
        .borderRadius(4)
        .backgroundColor(this.colors.surface)
      }
      if (this.formula().has(CAP_BAILOUT)) {
        this.Slider(tr('fractal_bailout'), () => this.params.bailout, 2, 128, 2, '', (p: FractalParams, v: number) => {
          p.bailout = v;
        })
      }
      if (!this.formula().dim3 && !this.formula().isGeometric && !this.formula().isDensity) {
        Column() {
          DataSelector({
            title: tr('fractal_coloring'),
            entries: COLORING_KEYS.map((k: string) => tr(k)),
            selected: this.params.coloring,
            onSelect: (i: number) => this.updateParams((p: FractalParams) => {
              p.coloring = i;
            })
          })
        }
        .width('100%')
        .borderRadius(4)
        .backgroundColor(this.colors.surface)
      }
      this.PaletteSelector()
      this.Slider(tr('fractal_palette_cycles'), () => this.params.cycles, MIN_PALETTE_CYCLES, 16, 2, '',
        (p: FractalParams, v: number) => {
          p.cycles = v;
        })
      this.Slider(tr('fractal_palette_offset'), () => this.params.offset, 0, 0.99, 2, '',
        (p: FractalParams, v: number) => {
          p.offset = v;
        })
      this.ColorRow(() => tr(this.formula().dim3 || this.formula().isGeometric || this.formula().isDensity ?
        'background_color' : 'fractal_inside_color'), () => this.params.inside, () => this.suggestedColors(),
        (p: FractalParams, c: number) => {
          p.inside = c;
        })
      if (this.formula().isDensity) {
        this.Slider(tr('fractal_sampling_density'), () => this.params.ss, MIN_SS, MAX_SS, 0, '',
          (p: FractalParams, v: number) => {
            p.ss = v;
          }, MAX_SS - MIN_SS - 1, R_BOTTOM)
      } else {
        this.Slider(tr('fractal_supersampling'), () => this.params.ss, MIN_SS, MAX_SS, 0, '',
          (p: FractalParams, v: number) => {
            p.ss = v;
          }, MAX_SS - MIN_SS - 1, R_BOTTOM)
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.SizeField()
      this.ParamsSelection()
      if (this.formula().dim3) {
        this.SwitchRow(tr('fractal_camera_gesture_guide'), tr('fractal_camera_gesture_guide_subtitle'),
          () => this.showGuide, 'Rounded.RotateRight', { topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20 },
          () => {
            this.showGuide = !this.showGuide;
          }, this.colors.surfaceContainerLow)
      }
      FormatSelector({
        forceEnabled: true,
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.format) {
            this.beginChange();
            this.format = f;
            this.setChanges(true);
          }
        }
      })
      if (this.format.canChangeQuality) {
        QualitySelector({
          value: this.quality,
          onValueChange: (v: number) => {
            if (v !== this.quality) {
              this.beginChange();
              this.quality = v;
              this.setChanges(true);
            }
          }
        })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
  }

  build() {
    Stack() {
      Column() {
        this.TopBar()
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
            AppNav.forceBack();
          }
        })
      }
      if (this.busy) {
        SavingOverlay({
          done: 0,
          total: 0,
          onCancel: () => {
            this.exportCancel?.cancel();
            this.busy = false;
            this.updatePreview(0);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
