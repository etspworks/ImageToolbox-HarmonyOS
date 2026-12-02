// Text palette coders of lib/palette/coders: GIMP, HEX, CSV, JSON, RGB, RGBA, PaintNET, CorelPainter, KOffice,
// HPL, Skencil, Swift, Kotlin.
import {
  BF_ARGB, BF_RGB, BF_RGBA, bytesText, ColorGroup, CS_RGB, csvParse, CT_GLOBAL, errInvalidFormat,
  errInvalidRGBAHexString, hexColor, lines, Palette, PaletteColor, rgbColor, rgbHexString, RGBc,
  textBytes, toInt, utf8Decode
} from './PaletteModel';

export interface PaletteCoder {
  decode(data: Uint8Array): Promise<Palette>;

  encode(palette: Palette): Promise<Uint8Array>;
}

export function rgbOf(c: PaletteColor): PaletteColor {
  return c.colorSpace === CS_RGB ? c : c.converted(CS_RGB);
}

// DecimalFormat("0.000...") with HALF_EVEN rounding
export function decFmt(v: number, n: number): string {
  const k = Math.pow(10, n);
  const x = v * k;
  let r = Math.round(x);
  if (Math.abs(x - Math.trunc(x)) === 0.5 && r % 2 !== 0) {
    r -= Math.sign(x);
  }
  const s = (r / k).toFixed(n);
  return s === `-${(0).toFixed(n)}` ? (0).toFixed(n) : s;
}

function intOrNull(s: string | undefined): number | undefined {
  if (s === undefined || !/^[+-]?\d+$/.test(s)) {
    return undefined;
  }
  return parseInt(s, 10);
}

function doubleOrNull(s: string | undefined): number | undefined {
  if (s === undefined || s.trim().length === 0) {
    return undefined;
  }
  const v = Number(s);
  return isNaN(v) ? undefined : v;
}

// ------------------------------------------------------------------------------------------- GIMP

