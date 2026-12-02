// More palette coders of lib/palette/coders: CPL, CorelDraw V3, DCP, Paint Shop Pro, SKP, CLF, Infinite Painter,
// Affinity (afpalette), Xara (JCW), Autodesk Color Book, Image (PNG strip).
import { image } from '@kit.ImageKit';
import {
  BytesReader, BytesWriter, bytesText, cmykColor, ColorGroup, CS_CMYK, CS_GRAY, CS_LAB, CS_RGB, CT_GLOBAL, CT_NORMAL,
  CT_SPOT, errCannotCreateColor, errInvalidBOM, errInvalidFormat, errTooFewColors, errUnsupportedPaletteType,
  grayColor, hsbColor, hslColor, kDouble, labColor, latin1Decode, latin1Encode, lines, Palette, PaletteCoderException,
  PaletteColor, rgbColor, textBytes, toInt, utf8Decode, xmlDecoded, xmlEscaped
} from './PaletteModel';
import { PaletteCoder, rgbOf } from './TextCoders';
import { parseXml, XmlAttrs } from './XmlCoders';

function c255(v: number): number {
  return Math.min(255, Math.max(0, toInt(v * 255)));
}

// ------------------------------------------------------------------------------------------- CPL (Corel Palette)

const CPL_SPOT_TYPES: number[] = [3, 8, 9, 10, 11, 16, 17, 18, 20, 21, 22, 23, 26, 27, 28, 29, 30, 31, 32, 35, 36, 37];

class CplHeader {
  hid: number;
  offset: number;

  constructor(hid: number, offset: number) {
    this.hid = hid;
    this.offset = offset;
  }
}

export class CPLPaletteCoder implements PaletteCoder {
  // one colour model block: [space, components] or undefined (unknown model, 8 bytes skipped)
  private readModel(r: BytesReader): Object[] | undefined {
    const model = r.readUInt16(true);
    r.seek(2);
    if (model === 2) {
      r.seek(4);
      const c = r.readBytes(4);
      return [CS_CMYK, [c[0] / 100, c[1] / 100, c[2] / 100, c[3] / 100]];
    }
    if (model === 3 || model === 17) {
      r.seek(4);
      const c = r.readBytes(4);
      return [CS_CMYK, [c[0] / 255, c[1] / 255, c[2] / 255, c[3] / 255]];
    }
    if (model === 4) {
      r.seek(4);
      const c = r.readBytes(4);
      return [CS_CMYK, [c[0] / 255, c[1] / 255, c[2] / 255, 0]];
    }
    if (model === 5 || model === 21) {
      r.seek(4);
      const c = r.readBytes(3);
      r.seek(1);
      return [CS_RGB, [c[2] / 255, c[1] / 255, c[0] / 255]];
    }
    if (model === 9) {
      r.seek(4);
      const k = r.readUInt8();
      r.seek(3);
      return [CS_GRAY, [(255 - k) / 255]];
    }
    r.seek(8);
    return undefined;
  }

