// Port of feature/markup-layers domain + presentation model: MarkupLayer / LayerType / ShapeMode (ShapeLayerModeExt),
// DropShadow, EditBoxState (geometry, bounds coercion, normalized position), UiMarkupLayer, UiMarkupLayerGrouping
// (group transforms, leaf flattening, bounds) and the history snapshots.
// Geometry is in px like the source (offset from the canvas centre, content size measured in px).
import { BLEND_SRC_OVER } from '../Blending';

// ------------------------------------------------------------------ shape modes

export const SK_LINE = 0;
export const SK_ARROW = 1;
export const SK_DOUBLE_ARROW = 2;
export const SK_LINE_ARROW = 3;
export const SK_DOUBLE_LINE_ARROW = 4;
export const SK_RECT = 5;
export const SK_OUTLINED_RECT = 6;
export const SK_OVAL = 7;
export const SK_OUTLINED_OVAL = 8;
export const SK_TRIANGLE = 9;
export const SK_OUTLINED_TRIANGLE = 10;
export const SK_POLYGON = 11;
export const SK_OUTLINED_POLYGON = 12;
export const SK_STAR = 13;
export const SK_OUTLINED_STAR = 14;

// ShapeMode.Kind names (project files store modeName)
export const SHAPE_KIND_NAMES: string[] = ['Line', 'Arrow', 'DoubleArrow', 'LineArrow', 'DoubleLineArrow', 'Rect',
  'OutlinedRect', 'Oval', 'OutlinedOval', 'Triangle', 'OutlinedTriangle', 'Polygon', 'OutlinedPolygon', 'Star',
  'OutlinedStar'];

export const SHAPE_KIND_TITLES: string[] = ['line', 'arrow', 'double_arrow', 'line_arrow', 'double_line_arrow', 'rect',
  'outlined_rect', 'oval', 'outlined_oval', 'triangle', 'outlined_triangle', 'polygon', 'outlined_polygon', 'star',
  'outlined_star'];

export const SHAPE_KIND_ICONS: string[] = ['Rounded.Line', 'Rounded.FreeArrow', 'Rounded.FreeDoubleArrow',
  'Rounded.LineArrow', 'Rounded.LineDoubleArrow', 'Rounded.Square', 'Rounded.CheckBoxOutlineBlank', 'Rounded.Circle',
  'Outlined.Circle', 'Rounded.Triangle', 'Outlined.Triangle', 'Rounded.Polygon', 'Outlined.Polygon', 'Rounded.Star',
  'Outlined.Star'];

const DEFAULT_ARROW_SIZE_SCALE = 3;
const DEFAULT_ARROW_ANGLE = 150;
const DEFAULT_VERTICES = 5;
const DEFAULT_INNER_RADIUS_RATIO = 0.5;
const DEFAULT_RECT_CORNER_RADIUS = 0;

export class ShapeMode {
  kind: number;
  sizeScale: number = DEFAULT_ARROW_SIZE_SCALE;
  angle: number = DEFAULT_ARROW_ANGLE;
  rotationDegrees: number = 0;
  cornerRadius: number = DEFAULT_RECT_CORNER_RADIUS;
  fillColor: number | null = null;
  vertices: number = DEFAULT_VERTICES;
  isRegular: boolean = false;
  innerRadiusRatio: number = DEFAULT_INNER_RADIUS_RATIO;

  constructor(kind: number) {
    this.kind = kind;
  }

  copy(): ShapeMode {
    const m = new ShapeMode(this.kind);
    m.sizeScale = this.sizeScale;
    m.angle = this.angle;
    m.rotationDegrees = this.rotationDegrees;
    m.cornerRadius = this.cornerRadius;
    m.fillColor = this.fillColor;
    m.vertices = this.vertices;
    m.isRegular = this.isRegular;
    m.innerRadiusRatio = this.innerRadiusRatio;
    return m;
  }

  isArrow(): boolean {
    return this.kind >= SK_ARROW && this.kind <= SK_DOUBLE_LINE_ARROW;
  }

  isRect(): boolean {
    return this.kind === SK_RECT || this.kind === SK_OUTLINED_RECT;
  }

  isPolygon(): boolean {
    return this.kind === SK_POLYGON || this.kind === SK_OUTLINED_POLYGON;
  }

  isStar(): boolean {
    return this.kind === SK_STAR || this.kind === SK_OUTLINED_STAR;
  }

  isOutlined(): boolean {
    return this.kind === SK_OUTLINED_RECT || this.kind === SK_OUTLINED_OVAL || this.kind === SK_OUTLINED_TRIANGLE ||
      this.kind === SK_OUTLINED_POLYGON || this.kind === SK_OUTLINED_STAR;
  }

  isFilled(): boolean {
    return this.kind === SK_RECT || this.kind === SK_OVAL || this.kind === SK_TRIANGLE || this.kind === SK_POLYGON ||
      this.kind === SK_STAR || this.kind === SK_ARROW || this.kind === SK_DOUBLE_ARROW;
  }

  usesStrokeWidth(): boolean {
    return this.kind === SK_LINE || this.kind === SK_LINE_ARROW || this.kind === SK_DOUBLE_LINE_ARROW ||
    this.isOutlined();
  }

  // the values a mode does not have read as the defaults (arrowSizeScale(), vertices(), ...)
  arrowSizeScale(): number {
    return this.isArrow() ? this.sizeScale : DEFAULT_ARROW_SIZE_SCALE;
  }

  arrowAngle(): number {
    return this.isArrow() ? this.angle : DEFAULT_ARROW_ANGLE;
  }

  verticesValue(): number {
    return this.isPolygon() || this.isStar() ? this.vertices : DEFAULT_VERTICES;
  }

  rotationValue(): number {
    return this.isRect() || this.isPolygon() || this.isStar() ? this.rotationDegrees : 0;
  }

  cornerRadiusValue(): number {
    return this.isRect() ? this.cornerRadius : DEFAULT_RECT_CORNER_RADIUS;
  }

  isRegularValue(): boolean {
    return this.isPolygon() || this.isStar() ? this.isRegular : false;
  }

  innerRadiusValue(): number {
    return this.isStar() ? this.innerRadiusRatio : DEFAULT_INNER_RADIUS_RATIO;
  }

  fillColorValue(): number | null {
    return this.isOutlined() ? this.fillColor : null;
  }

