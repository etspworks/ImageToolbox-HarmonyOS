// Binary palette coders of lib/palette/coders: ACO, ACT, ASE, ACB, RIFF, VGA 24-bit, VGA 18-bit.
import {
  BytesReader, BytesWriter, cmykColor, ColorGroup, CS_CMYK, CS_GRAY, CS_LAB, CS_RGB, CT_GLOBAL, CT_NORMAL, CT_SPOT,
  errGroupAlreadyOpen, errGroupNotOpen, errInvalidASEHeader, errInvalidBOM, errInvalidFormat,
  errInvalidVersion, errTooFewColors, errUnknownBlockType, errUnknownColorMode, errUnknownColorType,
  errUnsupportedColorSpace, grayColor, labColor, Palette, PaletteColor, rgbColor, RGBc, textBytes, toInt, utf8Decode,
  utf16Encode
} from './PaletteModel';
import { PaletteCoder, rgbOf } from './TextCoders';

function c255(v: number): number {
  return Math.min(255, Math.max(0, toInt(v * 255)));
}

// ------------------------------------------------------------------------------------------- ACO

const ACO_RGB = 0;
const ACO_HSB = 1;
const ACO_CMYK = 2;
const ACO_LAB = 7;
const ACO_GRAY = 8;

function hsbToRgb(h: number, s: number, b: number): number[] {
  const c = b * s;
  const x = c * (1 - Math.abs((h * 6) % 2 - 1));
  const m = b - c;
  let t: number[];
  if (h < 1 / 6) {
    t = [c, x, 0];
  } else if (h < 2 / 6) {
    t = [x, c, 0];
  } else if (h < 3 / 6) {
    t = [0, c, x];
  } else if (h < 4 / 6) {
    t = [0, x, c];
  } else if (h < 5 / 6) {
    t = [x, 0, c];
  } else {
    t = [c, 0, x];
  }
  return [t[0] + m, t[1] + m, t[2] + m];
}

