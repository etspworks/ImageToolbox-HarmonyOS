// Port of lib/palette (com.t8rin.palette): Palette, PaletteColor, ColorGroup, ColorSpace, ColorType,
// ColorByteFormat, PaletteCoderException and the utils (BytesReader, BytesWriter, HexUtils, CSVParser, Xml).
import { util } from '@kit.ArkTS';

// ------------------------------------------------------------------------------------------- enums

export const CS_CMYK = 'CMYK';
export const CS_RGB = 'RGB';
export const CS_LAB = 'LAB';
export const CS_GRAY = 'Gray';

export const CT_GLOBAL = 'Global';
export const CT_SPOT = 'Spot';
export const CT_NORMAL = 'Normal';

export const BF_RGB = 'RGB';
export const BF_BGR = 'BGR';
export const BF_ARGB = 'ARGB';
export const BF_RGBA = 'RGBA';
export const BF_ABGR = 'ABGR';
export const BF_BGRA = 'BGRA';

export class PaletteCoderException extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'PaletteCoderException';
  }
}

export function errUnsupportedPaletteType(): PaletteCoderException {
  return new PaletteCoderException('Unsupported palette type');
}

export function errInvalidFormat(): PaletteCoderException {
  return new PaletteCoderException('Invalid format');
}

export function errInvalidASEHeader(): PaletteCoderException {
  return new PaletteCoderException('Invalid ASE header');
}

export function errComponentCount(): PaletteCoderException {
  return new PaletteCoderException('Invalid color component count for model type');
}

export function errUnknownBlockType(): PaletteCoderException {
  return new PaletteCoderException('Unknown block type');
}

export function errGroupAlreadyOpen(): PaletteCoderException {
  return new PaletteCoderException('Group already open');
}

export function errGroupNotOpen(): PaletteCoderException {
  return new PaletteCoderException('Group not open');
}

export function errUnsupportedColorSpace(): PaletteCoderException {
  return new PaletteCoderException('Unsupported color space');
}

export function errInvalidVersion(): PaletteCoderException {
  return new PaletteCoderException('Invalid version');
}

export function errInvalidBOM(): PaletteCoderException {
  return new PaletteCoderException('Invalid BOM');
}

export function errNotImplemented(): PaletteCoderException {
  return new PaletteCoderException('Not implemented');
}

export function errCannotCreateColor(): PaletteCoderException {
  return new PaletteCoderException('Cannot create color');
}

export function errTooFewColors(): PaletteCoderException {
  return new PaletteCoderException('Too few colors');
}

export function errUnknownColorMode(mode: string): PaletteCoderException {
  return new PaletteCoderException(`Unknown color mode: ${mode}`);
}

export function errUnknownColorType(type: number): PaletteCoderException {
  return new PaletteCoderException(`Unknown color type: ${type}`);
}

export function errInvalidRGBHexString(s: string): PaletteCoderException {
  return new PaletteCoderException(`Invalid RGB hex string: ${s}`);
}

export function errInvalidRGBAHexString(s: string): PaletteCoderException {
  return new PaletteCoderException(`Invalid RGBA hex string: ${s}`);
}

export function errEOF(): Error {
  return new Error('Unexpected end of stream');
}

// ------------------------------------------------------------------------------------------- numbers

export function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v));
}

// Kotlin Double.toInt(): truncation toward zero
export function toInt(v: number): number {
  return Math.trunc(v);
}

let uuidSeq = 0;

function newId(): string {
  try {
    return util.generateRandomUUID(false);
  } catch (e) {
    return `id_${Date.now()}_${uuidSeq++}`;
  }
}

// ------------------------------------------------------------------------------------------- LAB (androidx ColorUtils)

const XYZ_WHITE_X = 95.047;
const XYZ_WHITE_Y = 100.0;
const XYZ_WHITE_Z = 108.883;
const XYZ_EPSILON = 0.008856;
const XYZ_KAPPA = 903.3;

function pivotXyz(c: number): number {
  return c > XYZ_EPSILON ? Math.cbrt(c) : (XYZ_KAPPA * c + 16) / 116;
}

