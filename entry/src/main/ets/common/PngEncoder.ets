// PNG compression types of the source's ImageFormat.Png group (Lossless / Lossy / OxiPNG / ImageQuant). The source
// writes them with its native encoders (libimagequant-style quantisation, OxiPNG optimisation); here:
//  - Lossy: median-cut quantisation to `maxColors` (2..1024) colours, deflate level from the effort (0..9);
//    up to 256 colours -> palette PNG (PLTE + tRNS, packed bit depth), above -> RGBA with the reduced colours
//  - OxiPNG: lossless re-encoding: palette when the image has at most 256 colours, grey / RGB when there is no
//    colour / alpha, adaptive row filters and stronger deflate with the effort (0..6)
//  - ImageQuant: palette quantisation (at most 256 colours) whose size follows the quality (0..100), with
//    Floyd-Steinberg dithering like libimagequant
// The pixel work (quantise, map, filter) runs in a TaskPool worker (PngTask.ets); zlib deflates the rows.
// ImageQuant's quantise + map + pack runs in C++ (libitbnative pngQuant, cpp/png_quant.cpp: the same output byte for
// byte); the ArkTS functions below are its fallback and the Lossy path.
import { zlib } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import native from 'libitbnative.so';

export const PNG_LOSSY = 1;
export const PNG_OXI = 2;
export const PNG_QUANT = 3;

const KEY_BITS = 19;

function keyOf(r: number, g: number, b: number, a: number): number {
  return ((r >> 3) << 14) | ((g >> 3) << 9) | ((b >> 3) << 4) | (a >> 4);
}

class Box {
  keys: number[] = [];
  count: number = 0;
}

function chOf(k: number, c: number): number {
  // 5-bit channels; alpha (4 bits) doubled so every channel spans 0..31
  if (c === 0) {
    return (k >> 14) & 31;
  }
  if (c === 1) {
    return (k >> 9) & 31;
  }
  if (c === 2) {
    return (k >> 4) & 31;
  }
  return (k & 15) * 2;
}

// median cut on the 19-bit RGBA histogram; returns palette (RGBA bytes) and key -> palette index
class Quant {
  palette: Uint8Array = new Uint8Array(0);
  size: number = 0;
  lookup: Int16Array = new Int16Array(0);
}

function medianCut(px: Uint8Array, n: number, maxColors: number): Quant {
  const hist = new Uint32Array(1 << KEY_BITS);
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    hist[keyOf(px[o], px[o + 1], px[o + 2], px[o + 3])]++;
  }
  const first = new Box();
  for (let k = 0; k < hist.length; k++) {
    if (hist[k] > 0) {
      first.keys.push(k);
      first.count += hist[k];
    }
  }
  const boxes: Box[] = [first];
  while (boxes.length < maxColors) {
    let best = -1;
    let bestScore = 0;
    let bestCh = 0;
    for (let bi = 0; bi < boxes.length; bi++) {
      const b = boxes[bi];
      if (b.keys.length < 2) {
        continue;
      }
      for (let c = 0; c < 4; c++) {
        let mn = 31;
        let mx = 0;
        for (const k of b.keys) {
          const v = chOf(k, c);
          mn = Math.min(mn, v);
          mx = Math.max(mx, v);
        }
        // weight the range by the population so busy boxes split first
        const score = (mx - mn) * Math.sqrt(b.count);
        if (score > bestScore) {
          bestScore = score;
          best = bi;
          bestCh = c;
        }
      }
    }
    if (best < 0) {
      break;
    }
    const b = boxes[best];
    const c = bestCh;
    b.keys.sort((x: number, y: number) => chOf(x, c) - chOf(y, c));
    // weighted median
    let acc = 0;
    let cut = 1;
    for (let i = 0; i < b.keys.length - 1; i++) {
      acc += hist[b.keys[i]];
      if (acc * 2 >= b.count) {
        cut = i + 1;
        break;
      }
      cut = i + 1;
    }
    const left = new Box();
    const right = new Box();
    left.keys = b.keys.slice(0, cut);
    right.keys = b.keys.slice(cut);
    left.keys.forEach((k: number) => {
      left.count += hist[k];
    });
    right.count = b.count - left.count;
    boxes.splice(best, 1, left, right);
  }
  const q = new Quant();
  q.size = boxes.length;
  q.lookup = new Int16Array(1 << KEY_BITS);
  boxes.forEach((b: Box, bi: number) => {
    b.keys.forEach((k: number) => {
      q.lookup[k] = bi;
    });
  });
  // exact colour averages per box
  const sums = new Float64Array(q.size * 5);
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    const bi = q.lookup[keyOf(px[o], px[o + 1], px[o + 2], px[o + 3])];
    sums[bi * 5] += px[o];
    sums[bi * 5 + 1] += px[o + 1];
    sums[bi * 5 + 2] += px[o + 2];
    sums[bi * 5 + 3] += px[o + 3];
    sums[bi * 5 + 4] += 1;
  }
  q.palette = new Uint8Array(q.size * 4);
  for (let bi = 0; bi < q.size; bi++) {
    const cnt = Math.max(1, sums[bi * 5 + 4]);
    for (let c = 0; c < 4; c++) {
      q.palette[bi * 4 + c] = Math.round(sums[bi * 5 + c] / cnt);
    }
  }
  return q;
}

