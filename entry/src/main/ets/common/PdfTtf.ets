// The app's PDF font (DefaultPdfFont) read as TrueType and embedded the way PdfBox's PDType0Font.load does it:
// a Type0 font, Identity-H, a CIDFontType2 descendant with the used glyphs only (subset: every other glyph left
// empty, glyph ids kept), its widths (W), a FontDescriptor and a ToUnicode CMap. PDF Kit's addTextObject does not
// embed fonts, so the text tools write their text through PdfRaw with this font.
import { fileIo as fs } from '@kit.CoreFileKit';
import { pdfFontPath } from './PdfFont';
import { PArr, PDict, PdfEditor, PName, PRef, PStr } from './PdfRaw';

class TableRec {
  off: number = 0;
  len: number = 0;
}

export class TtfFont {
  data: Uint8Array = new Uint8Array(0);
  dv: DataView = new DataView(new ArrayBuffer(1));
  tables: Map<string, TableRec> = new Map();
  unitsPerEm: number = 1000;
  numGlyphs: number = 0;
  numHMetrics: number = 0;
  longLoca: boolean = false;
  ascender: number = 0;
  descender: number = 0;
  capHeight: number = 0;
  bbox: number[] = [0, 0, 0, 0];
  psName: string = 'ImageToolboxUniversal-Bold';
  private cmap4: number[][] = [];
  private cmap12: number[][] = [];
  private cmap4Off: number = -1;

  static fromBytes(bytes: Uint8Array): TtfFont {
    const f = new TtfFont();
    f.data = bytes;
    f.dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    f.parse();
    return f;
  }

  private u16(o: number): number {
    return this.dv.getUint16(o);
  }

  private i16(o: number): number {
    return this.dv.getInt16(o);
  }

  private u32(o: number): number {
    return this.dv.getUint32(o);
  }

  table(tag: string): TableRec | undefined {
    return this.tables.get(tag);
  }

  private parse(): void {
    const n = this.u16(4);
    for (let i = 0; i < n; i++) {
      const o = 12 + i * 16;
      const tag = String.fromCharCode(this.data[o], this.data[o + 1], this.data[o + 2], this.data[o + 3]);
      const r = new TableRec();
      r.off = this.u32(o + 8);
      r.len = this.u32(o + 12);
      this.tables.set(tag, r);
    }
    const head = this.table('head')!;
    this.unitsPerEm = this.u16(head.off + 18);
    this.bbox = [this.i16(head.off + 36), this.i16(head.off + 38), this.i16(head.off + 40), this.i16(head.off + 42)];
    this.longLoca = this.i16(head.off + 50) === 1;
    const hhea = this.table('hhea')!;
    this.ascender = this.i16(hhea.off + 4);
    this.descender = this.i16(hhea.off + 6);
    this.numHMetrics = this.u16(hhea.off + 34);
    this.numGlyphs = this.u16(this.table('maxp')!.off + 4);
    const os2 = this.table('OS/2');
    if (os2 !== undefined && this.u16(os2.off) >= 2 && os2.len >= 90) {
      this.capHeight = this.i16(os2.off + 88);
    } else {
      this.capHeight = this.ascender;
    }
    this.parseCmap();
  }

  private parseCmap(): void {
    const cm = this.table('cmap');
    if (cm === undefined) {
      return;
    }
    const n = this.u16(cm.off + 2);
    let off4 = -1;
    let off12 = -1;
    for (let i = 0; i < n; i++) {
      const r = cm.off + 4 + i * 8;
      const pid = this.u16(r);
      const eid = this.u16(r + 2);
      const sub = cm.off + this.u32(r + 4);
      const fmt = this.u16(sub);
      if (fmt === 12 && (pid === 3 || pid === 0)) {
        off12 = sub;
      } else if (fmt === 4 && ((pid === 3 && eid === 1) || pid === 0)) {
        off4 = sub;
      }
    }
    if (off12 >= 0) {
      const groups = this.u32(off12 + 12);
      for (let g = 0; g < groups; g++) {
        const o = off12 + 16 + g * 12;
        this.cmap12.push([this.u32(o), this.u32(o + 4), this.u32(o + 8)]);
      }
    }
    if (off4 >= 0) {
      this.cmap4Off = off4;
      const segX2 = this.u16(off4 + 6);
      const segs = segX2 / 2;
      for (let s = 0; s < segs; s++) {
        const end = this.u16(off4 + 14 + s * 2);
        const start = this.u16(off4 + 16 + segX2 + s * 2);
        const delta = this.i16(off4 + 16 + segX2 * 2 + s * 2);
        const roPos = off4 + 16 + segX2 * 3 + s * 2;
        const ro = this.u16(roPos);
        this.cmap4.push([start, end, delta, ro, roPos]);
      }
    }
  }

