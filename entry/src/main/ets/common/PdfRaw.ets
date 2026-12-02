// A minimal PDF object reader + incremental-update writer for the edits PDF Kit has no API for (content streams
// with ExtGState blend modes - PdfBox's PDPageContentStream / PDExtendedGraphicsState in the source).
// Input files are first written again by PDF Kit (classic xref table, no object streams); the edit is appended
// as an incremental update (new / replaced objects, an xref section with /Prev), which every reader supports.
import { fileIo as fs } from '@kit.CoreFileKit';

export class PName {
  n: string = '';

  constructor(n: string) {
    this.n = n;
  }
}

export class PRef {
  num: number = 0;
  gen: number = 0;

  constructor(num: number, gen: number) {
    this.num = num;
    this.gen = gen;
  }
}

// a string token kept as written ((...) or <...>)
export class PStr {
  raw: string = '';

  constructor(raw: string) {
    this.raw = raw;
  }
}

export class PArr {
  items: PVal[] = [];
}

export class PDict {
  keys: string[] = [];
  vals: PVal[] = [];

  get(k: string): PVal | undefined {
    const i = this.keys.indexOf(k);
    return i >= 0 ? this.vals[i] : undefined;
  }

  set(k: string, v: PVal): void {
    const i = this.keys.indexOf(k);
    if (i >= 0) {
      this.vals[i] = v;
    } else {
      this.keys.push(k);
      this.vals.push(v);
    }
  }

  remove(k: string): void {
    const i = this.keys.indexOf(k);
    if (i >= 0) {
      this.keys.splice(i, 1);
      this.vals.splice(i, 1);
    }
  }

  copy(): PDict {
    const d = new PDict();
    d.keys = this.keys.slice();
    d.vals = this.vals.slice();
    return d;
  }
}

export type PVal = number | boolean | null | PName | PRef | PStr | PArr | PDict;

function isWs(c: number): boolean {
  return c === 0x20 || c === 0x0A || c === 0x0D || c === 0x09 || c === 0x0C || c === 0x00;
}

function isDelim(c: number): boolean {
  return c === 0x28 || c === 0x29 || c === 0x3C || c === 0x3E || c === 0x5B || c === 0x5D || c === 0x7B ||
    c === 0x7D || c === 0x2F || c === 0x25;
}

class Lexer {
  s: string;
  p: number;

  constructor(s: string, p: number) {
    this.s = s;
    this.p = p;
  }

  c(k: number = 0): number {
    return this.p + k < this.s.length ? this.s.charCodeAt(this.p + k) : -1;
  }

  skipWs(): void {
    while (this.p < this.s.length) {
      const c = this.c();
      if (isWs(c)) {
        this.p++;
      } else if (c === 0x25) {
        while (this.p < this.s.length && this.c() !== 0x0A && this.c() !== 0x0D) {
          this.p++;
        }
      } else {
        break;
      }
    }
  }

  word(): string {
    const st = this.p;
    while (this.p < this.s.length && !isWs(this.c()) && !isDelim(this.c())) {
      this.p++;
    }
    return this.s.substring(st, this.p);
  }