function nearest(pal: Uint8Array, size: number, r: number, g: number, b: number, a: number): number {
  let best = 0;
  let bd = Number.MAX_VALUE;
  for (let i = 0; i < size; i++) {
    const dr = pal[i * 4] - r;
    const dg = pal[i * 4 + 1] - g;
    const db = pal[i * 4 + 2] - b;
    const da = pal[i * 4 + 3] - a;
    const d = dr * dr * 2 + dg * dg * 4 + db * db + da * da * 3;
    if (d < bd) {
      bd = d;
      best = i;
    }
  }
  return best;
}

// libimagequant's speed (1 slowest/best .. 10 fastest): k-means passes that move each palette colour to the mean
// of the pixels nearest to it (on a sample of at most ~65k pixels)
function refinePalette(px: Uint8Array, n: number, q: Quant, passes: number): void {
  if (passes <= 0 || q.size <= 1) {
    return;
  }
  const stride = Math.max(1, Math.floor(n / 65536));
  const sums = new Float64Array(q.size * 4);
  const counts = new Uint32Array(q.size);
  for (let pass = 0; pass < passes; pass++) {
    sums.fill(0);
    counts.fill(0);
    for (let i = 0; i < n; i += stride) {
      const o = i * 4;
      const k = nearest(q.palette, q.size, px[o], px[o + 1], px[o + 2], px[o + 3]);
      sums[k * 4] += px[o];
      sums[k * 4 + 1] += px[o + 1];
      sums[k * 4 + 2] += px[o + 2];
      sums[k * 4 + 3] += px[o + 3];
      counts[k]++;
    }
    for (let k = 0; k < q.size; k++) {
      if (counts[k] > 0) {
        for (let c = 0; c < 4; c++) {
          q.palette[k * 4 + c] = Math.round(sums[k * 4 + c] / counts[k]);
        }
      }
    }
  }
}

function clamp8(v: number): number {
  return v < 0 ? 0 : (v > 255 ? 255 : Math.round(v));
}

// palette indices for every pixel; dither = Floyd-Steinberg error diffusion
function mapPixels(px: Uint8Array, w: number, h: number, q: Quant, dither: boolean): Uint16Array {
  const n = w * h;
  const out = new Uint16Array(n);
  if (!dither) {
    for (let i = 0; i < n; i++) {
      const o = i * 4;
      out[i] = q.lookup[keyOf(px[o], px[o + 1], px[o + 2], px[o + 3])];
    }
    return out;
  }
  const cache = new Int16Array(1 << KEY_BITS).fill(-1);
  let cur = new Float32Array((w + 2) * 4);
  let next = new Float32Array((w + 2) * 4);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const o = (y * w + x) * 4;
      const e = (x + 1) * 4;
      const r = clamp8(px[o] + cur[e]);
      const g = clamp8(px[o + 1] + cur[e + 1]);
      const b = clamp8(px[o + 2] + cur[e + 2]);
      const a = clamp8(px[o + 3] + cur[e + 3]);
      const k = keyOf(r, g, b, a);
      let idx = cache[k];
      if (idx < 0) {
        idx = nearest(q.palette, q.size, r, g, b, a);
        cache[k] = idx;
      }
      out[y * w + x] = idx;
      for (let c = 0; c < 4; c++) {
        const v = (c === 0 ? r : (c === 1 ? g : (c === 2 ? b : a))) - q.palette[idx * 4 + c];
        cur[e + 4 + c] += v * 7 / 16;
        next[e - 4 + c] += v * 3 / 16;
        next[e + c] += v * 5 / 16;
        next[e + 4 + c] += v / 16;
      }
    }
    const t = cur;
    cur = next;
    next = t;
    next.fill(0);
  }
  return out;
}

