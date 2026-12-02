// Rendering of the draw feature with the system drawing API, used both for the on-screen canvas (DrawModifier) and
// for the full-size output: ports of rememberPaint / asPathEffect (DrawUtils), UiPathPaintCanvasAction,
// AndroidImageDrawApplier, PathHelper, FloodFill, drawRepeatedTextOnPath / drawRepeatedBitmapOnPath.
// WarpEngine and the spot-heal inpainting are own implementations (the source uses native libraries).
import { drawing, common2D, effectKit } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import { taskpool, util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import {
  DM_CUSTOM, DM_HIGHLIGHTER, DM_IMAGE, DM_NEON, DM_PIXELATION, DM_PRIVACY_BLUR, DM_SPOT_HEAL, DM_TEXT, DM_WARP,
  DrawLineStyle, DrawMode, DrawPathMode, LS_DASHED, LS_DOT_DASHED, LS_STAMPED, LS_ZIGZAG, PathPaint, PM_DOUBLE_LINE_POINTING_ARROW,
  PM_DOUBLE_POINTING_ARROW, PM_LINE_POINTING_ARROW, PM_POINTING_ARROW, ptToPx, WARP_GROW, WARP_MIXING, WARP_MOVE,
  WARP_SHRINK, WARP_SWIRL_CCW, WARP_SWIRL_CW
} from './DrawTypes';
import { applyChain, ChainStep } from '../filters/FilterTask';
import { iconShapeEntries, scaledCommands } from '../IconShapes';
import { BUNDLED_FONT_FILES } from './DrawFonts';

export function c2d(argb: number): common2D.Color {
  return { alpha: (argb >>> 24) & 255, red: (argb >>> 16) & 255, green: (argb >>> 8) & 255, blue: argb & 255 };
}

export function withAlpha(argb: number, alpha: number): number {
  return ((Math.round(Math.max(0, Math.min(1, alpha)) * 255) << 24) | (argb & 0xFFFFFF)) >>> 0;
}

export function alphaOf(argb: number): number {
  return ((argb >>> 24) & 255) / 255;
}

// BlurMaskFilter radius -> sigma (Skia's convertRadiusToSigma)
function sigmaOf(radius: number): number {
  return radius > 0 ? radius * 0.57735 + 0.5 : 0;
}

export async function newPixelMap(w: number, h: number): Promise<image.PixelMap> {
  return image.createPixelMap(new ArrayBuffer(Math.max(1, w) * Math.max(1, h) * 4), {
    size: { width: Math.max(1, w), height: Math.max(1, h) },
    srcPixelFormat: image.PixelMapFormat.BGRA_8888,
    pixelFormat: image.PixelMapFormat.BGRA_8888,
    editable: true,
    alphaType: image.AlphaType.PREMUL
  });
}

export function readBgra(pm: image.PixelMap): ArrayBuffer {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(w * h * 4);
  pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  return buf;
}

export async function pixelMapFromBgra(buf: ArrayBuffer, w: number, h: number): Promise<image.PixelMap> {
  return image.createPixelMap(buf, {
    size: { width: w, height: h },
    srcPixelFormat: image.PixelMapFormat.BGRA_8888,
    pixelFormat: image.PixelMapFormat.BGRA_8888,
    editable: true,
    alphaType: image.AlphaType.PREMUL
  });
}

// ------------------------------------------------------------------------------------------- resources

// image brush bitmaps and typefaces, loaded on demand; `onChange` redraws once something arrived
export class DrawResources {
  images: Map<string, image.PixelMap> = new Map();
  loading: Set<string> = new Set();
  typefaces: Map<string, drawing.Typeface> = new Map();
  effects: Map<string, image.PixelMap> = new Map();
  onChange: () => void = () => {
  };

  imageKey(data: string, size: number): string {
    return `${data}@${size}`;
  }

  brushImage(data: string, size: number): image.PixelMap | undefined {
    const key = this.imageKey(data, size);
    const pm = this.images.get(key);
    if (pm === undefined && !this.loading.has(key)) {
      this.loading.add(key);
      loadBrushImage(data, size).then((p: image.PixelMap | undefined) => {
        this.loading.delete(key);
        if (p) {
          this.images.set(key, p);
          this.onChange();
        }
      });
    }
    return pm;
  }

  async preloadImage(data: string, size: number): Promise<void> {
    const key = this.imageKey(data, size);
    if (!this.images.has(key)) {
      const p = await loadBrushImage(data, size);
      if (p) {
        this.images.set(key, p);
      }
    }
  }

  typeface(fontKey: string): drawing.Typeface | undefined {
    if (fontKey.length === 0 || fontKey === '0') {
      return undefined;
    }
    const cached = this.typefaces.get(fontKey);
    if (cached !== undefined) {
      return cached;
    }
    try {
      let tf: drawing.Typeface | undefined = undefined;
      const bundled = BUNDLED_FONT_FILES.get(fontKey);
      if (bundled !== undefined) {
        tf = drawing.Typeface.makeFromRawFile($rawfile(bundled));
      } else {
        const at = fontKey.indexOf(':');
        if (at > 0) {
          tf = drawing.Typeface.makeFromFile(fontKey.substring(at + 1));
        }
      }
      if (tf) {
        this.typefaces.set(fontKey, tf);
      }
      return tf;
    } catch (e) {
      return undefined;
    }
  }
}

// the brush image decoded to fit size x size (Coil .size(px))
export async function loadBrushImage(data: string, size: number): Promise<image.PixelMap | undefined> {
  try {
    let bytes: Uint8Array;
    if (data.indexOf('://') < 0) {
      const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
      const raw = ctx.resourceManager.getRawFileContentSync(data);
      bytes = new Uint8Array(raw.length);
      bytes.set(raw);
    } else {
      const file = fs.openSync(data, fs.OpenMode.READ_ONLY);
      const len = fs.statSync(file.fd).size;
      const buf = new ArrayBuffer(len);
      fs.readSync(file.fd, buf);
      fs.closeSync(file);
      bytes = new Uint8Array(buf);
    }
    const src = image.createImageSource(sizedSvg(bytes, size).buffer as ArrayBuffer);
    const info = await src.getImageInfo();
    const iw = Math.max(1, info.size.width);
    const ih = Math.max(1, info.size.height);
    const k = Math.max(1, size) / Math.max(iw, ih);
    const pm = await src.createPixelMap({
      desiredSize: { width: Math.max(1, Math.round(iw * k)), height: Math.max(1, Math.round(ih * k)) },
      editable: true
    });
    src.release();
    return pm;
  } catch (e) {
    return undefined;
  }
}

// The system SVG decoder needs width/height on the root element; emoji SVGs only carry a viewBox (Coil sizes them
// from it), so the size is added from the viewBox aspect.
export function sizedSvg(bytes: Uint8Array, size: number): Uint8Array {
  const head = util.TextDecoder.create('utf-8').decodeToString(bytes.subarray(0, Math.min(bytes.length, 2048)));
  const at = head.indexOf('<svg');
  if (at < 0) {
    return bytes;
  }
  const end = head.indexOf('>', at);
  const tag = end > at ? head.substring(at, end) : head.substring(at);
  if (/\swidth\s*=/.test(tag)) {
    return bytes;
  }
  let vw = 1;
  let vh = 1;
  const vb = /viewBox\s*=\s*["']\s*[-\d.]+[\s,]+[-\d.]+[\s,]+([\d.]+)[\s,]+([\d.]+)/.exec(tag);
  if (vb) {
    vw = Math.max(1e-3, parseFloat(vb[1]));
    vh = Math.max(1e-3, parseFloat(vb[2]));
  }
  const k = Math.max(1, size) / Math.max(vw, vh);
  const text = util.TextDecoder.create('utf-8').decodeToString(bytes);
  const i = text.indexOf('<svg');
  const patched = text.substring(0, i + 4) + ` width="${Math.max(1, Math.round(vw * k))}" height="${Math.max(1,
    Math.round(vh * k))}"` + text.substring(i + 4);
  return new util.TextEncoder().encodeInto(patched);
}

// ------------------------------------------------------------------------------------------- paints

// DrawLineStyle.asPathEffect
export function lineStyleEffect(ls: DrawLineStyle, w: number, h: number, sw: number): drawing.PathEffect | null {
  const s = Math.max(0.5, sw);
  try {
    switch (ls.kind) {
      case LS_DASHED:
        return drawing.PathEffect.createDashPathEffect([Math.max(0.01, ptToPx(ls.size, w, h)),
          Math.max(0.01, ptToPx(ls.gap, w, h) + s)], 0);
      case LS_DOT_DASHED:
        return drawing.PathEffect.createDashPathEffect([s * 4, s * 2, s / 4, s * 2], 0);
      case LS_STAMPED: {
        const list = iconShapeEntries();
        const def = list[ls.shape >= 0 && ls.shape < list.length - 1 ? ls.shape : 9];
        const p = new drawing.Path();
        p.buildFromSvgString(scaledCommands(def, s, s));
        return drawing.PathEffect.createPathDashEffect(p, ptToPx(ls.spacing, w, h) + s, 0,
          drawing.PathDashStyle.MORPH);
      }
      case LS_ZIGZAG: {
        const zw = s / ls.heightRatio;
        const p = new drawing.Path();
        p.moveTo(0, 0);
        p.lineTo(s / 2, s / 2);
        p.lineTo(s, 0);
        p.lineTo(s, zw);
        p.lineTo(s / 2, s / 2 + zw);
        p.lineTo(0, zw);
        p.offset(-s / 4, -s / 4);
        return drawing.PathEffect.createPathDashEffect(p, s, 0, drawing.PathDashStyle.MORPH);
      }
      default:
        return null;
    }
  } catch (e) {
    return null;
  }
}

// a stroke pen / fill brush set up like rememberPaint for a normal (pen / neon / highlighter / text / image) path
class Paint {
  fill: boolean = false;
  strokeWidth: number = 1;
  square: boolean = false;
  color: number = 0xFF000000;
  effect: drawing.PathEffect | null = null;
  softness: number = 0;
  neonColor: number = -1;
  neonRadius: number = 0;
  clear: boolean = false;
  shader: drawing.ShaderEffect | null = null;

  draw(canvas: drawing.Canvas, path: drawing.Path): void {
    if (this.neonColor !== -1) {
      // setShadowLayer(radius, 0, 0, colour): the blurred copy in the shadow colour under the white stroke
      const glow = new Paint();
      glow.fill = this.fill;
      glow.strokeWidth = this.strokeWidth;
      glow.square = this.square;
      glow.effect = this.effect;
      glow.color = this.neonColor;
      glow.softness = Math.max(0.01, this.neonRadius);
      glow.draw(canvas, path);
      const core = new Paint();
      core.fill = this.fill;
      core.strokeWidth = this.strokeWidth;
      core.square = this.square;
      core.effect = this.effect;
      core.color = this.color;
      core.draw(canvas, path);
      return;
    }
    if (this.fill) {
      const b = new drawing.Brush();
      this.setupBrush(b);
      canvas.attachBrush(b);
      canvas.drawPath(path);
      canvas.detachBrush();
    } else {
      const p = new drawing.Pen();
      p.setAntiAlias(true);
      p.setStrokeWidth(this.strokeWidth);
      p.setColor(c2d(this.color));
      if (this.square) {
        p.setCapStyle(drawing.CapStyle.SQUARE_CAP);
      } else {
        p.setCapStyle(drawing.CapStyle.ROUND_CAP);
        p.setJoinStyle(drawing.JoinStyle.ROUND_JOIN);
      }
      if (this.effect) {
        p.setPathEffect(this.effect);
      }
      if (this.clear) {
        p.setBlendMode(drawing.BlendMode.CLEAR);
      }
      if (this.shader) {
        p.setShaderEffect(this.shader);
      }
      if (this.neonColor !== -1) {
        p.setShadowLayer(drawing.ShadowLayer.create(Math.max(0.01, this.neonRadius), 0, 0, c2d(this.neonColor)));
      } else if (this.softness > 0) {
        p.setMaskFilter(drawing.MaskFilter.createBlurMaskFilter(drawing.BlurType.NORMAL, sigmaOf(this.softness)));
      }
      canvas.attachPen(p);
      canvas.drawPath(path);
      canvas.detachPen();
    }
  }

  setupBrush(b: drawing.Brush): void {
    b.setAntiAlias(true);
    b.setColor(c2d(this.color));
    if (this.clear) {
      b.setBlendMode(drawing.BlendMode.CLEAR);
    }
    if (this.shader) {
      b.setShaderEffect(this.shader);
    }
    if (this.neonColor !== -1) {
      b.setShadowLayer(drawing.ShadowLayer.create(Math.max(0.01, this.neonRadius), 0, 0, c2d(this.neonColor)));
    } else if (this.softness > 0) {
      b.setMaskFilter(drawing.MaskFilter.createBlurMaskFilter(drawing.BlurType.NORMAL, sigmaOf(this.softness)));
    }
  }
}

// rememberPaint / the applier's paint for a path drawn with drawColor (not a path effect)
function paintFor(pp: PathPaint, w: number, h: number): Paint {
  const p = new Paint();
  const mode = pp.drawMode;
  const pm = pp.pathMode;
  const sw = pm.strokePx(pp.strokeWidth, w, h);
  if (mode.kind !== DM_TEXT && mode.kind !== DM_IMAGE) {
    p.effect = lineStyleEffect(pp.lineStyle, w, h, ptToPx(pp.strokeWidth, w, h));
  }
  if (pp.isErasing) {
    p.clear = true;
    p.strokeWidth = ptToPx(pp.strokeWidth, w, h);
  } else if (mode.kind !== DM_TEXT) {
    if (pm.isFilled()) {
      p.fill = true;
    } else {
      p.strokeWidth = sw;
      p.square = mode.kind === DM_HIGHLIGHTER || pm.isSharpEdge();
    }
  }
  p.color = pp.drawColor;
  if (mode.kind === DM_NEON && !pp.isErasing) {
    p.color = 0xFFFFFFFF;
    p.neonColor = withAlpha(pp.drawColor, 0.8);
    p.neonRadius = ptToPx(pp.brushSoftness, w, h);
  } else if (pp.brushSoftness > 0) {
    p.softness = ptToPx(pp.brushSoftness, w, h);
  }
  return p;
}

// pathEffectPaint: CLEAR in the source (the inverse is cleared); here the effect image is drawn through the path
function effectPaint(pp: PathPaint, w: number, h: number, effect: image.PixelMap): Paint {
  const p = new Paint();
  if (pp.pathMode.isFilled()) {
    p.fill = true;
  } else {
    p.strokeWidth = ptToPx(pp.strokeWidth, w, h);
    p.square = pp.pathMode.isSharpEdge();
  }
  p.color = 0xFFFFFFFF;
  p.shader = drawing.ShaderEffect.createImageShader(effect, drawing.TileMode.CLAMP, drawing.TileMode.CLAMP,
    new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR), null);
  return p;
}

// ------------------------------------------------------------------------------------------- text / image on path

function codePoints(text: string): string[] {
  const out: string[] = [];
  let i = 0;
  while (i < text.length) {
    const c = text.charCodeAt(i);
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < text.length) {
      out.push(text.substring(i, i + 2));
      i += 2;
    } else {
      out.push(text.substring(i, i + 1));
      i++;
    }
  }
  return out;
}

