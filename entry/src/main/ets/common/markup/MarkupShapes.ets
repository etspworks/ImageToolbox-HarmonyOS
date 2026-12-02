// Port of feature/markup-layers data/utils/ShapeLayerRenderer: the shape path of each ShapeMode, its placement
// (bounds + stroke padding + content inset) and ShapeLayerRenderData. Paths are point lists (curves sampled finely)
// drawn with a CanvasRenderingContext2D in px.
import {
  LayerType, ShapeMode, shadowPadding, SK_ARROW, SK_DOUBLE_ARROW, SK_DOUBLE_LINE_ARROW, SK_LINE, SK_LINE_ARROW,
  SK_OUTLINED_OVAL, SK_OUTLINED_TRIANGLE, SK_OVAL, SK_TRIANGLE
} from './MarkupModel';

export class SubPath {
  pts: number[] = [];
  closed: boolean = false;

  move(x: number, y: number): void {
    this.pts.push(x, y);
  }
}

export class ShapeRenderData {
  width: number = 1;
  height: number = 1;
  contentLeft: number = 0;
  contentTop: number = 0;
  contentWidth: number = 1;
  contentHeight: number = 1;
  shapeWidth: number = 1;
  shapeHeight: number = 1;
  shapeTranslateX: number = 0;
  shapeTranslateY: number = 0;
}

function rad(d: number): number {
  return d * Math.PI / 180;
}

function rotatePts(pts: number[], deg: number, cx: number, cy: number): void {
  if (deg === 0) {
    return;
  }
  const c = Math.cos(rad(deg));
  const s = Math.sin(rad(deg));
  for (let i = 0; i < pts.length; i += 2) {
    const x = pts[i] - cx;
    const y = pts[i + 1] - cy;
    pts[i] = cx + x * c - y * s;
    pts[i + 1] = cy + x * s + y * c;
  }
}

function roundRect(l: number, t: number, r: number, b: number, rotation: number, cornerRadius: number): SubPath {
  const w = r - l;
  const h = b - t;
  const rr = Math.min(w, h) * Math.max(0, Math.min(0.5, cornerRadius));
  const p = new SubPath();
  p.closed = true;
  if (rr <= 0) {
    p.pts.push(l, t, r, t, r, b, l, b);
  } else {
    const n = 16;
    const corner = (cx: number, cy: number, start: number): void => {
      for (let i = 0; i <= n; i++) {
        const a = rad(start + 90 * i / n);
        p.pts.push(cx + rr * Math.cos(a), cy + rr * Math.sin(a));
      }
    };
    corner(r - rr, t + rr, -90);
    corner(r - rr, b - rr, 0);
    corner(l + rr, b - rr, 90);
    corner(l + rr, t + rr, 180);
  }
  rotatePts(p.pts, rotation, (l + r) / 2, (t + b) / 2);
  return p;
}

function oval(l: number, t: number, r: number, b: number): SubPath {
  const p = new SubPath();
  p.closed = true;
  const cx = (l + r) / 2;
  const cy = (t + b) / 2;
  const rx = (r - l) / 2;
  const ry = (b - t) / 2;
  const n = 120;
  for (let i = 0; i < n; i++) {
    const a = 2 * Math.PI * i / n;
    p.pts.push(cx + rx * Math.cos(a), cy + ry * Math.sin(a));
  }
  return p;
}

function polygon(l: number, t: number, r: number, b: number, vertices: number, rotation: number,
  regular: boolean): SubPath {
  const cx = (l + r) / 2;
  const cy = (t + b) / 2;
  const w = r - l;
  const h = b - t;
  const n = Math.max(3, vertices);
  const p = new SubPath();
  p.closed = true;
  for (let i = 0; i < n; i++) {
    const a = rad(rotation - 90 + i * (360 / n));
    if (regular) {
      const radius = Math.min(w, h) / 2;
      p.pts.push(cx + radius * Math.cos(a), cy + radius * Math.sin(a));
    } else {
      p.pts.push(cx + w / 2 * Math.cos(a), cy + h / 2 * Math.sin(a));
    }
  }
  return p;
}

