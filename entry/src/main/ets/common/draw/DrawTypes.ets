// Port of feature/draw domain: DrawMode, DrawPathMode, DrawLineStyle, PathPaint (UiPathPaint) and Pt.
import { drawing } from '@kit.ArkGraphics2D';
import { FilterInstance } from '../filters/FilterModel';

// Pt.toPx: a size relative to the canvas (NORMALIZATION_FACTOR 500 of the smaller side)
export function ptToPx(v: number, w: number, h: number): number {
  return Math.min(w * (v / 500), h * (v / 500));
}

// ---------------------------------------------------------------------------------------------- DrawMode
export const DM_PEN = 0;
export const DM_PRIVACY_BLUR = 1;
export const DM_NEON = 2;
export const DM_HIGHLIGHTER = 3;
export const DM_PIXELATION = 4;
export const DM_CUSTOM = 5;
export const DM_TEXT = 6;
export const DM_IMAGE = 7;
export const DM_SPOT_HEAL = 8;
export const DM_WARP = 9;

export const WARP_MOVE = 0;
export const WARP_GROW = 1;
export const WARP_SHRINK = 2;
export const WARP_SWIRL_CW = 3;
export const WARP_SWIRL_CCW = 4;
export const WARP_MIXING = 5;
export const WARP_MODE_TITLES: string[] = ['warp_mode_move', 'warp_mode_grow', 'warp_mode_shrink', 'warp_mode_swirl_cw',
  'warp_mode_swirl_ccw', 'mix'];

export const DEFAULT_DRAW_IMAGE = 'emoji_svg/emotions/aasparkles.svg';

export class DrawMode {
  kind: number;
  // PrivacyBlur
  blurRadius: number = 20;
  // Pixelation
  pixelSize: number = 35;
  // Custom (filter brush)
  filter: FilterInstance | undefined = undefined;
  // Text
  text: string = 'Text';
  fontKey: string = '';
  isRepeated: boolean = false;
  // Text / Image
  repeatingInterval: number = 0;
  // Image: a rawfile path (emoji) or a picked uri
  imageData: string = DEFAULT_DRAW_IMAGE;
  // SpotHeal: 0 OpenCV, 1 LaMa
  spotHealMode: number = 0;
  // Warp
  warpMode: number = WARP_MOVE;
  strength: number = 0.25;
  hardness: number = 0.5;
  strokes: number[] = [];

  constructor(kind: number) {
    this.kind = kind;
  }

  copy(): DrawMode {
    const c = new DrawMode(this.kind);
    c.blurRadius = this.blurRadius;
    c.pixelSize = this.pixelSize;
    c.filter = this.filter ? this.filter.copy() : undefined;
    c.text = this.text;
    c.fontKey = this.fontKey;
    c.isRepeated = this.isRepeated;
    c.repeatingInterval = this.repeatingInterval;
    c.imageData = this.imageData;
    c.spotHealMode = this.spotHealMode;
    c.warpMode = this.warpMode;
    c.strength = this.strength;
    c.hardness = this.hardness;
    c.strokes = this.strokes.slice();
    return c;
  }

  isPathEffect(): boolean {
    return this.kind === DM_PRIVACY_BLUR || this.kind === DM_PIXELATION || this.kind === DM_CUSTOM;
  }
}

// DrawMode.entries
export function drawModeEntries(): DrawMode[] {
  return [DM_PEN, DM_PRIVACY_BLUR, DM_SPOT_HEAL, DM_WARP, DM_NEON, DM_HIGHLIGHTER, DM_TEXT, DM_IMAGE, DM_PIXELATION,
    DM_CUSTOM].map((k: number) => new DrawMode(k));
}

export function drawModeTitle(kind: number): string {
  switch (kind) {
    case DM_HIGHLIGHTER:
      return 'highlighter';
    case DM_NEON:
      return 'neon';
    case DM_PRIVACY_BLUR:
      return 'privacy_blur';
    case DM_PIXELATION:
      return 'pixelation';
    case DM_TEXT:
      return 'text';
    case DM_IMAGE:
      return 'image';
    case DM_CUSTOM:
      return 'filter';
    case DM_SPOT_HEAL:
      return 'spot_heal';
    case DM_WARP:
      return 'warp';
    default:
      return 'pen';
  }
}

export function drawModeSubtitle(kind: number): string {
  switch (kind) {
    case DM_HIGHLIGHTER:
      return 'highlighter_sub';
    case DM_NEON:
      return 'neon_sub';
    case DM_PRIVACY_BLUR:
      return 'privacy_blur_sub';
    case DM_PIXELATION:
      return 'pixelation_sub';
    case DM_TEXT:
      return 'draw_text_sub';
    case DM_IMAGE:
      return 'draw_mode_image_sub';
    case DM_CUSTOM:
      return 'draw_filter_sub';
    case DM_SPOT_HEAL:
      return 'spot_heal_sub';
    case DM_WARP:
      return 'warp_sub';
    default:
      return 'pen_sub';
  }
}

