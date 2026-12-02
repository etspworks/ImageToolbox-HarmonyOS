// Port of lib/collages utils/GeometryUtils, view/FrameImageView (frame geometry, clip paths, image matrix, snap to
// borders) and view/MultiTouchHandler (drag / pinch / rotate), drawn with the ArkUI 2D canvas API (on screen and
// on an OffscreenCanvas for the output).
import { image } from '@kit.ImageKit';
import { common2D, drawing } from '@kit.ArkGraphics2D';
import { LengthMetricsUnit } from '@kit.ArkUI';
import {
  CORNER_METHOD_3_13, CORNER_METHOD_3_6, PathDef, PathOp, PhotoItem, Pt, Rect, SHRINK_METHOD_3_3,
  SHRINK_METHOD_3_6, SHRINK_METHOD_3_8, SHRINK_METHOD_COMMON, SHRINK_METHOD_USING_MAP
} from './CollageModel';

const FLOAT_MAX = 3.4028235e38;
const DOUBLE_MIN = 4.9e-324;
const FLOAT_MIN = 1.4e-45;

// android.graphics.Matrix (affine part): x' = a x + c y + e, y' = b x + d y + f
export class Affine {
  a: number = 1;
  b: number = 0;
  c: number = 0;
  d: number = 1;
  e: number = 0;
  f: number = 0;

  copy(): Affine {
    const m = new Affine();
    m.set(this);
    return m;
  }

  set(o: Affine): void {
    this.a = o.a;
    this.b = o.b;
    this.c = o.c;
    this.d = o.d;
    this.e = o.e;
    this.f = o.f;
  }

  // this = T * this
  private post(a: number, b: number, c: number, d: number, e: number, f: number): void {
    const na = a * this.a + c * this.b;
    const nb = b * this.a + d * this.b;
    const nc = a * this.c + c * this.d;
    const nd = b * this.c + d * this.d;
    const ne = a * this.e + c * this.f + e;
    const nf = b * this.e + d * this.f + f;
    this.a = na;
    this.b = nb;
    this.c = nc;
    this.d = nd;
    this.e = ne;
    this.f = nf;
  }

  postTranslate(dx: number, dy: number): void {
    this.post(1, 0, 0, 1, dx, dy);
  }

  postScale(sx: number, sy: number, px: number = 0, py: number = 0): void {
    this.post(sx, 0, 0, sy, px - sx * px, py - sy * py);
  }

  postRotate(deg: number, px: number, py: number): void {
    const r = deg * Math.PI / 180;
    const cs = Math.cos(r);
    const sn = Math.sin(r);
    this.post(cs, sn, -sn, cs, px - cs * px + sn * py, py - sn * px - cs * py);
  }

  map(x: number, y: number): Pt {
    return new Pt(this.a * x + this.c * y + this.e, this.b * x + this.d * y + this.f);
  }

  mapRect(r: Rect): Rect {
    const ps = [this.map(r.left, r.top), this.map(r.right, r.top), this.map(r.right, r.bottom),
      this.map(r.left, r.bottom)];
    return Rect.of(Math.min(...ps.map((p: Pt) => p.x)), Math.min(...ps.map((p: Pt) => p.y)),
      Math.max(...ps.map((p: Pt) => p.x)), Math.max(...ps.map((p: Pt) => p.y)));
  }
}

// ------------------------------------------------------------------------------------------- GeometryUtils

export function polygonContains(points: Pt[], t: Pt): boolean {
  let result = false;
  let j = points.length - 1;
  for (let i = 0; i < points.length; j = i++) {
    if ((points[i].y > t.y) !== (points[j].y > t.y) &&
      (t.x < (points[j].x - points[i].x) * (t.y - points[i].y) / (points[j].y - points[i].y) + points[i].x)) {
      result = !result;
    }
  }
  return result;
}

function shrinkUsingMap(pointList: Pt[], space: number, map: Map<Pt, Pt>, keys: Pt[]): Pt[] {
  return pointList.map((p: Pt, i: number) => {
    const add = map.get(keys[i]) ?? new Pt(0, 0);
    return new Pt(p.x + add.x * space, p.y + add.y * space);
  });
}

function shrink33(pointList: Pt[], centerIdx: number, space: number, bound?: Rect): Pt[] {
  const center = pointList[centerIdx];
  const left = centerIdx > 0 ? pointList[centerIdx - 1] : pointList[pointList.length - 1];
  const right = centerIdx < pointList.length - 1 ? pointList[centerIdx + 1] : pointList[0];
  return pointList.map((p: Pt) => {
    const r = new Pt(0, 0);
    let sx = space;
    let sy = space;
    if (bound !== undefined) {
      if ((bound.left === 0 && p.x < center.x) || (bound.right === 1 && p.x >= center.x)) {
        sx = 2 * space;
      }
      if ((bound.top === 0 && p.y < center.y) || (bound.bottom === 1 && p.y >= center.y)) {
        sy = 2 * space;
      }
    }
    if (left.x === right.x) {
      if (left.x < center.x) {
        r.x = p.x <= center.x ? p.x + sx : p.x - sx;
      } else {
        r.x = p.x < center.x ? p.x + sx : p.x - sx;
      }
      if (p !== left && p !== right && p !== center) {
        r.y = p.y < center.y ? p.y + sy : p.y - sy;
      } else if (p === left || p === right) {
        r.y = p.y < center.y ? p.y - space : p.y + space;
      } else {
        r.y = p.y;
      }
    }
    return r;
  });
}

