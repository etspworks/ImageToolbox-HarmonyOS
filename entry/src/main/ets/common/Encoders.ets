// Encoders for the source's image formats the HarmonyOS ImagePacker can't write (the source writes them with its
// own native encoders): BMP, QOI, ICO, TIFF, GIF. Pixels come from readPixels(area) = BGRA_8888.
import { image } from '@kit.ImageKit';

export class Rgba {
  w: number = 0;
  h: number = 0;
  data: Uint8Array = new Uint8Array(0); // RGBA, straight alpha
}

function readRgba(pm: image.PixelMap): Rgba {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(w * h * 4);
  pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  return rgbaFromBgra(buf, w, h, info.alphaType === image.AlphaType.PREMUL);
}

// readPixels' BGRA (maybe premultiplied) -> straight RGBA; pure, so it runs in a TaskPool worker (EncodeTask)
export function rgbaFromBgra(buf: ArrayBuffer, w: number, h: number, premul: boolean): Rgba {
  const src = new Uint8Array(buf);
  const out = new Uint8Array(w * h * 4);
  for (let i = 0; i < w * h * 4; i += 4) {
    const a = src[i + 3];
    let r = src[i + 2];
    let g = src[i + 1];
    let b = src[i];
    if (premul && a > 0 && a < 255) {
      r = Math.min(255, Math.round(r * 255 / a));
      g = Math.min(255, Math.round(g * 255 / a));
      b = Math.min(255, Math.round(b * 255 / a));
    }
    out[i] = r;
    out[i + 1] = g;
    out[i + 2] = b;
    out[i + 3] = a;
  }
  const res = new Rgba();
  res.w = w;
  res.h = h;
  res.data = out;
  return res;
}