export function measureText(text: string, font: drawing.Font): number {
  let w = 0;
  codePoints(text).forEach((ch: string) => {
    w += font.measureSingleCharacter(ch);
  });
  return w;
}

// Canvas.drawTextOnPath(text, path, hOffset, 0, paint): each glyph on the path at its advance, turned along it
function drawTextOnPath(canvas: drawing.Canvas, text: string, path: drawing.Path, hOffset: number,
  font: drawing.Font): void {
  const len = path.getLength(false);
  let d = hOffset;
  const pos: common2D.Point = { x: 0, y: 0 };
  const tan: common2D.Point = { x: 0, y: 0 };
  for (const ch of codePoints(text)) {
    const adv = font.measureSingleCharacter(ch);
    const mid = d + adv / 2;
    if (mid > len) {
      break;
    }
    if (mid >= 0 && path.getPositionAndTangent(false, mid, pos, tan)) {
      const deg = Math.atan2(tan.y, tan.x) * 180 / Math.PI;
      canvas.save();
      canvas.translate(pos.x, pos.y);
      canvas.rotate(deg, 0, 0);
      canvas.drawSingleCharacter(ch, font, -adv / 2, 0);
      canvas.restore();
    }
    d += adv;
  }
}

function drawRepeatedTextOnPath(canvas: drawing.Canvas, text: string, path: drawing.Path, font: drawing.Font,
  interval: number): void {
  const pathLength = path.getLength(false);
  const textWidth = measureText(text, font);
  if (textWidth + interval <= 0) {
    return;
  }
  const fullRepeats = Math.floor(pathLength / (textWidth + interval));
  const remainingLength = pathLength - fullRepeats * (textWidth + interval);
  let distance = 0;
  for (let i = 0; i < fullRepeats; i++) {
    drawTextOnPath(canvas, text, path, distance, font);
    distance += textWidth + interval;
  }
  if (remainingLength > 0) {
    const ratio = (textWidth + interval - remainingLength) / (textWidth + interval);
    const endOffset = Math.max(0, text.length - Math.trunc(text.length * ratio));
    drawTextOnPath(canvas, text.substring(0, endOffset), path, distance, font);
  }
}

