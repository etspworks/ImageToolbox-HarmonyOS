// QrCode / renderAsQr (core/ui widget/other/QrPainter.kt, qrose QrCodePainter): the module matrix of QrEncoder
// drawn with the chosen pixel / frame / ball shapes, colours and logo; the other barcode types come from ScanKit's
// generateBarcode (the source uses ZXing's MultiFormatWriter for them).
import { image } from '@kit.ImageKit';
import { LengthMetricsUnit } from '@kit.ArkUI';
import { generateBarcode, scanCore } from '@kit.ScanKit';
import { encodeQr, ECC_H, ECC_L, ECC_M, ECC_Q, QrMatrix } from './QrEncoder';
import { iconShapeEntries, IconShapeDef, scaledCommands } from './IconShapes';

// PixelShape.entries: Random, Square, RoundSquare, Circle, Vertical, Horizontal + IconShape.entriesNoRandom
export const PX_RANDOM = -1;
export const PX_SQUARE = 0;
export const PX_ROUND_SQUARE = 1;
export const PX_CIRCLE = 2;
export const PX_VERTICAL = 3;
export const PX_HORIZONTAL = 4;
export const SHAPED = 100; // + IconShape index

export const BALL_SQUARE = 0;
export const BALL_CIRCLE = 1;

// QrCodeParams.ErrorCorrectionLevel / MaskPattern (Auto = -1)
export const QR_ECC_AUTO = -1;

export class FrameShape {
  percent: number;
  isCut: boolean;

  constructor(percent: number, isCut: boolean = false) {
    this.percent = percent;
    this.isCut = isCut;
  }
}

// FrameShape.entries
export const FRAME_SHAPES: FrameShape[] = [
  new FrameShape(0), new FrameShape(0.25), new FrameShape(0.5), new FrameShape(0.05), new FrameShape(0.10),
  new FrameShape(0.15), new FrameShape(0.20), new FrameShape(0.30), new FrameShape(0.35), new FrameShape(0.40),
  new FrameShape(0.45), new FrameShape(0.05, true), new FrameShape(0.10, true), new FrameShape(0.15, true),
  new FrameShape(0.20, true), new FrameShape(0.25, true), new FrameShape(0.30, true), new FrameShape(0.35, true)
];

// IconShape indices (IconShapes.ets order) of BallShape.entries' Shaped items: Squircle, CutCorner 25/35/50,
// RoundedCorner 15/25/35/45, Clover .. Map, then the MaterialShapes Slanted .. PixelCircle
export const BALL_SHAPED: number[] = [0, 5, 6, 7, 1, 2, 3, 4, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22,
  23, 26, 27, 29, 30, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 45, 46, 47, 48, 49];

// IconShape.entriesNoRandom count (every IconShapes entry but the last, Random)
export function iconShapeCount(): number {
  return iconShapeEntries().length - 1;
}

export class QrParams {
  fg: string = '';
  bg: string = '';
  logo: string = '';
  logoPadding: number = 0.25;
  logoSize: number = 0.2;
  logoCorners: number = 0;
  pixelShape: number = PX_SQUARE;
  frame: number = 0; // FRAME_SHAPES index
  // FrameShape.Corners.sides: TopLeft, TopRight, BottomRight, BottomLeft
  sides: boolean[] = [true, true, true, true];
  ballShape: number = BALL_SQUARE;
  ecc: number = QR_ECC_AUTO;
  mask: number = -1;

  copy(): QrParams {
    const p = new QrParams();
    p.fg = this.fg;
    p.bg = this.bg;
    p.logo = this.logo;
    p.logoPadding = this.logoPadding;
    p.logoSize = this.logoSize;
    p.logoCorners = this.logoCorners;
    p.pixelShape = this.pixelShape;
    p.frame = this.frame;
    p.sides = this.sides.slice();
    p.ballShape = this.ballShape;
    p.ecc = this.ecc;
    p.mask = this.mask;
    return p;
  }
}

