import { drawing, common2D } from '@kit.ArkGraphics2D';
import { PathShape, RectShape } from '@kit.ArkUI';
import { appSettings } from '../common/Settings';

// ShapeType (SHAPES_TYPE_NEW): the order of ShapeType.entries
export const SHAPE_ROUNDED = 0;
export const SHAPE_CUT = 1;
export const SHAPE_SQUIRCLE = 2;
export const SHAPE_SMOOTH = 3;
export const SHAPE_WAVY = 4;
export const SHAPE_SCOOP = 5;
export const SHAPE_NOTCH = 6;

export function shapeType(): number {
  const t = appSettings.num('SHAPES_TYPE_NEW', 0);
  return isNaN(t) || t < 0 || t > 6 ? SHAPE_ROUNDED : Math.floor(t);
}

// ShapeType.effectiveStrength: the "Corners size" setting (0..2, 1 = default) scales every corner made here
export function cornerStrength(): number {
  const s = appSettings.num('SHAPES_STRENGTH', 1);
  return isNaN(s) ? 1 : Math.max(0, Math.min(2, s));
}

// true when ArkUI's own round corners draw the shape (Rounded, or strength 0 = a plain rectangle)
export function plainCorners(): boolean {
  return shapeType() === SHAPE_ROUNDED || cornerStrength() <= 0;
}

// a corner radius scaled by the corners size setting (AutoCornersShape(size))
export function corner(size: number): number {
  return size * cornerStrength();
}

// ClickableActionIcon (ImageNotPickedWidget): the resting morph shape per ShapeType, as an iconShapeEntries() index:
// Cut Gem (32), Wavy Cookie12Sided (38), Scoop Clover8Leaf (41), Notch PixelCircle (49), others Cookie4Sided (35)
export function notPickedShapeIndex(): number {
  switch (shapeType()) {
    case SHAPE_CUT:
      return 32;
    case SHAPE_WAVY:
      return 38;
    case SHAPE_SCOOP:
      return 41;
    case SHAPE_NOTCH:
      return 49;
    default:
      return 35;
  }
}

// ShapeTypeSettingItem preview corner (Smooth 8, Squircle 24, Notch 4, others 6 dp), scaled by the corners size
export function shapePreviewCorner(type: number): number {
  return corner(type === SHAPE_SMOOTH ? 8 : (type === SHAPE_SQUIRCLE ? 24 : (type === SHAPE_NOTCH ? 4 : 6)));
}

// ShapeDefaults.byIndex (vertical): first item 16 on top, last 16 at the bottom, 4 elsewhere; a single item 16
export function byIndex(index: number, size: number, rounded: number = 16, def: number = 4): BorderRadiuses {
  const all = index === -1 || size === 1;
  const top = all || index === 0;
  const bottom = all || index === size - 1;
  const k = cornerStrength();
  return {
    topLeft: (top ? rounded : def) * k,
    topRight: (top ? rounded : def) * k,
    bottomLeft: (bottom ? rounded : def) * k,
    bottomRight: (bottom ? rounded : def) * k
  };
}

// ---- AutoCornersShape for the other shape types --------------------------------------------------------------
// ArkUI corners are only round: for Cut / Squircle / Smooth / Wavy / Scoop / Notch the container keeps no
// radius and no background of its own (sRadius / sBg / sBorder) and a DrawModifier (shaped) paints the
// background and the border with the source's outline (CutCornerShape, SquircleShape, ContinuousRoundedRectangle,
// WavyShape, ScoopShape, NotchShape).

export type Radii = number | BorderRadiuses;

// AutoCircleShape: corners of half the shorter side (the outlines clamp every radius to that)
export const CIRCLE = 100000;

function radiusNum(v: Length | undefined): number {
  if (v === undefined) {
    return 0;
  }
  if (typeof v === 'number') {
    return v;
  }
  const n = parseFloat(v as string);
  return isNaN(n) ? 0 : n;
}

