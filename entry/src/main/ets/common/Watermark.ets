// Port of feature/watermarking (domain WatermarkParams / WatermarkingType / TextParams / DigitalParams) and of
// AndroidWatermarkApplier. The source draws with the AndroidWM library fork (WatermarkBuilder, WatermarkDetector,
// BitmapUtils.textAsBitmap), which is not part of ./source; its behaviour is rebuilt here and calibrated against
// the Android output (default text on 1080x2400: 96x96 px tiles, text size = size * width / 5, the text alpha
// applied twice - once to the text paint, once to the tile paint).
import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { util, buffer } from '@kit.ArkTS';
import { zlib } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BLEND_SRC_OVER, toDrawingBlend } from './Blending';
import { BUNDLED_FONT_FILES } from './draw/DrawFonts';
import { loadBrushImage } from './draw/DrawEngine';
import { formatDate } from './Filename';

export const WT_TEXT = 0;
export const WT_IMAGE = 1;
export const WT_STAMP_TEXT = 2;
export const WT_STAMP_TIME = 3;

// Position.entries order (CanvasUtils.drawBitmap)
export const POSITION_KEYS: string[] = ['center', 'top_left', 'top_right', 'bottom_left', 'bottom_right',
  'top_center', 'center_right', 'bottom_center', 'center_left'];
export const POS_BOTTOM_RIGHT = 4;

export const FILENAME_PLACEHOLDER = '{filename}';
// WatermarkingType.Image.Default: file:///android_asset/svg/emotions/aasparkles.svg
export const DEFAULT_WATERMARK_IMAGE = 'emoji_svg/emotions/aasparkles.svg';

export class TextParams {
  color: number = 0xFF000000;
  size: number = 0.1;
  font: string = ''; // '' = system (FontType null)
  backgroundColor: number = 0;

  copy(): TextParams {
    const p = new TextParams();
    p.color = this.color;
    p.size = this.size;
    p.font = this.font;
    p.backgroundColor = this.backgroundColor;
    return p;
  }

  same(o: TextParams): boolean {
    return this.color === o.color && this.size === o.size && this.font === o.font &&
      this.backgroundColor === o.backgroundColor;
  }
}

export class DigitalParams {
  isInvisible: boolean = false;
  isLSB: boolean = true;

  copy(): DigitalParams {
    const d = new DigitalParams();
    d.isInvisible = this.isInvisible;
    d.isLSB = this.isLSB;
    return d;
  }
}

// one class for the four WatermarkingType entries (kind decides which fields are used)
export class WatermarkingType {
  kind: number = WT_TEXT;
  text: string = 'Watermark'; // Text, Stamp.Text
  imageData: string = DEFAULT_WATERMARK_IMAGE; // Image
  size: number = 0.1; // Image
  digital: DigitalParams = new DigitalParams(); // Text, Image
  params: TextParams = new TextParams(); // Text, Stamp.*
  position: number = POS_BOTTOM_RIGHT; // Stamp.*
  padding: number = 20; // Stamp.*
  format: string = 'dd/MM/yyyy HH:mm'; // Stamp.Time

  copy(): WatermarkingType {
    const t = new WatermarkingType();
    t.kind = this.kind;
    t.text = this.text;
    t.imageData = this.imageData;
    t.size = this.size;
    t.digital = this.digital.copy();
    t.params = this.params.copy();
    t.position = this.position;
    t.padding = this.padding;
    t.format = this.format;
    return t;
  }

  isStamp(): boolean {
    return this.kind === WT_STAMP_TEXT || this.kind === WT_STAMP_TIME;
  }

  isInvisible(): boolean {
    return !this.isStamp() && this.digital.isInvisible;
  }

  same(o: WatermarkingType): boolean {
    return this.kind === o.kind && this.text === o.text && this.imageData === o.imageData && this.size === o.size &&
      this.digital.isInvisible === o.digital.isInvisible && this.digital.isLSB === o.digital.isLSB &&
      this.params.same(o.params) && this.position === o.position && this.padding === o.padding &&
      this.format === o.format;
  }