  async decode(data: Uint8Array): Promise<Palette> {
    const r = new BytesReader(data);
    const p = new Palette();
    let spot = false;
    let paletteType = 0;
    const version = r.readUInt16(false);
    let count = 0;
    if (version === 0xDCDC) {
      const n = r.readUInt8();
      if (n > 0) {
        p.name = r.readStringASCII(n);
      }
      count = r.readUInt16(true);
    } else if (version === 0xCCBC || version === 0xCCDC) {
      count = r.readUInt16(true);
    } else {
      const hc = r.readInt32(true);
      const headers: CplHeader[] = [];
      for (let i = 0; i < hc; i++) {
        headers.push(new CplHeader(r.readInt32(true), r.readInt32(true)));
      }
      if (headers.length > 0) {
        r.seekSet(headers[0].offset);
        const n = r.readUInt8();
        let name = '';
        if (n > 0) {
          name = version === 0xCDDC ? latin1Decode(r.readBytes(n)) : r.readStringUTF16(true, n);
        }
        p.name = name;
      }
      if (headers.length > 1) {
        r.seekSet(headers[1].offset);
        paletteType = r.readUInt16(true);
      }
      if (headers.length > 2) {
        r.seekSet(headers[2].offset);
        count = r.readUInt16(true);
        spot = CPL_SPOT_TYPES.indexOf(paletteType) >= 0;
        r.seekSet(headers[2].offset + 2);
      }
    }
    const isLong = [0xCDBC, 0xCDDC, 0xCDDD].indexOf(version) >= 0 && paletteType < 38 && paletteType !== 5 &&
      paletteType !== 16;
    const type = spot ? CT_SPOT : CT_NORMAL;
    for (let i = 0; i < count; i++) {
      if (isLong) {
        r.readUInt32(true);
      }
      const m1 = this.readModel(r);
      const m2 = isLong ? this.readModel(r) : undefined;
      const nl = r.readUInt8();
      let name = '';
      if (nl > 0) {
        name = [0xCDDC, 0xDCDC, 0xCCDC].indexOf(version) >= 0 ? latin1Decode(r.readBytes(nl)) :
          r.readStringUTF16(true, nl);
      }
      [m1, m2].forEach((m: Object[] | undefined) => {
        if (m !== undefined) {
          try {
            p.colors.push(new PaletteColor(name, type, m[0] as string, m[1] as number[], 1));
          } catch (e) {
            // skip
          }
        }
      });
      if (version === 0xCDDD) {
        r.readUInt32(true);
        r.readUInt32(true);
        r.readUInt32(true);
      }
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const all = palette.allColors();
    if (all.length === 0) {
      throw errTooFewColors();
    }
    w.writeUInt16(0xDCDC, false);
    const fn = latin1Encode(palette.name.length > 0 ? palette.name : 'Palette');
    const fl = Math.min(255, fn.length);
    w.writeUInt8(fl);
    w.writeData(fn.slice(0, fl));
    w.writeUInt16(all.length, true);
    all.forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      w.writeUInt16(5, true);
      w.writePattern([0, 0, 0, 0, 0, 0]);
      w.writePattern([c255(rgb.bf), c255(rgb.gf), c255(rgb.rf), 0]);
      const nb = latin1Encode(c.name);
      const nl = Math.min(255, nb.length);
      w.writeUInt8(nl);
      w.writeData(nb.slice(0, nl));
    });
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- CorelDraw V3 (.pal)

function roundHalfEven(x: number): number {
  const r = Math.round(x);
  return Math.abs(x % 1) === 0.5 && r % 2 !== 0 ? r - 1 : r;
}

export class CorelDraw3PaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    const re = /"(.*)"[ \t]*(\d*\.?\d+)[ \t]*(\d*\.?\d+)[ \t]*(\d*\.?\d+)[ \t]*(\d*\.?\d+)[ \t]*/;
    lines(bytesText(data)).forEach((line: string) => {
      const m = re.exec(line.trim());
      if (m !== null) {
        p.colors.push(cmykColor(Number(m[2]) / 100, Number(m[3]) / 100, Number(m[4]) / 100, Number(m[5]) / 100, 1,
          m[1]));
      }
    });
    if (p.allColors().length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '';
    palette.allColors().map((c: PaletteColor) => c.colorSpace === CS_CMYK ? c : c.converted(CS_CMYK))
      .forEach((c: PaletteColor) => {
        const k = c.toCmyk();
        s += `"${c.name}"    ${roundHalfEven(k.cf * 100)}    ${roundHalfEven(k.mf * 100)}    ` +
          `${roundHalfEven(k.yf * 100)}    ${roundHalfEven(k.kf * 100)}\r\n`;
      });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- DCP

export class DCPPaletteCoder implements PaletteCoder {
  private readColor(r: BytesReader): PaletteColor {
    if (r.readUInt8() !== 0xC0) {
      throw errInvalidBOM();
    }
    const name = r.readPascalStringUTF16(true);
    const id = r.readUInt8();
    let space: string;
    let comps: number[];
    if (id === 1) {
      space = CS_CMYK;
      comps = [r.readFloat32(true), r.readFloat32(true), r.readFloat32(true), r.readFloat32(true)];
    } else if (id === 2) {
      space = CS_RGB;
      comps = [r.readFloat32(true), r.readFloat32(true), r.readFloat32(true)];
    } else if (id === 3) {
      space = CS_LAB;
      comps = [r.readFloat32(true), r.readFloat32(true), r.readFloat32(true)];
    } else if (id === 4) {
      space = CS_GRAY;
      comps = [r.readFloat32(true)];
    } else {
      throw errInvalidFormat();
    }
    const alpha = r.readFloat32(true);
    const t = r.readUInt8();
    const type = t === 1 ? CT_GLOBAL : (t === 2 ? CT_SPOT : (t === 3 ? CT_NORMAL : ''));
    if (type.length === 0) {
      throw errInvalidFormat();
    }
    return new PaletteColor(name, type, space, comps, alpha);
  }

  async decode(data: Uint8Array): Promise<Palette> {
    const r = new BytesReader(data);
    if (r.readUInt16(true) !== 32156 || r.readUInt16(true) !== 1) {
      throw errInvalidBOM();
    }
    const p = new Palette(r.readPascalStringUTF16(true));
    const gc = r.readUInt16(true);
    const groups: ColorGroup[] = [];
    for (let i = 0; i < gc; i++) {
      if (r.readUInt8() !== 0xEA) {
        throw errInvalidBOM();
      }
      const gn = r.readPascalStringUTF16(true);
      const cc = r.readUInt16(true);
      const colors: PaletteColor[] = [];
      for (let j = 0; j < cc; j++) {
        colors.push(this.readColor(r));
      }
      groups.push(new ColorGroup(gn, colors));
    }
    if (groups.length === 0) {
      throw errInvalidFormat();
    }
    p.colors = groups[0].colors;
    p.groups = groups.slice(1);
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    w.writeUInt16(32156, true);
    w.writeUInt16(1, true);
    w.writePascalStringUTF16(palette.name, true);
    const groups = palette.allGroups();
    w.writeUInt16(groups.length, true);
    groups.forEach((g: ColorGroup) => {
      w.writeByte(0xEA);
      w.writePascalStringUTF16(g.name, true);
      w.writeUInt16(g.colors.length, true);
      g.colors.forEach((c: PaletteColor) => {
        w.writeByte(0xC0);
        w.writePascalStringUTF16(c.name, true);
        w.writeUInt8(c.colorSpace === CS_CMYK ? 1 : (c.colorSpace === CS_RGB ? 2 : (c.colorSpace === CS_LAB ? 3 : 4)));
        c.colorComponents.forEach((v: number) => w.writeFloat32(v, true));
        w.writeFloat32(c.alpha, true);
        w.writeUInt8(c.colorType === CT_GLOBAL ? 1 : (c.colorType === CT_SPOT ? 2 : 3));
      });
    });
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- Paint Shop Pro (JASC)

export class PaintShopProPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const ls = lines(bytesText(data));
    if (ls.length < 3 || ls[0].indexOf('JASC-PAL') < 0 || ls[1] !== '0100' || !/^[+-]?\d+$/.test(ls[2])) {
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
      const m = /^\s*(\d+)\s+(\d+)\s+(\d+)\s*$/.exec(line);
      if (m !== null) {
        p.colors.push(rgbColor(parseInt(m[1], 10) / 255, parseInt(m[2], 10) / 255, parseInt(m[3], 10) / 255, 1,
          currentName));
        currentName = '';
      }
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const colors = palette.allColors().map(rgbOf);
    let s = `JASC-PAL\n0100\n${colors.length}\n`;
    colors.forEach((c: PaletteColor) => {
      if (c.name.length > 0) {
        s += `; ${c.name}\n`;
      }
      const rgb = c.toRgb();
      s += `${c255(rgb.rf)} ${c255(rgb.gf)} ${c255(rgb.bf)}\n`;
    });
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- SKP (sK1)

export class SKPPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const ls = lines(bytesText(data));
    if (ls.length === 0 || ls[0].indexOf('##sK1 palette') < 0) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    const colorRe = /color\(\['RGB', \[(\d+(?:\.\d+)?), (\d+(?:\.\d+)?), (\d+(?:\.\d+)?)], (\d+(?:\.\d+)?),.*?'(.*?)'/;
    for (const line of ls.slice(1)) {
      const t = line.trim();
      if (t.length === 0) {
        continue;
      }
      const nm = /set_name\(.*?'(.*?)'\)/.exec(t);
      if (nm !== null && nm[1].length > 0) {
        p.name = nm[1];
      }
      const m = colorRe.exec(t);
      if (m !== null) {
        p.colors.push(rgbColor(Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4]), m[5]));
      }
    }
    if (p.allColors().length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const clean = (v: string): string => v.replace(/'/g, '_').replace(/"/g, '_');
    let s = `##sK1 palette\nPalette.Builder()\nset_name('${clean(palette.name)}')\n` +
      'set_source(\'ColorPaletteCodable\')\nset_columns(4)\n';
    palette.allColors().forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      s += `color(['RGB', [${kDouble(rgb.rf)}, ${kDouble(rgb.gf)}, ${kDouble(rgb.bf)}], ${kDouble(rgb.af)}, ` +
        `'${clean(c.name)}'])\n`;
    });
    s += 'palette_end()\n';
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- CLF (LAB colours)

export class CLFPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    lines(bytesText(data)).forEach((line: string) => {
      const c = line.split('\t');
      if (c.length !== 4) {
        return;
      }
      const num = (s: string): number => {
        const t = s.replace(/,/g, '.').trim();
        return t.length === 0 ? NaN : Number(t);
      };
      const l = num(c[1]);
      const a = num(c[2]);
      const b = num(c[3]);
      if (isNaN(l) || isNaN(a) || isNaN(b)) {
        return;
      }
      p.colors.push(labColor(l, a, b, 1, c[0]));
    });
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const out = palette.allColors().map((c: PaletteColor) => {
      const lab = c.colorSpace === CS_LAB ? c : c.converted(CS_LAB);
      const k = lab.colorComponents;
      return `${c.name.length > 0 ? c.name : 'Color'}\t${kDouble(k[0])}\t${kDouble(k[1])}\t${kDouble(k[2])}`;
    });
    return textBytes(out.join('\n'));
  }
}

// ------------------------------------------------------------------------------------------- Infinite Painter (.clrs)

export class InfinitePainterPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const o = JSON.parse(utf8Decode(data)) as Record<string, Object>;
    if (o === null || typeof o !== 'object' || !Array.isArray(o['colors'])) {
      throw errInvalidFormat();
    }
    const colors = (o['colors'] as Object[]).map((v: Object) => {
      if (typeof v !== 'number' || !Number.isInteger(v)) {
        throw errInvalidFormat();
      }
      const argb = (v as number) >>> 0;
      return rgbColor(((argb >>> 16) & 0xFF) / 255, ((argb >>> 8) & 0xFF) / 255, (argb & 0xFF) / 255,
        ((argb >>> 24) & 0xFF) / 255);
    });
    return new Palette(typeof o['name'] === 'string' ? o['name'] as string : '', colors);
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const ints = palette.allColors().map((c: PaletteColor) => {
      const rgb = c.toRgb();
      return (0xFF << 24) | (Math.round(rgb.rf * 255) << 16) | (Math.round(rgb.gf * 255) << 8) |
      Math.round(rgb.bf * 255);
    });
    let s = '{\n';
    if (ints.length === 0) {
      s += '    "colors": []';
    } else {
      s += '    "colors": [\n' + ints.map((v: number) => `        ${v}`).join(',\n') + '\n    ]';
    }
    if (palette.name.length > 0) {
      s += `,\n    "name": ${JSON.stringify(palette.name)}`;
    }
    s += '\n}';
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Affinity (.afpalette)

export class AFPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const r = new BytesReader(data);
    const p = new Palette();
    let unsupported = false;
    // BOM, else a NClP marker anywhere
    let bomOk = false;
    try {
      const bom = r.readUInt32(true);
      bomOk = bom === 0x414BFF00 || bom === 0x00FF4B41;
    } catch (e) {
      bomOk = false;
    }
    if (!bomOk) {
      r.seekSet(0);
      let found = r.findPattern([0x4E, 0x43, 0x6C, 0x50]);
      if (found < 0) {
        found = r.findPattern([0x50, 0x6C, 0x43, 0x4E]);
      }
      if (found < 0) {
        throw errInvalidBOM();
      }
      r.seekSet(found + 4);
    }
    try {
      r.seekToNextInstanceOfPattern([0x4E, 0x43, 0x6C, 0x50]);
      r.seek(4);
    } catch (e) {
      try {
        r.seekToNextInstanceOfPattern([0x50, 0x6C, 0x43, 0x4E]);
        r.seek(4);
      } catch (e2) {
        throw errInvalidFormat();
      }
    }
    let fl = 0;
    try {
      fl = r.readUInt32(true);
    } catch (e) {
      throw errInvalidFormat();
    }
    try {
      p.name = fl <= 0 ? '' : r.readStringASCII(fl);
    } catch (e) {
      p.name = '';
    }
    try {
      try {
        r.seekToNextInstanceOfPattern([0x56, 0x6C, 0x61, 0x50]);
      } catch (e) {
        r.seekToNextInstanceOfPattern([0x50, 0x61, 0x6C, 0x56]);
      }
      r.seek(4);
    } catch (e) {
      throw errInvalidFormat();
    }
    let count = 0;
    try {
      count = r.readUInt32(true);
    } catch (e) {
      throw errInvalidFormat();
    }
    const colors: PaletteColor[] = [];
    const skipTo = (marker: string, len: number): void => {
      try {
        r.seekToNextInstanceOfASCII(marker);
        r.seek(len);
      } catch (e) {
        // values may follow directly
      }
    };
    for (let i = 0; i < count; i++) {
      try {
        try {
          r.seekToNextInstanceOfASCII('rloC');
        } catch (e) {
          if (colors.length === 0) {
            throw errInvalidFormat();
          }
          break;
        }
        r.seek(4);
        r.trySkipBytes(6);
        let ct = '';
        try {
          ct = r.readStringASCII(4);
        } catch (e) {
          if (colors.length === 0) {
            throw errInvalidFormat();
          }
          break;
        }
        if (ct === 'ABGR') {
          skipTo('Dloc_', 5);
          colors.push(rgbColor(r.readFloat32(true), r.readFloat32(true), r.readFloat32(true)));
        } else if (ct === 'ABAL') {
          skipTo('<loc_', 5);
          const l = r.readUInt16(true);
          const a = r.readUInt16(true);
          const b = r.readUInt16(true);
          colors.push(labColor(l / 65535 * 100, a / 65535 * 256 - 128, b / 65535 * 256 - 128).converted(CS_RGB));
        } else if (ct === 'KYMC') {
          skipTo('Hloc_', 5);
          colors.push(cmykColor(r.readFloat32(true), r.readFloat32(true), r.readFloat32(true), r.readFloat32(true)));
        } else if (ct === 'ALSH') {
          skipTo('Dloc_', 5);
          colors.push(hslColor(r.readFloat32(true), r.readFloat32(true), r.readFloat32(true)));
        } else if (ct === 'YARG') {
          skipTo('<loc_', 5);
          colors.push(grayColor(r.readFloat32(true)));
        } else {
          unsupported = true;
          throw errCannotCreateColor();
        }
      } catch (e) {
        if (e instanceof PaletteCoderException) {
          if (unsupported) {
            throw errUnsupportedPaletteType();
          }
        }
        if (colors.length === 0) {
          throw errInvalidFormat();
        }
        break;
      }
    }
    try {
      let idx = r.findPattern([0x56, 0x4E, 0x61, 0x50]);
      if (idx < 0) {
        idx = r.findPattern([0x50, 0x61, 0x4E, 0x56]);
      }
      if (idx >= 0) {
        r.seekSet(idx + 4);
        r.readUInt32(true);
        const nc = r.readUInt32(true);
        for (let i = 0; i < Math.min(nc, colors.length); i++) {
          try {
            const len = r.readUInt32(true);
            colors[i] = colors[i].withName(r.readStringUTF8(len));
          } catch (e) {
            break;
          }
        }
      }
    } catch (e) {
      // names are optional
    }
    if (colors.length === 0) {
      throw errInvalidFormat();
    }
    p.colors = colors;
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const all = palette.allColors();
    if (all.length === 0) {
      throw errTooFewColors();
    }
    w.writeUInt32(0x414BFF00, true);
    w.writeUInt32(11, true);
    w.writePattern([0x50, 0x6C, 0x43, 0x4E]);
    w.writeStringASCIIWithLength(palette.name.length > 0 ? palette.name : 'Palette', true);
    w.writePattern([0x50, 0x61, 0x6C, 0x56]);
    w.writeUInt32(all.length, true);
    all.forEach((c: PaletteColor) => {
      w.writePattern([0x72, 0x6C, 0x6F, 0x43, 0, 0, 0, 0, 0, 0, 0x41, 0x42, 0x47, 0x52, 0x44, 0x6C, 0x6F, 0x63, 0x5F]);
      const rgb = c.toRgb();
      w.writeFloat32(rgb.rf, true);
      w.writeFloat32(rgb.gf, true);
      w.writeFloat32(rgb.bf, true);
    });
    w.writePattern([0x50, 0x61, 0x4E, 0x56]);
    w.writeUInt32(0, true);
    w.writeUInt32(all.length, true);
    all.forEach((c: PaletteColor) => w.writeStringUTF8WithLength(c.name.length > 0 ? c.name : 'Color', true));
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- Xara (JCW)

export class JCWPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const r = new BytesReader(data);
    if (r.readStringASCII(3) !== 'JCW') {
      throw errInvalidBOM();
    }
    r.readUInt8();
    const n = r.readUInt16(true);
    const cs = r.readUInt8();
    const nameLength = r.readUInt8();
    let space: string;
    let type: string;
    if (cs === 1 || cs === 8) {
      space = 'CMYK';
      type = CT_NORMAL;
    } else if (cs === 9) {
      space = 'CMYK';
      type = CT_SPOT;
    } else if (cs === 2 || cs === 10) {
      space = 'RGB';
      type = CT_NORMAL;
    } else if (cs === 11) {
      space = 'RGB';
      type = CT_SPOT;
    } else if (cs === 3 || cs === 12) {
      space = 'HSB';
      type = CT_NORMAL;
    } else if (cs === 13) {
      space = 'HSB';
      type = CT_SPOT;
    } else {
      throw errInvalidFormat();
    }
    const p = new Palette();
    for (let i = 0; i < n; i++) {
      const c = [0, 1, 2, 3].map(() => Math.min(10000, r.readUInt16(true)));
      let name = latin1Decode(r.readBytes(nameLength)).replace(/\u0000+$/, '');
      if (name.length === 0) {
        name = `c${i}`;
      }
      if (space === 'RGB') {
        p.colors.push(rgbColor(c[0] / 10000, c[1] / 10000, c[2] / 10000, 1, name, type));
      } else if (space === 'CMYK') {
        p.colors.push(cmykColor(c[0] / 10000, c[1] / 10000, c[2] / 10000, c[3] / 10000, 1, name, type));
      } else {
        p.colors.push(hsbColor(c[0] / 10000, c[1] / 10000, c[2] / 10000, 1, name, type));
      }
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const colors = palette.allColors().map(rgbOf);
    w.writeStringASCII('JCW');
    w.writeUInt8(1);
    w.writeUInt16(colors.length, true);
    w.writeUInt8(10);
    w.writeUInt8(14);
    colors.forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      w.writeUInt16(toInt(rgb.rf * 10000) & 0xFFFF, true);
      w.writeUInt16(toInt(rgb.gf * 10000) & 0xFFFF, true);
      w.writeUInt16(toInt(rgb.bf * 10000) & 0xFFFF, true);
      w.writeUInt16(0, true);
      const nb = latin1Encode(c.name);
      const padded = new Uint8Array(14);
      padded.set(nb.slice(0, 14));
      w.writeData(padded);
    });
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- Autodesk Color Book

export class AutodeskColorBookCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    let group: ColorGroup | undefined = undefined;
    let colorName: string | undefined = undefined;
    let r: number | undefined = undefined;
    let g: number | undefined = undefined;
    let b: number | undefined = undefined;
    let chars = '';
    const int255 = (s: string): number | undefined => /^[+-]?\d+$/.test(s) ? Math.min(255, Math.max(0, parseInt(s,
      10))) : undefined;
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        chars = '';
        const e = q.trim().toLowerCase();
        if (e === 'colorpage') {
          group = new ColorGroup(xmlDecoded(a.get('name') ?? ''));
        } else if (e === 'colorentry' || e === 'pagecolor') {
          r = undefined;
          g = undefined;
          b = undefined;
          colorName = undefined;
        }
      },
      end: (q: string) => {
        const e = q.trim().toLowerCase();
        const content = chars.trim();
        if (e === 'bookname') {
          if (content.length > 0) {
            p.name = content;
          }
        } else if (e === 'colorname') {
          if (content.length > 0) {
            colorName = content;
          }
        } else if (e === 'red') {
          r = int255(content);
        } else if (e === 'green') {
          g = int255(content);
        } else if (e === 'blue') {
          b = int255(content);
        } else if (e === 'colorentry' || e === 'pagecolor') {
          if (r !== undefined && g !== undefined && b !== undefined) {
            if (group === undefined) {
              group = new ColorGroup();
            }
            group.colors.push(rgbColor(r / 255, g / 255, b / 255, 1, colorName ?? ''));
          }
          r = undefined;
          g = undefined;
          b = undefined;
          colorName = undefined;
        } else if (e === 'colorpage') {
          const gr = group;
          if (gr !== undefined && gr.colors.length > 0) {
            if (p.colors.length === 0 && p.groups.length === 0) {
              p.colors = p.colors.concat(gr.colors);
              if (gr.name.length > 0 && p.name.length === 0) {
                p.name = gr.name;
              }
            } else {
              if (gr.name.length === 0) {
                gr.name = `Color Page ${p.groups.length + 1}`;
              }
              p.groups.push(gr);
            }
          }
          group = undefined;
        }
        chars = '';
      },
      chars: (t: string) => {
        chars += t;
      }
    });
    if (p.colors.length === 0 && p.groups.length > 0) {
      p.colors = p.groups[0].colors;
      p.groups.splice(0, 1);
    }
    if (p.colors.length === 0 && p.groups.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = '<?xml version="1.0" encoding="UTF-8"?>\n<colorBook>\n';
    s += `   <bookName>${xmlEscaped(palette.name.length > 0 ? palette.name : 'Untitled')}</bookName>\n`;
    s += '   <majorVersion>1</majorVersion>\n   <minorVersion>0</minorVersion>\n';
    palette.allGroups().forEach((g: ColorGroup) => {
      if (g.colors.length === 0) {
        return;
      }
      s += '   <colorPage>\n';
      g.colors.forEach((c: PaletteColor) => {
        const rgb = c.toRgb();
        s += '      <colorEntry>\n';
        s += `         <colorName>${xmlEscaped(c.name.length > 0 ? c.name : 'Color')}</colorName>\n`;
        s += `         <RGB8>\n            <red>${rgb.r255}</red>\n            <green>${rgb.g255}</green>\n` +
          `            <blue>${rgb.b255}</blue>\n         </RGB8>\n`;
        s += '      </colorEntry>\n';
      });
      s += '   </colorPage>\n';
    });
    s += '</colorBook>\n';
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Image (PNG strip)

const IEND: number[] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82];