  value(): PVal {
    this.skipWs();
    const c = this.c();
    if (c === 0x2F) {
      this.p++;
      return new PName(this.word());
    }
    if (c === 0x3C && this.c(1) === 0x3C) {
      this.p += 2;
      const d = new PDict();
      while (true) {
        this.skipWs();
        if (this.c() === 0x3E && this.c(1) === 0x3E) {
          this.p += 2;
          break;
        }
        if (this.p >= this.s.length) {
          break;
        }
        if (this.c() !== 0x2F) {
          // broken entry: skip one token
          this.value();
          continue;
        }
        this.p++;
        const k = this.word();
        d.set(k, this.value());
      }
      return d;
    }
    if (c === 0x3C) {
      const st = this.p;
      while (this.p < this.s.length && this.c() !== 0x3E) {
        this.p++;
      }
      this.p++;
      return new PStr(this.s.substring(st, this.p));
    }
    if (c === 0x5B) {
      this.p++;
      const a = new PArr();
      while (true) {
        this.skipWs();
        if (this.c() === 0x5D) {
          this.p++;
          break;
        }
        if (this.p >= this.s.length) {
          break;
        }
        a.items.push(this.value());
      }
      return a;
    }
    if (c === 0x28) {
      const st = this.p;
      let depth = 0;
      while (this.p < this.s.length) {
        const ch = this.c();
        if (ch === 0x5C) {
          this.p += 2;
          continue;
        }
        if (ch === 0x28) {
          depth++;
        } else if (ch === 0x29) {
          depth--;
          if (depth === 0) {
            this.p++;
            break;
          }
        }
        this.p++;
      }
      return new PStr(this.s.substring(st, this.p));
    }
    if ((c >= 0x30 && c <= 0x39) || c === 0x2B || c === 0x2D || c === 0x2E) {
      const w = this.word();
      const n = Number(w);
      // "num gen R"
      if (/^\d+$/.test(w)) {
        const save = this.p;
        this.skipWs();
        const g = this.word();
        if (/^\d+$/.test(g)) {
          this.skipWs();
          if (this.c() === 0x52 && (this.p + 1 >= this.s.length || isWs(this.c(1)) || isDelim(this.c(1)))) {
            this.p++;
            return new PRef(n, Number(g));
          }
        }
        this.p = save;
      }
      return isNaN(n) ? 0 : n;
    }
    const w = this.word();
    if (w === 'true') {
      return true;
    }
    if (w === 'false') {
      return false;
    }
    if (w.length === 0) {
      // an unexpected delimiter: step over it
      this.p++;
    }
    return null;
  }
}

// the bytes of a string token ((...) with its escapes, or <hex>)
function stringBytes(raw: string): number[] {
  const out: number[] = [];
  if (raw.startsWith('<')) {
    const hex = raw.substring(1, raw.length - 1).replace(/[^0-9A-Fa-f]/g, '');
    for (let i = 0; i < hex.length; i += 2) {
      out.push(parseInt((hex.substring(i, i + 2) + '0').substring(0, 2), 16));
    }
    return out;
  }
  const s = raw.substring(1, raw.length - 1);
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c !== 0x5C) {
      out.push(c & 0xFF);
      continue;
    }
    i++;
    const e = s.charAt(i);
    if (e === 'n') {
      out.push(10);
    } else if (e === 'r') {
      out.push(13);
    } else if (e === 't') {
      out.push(9);
    } else if (e === 'b') {
      out.push(8);
    } else if (e === 'f') {
      out.push(12);
    } else if (e >= '0' && e <= '7') {
      let oct = e;
      while (oct.length < 3 && i + 1 < s.length && s.charAt(i + 1) >= '0' && s.charAt(i + 1) <= '7') {
        oct += s.charAt(++i);
      }
      out.push(parseInt(oct, 8) & 0xFF);
    } else if (e === '\r') {
      if (s.charAt(i + 1) === '\n') {
        i++;
      }
    } else if (e !== '\n') {
      out.push(s.charCodeAt(i) & 0xFF);
    }
  }
  return out;
}

// a PDF text string: UTF-16BE with a BOM, UTF-8 with a BOM, else PDFDocEncoding (taken as Latin-1)
export function decodePdfString(v: PVal | undefined): string | undefined {
  if (!(v instanceof PStr)) {
    return undefined;
  }
  const b = stringBytes(v.raw);
  if (b.length >= 2 && b[0] === 0xFE && b[1] === 0xFF) {
    let s = '';
    for (let i = 2; i + 1 < b.length; i += 2) {
      s += String.fromCharCode((b[i] << 8) | b[i + 1]);
    }
    return s;
  }
  if (b.length >= 3 && b[0] === 0xEF && b[1] === 0xBB && b[2] === 0xBF) {
    let s = '';
    let i = 3;
    while (i < b.length) {
      const c = b[i];
      let cp = c;
      let n = 0;
      if (c >= 0xF0) {
        cp = c & 0x07;
        n = 3;
      } else if (c >= 0xE0) {
        cp = c & 0x0F;
        n = 2;
      } else if (c >= 0xC0) {
        cp = c & 0x1F;
        n = 1;
      }
      for (let k = 1; k <= n; k++) {
        cp = (cp << 6) | ((b[i + k] ?? 0) & 0x3F);
      }
      s += String.fromCodePoint(cp);
      i += n + 1;
    }
    return s;
  }
  return b.map((c: number) => String.fromCharCode(c)).join('');
}

