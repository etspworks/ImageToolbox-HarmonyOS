// DEBUG-only check of every cipher in CIPHERS and HIDDEN_CIPHERS ("CipherTest ..." lines in hilog): a known-answer
// test against OpenSSL/Java output for the fixed key and IV below, then a full encrypt() -> decrypt() round trip.
import { util } from '@kit.ArkTS';
import { CipherDef, CIPHERS, cipherRaw, decrypt, encrypt, HIDDEN_CIPHERS } from './Crypto';

const PLAIN = 'Image Toolbox cipher self-check 0123'; // 36 bytes: not a block multiple, exercises padding

// openssl enc -<cipher> -K <key> -iv <iv>; key = 00 01 .. (32 bytes AES, 16 bytes DESede/SM4), iv = a0 a1 ..
// (16 bytes, 8 for DESede). DESede: des-ede-cbc with the 16-byte key == des-ede3 with K1|K2|K1.
const KAT: Map<string, string> = new Map<string, string>([
  ['AES', 'e3bcd06cc897a3e2a1203e0c7989eb0d06be7f94274362a99d6a81f38aaeac848883fae8eb510ab4c9bb217ae2282bfd'],
  ['RIJNDAEL', 'e3bcd06cc897a3e2a1203e0c7989eb0d06be7f94274362a99d6a81f38aaeac848883fae8eb510ab4c9bb217ae2282bfd'],
  ['AES_256/ECB/PKCS5PADDING',
    'e3bcd06cc897a3e2a1203e0c7989eb0d06be7f94274362a99d6a81f38aaeac848883fae8eb510ab4c9bb217ae2282bfd'],
  ['AES/ECB/PKCS5PADDING',
    'e3bcd06cc897a3e2a1203e0c7989eb0d06be7f94274362a99d6a81f38aaeac848883fae8eb510ab4c9bb217ae2282bfd'],
  ['AES/ECB/PKCS7PADDING',
    'e3bcd06cc897a3e2a1203e0c7989eb0d06be7f94274362a99d6a81f38aaeac848883fae8eb510ab4c9bb217ae2282bfd'],
  ['AES/CBC/PKCS5PADDING',
    '9e6bb8c2a9b1f8229ed9eb5501a8f7107b4caaf674a724756dc9dbf7a3a18da5c8042dd5f33d9de34806f3860541989f'],
  ['AES/CTR/NOPADDING', '95f2609a1398286260278aea732b8f8991b98e635c32f0448aa79be20253b8bfa9dad691'],
  ['AES/CFB/NOPADDING', '95f2609a1398286260278aea732b8f89224b55b44a6edd3b4825602cfa744f881654f2f9'],
  ['AES/OFB/NOPADDING', '95f2609a1398286260278aea732b8f8947b587bc6d1565445246ab22e4c2b51544d5a10c'],
  ['DESEDE', '83b5fd5b0772387f32a365c52baface785e9d4fe481661df302c124556b3f84b0a8a159eb5aa5ce0'],
  ['DESEDE/CBC/PKCS5PADDING', 'e7ffda3e52b4f982c3b3afc7f080d39f5b537432c5785b7ebc9b4ae8fb10f9f9c8fdc95092f12367'],
  ['DESEDE/CFB/NOPADDING', '794765106592e9e26c75d395df712c1378c0460be75b04bd341062bc04ffacc9cc37b57b'],
  ['DESEDE/OFB/NOPADDING', '794765106592e9e2cb12c3e161374d463850e761a35550624a9839291b90596eb4e4ea2f'],
  ['SM4', 'fda2430a430bbd02f6378c21c67c36cf52c72403ebd0acca67e8ae17c00157c1a8e7a16e30a88c8a09127ba185d5022c'],
  ['SM4/CBC/PKCS5PADDING',
    '374859a93cb2c492ba0f7651d49a782d47e2f17adb67099fe71d9e5c714476762311c5d087923f7e068545ec9f93324c'],
  ['SM4/CTR/NOPADDING', '3fa1579f68377d13e7dad30afaf78f8386112b44fb66d4176fcb9d6f0c2b0fdac8759ff1'],
  ['SM4/CFB/NOPADDING', '3fa1579f68377d13e7dad30afaf78f8387b31749c028221461edc8314ea4db82d094c784'],
  ['SM4/OFB/NOPADDING', '3fa1579f68377d13e7dad30afaf78f832e3c131d5e2c29290667439ad150ecddcc01ed2c'],
]);

function seq(start: number, n: number): Uint8Array {
  const b = new Uint8Array(n);
  for (let i = 0; i < n; i++) {
    b[i] = (start + i) & 0xFF;
  }
  return b;
}

function hex(b: Uint8Array): string {
  let s = '';
  for (let i = 0; i < b.length; i++) {
    s += (b[i] < 16 ? '0' : '') + b[i].toString(16);
  }
  return s;
}

function same(a: Uint8Array, b: Uint8Array): boolean {
  return a.length === b.length && a.every((v: number, i: number) => v === b[i]);
}

export async function runCipherSelfTest(): Promise<void> {
  const plain = new util.TextEncoder().encodeInto(PLAIN);
  let failed = 0;
  const all = CIPHERS.concat(HIDDEN_CIPHERS);
  for (const def of all) {
    let kat = 'n/a';
    try {
      const expected = KAT.get(def.name);
      if (expected !== undefined) {
        const key = seq(0, def.algo === 'AES' ? 32 : 16);
        const iv = seq(0xA0, def.algo === '3DES' ? 8 : 16);
        const enc = await cipherRaw(def, key, iv, plain, true);
        const dec = await cipherRaw(def, key, iv, enc, false);
        kat = hex(enc) === expected && same(dec, plain) ? 'OK' : `MISMATCH ${hex(enc)}`;
      }
      const sealed = await encrypt(plain, 'self-check key', def);
      const opened = await decrypt(sealed, 'self-check key', CIPHERS[0]);
      const rt = same(opened, plain) ? 'OK' : 'MISMATCH';
      if (rt !== 'OK' || (kat !== 'OK' && kat !== 'n/a')) {
        failed++;
      }
      console.warn(`CipherTest ${def.name} kat=${kat} roundtrip=${rt} (${sealed.length} bytes)`);
    } catch (e) {
      failed++;
      console.warn(`CipherTest ${def.name} FAIL ${(e as Error).message}`);
    }
  }
  console.warn(`CipherTest done: ${all.length - failed}/${all.length} OK`);
}