// [topLeft, topRight, bottomRight, bottomLeft] in vp
function radiiOf(r: Radii): number[] {
  if (typeof r === 'number') {
    return [r, r, r, r];
  }
  const b = r as BorderRadiuses;
  return [radiusNum(b.topLeft), radiusNum(b.topRight), radiusNum(b.bottomRight), radiusNum(b.bottomLeft)];
}

export function sRadius(r: Radii): Radii {
  return plainCorners() ? r : 0;
}

export function sBg(color: ResourceColor): ResourceColor {
  return plainCorners() ? color : Color.Transparent;
}

export function sBorder(b: BorderOptions): BorderOptions {
  return plainCorners() ? b : { width: 0 };
}

function argbOf(c: ResourceColor | undefined): number {
  if (c === undefined || c === Color.Transparent) {
    return 0;
  }
  if (c === Color.White) {
    return 0xFFFFFFFF;
  }
  if (c === Color.Black) {
    return 0xFF000000;
  }
  if (typeof c === 'number') {
    const v = (c as number) >>> 0;
    return (v >>> 24) === 0 ? (v | 0xFF000000) >>> 0 : v;
  }
  if (typeof c === 'string') {
    let s = (c as string).trim();
    if (s.startsWith('#')) {
      s = s.substring(1);
      if (s.length === 3) {
        s = s.split('').map((ch: string) => ch + ch).join('');
      }
      if (s.length === 6) {
        s = 'FF' + s;
      }
      const v = parseInt(s, 16);
      return isNaN(v) ? 0 : v >>> 0;
    }
    if (s.startsWith('rgba') || s.startsWith('rgb')) {
      const p = s.substring(s.indexOf('(') + 1, s.indexOf(')')).split(',').map((x: string) => parseFloat(x));
      const a = p.length > 3 ? Math.round(Math.max(0, Math.min(1, p[3])) * 255) : 255;
      return ((a << 24) | ((p[0] & 255) << 16) | ((p[1] & 255) << 8) | (p[2] & 255)) >>> 0;
    }
    return 0;
  }
  return 0;
}

function c2d(argb: number): common2D.Color {
  return { alpha: (argb >>> 24) & 255, red: (argb >>> 16) & 255, green: (argb >>> 8) & 255, blue: argb & 255 };
}

function borderWidthOf(b: BorderOptions | undefined): number {
  if (b === undefined || b.width === undefined) {
    return 0;
  }
  const w = b.width;
  if (typeof w === 'number' || typeof w === 'string') {
    return radiusNum(w as Length);
  }
  return radiusNum((w as EdgeWidths).top as Length);
}

function borderColorOf(b: BorderOptions | undefined): number {
  if (b === undefined || b.color === undefined) {
    return 0;
  }
  const c = b.color;
  if (typeof c === 'string' || typeof c === 'number') {
    return argbOf(c as ResourceColor);
  }
  return argbOf((c as EdgeColors).top);
}

// ---- outlines (px) ---------------------------------------------------------------------------------------------

const W45 = Math.SQRT1_2;

// where an outline goes: a drawing.Path (DrawModifier) or SVG path commands (clipShape(PathShape))
interface PathSink {
  moveTo(x: number, y: number): void;
  lineTo(x: number, y: number): void;
  quadTo(cx: number, cy: number, x: number, y: number): void;
  cubicTo(c1x: number, c1y: number, c2x: number, c2y: number, x: number, y: number): void;
  conicTo(cx: number, cy: number, x: number, y: number, w: number): void;
  close(): void;
}

class DrawSink implements PathSink {
  path: drawing.Path = new drawing.Path();

  moveTo(x: number, y: number): void {
    this.path.moveTo(x, y);
  }

  lineTo(x: number, y: number): void {
    this.path.lineTo(x, y);
  }

  quadTo(cx: number, cy: number, x: number, y: number): void {
    this.path.quadTo(cx, cy, x, y);
  }