  // withSavedStateFrom: parameters of the same family carry over
  withSavedStateFrom(previous: ShapeMode): ShapeMode {
    const m = this.copy();
    if (previous.isArrow() && m.isArrow()) {
      m.sizeScale = previous.sizeScale;
      m.angle = previous.angle;
    } else if (previous.isRect() && m.isRect()) {
      m.rotationDegrees = previous.rotationDegrees;
      m.cornerRadius = previous.cornerRadius;
    } else if (previous.isPolygon() && m.isPolygon()) {
      m.vertices = previous.vertices;
      m.rotationDegrees = previous.rotationDegrees;
      m.isRegular = previous.isRegular;
    } else if (previous.isStar() && m.isStar()) {
      m.vertices = previous.vertices;
      m.innerRadiusRatio = previous.innerRadiusRatio;
      m.rotationDegrees = previous.rotationDegrees;
      m.isRegular = previous.isRegular;
    }
    return m;
  }
}

function geometryFamily(kind: number): number {
  if (kind === SK_LINE || kind === SK_LINE_ARROW || kind === SK_DOUBLE_LINE_ARROW) {
    return 0;
  }
  if (kind === SK_ARROW || kind === SK_DOUBLE_ARROW) {
    return 1;
  }
  if (kind === SK_RECT || kind === SK_OUTLINED_RECT || kind === SK_OVAL || kind === SK_OUTLINED_OVAL) {
    return 2;
  }
  if (kind === SK_TRIANGLE || kind === SK_OUTLINED_TRIANGLE) {
    return 3;
  }
  if (kind === SK_POLYGON || kind === SK_OUTLINED_POLYGON) {
    return 4;
  }
  return 5;
}

// preferredSizePreset: [widthRatio, heightRatio]
function sizePreset(kind: number): number[] {
  switch (geometryFamily(kind)) {
    case 0:
      return [0.5, 0.1];
    case 1:
      return [0.5, 0.2];
    case 2:
      return [0.42, 0.42];
    case 3:
      return [0.36, 0.32];
    case 4:
      return [0.36, 0.36];
    default:
      return [0.38, 0.38];
  }
}

// resolveMarkupLayerShapeMode: by name, else by ordinal, else OutlinedRect
export function shapeKindFrom(name: string | undefined | null, ordinal: number | undefined | null): number {
  if (name !== undefined && name !== null) {
    const i = SHAPE_KIND_NAMES.indexOf(name);
    if (i >= 0) {
      return i;
    }
  }
  if (ordinal !== undefined && ordinal !== null && ordinal >= 0 && ordinal < SHAPE_KIND_NAMES.length) {
    return ordinal;
  }
  return SK_OUTLINED_RECT;
}

// ------------------------------------------------------------------ layer types

export const LT_TEXT = 0;
export const LT_IMAGE = 1;
export const LT_STICKER = 2;
export const LT_SHAPE = 3;

export const DEC_BOLD = 0;
export const DEC_ITALIC = 1;
export const DEC_UNDERLINE = 2;
export const DEC_LINE_THROUGH = 3;
export const DECORATION_NAMES: string[] = ['Bold', 'Italic', 'Underline', 'LineThrough'];
export const DECORATION_ICONS: string[] = ['Rounded.FormatBold', 'Rounded.FormatItalic', 'Rounded.FormatUnderlined',
  'Rounded.FormatStrikethrough'];
export const ALIGNMENT_NAMES: string[] = ['Start', 'Center', 'End'];

export class DropShadow {
  color: number = 0xFF000000;
  offsetX: number = 0;
  offsetY: number = 6;
  blurRadius: number = 12;

  copy(): DropShadow {
    const s = new DropShadow();
    s.color = this.color;
    s.offsetX = this.offsetX;
    s.offsetY = this.offsetY;
    s.blurRadius = this.blurRadius;
    return s;
  }
}

export class Outline {
  color: number;
  width: number;

  constructor(color: number, width: number) {
    this.color = color;
    this.width = width;
  }

  copy(): Outline {
    return new Outline(this.color, this.width);
  }
}

export class TextGeometry {
  scaleX: number = 1;
  skewX: number = 0;

  copy(): TextGeometry {
    const g = new TextGeometry();
    g.scaleX = this.scaleX;
    g.skewX = this.skewX;
    return g;
  }
}

// shadow padding (calculateShadowPadding): [left, top, right, bottom] px
export function shadowPadding(s: DropShadow | null): number[] {
  if (s === null) {
    return [0, 0, 0, 0];
  }
  const b = Math.max(0, s.blurRadius);
  return [Math.max(0, b - s.offsetX), Math.max(0, b - s.offsetY), Math.max(0, b + s.offsetX),
    Math.max(0, b + s.offsetY)];
}

export class LayerType {
  kind: number;
  // text
  color: number = 0xFF000000;
  size: number = 0.5;
  font: string = ''; // DomainFontFamily.asString() ('' = none / app font)
  backgroundColor: number = 0;
  text: string = 'Text';
  decorations: number[] = [];
  outline: Outline | null = null;
  alignment: number = 0;
  geometry: TextGeometry | null = null;
  shadow: DropShadow | null = null;
  // picture: a uri (image) or an emoji rawfile path / android asset uri (sticker)
  imageData: string = '';
  // shape
  shapeMode: ShapeMode = new ShapeMode(SK_STAR);
  strokeWidth: number = 16;
  widthRatio: number = 0.35;
  heightRatio: number = 0.35;

  constructor(kind: number) {
    this.kind = kind;
  }

  copy(): LayerType {
    const t = new LayerType(this.kind);
    t.color = this.color;
    t.size = this.size;
    t.font = this.font;
    t.backgroundColor = this.backgroundColor;
    t.text = this.text;
    t.decorations = this.decorations.slice();
    t.outline = this.outline !== null ? this.outline.copy() : null;
    t.alignment = this.alignment;
    t.geometry = this.geometry !== null ? this.geometry.copy() : null;
    t.shadow = this.shadow !== null ? this.shadow.copy() : null;
    t.imageData = this.imageData;
    t.shapeMode = this.shapeMode.copy();
    t.strokeWidth = this.strokeWidth;
    t.widthRatio = this.widthRatio;
    t.heightRatio = this.heightRatio;
    return t;
  }

  has(dec: number): boolean {
    return this.decorations.indexOf(dec) >= 0;
  }

