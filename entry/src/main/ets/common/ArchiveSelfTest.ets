// DEBUG-only round trips of the archive codecs and containers ("ArchiveTest ..." lines in hmfy log).
import { util } from '@kit.ArkTS';
import native from 'libitbnative.so';
import { nativeCodec } from './ArchiveCodecs';
import {
  ArchiveSource, createArchive, encryptionStatus, extractArchive, ExtractOptions, listEntries, verifyPassphrase
} from './ArchiveEngine';

function sample(): Uint8Array {
  const text = 'Image Toolbox archive self test. The quick brown fox jumps over the lazy dog. ';
  const n = 300000;
  const b = new Uint8Array(n);
  let seed = 12345;
  for (let i = 0; i < n; i++) {
    if ((i >> 12) % 3 === 2) {
      seed = (seed * 1103515245 + 12345) >>> 0;
      b[i] = (seed >>> 16) & 0xFF;
    } else if ((i >> 12) % 3 === 1) {
      b[i] = 0x41;
    } else {
      b[i] = text.charCodeAt(i % text.length);
    }
  }
  return b;
}

function same(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

export async function runArchiveSelfTest(): Promise<void> {
  const data = sample();
  const small = new Uint8Array([1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3, 9]);
  const ops = ['xz', 'lzma', 'lzip', 'lz4', 'bzip2', 'zstd', 'brotli'];
  for (const op of ops) {
    for (const input of [data, small, new Uint8Array(0)]) {
      try {
        const t0 = Date.now();
        const c = await nativeCodec(op, input, 6);
        const d = await nativeCodec(`un${op}`, c, 0);
        console.warn(`ArchiveTest ${op} ${input.length} -> ${c.length} ${same(d, input) ? 'OK' : 'MISMATCH'} ` +
          `${Date.now() - t0} ms`);
      } catch (e) {
        console.warn(`ArchiveTest ${op} ${input.length} FAIL ${(e as Error).message}`);
      }
    }
  }
  const sources = [new ArchiveSource('a.txt', data), new ArchiveSource('empty.bin', new Uint8Array(0)),
    new ArchiveSource('b.bin', small)];
  const cases: string[][] = [['SevenZip', 'Copy', ''], ['SevenZip', 'Lzma2', ''], ['SevenZip', 'Lzma1', ''],
    ['SevenZip', 'Bzip2', ''], ['SevenZip', 'Deflate', ''], ['SevenZip', 'Lzma2', 'pass1'],
    ['SevenZip', 'Ppmd', ''], ['Zip', 'Lzma', ''], ['Zip', 'Xz', ''], ['Zip', 'Zstd', ''], ['Zip', 'Bzip2', ''],
    ['Iso', '', ''], ['TarXz', '', ''], ['TarZstd', '', '']];
  for (const c of cases) {
    try {
      const archive = await createArchive(sources, c[0], c[0] === 'Zip' ? c[1] : 'Deflate',
        c[0] === 'SevenZip' ? c[1] : 'Copy', 6, c[2], () => {
        }, () => false);
      const name = c[0] === 'SevenZip' ? 't.7z' : (c[0] === 'Zip' ? 't.zip' : (c[0] === 'Iso' ? 't.iso' :
        (c[0] === 'TarXz' ? 't.tar.xz' : 't.tar.zst')));
      const enc = await encryptionStatus(archive, name);
      const list = await listEntries(archive, name);
      let ok = true;
      await extractArchive(archive, name, c[2], new ExtractOptions(), (segs: string[], isDir: boolean,
        d: Uint8Array) => {
        const src = sources.find((s: ArchiveSource) => s.name === segs.join('/'));
        if (src === undefined || !same(src.data, d)) {
          ok = false;
        }
      }, () => false);
      console.warn(`ArchiveTest ${c.join('/')} ${archive.length} bytes enc=${enc} entries=${list.length} ` +
        `${ok ? 'OK' : 'MISMATCH'}`);
    } catch (e) {
      console.warn(`ArchiveTest ${c.join('/')} FAIL ${(e as Error).message}`);
    }
  }
  await rarSelfTest();
}

// lib/archive's androidTest detectsAndExtractsEncryptedRar: a RAR 5 archive with encrypted headers, password "junrar",
// holding file1.txt (6 bytes)
const ENCRYPTED_RAR =
  'UmFyIRoHAQAYOJrPIQQAAAEPprqRs1Vs70VeAnJr65GiUWzJnBs88EB6pEDZCDMNebpM1FRWRid' +
    'OoP8NEKunwvQXSE6qyWZSmFdTmJz5B4PRrGmc/9wgf07nAr0VnT/SUD7KGRm04mC2+uJap3b' +
    'ok3fPNwjtWnVbqxga+30ke8uVJYZkiuuGhz7dmPmsjcbbifv8JRtif4lMcFsoiFclxaKGgHW' +
    'EAQ5iUr3A418NqLr87fq2lB4LpFyCVjVgrfNS3Ou5IdI1MBz0SPemsbqYy9mjOR0uTISWgDq' +
    'gl9qBApSZxzov0pm4HbMDGpR2jEAzLnvZFtWMyUYPoVpguDM=';

async function rarSelfTest(): Promise<void> {
  try {
    const rar = new util.Base64Helper().decodeSync(ENCRYPTED_RAR);
    const t0 = Date.now();
    const enc = await encryptionStatus(rar, 'encrypted.rar');
    const good = await verifyPassphrase(rar, 'encrypted.rar', 'junrar');
    const bad = await verifyPassphrase(rar, 'encrypted.rar', 'wrong password');
    let name = '';
    let size = -1;
    let text = '';
    await extractArchive(rar, 'encrypted.rar', 'junrar', new ExtractOptions(), (segs: string[], isDir: boolean,
      d: Uint8Array) => {
      if (!isDir) {
        name = segs.join('/');
        size = d.length;
        text = '';
        d.forEach((c: number) => {
          text += String.fromCharCode(c);
        });
      }
    }, () => false);
    const ok = enc === 'PasswordRequired' && good && !bad && name === 'file1.txt' && size === 6;
    console.warn(`ArchiveTest RAR5 enc=${enc} good=${good} bad=${bad} entry=${name} size=${size} ` +
      `text=${JSON.stringify(text)} ${ok ? 'OK' : 'MISMATCH'} ${Date.now() - t0} ms`);
  } catch (e) {
    console.warn(`ArchiveTest RAR5 FAIL ${(e as Error).message}`);
  }
  // RAR 4 containers around hand-encoded streams (stored / 2.9 LZ / 2.0 LZ / 2.9 PPMd)
  const text = sample().subarray(0, 60000);
  const withEsc = new Uint8Array(text.length + 4);
  withEsc.set(text);
  withEsc.set([2, 2, 1, 2], text.length);  // RAR PPM's escape byte in the data
  const kinds = ['Stored', 'LZ29', 'LZ20', 'PPM29'];
  for (let k = 0; k < kinds.length; k++) {
    try {
      const src = k === 3 ? withEsc : text;
      const t0 = Date.now();
      const ab = native.rarTestArchive(k, src.buffer.slice(src.byteOffset, src.byteOffset + src.byteLength));
      if (ab === undefined) {
        throw new Error('no archive');
      }
      const rar = new Uint8Array(ab);
      const enc = await encryptionStatus(rar, 't.rar');
      const list = await listEntries(rar, 't.rar');
      let ok = list.length === 1 && list[0].path === 'dir/test.txt' && list[0].size === src.length;
      await extractArchive(rar, 't.rar', '', new ExtractOptions(), (segs: string[], isDir: boolean,
        d: Uint8Array) => {
        if (!isDir && !same(d, src)) {
          ok = false;
        }
      }, () => false);
      console.warn(`ArchiveTest RAR4 ${kinds[k]} ${rar.length} bytes enc=${enc} ${ok ? 'OK' : 'MISMATCH'} ` +
        `${Date.now() - t0} ms`);
    } catch (e) {
      console.warn(`ArchiveTest RAR4 ${kinds[k]} FAIL ${(e as Error).message}`);
    }
  }
}
