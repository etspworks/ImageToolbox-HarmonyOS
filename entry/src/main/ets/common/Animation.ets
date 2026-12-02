// Animated image codecs for the GIF / APNG / WEBP tools.
// - GIF and animated WebP are decoded by the system ImageSource (frames + delays).
// - APNG: decoded here (fcTL / fdAT -> one PNG per frame decoded by ImageSource, composited with the APNG dispose
//   and blend ops) and encoded here (each frame packed to PNG by the ImagePacker, its IDAT data re-wrapped as
//   fdAT with fcTL / acTL chunks) - the source uses its ApngDecoder / ApngEncoder libraries.
// - Animated WebP: each frame packed to WebP by the ImagePacker and muxed into a RIFF/VP8X/ANIM/ANMF file
//   (the source uses its AnimatedWebpEncoder).
// - Animated GIF: Encoders.encodeGifAnimation.
import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { fileIo as fs } from '@kit.CoreFileKit';

export const DEFAULT_FRAME_DELAY = 100;

export class AnimFrame {
  pm: image.PixelMap;
  delay: number;

  constructor(pm: image.PixelMap, delay: number) {
    this.pm = pm;
    this.delay = delay;
  }
}

export class AnimData {
  frames: AnimFrame[] = [];
  loop: number = 0;
  width: number = 0;
  height: number = 0;
}

// ---------- bytes ----------

const CRC_TABLE: Uint32Array = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(parts: Uint8Array[]): number {
  let c = 0xFFFFFFFF;
  for (const p of parts) {
    for (let i = 0; i < p.length; i++) {
      c = CRC_TABLE[(c ^ p[i]) & 0xFF] ^ (c >>> 8);
    }
  }
  return (c ^ 0xFFFFFFFF) >>> 0;
}

class Out {
  buf: Uint8Array = new Uint8Array(4096);
  len: number = 0;

  ensure(n: number): void {
    if (this.len + n > this.buf.length) {
      let size = this.buf.length * 2;
      while (size < this.len + n) {
        size *= 2;
      }
      const nb = new Uint8Array(size);
      nb.set(this.buf.subarray(0, this.len));
      this.buf = nb;
    }
  }

  u8(v: number): void {
    this.ensure(1);
    this.buf[this.len++] = v & 0xFF;
  }

  u16be(v: number): void {
    this.u8(v >>> 8);
    this.u8(v);
  }

  u32be(v: number): void {
    this.u8(v >>> 24);
    this.u8(v >>> 16);
    this.u8(v >>> 8);
    this.u8(v);
  }

  u16le(v: number): void {
    this.u8(v);
    this.u8(v >>> 8);
  }

  u24le(v: number): void {
    this.u8(v);
    this.u8(v >>> 8);
    this.u8(v >>> 16);
  }

  u32le(v: number): void {
    this.u8(v);
    this.u8(v >>> 8);
    this.u8(v >>> 16);
    this.u8(v >>> 24);
  }

  bytes(b: Uint8Array): void {
    this.ensure(b.length);
    this.buf.set(b, this.len);
    this.len += b.length;
  }

  ascii(s: string): void {
    for (let i = 0; i < s.length; i++) {
      this.u8(s.charCodeAt(i));
    }
  }

  result(): ArrayBuffer {
    return this.buf.slice(0, this.len).buffer;
  }
}

function ascii(b: Uint8Array, off: number, n: number): string {
  let s = '';
  for (let i = 0; i < n; i++) {
    s += String.fromCharCode(b[off + i]);
  }
  return s;
}

function u32be(b: Uint8Array, o: number): number {
  return ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0;
}

function u16be(b: Uint8Array, o: number): number {
  return (b[o] << 8) | b[o + 1];
}

function u32le(b: Uint8Array, o: number): number {
  return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;
}

export function readFileBytes(uri: string): Uint8Array {
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    fs.readSync(f.fd, buf);
    return new Uint8Array(buf);
  } finally {
    fs.closeSync(f);
  }
}

// ---------- PNG chunks ----------

class Chunk {
  type: string = '';
  data: Uint8Array = new Uint8Array(0);
}