  // a stable string of everything that changes how the layer looks
  key(): string {
    const parts: string[] = [`${this.kind}`];
    if (this.kind === LT_TEXT) {
      parts.push(`${this.color}`, `${this.size}`, this.font, `${this.backgroundColor}`, this.text,
        this.decorations.join(','), this.outline !== null ? `${this.outline.color}/${this.outline.width}` : '-',
        `${this.alignment}`, this.geometry !== null ? `${this.geometry.scaleX}/${this.geometry.skewX}` : '-');
    } else if (this.kind === LT_SHAPE) {
      const m = this.shapeMode;
      parts.push(`${m.kind}/${m.sizeScale}/${m.angle}/${m.rotationDegrees}/${m.cornerRadius}/${m.fillColor}/` +
        `${m.vertices}/${m.isRegular}/${m.innerRadiusRatio}`, `${this.color}`, `${this.strokeWidth}`,
        `${this.widthRatio}`, `${this.heightRatio}`);
    } else {
      parts.push(this.imageData);
    }
    const s = this.shadow;
    parts.push(s !== null ? `${s.color}/${s.offsetX}/${s.offsetY}/${s.blurRadius}` : '-');
    return parts.join('|');
  }
}

export function defaultShapeType(): LayerType {
  const t = new LayerType(LT_SHAPE);
  t.shapeMode = new ShapeMode(SK_STAR);
  t.color = 0xFF000000;
  return t;
}

// withPreferredInitialGeometryFor
export function shapeTypeFor(mode: ShapeMode): LayerType {
  const t = defaultShapeType();
  const p = sizePreset(mode.kind);
  t.shapeMode = mode;
  t.widthRatio = p[0];
  t.heightRatio = p[1];
  return t;
}

// withPreferredGeometryFor: a mode of another geometry family takes its preferred size
export function withPreferredGeometry(type: LayerType, mode: ShapeMode): LayerType {
  const t = type.copy();
  const previous = type.shapeMode.kind;
  t.shapeMode = mode;
  if (geometryFamily(previous) !== geometryFamily(mode.kind)) {
    const p = sizePreset(mode.kind);
    t.widthRatio = p[0];
    t.heightRatio = p[1];
  }
  return t;
}

export function layerCornerRadiusPercent(type: LayerType, value: number): number {
  return type.kind === LT_SHAPE ? 0 : Math.max(0, Math.min(50, Math.round(value)));
}

// ------------------------------------------------------------------ edit box geometry

const SCALE_MIN = 0.1;
const SCALE_MAX = 10;
const MIN_SCALE_EPSILON = 0.0001;

export class Vec {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

export class Size2 {
  w: number;
  h: number;

  constructor(w: number, h: number) {
    this.w = w;
    this.h = h;
  }

  specified(): boolean {
    return this.w > 0 && this.h > 0;
  }

  eq(o: Size2): boolean {
    return this.w === o.w && this.h === o.h;
  }
}

function clamp(v: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, v));
}

// rotatedHalfExtents: rounded rectangle support extents at any rotation
export function rotatedHalfExtents(size: Size2, degrees: number, cornerPercent: number): Vec {
  const hw = size.w / 2;
  const hh = size.h / 2;
  const r = clamp(Math.min(size.w, size.h) * (clamp(cornerPercent, 0, 50) / 100), 0, Math.min(hw, hh));
  const ihw = Math.max(0, hw - r);
  const ihh = Math.max(0, hh - r);
  const rad = degrees * Math.PI / 180;
  const c = Math.abs(Math.cos(rad));
  const s = Math.abs(Math.sin(rad));
  return new Vec(ihw * c + ihh * s + r, ihw * s + ihh * c + r);
}

function coerceInteractiveScale(current: number, target: number): number {
  const safe = Math.max(MIN_SCALE_EPSILON, target);
  if (safe >= SCALE_MIN) {
    return Math.min(SCALE_MAX, safe);
  }
  if (current < SCALE_MIN) {
    return Math.min(SCALE_MAX, safe);
  }
  return SCALE_MIN;
}

function normalizeEdgeAware(v: number, axis: number, layer: number): number {
  const a = Math.max(1, axis);
  const l = Math.max(1, layer);
  const maxInside = a - l;
  if (maxInside > 0) {
    if (v < 0) {
      return v / l;
    }
    if (v + l > a) {
      return 1 + (v - maxInside) / l;
    }
    return v / maxInside;
  }
  if (maxInside === 0) {
    if (v < 0) {
      return v / l;
    }
    if (v > 0) {
      return 1 + v / l;
    }
    return 0;
  }
  if (v > 0) {
    return -v / l;
  }
  if (v < maxInside) {
    return 1 + (maxInside - v) / l;
  }
  return v / maxInside;
}

function denormalizeEdgeAware(v: number, axis: number, layer: number): number {
  const a = Math.max(1, axis);
  const l = Math.max(1, layer);
  const maxInside = a - l;
  if (maxInside > 0) {
    if (v < 0) {
      return v * l;
    }
    if (v > 1) {
      return maxInside + (v - 1) * l;
    }
    return v * maxInside;
  }
  if (maxInside === 0) {
    if (v < 0) {
      return v * l;
    }
    if (v > 1) {
      return (v - 1) * l;
    }
    return 0;
  }
  if (v < 0) {
    return -v * l;
  }
  if (v > 1) {
    return maxInside - (v - 1) * l;
  }
  return v * maxInside;
}

@ObservedV2
export class EditBoxState {
  @Trace scale: number = 1;
  @Trace rotation: number = 0;
  @Trace flipH: boolean = false;
  @Trace flipV: boolean = false;
  @Trace offsetX: number = 0;
  @Trace offsetY: number = 0;
  @Trace alpha: number = 1;
  @Trace isActive: boolean = false;
  @Trace isVisible: boolean = true;
  @Trace coerceToBounds: boolean = true;
  @Trace contentW: number = 0;
  @Trace contentH: number = 0;
  @Trace canvasW: number = 0;
  @Trace canvasH: number = 0;
  preserveGeometryOnNextCanvasResize: boolean = false;