function star(l: number, t: number, r: number, b: number, vertices: number, rotation: number, inner: number,
  regular: boolean): SubPath {
  const n = Math.max(3, vertices);
  const cx = (l + r) / 2;
  const cy = (t + b) / 2;
  const w = r - l;
  const h = b - t;
  const ir = Math.max(0, Math.min(1, inner));
  const p = new SubPath();
  p.closed = true;
  const step = 360 / (n * 2);
  for (let i = 0; i < n * 2; i++) {
    const a = rad(rotation - 90 + i * step);
    if (regular) {
      const outerR = Math.min(w, h) / 2;
      const radius = i % 2 === 0 ? outerR : outerR * ir;
      p.pts.push(cx + radius * Math.cos(a), cy + radius * Math.sin(a));
    } else {
      const rx = i % 2 === 0 ? w / 2 : w / 2 * ir;
      const ry = i % 2 === 0 ? h / 2 : h / 2 * ir;
      p.pts.push(cx + rx * Math.cos(a), cy + ry * Math.sin(a));
    }
  }
  return p;
}

function arrowHead(out: SubPath[], tx: number, ty: number, dir: number, len: number, angle: number): void {
  const a = new SubPath();
  a.pts.push(tx, ty, tx + Math.cos(rad(dir + angle)) * len, ty + Math.sin(rad(dir + angle)) * len);
  const b = new SubPath();
  b.pts.push(tx, ty, tx + Math.cos(rad(dir - angle)) * len, ty + Math.sin(rad(dir - angle)) * len);
  out.push(a, b);
}

function lineArrow(l: number, t: number, r: number, b: number, start: boolean, end: boolean, sizeScale: number,
  angle: number): SubPath[] {
  const cy = (t + b) / 2;
  const length = r - l;
  const head = Math.max(1, Math.min(length / (start && end ? 3 : 2), Math.max(b - t, 1) * Math.max(0.5, sizeScale)));
  const out: SubPath[] = [];
  const line = new SubPath();
  line.pts.push(l, cy, r, cy);
  out.push(line);
  if (end) {
    arrowHead(out, r, cy, 0, head, angle);
  }
  if (start) {
    arrowHead(out, l, cy, 180, head, angle);
  }
  return out;
}

function filledArrow(l: number, t: number, r: number, b: number, double: boolean, sizeScale: number,
  angle: number): SubPath {
  const w = r - l;
  const h = b - t;
  const cy = (t + b) / 2;
  const ar = rad(Math.max(100, Math.min(175, angle)));
  const ns = (Math.max(0.5, Math.min(8, sizeScale)) - 0.5) / 7.5;
  const head = w * (0.22 + ns * 0.28);
  const back = Math.abs(Math.cos(ar)) * head;
  const tipH = Math.min(h / 2, Math.abs(Math.sin(ar)) * head);
  const shaft = Math.max(h * 0.12, Math.min(h * 0.24, tipH * 0.55));
  const p = new SubPath();
  p.closed = true;
  if (double) {
    const off = Math.min(back, w / 2.5);
    const lb = l + off;
    const rb = r - off;
    p.pts.push(l, cy, lb, cy - tipH, lb, cy - shaft, rb, cy - shaft, rb, cy - tipH, r, cy, rb, cy + tipH, rb,
      cy + shaft, lb, cy + shaft, lb, cy + tipH);
  } else {
    const off = Math.min(back, w * 0.6);
    const bx = r - off;
    p.pts.push(l, cy - shaft, bx, cy - shaft, bx, cy - tipH, r, cy, bx, cy + tipH, bx, cy + shaft, l, cy + shaft);
  }
  return p;
}