  gid(cp: number): number {
    if (this.cmap12.length > 0) {
      let lo = 0;
      let hi = this.cmap12.length - 1;
      while (lo <= hi) {
        const mid = (lo + hi) >> 1;
        const g = this.cmap12[mid];
        if (cp < g[0]) {
          hi = mid - 1;
        } else if (cp > g[1]) {
          lo = mid + 1;
        } else {
          return g[2] + (cp - g[0]);
        }
      }
      return 0;
    }
    if (cp > 0xFFFF) {
      return 0;
    }
    for (const s of this.cmap4) {
      if (cp > s[1]) {
        continue;
      }
      if (cp < s[0]) {
        return 0;
      }
      if (s[3] === 0) {
        return (cp + s[2]) & 0xFFFF;
      }
      const addr = s[4] + s[3] + (cp - s[0]) * 2;
      const g = this.u16(addr);
      return g === 0 ? 0 : (g + s[2]) & 0xFFFF;
    }
    return 0;
  }

  advance(gid: number): number {
    const hm = this.table('hmtx')!;
    const i = Math.min(gid, this.numHMetrics - 1);
    return this.u16(hm.off + i * 4);
  }

  // the code points the font has (PdfBox's canEncode), with their glyphs
  glyphs(text: string): number[][] {
    const out: number[][] = [];
    for (const ch of Array.from(text)) {
      const cp = ch.codePointAt(0) ?? 0;
      const g = this.gid(cp);
      if (g !== 0) {
        out.push([cp, g]);
      }
    }
    return out;
  }

  // the text without the characters the font cannot show
  clean(text: string): string {
    return this.glyphs(text).map((p: number[]) => String.fromCodePoint(p[0])).join('');
  }

  // getStringWidth / 1000: the advance widths in em
  widthEm(text: string): number {
    let w = 0;
    for (const p of this.glyphs(text)) {
      w += this.advance(p[1]);
    }
    return w / this.unitsPerEm;
  }

  ascentEm(): number {
    return this.ascender / this.unitsPerEm;
  }

  // negative, as fontDescriptor.descent
  descentEm(): number {
    return this.descender / this.unitsPerEm;
  }

  private glyphRange(gid: number): number[] {
    const loca = this.table('loca')!;
    const glyf = this.table('glyf')!;
    let a = 0;
    let b = 0;
    if (this.longLoca) {
      a = this.u32(loca.off + gid * 4);
      b = this.u32(loca.off + gid * 4 + 4);
    } else {
      a = this.u16(loca.off + gid * 2) * 2;
      b = this.u16(loca.off + gid * 2 + 2) * 2;
    }
    return [glyf.off + a, Math.max(0, b - a)];
  }

  // the used glyphs plus the parts of composite glyphs
  private closure(used: Set<number>): number[] {
    const all: Set<number> = new Set(used);
    all.add(0);
    const stack = Array.from(all);
    while (stack.length > 0) {
      const g = stack.pop()!;
      const r = this.glyphRange(g);
      if (r[1] < 10 || this.i16(r[0]) >= 0) {
        continue;
      }
      let p = r[0] + 10;
      while (true) {
        const flags = this.u16(p);
        const comp = this.u16(p + 2);
        if (!all.has(comp)) {
          all.add(comp);
          stack.push(comp);
        }
        p += 4 + ((flags & 0x1) ? 4 : 2);
        if (flags & 0x8) {
          p += 2;
        } else if (flags & 0x40) {
          p += 4;
        } else if (flags & 0x80) {
          p += 8;
        }
        if (!(flags & 0x20)) {
          break;
        }
      }
    }
    return Array.from(all).sort((x: number, y: number) => x - y);
  }