// BarcodeType.entries (name, ScanKit type, isSquare)
export class BarcodeType {
  name: string;
  scanType: scanCore.ScanType;
  isSquare: boolean;

  constructor(name: string, scanType: scanCore.ScanType, isSquare: boolean) {
    this.name = name;
    this.scanType = scanType;
    this.isSquare = isSquare;
  }
}

export const BARCODE_TYPES: BarcodeType[] = [
  new BarcodeType('QR_CODE', scanCore.ScanType.QR_CODE, true),
  new BarcodeType('AZTEC', scanCore.ScanType.AZTEC_CODE, true),
  new BarcodeType('CODABAR', scanCore.ScanType.CODABAR_CODE, false),
  new BarcodeType('CODE_39', scanCore.ScanType.CODE39_CODE, false),
  new BarcodeType('CODE_93', scanCore.ScanType.CODE93_CODE, false),
  new BarcodeType('CODE_128', scanCore.ScanType.CODE128_CODE, false),
  new BarcodeType('DATA_MATRIX', scanCore.ScanType.DATAMATRIX_CODE, true),
  new BarcodeType('EAN_8', scanCore.ScanType.EAN8_CODE, false),
  new BarcodeType('EAN_13', scanCore.ScanType.EAN13_CODE, false),
  new BarcodeType('ITF', scanCore.ScanType.ITF14_CODE, false),
  new BarcodeType('PDF_417', scanCore.ScanType.PDF417_CODE, false),
  new BarcodeType('UPC_A', scanCore.ScanType.UPC_A_CODE, false),
  new BarcodeType('UPC_E', scanCore.ScanType.UPC_E_CODE, false)
];

function rgba(c: number): string {
  return `rgba(${(c >>> 16) & 0xFF},${(c >>> 8) & 0xFF},${c & 0xFF},${((c >>> 24) & 0xFF) / 255})`;
}

// svgNumber: at most 3 decimals, no trailing zeros
function num(v: number): string {
  const s = (Math.round(v * 1000) / 1000).toString();
  return s === '-0' ? '0' : s;
}

// a rounded / cut rectangle (per-corner radius [tl, tr, br, bl]) as SVG path commands, clockwise
export function rectD(x: number, y: number, w: number, h: number, r: number[], cut: boolean): string {
  const tl = r[0];
  const tr = r[1];
  const br = r[2];
  const bl = r[3];
  const corner = (rad: number, ex: number, ey: number): string => rad <= 0 ? '' :
    (cut ? `L${num(ex)} ${num(ey)}` : `A${num(rad)} ${num(rad)} 0 0 1 ${num(ex)} ${num(ey)}`);
  return `M${num(x + tl)} ${num(y)}L${num(x + w - tr)} ${num(y)}` + corner(tr, x + w, y + tr) +
    `L${num(x + w)} ${num(y + h - br)}` + corner(br, x + w - br, y + h) +
    `L${num(x + bl)} ${num(y + h)}` + corner(bl, x, y + h - bl) +
    `L${num(x)} ${num(y + tl)}` + corner(tl, x + tl, y) + 'Z';
}

function circleD(cx: number, cy: number, r: number): string {
  return `M${num(cx - r)} ${num(cy)}A${num(r)} ${num(r)} 0 1 1 ${num(cx + r)} ${num(cy)}` +
    `A${num(r)} ${num(r)} 0 1 1 ${num(cx - r)} ${num(cy)}Z`;
}

function shapePath(shape: IconShapeDef, x: number, y: number, s: number): Path2D {
  const p = new Path2D();
  const m = new Matrix2D();
  m.translateX = x;
  m.translateY = y;
  p.addPath(new Path2D(scaledCommands(shape, s, s)), m);
  return p;
}