function pngChunks(b: Uint8Array): Chunk[] {
  const res: Chunk[] = [];
  let o = 8;
  while (o + 12 <= b.length) {
    const len = u32be(b, o);
    if (o + 12 + len > b.length) {
      break;
    }
    const c = new Chunk();
    c.type = ascii(b, o + 4, 4);
    c.data = b.subarray(o + 8, o + 8 + len);
    res.push(c);
    o += 12 + len;
    if (c.type === 'IEND') {
      break;
    }
  }
  return res;
}

function writeChunk(o: Out, type: string, data: Uint8Array): void {
  o.u32be(data.length);
  const t = new Uint8Array(4);
  for (let i = 0; i < 4; i++) {
    t[i] = type.charCodeAt(i);
  }
  o.bytes(t);
  o.bytes(data);
  o.u32be(crc32([t, data]));
}

const PNG_SIG = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]);

// Uri.isApng(): a PNG with an acTL chunk before the first IDAT
export function isApngData(b: Uint8Array): boolean {
  if (b.length < 16 || b[0] !== 137 || b[1] !== 80 || b[2] !== 78 || b[3] !== 71) {
    return false;
  }
  let o = 8;
  while (o + 12 <= b.length) {
    const len = u32be(b, o);
    const t = ascii(b, o + 4, 4);
    if (t === 'acTL') {
      return true;
    }
    if (t === 'IDAT' || t === 'IEND') {
      return false;
    }
    o += 12 + len;
  }
  return false;
}

export function isApngUri(uri: string): boolean {
  try {
    return isApngData(readFileBytes(uri));
  } catch (e) {
    return false;
  }
}

export function isGifData(b: Uint8Array): boolean {
  return b.length > 6 && ascii(b, 0, 3) === 'GIF';
}

export function isWebpData(b: Uint8Array): boolean {
  return b.length > 12 && ascii(b, 0, 4) === 'RIFF' && ascii(b, 8, 4) === 'WEBP';
}

// ---------- pixel maps ----------

