// 7z archives: the writer of ArchiveFormat.SevenZip (libarchive's 7zip writer; with a passphrase commons-compress'
// SevenZOutputFile: AES-256 + SHA-256 content encryption, readable header) and the reader of SevenZipEngine
// (SevenZFile): packed / encoded headers, coder chains (Copy, LZMA, LZMA2, BZip2, Deflate, PPMd, 7zAES, BCJ x86,
// Delta), sub-streams with CRCs, empty files and directories.
import { zlib } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { archiveKey, nativeCodec, nativeCoderDecode } from './ArchiveCodecs';
import { ArchiveSourceLike } from './IsoTypes';

const SIGNATURE = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C];

const K_END = 0x00;
const K_HEADER = 0x01;
const K_ARCHIVE_PROPERTIES = 0x02;
const K_ADDITIONAL_STREAMS = 0x03;
const K_MAIN_STREAMS = 0x04;
const K_FILES_INFO = 0x05;
const K_PACK_INFO = 0x06;
const K_UNPACK_INFO = 0x07;
const K_SUBSTREAMS_INFO = 0x08;
const K_SIZE = 0x09;
const K_CRC = 0x0A;
const K_FOLDER = 0x0B;
const K_CODERS_UNPACK_SIZE = 0x0C;
const K_NUM_UNPACK_STREAM = 0x0D;
const K_EMPTY_STREAM = 0x0E;
const K_EMPTY_FILE = 0x0F;
const K_NAME = 0x11;
const K_MTIME = 0x14;
const K_WIN_ATTRIBUTES = 0x15;
const K_ENCODED_HEADER = 0x17;
const K_DUMMY = 0x19;

const ID_COPY = '00';
const ID_DELTA = '03';
const ID_BCJ_X86 = '03030103';
const ID_LZMA = '030101';
const ID_LZMA2 = '21';
const ID_PPMD = '030401';
const ID_BZIP2 = '040202';
const ID_DEFLATE = '040108';
const ID_AES = '06f10701';

export class SevenZipEntry {
  path: string = '';
  size: number = 0;
  isDir: boolean = false;
  data: Uint8Array = new Uint8Array(0);
}

// ---------------------------------------------------------------- helpers

const CRC_TABLE: number[] = (() => {
  const t: number[] = [];
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[n] = c >>> 0;
  }
  return t;
})();