// QrErrorCorrectionLevel.Auto: low without a logo, higher the bigger the logo
function eccFor(params: QrParams): number {
  if (params.ecc >= 0) {
    return params.ecc;
  }
  if (params.logo.length === 0) {
    return ECC_L;
  }
  return params.logoSize <= 0.1 ? ECC_M : (params.logoSize <= 0.2 ? ECC_Q : ECC_H);
}

// eye 0 top-left (as drawn), eye 1 bottom-left (rotated -90), eye 2 top-right (rotated +90)
function finderOrigins(n: number): number[][] {
  return [[0, 0], [0, n - 7], [n - 7, 0]];
}

function eyeAngle(index: number): number {
  return index === 1 ? -90 : (index === 2 ? 90 : 0);
}

// corner flags [topLeft, topRight, bottomRight, bottomLeft] after rotating the eye
function eyeSides(sides: boolean[], index: number): boolean[] {
  const out: boolean[] = [];
  for (let i = 0; i < 4; i++) {
    if (index === 2) {
      out.push(sides[(i + 3) % 4]);
    } else if (index === 1) {
      out.push(sides[(i + 1) % 4]);
    } else {
      out.push(sides[i]);
    }
  }
  return out;
}

function inFinder(x: number, y: number, n: number): boolean {
  return (x < 7 && y < 7) || (x >= n - 7 && y < 7) || (x < 7 && y >= n - 7);
}

// an icon-shaped module / ball: IconShapes index at module (x, y), side s, turned by angle degrees
class ShapedItem {
  shape: number;
  x: number;
  y: number;
  s: number;
  angle: number;

  constructor(shape: number, x: number, y: number, s: number, angle: number) {
    this.shape = shape;
    this.x = x;
    this.y = y;
    this.s = s;
    this.angle = angle;
  }
}

// the QR code in module units (n x n, no quiet zone): `pixels` (non-zero) and `frames` (even-odd) are SVG path
// commands, `shaped` the icon-shaped modules / balls drawn one by one
class QrGeometry {
  n: number = 0;
  pixels: string = '';
  frames: string = '';
  shaped: ShapedItem[] = [];
}