export class ACOPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const reader = new BytesReader(data);
    const v1: PaletteColor[] = [];
    const v2: PaletteColor[] = [];
    for (let type = 1; type <= 2; type++) {
      try {
        if (reader.readUInt16() !== type) {
          throw errInvalidVersion();
        }
      } catch (e) {
        if (type === 2 && v1.length > 0) {
          return new Palette('', v1);
        }
        throw errInvalidFormat();
      }
      const count = reader.readUInt16();
      for (let i = 0; i < count; i++) {
        const space = reader.readUInt16();
        const c0 = reader.readUInt16();
        const c1 = reader.readUInt16();
        const c2 = reader.readUInt16();
        const c3 = reader.readUInt16();
        const name = type === 2 ? reader.readAdobePascalStyleString() : '';
        let color: PaletteColor;
        if (space === ACO_RGB) {
          color = rgbColor(c0 / 65535, c1 / 65535, c2 / 65535, 1, name);
        } else if (space === ACO_CMYK) {
          color = cmykColor((65535 - c0) / 65535, (65535 - c1) / 65535, (65535 - c2) / 65535, (65535 - c3) / 65535, 1,
            name);
        } else if (space === ACO_GRAY) {
          color = grayColor(c0 / 10000, 1, name);
        } else if (space === ACO_LAB) {
          color = labColor(c0 / 100, c1 / 100, c2 / 100, 1, name);
        } else if (space === ACO_HSB) {
          const rgb = hsbToRgb(c0 / 65535, c1 / 65535, c2 / 65535);
          color = rgbColor(rgb[0], rgb[1], rgb[2], 1, name);
        } else {
          color = rgbColor(1, 0, 0, 0.5, 'Unsupported Colorspace');
        }
        (type === 1 ? v1 : v2).push(color);
      }
    }
    const p = new Palette('', v2.length > 0 ? v2 : v1);
    if (p.totalColorCount === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const all = palette.allColors();
    const u16 = (v: number): number => toInt(v) & 0xFFFF;
    for (let type = 1; type <= 2; type++) {
      w.writeUInt16(type);
      w.writeUInt16(all.length);
      all.forEach((c: PaletteColor) => {
        let q: number[];
        let model: number;
        if (c.colorSpace === CS_RGB || c.colorSpace === CS_LAB) {
          const rgb = c.colorSpace === CS_RGB ? c.toRgb() : c.converted(CS_RGB).toRgb();
          q = [u16(rgb.rf * 65535), u16(rgb.gf * 65535), u16(rgb.bf * 65535), 0];
          model = ACO_RGB;
        } else if (c.colorSpace === CS_CMYK) {
          const k = c.colorComponents;
          q = [u16(65535 - toInt(k[0] * 65535)), u16(65535 - toInt(k[1] * 65535)), u16(65535 - toInt(k[2] * 65535)),
            u16(65535 - toInt(k[3] * 65535))];
          model = ACO_CMYK;
        } else {
          q = [u16(c.colorComponents[0] * 10000), 0, 0, 0];
          model = ACO_GRAY;
        }
        w.writeUInt16(model);
        q.forEach((v: number) => w.writeUInt16(v));
        if (type === 2) {
          w.writeAdobePascalStyleString(c.name);
        }
      });
    }
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- ACT

export class ACTPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const reader = new BytesReader(data);
    let colors: PaletteColor[] = [];
    for (let i = 0; i < 256; i++) {
      const rgb = reader.readData(3);
      colors.push(rgbColor(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255));
    }
    try {
      const nb = reader.readData(2);
      let n = (nb[0] << 8) | nb[1];
      n = n > 32767 ? n - 65536 : n;
      if (n >= 1 && n < 256) {
        colors = colors.slice(0, n);
      }
    } catch (e) {
      // no count
    }
    try {
      const ab = reader.readData(2);
      let ai = (ab[0] << 8) | ab[1];
      ai = ai > 32767 ? ai - 65536 : ai;
      if (ai >= 0 && ai < colors.length) {
        colors[ai] = colors[ai].withAlpha(0);
      }
    } catch (e) {
      // no transparency index
    }
    try {
      const rest = utf8Decode(data.slice(reader.readPosition));
      const line = rest.split(/\r\n|\n|\r/).find((l: string) => l.startsWith('; ACT_NAMES:'));
      if (line !== undefined) {
        line.substring('; ACT_NAMES: '.length).trim().split('|').forEach((n: string, i: number) => {
          if (i < colors.length && n.length > 0) {
            colors[i] = colors[i].withName(n);
          }
        });
      }
    } catch (e) {
      // no names
    }
    return new Palette('', colors);
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const colors = palette.allColors().map((c: PaletteColor) => c.toRgb()).slice(0, 256);
    for (let i = 0; i < 256; i++) {
      if (i < colors.length) {
        const c = colors[i];
        w.writePattern([c255(c.rf), c255(c.gf), c255(c.bf)]);
      } else {
        w.writePattern([0, 0, 0]);
      }
    }
    if (colors.length < 256) {
      w.writeUInt16(colors.length);
      w.writeUInt16(0xFFFF);
    }
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- ASE

export class ASEPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const reader = new BytesReader(data);
    const p = new Palette();
    const h = reader.readData(4);
    if (h[0] !== 65 || h[1] !== 83 || h[2] !== 69 || h[3] !== 70) {
      throw errInvalidASEHeader();
    }
    reader.readUInt16();
    reader.readUInt16();
    const blocks = reader.readUInt32();
    let group: ColorGroup | undefined = undefined;
    for (let i = 0; i < blocks; i++) {
      const type = reader.readUInt16();
      reader.readUInt32();
      if (type === 0xC001) {
        if (group !== undefined) {
          throw errGroupAlreadyOpen();
        }
        reader.readUInt16();
        group = new ColorGroup(reader.readStringUTF16NullTerminated(false));
      } else if (type === 0xC002) {
        if (group === undefined) {
          throw errGroupNotOpen();
        }
        p.groups.push(group);
        group = undefined;
      } else if (type === 0x0001) {
        const color = this.readColor(reader);
        if (group !== undefined) {
          group.colors.push(color);
        } else {
          p.colors.push(color);
        }
      } else {
        throw errUnknownBlockType();
      }
    }
    if (group !== undefined) {
      p.groups.push(group);
    }
    return p;
  }

  private readColor(reader: BytesReader): PaletteColor {
    reader.readUInt16();
    const name = reader.readStringUTF16NullTerminated(false);
    const mode = reader.readStringASCII(4);
    let comps: number[];
    let space: string;
    if (mode === 'CMYK') {
      space = CS_CMYK;
      comps = [reader.readFloat32(), reader.readFloat32(), reader.readFloat32(), reader.readFloat32()];
    } else if (mode === 'RGB ') {
      space = CS_RGB;
      comps = [reader.readFloat32(), reader.readFloat32(), reader.readFloat32()];
    } else if (mode === 'LAB ') {
      space = CS_LAB;
      comps = [reader.readFloat32() * 100, reader.readFloat32(), reader.readFloat32()];
    } else if (mode === 'Gray') {
      space = CS_GRAY;
      comps = [reader.readFloat32()];
    } else {
      throw errUnknownColorMode(mode);
    }
    const t = reader.readUInt16();
    let type: string;
    if (t === 0) {
      type = CT_GLOBAL;
    } else if (t === 1) {
      type = CT_SPOT;
    } else if (t === 2) {
      type = CT_NORMAL;
    } else {
      throw errUnknownColorType(t);
    }
    return new PaletteColor(name, type, space, comps, 1);
  }

  private nameBlock(w: BytesWriter, name: string): void {
    w.writeUInt16(name.length + 1);
    w.writeData(utf16Encode(name, true));
    w.writePattern([0, 0]);
  }

  private writeColor(w: BytesWriter, c: PaletteColor): void {
    w.writeUInt16(0x0001);
    const cw = new BytesWriter();
    this.nameBlock(cw, c.name);
    const model = c.colorSpace === CS_RGB ? 'RGB ' : (c.colorSpace === CS_CMYK ? 'CMYK' :
      (c.colorSpace === CS_LAB ? 'LAB ' : 'Gray'));
    cw.writeStringASCII(model);
    if (c.colorSpace === CS_LAB) {
      cw.writeFloat32(c.colorComponents[0] / 100);
      cw.writeFloat32(c.colorComponents[1]);
      cw.writeFloat32(c.colorComponents[2]);
    } else {
      c.colorComponents.forEach((v: number) => cw.writeFloat32(v));
    }
    cw.writeUInt16(c.colorType === CT_GLOBAL ? 0 : (c.colorType === CT_SPOT ? 1 : 2));
    w.writeUInt32(cw.size);
    w.writeData(cw.toBytes());
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    w.writePattern([65, 83, 69, 70]);
    w.writeUInt16(1);
    w.writeUInt16(0);
    let total = palette.colors.length + palette.groups.length * 2;
    palette.groups.forEach((g: ColorGroup) => total += g.colors.length);
    w.writeUInt32(total);
    palette.colors.forEach((c: PaletteColor) => this.writeColor(w, c));
    palette.groups.forEach((g: ColorGroup) => {
      w.writeUInt16(0xC001);
      const gw = new BytesWriter();
      this.nameBlock(gw, g.name);
      w.writeUInt32(gw.size);
      w.writeData(gw.toBytes());
      g.colors.forEach((c: PaletteColor) => this.writeColor(w, c));
      w.writeUInt16(0xC002);
      w.writeUInt32(0);
    });
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- ACB (Adobe Color Book)

export class ACBPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const r = new BytesReader(data);
    const p = new Palette();
    if (r.readStringASCII(4) !== '8BCB') {
      throw errInvalidBOM();
    }
    r.readUInt16();
    r.readUInt16();
    let title = r.readAdobePascalStyleString();
    if (title.startsWith('$$$')) {
      const parts = title.split('=');
      title = parts[parts.length - 1];
    }
    p.name = title;
    r.readAdobePascalStyleString();
    r.readAdobePascalStyleString();
    r.readAdobePascalStyleString();
    const count = r.readUInt16();
    r.readUInt16();
    r.readUInt16();
    const cs = r.readUInt16();
    let space: string;
    let n: number;
    if (cs === 0) {
      space = CS_RGB;
      n = 3;
    } else if (cs === 2) {
      space = CS_CMYK;
      n = 4;
    } else if (cs === 7) {
      space = CS_LAB;
      n = 3;
    } else if (cs === 8) {
      space = CS_GRAY;
      n = 1;
    } else {
      throw errUnsupportedColorSpace();
    }
    const cl = (v: number): number => Math.min(1, Math.max(0, v));
    for (let i = 0; i < count; i++) {
      const name = r.readAdobePascalStyleString();
      const code = r.readStringASCII(6);
      const ch = r.readBytes(n);
      if (name.trim().length === 0 && code.trim().length === 0) {
        continue;
      }
      let comps: number[];
      if (space === CS_CMYK) {
        comps = [cl((255 - ch[0]) / 255), cl((255 - ch[1]) / 255), cl((255 - ch[2]) / 255), cl((255 - ch[3]) / 255)];
      } else if (space === CS_RGB) {
        comps = [cl(ch[0] / 255), cl(ch[1] / 255), cl(ch[2] / 255)];
      } else if (space === CS_LAB) {
        comps = [ch[0] / 2.55, ch[1] - 128, ch[2] - 128];
      } else {
        comps = [cl(ch[0] / 255)];
      }
      try {
        p.colors.push(new PaletteColor(name, CT_GLOBAL, space, comps, 1));
      } catch (e) {
        // skip
      }
    }
    try {
      r.readStringASCII(8);
    } catch (e) {
      // no spot identifier
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const all = palette.allColors();
    if (all.length === 0) {
      throw errTooFewColors();
    }
    let target = all[0].colorSpace;
    if (!all.every((c: PaletteColor) => c.colorSpace === target)) {
      target = CS_RGB;
    }
    const acbSpace = target === CS_RGB ? 0 : (target === CS_CMYK ? 2 : (target === CS_LAB ? 7 : 8));
    w.writeStringASCII('8BCB');
    w.writeUInt16(1);
    w.writeUInt16(0);
    w.writeAdobePascalStyleString(palette.name.length > 0 ? palette.name : 'Palette');
    w.writeAdobePascalStyleString('');
    w.writeAdobePascalStyleString('');
    w.writeAdobePascalStyleString('');
    w.writeUInt16(all.length);
    w.writeUInt16(0);
    w.writeUInt16(0);
    w.writeUInt16(acbSpace);
    const cl8 = (v: number): number => Math.min(255, Math.max(0, toInt(v)));
    all.forEach((c0: PaletteColor) => {
      const c = c0.colorSpace === target ? c0 : c0.converted(target);
      w.writeAdobePascalStyleString(c.name.length > 0 ? c.name : 'Color');
      const rgb = c.toRgb();
      const hx = (v: number): string => c255(v).toString(16).toUpperCase().padStart(2, '0');
      w.writeStringASCII(`${hx(rgb.rf)}${hx(rgb.gf)}${hx(rgb.bf)}`.padEnd(6, '0').substring(0, 6));
      const k = c.colorComponents;
      let ch: number[];
      if (target === CS_CMYK) {
        ch = [cl8((1 - k[0]) * 255), cl8((1 - k[1]) * 255), cl8((1 - k[2]) * 255), cl8((1 - k[3]) * 255)];
      } else if (target === CS_RGB) {
        ch = [cl8(k[0] * 255), cl8(k[1] * 255), cl8(k[2] * 255)];
      } else if (target === CS_LAB) {
        ch = [cl8(k[0] * 2.55), cl8(k[1] + 128), cl8(k[2] + 128)];
      } else {
        ch = [cl8(k[0] * 255)];
      }
      w.writePattern(ch);
    });
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- RIFF (.pal)

export class RIFFPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const r = new BytesReader(data);
    if (r.readStringASCII(4) !== 'RIFF') {
      throw errInvalidFormat();
    }
    r.readInt32(true);
    if (r.readStringASCII(4) !== 'PAL ') {
      throw errInvalidFormat();
    }
    const dh = r.readStringASCII(4);
    r.readInt32(true);
    if (dh !== 'data') {
      throw errInvalidFormat();
    }
    r.readInt16(true);
    const n = r.readInt16(true);
    const colors: PaletteColor[] = [];
    for (let i = 0; i < n; i++) {
      const rgb = r.readData(4);
      colors.push(rgbColor(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255));
    }
    try {
      const hdr = r.readInt32(false);
      if (hdr === 0x6E616D65) {
        const size = r.readInt32(true);
        const names = utf8Decode(r.readData(size)).replace(/\u0000+$/, '').split('\n');
        names.forEach((nm: string, i: number) => {
          if (i < colors.length && nm.length > 0) {
            colors[i] = colors[i].withName(nm);
          }
        });
      } else {
        r.seekSet(r.readPosition - 4);
      }
    } catch (e) {
      // no names chunk
    }
    return new Palette('', colors);
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const src = palette.allColors();
    const all = src.map((c: PaletteColor) => c.toRgb());
    const dataSize = 4 + all.length * 4;
    const names = src.map((c: PaletteColor) => c.name);
    const hasNames = names.some((n: string) => n.length > 0);
    const nameBytes = hasNames ? textBytes(names.join('\n')) : new Uint8Array(0);
    const pad = hasNames && nameBytes.length % 2 !== 0 ? 1 : 0;
    const nameTotal = hasNames ? 8 + nameBytes.length + pad : 0;
    w.writeInt32(0x52494646);
    w.writeInt32(4 + 8 + dataSize + nameTotal, true);
    w.writeInt32(0x50414C20);
    w.writeInt32(0x64617461);
    w.writeInt32(dataSize, true);
    w.writeInt16(3, true);
    w.writeInt16(all.length, true);
    all.forEach((c: RGBc) => w.writePattern([c255(c.rf), c255(c.gf), c255(c.bf), 0]));
    if (hasNames) {
      w.writeInt32(0x6E616D65);
      w.writeInt32(nameBytes.length, true);
      w.writeData(nameBytes);
      if (pad !== 0) {
        w.writeByte(0);
      }
    }
    return w.toBytes();
  }
}

