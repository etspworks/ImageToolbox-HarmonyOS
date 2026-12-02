// Port of ImageCurvesEditor (layout = Separate, no image preview, as the Tone Curves screen uses it):
// EditorPane (PhotoFilterCurvesControl graph + control points, CurveChannelHistogram, ImageScopeOverlay,
// ColorWheelsEditor) and CurvesControls (channel chips, editor type menu, scope menu, reset / remove point).
import { image } from '@kit.ImageKit';
import { LengthMetrics, LengthMetricsUnit } from '@kit.ArkUI';
import { appSettings } from '../common/Settings';
import { motion } from '../common/Container';
import { tr } from '../common/Strings';
import { blendArgb, ColorScheme, hexAlpha } from '../common/Theme';
import {
  ColorWheels, CPoint, CurvesState, CurvesValue, EDITOR_TYPES, EditorType, ET_COLOR_WHEELS, ET_HUE_VS_HUE,
  ET_HUE_VS_LUMA, ET_HUE_VS_SAT, ET_LAB, ET_LUMA_VS_HUE, ET_LUMA_VS_SAT, ET_RGB, ET_SAT_VS_SAT, ET_CMYK,
  MINIMUM_POINT_DISTANCE, SCOPE_HISTOGRAM, SCOPE_NONE, SCOPE_VECTORSCOPE, SCOPE_WAVEFORM, ScopeData, WheelPoint
} from '../common/Curves';
import { runRenderScope, runScopes } from '../common/CurvesTask';
import { AppIcon } from './AppIcon';
import { EnhancedSlider } from './EnhancedSlider';
import { byIndex } from './Shapes';

const EDITOR_HEIGHT = 220;
const OVERFLOW = 12;
const TOUCH_RADIUS = 22;
const MIN_POINT_DISTANCE_VP = 16;
const DOUBLE_TAP_TIMEOUT = 300;
const GRID_SECTIONS = 8;
const NO_POINT = -1;

function parseArgb(hex: string): number {
  const v = hex.length >= 9 ? hex.substring(1) : 'FF' + hex.substring(1);
  return parseInt(v, 16) >>> 0;
}

function hexOf(argb: number): string {
  return '#' + (argb >>> 0).toString(16).padStart(8, '0').toUpperCase();
}

// canvas styles read 8-digit hex as #RRGGBBAA: colours go through rgba()
function css(hex: string, alpha: number = -1): string {
  const v = parseArgb(hex);
  const a = alpha >= 0 ? alpha : ((v >>> 24) & 0xff) / 255;
  return `rgba(${(v >>> 16) & 0xff}, ${(v >>> 8) & 0xff}, ${v & 0xff}, ${a.toFixed(3)})`;
}

function lerpHex(a: string, b: string, f: number): string {
  const x = parseArgb(a);
  const y = parseArgb(b);
  const t = Math.max(0, Math.min(1, f));
  const ch = (s: number): number => Math.trunc(((x >>> s) & 0xff) + (((y >>> s) & 0xff) - ((x >>> s) & 0xff)) * t);
  return hexOf(((ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0)) >>> 0);
}

// ImageCurvesEditorDefaults.Colors
export class CurveColors {
  luma: string = '';
  red: string = '';
  green: string = '';
  blue: string = '';
  cyan: string = '';
  magenta: string = '';
  yellow: string = '';
  hue: string[] = [];
  lumaStart: string = '';
  lumaEnd: string = '';
  satStart: string = '';
  satEnd: string = '';
  guidelines: string = '';
  gridAlpha: number = 0.5;
  referenceAlpha: number = 0.85;

  static of(c: ColorScheme): CurveColors {
    const r = new CurveColors();
    const p = c.primary;
    r.luma = blendArgb(c.onSurface, p, 0.12);
    r.red = blendArgb('#FFED3D4C', p, 0.25);
    r.green = blendArgb('#FF10EE9D', p, 0.25);
    r.blue = blendArgb('#FF3377FB', p, 0.25);
    r.cyan = blendArgb('#FF00BCD4', p, 0.25);
    r.magenta = blendArgb('#FFEC407A', p, 0.25);
    r.yellow = blendArgb('#FFFFC107', p, 0.25);
    r.hue = ['#FFFF5252', '#FFFFAB40', '#FFFFE033', '#FF4CD964', '#FF38D6D2', '#FF5596FF', '#FFA66BFF', '#FFF55CAA',
      '#FFFF5252'].map((h: string) => blendArgb(h, p, 0.12));
    r.lumaStart = blendArgb('#FF444444', p, 0.25);
    r.lumaEnd = blendArgb('#FFFFFFFF', p, 0.25);
    r.satStart = blendArgb('#FFFFFFFF', p, 0.25);
    r.satEnd = blendArgb('#FFFFE632', p, 0.25);
    r.guidelines = c.onSurface;
    r.gridAlpha = c.isDark ? 0.26 : 0.38;
    r.referenceAlpha = c.isDark ? 0.72 : 0.82;
    return r;
  }

  curveColor(type: number, channel: number): string {
    if (type === ET_RGB) {
      return channel === 1 ? this.red : (channel === 2 ? this.green : (channel === 3 ? this.blue : this.luma));
    }
    if (type === ET_CMYK) {
      return channel === 0 ? this.cyan : (channel === 1 ? this.magenta : (channel === 2 ? this.yellow : this.luma));
    }
    if (type === ET_LAB) {
      return channel === 1 ? this.magenta : (channel === 2 ? this.blue : this.luma);
    }
    return '#FFFFFFFF';
  }

  // curveChannelColor (the chips): the same except other editors use luma
  chipColor(type: number, channel: number): string {
    if (type === ET_RGB || type === ET_CMYK || type === ET_LAB) {
      return this.curveColor(type, channel);
    }
    return this.luma;
  }

  // the gradient shaders of the graph (undefined = plain colour)
  gradient(type: number, channel: number): string[] | undefined {
    if (type === ET_HUE_VS_SAT || type === ET_HUE_VS_HUE || type === ET_HUE_VS_LUMA) {
      return this.hue;
    }
    if (type === ET_LUMA_VS_SAT || type === ET_LUMA_VS_HUE) {
      return [this.lumaStart, this.lumaEnd];
    }
    if (type === ET_SAT_VS_SAT) {
      return [this.satStart, this.satEnd];
    }
    if (type === ET_LAB && channel === 1) {
      return [this.green, this.magenta];
    }
    if (type === ET_LAB && channel === 2) {
      return [this.blue, this.yellow];
    }
    return undefined;
  }

