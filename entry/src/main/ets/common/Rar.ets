// RarEngine (junrar in the source): RAR 1.5 - 4.x and RAR 5 archives, read by the native reader (src/main/cpp/rar.cpp)
// in the TaskPool.
import { taskpool, util } from '@kit.ArkTS';
import native from 'libitbnative.so';
import { SevenZipEntry } from './SevenZip';

export const RAR_OK = 0;
export const RAR_NEED_PASSWORD = 1;
export const RAR_BAD_PASSWORD = 2;
export const RAR_CORRUPT = 3;
export const RAR_UNSUPPORTED = 4;

export const RAR_MODE_LIST = 0;
export const RAR_MODE_EXTRACT = 1;
export const RAR_MODE_VERIFY = 2;

@Concurrent
function rarTask(data: ArrayBuffer, password: string, mode: number): ArrayBuffer | undefined {
  return native.rarRead(data, password, mode);
}

export class RarResult {
  status: number = RAR_CORRUPT;
  passwordProtected: boolean = false;
  headersEncrypted: boolean = false;
  entries: SevenZipEntry[] = [];
}

export class RarError extends Error {
  status: number;

  constructor(status: number) {
    super(status === RAR_NEED_PASSWORD || status === RAR_BAD_PASSWORD ? 'Wrong password' :
      status === RAR_UNSUPPORTED ? 'Unsupported RAR archive' : 'Archive is corrupted');
    this.status = status;
  }
}

function u32(b: Uint8Array, o: number): number {
  return (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16)) + b[o + 3] * 0x1000000;
}

export async function rarRead(b: Uint8Array, passphrase: string, mode: number): Promise<RarResult> {
  const buf = b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
  const r = await taskpool.execute(rarTask, buf, passphrase, mode) as ArrayBuffer | undefined;
  const res = new RarResult();
  if (r === undefined || r === null || r.byteLength < 12) {
    return res;
  }
  const u = new Uint8Array(r);
  res.status = u32(u, 0);
  const flags = u32(u, 4);
  res.passwordProtected = (flags & 1) !== 0;
  res.headersEncrypted = (flags & 2) !== 0;
  const count = u32(u, 8);
  const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  let o = 12;
  for (let i = 0; i < count && o + 20 <= u.length; i++) {
    const isDir = u[o] !== 0;
    const size = u32(u, o + 4) + u32(u, o + 8) * 0x100000000;
    const nameLen = u32(u, o + 12);
    o += 16;
    const name = decoder.decodeToString(u.subarray(o, o + nameLen), { stream: false });
    o += nameLen;
    const dataLen = u32(u, o);
    o += 4;
    const data = u.slice(o, o + dataLen);
    o += dataLen;
    const e = new SevenZipEntry();
    e.path = name;
    e.size = size;
    e.isDir = isDir;
    e.data = data;
    res.entries.push(e);
  }
  return res;
}

// listing / extraction: throws on anything but success
export async function readRar(b: Uint8Array, passphrase: string, withData: boolean): Promise<SevenZipEntry[]> {
  const r = await rarRead(b, passphrase, withData ? RAR_MODE_EXTRACT : RAR_MODE_LIST);
  if (r.status !== RAR_OK) {
    throw new RarError(r.status);
  }
  return r.entries;
}