class Bytes {
  buf: Uint8Array = new Uint8Array(1024);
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
    this.buf[this.len++] = v & 0xff;
  }

  u16le(v: number): void {
    this.u8(v);
    this.u8(v >> 8);
  }

  u32le(v: number): void {
    this.u16le(v & 0xffff);
    this.u16le((v >>> 16) & 0xffff);
  }

  u32be(v: number): void {
    this.u8(v >>> 24);
    this.u8(v >>> 16);
    this.u8(v >>> 8);
    this.u8(v);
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

// BMP: 32-bit BI_BITFIELDS (BGRA) top-down
export function encodeBmp(pm: image.PixelMap): ArrayBuffer {
  return bmpFromRgba(readRgba(pm));
}

export function bmpFromRgba(p: Rgba): ArrayBuffer {
  const o = new Bytes();
  const header = 14 + 108;
  const dataSize = p.w * p.h * 4;
  o.ensure(header + dataSize);
  o.ascii('BM');
  o.u32le(header + dataSize);
  o.u32le(0);
  o.u32le(header);
  o.u32le(108); // BITMAPV4HEADER
  o.u32le(p.w);
  o.u32le((-p.h) >>> 0);
  o.u16le(1);
  o.u16le(32);
  o.u32le(3); // BI_BITFIELDS
  o.u32le(dataSize);
  o.u32le(2835);
  o.u32le(2835);
  o.u32le(0);
  o.u32le(0);
  o.u32le(0x00ff0000);
  o.u32le(0x0000ff00);
  o.u32le(0x000000ff);
  o.u32le(0xff000000);
  o.ascii('BGRs');
  for (let i = 0; i < 48; i++) {
    o.u8(0);
  }
  // pixel rows straight into the pre-sized buffer (a call per byte froze the UI on large images)
  const out = o.buf;
  let k = o.len;
  const d = p.data;
  for (let i = 0; i < dataSize; i += 4) {
    out[k++] = d[i + 2];
    out[k++] = d[i + 1];
    out[k++] = d[i];
    out[k++] = d[i + 3];
  }
  o.len = k;
  return o.result();
}

// QOI (qoiformat.org reference encoder)
export function encodeQoi(pm: image.PixelMap): ArrayBuffer {
  return qoiFromRgba(readRgba(pm));
}

export function qoiFromRgba(p: Rgba): ArrayBuffer {
  const o = new Bytes();
  o.ascii('qoif');
  o.u32be(p.w);
  o.u32be(p.h);
  o.u8(4);
  o.u8(0);
  const index = new Uint8Array(64 * 4);
  let pr = 0;
  let pg = 0;
  let pb = 0;
  let pa = 255;
  let run = 0;
  const total = p.w * p.h * 4;
  for (let i = 0; i < total; i += 4) {
    const r = p.data[i];
    const g = p.data[i + 1];
    const b = p.data[i + 2];
    const a = p.data[i + 3];
    if (r === pr && g === pg && b === pb && a === pa) {
      run++;
      if (run === 62 || i === total - 4) {
        o.u8(0xc0 | (run - 1));
        run = 0;
      }
      continue;
    }
    if (run > 0) {
      o.u8(0xc0 | (run - 1));
      run = 0;
    }
    const hp = ((r * 3 + g * 5 + b * 7 + a * 11) % 64) * 4;
    if (index[hp] === r && index[hp + 1] === g && index[hp + 2] === b && index[hp + 3] === a) {
      o.u8(hp / 4);
    } else {
      index[hp] = r;
      index[hp + 1] = g;
      index[hp + 2] = b;
      index[hp + 3] = a;
      if (a === pa) {
        const vr = ((r - pr + 384) % 256) - 128;
        const vg = ((g - pg + 384) % 256) - 128;
        const vb = ((b - pb + 384) % 256) - 128;
        const vgr = vr - vg;
        const vgb = vb - vg;
        if (vr > -3 && vr < 2 && vg > -3 && vg < 2 && vb > -3 && vb < 2) {
          o.u8(0x40 | ((vr + 2) << 4) | ((vg + 2) << 2) | (vb + 2));
        } else if (vgr > -9 && vgr < 8 && vg > -33 && vg < 32 && vgb > -9 && vgb < 8) {
          o.u8(0x80 | (vg + 32));
          o.u8(((vgr + 8) << 4) | (vgb + 8));
        } else {
          o.u8(0xfe);
          o.u8(r);
          o.u8(g);
          o.u8(b);
        }
      } else {
        o.u8(0xff);
        o.u8(r);
        o.u8(g);
        o.u8(b);
        o.u8(a);
      }
    }
    pr = r;
    pg = g;
    pb = b;
    pa = a;
  }
  for (let i = 0; i < 7; i++) {
    o.u8(0);
  }
  o.u8(1);
  return o.result();
}

// ICO with one PNG-compressed entry (at most 256 x 256; the caller scales down)
export function encodeIcoFromPng(png: ArrayBuffer, w: number, h: number): ArrayBuffer {
  const o = new Bytes();
  o.u16le(0);
  o.u16le(1);
  o.u16le(1);
  o.u8(w >= 256 ? 0 : w);
  o.u8(h >= 256 ? 0 : h);
  o.u8(0);
  o.u8(0);
  o.u16le(1);
  o.u16le(32);
  o.u32le(png.byteLength);
  o.u32le(6 + 16);
  o.bytes(new Uint8Array(png));
  return o.result();
}

// TIFF: little-endian, uncompressed RGBA, one strip
export function encodeTiff(pm: image.PixelMap): ArrayBuffer {
  return tiffFromRgba(readRgba(pm));
}

export function tiffFromRgba(p: Rgba): ArrayBuffer {
  const o = new Bytes();
  const dataSize = p.w * p.h * 4;
  const entries = 11;
  const ifdOffset = 8 + dataSize;
  const extra = ifdOffset + 2 + entries * 12 + 4; // BitsPerSample values (4 x u16)
  o.ascii('II');
  o.u16le(42);
  o.u32le(ifdOffset);
  o.bytes(p.data);
  o.u16le(entries);
  const tag = (t: number, type: number, count: number, value: number): void => {
    o.u16le(t);
    o.u16le(type);
    o.u32le(count);
    if (type === 3 && count === 1) {
      o.u16le(value);
      o.u16le(0);
    } else {
      o.u32le(value);
    }
  };
  tag(256, 4, 1, p.w);
  tag(257, 4, 1, p.h);
  tag(258, 3, 4, extra);
  tag(259, 3, 1, 1);
  tag(262, 3, 1, 2);
  tag(273, 4, 1, 8);
  tag(277, 3, 1, 4);
  tag(278, 4, 1, p.h);
  tag(279, 4, 1, dataSize);
  tag(284, 3, 1, 1);
  tag(338, 3, 1, 2); // ExtraSamples: unassociated alpha
  o.u32le(0);
  o.u16le(8);
  o.u16le(8);
  o.u16le(8);
  o.u16le(8);
  return o.result();
}

// TiffCompressionScheme ordinals (Quality.Tiff.compressionScheme): NONE, CCITTRLE, CCITTFAX3, CCITTFAX4, LZW, JPEG,
// PACKBITS, DEFLATE, ADOBE_DEFLATE
export const TIFF_NONE = 0;
export const TIFF_LZW = 4;
export const TIFF_JPEG = 5;
export const TIFF_PACKBITS = 6;
export const TIFF_DEFLATE = 7;
export const TIFF_ADOBE_DEFLATE = 8;

// a one-strip TIFF around already compressed data: `samples` 3 (RGB) or 4 (RGBA, unassociated alpha);
// compression = the TIFF tag value; YCbCr (JPEG) adds YCbCrSubSampling 2 x 2
export function tiffContainer(w: number, h: number, samples: number, data: Uint8Array, compression: number,
  photometric: number): ArrayBuffer {
  const o = new Bytes();
  const ycc = photometric === 6;
  const entries = 10 + (samples === 4 ? 1 : 0) + (ycc ? 1 : 0);
  const ifdOffset = 8 + data.length + (data.length % 2);
  const extra = ifdOffset + 2 + entries * 12 + 4;
  o.ascii('II');
  o.u16le(42);
  o.u32le(ifdOffset);
  o.bytes(data);
  if (data.length % 2 === 1) {
    o.bytes(new Uint8Array(1));
  }
  o.u16le(entries);
  const tag = (t: number, type: number, count: number, value: number, value2?: number): void => {
    o.u16le(t);
    o.u16le(type);
    o.u32le(count);
    if (type === 3 && count === 1) {
      o.u16le(value);
      o.u16le(0);
    } else if (type === 3 && count === 2) {
      o.u16le(value);
      o.u16le(value2 ?? 0);
    } else {
      o.u32le(value);
    }
  };
  tag(256, 4, 1, w);
  tag(257, 4, 1, h);
  tag(258, 3, samples, extra);
  tag(259, 3, 1, compression);
  tag(262, 3, 1, photometric);
  tag(273, 4, 1, 8);
  tag(277, 3, 1, samples);
  tag(278, 4, 1, h);
  tag(279, 4, 1, data.length);
  tag(284, 3, 1, 1);
  if (samples === 4) {
    tag(338, 3, 1, 2); // ExtraSamples: unassociated alpha
  }
  if (ycc) {
    tag(530, 3, 2, 2, 2); // YCbCrSubSampling
  }
  o.u32le(0);
  for (let i = 0; i < samples; i++) {
    o.u16le(8);
  }
  return o.result();
}

// TIFF LZW (MSB-first codes, Clear 256, EOI 257, written like libtiff's LZWEncode)
export function tiffLzw(src: Uint8Array): Uint8Array {
  const out: number[] = [];
  let acc = 0;
  let nacc = 0;
  let width = 9;
  const put = (code: number): void => {
    acc = (acc << width) | code;
    nacc += width;
    while (nacc >= 8) {
      out.push((acc >>> (nacc - 8)) & 0xff);
      nacc -= 8;
    }
    acc &= (1 << nacc) - 1;
  };
  let dict = new Map<number, number>();
  let next = 258;
  put(256);
  if (src.length === 0) {
    put(257);
  } else {
    let cur = src[0];
    for (let i = 1; i < src.length; i++) {
      const b = src[i];
      const key = cur * 256 + b;
      const hit = dict.get(key);
      if (hit !== undefined) {
        cur = hit;
        continue;
      }
      put(cur);
      dict.set(key, next);
      next++;
      // libtiff's encoder: the width grows once the next free code passes the current max code (the decoder
      // lags one entry behind, which is the "early change")
      if (next === 512) {
        width = 10;
      } else if (next === 1024) {
        width = 11;
      } else if (next === 2048) {
        width = 12;
      }
      if (next === 4094) {
        put(256);
        dict = new Map<number, number>();
        next = 258;
        width = 9;
      }
      cur = b;
    }
    put(cur);
    put(257);
  }
  if (nacc > 0) {
    out.push((acc << (8 - nacc)) & 0xff);
  }
  return new Uint8Array(out);
}

// PackBits, one run per row (the TIFF 6.0 rule: runs never cross rows)
export function tiffPackBits(src: Uint8Array, rowBytes: number): Uint8Array {
  const out: number[] = [];
  for (let r = 0; r < src.length; r += rowBytes) {
    const end = Math.min(src.length, r + rowBytes);
    let i = r;
    while (i < end) {
      let run = 1;
      while (i + run < end && run < 128 && src[i + run] === src[i]) {
        run++;
      }
      if (run >= 2) {
        out.push((257 - run) & 0xff, src[i]);
        i += run;
        continue;
      }
      let lit = 1;
      while (i + lit < end && lit < 128 && !(i + lit + 1 < end && src[i + lit] === src[i + lit + 1])) {
        lit++;
      }
      out.push(lit - 1);
      for (let k = 0; k < lit; k++) {
        out.push(src[i + k]);
      }
      i += lit;
    }
  }
  return new Uint8Array(out);
}

// GIF89a: 256-colour palette (median cut on 5-bit channels), 1-bit transparency, LZW
export function encodeGif(pm: image.PixelMap): ArrayBuffer {
  return gifFromRgba(readRgba(pm));
}

export function gifFromRgba(p: Rgba): ArrayBuffer {
  const q = quantizeGif(p);
  // one global colour table
  const bits = q.bits;
  const o = new Bytes();
  o.ascii('GIF89a');
  o.u16le(p.w);
  o.u16le(p.h);
  o.u8(0x80 | ((bits - 1) << 4) | (bits - 1));
  o.u8(0);
  o.u8(0);
  for (let i = 0; i < (1 << bits); i++) {
    o.u8(q.palette[i * 3] ?? 0);
    o.u8(q.palette[i * 3 + 1] ?? 0);
    o.u8(q.palette[i * 3 + 2] ?? 0);
  }
  if (q.transparentIndex >= 0) {
    o.u8(0x21);
    o.u8(0xf9);
    o.u8(4);
    o.u8(1);
    o.u16le(0);
    o.u8(q.transparentIndex);
    o.u8(0);
  }
  o.u8(0x2c);
  o.u16le(0);
  o.u16le(0);
  o.u16le(p.w);
  o.u16le(p.h);
  o.u8(0);
  const minCode = Math.max(2, bits);
  o.u8(minCode);
  lzw(q.idx, minCode, o);
  o.u8(0x3b);
  return o.result();
}

class GifQuant {
  palette: number[] = [];
  idx: Uint8Array = new Uint8Array(0);
  bits: number = 1;
  transparentIndex: number = -1;
}

// 15-bit colour (5 bits per channel) of the opaque pixel at byte offset i
function rgb15(d: Uint8Array, i: number): number {
  return ((d[i] >> 3) << 10) | ((d[i + 1] >> 3) << 5) | (d[i + 2] >> 3);
}

// median cut on 5-bit channels, 1-bit transparency. Typed arrays throughout: an Int32Array histogram of the 32768
// colours, boxes as ranges of one colour array with their widest channel cached (computed once per box, not per
// split), a counting sort by that channel to split, and a colour -> palette index table.
function quantizeGif(p: Rgba): GifQuant {
  const n = p.w * p.h;
  const d = p.data;
  const hist = new Int32Array(32768);
  let hasAlpha = false;
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    if (d[o + 3] < 128) {
      hasAlpha = true;
    } else {
      hist[rgb15(d, o)]++;
    }
  }
  let count = 0;
  for (let c = 0; c < 32768; c++) {
    if (hist[c] > 0) {
      count++;
    }
  }
  const colors = new Int32Array(count);
  let ci = 0;
  for (let c = 0; c < 32768; c++) {
    if (hist[c] > 0) {
      colors[ci++] = c;
    }
  }
  const maxColors = hasAlpha ? 255 : 256;
  // box b covers colors[bStart[b] .. bEnd[b]); bRange / bCh: its widest channel's range and that channel
  const bStart = new Int32Array(maxColors);
  const bEnd = new Int32Array(maxColors);
  const bRange = new Int32Array(maxColors);
  const bCh = new Int32Array(maxColors);
  const measure = (b: number): void => {
    let r0 = 31;
    let r1 = 0;
    let g0 = 31;
    let g1 = 0;
    let b0 = 31;
    let b1 = 0;
    for (let k = bStart[b]; k < bEnd[b]; k++) {
      const c = colors[k];
      const r = c >> 10;
      const g = (c >> 5) & 31;
      const bl = c & 31;
      r0 = r < r0 ? r : r0;
      r1 = r > r1 ? r : r1;
      g0 = g < g0 ? g : g0;
      g1 = g > g1 ? g : g1;
      b0 = bl < b0 ? bl : b0;
      b1 = bl > b1 ? bl : b1;
    }
    let range = r1 - r0;
    let chn = 0;
    if (g1 - g0 > range) {
      range = g1 - g0;
      chn = 1;
    }
    if (b1 - b0 > range) {
      range = b1 - b0;
      chn = 2;
    }
    bRange[b] = bEnd[b] - bStart[b] < 2 ? 0 : range;
    bCh[b] = chn;
  };
  let boxes = 0;
  if (count > 0) {
    bStart[0] = 0;
    bEnd[0] = count;
    measure(0);
    boxes = 1;
  }
  const tmp = new Int32Array(count);
  const buckets = new Int32Array(33);
  while (boxes < maxColors) {
    let best = -1;
    let bestRange = 0;
    for (let b = 0; b < boxes; b++) {
      if (bRange[b] > bestRange) {
        bestRange = bRange[b];
        best = b;
      }
    }
    if (best < 0) {
      break;
    }
    // counting sort of the box by its widest channel, then split at the median colour
    const s = bStart[best];
    const e = bEnd[best];
    const shift = 10 - bCh[best] * 5;
    buckets.fill(0);
    for (let k = s; k < e; k++) {
      buckets[((colors[k] >> shift) & 31) + 1]++;
    }
    for (let v = 1; v < 33; v++) {
      buckets[v] += buckets[v - 1];
    }
    for (let k = s; k < e; k++) {
      const c = colors[k];
      tmp[buckets[(c >> shift) & 31]++] = c;
    }
    colors.set(tmp.subarray(0, e - s), s);
    const mid = s + Math.floor((e - s) / 2);
    bEnd[best] = mid;
    bStart[boxes] = mid;
    bEnd[boxes] = e;
    measure(best);
    measure(boxes);
    boxes++;
  }
  const q = new GifQuant();
  // colour -> palette index
  const lookup = new Uint8Array(32768);
  for (let b = 0; b < boxes; b++) {
    let r = 0;
    let g = 0;
    let bl = 0;
    let wsum = 0;
    for (let k = bStart[b]; k < bEnd[b]; k++) {
      const c = colors[k];
      const w = hist[c];
      r += (c >> 10) * w;
      g += ((c >> 5) & 31) * w;
      bl += (c & 31) * w;
      wsum += w;
      lookup[c] = b;
    }
    q.palette.push(Math.round(r / wsum * 255 / 31), Math.round(g / wsum * 255 / 31), Math.round(bl / wsum * 255 / 31));
  }
  q.transparentIndex = hasAlpha ? boxes : -1;
  if (hasAlpha) {
    q.palette.push(0, 0, 0);
  }
  while ((1 << q.bits) < Math.max(2, q.palette.length / 3)) {
    q.bits++;
  }
  q.idx = new Uint8Array(n);
  const idx = q.idx;
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    idx[i] = d[o + 3] < 128 ? q.transparentIndex : lookup[rgb15(d, o)];
  }
  return q;
}