  // WatermarkingType.entries[kind] (a fresh default of that type)
  static defaultOf(kind: number): WatermarkingType {
    const t = new WatermarkingType();
    t.kind = kind;
    if (kind === WT_STAMP_TEXT || kind === WT_STAMP_TIME) {
      t.params.size = 0.2;
      t.padding = 20;
      t.position = POS_BOTTOM_RIGHT;
      t.text = 'Stamp';
      t.format = 'dd/MM/yyyy HH:mm';
    }
    return t;
  }
}

export class WatermarkParams {
  positionX: number = 0;
  positionY: number = 0;
  rotation: number = 45;
  alpha: number = 0.5;
  isRepeated: boolean = true;
  overlayMode: number = BLEND_SRC_OVER;
  type: WatermarkingType = WatermarkingType.defaultOf(WT_TEXT);

  copy(): WatermarkParams {
    const p = new WatermarkParams();
    p.positionX = this.positionX;
    p.positionY = this.positionY;
    p.rotation = this.rotation;
    p.alpha = this.alpha;
    p.isRepeated = this.isRepeated;
    p.overlayMode = this.overlayMode;
    p.type = this.type.copy();
    return p;
  }

  same(o: WatermarkParams): boolean {
    return this.positionX === o.positionX && this.positionY === o.positionY && this.rotation === o.rotation &&
      this.alpha === o.alpha && this.isRepeated === o.isRepeated && this.overlayMode === o.overlayMode &&
      this.type.same(o.type);
  }
}

// ------------------------------------------------------------------ helpers

const typefaces: Map<string, drawing.Typeface> = new Map();

export function watermarkTypeface(fontKey: string): drawing.Typeface | undefined {
  if (fontKey.length === 0 || fontKey === '0') {
    return undefined;
  }
  const cached = typefaces.get(fontKey);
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
      typefaces.set(fontKey, tf);
    }
    return tf;
  } catch (e) {
    return undefined;
  }
}

function c2d(argb: number): common2D.Color {
  return { alpha: (argb >>> 24) & 255, red: (argb >>> 16) & 255, green: (argb >>> 8) & 255, blue: argb & 255 };
}