// ColorUtils.LABToColor -> [r, g, b] 0..255 ints
export function labToRgb255(l: number, a: number, b: number): number[] {
  const fy = (l + 16) / 116;
  const fx = a / 500 + fy;
  const fz = fy - b / 200;
  let tmp = Math.pow(fx, 3);
  const xr = tmp > XYZ_EPSILON ? tmp : (116 * fx - 16) / XYZ_KAPPA;
  const yr = l > XYZ_KAPPA * XYZ_EPSILON ? Math.pow(fy, 3) : l / XYZ_KAPPA;
  tmp = Math.pow(fz, 3);
  const zr = tmp > XYZ_EPSILON ? tmp : (116 * fz - 16) / XYZ_KAPPA;
  const x = xr * XYZ_WHITE_X;
  const y = yr * XYZ_WHITE_Y;
  const z = zr * XYZ_WHITE_Z;
  let r = (x * 3.2406 + y * -1.5372 + z * -0.4986) / 100;
  let g = (x * -0.9689 + y * 1.8758 + z * 0.0415) / 100;
  let bl = (x * 0.0557 + y * -0.2040 + z * 1.0570) / 100;
  const comp = (c: number): number => c > 0.0031308 ? 1.055 * Math.pow(c, 1 / 2.4) - 0.055 : 12.92 * c;
  r = comp(r);
  g = comp(g);
  bl = comp(bl);
  const to8 = (c: number): number => Math.min(255, Math.max(0, Math.round(c * 255)));
  return [to8(r), to8(g), to8(bl)];
}