export function drawModeIcon(kind: number): string {
  switch (kind) {
    case DM_HIGHLIGHTER:
      return 'Outlined.Highlighter';
    case DM_NEON:
      return 'Outlined.NeonBrush';
    case DM_PRIVACY_BLUR:
      return 'Outlined.BlurCircular';
    case DM_PIXELATION:
      return 'Outlined.Cube';
    case DM_TEXT:
      return 'Rounded.TextFormat';
    case DM_IMAGE:
      return 'Outlined.Image';
    case DM_CUSTOM:
      return 'Outlined.AutoFixHigh';
    case DM_SPOT_HEAL:
      return 'Outlined.Healing';
    case DM_WARP:
      return 'Outlined.MeshGradient';
    default:
      return 'Outlined.Pen';
  }
}

// ---------------------------------------------------------------------------------------------- DrawPathMode
export const PM_FREE = 0;
export const PM_LINE = 1;
export const PM_POINTING_ARROW = 2;
export const PM_DOUBLE_POINTING_ARROW = 3;
export const PM_LINE_POINTING_ARROW = 4;
export const PM_DOUBLE_LINE_POINTING_ARROW = 5;
export const PM_LASSO = 6;
export const PM_OUTLINED_RECT = 7;
export const PM_OUTLINED_OVAL = 8;
export const PM_RECT = 9;
export const PM_OVAL = 10;
export const PM_TRIANGLE = 11;
export const PM_OUTLINED_TRIANGLE = 12;
export const PM_POLYGON = 13;
export const PM_OUTLINED_POLYGON = 14;
export const PM_STAR = 15;
export const PM_OUTLINED_STAR = 16;
export const PM_FLOOD_FILL = 17;
export const PM_SPRAY = 18;

const FILLED: number[] = [PM_LASSO, PM_RECT, PM_OVAL, PM_TRIANGLE, PM_POLYGON, PM_STAR, PM_SPRAY];
const SHARP: number[] = [PM_OUTLINED_RECT, PM_OUTLINED_OVAL, PM_RECT, PM_OVAL, PM_LASSO, PM_FLOOD_FILL, PM_SPRAY];
const OUTLINED: number[] = [PM_OUTLINED_RECT, PM_OUTLINED_OVAL, PM_OUTLINED_TRIANGLE, PM_OUTLINED_POLYGON,
  PM_OUTLINED_STAR];

export class DrawPathMode {
  ordinal: number;
  // arrows
  sizeScale: number = 3;
  angle: number = 150;
  // rect / polygon / star
  rotationDegrees: number = 0;
  cornerRadius: number = 0;
  vertices: number = 5;
  isRegular: boolean = false;
  innerRadiusRatio: number = 0.5;
  // outlined: fill colour (hasFill = false -> null)
  hasFill: boolean = false;
  fillColor: number = 0;
  // flood fill
  tolerance: number = 0.25;
  // spray
  density: number = 50;
  pixelSize: number = 1;
  isSquareShaped: boolean = false;

  constructor(ordinal: number) {
    this.ordinal = ordinal;
  }

  copy(): DrawPathMode {
    const c = new DrawPathMode(this.ordinal);
    c.sizeScale = this.sizeScale;
    c.angle = this.angle;
    c.rotationDegrees = this.rotationDegrees;
    c.cornerRadius = this.cornerRadius;
    c.vertices = this.vertices;
    c.isRegular = this.isRegular;
    c.innerRadiusRatio = this.innerRadiusRatio;
    c.hasFill = this.hasFill;
    c.fillColor = this.fillColor;
    c.tolerance = this.tolerance;
    c.density = this.density;
    c.pixelSize = this.pixelSize;
    c.isSquareShaped = this.isSquareShaped;
    return c;
  }

  isFilled(): boolean {
    return FILLED.indexOf(this.ordinal) >= 0;
  }

  isSharpEdge(): boolean {
    return SHARP.indexOf(this.ordinal) >= 0;
  }

  isOutlined(): boolean {
    return OUTLINED.indexOf(this.ordinal) >= 0;
  }

  canChangeStrokeWidth(): boolean {
    return this.ordinal !== PM_FLOOD_FILL && (!this.isFilled() || this.ordinal === PM_SPRAY);
  }

  isArrow(): boolean {
    return this.ordinal >= PM_POINTING_ARROW && this.ordinal <= PM_DOUBLE_LINE_POINTING_ARROW;
  }

  isRect(): boolean {
    return this.ordinal === PM_RECT || this.ordinal === PM_OUTLINED_RECT;
  }