  copy(): EditBoxState {
    const s = new EditBoxState();
    s.scale = this.scale;
    s.rotation = this.rotation;
    s.flipH = this.flipH;
    s.flipV = this.flipV;
    s.offsetX = this.offsetX;
    s.offsetY = this.offsetY;
    s.alpha = this.alpha;
    s.isActive = this.isActive;
    s.isVisible = this.isVisible;
    s.coerceToBounds = this.coerceToBounds;
    s.contentW = this.contentW;
    s.contentH = this.contentH;
    s.canvasW = this.canvasW;
    s.canvasH = this.canvasH;
    s.preserveGeometryOnNextCanvasResize = this.preserveGeometryOnNextCanvasResize;
    return s;
  }

  content(): Size2 {
    return new Size2(this.contentW, this.contentH);
  }

  canvas(): Size2 {
    return new Size2(this.canvasW, this.canvasH);
  }

  setVisible(v: boolean): void {
    if (!v) {
      this.isActive = false;
    }
    this.isVisible = v;
  }

  // applyChanges: the offset change is in the layer's own (scaled, rotated) space
  applyChanges(parentW: number, parentH: number, content: Size2, corner: number, zoom: number, dx: number, dy: number,
    rot: number): void {
    const rad = this.rotation * Math.PI / 180;
    const sx = dx * this.scale;
    const sy = dy * this.scale;
    this.applyChangeSet(parentW, parentH, content, corner, zoom, sx * Math.cos(rad) - sy * Math.sin(rad),
      sx * Math.sin(rad) + sy * Math.cos(rad), rot);
  }

  applyGlobalChanges(parentW: number, parentH: number, content: Size2, corner: number, zoom: number, dx: number,
    dy: number, rot: number): void {
    this.applyChangeSet(parentW, parentH, content, corner, zoom, dx, dy, rot);
  }

  private applyChangeSet(parentW: number, parentH: number, content: Size2, corner: number, zoom: number, dx: number,
    dy: number, rot: number): void {
    this.rotation += rot;
    this.scale = coerceInteractiveScale(this.scale, this.scale * zoom);
    const he = rotatedHalfExtents(content, this.rotation, corner);
    const maxX = Math.abs(parentW / 2 - he.x * this.scale);
    const maxY = Math.abs(parentH / 2 - he.y * this.scale);
    const nx = this.offsetX + dx;
    const ny = this.offsetY + dy;
    this.offsetX = this.coerceToBounds ? clamp(nx, -maxX, maxX) : nx;
    this.offsetY = this.coerceToBounds ? clamp(ny, -maxY, maxY) : ny;
  }

  // syncCanvasGeometry / adjustByCanvasGeometry
  syncCanvasGeometry(canvas: Size2, content: Size2, forceScaleAdjustment: boolean = false, corner: number = 0,
    adjustScale: boolean = true, preserveBoundsPosition: boolean = false): void {
    const prevCanvas = this.canvas();
    const prevContent = this.content();
    if (prevCanvas.eq(canvas) && prevContent.eq(content)) {
      this.preserveGeometryOnNextCanvasResize = false;
      return;
    }
    if (this.preserveGeometryOnNextCanvasResize) {
      this.setSizes(canvas, content);
      this.preserveGeometryOnNextCanvasResize = false;
      return;
    }
    if (!(prevCanvas.w === 0 && prevCanvas.h === 0) && !prevCanvas.eq(canvas)) {
      if (prevCanvas.w <= 0 || prevCanvas.h <= 0 || canvas.w <= 0 || canvas.h <= 0) {
        this.setSizes(canvas, content);
        return;
      }
      const normalized = preserveBoundsPosition ?
        normalizedPositionOf(prevCanvas, prevContent, this.offsetX, this.offsetY, this.scale, this.rotation, corner) :
        null;
      const sx = canvas.w / prevCanvas.w;
      const sy = canvas.h / prevCanvas.h;
      const referenceScale = Math.min(canvas.w, canvas.h) / Math.min(prevCanvas.w, prevCanvas.h);
      const contentReference = prevContent.specified() && content.specified() ?
        Math.min(content.w, content.h) / Math.min(prevContent.w, prevContent.h) : 0;
      if (adjustScale && contentReference > 0 && prevContent.specified() && content.specified() &&
        (forceScaleAdjustment || !boundedByCanvas(prevContent, prevCanvas))) {
        this.scale = clamp(this.scale * referenceScale / contentReference, SCALE_MIN, SCALE_MAX);
      }
      const target = normalized !== null ?
        offsetForNormalized(normalized, canvas, content, this.scale, this.rotation, corner) : null;
      if (target !== null) {
        this.offsetX = target.x;
        this.offsetY = target.y;
      } else {
        this.offsetX = this.offsetX * sx;
        this.offsetY = this.offsetY * sy;
      }
    }
    this.setSizes(canvas, content);
  }

  private setSizes(canvas: Size2, content: Size2): void {
    this.canvasW = canvas.w;
    this.canvasH = canvas.h;
    this.contentW = content.w;
    this.contentH = content.h;
  }

  normalizedPosition(corner: number): Vec | null {
    return normalizedPositionOf(this.canvas(), this.content(), this.offsetX, this.offsetY, this.scale, this.rotation,
      corner);
  }

  setNormalizedPosition(x: number | null, y: number | null, corner: number): void {
    if (x === null && y === null) {
      return;
    }
    const cw = this.canvasW;
    const ch = this.canvasH;
    if (cw <= 0 || ch <= 0 || this.contentW <= 0 || this.contentH <= 0) {
      return;
    }
    const he = rotatedHalfExtents(this.content(), this.rotation, corner);
    const hw = he.x * this.scale;
    const hh = he.y * this.scale;
    const curLeft = cw / 2 + this.offsetX - hw;
    const curTop = ch / 2 + this.offsetY - hh;
    const left = x !== null ? denormalizeEdgeAware(x, cw, hw * 2) : curLeft;
    const top = y !== null ? denormalizeEdgeAware(y, ch, hh * 2) : curTop;
    const tx = left - cw / 2 + hw;
    const ty = top - ch / 2 + hh;
    this.applyGlobalChanges(cw, ch, this.content(), corner, 1, tx - this.offsetX, ty - this.offsetY, 0);
  }

  setScalePrecisely(target: number, corner: number): void {
    const s = coerceInteractiveScale(this.scale, target);
    if (this.contentW <= 0 || this.contentH <= 0) {
      this.scale = s;
      return;
    }
    const cw = this.canvasW > 0 ? this.canvasW : this.contentW;
    const ch = this.canvasH > 0 ? this.canvasH : this.contentH;
    this.applyGlobalChanges(cw, ch, this.content(), corner, s / Math.max(0.0001, this.scale), 0, 0, 0);
  }