// ColorUtils.colorToLAB of 0..255 ints
export function rgb255ToLab(r8: number, g8: number, b8: number): number[] {
  const lin = (c: number): number => {
    const s = c / 255;
    return s < 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  const sr = lin(r8);
  const sg = lin(g8);
  const sb = lin(b8);
  const x = 100 * (sr * 0.4124 + sg * 0.3576 + sb * 0.1805);
  const y = 100 * (sr * 0.2126 + sg * 0.7152 + sb * 0.0722);
  const z = 100 * (sr * 0.0193 + sg * 0.1192 + sb * 0.9505);
  const px = pivotXyz(x / XYZ_WHITE_X);
  const py = pivotXyz(y / XYZ_WHITE_Y);
  const pz = pivotXyz(z / XYZ_WHITE_Z);
  return [Math.max(0, 116 * py - 16), 500 * (px - py), 200 * (py - pz)];
}

// Compose Color(float) -> 8 bit: (v * 255 + 0.5).toInt()
export function f8(v: number): number {
  return Math.trunc(clamp01(v) * 255 + 0.5);
}

// ------------------------------------------------------------------------------------------- colors

export class RGBc {
  r: number;
  g: number;
  b: number;
  a: number;

  constructor(r: number, g: number, b: number, a: number = 1) {
    this.r = r;
    this.g = g;
    this.b = b;
    this.a = a;
  }

  get rf(): number {
    return clamp01(this.r);
  }

  get gf(): number {
    return clamp01(this.g);
  }

  get bf(): number {
    return clamp01(this.b);
  }

  get af(): number {
    return clamp01(this.a);
  }

  get r255(): number {
    return toInt(this.rf * 255);
  }

  get g255(): number {
    return toInt(this.gf * 255);
  }

  get b255(): number {
    return toInt(this.bf * 255);
  }

  get a255(): number {
    return toInt(this.af * 255);
  }
}

export class CMYKc {
  c: number;
  m: number;
  y: number;
  k: number;
  a: number;

  constructor(c: number, m: number, y: number, k: number, a: number = 1) {
    this.c = c;
    this.m = m;
    this.y = y;
    this.k = k;
    this.a = a;
  }

  get cf(): number {
    return clamp01(this.c);
  }

  get mf(): number {
    return clamp01(this.m);
  }

  get yf(): number {
    return clamp01(this.y);
  }

  get kf(): number {
    return clamp01(this.k);
  }

  get af(): number {
    return clamp01(this.a);
  }
}

export class LABc {
  l: number;
  a: number;
  b: number;
  alpha: number;

  constructor(l: number, a: number, b: number, alpha: number = 1) {
    this.l = l;
    this.a = a;
    this.b = b;
    this.alpha = alpha;
  }
}

export class HSBc {
  h: number;
  s: number;
  b: number;
  a: number;

  constructor(h: number, s: number, b: number, a: number = 1) {
    this.h = h;
    this.s = s;
    this.b = b;
    this.a = a;
  }

  get hf(): number {
    return clamp01(this.h);
  }

  get sf(): number {
    return clamp01(this.s);
  }

  get bf(): number {
    return clamp01(this.b);
  }

  get af(): number {
    return clamp01(this.a);
  }
}

export class PaletteColor {
  name: string;
  colorType: string;
  colorSpace: string;
  colorComponents: number[];
  alpha: number;
  id: string = newId();

  constructor(name: string, colorType: string, colorSpace: string, components: number[], alpha: number = 1) {
    this.name = name;
    this.colorType = colorType;
    this.colorSpace = colorSpace;
    this.colorComponents = components;
    this.alpha = alpha;
    if (!this.isValid()) {
      throw errComponentCount();
    }
  }

  isValid(): boolean {
    const n = this.colorComponents.length;
    if (this.colorSpace === CS_CMYK) {
      return n === 4;
    }
    if (this.colorSpace === CS_GRAY) {
      return n === 1;
    }
    return n === 3;
  }

  copy(): PaletteColor {
    return new PaletteColor(this.name, this.colorType, this.colorSpace, this.colorComponents.slice(), this.alpha);
  }

  withName(n: string): PaletteColor {
    return new PaletteColor(n, this.colorType, this.colorSpace, this.colorComponents.slice(), this.alpha);
  }

  withAlpha(a: number): PaletteColor {
    return new PaletteColor(this.name, this.colorType, this.colorSpace, this.colorComponents.slice(), clamp01(a));
  }

  withType(t: string): PaletteColor {
    return new PaletteColor(this.name, t, this.colorSpace, this.colorComponents.slice(), this.alpha);
  }

  // toComposeColor().toArgb()
  toArgb(): number {
    const a8 = f8(this.alpha);
    let r = 0;
    let g = 0;
    let b = 0;
    const c = this.colorComponents;
    if (this.colorSpace === CS_RGB) {
      r = f8(c[0]);
      g = f8(c[1]);
      b = f8(c[2]);
    } else if (this.colorSpace === CS_CMYK) {
      const k = clamp01(c[3]);
      r = f8((1 - clamp01(c[0])) * (1 - k));
      g = f8((1 - clamp01(c[1])) * (1 - k));
      b = f8((1 - clamp01(c[2])) * (1 - k));
    } else if (this.colorSpace === CS_GRAY) {
      r = f8(c[0]);
      g = r;
      b = r;
    } else {
      const rgb = labToRgb255(c[0], c[1], c[2]);
      r = rgb[0];
      g = rgb[1];
      b = rgb[2];
    }
    return ((a8 << 24) | (r << 16) | (g << 8) | b) >>> 0;
  }

  toRgb(): RGBc {
    const c = this.colorComponents;
    if (this.colorSpace === CS_RGB) {
      return new RGBc(c[0], c[1], c[2], this.alpha);
    }
    if (this.colorSpace === CS_CMYK) {
      return new RGBc((1 - c[0]) * (1 - c[3]), (1 - c[1]) * (1 - c[3]), (1 - c[2]) * (1 - c[3]), this.alpha);
    }
    if (this.colorSpace === CS_GRAY) {
      return new RGBc(c[0], c[0], c[0], this.alpha);
    }
    const rgb = labToRgb255(c[0], c[1], c[2]);
    return new RGBc(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255, this.alpha);
  }

  toCmyk(): CMYKc {
    if (this.colorSpace === CS_CMYK) {
      const c = this.colorComponents;
      return new CMYKc(c[0], c[1], c[2], c[3], this.alpha);
    }
    const rgb = this.toRgb();
    const r = rgb.rf;
    const g = rgb.gf;
    const b = rgb.bf;
    const k = 1 - Math.max(r, g, b);
    const c = k < 1 ? (1 - r - k) / (1 - k) : 0;
    const m = k < 1 ? (1 - g - k) / (1 - k) : 0;
    const y = k < 1 ? (1 - b - k) / (1 - k) : 0;
    return new CMYKc(c, m, y, k, this.alpha);
  }

  toLab(): LABc {
    if (this.colorSpace === CS_LAB) {
      const c = this.colorComponents;
      return new LABc(c[0], c[1], c[2], this.alpha);
    }
    const argb = this.toArgb();
    const lab = rgb255ToLab((argb >>> 16) & 0xFF, (argb >>> 8) & 0xFF, argb & 0xFF);
    return new LABc(lab[0], lab[1], lab[2], this.alpha);
  }

  toHsb(): HSBc {
    const rgb = this.toRgb();
    const r = rgb.rf;
    const g = rgb.gf;
    const b = rgb.bf;
    const max = Math.max(r, g, b);
    const min = Math.min(r, g, b);
    const delta = max - min;
    let h: number;
    if (delta === 0) {
      h = 0;
    } else if (max === r) {
      h = ((g - b) / delta) % 6 * 60;
    } else if (max === g) {
      h = ((b - r) / delta + 2) * 60;
    } else {
      h = ((r - g) / delta + 4) * 60;
    }
    if (h < 0) {
      h += 360;
    }
    h /= 360;
    const s = max === 0 ? 0 : delta / max;
    return new HSBc(h, s, max, this.alpha);
  }

  converted(space: string): PaletteColor {
    if (this.colorSpace === space) {
      return this;
    }
    if (space === CS_CMYK) {
      const c = this.toCmyk();
      return cmykColor(c.cf, c.mf, c.yf, c.kf, c.af, this.name, this.colorType);
    }
    if (space === CS_RGB) {
      const r = this.toRgb();
      return rgbColor(r.rf, r.gf, r.bf, r.af, this.name, this.colorType);
    }
    if (space === CS_LAB) {
      const l = this.toLab();
      return labColor(l.l, l.a, l.b, l.alpha, this.name, this.colorType);
    }
    const r = this.toRgb();
    return grayColor(0.299 * r.rf + 0.587 * r.gf + 0.114 * r.bf, r.af, this.name, this.colorType);
  }

  hexString(format: string, hashmark: boolean, uppercase: boolean): string {
    return rgbHexString(this.toRgb(), format, hashmark, uppercase);
  }
}

export function rgbColor(r: number, g: number, b: number, a: number = 1, name: string = '',
  type: string = CT_GLOBAL): PaletteColor {
  return new PaletteColor(name, type, CS_RGB, [clamp01(r), clamp01(g), clamp01(b)], clamp01(a));
}

export function cmykColor(c: number, m: number, y: number, k: number, alpha: number = 1, name: string = '',
  type: string = CT_GLOBAL): PaletteColor {
  return new PaletteColor(name, type, CS_CMYK, [clamp01(c), clamp01(m), clamp01(y), clamp01(k)], clamp01(alpha));
}

export function grayColor(white: number, alpha: number = 1, name: string = '', type: string = CT_GLOBAL):
  PaletteColor {
  return new PaletteColor(name, type, CS_GRAY, [clamp01(white)], clamp01(alpha));
}

export function labColor(l: number, a: number, b: number, alpha: number = 1, name: string = '',
  type: string = CT_GLOBAL): PaletteColor {
  return new PaletteColor(name, type, CS_LAB, [l, a, b], clamp01(alpha));
}

function hueSextant(h: number, c: number, x: number): number[] {
  if (h < 1 / 6) {
    return [c, x, 0];
  }
  if (h < 2 / 6) {
    return [x, c, 0];
  }
  if (h < 3 / 6) {
    return [0, c, x];
  }
  if (h < 4 / 6) {
    return [0, x, c];
  }
  if (h < 5 / 6) {
    return [x, 0, c];
  }
  return [c, 0, x];
}

export function hsbColor(hf: number, sf: number, bf: number, alpha: number = 1, name: string = '',
  type: string = CT_GLOBAL): PaletteColor {
  const h = clamp01(hf);
  const s = clamp01(sf);
  const b = clamp01(bf);
  const c = b * s;
  const x = c * (1 - Math.abs((h * 6) % 2 - 1));
  const m = b - c;
  const t = hueSextant(h, c, x);
  return rgbColor(clamp01(t[0] + m), clamp01(t[1] + m), clamp01(t[2] + m), alpha, name, type);
}

export function hslColor(hf: number, sf: number, lf: number, alpha: number = 1, name: string = '',
  type: string = CT_GLOBAL): PaletteColor {
  const h = clamp01(hf);
  const s = clamp01(sf);
  const l = clamp01(lf);
  const c = (1 - Math.abs(2 * l - 1)) * s;
  const x = c * (1 - Math.abs((h * 6) % 2 - 1));
  const m = l - c / 2;
  const t = hueSextant(h, c, x);
  return rgbColor(clamp01(t[0] + m), clamp01(t[1] + m), clamp01(t[2] + m), alpha, name, type);
}

// Color.toPaletteColor(): an ARGB int
export function argbColor(argb: number, name: string = '', type: string = CT_GLOBAL): PaletteColor {
  return new PaletteColor(name, type, CS_RGB,
    [((argb >>> 16) & 0xFF) / 255, ((argb >>> 8) & 0xFF) / 255, (argb & 0xFF) / 255], ((argb >>> 24) & 0xFF) / 255);
}

// PaletteColor(rgbHexString, format, name, colorType = Normal)
export function hexColor(hex: string, format: string = BF_RGBA, name: string = '', type: string = CT_NORMAL):
  PaletteColor {
  const rgb = extractHexRGBA(hex, format);
  if (rgb === undefined) {
    throw errInvalidRGBHexString(hex);
  }
  return new PaletteColor(name, type, CS_RGB, [rgb.rf, rgb.gf, rgb.bf], rgb.af);
}

// PaletteColor(cmykHexString, name, colorType = Normal)
export function cmykHexColor(hexIn: string, name: string = '', type: string = CT_NORMAL): PaletteColor {
  const hex = hexIn.toLowerCase().replace(/[^0-9a-f]/g, '');
  if (hex.length !== 8) {
    throw errInvalidFormat();
  }
  const v = parseInt(hex, 16);
  if (isNaN(v)) {
    throw errInvalidFormat();
  }
  return new PaletteColor(name, type, CS_CMYK, [Math.floor(v / 0x1000000) % 256 / 255, ((v >>> 16) & 0xFF) / 255,
    ((v >>> 8) & 0xFF) / 255, (v & 0xFF) / 255], 1);
}

export class ColorGroup {
  id: string = newId();
  name: string;
  colors: PaletteColor[];

  constructor(name: string = '', colors: PaletteColor[] = []) {
    this.name = name;
    this.colors = colors;
  }
}

export class Palette {
  name: string;
  colors: PaletteColor[];
  groups: ColorGroup[];
  id: string = newId();

  constructor(name: string = '', colors: PaletteColor[] = [], groups: ColorGroup[] = []) {
    this.name = name;
    this.colors = colors;
    this.groups = groups;
  }

  get totalColorCount(): number {
    let n = this.colors.length;
    this.groups.forEach((g: ColorGroup) => n += g.colors.length);
    return n;
  }

  allGroups(): ColorGroup[] {
    return [new ColorGroup('global', this.colors)].concat(this.groups);
  }

  allColors(): PaletteColor[] {
    let r = this.colors.slice();
    this.groups.forEach((g: ColorGroup) => r = r.concat(g.colors));
    return r;
  }
}

// ------------------------------------------------------------------------------------------- hex utils

export function extractHexRGBA(s: string, format: string): RGBc | undefined {
  let hex = s.toLowerCase().replace(/[^0-9a-f]/g, '');
  if (hex.startsWith('0x')) {
    hex = hex.substring(2);
  }
  if (hex.length === 0 || hex.length > 16) {
    return undefined;
  }
  const v = parseInt(hex, 16);
  if (isNaN(v)) {
    return undefined;
  }
  const hasAlpha = hex.length === 4 || hex.length === 8;
  let q: number[];
  if (hex.length === 3) {
    q = [((v >> 8) & 0xF) * 17, ((v >> 4) & 0xF) * 17, (v & 0xF) * 17, 255];
  } else if (hex.length === 4) {
    q = [((v >> 12) & 0xF) * 17, ((v >> 8) & 0xF) * 17, ((v >> 4) & 0xF) * 17, (v & 0xF) * 17];
  } else if (hex.length === 6) {
    q = [(v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF, 255];
  } else if (hex.length === 8) {
    q = [Math.floor(v / 0x1000000) % 256, (v >>> 16) & 0xFF, (v >>> 8) & 0xFF, v & 0xFF];
  } else {
    return undefined;
  }
  const c0 = q[0];
  const c1 = q[1];
  const c2 = q[2];
  const c3 = q[3];
  switch (format) {
    case BF_RGB:
      return new RGBc(c0 / 255, c1 / 255, c2 / 255, 1);
    case BF_BGR:
      return new RGBc(c2 / 255, c1 / 255, c0 / 255, 1);
    case BF_ARGB:
      return new RGBc(c1 / 255, c2 / 255, c3 / 255, hasAlpha ? c0 / 255 : 1);
    case BF_BGRA:
      return new RGBc(c2 / 255, c1 / 255, c0 / 255, hasAlpha ? c3 / 255 : 1);
    case BF_ABGR:
      return new RGBc(c3 / 255, c2 / 255, c1 / 255, hasAlpha ? c0 / 255 : 1);
    default:
      return new RGBc(c0 / 255, c1 / 255, c2 / 255, hasAlpha ? c3 / 255 : 1);
  }
}

function h2(v: number, upper: boolean): string {
  const s = Math.min(255, Math.max(0, v)).toString(16).padStart(2, '0');
  return upper ? s.toUpperCase() : s;
}

export function hexRGBString(r: number, g: number, b: number, a: number, format: string, hashmark: boolean,
  uppercase: boolean): string {
  const p = hashmark ? '#' : '';
  const u = uppercase;
  switch (format) {
    case BF_RGB:
      return p + h2(r, u) + h2(g, u) + h2(b, u);
    case BF_BGR:
      return p + h2(b, u) + h2(g, u) + h2(r, u);
    case BF_ARGB:
      return p + h2(a, u) + h2(r, u) + h2(g, u) + h2(b, u);
    case BF_ABGR:
      return p + h2(a, u) + h2(b, u) + h2(g, u) + h2(r, u);
    case BF_BGRA:
      return p + h2(b, u) + h2(g, u) + h2(r, u) + h2(a, u);
    default:
      return p + h2(r, u) + h2(g, u) + h2(b, u) + h2(a, u);
  }
}

export function rgbHexString(rgb: RGBc, format: string, hashmark: boolean, uppercase: boolean): string {
  return hexRGBString(toInt(rgb.rf * 255), toInt(rgb.gf * 255), toInt(rgb.bf * 255), toInt(rgb.af * 255), format,
    hashmark, uppercase);
}

// ------------------------------------------------------------------------------------------- xml / csv

export function xmlDecoded(s: string): string {
  return s.replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&apos;/g, '\'');
}

export function xmlEscaped(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

// String.lines(): \r\n, \n or \r
export function lines(text: string): string[] {
  return text.split(/\r\n|\n|\r/);
}

export function csvParse(text: string): string[][] {
  const out: string[][] = [];
  for (const line of lines(text)) {
    if (line.trim().length === 0) {
      continue;
    }
    out.push(line.split(',').map((s: string) => s.trim()));
  }
  return out;
}

// ------------------------------------------------------------------------------------------- text <-> bytes

export function utf8Encode(s: string): Uint8Array {
  return new util.TextEncoder().encodeInto(s);
}

export function utf8Decode(b: Uint8Array): string {
  const d = util.TextDecoder.create('utf-8', { ignoreBOM: false });
  return d.decodeToString(b, { stream: false });
}

export function latin1Decode(b: Uint8Array): string {
  let s = '';
  for (let i = 0; i < b.length; i++) {
    s += String.fromCharCode(b[i]);
  }
  return s;
}

export function asciiEncode(s: string): Uint8Array {
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    out[i] = c < 128 ? c : 0x3F;
  }
  return out;
}

export function latin1Encode(s: string): Uint8Array {
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    out[i] = c < 256 ? c : 0x3F;
  }
  return out;
}