export class GIMPPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const ls = lines(bytesText(data));
    const header = ls.length > 0 ? ls[0].replace(/^﻿/, '').trim() : '';
    if (header.toLowerCase() !== 'gimp palette') {
      throw errInvalidFormat();
    }
    const p = new Palette();
    for (const line of ls.slice(1)) {
      const t = line.trim();
      if (t.length === 0 || t.startsWith('#') || t.toLowerCase().startsWith('columns:')) {
        continue;
      }
      const nm = /^Name:\s*(.*)$/i.exec(t);
      if (nm !== null) {
        p.name = nm[1].trim();
        continue;
      }
      const m = /^\s*(\d{1,3})\s+(\d{1,3})\s+(\d{1,3})(?:\s+(.*))?$/.exec(t);
      if (m !== null) {
        const r = parseInt(m[1], 10);
        const g = parseInt(m[2], 10);
        const b = parseInt(m[3], 10);
        if (r > 255 || g > 255 || b > 255) {
          continue;
        }
        p.colors.push(rgbColor(r / 255, g / 255, b / 255, 1, (m[4] ?? '').trim()));
      }
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const san = (v: string): string => v.replace(/[\r\n\t]+/g, ' ').trim();
    const all = palette.allColors();
    let s = `GIMP Palette\nName: ${san(palette.name)}\nColumns: 0\n#Colors: ${all.length}\n`;
    all.forEach((c: PaletteColor) => {
      const rgb = rgbOf(c).toRgb();
      const r = Math.min(255, Math.max(0, Math.round(rgb.rf * 255)));
      const g = Math.min(255, Math.max(0, Math.round(rgb.gf * 255)));
      const b = Math.min(255, Math.max(0, Math.round(rgb.bf * 255)));
      s += `${r}\t${g}\t${b}`;
      const n = san(c.name);
      if (n.length > 0) {
        s += `\t${n}`;
      }
      s += '\n';
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- HEX

export class HEXPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const valid = '#0123456789abcdefABCDEF';
    const p = new Palette();
    let currentName = '';
    const tryAdd = (hex: string): void => {
      try {
        p.colors.push(hexColor(hex, BF_RGBA, currentName));
        currentName = '';
      } catch (e) {
        // skip invalid hex
      }
    };
    for (const line of lines(bytesText(data))) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      if (t.charAt(0) === ';') {
        const ct = t.substring(1).trim();
        if (ct.length > 0) {
          currentName = ct;
        }
        continue;
      }
      let cur = '';
      for (let i = 0; i < line.length; i++) {
        const ch = line.charAt(i);
        if (valid.indexOf(ch) >= 0) {
          cur += ch;
        } else if (cur.length > 0) {
          tryAdd(cur);
          cur = '';
        }
      }
      if (cur.length > 0) {
        tryAdd(cur);
      }
    }
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      const hex = c.hexString(rgb.af < 1 ? BF_RGBA : BF_RGB, true, false);
      if (c.name.length > 0) {
        s += `; ${c.name}\n`;
      }
      s += `${hex}\n`;
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- CSV

export class CSVPaletteCoder implements PaletteCoder {
  private hexFormat: string;

  constructor(hexFormat: string = BF_RGB) {
    this.hexFormat = hexFormat;
  }

  async decode(data: Uint8Array): Promise<Palette> {
    const records = csvParse(bytesText(data));
    if (records.length === 0) {
      throw errInvalidFormat();
    }
    const colors: PaletteColor[] = [];
    const tryC = (hex: string, name: string): void => {
      try {
        colors.push(hexColor(hex.trim(), BF_RGBA, name));
      } catch (e) {
        // skip
      }
    };
    if (records.length === 1) {
      records[0].forEach((f: string) => tryC(f, ''));
    } else {
      records.forEach((r: string[]) => {
        if (r.length === 0) {
          return;
        }
        tryC(r[0], r.length === 1 ? '' : r[1].trim());
      });
    }
    if (colors.length === 0) {
      throw errInvalidFormat();
    }
    return new Palette('', colors);
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '';
    palette.allColors().forEach((c: PaletteColor) => {
      s += c.hexString(this.hexFormat, true, false);
      if (c.name.length > 0) {
        s += `, ${c.name}`;
      }
      s += '\n';
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- JSON (kotlinx)

// kotlinx Json Double formatting (1.0, 0.5, 1.0E-4)
function jsonNum(v: number): string {
  if (Number.isInteger(v)) {
    return `${v}.0`;
  }
  const s = `${v}`;
  if (s.indexOf('e') >= 0) {
    const m = s.split('e');
    return `${m[0].indexOf('.') >= 0 ? m[0] : m[0] + '.0'}E${Number(m[1])}`;
  }
  return s;
}

function colorJson(c: PaletteColor): string {
  const parts: string[] = [];
  if (c.name.length > 0) {
    parts.push(`"name":${JSON.stringify(c.name)}`);
  }
  if (c.colorType !== CT_GLOBAL) {
    parts.push(`"colorType":"${c.colorType}"`);
  }
  parts.push(`"colorSpace":"${c.colorSpace}"`);
  parts.push(`"colorComponents":[${c.colorComponents.map(jsonNum).join(',')}]`);
  if (c.alpha !== 1) {
    parts.push(`"alpha":${jsonNum(c.alpha)}`);
  }
  return `{${parts.join(',')}}`;
}

function colorFromJson(o: Record<string, Object>): PaletteColor {
  const comps = (o['colorComponents'] as Object[]).map((v: Object) => Number(v));
  const space = `${o['colorSpace']}`;
  return new PaletteColor(o['name'] !== undefined ? `${o['name']}` : '',
    o['colorType'] !== undefined ? `${o['colorType']}` : CT_GLOBAL, space, comps,
    o['alpha'] !== undefined ? Number(o['alpha']) : 1);
}

export class JSONPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const o = JSON.parse(utf8Decode(data)) as Record<string, Object>;
    if (o === null || typeof o !== 'object' || Array.isArray(o)) {
      throw errInvalidFormat();
    }
    const p = new Palette(o['name'] !== undefined ? `${o['name']}` : '');
    const cs = o['colors'] as Object[] | undefined;
    if (cs !== undefined) {
      p.colors = cs.map((c: Object) => colorFromJson(c as Record<string, Object>));
    }
    const gs = o['groups'] as Object[] | undefined;
    if (gs !== undefined) {
      p.groups = gs.map((g: Object) => {
        const go = g as Record<string, Object>;
        const grp = new ColorGroup(go['name'] !== undefined ? `${go['name']}` : '',
          ((go['colors'] as Object[] | undefined) ?? []).map((c: Object) => colorFromJson(c as Record<string,
            Object>)));
        if (go['id'] !== undefined) {
          grp.id = `${go['id']}`;
        }
        return grp;
      });
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const parts: string[] = [];
    if (palette.name.length > 0) {
      parts.push(`"name":${JSON.stringify(palette.name)}`);
    }
    if (palette.colors.length > 0) {
      parts.push(`"colors":[${palette.colors.map(colorJson).join(',')}]`);
    }
    if (palette.groups.length > 0) {
      parts.push(`"groups":[${palette.groups.map((g: ColorGroup) => {
        const gp: string[] = [`"id":${JSON.stringify(g.id)}`];
        if (g.name.length > 0) {
          gp.push(`"name":${JSON.stringify(g.name)}`);
        }
        if (g.colors.length > 0) {
          gp.push(`"colors":[${g.colors.map(colorJson).join(',')}]`);
        }
        return `{${gp.join(',')}}`;
      }).join(',')}]`);
    }
    return textBytes(`{${parts.join(',')}}`);
  }
}

// ------------------------------------------------------------------------------------------- RGB / RGBA text

export class RGBPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    for (const line of lines(bytesText(data))) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      const m = /^#?\s*([a-f0-9]{3,8})\s*(.*)\s*/i.exec(t);
      if (m !== null) {
        try {
          p.colors.push(hexColor(m[1], BF_RGB, m[2].trim()));
        } catch (e) {
          // skip
        }
      }
    }
    if (p.allColors().length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      if (s.length > 0) {
        s += '\r\n';
      }
      s += c.hexString(BF_RGB, true, false);
      if (c.name.length > 0) {
        s += ` ${c.name}`;
      }
    });
    return textBytes(s);
  }
}

export class RGBAPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    for (const line of lines(bytesText(data))) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      const m = /^#?\s*([a-f0-9]{3,8})\s*(.*)\s*/i.exec(t);
      if (m === null) {
        throw errInvalidRGBAHexString(t);
      }
      try {
        p.colors.push(hexColor(m[1], BF_RGBA, m[2].trim()));
      } catch (e) {
        throw errInvalidRGBAHexString(m[1]);
      }
    }
    if (p.allColors().length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      if (s.length > 0) {
        s += '\r\n';
      }
      s += rgbHexString(c.toRgb(), BF_RGBA, true, false);
      if (c.name.length > 0) {
        s += ` ${c.name}`;
      }
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Paint.NET

export class PaintNETPaletteCoder implements PaletteCoder {
  async decode(all: Uint8Array): Promise<Palette> {
    const data = all.length >= 3 && all[0] === 0xEF && all[1] === 0xBB && all[2] === 0xBF ? all.slice(3) : all;
    const content = utf8Decode(data);
    const p = new Palette();
    let currentName = '';
    for (const line of lines(content)) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      if (t.startsWith(';')) {
        const ct = t.substring(1).trim();
        const lc = ct.toLowerCase();
        if (lc.startsWith('palette name') || lc.startsWith('palette:')) {
          const i = ct.indexOf(':');
          const name = (i >= 0 ? ct.substring(i + 1) : ct).trim();
          if (name.length > 0) {
            p.name = name;
          }
          continue;
        }
        if (ct.length > 0 && ct.indexOf('paint.net') < 0 && ct.indexOf('Colors are written') < 0 &&
          ct.indexOf('Downloaded') < 0 && ct.indexOf('Description') < 0 && ct.indexOf('Colors') < 0) {
          currentName = ct;
        }
        continue;
      }
      if (t.length !== 8) {
        throw errInvalidFormat();
      }
      const hx = (s: string): number => /^[0-9a-fA-F]{2}$/.test(s) ? parseInt(s, 16) : NaN;
      const a = hx(t.substring(0, 2));
      const r = hx(t.substring(2, 4));
      const g = hx(t.substring(4, 6));
      const b = hx(t.substring(6, 8));
      if (isNaN(a) || isNaN(r) || isNaN(g) || isNaN(b)) {
        continue;
      }
      p.colors.push(rgbColor(r / 255, g / 255, b / 255, a / 255, currentName));
      currentName = '';
    }
    if (p.totalColorCount === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '; paint.net Palette File\n; Lines that start with a semicolon are comments\n' +
      '; Colors are written as 8-digit hexadecimal numbers: aarrggbb\n';
    if (palette.name.length > 0) {
      s += `; Palette Name: ${palette.name}\r\n`;
    }
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      if (c.name.length > 0) {
        s += `; ${c.name}\r\n`;
      }
      s += `${c.hexString(BF_ARGB, false, true)}\r\n`;
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Corel Painter

export class CorelPainterCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const text = bytesText(data);
    if (!text.startsWith('ROWS ')) {
      throw errInvalidFormat();
    }
    const ls = lines(text);
    if (ls.length < 7 || !ls[0].startsWith('ROWS') || !ls[1].startsWith('COLS') || !ls[2].startsWith('WIDTH') ||
      !ls[3].startsWith('HEIGHT') || !ls[4].startsWith('TEXTHEIGHT') || !ls[5].startsWith('SPACING')) {
      throw errInvalidFormat();
    }
    const re = new RegExp('[ \\t]*R[ \\t]*:[ \\t]*(\\d*\\.?\\d+)[ \\t,]*G[ \\t]*:[ \\t]*(\\d*\\.?\\d+)[ \\t,]*B[ \\t]*:' +
      '[ \\t]*(\\d*\\.?\\d+)[ \\t,]*(?:HV[ \\t]*:[ \\t]*(\\d*\\.?\\d+)[ \\t,]*)?(?:SV[ \\t]*:[ \\t]*(\\d*\\.?\\d+)' +
      '[ \\t,]*)?(?:VV[ \\t]*:[ \\t]*(\\d*\\.?\\d+)[ \\t,]*)?(.*)');
    const p = new Palette();
    for (const line of ls.slice(6)) {
      const m = re.exec(line.trim());
      if (m === null) {
        continue;
      }
      const r = intOrNull(m[1]);
      const g = intOrNull(m[2]);
      const b = intOrNull(m[3]);
      if (r === undefined || g === undefined || b === undefined) {
        continue;
      }
      p.colors.push(rgbColor(r / 255, g / 255, b / 255, 1, (m[7] ?? '').trim()));
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = 'ROWS 12\nCOLS 22\nWIDTH 16\nHEIGHT 16\nTEXTHEIGHT 0\nSPACING 1\n\n';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      s += `R: ${rgb.r255}, G:${rgb.g255}, B:${rgb.b255}  HV:0.00, SV:0.00, VV:0.00`;
      if (c.name.length > 0) {
        s += `  ${c.name}`;
      }
      s += '\n';
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- KOffice / HPL

function rgbInts(c: PaletteColor): number[] {
  const rgb = c.toRgb();
  return [toInt(Math.min(255, Math.max(0, rgb.rf * 255))), toInt(Math.min(255, Math.max(0, rgb.gf * 255))),
    toInt(Math.min(255, Math.max(0, rgb.bf * 255)))];
}

export class KOfficePaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const ls = lines(bytesText(data));
    if (ls.length === 0 || ls[0].indexOf('KDE RGB Palette') < 0) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    for (const line of ls.slice(1)) {
      const m = /^\s*(\d+)\s+(\d+)\s+(\d+)(.*)$/.exec(line);
      if (m === null) {
        continue;
      }
      p.colors.push(rgbColor(parseInt(m[1], 10) / 255, parseInt(m[2], 10) / 255, parseInt(m[3], 10) / 255, 1,
        m[4].trim()));
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = 'KDE RGB Palette\n';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      const v = rgbInts(c);
      s += `${v[0]}\t${v[1]}\t${v[2]}`;
      if (c.name.length > 0) {
        s += `\t${c.name}`;
      }
      s += '\n';
    });
    return textBytes(s);
  }
}

export class HPLPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const ls = lines(bytesText(data));
    if (ls.length < 2 || ls[0].indexOf('Palette') < 0 || ls[1].indexOf('Version 4.0') < 0) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    let currentName = '';
    for (const line of ls.slice(3)) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      if (t.startsWith(';')) {
        const ct = t.substring(1).trim();
        if (ct.length > 0) {
          currentName = ct;
        }
        continue;
      }
      const m = /^\s*(\d+)\s+(\d+)\s+(\d+).*$/.exec(line);
      if (m === null) {
        continue;
      }
      p.colors.push(rgbColor(parseInt(m[1], 10) / 255, parseInt(m[2], 10) / 255, parseInt(m[3], 10) / 255, 1,
        currentName));
      currentName = '';
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = 'Palette\nVersion 4.0\n-----------\n';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      if (c.name.length > 0) {
        s += `; ${c.name}\n`;
      }
      const v = rgbInts(c);
      s += `${v[0]} ${v[1]} ${v[2]}\n`;
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Skencil

export class SkencilPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const ls = lines(bytesText(data));
    if (ls.length === 0 || ls[0].indexOf('##Sketch RGBPalette 0') < 0) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    for (const line of ls.slice(1)) {
      const m = /^\s*(\d*\.?\d+|\d+)\s+(\d*\.?\d+|\d+)\s+(\d*\.?\d+|\d+)\s+(.*)$/.exec(line);
      if (m === null) {
        continue;
      }
      p.colors.push(rgbColor(Number(m[1]), Number(m[2]), Number(m[3]), 1, m[4].trim()));
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '##Sketch RGBPalette 0\n';
    palette.allColors().map(rgbOf).forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      s += `${decFmt(rgb.rf, 6)} ${decFmt(rgb.gf, 6)} ${decFmt(rgb.bf, 6)}`;
      if (c.name.length > 0) {
        s += ` ${c.name}`;
      }
      s += '\n';
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Swift

export class SwiftPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const text = bytesText(data);
    const p = new Palette();
    const re = new RegExp('#colorLiteral\\s*\\(\\s*red:\\s*([\\d.]+)\\s*,\\s*green:\\s*([\\d.]+)\\s*,\\s*blue:\\s*' +
      '([\\d.]+)\\s*,\\s*alpha:\\s*([\\d.]+)\\s*\\)\\s*,?\\s*//\\s*([^#\\n]*?)(?=\\s*#colorLiteral|$)', 'gim');
    let idx = 0;
    let m: RegExpExecArray | null = re.exec(text);
    while (m !== null) {
      const name = m[5].trim();
      p.colors.push(rgbColor(doubleOrNull(m[1]) ?? 0, doubleOrNull(m[2]) ?? 0, doubleOrNull(m[3]) ?? 0,
        doubleOrNull(m[4]) ?? 1, name.length > 0 ? name : `Color_${idx}`));
      idx++;
      m = re.exec(text);
    }
    const pc = /^\s*\/\/\s*Palette:\s*(.+)\s*$/m.exec(text);
    if (pc !== null) {
      p.name = pc[1].trim();
    } else {
      const st = /struct\s+(\w+)/.exec(text);
      if (st !== null) {
        p.name = st[1];
      }
    }
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const mapColors = (group: ColorGroup, offset: number): string => {
      const mapped: RGBc[] = [];
      group.colors.forEach((c: PaletteColor) => {
        try {
          mapped.push(rgbOf(c).toRgb());
        } catch (e) {
          // skip
        }
      });
      if (mapped.length === 0) {
        return '';
      }
      let r = `   // Group (${group.name})\n   static let group${offset}: [CGColor] = [`;
      mapped.forEach((rgb: RGBc, i: number) => {
        const orig = i < group.colors.length ? group.colors[i] : undefined;
        const nc = orig !== undefined && orig.name.length > 0 ? ` // ${orig.name}` : '';
        if (i % 8 === 0) {
          r += '\n     ';
        }
        r += ` #colorLiteral(red: ${decFmt(rgb.rf, 4)}, green: ${decFmt(rgb.gf, 4)}, blue: ${decFmt(rgb.bf, 4)}, ` +
          `alpha: ${decFmt(rgb.af, 4)}),${nc}`;
      });
      return r + '\n   ]\n\n';
    };
    let s = '';
    if (palette.name.length > 0) {
      s += `// Palette: ${palette.name}\n`;
    }
    s += 'struct ExportedPalettes {\n';
    palette.allGroups().forEach((g: ColorGroup, i: number) => s += mapColors(g, i));
    s += '}\n';
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Kotlin

function ktFormatColor(rgb: RGBc): string {
  const r = Math.min(255, toInt(rgb.rf * 255));
  const g = Math.min(255, toInt(rgb.gf * 255));
  const b = Math.min(255, toInt(rgb.bf * 255));
  const a = Math.min(255, toInt(rgb.af * 255));
  const argb = ((a << 24) | (r << 16) | (g << 8) | b) >>> 0;
  return `Color(0x${argb.toString(16).toUpperCase().padStart(8, '0')})`;
}

function ktSanitize(name: string): string {
  const s = name.replace(/[^a-zA-Z0-9_]/g, '_').replace(/^[0-9]/, (d: string) => `_${d}`);
  return s.length > 0 ? s : 'color';
}

export class KotlinPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const text = bytesText(data);
    const p = new Palette();
    const re = /(?:val\s+(\w+)\s*:\s*Color\s*=\s*)?Color\s*\(\s*0x([0-9A-Fa-f]{6,8})\s*\)/gi;
    const seen = new Set<string>();
    let idx = 0;
    let m: RegExpExecArray | null = re.exec(text);
    while (m !== null) {
      const name = m[1] ?? '';
      const hex = m[2];
      const v = parseInt(hex, 16);
      let r: number;
      let g: number;
      let b: number;
      let a: number;
      if (hex.length === 8) {
        a = (Math.floor(v / 0x1000000) % 256) / 255;
        r = ((v >>> 16) & 0xFF) / 255;
        g = ((v >>> 8) & 0xFF) / 255;
        b = (v & 0xFF) / 255;
      } else {
        r = ((v >>> 16) & 0xFF) / 255;
        g = ((v >>> 8) & 0xFF) / 255;
        b = (v & 0xFF) / 255;
        a = 1;
      }
      const key = `${toInt(r * 255)},${toInt(g * 255)},${toInt(b * 255)}`;
      if (!seen.has(key)) {
        seen.add(key);
        p.colors.push(rgbColor(r, g, b, a, name.length > 0 ? name : `Color_${idx}`));
        idx++;
      }
      m = re.exec(text);
    }
    const on = /object\s+(\w+)/.exec(text);
    if (on !== null) {
      p.name = on[1];
    } else {
      const cm = /Exported palette:\s*(.+)/.exec(text);
      if (cm !== null) {
        p.name = cm[1].trim();
      }
    }
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let pkg = 'palette';
    if (palette.name.length > 0) {
      const c = palette.name.toLowerCase().replace(/[^a-z0-9]/g, '');
      if (c.length > 0 && /[a-z]/.test(c.charAt(0))) {
        pkg = c;
      }
    }
    let s = `package ${pkg}\n\nimport androidx.compose.ui.graphics.Color\n\n/**\n` +
      ` * Exported palette: ${palette.name.length > 0 ? palette.name : 'Untitled'}\n` +
      ` * Total colors: ${palette.totalColorCount}\n */\nobject ExportedPalette {\n\n`;
    const all = palette.allColors();
    if (all.length > 0) {
      s += '    // Individual color constants\n';
      all.forEach((c: PaletteColor, i: number) => {
        const n = c.name.length > 0 ? ktSanitize(c.name) : `color${i}`;
        s += `    val ${n}: Color = ${ktFormatColor(rgbOf(c).toRgb())}\n`;
      });
      s += '\n';
    }
    palette.allGroups().forEach((g: ColorGroup, gi: number) => {
      if (g.colors.length === 0) {
        return;
      }
      const gn = g.name.length > 0 && g.name !== 'global' ? ktSanitize(g.name) : `group${gi}`;
      s += `    // Group: ${g.name}\n    val ${gn}: List<Color> = listOf(\n`;
      g.colors.forEach((c: PaletteColor, i: number) => {
        s += `        ${ktFormatColor(rgbOf(c).toRgb())}`;
        if (i < g.colors.length - 1) {
          s += ',';
        }
        s += '\n';
      });
      s += '    )\n\n';
    });
    if (all.length > 0) {
      s += '    /**\n     * All colors from all groups\n     */\n    val allColors: List<Color> = listOf(\n';
      all.forEach((c: PaletteColor, i: number) => {
        s += `        ${ktFormatColor(rgbOf(c).toRgb())}`;
        if (i < all.length - 1) {
          s += ',';
        }
        s += '\n';
      });
      s += '    )\n';
    }
    s += '}\n';
    return textBytes(s);
  }
}