// PDFBox writes ASCII text as a literal string and anything else as UTF-16BE with a BOM
export function encodePdfString(s: string): PStr {
  let ascii = true;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c > 126 || (c < 32 && c !== 9 && c !== 10 && c !== 13)) {
      ascii = false;
      break;
    }
  }
  if (ascii) {
    const esc = s.replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)').replace(/\r/g, '\\r')
      .replace(/\n/g, '\\n');
    return new PStr(`(${esc})`);
  }
  let hex = '<FEFF';
  for (let i = 0; i < s.length; i++) {
    hex += s.charCodeAt(i).toString(16).toUpperCase().padStart(4, '0');
  }
  return new PStr(hex + '>');
}

export function serialize(v: PVal | undefined): string {
  if (v === undefined || v === null) {
    return 'null';
  }
  if (typeof v === 'number') {
    return fmtNum(v);
  }
  if (typeof v === 'boolean') {
    return v ? 'true' : 'false';
  }
  if (v instanceof PName) {
    return `/${v.n}`;
  }
  if (v instanceof PRef) {
    return `${v.num} ${v.gen} R`;
  }
  if (v instanceof PStr) {
    return v.raw;
  }
  if (v instanceof PArr) {
    return `[${v.items.map((x: PVal) => serialize(x)).join(' ')}]`;
  }
  if (v instanceof PDict) {
    let out = '<<';
    for (let i = 0; i < v.keys.length; i++) {
      out += ` /${v.keys[i]} ${serialize(v.vals[i])}`;
    }
    return out + ' >>';
  }
  return 'null';
}

export function fmtNum(n: number): string {
  if (Number.isInteger(n)) {
    return `${n}`;
  }
  let s = n.toFixed(4);
  s = s.replace(/0+$/, '').replace(/\.$/, '');
  return s === '-0' ? '0' : s;
}

function latin1(bytes: Uint8Array): string {
  const parts: string[] = [];
  const CH = 8192;
  for (let i = 0; i < bytes.length; i += CH) {
    const sub = bytes.subarray(i, Math.min(bytes.length, i + CH));
    parts.push(String.fromCharCode(...Array.from<number>(sub)));
  }
  return parts.join('');
}

function toBytes(s: string): Uint8Array {
  const b = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) {
    b[i] = s.charCodeAt(i) & 0xFF;
  }
  return b;
}

export class PageInfo {
  ref: PRef = new PRef(0, 0);
  dict: PDict = new PDict();
  resources: PDict | undefined = undefined;
  mediaBox: number[] = [0, 0, 612, 792];
  cropBox: number[] | undefined = undefined;
}

export class RawStream {
  dict: PDict = new PDict();
  data: Uint8Array = new Uint8Array(0);
}

class Written {
  num: number = 0;
  gen: number = 0;
  off: number = 0;
}

export class PdfEditor {
  private bytes: Uint8Array;
  private s: string;
  private offsets: Map<number, number> = new Map();
  private startxref: number = -1;
  trailer: PDict = new PDict();
  private size: number = 0;
  private appended: string[] = [];
  private appendedLen: number = 0;
  private written: Written[] = [];
  // the newest text of every written object (for saveFull)
  private newBodies: Map<number, string> = new Map();
  version: number = 1.4;

  constructor(path: string) {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const len = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(len);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    this.bytes = new Uint8Array(buf);
    this.s = latin1(this.bytes);
    const hv = /%PDF-(\d+\.\d+)/.exec(this.s.substring(0, 1024));
    this.version = hv !== null ? Number(hv[1]) : 1.4;
    this.readXref();
  }