export function utf16Decode(b: Uint8Array, bigEndian: boolean): string {
  let s = '';
  for (let i = 0; i + 1 < b.length; i += 2) {
    s += String.fromCharCode(bigEndian ? (b[i] << 8) | b[i + 1] : b[i] | (b[i + 1] << 8));
  }
  return s;
}

export function utf16Encode(s: string, bigEndian: boolean): Uint8Array {
  const out = new Uint8Array(s.length * 2);
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    out[i * 2] = bigEndian ? c >> 8 : c & 0xFF;
    out[i * 2 + 1] = bigEndian ? c & 0xFF : c >> 8;
  }
  return out;
}

// InputStream.readText(): UTF-8
export function bytesText(b: Uint8Array): string {
  return utf8Decode(b);
}

// ------------------------------------------------------------------------------------------- BytesReader / Writer

export class BytesReader {
  data: Uint8Array;
  position: number = 0;
  private view: DataView;

  constructor(data: Uint8Array) {
    this.data = data;
    this.view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  }

  readData(count: number): Uint8Array {
    if (count < 0 || this.position + count > this.data.length) {
      throw errEOF();
    }
    const r = this.data.slice(this.position, this.position + count);
    this.position += count;
    return r;
  }

  seekSet(pos: number): void {
    if (pos < 0 || pos > this.data.length) {
      throw new Error('Position out of range');
    }
    this.position = pos;
  }