export function shrinkPath(pointList: Pt[], space: number, bound?: Rect): Pt[] {
  if (space === 0) {
    return pointList.slice();
  }
  const center = new Pt(0, 0);
  pointList.forEach((p: Pt) => {
    center.x += p.x;
    center.y += p.y;
  });
  center.x /= pointList.length;
  center.y /= pointList.length;
  return pointList.map((p: Pt) => {
    const r = new Pt(0, 0);
    let sx = space;
    let sy = space;
    if (bound !== undefined) {
      if ((bound.left === 0 && p.x < center.x) || (bound.right === 1 && p.x >= center.x)) {
        sx = 2 * space;
      }
      if ((bound.top === 0 && p.y < center.y) || (bound.bottom === 1 && p.y >= center.y)) {
        sy = 2 * space;
      }
    }
    if (Math.abs(center.x - p.x) >= 1) {
      if (p.x < center.x) {
        r.x = p.x + sx;
      } else if (p.x > center.x) {
        r.x = p.x - sx;
      }
    } else {
      r.x = p.x;
    }
    if (Math.abs(center.y - p.y) >= 1) {
      if (p.y < center.y) {
        r.y = p.y + sy;
      } else if (p.y > center.y) {
        r.y = p.y - sy;
      }
    } else {
      r.y = p.y;
    }
    return r;
  });
}

function coeff(A: Pt, B: Pt): number[] {
  return [B.y - A.y, A.x - B.x, B.x * A.y - A.x * B.y];
}

function intersect(a: number, b: number, c: number, d: number, e: number, f: number): Pt | undefined {
  const D = a * e - b * d;
  const Dx = c * e - b * f;
  const Dy = a * f - c * d;
  if (D === 0 && Dx === 0) {
    return new Pt(FLOAT_MAX, FLOAT_MAX);
  }
  if (D === 0) {
    return undefined;
  }
  return new Pt(Dx / D, Dy / D);
}

function testShrunk(ab: number[], ac: number[], B: Pt, C: Pt, P: Pt | undefined, b: boolean, c: boolean): boolean {
  if (P !== undefined && P.x < FLOAT_MAX && P.y < FLOAT_MAX) {
    const signC = (ab[0] * P.x + ab[1] * P.y + ab[2]) * (ab[0] * C.x + ab[1] * C.y + ab[2]);
    const signB = (ac[0] * P.x + ac[1] * P.y + ac[2]) * (ac[0] * B.x + ac[1] * B.y + ac[2]);
    return (signC > DOUBLE_MIN) === c && (signB > DOUBLE_MIN) === b;
  }
  return false;
}

function shrinkPoint(A: Pt, B: Pt, C: Pt, dAB: number, dAC: number, b: boolean, c: boolean): Pt | undefined {
  const ab = coeff(A, B);
  const ac = coeff(A, C);
  const s = Math.sqrt(ab[0] * ab[0] + ab[1] * ab[1]);
  const m = dAB * s - ab[2];
  const s1 = Math.sqrt(ac[0] * ac[0] + ac[1] * ac[1]);
  const n = dAC * s1 - ac[2];
  const p = -dAB * s - ab[2];
  const q = -dAC * s1 - ac[2];
  const P1 = intersect(ab[0], ab[1], m, ac[0], ac[1], n);
  const P2 = intersect(ab[0], ab[1], m, ac[0], ac[1], q);
  const P3 = intersect(ab[0], ab[1], p, ac[0], ac[1], n);
  const P4 = intersect(ab[0], ab[1], p, ac[0], ac[1], q);
  if (testShrunk(ab, ac, B, C, P1, b, c)) {
    return P1;
  }
  if (testShrunk(ab, ac, B, C, P2, b, c)) {
    return P2;
  }
  if (testShrunk(ab, ac, B, C, P3, b, c)) {
    return P3;
  }
  if (testShrunk(ab, ac, B, C, P4, b, c)) {
    return P4;
  }
  return undefined;
}

function ccw(p: Pt, q: Pt, r: Pt): boolean {
  const v = (Math.trunc(q.y) - Math.trunc(p.y)) * (Math.trunc(r.x) - Math.trunc(q.x)) -
    (Math.trunc(q.x) - Math.trunc(p.x)) * (Math.trunc(r.y) - Math.trunc(q.y));
  return v < 0;
}

