// ISO 9660 images (libarchive's iso9660 writer / reader for ArchiveFormat.Iso): a primary volume with 8.3 names
// and a Joliet supplementary volume with the real names (UCS-2), all files in the root directory.
import { ArchiveSourceLike, IsoItem } from './IsoTypes';

const SECTOR = 2048;

class Writer {
  buf: Uint8Array;

  constructor(size: number) {
    this.buf = new Uint8Array(size);
  }

  u8(off: number, v: number): void {
    this.buf[off] = v & 0xFF;
  }

  le16(off: number, v: number): void {
    this.buf[off] = v & 0xFF;
    this.buf[off + 1] = (v >>> 8) & 0xFF;
  }

  be16(off: number, v: number): void {
    this.buf[off] = (v >>> 8) & 0xFF;
    this.buf[off + 1] = v & 0xFF;
  }

  le32(off: number, v: number): void {
    for (let i = 0; i < 4; i++) {
      this.buf[off + i] = (v >>> (8 * i)) & 0xFF;
    }
  }

  be32(off: number, v: number): void {
    for (let i = 0; i < 4; i++) {
      this.buf[off + 3 - i] = (v >>> (8 * i)) & 0xFF;
    }
  }

  both16(off: number, v: number): void {
    this.le16(off, v);
    this.be16(off + 2, v);
  }

  both32(off: number, v: number): void {
    this.le32(off, v);
    this.be32(off + 4, v);
  }

  ascii(off: number, s: string, len: number): void {
    for (let i = 0; i < len; i++) {
      this.buf[off + i] = i < s.length ? s.charCodeAt(i) & 0x7F : 0x20;
    }
  }

  ucs2(off: number, s: string, len: number): void {
    for (let i = 0; i < len / 2; i++) {
      const c = i < s.length ? s.charCodeAt(i) : 0x20;
      this.be16(off + 2 * i, c);
    }
  }

  bytes(off: number, b: Uint8Array): void {
    this.buf.set(b, off);
  }
}

class FileEntry {
  isoName: string = '';
  jolietName: string = '';
  data: Uint8Array = new Uint8Array(0);
  lba: number = 0;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// 17-byte volume date "YYYYMMDDHHMMSScc" + GMT offset
function volumeDate(d: Date): string {
  return `${d.getUTCFullYear()}${pad2(d.getUTCMonth() + 1)}${pad2(d.getUTCDate())}${pad2(d.getUTCHours())}` +
    `${pad2(d.getUTCMinutes())}${pad2(d.getUTCSeconds())}00`;
}

function recordDate(w: Writer, off: number, d: Date): void {
  w.u8(off, d.getUTCFullYear() - 1900);
  w.u8(off + 1, d.getUTCMonth() + 1);
  w.u8(off + 2, d.getUTCDate());
  w.u8(off + 3, d.getUTCHours());
  w.u8(off + 4, d.getUTCMinutes());
  w.u8(off + 5, d.getUTCSeconds());
  w.u8(off + 6, 0);
}

function isoNameOf(name: string, used: Set<string>): string {
  const dot = name.lastIndexOf('.');
  const clean = (s: string): string => s.toUpperCase().replace(/[^A-Z0-9_]/g, '_');
  let base = clean(dot > 0 ? name.substring(0, dot) : name).substring(0, 8);
  const ext = dot > 0 ? clean(name.substring(dot + 1)).substring(0, 3) : '';
  if (base.length === 0) {
    base = '_';
  }
  let candidate = ext.length > 0 ? `${base}.${ext}` : base;
  let n = 1;
  while (used.has(candidate)) {
    const suffix = `${n++}`;
    const b = base.substring(0, Math.max(1, 8 - suffix.length)) + suffix;
    candidate = ext.length > 0 ? `${b}.${ext}` : b;
  }
  used.add(candidate);
  return candidate;
}

function recordLength(nameBytes: number): number {
  const l = 33 + nameBytes;
  return l % 2 === 0 ? l : l + 1;
}

// the directory's sectors: records may not cross a sector boundary
function dirSize(nameSizes: number[]): number {
  let used = 0;
  let sectors = 1;
  for (const n of nameSizes) {
    const r = recordLength(n);
    if (used + r > SECTOR) {
      sectors++;
      used = 0;
    }
    used += r;
  }
  return sectors * SECTOR;
}

function writeRecord(w: Writer, off: number, lba: number, size: number, isDir: boolean, name: Uint8Array,
  date: Date): number {
  const len = recordLength(name.length);
  w.u8(off, len);
  w.u8(off + 1, 0);
  w.both32(off + 2, lba);
  w.both32(off + 10, size);
  recordDate(w, off + 18, date);
  w.u8(off + 25, isDir ? 2 : 0);
  w.u8(off + 26, 0);
  w.u8(off + 27, 0);
  w.both16(off + 28, 1);
  w.u8(off + 32, name.length);
  w.bytes(off + 33, name);
  return len;
}

function asciiBytes(s: string): Uint8Array {
  const b = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) {
    b[i] = s.charCodeAt(i) & 0x7F;
  }
  return b;
}