function drawRepeatedBitmapOnPath(canvas: drawing.Canvas, bmp: image.PixelMap, path: drawing.Path, alpha: number,
  interval: number): void {
  const len = path.getLength(false);
  const info = bmp.getImageInfoSync();
  const bw = info.size.width;
  const bh = info.size.height;
  const pos: common2D.Point = { x: 0, y: 0 };
  const tan: common2D.Point = { x: 0, y: 0 };
  const brush = new drawing.Brush();
  brush.setAlpha(Math.round(alpha * 255));
  canvas.attachBrush(brush);
  let distance = 0;
  let guard = 0;
  while (distance < len && guard++ < 20000) {
    if (path.getPositionAndTangent(false, Math.max(0, distance), pos, tan)) {
      const deg = Math.atan2(tan.y, tan.x) * 180 / Math.PI;
      canvas.save();
      canvas.translate(pos.x, pos.y);
      canvas.rotate(deg, 0, 0);
      // matrix: translate(-w/2, -h/2), rotate, translate(w/2, h/2)
      canvas.rotate(deg, bw / 2, bh / 2);
      canvas.drawImage(bmp, 0, 0);
      canvas.restore();
    }
    if (interval < 0 && distance + bw < 0) {
      break;
    }
    distance += Math.max(1, bw + interval);
  }
  canvas.detachBrush();
}

function textFont(pp: PathPaint, w: number, h: number, res: DrawResources): drawing.Font {
  const font = new drawing.Font();
  font.setSize(Math.max(1, pp.pathMode.strokePx(pp.strokeWidth, w, h)));
  const tf = res.typeface(pp.drawMode.fontKey);
  if (tf) {
    font.setTypeface(tf);
  }
  return font;
}

// ------------------------------------------------------------------------------------------- one path

export function effectKey(pp: PathPaint, w: number, h: number): string {
  return `${pp.id}@${w}x${h}`;
}

export function needsEffect(pp: PathPaint): boolean {
  return !pp.isErasing && (pp.drawMode.isPathEffect() || pp.drawMode.kind === DM_SPOT_HEAL ||
    pp.drawMode.kind === DM_WARP);
}

// UiPathPaintCanvasAction: draws one path into the drawing layer of a w x h canvas
export function drawPathPaint(canvas: drawing.Canvas, pp: PathPaint, w: number, h: number,
  res: DrawResources): boolean {
  const mode = pp.drawMode;
  if (needsEffect(pp)) {
    const eff = res.effects.get(effectKey(pp, w, h));
    if (eff === undefined) {
      return false;
    }
    if (mode.kind === DM_WARP) {
      canvas.drawImage(eff, 0, 0);
    } else {
      effectPaint(pp, w, h, eff).draw(canvas, pp.scaledPath(w, h));
    }
    return true;
  }
  drawStyledPath(canvas, pp, pp.scaledPath(w, h), w, h, res);
  return true;
}

// the live / committed path with drawColor (pen, neon, highlighter, text, image, eraser, outlined fill)
export function drawStyledPath(canvas: drawing.Canvas, pp: PathPaint, path: drawing.Path, w: number, h: number,
  res: DrawResources): void {
  const mode = pp.drawMode;
  const paint = paintFor(pp, w, h);
  if (mode.kind === DM_TEXT && !pp.isErasing) {
    const font = textFont(pp, w, h, res);
    const b = new drawing.Brush();
    paint.fill = true;
    paint.setupBrush(b);
    canvas.attachBrush(b);
    if (mode.isRepeated) {
      drawRepeatedTextOnPath(canvas, mode.text, path, font, ptToPx(mode.repeatingInterval, w, h));
    } else if (mode.text.length > 0 && !path.isEmpty()) {
      drawTextOnPath(canvas, mode.text, path, 0, font);
    }
    canvas.detachBrush();
  } else if (mode.kind === DM_IMAGE && !pp.isErasing) {
    const size = Math.max(1, Math.round(pp.pathMode.strokePx(pp.strokeWidth, w, h)));
    const bmp = res.brushImage(mode.imageData, size);
    if (bmp) {
      drawRepeatedBitmapOnPath(canvas, bmp, path, alphaOf(pp.drawColor), ptToPx(mode.repeatingInterval, w, h));
    }
  } else if (pp.pathMode.isOutlined() && !pp.isErasing) {
    if (pp.pathMode.hasFill) {
      const fillPaint = paintFor(pp, w, h);
      fillPaint.fill = true;
      fillPaint.effect = null;
      fillPaint.color = alphaOf(pp.pathMode.fillColor) >= 1 ?
      withAlpha(pp.pathMode.fillColor, alphaOf(pp.drawColor)) : pp.pathMode.fillColor;
      if (mode.kind === DM_NEON) {
        fillPaint.color = 0xFFFFFFFF;
      }
      fillPaint.draw(canvas, path);
    }
    paint.draw(canvas, path);
  } else {
    paint.draw(canvas, path);
  }
}

// the in-progress path of a path-effect brush: the filtered image through the path
export function drawEffectLive(canvas: drawing.Canvas, pp: PathPaint, path: drawing.Path, w: number, h: number,
  effect: image.PixelMap): void {
  effectPaint(pp, w, h, effect).draw(canvas, path);
}

// the in-progress spot-heal path: red at 50 %
export function drawSpotHealLive(canvas: drawing.Canvas, pp: PathPaint, path: drawing.Path, w: number,
  h: number): void {
  const p = paintFor(pp, w, h);
  p.effect = null;
  p.softness = 0;
  p.neonColor = -1;
  p.color = 0x80FF0000;
  p.draw(canvas, path);
}

// ------------------------------------------------------------------------------------------- composite / effects