function crc32(data: Uint8Array): number {
  let c = 0xFFFFFFFF;
  for (let i = 0; i < data.length; i++) {
    c = CRC_TABLE[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) >>> 0;
}

function hex(b: Uint8Array): string {
  let s = '';
  for (let i = 0; i < b.length; i++) {
    s += (b[i] < 16 ? '0' : '') + b[i].toString(16);
  }
  return s;
}

function fromHex(s: string): Uint8Array {
  const b = new Uint8Array(s.length / 2);
  for (let i = 0; i < b.length; i++) {
    b[i] = parseInt(s.substring(2 * i, 2 * i + 2), 16);
  }
  return b;
}

function abOf(b: Uint8Array): ArrayBuffer {
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
}

async function rawDeflate(data: Uint8Array, level: number): Promise<Uint8Array> {
  const z = zlib.createZipSync();
  const strm: zlib.ZStream = {};
  await z.deflateInit2(strm, level as zlib.CompressLevel, zlib.CompressMethod.DEFLATED, -15,
    zlib.MemLevel.MEM_LEVEL_DEFAULT, zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY);
  const bound = (await z.deflateBound(strm, data.length)) + 64;
  const out = new ArrayBuffer(bound);
  const io: zlib.ZStream = { nextIn: abOf(data), availableIn: data.length, nextOut: out, availableOut: bound };
  const st = await z.deflate(io, zlib.CompressFlushMode.FINISH);
  const s = await z.getZStream();
  await z.deflateEnd(io);
  if (st !== zlib.ReturnStatus.STREAM_END) {
    throw new Error('deflate failed');
  }
  return new Uint8Array(out, 0, s.totalOut ?? 0).slice();
}

async function rawInflate(data: Uint8Array, size: number): Promise<Uint8Array> {
  const z = zlib.createZipSync();
  const strm: zlib.ZStream = {};
  await z.inflateInit2(strm, -15);
  const out = new ArrayBuffer(Math.max(1, size));
  const io: zlib.ZStream = {
    nextIn: abOf(data), availableIn: data.length, nextOut: out, availableOut: Math.max(1, size)
  };
  const st = await z.inflate(io, zlib.CompressFlushMode.FINISH);
  const s = await z.getZStream();
  await z.inflateEnd(io);
  if (st !== zlib.ReturnStatus.STREAM_END && (s.totalOut ?? 0) < size) {
    throw new Error('Archive data is corrupted');
  }
  return new Uint8Array(out, 0, Math.min(size, s.totalOut ?? size)).slice();
}

async function aesCbc(encrypt: boolean, key: Uint8Array, iv: Uint8Array, data: Uint8Array): Promise<Uint8Array> {
  const gen = cryptoFramework.createSymKeyGenerator('AES256');
  const symKey = await gen.convertKey({ data: key });
  const cipher = cryptoFramework.createCipher('AES256|CBC|NoPadding');
  const params: cryptoFramework.IvParamsSpec = { algName: 'IvParamsSpec', iv: { data: iv } };
  await cipher.init(encrypt ? cryptoFramework.CryptoMode.ENCRYPT_MODE : cryptoFramework.CryptoMode.DECRYPT_MODE,
    symKey, params);
  if (data.length === 0) {
    return new Uint8Array(0);
  }
  const out = await cipher.doFinal({ data: data });
  return out.data;
}

class Out {
  parts: number[] = [];

  u8(v: number): void {
    this.parts.push(v & 0xFF);
  }

  bytes(b: Uint8Array): void {
    for (let i = 0; i < b.length; i++) {
      this.parts.push(b[i]);
    }
  }

  u32(v: number): void {
    for (let i = 0; i < 4; i++) {
      this.parts.push((v >>> (8 * i)) & 0xFF);
    }
  }

  u64(v: number): void {
    let x = v;
    for (let i = 0; i < 8; i++) {
      this.parts.push(x % 256);
      x = Math.floor(x / 256);
    }
  }

  // 7z UINT64: the leading 1 bits of the first byte count the extra bytes
  num(v: number): void {
    let firstByte = 0;
    let mask = 0x80;
    let i = 0;
    for (i = 0; i < 8; i++) {
      if (v < 2 ** (7 * (i + 1))) {
        firstByte |= Math.floor(v / 2 ** (8 * i));
        break;
      }
      firstByte |= mask;
      mask >>>= 1;
    }
    this.u8(firstByte);
    let x = v;
    for (let k = 0; k < i; k++) {
      this.u8(x % 256);
      x = Math.floor(x / 256);
    }
  }

  result(): Uint8Array {
    return new Uint8Array(this.parts);
  }
}

class In {
  b: Uint8Array;
  p: number = 0;

  constructor(b: Uint8Array) {
    this.b = b;
  }

  u8(): number {
    if (this.p >= this.b.length) {
      throw new Error('Archive is corrupted');
    }
    return this.b[this.p++];
  }

  u32(): number {
    let v = 0;
    for (let i = 0; i < 4; i++) {
      v += this.u8() * 2 ** (8 * i);
    }
    return v;
  }

  u64(): number {
    let v = 0;
    for (let i = 0; i < 8; i++) {
      v += this.u8() * 2 ** (8 * i);
    }
    return v;
  }

  num(): number {
    const first = this.u8();
    let mask = 0x80;
    let value = 0;
    for (let i = 0; i < 8; i++) {
      if ((first & mask) === 0) {
        const high = first & (mask - 1);
        value += high * 2 ** (8 * i);
        return value;
      }
      value += this.u8() * 2 ** (8 * i);
      mask >>>= 1;
    }
    return value;
  }

  bytes(n: number): Uint8Array {
    if (this.p + n > this.b.length) {
      throw new Error('Archive is corrupted');
    }
    const r = this.b.subarray(this.p, this.p + n);
    this.p += n;
    return r;
  }

  bits(n: number): boolean[] {
    const res: boolean[] = [];
    let mask = 0;
    let byte = 0;
    for (let i = 0; i < n; i++) {
      if (mask === 0) {
        byte = this.u8();
        mask = 0x80;
      }
      res.push((byte & mask) !== 0);
      mask >>>= 1;
    }
    return res;
  }

  definedBits(n: number): boolean[] {
    const all = this.u8();
    if (all !== 0) {
      return new Array<boolean>(n).fill(true);
    }
    return this.bits(n);
  }
}

function writeBits(o: Out, bits: boolean[]): void {
  let byte = 0;
  let mask = 0x80;
  for (const bit of bits) {
    if (bit) {
      byte |= mask;
    }
    mask >>>= 1;
    if (mask === 0) {
      o.u8(byte);
      byte = 0;
      mask = 0x80;
    }
  }
  if (mask !== 0x80) {
    o.u8(byte);
  }
}

// ---------------------------------------------------------------- model

class Coder {
  id: string = '';
  numIn: number = 1;
  numOut: number = 1;
  props: Uint8Array = new Uint8Array(0);
}

class Folder {
  coders: Coder[] = [];
  bindIn: number[] = [];
  bindOut: number[] = [];
  packedIndices: number[] = [];
  unpackSizes: number[] = [];
  crc: number = -1;
  numUnpackStreams: number = 1;
  firstPack: number = 0;

  totalOut(): number {
    return this.coders.reduce((s: number, c: Coder) => s + c.numOut, 0);
  }

  totalIn(): number {
    return this.coders.reduce((s: number, c: Coder) => s + c.numIn, 0);
  }

  mainOut(): number {
    for (let i = 0; i < this.totalOut(); i++) {
      if (this.bindOut.indexOf(i) < 0) {
        return i;
      }
    }
    return 0;
  }

  unpackSize(): number {
    return this.unpackSizes[this.mainOut()] ?? 0;
  }

  encrypted(): boolean {
    return this.coders.some((c: Coder) => c.id === ID_AES);
  }
}

class StreamsInfo {
  packPos: number = 0;
  packSizes: number[] = [];
  folders: Folder[] = [];
  subSizes: number[] = [];
  subCrcs: number[] = [];
}

function readPackInfo(r: In, s: StreamsInfo): void {
  s.packPos = r.num();
  const n = r.num();
  while (true) {
    const id = r.u8();
    if (id === K_END) {
      break;
    }
    if (id === K_SIZE) {
      for (let i = 0; i < n; i++) {
        s.packSizes.push(r.num());
      }
    } else if (id === K_CRC) {
      const defined = r.definedBits(n);
      defined.forEach((d: boolean) => {
        if (d) {
          r.u32();
        }
      });
    } else {
      throw new Error('Archive is corrupted');
    }
  }
}

function readFolder(r: In): Folder {
  const f = new Folder();
  const numCoders = r.num();
  for (let i = 0; i < numCoders; i++) {
    const flags = r.u8();
    const c = new Coder();
    c.id = hex(r.bytes(flags & 0x0F));
    if ((flags & 0x10) !== 0) {
      c.numIn = r.num();
      c.numOut = r.num();
    }
    if ((flags & 0x20) !== 0) {
      c.props = r.bytes(r.num()).slice();
    }
    if ((flags & 0x80) !== 0) {
      throw new Error('Archive is corrupted');
    }
    f.coders.push(c);
  }
  const outs = f.totalOut();
  for (let i = 0; i < outs - 1; i++) {
    f.bindIn.push(r.num());
    f.bindOut.push(r.num());
  }
  const numPacked = f.totalIn() - (outs - 1);
  if (numPacked === 1) {
    for (let i = 0; i < f.totalIn(); i++) {
      if (f.bindIn.indexOf(i) < 0) {
        f.packedIndices.push(i);
        break;
      }
    }
  } else {
    for (let i = 0; i < numPacked; i++) {
      f.packedIndices.push(r.num());
    }
  }
  return f;
}

function readUnpackInfo(r: In, s: StreamsInfo): void {
  if (r.u8() !== K_FOLDER) {
    throw new Error('Archive is corrupted');
  }
  const n = r.num();
  if (r.u8() !== 0) {
    throw new Error('Archive is corrupted');
  }
  for (let i = 0; i < n; i++) {
    s.folders.push(readFolder(r));
  }
  if (r.u8() !== K_CODERS_UNPACK_SIZE) {
    throw new Error('Archive is corrupted');
  }
  for (const f of s.folders) {
    for (let i = 0; i < f.totalOut(); i++) {
      f.unpackSizes.push(r.num());
    }
  }
  while (true) {
    const id = r.u8();
    if (id === K_END) {
      break;
    }
    if (id === K_CRC) {
      const defined = r.definedBits(n);
      for (let i = 0; i < n; i++) {
        if (defined[i]) {
          s.folders[i].crc = r.u32();
        }
      }
    } else {
      throw new Error('Archive is corrupted');
    }
  }
}

function readSubStreams(r: In, s: StreamsInfo): void {
  let id = r.u8();
  if (id === K_NUM_UNPACK_STREAM) {
    for (const f of s.folders) {
      f.numUnpackStreams = r.num();
    }
    id = r.u8();
  }
  const hasSizes = id === K_SIZE;
  for (const f of s.folders) {
    if (f.numUnpackStreams === 0) {
      continue;
    }
    let sum = 0;
    for (let i = 0; i < f.numUnpackStreams - 1; i++) {
      const sz = hasSizes ? r.num() : 0;
      s.subSizes.push(sz);
      sum += sz;
    }
    s.subSizes.push(f.unpackSize() - sum);
  }
  if (hasSizes) {
    id = r.u8();
  }
  // CRCs: folders with one stream and a folder CRC already have theirs
  let needed = 0;
  for (const f of s.folders) {
    if (!(f.numUnpackStreams === 1 && f.crc >= 0)) {
      needed += f.numUnpackStreams;
    }
  }
  while (id !== K_END) {
    if (id === K_CRC) {
      const defined = r.definedBits(needed);
      const crcs: number[] = [];
      for (let i = 0; i < needed; i++) {
        crcs.push(defined[i] ? r.u32() : -1);
      }
      let k = 0;
      for (const f of s.folders) {
        if (f.numUnpackStreams === 1 && f.crc >= 0) {
          s.subCrcs.push(f.crc);
        } else {
          for (let i = 0; i < f.numUnpackStreams; i++) {
            s.subCrcs.push(crcs[k++]);
          }
        }
      }
    } else {
      throw new Error('Archive is corrupted');
    }
    id = r.u8();
  }
  if (s.subCrcs.length === 0) {
    for (const f of s.folders) {
      for (let i = 0; i < f.numUnpackStreams; i++) {
        s.subCrcs.push(f.numUnpackStreams === 1 ? f.crc : -1);
      }
    }
  }
}

function readStreamsInfo(r: In): StreamsInfo {
  const s = new StreamsInfo();
  let sawSub = false;
  while (true) {
    const id = r.u8();
    if (id === K_END) {
      break;
    }
    if (id === K_PACK_INFO) {
      readPackInfo(r, s);
    } else if (id === K_UNPACK_INFO) {
      readUnpackInfo(r, s);
    } else if (id === K_SUBSTREAMS_INFO) {
      readSubStreams(r, s);
      sawSub = true;
    } else {
      throw new Error('Archive is corrupted');
    }
  }
  if (!sawSub) {
    for (const f of s.folders) {
      s.subSizes.push(f.unpackSize());
      s.subCrcs.push(f.crc);
    }
  }
  let pack = 0;
  for (const f of s.folders) {
    f.firstPack = pack;
    pack += f.packedIndices.length;
  }
  return s;
}

class FileInfo {
  name: string = '';
  hasStream: boolean = true;
  isDir: boolean = false;
}

function readFilesInfo(r: In): FileInfo[] {
  const n = r.num();
  const files: FileInfo[] = [];
  for (let i = 0; i < n; i++) {
    files.push(new FileInfo());
  }
  let emptyStream: boolean[] = new Array<boolean>(n).fill(false);
  let emptyFile: boolean[] = [];
  let attrDir: boolean[] = new Array<boolean>(n).fill(false);
  while (true) {
    const id = r.u8();
    if (id === K_END) {
      break;
    }
    const size = r.num();
    const end = r.p + size;
    if (id === K_EMPTY_STREAM) {
      emptyStream = r.bits(n);
    } else if (id === K_EMPTY_FILE) {
      emptyFile = r.bits(emptyStream.filter((x: boolean) => x).length);
    } else if (id === K_NAME) {
      if (r.u8() !== 0) {
        throw new Error('Archive is corrupted');
      }
      const decoder = util.TextDecoder.create('utf-16le');
      for (let i = 0; i < n; i++) {
        const start = r.p;
        while (r.p + 1 < end && !(r.b[r.p] === 0 && r.b[r.p + 1] === 0)) {
          r.p += 2;
        }
        files[i].name = decoder.decodeToString(r.b.subarray(start, r.p));
        r.p += 2;
      }
    } else if (id === K_WIN_ATTRIBUTES) {
      const defined = r.definedBits(n);
      if (r.u8() !== 0) {
        throw new Error('Archive is corrupted');
      }
      for (let i = 0; i < n; i++) {
        if (defined[i]) {
          const a = r.u32();
          attrDir[i] = (a & 0x10) !== 0;
        }
      }
    }
    r.p = end;
  }
  let e = 0;
  for (let i = 0; i < n; i++) {
    files[i].hasStream = !emptyStream[i];
    if (emptyStream[i]) {
      const isEmptyFile = e < emptyFile.length && emptyFile[e];
      files[i].isDir = !isEmptyFile;
      e++;
    } else {
      files[i].isDir = false;
    }
    if (attrDir[i]) {
      files[i].isDir = true;
    }
  }
  return files;
}

// ---------------------------------------------------------------- decoding

class Reader {
  b: Uint8Array;
  passphrase: string;
  keyCache: Map<string, Uint8Array> = new Map<string, Uint8Array>();

  constructor(b: Uint8Array, passphrase: string) {
    this.b = b;
    this.passphrase = passphrase;
  }

  async decodeFolder(s: StreamsInfo, fi: number): Promise<Uint8Array> {
    const f = s.folders[fi];
    let packStart = 32 + s.packPos;
    for (let i = 0; i < f.firstPack; i++) {
      packStart += s.packSizes[i];
    }
    const packed: Uint8Array[] = [];
    let p = packStart;
    for (let i = 0; i < f.packedIndices.length; i++) {
      const sz = s.packSizes[f.firstPack + i];
      if (p + sz > this.b.length) {
        throw new Error('Archive is corrupted');
      }
      packed.push(this.b.subarray(p, p + sz));
      p += sz;
    }
    const outStream = async (outIndex: number): Promise<Uint8Array> => {
      let base = 0;
      let ci = 0;
      while (ci < f.coders.length && outIndex >= base + f.coders[ci].numOut) {
        base += f.coders[ci].numOut;
        ci++;
      }
      const coder = f.coders[ci];
      let inBase = 0;
      for (let k = 0; k < ci; k++) {
        inBase += f.coders[k].numIn;
      }
      const inputs: Uint8Array[] = [];
      for (let k = 0; k < coder.numIn; k++) {
        const inIndex = inBase + k;
        const bi = f.bindIn.indexOf(inIndex);
        if (bi >= 0) {
          inputs.push(await outStream(f.bindOut[bi]));
        } else {
          const pi = f.packedIndices.indexOf(inIndex);
          if (pi < 0) {
            throw new Error('Archive is corrupted');
          }
          inputs.push(packed[pi]);
        }
      }
      return this.runCoder(coder, inputs, f.unpackSizes[outIndex]);
    };
    const out = await outStream(f.mainOut());
    if (f.crc >= 0 && f.numUnpackStreams !== 1 && crc32(out) !== f.crc) {
      throw new Error(f.encrypted() ? 'Incorrect passphrase' : 'Archive data is corrupted');
    }
    return out;
  }

  async runCoder(c: Coder, inputs: Uint8Array[], size: number): Promise<Uint8Array> {
    const data = inputs[0];
    switch (c.id) {
      case ID_COPY:
        return data.subarray(0, size);
      case ID_LZMA:
        return nativeCoderDecode('lzma1', c.props, data, size);
      case ID_LZMA2:
        return nativeCoderDecode('lzma2', c.props, data, size);
      case ID_BZIP2:
        return nativeCoderDecode('bzip2', new Uint8Array(0), data, size);
      case ID_PPMD:
        return nativeCoderDecode('ppmd', c.props, data, size);
      case ID_DEFLATE:
        return rawInflate(data, size);
      case ID_AES:
        return this.aesDecode(c.props, data, size);
      case ID_BCJ_X86:
        return bcjX86Decode(data.slice(0, size));
      case ID_DELTA:
        return deltaDecode(data.slice(0, size), (c.props.length > 0 ? c.props[0] : 0) + 1);
      default:
        throw new Error(`7Z method ${c.id} is not supported`);
    }
  }

  async aesDecode(props: Uint8Array, data: Uint8Array, size: number): Promise<Uint8Array> {
    if (this.passphrase.length === 0) {
      throw new Error('Password required');
    }
    if (props.length < 1) {
      throw new Error('Archive is corrupted');
    }
    const b0 = props[0];
    const numCycles = b0 & 0x3F;
    let saltSize = 0;
    let ivSize = 0;
    if ((b0 & 0xC0) !== 0) {
      const b1 = props[1];
      saltSize = ((b0 >>> 7) & 1) + (b1 >>> 4);
      ivSize = ((b0 >>> 6) & 1) + (b1 & 0x0F);
    }
    const salt = props.subarray(2, 2 + saltSize);
    const iv = new Uint8Array(16);
    iv.set(props.subarray(2 + saltSize, 2 + saltSize + ivSize));
    const cacheKey = `${numCycles}:${hex(salt)}`;
    let key = this.keyCache.get(cacheKey);
    if (key === undefined) {
      key = await archiveKey('7z', this.passphrase, salt, numCycles);
      this.keyCache.set(cacheKey, key);
    }
    const n = data.length - (data.length % 16);
    const dec = await aesCbc(false, key, iv, data.subarray(0, n));
    return dec.subarray(0, Math.min(size, dec.length));
  }
}

function bcjX86Decode(data: Uint8Array): Uint8Array {
  // 7-Zip's x86 BCJ converter (decoding direction), the state carried over the whole stream
  const kMaskToAllowed = [true, true, true, false, true, false, false, false];
  const kMaskToBitNumber = [0, 1, 2, 2, 3, 3, 3, 3];
  let prevMask = 0;
  let prevPos = -5;
  const size = data.length;
  let i = 0;
  while (i + 5 <= size) {
    const b = data[i];
    if (b !== 0xE8 && b !== 0xE9) {
      i++;
      continue;
    }
    const offset = i - prevPos;
    prevPos = i;
    if (offset > 5) {
      prevMask = 0;
    } else {
      for (let k = 0; k < offset; k++) {
        prevMask &= 0x77;
        prevMask <<= 1;
      }
    }
    let b4 = data[i + 4];
    if ((b4 === 0 || b4 === 0xFF) && kMaskToAllowed[(prevMask >>> 1) & 0x7] && (prevMask >>> 1) < 0x10) {
      let src = (data[i + 1] | (data[i + 2] << 8) | (data[i + 3] << 16) | (b4 << 24)) >>> 0;
      let dest = 0;
      while (true) {
        dest = (src - (i + 5)) >>> 0;
        if (prevMask === 0) {
          break;
        }
        const index = kMaskToBitNumber[prevMask >>> 1] * 8;
        b4 = (dest >>> (24 - index)) & 0xFF;
        if (!(b4 === 0 || b4 === 0xFF)) {
          break;
        }
        src = (dest ^ ((1 << (32 - index)) - 1)) >>> 0;
      }
      const top = ((dest >>> 24) & 1) !== 0 ? 0xFF : 0;
      data[i + 4] = top;
      data[i + 3] = (dest >>> 16) & 0xFF;
      data[i + 2] = (dest >>> 8) & 0xFF;
      data[i + 1] = dest & 0xFF;
      i += 5;
      prevMask = 0;
    } else {
      i++;
      prevMask |= 1;
      if (b4 === 0 || b4 === 0xFF) {
        prevMask |= 0x10;
      }
    }
  }
  return data;
}

function deltaDecode(data: Uint8Array, distance: number): Uint8Array {
  for (let i = distance; i < data.length; i++) {
    data[i] = (data[i] + data[i - distance]) & 0xFF;
  }
  return data;
}

class ParsedHeader {
  streams: StreamsInfo = new StreamsInfo();
  files: FileInfo[] = [];
  headerEncrypted: boolean = false;
}

async function parseHeader(b: Uint8Array, passphrase: string): Promise<ParsedHeader> {
  for (let i = 0; i < 6; i++) {
    if (b[i] !== SIGNATURE[i]) {
      throw new Error('Not a 7Z archive');
    }
  }
  const sh = new In(b);
  sh.p = 12;
  const nextOffset = sh.u64();
  const nextSize = sh.u64();
  sh.u32();
  const start = 32 + nextOffset;
  if (start + nextSize > b.length) {
    throw new Error('Archive is corrupted');
  }
  let header = b.subarray(start, start + nextSize);
  const result = new ParsedHeader();
  let r = new In(header);
  let id = r.u8();
  while (id === K_ENCODED_HEADER) {
    const s = readStreamsInfo(r);
    if (s.folders.some((f: Folder) => f.encrypted())) {
      result.headerEncrypted = true;
      if (passphrase.length === 0) {
        throw new Error('Password required');
      }
    }
    const reader = new Reader(b, passphrase);
    header = await reader.decodeFolder(s, 0);
    if (s.folders[0].crc >= 0 && crc32(header) !== s.folders[0].crc) {
      throw new Error(result.headerEncrypted ? 'Incorrect passphrase' : 'Archive is corrupted');
    }
    r = new In(header);
    id = r.u8();
  }
  if (id !== K_HEADER) {
    throw new Error('Archive is corrupted');
  }
  id = r.u8();
  if (id === K_ARCHIVE_PROPERTIES) {
    while (r.u8() !== 0) {
      r.bytes(r.num());
    }
    id = r.u8();
  }
  if (id === K_ADDITIONAL_STREAMS) {
    readStreamsInfo(r);
    id = r.u8();
  }
  if (id === K_MAIN_STREAMS) {
    result.streams = readStreamsInfo(r);
    id = r.u8();
  }
  if (id === K_FILES_INFO) {
    result.files = readFilesInfo(r);
    id = r.u8();
  }
  return result;
}

// SevenZipEngine.encryptionStatus: PasswordRequired when the header or any folder uses 7zAES
export async function sevenZipEncryption(b: Uint8Array): Promise<string> {
  try {
    const h = await parseHeader(b, '');
    return h.streams.folders.some((f: Folder) => f.encrypted()) ? 'PasswordRequired' : 'None';
  } catch (e) {
    if ((e as Error).message === 'Password required') {
      return 'PasswordRequired';
    }
    throw e as Error;
  }
}

// the entries; with withData the folders are decoded (maxFolders limits it, e.g. 1 to check a passphrase)
export async function readSevenZip(b: Uint8Array, passphrase: string, withData: boolean,
  maxFolders: number = Number.MAX_SAFE_INTEGER): Promise<SevenZipEntry[]> {
  const h = await parseHeader(b, passphrase);
  const s = h.streams;
  const entries: SevenZipEntry[] = [];
  let folder = 0;
  let inFolder = 0;
  let sub = 0;
  let folderData: Uint8Array | undefined = undefined;
  let folderOffset = 0;
  let decodedFolders = 0;
  const reader = new Reader(b, passphrase);
  for (const fi of h.files) {
    const e = new SevenZipEntry();
    e.path = fi.name;
    e.isDir = fi.isDir;
    if (!fi.hasStream) {
      entries.push(e);
      continue;
    }
    while (folder < s.folders.length && s.folders[folder].numUnpackStreams === 0) {
      folder++;
    }
    if (folder >= s.folders.length) {
      throw new Error('Archive is corrupted');
    }
    e.size = s.subSizes[sub] ?? 0;
    if (withData && decodedFolders < maxFolders) {
      if (folderData === undefined) {
        folderData = await reader.decodeFolder(s, folder);
        folderOffset = 0;
        decodedFolders++;
      }
      e.data = folderData.subarray(folderOffset, folderOffset + e.size);
      const want = s.subCrcs[sub] ?? -1;
      if (want >= 0 && crc32(e.data) !== want) {
        throw new Error(s.folders[folder].encrypted() ? 'Incorrect passphrase' : 'Archive data is corrupted');
      }
      folderOffset += e.size;
    }
    entries.push(e);
    sub++;
    inFolder++;
    if (inFolder >= s.folders[folder].numUnpackStreams) {
      folder++;
      inFolder = 0;
      folderData = undefined;
    }
  }
  return entries;
}

// ---------------------------------------------------------------- writing

function coderOf(method: string, level: number): string {
  switch (method) {
    case 'Copy':
      return ID_COPY;
    case 'Deflate':
      return ID_DEFLATE;
    case 'Bzip2':
      return ID_BZIP2;
    case 'Lzma1':
      return ID_LZMA;
    case 'Lzma2':
      return ID_LZMA2;
    default:
      return ID_PPMD;
  }
}

function writeCoder(o: Out, id: string, props: Uint8Array): void {
  const idb = fromHex(id);
  o.u8(idb.length | (props.length > 0 ? 0x20 : 0));
  o.bytes(idb);
  if (props.length > 0) {
    o.num(props.length);
    o.bytes(props);
  }
}

function utf16z(s: string): Uint8Array {
  const b = new Uint8Array(s.length * 2 + 2);
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    b[2 * i] = c & 0xFF;
    b[2 * i + 1] = (c >>> 8) & 0xFF;
  }
  return b;
}

