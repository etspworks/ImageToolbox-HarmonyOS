// Port of lib/curves (com.t8rin.curves): the curve model of PhotoFilterCurvesControl (CurvesValue /
// CurvesToolValue), ImageCurvesEditorType, ColorWheelsValue, ImageCurvesEditorState (control points layout),
// CurvesPresetCodec (.itcurve JSON, Lightroom XMP / lrtemplate, Adobe ACV, ZIP of those) and the GPUImage filters
// of GPUImageColorCurvesFilter.kt + GPUImageToneCurveFilter, evaluated per pixel on the CPU (the source runs them as
// GLSL shaders; 8-bit textures / framebuffers between the passes are reproduced by quantizing).

// ------------------------------------------------------------------------------------------------ editor types

export class EditorType {
  ordinal: number;
  title: string;
  channelNames: string[];
  curveOffset: number;
  usesHistogram: boolean;
  centeredCurve: boolean;

  constructor(ordinal: number, title: string, channelNames: string[], curveOffset: number, usesHistogram: boolean,
    centeredCurve: boolean) {
    this.ordinal = ordinal;
    this.title = title;
    this.channelNames = channelNames;
    this.curveOffset = curveOffset;
    this.usesHistogram = usesHistogram;
    this.centeredCurve = centeredCurve;
  }

  get channelCount(): number {
    return this.channelNames.length;
  }

  get hasCircularInput(): boolean {
    return this.ordinal === ET_HUE_VS_SAT || this.ordinal === ET_HUE_VS_HUE || this.ordinal === ET_HUE_VS_LUMA;
  }
}

export const ET_RGB = 0;
export const ET_CMYK = 1;
export const ET_LAB = 2;
export const ET_HUE_VS_SAT = 3;
export const ET_HUE_VS_HUE = 4;
export const ET_HUE_VS_LUMA = 5;
export const ET_LUMA_VS_SAT = 6;
export const ET_LUMA_VS_HUE = 7;
export const ET_SAT_VS_SAT = 8;
export const ET_COLOR_WHEELS = 9;

export const EDITOR_TYPES: EditorType[] = [
  new EditorType(0, 'RGB', ['Luma', 'R', 'G', 'B'], 0, true, false),
  new EditorType(1, 'CMYK', ['C', 'M', 'Y', 'K'], 4, false, false),
  new EditorType(2, 'Lab', ['L', 'a', 'b'], 8, false, false),
  new EditorType(3, 'Hue vs Sat', ['Hue'], 11, false, true),
  new EditorType(4, 'Hue vs Hue', ['Hue'], 12, false, true),
  new EditorType(5, 'Hue vs Luma', ['Hue'], 13, false, true),
  new EditorType(6, 'Luma vs Sat', ['Luma'], 14, false, true),
  new EditorType(7, 'Luma vs Hue', ['Luma'], 15, false, true),
  new EditorType(8, 'Sat vs Sat', ['Sat'], 16, false, true),
  new EditorType(9, 'Color Wheels', [], 17, false, false)
];

// ImageCurvesEditorScope
export const SCOPE_NONE = 0;
export const SCOPE_HISTOGRAM = 1;
export const SCOPE_WAVEFORM = 2;
export const SCOPE_VECTORSCOPE = 3;

const CURVE_GRANULARITY = 100;
const MAX_POINT_COUNT = 16;
const CURVE_SAMPLE_COUNT = 256;
export const MINIMUM_POINT_DISTANCE = 0.04;
export const CURVE_COUNT = 17;

function clamp(v: number, lo: number, hi: number): number {
  return v < lo ? lo : (v > hi ? hi : v);
}

function f32(v: number): number {
  return Math.fround(v);
}

export class CPoint {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

// ------------------------------------------------------------------------------------------------ CurvesValue

export class CurvesValue {
  neutral: number | undefined;
  circular: boolean;
  points: CPoint[];

  constructor(neutral?: number, circular: boolean = false) {
    this.neutral = neutral;
    this.circular = circular;
    this.points = [new CPoint(0, neutral ?? 0), new CPoint(1, neutral ?? 1)];
  }