// image (scaled to w x h) + the drawing layer (background colour + paths [0, upto))
export async function composite(base: image.PixelMap | undefined, bg: number, paths: PathPaint[], upto: number,
  w: number, h: number, res: DrawResources): Promise<image.PixelMap> {
  const pm = await newPixelMap(w, h);
  const canvas = new drawing.Canvas(pm);
  if (base) {
    const info = base.getImageInfoSync();
    if (info.size.width === w && info.size.height === h) {
      canvas.drawImage(base, 0, 0);
    } else {
      canvas.drawImageRect(base, { left: 0, top: 0, right: w, bottom: h },
        new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    }
  }
  canvas.saveLayer(null, null);
  if (((bg >>> 24) & 255) > 0) {
    canvas.drawColor(c2d(bg));
  }
  for (let i = 0; i < upto && i < paths.length; i++) {
    drawPathPaint(canvas, paths[i], w, h, res);
  }
  canvas.restore();
  return pm;
}

// transformationsForMode: the filters of a path-effect brush on a canvas of w x h
export function effectSteps(mode: DrawMode, w: number, h: number): ChainStep[] {
  const m = Math.max(w, h);
  if (mode.kind === DM_PRIVACY_BLUR) {
    return [new ChainStep('StackBlur', [1, mode.blurRadius / 1000 * m])];
  }
  if (mode.kind === DM_PIXELATION) {
    return [new ChainStep('StackBlur', [1, 20 / 1000 * m]), new ChainStep('Pixelation', [mode.pixelSize / 1000 * m])];
  }
  if (mode.kind === DM_CUSTOM && mode.filter) {
    return [new ChainStep(mode.filter.spec.id, mode.filter.values)];
  }
  return [];
}

// the filtered image of a path-effect brush (`scale` = w / the image's full width, for the custom filter's values)
export async function pathEffectImage(src: image.PixelMap, mode: DrawMode, w: number, h: number,
  scale: number): Promise<image.PixelMap> {
  const m = Math.max(w, h);
  // NativeStackBlur: the GPU blur of effectKit (the JS stack blur took ~30 s on a 2 MP canvas)
  if (mode.kind === DM_PRIVACY_BLUR) {
    return effectKit.createEffect(src).blur(Math.max(1, mode.blurRadius / 1000 * m)).getEffectPixelMap();
  }
  if (mode.kind === DM_PIXELATION) {
    const blurred = await effectKit.createEffect(src).blur(Math.max(1, 20 / 1000 * m)).getEffectPixelMap();
    const buf = readBgra(blurred);
    blurred.release();
    pixelateBgra(new Uint8Array(buf), w, h, Math.max(1, mode.pixelSize / 1000 * m));
    return pixelMapFromBgra(buf, w, h);
  }
  const steps = effectSteps(mode, w, h);
  if (steps.length === 0) {
    return src;
  }
  return applyChain(src, steps, mode.kind === DM_CUSTOM ? scale : 1);
}

// Pixelation: each size x size block takes its mean colour
function pixelateBgra(px: Uint8Array, w: number, h: number, size: number): void {
  const s = Math.max(1, Math.round(size));
  for (let by = 0; by < h; by += s) {
    for (let bx = 0; bx < w; bx += s) {
      const ex = Math.min(w, bx + s);
      const ey = Math.min(h, by + s);
      let r = 0;
      let g = 0;
      let b = 0;
      let a = 0;
      let n = 0;
      for (let y = by; y < ey; y++) {
        let o = (y * w + bx) * 4;
        for (let x = bx; x < ex; x++) {
          r += px[o];
          g += px[o + 1];
          b += px[o + 2];
          a += px[o + 3];
          n++;
          o += 4;
        }
      }
      r = Math.round(r / n);
      g = Math.round(g / n);
      b = Math.round(b / n);
      a = Math.round(a / n);
      for (let y = by; y < ey; y++) {
        let o = (y * w + bx) * 4;
        for (let x = bx; x < ex; x++) {
          px[o] = r;
          px[o + 1] = g;
          px[o + 2] = b;
          px[o + 3] = a;
          o += 4;
        }
      }
    }
  }
}

// mask of a path (white on black), drawn like the spot-heal paint
async function pathMask(pp: PathPaint, w: number, h: number): Promise<ArrayBuffer> {
  const pm = await newPixelMap(w, h);
  const canvas = new drawing.Canvas(pm);
  canvas.drawColor(c2d(0xFF000000));
  const p = new Paint();
  if (pp.pathMode.isFilled()) {
    p.fill = true;
  } else {
    p.strokeWidth = ptToPx(pp.strokeWidth, w, h);
    p.square = pp.pathMode.isSharpEdge();
  }
  p.color = 0xFFFFFFFF;
  p.draw(canvas, pp.scaledPath(w, h));
  const buf = readBgra(pm);
  pm.release();
  return buf;
}

export async function spotHealImage(src: image.PixelMap, pp: PathPaint, w: number, h: number): Promise<image.PixelMap> {
  const mask = await pathMask(pp, w, h);
  const buf = readBgra(src);
  const out = await taskpool.execute(new taskpool.Task(inpaintTask, buf, w, h, mask)) as ArrayBuffer;
  return pixelMapFromBgra(out, w, h);
}

export async function warpImage(src: image.PixelMap, pp: PathPaint, w: number, h: number): Promise<image.PixelMap> {
  const buf = readBgra(src);
  const sx = w / pp.canvasW;
  const sy = h / pp.canvasH;
  const st = pp.drawMode.strokes.map((v: number, i: number) => i % 2 === 0 ? v * sx : v * sy);
  const out = await taskpool.execute(new taskpool.Task(warpTask, buf, w, h, st,
    ptToPx(pp.strokeWidth, w, h), pp.drawMode.strength, pp.drawMode.hardness, pp.drawMode.warpMode)) as ArrayBuffer;
  return pixelMapFromBgra(out, w, h);
}

// the effect of path `index` (its source = the composite of everything before it)
export async function computeEffect(base: image.PixelMap | undefined, bg: number, paths: PathPaint[], index: number,
  w: number, h: number, res: DrawResources, filterScale: number): Promise<image.PixelMap> {
  const pp = paths[index];
  const src = await composite(base, bg, paths, index, w, h, res);
  let out: image.PixelMap;
  if (pp.drawMode.kind === DM_SPOT_HEAL) {
    out = await spotHealImage(src, pp, w, h);
  } else if (pp.drawMode.kind === DM_WARP) {
    out = await warpImage(src, pp, w, h);
  } else {
    out = await pathEffectImage(src, pp.drawMode, w, h, filterScale);
  }
  if (out !== src) {
    src.release();
  }
  return out;
}

// AndroidImageDrawApplier.applyDrawToImage: the paths drawn on the full-size image (or a w x h background)
export async function applyDrawToImage(base: image.PixelMap | undefined, w: number, h: number, bg: number,
  paths: PathPaint[], isCancelled: () => boolean): Promise<image.PixelMap | undefined> {
  const res = new DrawResources();
  // background mode: the image is the background colour itself
  let img = base;
  if (!img) {
    img = await newPixelMap(w, h);
    new drawing.Canvas(img).drawColor(c2d(bg));
  }
  for (const pp of paths) {
    if (pp.drawMode.kind === DM_IMAGE && !pp.isErasing) {
      await res.preloadImage(pp.drawMode.imageData, Math.max(1, Math.round(pp.pathMode.strokePx(pp.strokeWidth, w, h))));
    }
  }
  for (let i = 0; i < paths.length; i++) {
    if (isCancelled()) {
      return undefined;
    }
    if (needsEffect(paths[i])) {
      res.effects.set(effectKey(paths[i], w, h), await computeEffect(img, bg, paths, i, w, h, res, 1));
    }
  }
  if (isCancelled()) {
    return undefined;
  }
  const out = await composite(img, bg, paths, paths.length, w, h, res);
  res.effects.forEach((pm: image.PixelMap) => pm.release());
  return out;
}

// ------------------------------------------------------------------------------------------- erase background

// the recovery shader: the original picture stretched over a w x h canvas
export function eraseShader(src: image.PixelMap | undefined, w: number, h: number): drawing.ShaderEffect | null {
  if (!src) {
    return null;
  }
  const info = src.getImageInfoSync();
  const m = new drawing.Matrix();
  m.setScale(w / Math.max(1, info.size.width), h / Math.max(1, info.size.height), 0, 0);
  return drawing.ShaderEffect.createImageShader(src, drawing.TileMode.CLAMP, drawing.TileMode.CLAMP,
    new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR), m);
}

