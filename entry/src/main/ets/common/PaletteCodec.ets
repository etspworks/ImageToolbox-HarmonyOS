// Port (decode side, the common formats) of lib/palette: PaletteFormat.decodeOrderForFilename + the coders of
// ACO, ACT, ASE, GIMP (.gpl), HEX_RGBA (.hex), Paint.NET (.txt), Paint Shop Pro / JASC (.pal), RGB / RGBA text and
// Microsoft RIFF (.pal). Colours come back as ARGB numbers.
import { util } from '@kit.ArkTS';

type Decoder = (bytes: Uint8Array, text: string) => number[];

class PaletteFormatInfo {
  name: string;
  exts: string[];
  decode: Decoder;

  constructor(name: string, exts: string[], decode: Decoder) {
    this.name = name;
    this.exts = exts;
    this.decode = decode;
  }
}

function clamp255(v: number): number {
  return Math.max(0, Math.min(255, Math.round(v)));
}

function argbOf(r: number, g: number, b: number, a: number = 255): number {
  return ((clamp255(a) << 24) | (clamp255(r) << 16) | (clamp255(g) << 8) | clamp255(b)) >>> 0;
}

function cmykToArgb(c: number, m: number, y: number, k: number): number {
  return argbOf(255 * (1 - c) * (1 - k), 255 * (1 - m) * (1 - k), 255 * (1 - y) * (1 - k));
}

// CIE L*a*b* (D50 like Photoshop) -> sRGB
function labToArgb(l: number, a: number, b: number): number {
  const fy = (l + 16) / 116;
  const fx = fy + a / 500;
  const fz = fy - b / 200;
  const f = (t: number): number => t * t * t > 0.008856 ? t * t * t : (t - 16 / 116) / 7.787;
  const x = 0.96422 * f(fx);
  const y = 1.0 * f(fy);
  const z = 0.82521 * f(fz);
  // Bradford D50 -> D65 then XYZ -> linear sRGB
  const xd = 0.9555766 * x - 0.0230393 * y + 0.0631636 * z;
  const yd = -0.0282895 * x + 1.0099416 * y + 0.0210077 * z;
  const zd = 0.0122982 * x - 0.0204830 * y + 1.3299098 * z;
  const lr = 3.2404542 * xd - 1.5371385 * yd - 0.4985314 * zd;
  const lg = -0.9692660 * xd + 1.8760108 * yd + 0.0415560 * zd;
  const lb = 0.0556434 * xd - 0.2040259 * yd + 1.0572252 * zd;
  const g = (v: number): number => {
    const c = Math.max(0, Math.min(1, v));
    return (c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055) * 255;
  };
  return argbOf(g(lr), g(lg), g(lb));
}

function hsbToArgb(h: number, s: number, v: number): number {
  const c = v * s;
  const hh = (h % 360) / 60;
  const x = c * (1 - Math.abs(hh % 2 - 1));
  let r = 0;
  let g = 0;
  let b = 0;
  if (hh < 1) {
    r = c;
    g = x;
  } else if (hh < 2) {
    r = x;
    g = c;
  } else if (hh < 3) {
    g = c;
    b = x;
  } else if (hh < 4) {
    g = x;
    b = c;
  } else if (hh < 5) {
    r = x;
    b = c;
  } else {
    r = c;
    b = x;
  }
  const m = v - c;
  return argbOf((r + m) * 255, (g + m) * 255, (b + m) * 255);
}