// buildShapePath
export function buildShapePath(type: LayerType, width: number, height: number): SubPath[] {
  const mode = type.shapeMode;
  const inset = mode.usesStrokeWidth() ? type.strokeWidth / 2 + 1 : 1;
  const l = Math.min(inset, width / 2);
  const t = Math.min(inset, height / 2);
  const r = Math.max(l + 1, width - inset);
  const b = Math.max(t + 1, height - inset);
  const k = mode.kind;
  if (mode.isRect()) {
    return [roundRect(l, t, r, b, mode.rotationDegrees, mode.cornerRadius)];
  }
  if (k === SK_OVAL || k === SK_OUTLINED_OVAL) {
    return [oval(l, t, r, b)];
  }
  if (k === SK_TRIANGLE || k === SK_OUTLINED_TRIANGLE) {
    const p = new SubPath();
    p.closed = true;
    p.pts.push((l + r) / 2, t, r, b, l, b);
    return [p];
  }
  if (mode.isPolygon()) {
    return [polygon(l, t, r, b, mode.vertices, mode.rotationDegrees, mode.isRegular)];
  }
  if (mode.isStar()) {
    return [star(l, t, r, b, mode.vertices, mode.rotationDegrees, mode.innerRadiusRatio, mode.isRegular)];
  }
  if (k === SK_ARROW || k === SK_DOUBLE_ARROW) {
    return [filledArrow(l, t, r, b, k === SK_DOUBLE_ARROW, mode.sizeScale, mode.angle)];
  }
  // Line, LineArrow, DoubleLineArrow
  return lineArrow(l, t, r, b, k === SK_DOUBLE_LINE_ARROW, k === SK_LINE_ARROW || k === SK_DOUBLE_LINE_ARROW,
    k === SK_LINE ? 3 : mode.sizeScale, k === SK_LINE ? 150 : mode.angle);
}

class Placement {
  contentWidth: number = 1;
  contentHeight: number = 1;
  tx: number = 0;
  ty: number = 0;
}

function placement(type: LayerType, w: number, h: number, insetPx: number): Placement {
  const paths = buildShapePath(type, w, h);
  let minX = Number.MAX_VALUE;
  let minY = Number.MAX_VALUE;
  let maxX = -Number.MAX_VALUE;
  let maxY = -Number.MAX_VALUE;
  paths.forEach((p: SubPath) => {
    for (let i = 0; i < p.pts.length; i += 2) {
      minX = Math.min(minX, p.pts[i]);
      maxX = Math.max(maxX, p.pts[i]);
      minY = Math.min(minY, p.pts[i + 1]);
      maxY = Math.max(maxY, p.pts[i + 1]);
    }
  });
  const pad = type.shapeMode.usesStrokeWidth() ? Math.max(1, type.strokeWidth) / 2 + 1 : 1;
  const res = new Placement();
  res.contentWidth = Math.max(1, maxX - minX + pad * 2 + insetPx * 2);
  res.contentHeight = Math.max(1, maxY - minY + pad * 2 + insetPx * 2);
  res.tx = -(minX - pad) + insetPx;
  res.ty = -(minY - pad) + insetPx;
  return res;
}