  private readXref(): void {
    const i = this.s.lastIndexOf('startxref');
    if (i >= 0) {
      const lx = new Lexer(this.s, i + 9);
      const v = lx.value();
      this.startxref = typeof v === 'number' ? v : -1;
    }
    let pos = this.startxref;
    const seen: Set<number> = new Set();
    let first = true;
    while (pos >= 0 && pos < this.s.length && !seen.has(pos) && this.s.startsWith('xref', pos)) {
      seen.add(pos);
      const lx = new Lexer(this.s, pos + 4);
      while (true) {
        lx.skipWs();
        if (this.s.startsWith('trailer', lx.p)) {
          lx.p += 7;
          break;
        }
        const startV = lx.value();
        const countV = lx.value();
        if (typeof startV !== 'number' || typeof countV !== 'number') {
          break;
        }
        lx.skipWs();
        for (let k = 0; k < countV; k++) {
          lx.skipWs();
          const off = Number(this.s.substring(lx.p, lx.p + 10));
          const type = this.s.charAt(lx.p + 17);
          const num = startV + k;
          if (type === 'n' && !this.offsets.has(num)) {
            this.offsets.set(num, off);
          }
          lx.p += 18;
        }
      }
      const t = lx.value();
      if (t instanceof PDict) {
        if (first) {
          this.trailer = t;
          first = false;
        }
        const prev = t.get('Prev');
        pos = typeof prev === 'number' ? prev : -1;
      } else {
        pos = -1;
      }
    }
    if (this.offsets.size === 0) {
      // no usable table: find the objects by scanning (as a repairing reader does)
      const re = /(\d+)\s+(\d+)\s+obj\b/g;
      let m = re.exec(this.s);
      while (m !== null) {
        this.offsets.set(Number(m[1]), m.index);
        m = re.exec(this.s);
      }
      const ti = this.s.lastIndexOf('trailer');
      if (ti >= 0) {
        const t = new Lexer(this.s, ti + 7).value();
        if (t instanceof PDict) {
          this.trailer = t;
        }
      }
      this.startxref = -1;
    }
    const sz = this.trailer.get('Size');
    let max = 0;
    this.offsets.forEach((_v: number, k: number) => {
      max = Math.max(max, k);
    });
    this.size = Math.max(typeof sz === 'number' ? sz : 0, max + 1);
  }

  get(num: number): PVal {
    const off = this.offsets.get(num);
    if (off === undefined) {
      return null;
    }
    const lx = new Lexer(this.s, off);
    lx.value();
    lx.value();
    lx.skipWs();
    if (this.s.startsWith('obj', lx.p)) {
      lx.p += 3;
    }
    return lx.value();
  }

  resolve(v: PVal | undefined): PVal | undefined {
    let cur = v;
    let guard = 0;
    while (cur instanceof PRef && guard++ < 32) {
      cur = this.get(cur.num);
    }
    return cur;
  }

  rootRef(): PRef | undefined {
    const r = this.trailer.get('Root');
    return r instanceof PRef ? r : undefined;
  }

  private boxOf(v: PVal | undefined): number[] | undefined {
    const a = this.resolve(v);
    if (a instanceof PArr && a.items.length === 4) {
      return a.items.map((x: PVal) => {
        const n = this.resolve(x);
        return typeof n === 'number' ? n : 0;
      });
    }
    return undefined;
  }

  // the page tree in order, with inherited Resources / MediaBox / CropBox
  pages(): PageInfo[] {
    const out: PageInfo[] = [];
    const root = this.resolve(this.rootRef());
    if (!(root instanceof PDict)) {
      return out;
    }
    const visited: Set<number> = new Set();
    const walk = (node: PVal | undefined, res: PDict | undefined, media: number[] | undefined,
      crop: number[] | undefined) => {
      if (!(node instanceof PRef) || visited.has(node.num)) {
        return;
      }
      visited.add(node.num);
      const d = this.get(node.num);
      if (!(d instanceof PDict)) {
        return;
      }
      const r = this.resolve(d.get('Resources'));
      const res2 = r instanceof PDict ? r : res;
      const media2 = this.boxOf(d.get('MediaBox')) ?? media;
      const crop2 = this.boxOf(d.get('CropBox')) ?? crop;
      const type = d.get('Type');
      const kids = this.resolve(d.get('Kids'));
      if (kids instanceof PArr && !(type instanceof PName && type.n === 'Page')) {
        for (const k of kids.items) {
          walk(k, res2, media2, crop2);
        }
        return;
      }
      const p = new PageInfo();
      p.ref = node;
      p.dict = d;
      p.resources = res2;
      p.mediaBox = media2 ?? [0, 0, 612, 792];
      p.cropBox = crop2;
      out.push(p);
    };
    walk(root.get('Pages'), undefined, undefined, undefined);
    return out;
  }

