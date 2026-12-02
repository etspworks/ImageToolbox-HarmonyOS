// PDImageXObject for the PDF tools: an image XObject's stream decoded to a picture (Flate / ASCIIHex / ASCII85 /
// RunLength / none, PNG and TIFF predictors, DeviceGray / DeviceRGB / DeviceCMYK / ICCBased / Indexed, 1..16 bits,
// SMask) - and the raw JPEG / JPEG 2000 / CCITT data kept as it is ("suffix" jpg / jp2 / tiff).
import { image } from '@kit.ImageKit';
import { zlib } from '@kit.BasicServicesKit';
import { PArr, PDict, PdfEditor, PName, PRef, PStr, PVal, RawStream } from './PdfRaw';

export class PdfImageData {
  suffix: string = 'png';
  // jpg / jp2 / tiff: the stream data
  raw: Uint8Array | undefined = undefined;
  pixels: image.PixelMap | undefined = undefined;
}

function filterNames(ed: PdfEditor, d: PDict): string[] {
  const f = ed.resolve(d.get('Filter'));
  if (f instanceof PName) {
    return [f.n];
  }
  if (f instanceof PArr) {
    return f.items.map((x: PVal) => {
      const r = ed.resolve(x);
      return r instanceof PName ? r.n : '';
    });
  }
  return [];
}

function decodeParms(ed: PdfEditor, d: PDict, index: number): PDict | undefined {
  const p = ed.resolve(d.get('DecodeParms') ?? d.get('DP'));
  if (p instanceof PDict) {
    return p;
  }
  if (p instanceof PArr) {
    const e = ed.resolve(p.items[index]);
    return e instanceof PDict ? e : undefined;
  }
  return undefined;
}

async function inflate(data: Uint8Array, guess: number): Promise<Uint8Array> {
  let size = Math.max(1024, guess + 1024);
  for (let attempt = 0; attempt < 6; attempt++) {
    const dest = new ArrayBuffer(size);
    const src = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer;
    try {
      const r = await zlib.createZipSync().uncompress(dest, src, data.length);
      return new Uint8Array(dest, 0, r.destLen);
    } catch (e) {
      size *= 4;
    }
  }
  throw new Error('inflate');
}

function asciiHex(data: Uint8Array): Uint8Array {
  const out: number[] = [];
  let hi = -1;
  for (const c of data) {
    if (c === 0x3E) {
      break;
    }
    const v = c >= 0x30 && c <= 0x39 ? c - 0x30 : (c >= 0x41 && c <= 0x46 ? c - 55 : (c >= 0x61 && c <= 0x66 ? c - 87 :
      -1));
    if (v < 0) {
      continue;
    }
    if (hi < 0) {
      hi = v;
    } else {
      out.push(hi * 16 + v);
      hi = -1;
    }
  }
  if (hi >= 0) {
    out.push(hi * 16);
  }
  return new Uint8Array(out);
}