  interpolateCurve(): number[] {
    if (this.circular) {
      return this.interpolateCircularCurve();
    }
    if (this.neutral !== undefined) {
      return this.interpolateCenteredCurve();
    }
    const out: number[] = [];
    const pts = this.points;
    for (let index = 0; index < pts.length; index++) {
      const point = pts[index];
      if (index === 0) {
        out.push(point.x, point.y);
      }
      if (index === pts.length - 1) {
        continue;
      }
      const p0 = index - 1 >= 0 ? pts[index - 1] : point;
      const p1 = point;
      const p2 = pts[index + 1];
      const p3 = index + 2 < pts.length ? pts[index + 2] : p2;
      for (let i = 1; i <= CURVE_GRANULARITY; i++) {
        const t = f32(i * f32(1 / CURVE_GRANULARITY));
        const tt = t * t;
        const ttt = tt * t;
        const pix = 0.5 * (2 * p1.x + (p2.x - p0.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * tt +
          (3 * p1.x - p0.x - 3 * p2.x + p3.x) * ttt);
        let piy = 0.5 * (2 * p1.y + (p2.y - p0.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * tt +
          (3 * p1.y - p0.y - 3 * p2.y + p3.y) * ttt);
        piy = clamp(piy, 0, 1);
        out.push(clamp(pix, p1.x, p2.x), piy);
      }
    }
    return out;
  }

  private interpolateCircularCurve(): number[] {
    const cps = this.points.slice(1, this.points.length - 1);
    const neutral = this.neutral ?? 0.5;
    if (cps.length === 0) {
      return [0, neutral, 1, neutral];
    }
    if (cps.length === 1) {
      const v = cps[0].y;
      return [0, v, 1, v];
    }
    const size = cps.length;
    const periodic = (index: number): CPoint => {
      const cycle = Math.floor(index / size);
      const p = cps[((index % size) + size) % size];
      return new CPoint(p.x + cycle, p.y);
    };
    const out: number[] = [];
    for (let sample = 0; sample <= CURVE_SAMPLE_COUNT; sample++) {
      const x = sample / CURVE_SAMPLE_COUNT;
      let next = cps.findIndex((p: CPoint) => p.x >= x);
      if (next === -1) {
        next = cps.length;
      }
      const p0 = periodic(next - 2);
      const p1 = periodic(next - 1);
      const p2 = periodic(next);
      const p3 = periodic(next + 1);
      const segmentWidth = Math.max(p2.x - p1.x, 0.00001);
      const t = clamp((x - p1.x) / segmentWidth, 0, 1);
      const tt = t * t;
      const ttt = tt * t;
      const slope1 = (p2.y - p0.y) / Math.max(p2.x - p0.x, 0.00001);
      const slope2 = (p3.y - p1.y) / Math.max(p3.x - p1.x, 0.00001);
      const y = (2 * ttt - 3 * tt + 1) * p1.y + (ttt - 2 * tt + t) * segmentWidth * slope1 +
        (-2 * ttt + 3 * tt) * p2.y + (ttt - tt) * segmentWidth * slope2;
      out.push(x, clamp(y, 0, 1));
    }
    return out;
  }

  private interpolateCenteredCurve(): number[] {
    const cps: CPoint[] = [];
    for (const p of this.points.slice(1, this.points.length - 1)) {
      if (cps.length > 0 && cps[cps.length - 1].x === p.x) {
        cps[cps.length - 1] = p;
      } else {
        cps.push(p);
      }
    }
    const neutral = this.neutral ?? 0.5;
    if (cps.length === 0) {
      return [0, neutral, 1, neutral];
    }
    if (cps.length === 1) {
      const v = cps[0].y;
      return [0, v, 1, v];
    }
    const slope = (index: number): number => {
      if (index === 0 || index === cps.length - 1) {
        return 0;
      }
      const prev = cps[Math.max(index - 1, 0)];
      const next = cps[Math.min(index + 1, cps.length - 1)];
      return (next.y - prev.y) / Math.max(next.x - prev.x, 0.00001);
    };
    let segment = 0;
    const out: number[] = [];
    for (let sample = 0; sample <= CURVE_SAMPLE_COUNT; sample++) {
      const x = sample / CURVE_SAMPLE_COUNT;
      if (x <= cps[0].x) {
        out.push(x, cps[0].y);
      } else if (x >= cps[cps.length - 1].x) {
        out.push(x, cps[cps.length - 1].y);
      } else {
        while (segment < cps.length - 2 && cps[segment + 1].x < x) {
          segment++;
        }
        const p1 = cps[segment];
        const p2 = cps[segment + 1];
        const w = Math.max(p2.x - p1.x, 0.00001);
        const t = clamp((x - p1.x) / w, 0, 1);
        const tt = t * t;
        const ttt = tt * t;
        const y = (2 * ttt - 3 * tt + 1) * p1.y + (ttt - 2 * tt + t) * w * slope(segment) +
          (-2 * ttt + 3 * tt) * p2.y + (ttt - tt) * w * slope(segment + 1);
        out.push(x, clamp(y, 0, 1));
      }
    }
    return out;
  }

  addPoint(x: number, y: number, minimumDistance: number = MINIMUM_POINT_DISTANCE): number {
    const pts = this.points;
    if (pts.length >= MAX_POINT_COUNT) {
      let best = 0;
      for (let i = 1; i < pts.length; i++) {
        if (Math.abs(pts[i].x - x) < Math.abs(pts[best].x - x)) {
          best = i;
        }
      }
      return best;
    }
    let index = pts.findIndex((p: CPoint) => p.x > x);
    if (index === -1) {
      index = pts.length - 1;
    }
    index = Math.max(index, 1);
    const centered = this.neutral !== undefined;
    const previousX: number | undefined = centered && index - 1 === 0 ? undefined : pts[index - 1].x;
    const nextX: number | undefined = centered && index === pts.length - 1 ? undefined : pts[index].x;
    const safe = clamp(minimumDistance, 0, 0.5);
    let minX = previousX !== undefined ? previousX + safe : 0;
    let maxX = nextX !== undefined ? nextX - safe : 1;
    if (this.circular && pts.length > 2) {
      if (index === 1) {
        minX = Math.max(minX, pts[pts.length - 2].x + safe - 1);
      }
      if (index === pts.length - 1) {
        maxX = Math.min(maxX, pts[1].x + 1 - safe);
      }
    }
    if (minX > maxX) {
      return Math.abs(pts[index - 1].x - x) <= Math.abs(pts[index].x - x) ? index - 1 : index;
    }
    pts.splice(index, 0, new CPoint(clamp(x, minX, maxX), y));
    return index;
  }

  reset(): void {
    this.points = [new CPoint(0, this.neutral ?? 0), new CPoint(1, this.neutral ?? 1)];
  }

  removePoint(index: number): void {
    if (index >= 1 && index < this.points.length - 1) {
      this.points.splice(index, 1);
    }
  }

  replacePoints(newPoints: CPoint[]): void {
    const sorted = newPoints.map((p: CPoint) => new CPoint(clamp(p.x, 0, 1), clamp(p.y, 0, 1)));
    // stable sort by x (Kotlin sortedBy is stable)
    const indexed = sorted.map((p: CPoint, i: number) => [p, i] as [CPoint, number]);
    indexed.sort((a: [CPoint, number], b: [CPoint, number]) => a[0].x - b[0].x || a[1] - b[1]);
    let normalized = indexed.map((e: [CPoint, number]) => e[0]);
    if (this.neutral === undefined) {
      const seen = new Set<number>();
      normalized = normalized.filter((p: CPoint) => {
        if (seen.has(p.x)) {
          return false;
        }
        seen.add(p.x);
        return true;
      });
    }
    if (normalized.length < 2) {
      return;
    }
    normalized[0].x = 0;
    normalized[normalized.length - 1].x = 1;
    this.points = normalized.length <= MAX_POINT_COUNT ? normalized :
      normalized.slice(0, MAX_POINT_COUNT - 1).concat([normalized[normalized.length - 1]]);
    if (this.neutral !== undefined && !this.circular && this.points.length > 2) {
      this.points[0].y = this.points[1].y;
      this.points[this.points.length - 1].y = this.points[this.points.length - 2].y;
    }
  }

  copy(): CurvesValue {
    const c = new CurvesValue(this.neutral, this.circular);
    c.replacePoints(this.points);
    return c;
  }

  get isDefault(): boolean {
    return this.points.every((p: CPoint) => Math.abs(p.y - (this.neutral ?? p.x)) < 0.00001);
  }

  toLut(size: number = 256): Float32Array {
    const interp = this.interpolateCurve();
    const out = new Float32Array(size);
    if (interp.length < 4) {
      for (let i = 0; i < size; i++) {
        out[i] = i / (size - 1);
      }
      return out;
    }
    let segment = 0;
    const n = interp.length / 2;
    for (let index = 0; index < size; index++) {
      const x = index / (size - 1);
      while (segment < n - 2 && interp[(segment + 1) * 2] < x) {
        segment++;
      }
      const x0 = interp[segment * 2];
      const y0 = interp[segment * 2 + 1];
      const x1 = interp[(segment + 1) * 2];
      const y1 = interp[(segment + 1) * 2 + 1];
      const fraction = x1 > x0 ? clamp((x - x0) / (x1 - x0), 0, 1) : 0;
      out[index] = y0 + (y1 - y0) * fraction;
    }
    return out;
  }
}

// ------------------------------------------------------------------------------------------------ colour wheels

export const WHEEL_DEFAULT_EDGES = 0.5;

export class WheelPoint {
  x: number;
  y: number;

  constructor(x: number = 0, y: number = 0) {
    this.x = x;
    this.y = y;
  }

  normalized(): WheelPoint {
    const length = Math.sqrt(this.x * this.x + this.y * this.y);
    if (length <= 1) {
      return new WheelPoint(clamp(this.x, -1, 1), clamp(this.y, -1, 1));
    }
    return new WheelPoint(this.x / length, this.y / length);
  }

  get isDefault(): boolean {
    return this.x * this.x + this.y * this.y < 0.000001;
  }
}

export class ColorWheels {
  shadows: WheelPoint;
  midtones: WheelPoint;
  highlights: WheelPoint;
  edges: number;

  constructor(shadows: WheelPoint = new WheelPoint(), midtones: WheelPoint = new WheelPoint(),
    highlights: WheelPoint = new WheelPoint(), edges: number = WHEEL_DEFAULT_EDGES) {
    this.shadows = shadows;
    this.midtones = midtones;
    this.highlights = highlights;
    this.edges = edges;
  }

  get isDefault(): boolean {
    return this.shadows.isDefault && this.midtones.isDefault && this.highlights.isDefault &&
      Math.abs(this.edges - WHEEL_DEFAULT_EDGES) < 0.000001;
  }

  normalized(): ColorWheels {
    return new ColorWheels(this.shadows.normalized(), this.midtones.normalized(), this.highlights.normalized(),
      clamp(this.edges, 0, 1));
  }

  copy(): ColorWheels {
    return new ColorWheels(new WheelPoint(this.shadows.x, this.shadows.y),
      new WheelPoint(this.midtones.x, this.midtones.y), new WheelPoint(this.highlights.x, this.highlights.y),
      this.edges);
  }
}

// ------------------------------------------------------------------------------------------------ editor state

// CurvesToolValue + ImageCurvesEditorState
export class CurvesState {
  curves: CurvesValue[] = [];
  wheels: ColorWheels = new ColorWheels();
  activeEditor: number = ET_RGB;
  activeType: number = 0;

  constructor() {
    for (let i = 0; i < 11; i++) {
      this.curves.push(new CurvesValue());
    }
    this.curves.push(new CurvesValue(0.5, true), new CurvesValue(0.5, true), new CurvesValue(0.5, true));
    this.curves.push(new CurvesValue(0.5), new CurvesValue(0.5), new CurvesValue(0.5));
  }

  get editor(): EditorType {
    return EDITOR_TYPES[this.activeEditor];
  }

  get activeCurveIndex(): number {
    return this.editor.curveOffset + this.activeType;
  }

  get activeCurve(): CurvesValue {
    return this.curves[this.activeCurveIndex];
  }

  curvesFor(type: number): CurvesValue[] {
    if (type === ET_COLOR_WHEELS) {
      return [];
    }
    const t = EDITOR_TYPES[type];
    return this.curves.slice(t.curveOffset, t.curveOffset + t.channelCount);
  }

  isTypeApplied(type: number): boolean {
    if (type === ET_COLOR_WHEELS) {
      return !this.wheels.isDefault;
    }
    return this.curvesFor(type).some((c: CurvesValue) => !c.isDefault);
  }

  isDefault(): boolean {
    return this.curves.every((c: CurvesValue) => c.isDefault) && this.wheels.isDefault;
  }

  copy(): CurvesState {
    const s = new CurvesState();
    s.curves = this.curves.map((c: CurvesValue) => c.copy());
    s.wheels = this.wheels.copy();
    s.activeEditor = this.activeEditor;
    s.activeType = this.activeType;
    return s;
  }

  // ImageCurvesEditorState.controlPoints: 17 curves as flattened x/y pairs + the wheels (3 points + edges)
  controlPoints(): number[][] {
    const res: number[][] = this.curves.map((c: CurvesValue) => {
      const flat: number[] = [];
      c.points.forEach((p: CPoint) => flat.push(f32(p.x), f32(p.y)));
      return flat;
    });
    res.push([f32(this.wheels.shadows.x), f32(this.wheels.shadows.y)]);
    res.push([f32(this.wheels.midtones.x), f32(this.wheels.midtones.y)]);
    res.push([f32(this.wheels.highlights.x), f32(this.wheels.highlights.y)]);
    res.push([f32(this.wheels.edges)]);
    return res;
  }

  static fromControlPoints(cp: number[][]): CurvesState {
    const s = new CurvesState();
    s.curves.forEach((curve: CurvesValue, index: number) => {
      const points = cp[index];
      if (points !== undefined) {
        let parsed: CPoint[];
        if (points.length === 5) {
          parsed = points.map((y: number, i: number) => new CPoint(i / 4, y));
        } else {
          parsed = [];
          for (let i = 0; i + 1 < points.length; i += 2) {
            parsed.push(new CPoint(points[i], points[i + 1]));
          }
        }
        curve.replacePoints(parsed);
      }
    });
    const pointAt = (i: number): WheelPoint => {
      const v = cp[i];
      return v === undefined ? new WheelPoint() : new WheelPoint(v[0] ?? 0, v[1] ?? 0);
    };
    const edges = cp[20] !== undefined && cp[20].length > 0 ? cp[20][0] : 1;
    s.wheels = new ColorWheels(pointAt(17), pointAt(18), pointAt(19), edges).normalized();
    return s;
  }

  sameControlPoints(other: CurvesState): boolean {
    const a = this.controlPoints();
    const b = other.controlPoints();
    if (a.length !== b.length) {
      return false;
    }
    for (let i = 0; i < a.length; i++) {
      if (a[i].length !== b[i].length) {
        return false;
      }
      for (let j = 0; j < a[i].length; j++) {
        if (a[i][j] !== b[i][j]) {
          return false;
        }
      }
    }
    return true;
  }
}

// ------------------------------------------------------------------------------------------------ filter data

// The plain data the per-pixel filter needs (sendable to a TaskPool worker)
export class CurvesFilterData {
  // GPUImageToneCurveFilter texture: r,g,b output bytes per input byte (256 * 3), empty = no RGB pass
  rgb: number[] = [];
  // GPUImageColorCurvesFilter textures (CMYK: 4 channels, Lab: 3 channels) as bytes, 256 * 4
  cmyk: number[] = [];
  lab: number[] = [];
  // relation curves: editor ordinal + 256 bytes
  relationTypes: number[] = [];
  relationLuts: number[][] = [];
  // colour wheels uniforms: shadows xy, midtones xy, highlights xy, edges; empty = no pass
  wheels: number[] = [];
}

// GPUImageToneCurveFilter.createSecondDerivative / createSplineCurve2 / createSplineCurve
function secondDerivative(px: number[], py: number[]): number[] {
  const n = px.length;
  const m0: number[] = new Array<number>(n).fill(0);
  const m1: number[] = new Array<number>(n).fill(0);
  const m2: number[] = new Array<number>(n).fill(0);
  const result: number[] = new Array<number>(n).fill(0);
  m1[0] = 1;
  for (let i = 1; i < n - 1; i++) {
    m0[i] = (px[i] - px[i - 1]) / 6;
    m1[i] = (px[i + 1] - px[i - 1]) / 3;
    m2[i] = (px[i + 1] - px[i]) / 6;
    result[i] = (py[i + 1] - py[i]) / (px[i + 1] - px[i]) - (py[i] - py[i - 1]) / (px[i] - px[i - 1]);
  }
  m1[n - 1] = 1;
  for (let i = 1; i < n; i++) {
    const k = m0[i] / m1[i - 1];
    m1[i] -= k * m2[i - 1];
    m0[i] = 0;
    result[i] -= k * result[i - 1];
  }
  for (let i = n - 2; i >= 0; i--) {
    const k = m2[i] / m1[i + 1];
    m1[i] -= k * m0[i + 1];
    m2[i] = 0;
    result[i] -= k * result[i + 1];
  }
  return result.map((r: number, i: number) => r / m1[i]);
}

function splineCurve(points: CPoint[]): number[] {
  const sorted = points.slice().sort((a: CPoint, b: CPoint) => a.x - b.x);
  const px = sorted.map((p: CPoint) => Math.trunc(f32(p.x * 255)));
  const py = sorted.map((p: CPoint) => Math.trunc(f32(p.y * 255)));
  const sd = secondDerivative(px, py);
  const outX: number[] = [];
  const outY: number[] = [];
  for (let i = 0; i < px.length - 1; i++) {
    for (let x = px[i]; x < px[i + 1]; x++) {
      const t = (x - px[i]) / (px[i + 1] - px[i]);
      const a = 1 - t;
      const b = t;
      const h = px[i + 1] - px[i];
      let y = a * py[i] + b * py[i + 1] + (h * h / 6) * ((a * a * a - a) * sd[i] + (b * b * b - b) * sd[i + 1]);
      y = Number.isNaN(y) ? 0 : clamp(y, 0, 255);
      outX.push(x);
      outY.push(Math.round(y));
    }
  }
  if (outX.length === 255) {
    outX.push(px[px.length - 1]);
    outY.push(py[py.length - 1]);
  }
  if (outX.length === 0) {
    outX.push(0);
    outY.push(0);
  }
  if (outX[0] > 0) {
    for (let i = outX[0] - 1; i >= 0; i--) {
      outX.unshift(i);
      outY.unshift(0);
    }
  }
  if (outX[outX.length - 1] < 255) {
    for (let i = outX[outX.length - 1] + 1; i <= 255; i++) {
      outX.push(i);
      outY.push(255);
    }
  }
  // distance from the identity, negative below it
  return outX.map((x: number, i: number) => outY[i] - x);
}

function toneCurveTexture(curves: CurvesValue[]): number[] {
  const composite = splineCurve(curves[0].points);
  const red = splineCurve(curves[1].points);
  const green = splineCurve(curves[2].points);
  const blue = splineCurve(curves[3].points);
  const out: number[] = new Array<number>(768).fill(0);
  const apply = (index: number, curve: number[]): number => {
    const c = Math.trunc(clamp(index + (curve[index] ?? 0), 0, 255));
    return Math.trunc(clamp(c + (composite[c] ?? 0), 0, 255));
  };
  for (let i = 0; i < 256; i++) {
    out[i * 3] = apply(i, red);
    out[i * 3 + 1] = apply(i, green);
    out[i * 3 + 2] = apply(i, blue);
  }
  return out;
}

function lutBytes(c: CurvesValue): number[] {
  const lut = c.toLut(256);
  const out: number[] = new Array<number>(256);
  for (let i = 0; i < 256; i++) {
    out[i] = Math.round(clamp(lut[i], 0, 1) * 255);
  }
  return out;
}

export function buildFilterData(s: CurvesState): CurvesFilterData {
  const d = new CurvesFilterData();
  const rgb = s.curvesFor(ET_RGB);
  if (rgb.some((c: CurvesValue) => !c.isDefault)) {
    d.rgb = toneCurveTexture(rgb);
  }
  const channelTexture = (curves: CurvesValue[]): number[] => {
    const luts = curves.map((c: CurvesValue) => lutBytes(c));
    const out: number[] = new Array<number>(1024);
    for (let i = 0; i < 256; i++) {
      for (let ch = 0; ch < 4; ch++) {
        const lut = luts.length === 1 ? luts[0] : luts[ch];
        out[i * 4 + ch] = lut !== undefined ? lut[i] : Math.round(i / 255 * 255);
      }
    }
    return out;
  };
  if (s.curvesFor(ET_CMYK).some((c: CurvesValue) => !c.isDefault)) {
    d.cmyk = channelTexture(s.curvesFor(ET_CMYK));
  }
  if (s.curvesFor(ET_LAB).some((c: CurvesValue) => !c.isDefault)) {
    d.lab = channelTexture(s.curvesFor(ET_LAB));
  }
  for (let t = ET_HUE_VS_SAT; t <= ET_SAT_VS_SAT; t++) {
    const c = s.curvesFor(t)[0];
    if (!c.isDefault) {
      d.relationTypes.push(t);
      d.relationLuts.push(lutBytes(c));
    }
  }
  if (!s.wheels.isDefault) {
    const w = s.wheels;
    d.wheels = [w.shadows.x, w.shadows.y, w.midtones.x, w.midtones.y, w.highlights.x, w.highlights.y, w.edges];
  }
  return d;
}

export function filterIsIdentity(d: CurvesFilterData): boolean {
  return d.rgb.length === 0 && d.cmyk.length === 0 && d.lab.length === 0 && d.relationTypes.length === 0 &&
    d.wheels.length === 0;
}

// ------------------------------------------------------------------------------------------------ pixel pipeline

// texture2D on a 256 x 1 GL_LINEAR / CLAMP_TO_EDGE texture of bytes (stride / channel select)
function sampleTex(tex: number[], stride: number, ch: number, u: number): number {
  const p = clamp(u, 0, 1) * 256 - 0.5;
  if (p <= 0) {
    return tex[ch] / 255;
  }
  if (p >= 255) {
    return tex[255 * stride + ch] / 255;
  }
  const i0 = Math.floor(p);
  const f = p - i0;
  const a = tex[i0 * stride + ch];
  const b = tex[(i0 + 1) * stride + ch];
  return (a + (b - a) * f) / 255;
}

function q8(v: number): number {
  return Math.round(clamp(v, 0, 1) * 255);
}

function fract(v: number): number {
  return v - Math.floor(v);
}

function stepF(edge: number, x: number): number {
  return x < edge ? 0 : 1;
}

function smoothstep(e0: number, e1: number, x: number): number {
  const t = clamp((x - e0) / (e1 - e0), 0, 1);
  return t * t * (3 - 2 * t);
}

// rgbToHsv of the shaders (r, g, b 0..1) -> out[0..2]
function rgbToHsv(r: number, g: number, b: number, out: number[]): void {
  const s1 = stepF(b, g);
  const fx = s1 === 0 ? b : g;
  const fy = s1 === 0 ? g : b;
  const fz = s1 === 0 ? -1 : 0;
  const fw = s1 === 0 ? 2 / 3 : -1 / 3;
  const s2 = stepF(fx, r);
  const sx = s2 === 0 ? fx : r;
  const sy = fy;
  const sz = s2 === 0 ? fw : fz;
  const sw = s2 === 0 ? r : fx;
  const delta = sx - Math.min(sw, sy);
  const eps = 0.0000001;
  out[0] = Math.abs(sz + (sw - sy) / (6 * delta + eps));
  out[1] = delta / (sx + eps);
  out[2] = sx;
}

function hsvToRgb(h: number, s: number, v: number, out: number[]): void {
  const p0 = Math.abs(fract(h) * 6 - 3);
  const p1 = Math.abs(fract(h + 2 / 3) * 6 - 3);
  const p2 = Math.abs(fract(h + 1 / 3) * 6 - 3);
  out[0] = v * (1 + (clamp(p0 - 1, 0, 1) - 1) * s);
  out[1] = v * (1 + (clamp(p1 - 1, 0, 1) - 1) * s);
  out[2] = v * (1 + (clamp(p2 - 1, 0, 1) - 1) * s);
}

function toLinear(v: number): number {
  return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}

function toSrgb(v: number): number {
  return v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(Math.max(v, 0), 1 / 2.4) - 0.055;
}

function labForward(v: number): number {
  return v > 0.008856 ? Math.cbrt(v) : 7.787 * v + 16 / 116;
}

function labInverse(v: number): number {
  const cube = v * v * v;
  return cube > 0.008856 ? cube : (v - 16 / 116) / 7.787;
}

function linearToOklab(r: number, g: number, b: number, out: number[]): void {
  let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
  let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
  let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;
  l = Math.cbrt(l);
  m = Math.cbrt(m);
  s = Math.cbrt(s);
  out[0] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
  out[1] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  out[2] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
}

function oklabToLinear(L: number, a: number, b: number, out: number[]): void {
  let l = L + 0.3963377774 * a + 0.2158037573 * b;
  let m = L - 0.1055613458 * a - 0.0638541728 * b;
  let s = L - 0.0894841775 * a - 1.2914855480 * b;
  l = l * l * l;
  m = m * m * m;
  s = s * s * s;
  out[0] = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
  out[1] = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
  out[2] = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
}

// balance(wheel): the wheel point as an Oklab chroma direction of that hue, scaled by its length
function wheelBalance(x: number, y: number, out: number[]): void {
  const strength = Math.min(Math.sqrt(x * x + y * y), 1);
  const angle = Math.atan2(-y, x);
  const hue = fract((angle - 1.5707963268) / 6.2831853072);
  const rgb: number[] = [0, 0, 0];
  hsvToRgb(hue, 1, 1, rgb);
  const lab: number[] = [0, 0, 0];
  linearToOklab(toLinear(rgb[0]), toLinear(rgb[1]), toLinear(rgb[2]), lab);
  const len = Math.max(Math.sqrt(lab[1] * lab[1] + lab[2] * lab[2]), 0.0001);
  out[0] = lab[1] / len * strength;
  out[1] = lab[2] / len * strength;
}

// Runs the curve passes over BGRA_8888 pixels in place
export function applyCurvesBgra(px: Uint8Array, d: CurvesFilterData): void {
  const n = px.length;
  const hsv: number[] = [0, 0, 0];
  const rgbT: number[] = [0, 0, 0];
  const lab: number[] = [0, 0, 0];
  const balS: number[] = [0, 0];
  const balM: number[] = [0, 0];
  const balH: number[] = [0, 0];
  let sharpness = 0;
  if (d.wheels.length > 0) {
    wheelBalance(d.wheels[0], d.wheels[1], balS);
    wheelBalance(d.wheels[2], d.wheels[3], balM);
    wheelBalance(d.wheels[4], d.wheels[5], balH);
    sharpness = 0.8 + (16 - 0.8) * smoothstep(0, 1, clamp(d.wheels[6], 0, 1));
  }
  const hasRelations = d.relationTypes.length > 0;
  for (let i = 0; i < n; i += 4) {
    let r = px[i + 2];
    let g = px[i + 1];
    let b = px[i];
    // GPUImageToneCurveFilter
    if (d.rgb.length > 0) {
      r = q8(sampleTex(d.rgb, 3, 0, r / 255));
      g = q8(sampleTex(d.rgb, 3, 1, g / 255));
      b = q8(sampleTex(d.rgb, 3, 2, b / 255));
    }
    // CMYK
    if (d.cmyk.length > 0) {
      const sr = r / 255;
      const sg = g / 255;
      const sb = b / 255;
      let k = 1 - Math.max(sr, sg, sb);
      const den = Math.max(1 - k, 0.00001);
      let c = (1 - sr - k) / den;
      let m = (1 - sg - k) / den;
      let y = (1 - sb - k) / den;
      c = sampleTex(d.cmyk, 4, 0, c);
      m = sampleTex(d.cmyk, 4, 1, m);
      y = sampleTex(d.cmyk, 4, 2, y);
      k = sampleTex(d.cmyk, 4, 3, k);
      r = q8((1 - c) * (1 - k));
      g = q8((1 - m) * (1 - k));
      b = q8((1 - y) * (1 - k));
    }
    // Lab
    if (d.lab.length > 0) {
      const lr = toLinear(r / 255);
      const lg = toLinear(g / 255);
      const lb = toLinear(b / 255);
      const X = 0.4124564 * lr + 0.3575761 * lg + 0.1804375 * lb;
      const Y = 0.2126729 * lr + 0.7151522 * lg + 0.0721750 * lb;
      const Z = 0.0193339 * lr + 0.1191920 * lg + 0.9503041 * lb;
      let fx = labForward(X / 0.95047);
      let fy = labForward(Y);
      let fz = labForward(Z / 1.08883);
      let L = (116 * fy - 16) / 100;
      let A = (500 * (fx - fy) + 128) / 255;
      let B = (200 * (fy - fz) + 128) / 255;
      L = sampleTex(d.lab, 4, 0, L);
      A = sampleTex(d.lab, 4, 1, A);
      B = sampleTex(d.lab, 4, 2, B);
      const l = L * 100;
      const a = A * 255 - 128;
      const bb = B * 255 - 128;
      fy = (l + 16) / 116;
      fx = fy + a / 500;
      fz = fy - bb / 200;
      const x2 = 0.95047 * labInverse(fx);
      const y2 = labInverse(fy);
      const z2 = 1.08883 * labInverse(fz);
      const rr = 3.2404542 * x2 - 1.5371385 * y2 - 0.4985314 * z2;
      const gg = -0.9692660 * x2 + 1.8760108 * y2 + 0.0415560 * z2;
      const bl = 0.0556434 * x2 - 0.2040259 * y2 + 1.0572252 * z2;
      r = q8(toSrgb(rr));
      g = q8(toSrgb(gg));
      b = q8(toSrgb(bl));
    }
    // RGB -> HSV, relation curves, HSV -> RGB (each pass into an 8-bit framebuffer)
    if (hasRelations) {
      rgbToHsv(r / 255, g / 255, b / 255, hsv);
      let h = q8(hsv[0]) / 255;
      let s = q8(hsv[1]) / 255;
      let v = q8(hsv[2]) / 255;
      for (let k = 0; k < d.relationTypes.length; k++) {
        const type = d.relationTypes[k];
        const input = type <= ET_HUE_VS_LUMA ? h : (type === ET_SAT_VS_SAT ? s : v);
        const curve = clamp(sampleTex(d.relationLuts[k], 1, 0, input), 0, 1);
        const delta = curve - 0.5;
        if (type === ET_HUE_VS_SAT || type === ET_LUMA_VS_SAT || type === ET_SAT_VS_SAT) {
          const satDelta = delta < 0 ? delta * 2 : delta * (2 / 3);
          s = clamp(s + satDelta, 0, 1);
        } else if (type === ET_HUE_VS_LUMA) {
          hsvToRgb(h, s, v, rgbT);
          const luma = rgbT[0] * 0.2126 + rgbT[1] * 0.7152 + rgbT[2] * 0.0722;
          const chroma = s * v;
          const weight = smoothstep(0.04, 0.30, chroma);
          const target = clamp(luma + delta * 2 * weight, 0, 1);
          if (target < luma) {
            const f = target / Math.max(luma, 0.00001);
            rgbT[0] *= f;
            rgbT[1] *= f;
            rgbT[2] *= f;
          } else {
            const f = (target - luma) / Math.max(1 - luma, 0.00001);
            rgbT[0] = rgbT[0] + (1 - rgbT[0]) * f;
            rgbT[1] = rgbT[1] + (1 - rgbT[1]) * f;
            rgbT[2] = rgbT[2] + (1 - rgbT[2]) * f;
          }
          rgbToHsv(clamp(rgbT[0], 0, 1), clamp(rgbT[1], 0, 1), clamp(rgbT[2], 0, 1), hsv);
          h = hsv[0];
          s = hsv[1];
          v = hsv[2];
        } else {
          // Hue vs Hue, Luma vs Hue: mod(hsv.x + delta + 1.0, 1.0)
          h = (h + delta + 1) % 1;
        }
        h = q8(h) / 255;
        s = q8(s) / 255;
        v = q8(v) / 255;
      }
      hsvToRgb(h, s, v, rgbT);
      r = q8(rgbT[0]);
      g = q8(rgbT[1]);
      b = q8(rgbT[2]);
    }
    // colour wheels (Oklab)
    if (d.wheels.length > 0) {
      const sr = r / 255;
      const sg = g / 255;
      const sb = b / 255;
      linearToOklab(toLinear(sr), toLinear(sg), toLinear(sb), lab);
      const tonal = sr * 0.2126 + sg * 0.7152 + sb * 0.0722;
      const d0 = tonal;
      const d1 = Math.abs(tonal - 0.5);
      const d2 = 1 - tonal;
      let w0 = Math.exp(-sharpness * d0 * d0);
      let w1 = Math.exp(-sharpness * d1 * d1);
      let w2 = Math.exp(-sharpness * d2 * d2);
      const sum = Math.max(w0 + w1 + w2, 0.0001);
      w0 /= sum;
      w1 /= sum;
      w2 /= sum;
      lab[1] += (balS[0] * w0 + balM[0] * w1 + balH[0] * w2) * 0.115;
      lab[2] += (balS[1] * w0 + balM[1] * w1 + balH[1] * w2) * 0.115;
      oklabToLinear(lab[0], lab[1], lab[2], rgbT);
      r = q8(toSrgb(Math.max(rgbT[0], 0)));
      g = q8(toSrgb(Math.max(rgbT[1], 0)));
      b = q8(toSrgb(Math.max(rgbT[2], 0)));
    }
    px[i + 2] = r;
    px[i + 1] = g;
    px[i] = b;
  }
}

// ------------------------------------------------------------------------------------------------ scopes

export class ScopeData {
  // Histogram (256 bins each)
  r: number[] = [];
  g: number[] = [];
  b: number[] = [];
  l: number[] = [];
  // ImageScope: size x size bins, 4 channels (waveform: r,g,b density; vectorscope: average rgb + density)
  waveform: Uint8Array = new Uint8Array(0);
  vectorscope: Uint8Array = new Uint8Array(0);
}

export const WAVEFORM_RESOLUTION = 256;
export const VECTORSCOPE_RESOLUTION = 384;

export function computeScopes(px: Uint8Array, w: number, h: number, waveform: boolean, vector: boolean): ScopeData {
  const sd = new ScopeData();
  const r = new Array<number>(256).fill(0);
  const g = new Array<number>(256).fill(0);
  const b = new Array<number>(256).fill(0);
  const l = new Array<number>(256).fill(0);
  const WS = WAVEFORM_RESOLUTION;
  const VS = VECTORSCOPE_RESOLUTION;
  const wc = waveform ? new Uint32Array(WS * WS * 3) : new Uint32Array(0);
  const vc = vector ? new Uint32Array(VS * VS) : new Uint32Array(0);
  const vr = vector ? new Float64Array(VS * VS * 3) : new Float64Array(0);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      if (px[i + 3] === 0) {
        continue;
      }
      const R = px[i + 2];
      const G = px[i + 1];
      const B = px[i];
      r[R]++;
      g[G]++;
      b[B]++;
      l[Math.min(255, Math.round(0.299 * R + 0.587 * G + 0.114 * B))]++;
      if (waveform) {
        const col = Math.min(WS - 1, Math.floor(x * WS / w));
        wc[((255 - R) * WS + col) * 3]++;
        wc[((255 - G) * WS + col) * 3 + 1]++;
        wc[((255 - B) * WS + col) * 3 + 2]++;
      }
      if (vector) {
        const fr = R / 255;
        const fg = G / 255;
        const fb = B / 255;
        const cb = -0.168736 * fr - 0.331264 * fg + 0.5 * fb;
        const cr = 0.5 * fr - 0.418688 * fg - 0.081312 * fb;
        const vx = Math.round((cb + 0.5) * (VS - 1));
        const vy = Math.round((0.5 - cr) * (VS - 1));
        const bin = vy * VS + vx;
        vc[bin]++;
        vr[bin * 3] += R;
        vr[bin * 3 + 1] += G;
        vr[bin * 3 + 2] += B;
      }
    }
  }
  sd.r = r;
  sd.g = g;
  sd.b = b;
  sd.l = l;
  if (waveform) {
    let max = 1;
    for (let i = 0; i < wc.length; i++) {
      if (wc[i] > max) {
        max = wc[i];
      }
    }
    const lm = Math.log1p(max);
    const out = new Uint8Array(WS * WS * 4);
    for (let bin = 0; bin < WS * WS; bin++) {
      for (let ch = 0; ch < 3; ch++) {
        const c = wc[bin * 3 + ch];
        out[bin * 4 + ch] = c === 0 ? 0 : Math.max(1, Math.round(255 * Math.log1p(c) / lm));
      }
      out[bin * 4 + 3] = Math.max(out[bin * 4], out[bin * 4 + 1], out[bin * 4 + 2]);
    }
    sd.waveform = out;
  }
  if (vector) {
    let max = 1;
    for (let i = 0; i < vc.length; i++) {
      if (vc[i] > max) {
        max = vc[i];
      }
    }
    const lm = Math.log1p(max);
    const out = new Uint8Array(VS * VS * 4);
    for (let bin = 0; bin < VS * VS; bin++) {
      const c = vc[bin];
      if (c === 0) {
        continue;
      }
      out[bin * 4] = Math.round(vr[bin * 3] / c);
      out[bin * 4 + 1] = Math.round(vr[bin * 3 + 1] / c);
      out[bin * 4 + 2] = Math.round(vr[bin * 3 + 2] / c);
      out[bin * 4 + 3] = Math.max(1, Math.round(255 * Math.log1p(c) / lm));
    }
    sd.vectorscope = out;
  }
  return sd;
}

// ScopeRenderRequest.render (ImageScopeOverlay): density buckets drawn as points into a premultiplied BGRA bitmap
// of the editor's pixel size. colors: waveform r/g/b curve colours (ARGB ints), hue colours, neutral colour.
const DENSITY_LEVELS = 6;
const MIN_POINT_ALPHA = 46;
const MAX_POINT_ALPHA = 224;
const HUE_BUCKETS = 18;
const VECTOR_DIAMETER_FRACTION = 0.92;

function bucketOf(v: number): number {
  return clamp(Math.trunc((v - 1) * DENSITY_LEVELS / 255), 0, DENSITY_LEVELS - 1);
}

function bucketAlpha(b: number): number {
  return MIN_POINT_ALPHA + Math.trunc(b * (MAX_POINT_ALPHA - MIN_POINT_ALPHA) / (DENSITY_LEVELS - 1));
}

function plot(out: Float32Array, W: number, H: number, cx: number, cy: number, size: number, argb: number,
  alpha: number): void {
  const half = size / 2;
  const x0 = Math.max(0, Math.floor(cx - half));
  const x1 = Math.min(W - 1, Math.ceil(cx + half) - 1);
  const y0 = Math.max(0, Math.floor(cy - half));
  const y1 = Math.min(H - 1, Math.ceil(cy + half) - 1);
  const a = alpha / 255;
  const r = ((argb >>> 16) & 0xff) * a;
  const g = ((argb >>> 8) & 0xff) * a;
  const b = (argb & 0xff) * a;
  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      const i = (y * W + x) * 4;
      out[i] = b + out[i] * (1 - a);
      out[i + 1] = g + out[i + 1] * (1 - a);
      out[i + 2] = r + out[i + 2] * (1 - a);
      out[i + 3] = alpha + out[i + 3] * (1 - a);
    }
  }
}

