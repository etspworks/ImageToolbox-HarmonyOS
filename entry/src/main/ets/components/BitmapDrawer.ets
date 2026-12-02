// Port of feature/draw BitmapDrawer (+ BitmapDrawerPreview, pointerDrawObserver / pointerDrawHandler,
// DrawPathEffectPreview, LineAngleIndicator): the picture with the drawing layer, drawn with the system drawing API
// through a DrawModifier; one finger draws, two fingers (or one in pan mode) zoom and move; the magnifier and the
// helper grid; the effects of path-effect / spot-heal / warp paths are computed in the background.
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { TransparencyChecker } from './Checker';
import {
  DM_IMAGE, DM_PEN, DM_SPOT_HEAL, DM_TEXT, DM_WARP, DrawLineStyle, DrawMode, DrawPathMode, LS_NONE, PathPaint,
  PM_DOUBLE_LINE_POINTING_ARROW, PM_DOUBLE_POINTING_ARROW, PM_FLOOD_FILL, PM_FREE, PM_LASSO, PM_LINE,
  PM_LINE_POINTING_ARROW, PM_OUTLINED_OVAL, PM_OUTLINED_POLYGON, PM_OUTLINED_RECT, PM_OUTLINED_STAR,
  PM_OUTLINED_TRIANGLE, PM_OVAL, PM_POINTING_ARROW, PM_POLYGON, PM_RECT, PM_SPRAY, PM_STAR, PM_TRIANGLE, ptToPx
} from '../common/draw/DrawTypes';
import {
  c2d, composite, computeEffect, drawArrowsIfNeeded, drawEffectLive, drawPathPaint, DrawResources, drawSpotHealLive,
  drawStyledPath, drawErasePath, effectKey, eraseComposite, eraseShader, floodFillPath, linePath, needsEffect, newPixelMap, ovalPath, pathEffectImage, pathEnd,
  polygonPath, Pt2, readBgra, rectPath, sprayPath, starPath, trianglePath, WarpEngine
} from '../common/draw/DrawEngine';

// HelperGridParams (ObjectSaver "fast_HelperGridParams")
@ObservedV2
export class HelperGrid {
  @Trace color: number = 0x80000000;
  @Trace cellWidth: number = 20;
  @Trace cellHeight: number = 20;
  @Trace linesWidth: number = 0;
  @Trace enabled: boolean = false;
  @Trace withPrimaryLines: boolean = false;
}

class SceneModifier extends DrawModifier {
  painter: (ctx: DrawContext) => void = () => {
  };

  drawFront(ctx: DrawContext): void {
    this.painter(ctx);
  }
}

const MAX_ZOOM = 30;