// ------------------------------------------------------------------------------------------- VGA 24 / 18 bit

function vgaSplit(all: Uint8Array): Uint8Array[] {
  // a "; Names: a, b\n" text header, then the RGB triplets
  const prefix = '; Names: ';
  let isHeader = all.length >= prefix.length;
  for (let i = 0; i < prefix.length && isHeader; i++) {
    isHeader = all[i] === prefix.charCodeAt(i);
  }
  if (isHeader) {
    const nl = all.indexOf(10);
    if (nl > 0) {
      return [all.slice(prefix.length, nl), all.slice(nl + 1)];
    }
  }
  return [new Uint8Array(0), all];
}

class VGACoder implements PaletteCoder {
  private max: number;

  constructor(max: number) {
    this.max = max;
  }

  async decode(all: Uint8Array): Promise<Palette> {
    const parts = vgaSplit(all);
    const names = parts[0].length > 0 ? utf8Decode(parts[0]).split(', ').map((s: string) => s.trim()) : [];
    const data = parts[1];
    if (data.length === 0 || data.length % 3 !== 0) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    for (let i = 0; i < data.length; i += 3) {
      const r = data[i];
      const g = data[i + 1];
      const b = data[i + 2];
      if (this.max === 63 && (r > 63 || g > 63 || b > 63)) {
        throw errInvalidFormat();
      }
      const idx = i / 3;
      p.colors.push(rgbColor(r / this.max, g / this.max, b / this.max, 1, idx < names.length ? names[idx] : ''));
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const w = new BytesWriter();
    const colors = palette.allColors().map(rgbOf);
    const names = colors.filter((c: PaletteColor) => c.name.length > 0).map((c: PaletteColor) => c.name);
    if (names.length > 0) {
      w.writeData(textBytes(`; Names: ${names.join(', ')}\n`));
    }
    colors.forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      if (this.max === 63) {
        // kotlin.math.round (half even)
        const q = (v: number): number => {
          const x = v * 63;
          let r = Math.round(x);
          if (Math.abs(x % 1) === 0.5 && r % 2 !== 0) {
            r -= 1;
          }
          return Math.min(63, Math.max(0, r));
        };
        w.writePattern([q(rgb.rf), q(rgb.gf), q(rgb.bf)]);
      } else {
        w.writePattern([c255(rgb.rf), c255(rgb.gf), c255(rgb.bf)]);
      }
    });
    return w.toBytes();
  }
}

export class VGA24BitPaletteCoder extends VGACoder {
  constructor() {
    super(255);
  }
}

export class VGA18BitPaletteCoder extends VGACoder {
  constructor() {
    super(63);
  }
}