export function jarvis(points: Pt[]): Pt[] {
  const n = points.length;
  if (n < 3) {
    return points.slice();
  }
  const next: number[] = points.map(() => -1);
  let leftMost = 0;
  for (let i = 1; i < n; i++) {
    if (Math.trunc(points[i].x) < Math.trunc(points[leftMost].x)) {
      leftMost = i;
    }
  }
  let p = leftMost;
  let guard = 0;
  do {
    let q = (p + 1) % n;
    for (let i = 0; i < n; i++) {
      if (ccw(points[p], points[i], points[q])) {
        q = i;
      }
    }
    next[p] = q;
    p = q;
  } while (p !== leftMost && ++guard < n * 4);
  const res: Pt[] = [];
  next.forEach((v: number, i: number) => {
    if (v !== -1) {
      res.push(points[i]);
    }
  });
  return res;
}

function commonShrink(pointList: Pt[], space: number, map: Map<Pt, Pt>, keys: Pt[]): Pt[] {
  if (space === 0) {
    return pointList.slice();
  }
  const hull = jarvis(pointList);
  return pointList.map((center: Pt, i: number) => {
    const concave = hull.indexOf(center) < 0;
    const left = i === 0 ? pointList[pointList.length - 1] : pointList[i - 1];
    const right = i === pointList.length - 1 ? pointList[0] : pointList[i + 1];
    const lr = map.get(keys[i]) ?? new Pt(0, 0);
    return shrinkPoint(center, left, right, lr.x * space, lr.y * space, !concave, !concave) ?? new Pt(0, 0);
  });
}

function pointOnSegment(A: Pt, B: Pt, dA: number): Pt {
  if (dA === 0) {
    return new Pt(A.x, A.y);
  }
  const dAB = Math.sqrt((A.x - B.x) * (A.x - B.x) + (A.y - B.y) * (A.y - B.y));
  const dx = Math.abs(A.x - B.x) * dA / dAB;
  const dy = Math.abs(A.y - B.y) * dA / dAB;
  return new Pt(A.x > B.x ? A.x - dx : A.x + dx, A.y > B.y ? A.y - dy : A.y + dy);
}

function pointOnBisector(A: Pt, B: Pt, C: Pt, dA: number): Pt | undefined {
  const lab = coeff(A, B);
  const lac = coeff(A, C);
  const vB = lac[0] * B.x + lac[1] * B.y + lac[2];
  const vC = lab[0] * C.x + lab[1] * C.y + lab[2];
  const s1 = Math.sqrt(lab[0] * lab[0] + lab[1] * lab[1]);
  const s2 = Math.sqrt(lac[0] * lac[0] + lac[1] * lac[1]);
  if (vC > 0) {
    return vB > 0 ? intersect(lab[0], lab[1], dA * s1 - lab[2], lac[0], lac[1], dA * s2 - lac[2]) :
      intersect(lab[0], lab[1], dA * s1 - lab[2], -lac[0], -lac[1], dA * s2 + lac[2]);
  }
  return vB > 0 ? intersect(-lab[0], -lab[1], dA * s1 + lab[2], lac[0], lac[1], dA * s2 - lac[2]) :
    intersect(-lab[0], -lab[1], dA * s1 + lab[2], -lac[0], -lac[1], dA * s2 + lac[2]);
}

// createArc: [centre of the corner circle, start point, end point] and [startDeg, sweepDeg]
function createArc(A: Pt, B: Pt, C: Pt, dA: number, concave: boolean): [Pt[], number[]] | undefined {
  const o = pointOnBisector(A, B, C, dA);
  if (o === undefined) {
    return undefined;
  }
  const d = Math.sqrt(((A.x - o.x) * (A.x - o.x) + (A.y - o.y) * (A.y - o.y)) - dA * dA);
  const p1 = pointOnSegment(A, B, d);
  const p2 = pointOnSegment(A, C, d);
  const dMA = Math.sqrt((A.x - o.x) * (A.x - o.x) + (A.y - o.y) * (A.y - o.y));
  const half = Math.acos(dA / dMA);
  const start = Math.atan2(p1.y - o.y, p1.x - o.x);
  const end = Math.atan2(p2.y - o.y, p2.x - o.x);
  let sweep = end - start;
  if (!concave) {
    sweep = 2 * half;
  }
  let sweepDeg = sweep * 180 / Math.PI;
  const tmp = 2 * half * 180 / Math.PI;
  if (Math.abs(tmp - Math.abs(sweepDeg)) > 1) {
    sweepDeg = -tmp;
  }
  return [[o, p1, p2], [start * 180 / Math.PI, sweepDeg]];
}