function ascii85(data: Uint8Array): Uint8Array {
  const out: number[] = [];
  const group: number[] = [];
  for (let i = 0; i < data.length; i++) {
    const c = data[i];
    if (c === 0x7E) {
      break;
    }
    if (c === 0x7A && group.length === 0) {
      out.push(0, 0, 0, 0);
      continue;
    }
    if (c < 0x21 || c > 0x75) {
      continue;
    }
    group.push(c - 33);
    if (group.length === 5) {
      let v = 0;
      for (const g of group) {
        v = v * 85 + g;
      }
      out.push((v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255);
      group.length = 0;
    }
  }
  if (group.length > 1) {
    const n = group.length;
    while (group.length < 5) {
      group.push(84);
    }
    let v = 0;
    for (const g of group) {
      v = v * 85 + g;
    }
    const b = [(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255];
    out.push(...b.slice(0, n - 1));
  }
  return new Uint8Array(out);
}

function runLength(data: Uint8Array): Uint8Array {
  const out: number[] = [];
  let i = 0;
  while (i < data.length) {
    const len = data[i++];
    if (len === 128) {
      break;
    }
    if (len < 128) {
      for (let k = 0; k <= len && i < data.length; k++) {
        out.push(data[i++]);
      }
    } else {
      const b = data[i++];
      for (let k = 0; k < 257 - len; k++) {
        out.push(b);
      }
    }
  }
  return new Uint8Array(out);
}

// PNG (>= 10) and TIFF (2) predictors
function unpredict(data: Uint8Array, parms: PDict | undefined, ed: PdfEditor): Uint8Array {
  if (parms === undefined) {
    return data;
  }
  const num = (k: string, d: number): number => {
    const v = ed.resolve(parms.get(k));
    return typeof v === 'number' ? v : d;
  };
  const predictor = num('Predictor', 1);
  if (predictor < 2) {
    return data;
  }
  const colors = num('Colors', 1);
  const bpc = num('BitsPerComponent', 8);
  const columns = num('Columns', 1);
  const bpp = Math.max(1, Math.ceil(colors * bpc / 8));
  const rowLen = Math.ceil(colors * bpc * columns / 8);
  if (predictor === 2) {
    const out = data.slice();
    if (bpc === 8) {
      for (let r = 0; r * rowLen < out.length; r++) {
        for (let i = bpp; i < rowLen && r * rowLen + i < out.length; i++) {
          out[r * rowLen + i] = (out[r * rowLen + i] + out[r * rowLen + i - bpp]) & 255;
        }
      }
    }
    return out;
  }
  const rows = Math.floor(data.length / (rowLen + 1));
  const out = new Uint8Array(rows * rowLen);
  const prev = new Uint8Array(rowLen);
  for (let r = 0; r < rows; r++) {
    const type = data[r * (rowLen + 1)];
    const row = data.subarray(r * (rowLen + 1) + 1, (r + 1) * (rowLen + 1));
    const cur = new Uint8Array(rowLen);
    for (let i = 0; i < rowLen; i++) {
      const a = i >= bpp ? cur[i - bpp] : 0;
      const b = prev[i];
      const c = i >= bpp ? prev[i - bpp] : 0;
      let v = row[i];
      if (type === 1) {
        v += a;
      } else if (type === 2) {
        v += b;
      } else if (type === 3) {
        v += Math.floor((a + b) / 2);
      } else if (type === 4) {
        const p = a + b - c;
        const pa = Math.abs(p - a);
        const pb = Math.abs(p - b);
        const pc = Math.abs(p - c);
        v += pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
      }
      cur[i] = v & 255;
    }
    out.set(cur, r * rowLen);
    prev.set(cur);
  }
  return out;
}

class ColorSpace {
  kind: string = 'DeviceRGB';
  comps: number = 3;
  // Indexed
  base: ColorSpace | undefined = undefined;
  hival: number = 0;
  lookup: Uint8Array = new Uint8Array(0);
}

function colorSpaceOf(ed: PdfEditor, v: PVal | undefined): ColorSpace {
  const cs = new ColorSpace();
  const r = ed.resolve(v);
  if (r instanceof PName) {
    cs.kind = r.n === 'G' ? 'DeviceGray' : (r.n === 'RGB' ? 'DeviceRGB' : (r.n === 'CMYK' ? 'DeviceCMYK' : r.n));
  } else if (r instanceof PArr && r.items.length > 0) {
    const head = ed.resolve(r.items[0]);
    const name = head instanceof PName ? head.n : '';
    if (name === 'ICCBased') {
      const ref = r.items[1];
      const st = ref instanceof PRef ? ed.getStream(ref.num) : undefined;
      const n = st ? ed.resolve(st.dict.get('N')) : 3;
      cs.kind = n === 1 ? 'DeviceGray' : (n === 4 ? 'DeviceCMYK' : 'DeviceRGB');
    } else if (name === 'Indexed' || name === 'I') {
      cs.kind = 'Indexed';
      cs.base = colorSpaceOf(ed, r.items[1]);
      const hv = ed.resolve(r.items[2]);
      cs.hival = typeof hv === 'number' ? hv : 255;
      const lk = r.items[3];
      if (lk instanceof PRef) {
        const st = ed.getStream(lk.num);
        cs.lookup = st ? st.data : new Uint8Array(0);
      } else {
        const ls = ed.resolve(lk);
        if (ls instanceof PStr) {
          cs.lookup = new Uint8Array(stringBytesOf(ls.raw));
        }
      }
    } else if (name === 'CalRGB' || name === 'Lab') {
      cs.kind = 'DeviceRGB';
    } else if (name === 'CalGray') {
      cs.kind = 'DeviceGray';
    } else if (name === 'Separation' || name === 'DeviceN') {
      cs.kind = 'DeviceGray';
    } else {
      cs.kind = name;
    }
  }
  cs.comps = cs.kind === 'DeviceGray' || cs.kind === 'Indexed' ? 1 : (cs.kind === 'DeviceCMYK' ? 4 : 3);
  return cs;
}

function stringBytesOf(raw: string): number[] {
  const out: number[] = [];
  if (raw.startsWith('<')) {
    const hex = raw.substring(1, raw.length - 1).replace(/[^0-9A-Fa-f]/g, '');
    for (let i = 0; i + 1 < hex.length; i += 2) {
      out.push(parseInt(hex.substring(i, i + 2), 16));
    }
    return out;
  }
  const s = raw.substring(1, raw.length - 1);
  for (let i = 0; i < s.length; i++) {
    let c = s.charCodeAt(i);
    if (c === 0x5C && i + 1 < s.length) {
      i++;
      const e = s.charAt(i);
      if (e >= '0' && e <= '7') {
        let oct = e;
        while (oct.length < 3 && i + 1 < s.length && s.charAt(i + 1) >= '0' && s.charAt(i + 1) <= '7') {
          oct += s.charAt(++i);
        }
        c = parseInt(oct, 8);
      } else {
        c = e === 'n' ? 10 : (e === 'r' ? 13 : (e === 't' ? 9 : (e === 'b' ? 8 : (e === 'f' ? 12 :
        s.charCodeAt(i)))));
      }
    }
    out.push(c & 255);
  }
  return out;
}

// the samples of one row as numbers 0..(2^bpc - 1)
function sampleAt(data: Uint8Array, rowStart: number, index: number, bpc: number): number {
  if (bpc === 8) {
    return data[rowStart + index] ?? 0;
  }
  if (bpc === 16) {
    return data[rowStart + index * 2] ?? 0;
  }
  const bit = index * bpc;
  const byte = data[rowStart + (bit >> 3)] ?? 0;
  const shift = 8 - bpc - (bit & 7);
  return (byte >> shift) & ((1 << bpc) - 1);
}

async function decodeStream(ed: PdfEditor, st: RawStream, filters: string[], guess: number): Promise<Uint8Array> {
  let data = st.data;
  for (let i = 0; i < filters.length; i++) {
    const f = filters[i];
    if (f === 'FlateDecode' || f === 'Fl') {
      data = unpredict(await inflate(data, guess), decodeParms(ed, st.dict, i), ed);
    } else if (f === 'ASCIIHexDecode' || f === 'AHx') {
      data = asciiHex(data);
    } else if (f === 'ASCII85Decode' || f === 'A85') {
      data = ascii85(data);
    } else if (f === 'RunLengthDecode' || f === 'RL') {
      data = runLength(data);
    } else {
      throw new Error(`filter ${f}`);
    }
  }
  return data;
}

// PDImageXObject.image: the samples as an RGBA picture (the SMask as its alpha)
async function decodeImage(ed: PdfEditor, st: RawStream, filters: string[]): Promise<image.PixelMap> {
  const d = st.dict;
  const w = ed.resolve(d.get('Width') ?? d.get('W'));
  const h = ed.resolve(d.get('Height') ?? d.get('H'));
  const width = typeof w === 'number' ? w : 1;
  const height = typeof h === 'number' ? h : 1;
  const isMask = ed.resolve(d.get('ImageMask') ?? d.get('IM')) === true;
  const bpcV = ed.resolve(d.get('BitsPerComponent') ?? d.get('BPC'));
  const bpc = isMask ? 1 : (typeof bpcV === 'number' ? bpcV : 8);
  const cs = isMask ? colorSpaceOf(ed, new PName('DeviceGray')) : colorSpaceOf(ed, d.get('ColorSpace') ?? d.get('CS'));
  const rowBytes = Math.ceil(width * cs.comps * bpc / 8);
  const data = await decodeStream(ed, st, filters, rowBytes * height);
  const max = (1 << Math.min(bpc, 8)) - 1;
  const rgba = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y++) {
    const rs = y * rowBytes;
    for (let x = 0; x < width; x++) {
      const o = (y * width + x) * 4;
      let r = 0;
      let g = 0;
      let b = 0;
      if (cs.kind === 'Indexed') {
        const idx = Math.min(cs.hival, sampleAt(data, rs, x, bpc));
        const bc = cs.base?.comps ?? 3;
        const p = idx * bc;
        if (bc === 1) {
          r = g = b = cs.lookup[p] ?? 0;
        } else if (bc === 4) {
          const k = cs.lookup[p + 3] ?? 0;
          r = 255 - Math.min(255, (cs.lookup[p] ?? 0) + k);
          g = 255 - Math.min(255, (cs.lookup[p + 1] ?? 0) + k);
          b = 255 - Math.min(255, (cs.lookup[p + 2] ?? 0) + k);
        } else {
          r = cs.lookup[p] ?? 0;
          g = cs.lookup[p + 1] ?? 0;
          b = cs.lookup[p + 2] ?? 0;
        }
      } else if (cs.comps === 1) {
        const v = Math.round(sampleAt(data, rs, x, bpc) * 255 / max);
        r = g = b = isMask ? 255 - v : v;
      } else if (cs.comps === 4) {
        const c = sampleAt(data, rs, x * 4, bpc) * 255 / max;
        const m = sampleAt(data, rs, x * 4 + 1, bpc) * 255 / max;
        const yy = sampleAt(data, rs, x * 4 + 2, bpc) * 255 / max;
        const k = sampleAt(data, rs, x * 4 + 3, bpc) * 255 / max;
        r = Math.round(255 - Math.min(255, c + k));
        g = Math.round(255 - Math.min(255, m + k));
        b = Math.round(255 - Math.min(255, yy + k));
      } else {
        r = Math.round(sampleAt(data, rs, x * 3, bpc) * 255 / max);
        g = Math.round(sampleAt(data, rs, x * 3 + 1, bpc) * 255 / max);
        b = Math.round(sampleAt(data, rs, x * 3 + 2, bpc) * 255 / max);
      }
      rgba[o] = r;
      rgba[o + 1] = g;
      rgba[o + 2] = b;
      rgba[o + 3] = 255;
    }
  }
  // SMask: an 8-bit gray image of the same size
  const sm = d.get('SMask');
  if (sm instanceof PRef) {
    const ms = ed.getStream(sm.num);
    if (ms !== undefined) {
      try {
        const mw = ed.resolve(ms.dict.get('Width'));
        const mh = ed.resolve(ms.dict.get('Height'));
        const mbpcV = ed.resolve(ms.dict.get('BitsPerComponent'));
        const mbpc = typeof mbpcV === 'number' ? mbpcV : 8;
        const mwidth = typeof mw === 'number' ? mw : width;
        const mheight = typeof mh === 'number' ? mh : height;
        const mrow = Math.ceil(mwidth * mbpc / 8);
        const md = await decodeStream(ed, ms, filterNames(ed, ms.dict), mrow * mheight);
        const mmax = (1 << Math.min(mbpc, 8)) - 1;
        for (let y = 0; y < height; y++) {
          const my = Math.min(mheight - 1, Math.floor(y * mheight / height));
          for (let x = 0; x < width; x++) {
            const mx = Math.min(mwidth - 1, Math.floor(x * mwidth / width));
            rgba[(y * width + x) * 4 + 3] = Math.round(sampleAt(md, my * mrow, mx, mbpc) * 255 / mmax);
          }
        }
      } catch (e) {
      }
    }
  }
  return await image.createPixelMap(rgba.buffer as ArrayBuffer, {
    size: { width: width, height: height },
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.UNPREMUL,
    editable: true
  });
}

// xObject.suffix + its data: jpg / jp2 / tiff streams as they are, everything else decoded
export async function readPdfImage(ed: PdfEditor, num: number): Promise<PdfImageData | undefined> {
  const st = ed.getStream(num);
  if (st === undefined) {
    return undefined;
  }
  const sub = ed.resolve(st.dict.get('Subtype'));
  if (!(sub instanceof PName) || sub.n !== 'Image') {
    return undefined;
  }
  const filters = filterNames(ed, st.dict);
  const last = filters.length > 0 ? filters[filters.length - 1] : '';
  const res = new PdfImageData();
  if (last === 'DCTDecode' || last === 'DCT' || last === 'JPXDecode' || last === 'CCITTFaxDecode' ||
    last === 'CCF') {
    res.suffix = last.startsWith('DCT') ? 'jpg' : (last === 'JPXDecode' ? 'jp2' : 'tiff');
    res.raw = filters.length === 1 ? st.data : await decodeStream(ed, st, filters.slice(0, filters.length - 1),
      st.data.length * 2);
    return res;
  }
  res.pixels = await decodeImage(ed, st, filters);
  return res;
}