async function newPixelMap(w: number, h: number): Promise<image.PixelMap> {
  return image.createPixelMap(new ArrayBuffer(Math.max(1, w) * Math.max(1, h) * 4), {
    size: { width: Math.max(1, w), height: Math.max(1, h) },
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
}

export async function copyPixelMap(src: image.PixelMap): Promise<image.PixelMap> {
  const info = src.getImageInfoSync();
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  return image.createPixelMap(buf, {
    size: { width: info.size.width, height: info.size.height },
    srcPixelFormat: info.pixelFormat,
    pixelFormat: info.pixelFormat,
    editable: true
  });
}

const LINEAR: drawing.SamplingOptions = new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR);

// the fork's BitmapUtils.textAsBitmap(context, watermarkText, background): text as wide as size * background
// width; width = measureText, height = (baseline + descent + 3) per line; background colour filled first; the
// text paint carries the watermark alpha
async function textAsBitmap(text: string, p: TextParams, alpha: number, bgWidth: number): Promise<image.PixelMap> {
  const font = new drawing.Font();
  const tf = watermarkTypeface(p.font);
  if (tf !== undefined) {
    font.setTypeface(tf);
  }
  const lines = text.split('\n');
  // the text size is chosen so that the (widest line of the) text is size * background width wide
  // (measured on the source: "Stamp" at 0.2 on a 1080 px image -> 216 px before the stamp padding scale)
  font.setSize(100);
  let unit = 0;
  lines.forEach((l: string) => {
    unit = Math.max(unit, font.measureText(l, drawing.TextEncoding.TEXT_ENCODING_UTF8));
  });
  font.setSize(unit > 0 ? Math.max(1, p.size * bgWidth * 100 / unit) : Math.max(1, p.size * bgWidth / 5));
  const m = font.getMetrics();
  let w = 0;
  lines.forEach((l: string) => {
    w = Math.max(w, font.measureText(l, drawing.TextEncoding.TEXT_ENCODING_UTF8));
  });
  const baseline = Math.trunc(-m.ascent + 1);
  const lineH = Math.trunc(baseline + m.descent + 3);
  const W = Math.max(1, Math.ceil(w));
  const H = Math.max(1, lineH * lines.length);
  const pm = await newPixelMap(W, H);
  const canvas = new drawing.Canvas(pm);
  if (((p.backgroundColor >>> 24) & 255) > 0) {
    canvas.drawColor(c2d(p.backgroundColor >>> 0));
  }
  const brush = new drawing.Brush();
  brush.setAntiAlias(true);
  brush.setColor(c2d(((p.color >>> 0) & 0xFFFFFF) | 0xFF000000));
  brush.setAlpha(Math.round(Math.max(0, Math.min(1, alpha)) * 255));
  canvas.attachBrush(brush);
  lines.forEach((l: string, i: number) => {
    if (l.length > 0) {
      const blob = drawing.TextBlob.makeFromString(l, font, drawing.TextEncoding.TEXT_ENCODING_UTF8);
      canvas.drawTextBlob(blob, 0, baseline + i * lineH);
    }
  });
  canvas.detachBrush();
  return pm;
}

// adjustPhotoRotation: the bitmap rotated about its centre into its rotated bounding box (clockwise degrees)
async function rotated(src: image.PixelMap, degrees: number): Promise<image.PixelMap> {
  if (degrees % 360 === 0) {
    return src;
  }
  const s = src.getImageInfoSync().size;
  const r = degrees * Math.PI / 180;
  const c = Math.abs(Math.cos(r));
  const sn = Math.abs(Math.sin(r));
  const bw = Math.max(1, Math.round(s.width * c + s.height * sn));
  const bh = Math.max(1, Math.round(s.width * sn + s.height * c));
  const out = await newPixelMap(bw, bh);
  const canvas = new drawing.Canvas(out);
  canvas.translate(bw / 2, bh / 2);
  canvas.rotate(degrees, 0, 0);
  canvas.drawImage(src, -s.width / 2, -s.height / 2, LINEAR);
  return out;
}

// WatermarkImage: the picture scaled to size * background width (resizeBitmap keeps the aspect)
async function watermarkPicture(data: string, size: number, bgW: number, bgH: number): Promise<image.PixelMap |
  undefined> {
  const pic = await loadBrushImage(data, Math.max(1, Math.round(Math.max(bgW, bgH) * size)));
  if (pic === undefined) {
    return undefined;
  }
  const s = pic.getImageInfoSync().size;
  const k = Math.max(1, bgW * size) / Math.max(1, s.width);
  if (Math.abs(k - 1) > 1e-3) {
    await pic.scale(k, k);
  }
  return pic;
}

// WatermarkBuilder.setTileMode / position: the tile repeated over the whole canvas from (0, 0) (BitmapShader REPEAT),
// or drawn once with its top left at (positionX * width, positionY * height)
function drawTile(canvas: drawing.Canvas, tile: image.PixelMap, w: number, h: number, p: WatermarkParams,
  alpha: number): void {
  const brush = new drawing.Brush();
  brush.setAntiAlias(true);
  brush.setAlpha(Math.round(Math.max(0, Math.min(1, alpha)) * 255));
  brush.setBlendMode(toDrawingBlend(p.overlayMode));
  if (p.isRepeated) {
    brush.setShaderEffect(drawing.ShaderEffect.createImageShader(tile, drawing.TileMode.REPEAT,
      drawing.TileMode.REPEAT, LINEAR, null));
    canvas.attachBrush(brush);
    canvas.drawRect({ left: 0, top: 0, right: w, bottom: h });
    canvas.detachBrush();
  } else {
    canvas.attachBrush(brush);
    canvas.drawImage(tile, p.positionX * w, p.positionY * h, LINEAR);
    canvas.detachBrush();
  }
}

// ResizeType.Flexible: fit keeping the aspect, driven by the larger requested side
async function flexibleScale(src: image.PixelMap, tw: number, th: number): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  tw = Math.max(1, Math.round(tw));
  th = Math.max(1, Math.round(th));
  let nw: number;
  let nh: number;
  if (th >= tw) {
    nh = th;
    nw = Math.max(1, Math.round(th * s.width / Math.max(1, s.height)));
  } else {
    nw = tw;
    nh = Math.max(1, Math.round(tw * s.height / Math.max(1, s.width)));
  }
  if (nw === s.width && nh === s.height) {
    return src;
  }
  await src.scale(nw / s.width, nh / s.height);
  return src;
}

