// Collage Maker (33): port of feature/collage-maker CollageMakerContent + CollageMakerComponent over the
// lib/collages port (common/collage: the layouts interpreted from the library's frame files, CollageEngine for
// FrameImageView / FramePhotoLayout / MultiTouchHandler). The live collage is one canvas in pixels (the library
// works in view pixels: spacing and corners are pixels, the output is the view size times the output scale).
import { image } from '@kit.ImageKit';
import { LengthMetricsUnit } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { drawing } from '@kit.ArkGraphics2D';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { toasts } from '../common/Toast';
import { markChanged } from '../common/ToolGuard';
import { containerBorder, fabShadow, motion } from '../common/Container';
import {
  copyImageToClipboard, encodeFormat, FORMATS, ImageFormatInfo, SaveProgress, saveManyWithProgress, shareUris,
  writeCache
} from '../common/ImageCore';
import { formatByName } from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { pickImages } from '../common/Picker';
import { loadFitted } from '../common/PhotomosaicEngine';
import { AR_NUMERIC, AR_ORIGINAL, AspectRatioItem } from '../common/AspectRatios';
import { CollageLayout, Handle, MAX_IMAGE_COUNT, Pt } from '../common/collage/CollageModel';
import { createCollageLayout, frameOrder,layoutItemCount, loadFrameDefs } from '../common/collage/FrameDefs';
import { drawFrame, FrameItem, renderCollage } from '../common/collage/CollageEngine';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppSwitch } from '../components/AppSwitch';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { AspectRatioSelector } from '../components/AspectRatioSelector';
import { FormatSelector } from '../components/FormatSelector';
import { QualitySelector } from '../components/PresetSelector';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { AlertOverlay } from '../components/AlertOverlay';
import { TransparencyChecker } from '../components/Checker';
import { BottomScaffold, sheetContentColor } from '../components/BottomScaffold';

// CollageParams kept by fileController.savable (JSON)
const K_PARAMS = 'CollageParams';
const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];
const R24: BorderRadiuses = { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 };
// ViewConfiguration: touch slop 8 dp, long press 400 ms
const TOUCH_SLOP_VP = 8;
const LONG_PRESS_MS = 400;
// rememberHandleDrawable: 42 dp wide, half as high
const HANDLE_VP = 42;

class CollageParams {
  spacing: number = 10;
  cornerRadius: number = 0;
  outputScaleRatio: number = 2;
  disableRotation: boolean = true;
  enableSnapToBorders: boolean = true;

  copy(): CollageParams {
    const p = new CollageParams();
    p.spacing = this.spacing;
    p.cornerRadius = this.cornerRadius;
    p.outputScaleRatio = this.outputScaleRatio;
    p.disableRotation = this.disableRotation;
    p.enableSnapToBorders = this.enableSnapToBorders;
    return p;
  }

  toJson(): string {
    return JSON.stringify(this);
  }

  static fromJson(s: string): CollageParams {
    const p = new CollageParams();
    try {
      const o = JSON.parse(s) as Record<string, number | boolean>;
      if (typeof o['spacing'] === 'number') {
        p.spacing = o['spacing'] as number;
      }
      if (typeof o['cornerRadius'] === 'number') {
        p.cornerRadius = o['cornerRadius'] as number;
      }
      if (typeof o['outputScaleRatio'] === 'number') {
        p.outputScaleRatio = o['outputScaleRatio'] as number;
      }
      if (typeof o['disableRotation'] === 'boolean') {
        p.disableRotation = o['disableRotation'] as boolean;
      }
      if (typeof o['enableSnapToBorders'] === 'boolean') {
        p.enableSnapToBorders = o['enableSnapToBorders'] as boolean;
      }
    } catch (e) {
    }
    return p;
  }
}

function cssColor(c: number): string {
  return `rgba(${(c >>> 16) & 0xff},${(c >>> 8) & 0xff},${c & 0xff},${((c >>> 24) & 0xff) / 255})`;
}

function argbHex(c: number): string {
  return '#' + (c >>> 0).toString(16).padStart(8, '0');
}