  // moveBy (MarkupLayersComponent)
  moveBy(dx: number, dy: number, corner: number): void {
    if (this.contentW <= 0 || this.contentH <= 0) {
      this.offsetX += dx;
      this.offsetY += dy;
      return;
    }
    const cw = this.canvasW > 0 ? this.canvasW : this.contentW;
    const ch = this.canvasH > 0 ? this.canvasH : this.contentH;
    this.applyGlobalChanges(cw, ch, this.content(), corner, 1, dx, dy, 0);
  }
}

function boundedByCanvas(content: Size2, canvas: Size2): boolean {
  const mw = Math.floor(canvas.w / 2);
  const mh = Math.floor(canvas.h / 2);
  return content.w >= mw - 1 || content.h >= mh - 1;
}

function normalizedPositionOf(canvas: Size2, content: Size2, ox: number, oy: number, scale: number, rotation: number,
  corner: number): Vec | null {
  if (canvas.w <= 0 || canvas.h <= 0 || content.w <= 0 || content.h <= 0) {
    return null;
  }
  const he = rotatedHalfExtents(content, rotation, corner);
  const hw = he.x * scale;
  const hh = he.y * scale;
  const left = canvas.w / 2 + ox - hw;
  const top = canvas.h / 2 + oy - hh;
  return new Vec(normalizeEdgeAware(left, canvas.w, hw * 2), normalizeEdgeAware(top, canvas.h, hh * 2));
}

function offsetForNormalized(n: Vec, canvas: Size2, content: Size2, scale: number, rotation: number,
  corner: number): Vec | null {
  if (canvas.w <= 0 || canvas.h <= 0 || content.w <= 0 || content.h <= 0) {
    return null;
  }
  const he = rotatedHalfExtents(content, rotation, corner);
  const hw = he.x * scale;
  const hh = he.y * scale;
  const left = denormalizeEdgeAware(n.x, canvas.w, hw * 2);
  const top = denormalizeEdgeAware(n.y, canvas.h, hh * 2);
  return new Vec(left - canvas.w / 2 + hw, top - canvas.h / 2 + hh);
}

// ------------------------------------------------------------------ layers

let layerIdCounter: number = 1;
let instanceCounter: number = 1;

export function noteLayerId(id: number): void {
  layerIdCounter = Math.max(layerIdCounter, id + 1);
}

@ObservedV2
export class MarkupLayer {
  id: number;
  // unique per object (a replaced layer keeps its id but must be drawn again)
  uid: number = instanceCounter++;
  @Trace type: LayerType;
  @Trace visibleLineCount: number | null = null;
  @Trace cornerRadiusPercent: number = 0;
  @Trace blendingMode: number = BLEND_SRC_OVER;
  @Trace isLocked: boolean = false;
  @Trace groupedLayers: MarkupLayer[] = [];
  @Trace state: EditBoxState;

  constructor(type: LayerType, state?: EditBoxState, id?: number) {
    this.id = id !== undefined ? id : layerIdCounter++;
    this.type = type;
    if (state !== undefined) {
      this.state = state;
    } else {
      this.state = new EditBoxState();
      this.state.isActive = true;
    }
  }

  isGroup(): boolean {
    return this.groupedLayers.length > 0;
  }

  // copy with the same id (data class copy)
  copy(): MarkupLayer {
    const l = new MarkupLayer(this.type, this.state.copy(), this.id);
    l.visibleLineCount = this.visibleLineCount;
    l.cornerRadiusPercent = this.cornerRadiusPercent;
    l.blendingMode = this.blendingMode;
    l.isLocked = this.isLocked;
    l.groupedLayers = this.groupedLayers;
    return l;
  }

  uiCornerRadiusPercent(): number {
    return this.isGroup() ? 0 : layerCornerRadiusPercent(this.type, this.cornerRadiusPercent);
  }

  deepDuplicate(): MarkupLayer {
    const st = this.state.copy();
    st.isActive = false;
    const l = new MarkupLayer(this.type.copy(), st);
    l.visibleLineCount = this.visibleLineCount;
    l.cornerRadiusPercent = this.cornerRadiusPercent;
    l.blendingMode = this.blendingMode;
    l.isLocked = this.isLocked;
    l.groupedLayers = this.groupedLayers.map((c: MarkupLayer) => c.deepDuplicate());
    return l;
  }

  renderCopy(): MarkupLayer {
    const st = this.state.copy();
    st.isActive = false;
    const l = new MarkupLayer(this.type, st, this.id);
    l.visibleLineCount = this.visibleLineCount;
    l.cornerRadiusPercent = this.cornerRadiusPercent;
    l.blendingMode = this.blendingMode;
    l.groupedLayers = this.groupedLayers.map((c: MarkupLayer) => c.renderCopy());
    return l;
  }

  effectiveCoerceToBounds(): boolean {
    return this.state.coerceToBounds && this.groupedLayers.every((c: MarkupLayer) => c.effectiveCoerceToBounds());
  }

  withCoerceToBoundsRecursively(value: boolean): MarkupLayer {
    const l = this.copy();
    l.groupedLayers = this.groupedLayers.map((c: MarkupLayer) => c.withCoerceToBoundsRecursively(value));
    l.state.coerceToBounds = value;
    return l;
  }

  visualBounds(): LayerBounds {
    const size = this.state.content().specified() ? this.state.content() : new Size2(1, 1);
    const he = rotatedHalfExtents(size, this.state.rotation, this.uiCornerRadiusPercent());
    const hw = he.x * this.state.scale;
    const hh = he.y * this.state.scale;
    return new LayerBounds(this.state.offsetX - hw, this.state.offsetY - hh, this.state.offsetX + hw,
      this.state.offsetY + hh);
  }

  // canvasLeafLayers: the group's leaves with the composed transforms, in canvas space
  canvasLeafLayers(canvas?: Size2, coerceScale: boolean = false): MarkupLayer[] {
    const root = this.state.copy();
    root.syncCanvasGeometry(canvas !== undefined ? canvas : this.state.canvas(), root.content(), true);
    if (coerceScale) {
      root.scale = 1;
    }
    const out: MarkupLayer[] = [];
    this.groupedLayers.forEach((c: MarkupLayer) => {
      flattenLeaves(c, toTransform(root, true), root.alpha, root.isVisible, root.canvas(), out);
    });
    return out;
  }