async function roundCorners(src: image.PixelMap, radius: number): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  const out = await newPixelMap(s.width, s.height);
  const canvas = new drawing.Canvas(out);
  const path = new drawing.Path();
  path.addRoundRect(new drawing.RoundRect({ left: 0, top: 0, right: s.width, bottom: s.height }, radius, radius));
  canvas.clipPath(path, drawing.ClipOp.INTERSECT, true);
  canvas.drawImage(src, 0, 0, LINEAR);
  return out;
}

// AndroidWatermarkApplier.drawStamp
async function drawStamp(canvas: drawing.Canvas, w: number, h: number, p: WatermarkParams, text: string):
  Promise<void> {
  const t = p.type;
  const vp = t.padding - (6 * t.padding / 20);
  const hp = t.padding;
  let bm = await textAsBitmap(text, t.params, p.alpha, w);
  const s = bm.getImageInfoSync().size;
  bm = await flexibleScale(bm, s.width - 2 * hp, s.height - 2 * vp);
  if (((t.params.backgroundColor >>> 24) & 255) > 0) {
    bm = await roundCorners(bm, 12);
  }
  const bs = bm.getImageInfoSync().size;
  const pos = t.position;
  let left = 0;
  if (pos === 1 || pos === 8 || pos === 3) {
    left = hp;
  } else if (pos === 5 || pos === 0 || pos === 7) {
    left = (w - bs.width) / 2;
  } else {
    left = w - bs.width - hp;
  }
  let top = 0;
  if (pos === 1 || pos === 5 || pos === 2) {
    top = vp;
  } else if (pos === 8 || pos === 0 || pos === 6) {
    top = (h - bs.height) / 2;
  } else {
    top = h - bs.height - vp;
  }
  const brush = new drawing.Brush();
  brush.setAntiAlias(true);
  brush.setBlendMode(toDrawingBlend(p.overlayMode));
  canvas.attachBrush(brush);
  canvas.drawImageRect(bm, { left: left, top: top, right: left + bs.width, bottom: top + bs.height }, LINEAR);
  canvas.detachBrush();
}

// resolveFilenamePlaceholder + timestamp(format)
export function resolvedText(p: WatermarkParams, uri: string): string {
  const t = p.type;
  if (t.kind === WT_STAMP_TIME) {
    try {
      return formatDate(t.format);
    } catch (e) {
      return `${Date.now()}`;
    }
  }
  let text = t.text;
  if (text.indexOf(FILENAME_PLACEHOLDER) >= 0) {
    const parts = decodeURIComponent(uri).split('/');
    const name = parts[parts.length - 1];
    const dot = name.lastIndexOf('.');
    const base = dot > 0 ? name.substring(0, dot) : name;
    if (base.length > 0) {
      text = text.split(FILENAME_PLACEHOLDER).join(base);
    }
  }
  return text;
}