// straight-alpha RGBA bytes of a pixel map (UI thread; the encoding then runs in a worker: GifTask.ets)
export function rgbaBytes(pm: image.PixelMap): ArrayBuffer {
  const p = readRgba(pm);
  return p.data.buffer.slice(0, p.w * p.h * 4) as ArrayBuffer;
}

// Animated GIF89a header (GifEncoder: logical screen w x h, no global table) and the NETSCAPE2.0 loop extension
// (loop = repeat count, 0 = forever, < 0 = none)
export function gifAnimHeader(w: number, h: number, loop: number): ArrayBuffer {
  const o = new Bytes();
  o.ascii('GIF89a');
  o.u16le(w);
  o.u16le(h);
  o.u8(0);
  o.u8(0);
  o.u8(0);
  if (loop >= 0) {
    o.u8(0x21);
    o.u8(0xff);
    o.u8(11);
    o.ascii('NETSCAPE2.0');
    o.u8(3);
    o.u8(1);
    o.u16le(loop);
    o.u8(0);
  }
  return o.result();
}

// one animation frame (graphic control extension, image descriptor, local colour table, LZW data) from
// readPixels' BGRA: frames are independent, so GifTask encodes them in parallel and concatenates the chunks
export function gifFrameChunk(bgra: ArrayBuffer, w: number, h: number, premul: boolean, delayMs: number,
  dispose: number): ArrayBuffer {
  const p = rgbaFromBgra(bgra, w, h, premul);
  const q = quantizeGif(p);
  const delayCs = Math.max(0, Math.round(delayMs / 10));
  const o = new Bytes();
  o.ensure(p.w * p.h + 1024);
  o.u8(0x21);
  o.u8(0xf9);
  o.u8(4);
  o.u8(((dispose & 7) << 2) | (q.transparentIndex >= 0 ? 1 : 0));
  o.u16le(delayCs);
  o.u8(q.transparentIndex >= 0 ? q.transparentIndex : 0);
  o.u8(0);
  o.u8(0x2c);
  o.u16le(0);
  o.u16le(0);
  o.u16le(p.w);
  o.u16le(p.h);
  o.u8(0x80 | (q.bits - 1));
  for (let i = 0; i < (1 << q.bits); i++) {
    o.u8(q.palette[i * 3] ?? 0);
    o.u8(q.palette[i * 3 + 1] ?? 0);
    o.u8(q.palette[i * 3 + 2] ?? 0);
  }
  const minCode = Math.max(2, q.bits);
  o.u8(minCode);
  lzw(q.idx, minCode, o);
  return o.result();
}