  private write(num: number, gen: number, body: string): void {
    const text = `${num} ${gen} obj\n${body}\nendobj\n`;
    const w = new Written();
    w.num = num;
    w.gen = gen;
    w.off = this.bytes.length + 1 + this.appendedLen;
    this.written.push(w);
    this.appended.push(text);
    this.appendedLen += text.length;
    this.newBodies.set(num, text);
  }

  // a stream object's dictionary and its (still encoded) data
  getStream(num: number): RawStream | undefined {
    const off = this.offsets.get(num);
    if (off === undefined) {
      return undefined;
    }
    const lx = new Lexer(this.s, off);
    lx.value();
    lx.value();
    lx.skipWs();
    if (this.s.startsWith('obj', lx.p)) {
      lx.p += 3;
    }
    const v = lx.value();
    lx.skipWs();
    if (!(v instanceof PDict) || !this.s.startsWith('stream', lx.p)) {
      return undefined;
    }
    let p = lx.p + 6;
    if (this.s.charAt(p) === '\r') {
      p++;
    }
    if (this.s.charAt(p) === '\n') {
      p++;
    }
    const len = this.resolve(v.get('Length'));
    let end = typeof len === 'number' ? p + len : this.s.indexOf('endstream', p);
    if (end < p || end > this.bytes.length) {
      end = this.s.indexOf('endstream', p);
    }
    const r = new RawStream();
    r.dict = v;
    r.data = this.bytes.slice(p, Math.max(p, end));
    return r;
  }

  // the original text of object num ("n g obj ... endobj"), streams skipped by their /Length
  private rawObject(num: number): string | undefined {
    const off = this.offsets.get(num);
    if (off === undefined) {
      return undefined;
    }
    const lx = new Lexer(this.s, off);
    lx.value();
    lx.value();
    lx.skipWs();
    if (this.s.startsWith('obj', lx.p)) {
      lx.p += 3;
    }
    const v = lx.value();
    lx.skipWs();
    let end = lx.p;
    if (v instanceof PDict && this.s.startsWith('stream', lx.p)) {
      let p = lx.p + 6;
      if (this.s.charAt(p) === '\r') {
        p++;
      }
      if (this.s.charAt(p) === '\n') {
        p++;
      }
      const len = this.resolve(v.get('Length'));
      if (typeof len === 'number' && this.s.startsWith('endstream', this.skipWsFrom(p + len))) {
        end = this.skipWsFrom(p + len) + 9;
      } else {
        const e = this.s.indexOf('endstream', p);
        end = e >= 0 ? e + 9 : this.s.length;
      }
    }
    const eo = this.s.indexOf('endobj', end);
    const stop = eo >= 0 ? eo + 6 : end;
    return this.s.substring(off, stop) + '\n';
  }

  private skipWsFrom(p: number): number {
    let q = p;
    while (q < this.s.length && isWs(this.s.charCodeAt(q))) {
      q++;
    }
    return q;
  }