  gradientAt(colors: string[], position: number): string {
    const scaled = Math.max(0, Math.min(1, position)) * (colors.length - 1);
    const start = Math.min(Math.trunc(scaled), colors.length - 2);
    return lerpHex(colors[start], colors[start + 1], scaled - start);
  }

  pointColor(type: number, channel: number, x: number, curveColor: string): string {
    if (type === ET_HUE_VS_SAT || type === ET_HUE_VS_HUE || type === ET_HUE_VS_LUMA) {
      return this.gradientAt(this.hue, x);
    }
    if (type === ET_LUMA_VS_SAT || type === ET_LUMA_VS_HUE) {
      return lerpHex(this.lumaStart, this.lumaEnd, x);
    }
    if (type === ET_SAT_VS_SAT) {
      return lerpHex(this.satStart, this.satEnd, x);
    }
    if (type === ET_LAB) {
      return channel === 1 ? lerpHex(this.green, this.magenta, x) :
        (channel === 2 ? lerpHex(this.blue, this.yellow, x) : this.luma);
    }
    return curveColor;
  }
}

let lastTapTime = 0;
let lastTappedPoint = NO_POINT;

@ComponentV2
export struct CurvesEditor {
  // the mutable editor state (CurvesToolValue); the editor changes it in place and reports a copy
  @Param state: CurvesState = new CurvesState();
  // bumped by the screen when it replaces the state (undo, redo, reset, import)
  @Param revision: number = 0;
  // the image with the curves applied (scope preview)
  @Param scopeImage: image.PixelMap | undefined = undefined;
  // 16 inside the Curves tool's container, 0 in Single Edit's ToneCurvesEditOption (no container)
  @Param edgePadding: number = 16;
  @Event onChange: (s: CurvesState) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local cc: CurveColors = CurveColors.of(appSettings.colors);
  @Local editorType: number = ET_RGB;
  @Local curveType: number = 0;
  @Local scopeType: number = SCOPE_HISTOGRAM;
  @Local canDelete: boolean = false;
  @Local canReset: boolean = false;
  @Local applied: boolean[] = [];
  @Local showTypeMenu: boolean = false;
  @Local showScopeMenu: boolean = false;
  @Local scopePm: image.PixelMap | undefined = undefined;
  @Local wheels: ColorWheels = new ColorWheels();
  @Local areaW: number = 0;
  @Local wheelSize: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private wheelSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private wheelCtx: CanvasRenderingContext2D[] = [
    new CanvasRenderingContext2D(this.wheelSettings, LengthMetricsUnit.PX),
    new CanvasRenderingContext2D(this.wheelSettings, LengthMetricsUnit.PX),
    new CanvasRenderingContext2D(this.wheelSettings, LengthMetricsUnit.PX)
  ];
  private scopes: ScopeData | undefined = undefined;
  private histFrom: number[] = [];
  private histTo: number[] = [];
  private histProgress: number = 1;
  private histTimer: number = -1;
  private histColor: string = '';
  private selected: number[] = new Array<number>(17).fill(NO_POINT);
  private activePoint: number = NO_POINT;
  private moving: boolean = false;
  private downX: number = 0;
  private downY: number = 0;
  private downTime: number = 0;
  private pointCreated: boolean = false;
  private trans: number = 1;
  private transTimer: number = -1;
  private prevEditor: number = -1;
  private prevCurve: number = 0;
  private scopeTimer: number = -1;
  private scopeGen: number = 0;

  aboutToAppear(): void {
    this.editorType = this.state.activeEditor;
    this.curveType = this.state.activeType;
    this.wheels = this.state.wheels.copy();
    this.refreshAvailability();
  }

  aboutToDisappear(): void {
    clearInterval(this.histTimer);
    clearInterval(this.transTimer);
    clearTimeout(this.scopeTimer);
  }

  @Monitor('revision', 'state')
  onExternal(): void {
    this.state.activeEditor = this.editorType;
    this.state.activeType = Math.min(this.curveType, Math.max(0, this.typeInfo().channelCount - 1));
    this.wheels = this.state.wheels.copy();
    this.activePoint = NO_POINT;
    this.refreshAvailability();
    this.draw();
  }

  @Monitor('scopeImage')
  onScopeImage(): void {
    // rememberScopePreviewState: 90 ms after a change
    clearTimeout(this.scopeTimer);
    this.scopeTimer = setTimeout(() => {
      this.computeScopes();
    }, 90);
  }

  typeInfo(): EditorType {
    return EDITOR_TYPES[this.editorType];
  }

  activeScope(): number {
    if (this.editorType === ET_COLOR_WHEELS) {
      return SCOPE_NONE;
    }
    if (this.scopeType === SCOPE_HISTOGRAM && !this.typeInfo().usesHistogram) {
      return SCOPE_WAVEFORM;
    }
    return this.scopeType;
  }

  curve(): CurvesValue {
    return this.state.activeCurve;
  }

  refreshAvailability(): void {
    const idx = this.state.activeCurveIndex;
    const sel = this.selected[idx] ?? NO_POINT;
    this.canDelete = this.editorType !== ET_COLOR_WHEELS && sel >= 1 && sel < this.curve().points.length - 1;
    this.canReset = this.state.isTypeApplied(this.editorType);
    this.applied = EDITOR_TYPES.map((t: EditorType) => this.state.isTypeApplied(t.ordinal));
  }

  emit(): void {
    this.refreshAvailability();
    this.onChange(this.state.copy());
  }

  // ------------------------------------------------------------------------------------------ scopes