function ucs2Bytes(s: string): Uint8Array {
  const b = new Uint8Array(s.length * 2);
  for (let i = 0; i < s.length; i++) {
    b[2 * i] = (s.charCodeAt(i) >>> 8) & 0xFF;
    b[2 * i + 1] = s.charCodeAt(i) & 0xFF;
  }
  return b;
}

function writeDirectory(w: Writer, lba: number, size: number, parentLba: number, parentSize: number,
  records: Uint8Array[], files: FileEntry[], date: Date): void {
  let off = lba * SECTOR;
  const start = off;
  off += writeRecord(w, off, lba, size, true, new Uint8Array([0]), date);
  off += writeRecord(w, off, parentLba, parentSize, true, new Uint8Array([1]), date);
  for (let i = 0; i < records.length; i++) {
    const r = recordLength(records[i].length);
    if (((off - start) % SECTOR) + r > SECTOR) {
      off = start + Math.ceil((off - start) / SECTOR) * SECTOR;
    }
    off += writeRecord(w, off, files[i].lba, files[i].data.length, false, records[i], date);
  }
}

function writePathTables(w: Writer, lLba: number, mLba: number, rootLba: number): void {
  const l = lLba * SECTOR;
  w.u8(l, 1);
  w.u8(l + 1, 0);
  w.le32(l + 2, rootLba);
  w.le16(l + 6, 1);
  const m = mLba * SECTOR;
  w.u8(m, 1);
  w.u8(m + 1, 0);
  w.be32(m + 2, rootLba);
  w.be16(m + 6, 1);
}

function writeDescriptor(w: Writer, sector: number, joliet: boolean, totalSectors: number, rootLba: number,
  rootSize: number, lPath: number, mPath: number, date: Date): void {
  const o = sector * SECTOR;
  w.u8(o, joliet ? 2 : 1);
  w.ascii(o + 1, 'CD001', 5);
  w.u8(o + 6, 1);
  const text = (off: number, s: string, len: number): void => {
    if (joliet) {
      w.ucs2(off, s, len);
    } else {
      w.ascii(off, s, len);
    }
  };
  text(o + 8, '', 32);
  text(o + 40, 'CDROM', 32);
  w.both32(o + 80, totalSectors);
  if (joliet) {
    w.u8(o + 88, 0x25);
    w.u8(o + 89, 0x2F);
    w.u8(o + 90, 0x45);
  }
  w.both16(o + 120, 1);
  w.both16(o + 124, 1);
  w.both16(o + 128, SECTOR);
  w.both32(o + 132, 10);
  w.le32(o + 140, lPath);
  w.be32(o + 148, mPath);
  writeRecord(w, o + 156, rootLba, rootSize, true, new Uint8Array([0]), date);
  text(o + 190, '', 128);
  text(o + 318, '', 128);
  text(o + 446, '', 128);
  text(o + 574, 'LIBARCHIVE', 128);
  text(o + 702, '', 37);
  text(o + 739, '', 37);
  text(o + 776, '', 37);
  const vd = volumeDate(date);
  w.ascii(o + 813, vd, 16);
  w.u8(o + 829, 0);
  w.ascii(o + 830, vd, 16);
  w.u8(o + 846, 0);
  w.ascii(o + 847, '0000000000000000', 16);
  w.u8(o + 863, 0);
  w.ascii(o + 864, vd, 16);
  w.u8(o + 880, 0);
  w.u8(o + 881, 1);
}