function paeth(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) {
    return a;
  }
  return pb <= pc ? b : c;
}

// filter type byte + filtered row for every scanline; adaptive = minimum sum of absolute differences per row
function filterRows(raw: Uint8Array, rowBytes: number, h: number, bpp: number, adaptive: boolean): Uint8Array {
  const out = new Uint8Array((rowBytes + 1) * h);
  const tmp = new Uint8Array(rowBytes);
  for (let y = 0; y < h; y++) {
    const row = raw.subarray(y * rowBytes, (y + 1) * rowBytes);
    const prev = y > 0 ? raw.subarray((y - 1) * rowBytes, y * rowBytes) : new Uint8Array(rowBytes);
    const dst = (rowBytes + 1) * y;
    if (!adaptive) {
      out[dst] = 0;
      out.set(row, dst + 1);
      continue;
    }
    let bestType = 0;
    let bestSum = Number.MAX_VALUE;
    for (let t = 0; t < 5; t++) {
      let sum = 0;
      for (let i = 0; i < rowBytes; i++) {
        const a = i >= bpp ? row[i - bpp] : 0;
        const b = prev[i];
        const c = i >= bpp ? prev[i - bpp] : 0;
        let v = row[i];
        if (t === 1) {
          v = v - a;
        } else if (t === 2) {
          v = v - b;
        } else if (t === 3) {
          v = v - ((a + b) >> 1);
        } else if (t === 4) {
          v = v - paeth(a, b, c);
        }
        v = v & 0xff;
        tmp[i] = v;
        sum += v < 128 ? v : 256 - v;
      }
      if (sum < bestSum) {
        bestSum = sum;
        bestType = t;
        out[dst] = t;
        out.set(tmp, dst + 1);
      }
    }
    out[dst] = bestType;
  }
  return out;
}

function packIndices(idx: Uint16Array, w: number, h: number, bits: number): Uint8Array {
  const rowBytes = Math.ceil(w * bits / 8);
  const out = new Uint8Array(rowBytes * h);
  const perByte = 8 / bits;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const v = idx[y * w + x];
      if (bits === 8) {
        out[y * rowBytes + x] = v;
      } else {
        const bi = y * rowBytes + Math.floor(x / perByte);
        const shift = 8 - bits * (x % perByte + 1);
        out[bi] |= v << shift;
      }
    }
  }
  return out;
}

function bitsFor(colors: number): number {
  if (colors <= 2) {
    return 1;
  }
  if (colors <= 4) {
    return 2;
  }
  return colors <= 16 ? 4 : 8;
}

// Result layout: Int32 [colorType, bitDepth, paletteSize, filteredLength] + palette RGBA + filtered scanlines
function packResult(colorType: number, bitDepth: number, palette: Uint8Array, filtered: Uint8Array): ArrayBuffer {
  const out = new Uint8Array(16 + palette.length + filtered.length);
  const hdr = new DataView(out.buffer);
  hdr.setInt32(0, colorType);
  hdr.setInt32(4, bitDepth);
  hdr.setInt32(8, palette.length / 4);
  hdr.setInt32(12, filtered.length);
  out.set(palette, 16);
  out.set(filtered, 16 + palette.length);
  return out.buffer;
}

function paletteResult(idx: Uint16Array, w: number, h: number, palette: Uint8Array, size: number,
  adaptive: boolean): ArrayBuffer {
  // transparent entries first keeps tRNS short
  const order: number[] = [];
  for (let i = 0; i < size; i++) {
    order.push(i);
  }
  order.sort((x: number, y: number) => palette[x * 4 + 3] - palette[y * 4 + 3]);
  const remap = new Uint16Array(size);
  const pal = new Uint8Array(size * 4);
  order.forEach((old: number, ni: number) => {
    remap[old] = ni;
    pal.set(palette.subarray(old * 4, old * 4 + 4), ni * 4);
  });
  for (let i = 0; i < idx.length; i++) {
    idx[i] = remap[idx[i]];
  }
  const bits = bitsFor(size);
  const raw = packIndices(idx, w, h, bits);
  return packResult(3, bits, pal, filterRows(raw, Math.ceil(w * bits / 8), h, 1, adaptive && bits === 8));
}