// clear: side of the logo area (logo + padding) as a fraction of the code, 0 = no logo
function qrGeometry(content: string, params: QrParams, clear: number): QrGeometry {
  const qr: QrMatrix = encodeQr(content, eccFor(params), params.mask);
  const n = qr.size;
  const g = new QrGeometry();
  g.n = n;
  // logo area (QrLogoPadding.Natural): modules under the logo and its padding stay empty
  const c0 = n * (1 - clear) / 2;
  const c1 = n * (1 + clear) / 2;
  const cleared = (x: number, y: number): boolean => clear > 0 && x + 1 > c0 && x < c1 && y + 1 > c0 && y < c1;
  const dark = (x: number, y: number): boolean => x >= 0 && y >= 0 && x < n && y < n && qr.isDark(x, y) &&
    !inFinder(x, y, n) && !cleared(x, y);
  const shapeCount = iconShapeCount();
  const parts: string[] = [];
  for (let y = 0; y < n; y++) {
    for (let x = 0; x < n; x++) {
      if (!dark(x, y)) {
        continue;
      }
      const s = params.pixelShape;
      if (s === PX_SQUARE) {
        parts.push(`M${x} ${y}h1v1h-1Z`);
      } else if (s === PX_CIRCLE) {
        parts.push(circleD(x + 0.5, y + 0.5, 0.5));
      } else if (s === PX_ROUND_SQUARE) {
        // QrPixelShape.roundCorners: a corner is rounded when neither side next to it continues
        const t = dark(x, y - 1);
        const b = dark(x, y + 1);
        const l = dark(x - 1, y);
        const rr = dark(x + 1, y);
        const r = 0.5;
        parts.push(rectD(x, y, 1, 1, [!t && !l ? r : 0, !t && !rr ? r : 0, !b && !rr ? r : 0, !b && !l ? r : 0],
          false));
      } else if (s === PX_VERTICAL) {
        const t = dark(x, y - 1);
        const b = dark(x, y + 1);
        parts.push(rectD(x, y, 1, 1, [t ? 0 : 0.5, t ? 0 : 0.5, b ? 0 : 0.5, b ? 0 : 0.5], false));
      } else if (s === PX_HORIZONTAL) {
        const l = dark(x - 1, y);
        const rr = dark(x + 1, y);
        parts.push(rectD(x, y, 1, 1, [l ? 0 : 0.5, rr ? 0 : 0.5, rr ? 0 : 0.5, l ? 0 : 0.5], false));
      } else if (s === PX_RANDOM) {
        g.shaped.push(new ShapedItem(Math.floor(Math.random() * shapeCount), x, y, 1, 0));
      } else {
        g.shaped.push(new ShapedItem(s - SHAPED, x, y, 1, 0));
      }
    }
  }
  g.pixels = parts.join('');

  // finder patterns: the frame (7x7 ring) and the ball (3x3); the eyes are the top-left one rotated
  // (rotateEye: bottom-left -90 deg, top-right +90 deg), so the chosen corner sides are relative to each eye
  const frame = FRAME_SHAPES[Math.max(0, Math.min(FRAME_SHAPES.length - 1, params.frame))];
  const frames: string[] = [];
  finderOrigins(n).forEach((f: number[], index: number) => {
    const fx = f[0];
    const fy = f[1];
    const sides = eyeSides(params.sides, index);
    const sideR = (r: number): number[] => [sides[0] ? r : 0, sides[1] ? r : 0, sides[2] ? r : 0, sides[3] ? r : 0];
    frames.push(rectD(fx, fy, 7, 7, sideR(frame.percent * 7), frame.isCut));
    frames.push(rectD(fx + 1, fy + 1, 5, 5, sideR(frame.percent * 5), frame.isCut));
    if (params.ballShape === BALL_SQUARE) {
      frames.push(`M${fx + 2} ${fy + 2}h3v3h-3Z`);
    } else if (params.ballShape === BALL_CIRCLE) {
      frames.push(circleD(fx + 3.5, fy + 3.5, 1.5));
    } else {
      g.shaped.push(new ShapedItem(params.ballShape - SHAPED, fx + 2, fy + 2, 3, eyeAngle(index)));
    }
  });
  g.frames = frames.join('');
  return g;
}

// the QR code drawn into a sizePx x sizePx PixelMap (no quiet zone; the preview card adds the padding)
export function renderQr(content: string, params: QrParams, sizePx: number, fg: number, bg: number,
  logo?: image.PixelMap): image.PixelMap {
  const hasLogo = logo !== undefined && params.logo.length > 0;
  const g = qrGeometry(content, params, hasLogo ? params.logoSize * (1 + params.logoPadding) : 0);
  const cell = sizePx / g.n;
  // px units throughout (Path2D strings are px)
  const canvas = new OffscreenCanvas(sizePx, sizePx, LengthMetricsUnit.PX);
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = rgba(bg);
  ctx.fillRect(0, 0, sizePx, sizePx);
  ctx.fillStyle = rgba(fg);
  const scaled = (d: string): Path2D => {
    const m = new Matrix2D();
    m.scaleX = cell;
    m.scaleY = cell;
    const p = new Path2D();
    p.addPath(new Path2D(d), m);
    return p;
  };
  if (g.pixels.length > 0) {
    ctx.fill(scaled(g.pixels));
  }
  ctx.fill(scaled(g.frames), 'evenodd');
  const shapes = iconShapeEntries();
  const cache = new Map<string, Path2D>();
  g.shaped.forEach((it: ShapedItem) => {
    const side = it.s * cell;
    const key = `${it.shape}-${it.s}`;
    let p = cache.get(key);
    if (p === undefined) {
      p = shapePath(shapes[it.shape], -side / 2, -side / 2, side);
      cache.set(key, p);
    }
    ctx.save();
    ctx.translate((it.x + it.s / 2) * cell, (it.y + it.s / 2) * cell);
    if (it.angle !== 0) {
      ctx.rotate(it.angle * Math.PI / 180);
    }
    ctx.fill(p);
    ctx.restore();
  });

  if (hasLogo && logo !== undefined) {
    const logoSide = sizePx * params.logoSize;
    const l0 = (sizePx - logoSide) / 2;
    ctx.save();
    const r = params.logoCorners * logoSide / 2;
    const clip = new Path2D(rectD(l0, l0, logoSide, logoSide, [r, r, r, r], false));
    ctx.clip(clip);
    // centerCrop
    const info = logo.getImageInfoSync();
    const k = Math.max(logoSide / info.size.width, logoSide / info.size.height);
    const dw = info.size.width * k;
    const dh = info.size.height * k;
    ctx.drawImage(logo, l0 + (logoSide - dw) / 2, l0 + (logoSide - dh) / 2, dw, dh);
    ctx.restore();
  }
  return ctx.getPixelMap(0, 0, sizePx, sizePx);
}