export async function createSevenZip(sources: ArchiveSourceLike[], method: string, level: number,
  passphrase: string, onProgress: () => void, cancelled: () => boolean): Promise<Uint8Array> {
  const withData = sources.filter((s: ArchiveSourceLike) => s.data.length > 0);
  const total = withData.reduce((n: number, s: ArchiveSourceLike) => n + s.data.length, 0);
  const solid = new Uint8Array(total);
  let off = 0;
  for (const s of withData) {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    solid.set(s.data, off);
    off += s.data.length;
  }
  const coderId = coderOf(method, level);
  let props = new Uint8Array(0);
  let packed: Uint8Array = solid;
  if (total > 0) {
    switch (coderId) {
      case ID_DEFLATE:
        packed = await rawDeflate(solid, level);
        break;
      case ID_BZIP2:
        packed = await nativeCodec('bzip2', solid, level);
        break;
      case ID_LZMA: {
        const r = await nativeCodec('lzma1raw', solid, level);
        props = r.slice(0, 5);
        packed = r.subarray(5);
        break;
      }
      case ID_LZMA2: {
        const r = await nativeCodec('lzma2raw', solid, level);
        props = r.slice(0, 1);
        packed = r.subarray(1);
        break;
      }
      case ID_PPMD: {
        // libarchive: order 6, 16 MiB model
        const r = await nativeCodec('ppmd7', solid, level);
        props = r.slice(0, 5);
        packed = r.subarray(5);
        break;
      }
      default:
        break;
    }
  }
  let aesProps = new Uint8Array(0);
  const coderOutSize = packed.length;
  if (passphrase.length > 0 && total > 0) {
    const iv = cryptoFramework.createRandom().generateRandomSync(16).data;
    const key = await archiveKey('7z', passphrase, new Uint8Array(0), 19);
    const padded = new Uint8Array(Math.ceil(packed.length / 16) * 16);
    padded.set(packed);
    packed = await aesCbc(true, key, iv, padded);
    aesProps = new Uint8Array(18);
    aesProps[0] = 0x40 | 19;
    aesProps[1] = 0x0F;
    aesProps.set(iv, 2);
  }
  sources.forEach(() => onProgress());
  // header
  const h = new Out();
  h.u8(K_HEADER);
  if (total > 0) {
    h.u8(K_MAIN_STREAMS);
    h.u8(K_PACK_INFO);
    h.num(0);
    h.num(1);
    h.u8(K_SIZE);
    h.num(packed.length);
    h.u8(K_END);
    h.u8(K_UNPACK_INFO);
    h.u8(K_FOLDER);
    h.num(1);
    h.u8(0);
    if (aesProps.length > 0) {
      h.num(2);
      writeCoder(h, coderId, props);
      writeCoder(h, ID_AES, aesProps);
      // the main coder's input comes from the AES coder's output
      h.num(0);
      h.num(1);
    } else {
      h.num(1);
      writeCoder(h, coderId, props);
    }
    h.u8(K_CODERS_UNPACK_SIZE);
    h.num(total);
    if (aesProps.length > 0) {
      h.num(Math.ceil(coderOutSize / 16) * 16);
    }
    h.u8(K_END);
    h.u8(K_SUBSTREAMS_INFO);
    if (withData.length !== 1) {
      h.u8(K_NUM_UNPACK_STREAM);
      h.num(withData.length);
      h.u8(K_SIZE);
      for (let i = 0; i < withData.length - 1; i++) {
        h.num(withData[i].data.length);
      }
    }
    h.u8(K_CRC);
    h.u8(1);
    withData.forEach((s: ArchiveSourceLike) => h.u32(crc32(s.data)));
    h.u8(K_END);
    h.u8(K_END);
  }
  h.u8(K_FILES_INFO);
  h.num(sources.length);
  const empty = sources.map((s: ArchiveSourceLike) => s.data.length === 0);
  if (empty.some((x: boolean) => x)) {
    const es = new Out();
    writeBits(es, empty);
    h.u8(K_EMPTY_STREAM);
    h.num(es.parts.length);
    h.bytes(es.result());
    const ef = new Out();
    writeBits(ef, empty.filter((x: boolean) => x).map(() => true));
    h.u8(K_EMPTY_FILE);
    h.num(ef.parts.length);
    h.bytes(ef.result());
  }
  const names = new Out();
  names.u8(0);
  sources.forEach((s: ArchiveSourceLike) => names.bytes(utf16z(s.name)));
  h.u8(K_NAME);
  h.num(names.parts.length);
  h.bytes(names.result());
  // modification time (FILETIME: 100 ns since 1601)
  const ft = Date.now() * 10000 + 116444736000000000;
  const times = new Out();
  times.u8(1);
  times.u8(0);
  sources.forEach(() => times.u64(ft));
  h.u8(K_MTIME);
  h.num(times.parts.length);
  h.bytes(times.result());
  const attrs = new Out();
  attrs.u8(1);
  attrs.u8(0);
  sources.forEach(() => attrs.u32((0x8000 | ((0o100644 & 0xFFFF) << 16) | 0x20) >>> 0));
  h.u8(K_WIN_ATTRIBUTES);
  h.num(attrs.parts.length);
  h.bytes(attrs.result());
  h.u8(K_END);
  h.u8(K_END);
  const header = h.result();
  // signature header
  const start = new Out();
  start.u64(packed.length);
  start.u64(header.length);
  start.u32(crc32(header));
  const startBytes = start.result();
  const out = new Uint8Array(32 + packed.length + header.length);
  out.set(SIGNATURE, 0);
  out[6] = 0;
  out[7] = 4;
  const sc = crc32(startBytes);
  for (let i = 0; i < 4; i++) {
    out[8 + i] = (sc >>> (8 * i)) & 0xFF;
  }
  out.set(startBytes, 12);
  out.set(packed, 32);
  out.set(header, 32 + packed.length);
  return out;
}
