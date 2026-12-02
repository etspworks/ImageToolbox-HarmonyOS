// HashingType: the digests shared by the Checksum tool, the Checksum as filename setting and the filename hashing.
// cryptoFramework covers MD5, SHA-1/224/256/384/512 and SM3; the rest come from the native digests (cpp/digests.cpp).
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import native from 'libitbnative.so';

export class Algo {
  title: string;
  md: string;

  constructor(title: string, md: string) {
    this.title = title;
    this.md = md;
  }
}

// HashingType.entries in the order the Android app lists them (its BouncyCastle provider, sorted by digest id): the
// cryptoFramework digests by their HarmonyOS name, the rest by the native library (md = '' -> native by title)
export const ALL_ALGOS: Algo[] = [
  new Algo('MD5', 'MD5'), new Algo('SHA-1', 'SHA1'), new Algo('SHA-224', 'SHA224'), new Algo('SHA-256', 'SHA256'),
  new Algo('SHA-384', 'SHA384'), new Algo('SHA-512', 'SHA512'), new Algo('SHA-512/224', ''),
  new Algo('BLAKE2B-160', ''), new Algo('BLAKE2B-256', ''), new Algo('BLAKE2B-384', ''), new Algo('BLAKE2B-512', ''),
  new Algo('BLAKE2S-128', ''), new Algo('BLAKE2S-160', ''), new Algo('BLAKE2S-224', ''), new Algo('BLAKE2S-256', ''),
  new Algo('BLAKE3-256', ''), new Algo('DSTU7564-256', ''), new Algo('DSTU7564-384', ''), new Algo('DSTU7564-512', ''),
  new Algo('GOST3411', ''), new Algo('GOST3411-2012-256', ''), new Algo('GOST3411-2012-512', ''),
  new Algo('HARAKA-256', ''), new Algo('HARAKA-512', ''), new Algo('KECCAK-224', ''), new Algo('KECCAK-256', ''),
  new Algo('KECCAK-288', ''), new Algo('KECCAK-384', ''), new Algo('KECCAK-512', ''), new Algo('MD2', ''),
  new Algo('MD4', ''), new Algo('SHA3-512', ''), new Algo('SHAKE128', ''), new Algo('SHAKE256', ''),
  new Algo('SHA3-224', ''), new Algo('SHA3-256', ''), new Algo('SHA3-384', ''), new Algo('PARALLELHASH128-256', ''),
  new Algo('PARALLELHASH256-512', ''), new Algo('RIPEMD128', ''), new Algo('RIPEMD160', ''), new Algo('RIPEMD256', ''),
  new Algo('RIPEMD320', ''), new Algo('SHA-512/256', ''), new Algo('SHA1-INTERLEAVE', ''), new Algo('SHAKE128-256', ''),
  new Algo('SHAKE256-512', ''), new Algo('SKEIN-1024-1024', ''), new Algo('SKEIN-1024-384', ''),
  new Algo('SKEIN-1024-512', ''), new Algo('SKEIN-256-128', ''), new Algo('SKEIN-256-160', ''),
  new Algo('SKEIN-256-224', ''), new Algo('SKEIN-256-256', ''), new Algo('SKEIN-512-128', ''),
  new Algo('SKEIN-512-160', ''), new Algo('SKEIN-512-224', ''), new Algo('SKEIN-512-256', ''),
  new Algo('SKEIN-512-384', ''), new Algo('SKEIN-512-512', ''), new Algo('SM3', 'SM3'), new Algo('TIGER', ''),
  new Algo('TUPLEHASH128-256', ''), new Algo('TUPLEHASH256-512', ''), new Algo('WHIRLPOOL', ''),
];

// the ones this build can compute (a native digest not compiled in is left out): the Checksum tool's list; the
// Checksum as filename chips use it minus the fixed-input-length Haraka digests (FILENAME_DIGEST_ALGOS)
export const DIGEST_ALGOS: Algo[] = ALL_ALGOS.filter((a: Algo) => {
  if (a.md.length > 0) {
    return true;
  }
  const h = native.digestNew(a.title);
  if (h < 0) {
    return false;
  }
  native.digestFinal(h);
  return true;
});

export function nativeHashBytes(name: string, data: Uint8Array): string {
  const h = native.digestNew(name);
  const copy = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer;
  native.digestUpdate(h, copy, copy.byteLength);
  return native.digestFinal(h);
}

// Haraka-256 / Haraka-512 only hash inputs of exactly 32 / 64 bytes (BouncyCastle throws otherwise; the Checksum tool
// shows an empty result for other inputs, as on Android). A saved image is never that size, so the Checksum as
// filename chips leave them out instead of offering a choice that always fails to save
const FIXED_INPUT_DIGESTS: string[] = ['HARAKA-256', 'HARAKA-512'];

export const FILENAME_DIGEST_ALGOS: Algo[] = DIGEST_ALGOS.filter((a: Algo) =>
  FIXED_INPUT_DIGESTS.indexOf(a.title) < 0);

export function digestByTitle(title: string): Algo | undefined {
  return DIGEST_ALGOS.find((a: Algo) => a.title === title);
}

// Synchronous hex digest of data by HashingType title (used to name files by their checksum)
export function hashHexSync(title: string, data: Uint8Array): string {
  const a = digestByTitle(title) ?? DIGEST_ALGOS[3];
  if (a.md.length === 0) {
    return nativeHashBytes(a.title, data);
  }
  const m = cryptoFramework.createMd(a.md);
  m.updateSync({ data: data });
  let s = '';
  for (const b of m.digestSync().data) {
    s += b.toString(16).padStart(2, '0');
  }
  return s;
}