  async computeScopes(): Promise<void> {
    const pm = this.scopeImage;
    if (pm === undefined) {
      return;
    }
    const gen = ++this.scopeGen;
    try {
      const info = pm.getImageInfoSync();
      const k = Math.min(1, 512 / Math.max(info.size.width, info.size.height));
      const w = Math.max(1, Math.round(info.size.width * k));
      const h = Math.max(1, Math.round(info.size.height * k));
      const buf = new ArrayBuffer(info.size.width * info.size.height * 4);
      pm.readPixelsSync({
        pixels: buf, offset: 0, stride: info.size.width * 4,
        region: { size: { width: info.size.width, height: info.size.height }, x: 0, y: 0 }
      });
      let src = buf;
      if (k < 1) {
        // nearest neighbour downscale for the scopes
        const s = new Uint8Array(buf);
        const outBuf = new ArrayBuffer(w * h * 4);
        const d = new Uint8Array(outBuf);
        for (let y = 0; y < h; y++) {
          const sy = Math.min(info.size.height - 1, Math.trunc(y / k));
          for (let x = 0; x < w; x++) {
            const sx = Math.min(info.size.width - 1, Math.trunc(x / k));
            const si = (sy * info.size.width + sx) * 4;
            const di = (y * w + x) * 4;
            d[di] = s[si];
            d[di + 1] = s[si + 1];
            d[di + 2] = s[si + 2];
            d[di + 3] = s[si + 3];
          }
        }
        src = outBuf;
      }
      const data = await runScopes(src, w, h, true, true);
      if (gen !== this.scopeGen) {
        return;
      }
      this.scopes = data;
      this.startHistogram();
      await this.renderScopeImage();
    } catch (e) {
    }
  }

  async renderScopeImage(): Promise<void> {
    const type = this.activeScope();
    const d = vp2px(1);
    const W = Math.round(this.areaW * d);
    const H = Math.round(EDITOR_HEIGHT * d);
    if (this.scopes === undefined || W <= 0 || (type !== SCOPE_WAVEFORM && type !== SCOPE_VECTORSCOPE)) {
      this.scopePm = undefined;
      this.draw();
      return;
    }
    const gen = this.scopeGen;
    const data = type === SCOPE_WAVEFORM ? this.scopes.waveform : this.scopes.vectorscope;
    const wave = [this.cc.red, this.cc.green, this.cc.blue].map((h: string) => parseArgb(h));
    const hue = this.cc.hue.map((h: string) => parseArgb(h));
    const buf = await runRenderScope(type, data, W, H, d, wave, hue, parseArgb(this.cc.luma));
    if (gen !== this.scopeGen || type !== this.activeScope()) {
      return;
    }
    this.scopePm = await image.createPixelMap(buf, {
      size: { width: W, height: H },
      srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.BGRA_8888,
      alphaType: image.AlphaType.PREMUL,
      editable: false
    });
    this.draw();
  }

  histogramValues(): number[] {
    if (this.scopes === undefined) {
      return [];
    }
    const s = this.scopes;
    const raw = this.curveType === 1 ? s.r : (this.curveType === 2 ? s.g : (this.curveType === 3 ? s.b : s.l));
    // the histogram library's chart uses 64 bins
    const data: number[] = [];
    for (let i = 0; i < 64; i++) {
      data.push(raw[i * 4] + raw[i * 4 + 1] + raw[i * 4 + 2] + raw[i * 4 + 3]);
    }
    let max = 0;
    data.forEach((v: number) => {
      max = Math.max(max, v);
    });
    return data.map((v: number) => max > 0 ? Math.min(1, v / max) : 0);
  }

  // CurveChannelHistogram: 240 ms transition between channel histograms, animated colour
  startHistogram(): void {
    const target = this.histogramValues();
    if (target.length === 0) {
      return;
    }
    const cur: number[] = this.histTo.length === target.length ?
      target.map((_v: number, i: number) => this.histFrom[i] + (this.histTo[i] - this.histFrom[i]) * this.histProgress) :
      target.map(() => 0);
    this.histFrom = cur;
    this.histTo = target;
    this.histProgress = 0;
    clearInterval(this.histTimer);
    const start = Date.now();
    this.histTimer = setInterval(() => {
      const t = Math.min(1, (Date.now() - start) / 240);
      // FastOutSlowIn
      this.histProgress = 1 - Math.pow(1 - t, 3);
      this.draw();
      if (t >= 1) {
        clearInterval(this.histTimer);
      }
    }, 16);
  }

  // ------------------------------------------------------------------------------------------ graph drawing

  areaX(): number {
    return OVERFLOW;
  }

  startTransition(): void {
    clearInterval(this.transTimer);
    this.trans = 0;
    const start = Date.now();
    this.transTimer = setInterval(() => {
      const t = Math.min(1, (Date.now() - start) / 150);
      this.trans = 1 - Math.pow(1 - t, 3);
      this.draw();
      if (t >= 1) {
        clearInterval(this.transTimer);
      }
    }, 16);
  }

  strokeCurve(ctx: CanvasRenderingContext2D, pts: number[], type: number, channel: number, width: number,
    alpha: number, shadow: number): void {
    const d = vp2px(1);
    const ax = OVERFLOW * d;
    const ay = OVERFLOW * d;
    const aw = this.areaW * d;
    const ah = EDITOR_HEIGHT * d;
    ctx.beginPath();
    for (let i = 0; i < pts.length / 2; i++) {
      const x = ax + pts[i * 2] * aw;
      const y = ay + (1 - pts[i * 2 + 1]) * ah;
      if (i === 0) {
        ctx.moveTo(x, y);
      } else {
        ctx.lineTo(x, y);
      }
    }
    const grad = this.cc.gradient(type, channel);
    if (grad !== undefined) {
      const g = ctx.createLinearGradient(ax, 0, ax + aw, 0);
      grad.forEach((c: string, i: number) => g.addColorStop(i / (grad.length - 1), css(c, alpha)));
      ctx.strokeStyle = g;
    } else {
      ctx.strokeStyle = css(this.cc.curveColor(type, channel), alpha);
    }
    ctx.lineWidth = Math.ceil(width * d);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.shadowBlur = shadow;
    ctx.shadowColor = 'rgba(0, 0, 0, 0.5)';
    ctx.stroke();
    ctx.shadowBlur = 0;
  }