  // a TrueType file with only the given glyphs' outlines (ids unchanged)
  subset(used: Set<number>): Uint8Array {
    const keep = new Set(this.closure(used));
    const glyfParts: Uint8Array[] = [];
    const loca = new Uint8Array((this.numGlyphs + 1) * 4);
    const lv = new DataView(loca.buffer);
    let pos = 0;
    for (let g = 0; g < this.numGlyphs; g++) {
      lv.setUint32(g * 4, pos);
      if (keep.has(g)) {
        const r = this.glyphRange(g);
        const len = (r[1] + 3) & ~3;
        const part = new Uint8Array(len);
        part.set(this.data.subarray(r[0], r[0] + r[1]));
        glyfParts.push(part);
        pos += len;
      }
    }
    lv.setUint32(this.numGlyphs * 4, pos);
    const glyf = new Uint8Array(pos);
    let q = 0;
    for (const part of glyfParts) {
      glyf.set(part, q);
      q += part.length;
    }
    const copy = (tag: string): Uint8Array | undefined => {
      const t = this.table(tag);
      return t === undefined ? undefined : this.data.slice(t.off, t.off + t.len);
    };
    const head = copy('head')!;
    const hv = new DataView(head.buffer);
    hv.setUint32(8, 0);
    hv.setInt16(50, 1);
    const tags: string[] = [];
    const bodies: Uint8Array[] = [];
    const add = (tag: string, b: Uint8Array | undefined) => {
      if (b !== undefined) {
        tags.push(tag);
        bodies.push(b);
      }
    };
    add('cvt ', copy('cvt '));
    add('fpgm', copy('fpgm'));
    add('glyf', glyf);
    add('head', head);
    add('hhea', copy('hhea'));
    add('hmtx', copy('hmtx'));
    add('loca', loca);
    add('maxp', copy('maxp'));
    add('prep', copy('prep'));
    const n = tags.length;
    let size = 12 + n * 16;
    for (const b of bodies) {
      size += (b.length + 3) & ~3;
    }
    const out = new Uint8Array(size);
    const ov = new DataView(out.buffer);
    ov.setUint32(0, 0x00010000);
    ov.setUint16(4, n);
    let es = 0;
    while ((1 << (es + 1)) <= n) {
      es++;
    }
    ov.setUint16(6, (1 << es) * 16);
    ov.setUint16(8, es);
    ov.setUint16(10, n * 16 - (1 << es) * 16);
    let off = 12 + n * 16;
    for (let i = 0; i < n; i++) {
      const b = bodies[i];
      const r = 12 + i * 16;
      for (let k = 0; k < 4; k++) {
        out[r + k] = tags[i].charCodeAt(k);
      }
      out.set(b, off);
      let sum = 0;
      const padded = (b.length + 3) & ~3;
      for (let k = 0; k < padded; k += 4) {
        sum = (sum + ov.getUint32(off + k)) >>> 0;
      }
      ov.setUint32(r + 4, sum);
      ov.setUint32(r + 8, off);
      ov.setUint32(r + 12, b.length);
      off += padded;
    }
    return out;
  }
}

let cachedFont: TtfFont | undefined = undefined;

export async function loadPdfTtf(): Promise<TtfFont> {
  if (cachedFont !== undefined) {
    return cachedFont;
  }
  const path = await pdfFontPath();
  const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
  const len = fs.statSync(f.fd).size;
  const buf = new ArrayBuffer(len);
  fs.readSync(f.fd, buf);
  fs.closeSync(f);
  cachedFont = TtfFont.fromBytes(new Uint8Array(buf));
  return cachedFont;
}

function hex4(n: number): string {
  return n.toString(16).toUpperCase().padStart(4, '0');
}

function utf16Hex(cp: number): string {
  if (cp > 0xFFFF) {
    const v = cp - 0x10000;
    return hex4(0xD800 + (v >> 10)) + hex4(0xDC00 + (v & 0x3FF));
  }
  return hex4(cp);
}

function latin1Of(bytes: Uint8Array): string {
  const parts: string[] = [];
  for (let i = 0; i < bytes.length; i += 8192) {
    parts.push(String.fromCharCode(...Array.from<number>(bytes.subarray(i, Math.min(bytes.length, i + 8192)))));
  }
  return parts.join('');
}