@ComponentV2
export struct BitmapDrawer {
  // the picture (undefined: a blank canvas of imageW x imageH filled with the background colour)
  @Param picture: image.PixelMap | undefined = undefined;
  @Param imageW: number = 1;
  @Param imageH: number = 1;
  // the full image width, for the values of a custom filter brush
  @Param fullW: number = 1;
  @Param paths: PathPaint[] = [];
  @Param strokeWidth: number = 20;
  @Param brushSoftness: number = 0;
  @Param drawColor: number = 0xFF000000;
  @Param isEraserOn: boolean = false;
  @Param drawMode: DrawMode = new DrawMode(DM_PEN);
  @Param pathMode: DrawPathMode = new DrawPathMode(PM_FREE);
  @Param lineStyle: DrawLineStyle = new DrawLineStyle(LS_NONE);
  @Param bgColor: number = 0;
  @Param panEnabled: boolean = false;
  @Param grid: HelperGrid = new HelperGrid();
  @Param showLineAngle: boolean = false;
  // BitmapEraser: paths clear the picture, or (recoveryOn) paint the original (shaderPicture) back; the original
  // is shown under the canvas at originalAlpha
  @Param eraseMode: boolean = false;
  @Param recoveryOn: boolean = false;
  @Param shaderPicture: image.PixelMap | undefined = undefined;
  @Param originalAlpha: number = 0;
  @Event onAddPath: (pp: PathPaint) => void = () => {
  };
  // spot heal running: progress 0..1, -1 when done
  @Event onHealProgress: (p: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  @Local zoom: number = 1;
  @Local offX: number = 0;
  @Local offY: number = 0;
  // live gesture state for the overlays (line angle, magnifier), in canvas px
  @Local downX: number = -1;
  @Local downY: number = -1;
  @Local curX: number = -1;
  @Local curY: number = -1;
  @Local touchX: number = 0;
  @Local touchY: number = 0;
  @Local ready: boolean = false;
  @Local locked: boolean = false;
  private modifier: SceneModifier = new SceneModifier();
  private magModifier: SceneModifier = new SceneModifier();
  private res: DrawResources = new DrawResources();
  private base: image.PixelMap | undefined = undefined;
  private cw: number = 0;
  private ch: number = 0;
  private drawPath: drawing.Path = new drawing.Path();
  private pwt: drawing.Path = new drawing.Path();
  private prev: Pt2 | undefined = undefined;
  private down: Pt2 | undefined = undefined;
  private cur: Pt2 | undefined = undefined;
  private drawing: boolean = false;
  // the committed effect path whose live path stays until its effect is ready
  private pendingId: number = -1;
  private liveEffect: image.PixelMap | undefined = undefined;
  private warpEngine: WarpEngine | undefined = undefined;
  private warpPm: image.PixelMap | undefined = undefined;
  private warpStrokes: number[] = [];
  private effectGen: number = 0;
  private knownIds: number[] = [];
  private healTimer: number = -1;
  private healProgress: number = 0;
  // pointers / zoom gestures
  private pointers: Map<number, number[]> = new Map();
  private pinchD0: number = 0;
  private pinchZ0: number = 1;
  private pinchM0: number[] = [0, 0];
  private pinchO0: number[] = [0, 0];
  private panLast: number[] = [];
  private lastTap: number = 0;
  private eraseFx: drawing.ShaderEffect | null = null;

  aboutToAppear(): void {
    this.modifier.painter = (ctx: DrawContext) => this.paint(ctx.canvas);
    this.magModifier.painter = (ctx: DrawContext) => this.paintMagnifier(ctx);
    this.res.onChange = () => this.invalidate();
  }

  aboutToDisappear(): void {
    clearInterval(this.healTimer);
    this.effectGen++;
  }

  invalidate(): void {
    this.modifier.invalidate();
    this.magModifier.invalidate();
  }

  // ------------------------------------------------------------------ layout

  // the canvas size in vp (aspectRatio inside the box with 16 dp padding)
  fitW(): number {
    const bw = Math.max(1, this.boxW - 32);
    const bh = Math.max(1, this.boxH - 32);
    const ar = this.imageW / Math.max(1, this.imageH);
    return bw / bh > ar ? bh * ar : bw;
  }

  fitH(): number {
    return this.fitW() * this.imageH / Math.max(1, this.imageW);
  }

  @Monitor('picture', 'imageW', 'imageH', 'bgColor')
  onPicture(): void {
    this.rebuildBase(true);
  }

  @Monitor('paths')
  onPaths(): void {
    this.invalidate();
    this.syncEffects();
  }

  @Monitor('drawMode', 'isEraserOn')
  onMode(): void {
    if (!(this.drawMode.kind === DM_WARP && !this.isEraserOn)) {
      this.locked = false;
    }
    this.prepareLive();
    this.invalidate();
  }

  @Monitor('shaderPicture')
  onShaderPicture(): void {
    this.rebuildShader();
    this.invalidate();
  }

  rebuildShader(): void {
    this.eraseFx = this.eraseMode ? eraseShader(this.shaderPicture ?? this.picture, this.cw, this.ch) : null;
  }

  // the erase flag stored in a new path: the recovery flag in erase mode
  pathErasing(): boolean {
    return this.eraseMode ? this.recoveryOn : this.isEraserOn;
  }

  @Monitor('pathMode', 'strokeWidth', 'drawColor', 'brushSoftness', 'lineStyle', 'grid.enabled', 'grid.color',
    'recoveryOn', 'originalAlpha',
    'grid.cellWidth', 'grid.cellHeight', 'grid.linesWidth', 'grid.withPrimaryLines')
  onLook(): void {
    this.invalidate();
  }

  async rebuildBase(clearEffects: boolean): Promise<void> {
    const w = Math.max(1, Math.round(vp2px(this.fitW())));
    const h = Math.max(1, Math.round(vp2px(this.fitH())));
    if (this.boxW <= 0) {
      return;
    }
    this.cw = w;
    this.ch = h;
    const pm = await newPixelMap(w, h);
    const canvas = new drawing.Canvas(pm);
    if (this.picture) {
      canvas.drawImageRect(this.picture, { left: 0, top: 0, right: w, bottom: h },
        new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    }
    // the picture with the background colour drawn over it (blank in background mode)
    if (((this.bgColor >>> 24) & 255) > 0) {
      canvas.drawColor(c2d(this.bgColor));
    }
    if (w !== this.cw || h !== this.ch) {
      pm.release();
      return;
    }
    this.base = pm;
    this.rebuildShader();
    if (clearEffects) {
      this.res.effects.forEach((p: image.PixelMap) => p.release());
      this.res.effects.clear();
      this.knownIds = [];
    }
    this.ready = true;
    this.syncEffects();
    this.invalidate();
  }

  // ------------------------------------------------------------------ effects

  isEffectMode(): boolean {
    return !this.isEraserOn && (this.drawMode.isPathEffect() || this.drawMode.kind === DM_SPOT_HEAL ||
      this.drawMode.kind === DM_WARP);
  }

  async syncEffects(): Promise<void> {
    hilog.warn(0x0000, 'BitmapDrawer', 'sync paths=%{public}d base=%{public}s', this.paths.length,
      `${this.base !== undefined}`);
    if (!this.base) {
      return;
    }
    const gen = ++this.effectGen;
    const paths = this.paths;
    // effects of paths after the first one that changed are stale (their source changed)
    let same = 0;
    while (same < paths.length && same < this.knownIds.length && paths[same].id === this.knownIds[same]) {
      same++;
    }
    const stale: number[] = this.knownIds.slice(same);
    if (stale.length > 0) {
      const keys: string[] = [];
      this.res.effects.forEach((_v: image.PixelMap, k: string) => {
        const id = parseInt(k.split('@')[0]);
        if (stale.indexOf(id) >= 0 || paths.findIndex((p: PathPaint) => p.id === id) < 0) {
          keys.push(k);
        }
      });
      keys.forEach((k: string) => {
        this.res.effects.get(k)?.release();
        this.res.effects.delete(k);
      });
    }
    this.knownIds = paths.map((p: PathPaint) => p.id);
    const w = this.cw;
    const h = this.ch;
    for (let i = 0; i < paths.length; i++) {
      const pp = paths[i];
      if (!needsEffect(pp) || this.res.effects.has(effectKey(pp, w, h))) {
        continue;
      }
      const heal = pp.drawMode.kind === DM_SPOT_HEAL;
      if (heal) {
        this.startHealProgress();
      }
      let pm: image.PixelMap | undefined = undefined;
      try {
        pm = await computeEffect(this.base, this.bgColor, paths, i, w, h, this.res, w / Math.max(1, this.fullW));
      } catch (e) {
        hilog.warn(0x0000, 'BitmapDrawer', 'effect failed %{public}s %{public}s', (e as Error).message,
          JSON.stringify(e));
        pm = undefined;
      }
      hilog.warn(0x0000, 'BitmapDrawer', 'effect %{public}d ready=%{public}s', i, `${pm !== undefined}`);
      if (heal) {
        this.stopHealProgress();
      }
      if (gen !== this.effectGen || w !== this.cw || h !== this.ch) {
        pm?.release();
        return;
      }
      if (pm) {
        this.res.effects.set(effectKey(pp, w, h), pm);
      }
      if (pp.id === this.pendingId) {
        this.pendingId = -1;
        this.drawPath = new drawing.Path();
        this.warpStrokes = [];
        this.locked = false;
      }
      this.invalidate();
    }
    if (gen === this.effectGen) {
      this.prepareLive();
    }
  }

  startHealProgress(): void {
    this.healProgress = 0;
    this.onHealProgress(0);
    clearInterval(this.healTimer);
    let tick = 0;
    this.healTimer = setInterval(() => {
      tick++;
      if (this.healProgress < 0.5) {
        this.healProgress += 0.01;
      } else if (this.healProgress < 0.75) {
        this.healProgress += 0.0025;
      } else if (this.healProgress < 1 && tick % 5 === 0) {
        this.healProgress += 0.0025;
      }
      this.onHealProgress(Math.min(1, this.healProgress));
    }, 100);
  }

  stopHealProgress(): void {
    clearInterval(this.healTimer);
    this.healTimer = -1;
    this.onHealProgress(-1);
  }

  // the filtered picture of a path-effect brush / the warp engine on the current output
  async prepareLive(): Promise<void> {
    if (!this.base) {
      return;
    }
    const gen = this.effectGen;
    const w = this.cw;
    const h = this.ch;
    if (this.isEffectMode() && (this.drawMode.isPathEffect() || this.drawMode.kind === DM_WARP)) {
      const src = await composite(this.base, this.bgColor, this.paths, this.paths.length, w, h, this.res);
      if (gen !== this.effectGen || w !== this.cw) {
        src.release();
        return;
      }
      if (this.drawMode.kind === DM_WARP) {
        this.warpEngine = new WarpEngine(readBgra(src), w, h);
        this.warpPm?.release();
        this.warpPm = src;
      } else {
        try {
          const eff = await pathEffectImage(src, this.drawMode, w, h, w / Math.max(1, this.fullW));
          if (eff !== src) {
            src.release();
          }
          this.liveEffect?.release();
          this.liveEffect = eff;
        } catch (e) {
          hilog.warn(0x0000, 'BitmapDrawer', 'live effect failed %{public}s', (e as Error).message);
          src.release();
        }
      }
      this.invalidate();
    } else {
      this.warpEngine = undefined;
    }
  }

  // ------------------------------------------------------------------ painting

  livePaint(): PathPaint {
    return new PathPaint(this.drawPath, this.strokeWidth, this.brushSoftness, this.drawColor, this.pathErasing(),
      this.drawMode, this.cw, this.ch, this.pathMode, this.lineStyle);
  }

  // BitmapEraser: the original at originalAlpha behind, the picture with the erase paths over it
  paintEraseScene(canvas: drawing.Canvas, w: number, h: number): void {
    const orig = this.shaderPicture ?? this.picture;
    if (this.originalAlpha > 0 && orig) {
      const b = new drawing.Brush();
      b.setAlpha(Math.round(Math.max(0, Math.min(1, this.originalAlpha)) * 255));
      canvas.saveLayer(null, b);
      canvas.drawImageRect(orig, { left: 0, top: 0, right: w, bottom: h },
        new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
      canvas.restore();
    }
    canvas.saveLayer(null, null);
    canvas.drawImage(this.base!, 0, 0);
    for (const pp of this.paths) {
      drawErasePath(canvas, pp, pp.scaledPath(w, h), w, h, this.eraseFx);
    }
    if (!this.drawPath.isEmpty()) {
      drawErasePath(canvas, this.livePaint(), this.drawPath, w, h, this.eraseFx);
    }
    canvas.restore();
    this.paintGrid(canvas, w, h);
  }

  paintScene(canvas: drawing.Canvas): void {
    const w = this.cw;
    const h = this.ch;
    if (!this.base || w <= 0) {
      return;
    }
    if (this.eraseMode) {
      this.paintEraseScene(canvas, w, h);
      return;
    }
    const warpLive = this.drawMode.kind === DM_WARP && !this.isEraserOn && this.warpPm !== undefined &&
      this.warpStrokes.length > 0;
    if (warpLive) {
      canvas.drawImage(this.warpPm!, 0, 0);
    } else {
      canvas.drawImage(this.base, 0, 0);
      canvas.saveLayer(null, null);
      if (((this.bgColor >>> 24) & 255) > 0) {
        canvas.drawColor(c2d(this.bgColor));
      }
      for (const pp of this.paths) {
        drawPathPaint(canvas, pp, w, h, this.res);
      }
      const live = this.livePaint();
      if (!this.isEffectMode() && !this.drawPath.isEmpty()) {
        if (this.drawMode.kind === DM_TEXT && !this.isEraserOn && !this.drawMode.isRepeated &&
          this.drawPath.getLength(false) < 10) {
          // drawn once the finger moved 10 px away
        } else {
          drawStyledPath(canvas, live, this.drawPath, w, h, this.res);
        }
      }
      canvas.restore();
      if (this.isEffectMode() && !this.drawPath.isEmpty()) {
        if (this.drawMode.isPathEffect() && this.liveEffect) {
          drawEffectLive(canvas, live, this.drawPath, w, h, this.liveEffect);
        } else if (this.drawMode.kind === DM_SPOT_HEAL) {
          drawSpotHealLive(canvas, live, this.drawPath, w, h);
        }
      }
    }
    this.paintGrid(canvas, w, h);
  }

  paint(canvas: drawing.Canvas): void {
    try {
      this.paintScene(canvas);
    } catch (e) {
      hilog.warn(0x0000, 'BitmapDrawer', 'paint failed %{public}s', (e as Error).message);
    }
  }

  // drawHelperGrid
  paintGrid(canvas: drawing.Canvas, w: number, h: number): void {
    const g = this.grid;
    if (!g.enabled) {
      return;
    }
    const cw = Math.max(1, ptToPx(g.cellWidth, w, h));
    const ch = Math.max(1, ptToPx(g.cellHeight, w, h));
    const lw = ptToPx(g.linesWidth, w, h);
    const hs = Math.floor(w / cw);
    const vs = Math.floor(h / ch);
    const pen = new drawing.Pen();
    pen.setAntiAlias(true);
    pen.setColor(c2d(g.color));
    for (let x = 0; x <= hs; x++) {
      pen.setStrokeWidth(x % 5 === 0 && x !== 0 && g.withPrimaryLines ? (lw === 0 ? 2 : lw * 2) : lw);
      canvas.attachPen(pen);
      canvas.drawLine(x * cw, 0, x * cw, h);
      canvas.detachPen();
    }
    for (let y = 0; y <= vs; y++) {
      pen.setStrokeWidth(y % 5 === 0 && y !== 0 && g.withPrimaryLines ? (lw === 0 ? 2 : lw * 2) : lw);
      canvas.attachPen(pen);
      canvas.drawLine(0, y * ch, w, y * ch);
      canvas.detachPen();
    }
  }

  // Modifier.magnifier: a 100 dp circle 100 dp above the finger, zoom 1.25
  paintMagnifier(ctx: DrawContext): void {
    if (this.curX < 0) {
      return;
    }
    const canvas = ctx.canvas;
    const size = vp2px(100);
    const clip = new drawing.Path();
    clip.addCircle(size / 2, size / 2, size / 2);
    canvas.save();
    canvas.clipPath(clip, drawing.ClipOp.INTERSECT, true);
    canvas.drawColor(c2d(0xFFFFFFFF));
    const z = 1.25 * this.zoom;
    canvas.translate(size / 2, size / 2);
    canvas.scale(z, z);
    canvas.translate(-this.curX, -this.curY);
    this.paintScene(canvas);
    canvas.restore();
  }

  // ------------------------------------------------------------------ gestures

  // a point of the outer box (vp) in canvas px
  toCanvas(x: number, y: number): Pt2 {
    const lx = (x - this.boxW / 2 - this.offX) / this.zoom + this.fitW() / 2;
    const ly = (y - this.boxH / 2 - this.offY) / this.zoom + this.fitH() / 2;
    return new Pt2(vp2px(lx), vp2px(ly));
  }

  clampOffsets(): void {
    const mx = Math.max(0, (this.fitW() * this.zoom - (this.boxW - 32)) / 2 + 16);
    const my = Math.max(0, (this.fitH() * this.zoom - (this.boxH - 32)) / 2 + 16);
    this.offX = this.zoom <= 1 ? 0 : Math.max(-mx, Math.min(mx, this.offX));
    this.offY = this.zoom <= 1 ? 0 : Math.max(-my, Math.min(my, this.offY));
  }

  magnifierEnabled(): boolean {
    return this.zoom <= 3 && !this.panEnabled && appSettings.bool('MAGNIFIER_ENABLED', false);
  }

  onTouchEvent(e: TouchEvent): void {
    const changed = e.changedTouches.length > 0 ? e.changedTouches[0] : e.touches[0];
    if (!changed) {
      return;
    }
    if (e.type === TouchType.Down) {
      this.pointers.set(changed.id, [changed.x, changed.y]);
      if (this.pointers.size === 1) {
        this.touchX = changed.x;
        this.touchY = changed.y;
        if (this.panEnabled) {
          this.panLast = [changed.x, changed.y];
          const now = Date.now();
          if (now - this.lastTap < 300) {
            this.doubleTapZoom(changed.x, changed.y);
            this.lastTap = 0;
          } else {
            this.lastTap = now;
          }
        } else if (this.ready && !this.locked) {
          this.drawing = true;
          this.handleDown(this.toCanvas(changed.x, changed.y));
        }
      } else {
        // a second finger: no stray strokes, zoom instead
        if (this.drawing) {
          this.cancelStroke();
        }
        this.startPinch();
      }
      return;
    }
    if (e.type === TouchType.Move) {
      for (const t of e.touches) {
        if (this.pointers.has(t.id)) {
          this.pointers.set(t.id, [t.x, t.y]);
        }
      }
      if (this.pointers.size >= 2) {
        this.updatePinch();
      } else if (this.drawing) {
        const t = e.touches[0];
        this.touchX = t.x;
        this.touchY = t.y;
        this.handleMove(this.toCanvas(t.x, t.y));
      } else if (this.panEnabled && this.panLast.length === 2) {
        const t = e.touches[0];
        if (this.zoom > 1) {
          this.offX += t.x - this.panLast[0];
          this.offY += t.y - this.panLast[1];
          this.clampOffsets();
        }
        this.panLast = [t.x, t.y];
      }
      return;
    }
    if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.pointers.delete(changed.id);
      if (this.drawing) {
        this.drawing = false;
        if (e.type === TouchType.Up) {
          this.handleUp(this.toCanvas(changed.x, changed.y));
        } else {
          this.cancelStroke();
        }
      }
      if (this.pointers.size < 2) {
        this.pinchD0 = 0;
      }
      if (this.pointers.size === 1 && this.panEnabled) {
        const p = Array.from(this.pointers.values())[0];
        this.panLast = [p[0], p[1]];
      }
      if (this.pointers.size === 0) {
        this.panLast = [];
      }
    }
  }

  startPinch(): void {
    const pts = Array.from(this.pointers.values());
    if (pts.length < 2) {
      return;
    }
    this.pinchD0 = Math.max(1, Math.hypot(pts[0][0] - pts[1][0], pts[0][1] - pts[1][1]));
    this.pinchZ0 = this.zoom;
    this.pinchM0 = [(pts[0][0] + pts[1][0]) / 2 - this.boxW / 2, (pts[0][1] + pts[1][1]) / 2 - this.boxH / 2];
    this.pinchO0 = [this.offX, this.offY];
  }

  updatePinch(): void {
    if (this.pinchD0 <= 0) {
      this.startPinch();
      return;
    }
    const pts = Array.from(this.pointers.values());
    const d = Math.max(1, Math.hypot(pts[0][0] - pts[1][0], pts[0][1] - pts[1][1]));
    const z = Math.max(1, Math.min(MAX_ZOOM, this.pinchZ0 * d / this.pinchD0));
    const m = [(pts[0][0] + pts[1][0]) / 2 - this.boxW / 2, (pts[0][1] + pts[1][1]) / 2 - this.boxH / 2];
    // the content point under the first midpoint stays under the fingers
    const cx = (this.pinchM0[0] - this.pinchO0[0]) / this.pinchZ0;
    const cy = (this.pinchM0[1] - this.pinchO0[1]) / this.pinchZ0;
    this.zoom = z;
    this.offX = m[0] - cx * z;
    this.offY = m[1] - cy * z;
    this.clampOffsets();
  }

  doubleTapZoom(x: number, y: number): void {
    if (this.zoom > 1.01) {
      this.zoom = 1;
      this.offX = 0;
      this.offY = 0;
    } else {
      const mx = x - this.boxW / 2;
      const my = y - this.boxH / 2;
      const z = 2.5;
      this.offX = -mx * (z - 1);
      this.offY = -my * (z - 1);
      this.zoom = z;
      this.clampOffsets();
    }
  }

  setCur(p: Pt2 | undefined): void {
    this.cur = p;
    this.curX = p ? p.x : -1;
    this.curY = p ? p.y : -1;
  }

  cancelStroke(): void {
    this.drawing = false;
    this.drawPath = new drawing.Path();
    this.pwt = new drawing.Path();
    this.prev = undefined;
    this.down = undefined;
    this.downX = -1;
    this.setCur(undefined);
    if (this.warpStrokes.length > 0) {
      this.warpStrokes = [];
      this.prepareLive();
    }
    this.invalidate();
  }

  sw(): number {
    return ptToPx(this.strokeWidth, this.cw, this.ch);
  }

  warpActive(): boolean {
    return this.drawMode.kind === DM_WARP && !this.isEraserOn;
  }

  handleDown(p: Pt2): void {
    if (this.warpActive()) {
      this.warpStrokes = [];
      this.drawPath = new drawing.Path();
      this.pwt = new drawing.Path();
    } else {
      this.warpStrokes = [];
      // a new stroke: the previous effect path's live preview is no longer shown
      if (this.pendingId < 0) {
        this.drawPath = new drawing.Path();
      }
    }
    this.down = p;
    this.downX = p.x;
    this.downY = p.y;
    this.setCur(p);
    if (this.pendingId >= 0) {
      this.drawPath = new drawing.Path();
      this.pendingId = -1;
    }
    this.drawPath.moveTo(p.x, p.y);
    this.prev = p;
    this.pwt = new drawing.Path(this.drawPath);
    this.invalidate();
  }

  // PathHelper.drawPath with the current positions
  shapePath(): drawing.Path | undefined {
    const d = this.down;
    const c = this.cur;
    if (!d || !c) {
      return undefined;
    }
    const pm = this.pathMode;
    switch (pm.ordinal) {
      case PM_DOUBLE_LINE_POINTING_ARROW:
      case PM_LINE:
      case PM_LINE_POINTING_ARROW:
        return linePath(d, c, pm, this.sw());
      case PM_RECT:
      case PM_OUTLINED_RECT:
        return rectPath(d, c, pm.rotationDegrees, pm.cornerRadius);
      case PM_TRIANGLE:
      case PM_OUTLINED_TRIANGLE:
        return trianglePath(d, c);
      case PM_POLYGON:
      case PM_OUTLINED_POLYGON:
        return polygonPath(d, c, pm.vertices, pm.rotationDegrees, pm.isRegular);
      case PM_STAR:
      case PM_OUTLINED_STAR:
        return starPath(d, c, pm.vertices, pm.innerRadiusRatio, pm.rotationDegrees, pm.isRegular);
      case PM_OVAL:
      case PM_OUTLINED_OVAL:
        return ovalPath(d, c);
      default:
        return undefined;
    }
  }

  isFreeArrow(): boolean {
    return this.pathMode.ordinal === PM_POINTING_ARROW || this.pathMode.ordinal === PM_DOUBLE_POINTING_ARROW;
  }

  baseMode(): boolean {
    return this.isEraserOn || this.warpActive() || this.pathMode.ordinal === PM_FREE ||
      this.pathMode.ordinal === PM_LASSO;
  }

  handleMove(p: Pt2): void {
    if (this.warpActive()) {
      if (this.prev && this.warpEngine && this.warpPm) {
        this.warpStrokes.push(this.prev.x, this.prev.y, p.x, p.y);
        this.warpEngine.applyStroke(this.prev.x, this.prev.y, p.x, p.y, this.sw(), this.drawMode.strength,
          this.drawMode.hardness, this.drawMode.warpMode);
        this.warpEngine.flushTo(this.warpPm);
      }
    }
    this.setCur(p);
    if (this.baseMode()) {
      if (this.prev) {
        this.drawPath.quadTo(this.prev.x, this.prev.y, (this.prev.x + p.x) / 2, (this.prev.y + p.y) / 2);
      }
      this.prev = p;
    } else if (this.isFreeArrow()) {
      if (this.prev) {
        this.drawPath = this.pwt;
        this.drawPath.quadTo(this.prev.x, this.prev.y, (this.prev.x + p.x) / 2, (this.prev.y + p.y) / 2);
        this.prev = p;
        this.pwt = new drawing.Path(this.drawPath);
        drawArrowsIfNeeded(this.drawPath, this.pathMode, this.sw());
      }
    } else if (this.pathMode.ordinal === PM_SPRAY) {
      this.drawPath = sprayPath(this.drawPath, p, this.pathMode, this.sw());
    } else if (this.pathMode.ordinal !== PM_FLOOD_FILL) {
      const s = this.shapePath();
      if (s) {
        this.drawPath = s;
      }
    }
    this.invalidate();
  }

  async handleUp(p: Pt2): Promise<void> {
    this.setCur(p);
    const d = this.down;
    if (d) {
      const isWarp = this.warpActive();
      if (isWarp && this.warpStrokes.length > 0) {
        const last = pathEnd(this.drawPath) ?? p;
        this.warpStrokes.push(last.x, last.y, p.x, p.y);
        const mode = this.drawMode.copy();
        mode.strokes = this.warpStrokes.slice();
        const pp = new PathPaint(new drawing.Path(this.drawPath), this.strokeWidth, 0, 0, false, mode, this.cw, this.ch,
          new DrawPathMode(PM_FREE), new DrawLineStyle(LS_NONE));
        this.pendingId = pp.id;
        this.locked = true;
        this.onAddPath(pp);
      } else if (!isWarp) {
        let add = true;
        if (this.isFreeArrow() && !this.isEraserOn) {
          this.drawPath = this.pwt;
          if (pathEnd(this.drawPath) === undefined) {
            this.drawPath.moveTo(p.x, p.y);
          }
          this.drawPath.lineTo(p.x, p.y);
          drawArrowsIfNeeded(this.drawPath, this.pathMode, this.sw());
        } else if (this.baseMode()) {
          const len = this.drawPath.getLength(false);
          if (len < 10 && this.drawMode.kind === DM_TEXT && !this.isEraserOn) {
            add = false;
          }
          const last = pathEnd(this.drawPath) ?? p;
          this.drawPath.moveTo(last.x, last.y);
          this.drawPath.lineTo(p.x, p.y);
        } else if (this.pathMode.ordinal === PM_FLOOD_FILL) {
          // the flood is measured on what is shown (the erased picture in erase mode)
          const out = this.eraseMode ?
            await eraseComposite(this.base!, this.eraseFx, this.paths, this.cw, this.ch) :
            await composite(this.base, this.bgColor, this.paths, this.paths.length, this.cw, this.ch, this.res);
          const buf = readBgra(out);
          out.release();
          const fp = floodFillPath(buf, this.cw, this.ch, p.x, p.y, this.pathMode.tolerance);
          if (fp) {
            this.drawPath = fp;
          }
        } else if (this.pathMode.ordinal !== PM_SPRAY) {
          const s = this.shapePath();
          if (s) {
            this.drawPath = s;
          }
        }
        if (add) {
          const pp = new PathPaint(new drawing.Path(this.drawPath), this.strokeWidth, this.brushSoftness,
            this.drawColor, this.pathErasing(), this.drawMode.copy(), this.cw, this.ch, this.pathMode.copy(),
            this.lineStyle.copy());
          if (this.isEffectMode()) {
            this.pendingId = pp.id;
          }
          this.onAddPath(pp);
        }
      }
    }
    this.setCur(undefined);
    this.prev = undefined;
    this.down = undefined;
    this.downX = -1;
    if (!this.isEffectMode()) {
      this.drawPath = new drawing.Path();
    }
    this.pwt = new drawing.Path();
    this.invalidate();
  }

  // ------------------------------------------------------------------ UI

  angleDegrees(): number {
    const deg = Math.round(Math.atan2(this.curY - this.downY, this.curX - this.downX) * 180 / Math.PI);
    return ((deg % 360) + 360) % 360;
  }

  @Builder
  LineAngle() {
    // LineAngleIndicator: 96 x 40 dp pill 108 dp above (below with the magnifier) the finger
    Row() {
      AppIcon({ name: 'Rounded.RotateRight', color: this.colors.onPrimaryContainer, iconSize: 20 })
        .margin({ right: 6 })
      Text(`${this.angleDegrees()}°`)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.colors.onPrimaryContainer)
    }
    .constraintSize({ minHeight: 40 })
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(24)
    .backgroundColor(this.colors.primaryContainer)
    .shadow({ radius: 4, color: '#33000000', offsetY: 1 })
    .position({
      x: Math.max(0, Math.min(this.fitW() - 96, px2vp(this.curX) - 48)),
      y: Math.max(0, Math.min(this.fitH() - 40,
        px2vp(this.curY) + (this.magnifierEnabled() ? 108 - 40 : -108)))
    })
    .hitTestBehavior(HitTestMode.None)
    .zIndex(4)
  }

  build() {
    Stack() {
      if (this.boxW > 0) {
        Stack() {
          TransparencyChecker()
            .width(this.fitW())
            .height(this.fitH())
          Column()
            .width(this.fitW())
            .height(this.fitH())
            .drawModifier(this.modifier)
            .zIndex(1)
          if (this.showLineAngle && this.pathMode.canShowLineAngle() && this.downX >= 0 && this.curX >= 0) {
            this.LineAngle()
          }
        }
        .width(this.fitW())
        .height(this.fitH())
        .borderRadius(4)
        .clip(true)
        .border(appSettings.bool('DRAW_BITMAP_BORDER', true) ? {
          width: 1, color: this.colors.outlineVariant, radius: 4
        } : { width: 0 })
        .scale({ x: this.zoom, y: this.zoom })
        .translate({ x: this.offX, y: this.offY })
        .hitTestBehavior(HitTestMode.None)

        if (this.curX >= 0 && this.magnifierEnabled()) {
          Column()
            .width(100)
            .height(100)
            .borderRadius(50)
            .shadow({ radius: 4, color: '#40000000', offsetY: 1 })
            .drawModifier(this.magModifier)
            .position({ x: this.touchX - 50, y: this.touchY - 150 })
            .hitTestBehavior(HitTestMode.None)
            .zIndex(5)
        }
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .onAreaChange((_o: Area, n: Area) => {
      const w = Number(n.width);
      const h = Number(n.height);
      if (w !== this.boxW || h !== this.boxH) {
        this.boxW = w;
        this.boxH = h;
        this.zoom = 1;
        this.offX = 0;
        this.offY = 0;
        this.rebuildBase(false);
      }
    })
    .onTouch((e: TouchEvent) => this.onTouchEvent(e))
  }
}