// applyWatermark for the visible watermarks (an invisible one leaves the pixels to embedHidden)
export async function applyWatermark(src: image.PixelMap, p: WatermarkParams, uri: string):
  Promise<image.PixelMap> {
  const out = await copyPixelMap(src);
  const size = out.getImageInfoSync().size;
  const w = size.width;
  const h = size.height;
  const t = p.type;
  if (t.isInvisible()) {
    return out;
  }
  const canvas = new drawing.Canvas(out);
  if (t.kind === WT_TEXT) {
    const bm = await textAsBitmap(resolvedText(p, uri), t.params, p.alpha, w);
    drawTile(canvas, await rotated(bm, p.rotation), w, h, p, p.alpha);
  } else if (t.kind === WT_IMAGE) {
    const pic = await watermarkPicture(t.imageData, t.size, w, h);
    if (pic !== undefined) {
      drawTile(canvas, await rotated(pic, p.rotation), w, h, p, p.alpha);
    }
  } else {
    await drawStamp(canvas, w, h, p, resolvedText(p, uri));
  }
  return out;
}

// ------------------------------------------------------------------ invisible (LSB) watermark
// The fork's LSB layout, read back from Android outputs: the least significant BIT of the blue, green and red
// value of every pixel in turn (alpha untouched), from the first pixel on, most significant bit of each byte
// first; the bytes are a 4-byte magic ("LSBW" for text), the payload length as a big-endian int and the payload
// (UTF-8 text). The rest of the image is left as it was.
export const LSB_TEXT_MAGIC: number[] = [0x4c, 0x53, 0x42, 0x57];
// the order of the channels inside RGBA bytes
const LSB_CHANNELS: number[] = [2, 1, 0];

export class StraightPixels {
  width: number = 0;
  height: number = 0;
  rgba: Uint8Array = new Uint8Array(0);
}

// RGBA bytes of a pixel map, not premultiplied
export async function straightPixels(pm: image.PixelMap): Promise<StraightPixels> {
  const info = pm.getImageInfoSync();
  const res = new StraightPixels();
  res.width = info.size.width;
  res.height = info.size.height;
  let src = pm;
  if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 && info.pixelFormat !== image.PixelMapFormat.BGRA_8888) {
    src = await copyPixelMap(pm);
  }
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const px = new Uint8Array(buf);
  const out = new Uint8Array(res.width * res.height * 4);
  const stride = src.getBytesNumberPerRow();
  const bgra = src.getImageInfoSync().pixelFormat === image.PixelMapFormat.BGRA_8888;
  const premul = src.getImageInfoSync().alphaType === image.AlphaType.PREMUL;
  for (let y = 0; y < res.height; y++) {
    for (let x = 0; x < res.width; x++) {
      const o = y * stride + x * 4;
      const d = (y * res.width + x) * 4;
      let r = bgra ? px[o + 2] : px[o];
      const g = px[o + 1];
      let b = bgra ? px[o] : px[o + 2];
      const a = px[o + 3];
      let gg = g;
      if (premul && a > 0 && a < 255) {
        r = Math.min(255, Math.round(r * 255 / a));
        gg = Math.min(255, Math.round(g * 255 / a));
        b = Math.min(255, Math.round(b * 255 / a));
      }
      out[d] = r;
      out[d + 1] = gg;
      out[d + 2] = b;
      out[d + 3] = a;
    }
  }
  res.rgba = out;
  return res;
}

// value index k of the bit stream -> byte index of the RGBA buffer
function lsbIndex(k: number): number {
  return Math.floor(k / 3) * 4 + LSB_CHANNELS[k % 3];
}

// header (magic + big-endian length) + payload
export function lsbMessage(magic: number[], payload: Uint8Array): Uint8Array {
  const msg = new Uint8Array(8 + payload.length);
  msg.set(magic, 0);
  const n = payload.length;
  msg[4] = (n >>> 24) & 255;
  msg[5] = (n >>> 16) & 255;
  msg[6] = (n >>> 8) & 255;
  msg[7] = n & 255;
  msg.set(payload, 8);
  return msg;
}

// "FDWM": the header of the frequency domain method
export const FD_MAGIC = [0x46, 0x44, 0x57, 0x4d];

export function lsbTextMessage(text: string, magic: number[] = LSB_TEXT_MAGIC): Uint8Array {
  return lsbMessage(magic, new util.TextEncoder().encodeInto(text));
}