// one embedded copy of the font per output document: text is encoded through it (glyph ids, Identity-H), and
// finish() writes the subset and the font objects into the reserved object
export class PdfFontWriter {
  font: TtfFont;
  ref: PRef;
  private used: Set<number> = new Set();
  private unicode: Map<number, number> = new Map();

  constructor(font: TtfFont, ed: PdfEditor) {
    this.font = font;
    this.ref = ed.reserve();
  }

  // <hex glyph ids> for Tj
  encode(text: string): string {
    let s = '<';
    for (const p of this.font.glyphs(text)) {
      this.used.add(p[1]);
      if (!this.unicode.has(p[1])) {
        this.unicode.set(p[1], p[0]);
      }
      s += hex4(p[1]);
    }
    return s + '>';
  }

  finish(ed: PdfEditor): void {
    const f = this.font;
    const k = 1000 / f.unitsPerEm;
    const program = f.subset(this.used);
    const ffDict = new PDict();
    ffDict.set('Length1', program.length);
    const fontFile = ed.addStream(latin1Of(program), ffDict);
    // a subset tag of six capitals from the used glyphs
    let tagSeed = 0;
    this.used.forEach((g: number) => {
      tagSeed = (tagSeed * 31 + g) >>> 0;
    });
    let tag = '';
    for (let i = 0; i < 6; i++) {
      tag += String.fromCharCode(65 + (tagSeed % 26));
      tagSeed = Math.floor(tagSeed / 26) + i * 7;
    }
    const baseName = `${tag}+${f.psName}`;
    const desc = new PDict();
    desc.set('Type', new PName('FontDescriptor'));
    desc.set('FontName', new PName(baseName));
    desc.set('Flags', 4);
    const bb = new PArr();
    bb.items = f.bbox.map((v: number) => Math.round(v * k));
    desc.set('FontBBox', bb);
    desc.set('ItalicAngle', 0);
    desc.set('Ascent', Math.round(f.ascender * k));
    desc.set('Descent', Math.round(f.descender * k));
    desc.set('CapHeight', Math.round(f.capHeight * k));
    desc.set('StemV', 136);
    desc.set('FontFile2', fontFile);
    const descRef = ed.addObject(desc);
    const w = new PArr();
    Array.from(this.used).sort((a: number, b: number) => a - b).forEach((g: number) => {
      const one = new PArr();
      one.items.push(Math.round(f.advance(g) * k));
      w.items.push(g, one);
    });
    const sys = new PDict();
    sys.set('Registry', new PStr('(Adobe)'));
    sys.set('Ordering', new PStr('(Identity)'));
    sys.set('Supplement', 0);
    const cid = new PDict();
    cid.set('Type', new PName('Font'));
    cid.set('Subtype', new PName('CIDFontType2'));
    cid.set('BaseFont', new PName(baseName));
    cid.set('CIDSystemInfo', sys);
    cid.set('FontDescriptor', descRef);
    cid.set('W', w);
    cid.set('CIDToGIDMap', new PName('Identity'));
    const cidRef = ed.addObject(cid);
    // ToUnicode
    const entries: string[] = [];
    this.unicode.forEach((cp: number, g: number) => {
      entries.push(`<${hex4(g)}> <${utf16Hex(cp)}>`);
    });
    let cmap = '/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n' +
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /Adobe-Identity-UCS def\n' +
      '/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n';
    for (let i = 0; i < entries.length; i += 100) {
      const chunk = entries.slice(i, i + 100);
      cmap += `${chunk.length} beginbfchar\n${chunk.join('\n')}\nendbfchar\n`;
    }
    cmap += 'endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend';
    const toUni = ed.addStream(cmap);
    const t0 = new PDict();
    t0.set('Type', new PName('Font'));
    t0.set('Subtype', new PName('Type0'));
    t0.set('BaseFont', new PName(baseName));
    t0.set('Encoding', new PName('Identity-H'));
    const desc2 = new PArr();
    desc2.items.push(cidRef);
    t0.set('DescendantFonts', desc2);
    t0.set('ToUnicode', toUni);
    ed.replaceObject(this.ref, t0);
  }
}