// BitmapEraser / applyEraseToImage paint: CLEAR, or the original picture through the path while recovering
// (PathPaint.isErasing carries isRecoveryOn here, as UiPathPaint does in the source)
export function drawErasePath(canvas: drawing.Canvas, pp: PathPaint, path: drawing.Path, w: number, h: number,
  shader: drawing.ShaderEffect | null): void {
  erasePaint(pp, w, h, shader).draw(canvas, path);
}

function erasePaint(pp: PathPaint, w: number, h: number, shader: drawing.ShaderEffect | null): Paint {
  const p = new Paint();
  const pm = pp.pathMode;
  if (pm.isFilled()) {
    p.fill = true;
  } else {
    p.strokeWidth = pm.strokePx(pp.strokeWidth, w, h);
    p.square = pm.isSharpEdge();
  }
  p.color = 0xFF000000;
  if (pp.isErasing) {
    p.shader = shader;
  } else {
    p.clear = true;
  }
  if (pp.brushSoftness > 0) {
    p.softness = ptToPx(pp.brushSoftness, w, h);
  }
  return p;
}

// the picture (scaled to w x h) with the erase / recover paths applied
export async function eraseComposite(base: image.PixelMap, shader: drawing.ShaderEffect | null, paths: PathPaint[],
  w: number, h: number): Promise<image.PixelMap> {
  const pm = await newPixelMap(w, h);
  const canvas = new drawing.Canvas(pm);
  const info = base.getImageInfoSync();
  if (info.size.width === w && info.size.height === h) {
    canvas.drawImage(base, 0, 0);
  } else {
    canvas.drawImageRect(base, { left: 0, top: 0, right: w, bottom: h },
      new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  }
  for (const pp of paths) {
    drawErasePath(canvas, pp, pp.scaledPath(w, h), w, h, shader);
  }
  return pm;
}

// ------------------------------------------------------------------------------------------- PathHelper

export class Pt2 {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

function rotateVec(x: number, y: number, deg: number): Pt2 {
  const a = deg * Math.PI / 180;
  return new Pt2(x * Math.cos(a) - y * Math.sin(a), x * Math.sin(a) + y * Math.cos(a));
}

function positionAt(path: drawing.Path, d: number): Pt2 | undefined {
  const pos: common2D.Point = { x: 0, y: 0 };
  const tan: common2D.Point = { x: 0, y: 0 };
  const len = path.getLength(false);
  if (len <= 0) {
    return undefined;
  }
  if (!path.getPositionAndTangent(false, Math.max(0, Math.min(len, d)), pos, tan)) {
    return undefined;
  }
  return new Pt2(pos.x, pos.y);
}

export function pathEnd(path: drawing.Path): Pt2 | undefined {
  return positionAt(path, path.getLength(false));
}

function drawEndArrow(path: drawing.Path, sw: number, size: number, angle: number): void {
  const len = path.getLength(false);
  const pre = positionAt(path, len - sw * size) ?? new Pt2(0, 0);
  const last = positionAt(path, len) ?? new Pt2(0, 0);
  const vx = last.x - pre.x;
  const vy = last.y - pre.y;
  if (Math.abs(vx) < size * sw && Math.abs(vy) < size * sw && !(pre.x === 0 && pre.y === 0)) {
    const r1 = rotateVec(vx, vy, angle);
    const r2 = rotateVec(vx, vy, 360 - angle);
    path.lineTo(last.x + r1.x, last.y + r1.y);
    path.moveTo(last.x, last.y);
    path.lineTo(last.x + r2.x, last.y + r2.y);
  }
}

function drawStartArrow(path: drawing.Path, sw: number, size: number, angle: number): void {
  const first = positionAt(path, 0) ?? new Pt2(0, 0);
  const second = positionAt(path, sw * size) ?? new Pt2(0, 0);
  const vx = first.x - second.x;
  const vy = first.y - second.y;
  if (Math.abs(vx) < size * sw && Math.abs(vy) < size * sw && !(second.x === 0 && second.y === 0)) {
    const r1 = rotateVec(vx, vy, angle);
    const r2 = rotateVec(vx, vy, 360 - angle);
    path.moveTo(first.x, first.y);
    path.lineTo(first.x + r1.x, first.y + r1.y);
    path.moveTo(first.x, first.y);
    path.lineTo(first.x + r2.x, first.y + r2.y);
  }
}

// drawArrowsIfNeeded
export function drawArrowsIfNeeded(path: drawing.Path, pm: DrawPathMode, sw: number): void {
  const o = pm.ordinal;
  if (o === PM_DOUBLE_POINTING_ARROW || o === PM_DOUBLE_LINE_POINTING_ARROW) {
    drawEndArrow(path, sw, pm.sizeScale, pm.angle);
    drawStartArrow(path, sw, pm.sizeScale, pm.angle);
  } else if (o === PM_POINTING_ARROW || o === PM_LINE_POINTING_ARROW) {
    drawEndArrow(path, sw, pm.sizeScale, pm.angle);
  }
}

function rad(d: number): number {
  return d * Math.PI / 180;
}

export function polygonPath(down: Pt2, cur: Pt2, vertices: number, rotation: number, regular: boolean): drawing.Path {
  const top = Math.max(down.y, cur.y);
  const left = Math.min(down.x, cur.x);
  const bottom = Math.min(down.y, cur.y);
  const right = Math.max(down.x, cur.x);
  const width = right - left;
  const height = bottom - top;
  const cx = (left + right) / 2;
  const cy = (top + bottom) / 2;
  const radius = Math.min(width, height) / 2;
  const p = new drawing.Path();
  if (regular) {
    const step = 360 / vertices;
    const start = rotation - 270;
    p.moveTo(cx + radius * Math.cos(rad(start)), cy + radius * Math.sin(rad(start)));
    for (let i = 1; i < vertices; i++) {
      const a = start + i * step;
      p.lineTo(cx + radius * Math.cos(rad(a)), cy + radius * Math.sin(rad(a)));
    }
  } else {
    for (let i = 0; i < vertices; i++) {
      const a = i * (360 / vertices) + rotation - 270;
      const x = cx + width / 2 * Math.cos(rad(a));
      const y = cy + height / 2 * Math.sin(rad(a));
      if (i === 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
  }
  p.close();
  return p;
}

export function starPath(down: Pt2, cur: Pt2, vertices: number, inner: number, rotation: number,
  regular: boolean): drawing.Path {
  const top = Math.max(down.y, cur.y);
  const left = Math.min(down.x, cur.x);
  const bottom = Math.min(down.y, cur.y);
  const right = Math.max(down.x, cur.x);
  const cx = (left + right) / 2;
  const cy = (top + bottom) / 2;
  const width = right - left;
  const height = bottom - top;
  const p = new drawing.Path();
  if (regular) {
    const outerR = Math.min(width, height) / 2;
    const innerR = outerR * inner;
    const step = 360 / (2 * vertices);
    const start = rotation - 270;
    for (let i = 0; i < 2 * vertices; i++) {
      const r = i % 2 === 0 ? outerR : innerR;
      const a = start + i * step;
      const x = cx + r * Math.cos(rad(a));
      const y = cy + r * Math.sin(rad(a));
      if (i === 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
  } else {
    for (let i = 0; i < 2 * vertices; i++) {
      const a = i * (360 / (2 * vertices)) + rotation - 270;
      const rx = (i % 2 === 0 ? width : width * inner) / 2;
      const ry = (i % 2 === 0 ? height : height * inner) / 2;
      const x = cx + rx * Math.cos(rad(a));
      const y = cy + ry * Math.sin(rad(a));
      if (i === 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
  }
  p.close();
  return p;
}

export function trianglePath(down: Pt2, cur: Pt2): drawing.Path {
  const p = new drawing.Path();
  p.moveTo(down.x, down.y);
  p.lineTo(cur.x, down.y);
  p.lineTo((down.x + cur.x) / 2, cur.y);
  p.lineTo(down.x, down.y);
  p.close();
  return p;
}

export function rectPath(down: Pt2, cur: Pt2, rotation: number, cornerRadius: number): drawing.Path | undefined {
  const left = Math.min(down.x, cur.x);
  const right = Math.max(down.x, cur.x);
  const top = Math.min(down.y, cur.y);
  const bottom = Math.max(down.y, cur.y);
  const width = right - left;
  const height = bottom - top;
  if (width <= 0 || height <= 0) {
    return undefined;
  }
  const r = Math.min(width, height) * Math.max(0, Math.min(0.5, cornerRadius));
  const p = new drawing.Path();
  p.addRoundRect(new drawing.RoundRect({ left: left, top: top, right: right, bottom: bottom }, r, r));
  if (rotation !== 0) {
    const m = new drawing.Matrix();
    m.setRotation(rotation, (left + right) / 2, (top + bottom) / 2);
    p.transform(m);
  }
  return p;
}

export function ovalPath(down: Pt2, cur: Pt2): drawing.Path {
  // Rect(top = max, bottom = min): an "inverted" rect, which Skia sorts
  const p = new drawing.Path();
  p.addOval({
    left: Math.min(down.x, cur.x), top: Math.min(down.y, cur.y), right: Math.max(down.x, cur.x),
    bottom: Math.max(down.y, cur.y)
  }, 0);
  return p;
}

export function linePath(down: Pt2, cur: Pt2, pm: DrawPathMode, sw: number): drawing.Path {
  const p = new drawing.Path();
  p.moveTo(down.x, down.y);
  p.lineTo(cur.x, cur.y);
  drawArrowsIfNeeded(p, pm, sw);
  return p;
}

// spray particles around the finger, added to a copy of the current path
export function sprayPath(current: drawing.Path, at: Pt2, pm: DrawPathMode, sw: number): drawing.Path {
  const p = new drawing.Path(current);
  for (let i = 0; i < pm.density; i++) {
    const angle = Math.random() * Math.PI * 2;
    const radius = Math.sqrt(Math.random()) * sw;
    const x = at.x + radius * Math.cos(angle);
    const y = at.y + radius * Math.sin(angle);
    const rect: common2D.Rect = { left: x, top: y, right: x + pm.pixelSize, bottom: y + pm.pixelSize };
    if (pm.isSquareShaped) {
      p.addRect(rect);
    } else {
      p.addOval(rect, 0);
    }
  }
  return p;
}

// ------------------------------------------------------------------------------------------- FloodFill

// FloodFill.performFloodFill on the BGRA pixels of the canvas: the filled ranges as a path of horizontal lines
export function floodFillPath(buf: ArrayBuffer, width: number, height: number, sx: number, sy: number,
  toleranceF: number): drawing.Path | undefined {
  const x0 = Math.max(0, Math.min(width - 1, Math.round(sx)));
  const y0 = Math.max(0, Math.min(height - 1, Math.round(sy)));
  const px = new Uint32Array(buf);
  const checked = new Uint8Array(width * height);
  const tol = Math.max(0, Math.min(255, Math.round(toleranceF * 255)));
  const start = px[width * y0 + x0];
  const s0 = start & 255;
  const s1 = (start >>> 8) & 255;
  const s2 = (start >>> 16) & 255;
  const s3 = (start >>> 24) & 255;
  const path = new drawing.Path();
  const within = (i: number): boolean => {
    const v = px[i];
    const c0 = v & 255;
    const c1 = (v >>> 8) & 255;
    const c2 = (v >>> 16) & 255;
    const c3 = (v >>> 24) & 255;
    return c3 >= s3 - tol && c3 <= s3 + tol && c2 >= s2 - tol && c2 <= s2 + tol && c1 >= s1 - tol && c1 <= s1 + tol &&
      c0 >= s0 - tol && c0 <= s0 + tol;
  };
  const vectorFill = (idx: number): void => {
    const x = idx % width;
    const y = (idx - x) / width;
    path.lineTo(x, y);
  };
  const queue: number[] = [];
  const linearFill = (x: number, y: number): void => {
    let l = x;
    let idx = width * y + x;
    path.moveTo(x, y);
    while (true) {
      checked[idx] = 1;
      l--;
      idx--;
      if (l < 0 || checked[idx] === 1 || !within(idx)) {
        break;
      }
    }
    vectorFill(idx + 1);
    l++;
    let r = x;
    idx = width * y + x;
    while (true) {
      checked[idx] = 1;
      r++;
      idx++;
      if (r >= width || checked[idx] === 1 || !within(idx)) {
        break;
      }
    }
    vectorFill(idx - 1);
    r--;
    queue.push(l, r, y);
  };
  linearFill(x0, y0);
  let qi = 0;
  while (qi < queue.length) {
    const startX = queue[qi];
    const endX = queue[qi + 1];
    const ry = queue[qi + 2];
    qi += 3;
    let down = width * (ry + 1) + startX;
    let up = width * (ry - 1) + startX;
    for (let i = startX; i <= endX; i++) {
      if (ry > 0 && checked[up] === 0 && within(up)) {
        linearFill(i, ry - 1);
      }
      if (ry < height - 1 && checked[down] === 0 && within(down)) {
        linearFill(i, ry + 1);
      }
      down++;
      up++;
    }
  }
  return path;
}

// ------------------------------------------------------------------------------------------- WarpEngine

// Liquify-style warp: a backward displacement field (source position = p + offset(p)) updated per stroke segment
export class WarpEngine {
  w: number;
  h: number;
  src: Uint8Array;
  out: Uint8Array;
  ox: Float32Array;
  oy: Float32Array;
  // dirty rect of the last stroke
  dx0: number = 0;
  dy0: number = 0;
  dx1: number = -1;
  dy1: number = -1;

  constructor(buf: ArrayBuffer, w: number, h: number) {
    this.w = w;
    this.h = h;
    this.src = new Uint8Array(buf.slice(0));
    this.out = new Uint8Array(buf.slice(0));
    this.ox = new Float32Array(w * h);
    this.oy = new Float32Array(w * h);
  }

  private falloff(t: number, hardness: number): number {
    if (t >= 1) {
      return 0;
    }
    if (t <= hardness) {
      return 1;
    }
    const u = (t - hardness) / Math.max(1e-6, 1 - hardness);
    return 1 - u * u * (3 - 2 * u);
  }

  private sampleOff(arr: Float32Array, x: number, y: number): number {
    const w = this.w;
    const h = this.h;
    const fx = Math.max(0, Math.min(w - 1, x));
    const fy = Math.max(0, Math.min(h - 1, y));
    const x0 = Math.floor(fx);
    const y0 = Math.floor(fy);
    const x1 = Math.min(w - 1, x0 + 1);
    const y1 = Math.min(h - 1, y0 + 1);
    const ax = fx - x0;
    const ay = fy - y0;
    const a = arr[y0 * w + x0] * (1 - ax) + arr[y0 * w + x1] * ax;
    const b = arr[y1 * w + x0] * (1 - ax) + arr[y1 * w + x1] * ax;
    return a * (1 - ay) + b * ay;
  }

  applyStroke(fx: number, fy: number, tx: number, ty: number, radius: number, strength: number, hardness: number,
    mode: number): void {
    const w = this.w;
    const h = this.h;
    const r = Math.max(1, radius);
    const vx = tx - fx;
    const vy = ty - fy;
    const x0 = Math.max(0, Math.floor(Math.min(fx, tx) - r));
    const y0 = Math.max(0, Math.floor(Math.min(fy, ty) - r));
    const x1 = Math.min(w - 1, Math.ceil(Math.max(fx, tx) + r));
    const y1 = Math.min(h - 1, Math.ceil(Math.max(fy, ty) + r));
    if (x1 < x0 || y1 < y0) {
      return;
    }
    const bw = x1 - x0 + 1;
    const bh = y1 - y0 + 1;
    const nx = new Float32Array(bw * bh);
    const ny = new Float32Array(bw * bh);
    const s = Math.max(0, Math.min(1, strength));
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const i = (y - y0) * bw + (x - x0);
        const ddx = x - tx;
        const ddy = y - ty;
        const f = this.falloff(Math.sqrt(ddx * ddx + ddy * ddy) / r, hardness);
        if (f <= 0) {
          nx[i] = this.ox[y * w + x];
          ny[i] = this.oy[y * w + x];
          continue;
        }
        let qx = x;
        let qy = y;
        if (mode === WARP_MOVE) {
          const k = f * Math.min(1, s * 2);
          qx = x - vx * k;
          qy = y - vy * k;
        } else if (mode === WARP_GROW || mode === WARP_SHRINK) {
          const a = f * s * 0.1 * (mode === WARP_GROW ? 1 : -1);
          qx = tx + ddx * (1 - a);
          qy = ty + ddy * (1 - a);
        } else if (mode === WARP_SWIRL_CW || mode === WARP_SWIRL_CCW) {
          const th = f * s * 0.2 * (mode === WARP_SWIRL_CW ? -1 : 1);
          qx = tx + ddx * Math.cos(th) - ddy * Math.sin(th);
          qy = ty + ddx * Math.sin(th) + ddy * Math.cos(th);
        } else if (mode === WARP_MIXING) {
          qx = x + (Math.random() - 0.5) * 2 * f * s * r * 0.15;
          qy = y + (Math.random() - 0.5) * 2 * f * s * r * 0.15;
        }
        nx[i] = (qx - x) + this.sampleOff(this.ox, qx, qy);
        ny[i] = (qy - y) + this.sampleOff(this.oy, qx, qy);
      }
    }
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const i = (y - y0) * bw + (x - x0);
        this.ox[y * w + x] = nx[i];
        this.oy[y * w + x] = ny[i];
      }
    }
    this.renderRegion(x0, y0, x1, y1);
    if (this.dx1 < this.dx0) {
      this.dx0 = x0;
      this.dy0 = y0;
      this.dx1 = x1;
      this.dy1 = y1;
    } else {
      this.dx0 = Math.min(this.dx0, x0);
      this.dy0 = Math.min(this.dy0, y0);
      this.dx1 = Math.max(this.dx1, x1);
      this.dy1 = Math.max(this.dy1, y1);
    }
  }

  private renderRegion(x0: number, y0: number, x1: number, y1: number): void {
    const w = this.w;
    const h = this.h;
    const src = this.src;
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const i = y * w + x;
        const sxp = Math.max(0, Math.min(w - 1, x + this.ox[i]));
        const syp = Math.max(0, Math.min(h - 1, y + this.oy[i]));
        const ax0 = Math.floor(sxp);
        const ay0 = Math.floor(syp);
        const ax1 = Math.min(w - 1, ax0 + 1);
        const ay1 = Math.min(h - 1, ay0 + 1);
        const fxw = sxp - ax0;
        const fyw = syp - ay0;
        const p00 = (ay0 * w + ax0) * 4;
        const p10 = (ay0 * w + ax1) * 4;
        const p01 = (ay1 * w + ax0) * 4;
        const p11 = (ay1 * w + ax1) * 4;
        const o = i * 4;
        for (let c = 0; c < 4; c++) {
          const a = src[p00 + c] * (1 - fxw) + src[p10 + c] * fxw;
          const b = src[p01 + c] * (1 - fxw) + src[p11 + c] * fxw;
          this.out[o + c] = Math.round(a * (1 - fyw) + b * fyw);
        }
      }
    }
  }

  // copies the region changed since the last flush into `pm` (same size)
  flushTo(pm: image.PixelMap): void {
    if (this.dx1 < this.dx0) {
      return;
    }
    const x0 = this.dx0;
    const y0 = this.dy0;
    const rw = this.dx1 - this.dx0 + 1;
    const rh = this.dy1 - this.dy0 + 1;
    const region = new Uint8Array(rw * rh * 4);
    for (let y = 0; y < rh; y++) {
      const from = ((y0 + y) * this.w + x0) * 4;
      region.set(this.out.subarray(from, from + rw * 4), y * rw * 4);
    }
    pm.writePixelsSync({
      pixels: region.buffer, offset: 0, stride: rw * 4, region: { size: { width: rw, height: rh }, x: x0, y: y0 }
    });
    this.dx0 = 0;
    this.dy0 = 0;
    this.dx1 = -1;
    this.dy1 = -1;
  }
}

@Concurrent
function warpTask(buf: ArrayBuffer, w: number, h: number, strokes: number[], radius: number, strength: number,
  hardness: number, mode: number): ArrayBuffer {
  const r = Math.max(1, radius);
  const src = new Uint8Array(buf);
  const out = new Uint8Array(buf.slice(0));
  const ox = new Float32Array(w * h);
  const oy = new Float32Array(w * h);
  const s = Math.max(0, Math.min(1, strength));
  const sample = (arr: Float32Array, x: number, y: number): number => {
    const fx = Math.max(0, Math.min(w - 1, x));
    const fy = Math.max(0, Math.min(h - 1, y));
    const x0 = Math.floor(fx);
    const y0 = Math.floor(fy);
    const x1 = Math.min(w - 1, x0 + 1);
    const y1 = Math.min(h - 1, y0 + 1);
    const ax = fx - x0;
    const ay = fy - y0;
    const a = arr[y0 * w + x0] * (1 - ax) + arr[y0 * w + x1] * ax;
    const b = arr[y1 * w + x0] * (1 - ax) + arr[y1 * w + x1] * ax;
    return a * (1 - ay) + b * ay;
  };
  let minX = w;
  let minY = h;
  let maxX = -1;
  let maxY = -1;
  for (let k = 0; k + 3 < strokes.length; k += 4) {
    const fx = strokes[k];
    const fy = strokes[k + 1];
    const tx = strokes[k + 2];
    const ty = strokes[k + 3];
    const vx = tx - fx;
    const vy = ty - fy;
    const x0 = Math.max(0, Math.floor(Math.min(fx, tx) - r));
    const y0 = Math.max(0, Math.floor(Math.min(fy, ty) - r));
    const x1 = Math.min(w - 1, Math.ceil(Math.max(fx, tx) + r));
    const y1 = Math.min(h - 1, Math.ceil(Math.max(fy, ty) + r));
    if (x1 < x0 || y1 < y0) {
      continue;
    }
    minX = Math.min(minX, x0);
    minY = Math.min(minY, y0);
    maxX = Math.max(maxX, x1);
    maxY = Math.max(maxY, y1);
    const bw = x1 - x0 + 1;
    const bh = y1 - y0 + 1;
    const nx = new Float32Array(bw * bh);
    const ny = new Float32Array(bw * bh);
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const i = (y - y0) * bw + (x - x0);
        const ddx = x - tx;
        const ddy = y - ty;
        const t = Math.sqrt(ddx * ddx + ddy * ddy) / r;
        let f = 0;
        if (t < 1) {
          if (t <= hardness) {
            f = 1;
          } else {
            const u = (t - hardness) / Math.max(1e-6, 1 - hardness);
            f = 1 - u * u * (3 - 2 * u);
          }
        }
        if (f <= 0) {
          nx[i] = ox[y * w + x];
          ny[i] = oy[y * w + x];
          continue;
        }
        let qx = x;
        let qy = y;
        if (mode === 0) {
          const kk = f * Math.min(1, s * 2);
          qx = x - vx * kk;
          qy = y - vy * kk;
        } else if (mode === 1 || mode === 2) {
          const a = f * s * 0.1 * (mode === 1 ? 1 : -1);
          qx = tx + ddx * (1 - a);
          qy = ty + ddy * (1 - a);
        } else if (mode === 3 || mode === 4) {
          const th = f * s * 0.2 * (mode === 3 ? -1 : 1);
          qx = tx + ddx * Math.cos(th) - ddy * Math.sin(th);
          qy = ty + ddx * Math.sin(th) + ddy * Math.cos(th);
        } else {
          qx = x + (Math.random() - 0.5) * 2 * f * s * r * 0.15;
          qy = y + (Math.random() - 0.5) * 2 * f * s * r * 0.15;
        }
        nx[i] = (qx - x) + sample(ox, qx, qy);
        ny[i] = (qy - y) + sample(oy, qx, qy);
      }
    }
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const i = (y - y0) * bw + (x - x0);
        ox[y * w + x] = nx[i];
        oy[y * w + x] = ny[i];
      }
    }
  }
  for (let y = Math.max(0, minY); y <= maxY; y++) {
    for (let x = Math.max(0, minX); x <= maxX; x++) {
      const i = y * w + x;
      const sxp = Math.max(0, Math.min(w - 1, x + ox[i]));
      const syp = Math.max(0, Math.min(h - 1, y + oy[i]));
      const ax0 = Math.floor(sxp);
      const ay0 = Math.floor(syp);
      const ax1 = Math.min(w - 1, ax0 + 1);
      const ay1 = Math.min(h - 1, ay0 + 1);
      const fxw = sxp - ax0;
      const fyw = syp - ay0;
      const p00 = (ay0 * w + ax0) * 4;
      const p10 = (ay0 * w + ax1) * 4;
      const p01 = (ay1 * w + ax0) * 4;
      const p11 = (ay1 * w + ax1) * 4;
      for (let c = 0; c < 4; c++) {
        const a = src[p00 + c] * (1 - fxw) + src[p10 + c] * fxw;
        const b = src[p01 + c] * (1 - fxw) + src[p11 + c] * fxw;
        out[i * 4 + c] = Math.round(a * (1 - fyw) + b * fyw);
      }
    }
  }
  return out.buffer;
}