// GeometryUtils.createPathWithCircleCorner -> path ops (arc = [cx, cy, r, startDeg, sweepDeg])
export function pathWithCircleCorner(pointList: Pt[], corner: number): PathOp[] {
  const ops: PathOp[] = [];
  if (pointList.length === 0) {
    return ops;
  }
  let first: Pt[] | undefined = undefined;
  const hull = jarvis(pointList);
  for (let i = 0; i < pointList.length; i++) {
    const pi = pointList[i];
    if (corner === 0 || pointList.length < 3) {
      ops.push(PathOp.of(i === 0 ? 'moveTo' : 'lineTo', [pi.x, pi.y]));
      continue;
    }
    const concave = hull.indexOf(pi) < 0;
    const left = i === 0 ? pointList[pointList.length - 1] : pointList[i - 1];
    const right = i === pointList.length - 1 ? pointList[0] : pointList[i + 1];
    const arc = createArc(new Pt(pi.x, pi.y), new Pt(left.x, left.y), new Pt(right.x, right.y), corner, concave);
    const pts = arc !== undefined ? arc[0] : [new Pt(0, 0), new Pt(0, 0), new Pt(0, 0)];
    ops.push(PathOp.of(i === 0 ? 'moveTo' : 'lineTo', [pts[1].x, pts[1].y]));
    if (arc !== undefined) {
      ops.push(PathOp.of('arc', [pts[0].x, pts[0].y, corner, arc[1][0], arc[1][1]]));
    }
    if (i === 0) {
      first = pts;
    }
    if (i === pointList.length - 1 && first !== undefined) {
      ops.push(PathOp.of('lineTo', [first[1].x, first[1].y]));
    }
  }
  ops.push(PathOp.of('close', []));
  return ops;
}

function rectanglePath(w: number, h: number, corner: number): PathOp[] {
  return pathWithCircleCorner([new Pt(0, 0), new Pt(w, 0), new Pt(w, h), new Pt(0, h)], corner);
}

function regularPolygonPath(size: number, vertexCount: number, corner: number): PathOp[] {
  const section = 2 * Math.PI / vertexCount;
  const r = size / 2;
  const pts: Pt[] = [];
  for (let i = 0; i < vertexCount; i++) {
    pts.push(new Pt(size / 2 + r * Math.cos(section * i), size / 2 + r * Math.sin(section * i)));
  }
  return pathWithCircleCorner(pts, corner);
}

// a frame path (circle / rect / heart ...) scaled then translated, as drawable ops
function transformOps(ops: PathOp[], sx: number, sy: number, tx: number, ty: number): PathOp[] {
  return ops.map((o: PathOp) => {
    if (o.op === 'circle') {
      return PathOp.of('ellipse', [o.v[0] * sx + tx, o.v[1] * sy + ty, o.v[2] * sx, o.v[2] * sy]);
    }
    if (o.op === 'ellipse') {
      return PathOp.of('ellipse', [o.v[0] * sx + tx, o.v[1] * sy + ty, o.v[2] * sx, o.v[3] * sy]);
    }
    if (o.op === 'rect') {
      return PathOp.of('rect', [o.v[0] * sx + tx, o.v[1] * sy + ty, o.v[2] * sx + tx, o.v[3] * sy + ty]);
    }
    if (o.op === 'arc') {
      return PathOp.of('arc', [o.v[0] * sx + tx, o.v[1] * sy + ty, o.v[2] * sx, o.v[3], o.v[4]]);
    }
    if (o.op === 'close') {
      return o;
    }
    const v: number[] = [];
    for (let i = 0; i + 1 < o.v.length; i += 2) {
      v.push(o.v[i] * sx + tx, o.v[i + 1] * sy + ty);
    }
    return PathOp.of(o.op, v);
  });
}

function opsBounds(ops: PathOp[]): Rect {
  const p = new PathDef();
  p.ops = ops.map((o: PathOp) => o.op === 'ellipse' ? PathOp.of('rect', [o.v[0] - o.v[2], o.v[1] - o.v[3],
    o.v[0] + o.v[2], o.v[1] + o.v[3]]) : (o.op === 'arc' ? PathOp.of('rect', [o.v[0] - o.v[2], o.v[1] - o.v[2],
    o.v[0] + o.v[2], o.v[1] + o.v[2]]) : o));
  return p.bounds();
}

// FrameImageView.buildRealPath
function buildRealPath(vw: number, vh: number, item: PhotoItem, space: number, corner: number): PathOp[] {
  const src = item.path!;
  const rect = src.bounds();
  const pw = rect.width();
  const ph = rect.height();
  const ns = space * 2;
  let rx: number;
  let ry: number;
  if (item.fitBound) {
    rx = item.pathScaleRatio * (vw * item.pathRatioBound!.width() - 2 * ns) / pw;
    ry = item.pathScaleRatio * (vh * item.pathRatioBound!.height() - 2 * ns) / ph;
  } else {
    const r = Math.min(item.pathScaleRatio * (vh - 2 * ns) / ph, item.pathScaleRatio * (vw - 2 * ns) / pw);
    rx = r;
    ry = r;
  }
  let ops = transformOps(src.ops, rx, ry, 0, 0);
  let bound = opsBounds(ops);
  if (item.cornerMethod === CORNER_METHOD_3_6) {
    ops = regularPolygonPath(Math.min(bound.width(), bound.height()), 6, corner);
    bound = opsBounds(ops);
  } else if (item.cornerMethod === CORNER_METHOD_3_13) {
    ops = rectanglePath(bound.width(), bound.height(), corner);
    bound = opsBounds(ops);
  }
  let x: number;
  let y: number;
  if (item.shrinkMethod === SHRINK_METHOD_3_6 || item.shrinkMethod === SHRINK_METHOD_3_8) {
    x = vw / 2 - bound.width() / 2;
    y = vh / 2 - bound.height() / 2;
  } else {
    if (item.pathAlignParentRight) {
      x = item.pathRatioBound!.right * vw - bound.width() - ns / rx;
      y = item.pathRatioBound!.top * vh + ns / ry;
    } else {
      x = item.pathRatioBound!.left * vw + ns / rx;
      y = item.pathRatioBound!.top * vh + ns / ry;
    }
    if (item.pathInCenterHorizontal) {
      x = vw / 2 - bound.width() / 2;
    }
    if (item.pathInCenterVertical) {
      y = vh / 2 - bound.height() / 2;
    }
  }
  return transformOps(ops, 1, 1, x, y);
}