// an image watermark: the same magic, the top bit of the length set, its PNG as Base64 text (no line breaks)
export function lsbImageMessage(file: Uint8Array, magic: number[] = LSB_TEXT_MAGIC): Uint8Array {
  const b64 = new util.Base64Helper().encodeToStringSync(file);
  const msg = lsbMessage(magic, new util.TextEncoder().encodeInto(b64));
  msg[4] = msg[4] | 0x80;
  return msg;
}

// false when the image has too few values for the message (ERROR_PIXELS_NOT_ENOUGH)
export function embedLsb(px: StraightPixels, msg: Uint8Array): boolean {
  const bits = msg.length * 8;
  if (bits > px.width * px.height * 3) {
    return false;
  }
  for (let k = 0; k < bits; k++) {
    const bit = (msg[k >> 3] >> (7 - (k & 7))) & 1;
    const bi = lsbIndex(k);
    px.rgba[bi] = (px.rgba[bi] & 0xFE) | bit;
  }
  return true;
}

function readLsbBytes(px: StraightPixels, from: number, count: number): Uint8Array {
  const out = new Uint8Array(count);
  for (let i = 0; i < count; i++) {
    let v = 0;
    for (let j = 0; j < 8; j++) {
      v = (v << 1) | (px.rgba[lsbIndex((from + i) * 8 + j)] & 1);
    }
    out[i] = v;
  }
  return out;
}

export class HiddenWatermark {
  kind: string = 'text'; // 'text' | 'image'
  text: string = '';
  imageBytes?: ArrayBuffer = undefined;
}

// WatermarkDetector (LSB): the header from the first 22 pixels, then the payload it announces
export function detectLsb(px: StraightPixels): HiddenWatermark | undefined {
  const capacity = Math.floor(px.width * px.height * 3 / 8);
  if (capacity < 8) {
    return undefined;
  }
  const head = readLsbBytes(px, 0, 8);
  return decodeHidden(head, LSB_TEXT_MAGIC, capacity, (from: number, count: number) => readLsbBytes(px, from, count));
}

// the header check and the payload (text, or an image as Base64 PNG) shared by LSB and FD
function decodeHidden(head: Uint8Array, magic: number[], capacity: number,
  read: (from: number, count: number) => Uint8Array): HiddenWatermark | undefined {
  const isMagic = head[0] === magic[0] && head[1] === magic[1] && head[2] === magic[2] && head[3] === magic[3];
  if (!isMagic) {
    return undefined;
  }
  const isImage = (head[4] & 0x80) !== 0;
  const len = (((head[4] & 0x7F) << 24) | (head[5] << 16) | (head[6] << 8) | head[7]) >>> 0;
  if (len <= 0 || len > capacity - 8) {
    return undefined;
  }
  const payload = read(8, len);
  if (isImage) {
    try {
      const b64 = util.TextDecoder.create('utf-8').decodeToString(payload).replace(/\s/g, '');
      const bytes = new util.Base64Helper().decodeSync(b64);
      const res = new HiddenWatermark();
      res.kind = 'image';
      res.imageBytes = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length) as ArrayBuffer;
      return res;
    } catch (e) {
      return undefined;
    }
  }
  {
    const res = new HiddenWatermark();
    res.kind = 'text';
    res.text = util.TextDecoder.create('utf-8').decodeToString(payload);
    return res.text.length > 0 ? res : undefined;
  }
  return undefined;
}

// ------------------------------------------------------------------ FD (frequency domain) watermark
// Worked out from the source app's output (the library is not in ./source): the LSB message with the magic "FDWM",
// one bit per
// 8x8 block (blocks in raster order, floor(w/8) per row), in the block's orthonormal 8x8 DCT of each of R, G, B:
// bit 0 -> coefficient (x-freq 3, y-freq 2) = mean - 42 and (x-freq 2, y-freq 3) = mean + 42; bit 1 the other way.

const FD_STRENGTH = 42;
let fdBasisA: number[] = []; // basis (u=3, v=2) over the 64 pixels of a block, row-major
let fdBasisB: number[] = []; // basis (u=2, v=3)