  groupContentSize(): Size2 | null {
    const leaves: MarkupLayer[] = [];
    this.groupedLayers.forEach((c: MarkupLayer) => flattenLeaves(c, null, 1, true, c.state.canvas(), leaves));
    const b = combinedBounds(leaves);
    return b !== null ? b.toSize() : null;
  }

  coerceGroupToBounds(): void {
    if (!this.isGroup() || !this.state.coerceToBounds) {
      return;
    }
    const canvas = this.state.canvas();
    if (!canvas.specified()) {
      return;
    }
    const b = combinedBounds(this.canvasLeafLayers(canvas));
    if (b === null) {
      return;
    }
    const c = b.offsetCorrection(canvas);
    if (c.x !== 0 || c.y !== 0) {
      this.state.offsetX += c.x;
      this.state.offsetY += c.y;
    }
  }

  applyGroupGlobalChanges(zoom: number, dx: number, dy: number, rot: number): void {
    if (!this.isGroup()) {
      return;
    }
    const target = coerceInteractiveScale(this.state.scale, this.state.scale * zoom);
    const proposed = this.state.copy();
    proposed.scale = target;
    proposed.rotation = this.state.rotation + rot;
    proposed.offsetX = this.state.offsetX + dx;
    proposed.offsetY = this.state.offsetY + dy;
    let ox = proposed.offsetX;
    let oy = proposed.offsetY;
    if (proposed.coerceToBounds && proposed.canvas().specified()) {
      const tmp = this.copy();
      tmp.state = proposed;
      const b = combinedBounds(tmp.canvasLeafLayers(proposed.canvas()));
      if (b !== null) {
        const c = b.offsetCorrection(proposed.canvas());
        ox += c.x;
        oy += c.y;
      }
    }
    this.state.scale = target;
    this.state.rotation = proposed.rotation;
    this.state.offsetX = ox;
    this.state.offsetY = oy;
  }

  setGroupScalePrecisely(target: number): void {
    const resolved = coerceInteractiveScale(this.state.scale, target);
    this.applyGroupGlobalChanges(resolved / Math.max(0.0001, this.state.scale), 0, 0, 0);
  }

  // groupChildAt
  childAt(cx: number, cy: number): MarkupLayer {
    const l = this.copy();
    l.state.offsetX = this.state.offsetX - cx;
    l.state.offsetY = this.state.offsetY - cy;
    l.state.isActive = false;
    return l;
  }

  // composeToParentSpace
  composeToParent(parent: MarkupLayer): MarkupLayer {
    const detached = this.detached();
    const t = toTransform(parent.state, true).compose(toTransform(detached.state, true));
    const d = t.decompose();
    const l = detached.copy();
    l.state.scale = d.scale;
    l.state.rotation = d.rotation;
    l.state.flipH = d.flipH;
    l.state.flipV = d.flipV;
    l.state.offsetX = t.ox;
    l.state.offsetY = t.oy;
    l.state.alpha = clamp(parent.state.alpha * detached.state.alpha, 0, 1);
    l.state.isActive = false;
    l.state.canvasW = parent.state.canvasW;
    l.state.canvasH = parent.state.canvasH;
    l.state.isVisible = parent.state.isVisible && detached.state.isVisible;
    return l;
  }

  private detached(): MarkupLayer {
    const l = this.copy();
    l.groupedLayers = this.groupedLayers.map((c: MarkupLayer) => c.detached());
    l.state.isActive = false;
    return l;
  }

  // flattenToDomain: what the renderer draws
  flatten(): MarkupLayer[] {
    if (!this.isGroup()) {
      return [this];
    }
    return this.canvasLeafLayers(this.state.canvas());
  }
}

export class LayerBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;

  constructor(l: number, t: number, r: number, b: number) {
    this.left = l;
    this.top = t;
    this.right = r;
    this.bottom = b;
  }

  cx(): number {
    return (this.left + this.right) / 2;
  }

  cy(): number {
    return (this.top + this.bottom) / 2;
  }

  plus(o: LayerBounds): LayerBounds {
    return new LayerBounds(Math.min(this.left, o.left), Math.min(this.top, o.top), Math.max(this.right, o.right),
      Math.max(this.bottom, o.bottom));
  }

  toSize(): Size2 {
    return new Size2(Math.max(1, Math.round(Math.ceil(this.right - this.left))),
      Math.max(1, Math.round(Math.ceil(this.bottom - this.top))));
  }

  offsetCorrection(canvas: Size2): Vec {
    return new Vec(axisCoerceDelta(-canvas.w / 2, canvas.w / 2, this.left, this.right),
      axisCoerceDelta(-canvas.h / 2, canvas.h / 2, this.top, this.bottom));
  }
}

function axisCoerceDelta(minEdge: number, maxEdge: number, start: number, end: number): number {
  const size = end - start;
  const available = maxEdge - minEdge;
  if (size <= available) {
    if (start < minEdge) {
      return minEdge - start;
    }
    if (end > maxEdge) {
      return maxEdge - end;
    }
    return 0;
  }
  if (start > minEdge) {
    return minEdge - start;
  }
  if (end < maxEdge) {
    return maxEdge - end;
  }
  return 0;
}

export function combinedBounds(layers: MarkupLayer[]): LayerBounds | null {
  let b: LayerBounds | null = null;
  layers.forEach((l: MarkupLayer) => {
    const v = l.visualBounds();
    b = b === null ? v : (b as LayerBounds).plus(v);
  });
  return b;
}

class LayerTransform {
  m00: number;
  m01: number;
  m10: number;
  m11: number;
  ox: number;
  oy: number;

  constructor(m00: number, m01: number, m10: number, m11: number, ox: number, oy: number) {
    this.m00 = m00;
    this.m01 = m01;
    this.m10 = m10;
    this.m11 = m11;
    this.ox = ox;
    this.oy = oy;
  }

  compose(c: LayerTransform): LayerTransform {
    return new LayerTransform(
      this.m00 * c.m00 + this.m01 * c.m10, this.m00 * c.m01 + this.m01 * c.m11,
      this.m10 * c.m00 + this.m11 * c.m10, this.m10 * c.m01 + this.m11 * c.m11,
      this.ox + this.m00 * c.ox + this.m01 * c.oy, this.oy + this.m10 * c.ox + this.m11 * c.oy);
  }