// FrameImageView.buildRealClearPath
function buildRealClearPath(vw: number, vh: number, item: PhotoItem, corner: number): PathOp[] {
  const src = item.clearPath!;
  const rect = src.bounds();
  let rx: number;
  let ry: number;
  if (item.fitBound) {
    rx = item.clearPathScaleRatio * vw * item.clearPathRatioBound!.width() / rect.width();
    ry = item.clearPathScaleRatio * vh * item.clearPathRatioBound!.height() / rect.height();
  } else {
    const r = Math.min(item.clearPathScaleRatio * vh / rect.height(), item.clearPathScaleRatio * vw / rect.width());
    rx = r;
    ry = r;
  }
  let ops = transformOps(src.ops, rx, ry, 0, 0);
  let bound = opsBounds(ops);
  if (item.cornerMethod === CORNER_METHOD_3_6) {
    ops = regularPolygonPath(Math.min(bound.width(), bound.height()), 6, corner);
    bound = opsBounds(ops);
  } else if (item.cornerMethod === CORNER_METHOD_3_13) {
    ops = rectanglePath(bound.width(), bound.height(), corner);
    bound = opsBounds(ops);
  }
  let x: number;
  let y: number;
  const cb = item.clearPathRatioBound!;
  if (item.shrinkMethod === SHRINK_METHOD_3_6) {
    x = cb.left > 0 ? vw - bound.width() / 2 : -bound.width() / 2;
    y = vh / 2 - bound.height() / 2;
  } else if (item.centerInClearBound) {
    x = cb.left * vw + (vw / 2 - bound.width() / 2);
    y = cb.top * vh + (vh / 2 - bound.height() / 2);
  } else {
    x = cb.left * vw;
    y = cb.top * vh;
    if (item.clearPathInCenterHorizontal) {
      x = vw / 2 - bound.width() / 2;
    }
    if (item.clearPathInCenterVertical) {
      y = vh / 2 - bound.height() / 2;
    }
  }
  return transformOps(ops, 1, 1, x, y);
}

function findCenterPointIndex(item: PhotoItem): number {
  let idx = 0;
  if (item.bound.left === 0 && item.bound.top === 0) {
    let minX = 1;
    item.pointList.forEach((p: Pt, i: number) => {
      if (p.x > 0 && p.x < 1 && p.y > 0 && p.y < 1 && p.x < minX) {
        idx = i;
        minX = p.x;
      }
    });
  } else {
    let maxX = 0;
    item.pointList.forEach((p: Pt, i: number) => {
      if (p.x > 0 && p.x < 1 && p.y > 0 && p.y < 1 && p.x > maxX) {
        idx = i;
        maxX = p.x;
      }
    });
  }
  return idx;
}

export class FrameGeometry {
  path: PathOp[] = [];
  clear: PathOp[] = [];
  background: PathOp[] = [];
  polygon: Pt[] = [];
}

// FrameImageView.setSpace: the frame's clip path, clear path and touch polygon for a frame of vw x vh
export function frameGeometry(vw: number, vh: number, item: PhotoItem, space: number, corner: number): FrameGeometry {
  const g = new FrameGeometry();
  const converted = item.pointList.map((p: Pt) => new Pt(p.x * vw, p.y * vh));
  if (item.clearAreaPoints !== undefined && item.clearAreaPoints.length > 0) {
    g.clear = pathWithCircleCorner(item.clearAreaPoints.map((p: Pt) => new Pt(p.x * vw, p.y * vh)), corner);
  } else if (item.clearPath !== undefined) {
    g.clear = buildRealClearPath(vw, vh, item, corner);
  }
  if (item.path !== undefined) {
    g.path = buildRealPath(vw, vh, item, space, corner);
    // touch polygon = the clip bounds (drawImage fills it from pathRect)
    const b = opsBounds(g.path);
    g.polygon = [new Pt(b.left, b.top), new Pt(b.right, b.top), new Pt(b.right, b.bottom), new Pt(b.left, b.bottom)];
    return g;
  }
  let shrunk: Pt[];
  if (item.shrinkMethod === SHRINK_METHOD_3_3) {
    shrunk = shrink33(converted, findCenterPointIndex(item), space, item.bound);
  } else if (item.shrinkMethod === SHRINK_METHOD_USING_MAP && item.shrinkMap !== undefined) {
    shrunk = shrinkUsingMap(converted, space, item.shrinkMap, item.pointList);
  } else if (item.shrinkMethod === SHRINK_METHOD_COMMON && item.shrinkMap !== undefined) {
    shrunk = commonShrink(converted, space, item.shrinkMap, item.pointList);
  } else {
    shrunk = shrinkPath(converted, item.disableShrink ? 0 : space, item.bound);
  }
  g.polygon = shrunk;
  g.path = pathWithCircleCorner(shrunk, corner);
  if (item.hasBackground) {
    g.background = pathWithCircleCorner(converted, corner);
  }
  return g;
}