export async function newPixelMap(w: number, h: number): Promise<image.PixelMap> {
  return image.createPixelMap(new ArrayBuffer(Math.max(1, w) * Math.max(1, h) * 4), {
    size: { width: Math.max(1, w), height: Math.max(1, h) }, pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
}

export async function copyPixelMap(src: image.PixelMap): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  const out = await newPixelMap(s.width, s.height);
  new drawing.Canvas(out).drawImage(src, 0, 0);
  return out;
}

function clearRect(c: drawing.Canvas, x: number, y: number, w: number, h: number): void {
  const brush = new drawing.Brush();
  brush.setBlendMode(drawing.BlendMode.CLEAR);
  c.attachBrush(brush);
  c.drawRect({ left: x, top: y, right: x + w, bottom: y + h });
  c.detachBrush();
}

// ---------- APNG decode ----------

class ApngFrameInfo {
  w: number = 0;
  h: number = 0;
  x: number = 0;
  y: number = 0;
  delay: number = DEFAULT_FRAME_DELAY;
  dispose: number = 0;
  blend: number = 0;
  parts: Uint8Array[] = [];
}

export async function decodeApng(b: Uint8Array): Promise<AnimData> {
  const chunks = pngChunks(b);
  const res = new AnimData();
  let ihdr: Uint8Array | undefined = undefined;
  const ancillary: Chunk[] = [];
  const frames: ApngFrameInfo[] = [];
  let cur: ApngFrameInfo | undefined = undefined;
  let seenIdat = false;
  for (const c of chunks) {
    if (c.type === 'IHDR') {
      ihdr = c.data;
      res.width = u32be(c.data, 0);
      res.height = u32be(c.data, 4);
    } else if (c.type === 'acTL') {
      res.loop = Math.min(65535, u32be(c.data, 4));
    } else if (c.type === 'fcTL') {
      cur = new ApngFrameInfo();
      cur.w = u32be(c.data, 4);
      cur.h = u32be(c.data, 8);
      cur.x = u32be(c.data, 12);
      cur.y = u32be(c.data, 16);
      const num = u16be(c.data, 20);
      const den = u16be(c.data, 22) || 100;
      cur.delay = Math.max(10, Math.round(num * 1000 / den));
      cur.dispose = c.data[24];
      cur.blend = c.data[25];
      frames.push(cur);
    } else if (c.type === 'IDAT') {
      seenIdat = true;
      if (cur) {
        cur.parts.push(c.data);
      }
    } else if (c.type === 'fdAT') {
      if (cur) {
        cur.parts.push(c.data.subarray(4));
      }
    } else if (!seenIdat && c.type !== 'IEND' && c.type !== 'acTL') {
      ancillary.push(c);
    }
  }
  if (!ihdr || frames.length === 0) {
    return res;
  }
  const canvasPm = await newPixelMap(res.width, res.height);
  const canvas = new drawing.Canvas(canvasPm);
  for (let i = 0; i < frames.length; i++) {
    const f = frames[i];
    // a standalone PNG of this frame
    const o = new Out();
    o.bytes(PNG_SIG);
    const hdr = new Uint8Array(ihdr);
    hdr[0] = (f.w >>> 24) & 255;
    hdr[1] = (f.w >>> 16) & 255;
    hdr[2] = (f.w >>> 8) & 255;
    hdr[3] = f.w & 255;
    hdr[4] = (f.h >>> 24) & 255;
    hdr[5] = (f.h >>> 16) & 255;
    hdr[6] = (f.h >>> 8) & 255;
    hdr[7] = f.h & 255;
    writeChunk(o, 'IHDR', hdr);
    for (const a of ancillary) {
      writeChunk(o, a.type, a.data);
    }
    let total = 0;
    for (const p of f.parts) {
      total += p.length;
    }
    const data = new Uint8Array(total);
    let off = 0;
    for (const p of f.parts) {
      data.set(p, off);
      off += p.length;
    }
    writeChunk(o, 'IDAT', data);
    writeChunk(o, 'IEND', new Uint8Array(0));
    let framePm: image.PixelMap | undefined = undefined;
    try {
      const src = image.createImageSource(o.result());
      framePm = await src.createPixelMap({ editable: true });
      await src.release();
    } catch (e) {
    }
    const snapshot = f.dispose === 2 ? await copyPixelMap(canvasPm) : undefined;
    if (framePm) {
      if (f.blend === 0) {
        clearRect(canvas, f.x, f.y, f.w, f.h);
      }
      canvas.drawImage(framePm, f.x, f.y);
    }
    res.frames.push(new AnimFrame(await copyPixelMap(canvasPm), f.delay));
    if (f.dispose === 1 || (f.dispose === 2 && i === 0)) {
      clearRect(canvas, f.x, f.y, f.w, f.h);
    } else if (f.dispose === 2 && snapshot) {
      clearRect(canvas, 0, 0, res.width, res.height);
      canvas.drawImage(snapshot, 0, 0);
    }
  }
  return res;
}

// ---------- GIF / WebP decode (ImageSource) ----------

export async function decodeWithImageSource(b: Uint8Array): Promise<AnimData> {
  const res = new AnimData();
  const src = image.createImageSource(b.buffer.slice(b.byteOffset, b.byteOffset + b.length) as ArrayBuffer);
  try {
    const info = await src.getImageInfo();
    res.width = info.size.width;
    res.height = info.size.height;
    let delays: number[] = [];
    try {
      delays = await src.getDelayTimeList();
    } catch (e) {
    }
    let maps: image.PixelMap[] = [];
    try {
      maps = await src.createPixelMapList({});
    } catch (e) {
      maps = [await src.createPixelMap({ editable: true })];
    }
    try {
      const loop = await src.getImageProperty(image.PropertyKey.GIF_LOOP_COUNT);
      res.loop = parseInt(loop) || 0;
    } catch (e) {
    }
    maps.forEach((pm: image.PixelMap, i: number) => {
      res.frames.push(new AnimFrame(pm, delays[i] && delays[i] > 0 ? delays[i] : DEFAULT_FRAME_DELAY));
    });
  } finally {
    await src.release();
  }
  return res;
}

export async function decodeAnimation(uri: string): Promise<AnimData> {
  const b = readFileBytes(uri);
  if (isApngData(b)) {
    return decodeApng(b);
  }
  return decodeWithImageSource(b);
}

// ---------- encoders ----------

async function pack(pm: image.PixelMap, format: string, quality: number): Promise<Uint8Array> {
  const packer = image.createImagePacker();
  try {
    const data = await packer.packToData(pm, { format: format, quality: quality });
    return new Uint8Array(data);
  } finally {
    await packer.release();
  }
}

// ApngEncoder: full-size frames, dispose NONE, blend SOURCE; loop = acTL num_plays (0 = forever)
export async function encodeApng(frames: image.PixelMap[], delaysMs: number[], loop: number): Promise<ArrayBuffer> {
  const o = new Out();
  o.bytes(PNG_SIG);
  let seq = 0;
  let ihdr: Uint8Array | undefined = undefined;
  const w = frames[0].getImageInfoSync().size.width;
  const h = frames[0].getImageInfoSync().size.height;
  for (let i = 0; i < frames.length; i++) {
    const chunks = pngChunks(await pack(frames[i], 'image/png', 100));
    if (i === 0) {
      ihdr = chunks.find((c: Chunk) => c.type === 'IHDR')?.data;
      writeChunk(o, 'IHDR', ihdr!);
      const ac = new Out();
      ac.u32be(frames.length);
      ac.u32be(Math.max(0, loop));
      writeChunk(o, 'acTL', new Uint8Array(ac.result()));
      for (const c of chunks) {
        if (c.type === 'PLTE' || c.type === 'tRNS' || c.type === 'sRGB' || c.type === 'gAMA' || c.type === 'iCCP') {
          writeChunk(o, c.type, c.data);
        }
      }
    }
    const fc = new Out();
    fc.u32be(seq++);
    fc.u32be(w);
    fc.u32be(h);
    fc.u32be(0);
    fc.u32be(0);
    fc.u16be(Math.max(0, Math.min(65535, Math.round(delaysMs[i] ?? DEFAULT_FRAME_DELAY))));
    fc.u16be(1000);
    fc.u8(0);
    fc.u8(0);
    writeChunk(o, 'fcTL', new Uint8Array(fc.result()));
    for (const c of chunks) {
      if (c.type !== 'IDAT') {
        continue;
      }
      if (i === 0) {
        writeChunk(o, 'IDAT', c.data);
      } else {
        const fd = new Out();
        fd.u32be(seq++);
        fd.bytes(c.data);
        writeChunk(o, 'fdAT', new Uint8Array(fd.result()));
      }
    }
  }
  writeChunk(o, 'IEND', new Uint8Array(0));
  return o.result();
}

// withApngLoopCount: rewrites acTL num_plays
export function setApngLoop(data: ArrayBuffer, loop: number): ArrayBuffer {
  const b = new Uint8Array(data.slice(0));
  let o = 8;
  while (o + 12 <= b.length) {
    const len = u32be(b, o);
    if (ascii(b, o + 4, 4) === 'acTL') {
      const v = Math.max(0, loop);
      b[o + 12] = (v >>> 24) & 255;
      b[o + 13] = (v >>> 16) & 255;
      b[o + 14] = (v >>> 8) & 255;
      b[o + 15] = v & 255;
      const crc = crc32([b.subarray(o + 4, o + 8 + len)]);
      b[o + 8 + len] = (crc >>> 24) & 255;
      b[o + 9 + len] = (crc >>> 16) & 255;
      b[o + 10 + len] = (crc >>> 8) & 255;
      b[o + 11 + len] = crc & 255;
      break;
    }
    o += 12 + len;
  }
  return b.buffer;
}

// AnimatedWebpEncoder: VP8X (animation + alpha) + ANIM (background, loop) + one ANMF per frame (no blending)
export async function encodeAnimatedWebp(frames: image.PixelMap[], delaysMs: number[], loop: number,
  quality: number, background: number = 0): Promise<ArrayBuffer> {
  const w = frames[0].getImageInfoSync().size.width;
  const h = frames[0].getImageInfoSync().size.height;
  const body = new Out();
  body.ascii('WEBP');
  // VP8X
  body.ascii('VP8X');
  body.u32le(10);
  body.u8(0x02 | 0x10);
  body.u8(0);
  body.u8(0);
  body.u8(0);
  body.u24le(w - 1);
  body.u24le(h - 1);
  // ANIM: background colour as B, G, R, A + loop count
  body.ascii('ANIM');
  body.u32le(6);
  body.u8(background & 255);
  body.u8((background >>> 8) & 255);
  body.u8((background >>> 16) & 255);
  body.u8((background >>> 24) & 255);
  body.u16le(Math.max(0, Math.min(65535, loop)));
  for (let i = 0; i < frames.length; i++) {
    const webp = await pack(frames[i], 'image/webp', Math.max(1, Math.min(100, quality)));
    // the frame's image chunks (ALPH + VP8, or VP8 / VP8L)
    const parts = new Out();
    let o = 12;
    while (o + 8 <= webp.length) {
      const t = ascii(webp, o, 4);
      const len = u32le(webp, o + 4);
      const padded = len + (len & 1);
      if (t === 'ALPH' || t === 'VP8 ' || t === 'VP8L') {
        parts.bytes(webp.subarray(o, Math.min(webp.length, o + 8 + padded)));
      }
      o += 8 + padded;
    }
    const data = new Uint8Array(parts.result());
    const fw = frames[i].getImageInfoSync().size.width;
    const fh = frames[i].getImageInfoSync().size.height;
    body.ascii('ANMF');
    body.u32le(16 + data.length);
    body.u24le(0);
    body.u24le(0);
    body.u24le(fw - 1);
    body.u24le(fh - 1);
    body.u24le(Math.max(0, Math.min(0xFFFFFF, Math.round(delaysMs[i] ?? DEFAULT_FRAME_DELAY))));
    body.u8(0x02);
    body.bytes(data);
  }
  const out = new Out();
  out.ascii('RIFF');
  out.u32le(body.len);
  out.bytes(new Uint8Array(body.result()));
  return out.result();
}

// ---------- frame helpers ----------

// Bitmap.placeOnAnimationCanvas: centred on a w x h transparent canvas, scaled to fit when asked
export async function placeOnCanvas(src: image.PixelMap, w: number, h: number, scaleToFit: boolean):
  Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  if (s.width === w && s.height === h) {
    return src;
  }
  const k = scaleToFit ? Math.min(w / s.width, h / s.height) : 1;
  const tw = s.width * k;
  const th = s.height * k;
  const out = await newPixelMap(w, h);
  const r: common2D.Rect = { left: (w - tw) / 2, top: (h - th) / 2, right: (w + tw) / 2, bottom: (h + th) / 2 };
  new drawing.Canvas(out).drawImageRect(src, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  return out;
}

// ScaleImage(Flexible) then CenterCrop on a transparent w x h canvas (createApngFromImageUris)
export async function fitCrop(src: image.PixelMap, w: number, h: number): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  const k = Math.max(w / s.width, h / s.height);
  const tw = s.width * k;
  const th = s.height * k;
  const out = await newPixelMap(w, h);
  const r: common2D.Rect = { left: (w - tw) / 2, top: (h - th) / 2, right: (w + tw) / 2, bottom: (h + th) / 2 };
  new drawing.Canvas(out).drawImageRect(src, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  return out;
}

// GifEncoder frame placement: scaled to fit (imageGetter size) and drawn at 0,0 on the canvas
export async function fitTopLeft(src: image.PixelMap, w: number, h: number): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  const k = Math.min(1, Math.min(w / s.width, h / s.height));
  const tw = s.width * k;
  const th = s.height * k;
  const out = await newPixelMap(w, h);
  const r: common2D.Rect = { left: 0, top: 0, right: tw, bottom: th };
  new drawing.Canvas(out).drawImageRect(src, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  return out;
}

// GIF crossfade: `next` drawn under `frame` faded to `alpha`
export async function crossfadeFrame(frame: image.PixelMap, next: image.PixelMap, alpha: number):
  Promise<image.PixelMap> {
  const s = frame.getImageInfoSync().size;
  const out = await newPixelMap(s.width, s.height);
  const c = new drawing.Canvas(out);
  const r: common2D.Rect = { left: 0, top: 0, right: s.width, bottom: s.height };
  c.drawImageRect(next, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  const brush = new drawing.Brush();
  brush.setAlpha(alpha);
  c.attachBrush(brush);
  c.drawImageRect(frame, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  c.detachBrush();
  return out;
}

// transformForMerge
export function transformForMerge(frames: AnimFrame[], reverse: boolean, boomerang: boolean): AnimFrame[] {
  const t = reverse ? frames.slice().reverse() : frames;
  if (boomerang && t.length > 1) {
    return t.concat(t.slice(0, t.length - 1).reverse());
  }
  return t;
}