  decompose(): Decomposed {
    const scale = Math.max(0.0001, Math.sqrt(this.m00 * this.m00 + this.m10 * this.m10));
    const det = this.m00 * this.m11 - this.m01 * this.m10;
    if (det < 0) {
      return new Decomposed(scale, Math.atan2(-this.m10, -this.m00) * 180 / Math.PI, true, false);
    }
    return new Decomposed(scale, Math.atan2(this.m10, this.m00) * 180 / Math.PI, false, false);
  }
}

class Decomposed {
  scale: number;
  rotation: number;
  flipH: boolean;
  flipV: boolean;

  constructor(scale: number, rotation: number, flipH: boolean, flipV: boolean) {
    this.scale = scale;
    this.rotation = rotation;
    this.flipH = flipH;
    this.flipV = flipV;
  }
}

function toTransform(s: EditBoxState, includeScale: boolean): LayerTransform {
  const a = s.rotation * Math.PI / 180;
  const c = Math.cos(a);
  const sn = Math.sin(a);
  const sc = includeScale ? s.scale : 1;
  const sx = sc * (s.flipH ? -1 : 1);
  const sy = sc * (s.flipV ? -1 : 1);
  return new LayerTransform(c * sx, -sn * sy, sn * sx, c * sy, s.offsetX, s.offsetY);
}

function flattenLeaves(l: MarkupLayer, parent: LayerTransform | null, alpha: number, visible: boolean,
  rootCanvas: Size2, out: MarkupLayer[]): void {
  const t = parent !== null ? parent.compose(toTransform(l.state, true)) : toTransform(l.state, true);
  const a = clamp(alpha * l.state.alpha, 0, 1);
  const v = visible && l.state.isVisible;
  if (l.isGroup()) {
    l.groupedLayers.forEach((c: MarkupLayer) => flattenLeaves(c, t, a, v, rootCanvas, out));
    return;
  }
  const d = t.decompose();
  const leaf = l.copy();
  leaf.groupedLayers = [];
  leaf.state.scale = d.scale;
  leaf.state.rotation = d.rotation;
  leaf.state.flipH = d.flipH;
  leaf.state.flipV = d.flipV;
  leaf.state.offsetX = t.ox;
  leaf.state.offsetY = t.oy;
  leaf.state.alpha = a;
  leaf.state.canvasW = rootCanvas.w;
  leaf.state.canvasH = rootCanvas.h;
  leaf.state.isVisible = v;
  leaf.state.isActive = false;
  out.push(leaf);
}

// toPreviewGroupData: the leaves centred on their bounds (side menu preview)
export class GroupPreview {
  layers: MarkupLayer[] = [];
  size: Size2 = new Size2(1, 1);
  referenceSize: number = 1;
}

export function groupPreview(g: MarkupLayer): GroupPreview {
  const leaves = g.canvasLeafLayers(undefined, true);
  const b = combinedBounds(leaves) ?? new LayerBounds(-0.5, -0.5, 0.5, 0.5);
  const res = new GroupPreview();
  res.size = b.toSize();
  res.referenceSize = Math.max(1, Math.min(g.state.canvasW, g.state.canvasH));
  res.layers = leaves.map((l: MarkupLayer) => {
    const c = l.renderCopy();
    c.state.offsetX = l.state.offsetX - b.cx();
    c.state.offsetY = l.state.offsetY - b.cy();
    c.state.canvasW = res.size.w;
    c.state.canvasH = res.size.h;
    return c;
  });
  return res;
}

// ------------------------------------------------------------------ snapshots (history + project files)

export class StateJson {
  scale: number = 1;
  rotation: number = 0;
  flipH: boolean = false;
  flipV: boolean = false;
  offsetX: number = 0;
  offsetY: number = 0;
  alpha: number = 1;
  isActive: boolean = false;
  canvasW: number = 0;
  canvasH: number = 0;
  contentW: number = 0;
  contentH: number = 0;
  isVisible: boolean = true;
  coerceToBounds: boolean = true;
}

export class LayerJson {
  id: number = 0;
  type: LayerType = new LayerType(LT_TEXT);
  visibleLineCount: number | null = null;
  cornerRadiusPercent: number = 0;
  blendingMode: number = BLEND_SRC_OVER;
  isLocked: boolean = false;
  groupedLayers: LayerJson[] = [];
  state: StateJson = new StateJson();
}

export function layerToJson(l: MarkupLayer): LayerJson {
  const j = new LayerJson();
  j.id = l.id;
  j.type = l.type.copy();
  j.visibleLineCount = l.visibleLineCount;
  j.cornerRadiusPercent = l.cornerRadiusPercent;
  j.blendingMode = l.blendingMode;
  j.isLocked = l.isLocked;
  j.groupedLayers = l.groupedLayers.map((c: MarkupLayer) => layerToJson(c));
  const s = new StateJson();
  s.scale = l.state.scale;
  s.rotation = l.state.rotation;
  s.flipH = l.state.flipH;
  s.flipV = l.state.flipV;
  s.offsetX = l.state.offsetX;
  s.offsetY = l.state.offsetY;
  s.alpha = l.state.alpha;
  s.isActive = l.state.isActive;
  s.canvasW = l.state.canvasW;
  s.canvasH = l.state.canvasH;
  s.contentW = l.state.contentW;
  s.contentH = l.state.contentH;
  s.isVisible = l.state.isVisible;
  s.coerceToBounds = l.state.coerceToBounds;
  j.state = s;
  return j;
}

export function layerFromJson(j: LayerJson): MarkupLayer {
  noteLayerId(j.id);
  const s = new EditBoxState();
  s.scale = j.state.scale;
  s.rotation = j.state.rotation;
  s.flipH = j.state.flipH;
  s.flipV = j.state.flipV;
  s.offsetX = j.state.offsetX;
  s.offsetY = j.state.offsetY;
  s.alpha = j.state.alpha;
  s.isActive = j.state.isActive;
  s.canvasW = j.state.canvasW;
  s.canvasH = j.state.canvasH;
  s.contentW = j.state.contentW;
  s.contentH = j.state.contentH;
  s.isVisible = j.state.isVisible;
  s.coerceToBounds = j.state.coerceToBounds;
  const l = new MarkupLayer(j.type.copy(), s, j.id);
  l.visibleLineCount = j.visibleLineCount;
  l.cornerRadiusPercent = j.cornerRadiusPercent;
  l.blendingMode = j.blendingMode;
  l.isLocked = j.isLocked;
  l.groupedLayers = j.groupedLayers.map((c: LayerJson) => layerFromJson(c));
  return l;
}