  trySkipBytes(count: number): boolean {
    if (this.position + count <= this.data.length) {
      this.position += count;
      return true;
    }
    return false;
  }

  findPattern(pattern: number[]): number {
    for (let i = this.position; i < this.data.length - pattern.length + 1; i++) {
      let ok = true;
      for (let j = 0; j < pattern.length; j++) {
        if (this.data[i + j] !== (pattern[j] & 0xFF)) {
          ok = false;
          break;
        }
      }
      if (ok) {
        return i;
      }
    }
    return -1;
  }

  readUInt8(): number {
    if (this.position >= this.data.length) {
      throw errEOF();
    }
    return this.data[this.position++];
  }

  readByte(): number {
    const v = this.readUInt8();
    return v > 127 ? v - 256 : v;
  }

  private need(n: number): number {
    if (this.position + n > this.data.length) {
      throw errEOF();
    }
    const p = this.position;
    this.position += n;
    return p;
  }

  readInt16(le: boolean = false): number {
    return this.view.getInt16(this.need(2), le);
  }

  readUInt16(le: boolean = false): number {
    return this.view.getUint16(this.need(2), le);
  }

  readInt32(le: boolean = false): number {
    return this.view.getInt32(this.need(4), le);
  }

  readUInt32(le: boolean = false): number {
    return this.view.getUint32(this.need(4), le);
  }