// generateQrBitmap(format = type.zxingFormat): the other barcode types
export async function renderBarcode(content: string, type: BarcodeType, widthPx: number, heightPx: number,
  fg: number, bg: number): Promise<image.PixelMap> {
  return generateBarcode.createBarcode(content, {
    scanType: type.scanType,
    width: Math.round(widthPx),
    height: Math.round(heightPx),
    margin: 1,
    pixelMapColor: fg >>> 0,
    backgroundColor: bg >>> 0
  });
}

// QrSvg.renderAsSvg: OUTPUT_SIZE wide, viewBox = the matrix plus 1/23 padding per side, corners clipped with
// rx = viewBoxWidth * cornerRadius / 400 (the preview's dp against its 400 dp maximum)
const SVG_OUTPUT_SIZE = 1024;
const SVG_PREVIEW_MAX = 400;
const SVG_PADDING_FRACTION = 1 / 23;

// appendColor: fill="#RRGGBB" plus fill-opacity below full alpha
function svgColor(c: number): string {
  const rgb = '#' + ((c >>> 0) & 0xFFFFFF).toString(16).padStart(6, '0').toUpperCase();
  const a = (c >>> 24) & 0xFF;
  return a >= 255 ? ` fill="${rgb}"` : ` fill="${rgb}" fill-opacity="${num(a / 255)}"`;
}

function svgDocument(mw: number, mh: number, outH: number, cornerRadius: number, fg: number, bg: number,
  body: (fill: string) => string, defs: string = ''): string {
  const hp = mw * SVG_PADDING_FRACTION;
  const vp = mh * SVG_PADDING_FRACTION;
  const vw = mw + hp * 2;
  const vh = mh + vp * 2;
  const rx = Math.max(0, Math.min(vw * cornerRadius / SVG_PREVIEW_MAX, Math.min(vw, vh) / 2));
  let s = '<?xml version="1.0" encoding="UTF-8"?>\n';
  s += `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" ` +
    `viewBox="${num(-hp)} ${num(-vp)} ${num(vw)} ${num(vh)}" width="${SVG_OUTPUT_SIZE}" height="${outH}" ` +
    `preserveAspectRatio="none" shape-rendering="geometricPrecision">\n`;
  if (defs.length > 0 || rx > 0) {
    s += '<defs>';
    if (rx > 0) {
      s += `<clipPath id="qr-corners"><rect x="${num(-hp)}" y="${num(-vp)}" width="${num(vw)}" height="${num(vh)}" ` +
        `rx="${num(rx)}"/></clipPath>`;
    }
    s += defs + '</defs>\n';
  }
  if (rx > 0) {
    s += '<g clip-path="url(#qr-corners)">\n';
  }
  s += `<rect x="${num(-hp)}" y="${num(-vp)}" width="${num(vw)}" height="${num(vh)}"${svgColor(bg)}/>\n`;
  s += body(svgColor(fg));
  if (rx > 0) {
    s += '</g>\n';
  }
  s += '</svg>';
  return s;
}

