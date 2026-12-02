import { LengthMetricsUnit } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { blendArgb, ColorScheme, hexAlpha, mixColors, onPrimaryContainerFixed, primaryContainerFixed } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encode, encodeFormat, FORMATS, formatForExt, ImageFormatInfo, loadImage, LoadedImage,
  saveWithPicker, shareData, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { EditOptionTopBar } from '../components/EditOptionTopBar';
import { pickImages } from '../common/Picker';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { fabShadow, containerBorder, motion } from '../common/Container';
import { TransparencyChecker } from '../components/Checker';
import { BottomScaffold, sheetContentColor } from '../components/BottomScaffold';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { IconBox } from '../components/IconBox';
import { AspectRatioSelector } from '../components/AspectRatioSelector';
import { AR_FREE, AR_ORIGINAL, AspectRatioItem } from '../common/AspectRatios';
import { CropMask, cropMasks, findMask, MASK_IMAGE, MASK_RECT, maskCommands } from '../common/CropMasks';

const MODE_DEFAULT = 0; // AdvancedCropper: rotation wheel, mirror, rotate 90
const MODE_NO_ROTATION = 1; // ImageCropper with a crop mask
const MODE_FREE = 2; // FreeCornersCropper (perspective)
const K_CROP_OVERLAY_DRAGGABLE = 'CROP_OVERLAY_DRAGGABLE';
const K_MAGNIFIER = 'MAGNIFIER_ENABLED';
const MAX_HISTORY = 51;
const MAX_ZOOM = 20;
const WHEEL_HEIGHT = 76;
const MIN_RECT = 40;
// ImageFormatGroup.alphaContainedEntries available here
const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];