// a comparable string of a layer list (HistorySnapshot equality)
export function snapshotKey(layers: LayerJson[]): string {
  const parts: string[] = [];
  layers.forEach((j: LayerJson) => {
    const s = j.state;
    parts.push(`${j.id}:${j.type.key()}:${j.visibleLineCount}:${j.cornerRadiusPercent}:${j.blendingMode}:${j.isLocked}` +
      `:${s.scale}:${s.rotation}:${s.flipH}:${s.flipV}:${s.offsetX}:${s.offsetY}:${s.alpha}:${s.isActive}:` +
      `${s.canvasW}:${s.canvasH}:${s.contentW}:${s.contentH}:${s.isVisible}:${s.coerceToBounds}` +
      `[${snapshotKey(j.groupedLayers)}]`);
  });
  return parts.join(';');
}

// ------------------------------------------------------------------ background

export const BG_NONE = 0;
export const BG_IMAGE = 1;
export const BG_COLOR = 2;

export class BackgroundBehavior {
  kind: number = BG_NONE;
  width: number = 1;
  height: number = 1;
  color: number = 0xFFFFFFFF;

  copy(): BackgroundBehavior {
    const b = new BackgroundBehavior();
    b.kind = this.kind;
    b.width = this.width;
    b.height = this.height;
    b.color = this.color;
    return b;
  }

  key(): string {
    return this.kind === BG_COLOR ? `${this.kind}:${this.width}:${this.height}:${this.color}` : `${this.kind}`;
  }
}

// MarkupLayerTextDefaults (settings MARKUP_LAYER_TEXT_DEFAULTS, the source's Gson JSON)
export class TextDefaultsShadowJson {
  color: number = -16777216;
  offsetX: number = 0;
  offsetY: number = 6;
  blurRadius: number = 12;
}

export class TextDefaultsOutlineJson {
  color: number = 0;
  width: number = 4;
}

export class TextDefaultsGeometryJson {
  scaleX: number = 1;
  skewX: number = 0;
}

export class TextDefaultsJson {
  color: number = -16777216;
  size: number = 0.5;
  font: string | null = null;
  backgroundColor: number = 0;
  decorations: string[] = [];
  outline: TextDefaultsOutlineJson | null = null;
  alignment: string = 'Start';
  geometricTransform: TextDefaultsGeometryJson | null = null;
  shadow: TextDefaultsShadowJson | null = null;
}

function argb(v: number): number {
  return v >>> 0;
}

function signed(v: number): number {
  return v | 0;
}

// MarkupLayerTextDefaults.toLayerType(text)
export function textDefaultsToType(d: TextDefaultsJson, text: string): LayerType {
  const t = new LayerType(LT_TEXT);
  t.color = argb(d.color ?? -16777216);
  t.size = d.size ?? 0.5;
  t.font = d.font ?? '';
  t.backgroundColor = argb(d.backgroundColor ?? 0);
  t.text = text;
  t.decorations = (d.decorations ?? []).map((n: string) => DECORATION_NAMES.indexOf(n)).filter((i: number) => i >= 0);
  t.outline = d.outline ? new Outline(argb(d.outline.color), d.outline.width) : null;
  t.alignment = Math.max(0, ALIGNMENT_NAMES.indexOf(d.alignment ?? 'Start'));
  if (d.geometricTransform) {
    const g = new TextGeometry();
    g.scaleX = d.geometricTransform.scaleX ?? 1;
    g.skewX = d.geometricTransform.skewX ?? 0;
    t.geometry = g;
  }
  if (d.shadow) {
    const s = new DropShadow();
    s.color = argb(d.shadow.color);
    s.offsetX = d.shadow.offsetX;
    s.offsetY = d.shadow.offsetY;
    s.blurRadius = d.shadow.blurRadius;
    t.shadow = s;
  }
  return t;
}

export function typeToTextDefaults(t: LayerType): TextDefaultsJson {
  const d = new TextDefaultsJson();
  d.color = signed(t.color);
  d.size = t.size;
  d.font = t.font.length > 0 ? t.font : null;
  d.backgroundColor = signed(t.backgroundColor);
  d.decorations = t.decorations.slice().sort().map((i: number) => DECORATION_NAMES[i]);
  if (t.outline !== null) {
    const o = new TextDefaultsOutlineJson();
    o.color = signed(t.outline.color);
    o.width = t.outline.width;
    d.outline = o;
  }
  d.alignment = ALIGNMENT_NAMES[t.alignment] ?? 'Start';
  if (t.geometry !== null) {
    const g = new TextDefaultsGeometryJson();
    g.scaleX = t.geometry.scaleX;
    g.skewX = t.geometry.skewX;
    d.geometricTransform = g;
  }
  if (t.shadow !== null) {
    const s = new TextDefaultsShadowJson();
    s.color = signed(t.shadow.color);
    s.offsetX = t.shadow.offsetX;
    s.offsetY = t.shadow.offsetY;
    s.blurRadius = t.shadow.blurRadius;
    d.shadow = s;
  }
  return d;
}

export function parseTextDefaults(s: string): TextDefaultsJson {
  if (s.length === 0) {
    return new TextDefaultsJson();
  }
  try {
    return JSON.parse(s) as TextDefaultsJson;
  } catch (e) {
    return new TextDefaultsJson();
  }
}

function linear(v: number): number {
  const c = v / 255;
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

// Color.inverseByLuma(): luminance() < 0.3 -> blend(White, 0.5) else blend(Black, 0.5)
export function inverseByLuma(c: number): number {
  const a = (c >>> 24) & 0xFF;
  const r = (c >>> 16) & 0xFF;
  const g = (c >>> 8) & 0xFF;
  const b = c & 0xFF;
  const lum = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
  const t = lum < 0.3 ? 255 : 0;
  const mix = (v: number): number => Math.round(v * 0.5 + t * 0.5);
  return ((Math.round(a * 0.5 + 255 * 0.5) << 24) | (mix(r) << 16) | (mix(g) << 8) | mix(b)) >>> 0;
}