  cubicTo(c1x: number, c1y: number, c2x: number, c2y: number, x: number, y: number): void {
    this.path.cubicTo(c1x, c1y, c2x, c2y, x, y);
  }

  conicTo(cx: number, cy: number, x: number, y: number, w: number): void {
    this.path.conicTo(cx, cy, x, y, w);
  }

  close(): void {
    this.path.close();
  }
}

function f2(v: number): string {
  return (Math.round(v * 100) / 100).toString();
}

class SvgSink implements PathSink {
  d: string = '';
  lx: number = 0;
  ly: number = 0;

  moveTo(x: number, y: number): void {
    this.d += `M${f2(x)} ${f2(y)}`;
    this.lx = x;
    this.ly = y;
  }

  lineTo(x: number, y: number): void {
    this.d += `L${f2(x)} ${f2(y)}`;
    this.lx = x;
    this.ly = y;
  }

  quadTo(cx: number, cy: number, x: number, y: number): void {
    this.d += `Q${f2(cx)} ${f2(cy)} ${f2(x)} ${f2(y)}`;
    this.lx = x;
    this.ly = y;
  }

  cubicTo(c1x: number, c1y: number, c2x: number, c2y: number, x: number, y: number): void {
    this.d += `C${f2(c1x)} ${f2(c1y)} ${f2(c2x)} ${f2(c2y)} ${f2(x)} ${f2(y)}`;
    this.lx = x;
    this.ly = y;
  }

  // a circular conic as one cubic (control points at 4w / (3 (1 + w)) towards the conic's control point)
  conicTo(cx: number, cy: number, x: number, y: number, w: number): void {
    const k = 4 * w / (3 * (1 + w));
    this.cubicTo(this.lx + (cx - this.lx) * k, this.ly + (cy - this.ly) * k, x + (cx - x) * k, y + (cy - y) * k, x, y);
  }

  close(): void {
    this.d += 'Z';
  }
}

function roundedPath(p: PathSink, w: number, h: number, r: number[]): void {
  const tl = r[0];
  const tr = r[1];
  const br = r[2];
  const bl = r[3];
  p.moveTo(tl, 0);
  p.lineTo(w - tr, 0);
  if (tr > 0) {
    p.conicTo(w, 0, w, tr, W45);
  }
  p.lineTo(w, h - br);
  if (br > 0) {
    p.conicTo(w, h, w - br, h, W45);
  }
  p.lineTo(bl, h);
  if (bl > 0) {
    p.conicTo(0, h, 0, h - bl, W45);
  }
  p.lineTo(0, tl);
  if (tl > 0) {
    p.conicTo(0, 0, tl, 0, W45);
  }
  p.close();
}

function cutPath(p: PathSink, w: number, h: number, r: number[]): void {
  const tl = r[0];
  const tr = r[1];
  const br = r[2];
  const bl = r[3];
  p.moveTo(tl, 0);
  p.lineTo(w - tr, 0);
  p.lineTo(w, tr);
  p.lineTo(w, h - br);
  p.lineTo(w - br, h);
  p.lineTo(bl, h);
  p.lineTo(0, h - bl);
  p.lineTo(0, tl);
  p.close();
}

// NotchShape.createOutline
function notchPath(p: PathSink, w: number, h: number, r: number[]): void {
  const tl = r[0];
  const tr = r[1];
  const br = r[2];
  const bl = r[3];
  p.moveTo(tl, 0);
  p.lineTo(w - tr, 0);
  p.lineTo(w - tr, tr);
  p.lineTo(w, tr);
  p.lineTo(w, h - br);
  p.lineTo(w - br, h - br);
  p.lineTo(w - br, h);
  p.lineTo(bl, h);
  p.lineTo(bl, h - bl);
  p.lineTo(0, h - bl);
  p.lineTo(0, tl);
  p.lineTo(tl, tl);
  p.close();
}