// HexUtils: 3 / 4 / 6 / 8 hex digits, RGB or RGBA byte order
function hexColor(hexIn: string, rgba: boolean): number | undefined {
  const hex = hexIn.replace('#', '').trim();
  if (!/^[0-9a-fA-F]+$/.test(hex)) {
    return undefined;
  }
  const v = parseInt(hex, 16);
  if (hex.length === 3) {
    return argbOf(((v >> 8) & 0xF) * 17, ((v >> 4) & 0xF) * 17, (v & 0xF) * 17);
  } else if (hex.length === 4 && rgba) {
    return argbOf(((v >> 12) & 0xF) * 17, ((v >> 8) & 0xF) * 17, ((v >> 4) & 0xF) * 17, (v & 0xF) * 17);
  } else if (hex.length === 6) {
    return argbOf((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
  } else if (hex.length === 8 && rgba) {
    const n = parseInt(hex, 16) >>> 0;
    return argbOf((n >>> 24) & 0xFF, (n >>> 16) & 0xFF, (n >>> 8) & 0xFF, n & 0xFF);
  }
  return undefined;
}

function lines(text: string): string[] {
  return text.replace(/^﻿/, '').split(/\r\n|\n|\r/);
}

function decodeGimp(_b: Uint8Array, text: string): number[] {
  const ls = lines(text);
  if ((ls[0] ?? '').trim().toLowerCase() !== 'gimp palette') {
    return [];
  }
  const res: number[] = [];
  for (const line of ls.slice(1)) {
    const t = line.trim();
    if (t.length === 0 || t.startsWith('#') || /^columns:/i.test(t) || /^name:/i.test(t)) {
      continue;
    }
    const m = /^\s*(\d{1,3})\s+(\d{1,3})\s+(\d{1,3})(?:\s+(.*))?$/.exec(t);
    if (m) {
      const r = parseInt(m[1]);
      const g = parseInt(m[2]);
      const b = parseInt(m[3]);
      if (r <= 255 && g <= 255 && b <= 255) {
        res.push(argbOf(r, g, b));
      }
    }
  }
  return res;
}

function decodeHexRgba(_b: Uint8Array, text: string): number[] {
  const valid = '#0123456789abcdefABCDEF';
  const res: number[] = [];
  for (const line of lines(text)) {
    const t = line.trim();
    if (t.length === 0 || t.startsWith(';')) {
      continue;
    }
    let cur = '';
    for (const ch of line + ' ') {
      if (valid.indexOf(ch) >= 0) {
        cur += ch;
      } else if (cur.length > 0) {
        const c = hexColor(cur, true);
        if (c !== undefined) {
          res.push(c);
        }
        cur = '';
      }
    }
  }
  return res;
}

// Paint.NET: AARRGGBB per line, ';' comments
function decodePaintNet(_b: Uint8Array, text: string): number[] {
  const res: number[] = [];
  for (const line of lines(text)) {
    const t = line.trim();
    if (t.length === 0 || t.startsWith(';')) {
      continue;
    }
    if (!/^[0-9a-fA-F]{8}$/.test(t)) {
      return [];
    }
    const n = parseInt(t, 16) >>> 0;
    res.push(n);
  }
  return res;
}

// JASC-PAL: header, version, count, then "r g b" lines
function decodeJasc(_b: Uint8Array, text: string): number[] {
  const ls = lines(text).map((l: string) => l.trim()).filter((l: string) => l.length > 0);
  if ((ls[0] ?? '').toUpperCase() !== 'JASC-PAL') {
    return [];
  }
  const res: number[] = [];
  for (const l of ls.slice(3)) {
    const p = l.split(/\s+/).map((s: string) => parseInt(s));
    if (p.length >= 3 && !isNaN(p[0]) && !isNaN(p[1]) && !isNaN(p[2])) {
      res.push(argbOf(p[0], p[1], p[2], p.length >= 4 && !isNaN(p[3]) ? p[3] : 255));
    }
  }
  return res;
}

function decodeRgbText(rgba: boolean): Decoder {
  return (_b: Uint8Array, text: string): number[] => {
    const res: number[] = [];
    for (const line of lines(text)) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      const m = /^#?\s*([a-fA-F0-9]{3,8})\s*(.*)\s*/.exec(t);
      if (m) {
        const c = hexColor(m[1], rgba);
        if (c !== undefined) {
          res.push(c);
        }
      }
    }
    return res;
  };
}

// Adobe Color Table: 256 RGB triples (+ optional count and transparent index)
function decodeAct(b: Uint8Array): number[] {
  if (b.length !== 768 && b.length !== 772) {
    return [];
  }
  let count = 256;
  if (b.length === 772) {
    count = Math.min(256, (b[768] << 8) | b[769]);
  }
  const res: number[] = [];
  for (let i = 0; i < count; i++) {
    res.push(argbOf(b[i * 3], b[i * 3 + 1], b[i * 3 + 2]));
  }
  return res;
}

function u16(b: Uint8Array, o: number): number {
  return (b[o] << 8) | b[o + 1];
}

function i16(b: Uint8Array, o: number): number {
  const v = u16(b, o);
  return v >= 0x8000 ? v - 0x10000 : v;
}

function u32(b: Uint8Array, o: number): number {
  return ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0;
}

function aco1Color(b: Uint8Array, o: number): number | undefined {
  const space = u16(b, o);
  const w = u16(b, o + 2);
  const x = u16(b, o + 4);
  const y = u16(b, o + 6);
  const z = u16(b, o + 8);
  if (space === 0) {
    return argbOf(w / 257, x / 257, y / 257);
  } else if (space === 1) {
    return hsbToArgb(w / 182.04, x / 655.35 / 100, y / 655.35 / 100);
  } else if (space === 2) {
    return cmykToArgb(1 - w / 65535, 1 - x / 65535, 1 - y / 65535, 1 - z / 65535);
  } else if (space === 7) {
    return labToArgb(w / 100, i16(b, o + 4) / 100, i16(b, o + 6) / 100);
  } else if (space === 8) {
    const g = 255 - w / 10000 * 255;
    return argbOf(g, g, g);
  }
  return undefined;
}

// Photoshop swatches: version 1 (and the version 2 section with names after it)
function decodeAco(b: Uint8Array): number[] {
  if (b.length < 4) {
    return [];
  }
  let o = 0;
  const v = u16(b, 0);
  if (v !== 1 && v !== 2) {
    return [];
  }
  const res: number[] = [];
  const count = u16(b, 2);
  o = 4;
  if (v === 1) {
    for (let i = 0; i < count && o + 10 <= b.length; i++, o += 10) {
      const c = aco1Color(b, o);
      if (c !== undefined) {
        res.push(c);
      }
    }
    if (o + 4 <= b.length && u16(b, o) === 2) {
      // version 2 follows: prefer it (same colours with names)
      const v2: number[] = [];
      const n2 = u16(b, o + 2);
      let p = o + 4;
      for (let i = 0; i < n2 && p + 10 <= b.length; i++) {
        const c = aco1Color(b, p);
        p += 10;
        if (p + 4 > b.length) {
          break;
        }
        const len = u32(b, p);
        p += 4 + len * 2;
        if (c !== undefined) {
          v2.push(c);
        }
      }
      if (v2.length > 0) {
        return v2;
      }
    }
    return res;
  }
  for (let i = 0; i < count && o + 10 <= b.length; i++) {
    const c = aco1Color(b, o);
    o += 10;
    const len = o + 4 <= b.length ? u32(b, o) : 0;
    o += 4 + len * 2;
    if (c !== undefined) {
      res.push(c);
    }
  }
  return res;
}

function f32(b: Uint8Array, o: number): number {
  const dv = new DataView(b.buffer, b.byteOffset + o, 4);
  return dv.getFloat32(0, false);
}

// Adobe Swatch Exchange
function decodeAse(b: Uint8Array): number[] {
  if (b.length < 12 || String.fromCharCode(b[0], b[1], b[2], b[3]) !== 'ASEF') {
    return [];
  }
  const blocks = u32(b, 8);
  let o = 12;
  const res: number[] = [];
  for (let i = 0; i < blocks && o + 6 <= b.length; i++) {
    const type = u16(b, o);
    const len = u32(b, o + 2);
    const start = o + 6;
    if (type === 0x0001) {
      const nameLen = u16(b, start);
      let p = start + 2 + nameLen * 2;
      const model = String.fromCharCode(b[p], b[p + 1], b[p + 2], b[p + 3]);
      p += 4;
      if (model === 'RGB ') {
        res.push(argbOf(f32(b, p) * 255, f32(b, p + 4) * 255, f32(b, p + 8) * 255));
      } else if (model === 'CMYK') {
        res.push(cmykToArgb(f32(b, p), f32(b, p + 4), f32(b, p + 8), f32(b, p + 12)));
      } else if (model === 'LAB ') {
        res.push(labToArgb(f32(b, p) * 100, f32(b, p + 4), f32(b, p + 8)));
      } else if (model === 'Gray') {
        const g = f32(b, p) * 255;
        res.push(argbOf(g, g, g));
      }
    }
    o = start + len;
  }
  return res;
}

// Microsoft RIFF palette
function decodeRiff(b: Uint8Array): number[] {
  if (b.length < 24 || String.fromCharCode(b[0], b[1], b[2], b[3]) !== 'RIFF' ||
    String.fromCharCode(b[8], b[9], b[10], b[11]) !== 'PAL ') {
    return [];
  }
  let o = 12;
  while (o + 8 <= b.length) {
    const id = String.fromCharCode(b[o], b[o + 1], b[o + 2], b[o + 3]);
    const size = (b[o + 4] | (b[o + 5] << 8) | (b[o + 6] << 16) | (b[o + 7] << 24)) >>> 0;
    if (id === 'data') {
      const count = b[o + 10] | (b[o + 11] << 8);
      const res: number[] = [];
      for (let i = 0; i < count && o + 12 + i * 4 + 3 <= b.length; i++) {
        const p = o + 12 + i * 4;
        res.push(argbOf(b[p], b[p + 1], b[p + 2]));
      }
      return res;
    }
    o += 8 + size + (size % 2);
  }
  return [];
}

// PaletteFormat entries (decode capable ones ported here), in the source's order
const FORMATS: PaletteFormatInfo[] = [
  new PaletteFormatInfo('ACO', ['aco'], (b: Uint8Array) => decodeAco(b)),
  new PaletteFormatInfo('ACT', ['act'], (b: Uint8Array) => decodeAct(b)),
  new PaletteFormatInfo('ASE', ['ase'], (b: Uint8Array) => decodeAse(b)),
  new PaletteFormatInfo('GIMP', ['gpl'], decodeGimp),
  new PaletteFormatInfo('HEX_RGBA', ['hex'], decodeHexRgba),
  new PaletteFormatInfo('PAINT_NET', ['txt'], decodePaintNet),
  new PaletteFormatInfo('PAINT_SHOP_PRO', ['psppalette', 'pal'], decodeJasc),
  new PaletteFormatInfo('RGBA', ['rgba', 'txt'], decodeRgbText(true)),
  new PaletteFormatInfo('RGB', ['rgb', 'txt'], decodeRgbText(false)),
  new PaletteFormatInfo('RIFF', ['pal'], (b: Uint8Array) => decodeRiff(b)),
];

// decodeOrderForFilename: formats matching the extension first, then the rest; the first non-empty result wins
export function decodePalette(bytes: Uint8Array, filename: string): number[] | undefined {
  const name = filename.split('?')[0].split('#')[0].toLowerCase();
  const matching = FORMATS.filter((f: PaletteFormatInfo) => f.exts.some((e: string) => name.endsWith('.' + e)));
  const order = matching.concat(FORMATS.filter((f: PaletteFormatInfo) => matching.indexOf(f) < 0));
  let text = '';
  try {
    text = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
  } catch (e) {
  }
  for (const f of order) {
    try {
      const res = f.decode(bytes, text);
      if (res.length > 0) {
        return res;
      }
    } catch (e) {
    }
  }
  return undefined;
}
