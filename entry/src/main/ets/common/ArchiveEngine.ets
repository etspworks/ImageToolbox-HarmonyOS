// Port of lib/archive (ArchiveEngine over libarchive) for HarmonyOS, written in ArkTS on top of @kit.BasicServicesKit
// zlib (raw deflate / inflate) and cryptoFramework (WinZip AES-256: PBKDF2-HMAC-SHA1, AES, HMAC-SHA1).
// Formats with an implementation here: ZIP (Store / Deflate, AES-256 encryption; reading also ZipCrypto), the TAR
// family (ustar, pax, GNU, v7), TAR.GZ, TAR.Z, CPIO (newc, odc, binary, pwb), AR (BSD, GNU), GZIP and Compress (.Z).
// 7Z, RAR, XZ, ZSTD, LZ4, LZIP, LZMA, BZIP2, Brotli and the ZIP methods BZIP2/LZMA/XZ/ZSTD go through the native
// codecs (src/main/cpp), ISO is read and written here; what is left (CAB, XAR) fails with ArchiveUnavailable.
import { zlib } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { nativeCodec, nativeCoderDecode } from './ArchiveCodecs';
import { createIso, readIso } from './IsoImage';
import { IsoItem } from './IsoTypes';
import { RAR_MODE_LIST, RAR_MODE_VERIFY, RAR_NEED_PASSWORD, RAR_OK, rarRead, readRar } from './Rar';
import { createSevenZip, readSevenZip, sevenZipEncryption, SevenZipEntry } from './SevenZip';

const RAR_SIGNATURE: number[] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07];

export class ArchiveFormatInfo {
  key: string;
  title: string;
  extension: string;
  mimeType: string;
  supportsEncryption: boolean;
  isRaw: boolean;

  constructor(key: string, title: string, extension: string, mimeType: string, supportsEncryption: boolean = false,
    isRaw: boolean = false) {
    this.key = key;
    this.title = title;
    this.extension = extension;
    this.mimeType = mimeType;
    this.supportsEncryption = supportsEncryption;
    this.isRaw = isRaw;
  }

  get supportsMultipleFiles(): boolean {
    return !this.isRaw;
  }
}

// ArchiveFormat.entries (same order and titles)
export const ARCHIVE_FORMATS: ArchiveFormatInfo[] = [
  new ArchiveFormatInfo('Zip', 'ZIP', 'zip', 'application/zip', true),
  new ArchiveFormatInfo('SevenZip', '7Z', '7z', 'application/x-7z-compressed', true),
  new ArchiveFormatInfo('Tar', 'TAR', 'tar', 'application/x-tar'),
  new ArchiveFormatInfo('PaxTar', 'TAR (PAX)', 'tar', 'application/x-tar'),
  new ArchiveFormatInfo('GnuTar', 'TAR (GNU)', 'tar', 'application/x-tar'),
  new ArchiveFormatInfo('Ustar', 'TAR (USTAR)', 'tar', 'application/x-tar'),
  new ArchiveFormatInfo('V7Tar', 'TAR (V7)', 'tar', 'application/x-tar'),
  new ArchiveFormatInfo('TarGzip', 'TAR.GZ', 'tar.gz', 'application/gzip'),
  new ArchiveFormatInfo('TarCompress', 'TAR.Z', 'tar.Z', 'application/x-compress'),
  new ArchiveFormatInfo('TarBzip2', 'TAR.BZ2', 'tar.bz2', 'application/x-bzip2'),
  new ArchiveFormatInfo('TarXz', 'TAR.XZ', 'tar.xz', 'application/x-xz'),
  new ArchiveFormatInfo('TarZstd', 'TAR.ZST', 'tar.zst', 'application/zstd'),
  new ArchiveFormatInfo('TarLz4', 'TAR.LZ4', 'tar.lz4', 'application/x-lz4'),
  new ArchiveFormatInfo('TarLzip', 'TAR.LZIP', 'tar.lz', 'application/lzip'),
  new ArchiveFormatInfo('TarLzma', 'TAR.LZMA', 'tar.lzma', 'application/x-lzma'),
  new ArchiveFormatInfo('TarBrotli', 'TAR.BR', 'tar.br', 'application/x-brotli'),
  new ArchiveFormatInfo('Cpio', 'CPIO (NEWC)', 'cpio', 'application/x-cpio'),
  new ArchiveFormatInfo('CpioOdc', 'CPIO (ODC)', 'cpio', 'application/x-cpio'),
  new ArchiveFormatInfo('CpioBinary', 'CPIO (Binary)', 'cpio', 'application/x-cpio'),
  new ArchiveFormatInfo('CpioPwb', 'CPIO (PWB)', 'cpio', 'application/x-cpio'),
  new ArchiveFormatInfo('ArBsd', 'AR (BSD)', 'ar', 'application/x-archive'),
  new ArchiveFormatInfo('ArGnu', 'AR (GNU)', 'ar', 'application/x-archive'),
  new ArchiveFormatInfo('Iso', 'ISO', 'iso', 'application/x-iso9660-image'),
  new ArchiveFormatInfo('Gzip', 'GZIP', 'gz', 'application/gzip', false, true),
  new ArchiveFormatInfo('Bzip2', 'BZIP2', 'bz2', 'application/x-bzip2', false, true),
  new ArchiveFormatInfo('Xz', 'XZ', 'xz', 'application/x-xz', false, true),
  new ArchiveFormatInfo('Zstd', 'ZSTD', 'zst', 'application/zstd', false, true),
  new ArchiveFormatInfo('Lz4', 'LZ4', 'lz4', 'application/x-lz4', false, true),
  new ArchiveFormatInfo('Lzip', 'LZIP', 'lz', 'application/lzip', false, true),
  new ArchiveFormatInfo('Lzma', 'LZMA', 'lzma', 'application/x-lzma', false, true),
  new ArchiveFormatInfo('Brotli', 'Brotli', 'br', 'application/x-brotli', false, true),
  new ArchiveFormatInfo('Compress', 'Compress', 'Z', 'application/x-compress', false, true),
];

export function archiveFormat(key: string): ArchiveFormatInfo {
  return ARCHIVE_FORMATS.find((f: ArchiveFormatInfo) => f.key === key) ?? ARCHIVE_FORMATS[0];
}

export class CompressionMethodInfo {
  key: string;
  title: string;
  supportsEncryption: boolean;

  constructor(key: string, title: string, supportsEncryption: boolean = false) {
    this.key = key;
    this.title = title;
    this.supportsEncryption = supportsEncryption;
  }
}

// ZipCompressionMethod / SevenZipCompressionMethod
export const ZIP_METHODS: CompressionMethodInfo[] = [
  new CompressionMethodInfo('Store', 'Store', true), new CompressionMethodInfo('Deflate', 'Deflate', true),
  new CompressionMethodInfo('Bzip2', 'BZIP2'), new CompressionMethodInfo('Lzma', 'LZMA'),
  new CompressionMethodInfo('Xz', 'XZ'), new CompressionMethodInfo('Zstd', 'ZSTD')
];
export const SEVEN_ZIP_METHODS: CompressionMethodInfo[] = [
  new CompressionMethodInfo('Copy', 'Copy', true), new CompressionMethodInfo('Deflate', 'Deflate', true),
  new CompressionMethodInfo('Bzip2', 'BZIP2', true), new CompressionMethodInfo('Lzma1', 'LZMA1'),
  new CompressionMethodInfo('Lzma2', 'LZMA2', true), new CompressionMethodInfo('Ppmd', 'PPMd')
];

// ArchiveCompressionLevel: Fast(1), Normal(6), Maximum(9)
export const COMPRESSION_LEVELS: number[] = [1, 6, 9];

// ArchiveFormat.supportsCompressionLevel
export function supportsCompressionLevel(format: string, zipMethod: string, sevenZipMethod: string): boolean {
  switch (format) {
    case 'Zip':
      return zipMethod !== 'Store';
    case 'SevenZip':
      return sevenZipMethod !== 'Copy';
    case 'TarGzip':
    case 'TarBzip2':
    case 'TarXz':
    case 'TarZstd':
    case 'TarLz4':
    case 'Gzip':
    case 'Bzip2':
    case 'Xz':
    case 'Zstd':
    case 'Lz4':
      return true;
    default:
      return false;
  }
}

// a format / method without a HarmonyOS codec
export class ArchiveUnavailable extends Error {
  constructor(what: string) {
    super(`${what} is not available on HarmonyOS`);
    this.name = 'ArchiveUnavailable';
  }
}