export function toPath2D(ops: PathOp[], into?: Path2D): Path2D {
  // the canvas works in pixels; a Path2D is in vp unless told otherwise
  const p = into ?? new Path2D(LengthMetricsUnit.PX);
  ops.forEach((o: PathOp) => {
    switch (o.op) {
      case 'moveTo':
        p.moveTo(o.v[0], o.v[1]);
        break;
      case 'lineTo':
        p.lineTo(o.v[0], o.v[1]);
        break;
      case 'quadTo':
        p.quadraticCurveTo(o.v[0], o.v[1], o.v[2], o.v[3]);
        break;
      case 'cubicTo':
        p.bezierCurveTo(o.v[0], o.v[1], o.v[2], o.v[3], o.v[4], o.v[5]);
        break;
      case 'arc': {
        const s = o.v[3] * Math.PI / 180;
        const e = (o.v[3] + o.v[4]) * Math.PI / 180;
        p.arc(o.v[0], o.v[1], o.v[2], s, e, o.v[4] < 0);
        break;
      }
      case 'ellipse':
        p.moveTo(o.v[0] + o.v[2], o.v[1]);
        p.ellipse(o.v[0], o.v[1], o.v[2], o.v[3], 0, 0, Math.PI * 2);
        p.closePath();
        break;
      case 'rect':
        p.rect(o.v[0], o.v[1], o.v[2] - o.v[0], o.v[3] - o.v[1]);
        break;
      case 'close':
        p.closePath();
        break;
      default:
        break;
    }
  });
  return p;
}

// ------------------------------------------------------------------------------------------- item state

export class FrameItem {
  item: PhotoItem;
  image?: image.PixelMap = undefined;
  imageW: number = 0;
  imageH: number = 0;
  matrix: Affine = new Affine();
  vw: number = 0;
  vh: number = 0;
  space: number = 0;
  corner: number = 0;
  geometry: FrameGeometry = new FrameGeometry();
  userAllowedEmptySpace: boolean = false;
  // MultiTouchHandler
  private saved: Affine = new Affine();
  private mode: number = 0;
  private startX: number = 0;
  private startY: number = 0;
  private midX: number = 0;
  private midY: number = 0;
  private oldDist: number = 1;
  private rot0: number = 0;

  constructor(item: PhotoItem) {
    this.item = item;
  }

  setImage(pm: image.PixelMap | undefined): void {
    this.image = pm;
    if (pm !== undefined) {
      const s = pm.getImageInfoSync().size;
      this.imageW = s.width;
      this.imageH = s.height;
    }
    this.resetMatrix();
  }

  // createMatrixToDrawImageInCenterView (cover)
  resetMatrix(): void {
    const m = new Affine();
    if (this.image !== undefined && this.vw > 0 && this.vh > 0) {
      const ratio = Math.max(this.vw / this.imageW, this.vh / this.imageH);
      m.postTranslate((this.vw - this.imageW) / 2, (this.vh - this.imageH) / 2);
      m.postScale(ratio, ratio, this.vw / 2, this.vh / 2);
    }
    this.matrix = m;
  }

  init(vw: number, vh: number, space: number, corner: number): void {
    this.vw = vw;
    this.vh = vh;
    this.resetMatrix();
    this.setSpace(space, corner);
  }

  setSpace(space: number, corner: number): void {
    this.space = space;
    this.corner = corner;
    this.geometry = frameGeometry(this.vw, this.vh, this.item, space, corner);
  }

  // updateFrame: the frame changed size (aspect ratio, walls)
  updateFrame(vw: number, vh: number): void {
    const oldW = this.vw;
    const oldH = this.vh;
    this.matrix.postTranslate((vw - oldW) * 0.5, (vh - oldH) * 0.5);
    if (oldW > 0 && oldH > 0 && Math.abs(vw / oldW - vh / oldH) < 0.00001) {
      const s = (vw / oldW + vh / oldH) / 2;
      this.matrix.postScale(s, s, vw / 2, vh / 2);
    } else if (this.image !== undefined) {
      const empty = this.hasEmptySpace(vw, vh);
      if (!empty) {
        this.userAllowedEmptySpace = false;
      }
      if (empty && !this.userAllowedEmptySpace) {
        this.snapToBorders(vw, vh);
      }
    }
    this.vw = vw;
    this.vh = vh;
    this.setSpace(this.space, this.corner);
  }