// ScoopShape.createOutline: quarter circles cut into the corners (concave)
function scoopPath(p: PathSink, w: number, h: number, r: number[]): void {
  const tl = r[0];
  const tr = r[1];
  const br = r[2];
  const bl = r[3];
  p.moveTo(tl, 0);
  p.lineTo(w - tr, 0);
  if (tr > 0) {
    p.conicTo(w - tr, tr, w, tr, W45);
  }
  p.lineTo(w, h - br);
  if (br > 0) {
    p.conicTo(w - br, h - br, w - br, h, W45);
  }
  p.lineTo(bl, h);
  if (bl > 0) {
    p.conicTo(bl, h - bl, 0, h - bl, W45);
  }
  p.lineTo(0, tl);
  if (tl > 0) {
    p.conicTo(tl, tl, tl, 0, W45);
  }
  p.close();
}

// one smoothed corner (figma squircle: smoothing s, radius R, limited to budget); the corner is described in a
// local frame: start on the edge running along +x, end on the edge running along +y, then mapped by `map`
function smoothCorner(p: PathSink, R: number, s: number, budget: number, first: boolean,
  map: (x: number, y: number) => number[]): void {
  if (R <= 0) {
    const o = map(0, 0);
    if (first) {
      p.moveTo(o[0], o[1]);
    } else {
      p.lineTo(o[0], o[1]);
    }
    return;
  }
  // the smoothing is kept: a too large radius shrinks so that the smoothed corner fits its half side
  const sm = s;
  const rr = Math.min(R, budget / (1 + sm));
  const len = (1 + sm) * rr;
  const rad = (d: number) => d * Math.PI / 180;
  const arcMeasure = 90 * (1 - sm);
  const arcLen = Math.sin(rad(arcMeasure / 2)) * rr * Math.SQRT2;
  const alpha = (90 - arcMeasure) / 2;
  const p3p4 = rr * Math.tan(rad(alpha / 2));
  const beta = 45 * sm;
  const c = p3p4 * Math.cos(rad(beta));
  const d = c * Math.tan(rad(beta));
  const b = (len - arcLen - c - d) / 3;
  const a = 2 * b;
  // local frame: corner point at (len, len) relative... start at (-len, 0) on the top edge, corner at (0, 0),
  // end at (0, len) on the right edge
  const P0 = [-len, 0];
  const s0 = map(P0[0], P0[1]);
  if (first) {
    p.moveTo(s0[0], s0[1]);
  } else {
    p.lineTo(s0[0], s0[1]);
  }
  const c1 = map(P0[0] + a, 0);
  const c2 = map(P0[0] + a + b, 0);
  const P1 = [P0[0] + a + b + c, d];
  const e1 = map(P1[0], P1[1]);
  p.cubicTo(c1[0], c1[1], c2[0], c2[1], e1[0], e1[1]);
  const P2 = [P1[0] + arcLen, P1[1] + arcLen];
  if (arcLen > 0.01) {
    // the arc between P1 and P2 (circle of radius rr), as a conic through the tangents' crossing
    const half = rad(arcMeasure / 2);
    const k = rr * Math.tan(half);
    // tangent at P1 points along (cos(beta'), sin(beta')) where the arc starts at angle beta = 45*sm from +x
    const t1 = [Math.cos(rad(beta)), Math.sin(rad(beta))];
    const ctrl = map(P1[0] + t1[0] * k, P1[1] + t1[1] * k);
    const e2 = map(P2[0], P2[1]);
    p.conicTo(ctrl[0], ctrl[1], e2[0], e2[1], Math.cos(half));
  }
  const c3 = map(P2[0] + d, P2[1] + c);
  const c4 = map(P2[0] + d, P2[1] + b + c);
  const e3 = map(P2[0] + d, P2[1] + a + b + c);
  p.cubicTo(c3[0], c3[1], c4[0], c4[1], e3[0], e3[1]);
}