  isPolygon(): boolean {
    return this.ordinal === PM_POLYGON || this.ordinal === PM_OUTLINED_POLYGON;
  }

  isStar(): boolean {
    return this.ordinal === PM_STAR || this.ordinal === PM_OUTLINED_STAR;
  }

  canShowLineAngle(): boolean {
    return this.ordinal === PM_LINE || this.ordinal === PM_LINE_POINTING_ARROW ||
      this.ordinal === PM_DOUBLE_LINE_POINTING_ARROW;
  }

  // convertStrokeWidth: flood fill strokes with 2 Pt
  strokePx(strokeWidth: number, w: number, h: number): number {
    return this.ordinal === PM_FLOOD_FILL ? ptToPx(2, w, h) : ptToPx(strokeWidth, w, h);
  }

  // DrawPathMode.saveState: keep the shared parameters when switching between related modes
  saveState(value: DrawPathMode): DrawPathMode {
    const r = this.copy();
    if (this.isRect() && value.isRect()) {
      r.rotationDegrees = value.rotationDegrees;
      r.cornerRadius = value.cornerRadius;
    } else if (this.isPolygon() && value.isPolygon()) {
      r.vertices = value.vertices;
      r.rotationDegrees = value.rotationDegrees;
      r.isRegular = value.isRegular;
    } else if (this.isStar() && value.isStar()) {
      r.vertices = value.vertices;
      r.rotationDegrees = value.rotationDegrees;
      r.isRegular = value.isRegular;
    } else if (this.isArrow() && value.isArrow()) {
      r.sizeScale = value.sizeScale;
      r.angle = value.angle;
    } else if (this.ordinal === PM_FLOOD_FILL && value.ordinal === PM_FLOOD_FILL) {
      r.tolerance = value.tolerance;
    } else if (this.ordinal === PM_SPRAY && value.ordinal === PM_SPRAY) {
      r.density = value.density;
      r.pixelSize = value.pixelSize;
      r.isSquareShaped = value.isSquareShaped;
    }
    if (value.isOutlined() && r.isOutlined()) {
      r.hasFill = value.hasFill;
      r.fillColor = value.fillColor;
    }
    return r;
  }
}

export const PATH_MODE_ORDER: number[] = [PM_FREE, PM_FLOOD_FILL, PM_SPRAY, PM_LINE, PM_POINTING_ARROW,
  PM_DOUBLE_POINTING_ARROW, PM_LINE_POINTING_ARROW, PM_DOUBLE_LINE_POINTING_ARROW, PM_LASSO, PM_OUTLINED_RECT,
  PM_OUTLINED_OVAL, PM_OUTLINED_TRIANGLE, PM_OUTLINED_POLYGON, PM_OUTLINED_STAR, PM_RECT, PM_OVAL, PM_TRIANGLE,
  PM_POLYGON, PM_STAR];
export const OUTLINED_ORDER: number[] = [PM_OUTLINED_RECT, PM_OUTLINED_OVAL, PM_OUTLINED_TRIANGLE, PM_OUTLINED_POLYGON,
  PM_OUTLINED_STAR];

export function pathModeFromOrdinal(ordinal: number): DrawPathMode {
  return new DrawPathMode(PATH_MODE_ORDER.indexOf(ordinal) >= 0 ? ordinal : PM_FREE);
}

export function pathModeTitle(o: number): string {
  switch (o) {
    case PM_DOUBLE_LINE_POINTING_ARROW:
      return 'double_line_arrow';
    case PM_DOUBLE_POINTING_ARROW:
      return 'double_arrow';
    case PM_LINE:
      return 'line';
    case PM_LINE_POINTING_ARROW:
      return 'line_arrow';
    case PM_POINTING_ARROW:
      return 'arrow';
    case PM_OUTLINED_OVAL:
      return 'outlined_oval';
    case PM_OUTLINED_RECT:
      return 'outlined_rect';
    case PM_OVAL:
      return 'oval';
    case PM_RECT:
      return 'rect';
    case PM_LASSO:
      return 'lasso';
    case PM_OUTLINED_TRIANGLE:
      return 'outlined_triangle';
    case PM_TRIANGLE:
      return 'triangle';
    case PM_POLYGON:
      return 'polygon';
    case PM_OUTLINED_POLYGON:
      return 'outlined_polygon';
    case PM_OUTLINED_STAR:
      return 'outlined_star';
    case PM_STAR:
      return 'star';
    case PM_FLOOD_FILL:
      return 'flood_fill';
    case PM_SPRAY:
      return 'spray';
    default:
      return 'free_drawing';
  }
}

export function pathModeSubtitle(o: number): string {
  return o === PM_FREE ? 'free_drawing_sub' : pathModeTitle(o) + '_sub';
}