  imageRect(): Rect {
    return this.matrix.mapRect(Rect.of(0, 0, this.imageW, this.imageH));
  }

  hasEmptySpace(vw: number = this.vw, vh: number = this.vh): boolean {
    if (this.image === undefined || vw <= 0 || vh <= 0) {
      return false;
    }
    const r = this.imageRect();
    const s = this.space;
    return r.left > s || r.top > s || r.right < vw - s || r.bottom < vh - s;
  }

  snapToBorders(vw: number = this.vw, vh: number = this.vh): void {
    if (this.image === undefined || vw <= 0 || vh <= 0) {
      return;
    }
    const s = this.space;
    let r = this.imageRect();
    let dx = 0;
    let dy = 0;
    const lg = r.left - s;
    const rg = (vw - s) - r.right;
    const tg = r.top - s;
    const bg = (vh - s) - r.bottom;
    if ((lg > 0) !== (rg > 0)) {
      dx = lg > 0 ? -lg : rg;
    }
    if ((tg > 0) !== (bg > 0)) {
      dy = tg > 0 ? -tg : bg;
    }
    if (dx !== 0 || dy !== 0) {
      this.matrix.postTranslate(dx, dy);
      r = this.imageRect();
    }
    const cx = vw * 0.5;
    const cy = vh * 0.5;
    let needed = 1;
    if (r.left > s && cx - r.left > 0) {
      needed = Math.max(needed, (cx - s) / (cx - r.left));
    }
    if (r.top > s && cy - r.top > 0) {
      needed = Math.max(needed, (cy - s) / (cy - r.top));
    }
    if (r.right < vw - s && r.right - cx > 0) {
      needed = Math.max(needed, (cx - s) / (r.right - cx));
    }
    if (r.bottom < vh - s && r.bottom - cy > 0) {
      needed = Math.max(needed, (cy - s) / (r.bottom - cy));
    }
    const sc = Math.min(needed, 4);
    if (sc > 1.0005) {
      this.matrix.postScale(sc, sc, cx, cy);
      r = this.imageRect();
    }
    let cdx = 0;
    let cdy = 0;
    if (r.left > s) {
      cdx = s - r.left;
    }
    if (r.top > s) {
      cdy = s - r.top;
    }
    if (r.right < vw - s) {
      cdx = (vw - s) - r.right;
    }
    if (r.bottom < vh - s) {
      cdy = (vh - s) - r.bottom;
    }
    if (cdx !== 0 || cdy !== 0) {
      this.matrix.postTranslate(cdx, cdy);
    }
  }

  contains(x: number, y: number): boolean {
    return polygonContains(this.geometry.polygon, new Pt(x, y));
  }

  // MultiTouchHandler.touch, in frame coordinates
  touchDown(x: number, y: number): void {
    this.saved = this.matrix.copy();
    this.startX = x;
    this.startY = y;
    this.mode = 1;
  }

  pointerDown(x0: number, y0: number, x1: number, y1: number): void {
    this.oldDist = Math.hypot(x0 - x1, y0 - y1);
    if (this.oldDist > 10) {
      this.saved = this.matrix.copy();
      this.midX = (x0 + x1) / 2;
      this.midY = (y0 + y1) / 2;
      this.mode = 2;
    }
    this.rot0 = Math.atan2(y0 - y1, x0 - x1) * 180 / Math.PI;
  }

  move(xs: number[], ys: number[], rotation: boolean): void {
    if (this.mode === 1 && xs.length >= 1) {
      this.matrix = this.saved.copy();
      this.matrix.postTranslate(xs[0] - this.startX, ys[0] - this.startY);
    } else if (this.mode === 2 && xs.length >= 2) {
      const nd = Math.hypot(xs[0] - xs[1], ys[0] - ys[1]);
      if (nd > 10) {
        this.matrix = this.saved.copy();
        const sc = nd / this.oldDist;
        this.matrix.postScale(sc, sc, this.midX, this.midY);
      }
      if (rotation) {
        const nr = Math.atan2(ys[0] - ys[1], xs[0] - xs[1]) * 180 / Math.PI;
        this.midX = (xs[0] + xs[1]) / 2;
        this.midY = (ys[0] + ys[1]) / 2;
        this.matrix.postRotate(nr - this.rot0, this.midX, this.midY);
      }
    }
  }

  pointerUp(): void {
    this.mode = 0;
  }

  up(snap: boolean): void {
    this.mode = 0;
    if (snap) {
      this.snapToBorders();
    }
    this.userAllowedEmptySpace = this.hasEmptySpace();
  }
}