function fdBases(): void {
  if (fdBasisA.length === 64) {
    return;
  }
  const a: number[] = [];
  const b: number[] = [];
  for (let y = 0; y < 8; y++) {
    for (let x = 0; x < 8; x++) {
      a.push(Math.cos((2 * x + 1) * 3 * Math.PI / 16) * Math.cos((2 * y + 1) * 2 * Math.PI / 16) / 4);
      b.push(Math.cos((2 * x + 1) * 2 * Math.PI / 16) * Math.cos((2 * y + 1) * 3 * Math.PI / 16) / 4);
    }
  }
  fdBasisA = a;
  fdBasisB = b;
}

function fdBlockCount(px: StraightPixels): number {
  return Math.floor(px.width / 8) * Math.floor(px.height / 8);
}

// false when the image has too few blocks for the message
export function embedFd(px: StraightPixels, msg: Uint8Array): boolean {
  const bits = msg.length * 8;
  const perRow = Math.floor(px.width / 8);
  if (bits > fdBlockCount(px)) {
    return false;
  }
  fdBases();
  const w = px.width;
  for (let k = 0; k < bits; k++) {
    const bit = (msg[k >> 3] >> (7 - (k & 7))) & 1;
    const bx = (k % perRow) * 8;
    const by = Math.floor(k / perRow) * 8;
    for (let ch = 0; ch < 3; ch++) {
      let ca = 0;
      let cb = 0;
      for (let i = 0; i < 64; i++) {
        const v = px.rgba[((by + (i >> 3)) * w + bx + (i & 7)) * 4 + ch];
        ca += v * fdBasisA[i];
        cb += v * fdBasisB[i];
      }
      const mean = (ca + cb) / 2;
      const ta = bit === 0 ? mean - FD_STRENGTH : mean + FD_STRENGTH;
      const tb = bit === 0 ? mean + FD_STRENGTH : mean - FD_STRENGTH;
      const da = ta - ca;
      const db = tb - cb;
      for (let i = 0; i < 64; i++) {
        const idx = ((by + (i >> 3)) * w + bx + (i & 7)) * 4 + ch;
        const v = Math.round(px.rgba[idx] + da * fdBasisA[i] + db * fdBasisB[i]);
        px.rgba[idx] = v < 0 ? 0 : (v > 255 ? 255 : v);
      }
    }
  }
  return true;
}

function fdBit(px: StraightPixels, k: number, perRow: number): number {
  const w = px.width;
  const bx = (k % perRow) * 8;
  const by = Math.floor(k / perRow) * 8;
  let d = 0;
  for (let i = 0; i < 64; i++) {
    const base = ((by + (i >> 3)) * w + bx + (i & 7)) * 4;
    const v = px.rgba[base] + px.rgba[base + 1] + px.rgba[base + 2];
    d += v * (fdBasisA[i] - fdBasisB[i]);
  }
  return d > 0 ? 1 : 0;
}

function readFdBytes(px: StraightPixels, from: number, count: number): Uint8Array {
  const perRow = Math.floor(px.width / 8);
  const out = new Uint8Array(count);
  for (let i = 0; i < count; i++) {
    let v = 0;
    for (let j = 0; j < 8; j++) {
      v = (v << 1) | fdBit(px, (from + i) * 8 + j, perRow);
    }
    out[i] = v;
  }
  return out;
}

// the FD counterpart of detectLsb
export function detectFd(px: StraightPixels): HiddenWatermark | undefined {
  const capacity = Math.floor(fdBlockCount(px) / 8);
  if (capacity < 8) {
    return undefined;
  }
  fdBases();
  const head = readFdBytes(px, 0, 8);
  return decodeHidden(head, FD_MAGIC, capacity, (from: number, count: number) => readFdBytes(px, from, count));
}

// ------------------------------------------------------------------ exact PNG reading (no premultiplication)