export function pathModeIcon(o: number): string {
  switch (o) {
    case PM_DOUBLE_LINE_POINTING_ARROW:
      return 'Rounded.LineDoubleArrow';
    case PM_DOUBLE_POINTING_ARROW:
      return 'Rounded.FreeDoubleArrow';
    case PM_LINE:
      return 'Rounded.Line';
    case PM_LINE_POINTING_ARROW:
      return 'Rounded.LineArrow';
    case PM_POINTING_ARROW:
      return 'Rounded.FreeArrow';
    case PM_OUTLINED_OVAL:
      return 'Outlined.Circle';
    case PM_OUTLINED_RECT:
      return 'Rounded.CheckBoxOutlineBlank';
    case PM_OVAL:
      return 'Rounded.Circle';
    case PM_RECT:
      return 'Rounded.Square';
    case PM_LASSO:
      return 'Rounded.Lasso';
    case PM_TRIANGLE:
      return 'Rounded.Triangle';
    case PM_OUTLINED_TRIANGLE:
      return 'Outlined.Triangle';
    case PM_POLYGON:
      return 'Rounded.Polygon';
    case PM_OUTLINED_POLYGON:
      return 'Outlined.Polygon';
    case PM_OUTLINED_STAR:
      return 'Outlined.Star';
    case PM_STAR:
      return 'Rounded.Star';
    case PM_FLOOD_FILL:
      return 'Rounded.FloodFill';
    case PM_SPRAY:
      return 'Outlined.Spray';
    default:
      return 'Rounded.FreeDraw';
  }
}

// ---------------------------------------------------------------------------------------------- DrawLineStyle
export const LS_NONE = 0;
export const LS_DASHED = 1;
export const LS_ZIGZAG = 2;
export const LS_STAMPED = 3;
export const LS_DOT_DASHED = 4;
export const LINE_STYLE_ORDER: number[] = [LS_NONE, LS_DASHED, LS_DOT_DASHED, LS_ZIGZAG, LS_STAMPED];

export class DrawLineStyle {
  kind: number;
  size: number = 10;
  gap: number = 20;
  heightRatio: number = 4;
  // IconShape index; -1 = MaterialStarShape (the default)
  shape: number = -1;
  spacing: number = 20;

  constructor(kind: number) {
    this.kind = kind;
  }

  copy(): DrawLineStyle {
    const c = new DrawLineStyle(this.kind);
    c.size = this.size;
    c.gap = this.gap;
    c.heightRatio = this.heightRatio;
    c.shape = this.shape;
    c.spacing = this.spacing;
    return c;
  }
}

export function lineStyleTitle(k: number): string {
  switch (k) {
    case LS_DASHED:
      return 'dashed';
    case LS_DOT_DASHED:
      return 'dot_dashed';
    case LS_STAMPED:
      return 'stamped';
    case LS_ZIGZAG:
      return 'zigzag';
    default:
      return 'defaultt';
  }
}

export function lineStyleIcon(k: number): string {
  switch (k) {
    case LS_DASHED:
      return 'Rounded.DashedLine';
    case LS_DOT_DASHED:
      return 'Rounded.DotDashedLine';
    case LS_STAMPED:
      return 'Rounded.StampedLine';
    case LS_ZIGZAG:
      return 'Rounded.ZigzagLine';
    default:
      return 'Rounded.BoldLine';
  }
}

// ---------------------------------------------------------------------------------------------- PathPaint
let nextPathId = 1;

// UiPathPaint: the path in the coordinates of the canvas it was drawn on (canvasW x canvasH)
export class PathPaint {
  id: number = nextPathId++;
  path: drawing.Path;
  strokeWidth: number;
  brushSoftness: number;
  drawColor: number;
  isErasing: boolean;
  drawMode: DrawMode;
  canvasW: number;
  canvasH: number;
  pathMode: DrawPathMode;
  lineStyle: DrawLineStyle;

  constructor(path: drawing.Path, strokeWidth: number, brushSoftness: number, drawColor: number, isErasing: boolean,
    drawMode: DrawMode, canvasW: number, canvasH: number, pathMode: DrawPathMode, lineStyle: DrawLineStyle) {
    this.path = path;
    this.strokeWidth = strokeWidth;
    this.brushSoftness = brushSoftness;
    this.drawColor = drawColor;
    this.isErasing = isErasing;
    this.drawMode = drawMode;
    this.canvasW = canvasW;
    this.canvasH = canvasH;
    this.pathMode = pathMode;
    this.lineStyle = lineStyle;
  }

  // the path scaled to a w x h canvas (scaleToFitCanvas)
  scaledPath(w: number, h: number): drawing.Path {
    const p = new drawing.Path(this.path);
    if (w !== this.canvasW || h !== this.canvasH) {
      const m = new drawing.Matrix();
      m.setScale(w / this.canvasW, h / this.canvasH, 0, 0);
      p.transform(m);
    }
    return p;
  }
}