// GIF LZW with variable code size (minCode + 1 .. 12 bits), a clear code when the table is full, data in 255-byte
// sub-blocks. The string table is an open-addressing hash (5003 slots, the classic compress / GifEncoder layout)
// on typed arrays instead of a Map, and the bytes go out through a fixed 255-byte block buffer.
const LZW_HSIZE = 5003;

function lzw(data: Uint8Array, minCode: number, o: Bytes): void {
  const clear = 1 << minCode;
  const eoi = clear + 1;
  let codeSize = minCode + 1;
  let next = eoi + 1;
  const htab = new Int32Array(LZW_HSIZE).fill(-1);
  const codetab = new Int32Array(LZW_HSIZE);
  const block = new Uint8Array(256);
  let blockLen = 0;
  let cur = 0;
  let curBits = 0;
  // worst case: 12 bits per pixel plus one length byte per 255
  o.ensure(Math.ceil(data.length * 1.5) + Math.ceil(data.length / 170) + 16);
  const flushBlock = (): void => {
    if (blockLen > 0) {
      o.u8(blockLen);
      o.bytes(block.subarray(0, blockLen));
      blockLen = 0;
    }
  };
  const emit = (code: number): void => {
    cur |= code << curBits;
    curBits += codeSize;
    while (curBits >= 8) {
      block[blockLen++] = cur & 0xff;
      cur >>>= 8;
      curBits -= 8;
      if (blockLen === 255) {
        flushBlock();
      }
    }
  };
  emit(clear);
  let prefix = data.length > 0 ? data[0] : 0;
  for (let i = 1; i < data.length; i++) {
    const k = data[i];
    const key = (k << 12) + prefix;
    let h = (k << 4) ^ prefix;
    let found = -1;
    if (htab[h] === key) {
      found = codetab[h];
    } else if (htab[h] >= 0) {
      const disp = h === 0 ? 1 : LZW_HSIZE - h;
      do {
        h -= disp;
        if (h < 0) {
          h += LZW_HSIZE;
        }
        if (htab[h] === key) {
          found = codetab[h];
          break;
        }
      } while (htab[h] >= 0);
    }
    if (found >= 0) {
      prefix = found;
      continue;
    }
    emit(prefix);
    if (next < 4096) {
      // h is the empty slot the probe stopped at
      htab[h] = key;
      codetab[h] = next++;
      if (next > (1 << codeSize) && codeSize < 12) {
        codeSize++;
      }
    } else {
      emit(clear);
      htab.fill(-1);
      codeSize = minCode + 1;
      next = eoi + 1;
    }
    prefix = k;
  }
  emit(prefix);
  emit(eoi);
  if (curBits > 0) {
    block[blockLen++] = cur & 0xff;
  }
  flushBlock();
  o.u8(0);
}