  readFloat32(le: boolean = false): number {
    return this.view.getFloat32(this.need(4), le);
  }

  readFloat64(le: boolean = false): number {
    return this.view.getFloat64(this.need(8), le);
  }

  readStringUTF16NullTerminated(le: boolean = false): string {
    const bytes: number[] = [];
    while (this.position + 1 < this.data.length) {
      const b1 = this.data[this.position++];
      const b2 = this.data[this.position++];
      if (b1 === 0 && b2 === 0) {
        break;
      }
      bytes.push(b1, b2);
    }
    return utf16Decode(new Uint8Array(bytes), !le);
  }

  readStringASCII(length: number): string {
    return latin1Decode(this.readData(length));
  }

  readStringISOLatin1(length: number): string {
    return latin1Decode(this.readData(length));
  }

  readAdobePascalStyleString(): string {
    const length = this.readUInt32(false);
    if (length === 0) {
      return '';
    }
    if (this.position + length * 2 > this.data.length) {
      throw errEOF();
    }
    const s = utf16Decode(this.readData(length * 2), true);
    return s.replace(/\u0000+$/, '');
  }

  readStringUTF8NullTerminated(): string {
    const start = this.position;
    while (this.position < this.data.length && this.data[this.position] !== 0) {
      this.position++;
    }
    const s = utf8Decode(this.data.slice(start, this.position));
    if (this.position < this.data.length) {
      this.position++;
    }
    return s;
  }