// the QR code as SVG (outputParams: no logo, image above or description)
export function renderQrSvg(content: string, params: QrParams, cornerRadius: number, fg: number, bg: number): string {
  const g = qrGeometry(content, params, 0);
  const shapes = iconShapeEntries();
  const used = new Map<string, boolean>();
  let defs = '';
  g.shaped.forEach((it: ShapedItem) => {
    const key = `s${it.shape}-${it.s}`;
    if (!used.has(key)) {
      used.set(key, true);
      defs += `<path id="${key}" d="${scaledCommands(shapes[it.shape], it.s, it.s)}"/>`;
    }
  });
  return svgDocument(g.n, g.n, SVG_OUTPUT_SIZE, cornerRadius, fg, bg, (fill: string) => {
    let b = '';
    if (g.pixels.length > 0) {
      b += `<path${fill} d="${g.pixels}"/>\n`;
    }
    b += `<path fill-rule="evenodd"${fill} d="${g.frames}"/>\n`;
    if (g.shaped.length > 0) {
      b += `<g${fill}>`;
      g.shaped.forEach((it: ShapedItem) => {
        const t = it.angle !== 0 ? ` transform="rotate(${it.angle} ${num(it.x + it.s / 2)} ${num(it.y + it.s / 2)})"` : '';
        b += `<use xlink:href="#s${it.shape}-${it.s}" x="${it.x}" y="${it.y}"${t}/>`;
      });
      b += '</g>\n';
    }
    return b;
  }, defs);
}

// the other barcode types as SVG: ScanKit gives only a bitmap, so the bars are traced from a 1:1 render (one
// pixel per module row / column run, equal rows merged) into rectangles of the same geometry
export async function renderBarcodeSvg(content: string, type: BarcodeType, heightRatio: number, cornerRadius: number,
  fg: number, bg: number): Promise<string> {
  const outH = type.isSquare && type.name !== 'DATA_MATRIX' ? SVG_OUTPUT_SIZE :
    Math.floor(SVG_OUTPUT_SIZE / Math.max(1, heightRatio));
  const pm = await generateBarcode.createBarcode(content, {
    scanType: type.scanType,
    width: SVG_OUTPUT_SIZE,
    height: outH,
    margin: 0,
    pixelMapColor: 0xFF000000,
    backgroundColor: 0xFFFFFFFF
  });
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(pm.getPixelBytesNumber());
  await pm.readPixelsToBuffer(buf);
  pm.release();
  const px = new Uint8Array(buf);
  const stride = Math.floor(buf.byteLength / h);
  const rowRuns = (y: number): string => {
    let s = '';
    let x = 0;
    while (x < w) {
      const isDark = (xx: number): boolean => px[y * stride + xx * 4 + 1] < 128;
      if (!isDark(x)) {
        x++;
        continue;
      }
      const start = x;
      while (x < w && isDark(x)) {
        x++;
      }
      s += `${start},${x};`;
    }
    return s;
  };
  let d = '';
  let y = 0;
  while (y < h) {
    const runs = rowRuns(y);
    let y2 = y + 1;
    while (y2 < h && rowRuns(y2) === runs) {
      y2++;
    }
    runs.split(';').forEach((r: string) => {
      if (r.length > 0) {
        const xs = r.split(',');
        const x0 = Number(xs[0]);
        const x1 = Number(xs[1]);
        d += `M${x0} ${y}h${x1 - x0}v${y2 - y}h${x0 - x1}Z`;
      }
    });
    y = y2;
  }
  return svgDocument(w, h, outH, cornerRadius, fg, bg, (fill: string) => `<path${fill} d="${d}"/>\n`);
}

export { ECC_L, ECC_M, ECC_Q, ECC_H };