export function toDrawingPath(ops: PathOp[], into?: drawing.Path): drawing.Path {
  const p = into ?? new drawing.Path();
  ops.forEach((o: PathOp) => {
    switch (o.op) {
      case 'moveTo':
        p.moveTo(o.v[0], o.v[1]);
        break;
      case 'lineTo':
        p.lineTo(o.v[0], o.v[1]);
        break;
      case 'quadTo':
        p.quadTo(o.v[0], o.v[1], o.v[2], o.v[3]);
        break;
      case 'cubicTo':
        p.cubicTo(o.v[0], o.v[1], o.v[2], o.v[3], o.v[4], o.v[5]);
        break;
      case 'arc':
        p.arcTo(o.v[0] - o.v[2], o.v[1] - o.v[2], o.v[0] + o.v[2], o.v[1] + o.v[2], o.v[3], o.v[4]);
        break;
      case 'ellipse':
        p.addOval({ left: o.v[0] - o.v[2], top: o.v[1] - o.v[3], right: o.v[0] + o.v[2], bottom: o.v[1] + o.v[3] },
          0, drawing.PathDirection.CLOCKWISE);
        break;
      case 'rect':
        p.addRect({ left: o.v[0], top: o.v[1], right: o.v[2], bottom: o.v[3] }, drawing.PathDirection.CLOCKWISE);
        break;
      case 'close':
        p.close();
        break;
      default:
        break;
    }
  });
  return p;
}

function argbColor(c: number): common2D.Color {
  return { alpha: (c >>> 24) & 0xff, red: (c >>> 16) & 0xff, green: (c >>> 8) & 0xff, blue: c & 0xff };
}

// FramePhotoLayout.createImage + FrameImageView.drawOutputImage: the collage at outputScaleRatio
export async function renderCollage(frames: FrameItem[], lefts: number[], tops: number[], viewW: number,
  viewH: number, scale: number, background: number): Promise<image.PixelMap> {
  const w = Math.max(1, Math.trunc(scale * viewW));
  const h = Math.max(1, Math.trunc(scale * viewH));
  const out = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
    size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true,
    alphaType: image.AlphaType.PREMUL
  });
  const canvas = new drawing.Canvas(out);
  canvas.drawColor(argbColor(background), drawing.BlendMode.SRC);
  const sampling = new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR);
  frames.forEach((f: FrameItem, i: number) => {
    if (f.image === undefined) {
      return;
    }
    const left = Math.trunc(lefts[i] * scale);
    const top = Math.trunc(tops[i] * scale);
    const fw = Math.trunc(f.vw * scale);
    const fh = Math.trunc(f.vh * scale);
    const g = frameGeometry(f.vw * scale, f.vh * scale, f.item, f.space * scale, f.corner * scale);
    canvas.save();
    canvas.translate(left, top);
    canvas.clipRect({ left: 0, top: 0, right: fw, bottom: fh }, drawing.ClipOp.INTERSECT, true);
    if (g.background.length > 0) {
      const brush = new drawing.Brush();
      brush.setAntiAlias(true);
      brush.setColor(argbColor(background));
      canvas.attachBrush(brush);
      canvas.drawPath(toDrawingPath(g.background));
      canvas.detachBrush();
    }
    const clip = toDrawingPath(g.path);
    if (g.clear.length > 0) {
      toDrawingPath(g.clear, clip);
      clip.setFillType(drawing.PathFillType.EVEN_ODD);
    }
    canvas.clipPath(clip, drawing.ClipOp.INTERSECT, true);
    const m = f.matrix;
    const mx = new drawing.Matrix();
    mx.setMatrix([m.a * scale, m.c * scale, m.e * scale, m.b * scale, m.d * scale, m.f * scale, 0, 0, 1]);
    canvas.concatMatrix(mx);
    canvas.drawImage(f.image, 0, 0, sampling);
    canvas.restore();
  });
  return out;
}

// draws one frame at (left, top) scaled by `scale` (1 on screen, outputScaleRatio for the output)
export function drawFrame(ctx: CanvasRenderer, f: FrameItem, left: number, top: number, scale: number,
  background: string): void {
  const g = scale === 1 ? f.geometry : frameGeometry(f.vw * scale, f.vh * scale, f.item, f.space * scale,
    f.corner * scale);
  ctx.save();
  ctx.translate(left, top);
  ctx.beginPath();
  ctx.rect(0, 0, f.vw * scale, f.vh * scale);
  ctx.clip();
  if (g.background.length > 0) {
    ctx.fillStyle = background;
    ctx.fill(toPath2D(g.background));
  }
  const clip = toPath2D(g.path);
  if (g.clear.length > 0) {
    toPath2D(g.clear, clip);
    ctx.clip(clip, 'evenodd');
  } else {
    ctx.clip(clip);
  }
  if (f.image !== undefined) {
    const m = f.matrix;
    ctx.transform(m.a * scale, m.b * scale, m.c * scale, m.d * scale, m.e * scale, m.f * scale);
    ctx.drawImage(f.image, 0, 0, f.imageW, f.imageH);
  }
  ctx.restore();
}
