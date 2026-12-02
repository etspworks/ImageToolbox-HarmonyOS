// The archive codecs HarmonyOS doesn't ship (src/main/cpp: lzma.cpp, lz4.cpp, bzip2.cpp, zstd.cpp, brotli.cpp,
// ppmd.cpp) run in the TaskPool so a large archive doesn't block the UI.
import { taskpool } from '@kit.ArkTS';
import native from 'libitbnative.so';

@Concurrent
export function codecTask(op: string, data: ArrayBuffer, level: number): ArrayBuffer | undefined {
  return native.archiveCodec(op, data, level);
}

@Concurrent
export function coderDecodeTask(method: string, props: ArrayBuffer, data: ArrayBuffer,
  outSize: number): ArrayBuffer | undefined {
  return native.coderDecode(method, props, data, outSize);
}

@Concurrent
export function archiveKeyTask(kind: string, pw: ArrayBuffer, salt: ArrayBuffer, param: number):
  ArrayBuffer | undefined {
  return native.archiveKey(kind, pw, salt, param);
}

// the password as UTF-16LE bytes (7z and RAR keys)
export function utf16le(s: string): Uint8Array {
  const b = new Uint8Array(s.length * 2);
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    b[2 * i] = c & 0xFF;
    b[2 * i + 1] = (c >>> 8) & 0xFF;
  }
  return b;
}

export async function archiveKey(kind: string, password: string, salt: Uint8Array, param: number):
  Promise<Uint8Array> {
  const r = await taskpool.execute(archiveKeyTask, kind, toBuffer(utf16le(password)), toBuffer(salt),
    param) as ArrayBuffer | undefined;
  if (r === undefined || r === null) {
    throw new Error('Archive is corrupted');
  }
  return new Uint8Array(r);
}

function toBuffer(u: Uint8Array): ArrayBuffer {
  return u.buffer.slice(u.byteOffset, u.byteOffset + u.byteLength) as ArrayBuffer;
}

// op: xz / lzma / lzip / lz4 / bzip2 / zstd / brotli / lzma1raw / lzma1rawEos / lzma2raw (compress) and
// unxz / unlzma / unlzip / unlz4 / unbzip2 / unzstd / unbrotli (decompress)
export async function nativeCodec(op: string, data: Uint8Array, level: number): Promise<Uint8Array> {
  const r = await taskpool.execute(codecTask, op, toBuffer(data), level) as ArrayBuffer | undefined;
  if (r === undefined || r === null) {
    throw new Error('Archive is corrupted');
  }
  return new Uint8Array(r);
}

// a 7z / zip coder: method lzma1 / lzma2 / bzip2 / ppmd
export async function nativeCoderDecode(method: string, props: Uint8Array, data: Uint8Array,
  outSize: number): Promise<Uint8Array> {
  const r = await taskpool.execute(coderDecodeTask, method, toBuffer(props), toBuffer(data),
    outSize) as ArrayBuffer | undefined;
  if (r === undefined || r === null) {
    throw new Error('Archive is corrupted');
  }
  return new Uint8Array(r);
}