  draw(): void {
    const ctx = this.ctx;
    const d = vp2px(1);
    const W = (this.areaW + OVERFLOW * 2) * d;
    const H = (EDITOR_HEIGHT + OVERFLOW * 2) * d;
    if (this.areaW <= 0) {
      return;
    }
    ctx.clearRect(0, 0, W, H);
    if (this.editorType === ET_COLOR_WHEELS) {
      return;
    }
    const ax = OVERFLOW * d;
    const ay = OVERFLOW * d;
    const aw = this.areaW * d;
    const ah = EDITOR_HEIGHT * d;
    const radius = 4 * d;
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(ax, ay, aw, ah, radius);
    ctx.clip();
    // histogram (alpha 0.5)
    if (this.activeScope() === SCOPE_HISTOGRAM && this.histTo.length > 1 && this.histFrom.length === this.histTo.length) {
      const n = this.histTo.length;
      const step = aw / (n - 1);
      const target = this.cc.curveColor(ET_RGB, this.curveType);
      const color = target;
      ctx.globalAlpha = 0.5;
      ctx.beginPath();
      ctx.moveTo(ax, ay + ah);
      const line: number[] = [];
      for (let i = 0; i < n; i++) {
        const v = this.histFrom[i] + (this.histTo[i] - this.histFrom[i]) * this.histProgress;
        const x = ax + i * step;
        const y = ay + ah * (1 - v);
        line.push(x, y);
        ctx.lineTo(x, y);
      }
      ctx.lineTo(ax + aw, ay + ah);
      ctx.closePath();
      const g = ctx.createLinearGradient(0, ay, 0, ay + ah);
      g.addColorStop(0, css(color, 0.72));
      g.addColorStop(1, css(color, 0.08));
      ctx.fillStyle = g;
      ctx.fill();
      ctx.beginPath();
      for (let i = 0; i < n; i++) {
        if (i === 0) {
          ctx.moveTo(line[0], line[1]);
        } else {
          ctx.lineTo(line[i * 2], line[i * 2 + 1]);
        }
      }
      ctx.strokeStyle = css(color, 0.9);
      ctx.lineWidth = d;
      ctx.stroke();
      ctx.globalAlpha = 1;
    }
    // vectorscope guides (ImageScopeOverlay alpha 0.5)
    if (this.activeScope() === SCOPE_VECTORSCOPE && this.scopePm !== undefined) {
      ctx.globalAlpha = 0.5;
      const cx = ax + aw / 2;
      const cy = ay + ah / 2;
      const r = Math.min(aw, ah) * 0.46;
      ctx.strokeStyle = css(this.cc.guidelines, this.cc.gridAlpha);
      ctx.lineWidth = 0.75 * d;
      ctx.beginPath();
      ctx.arc(cx, cy, r, 0, Math.PI * 2);
      ctx.moveTo(cx - r, cy);
      ctx.lineTo(cx + r, cy);
      ctx.moveTo(cx, cy - r);
      ctx.lineTo(cx, cy + r);
      ctx.stroke();
      for (let i = 0; i < 6; i++) {
        const a = Math.PI * 2 * i / 6;
        ctx.beginPath();
        ctx.arc(cx + Math.cos(a) * r, cy + Math.sin(a) * r, 2 * d, 0, Math.PI * 2);
        ctx.stroke();
      }
      ctx.globalAlpha = 1;
    }
    // grid
    ctx.strokeStyle = css(this.cc.guidelines, this.cc.gridAlpha);
    ctx.lineWidth = Math.ceil(0.75 * d);
    ctx.beginPath();
    for (let i = 1; i < GRID_SECTIONS; i++) {
      const x = ax + aw * i / GRID_SECTIONS;
      const y = ay + ah * i / GRID_SECTIONS;
      ctx.moveTo(x, ay);
      ctx.lineTo(x, ay + ah);
      ctx.moveTo(ax, y);
      ctx.lineTo(ax + aw, y);
    }
    ctx.stroke();
    // reference line (dashed), cross-fading between centred and diagonal editors
    const drawReference = (type: number, alpha: number): void => {
      ctx.save();
      ctx.strokeStyle = css(this.cc.luma, this.cc.referenceAlpha * alpha);
      ctx.lineWidth = Math.ceil(d);
      ctx.lineCap = 'round';
      ctx.setLineDash([Math.ceil(3 * d), Math.ceil(3 * d)]);
      ctx.beginPath();
      if (EDITOR_TYPES[type].centeredCurve) {
        ctx.moveTo(ax, ay + ah / 2);
        ctx.lineTo(ax + aw, ay + ah / 2);
      } else {
        ctx.moveTo(ax, ay + ah);
        ctx.lineTo(ax + aw, ay);
      }
      ctx.stroke();
      ctx.restore();
    };
    const prevRef = this.prevEditor >= 0 && this.prevEditor !== ET_COLOR_WHEELS && this.trans < 1 &&
      EDITOR_TYPES[this.prevEditor].centeredCurve !== this.typeInfo().centeredCurve;
    if (prevRef) {
      drawReference(this.prevEditor, 1 - this.trans);
    }
    drawReference(this.editorType, prevRef ? this.trans : 1);
    // previous curve fading out
    if (this.prevEditor >= 0 && this.prevEditor !== ET_COLOR_WHEELS && this.trans < 1) {
      const pt = EDITOR_TYPES[this.prevEditor];
      const ch = Math.max(0, Math.min(this.prevCurve, pt.channelCount - 1));
      this.strokeCurve(ctx, this.state.curvesFor(this.prevEditor)[ch].interpolateCurve(), this.prevEditor, ch, 2.5,
        1 - this.trans, 2);
    }
    // not active curves
    const active = this.curve();
    this.state.curvesFor(this.editorType).forEach((c: CurvesValue, i: number) => {
      if (c !== active && !c.isDefault) {
        this.strokeCurve(ctx, c.interpolateCurve(), this.editorType, i, 1, 0.7 * this.trans, 1);
      }
    });
    this.strokeCurve(ctx, active.interpolateCurve(), this.editorType, this.curveType, 2.5, this.trans, 2);
    ctx.restore();
    // border
    ctx.strokeStyle = css(this.cc.guidelines, this.cc.gridAlpha);
    ctx.lineWidth = Math.ceil(0.75 * d);
    const half = ctx.lineWidth / 2;
    ctx.beginPath();
    ctx.roundRect(ax + half, ay + half, aw - half * 2, ah - half * 2, Math.max(0, radius - half));
    ctx.stroke();
    // control points (drawn over the edges, up to OVERFLOW outside)
    const curveColor = this.cc.curveColor(this.editorType, this.curveType);
    const sel = this.selected[this.state.activeCurveIndex] ?? NO_POINT;
    active.points.forEach((p: CPoint, index: number) => {
      if (this.typeInfo().centeredCurve && (index === 0 || index === active.points.length - 1)) {
        return;
      }
      const x = ax + p.x * aw;
      const y = ay + (1 - p.y) * ah;
      const isActive = index === this.activePoint || index === sel;
      const t = this.trans;
      ctx.fillStyle = css('#FF000000', 0.55 * t);
      ctx.beginPath();
      ctx.arc(x, y, Math.ceil((isActive ? 8 : 6) * d), 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = css(this.cc.pointColor(this.editorType, this.curveType, p.x, curveColor), t);
      ctx.beginPath();
      ctx.arc(x, y, Math.ceil((isActive ? 5.5 : 3.5) * d), 0, Math.PI * 2);
      ctx.fill();
      if (isActive) {
        ctx.strokeStyle = css('#FFFFFFFF', t);
        ctx.lineWidth = Math.ceil(1.5 * d);
        ctx.beginPath();
        ctx.arc(x, y, Math.ceil(8 * d), 0, Math.PI * 2);
        ctx.stroke();
      }
    });
  }

  // ------------------------------------------------------------------------------------------ touch logic

  editableIndices(): number[] {
    const pts = this.curve().points;
    const res: number[] = [];
    const centered = this.typeInfo().centeredCurve;
    for (let i = centered ? 1 : 0; i < (centered ? pts.length - 1 : pts.length); i++) {
      res.push(i);
    }
    return res;
  }

  pointDistance(index: number, x: number, y: number): number {
    const p = this.curve().points[index];
    const px = OVERFLOW + p.x * this.areaW;
    const py = OVERFLOW + (1 - p.y) * EDITOR_HEIGHT;
    return Math.sqrt((x - px) * (x - px) + (y - py) * (y - py));
  }

  isPointHit(x: number, y: number): boolean {
    return this.editableIndices().some((i: number) => this.pointDistance(i, x, y) <= TOUCH_RADIUS);
  }

  minimumDistance(): number {
    return Math.max(MINIMUM_POINT_DISTANCE, MIN_POINT_DISTANCE_VP / Math.max(this.areaW, 1));
  }

  syncCenteredEndpoints(): void {
    const pts = this.curve().points;
    if (this.typeInfo().centeredCurve && pts.length > 2) {
      pts[0].y = pts[1].y;
      pts[pts.length - 1].y = pts[pts.length - 2].y;
    }
  }

  normalizeAfterRemoval(): void {
    if (!this.typeInfo().centeredCurve) {
      return;
    }
    const pts = this.curve().points;
    if (pts.length > 2) {
      this.syncCenteredEndpoints();
    } else {
      pts[0].y = 0.5;
      pts[pts.length - 1].y = 0.5;
    }
  }

  setSelected(v: number): void {
    this.selected[this.state.activeCurveIndex] = v;
    this.refreshAvailability();
  }

  selectOrCreate(x: number, y: number): void {
    if (this.activePoint !== NO_POINT || this.areaW <= 0) {
      return;
    }
    let best = NO_POINT;
    let bestD = Number.MAX_VALUE;
    this.editableIndices().forEach((i: number) => {
      const dd = this.pointDistance(i, x, y);
      if (dd < bestD) {
        bestD = dd;
        best = i;
      }
    });
    if (best !== NO_POINT && bestD <= TOUCH_RADIUS) {
      this.activePoint = best;
    } else {
      const c = this.curve();
      const count = c.points.length;
      let px = (x - OVERFLOW) / this.areaW;
      px = this.typeInfo().centeredCurve ? Math.max(0, Math.min(1, px)) :
        Math.max(MINIMUM_POINT_DISTANCE, Math.min(1 - MINIMUM_POINT_DISTANCE, px));
      const py = Math.max(0, Math.min(1, 1 - (y - OVERFLOW) / EDITOR_HEIGHT));
      this.activePoint = c.addPoint(px, py, this.minimumDistance());
      this.pointCreated = c.points.length > count;
      if (this.pointCreated) {
        this.syncCenteredEndpoints();
        this.emit();
      }
    }
    this.setSelected(this.activePoint);
    this.draw();
  }

  moveActive(x: number, y: number): void {
    const index = this.activePoint;
    if (index === NO_POINT) {
      return;
    }
    const c = this.curve();
    const pts = c.points;
    const t = this.typeInfo();
    const point = pts[index];
    const ny = Math.max(0, Math.min(1, 1 - (y - OVERFLOW) / EDITOR_HEIGHT));
    point.y = ny;
    const onlyCentered = t.centeredCurve && pts.length === 3 && index === 1;
    if (onlyCentered) {
      point.x = Math.max(0, Math.min(1, (x - OVERFLOW) / this.areaW));
    }
    if (t.hasCircularInput && (index === 0 || index === pts.length - 1)) {
      pts[0].y = ny;
      pts[pts.length - 1].y = ny;
    }
    if (!onlyCentered && index !== 0 && index !== pts.length - 1) {
      const spacing = this.minimumDistance();
      const prevX: number | undefined = index - 1 === 0 && t.centeredCurve ? undefined : pts[index - 1]?.x;
      const nextX: number | undefined = index + 1 === pts.length - 1 && t.centeredCurve ? undefined :
        pts[index + 1]?.x;
      let minX = prevX !== undefined ? prevX + spacing : 0;
      let maxX = nextX !== undefined ? nextX - spacing : 1;
      if (t.hasCircularInput && pts.length > 3) {
        const firstVisible = pts[1].x;
        const lastVisible = pts[pts.length - 2].x;
        if (index === 1) {
          minX = Math.max(minX, lastVisible + spacing - 1);
        }
        if (index === pts.length - 2) {
          maxX = Math.min(maxX, firstVisible + 1 - spacing);
        }
      }
      if (minX <= maxX) {
        point.x = Math.max(minX, Math.min(maxX, (x - OVERFLOW) / this.areaW));
      }
    }
    this.syncCenteredEndpoints();
    this.refreshAvailability();
  }

  endPan(x: number, y: number, ended: boolean): void {
    const pts = this.curve().points;
    const dist = Math.sqrt((x - this.downX) * (x - this.downX) + (y - this.downY) * (y - this.downY));
    if (ended && !this.pointCreated && this.activePoint >= 1 && this.activePoint < pts.length - 1 && dist < 3) {
      const now = Date.now();
      if (this.activePoint === lastTappedPoint && now - lastTapTime <= DOUBLE_TAP_TIMEOUT) {
        this.curve().removePoint(this.activePoint);
        this.normalizeAfterRemoval();
        this.setSelected(NO_POINT);
        this.emit();
        lastTappedPoint = NO_POINT;
      } else {
        lastTappedPoint = this.activePoint;
        lastTapTime = now;
      }
    }
    this.activePoint = NO_POINT;
    this.pointCreated = false;
    this.draw();
  }

  onGraphTouch(e: TouchEvent): void {
    const t = e.touches[0] ?? e.changedTouches[0];
    if (t === undefined) {
      return;
    }
    const x = t.x;
    const y = t.y;
    if (e.type === TouchType.Down) {
      const inside = x >= OVERFLOW && x <= OVERFLOW + this.areaW && y >= OVERFLOW && y <= OVERFLOW + EDITOR_HEIGHT;
      if (inside || this.isPointHit(x, y)) {
        this.moving = true;
        this.downX = x;
        this.downY = y;
        this.downTime = Date.now();
        this.selectOrCreate(x, y);
      }
    } else if (e.type === TouchType.Move) {
      if (this.moving) {
        this.moveActive(x, y);
        this.draw();
        this.emit();
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (this.moving) {
        this.endPan(x, y, e.type === TouchType.Up);
        this.moving = false;
      }
    }
  }

  // ------------------------------------------------------------------------------------------ actions

  setCurveType(type: number): void {
    if (type !== this.curveType) {
      this.prevEditor = this.editorType;
      this.prevCurve = this.curveType;
      this.curveType = type;
      this.state.activeType = type;
      this.activePoint = NO_POINT;
      this.startTransition();
    }
    this.refreshAvailability();
    this.startHistogram();
    this.draw();
  }

  setEditorType(type: number): void {
    if (type === this.editorType) {
      return;
    }
    this.prevEditor = this.editorType;
    this.prevCurve = this.curveType;
    this.editorType = type;
    this.curveType = 0;
    this.state.activeEditor = type;
    this.state.activeType = 0;
    this.activePoint = NO_POINT;
    this.refreshAvailability();
    if (type !== ET_COLOR_WHEELS) {
      this.startTransition();
    }
    this.renderScopeImage();
    this.draw();
  }

  resetActive(): void {
    if (!this.canReset) {
      return;
    }
    if (this.editorType === ET_COLOR_WHEELS) {
      this.state.wheels = new ColorWheels();
      this.wheels = this.state.wheels.copy();
      this.emit();
      this.paintWheels();
      return;
    }
    if (!this.canReset) {
      return;
    }
    const t = this.typeInfo();
    this.state.curvesFor(this.editorType).forEach((c: CurvesValue, i: number) => {
      c.reset();
      this.selected[t.curveOffset + i] = NO_POINT;
    });
    this.activePoint = NO_POINT;
    this.emit();
    this.draw();
  }

  deleteSelected(): void {
    if (!this.canDelete) {
      return;
    }
    const idx = this.state.activeCurveIndex;
    this.curve().removePoint(this.selected[idx]);
    this.normalizeAfterRemoval();
    this.setSelected(NO_POINT);
    this.emit();
    this.draw();
  }

  // ------------------------------------------------------------------------------------------ colour wheels

  wheelHueColors(): string[] {
    const configured = this.cc.hue;
    const base = configured.length > 1 && configured[0] === configured[configured.length - 1] ?
      configured.slice(0, configured.length - 1) : configured;
    return [base[0]].concat(base.slice(1).reverse()).concat([base[0]]);
  }

  wheelPoint(i: number): WheelPoint {
    return i === 0 ? this.wheels.shadows : (i === 1 ? this.wheels.midtones : this.wheels.highlights);
  }

  paintWheels(): void {
    for (let i = 0; i < 3; i++) {
      this.paintWheel(i);
    }
  }

  paintWheel(i: number): void {
    const ctx = this.wheelCtx[i];
    const d = vp2px(1);
    const size = this.wheelSize;
    const H = this.wheelHeight;
    if (size <= 0 || H <= 0) {
      return;
    }
    const W = size * d;
    const HH = H * d;
    ctx.clearRect(0, 0, W, HH);
    const radius = Math.min(W, HH) / 2;
    const cx = W / 2;
    const cy = HH / 2;
    const hues = this.wheelHueColors();
    const g = ctx.createConicGradient(-Math.PI / 2, cx, cy);
    hues.forEach((c: string, k: number) => g.addColorStop(k / (hues.length - 1), css(c)));
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(cx, cy, radius, 0, Math.PI * 2);
    ctx.fill();
    const rg = ctx.createRadialGradient(cx, cy, 0, cx, cy, radius);
    rg.addColorStop(0, 'rgba(255, 255, 255, 0.98)');
    rg.addColorStop(0.36, 'rgba(255, 255, 255, 0.62)');
    rg.addColorStop(0.68, 'rgba(255, 255, 255, 0.12)');
    rg.addColorStop(1, 'rgba(255, 255, 255, 0)');
    ctx.fillStyle = rg;
    ctx.beginPath();
    ctx.arc(cx, cy, radius, 0, Math.PI * 2);
    ctx.fill();
    const guide = css(blendArgb(this.cc.guidelines, '#FF000000', 0.25), 0.65);
    ctx.strokeStyle = guide;
    ctx.lineWidth = 0.75 * d;
    ctx.beginPath();
    ctx.moveTo(cx - radius, cy);
    ctx.lineTo(cx + radius, cy);
    ctx.moveTo(cx, cy - radius);
    ctx.lineTo(cx, cy + radius);
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(cx, cy, radius, 0, Math.PI * 2);
    ctx.stroke();
    const p = this.wheelPoint(i).normalized();
    const px = cx + p.x * radius;
    const py = cy + p.y * radius;
    const pr = Math.min(5 * d, radius * 0.085);
    const dist = Math.sqrt(p.x * p.x + p.y * p.y);
    let color = this.cc.luma;
    if (dist >= 0.01) {
      const pos = (Math.atan2(p.y, p.x) / (2 * Math.PI) + 0.25 + 1) % 1;
      color = this.cc.gradientAt(hues, pos);
    }
    ctx.fillStyle = 'rgba(0, 0, 0, 0.65)';
    ctx.beginPath();
    ctx.arc(px, py, pr + 2 * d, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = css(color);
    ctx.beginPath();
    ctx.arc(px, py, pr, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = '#FFFFFF';
    ctx.lineWidth = 1.5 * d;
    ctx.beginPath();
    ctx.arc(px, py, pr + d, 0, Math.PI * 2);
    ctx.stroke();
  }

  @Local wheelHeight: number = 0;

  updateWheel(i: number, x: number, y: number): void {
    const radius = Math.max(Math.min(this.wheelSize, this.wheelHeight) / 2, 1);
    const p = new WheelPoint((x - this.wheelSize / 2) / radius, (y - this.wheelHeight / 2) / radius).normalized();
    const w = this.wheels.copy();
    if (i === 0) {
      w.shadows = p;
    } else if (i === 1) {
      w.midtones = p;
    } else {
      w.highlights = p;
    }
    this.applyWheels(w);
    this.paintWheel(i);
  }

  applyWheels(w: ColorWheels): void {
    this.wheels = w.normalized();
    this.state.wheels = this.wheels.copy();
    this.emit();
  }

  @Builder
  Wheel(i: number, title: string) {
    Column({ space: 3 }) {
      Text(title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .fontColor(this.colors.onSurface)
      Canvas(this.wheelCtx[i])
        .width('100%')
        .layoutWeight(1)
        .onReady(() => this.paintWheel(i))
        .onAreaChange((_o: Area, n: Area) => {
          this.wheelSize = Number(n.width);
          this.wheelHeight = Number(n.height);
          this.paintWheel(i);
        })
        .onTouch((e: TouchEvent) => {
          const t = e.touches[0] ?? e.changedTouches[0];
          if (t !== undefined && (e.type === TouchType.Down || e.type === TouchType.Move)) {
            this.updateWheel(i, t.x, t.y);
          }
        })
        .gesture(PanGesture({ distance: 1 }))
    }
    .layoutWeight(1)
    .height('100%')
  }

  @Builder
  WheelsPane() {
    Column({ space: 4 }) {
      Row({ space: 3 }) {
        this.Wheel(0, tr('shadows'))
        this.Wheel(1, tr('midtones'))
        this.Wheel(2, tr('highlights'))
      }
      .width('100%')
      .layoutWeight(1)

      EnhancedSlider({
        value: this.wheels.edges,
        min: 0,
        max: 1,
        steps: 14,
        onValue: (v: number) => {
          const w = this.wheels.copy();
          w.edges = v;
          this.applyWheels(w);
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 3, right: 3, top: 5, bottom: 5 })
  }

  // ------------------------------------------------------------------------------------------ controls

  @Builder
  ChannelChip(type: number) {
    Row({ space: 6 }) {
      Row()
        .width(16)
        .height(6)
        .borderRadius(3)
        .backgroundColor(this.cc.gradient(this.editorType, type) === undefined ?
        this.cc.chipColor(this.editorType, type) : Color.Transparent)
        .linearGradient(this.cc.gradient(this.editorType, type) !== undefined && this.editorType === ET_LAB ? {
          angle: 90,
          colors: (this.cc.gradient(this.editorType, type) ?? []).map((c: string, i: number) =>
          [c, i] as [ResourceColor, number])
        } : undefined)
      Text(this.typeInfo().channelNames[type] ?? '')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
    }
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .height(36)
    .borderRadius(18)
    .backgroundColor(this.curveType === type ? blendArgb(this.colors.surfaceContainerHigh,
      this.cc.chipColor(this.editorType, type), this.colors.isDark ? 0.32 : 0.18) : this.colors.surfaceContainerHigh)
    .linearGradient(this.curveType === type && this.editorType === ET_LAB && type > 0 ? {
      angle: 90,
      colors: (this.cc.gradient(this.editorType, type) ?? []).map((c: string, i: number) =>
      [blendArgb(this.colors.surfaceContainerHigh, c, this.colors.isDark ? 0.32 : 0.18), i] as [ResourceColor, number])
    } : undefined)
    .onClick(() => this.setCurveType(type))
  }

  @Builder
  TypeMenu() {
    Scroll() {
      Column({ space: 4 }) {
        ForEach(EDITOR_TYPES, (t: EditorType, index: number) => {
          Row() {
            Text(t.title)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.editorType === t.ordinal ? this.colors.onSecondary : this.colors.onSurface)
            if (this.applied[t.ordinal]) {
              Row()
                .width(6)
                .height(6)
                .borderRadius(3)
                .margin({ left: 8 })
                .backgroundColor(this.editorType === t.ordinal ? this.colors.onSecondary : this.colors.tertiary)
            }
          }
          .width(150)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .borderRadius(byIndex(index, EDITOR_TYPES.length, 16, 4))
          .backgroundColor(this.editorType === t.ordinal ? this.colors.secondary :
            (this.applied[t.ordinal] ? blendArgb(this.colors.surfaceContainerHigh, this.colors.tertiaryContainer, 0.52) :
            this.colors.surfaceContainerHigh))
          .onClick(() => {
            this.showTypeMenu = false;
            setTimeout(() => this.setEditorType(t.ordinal), 300);
          })
        }, (t: EditorType) => `${t.ordinal}`)
      }
      .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    }
    .scrollBar(BarState.Off)
  }

  @Builder
  ScopeMenu() {
    Column({ space: 4 }) {
      ForEach(this.scopeEntries(), (s: number, index: number) => {
        Text(this.scopeTitle(s))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.activeScope() === s ? this.colors.onTertiary : this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .width(150)
          .height(40)
          .borderRadius(byIndex(index, this.scopeEntries().length, 16, 4))
          .backgroundColor(this.activeScope() === s ? this.colors.tertiary : this.colors.surfaceContainerHigh)
          .onClick(() => {
            this.showScopeMenu = false;
            this.scopeType = s;
            this.startHistogram();
            this.renderScopeImage();
            this.draw();
          })
      }, (s: number) => `${s}`)
    }
    .padding(8)
  }

  scopeEntries(): number[] {
    return this.typeInfo().usesHistogram ? [SCOPE_NONE, SCOPE_HISTOGRAM, SCOPE_WAVEFORM, SCOPE_VECTORSCOPE] :
      [SCOPE_NONE, SCOPE_WAVEFORM, SCOPE_VECTORSCOPE];
  }

  scopeTitle(s: number): string {
    return s === SCOPE_NONE ? tr('none') : (s === SCOPE_HISTOGRAM ? tr('histogram') :
      (s === SCOPE_WAVEFORM ? tr('waveform') : tr('vectorscope')));
  }

  @Builder
  EditorTypeButton() {
    Row() {
      Text(this.typeInfo().title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSecondaryContainer)
      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSecondaryContainer })
        .margin({ left: 4 })
        .offset({ x: 4 })
    }
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .borderRadius(12)
    .backgroundColor(this.colors.secondaryContainer)
    .onClick(() => {
      this.showTypeMenu = true;
    })
    .bindPopup(this.showTypeMenu, {
      builder: () => {
        this.TypeMenu()
      },
      placement: Placement.Bottom,
      popupColor: this.colors.surfaceContainerHighest,
      enableArrow: false,
      radius: 24,
      backgroundBlurStyle: BlurStyle.NONE,
      onStateChange: (e) => {
        if (!e.isVisible) {
          this.showTypeMenu = false;
        }
      }
    })
  }

  @Builder
  ScopeButton() {
    Stack() {
      AppIcon({
        name: 'Outlined.AreaChart',
        color: this.activeScope() !== SCOPE_NONE ? this.colors.onTertiaryContainer : this.colors.onSurface
      })
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor(this.activeScope() !== SCOPE_NONE ? this.colors.tertiaryContainer :
    this.colors.surfaceContainerHigh)
    .onClick(() => {
      this.showScopeMenu = true;
    })
    .bindPopup(this.showScopeMenu, {
      builder: () => {
        this.ScopeMenu()
      },
      placement: Placement.Bottom,
      popupColor: this.colors.surfaceContainerHighest,
      enableArrow: false,
      radius: 24,
      backgroundBlurStyle: BlurStyle.NONE,
      onStateChange: (e) => {
        if (!e.isVisible) {
          this.showScopeMenu = false;
        }
      }
    })
  }

  @Builder
  ActionButtons() {
    Row({ space: 6 }) {
      Stack() {
        AppIcon({ name: 'Outlined.DeleteSweep', color: this.colors.onErrorContainer })
          .opacity(this.canReset ? 1 : 0.38)
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.canReset ? hexAlpha(this.colors.errorContainer, 0.5) : Color.Transparent)
      .accessibilityText(tr('reset'))
      .onClick(() => this.resetActive())

      if (this.editorType !== ET_COLOR_WHEELS) {
        Stack() {
          AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onErrorContainer })
            .opacity(this.canDelete ? 1 : 0.38)
        }
        .width(40)
        .height(40)
        .borderRadius(20)
        .backgroundColor(this.canDelete ? this.colors.errorContainer : Color.Transparent)
        .accessibilityText(tr('remove'))
        .onClick(() => this.deleteSelected())
      }
    }
  }

  @Builder
  Controls() {
    if (this.typeInfo().channelCount > 1) {
      Column({ space: 6 }) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center, space: {
          main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6)
        } }) {
          ForEach(this.typeInfo().channelNames, (_n: string, i: number) => {
            this.ChannelChip(i)
          }, (n: string, i: number) => `${this.editorType}_${i}_${this.curveType}`)
        }
        .width('100%')

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center, space: {
          main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6)
        } }) {
          this.EditorTypeButton()
          this.ScopeButton()
          this.ActionButtons()
        }
        .width('100%')
      }
      .width('100%')
    } else {
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center, space: {
        main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6)
      } }) {
        this.EditorTypeButton()
        if (this.editorType !== ET_COLOR_WHEELS) {
          this.ScopeButton()
        }
        this.ActionButtons()
      }
      .width('100%')
    }
  }

  build() {
    Column({ space: 12 }) {
      Stack() {
        if (this.editorType === ET_COLOR_WHEELS) {
          Column() {
            this.WheelsPane()
          }
          .width('100%')
          .height('100%')
          .padding(8)
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(220) }))
        } else {
          if (this.scopePm !== undefined &&
            (this.activeScope() === SCOPE_WAVEFORM || this.activeScope() === SCOPE_VECTORSCOPE)) {
            Image(this.scopePm)
              .width('100%')
              .height('100%')
              .opacity(0.5)
              .objectFit(ImageFit.Fill)
              .borderRadius(4)
              .transition(TransitionEffect.OPACITY.animation({ duration: motion(220) }))
          }
          Canvas(this.ctx)
            .width(this.areaW + OVERFLOW * 2)
            .height(EDITOR_HEIGHT + OVERFLOW * 2)
            .position({ x: -OVERFLOW, y: -OVERFLOW })
            .zIndex(1)
            .onReady(() => this.draw())
            .onTouch((e: TouchEvent) => this.onGraphTouch(e))
            .gesture(PanGesture({ distance: 1 }))
        }
      }
      .width('100%')
      .height(EDITOR_HEIGHT)
      .borderRadius(4)
      // without the container (Single Edit) the graph stands on surfaceContainerHigh like the source
      .backgroundColor(this.edgePadding === 0 ? this.colors.surfaceContainerHigh : this.colors.surface)
      .onAreaChange((_o: Area, n: Area) => {
        const w = Number(n.width);
        if (w !== this.areaW) {
          this.areaW = w;
          setTimeout(() => {
            this.draw();
            this.renderScopeImage();
          }, 0);
        }
      })

      this.Controls()
    }
    .width('100%')
    .padding(this.edgePadding)
  }
}