// ------------------------------------------------------------------------------------------- spot heal

// fills the masked pixels from their surroundings: push-pull pyramid, then Laplace smoothing inside the mask
@Concurrent
function inpaintTask(buf: ArrayBuffer, w: number, h: number, maskBuf: ArrayBuffer): ArrayBuffer {
  const px = new Uint8Array(buf);
  const mask = new Uint8Array(maskBuf);
  const levelsC: Float32Array[] = [];
  const levelsW: Float32Array[] = [];
  const levelsSize: number[] = [];
  let cw = w;
  let ch = h;
  const c0 = new Float32Array(w * h * 4);
  const w0 = new Float32Array(w * h);
  let holes = 0;
  for (let i = 0; i < w * h; i++) {
    const m = mask[i * 4] > 127;
    w0[i] = m ? 0 : 1;
    if (m) {
      holes++;
    }
    for (let c = 0; c < 4; c++) {
      c0[i * 4 + c] = px[i * 4 + c];
    }
  }
  if (holes === 0) {
    return buf;
  }
  levelsC.push(c0);
  levelsW.push(w0);
  levelsSize.push(cw, ch);
  while (cw > 1 || ch > 1) {
    const nw = Math.max(1, Math.ceil(cw / 2));
    const nh = Math.max(1, Math.ceil(ch / 2));
    const pc = levelsC[levelsC.length - 1];
    const pw = levelsW[levelsW.length - 1];
    const nc = new Float32Array(nw * nh * 4);
    const nwt = new Float32Array(nw * nh);
    let empty = 0;
    for (let y = 0; y < nh; y++) {
      for (let x = 0; x < nw; x++) {
        let sw = 0;
        const acc = [0, 0, 0, 0];
        for (let dy = 0; dy < 2; dy++) {
          for (let dx = 0; dx < 2; dx++) {
            const sx = x * 2 + dx;
            const sy = y * 2 + dy;
            if (sx < cw && sy < ch) {
              const wt = pw[sy * cw + sx];
              if (wt > 0) {
                sw += wt;
                for (let c = 0; c < 4; c++) {
                  acc[c] += pc[(sy * cw + sx) * 4 + c] * wt;
                }
              }
            }
          }
        }
        const o = y * nw + x;
        if (sw > 0) {
          nwt[o] = 1;
          for (let c = 0; c < 4; c++) {
            nc[o * 4 + c] = acc[c] / sw;
          }
        } else {
          empty++;
        }
      }
    }
    levelsC.push(nc);
    levelsW.push(nwt);
    levelsSize.push(nw, nh);
    cw = nw;
    ch = nh;
    if (empty === 0) {
      break;
    }
  }
  // pull: fill the holes of each finer level from the coarser one
  for (let l = levelsC.length - 2; l >= 0; l--) {
    const fw = levelsSize[l * 2];
    const fh = levelsSize[l * 2 + 1];
    const kw = levelsSize[(l + 1) * 2];
    const kh = levelsSize[(l + 1) * 2 + 1];
    const fc = levelsC[l];
    const fwt = levelsW[l];
    const kc = levelsC[l + 1];
    for (let y = 0; y < fh; y++) {
      for (let x = 0; x < fw; x++) {
        const o = y * fw + x;
        if (fwt[o] > 0) {
          continue;
        }
        const gx = Math.max(0, Math.min(kw - 1, (x + 0.5) / 2 - 0.5));
        const gy = Math.max(0, Math.min(kh - 1, (y + 0.5) / 2 - 0.5));
        const x0 = Math.floor(gx);
        const y0 = Math.floor(gy);
        const x1 = Math.min(kw - 1, x0 + 1);
        const y1 = Math.min(kh - 1, y0 + 1);
        const ax = gx - x0;
        const ay = gy - y0;
        for (let c = 0; c < 4; c++) {
          const a = kc[(y0 * kw + x0) * 4 + c] * (1 - ax) + kc[(y0 * kw + x1) * 4 + c] * ax;
          const b = kc[(y1 * kw + x0) * 4 + c] * (1 - ax) + kc[(y1 * kw + x1) * 4 + c] * ax;
          fc[o * 4 + c] = a * (1 - ay) + b * ay;
        }
        fwt[o] = 1;
      }
    }
  }
  // smoothing inside the hole
  const hole: number[] = [];
  for (let i = 0; i < w * h; i++) {
    if (mask[i * 4] > 127) {
      hole.push(i);
    }
  }
  for (let it = 0; it < 40; it++) {
    for (const i of hole) {
      const x = i % w;
      const y = (i - x) / w;
      const l = x > 0 ? i - 1 : i;
      const r = x < w - 1 ? i + 1 : i;
      const u = y > 0 ? i - w : i;
      const d = y < h - 1 ? i + w : i;
      for (let c = 0; c < 4; c++) {
        c0[i * 4 + c] = (c0[l * 4 + c] + c0[r * 4 + c] + c0[u * 4 + c] + c0[d * 4 + c]) / 4;
      }
    }
  }
  const out = new Uint8Array(w * h * 4);
  for (let i = 0; i < w * h * 4; i++) {
    out[i] = Math.max(0, Math.min(255, Math.round(c0[i])));
  }
  return out.buffer;
}