function smoothPath(p: PathSink, w: number, h: number, r: number[], s: number): void {
  const budget = Math.min(w, h) / 2;
  // top right: +x right, +y down
  smoothCorner(p, r[1], s, budget, true, (x: number, y: number) => [w + x, y]);
  // bottom right: local +x = down, local +y = left
  smoothCorner(p, r[2], s, budget, false, (x: number, y: number) => [w - y, h + x]);
  // bottom left: local +x = left, local +y = up
  smoothCorner(p, r[3], s, budget, false, (x: number, y: number) => [-x, h - y]);
  // top left: local +x = up, local +y = right
  smoothCorner(p, r[0], s, budget, false, (x: number, y: number) => [y, -x]);
  p.close();
}

// WavyShape.createOutline (waveLength 12 dp, waveHeight 0.9 dp, adaptive below 48 dp)
function wavyPath(p: PathSink, w: number, h: number, r: number[], density: number): void {
  const tlR = r[0];
  const trR = r[1];
  const brR = r[2];
  const blR = r[3];
  const minDim = Math.min(w, h);
  const waveScale = Math.max(0.42, Math.min(1, minDim / (48 * density)));
  const wavelength = Math.max(1, 12 * density * waveScale);
  const amplitude = Math.max(0, Math.min(0.9 * density * waveScale, minDim / 4));
  const side = (a: number, b: number) => (a > 0 || b > 0) ? amplitude : 0;
  const topA = side(tlR, trR);
  const rightA = side(trR, brR);
  const bottomA = side(brR, blR);
  const leftA = side(blR, tlR);
  if (amplitude <= 0 || (topA <= 0 && rightA <= 0 && bottomA <= 0 && leftA <= 0)) {
    roundedPath(p, w, h, r);
    return;
  }
  const tlC = Math.max(0, tlR - amplitude);
  const trC = Math.max(0, trR - amplitude);
  const brC = Math.max(0, brR - amplitude);
  const blC = Math.max(0, blR - amplitude);
  const left = leftA;
  const top = topA;
  const right = w - rightA;
  const bottom = h - bottomA;
  const topStartX = tlR > 0 ? left + tlC : 0;
  const topEndX = trR > 0 ? right - trC : w;
  const rightStartY = trR > 0 ? top + trC : 0;
  const rightEndY = brR > 0 ? bottom - brC : h;
  const bottomStartX = brR > 0 ? right - brC : w;
  const bottomEndX = blR > 0 ? left + blC : 0;
  const leftStartY = blR > 0 ? bottom - blC : h;
  const leftEndY = tlR > 0 ? top + tlC : 0;
  const topLen = Math.max(0, topEndX - topStartX);
  const rightLen = Math.max(0, rightEndY - rightStartY);
  const bottomLen = Math.max(0, bottomStartX - bottomEndX);
  const leftLen = Math.max(0, leftStartY - leftEndY);
  const perimeter = topLen + rightLen + bottomLen + leftLen + Math.PI * (tlC + trC + brC + blC) / 2;
  if (perimeter <= 0) {
    roundedPath(p, w, h, r);
    return;
  }
  const waves = Math.max(1, Math.ceil(perimeter / wavelength));
  const actual = perimeter / waves;
  const step = Math.max(actual / 8, perimeter / 360, 1);
  let distance = 0;
  let has = false;
  let fx = 0;
  let fy = 0;
  let px = 0;
  let py = 0;
  const addPoint = (x: number, y: number, nx: number, ny: number, dist: number, amp: number) => {
    const wave = amp * Math.sin(2 * Math.PI * dist / actual);
    const X = x + nx * wave;
    const Y = y + ny * wave;
    if (!has) {
      p.moveTo(X, Y);
      has = true;
      fx = X;
      fy = Y;
    } else {
      p.quadTo(px, py, (px + X) / 2, (py + Y) / 2);
    }
    px = X;
    py = Y;
  };
  const addLine = (x0: number, y0: number, x1: number, y1: number, nx: number, ny: number, len: number,
    amp: number) => {
    const steps = Math.max(1, Math.ceil(len / step));
    for (let i = has ? 1 : 0; i <= steps; i++) {
      const t = i / steps;
      addPoint(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, nx, ny, distance + len * t, amp);
    }
    distance += len;
  };
  const addArc = (cx: number, cy: number, rad: number, start: number, sweep: number, amp: number) => {
    const len = Math.abs(sweep) * rad;
    const steps = Math.max(1, Math.ceil(len / step));
    for (let i = has ? 1 : 0; i <= steps; i++) {
      const t = i / steps;
      const ang = start + sweep * t;
      const nx = Math.cos(ang);
      const ny = Math.sin(ang);
      addPoint(cx + rad * nx, cy + rad * ny, nx, ny, distance + len * t, amp);
    }
    distance += len;
  };
  const HP = Math.PI / 2;
  addLine(topStartX, top, topEndX, top, 0, -1, topLen, topA);
  addArc(right - trC, top + trC, trC, -HP, HP, amplitude);
  addLine(right, rightStartY, right, rightEndY, 1, 0, rightLen, rightA);
  addArc(right - brC, bottom - brC, brC, 0, HP, amplitude);
  addLine(bottomStartX, bottom, bottomEndX, bottom, 0, 1, bottomLen, bottomA);
  addArc(left + blC, bottom - blC, blC, HP, HP, amplitude);
  addLine(left, leftStartY, left, leftEndY, -1, 0, leftLen, leftA);
  addArc(left + tlC, top + tlC, tlC, Math.PI, HP, amplitude);
  p.quadTo(px, py, fx, fy);
  p.close();
}