export function createIso(sources: ArchiveSourceLike[], onProgress: () => void,
  cancelled: () => boolean): Uint8Array {
  const used = new Set<string>();
  const files: FileEntry[] = sources.map((s: ArchiveSourceLike) => {
    const f = new FileEntry();
    const base = s.name.substring(s.name.lastIndexOf('/') + 1);
    f.isoName = isoNameOf(base, used);
    f.jolietName = base.substring(0, 64);
    f.data = s.data;
    return f;
  });
  const isoOrder = files.slice().sort((a: FileEntry, b: FileEntry) => a.isoName < b.isoName ? -1 :
    (a.isoName > b.isoName ? 1 : 0));
  const jolietOrder = files.slice().sort((a: FileEntry, b: FileEntry) => a.jolietName < b.jolietName ? -1 :
    (a.jolietName > b.jolietName ? 1 : 0));
  const isoRecords = isoOrder.map((f: FileEntry) => asciiBytes(`${f.isoName};1`));
  const jolietRecords = jolietOrder.map((f: FileEntry) => ucs2Bytes(`${f.jolietName};1`));
  const fixed = [1, 1];
  const isoDirSize = dirSize(fixed.concat(isoRecords.map((r: Uint8Array) => r.length)));
  const jolietDirSize = dirSize(fixed.concat(jolietRecords.map((r: Uint8Array) => r.length)));
  // layout: 16 system sectors, PVD, SVD, terminator, 4 path tables, the two root directories, then the files
  const lPath = 19;
  const mPath = 20;
  const jlPath = 21;
  const jmPath = 22;
  const isoRoot = 23;
  const jolietRoot = isoRoot + isoDirSize / SECTOR;
  let next = jolietRoot + jolietDirSize / SECTOR;
  for (const f of files) {
    f.lba = next;
    next += Math.max(1, Math.ceil(f.data.length / SECTOR));
  }
  const total = next;
  const w = new Writer(total * SECTOR);
  const date = new Date();
  writeDescriptor(w, 16, false, total, isoRoot, isoDirSize, lPath, mPath, date);
  writeDescriptor(w, 17, true, total, jolietRoot, jolietDirSize, jlPath, jmPath, date);
  w.u8(18 * SECTOR, 255);
  w.ascii(18 * SECTOR + 1, 'CD001', 5);
  w.u8(18 * SECTOR + 6, 1);
  writePathTables(w, lPath, mPath, isoRoot);
  writePathTables(w, jlPath, jmPath, jolietRoot);
  writeDirectory(w, isoRoot, isoDirSize, isoRoot, isoDirSize, isoRecords, isoOrder, date);
  writeDirectory(w, jolietRoot, jolietDirSize, jolietRoot, jolietDirSize, jolietRecords, jolietOrder, date);
  for (const f of files) {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    w.bytes(f.lba * SECTOR, f.data);
    onProgress();
  }
  return w.buf;
}

function rd32(b: Uint8Array, o: number): number {
  return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;
}

function decodeName(b: Uint8Array, joliet: boolean): string {
  let s = '';
  if (joliet) {
    for (let i = 0; i + 1 < b.length; i += 2) {
      s += String.fromCharCode((b[i] << 8) | b[i + 1]);
    }
  } else {
    for (let i = 0; i < b.length; i++) {
      s += String.fromCharCode(b[i]);
    }
  }
  const semi = s.indexOf(';');
  if (semi >= 0) {
    s = s.substring(0, semi);
  }
  if (!joliet && s.endsWith('.')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

export function readIso(b: Uint8Array): IsoItem[] {
  let root = -1;
  let rootSize = 0;
  let joliet = false;
  for (let s = 16; (s + 1) * SECTOR <= b.length; s++) {
    const o = s * SECTOR;
    const type = b[o];
    if (type === 255) {
      break;
    }
    if (type === 1 && root < 0) {
      root = rd32(b, o + 156 + 2);
      rootSize = rd32(b, o + 156 + 10);
    }
    if (type === 2 && b[o + 88] === 0x25 && b[o + 89] === 0x2F &&
      (b[o + 90] === 0x40 || b[o + 90] === 0x43 || b[o + 90] === 0x45)) {
      root = rd32(b, o + 156 + 2);
      rootSize = rd32(b, o + 156 + 10);
      joliet = true;
    }
  }
  if (root < 0) {
    throw new Error('Archive is corrupted');
  }
  const out: IsoItem[] = [];
  const visited = new Set<number>();
  const walk = (lba: number, size: number, prefix: string, depth: number): void => {
    if (visited.has(lba) || depth > 32) {
      return;
    }
    visited.add(lba);
    let off = lba * SECTOR;
    const end = Math.min(b.length, off + size);
    while (off < end) {
      const len = b[off];
      if (len === 0) {
        off = (Math.floor(off / SECTOR) + 1) * SECTOR;
        continue;
      }
      const extent = rd32(b, off + 2);
      const dataLen = rd32(b, off + 10);
      const flags = b[off + 25];
      const nameLen = b[off + 32];
      const nameBytes = b.subarray(off + 33, off + 33 + nameLen);
      off += len;
      if (nameLen === 1 && (nameBytes[0] === 0 || nameBytes[0] === 1)) {
        continue;
      }
      const name = decodeName(nameBytes, joliet);
      const path = prefix.length > 0 ? `${prefix}/${name}` : name;
      if ((flags & 2) !== 0) {
        out.push(new IsoItem(path, true, new Uint8Array(0)));
        walk(extent, dataLen, path, depth + 1);
      } else {
        const start = extent * SECTOR;
        if (start + dataLen > b.length) {
          throw new Error('Archive is corrupted');
        }
        out.push(new IsoItem(path, false, b.subarray(start, start + dataLen)));
      }
    }
  };
  walk(root, rootSize, '', 0);
  return out;
}