function tintFilter(hex: string): drawing.ColorFilter {
  const v = parseInt(hex.replace('#', ''), 16);
  const argb = hex.length === 7 ? (0xFF000000 | v) >>> 0 : v >>> 0;
  return drawing.ColorFilter.createBlendModeColorFilter({
    alpha: (argb >>> 24) & 0xff, red: (argb >>> 16) & 0xff, green: (argb >>> 8) & 0xff, blue: argb & 0xff
  }, drawing.BlendMode.SRC_IN);
}

class TouchPoint {
  id: number = 0;
  x: number = 0;
  y: number = 0;
}

@ComponentV2
export struct CollageTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local list: string[] = [];
  @Local typeName: string = '';
  @Local bg: number = 0xFFFFFFFF;
  @Local params: CollageParams = new CollageParams();
  @Local aspect: AspectRatioItem = new AspectRatioItem(AR_NUMERIC, 1, 1);
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  @Local sheetOpen: boolean = false;
  @Local showReset: boolean = false;
  @Local tapIndex: number = -1;
  @Local showItemMenu: boolean = false;
  @Local busy: boolean = false;
  @Local isLoading: boolean = true;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  @Local areaW: number = 0;
  @Local areaH: number = 0;
  @Local infoHeight: number = 0;
  // the collage view in pixels
  @Local viewW: number = 0;
  @Local viewH: number = 0;
  @Local available: string[] = [];
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx2d: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private layout: CollageLayout | undefined = undefined;
  private frames: FrameItem[] = [];
  private frameUris: string[] = [];
  private lefts: number[] = [];
  private tops: number[] = [];
  private cache: Map<string, image.PixelMap> = new Map();
  private selected: number = -1;
  private activeHandle: Handle | undefined = undefined;
  private progress: SaveProgress = new SaveProgress();
  private liveSlider: number = NaN;
  // touch state
  private active: TouchPoint[] = [];
  private mode: number = 0;
  private target: number = -1;
  private downX: number = 0;
  private downY: number = 0;
  private downTime: number = 0;
  private moved: boolean = false;
  private multi: boolean = false;
  private longTimer: number = -1;
  private dragX: number = 0;
  private dragY: number = 0;
  private buildId: number = 0;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.params = CollageParams.fromJson(appSettings.getStr(K_PARAMS, '{}'));
    const def = appSettings.getStr('DEFAULT_IMAGE_FORMAT', '');
    this.format = formatByName(def) ?? FORMATS[1];
    loadFrameDefs(this.ctx());
    this.setList(this.uris);
  }

  aboutToDisappear(): void {
    this.cancelLongPress();
  }

  @Monitor('uris')
  onUris(): void {
    if (this.uris.join('|') !== this.list.join('|')) {
      this.setList(this.uris);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  registerChanges(): void {
    markChanged(true);
  }

  // ------------------------------------------------------------------------------------- images / type

  setList(l: string[]): void {
    this.list = l.slice();
    // CollageTypeSelection: the layouts for this many images; the first one when the type doesn't fit
    this.available = frameOrder(this.ctx()).filter((n: string) => layoutItemCount(n) === l.length);
    if (this.available.length > 0 && (this.typeName.length === 0 || layoutItemCount(this.typeName) !== l.length)) {
      this.setCollageType(this.available[0]);
    } else {
      this.updateImages();
    }
  }

  changeList(l: string[]): void {
    this.onUrisChanged(l);
    this.setList(l);
    this.registerChanges();
  }

  setCollageType(name: string): void {
    this.typeName = name;
    this.registerChanges();
    this.rebuild();
  }

  // a fresh layout (items and params) built for the view
  rebuild(): void {
    this.selected = -1;
    this.activeHandle = undefined;
    this.layout = this.typeName.length > 0 ? createCollageLayout(this.typeName) : undefined;
    const items = this.layout?.photoItemList ?? [];
    this.frames = items.map((it) => new FrameItem(it));
    this.frameUris = items.map(() => '');
    if (this.layout?.paramsManager !== undefined) {
      this.layout.paramsManager.onItemUpdated = (i: number) => this.resizeItem(i);
    }
    this.buildFrames();
    this.updateImages();
  }

  frameMetrics(i: number): number[] {
    const b = this.frames[i].item.bound;
    const left = Math.trunc(this.viewW * b.left);
    const top = Math.trunc(this.viewH * b.top);
    const w = b.right === 1 ? this.viewW - left : Math.trunc(this.viewW * b.width() + 0.5);
    const h = b.bottom === 1 ? this.viewH - top : Math.trunc(this.viewH * b.height() + 0.5);
    return [left, top, w, h];
  }

  buildFrames(): void {
    this.lefts = [];
    this.tops = [];
    if (this.viewW < 1 || this.viewH < 1) {
      return;
    }
    this.frames.forEach((f: FrameItem, i: number) => {
      const m = this.frameMetrics(i);
      this.lefts.push(m[0]);
      this.tops.push(m[1]);
      f.init(m[2], m[3], this.params.spacing, this.params.cornerRadius);
      if (f.image !== undefined) {
        f.resetMatrix();
      }
    });
    this.redraw();
  }

  resizeItem(i: number): void {
    if (i < 0 || i >= this.frames.length || this.viewW < 1) {
      return;
    }
    const m = this.frameMetrics(i);
    this.lefts[i] = m[0];
    this.tops[i] = m[1];
    this.frames[i].updateFrame(m[2], m[3]);
  }

  resize(): void {
    if (this.lefts.length !== this.frames.length) {
      this.buildFrames();
      return;
    }
    this.frames.forEach((_f: FrameItem, i: number) => this.resizeItem(i));
    this.redraw();
  }

  // FramePhotoLayout.updateImages: item i shows image i (reloaded when it changed)
  async updateImages(): Promise<void> {
    const id = ++this.buildId;
    const n = Math.min(this.list.length, this.frames.length);
    // ImageDecoder.SAMPLER_SIZE
    const sampler = this.frames.length > 4 ? 1024 : 1600;
    for (let i = 0; i < n; i++) {
      const u = this.list[i];
      if (this.frameUris[i] === u) {
        continue;
      }
      let pm = this.cache.get(u);
      if (pm === undefined) {
        pm = await loadFitted(u, sampler);
        if (pm !== undefined) {
          this.cache.set(u, pm);
        }
      }
      if (id !== this.buildId) {
        return;
      }
      this.frameUris[i] = u;
      this.frames[i].setImage(pm);
      if (this.params.enableSnapToBorders) {
        this.frames[i].snapToBorders();
      }
      this.redraw();
    }
    this.isLoading = false;
  }

  // ------------------------------------------------------------------------------------- sizes

  // Collage.calculateDimensions (the box minus the container's 4 dp padding)
  computeView(): void {
    const maxW = Math.max(0, vp2px(this.areaW - 8));
    const maxH = Math.max(0, vp2px(this.areaH - this.infoHeight - 20 - 8));
    const ar = this.aspect.value();
    const size = Math.min(maxW, maxH);
    let w: number;
    let h: number;
    if (size === maxW) {
      h = Math.trunc(Math.min(size / ar, maxH));
      w = Math.trunc(h * ar);
    } else {
      w = Math.trunc(Math.min(size * ar, maxW));
      h = Math.trunc(w / ar);
    }
    if (w !== this.viewW || h !== this.viewH) {
      const first = this.viewW < 1 || this.lefts.length === 0;
      this.viewW = w;
      this.viewH = h;
      if (first) {
        this.buildFrames();
      } else {
        this.resize();
      }
    }
  }

  // ------------------------------------------------------------------------------------- drawing

  redraw(): void {
    const c = this.ctx2d;
    c.globalAlpha = 1;
    c.clearRect(0, 0, Math.max(1, this.viewW), Math.max(1, this.viewH));
    if (this.viewW < 1 || this.viewH < 1 || this.lefts.length !== this.frames.length) {
      return;
    }
    c.fillStyle = cssColor(this.bg);
    c.fillRect(0, 0, this.viewW, this.viewH);    this.frames.forEach((f: FrameItem, i: number) => {
      drawFrame(c, f, this.lefts[i], this.tops[i], 1, cssColor(this.bg));
    });
    this.drawHandles();
    if (this.mode === 3 && this.target >= 0) {
      // DragShadowBuilder(view): the frame under the finger
      const f = this.frames[this.target];
      c.save();
      c.globalAlpha = 0.7;
      drawFrame(c, f, this.dragX - f.vw / 2, this.dragY - f.vh / 2, 1, cssColor(this.bg));
      c.restore();
      // restore() leaves globalAlpha as it was set
      c.globalAlpha = 1;
    }
  }

  drawHandles(): void {
    const m = this.layout?.paramsManager;
    if (this.selected < 0 || m === undefined) {
      return;
    }
    const c = this.ctx2d;
    const w = vp2px(HANDLE_VP);
    const h = w / 2;
    m.getHandles(this.selected).forEach((hd: Handle) => {
      const p = hd.draggablePoint(m);
      c.save();
      c.translate(this.viewW * p.x, this.viewH * p.y);
      c.rotate((hd.getAngle() + 90) * Math.PI / 180);
      c.fillStyle = this.colors.tertiary;
      c.beginPath();
      c.moveTo(-w / 2 + h / 2, -h / 2);
      c.lineTo(w / 2 - h / 2, -h / 2);
      c.arc(w / 2 - h / 2, 0, h / 2, -Math.PI / 2, Math.PI / 2);
      c.lineTo(-w / 2 + h / 2, h / 2);
      c.arc(-w / 2 + h / 2, 0, h / 2, Math.PI / 2, Math.PI * 1.5);
      c.closePath();
      c.fill();
      // outline_drag_handle_24 inset by 20 %: two bars
      const s = w * 0.6 / 24;
      c.fillStyle = this.colors.onTertiary;
      c.fillRect(-8 * s, -3 * s, 16 * s, 2 * s);
      c.fillRect(-8 * s, 1 * s, 16 * s, 2 * s);
      c.restore();
    });
  }

  // ------------------------------------------------------------------------------------- touch

  hitFrame(x: number, y: number, exclude: number = -1): number {
    for (let i = this.frames.length - 1; i >= 0; i--) {
      if (i !== exclude && this.frames[i].contains(x - this.lefts[i], y - this.tops[i])) {
        return i;
      }
    }
    return -1;
  }

  cancelLongPress(): void {
    if (this.longTimer >= 0) {
      clearTimeout(this.longTimer);
      this.longTimer = -1;
    }
  }

  points(e: TouchEvent): TouchPoint[] {
    const res: TouchPoint[] = [];
    this.active.forEach((a: TouchPoint) => {
      const t = e.touches.find((o: TouchObject) => o.id === a.id);
      const p = new TouchPoint();
      p.id = a.id;
      p.x = t !== undefined ? vp2px(t.x) : a.x;
      p.y = t !== undefined ? vp2px(t.y) : a.y;
      a.x = p.x;
      a.y = p.y;
      res.push(p);
    });
    return res;
  }

  onSingleTap(i: number): void {
    const index = this.frames[i].item.index;
    if (this.selected === index) {
      this.clearSelection();
    } else {
      this.tapIndex = index;
      this.showItemMenu = true;
      this.selected = index;
      this.redraw();
    }
  }

  clearSelection(): void {
    this.selected = -1;
    this.activeHandle = undefined;
    this.showItemMenu = false;
    this.redraw();
  }

  handleTouch(e: TouchEvent): void {
    if (this.lefts.length !== this.frames.length || this.frames.length === 0) {
      return;
    }
    const ch = e.changedTouches.length > 0 ? e.changedTouches[0] : e.touches[0];
    if (ch === undefined) {
      return;
    }
    if (e.type === TouchType.Down) {
      // every finger that went down (two at once arrive in one event)
      const downs: TouchObject[] = e.changedTouches.length > 0 ? e.changedTouches.slice() : [ch];
      e.touches.forEach((t: TouchObject) => {
        if (downs.find((d: TouchObject) => d.id === t.id) === undefined &&
          this.active.find((a: TouchPoint) => a.id === t.id) === undefined) {
          downs.push(t);
        }
      });
      downs.forEach((d: TouchObject) => this.fingerDown(d));
      return;
    }
    this.fingerEvent(e, ch);
  }

  fingerDown(ch: TouchObject): void {
    {
      if (this.active.find((a: TouchPoint) => a.id === ch.id) !== undefined) {
        return;
      }
      const tp = new TouchPoint();
      tp.id = ch.id;
      tp.x = vp2px(ch.x);
      tp.y = vp2px(ch.y);
      this.active = this.active.concat([tp]);
      if (this.active.length === 1) {
        this.pointerDownFirst(tp.x, tp.y);
      } else if (this.active.length === 2 && this.mode === 1 && this.target >= 0) {
        this.cancelLongPress();
        this.multi = true;
        const f = this.frames[this.target];
        const l = this.lefts[this.target];
        const t = this.tops[this.target];
        const a = this.active[0];
        const b = this.active[1];
        f.pointerDown(a.x - l, a.y - t, b.x - l, b.y - t);
      }
    }
  }

  fingerEvent(e: TouchEvent, ch: TouchObject): void {
    if (e.type === TouchType.Move) {
      const pts = this.points(e);
      if (pts.length === 0) {
        return;
      }
      const p0 = pts[0];
      if (Math.hypot(p0.x - this.downX, p0.y - this.downY) > vp2px(TOUCH_SLOP_VP)) {
        if (!this.moved) {
          this.moved = true;
          if (this.mode !== 3) {
            this.cancelLongPress();
          }
        }
      }
      if (this.mode === 2 && this.activeHandle !== undefined && this.layout?.paramsManager !== undefined) {
        const nx = Math.min(1, Math.max(0, p0.x / this.viewW));
        const ny = Math.min(1, Math.max(0, p0.y / this.viewH));
        if (this.activeHandle.tryDrag(new Pt(nx, ny), this.layout.paramsManager) !== undefined) {
          this.registerChanges();
          this.redraw();
        }
      } else if (this.mode === 1 && this.target >= 0) {
        const l = this.lefts[this.target];
        const t = this.tops[this.target];
        this.frames[this.target].move(pts.map((p: TouchPoint) => p.x - l), pts.map((p: TouchPoint) => p.y - t),
          !this.params.disableRotation);
        this.redraw();
      } else if (this.mode === 3) {
        this.dragX = p0.x;
        this.dragY = p0.y;
        this.redraw();
      }
      return;
    }
    if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      const wasCount = this.active.length;
      const up = this.active.find((a: TouchPoint) => a.id === ch.id);
      this.active = this.active.filter((a: TouchPoint) => a.id !== ch.id &&
        e.changedTouches.find((c: TouchObject) => c.id === a.id) === undefined);
      if (e.type === TouchType.Cancel) {
        this.active = [];
      }
      if (this.active.length > 0) {
        // ACTION_POINTER_UP: the gesture stops until every finger is up
        if (wasCount >= 2 && this.mode === 1 && this.target >= 0) {
          this.frames[this.target].pointerUp();
        }
        return;
      }
      this.cancelLongPress();
      const ux = up !== undefined ? vp2px(ch.x) : this.downX;
      const uy = up !== undefined ? vp2px(ch.y) : this.downY;
      if (this.mode === 1 && this.target >= 0) {
        this.frames[this.target].up(this.params.enableSnapToBorders);
        if (!this.moved && !this.multi && Date.now() - this.downTime < LONG_PRESS_MS && e.type === TouchType.Up) {
          this.onSingleTap(this.target);
        }
        this.registerChanges();
      } else if (this.mode === 3 && this.target >= 0) {
        const dropOn = this.hitFrame(ux, uy, this.target);
        if (dropOn >= 0 && e.type === TouchType.Up) {
          this.swap(this.target, dropOn);
        }
      }
      this.mode = 0;
      this.target = -1;
      this.activeHandle = undefined;
      this.redraw();
    }
  }

  pointerDownFirst(x: number, y: number): void {
    this.downX = x;
    this.downY = y;
    this.downTime = Date.now();
    this.moved = false;
    this.multi = false;
    this.mode = 0;
    this.target = -1;
    const m = this.layout?.paramsManager;
    if (this.selected >= 0 && m !== undefined) {
      const r = vp2px(HANDLE_VP) / 2;
      this.activeHandle = m.getHandles(this.selected).find((hd: Handle) => {
        const p = hd.draggablePoint(m);
        const dx = x - this.viewW * p.x;
        const dy = y - this.viewH * p.y;
        return dx * dx + dy * dy <= r * r;
      });
      if (this.activeHandle !== undefined) {
        this.mode = 2;
        return;
      }
    }
    const i = this.hitFrame(x, y);
    if (i < 0) {
      return;
    }
    this.target = i;
    this.mode = 1;
    if (this.frames[i].image !== undefined) {
      this.frames[i].touchDown(x - this.lefts[i], y - this.tops[i]);
    }
    // onLongClickImage: drag and drop onto another frame swaps the pictures
    if (this.frames.length > 1) {
      this.longTimer = setTimeout(() => {
        this.longTimer = -1;
        if (this.mode === 1 && !this.moved && !this.multi && this.target >= 0) {
          this.frames[this.target].up(false);
          this.mode = 3;
          this.dragX = this.downX;
          this.dragY = this.downY;
          this.redraw();
        }
      }, LONG_PRESS_MS);
    }
  }

  // FrameImageView.swapImage
  swap(a: number, b: number): void {
    const fa = this.frames[a];
    const fb = this.frames[b];
    if (fa.image === undefined || fb.image === undefined || this.frameUris[a] === this.frameUris[b]) {
      return;
    }
    const pa = fa.image;
    const ua = this.frameUris[a];
    fa.setImage(fb.image);
    fb.setImage(pa);
    this.frameUris[a] = this.frameUris[b];
    this.frameUris[b] = ua;
    this.registerChanges();
  }

  // ------------------------------------------------------------------------------------- actions

  updateParams(change: (p: CollageParams) => void): void {
    const p = this.params.copy();
    change(p);
    const spaceChanged = p.spacing !== this.params.spacing || p.cornerRadius !== this.params.cornerRadius;
    const snapOn = p.enableSnapToBorders && !this.params.enableSnapToBorders;
    this.params = p;
    appSettings.put(K_PARAMS, p.toJson());
    if (spaceChanged) {
      this.frames.forEach((f: FrameItem) => f.setSpace(p.spacing, p.cornerRadius));
    }
    if (snapOn) {
      this.frames.forEach((f: FrameItem) => f.snapToBorders());
    }
    this.registerChanges();
    this.redraw();
  }

  setBackgroundColor(c: number): void {
    this.bg = c >>> 0;
    if (((this.bg >>> 24) & 0xff) !== 0xff && ALPHA_EXT.indexOf(this.format.ext) < 0) {
      this.format = FORMATS[1];
    }
    this.registerChanges();
    this.redraw();
  }

  formats(): ImageFormatInfo[] {
    return ((this.bg >>> 24) & 0xff) !== 0xff ? FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0) :
      FORMATS;
  }

  reset(): void {
    this.isLoading = true;
    this.rebuild();
  }

  async pickInto(index: number): Promise<void> {
    const l = await pickImages(1);
    if (l.length === 0) {
      return;
    }
    if (index < 0) {
      // addImage
      if (this.list.length < MAX_IMAGE_COUNT) {
        this.changeList(this.list.concat([l[0]]));
      }
    } else if (index < this.list.length) {
      // replaceImageAt
      const n = this.list.slice();
      n[index] = l[0];
      this.list = n;
      this.onUrisChanged(n);
      this.registerChanges();
      this.updateImages();
    }
  }

  removeAt(index: number): void {
    if (index < 0 || index >= this.list.length) {
      return;
    }
    this.changeList(this.list.filter((_u: string, i: number) => i !== index));
  }

  async output(): Promise<image.PixelMap> {
    return renderCollage(this.frames, this.lefts, this.tops, this.viewW, this.viewH, this.params.outputScaleRatio,
      this.bg);
  }

  outName(pm: image.PixelMap): string {
    const s = pm.getImageInfoSync().size;
    return constructImageFilename(SaveTarget.of('', s.width, s.height, this.format.ext));
  }

  async save(): Promise<void> {
    if (this.frames.length === 0) {
      return;
    }
    this.progress = new SaveProgress();
    this.busy = true;
    try {
      const pm = await this.output();
      const name = this.outName(pm);
      const n = await saveManyWithProgress(this.ctx(), [name],
        () => encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100), this.progress);
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      if (!this.progress.cancelled) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    }
    this.busy = false;
  }

  async cacheCurrent(): Promise<string[]> {
    this.busy = true;
    try {
      const pm = await this.output();
      const data = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100);
      return [writeCache(this.ctx(), this.outName(pm), data)];
    } finally {
      this.busy = false;
    }
  }

  async share(): Promise<void> {
    try {
      const uris = await this.cacheCurrent();
      if (!this.progress.cancelled) {
        await shareUris(this.ctx(), uris, this.format.mime);
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async copy(): Promise<void> {
    try {
      this.busy = true;
      const pm = await this.output();
      this.busy = false;
      await copyImageToClipboard(pm);
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
      this.busy = false;
    }
  }

  // ------------------------------------------------------------------------------------- UI

  @Builder
  TopIcon(icon: string, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  TopBar() {
    Row() {
      this.TopIcon('Rounded.ArrowBack', tr('exit'), () => AppNav.back())
      Text(tr('collage_maker'))
        .fontSize(22)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 8 })
        .maxLines(1)
      this.TopIcon('Rounded.ImageReset', tr('reset_image'), () => {
        this.showReset = true;
      })
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  MenuButton(icon: string, label: string, enabled: boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .enabled(enabled)
    .opacity(enabled ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  Main() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Stack() {
          TransparencyChecker()
          Canvas(this.ctx2d)
            .width(px2vp(this.viewW))
            .height(px2vp(this.viewH))
            .onReady(() => this.redraw())
            .onTouch((e: TouchEvent) => this.handleTouch(e))
          if (this.isLoading) {
            LoadingProgress().width(56).height(56).color(this.colors.primary)
          }
        }
        .width(px2vp(this.viewW))
        .height(px2vp(this.viewH))
        .borderRadius(4)
        .clip(true)
        .visibility(this.typeName.length > 0 ? Visibility.Visible : Visibility.Hidden)
      }
      .padding(4)
      .borderRadius(8)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
      .position({ x: '50%', y: (this.areaH - this.infoHeight - 20) / 2 })
      .markAnchor({ x: '50%', y: '50%' })

      // InfoContainer(collages_info)
      Row() {
        AppIcon({ name: 'Outlined.Info', color: hexAlpha(this.colors.onSecondaryContainer, 0.5) })
          .margin({ right: 8 })
        Text(tr('collages_info'))
          .fontSize(12)
          .lineHeight(14)
          .fontWeight(FontWeight.Medium)
          .textAlign(TextAlign.Center)
          .fontColor(hexAlpha(this.colors.onSecondaryContainer, 0.5))
          .layoutWeight(1)
      }
      .width('100%')
      .padding(12)
      .borderRadius(16)
      .backgroundColor(this.colors.surfaceContainerLow)
      .onAreaChange((_o: Area, n: Area) => {
        const h = Number(n.height);
        if (h !== this.infoHeight) {
          this.infoHeight = h;
          this.computeView();
        }
      })

      if (this.showItemMenu) {
        Row({ space: 2 }) {
          this.MenuButton('Rounded.SwapHoriz', 'Swap', this.tapIndex >= 0, () => {
            const i = this.tapIndex;
            this.clearSelection();
            this.pickInto(i);
          })
          this.MenuButton('Rounded.Add', 'Add', true, () => {
            this.clearSelection();
            this.pickInto(-1);
          })
          this.MenuButton('Rounded.Delete', 'Delete', this.tapIndex >= 0, () => {
            const i = this.tapIndex;
            this.clearSelection();
            this.removeAt(i);
          })
        }
        .borderRadius(20)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerHigh)
        .margin({ bottom: this.infoHeight + 12 })
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
    }
    .width('100%')
    .height('100%')
    .padding(20)
    .onAreaChange((_o: Area, n: Area) => {
      const w = Number(n.width) - 40;
      const h = Number(n.height) - 40;
      if (w !== this.areaW || h !== this.areaH) {
        this.areaW = w;
        this.areaH = h;
        this.computeView();
      }
    })
  }

  @Builder
  Buttons() {
    Row() {
      this.TopIcon('Rounded.Tune', tr('properties'), () => {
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
      Blank()
      Row() {
        AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
      }
      .width(42)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(Sh.sRadius(Sh.corner(16)))
      .backgroundColor(Sh.sBg(this.colors.tertiaryContainer))
      .drawModifier(Sh.shaped(Sh.corner(16), this.colors.tertiaryContainer, undefined, fabShadow()))
      .shadow(Sh.sShadow(fabShadow()))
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

  @Builder
  TypeSelection() {
    Column() {
      if (this.list.length > 1) {
        Text(tr('collage_type'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ top: 16 })
      }
      if (this.available.length > 1) {
        List({ space: 8 }) {
          ForEach(this.available, (name: string) => {
            ListItem() {
              Column() {
                Image($rawfile(`collage/frame/${name}.webp`))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Fill)
                  .colorFilter(tintFilter(this.colors.secondary))
                  .borderRadius(4)
              }
              .width(68)
              .height(68)
              .padding(8)
              .borderRadius(12)
              .border(containerBorder(this.colors))
              .backgroundColor(name === this.typeName ? this.colors.secondaryContainer :
                this.colors.surfaceContainerLowest)
              .animation({ duration: motion(200) })
              .onClick(() => {
                if (name !== this.typeName) {
                  this.isLoading = true;
                  this.setCollageType(name);
                }
              })
            }
          }, (name: string) => name)
        }
        .listDirection(Axis.Horizontal)
        .width('100%')
        .height(100)
        .contentStartOffset(16)
        .contentEndOffset(16)
        .scrollBar(BarState.Off)
        .alignListItem(ListItemAlign.Center)
        .fadingEdge(true)
      }
    }
    .width('100%')
    .borderRadius(this.list.length > 1 ? 24 : 0)
    .border(this.list.length > 1 ? containerBorder(this.colors) : { width: 0 })
    .backgroundColor(this.list.length > 1 ? sheetContentColor(this.colors) : Color.Transparent)
  }

  @Builder
  Slider(title: string, icon: string, value: () => number, min: number, max: number,
    apply: (p: CollageParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      decimals: 2,
      containerColor: sheetContentColor(this.colors),
      radius: R24,
      onValue: (v: number) => {
        const r = Math.round(v * 100) / 100;
        this.updateParams((p: CollageParams) => apply(p, r));
      }
    })
  }

  @Builder
  SwitchRow(icon: string, title: string, subtitle: string, checked: () => boolean, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: checked(), interactive: true, onChange: () => action() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
    .onClick(action)
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.TypeSelection()
      ColorRowSelector({
        value: this.bg,
        title: tr('background_color'),
        icon: 'Outlined.BackgroundColor',
        onChange: (c: number) => this.setBackgroundColor(c)
      })
        .padding({ bottom: 12 })
        .borderRadius(24)
        .border(containerBorder(this.colors))
        .backgroundColor(sheetContentColor(this.colors))
      AspectRatioSelector({
        selected: this.aspect,
        unselectedCardColor: this.colors.surfaceContainerLowest,
        containerColor: sheetContentColor(this.colors),
        excludedKinds: [AR_ORIGINAL],
        onChange: (a: AspectRatioItem) => {
          this.aspect = a;
          this.computeView();
        }
      })
      this.Slider(tr('spacing'), 'Rounded.FormatLineSpacing', () => this.params.spacing, 0, 50,
        (p: CollageParams, v: number) => {
          p.spacing = v;
        })
      this.Slider(tr('corners'), 'Rounded.RoundedCorner', () => this.params.cornerRadius, 0, 50,
        (p: CollageParams, v: number) => {
          p.cornerRadius = v;
        })
      this.Slider(tr('output_image_scale'), 'Outlined.PhotoSizeSelectSmall', () => this.params.outputScaleRatio, 0.5,
        4, (p: CollageParams, v: number) => {
          p.outputScaleRatio = v;
        })
      this.SwitchRow('Outlined.SwipeVertical', tr('disable_rotation'), tr('disable_rotation_sub'),
        () => this.params.disableRotation, () => this.updateParams((p: CollageParams) => {
          p.disableRotation = !p.disableRotation;
        }))
      this.SwitchRow('Rounded.PinEnd', tr('enable_snapping_to_borders'), tr('enable_snapping_to_borders_sub'),
        () => this.params.enableSnapToBorders, () => this.updateParams((p: CollageParams) => {
          p.enableSnapToBorders = !p.enableSnapToBorders;
        }))
      if (this.format.canChangeQuality) {
        QualitySelector({
          value: this.quality,
          onValueChange: (v: number) => {
            this.quality = v;
            this.registerChanges();
          }
        })
      }
      FormatSelector({
        formats: this.formats(),
        selected: this.format,
        bordered: true,
        cardColor: sheetContentColor(this.colors),
        onSelect: (f: ImageFormatInfo) => {
          this.format = f;
          this.registerChanges();
        }
      })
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
            this.reset();
          },
          onDismiss: () => {
            this.showReset = false;
          }
        })
      }
      if (this.busy) {
        SavingOverlay({
          done: 0,
          total: 0,
          onCancel: () => {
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