async function inflate(data: Uint8Array, guess: number): Promise<Uint8Array> {
  let size = Math.max(1024, guess + 1024);
  for (let attempt = 0; attempt < 4; attempt++) {
    const dest = new ArrayBuffer(size);
    const src = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer;
    try {
      const r = await zlib.createZipSync().uncompress(dest, src, data.length);
      return new Uint8Array(dest, 0, r.destLen);
    } catch (e) {
      size *= 2;
    }
  }
  throw new Error('inflate');
}

function paeth(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  return pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
}

// 8-bit RGB / RGBA, non-interlaced PNGs only; undefined for anything else
export async function readPngStraight(uri: string): Promise<StraightPixels | undefined> {
  let data: Uint8Array;
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const len = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(len);
    fs.readSync(f.fd, buf);
    data = new Uint8Array(buf);
  } finally {
    fs.closeSync(f);
  }
  const sig = [137, 80, 78, 71, 13, 10, 26, 10];
  for (let i = 0; i < 8; i++) {
    if (data[i] !== sig[i]) {
      return undefined;
    }
  }
  const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
  let o = 8;
  let w = 0;
  let h = 0;
  let depth = 0;
  let ctype = 0;
  let interlace = 0;
  const idat: Uint8Array[] = [];
  let idatLen = 0;
  while (o + 8 <= data.length) {
    const len = dv.getUint32(o);
    const type = String.fromCharCode(data[o + 4], data[o + 5], data[o + 6], data[o + 7]);
    const body = data.subarray(o + 8, o + 8 + len);
    if (type === 'IHDR') {
      w = dv.getUint32(o + 8);
      h = dv.getUint32(o + 12);
      depth = data[o + 16];
      ctype = data[o + 17];
      interlace = data[o + 20];
    } else if (type === 'IDAT') {
      idat.push(body);
      idatLen += body.length;
    } else if (type === 'IEND') {
      break;
    }
    o += 12 + len;
  }
  if (depth !== 8 || interlace !== 0 || (ctype !== 2 && ctype !== 6) || w <= 0 || h <= 0) {
    return undefined;
  }
  const z = new Uint8Array(idatLen);
  let zo = 0;
  idat.forEach((c: Uint8Array) => {
    z.set(c, zo);
    zo += c.length;
  });
  const ch = ctype === 6 ? 4 : 3;
  const rowLen = w * ch;
  const raw = await inflate(z, (rowLen + 1) * h);
  if (raw.length < (rowLen + 1) * h) {
    return undefined;
  }
  const out = new StraightPixels();
  out.width = w;
  out.height = h;
  out.rgba = new Uint8Array(w * h * 4);
  let prev = new Uint8Array(rowLen);
  let cur = new Uint8Array(rowLen);
  for (let y = 0; y < h; y++) {
    const ft = raw[y * (rowLen + 1)];
    const line = raw.subarray(y * (rowLen + 1) + 1, (y + 1) * (rowLen + 1));
    for (let i = 0; i < rowLen; i++) {
      const left = i >= ch ? cur[i - ch] : 0;
      const up = prev[i];
      const ul = i >= ch ? prev[i - ch] : 0;
      let v = line[i];
      if (ft === 1) {
        v += left;
      } else if (ft === 2) {
        v += up;
      } else if (ft === 3) {
        v += (left + up) >> 1;
      } else if (ft === 4) {
        v += paeth(left, up, ul);
      }
      cur[i] = v & 255;
    }
    for (let x = 0; x < w; x++) {
      const d = (y * w + x) * 4;
      out.rgba[d] = cur[x * ch];
      out.rgba[d + 1] = cur[x * ch + 1];
      out.rgba[d + 2] = cur[x * ch + 2];
      out.rgba[d + 3] = ch === 4 ? cur[x * ch + 3] : 255;
    }
    const t = prev;
    prev = cur;
    cur = t;
  }
  return out;
}

export async function pixelMapOf(px: StraightPixels): Promise<image.PixelMap> {
  const copy = px.rgba.slice(0).buffer as ArrayBuffer;
  return image.createPixelMap(copy, {
    size: { width: px.width, height: px.height },
    srcPixelFormat: image.PixelMapFormat.RGBA_8888,
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.UNPREMUL,
    editable: true
  });
}