export class ArchiveSource {
  name: string;
  data: Uint8Array;

  constructor(name: string, data: Uint8Array) {
    this.name = name;
    this.data = data;
  }
}

export class ArchiveEntryInfo {
  path: string = '';
  size: number = 0;
  isDirectory: boolean = false;
}

// ArchiveEncryptionStatus
export const ENC_NONE = 'None';
export const ENC_PASSWORD = 'PasswordRequired';
export const ENC_UNSUPPORTED = 'Unsupported';

// ---------------------------------------------------------------- bytes

class ByteWriter {
  buf: Uint8Array = new Uint8Array(64 * 1024);
  len: number = 0;

  private ensure(n: number): void {
    if (this.len + n <= this.buf.length) {
      return;
    }
    let size = this.buf.length * 2;
    while (size < this.len + n) {
      size *= 2;
    }
    const nb = new Uint8Array(size);
    nb.set(this.buf.subarray(0, this.len));
    this.buf = nb;
  }

  u8(v: number): void {
    this.ensure(1);
    this.buf[this.len++] = v & 0xFF;
  }

  u16(v: number): void {
    this.u8(v);
    this.u8(v >>> 8);
  }

  u32(v: number): void {
    this.u16(v & 0xFFFF);
    this.u16((v >>> 16) & 0xFFFF);
  }

  u16be(v: number): void {
    this.u8(v >>> 8);
    this.u8(v);
  }

  bytes(b: Uint8Array): void {
    this.ensure(b.length);
    this.buf.set(b, this.len);
    this.len += b.length;
  }

  zeros(n: number): void {
    this.ensure(n);
    this.buf.fill(0, this.len, this.len + n);
    this.len += n;
  }

  ascii(s: string): void {
    for (let i = 0; i < s.length; i++) {
      this.u8(s.charCodeAt(i));
    }
  }

  result(): Uint8Array {
    return this.buf.slice(0, this.len);
  }
}

const encoder = new util.TextEncoder();

function utf8(s: string): Uint8Array {
  return encoder.encodeInto(s);
}

function fromUtf8(b: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(b, { stream: false });
}

function latin1(b: Uint8Array): string {
  let s = '';
  for (let i = 0; i < b.length; i++) {
    s += String.fromCharCode(b[i]);
  }
  return s;
}

function cString(b: Uint8Array, off: number, len: number): string {
  let end = off;
  while (end < off + len && b[end] !== 0) {
    end++;
  }
  return fromUtf8(b.subarray(off, end));
}

function u16le(b: Uint8Array, p: number): number {
  return b[p] | (b[p + 1] << 8);
}

function u32le(b: Uint8Array, p: number): number {
  return (b[p] | (b[p + 1] << 8) | (b[p + 2] << 16) | (b[p + 3] << 24)) >>> 0;
}

function startsWith(b: Uint8Array, sig: number[], off: number = 0): boolean {
  if (b.length < off + sig.length) {
    return false;
  }
  for (let i = 0; i < sig.length; i++) {
    if (b[off + i] !== sig[i]) {
      return false;
    }
  }
  return true;
}

// ---------------------------------------------------------------- crc32

const CRC_TABLE: Uint32Array = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[n] = c >>> 0;
  }
  return t;
})();