// the outline of `type` for a w x h px box; radii in px, clamped like the Compose shapes
function shapeOutline(p: PathSink, type: number, w: number, h: number, radiiPx: number[], density: number): void {
  const max = Math.min(w, h) / 2;
  const r = radiiPx.map((v: number) => Math.max(0, Math.min(max, v)));
  switch (type) {
    case SHAPE_CUT:
      cutPath(p, w, h, r);
      break;
    case SHAPE_NOTCH:
      notchPath(p, w, h, r);
      break;
    case SHAPE_SCOOP:
      scoopPath(p, w, h, r);
      break;
    case SHAPE_SQUIRCLE:
      // SquircleShape(smoothing = CornerSmoothing.Medium = 60 %)
      smoothPath(p, w, h, radiiPx.map((v: number) => Math.max(0, v)), 0.6);
      break;
    case SHAPE_SMOOTH:
      // ContinuousRoundedRectangle (G2 continuity): a lighter corner smoothing
      smoothPath(p, w, h, radiiPx.map((v: number) => Math.max(0, v)), 0.4);
      break;
    case SHAPE_WAVY:
      wavyPath(p, w, h, r, density);
      break;
    default:
      roundedPath(p, w, h, r);
  }
}

// clipShape for a container of w x h vp in the current shape type; with plain corners a rectangle far larger than
// any screen (no clipping: ArkUI's borderRadius + clip do it; undefined would keep the previous shape)
export function shapeClip(r: Radii, w: number, h: number): PathShape | RectShape {
  if (w <= 0 || h <= 0) {
    return new RectShape({ width: 100000, height: 100000 }).offset({ x: -50000, y: -50000 });
  }
  // a clipShape replaces the borderRadius clip, so plain corners clip with the rounded outline themselves
  const density = vp2px(1);
  const sink = new SvgSink();
  shapeOutline(sink, plainCorners() ? SHAPE_ROUNDED : shapeType(), w * density, h * density, radiiOf(r).map((v: number) => v * density), density);
  return new PathShape({ commands: sink.d });
}