export class ImagePaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    let src: image.ImageSource | undefined = undefined;
    let pm: image.PixelMap | undefined = undefined;
    try {
      src = image.createImageSource(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as
      ArrayBuffer);
      pm = await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    } catch (e) {
      if (src !== undefined) {
        await src.release();
      }
      throw errInvalidFormat();
    }
    const info = pm.getImageInfoSync();
    const width = info.size.width;
    const n = Math.floor(width / 32);
    if (n === 0) {
      pm.release();
      await src.release();
      throw errInvalidFormat();
    }
    const px: number[][] = [];
    for (let i = 0; i < n; i++) {
      const x = i * 32 + 16;
      if (x < width) {
        const buf = new ArrayBuffer(4);
        pm.readPixelsSync({ pixels: buf, offset: 0, stride: 4, region: { size: { width: 1, height: 1 }, x: x, y: 0 } });
        const v = new Uint8Array(buf);
        // readPixels gives BGRA
        px.push([v[2], v[1], v[0], v[3]]);
      }
    }
    pm.release();
    await src.release();
    let names: string[] = [];
    try {
      let idx = -1;
      for (let i = 0; i + IEND.length <= data.length; i++) {
        let ok = true;
        for (let j = 0; j < IEND.length; j++) {
          if (data[i + j] !== IEND[j]) {
            ok = false;
            break;
          }
        }
        if (ok) {
          idx = i;
          break;
        }
      }
      if (idx >= 0 && idx + 8 < data.length) {
        const ext = utf8Decode(data.slice(idx + 8));
        if (ext.startsWith('\n; IMAGE_NAMES: ')) {
          const line = lines(ext).find((l: string) => l.startsWith('; IMAGE_NAMES:'));
          if (line !== undefined) {
            names = line.substring('; IMAGE_NAMES: '.length).trim().split('|');
          }
        }
      }
    } catch (e) {
      // no names
    }
    const p = new Palette();
    px.forEach((v: number[], i: number) => {
      p.colors.push(rgbColor(v[0] / 255, v[1] / 255, v[2] / 255, v[3] / 255, i < names.length ? names[i] : ''));
    });
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const colors = palette.allColors();
    if (colors.length === 0) {
      throw errTooFewColors();
    }
    const w = colors.length * 32;
    const h = 32;
    const buf = new Uint8Array(w * h * 4);
    colors.forEach((c: PaletteColor, i: number) => {
      const rgb = c.toRgb();
      const r = c255(rgb.rf);
      const g = c255(rgb.gf);
      const b = c255(rgb.bf);
      const a = c255(rgb.af);
      for (let y = 0; y < h; y++) {
        for (let x = i * 32; x < i * 32 + 32; x++) {
          const o = (y * w + x) * 4;
          buf[o] = b;
          buf[o + 1] = g;
          buf[o + 2] = r;
          buf[o + 3] = a;
        }
      }
    });
    const pm = await image.createPixelMap(buf.buffer as ArrayBuffer, {
      size: { width: w, height: h }, srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: image.AlphaType.UNPREMUL
    });
    const packer = image.createImagePacker();
    const png = new Uint8Array(await packer.packToData(pm, { format: 'image/png', quality: 100 }));
    await packer.release();
    pm.release();
    const tail = textBytes(`\n; IMAGE_NAMES: ${colors.map((c: PaletteColor) => c.name).join('|')}\n`);
    const out = new Uint8Array(png.length + tail.length);
    out.set(png, 0);
    out.set(tail, png.length);
    return out;
  }
}