export function crc32(data: Uint8Array): number {
  let c = 0xFFFFFFFF;
  for (let i = 0; i < data.length; i++) {
    c = CRC_TABLE[(c ^ data[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) >>> 0;
}

// ---------------------------------------------------------------- deflate (zlib)

function ab(b: Uint8Array): ArrayBuffer {
  if (b.byteOffset === 0 && b.byteLength === b.buffer.byteLength) {
    return b.buffer as ArrayBuffer;
  }
  return b.slice().buffer as ArrayBuffer;
}

// windowBits: -15 raw deflate, 31 gzip
async function deflate(data: Uint8Array, level: number, windowBits: number): Promise<Uint8Array> {
  const z = zlib.createZipSync();
  const strm: zlib.ZStream = {};
  await z.deflateInit2(strm, level as zlib.CompressLevel, zlib.CompressMethod.DEFLATED, windowBits,
    zlib.MemLevel.MEM_LEVEL_DEFAULT, zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY);
  const bound = (await z.deflateBound(strm, data.length)) + 64;
  const out = new ArrayBuffer(bound);
  const io: zlib.ZStream = {
    nextIn: ab(data), availableIn: data.length, nextOut: out, availableOut: bound
  };
  const st = await z.deflate(io, zlib.CompressFlushMode.FINISH);
  const s = await z.getZStream();
  await z.deflateEnd(io);
  if (st !== zlib.ReturnStatus.STREAM_END) {
    throw new Error('deflate failed');
  }
  return new Uint8Array(out, 0, s.totalOut ?? 0).slice();
}

// windowBits: -15 raw deflate, 31 gzip; size = the exact uncompressed size
async function inflate(data: Uint8Array, size: number, windowBits: number): Promise<Uint8Array> {
  const z = zlib.createZipSync();
  const strm: zlib.ZStream = {};
  await z.inflateInit2(strm, windowBits);
  const out = new ArrayBuffer(Math.max(1, size));
  const io: zlib.ZStream = {
    nextIn: ab(data), availableIn: data.length, nextOut: out, availableOut: Math.max(1, size)
  };
  const st = await z.inflate(io, zlib.CompressFlushMode.FINISH);
  const s = await z.getZStream();
  await z.inflateEnd(io);
  if (st !== zlib.ReturnStatus.STREAM_END && (s.totalOut ?? 0) < size) {
    throw new Error('Archive data is corrupted');
  }
  return new Uint8Array(out, 0, Math.min(size, s.totalOut ?? size)).slice();
}

async function gzip(data: Uint8Array, level: number): Promise<Uint8Array> {
  return deflate(data, level, 31);
}

async function gunzip(data: Uint8Array): Promise<Uint8Array> {
  // ISIZE: the uncompressed size modulo 2^32 (single member)
  const size = u32le(data, data.length - 4);
  return inflate(data, size, 31);
}

// ---------------------------------------------------------------- Unix compress (.Z, LZW)

function lzwCompress(data: Uint8Array): Uint8Array {
  const out = new ByteWriter();
  out.u8(0x1F);
  out.u8(0x9D);
  out.u8(0x80 | 16);
  const MAX = 1 << 16;
  const dict = new Map<number, number>();
  let next = 257;
  let bits = 9;
  let bitBuf = 0;
  let bitCount = 0;
  let groupCount = 0;
  const emit = (code: number): void => {
    bitBuf |= code << bitCount;
    bitCount += bits;
    while (bitCount >= 8) {
      out.u8(bitBuf & 0xFF);
      bitBuf >>>= 8;
      bitCount -= 8;
    }
    groupCount++;
  };
  // codes are written in groups of 8 per bit width; a width change pads the group (compress(1) behaviour)
  const padGroup = (): void => {
    while (groupCount % 8 !== 0) {
      emit(0);
    }
    groupCount = 0;
  };
  if (data.length === 0) {
    return out.result();
  }
  let w = data[0];
  for (let i = 1; i < data.length; i++) {
    const c = data[i];
    const key = w * 256 + c;
    const found = dict.get(key);
    if (found !== undefined) {
      w = found;
      continue;
    }
    emit(w);
    if (next < MAX) {
      if (next >= (1 << bits) && bits < 16) {
        padGroup();
        bits++;
      }
      dict.set(key, next++);
    }
    w = c;
  }
  emit(w);
  if (bitCount > 0) {
    out.u8(bitBuf & 0xFF);
  }
  return out.result();
}

function lzwDecompress(data: Uint8Array): Uint8Array {
  if (data.length < 3 || data[0] !== 0x1F || data[1] !== 0x9D) {
    throw new Error('Not a compress (.Z) stream');
  }
  const maxBits = data[2] & 0x1F;
  const blockMode = (data[2] & 0x80) !== 0;
  const prefix = new Int32Array(1 << maxBits);
  const suffix = new Uint8Array(1 << maxBits);
  for (let i = 0; i < 256; i++) {
    prefix[i] = -1;
    suffix[i] = i;
  }
  // ncompress decompress(): codes are read in chunks of nBits bytes; a width change or a clear drops the rest of
  // the current chunk
  const out = new ByteWriter();
  const maxMax = 1 << maxBits;
  let nBits = 9;
  let maxCode = (1 << nBits) - 1;
  let freeEnt = blockMode ? 257 : 256;
  let clear = false;
  let inPos = 3;
  let chunkStart = 0;
  let chunkBits = 0;
  let bitOff = 0;
  const getCode = (): number => {
    if (clear || bitOff >= chunkBits || freeEnt > maxCode) {
      if (freeEnt > maxCode) {
        nBits++;
        maxCode = nBits === maxBits ? maxMax : (1 << nBits) - 1;
      }
      if (clear) {
        nBits = 9;
        maxCode = (1 << nBits) - 1;
        clear = false;
      }
      if (inPos >= data.length) {
        return -1;
      }
      const size = Math.min(nBits, data.length - inPos);
      chunkStart = inPos;
      inPos += size;
      bitOff = 0;
      chunkBits = size * 8 - (nBits - 1);
      if (chunkBits <= 0) {
        return -1;
      }
    }
    const bp = chunkStart * 8 + bitOff;
    const byte = bp >> 3;
    const shift = bp & 7;
    const v = data[byte] | ((byte + 1 < data.length ? data[byte + 1] : 0) << 8) |
      ((byte + 2 < data.length ? data[byte + 2] : 0) << 16);
    bitOff += nBits;
    return (v >>> shift) & ((1 << nBits) - 1);
  };
  const stack = new Uint8Array(maxMax + 1);
  let oldCode = getCode();
  if (oldCode < 0) {
    return out.result();
  }
  let finChar = oldCode & 0xFF;
  out.u8(finChar);
  while (true) {
    let code = getCode();
    if (code < 0) {
      break;
    }
    if (code === 256 && blockMode) {
      for (let i = 0; i < 256; i++) {
        prefix[i] = 0;
      }
      clear = true;
      freeEnt = 256;
      code = getCode();
      if (code < 0) {
        break;
      }
    }
    const inCode = code;
    let sp = 0;
    if (code >= freeEnt) {
      stack[sp++] = finChar;
      code = oldCode;
    }
    while (code >= 256) {
      stack[sp++] = suffix[code];
      code = prefix[code];
    }
    finChar = suffix[code];
    stack[sp++] = finChar;
    while (sp > 0) {
      out.u8(stack[--sp]);
    }
    if (freeEnt < maxMax) {
      prefix[freeEnt] = oldCode;
      suffix[freeEnt] = finChar;
      freeEnt++;
    }
    oldCode = inCode;
  }
  return out.result();
}

// ---------------------------------------------------------------- ZIP

// WinZip AES: little-endian counter starting at 1, keystream = AES-ECB(counter blocks)
async function aesCtrWinZip(key: Uint8Array, data: Uint8Array): Promise<Uint8Array> {
  const blocks = Math.ceil(data.length / 16);
  const ctr = new Uint8Array(blocks * 16);
  for (let i = 0; i < blocks; i++) {
    let n = i + 1;
    for (let k = 0; k < 8; k++) {
      ctr[i * 16 + k] = n & 0xFF;
      n = Math.floor(n / 256);
    }
  }
  const gen = cryptoFramework.createSymKeyGenerator('AES256');
  const symKey = await gen.convertKey({ data: key });
  const cipher = cryptoFramework.createCipher('AES256|ECB|NoPadding');
  await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, null);
  const ks = (await cipher.doFinal({ data: ctr })).data;
  const out = new Uint8Array(data.length);
  for (let i = 0; i < data.length; i++) {
    out[i] = data[i] ^ ks[i];
  }
  return out;
}

class AesKeys {
  enc: Uint8Array;
  mac: Uint8Array;
  verifier: Uint8Array;

  constructor(enc: Uint8Array, mac: Uint8Array, verifier: Uint8Array) {
    this.enc = enc;
    this.mac = mac;
    this.verifier = verifier;
  }
}

async function aesKeys(password: string, salt: Uint8Array): Promise<AesKeys> {
  const kdf = cryptoFramework.createKdf('PBKDF2|SHA1');
  const spec: cryptoFramework.PBKDF2Spec = {
    algName: 'PBKDF2', password: password, salt: salt, iterations: 1000, keySize: 66
  };
  const all = (await kdf.generateSecret(spec)).data;
  return new AesKeys(all.slice(0, 32), all.slice(32, 64), all.slice(64, 66));
}

async function hmacSha1(key: Uint8Array, data: Uint8Array): Promise<Uint8Array> {
  const mac = cryptoFramework.createMac('SHA1');
  const gen = cryptoFramework.createSymKeyGenerator('HMAC');
  const k = await gen.convertKey({ data: key });
  await mac.init(k);
  await mac.update({ data: data });
  return (await mac.doFinal()).data;
}

function randomBytes(n: number): Uint8Array {
  const r = cryptoFramework.createRandom();
  return r.generateRandomSync(n).data;
}

class ZipEntryOut {
  name: Uint8Array;
  crc: number;
  compSize: number;
  size: number;
  method: number;
  offset: number;
  extra: Uint8Array;
  flags: number;

  constructor(name: Uint8Array, crc: number, compSize: number, size: number, method: number, offset: number,
    extra: Uint8Array, flags: number) {
    this.name = name;
    this.crc = crc;
    this.compSize = compSize;
    this.size = size;
    this.method = method;
    this.offset = offset;
    this.extra = extra;
    this.flags = flags;
  }
}

// ZipCompressionMethod -> ZIP method id
const ZIP_METHOD_IDS: Record<string, number> = {
  'Store': 0, 'Deflate': 8, 'Bzip2': 12, 'Lzma': 14, 'Xz': 95, 'Zstd': 93
};

function zipVersionNeeded(method: number): number {
  switch (method) {
    case 99:
      return 51;
    case 12:
      return 46;
    case 14:
    case 93:
    case 95:
      return 63;
    default:
      return 20;
  }
}

function dosTime(d: Date): number[] {
  const time = (d.getHours() << 11) | (d.getMinutes() << 5) | Math.floor(d.getSeconds() / 2);
  const date = ((d.getFullYear() - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate();
  return [time & 0xFFFF, date & 0xFFFF];
}

async function createZip(sources: ArchiveSource[], method: string, level: number, passphrase: string,
  onProgress: () => void, cancelled: () => boolean, storedNames: string[] = []): Promise<Uint8Array> {
  const methodId = ZIP_METHOD_IDS[method];
  if (methodId === undefined) {
    throw new ArchiveUnavailable(`ZIP ${archiveMethodTitle(method)}`);
  }
  const out = new ByteWriter();
  const entries: ZipEntryOut[] = [];
  const dt = dosTime(new Date());
  const time = dt[0];
  const date = dt[1];
  for (const s of sources) {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    const name = utf8(s.name);
    const crc = crc32(s.data);
    const realMethod = storedNames.indexOf(s.name) >= 0 ? 0 : methodId;
    let flags = 0x0800;
    let body: Uint8Array;
    if (realMethod === 0) {
      body = s.data;
    } else if (realMethod === 8) {
      body = await deflate(s.data, level, -15);
    } else if (realMethod === 14) {
      // LZMA: SDK version (9.20), property size, properties, then the stream with its end marker (flag bit 1)
      const lz = await nativeCodec('lzma1rawEos', s.data, level);
      const w = new ByteWriter();
      w.u8(9);
      w.u8(20);
      w.u16(5);
      w.bytes(lz);
      body = w.result();
      flags |= 2;
    } else {
      body = await nativeCodec(realMethod === 12 ? 'bzip2' : (realMethod === 95 ? 'xz' : 'zstd'), s.data, level);
    }
    let zipMethod = realMethod;
    let extra = new Uint8Array(0);
    let storedCrc = crc;
    if (passphrase.length > 0) {
      // AE-2, AES-256: salt(16) + verifier(2) + data + auth code(10); CRC is 0 (AE-2)
      const salt = randomBytes(16);
      const keys = await aesKeys(passphrase, salt);
      const enc = await aesCtrWinZip(keys.enc, body);
      const auth = (await hmacSha1(keys.mac, enc)).slice(0, 10);
      const w = new ByteWriter();
      w.bytes(salt);
      w.bytes(keys.verifier);
      w.bytes(enc);
      w.bytes(auth);
      body = w.result();
      const ex = new ByteWriter();
      ex.u16(0x9901);
      ex.u16(7);
      ex.u16(2);
      ex.ascii('AE');
      ex.u8(3);
      ex.u16(realMethod);
      extra = ex.result();
      zipMethod = 99;
      flags |= 1;
      storedCrc = 0;
    }
    const offset = out.len;
    out.u32(0x04034B50);
    out.u16(zipVersionNeeded(zipMethod));
    out.u16(flags);
    out.u16(zipMethod);
    out.u16(time);
    out.u16(date);
    out.u32(storedCrc);
    out.u32(body.length);
    out.u32(s.data.length);
    out.u16(name.length);
    out.u16(extra.length);
    out.bytes(name);
    out.bytes(extra);
    out.bytes(body);
    entries.push(new ZipEntryOut(name, storedCrc, body.length, s.data.length, zipMethod, offset, extra, flags));
    onProgress();
  }
  const cdStart = out.len;
  for (const e of entries) {
    out.u32(0x02014B50);
    out.u16(0x0314);
    out.u16(zipVersionNeeded(e.method));
    out.u16(e.flags);
    out.u16(e.method);
    out.u16(time);
    out.u16(date);
    out.u32(e.crc);
    out.u32(e.compSize);
    out.u32(e.size);
    out.u16(e.name.length);
    out.u16(e.extra.length);
    out.u16(0);
    out.u16(0);
    out.u16(0);
    out.u32((0o100644 << 16) >>> 0);
    out.u32(e.offset);
    out.bytes(e.name);
    out.bytes(e.extra);
  }
  const cdSize = out.len - cdStart;
  out.u32(0x06054B50);
  out.u16(0);
  out.u16(0);
  out.u16(entries.length);
  out.u16(entries.length);
  out.u32(cdSize);
  out.u32(cdStart);
  out.u16(0);
  return out.result();
}

// a plain deflated ZIP of the given entries (createZip of the PDF tools: extract images, zip PDF)
export async function zipEntries(sources: ArchiveSource[]): Promise<Uint8Array> {
  return await createZip(sources, 'Deflate', 6, '', () => {
  }, () => false);
}

// ZipOutputStream with some entries STORED (mimetype first, as KPL / OpenDocument-style files want)
export async function zipEntriesStoring(sources: ArchiveSource[], storedNames: string[]): Promise<Uint8Array> {
  return await createZip(sources, 'Deflate', 6, '', () => {
  }, () => false, storedNames);
}

// ZipInputStream: every file entry of a ZIP (path, data)
export async function readZip(b: Uint8Array): Promise<ArchiveSource[]> {
  const out: ArchiveSource[] = [];
  for (const e of readZipEntries(b)) {
    if (!e.isDir) {
      out.push(new ArchiveSource(e.path, await zipEntryData(b, e, '')));
    }
  }
  return out;
}

function archiveMethodTitle(key: string): string {
  return (ZIP_METHODS.find((m: CompressionMethodInfo) => m.key === key) ??
  SEVEN_ZIP_METHODS.find((m: CompressionMethodInfo) => m.key === key))?.title ?? key;
}

class ZipEntryIn {
  path: string = '';
  method: number = 0;
  flags: number = 0;
  crc: number = 0;
  compSize: number = 0;
  size: number = 0;
  localOffset: number = 0;
  aesMethod: number = -1;
  aesStrength: number = 3;
  isDir: boolean = false;
}

function readZipEntries(b: Uint8Array): ZipEntryIn[] {
  // end of central directory
  let eocd = -1;
  for (let i = b.length - 22; i >= Math.max(0, b.length - 22 - 65535); i--) {
    if (u32le(b, i) === 0x06054B50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) {
    throw new Error('Not a ZIP archive');
  }
  const count = u16le(b, eocd + 10);
  let p = u32le(b, eocd + 16);
  const res: ZipEntryIn[] = [];
  for (let i = 0; i < count; i++) {
    if (u32le(b, p) !== 0x02014B50) {
      throw new Error('Archive is corrupted');
    }
    const e = new ZipEntryIn();
    e.flags = u16le(b, p + 8);
    e.method = u16le(b, p + 10);
    e.crc = u32le(b, p + 16);
    e.compSize = u32le(b, p + 20);
    e.size = u32le(b, p + 24);
    const nameLen = u16le(b, p + 28);
    const extraLen = u16le(b, p + 30);
    const commentLen = u16le(b, p + 32);
    e.localOffset = u32le(b, p + 42);
    const nameBytes = b.subarray(p + 46, p + 46 + nameLen);
    e.path = (e.flags & 0x0800) !== 0 ? fromUtf8(nameBytes) : fromUtf8(nameBytes);
    let x = p + 46 + nameLen;
    const xEnd = x + extraLen;
    while (x + 4 <= xEnd) {
      const id = u16le(b, x);
      const sz = u16le(b, x + 2);
      if (id === 0x9901 && sz >= 7) {
        e.aesStrength = b[x + 8];
        e.aesMethod = u16le(b, x + 9);
      }
      x += 4 + sz;
    }
    e.isDir = e.path.endsWith('/');
    res.push(e);
    p = xEnd + commentLen;
  }
  return res;
}

function zipDataOffset(b: Uint8Array, e: ZipEntryIn): number {
  const p = e.localOffset;
  if (u32le(b, p) !== 0x04034B50) {
    throw new Error('Archive is corrupted');
  }
  return p + 30 + u16le(b, p + 26) + u16le(b, p + 28);
}

// traditional PKWARE encryption
class ZipCrypto {
  k0: number = 0x12345678;
  k1: number = 0x23456789;
  k2: number = 0x34567890;

  constructor(password: Uint8Array) {
    for (let i = 0; i < password.length; i++) {
      this.update(password[i]);
    }
  }

  update(c: number): void {
    this.k0 = (CRC_TABLE[(this.k0 ^ c) & 0xFF] ^ (this.k0 >>> 8)) >>> 0;
    this.k1 = (this.k1 + (this.k0 & 0xFF)) >>> 0;
    this.k1 = (Math.imul(this.k1, 134775813) + 1) >>> 0;
    this.k2 = (CRC_TABLE[(this.k2 ^ (this.k1 >>> 24)) & 0xFF] ^ (this.k2 >>> 8)) >>> 0;
  }

  decryptByte(c: number): number {
    const t = (this.k2 | 2) & 0xFFFF;
    const p = (c ^ ((Math.imul(t, t ^ 1) >>> 8) & 0xFF)) & 0xFF;
    this.update(p);
    return p;
  }
}

async function zipEntryData(b: Uint8Array, e: ZipEntryIn, passphrase: string): Promise<Uint8Array> {
  const off = zipDataOffset(b, e);
  let raw = b.subarray(off, off + e.compSize);
  let method = e.method;
  if ((e.flags & 1) !== 0) {
    if (passphrase.length === 0) {
      throw new Error('Password required');
    }
    if (e.method === 99) {
      const saltLen = e.aesStrength === 1 ? 8 : (e.aesStrength === 2 ? 12 : 16);
      if (e.aesStrength !== 3) {
        throw new ArchiveUnavailable(`AES-${e.aesStrength === 1 ? 128 : 192}`);
      }
      const salt = raw.subarray(0, saltLen);
      const keys = await aesKeys(passphrase, salt);
      const ver = raw.subarray(saltLen, saltLen + 2);
      if (ver[0] !== keys.verifier[0] || ver[1] !== keys.verifier[1]) {
        throw new Error('Incorrect passphrase');
      }
      const enc = raw.subarray(saltLen + 2, raw.length - 10);
      raw = await aesCtrWinZip(keys.enc, enc);
      method = e.aesMethod;
    } else {
      const zc = new ZipCrypto(utf8(passphrase));
      const dec = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) {
        dec[i] = zc.decryptByte(raw[i]);
      }
      const check = (e.flags & 8) !== 0 ? ((u16le(b, e.localOffset + 10) >>> 8) & 0xFF) : (e.crc >>> 24);
      if (dec[11] !== check) {
        throw new Error('Incorrect passphrase');
      }
      raw = dec.subarray(12);
    }
  }
  if (method === 0) {
    return raw.slice();
  }
  if (method === 8) {
    return inflate(raw, e.size, -15);
  }
  if (method === 12) {
    return nativeCodec('unbzip2', raw, 0);
  }
  if (method === 95) {
    return nativeCodec('unxz', raw, 0);
  }
  if (method === 93) {
    return nativeCodec('unzstd', raw, 0);
  }
  if (method === 14 && raw.length >= 9) {
    const propsSize = u16le(raw, 2);
    return nativeCoderDecode('lzma1', raw.subarray(4, 4 + propsSize), raw.subarray(4 + propsSize), e.size);
  }
  throw new ArchiveUnavailable(`ZIP compression method ${method}`);
}

// ---------------------------------------------------------------- TAR

function octal(v: number, len: number): string {
  return v.toString(8).padStart(len - 1, '0') + '\0';
}

function tarHeader(name: Uint8Array, size: number, type: string, variant: string, mtime: number): Uint8Array {
  const h = new Uint8Array(512);
  const put = (s: string, off: number): void => {
    for (let i = 0; i < s.length; i++) {
      h[off + i] = s.charCodeAt(i);
    }
  };
  let nameBytes = name;
  let prefix = new Uint8Array(0);
  if (name.length > 100 && variant === 'Ustar') {
    // split at a '/' so that the name fits 100 and the prefix 155
    for (let i = name.length - 1; i > 0; i--) {
      if (name[i] === 0x2F && name.length - i - 1 <= 100 && i <= 155) {
        prefix = name.subarray(0, i);
        nameBytes = name.subarray(i + 1);
        break;
      }
    }
  }
  h.set(nameBytes.subarray(0, 100), 0);
  put(octal(0o644, 8), 100);
  put(octal(0, 8), 108);
  put(octal(0, 8), 116);
  put(octal(size, 12), 124);
  put(octal(mtime, 12), 136);
  put('        ', 148);
  put(type, 156);
  if (variant === 'GnuTar') {
    put('ustar  \0', 257);
  } else if (variant !== 'V7Tar') {
    put('ustar\x0000', 257);
  }
  if (variant !== 'V7Tar') {
    h.set(prefix.subarray(0, 155), 345);
  }
  let sum = 0;
  for (let i = 0; i < 512; i++) {
    sum += h[i];
  }
  put(sum.toString(8).padStart(6, '0') + '\0 ', 148);
  return h;
}

function padTo512(w: ByteWriter, n: number): void {
  const pad = (512 - (n % 512)) % 512;
  w.zeros(pad);
}

function createTar(sources: ArchiveSource[], variant: string, onProgress: () => void,
  cancelled: () => boolean): Uint8Array {
  const w = new ByteWriter();
  const mtime = Math.floor(Date.now() / 1000);
  for (const s of sources) {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    const name = utf8(s.name);
    if (variant === 'PaxTar') {
      // pax extended header with the path, then the ustar header
      const rec = (k: string, v: string): string => {
        const body = ` ${k}=${v}\n`;
        let len = body.length + 1;
        while (`${len}${body}`.length !== len) {
          len = `${len}${body}`.length;
        }
        return `${len}${body}`;
      };
      const pax = utf8(rec('path', s.name));
      w.bytes(tarHeader(utf8(`PaxHeader/${s.name}`.substring(0, 100)), pax.length, 'x', 'Ustar', mtime));
      w.bytes(pax);
      padTo512(w, pax.length);
    } else if (variant === 'GnuTar' && name.length > 100) {
      const ln = new Uint8Array(name.length + 1);
      ln.set(name);
      w.bytes(tarHeader(utf8('././@LongLink'), ln.length, 'L', 'GnuTar', 0));
      w.bytes(ln);
      padTo512(w, ln.length);
    }
    w.bytes(tarHeader(name, s.data.length, '0', variant === 'PaxTar' ? 'Ustar' : variant, mtime));
    w.bytes(s.data);
    padTo512(w, s.data.length);
    onProgress();
  }
  w.zeros(1024);
  return w.result();
}

class TarItem {
  path: string;
  isDir: boolean;
  data: Uint8Array;

  constructor(path: string, isDir: boolean, data: Uint8Array) {
    this.path = path;
    this.isDir = isDir;
    this.data = data;
  }
}

function parseOctal(b: Uint8Array, off: number, len: number): number {
  // GNU base-256 for big values
  if ((b[off] & 0x80) !== 0) {
    let v = 0;
    for (let i = 1; i < len; i++) {
      v = v * 256 + b[off + i];
    }
    return v;
  }
  const s = latin1(b.subarray(off, off + len)).replace(/[\0 ]+/g, ' ').trim();
  return s.length > 0 ? parseInt(s, 8) : 0;
}

function isTar(b: Uint8Array): boolean {
  if (b.length < 512) {
    return false;
  }
  if (startsWith(b, [0x75, 0x73, 0x74, 0x61, 0x72], 257)) {
    return true;
  }
  // v7: valid checksum
  let sum = 0;
  for (let i = 0; i < 512; i++) {
    sum += (i >= 148 && i < 156) ? 32 : b[i];
  }
  return sum === parseOctal(b, 148, 8) && b[0] !== 0;
}

function readTar(b: Uint8Array): TarItem[] {
  const res: TarItem[] = [];
  let p = 0;
  let longName = '';
  let paxPath = '';
  while (p + 512 <= b.length) {
    const h = b.subarray(p, p + 512);
    if (h.every((x: number) => x === 0)) {
      break;
    }
    const size = parseOctal(h, 124, 12);
    const type = String.fromCharCode(h[156] || 0x30);
    const dataStart = p + 512;
    const data = b.subarray(dataStart, dataStart + size);
    p = dataStart + Math.ceil(size / 512) * 512;
    if (type === 'L') {
      longName = cString(data, 0, data.length);
      continue;
    }
    if (type === 'x') {
      const txt = fromUtf8(data);
      for (const line of txt.split('\n')) {
        const sp = line.indexOf(' ');
        const eq = line.indexOf('=');
        if (sp > 0 && eq > sp && line.substring(sp + 1, eq) === 'path') {
          paxPath = line.substring(eq + 1);
        }
      }
      continue;
    }
    if (type === 'g' || type === 'K') {
      continue;
    }
    let name = cString(h, 0, 100);
    const ustar = startsWith(h, [0x75, 0x73, 0x74, 0x61, 0x72, 0x00], 257);
    if (ustar) {
      const prefix = cString(h, 345, 155);
      if (prefix.length > 0) {
        name = `${prefix}/${name}`;
      }
    }
    if (longName.length > 0) {
      name = longName;
    }
    if (paxPath.length > 0) {
      name = paxPath;
    }
    longName = '';
    paxPath = '';
    const isDir = type === '5' || name.endsWith('/');
    if (type === '0' || type === '\0' || type === '7' || isDir) {
      res.push(new TarItem(name, isDir, data));
    }
  }
  return res;
}

// ---------------------------------------------------------------- CPIO

function hex8(v: number): string {
  return v.toString(16).toUpperCase().padStart(8, '0');
}

function oct6(v: number): string {
  return v.toString(8).padStart(6, '0');
}

function oct11(v: number): string {
  return v.toString(8).padStart(11, '0');
}

function createCpio(sources: ArchiveSource[], variant: string, onProgress: () => void,
  cancelled: () => boolean): Uint8Array {
  const w = new ByteWriter();
  const mtime = Math.floor(Date.now() / 1000);
  const write = (name: string, data: Uint8Array, mode: number, ino: number): void => {
    const nb = utf8(name);
    const nameSize = nb.length + 1;
    if (variant === 'Cpio') {
      w.ascii('070701');
      for (const v of [ino, mode, 0, 0, 1, mtime, data.length, 0, 0, 0, 0, nameSize, 0]) {
        w.ascii(hex8(v));
      }
      w.bytes(nb);
      w.u8(0);
      w.zeros((4 - ((110 + nameSize) % 4)) % 4);
      w.bytes(data);
      w.zeros((4 - (data.length % 4)) % 4);
    } else if (variant === 'CpioOdc') {
      w.ascii('070707');
      w.ascii(oct6(0));
      w.ascii(oct6(ino));
      w.ascii(oct6(mode));
      w.ascii(oct6(0));
      w.ascii(oct6(0));
      w.ascii(oct6(1));
      w.ascii(oct6(0));
      w.ascii(oct11(mtime));
      w.ascii(oct6(nameSize));
      w.ascii(oct11(data.length));
      w.bytes(nb);
      w.u8(0);
      w.bytes(data);
    } else {
      // binary (little endian) / PWB: 13 shorts, 32-bit values as two shorts (high first)
      w.u16(0o070707);
      w.u16(0);
      w.u16(ino & 0xFFFF);
      w.u16(mode & 0xFFFF);
      w.u16(0);
      w.u16(0);
      w.u16(1);
      w.u16(0);
      w.u16((mtime >>> 16) & 0xFFFF);
      w.u16(mtime & 0xFFFF);
      w.u16(nameSize);
      w.u16((data.length >>> 16) & 0xFFFF);
      w.u16(data.length & 0xFFFF);
      w.bytes(nb);
      w.u8(0);
      if (nameSize % 2 === 1) {
        w.u8(0);
      }
      w.bytes(data);
      if (data.length % 2 === 1) {
        w.u8(0);
      }
    }
  };
  let ino = 1;
  for (const s of sources) {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    write(s.name, s.data, 0o100644, ino++);
    onProgress();
  }
  write('TRAILER!!!', new Uint8Array(0), 0, 0);
  // cpio(1) pads the archive to 512 bytes
  w.zeros((512 - (w.len % 512)) % 512);
  return w.result();
}

function isCpio(b: Uint8Array): boolean {
  const s = latin1(b.subarray(0, 6));
  return s === '070701' || s === '070702' || s === '070707' || u16le(b, 0) === 0o070707 ||
    ((b[0] << 8) | b[1]) === 0o070707;
}

function readCpio(b: Uint8Array): TarItem[] {
  const res: TarItem[] = [];
  let p = 0;
  while (p + 26 <= b.length) {
    const magic = latin1(b.subarray(p, p + 6));
    let name = '';
    let size = 0;
    let mode = 0;
    let dataStart = 0;
    if (magic === '070701' || magic === '070702') {
      const field = (i: number): number => parseInt(latin1(b.subarray(p + 6 + i * 8, p + 14 + i * 8)), 16);
      mode = field(1);
      size = field(6);
      const nameSize = field(11);
      name = cString(b, p + 110, nameSize);
      const nameEnd = p + 110 + nameSize;
      dataStart = nameEnd + (4 - ((110 + nameSize) % 4)) % 4;
      p = dataStart + size + (4 - (size % 4)) % 4;
    } else if (magic === '070707') {
      mode = parseInt(latin1(b.subarray(p + 18, p + 24)), 8);
      const nameSize = parseInt(latin1(b.subarray(p + 59, p + 65)), 8);
      size = parseInt(latin1(b.subarray(p + 65, p + 76)), 8);
      name = cString(b, p + 76, nameSize);
      dataStart = p + 76 + nameSize;
      p = dataStart + size;
    } else {
      const le = u16le(b, p) === 0o070707;
      const be = ((b[p] << 8) | b[p + 1]) === 0o070707;
      if (!le && !be) {
        break;
      }
      const s16 = (i: number): number => le ? u16le(b, p + i * 2) : ((b[p + i * 2] << 8) | b[p + i * 2 + 1]);
      mode = s16(3);
      const nameSize = s16(10);
      size = s16(11) * 65536 + s16(12);
      name = cString(b, p + 26, nameSize);
      dataStart = p + 26 + nameSize + (nameSize % 2);
      p = dataStart + size + (size % 2);
    }
    if (name === 'TRAILER!!!') {
      break;
    }
    const isDir = (mode & 0o170000) === 0o040000;
    const isFile = (mode & 0o170000) === 0o100000 || mode === 0;
    if (isDir || isFile) {
      res.push(new TarItem(name, isDir, b.subarray(dataStart, dataStart + size)));
    }
  }
  return res;
}

// ---------------------------------------------------------------- AR

function createAr(sources: ArchiveSource[], variant: string, onProgress: () => void,
  cancelled: () => boolean): Uint8Array {
  const w = new ByteWriter();
  w.ascii('!<arch>\n');
  const mtime = Math.floor(Date.now() / 1000);
  const header = (name: string, size: number): void => {
    const nb = utf8(name);
    const field = (s: string, len: number): void => {
      const b = utf8(s);
      w.bytes(b.subarray(0, len));
      for (let i = b.length; i < len; i++) {
        w.u8(0x20);
      }
    };
    void nb;
    field(name, 16);
    field(`${mtime}`, 12);
    field('0', 6);
    field('0', 6);
    field('100644', 8);
    field(`${size}`, 10);
    w.ascii('`\n');
  };
  // GNU: long names go into the "//" table
  let table = '';
  const tableOffsets: number[] = [];
  if (variant === 'ArGnu') {
    for (const s of sources) {
      const n = s.name.substring(s.name.lastIndexOf('/') + 1);
      if (utf8(n).length > 15) {
        tableOffsets.push(utf8(table).length);
        table += `${n}/\n`;
      } else {
        tableOffsets.push(-1);
      }
    }
    if (table.length > 0) {
      const tb = utf8(table);
      header('//', tb.length);
      w.bytes(tb);
      if (tb.length % 2 === 1) {
        w.u8(0x0A);
      }
    }
  }
  sources.forEach((s: ArchiveSource, i: number) => {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    const n = s.name.substring(s.name.lastIndexOf('/') + 1);
    const nb = utf8(n);
    if (variant === 'ArBsd') {
      if (nb.length > 16 || n.indexOf(' ') >= 0) {
        header(`#1/${nb.length}`, s.data.length + nb.length);
        w.bytes(nb);
      } else {
        header(n, s.data.length);
      }
    } else {
      header(tableOffsets[i] >= 0 ? `/${tableOffsets[i]}` : `${n}/`, s.data.length);
    }
    w.bytes(s.data);
    if (w.len % 2 === 1) {
      w.u8(0x0A);
    }
    onProgress();
  });
  return w.result();
}

function readAr(b: Uint8Array): TarItem[] {
  const res: TarItem[] = [];
  let p = 8;
  let gnuTable = new Uint8Array(0);
  while (p + 60 <= b.length) {
    const rawName = latin1(b.subarray(p, p + 16)).trimEnd();
    const size = parseInt(latin1(b.subarray(p + 48, p + 58)).trim(), 10) || 0;
    let dataStart = p + 60;
    let len = size;
    let name = rawName;
    p = dataStart + size + (size % 2);
    if (rawName === '//') {
      gnuTable = b.subarray(dataStart, dataStart + size);
      continue;
    }
    if (rawName === '/' || rawName === '__.SYMDEF' || rawName === '__.SYMDEF SORTED') {
      continue;
    }
    if (rawName.startsWith('#1/')) {
      const nl = parseInt(rawName.substring(3), 10);
      name = fromUtf8(b.subarray(dataStart, dataStart + nl));
      dataStart += nl;
      len -= nl;
    } else if (rawName.startsWith('/') && /^\/\d+$/.test(rawName)) {
      const off = parseInt(rawName.substring(1), 10);
      let end = off;
      while (end < gnuTable.length && gnuTable[end] !== 0x2F && gnuTable[end] !== 0x0A) {
        end++;
      }
      name = fromUtf8(gnuTable.subarray(off, end));
    } else if (name.endsWith('/')) {
      name = name.substring(0, name.length - 1);
    }
    res.push(new TarItem(name, false, b.subarray(dataStart, dataStart + len)));
  }
  return res;
}

// ---------------------------------------------------------------- create

// the native codec of each single-stream format (src/main/cpp)
const STREAM_OPS: Record<string, string> = {
  'TarBzip2': 'bzip2', 'TarXz': 'xz', 'TarZstd': 'zstd', 'TarLz4': 'lz4', 'TarLzip': 'lzip', 'TarLzma': 'lzma',
  'TarBrotli': 'brotli', 'Bzip2': 'bzip2', 'Xz': 'xz', 'Zstd': 'zstd', 'Lz4': 'lz4', 'Lzip': 'lzip', 'Lzma': 'lzma',
  'Brotli': 'brotli'
};

// formats without a level option use the writer's default (6, BZIP2 9 = 900k blocks)
function streamLevel(format: string, level: number): number {
  if (supportsCompressionLevel(format, 'Store', 'Copy')) {
    return level;
  }
  return format === 'Bzip2' || format === 'TarBzip2' ? 9 : 6;
}

export async function createArchive(sources: ArchiveSource[], format: string, zipMethod: string,
  sevenZipMethod: string, level: number, passphrase: string, onProgress: () => void,
  cancelled: () => boolean): Promise<Uint8Array> {
  const f = archiveFormat(format);
  if (sources.length === 0) {
    throw new Error('No files selected');
  }
  if (!f.supportsMultipleFiles && sources.length !== 1) {
    throw new Error(`${f.title} supports exactly one file`);
  }
  switch (format) {
    case 'Zip':
      return createZip(sources, zipMethod, level, passphrase, onProgress, cancelled);
    case 'Tar':
    case 'PaxTar':
    case 'GnuTar':
    case 'Ustar':
    case 'V7Tar':
      // libarchive's default "tar" writer is the restricted pax format (= ustar for plain names)
      return createTar(sources, format === 'Tar' ? 'Ustar' : format, onProgress, cancelled);
    case 'TarGzip':
      return gzip(createTar(sources, 'Ustar', onProgress, cancelled), level);
    case 'TarCompress':
      return lzwCompress(createTar(sources, 'Ustar', onProgress, cancelled));
    case 'TarBzip2':
    case 'TarXz':
    case 'TarZstd':
    case 'TarLz4':
    case 'TarLzip':
    case 'TarLzma':
    case 'TarBrotli':
      return nativeCodec(STREAM_OPS[format], createTar(sources, 'Ustar', onProgress, cancelled),
        streamLevel(format, level));
    case 'Bzip2':
    case 'Xz':
    case 'Zstd':
    case 'Lz4':
    case 'Lzip':
    case 'Lzma':
    case 'Brotli': {
      const out = await nativeCodec(STREAM_OPS[format], sources[0].data, streamLevel(format, level));
      onProgress();
      return out;
    }
    case 'Iso':
      return createIso(sources, onProgress, cancelled);
    case 'Cpio':
    case 'CpioOdc':
    case 'CpioBinary':
    case 'CpioPwb':
      return createCpio(sources, format, onProgress, cancelled);
    case 'ArBsd':
    case 'ArGnu':
      return createAr(sources, format, onProgress, cancelled);
    case 'Gzip': {
      const out = await gzip(sources[0].data, level);
      onProgress();
      return out;
    }
    case 'Compress': {
      const out = lzwCompress(sources[0].data);
      onProgress();
      return out;
    }
    case 'SevenZip':
      return createSevenZip(sources, sevenZipMethod, level, passphrase, onProgress, cancelled);
    default:
      throw new ArchiveUnavailable(f.title);
  }
}

// ---------------------------------------------------------------- read

const RAW_EXT = ['.gz', '.bz2', '.xz', '.zst', '.zstd', '.z', '.lz4', '.lz', '.lzip', '.lzma', '.br'];
const COMPRESSED_TAR_EXT = ['.tar.gz', '.tar.bz2', '.tar.xz', '.tar.zst', '.tar.zstd', '.tar.z', '.tar.lz4',
  '.tar.lz', '.tar.lzip', '.tar.lzma', '.tar.br', '.warc.gz', '.tgz', '.tbz', '.tbz2', '.txz', '.tzst', '.taz',
  '.tlz', '.tbr'];

export const SUPPORTED_ARCHIVE_EXTENSIONS: string[] = [
  '.tar.gz', '.tar.bz2', '.tar.xz', '.tar.zst', '.tar.zstd', '.tar.z',
  '.tar.lz4', '.tar.lz', '.tar.lzip', '.tar.lzma', '.tar.br', '.warc.gz',
  '.tgz', '.tbz', '.tbz2', '.txz', '.tzst', '.taz', '.tlz', '.tbr',
  '.zip', '.zipx', '.7z', '.rar', '.cbr', '.cbz', '.cb7', '.cbt',
  '.apk', '.apks', '.xapk', '.aab', '.jar', '.aar', '.ipa', '.epub',
  '.whl', '.egg', '.nupkg', '.vsix',
  '.tar', '.gz', '.bz2', '.xz', '.zst', '.zstd', '.z', '.lz4', '.lz',
  '.lzip', '.lzma', '.br', '.uu', '.uue',
  '.cab', '.iso', '.lha', '.lzh', '.xar', '.ar', '.a', '.deb', '.udeb',
  '.cpio', '.rpm', '.warc', '.mtree'
];

export function hasSupportedArchiveExtension(name: string): boolean {
  const l = name.toLowerCase();
  return SUPPORTED_ARCHIVE_EXTENSIONS.some((e: string) => l.endsWith(e));
}

function shouldForceRaw(name: string): boolean {
  const l = name.toLowerCase();
  return !COMPRESSED_TAR_EXT.some((e: string) => l.endsWith(e)) && RAW_EXT.some((e: string) => l.endsWith(e));
}

// archiveName(): the name without the archive extension
export function archiveBaseName(name: string): string {
  const l = name.toLowerCase();
  const ext = SUPPORTED_ARCHIVE_EXTENSIONS.find((e: string) => l.endsWith(e));
  let base = ext !== undefined ? name.substring(0, name.length - ext.length) :
    (name.lastIndexOf('.') > 0 ? name.substring(0, name.lastIndexOf('.')) : name);
  if (base.trim().length === 0) {
    base = 'Archive';
  }
  const segs = safeSegments(base);
  return segs !== undefined && segs.length > 0 ? segs[segs.length - 1] : 'Archive';
}

// ArchivePath.safeSegments: no absolute paths, no "..", no empty segments
export function safeSegments(path: string): string[] | undefined {
  const parts = path.replace(/\\/g, '/').split('/').filter((s: string) => s.length > 0 && s !== '.');
  if (parts.length === 0 || parts.some((s: string) => s === '..' || s.indexOf('\0') >= 0)) {
    return undefined;
  }
  return parts;
}

class Decoded {
  kind: string; // zip | items | 7z
  items: TarItem[];
  zip: ZipEntryIn[];
  sevenZip: SevenZipEntry[] = [];

  constructor(kind: string, items: TarItem[], zip: ZipEntryIn[]) {
    this.kind = kind;
    this.items = items;
    this.zip = zip;
  }
}

function unavailableFor(b: Uint8Array): string {
  if (startsWith(b, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    return '7Z';
  }
  if (startsWith(b, [0x52, 0x61, 0x72, 0x21])) {
    return 'RAR';
  }
  if (startsWith(b, [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) {
    return 'XZ';
  }
  if (startsWith(b, [0x28, 0xB5, 0x2F, 0xFD])) {
    return 'ZSTD';
  }
  if (startsWith(b, [0x42, 0x5A, 0x68])) {
    return 'BZIP2';
  }
  if (startsWith(b, [0x04, 0x22, 0x4D, 0x18])) {
    return 'LZ4';
  }
  if (startsWith(b, [0x4C, 0x5A, 0x49, 0x50])) {
    return 'LZIP';
  }
  if (startsWith(b, [0x4D, 0x53, 0x43, 0x46])) {
    return 'CAB';
  }
  if (startsWith(b, [0x78, 0x61, 0x72, 0x21])) {
    return 'XAR';
  }
  if (b.length > 0x8006 && startsWith(b, [0x43, 0x44, 0x30, 0x30, 0x31], 0x8001)) {
    return 'ISO';
  }
  return '';
}

// the single-stream compressors read through the native codecs ('' = not one of them)
function streamDecoderFor(b: Uint8Array, name: string): string {
  if (startsWith(b, [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) {
    return 'unxz';
  }
  if (startsWith(b, [0x28, 0xB5, 0x2F, 0xFD])) {
    return 'unzstd';
  }
  if (startsWith(b, [0x42, 0x5A, 0x68]) && b.length > 3 && b[3] >= 0x31 && b[3] <= 0x39) {
    return 'unbzip2';
  }
  if (startsWith(b, [0x04, 0x22, 0x4D, 0x18])) {
    return 'unlz4';
  }
  if (startsWith(b, [0x4C, 0x5A, 0x49, 0x50])) {
    return 'unlzip';
  }
  const l = name.toLowerCase();
  if (isLzmaAlone(b)) {
    return 'unlzma';
  }
  if (l.endsWith('.br') || l.endsWith('.tbr')) {
    return 'unbrotli';
  }
  return '';
}

// libarchive's lzma_alone bidder: properties < 225, a 2^n or 2^n + 2^(n-1) dictionary, a sane size
function isLzmaAlone(b: Uint8Array): boolean {
  if (b.length < 14 || b[0] >= 225) {
    return false;
  }
  const dict = u32le(b, 1);
  let ok = false;
  for (let n = 12; n <= 30 && !ok; n++) {
    ok = dict === 2 ** n || dict === 2 ** n + 2 ** (n - 1);
  }
  if (!ok) {
    return false;
  }
  const hi = u32le(b, 9);
  return hi === 0xFFFFFFFF ? u32le(b, 5) === 0xFFFFFFFF : hi < 0x40;
}

async function decode(b: Uint8Array, name: string, passphrase: string = ''): Promise<Decoded> {
  if (startsWith(b, [0x50, 0x4B, 0x03, 0x04]) || startsWith(b, [0x50, 0x4B, 0x05, 0x06])) {
    return new Decoded('zip', [], readZipEntries(b));
  }
  const raw = shouldForceRaw(name);
  if (startsWith(b, [0x1F, 0x8B])) {
    const inner = await gunzip(b);
    if (!raw && isTar(inner)) {
      return new Decoded('items', readTar(inner), []);
    }
    return new Decoded('items', [new TarItem(archiveBaseName(name), false, inner)], []);
  }
  if (startsWith(b, [0x1F, 0x9D])) {
    const inner = lzwDecompress(b);
    if (!raw && isTar(inner)) {
      return new Decoded('items', readTar(inner), []);
    }
    return new Decoded('items', [new TarItem(archiveBaseName(name), false, inner)], []);
  }
  const streamOp = streamDecoderFor(b, name);
  if (streamOp.length > 0) {
    const inner = await nativeCodec(streamOp, b, 0);
    if (!raw && isTar(inner)) {
      return new Decoded('items', readTar(inner), []);
    }
    return new Decoded('items', [new TarItem(archiveBaseName(name), false, inner)], []);
  }
  if (startsWith(b, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    const d = new Decoded('7z', [], []);
    d.sevenZip = await readSevenZip(b, passphrase, false);
    return d;
  }
  if (startsWith(b, RAR_SIGNATURE)) {
    const d = new Decoded('rar', [], []);
    d.sevenZip = await readRar(b, passphrase, false);
    return d;
  }
  if (b.length > 0x8006 && startsWith(b, [0x43, 0x44, 0x30, 0x30, 0x31], 0x8001)) {
    return new Decoded('items', readIso(b).map((i: IsoItem) => new TarItem(i.path, i.isDir, i.data)), []);
  }
  if (startsWith(b, [0x21, 0x3C, 0x61, 0x72, 0x63, 0x68, 0x3E, 0x0A])) {
    return new Decoded('items', readAr(b), []);
  }
  if (isCpio(b)) {
    return new Decoded('items', readCpio(b), []);
  }
  if (isTar(b)) {
    return new Decoded('items', readTar(b), []);
  }
  const what = unavailableFor(b);
  if (what.length > 0) {
    throw new ArchiveUnavailable(what);
  }
  throw new Error('Unrecognized archive format');
}

// RarEngine.encryptionStatus (junrar): PasswordRequired for encrypted headers or any encrypted file; other read
// failures propagate like junrar's exceptions
async function rarEncryption(b: Uint8Array): Promise<string> {
  const r = await rarRead(b, '', RAR_MODE_LIST);
  if (r.status === RAR_NEED_PASSWORD || r.passwordProtected) {
    return ENC_PASSWORD;
  }
  if (r.status !== RAR_OK) {
    throw new Error('Archive is corrupted');
  }
  return ENC_NONE;
}

// ArchiveEngine.encryptionStatus
export async function encryptionStatus(b: Uint8Array, name: string): Promise<string> {
  if (startsWith(b, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    return sevenZipEncryption(b);
  }
  if (startsWith(b, [0x52, 0x61, 0x72, 0x21])) {
    return rarEncryption(b);
  }
  const d = await decode(b, name);
  if (d.kind !== 'zip') {
    return ENC_NONE;
  }
  const enc = d.zip.filter((e: ZipEntryIn) => (e.flags & 1) !== 0);
  if (enc.length === 0) {
    return ENC_NONE;
  }
  // strong encryption (bit 6) / AES-128/192: not readable here
  if (enc.some((e: ZipEntryIn) => (e.flags & 0x40) !== 0)) {
    return ENC_UNSUPPORTED;
  }
  return ENC_PASSWORD;
}

export async function verifyPassphrase(b: Uint8Array, name: string, passphrase: string): Promise<boolean> {
  if (startsWith(b, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    try {
      // the first encrypted entry decodes (and its CRC matches) only with the right passphrase
      await readSevenZip(b, passphrase, true, 1);
      return true;
    } catch (err) {
      return false;
    }
  }
  if (startsWith(b, RAR_SIGNATURE)) {
    // ArchiveEngine.verifyPassphrase: extraction up to the first encrypted file succeeds (CRC / check value)
    const r = await rarRead(b, passphrase, RAR_MODE_VERIFY);
    return r.status === RAR_OK;
  }
  const d = await decode(b, name);
  if (d.kind !== 'zip') {
    return false;
  }
  const e = d.zip.find((x: ZipEntryIn) => (x.flags & 1) !== 0 && !x.isDir);
  if (e === undefined) {
    return false;
  }
  try {
    await zipEntryData(b, e, passphrase);
    return true;
  } catch (err) {
    return false;
  }
}

function normalizedEntries(d: Decoded, name: string): ArchiveEntryInfo[] {
  const forceRaw = shouldForceRaw(name);
  const res: ArchiveEntryInfo[] = [];
  const seen = new Set<string>();
  const add = (path: string, size: number, isDir: boolean): void => {
    const p = forceRaw && !isDir ? archiveBaseName(name) : path;
    const segs = safeSegments(p);
    if (segs === undefined) {
      return;
    }
    const e = new ArchiveEntryInfo();
    e.path = segs.join('/');
    e.size = size;
    e.isDirectory = isDir;
    if (!seen.has(e.path)) {
      seen.add(e.path);
      res.push(e);
    }
  };
  if (d.kind === 'zip') {
    d.zip.forEach((e: ZipEntryIn) => add(e.path, e.size, e.isDir));
  } else if (d.kind === '7z' || d.kind === 'rar') {
    d.sevenZip.forEach((e: SevenZipEntry) => add(e.path, e.size, e.isDir));
  } else {
    d.items.forEach((i: TarItem) => add(i.path, i.data.length, i.isDir));
  }
  return res;
}

export async function listEntries(b: Uint8Array, name: string, passphrase: string = ''):
  Promise<ArchiveEntryInfo[]> {
  return normalizedEntries(await decode(b, name, passphrase), name);
}

export class ExtractOptions {
  createSubfolder: boolean = true;
  preserveDirectoryStructure: boolean = true;
  skipHiddenFiles: boolean = false;
  selectedEntries: string[] | undefined = undefined;
}

// ArchiveEngine.extract + the selection / hidden / flattening rules of extractEntries
export async function extractArchive(b: Uint8Array, name: string, passphrase: string, options: ExtractOptions,
  onEntry: (segments: string[], isDir: boolean, data: Uint8Array) => void, cancelled: () => boolean):
  Promise<number> {
  const isRar = startsWith(b, RAR_SIGNATURE);
  const d = isRar ? new Decoded('rar', [], []) : await decode(b, name, passphrase);
  if (d.kind === '7z') {
    d.sevenZip = await readSevenZip(b, passphrase, true);
  } else if (isRar) {
    d.sevenZip = await readRar(b, passphrase, true);
  }
  const forceRaw = shouldForceRaw(name);
  let count = 0;
  const handle = (path: string, isDir: boolean, data: () => Promise<Uint8Array>): Promise<void> => {
    return (async () => {
      if (cancelled()) {
        throw new Error('cancelled');
      }
      const entryPath = forceRaw && !isDir ? archiveBaseName(name) : path;
      const segments = safeSegments(entryPath);
      if (segments === undefined) {
        throw new Error(`Unsafe archive entry path: ${entryPath}`);
      }
      if (options.skipHiddenFiles && segments.some((s: string) => s.startsWith('.'))) {
        return;
      }
      const normalized = segments.join('/');
      if (options.selectedEntries !== undefined) {
        const sel = options.selectedEntries;
        const selected = isDir ? sel.some((s: string) => s.startsWith(`${normalized}/`)) :
          sel.indexOf(normalized) >= 0;
        if (!selected) {
          return;
        }
      }
      const out = options.preserveDirectoryStructure ? segments : [segments[segments.length - 1]];
      onEntry(out, isDir, isDir ? new Uint8Array(0) : await data());
      count++;
    })();
  };
  if (d.kind === 'zip') {
    for (const e of d.zip) {
      await handle(e.path, e.isDir, () => zipEntryData(b, e, passphrase));
    }
  } else if (d.kind === '7z' || d.kind === 'rar') {
    for (const e of d.sevenZip) {
      await handle(e.path, e.isDir, async () => e.data);
    }
  } else {
    for (const i of d.items) {
      await handle(i.path, i.isDir, async () => i.data.slice());
    }
  }
  return count;
}