  seekToNextInstanceOfPattern(pattern: number[]): void {
    const i = this.findPattern(pattern);
    if (i < 0) {
      throw new Error('Pattern not found');
    }
    this.position = i;
  }

  seekToNextInstanceOfASCII(pattern: string): void {
    const p: number[] = [];
    for (let i = 0; i < pattern.length; i++) {
      p.push(pattern.charCodeAt(i) & 0xFF);
    }
    this.seekToNextInstanceOfPattern(p);
  }

  readStringUTF8(byteCount: number): string {
    return utf8Decode(this.readData(byteCount));
  }

  readStringUTF16(le: boolean, length: number): string {
    return utf16Decode(this.readData(length * 2), !le);
  }

  readPascalStringUTF16(le: boolean): string {
    const length = this.readUInt16(le);
    if (length === 0) {
      return '';
    }
    return utf16Decode(this.readData(length * 2), !le);
  }

  readBytes(count: number): Uint8Array {
    return this.readData(count);
  }

  seek(count: number): void {
    if (this.position + count > this.data.length) {
      throw errEOF();
    }
    this.position += count;
  }

  get readPosition(): number {
    return this.position;
  }

  get remaining(): number {
    return this.data.length - this.position;
  }
}

export class BytesWriter {
  private chunks: number[] = [];

  writeData(d: Uint8Array): void {
    for (let i = 0; i < d.length; i++) {
      this.chunks.push(d[i]);
    }
  }

  writeUInt8(v: number): void {
    this.chunks.push(v & 0xFF);
  }