// resolveShapeLayerRenderData
export function resolveShapeRenderData(type: LayerType, referenceSize: number, contentW: number, contentH: number,
  maxWidth: number, maxHeight: number, insetPx: number): ShapeRenderData {
  const sp = shadowPadding(type.shadow);
  const hPad = sp[0] + sp[2];
  const vPad = sp[1] + sp[3];
  const desiredW = Math.max(1, referenceSize * type.widthRatio);
  const desiredH = Math.max(1, referenceSize * type.heightRatio);
  const constrained = contentW > 0 && contentH > 0;
  const availW = constrained ? Math.max(1, contentW - hPad) :
    (isFinite(maxWidth) ? Math.max(1, maxWidth - hPad) : Number.POSITIVE_INFINITY);
  const availH = constrained ? Math.max(1, contentH - vPad) :
    (isFinite(maxHeight) ? Math.max(1, maxHeight - vPad) : Number.POSITIVE_INFINITY);
  const desired = placement(type, desiredW, desiredH, insetPx);
  const fit = Math.max(0.01, Math.min(1, Math.min(availW / desired.contentWidth, availH / desired.contentHeight)));
  const sw = desiredW * fit;
  const sh = desiredH * fit;
  const pl = fit === 1 ? desired : placement(type, sw, sh, insetPx);
  const cw = constrained ? Math.max(1, contentW - hPad) : pl.contentWidth;
  const ch = constrained ? Math.max(1, contentH - vPad) : pl.contentHeight;
  const extraL = Math.max(0, (cw - pl.contentWidth) / 2);
  const extraT = Math.max(0, (ch - pl.contentHeight) / 2);
  const d = new ShapeRenderData();
  d.width = constrained ? Math.max(hPad + 1, contentW) : pl.contentWidth + hPad;
  d.height = constrained ? Math.max(vPad + 1, contentH) : pl.contentHeight + vPad;
  d.contentLeft = sp[0];
  d.contentTop = sp[1];
  d.contentWidth = cw;
  d.contentHeight = ch;
  d.shapeWidth = sw;
  d.shapeHeight = sh;
  d.shapeTranslateX = pl.tx + extraL;
  d.shapeTranslateY = pl.ty + extraT;
  return d;
}

function argbCss(c: number): string {
  const a = ((c >>> 24) & 0xFF) / 255;
  return `rgba(${(c >>> 16) & 0xFF},${(c >>> 8) & 0xFF},${c & 0xFF},${a})`;
}

function tracePaths(ctx: CanvasRenderingContext2D, paths: SubPath[], dx: number, dy: number): void {
  ctx.beginPath();
  paths.forEach((p: SubPath) => {
    for (let i = 0; i < p.pts.length; i += 2) {
      if (i === 0) {
        ctx.moveTo(p.pts[i] + dx, p.pts[i + 1] + dy);
      } else {
        ctx.lineTo(p.pts[i] + dx, p.pts[i + 1] + dy);
      }
    }
    if (p.closed) {
      ctx.closePath();
    }
  });
}

// drawShapeLayer + the drop shadow (the source blurs a rendered copy; the canvas shadow does the same)
export function drawShapeLayer(ctx: CanvasRenderingContext2D, type: LayerType, d: ShapeRenderData): void {
  ctx.clearRect(0, 0, d.width + 2, d.height + 2);
  const paths = buildShapePath(type, d.shapeWidth, d.shapeHeight);
  const dx = d.contentLeft + d.shapeTranslateX;
  const dy = d.contentTop + d.shapeTranslateY;
  const mode: ShapeMode = type.shapeMode;
  const s = type.shadow;
  const withShadow = (): void => {
    if (s !== null) {
      ctx.shadowColor = argbCss(s.color);
      ctx.shadowBlur = s.blurRadius;
      ctx.shadowOffsetX = s.offsetX;
      ctx.shadowOffsetY = s.offsetY;
    }
  };
  const noShadow = (): void => {
    ctx.shadowColor = 'rgba(0,0,0,0)';
    ctx.shadowBlur = 0;
    ctx.shadowOffsetX = 0;
    ctx.shadowOffsetY = 0;
  };
  ctx.lineJoin = 'round';
  ctx.lineCap = 'round';
  if (mode.isFilled()) {
    withShadow();
    tracePaths(ctx, paths, dx, dy);
    ctx.fillStyle = argbCss(type.color);
    ctx.fill();
    noShadow();
    return;
  }
  withShadow();
  const fill = mode.isOutlined() ? mode.fillColor : null;
  if (fill !== null) {
    tracePaths(ctx, paths, dx, dy);
    ctx.fillStyle = argbCss(fill);
    ctx.fill();
    noShadow();
  }
  tracePaths(ctx, paths, dx, dy);
  ctx.strokeStyle = argbCss(type.color);
  ctx.lineWidth = Math.max(1, type.strokeWidth);
  ctx.stroke();
  noShadow();
}