// lossless: palette / grey / RGB / RGBA, whichever holds the image exactly
function losslessResult(px: Uint8Array, w: number, h: number, adaptive: boolean): ArrayBuffer {
  const n = w * h;
  let opaque = true;
  let grey = true;
  const colors = new Map<number, number>();
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    if (px[o + 3] !== 255) {
      opaque = false;
    }
    if (px[o] !== px[o + 1] || px[o + 1] !== px[o + 2]) {
      grey = false;
    }
    if (colors.size <= 256) {
      const c = ((px[o] << 24) | (px[o + 1] << 16) | (px[o + 2] << 8) | px[o + 3]) >>> 0;
      if (!colors.has(c)) {
        colors.set(c, colors.size);
      }
    }
  }
  if (colors.size <= 256 && !(grey && opaque && colors.size > 16)) {
    const pal = new Uint8Array(colors.size * 4);
    colors.forEach((i: number, c: number) => {
      pal[i * 4] = (c >>> 24) & 255;
      pal[i * 4 + 1] = (c >>> 16) & 255;
      pal[i * 4 + 2] = (c >>> 8) & 255;
      pal[i * 4 + 3] = c & 255;
    });
    const idx = new Uint16Array(n);
    for (let i = 0; i < n; i++) {
      const o = i * 4;
      idx[i] = colors.get(((px[o] << 24) | (px[o + 1] << 16) | (px[o + 2] << 8) | px[o + 3]) >>> 0) ?? 0;
    }
    return paletteResult(idx, w, h, pal, colors.size, adaptive);
  }
  const ch = grey ? (opaque ? 1 : 2) : (opaque ? 3 : 4);
  const raw = new Uint8Array(n * ch);
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    if (ch === 1) {
      raw[i] = px[o];
    } else if (ch === 2) {
      raw[i * 2] = px[o];
      raw[i * 2 + 1] = px[o + 3];
    } else if (ch === 3) {
      raw[i * 3] = px[o];
      raw[i * 3 + 1] = px[o + 1];
      raw[i * 3 + 2] = px[o + 2];
    } else {
      raw.set(px.subarray(o, o + 4), i * 4);
    }
  }
  const type = ch === 1 ? 0 : (ch === 2 ? 4 : (ch === 3 ? 2 : 6));
  return packResult(type, 8, new Uint8Array(0), filterRows(raw, w * ch, h, ch, adaptive));
}

// worker side: straight RGBA -> packed result (see packResult)
export function preparePng(buf: ArrayBuffer, w: number, h: number, mode: number, maxColors: number,
  effort: number, quality: number): ArrayBuffer {
  const px = new Uint8Array(buf);
  const n = w * h;
  if (mode === PNG_OXI) {
    return losslessResult(px, w, h, effort >= 1);
  }
  if (mode === PNG_QUANT) {
    // libimagequant keeps at most 256 colours; lower quality allows a smaller palette. effort carries the speed
    // (1..10): slower speeds refine the palette more, the fastest ones skip dithering
    const speed = Math.max(1, Math.min(10, effort > 0 ? effort : 3));
    const cap = Math.min(256, Math.max(2, maxColors));
    const colors = Math.max(2, Math.round(cap * Math.max(0.05, quality / 100)));
    const passes = Math.max(0, Math.round((10 - speed) / 2));
    try {
      const prepared = native.pngQuant(buf, w, h, colors, passes, speed < 10);
      if (prepared !== undefined) {
        return prepared;
      }
    } catch (e) {
      // no native library: ArkTS below
    }
    const q = medianCut(px, n, colors);
    refinePalette(px, n, q, passes);
    const idx = mapPixels(px, w, h, q, speed < 10);
    return paletteResult(idx, w, h, q.palette, q.size, false);
  }
  const q = medianCut(px, n, Math.max(2, Math.min(1024, maxColors)));
  const idx = mapPixels(px, w, h, q, false);
  if (q.size <= 256) {
    return paletteResult(idx, w, h, q.palette, q.size, false);
  }
  const raw = new Uint8Array(n * 4);
  for (let i = 0; i < n; i++) {
    raw.set(q.palette.subarray(idx[i] * 4, idx[i] * 4 + 4), i * 4);
  }
  return packResult(6, 8, new Uint8Array(0), filterRows(raw, w * 4, h, 4, effort >= 3));
}