export function renderScope(type: number, data: Uint8Array, W: number, H: number, density: number,
  waveColors: number[], hueColors: number[], neutral: number): ArrayBuffer {
  const out = new Float32Array(W * H * 4);
  const pw = Math.max(density * 0.9, 1);
  if (type === SCOPE_WAVEFORM && data.length > 0) {
    const S = WAVEFORM_RESOLUTION;
    const groups: number[][] = [];
    for (let i = 0; i < 7 * DENSITY_LEVELS; i++) {
      groups.push([]);
    }
    for (let bin = 0; bin < S * S; bin++) {
      const r = data[bin * 4];
      const g = data[bin * 4 + 1];
      const b = data[bin * 4 + 2];
      const dens = Math.max(r, g, b);
      if (dens === 0) {
        continue;
      }
      const th = dens * 0.55;
      let mask = 0;
      if (r >= th) {
        mask |= 1;
      }
      if (g >= th) {
        mask |= 2;
      }
      if (b >= th) {
        mask |= 4;
      }
      mask = Math.max(mask, 1);
      groups[(mask - 1) * DENSITY_LEVELS + bucketOf(dens)].push(bin);
    }
    groups.forEach((bins: number[], group: number) => {
      if (bins.length === 0) {
        return;
      }
      const mask = Math.trunc(group / DENSITY_LEVELS) + 1;
      let cr = 0;
      let cg = 0;
      let cb = 0;
      waveColors.forEach((c: number, i: number) => {
        if ((mask & (1 << i)) !== 0) {
          cr = Math.max(cr, (c >>> 16) & 0xff);
          cg = Math.max(cg, (c >>> 8) & 0xff);
          cb = Math.max(cb, c & 0xff);
        }
      });
      const color = (cr << 16) | (cg << 8) | cb;
      const alpha = bucketAlpha(group % DENSITY_LEVELS);
      bins.forEach((bin: number) => {
        plot(out, W, H, ((bin % S) + 0.5) / S * W, (Math.trunc(bin / S) + 0.5) / S * H, pw, color, alpha);
      });
    });
  } else if (type === SCOPE_VECTORSCOPE && data.length > 0) {
    const S = VECTORSCOPE_RESOLUTION;
    const groups: number[][] = [];
    for (let i = 0; i < (HUE_BUCKETS + 1) * DENSITY_LEVELS; i++) {
      groups.push([]);
    }
    for (let bin = 0; bin < S * S; bin++) {
      const dens = data[bin * 4 + 3];
      if (dens === 0) {
        continue;
      }
      const r = data[bin * 4];
      const g = data[bin * 4 + 1];
      const b = data[bin * 4 + 2];
      const max = Math.max(r, g, b);
      const min = Math.min(r, g, b);
      const range = max - min;
      let cgroup = HUE_BUCKETS;
      if (range >= 16) {
        let hue = max === r ? (g - b) / range : (max === g ? 2 + (b - r) / range : 4 + (r - g) / range);
        hue = hue / 6;
        if (hue < 0) {
          hue += 1;
        }
        cgroup = clamp(Math.trunc(hue * HUE_BUCKETS), 0, HUE_BUCKETS - 1);
      }
      groups[cgroup * DENSITY_LEVELS + bucketOf(dens)].push(bin);
    }
    const diameter = Math.min(W, H) * VECTOR_DIAMETER_FRACTION;
    const left = (W - diameter) / 2;
    const top = (H - diameter) / 2;
    groups.forEach((bins: number[], group: number) => {
      if (bins.length === 0) {
        return;
      }
      const cgroup = Math.trunc(group / DENSITY_LEVELS);
      const base = cgroup === HUE_BUCKETS ? neutral :
        (hueColors[Math.trunc(cgroup * hueColors.length / HUE_BUCKETS)] ?? 0xffffffff);
      const alpha = bucketAlpha(group % DENSITY_LEVELS);
      bins.forEach((bin: number) => {
        const x = left + (bin % S) / (S - 1) * diameter;
        const y = top + Math.trunc(bin / S) / (S - 1) * diameter;
        plot(out, W, H, x, y, pw * 2.6, base, Math.max(Math.trunc(alpha / 4), 8));
        plot(out, W, H, x, y, pw, base, alpha);
      });
    });
  }
  const res = new Uint8Array(W * H * 4);
  for (let i = 0; i < res.length; i++) {
    res[i] = Math.round(out[i]);
  }
  return res.buffer;
}