class Pt {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

// CropHistorySnapshot + the cropper's own transformation state
class CropSnap {
  pm: image.PixelMap | undefined = undefined;
  mode: number = MODE_DEFAULT;
  ar: AspectRatioItem = new AspectRatioItem(AR_FREE, -2, 1);
  maskId: number = MASK_RECT;
  radius: number = 20;
  maskPm: image.PixelMap | undefined = undefined;
  rect: number[] = [0, 0, 0, 0];
  cx: number = 0;
  cy: number = 0;
  zoom: number = 1;
  angle: number = 0;
  mirror: boolean = false;
  pts: number[] = [];
  coerce: boolean = true;
}

function rot(x: number, y: number, deg: number): Pt {
  const a = deg * Math.PI / 180;
  const c = Math.cos(a);
  const s = Math.sin(a);
  return new Pt(x * c - y * s, x * s + y * c);
}

// '#AARRGGBB' (the theme's strings) as a CSS rgba() for the 2D canvas
function rgba(hex: string): string {
  const h = hex.replace('#', '');
  const v = parseInt(h, 16);
  const hasA = h.length === 8;
  const a = hasA ? ((v >>> 24) & 255) / 255 : 1;
  return `rgba(${(v >>> 16) & 255},${(v >>> 8) & 255},${v & 255},${Math.round(a * 1000) / 1000})`;
}

function dist(ax: number, ay: number, bx: number, by: number): number {
  return Math.hypot(ax - bx, ay - by);
}

@ComponentV2
export struct CropTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  // Single Edit's CropEditOption: close / "Crop" / Done (after a crop), the crop FAB and Tune only
  @Param embedded: boolean = false;
  @Event onEmbeddedDone: (pm: image.PixelMap) => void = () => {
  };
  @Event onEmbeddedClose: () => void = () => {
  };
  @Local showExit: boolean = false;
  private embeddedBack: () => void = () => this.closeEmbedded();
  colors: ColorScheme = appSettings.colors;
  @Local img?: LoadedImage = undefined;
  @Local original?: image.PixelMap = undefined;
  @Local base?: image.PixelMap = undefined;
  @Local bw: number = 1;
  @Local bh: number = 1;
  @Local mode: number = MODE_DEFAULT;
  @Local ar: AspectRatioItem = new AspectRatioItem(AR_FREE, -2, 1);
  @Local maskId: number = MASK_RECT;
  @Local radius: number = 20;
  @Local maskPm?: image.PixelMap = undefined;
  // viewport of the cropper (vp)
  @Local vw: number = 0;
  @Local vh: number = 0;
  // crop rect (vp, viewport coordinates)
  @Local rl: number = 0;
  @Local rt: number = 0;
  @Local rr: number = 0;
  @Local rb: number = 0;
  // image transform: centre, zoom over the fitted size, rotation, mirror
  @Local cx: number = 0;
  @Local cy: number = 0;
  @Local zoom: number = 1;
  @Local angle: number = 0;
  @Local mirror: boolean = false;
  // free corners: tl, tr, br, bl (x, y pairs, vp)
  @Local pts: number[] = [];
  @Local coerce: boolean = true;
  @Local history: CropSnap[] = [];
  @Local redoStack: CropSnap[] = [];
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local keepExif: boolean = false;
  @Local sheetOpen: boolean = false;
  @Local busy: boolean = false;
  @Local showReset: boolean = false;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  @Local magnifierAt: number[] = [];
  @Local ver: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private wheelCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  @Local wheelW: number = 0;
  // gesture state
  private target: number = -1; // rect: 0 tl,1 t,2 tr,3 r,4 br,5 b,6 bl,7 l, 8 inside, 9 image; free: 0..3 corners, 4..7 edges
  private lastX: number = 0;
  private lastY: number = 0;
  private pinchDist: number = 0;
  private pinchCx: number = 0;
  private pinchCy: number = 0;
  private gestureBefore: CropSnap | undefined = undefined;
  // double-tap detection and the cropper's ZoomLevel (0 Min, 1 Mid, 2 Max)
  private tapDownX: number = 0;
  private tapDownY: number = 0;
  private tapDownTime: number = 0;
  private tapMoved: boolean = false;
  private lastTapTime: number = 0;
  private lastTapX: number = 0;
  private lastTapY: number = 0;
  private zoomLevel: number = 0;
  private wheelBefore: CropSnap | undefined = undefined;
  private wheelTimer: number = -1;
  private cancelled: boolean = false;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    // SaveExifWidget: exifWidgetInitialState turns "keep EXIF" on when the screen opens
    if (appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false)) {
      this.keepExif = true;
    }
    if (this.embedded) {
      pushBackHandler(this.embeddedBack);
    }
    this.load();
  }

  aboutToDisappear(): void {
    if (this.embedded) {
      popBackHandler(this.embeddedBack);
    }
  }

  // FullscreenEditOption: canGoBack = nothing cropped yet, otherwise ExitWithoutSavingDialog
  closeEmbedded(): void {
    if (this.showExit) {
      this.showExit = false;
    } else if (this.changed()) {
      this.showExit = true;
    } else {
      this.onEmbeddedClose();
    }
  }

  @Monitor('uris')
  onUris(): void {
    this.load();
  }

  async load(): Promise<void> {
    if (this.uris.length === 0) {
      return;
    }
    try {
      const loaded = await loadImage(this.uris[0]);
      this.img = loaded;
      this.original = loaded.pixelMap;
      this.history = [];
      this.redoStack = [];
      this.mode = MODE_DEFAULT;
      this.maskId = MASK_RECT;
      this.ar = new AspectRatioItem(AR_FREE, -2, 1);
      this.angle = 0;
      this.mirror = false;
      // setImageFormat(imageInfo.imageFormat)
      this.format = formatForExt(loaded.ext);
      this.setBase(loaded.pixelMap!);
      if (!this.embedded) {
        autoContentColors(loaded.pixelMap);
        markChanged(true);
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  setBase(pm: image.PixelMap): void {
    this.base = pm;
    const info = pm.getImageInfoSync();
    this.bw = Math.max(1, info.size.width);
    this.bh = Math.max(1, info.size.height);
    this.resetLayout();
  }

  changed(): boolean {
    return this.base !== undefined && this.base !== this.original;
  }

  // ---------- layout ----------

  // the box the image is fitted into (vp)
  fitBox(): number[] {
    if (this.mode === MODE_NO_ROTATION) {
      return [0, 0, this.vw, this.vh];
    }
    if (this.mode === MODE_FREE) {
      return [32, 48, this.vw - 64, this.vh - 96];
    }
    return [24, 40, this.vw - 48, this.vh - WHEEL_HEIGHT - 56];
  }

  baseScale(): number {
    const b = this.fitBox();
    return Math.max(0.0001, Math.min(b[2] / this.bw, b[3] / this.bh));
  }

  k(): number {
    return this.baseScale() * this.zoom;
  }

  ratio(): number {
    if (this.ar.kind === AR_FREE) {
      return 0;
    }
    if (this.ar.kind === AR_ORIGINAL) {
      return this.bw / this.bh;
    }
    return this.ar.value();
  }

  resetLayout(): void {
    if (this.vw <= 0 || this.vh <= 0) {
      return;
    }
    const b = this.fitBox();
    const s0 = this.baseScale();
    this.zoom = 1;
    this.cx = b[0] + b[2] / 2;
    this.cy = b[1] + b[3] / 2;
    const iw = this.bw * s0;
    const ih = this.bh * s0;
    if (this.mode === MODE_FREE) {
      const inset = Math.min(16, Math.min(iw, ih) / 4);
      const l = this.cx - iw / 2 + inset;
      const t = this.cy - ih / 2 + inset;
      const r = this.cx + iw / 2 - inset;
      const bb = this.cy + ih / 2 - inset;
      this.pts = [l, t, r, t, r, bb, l, bb];
    } else {
      this.applyRatioRect();
    }
    this.ensureCover();
    this.redraw();
  }

  // the crop rect for the current aspect ratio, fitted in the image bounds (ImageCropper: 90 % of them)
  applyRatioRect(): void {
    const s0 = this.baseScale();
    const f = this.mode === MODE_NO_ROTATION ? 0.9 : 1;
    let w = this.bw * s0 * this.zoom * f;
    let h = this.bh * s0 * this.zoom * f;
    if (this.mode === MODE_DEFAULT) {
      const b = this.fitBox();
      w = Math.min(w, b[2]);
      h = Math.min(h, b[3]);
    }
    const r = this.ratio();
    if (r > 0) {
      if (w / h > r) {
        w = h * r;
      } else {
        h = w / r;
      }
    }
    const b = this.fitBox();
    const cx = this.mode === MODE_DEFAULT ? b[0] + b[2] / 2 : this.cx;
    const cy = this.mode === MODE_DEFAULT ? b[1] + b[3] / 2 : this.cy;
    this.rl = cx - w / 2;
    this.rt = cy - h / 2;
    this.rr = cx + w / 2;
    this.rb = cy + h / 2;
  }

  cropCorners(): Pt[] {
    if (this.mode === MODE_FREE) {
      let l = Number.MAX_VALUE;
      let t = Number.MAX_VALUE;
      let r = -Number.MAX_VALUE;
      let b = -Number.MAX_VALUE;
      for (let i = 0; i < 8; i += 2) {
        l = Math.min(l, this.pts[i]);
        r = Math.max(r, this.pts[i]);
        t = Math.min(t, this.pts[i + 1]);
        b = Math.max(b, this.pts[i + 1]);
      }
      return [new Pt(l, t), new Pt(r, t), new Pt(r, b), new Pt(l, b)];
    }
    return [new Pt(this.rl, this.rt), new Pt(this.rr, this.rt), new Pt(this.rr, this.rb), new Pt(this.rl, this.rb)];
  }

  // the image must cover the crop area: pan it back, then zoom it in when it is still too small
  ensureCover(): void {
    if (this.mode === MODE_FREE && !this.coerce) {
      return;
    }
    if (this.mode === MODE_FREE && this.pts.length < 8) {
      return;
    }
    const corners = this.cropCorners();
    const s0 = this.baseScale();
    for (let pass = 0; pass < 2; pass++) {
      const k = s0 * this.zoom;
      const hw = this.bw * k / 2;
      const hh = this.bh * k / 2;
      let minX = Number.MAX_VALUE;
      let maxX = -Number.MAX_VALUE;
      let minY = Number.MAX_VALUE;
      let maxY = -Number.MAX_VALUE;
      corners.forEach((q: Pt) => {
        const l = rot(q.x - this.cx, q.y - this.cy, -this.angle);
        minX = Math.min(minX, l.x);
        maxX = Math.max(maxX, l.x);
        minY = Math.min(minY, l.y);
        maxY = Math.max(maxY, l.y);
      });
      let sx = 0;
      let sy = 0;
      if (maxX - minX > 2 * hw) {
        sx = (maxX + minX) / 2;
      } else if (maxX > hw) {
        sx = maxX - hw;
      } else if (minX < -hw) {
        sx = minX + hw;
      }
      if (maxY - minY > 2 * hh) {
        sy = (maxY + minY) / 2;
      } else if (maxY > hh) {
        sy = maxY - hh;
      } else if (minY < -hh) {
        sy = minY + hh;
      }
      if (sx !== 0 || sy !== 0) {
        const d = rot(sx, sy, this.angle);
        this.cx += d.x;
        this.cy += d.y;
      }
      let zmin = 0;
      corners.forEach((q: Pt) => {
        const l = rot(q.x - this.cx, q.y - this.cy, -this.angle);
        zmin = Math.max(zmin, 2 * Math.abs(l.x) / (this.bw * s0), 2 * Math.abs(l.y) / (this.bh * s0));
      });
      if (this.zoom < zmin) {
        this.zoom = Math.min(MAX_ZOOM, zmin);
      }
    }
  }

  // ---------- history ----------

  snap(): CropSnap {
    const s = new CropSnap();
    s.pm = this.base;
    s.mode = this.mode;
    s.ar = this.ar;
    s.maskId = this.maskId;
    s.radius = this.radius;
    s.maskPm = this.maskPm;
    s.rect = [this.rl, this.rt, this.rr, this.rb];
    s.cx = this.cx;
    s.cy = this.cy;
    s.zoom = this.zoom;
    s.angle = this.angle;
    s.mirror = this.mirror;
    s.pts = this.pts.slice();
    s.coerce = this.coerce;
    return s;
  }

  apply(s: CropSnap): void {
    const reload = s.pm !== this.base;
    this.mode = s.mode;
    this.ar = s.ar;
    this.maskId = s.maskId;
    this.radius = s.radius;
    this.maskPm = s.maskPm;
    if (reload && s.pm) {
      this.base = s.pm;
      const info = s.pm.getImageInfoSync();
      this.bw = Math.max(1, info.size.width);
      this.bh = Math.max(1, info.size.height);
    }
    this.rl = s.rect[0];
    this.rt = s.rect[1];
    this.rr = s.rect[2];
    this.rb = s.rect[3];
    this.cx = s.cx;
    this.cy = s.cy;
    this.zoom = s.zoom;
    this.angle = s.angle;
    this.mirror = s.mirror;
    this.pts = s.pts.slice();
    this.coerce = s.coerce;
    this.redraw();
    this.drawWheel();
  }

  same(a: CropSnap, b: CropSnap): boolean {
    const eq = (x: number, y: number): boolean => Math.abs(x - y) < 0.01;
    if (a.pm !== b.pm || a.mode !== b.mode || a.maskId !== b.maskId || a.radius !== b.radius ||
      a.maskPm !== b.maskPm || a.mirror !== b.mirror || a.coerce !== b.coerce || a.ar.kind !== b.ar.kind ||
      a.ar.w !== b.ar.w || a.ar.h !== b.ar.h) {
      return false;
    }
    if (!eq(a.cx, b.cx) || !eq(a.cy, b.cy) || !eq(a.zoom, b.zoom) || !eq(a.angle, b.angle)) {
      return false;
    }
    for (let i = 0; i < 4; i++) {
      if (!eq(a.rect[i], b.rect[i])) {
        return false;
      }
    }
    if (a.pts.length !== b.pts.length) {
      return false;
    }
    for (let i = 0; i < a.pts.length; i++) {
      if (!eq(a.pts[i], b.pts[i])) {
        return false;
      }
    }
    return true;
  }

  commit(before: CropSnap): void {
    if (this.same(before, this.snap())) {
      return;
    }
    const h = this.history.concat([before]);
    this.history = h.length > MAX_HISTORY ? h.slice(h.length - MAX_HISTORY) : h;
    this.redoStack = [];
  }

  undo(): void {
    if (this.history.length === 0) {
      return;
    }
    const prev = this.history[this.history.length - 1];
    this.redoStack = this.redoStack.concat([this.snap()]);
    this.history = this.history.slice(0, this.history.length - 1);
    this.apply(prev);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const next = this.redoStack[this.redoStack.length - 1];
    this.history = this.history.concat([this.snap()]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(next);
  }

  // ---------- options ----------

  setAspect(item: AspectRatioItem): void {
    const before = this.snap();
    this.ar = item;
    this.applyRatioRect();
    this.ensureCover();
    this.redraw();
    this.commit(before);
  }

  setMask(mask: CropMask, maskPm?: image.PixelMap): void {
    const before = this.snap();
    const prevMode = this.mode;
    this.maskId = mask.id;
    this.radius = 20;
    if (mask.id === MASK_IMAGE) {
      this.maskPm = maskPm;
    }
    if (this.mode !== MODE_FREE) {
      this.mode = mask.id === MASK_RECT ? MODE_DEFAULT : MODE_NO_ROTATION;
    }
    if (this.mode === MODE_NO_ROTATION) {
      this.angle = 0;
      this.mirror = false;
      if (ALPHA_EXT.indexOf(this.format.ext) < 0) {
        this.format = formatForExt('png');
      }
    }
    if (prevMode !== this.mode) {
      this.resetLayout();
    }
    this.redraw();
    this.commit(before);
  }

  async pickMask(): Promise<void> {
    const res = await pickImages(1);
    if (res.length === 0) {
      return;
    }
    try {
      const m = await loadImage(res[0]);
      if (m.pixelMap) {
        this.setMask(findMask(MASK_IMAGE), m.pixelMap);
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  toggleFreeCorners(): void {
    const before = this.snap();
    if (this.mode !== MODE_FREE) {
      this.mode = MODE_FREE;
    } else {
      this.mode = this.maskId !== MASK_RECT ? MODE_NO_ROTATION : MODE_DEFAULT;
    }
    this.angle = 0;
    this.mirror = false;
    this.resetLayout();
    this.drawWheel();
    this.commit(before);
  }

  setAngle(v: number): void {
    if (!this.wheelBefore) {
      this.wheelBefore = this.snap();
    }
    this.angle = Math.max(-45, Math.min(45, Math.round(v * 10) / 10));
    this.ensureCover();
    this.redraw();
    this.drawWheel();
    if (this.wheelTimer >= 0) {
      clearTimeout(this.wheelTimer);
    }
    this.wheelTimer = setTimeout(() => {
      this.wheelTimer = -1;
      if (this.wheelBefore) {
        this.commit(this.wheelBefore);
        this.wheelBefore = undefined;
      }
    }, 350);
  }

  flip(): void {
    const before = this.snap();
    this.mirror = !this.mirror;
    this.redraw();
    this.commit(before);
  }

  async rotate90(): Promise<void> {
    if (!this.base) {
      return;
    }
    const before = this.snap();
    const info = this.base.getImageInfoSync();
    const buf = new ArrayBuffer(this.base.getPixelBytesNumber());
    await this.base.readPixelsToBuffer(buf);
    const pm = await image.createPixelMap(buf, {
      size: { width: info.size.width, height: info.size.height },
      srcPixelFormat: info.pixelFormat,
      pixelFormat: info.pixelFormat,
      editable: true
    });
    // counter-clockwise on screen; a mirrored preview turns the other way
    await pm.rotate(this.mirror ? 90 : -90);
    this.setBase(pm);
    this.commit(before);
  }

  // ---------- gestures ----------

  handleAt(x: number, y: number): number {
    if (this.mode === MODE_FREE) {
      let best = -1;
      let bestD = 34;
      for (let i = 0; i < 4; i++) {
        const d = dist(x, y, this.pts[i * 2], this.pts[i * 2 + 1]);
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      if (best >= 0) {
        return best;
      }
      for (let i = 0; i < 4; i++) {
        const j = (i + 1) % 4;
        const ax = this.pts[i * 2];
        const ay = this.pts[i * 2 + 1];
        const bx = this.pts[j * 2];
        const by = this.pts[j * 2 + 1];
        const len2 = (bx - ax) * (bx - ax) + (by - ay) * (by - ay);
        if (len2 <= 0) {
          continue;
        }
        const t = ((x - ax) * (bx - ax) + (y - ay) * (by - ay)) / len2;
        if (t < 0.2 || t > 0.8) {
          continue;
        }
        if (dist(x, y, ax + t * (bx - ax), ay + t * (by - ay)) < 22) {
          return 4 + i;
        }
      }
      if (appSettings.bool(K_CROP_OVERLAY_DRAGGABLE, true) && this.insideQuad(x, y)) {
        return 8;
      }
      return 9;
    }
    const r = 28;
    const mx = (this.rl + this.rr) / 2;
    const my = (this.rt + this.rb) / 2;
    const cand: number[][] = [[0, this.rl, this.rt], [2, this.rr, this.rt], [4, this.rr, this.rb],
      [6, this.rl, this.rb], [1, mx, this.rt], [3, this.rr, my], [5, mx, this.rb], [7, this.rl, my]];
    let best = -1;
    let bestD = r;
    cand.forEach((c: number[]) => {
      const d = dist(x, y, c[1], c[2]);
      if (d < bestD) {
        bestD = d;
        best = c[0];
      }
    });
    if (best >= 0) {
      return best;
    }
    // along an edge
    const band = 16;
    if (y > this.rt && y < this.rb) {
      if (Math.abs(x - this.rl) < band) {
        return 7;
      }
      if (Math.abs(x - this.rr) < band) {
        return 3;
      }
    }
    if (x > this.rl && x < this.rr) {
      if (Math.abs(y - this.rt) < band) {
        return 1;
      }
      if (Math.abs(y - this.rb) < band) {
        return 5;
      }
    }
    if (appSettings.bool(K_CROP_OVERLAY_DRAGGABLE, true) && x > this.rl && x < this.rr && y > this.rt && y < this.rb) {
      return 8;
    }
    return 9;
  }

  insideQuad(x: number, y: number): boolean {
    let inside = false;
    let px = this.pts[6];
    let py = this.pts[7];
    for (let i = 0; i < 4; i++) {
      const cx = this.pts[i * 2];
      const cy = this.pts[i * 2 + 1];
      if ((cy > y) !== (py > y)) {
        const ix = (px - cx) * (y - cy) / (py - cy) + cx;
        if (x < ix) {
          inside = !inside;
        }
      }
      px = cx;
      py = cy;
    }
    return inside;
  }

  // the area the crop frame / points may use
  bounds(): number[] {
    if (this.mode === MODE_FREE) {
      return [8, 8, this.vw - 8, this.vh - 8];
    }
    if (this.mode === MODE_DEFAULT) {
      return [8, 8, this.vw - 8, this.vh - WHEEL_HEIGHT - 8];
    }
    return [0, 0, this.vw, this.vh];
  }

  moveRect(dx: number, dy: number): void {
    const b = this.bounds();
    const w = this.rr - this.rl;
    const h = this.rb - this.rt;
    const nl = Math.max(b[0], Math.min(b[2] - w, this.rl + dx));
    const nt = Math.max(b[1], Math.min(b[3] - h, this.rt + dy));
    this.rl = nl;
    this.rt = nt;
    this.rr = nl + w;
    this.rb = nt + h;
  }

  dragHandle(which: number, x: number, y: number): void {
    const b = this.bounds();
    x = Math.max(b[0], Math.min(b[2], x));
    y = Math.max(b[1], Math.min(b[3], y));
    const ratio = this.ratio();
    let l = this.rl;
    let t = this.rt;
    let r = this.rr;
    let bb = this.rb;
    const left = which === 0 || which === 6 || which === 7;
    const right = which === 2 || which === 3 || which === 4;
    const top = which === 0 || which === 1 || which === 2;
    const bottom = which === 4 || which === 5 || which === 6;
    if (left) {
      l = Math.min(x, r - MIN_RECT);
    }
    if (right) {
      r = Math.max(x, l + MIN_RECT);
    }
    if (top) {
      t = Math.min(y, bb - MIN_RECT);
    }
    if (bottom) {
      bb = Math.max(y, t + MIN_RECT);
    }
    if (ratio > 0) {
      let w = r - l;
      let h = bb - t;
      if (which === 1 || which === 5) {
        w = h * ratio;
      } else if (which === 3 || which === 7) {
        h = w / ratio;
      } else if (w / h > ratio) {
        h = w / ratio;
      } else {
        w = h * ratio;
      }
      // keep the opposite side (or the centre line for edges) and stay in bounds
      const maxW = right ? b[2] - l : (left ? r - b[0] : b[2] - b[0]);
      const maxH = bottom ? b[3] - t : (top ? bb - b[1] : b[3] - b[1]);
      if (w > maxW) {
        w = maxW;
        h = w / ratio;
      }
      if (h > maxH) {
        h = maxH;
        w = h * ratio;
      }
      if (left) {
        l = r - w;
      } else if (right) {
        r = l + w;
      } else {
        const c = (this.rl + this.rr) / 2;
        l = c - w / 2;
        r = c + w / 2;
      }
      if (top) {
        t = bb - h;
      } else if (bottom) {
        bb = t + h;
      } else {
        const c = (this.rt + this.rb) / 2;
        t = c - h / 2;
        bb = c + h / 2;
      }
    }
    this.rl = l;
    this.rt = t;
    this.rr = r;
    this.rb = bb;
  }

  handleTouch(e: TouchEvent): void {
    if (!this.base) {
      return;
    }
    const touches = e.touches;
    if (e.type === TouchType.Down) {
      if (touches.length === 1) {
        this.tapDownX = touches[0].x;
        this.tapDownY = touches[0].y;
        this.tapDownTime = Date.now();
        this.tapMoved = false;
        this.gestureBefore = this.snap();
        this.target = this.handleAt(touches[0].x, touches[0].y);
        this.lastX = touches[0].x;
        this.lastY = touches[0].y;
        this.updateMagnifier();
      } else if (touches.length >= 2) {
        this.startPinch(touches);
      }
      return;
    }
    if (e.type === TouchType.Move) {
      if (touches.length >= 2) {
        if (this.pinchDist <= 0) {
          this.startPinch(touches);
          return;
        }
        const d = dist(touches[0].x, touches[0].y, touches[1].x, touches[1].y);
        const mx = (touches[0].x + touches[1].x) / 2;
        const my = (touches[0].y + touches[1].y) / 2;
        const f = d / this.pinchDist;
        const nz = Math.max(0.05, Math.min(MAX_ZOOM, this.zoom * f));
        const rf = nz / this.zoom;
        this.cx = mx + (this.cx - this.pinchCx) * rf;
        this.cy = my + (this.cy - this.pinchCy) * rf;
        this.zoom = nz;
        this.pinchDist = d;
        this.pinchCx = mx;
        this.pinchCy = my;
        this.ensureCover();
        this.redraw();
        return;
      }
      if (touches.length !== 1 || this.pinchDist > 0) {
        return;
      }
      const x = touches[0].x;
      const y = touches[0].y;
      if (dist(x, y, this.tapDownX, this.tapDownY) > 10) {
        this.tapMoved = true;
      }
      const dx = x - this.lastX;
      const dy = y - this.lastY;
      this.lastX = x;
      this.lastY = y;
      if (this.mode === MODE_FREE) {
        this.dragFree(x, y, dx, dy);
      } else if (this.target >= 0 && this.target <= 7) {
        this.dragHandle(this.target, x, y);
      } else if (this.target === 8) {
        this.moveRect(dx, dy);
      } else {
        this.cx += dx;
        this.cy += dy;
      }
      this.ensureCover();
      this.updateMagnifier();
      this.redraw();
      return;
    }
    if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (touches.length <= 1) {
        // detectTapGestures(onDoubleTap): a second short tap near the first one within the double-tap timeout
        const now = Date.now();
        const isTap = e.type === TouchType.Up && this.pinchDist <= 0 && !this.tapMoved &&
          now - this.tapDownTime < 300;
        // ViewConfiguration.doubleTapTimeoutMillis (300): the second down follows the first up
        if (isTap && this.tapDownTime - this.lastTapTime < 300 &&
          dist(this.tapDownX, this.tapDownY, this.lastTapX, this.lastTapY) < 40) {
          this.lastTapTime = 0;
          this.pinchDist = 0;
          this.target = -1;
          this.magnifierAt = [];
          const before = this.gestureBefore;
          this.gestureBefore = undefined;
          this.doubleTapZoom(this.tapDownX, this.tapDownY, before);
          return;
        }
        if (isTap) {
          this.lastTapTime = now;
          this.lastTapX = this.tapDownX;
          this.lastTapY = this.tapDownY;
        } else {
          this.lastTapTime = 0;
        }
        this.pinchDist = 0;
        if (this.gestureBefore) {
          this.commit(this.gestureBefore);
          this.gestureBefore = undefined;
        }
        this.target = -1;
        this.magnifierAt = [];
        this.redraw();
      }
    }
  }

  // CropModifier.onDoubleTap: ZoomLevel Min -> Mid -> Max -> Min = zoom 1, 3, 5 around the tapped point
  // FreeCornersCropper.onDoubleTap: DEFAULT_DOUBLE_TAP_SCALE (3) or back to the minimum scale (MINIMUM_CROP_ZOOM, or
  // the smallest zoom still covering the quad when points are kept inside the image)
  doubleTapZoom(x: number, y: number, before?: CropSnap): void {
    let nz = 1;
    if (this.mode === MODE_FREE) {
      // with coerce on, ensureCover() below raises 0.05 to the smallest zoom that still covers the quad
      nz = this.zoom >= 3 - 0.01 ? 0.05 : Math.min(MAX_ZOOM, 3);
    } else {
      this.zoomLevel = (this.zoomLevel + 1) % 3;
      nz = Math.min(MAX_ZOOM, [1, 3, 5][this.zoomLevel]);
    }
    const rf = nz / this.zoom;
    animateTo({ duration: motion(300), curve: Curve.FastOutSlowIn }, () => {
      this.cx = x + (this.cx - x) * rf;
      this.cy = y + (this.cy - y) * rf;
      this.zoom = nz;
      this.ensureCover();
    });
    this.redraw();
    if (before) {
      this.commit(before);
    }
  }

  startPinch(touches: TouchObject[]): void {
    if (!this.gestureBefore) {
      this.gestureBefore = this.snap();
    }
    this.target = -1;
    this.magnifierAt = [];
    this.pinchDist = Math.max(1, dist(touches[0].x, touches[0].y, touches[1].x, touches[1].y));
    this.pinchCx = (touches[0].x + touches[1].x) / 2;
    this.pinchCy = (touches[0].y + touches[1].y) / 2;
  }

  dragFree(x: number, y: number, dx: number, dy: number): void {
    const b = this.bounds();
    let idx: number[] = [];
    if (this.target >= 0 && this.target <= 3) {
      idx = [this.target];
    } else if (this.target >= 4 && this.target <= 7) {
      idx = [this.target - 4, (this.target - 3) % 4];
    } else if (this.target === 8) {
      idx = [0, 1, 2, 3];
    } else {
      this.cx += dx;
      this.cy += dy;
      return;
    }
    let minDx = -Number.MAX_VALUE;
    let maxDx = Number.MAX_VALUE;
    let minDy = -Number.MAX_VALUE;
    let maxDy = Number.MAX_VALUE;
    idx.forEach((i: number) => {
      minDx = Math.max(minDx, b[0] - this.pts[i * 2]);
      maxDx = Math.min(maxDx, b[2] - this.pts[i * 2]);
      minDy = Math.max(minDy, b[1] - this.pts[i * 2 + 1]);
      maxDy = Math.min(maxDy, b[3] - this.pts[i * 2 + 1]);
    });
    const ddx = Math.max(minDx, Math.min(maxDx, dx));
    const ddy = Math.max(minDy, Math.min(maxDy, dy));
    const p = this.pts.slice();
    idx.forEach((i: number) => {
      p[i * 2] += ddx;
      p[i * 2 + 1] += ddy;
    });
    this.pts = p;
  }

  updateMagnifier(): void {
    if (this.mode !== MODE_FREE || !appSettings.bool(K_MAGNIFIER, false) || this.target < 0 || this.target > 8) {
      this.magnifierAt = [];
      return;
    }
    if (this.target <= 3) {
      this.magnifierAt = [this.pts[this.target * 2], this.pts[this.target * 2 + 1]];
    } else if (this.target <= 7) {
      const i = this.target - 4;
      const j = (i + 1) % 4;
      this.magnifierAt = [(this.pts[i * 2] + this.pts[j * 2]) / 2, (this.pts[i * 2 + 1] + this.pts[j * 2 + 1]) / 2];
    } else {
      this.magnifierAt = [(this.pts[0] + this.pts[2] + this.pts[4] + this.pts[6]) / 4,
        (this.pts[1] + this.pts[3] + this.pts[5] + this.pts[7]) / 4];
    }
  }

  // ---------- drawing ----------

  redraw(): void {
    this.ver++;
    const c = this.ctx;
    const d = vp2px(1);
    const W = this.vw * d;
    const H = this.vh * d;
    c.clearRect(0, 0, W, H);
    if (!this.base || this.vw <= 0) {
      return;
    }
    const handle = rgba(this.colors.primaryFixed);
    const gridColor = rgba(hexAlpha(this.colors.primaryFixed, 0.5));
    // scrim with the crop area cut out
    c.save();
    c.fillStyle = 'rgba(0,0,0,0.55)';
    c.fillRect(0, 0, W, H);
    c.globalCompositeOperation = 'destination-out';
    c.fillStyle = 'rgba(0,0,0,1)';
    if (this.mode === MODE_FREE) {
      c.beginPath();
      c.moveTo(this.pts[0] * d, this.pts[1] * d);
      for (let i = 1; i < 4; i++) {
        c.lineTo(this.pts[i * 2] * d, this.pts[i * 2 + 1] * d);
      }
      c.closePath();
      c.fill();
    } else if (this.mode === MODE_NO_ROTATION && this.maskId === MASK_IMAGE && this.maskPm) {
      c.drawImage(new ImageBitmap(this.maskPm), this.rl * d, this.rt * d, (this.rr - this.rl) * d,
        (this.rb - this.rt) * d);
    } else if (this.mode === MODE_NO_ROTATION && this.maskId !== MASK_RECT && this.maskId !== MASK_IMAGE) {
      const p = new Path2D(maskCommands(findMask(this.maskId), (this.rr - this.rl) * d, (this.rb - this.rt) * d,
        this.radius));
      c.translate(this.rl * d, this.rt * d);
      c.fill(p);
    } else {
      c.fillRect(this.rl * d, this.rt * d, (this.rr - this.rl) * d, (this.rb - this.rt) * d);
    }
    c.restore();
    c.lineWidth = 1 * d;
    c.strokeStyle = gridColor;
    if (this.mode === MODE_FREE) {
      this.drawFreeOverlay(c, d, handle, gridColor);
      return;
    }
    // grid of thirds + frame
    const w = this.rr - this.rl;
    const h = this.rb - this.rt;
    c.beginPath();
    for (let i = 1; i < 3; i++) {
      c.moveTo((this.rl + w * i / 3) * d, this.rt * d);
      c.lineTo((this.rl + w * i / 3) * d, this.rb * d);
      c.moveTo(this.rl * d, (this.rt + h * i / 3) * d);
      c.lineTo(this.rr * d, (this.rt + h * i / 3) * d);
    }
    c.stroke();
    c.strokeRect(this.rl * d, this.rt * d, w * d, h * d);
    // middle handles (handleColor 0.9 over black), corner handles
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.strokeStyle = rgba(blendArgb('#FF000000', this.colors.primaryFixed, 0.9));
    c.lineWidth = 3.5 * d;
    const mh = 12;
    const mx = (this.rl + this.rr) / 2;
    const my = (this.rt + this.rb) / 2;
    c.beginPath();
    c.moveTo((mx - mh) * d, this.rt * d);
    c.lineTo((mx + mh) * d, this.rt * d);
    c.moveTo(this.rr * d, (my - mh) * d);
    c.lineTo(this.rr * d, (my + mh) * d);
    c.moveTo((mx - mh) * d, this.rb * d);
    c.lineTo((mx + mh) * d, this.rb * d);
    c.moveTo(this.rl * d, (my - mh) * d);
    c.lineTo(this.rl * d, (my + mh) * d);
    c.stroke();
    c.strokeStyle = handle;
    c.lineWidth = 4 * d;
    const hs = Math.min(20, w / 2, h / 2);
    c.beginPath();
    c.moveTo(this.rl * d, (this.rt + hs) * d);
    c.lineTo(this.rl * d, this.rt * d);
    c.lineTo((this.rl + hs) * d, this.rt * d);
    c.moveTo((this.rr - hs) * d, this.rt * d);
    c.lineTo(this.rr * d, this.rt * d);
    c.lineTo(this.rr * d, (this.rt + hs) * d);
    c.moveTo(this.rr * d, (this.rb - hs) * d);
    c.lineTo(this.rr * d, this.rb * d);
    c.lineTo((this.rr - hs) * d, this.rb * d);
    c.moveTo((this.rl + hs) * d, this.rb * d);
    c.lineTo(this.rl * d, this.rb * d);
    c.lineTo(this.rl * d, (this.rb - hs) * d);
    c.stroke();
  }

  drawFreeOverlay(c: CanvasRenderingContext2D, d: number, handle: string, gridColor: string): void {
    const p = this.pts;
    // perspective grid: lines between the edges' thirds
    const lerp = (a: number, b: number, t: number): number => a + (b - a) * t;
    c.beginPath();
    for (let i = 1; i < 3; i++) {
      const t = i / 3;
      c.moveTo(lerp(p[0], p[2], t) * d, lerp(p[1], p[3], t) * d);
      c.lineTo(lerp(p[6], p[4], t) * d, lerp(p[7], p[5], t) * d);
      c.moveTo(lerp(p[0], p[6], t) * d, lerp(p[1], p[7], t) * d);
      c.lineTo(lerp(p[2], p[4], t) * d, lerp(p[3], p[5], t) * d);
    }
    c.stroke();
    c.lineWidth = 1.2 * d;
    c.beginPath();
    c.moveTo(p[0] * d, p[1] * d);
    for (let i = 1; i < 4; i++) {
      c.lineTo(p[i * 2] * d, p[i * 2 + 1] * d);
    }
    c.closePath();
    c.stroke();
    // middle handles along the edges
    c.strokeStyle = handle;
    c.lineCap = 'round';
    for (let i = 0; i < 4; i++) {
      const j = (i + 1) % 4;
      const ex = p[j * 2] - p[i * 2];
      const ey = p[j * 2 + 1] - p[i * 2 + 1];
      const len = Math.hypot(ex, ey);
      if (len <= 0) {
        continue;
      }
      const sel = this.target === 4 + i;
      const half = Math.min(8 * 1.5 * (sel ? 1.4 : 1), len / 2);
      const cxm = (p[i * 2] + p[j * 2]) / 2;
      const cym = (p[i * 2 + 1] + p[j * 2 + 1]) / 2;
      c.lineWidth = 3.5 * (sel ? 1.4 : 1) * d;
      c.beginPath();
      c.moveTo((cxm - ex / len * half) * d, (cym - ey / len * half) * d);
      c.lineTo((cxm + ex / len * half) * d, (cym + ey / len * half) * d);
      c.stroke();
    }
    c.fillStyle = handle;
    for (let i = 0; i < 4; i++) {
      c.beginPath();
      c.arc(p[i * 2] * d, p[i * 2 + 1] * d, 8 * (this.target === i ? 1.4 : 1) * d, 0, Math.PI * 2);
      c.fill();
    }
  }

  drawWheel(): void {
    const c = this.wheelCtx;
    const d = vp2px(1);
    const W = this.wheelW * d;
    const H = 32 * d;
    c.clearRect(0, 0, W, H);
    if (this.wheelW <= 0) {
      return;
    }
    const spacing = 7;
    const centre = this.wheelW / 2;
    const first = Math.ceil(this.angle - centre / spacing);
    const last = Math.floor(this.angle + centre / spacing);
    for (let v = first; v <= last; v++) {
      const x = centre + (v - this.angle) * spacing;
      const edge = Math.min(x, this.wheelW - x) / centre;
      const between = (v >= Math.min(0, this.angle) && v <= Math.max(0, this.angle));
      const major = v % 5 === 0;
      c.globalAlpha = Math.max(0.15, Math.min(1, edge * 1.6));
      c.strokeStyle = rgba(between ? this.colors.primary : this.colors.onSurfaceVariant);
      c.lineWidth = (major ? 2 : 1.4) * d;
      const th = major ? 24 : 16;
      c.beginPath();
      c.moveTo(x * d, (16 - th / 2) * d);
      c.lineTo(x * d, (16 + th / 2) * d);
      c.stroke();
    }
    c.globalAlpha = 1;
    c.strokeStyle = rgba(this.colors.primary);
    c.lineWidth = 3 * d;
    c.beginPath();
    c.moveTo(centre * d, 2 * d);
    c.lineTo(centre * d, 30 * d);
    c.stroke();
  }

  // ---------- output ----------

  async render(): Promise<image.PixelMap | undefined> {
    if (!this.base) {
      return undefined;
    }
    const k = this.k();
    if (this.mode === MODE_FREE) {
      return this.renderFree(k);
    }
    const w = Math.max(1, Math.round((this.rr - this.rl) / k));
    const h = Math.max(1, Math.round((this.rb - this.rt) / k));
    const out = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
      size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
    });
    const canvas = new drawing.Canvas(out);
    if (this.mode === MODE_NO_ROTATION && this.maskId !== MASK_RECT && this.maskId !== MASK_IMAGE) {
      const path = new drawing.Path();
      path.buildFromSvgString(maskCommands(findMask(this.maskId), w, h, this.radius));
      canvas.clipPath(path, drawing.ClipOp.INTERSECT, true);
    }
    canvas.translate((this.cx - this.rl) / k, (this.cy - this.rt) / k);
    if (this.angle !== 0) {
      canvas.rotate(this.angle, 0, 0);
    }
    if (this.mirror) {
      canvas.scale(-1, 1);
    }
    canvas.translate(-this.bw / 2, -this.bh / 2);
    canvas.drawImage(this.base, 0, 0, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    if (this.mode === MODE_NO_ROTATION && this.maskId === MASK_IMAGE && this.maskPm) {
      canvas.resetMatrix();
      const brush = new drawing.Brush();
      brush.setBlendMode(drawing.BlendMode.DST_IN);
      canvas.attachBrush(brush);
      const dst: common2D.Rect = { left: 0, top: 0, right: w, bottom: h };
      canvas.drawImageRect(this.maskPm, dst, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
      canvas.detachBrush();
    }
    return out;
  }

  // FreeCrop.crop: warpPerspective of the quad to min(top, bottom) x min(left, right)
  async renderFree(k: number): Promise<image.PixelMap | undefined> {
    const src: common2D.Point[] = [];
    for (let i = 0; i < 4; i++) {
      const x = this.bw / 2 + (this.pts[i * 2] - this.cx) / k;
      const y = this.bh / 2 + (this.pts[i * 2 + 1] - this.cy) / k;
      const p: common2D.Point = {
        x: Math.round(Math.max(0, Math.min(this.bw, x))),
        y: Math.round(Math.max(0, Math.min(this.bh, y)))
      };
      src.push(p);
    }
    const w = Math.max(1, Math.round(Math.min(dist(src[0].x, src[0].y, src[1].x, src[1].y),
      dist(src[3].x, src[3].y, src[2].x, src[2].y))));
    const h = Math.max(1, Math.round(Math.min(dist(src[0].x, src[0].y, src[3].x, src[3].y),
      dist(src[1].x, src[1].y, src[2].x, src[2].y))));
    const dst: common2D.Point[] = [{ x: 0, y: 0 }, { x: w, y: 0 }, { x: w, y: h }, { x: 0, y: h }];
    const m = new drawing.Matrix();
    if (!m.setPolyToPoly(src, dst, 4)) {
      return undefined;
    }
    const out = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
      size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
    });
    const canvas = new drawing.Canvas(out);
    canvas.concatMatrix(m);
    canvas.drawImage(this.base!, 0, 0, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    return out;
  }

  async doCrop(): Promise<void> {
    if (!this.base || this.busy) {
      return;
    }
    const before = this.snap();
    this.busy = true;
    try {
      const out = await this.render();
      if (out) {
        if (this.mode !== MODE_FREE) {
          this.angle = 0;
          this.mirror = false;
        }
        this.setBase(out);
        this.drawWheel();
        this.commit(before);
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  resetImage(): void {
    if (!this.original || !this.changed()) {
      return;
    }
    const before = this.snap();
    this.angle = 0;
    this.mirror = false;
    this.setBase(this.original);
    this.drawWheel();
    this.commit(before);
  }

  async output(): Promise<ArrayBuffer> {
    let data = await encodeFormat(this.base!, this.format, 100);
    if (this.keepExif && this.img) {
      try {
        data = await withExif(AppStorage.get<common.UIAbilityContext>('abilityContext')!, data,
          await readExif(this.img.uri));
      } catch (e) {
      }
    }
    return data;
  }

  outName(data?: ArrayBuffer): string {
    const t = SaveTarget.of(this.img?.uri ?? '', this.bw, this.bh, this.format.ext);
    if (data) {
      t.data = new Uint8Array(data);
    }
    return constructImageFilename(t);
  }

  async save(): Promise<void> {
    if (!this.base) {
      return;
    }
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    this.busy = true;
    this.cancelled = false;
    try {
      const data = await this.output();
      if (this.cancelled) {
        return;
      }
      this.busy = false;
      const uri = await saveWithPicker(ctx, this.outName(data), data);
      if (uri.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  async share(): Promise<void> {
    if (!this.base) {
      return;
    }
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    this.busy = true;
    this.cancelled = false;
    try {
      const data = await this.output();
      this.busy = false;
      if (!this.cancelled) {
        await shareData(ctx, this.outName(data), data, this.format.mime);
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  async copy(): Promise<void> {
    if (!this.base) {
      return;
    }
    await copyImageToClipboard(this.base);
    toasts.showToast({ message: tr('copied') });
  }

  async cacheCurrent(): Promise<string[]> {
    if (!this.base) {
      return [];
    }
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    this.busy = true;
    try {
      const data = await this.output();
      return [writeCache(ctx, this.outName(data), data)];
    } finally {
      this.busy = false;
    }
  }

  // ---------- UI ----------

  @Builder
  TopIcon(icon: string, label: string, enabled: () => boolean, action: () => void) {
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

  @Builder
  TopBar() {
    Row() {
      this.TopIcon('Rounded.ArrowBack', tr('exit'), () => true, () => AppNav.back())
      Text(tr('crop'))
        .fontSize(22)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 8 })
        .maxLines(1)
      this.TopIcon('Rounded.Tune', tr('properties'), () => true, () => {
        this.sheetOpen = !this.sheetOpen;
      })
      this.TopIcon('Rounded.ImageReset', tr('reset_image'), () => this.changed(), () => {
        this.showReset = true;
      })
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Wheel() {
    Row() {
      this.TopIcon('Outlined.Flip', tr('flip'), () => true, () => this.flip())
      Column() {
        Text(`${this.angle.toFixed(1)}°`)
          .fontSize(14)
          .fontColor('#FFFFFFFF')
        Canvas(this.wheelCtx)
          .width('100%')
          .height(32)
          .onReady(() => this.drawWheel())
          .onAreaChange((_o: Area, n: Area) => {
            this.wheelW = Number(n.width);
            this.drawWheel();
          })
      }
      .layoutWeight(1)
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart(() => {
          this.wheelStart = this.angle;
        })
        .onActionUpdate((e: GestureEvent) => {
          this.setAngle(this.wheelStart - e.offsetX / 7);
        }))

      this.TopIcon('Outlined.Rotate90Ccw', tr('rotate'), () => true, () => {
        this.rotate90();
      })
    }
    .width('100%')
    .height(WHEEL_HEIGHT)
    .padding({ left: 12, right: 12 })
  }

  private wheelStart: number = 0;

  @Builder
  Magnifier() {
    if (this.magnifierAt.length === 2 && this.base) {
      // Modifier.magnifier: 100 dp circle 100 dp above the finger, platform zoom (1.25)
      Stack() {
        Image(this.base)
          .width(this.bw * this.k() * 1.25)
          .height(this.bh * this.k() * 1.25)
          .objectFit(ImageFit.Fill)
          .position({
            x: 50 - (this.magnifierAt[0] - (this.cx - this.bw * this.k() / 2)) * 1.25,
            y: 50 - (this.magnifierAt[1] - (this.cy - this.bh * this.k() / 2)) * 1.25
          })
        Column()
          .width(6)
          .height(6)
          .borderRadius(3)
          .backgroundColor(this.colors.primaryFixed)
      }
      .width(100)
      .height(100)
      .borderRadius(50)
      .clip(true)
      .backgroundColor(this.colors.surface)
      .shadow({ radius: 6, color: '#40000000' })
      .position({ x: this.magnifierAt[0] - 50, y: this.magnifierAt[1] - 150 })
      .hitTestBehavior(HitTestMode.None)
      .zIndex(3)
    }
  }

  @Builder
  Cropper() {
    Stack({ alignContent: Alignment.TopStart }) {
      TransparencyChecker()
      if (this.base) {
        Image(this.base)
          .width(this.bw * this.baseScale())
          .height(this.bh * this.baseScale())
          .objectFit(ImageFit.Fill)
          .interpolation(ImageInterpolation.High)
          .position({ x: this.cx - this.bw * this.baseScale() / 2, y: this.cy - this.bh * this.baseScale() / 2 })
          .scale({ x: this.zoom * (this.mirror ? -1 : 1), y: this.zoom })
          .rotate({ angle: this.angle })
          .hitTestBehavior(HitTestMode.None)
          .zIndex(1)
      }
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .onReady(() => this.redraw())
        .hitTestBehavior(HitTestMode.None)
        .zIndex(2)
      this.Magnifier()
      if (this.zoom > 1.0001) {
        // ZoomBadge
        Text(`${tr('zoom')} ${Math.round(this.zoom * 100) / 100}×`)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(onPrimaryContainerFixed(this.colors))
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(4)
          .backgroundColor(blendArgb(primaryContainerFixed(this.colors), '#FF000000', 0.5))
          .margin({ left: 24, top: 8 })
          .hitTestBehavior(HitTestMode.None)
          .zIndex(3)
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.6, y: 0.6 }))
            .animation({ duration: motion(200) }))
      }
      if (this.mode === MODE_DEFAULT) {
        Column() {
          this.Wheel()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .hitTestBehavior(HitTestMode.Transparent)
        .zIndex(3)
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .onAreaChange((_o: Area, n: Area) => {
      const w = Number(n.width);
      const h = Number(n.height);
      if (w !== this.vw || h !== this.vh) {
        this.vw = w;
        this.vh = h;
        this.resetLayout();
      }
    })
    .onTouch((e: TouchEvent) => {
      // the wheel row handles its own drags
      if (this.mode === MODE_DEFAULT && e.type === TouchType.Down && e.touches.length === 1 &&
        e.touches[0].y > this.vh - WHEEL_HEIGHT) {
        this.target = -2;
        return;
      }
      if (this.target === -2) {
        if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
          this.target = -1;
        }
        return;
      }
      this.handleTouch(e);
    })
  }

  @Builder
  Fab(icon: string, label: string, color: string, content: string, width: number, action: () => void) {
    Row() {
      if (this.busy && icon === 'Rounded.CropSmall') {
        LoadingProgress().width(28).height(28).color(content)
      } else {
        AppIcon({ name: icon, color: content })
      }
    }
    .width(width)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(16)
    .backgroundColor(color)
    .shadow(fabShadow())
    .accessibilityText(label)
    .onClick(action)
  }

  // FullscreenEditOption bottom bar: no actions so Tune comes first (BottomAppBar actions), the crop FAB
  // (primaryContainer) at the end
  @Builder
  EmbeddedButtons() {
    Row() {
      this.TopIcon('Rounded.Tune', tr('properties'), () => true, () => {
        this.sheetOpen = !this.sheetOpen;
      })
      Blank()
      this.Fab('Rounded.CropSmall', tr('crop'), this.colors.primaryContainer, this.colors.onPrimaryContainer, 56,
        () => {
          this.doCrop();
        })
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Buttons() {
    Row() {
      ShareActions({
        onShare: () => {
          this.share();
        },
        onCopy: () => {
          this.copy();
        },
        prepareEdit: () => this.cacheCurrent()
      })
      // UndoRedoButtons
      Row() {
        this.TopIcon('Rounded.Undo', 'Undo', () => this.history.length > 0, () => this.undo())
        this.TopIcon('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
      }
      .padding(2)
      .margin({ left: 4 })
      .borderRadius(28)
      .backgroundColor(this.colors.surface)

      Blank()
      if (!this.changed()) {
        this.Fab('Rounded.AddPhotoAlt', tr('add_image'), this.colors.secondaryContainer,
          this.colors.onSecondaryContainer, 42, () => this.onPickMore())
        Blank().width(8).layoutWeight(0)
        this.Fab('Rounded.CropSmall', tr('crop'), this.colors.primaryContainer, this.colors.onPrimaryContainer, 56,
          () => {
            this.doCrop();
          })
      } else {
        this.Fab('Rounded.CropSmall', tr('crop'), this.colors.tertiaryContainer, this.colors.onTertiaryContainer, 42,
          () => {
            this.doCrop();
          })
        Blank().width(8).layoutWeight(0)
        this.Fab('Rounded.AddPhotoAlt', tr('add_image'), this.colors.secondaryContainer,
          this.colors.onSecondaryContainer, 42, () => this.onPickMore())
        Blank().width(8).layoutWeight(0)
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
        // long press = OneTimeSaveLocationSelectionDialog; the system save dialog asks for the folder anyway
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
  SwitchItem(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void) {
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
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
    .onClick(toggle)
  }

  @Builder
  MaskCard(mask: CropMask) {
    Stack() {
      if (mask.id === MASK_IMAGE) {
        AppIcon({ name: 'Outlined.Image', color: this.colors.secondary, iconSize: 60 })
      } else if (mask.id === 21 || mask.id === 22) {
        AppIcon({ name: mask.id === 21 ? 'Outlined.Favorite' : 'Outlined.Star', color: this.colors.secondary,
          iconSize: 64 })
      } else {
        Path()
          .commands(maskCommands(mask, vp2px(54), vp2px(54), 20))
          .fill(Color.Transparent)
          .stroke(this.colors.secondary)
          .strokeWidth(6)
          .width(54)
          .height(54)
      }
    }
    .width(100)
    .height(100)
    .padding(16)
    .borderRadius(16)
    .backgroundColor(this.maskId === mask.id ? this.colors.primaryContainer : this.colors.surfaceContainerLowest)
    .border({
      width: 1,
      color: this.maskId === mask.id ? hexAlpha(this.colors.onPrimaryContainer, 0.7) :
      hexAlpha(this.colors.onSecondaryContainer, 0.1)
    })
    .margin({ top: 8, bottom: 8 })
    .onClick(() => {
      if (mask.id === MASK_IMAGE) {
        this.pickMask();
      } else {
        this.setMask(mask);
      }
    })
  }

  @Builder
  MaskSelection() {
    Column() {
      Text(tr('crop_mask'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ left: 8, right: 8, top: 16 })
      Scroll() {
        Row({ space: 4 }) {
          ForEach(cropMasks(), (mask: CropMask) => {
            this.MaskCard(mask)
          }, (mask: CropMask) => `${mask.id}-${this.maskId === mask.id}`)
        }
        .padding({ left: 16, right: 16, top: 4, bottom: 4 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)

      if (this.maskId === 1 || this.maskId === 2) {
        Column() {
          EnhancedSliderItem({
            value: this.radius,
            title: tr('radius'),
            min: 0,
            max: 50,
            steps: 49,
            decimals: 0,
            containerColor: this.colors.surface,
            onValue: (v: number) => {
              this.radius = Math.round(v);
              this.redraw();
            }
          })
        }
        .padding({ left: 16, right: 16, bottom: 16 })
      }
      if (this.maskId === MASK_IMAGE) {
        Text(tr('image_crop_mask_sub'))
          .fontSize(14)
          .lineHeight(16)
          .textAlign(TextAlign.Center)
          .fontColor(hexAlpha(this.colors.onSurface, 0.5))
          .width('100%')
          .padding(8)
          .borderRadius(Sh.sRadius(Sh.corner(24)))
          .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
          .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
          .margin({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
  }

  formats(): ImageFormatInfo[] {
    if (this.maskId === MASK_RECT || this.mode === MODE_FREE) {
      return FORMATS;
    }
    return FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0);
  }

  @Builder
  FormatCard() {
    FormatSelector({
      formats: this.formats(),
      selected: this.format,
      bordered: true,
      cardColor: sheetContentColor(this.colors),
      onSelect: (f: ImageFormatInfo) => {
        this.format = f;
      }
    })
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.SwitchItem('Outlined.Perspective', tr('free_corners'), tr('free_corners_sub'), () => this.mode === MODE_FREE,
        () => this.toggleFreeCorners())
      // cropProperties.aspectRatio == AspectRatio.Original: what Free maps to
      if (this.mode !== MODE_DEFAULT || this.ar.kind === AR_FREE) {
        this.SwitchItem('Outlined.TouchApp', tr('crop_overlay_draggable'), tr('crop_overlay_draggable_sub'),
          () => appSettings.bool(K_CROP_OVERLAY_DRAGGABLE, true), () => {
            appSettings.put(K_CROP_OVERLAY_DRAGGABLE, !appSettings.getBool(K_CROP_OVERLAY_DRAGGABLE, true));
          })
      }
      if (this.mode === MODE_DEFAULT) {
        EnhancedSliderItem({
          value: this.angle,
          title: tr('rotation'),
          icon: 'Rounded.ScreenRotationAlt',
          min: -45,
          max: 45,
          decimals: 1,
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => {
            this.setAngle(v);
          }
        })
      }
      if (this.mode === MODE_FREE) {
        this.SwitchItem('Outlined.Rectangle', tr('coerce_points_to_image_bounds'),
          tr('coerce_points_to_image_bounds_sub'), () => this.coerce, () => {
            const before = this.snap();
            this.coerce = !this.coerce;
            this.ensureCover();
            this.redraw();
            this.commit(before);
          })
        this.SwitchItem('Outlined.ZoomIn', tr('magnifier'), tr('magnifier_sub'), () => appSettings.bool(K_MAGNIFIER, false),
          () => {
            appSettings.put(K_MAGNIFIER, !appSettings.getBool(K_MAGNIFIER, false));
          })
      }
      if (this.mode !== MODE_FREE) {
        AspectRatioSelector({
          selected: this.ar,
          containerColor: sheetContentColor(this.colors),
          onChange: (item: AspectRatioItem) => {
            this.setAspect(item);
          }
        })
        this.MaskSelection()
      }
      if (!this.embedded) {
        this.SwitchItem('Rounded.Exif', tr('keep_exif'), tr('keep_exif_sub'), () => this.keepExif, () => {
          this.keepExif = !this.keepExif;
        })
        this.FormatCard()
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
  }

  build() {
    Stack() {
      Column() {
        if (this.embedded) {
          EditOptionTopBar({
            title: tr('crop'),
            showDone: this.changed(),
            onClose: () => this.closeEmbedded(),
            onDone: () => {
              if (this.base) {
                this.onEmbeddedDone(this.base);
              }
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
            this.Cropper()
          },
          buttons: () => {
            if (this.embedded) {
              this.EmbeddedButtons()
            } else {
              this.Buttons()
            }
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

      if (this.showReset) {
        AlertOverlay({
          icon: 'Rounded.ImageReset',
          title: tr('reset_image'),
          text: tr('reset_image_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.showReset = false;
          },
          onDismissButton: () => {
            this.showReset = false;
            this.resetImage();
          },
          onDismiss: () => {
            this.showReset = false;
          }
        })
      }
      if (this.showExit) {
        // ExitWithoutSavingDialog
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
            this.onEmbeddedClose();
          }
        })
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
  }
}