  // PDDocument.save: the whole file written again with only the objects reachable from the trailer (Root, Info,
  // Encrypt) - nothing a sanitizing edit removed stays in the file
  saveFull(path: string): void {
    const bodies: Map<number, string> = new Map();
    const queue: number[] = [];
    const visit = (text: string) => {
      const re = /(\d+)\s+(\d+)\s+R\b/g;
      let m = re.exec(text);
      while (m !== null) {
        const n = Number(m[1]);
        if (!bodies.has(n) && queue.indexOf(n) < 0) {
          queue.push(n);
        }
        m = re.exec(text);
      }
    };
    const t = new PDict();
    for (const k of ['Root', 'Info', 'Encrypt', 'ID']) {
      const v = this.trailer.get(k);
      if (v !== undefined) {
        t.set(k, v);
      }
    }
    visit(serialize(t));
    while (queue.length > 0) {
      const n = queue.shift()!;
      const body = this.newBodies.get(n) ?? this.rawObject(n);
      if (body === undefined) {
        continue;
      }
      bodies.set(n, body);
      // stream data is skipped when looking for references
      const si = body.indexOf('stream');
      visit(si >= 0 ? body.substring(0, si) : body);
    }
    const nums = Array.from(bodies.keys()).sort((a: number, b: number) => a - b);
    const maxNum = nums.length > 0 ? nums[nums.length - 1] : 0;
    let out = `%PDF-${this.version.toFixed(1)}\n%âãÏÓ\n`;
    const offs: Map<number, number> = new Map();
    const parts: string[] = [out];
    let len = out.length;
    for (const n of nums) {
      const b = bodies.get(n)!;
      offs.set(n, len);
      parts.push(b);
      len += b.length;
    }
    let x = `xref\n0 ${maxNum + 1}\n0000000000 65535 f \n`;
    for (let n = 1; n <= maxNum; n++) {
      const o = offs.get(n);
      x += o !== undefined ? `${`${o}`.padStart(10, '0')} 00000 n \n` : '0000000000 65535 f \n';
    }
    t.set('Size', maxNum + 1);
    x += `trailer\n${serialize(t)}\nstartxref\n${len}\n%%EOF\n`;
    parts.push(x);
    out = parts.join('');
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, toBytes(out).buffer);
    fs.closeSync(f);
  }

  addObject(v: PVal): PRef {
    const num = this.size++;
    this.write(num, 0, serialize(v));
    return new PRef(num, 0);
  }

  // an uncompressed stream of latin-1 text
  addStream(data: string, extra?: PDict): PRef {
    const d = extra ? extra.copy() : new PDict();
    d.set('Length', data.length);
    const num = this.size++;
    this.write(num, 0, `${serialize(d)}\nstream\n${data}\nendstream`);
    return new PRef(num, 0);
  }

  // a stream of bytes (already encoded as its Filter says)
  addBinaryStream(bytes: Uint8Array, extra?: PDict): PRef {
    return this.addStream(latin1(bytes), extra);
  }

  replaceObject(ref: PRef, v: PVal): void {
    this.write(ref.num, ref.gen, serialize(v));
  }

  // an object number for an object written later (replaceObject)
  reserve(): PRef {
    return new PRef(this.size++, 0);
  }

  // PDPageContentStream(document, page, APPEND, compress, resetContext = true): the old content wrapped in q / Q,
  // then the content `build` returns; `build` adds what the content uses to (a copy of) the page's resources
  appendContent(p: PageInfo, build: (res: PDict) => string): void {
    const res = p.resources ? p.resources.copy() : new PDict();
    const content = build(res);
    const qRef = this.addStream('q\n');
    const postRef = this.addStream(`Q\n${content}`);
    const contents = new PArr();
    contents.items.push(qRef);
    const old = p.dict.get('Contents');
    const oldR = old instanceof PRef ? this.resolve(old) : old;
    if (oldR instanceof PArr) {
      contents.items.push(...oldR.items);
    } else if (old instanceof PRef) {
      contents.items.push(old);
    }
    contents.items.push(postRef);
    const nd = p.dict.copy();
    nd.set('Contents', contents);
    nd.set('Resources', res);
    this.replaceObject(p.ref, nd);
  }

  // a sub-dictionary of the resources (Font, ExtGState, XObject) as a copy, created when missing
  subResources(res: PDict, key: string): PDict {
    const old = this.resolve(res.get(key));
    const d = old instanceof PDict ? old.copy() : new PDict();
    res.set(key, d);
    return d;
  }

  save(path: string): void {
    let tail = this.appended.join('');
    const xrefOff = this.bytes.length + 1 + tail.length;
    const sorted = this.written.slice().sort((a: Written, b: Written) => a.num - b.num);
    let x = 'xref\n';
    for (const w of sorted) {
      x += `${w.num} 1\n${`${w.off}`.padStart(10, '0')} ${`${w.gen}`.padStart(5, '0')} n \n`;
    }
    const t = new PDict();
    t.set('Size', this.size);
    const keep = ['Root', 'Info', 'ID'];
    for (const k of keep) {
      const v = this.trailer.get(k);
      if (v !== undefined) {
        t.set(k, v);
      }
    }
    if (this.startxref >= 0) {
      t.set('Prev', this.startxref);
    }
    x += `trailer\n${serialize(t)}\nstartxref\n${xrefOff}\n%%EOF\n`;
    tail = '\n' + tail + x;
    const add = toBytes(tail);
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, this.bytes.buffer.slice(this.bytes.byteOffset, this.bytes.byteOffset + this.bytes.length));
    fs.writeSync(f.fd, add.buffer);
    fs.closeSync(f);
  }
}