// ------------------------------------------------------------------------------------------------ preset codec

const LIGHTROOM_NAMES = ['ToneCurvePV2012', 'ToneCurvePV2012Red', 'ToneCurvePV2012Green', 'ToneCurvePV2012Blue'];
const LEGACY_NAMES = ['ToneCurve', 'ToneCurveRed', 'ToneCurveGreen', 'ToneCurveBlue'];
const LIGHTROOM_SCALE = 255;
const RGB_CURVE_COUNT = 4;
const WHEEL_VALUE_COUNT = 7;
export const MAX_PRESET_SIZE = 20 * 1024 * 1024;
const NUMBER_RE = /[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?/g;

// Kotlin Float.toString (shortest round-tripping float32, "1.0" for integers, E-notation outside 1e-3..1e7)
export function kotlinFloat(value: number): string {
  const v = Math.fround(value);
  if (v === 0) {
    return 1 / v < 0 ? '-0.0' : '0.0';
  }
  let digits = '';
  for (let p = 1; p <= 9; p++) {
    const s = v.toPrecision(p);
    if (Math.fround(Number.parseFloat(s)) === v) {
      digits = s;
      break;
    }
  }
  if (digits === '') {
    digits = v.toPrecision(9);
  }
  const num = Number.parseFloat(digits);
  const abs = Math.abs(num);
  if (abs >= 1e-3 && abs < 1e7) {
    let s = num.toString();
    if (s.indexOf('e') >= 0) {
      s = num.toFixed(10).replace(/0+$/, '');
    }
    if (s.indexOf('.') < 0) {
      s += '.0';
    }
    if (s.endsWith('.')) {
      s += '0';
    }
    return s;
  }
  const exp = Math.floor(Math.log10(abs));
  let mant = (num / Math.pow(10, exp)).toPrecision(Math.max(1, digits.replace(/[-.]|e.*$/g, '').length));
  if (Math.abs(Number.parseFloat(mant)) >= 10) {
    mant = (Number.parseFloat(mant) / 10).toString();
    return `${mant.indexOf('.') < 0 ? mant + '.0' : mant}E${exp + 1}`;
  }
  let m = Number.parseFloat(mant).toString();
  if (m.indexOf('.') < 0) {
    m += '.0';
  }
  return `${m}E${exp}`;
}

function appendPointArray(points: number[]): string {
  let s = '[';
  let index = 0;
  for (let i = 0; i < points.length; i += 2) {
    if (i + 1 < points.length) {
      if (index > 0) {
        s += ', ';
      }
      s += `[${kotlinFloat(points[i])}, ${kotlinFloat(points[i + 1])}]`;
    } else {
      if (index > 0) {
        s += ', ';
      }
      s += `[${kotlinFloat(points[i])}]`;
    }
    index++;
  }
  return s + ']';
}

// CurvesPresetCodec.encode: the native .itcurve format
export function encodePreset(s: CurvesState): string {
  const cp = s.controlPoints();
  let out = '{\n';
  out += '  "format": "ImageToolbox Curves",\n';
  out += '  "version": 1,\n';
  out += '  "curves": [\n';
  for (let i = 0; i < CURVE_COUNT; i++) {
    out += '    ' + appendPointArray(cp[i]);
    if (i < CURVE_COUNT - 1) {
      out += ',';
    }
    out += '\n';
  }
  out += '  ],\n';
  const wheels: number[] = [];
  cp.slice(CURVE_COUNT).forEach((l: number[]) => l.forEach((v: number) => wheels.push(v)));
  out += '  "colorWheels": ' + appendPointArray(wheels);
  out += '\n}\n';
  return out;
}

function parseNumbers(text: string): number[] {
  const m = text.match(NUMBER_RE);
  if (m === null) {
    return [];
  }
  return m.map((v: string) => Number.parseFloat(v)).filter((v: number) => !Number.isNaN(v));
}

function extractJsonArray(text: string, key: string): string | undefined {
  const re = new RegExp(`"${key}"\\s*:`);
  const km = re.exec(text);
  if (km === null) {
    return undefined;
  }
  const start = text.indexOf('[', km.index + km[0].length);
  if (start < 0) {
    return undefined;
  }
  let depth = 0;
  for (let i = start; i < text.length; i++) {
    const c = text.charAt(i);
    if (c === '[') {
      depth++;
    } else if (c === ']') {
      depth--;
      if (depth === 0) {
        return text.substring(start + 1, i);
      }
    }
  }
  return undefined;
}

function topLevelArrays(text: string): string[] {
  const arrays: string[] = [];
  let depth = 0;
  let start = -1;
  for (let i = 0; i < text.length; i++) {
    const c = text.charAt(i);
    if (c === '[') {
      if (depth === 0) {
        start = i;
      }
      depth++;
    } else if (c === ']') {
      depth--;
      if (depth === 0 && start >= 0) {
        arrays.push(text.substring(start + 1, i));
      }
    }
  }
  return arrays;
}

function stateWithRgbCurves(curves: (number[] | undefined)[]): CurvesState {
  const points = new CurvesState().controlPoints();
  curves.forEach((c: number[] | undefined, i: number) => {
    if (c !== undefined && i < RGB_CURVE_COUNT) {
      points[i] = c;
    }
  });
  return CurvesState.fromControlPoints(points);
}

function decodeImageToolboxJson(text: string): CurvesState {
  if (!/"format"\s*:\s*"ImageToolbox Curves"/i.test(text)) {
    throw new Error('Unsupported curve preset format');
  }
  const arr = extractJsonArray(text, 'curves');
  const curves = arr === undefined ? [] : topLevelArrays(arr).map((a: string) => parseNumbers(a));
  if (!(curves.length === CURVE_COUNT && curves.every((c: number[]) => c.length >= 4 && c.length % 2 === 0))) {
    throw new Error('The ImageToolbox curve preset is incomplete');
  }
  const wa = extractJsonArray(text, 'colorWheels');
  const wv = wa === undefined ? [] : parseNumbers(wa);
  if (wv.length !== WHEEL_VALUE_COUNT) {
    throw new Error('The ImageToolbox color wheels are invalid');
  }
  return CurvesState.fromControlPoints(curves.concat([wv.slice(0, 2), wv.slice(2, 4), wv.slice(4, 6),
    wv.slice(6, 7)]));
}

function escapeRe(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function extractXmlSequence(text: string, name: string): number[] | undefined {
  const re = new RegExp(`<(?:[\\w.-]+:)?${escapeRe(name)}\\b[^>]*>([\\s\\S]*?)</(?:[\\w.-]+:)?${escapeRe(name)}\\s*>`,
    'i');
  const m = re.exec(text);
  if (m === null) {
    return undefined;
  }
  const body = m[1];
  const li = /<(?:[\w.-]+:)?li\b[^>]*>([\s\S]*?)<\/(?:[\w.-]+:)?li\s*>/gi;
  const points: number[] = [];
  let item = li.exec(body);
  while (item !== null) {
    const nums = parseNumbers(item[1]);
    if (nums.length >= 2) {
      points.push(nums[0] / LIGHTROOM_SCALE, nums[1] / LIGHTROOM_SCALE);
    }
    item = li.exec(body);
  }
  return points.length >= 4 && points.length % 2 === 0 ? points : undefined;
}

function extractLrtemplateSequence(text: string, name: string): number[] | undefined {
  const re = new RegExp(`\\b${escapeRe(name)}\\s*=\\s*\\{([\\s\\S]*?)\\}`, 'i');
  const m = re.exec(text);
  if (m === null) {
    return undefined;
  }
  const points = parseNumbers(m[1]).map((v: number) => v / LIGHTROOM_SCALE);
  return points.length >= 4 && points.length % 2 === 0 ? points : undefined;
}

export function decodePresetText(text: string): CurvesState {
  if (text.trim().length === 0) {
    throw new Error('The curve preset is empty');
  }
  if (text.replace(/^[﻿ \t\r\n]+/, '').startsWith('{')) {
    return decodeImageToolboxJson(text);
  }
  const imported = LIGHTROOM_NAMES.map((name: string, i: number) =>
  extractXmlSequence(text, name) ?? extractLrtemplateSequence(text, name) ??
  extractXmlSequence(text, LEGACY_NAMES[i]) ?? extractLrtemplateSequence(text, LEGACY_NAMES[i]));
  if (!imported.some((c: number[] | undefined) => c !== undefined)) {
    throw new Error('No supported tone curves were found in the preset');
  }
  return stateWithRgbCurves(imported);
}

function decodeAcv(bytes: Uint8Array): CurvesState {
  let offset = 0;
  const readU16 = (): number => {
    if (offset + 2 > bytes.length) {
      throw new Error('The ACV file is truncated');
    }
    const v = (bytes[offset] << 8) | bytes[offset + 1];
    offset += 2;
    return v;
  };
  const version = readU16();
  if (version !== 1 && version !== 4) {
    throw new Error(`Unsupported ACV version: ${version}`);
  }
  const count = readU16();
  if (count < 1 || count > 19) {
    throw new Error('Invalid ACV curve count');
  }
  const raw: number[][][] = [];
  for (let c = 0; c < count; c++) {
    const pc = readU16();
    if (pc < 2 || pc > 256) {
      throw new Error('Invalid ACV point count');
    }
    const curve: number[][] = [];
    for (let p = 0; p < pc; p++) {
      const output = readU16();
      const input = readU16();
      curve.push([input, output]);
    }
    raw.push(curve);
  }
  const big = raw.some((c: number[][]) => c.some((p: number[]) => p[0] > 255 || p[1] > 255));
  const scale = big ? 65535 : LIGHTROOM_SCALE;
  const curves = raw.slice(0, RGB_CURVE_COUNT).map((c: number[][]) => {
    const flat: number[] = [];
    c.forEach((p: number[]) => flat.push(p[0] / scale, p[1] / scale));
    return flat;
  });
  return stateWithRgbCurves(curves);
}

export function looksLikeZip(b: Uint8Array): boolean {
  return b.length >= 4 && b[0] === 0x50 && b[1] === 0x4b && [3, 5, 7].indexOf(b[2]) >= 0 &&
    [4, 6, 8].indexOf(b[3]) >= 0;
}

function looksLikeText(b: Uint8Array): boolean {
  const n = Math.min(64, b.length);
  for (let i = 0; i < n; i++) {
    const v = b[i];
    if (!(v === 0x09 || v === 0x0a || v === 0x0d || (v >= 0x20 && v <= 0x7e) || v >= 0x80)) {
      return false;
    }
  }
  return true;
}

export const ARCHIVE_EXTENSIONS = ['itcurve', 'xmp', 'lrtemplate', 'acv'];

// CurvesPresetCodec.decode(bytes) without the ZIP branch (the caller unpacks archives and calls back here)
export function decodePresetBytes(bytes: Uint8Array, decodeUtf8: (b: Uint8Array) => string): CurvesState {
  if (bytes.length === 0) {
    throw new Error('The curve preset is empty');
  }
  if (looksLikeText(bytes)) {
    return decodePresetText(decodeUtf8(bytes));
  }
  return decodeAcv(bytes);
}