  writeByte(v: number): void {
    this.chunks.push(v & 0xFF);
  }

  private put(n: number, f: (dv: DataView) => void): void {
    const b = new ArrayBuffer(n);
    f(new DataView(b));
    this.writeData(new Uint8Array(b));
  }

  writeInt16(v: number, le: boolean = false): void {
    this.put(2, (d: DataView) => d.setInt16(0, v, le));
  }

  writeUInt16(v: number, le: boolean = false): void {
    this.put(2, (d: DataView) => d.setUint16(0, v & 0xFFFF, le));
  }

  writeInt32(v: number, le: boolean = false): void {
    this.put(4, (d: DataView) => d.setInt32(0, v | 0, le));
  }

  writeUInt32(v: number, le: boolean = false): void {
    this.put(4, (d: DataView) => d.setUint32(0, v >>> 0, le));
  }

  writeFloat32(v: number, le: boolean = false): void {
    this.put(4, (d: DataView) => d.setFloat32(0, v, le));
  }

  writeFloat64(v: number, le: boolean = false): void {
    this.put(8, (d: DataView) => d.setFloat64(0, v, le));
  }

  writeStringUTF16NullTerminated(s: string, le: boolean = false): void {
    this.writeData(utf16Encode(s, !le));
    this.chunks.push(0, 0);
  }

  writeStringASCII(s: string): void {
    this.writeData(asciiEncode(s));
  }

  writeAdobePascalStyleString(s: string): void {
    const b = utf16Encode(s, true);
    this.writeUInt32(b.length / 2, false);
    this.writeData(b);
  }

  writeStringASCIIWithLength(s: string, le: boolean = true): void {
    const b = asciiEncode(s);
    this.writeUInt32(b.length, le);
    this.writeData(b);
  }

  writeStringUTF8NullTerminated(s: string): void {
    this.writeData(utf8Encode(s));
    this.chunks.push(0);
  }

  writeStringUTF8WithLength(s: string, le: boolean = true): void {
    const b = utf8Encode(s);
    this.writeUInt32(b.length, le);
    this.writeData(b);
  }

  writePattern(bytes: number[]): void {
    bytes.forEach((b: number) => this.chunks.push(b & 0xFF));
  }

  writePascalStringUTF16(s: string, le: boolean): void {
    const b = utf16Encode(s, !le);
    if (b.length / 2 > 65535) {
      throw new Error('String too long for Pascal UTF-16 (max 65535 characters)');
    }
    this.writeUInt16(b.length / 2, le);
    this.writeData(b);
  }

  get size(): number {
    return this.chunks.length;
  }

  toBytes(): Uint8Array {
    return new Uint8Array(this.chunks);
  }
}

// a text output (OutputStream.write(text.toByteArray())) - UTF-8
export function textBytes(s: string): Uint8Array {
  return utf8Encode(s);
}

// String.format("%.Nf") - Locale.US style
export function fixed(v: number, n: number): string {
  return v.toFixed(n);
}

// Kotlin Double.toString(): shortest repr with ".0" for integers
export function kDouble(v: number): string {
  if (!isFinite(v)) {
    return isNaN(v) ? 'NaN' : (v > 0 ? 'Infinity' : '-Infinity');
  }
  if (Number.isInteger(v) && Math.abs(v) < 1e7) {
    return `${v}.0`;
  }
  const s = `${v}`;
  if (s.indexOf('e') >= 0) {
    const m = s.split('e');
    const mant = m[0].indexOf('.') >= 0 ? m[0] : `${m[0]}.0`;
    const exp = Number(m[1]);
    return `${mant}E${exp}`;
  }
  if (Math.abs(v) >= 1e7 || (Math.abs(v) < 1e-3 && v !== 0)) {
    // Kotlin switches to scientific notation outside 1e-3..1e7
    const e = v.toExponential();
    const m = e.split('e');
    const mant = m[0].indexOf('.') >= 0 ? m[0] : `${m[0]}.0`;
    return `${mant}E${Number(m[1])}`;
  }
  return s;
}

// Kotlin Float.toString()
export function kFloat(v: number): string {
  const f = Math.fround(v);
  // shortest decimal that rounds to the same float
  for (let p = 1; p <= 9; p++) {
    const s = Number(f.toPrecision(p));
    if (Math.fround(s) === f) {
      return kDouble(s);
    }
  }
  return kDouble(f);
}