let crcTable: Uint32Array | undefined = undefined;

function crc32(data: Uint8Array, start: number, end: number): number {
  if (!crcTable) {
    crcTable = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) {
        c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      crcTable[n] = c >>> 0;
    }
  }
  let c = 0xffffffff;
  for (let i = start; i < end; i++) {
    c = crcTable[(c ^ data[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

class PngOut {
  parts: Uint8Array[] = [];
  len: number = 0;

  chunk(type: string, data: Uint8Array): void {
    const c = new Uint8Array(12 + data.length);
    const dv = new DataView(c.buffer);
    dv.setUint32(0, data.length);
    for (let i = 0; i < 4; i++) {
      c[4 + i] = type.charCodeAt(i);
    }
    c.set(data, 8);
    dv.setUint32(8 + data.length, crc32(c, 4, 8 + data.length));
    this.parts.push(c);
    this.len += c.length;
  }

  result(): ArrayBuffer {
    const out = new Uint8Array(8 + this.len);
    out.set([137, 80, 78, 71, 13, 10, 26, 10], 0);
    let o = 8;
    for (const p of this.parts) {
      out.set(p, o);
      o += p.length;
    }
    return out.buffer;
  }
}

function zlibLevel(mode: number, effort: number): zlib.CompressLevel {
  if (mode === PNG_QUANT) {
    return zlib.CompressLevel.COMPRESS_LEVEL_BEST_COMPRESSION;
  }
  const strong = mode === PNG_OXI ? effort >= 3 : effort >= 7;
  const fast = mode === PNG_OXI ? effort === 0 : effort <= 2;
  if (strong) {
    return zlib.CompressLevel.COMPRESS_LEVEL_BEST_COMPRESSION;
  }
  return fast ? zlib.CompressLevel.COMPRESS_LEVEL_BEST_SPEED : zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION;
}

// UI side: deflate the prepared rows and write the chunks (level: overrides zlibLevel, for a throwaway probe file)
export async function assemblePng(prepared: ArrayBuffer, width: number, height: number, mode: number,
  effort: number, level?: zlib.CompressLevel): Promise<ArrayBuffer> {
  const s: image.Size = { width: width, height: height };
  const all = new Uint8Array(prepared);
  const hdr = new DataView(prepared);
  const colorType = hdr.getInt32(0);
  const bitDepth = hdr.getInt32(4);
  const palSize = hdr.getInt32(8);
  const filteredLen = hdr.getInt32(12);
  const palette = all.subarray(16, 16 + palSize * 4);
  const filtered = all.slice(16 + palSize * 4, 16 + palSize * 4 + filteredLen);
  const zip = zlib.createZipSync();
  const bound = await zip.compressBound(filtered.length);
  const dest = new ArrayBuffer(bound);
  const res = await zip.compress2(dest, filtered.buffer, level ?? zlibLevel(mode, effort), filtered.length);
  const out = new PngOut();
  const ihdr = new Uint8Array(13);
  const dv = new DataView(ihdr.buffer);
  dv.setUint32(0, s.width);
  dv.setUint32(4, s.height);
  ihdr[8] = bitDepth;
  ihdr[9] = colorType;
  out.chunk('IHDR', ihdr);
  if (colorType === 3) {
    const plte = new Uint8Array(palSize * 3);
    let lastAlpha = -1;
    for (let i = 0; i < palSize; i++) {
      plte[i * 3] = palette[i * 4];
      plte[i * 3 + 1] = palette[i * 4 + 1];
      plte[i * 3 + 2] = palette[i * 4 + 2];
      if (palette[i * 4 + 3] !== 255) {
        lastAlpha = i;
      }
    }
    out.chunk('PLTE', plte);
    if (lastAlpha >= 0) {
      const trns = new Uint8Array(lastAlpha + 1);
      for (let i = 0; i <= lastAlpha; i++) {
        trns[i] = palette[i * 4 + 3];
      }
      out.chunk('tRNS', trns);
    }
  }
  out.chunk('IDAT', new Uint8Array(dest, 0, res.destLen));
  out.chunk('IEND', new Uint8Array(0));
  return out.result();
}