// the shadow of a shaped container: ArkUI's own one would follow the (now plain) rectangle, so it is drawn by
// ShapeModifier from the outline instead
export function sShadow(s: ShadowOptions): ShadowOptions {
  return plainCorners() ? s : { radius: 0, color: Color.Transparent };
}

export class ShapeModifier extends DrawModifier {
  type: number = SHAPE_ROUNDED;
  radii: number[] = [0, 0, 0, 0];
  fill: number = 0;
  stroke: number = 0;
  strokeWidth: number = 0;
  shadowBlur: number = 0;
  shadowColor: number = 0;
  shadowDy: number = 0;

  drawBehind(ctx: DrawContext): void {
    const density = vp2px(1);
    const w = vp2px(ctx.size.width);
    const h = vp2px(ctx.size.height);
    if (w <= 0 || h <= 0) {
      return;
    }
    const canvas = ctx.canvas;
    const sw = this.strokeWidth * density;
    const inset = sw > 0 ? sw / 2 : 0;
    const sink = new DrawSink();
    shapeOutline(sink, this.type, w - inset * 2, h - inset * 2,
      this.radii.map((v: number) => Math.max(0, v * density - inset)), density);
    const path = sink.path;
    if (inset > 0) {
      const m = new drawing.Matrix();
      m.setTranslation(inset, inset);
      path.transform(m);
    }
    if (this.shadowBlur > 0 && ((this.shadowColor >>> 24) & 255) > 0) {
      const sp = new drawing.Path(path);
      const m = new drawing.Matrix();
      m.setTranslation(0, this.shadowDy * density);
      sp.transform(m);
      const sb = new drawing.Brush();
      sb.setAntiAlias(true);
      sb.setColor(c2d(this.shadowColor));
      sb.setMaskFilter(drawing.MaskFilter.createBlurMaskFilter(drawing.BlurType.NORMAL,
        Math.max(0.5, this.shadowBlur * density / 2)));
      canvas.attachBrush(sb);
      canvas.drawPath(sp);
      canvas.detachBrush();
    }
    if (((this.fill >>> 24) & 255) > 0) {
      const brush = new drawing.Brush();
      brush.setAntiAlias(true);
      brush.setColor(c2d(this.fill));
      canvas.attachBrush(brush);
      canvas.drawPath(path);
      canvas.detachBrush();
    }
    if (sw > 0 && ((this.stroke >>> 24) & 255) > 0) {
      const pen = new drawing.Pen();
      pen.setAntiAlias(true);
      pen.setColor(c2d(this.stroke));
      pen.setStrokeWidth(sw);
      canvas.attachPen(pen);
      canvas.drawPath(path);
      canvas.detachPen();
    }
  }
}

// the DrawModifier painting background + border in the current shape type, or undefined when ArkUI's round
// corners do it (then the container keeps its own borderRadius / backgroundColor / border)
export function shaped(r: Radii, bg?: ResourceColor, border?: BorderOptions,
  shadow?: ShadowOptions): DrawModifier | undefined {
  if (plainCorners()) {
    return undefined;
  }
  const m = shapedAs(shapeType(), r, bg, border) as ShapeModifier;
  if (shadow !== undefined && typeof shadow.radius === 'number') {
    m.shadowBlur = shadow.radius as number;
    m.shadowColor = argbOf(shadow.color as ResourceColor);
    m.shadowDy = typeof shadow.offsetY === 'number' ? shadow.offsetY as number : 0;
  }
  return m;
}

// a fixed shape type (the previews of ShapeTypeSettingItem)
export function shapedAs(type: number, r: Radii, bg?: ResourceColor, border?: BorderOptions): ShapeModifier {
  const m = new ShapeModifier();
  m.type = type;
  m.radii = radiiOf(r);
  m.fill = argbOf(bg);
  m.strokeWidth = borderWidthOf(border);
  m.stroke = borderColorOf(border);
  return m;
}
