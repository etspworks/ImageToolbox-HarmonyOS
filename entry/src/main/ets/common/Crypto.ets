// Port of feature/cipher/data/AndroidCryptographyManager.kt (versioned "ITBXCRYP" format) on cryptoFramework.
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

const MAGIC = 'ITBXCRYP';
const VERSION = 1;
const KDF_PBKDF2_SHA256 = 1;
const FIXED_HEADER_SIZE = 20;
const PBKDF2_ITERATIONS = 210000;
const SALT_SIZE = 16;
const GCM_NONCE_SIZE = 12;
const GCM_TAG_SIZE = 16;

export class CipherDef {
  name: string; // Java cipher name, written into the header
  mode: string; // GCM | CTR | ECB
  padding: string; // NoPadding | PKCS7
  ivSize: number;
  algo: string; // AES | 3DES | SM4 (cryptoFramework algorithm family)
  keyBits: number; // header key size for new files: AndroidCryptographyManager.keySize (128 for DESEDE/SM4)

  constructor(name: string, mode: string, padding: string, ivSize: number, algo: string = 'AES',
    keyBits: number = 256) {
    this.name = name;
    this.mode = mode;
    this.padding = padding;
    this.ivSize = ivSize;
    this.algo = algo;
    this.keyBits = keyBits;
  }
}

// Algorithms the HarmonyOS crypto framework provides with the same behaviour as on Android
export const CIPHERS: CipherDef[] = [
  new CipherDef('AES/GCM/NoPadding', 'GCM', 'NoPadding', GCM_NONCE_SIZE),
  new CipherDef('AES_256/ECB/PKCS5PADDING', 'ECB', 'PKCS7', 16),
  new CipherDef('AES', 'ECB', 'PKCS7', 16),
  new CipherDef('AES/GCM/NOPADDING', 'GCM', 'NoPadding', GCM_NONCE_SIZE),
  new CipherDef('AES/CTR/NOPADDING', 'CTR', 'NoPadding', 16),
  new CipherDef('AES/ECB/PKCS5PADDING', 'ECB', 'PKCS7', 16),
  new CipherDef('AES/ECB/PKCS7PADDING', 'ECB', 'PKCS7', 12),
  // Further Android/BouncyCastle names that cryptoFramework runs with identical output (the IV is the block size
  // and is stored in the header, so Android decrypts these files too). DESede uses a 128-bit (2-key) key as on
  // Android; it is expanded to K1|K2|K1 for 3DES192.
  new CipherDef('AES/CFB/NOPADDING', 'CFB', 'NoPadding', 16),
  new CipherDef('AES/OFB/NOPADDING', 'OFB', 'NoPadding', 16),
  new CipherDef('DESEDE', 'ECB', 'PKCS7', 16, '3DES', 128),
  new CipherDef('DESEDE/CBC/PKCS5PADDING', 'CBC', 'PKCS7', 8, '3DES', 128),
  new CipherDef('DESEDE/CFB/NOPADDING', 'CFB', 'NoPadding', 8, '3DES', 128),
  new CipherDef('DESEDE/OFB/NOPADDING', 'OFB', 'NoPadding', 8, '3DES', 128),
  new CipherDef('RIJNDAEL', 'ECB', 'PKCS7', 16),
  new CipherDef('SM4', 'ECB', 'PKCS7', 16, 'SM4', 128),
  new CipherDef('SM4/CBC/PKCS5PADDING', 'CBC', 'PKCS7', 16, 'SM4', 128),
  new CipherDef('SM4/CFB/NOPADDING', 'CFB', 'NoPadding', 16, 'SM4', 128),
  new CipherDef('SM4/CTR/NOPADDING', 'CTR', 'NoPadding', 16, 'SM4', 128),
  new CipherDef('SM4/GCM/NOPADDING', 'GCM', 'NoPadding', GCM_NONCE_SIZE, 'SM4', 128),
  new CipherDef('SM4/OFB/NOPADDING', 'OFB', 'NoPadding', 16, 'SM4', 128),
];

// Not offered, as upstream lists them in CipherType.BROKEN and never shows them, but still decrypted when a file's
// header names them (and covered by the DEBUG self-check)
export const HIDDEN_CIPHERS: CipherDef[] = [
  new CipherDef('AES/CBC/PKCS5PADDING', 'CBC', 'PKCS7', 16),
];

export function cipherByName(name: string): CipherDef | undefined {
  for (const c of CIPHERS.concat(HIDDEN_CIPHERS)) {
    if (c.name.toUpperCase() === name.toUpperCase()) {
      return c;
    }
  }
  return undefined;
}

const CHARS = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

export function generateRandomString(length: number): string {
  const rnd = cryptoFramework.createRandom().generateRandomSync(length).data;
  let s = '';
  for (let i = 0; i < length; i++) {
    s += CHARS.charAt(rnd[i] % CHARS.length);
  }
  return s;
}

function randomBytes(n: number): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(n).data;
}

function concat(a: Uint8Array, b: Uint8Array): Uint8Array {
  const r = new Uint8Array(a.length + b.length);
  r.set(a, 0);
  r.set(b, a.length);
  return r;
}

export function hasMagic(data: Uint8Array): boolean {
  if (data.length < MAGIC.length) {
    return false;
  }
  for (let i = 0; i < MAGIC.length; i++) {
    if (data[i] !== MAGIC.charCodeAt(i)) {
      return false;
    }
  }
  return true;
}

class Header {
  iterations: number = PBKDF2_ITERATIONS;
  keySize: number = 256;
  salt: Uint8Array = new Uint8Array(0);
  nonce: Uint8Array = new Uint8Array(0);
  cipher: string = '';
  size: number = 0;
}

function encodeHeader(h: Header): Uint8Array {
  const name = new util.TextEncoder().encodeInto(h.cipher);
  const out = new Uint8Array(FIXED_HEADER_SIZE + h.salt.length + h.nonce.length + name.length);
  const dv = new DataView(out.buffer);
  let p = 0;
  for (let i = 0; i < MAGIC.length; i++) {
    out[p++] = MAGIC.charCodeAt(i);
  }
  out[p++] = VERSION;
  out[p++] = KDF_PBKDF2_SHA256;
  dv.setInt32(p, h.iterations);
  p += 4;
  dv.setInt16(p, h.keySize);
  p += 2;
  out[p++] = h.salt.length;
  out[p++] = h.nonce.length;
  dv.setInt16(p, name.length);
  p += 2;
  out.set(h.salt, p);
  p += h.salt.length;
  out.set(h.nonce, p);
  p += h.nonce.length;
  out.set(name, p);
  return out;
}

function decodeHeader(data: Uint8Array): Header {
  if (data.length < FIXED_HEADER_SIZE || !hasMagic(data)) {
    throw new Error('bad header');
  }
  const dv = new DataView(data.buffer, data.byteOffset, data.byteLength);
  let p = MAGIC.length;
  if (data[p++] !== VERSION || data[p++] !== KDF_PBKDF2_SHA256) {
    throw new Error('bad header');
  }
  const h = new Header();
  h.iterations = dv.getInt32(p);
  p += 4;
  h.keySize = dv.getUint16(p);
  p += 2;
  const saltSize = data[p++];
  const nonceSize = data[p++];
  const cipherSize = dv.getUint16(p);
  p += 2;
  h.size = FIXED_HEADER_SIZE + saltSize + nonceSize + cipherSize;
  if (h.iterations < 1 || h.iterations > PBKDF2_ITERATIONS || saltSize !== SALT_SIZE || h.size >= data.length) {
    throw new Error('bad header');
  }
  h.salt = data.slice(p, p + saltSize);
  p += saltSize;
  h.nonce = data.slice(p, p + nonceSize);
  p += nonceSize;
  h.cipher = new util.TextDecoder().decodeToString(data.slice(p, p + cipherSize));
  return h;
}

// SecretKeySpec(raw, cipher) on cryptoFramework: AES by key length, SM4_128, 3DES192 (16-byte keys as K1|K2|K1)
async function convertKey(def: CipherDef, raw: Uint8Array): Promise<cryptoFramework.SymKey> {
  if (def.algo === '3DES') {
    let k = raw;
    if (raw.length === 16) {
      k = new Uint8Array(24);
      k.set(raw, 0);
      k.set(raw.slice(0, 8), 16);
    }
    return await cryptoFramework.createSymKeyGenerator('3DES192').convertKey({ data: k });
  }
  if (def.algo === 'SM4') {
    return await cryptoFramework.createSymKeyGenerator('SM4_128').convertKey({ data: raw });
  }
  return await cryptoFramework.createSymKeyGenerator(`AES${raw.length * 8}`).convertKey({ data: raw });
}

function cipherSpec(def: CipherDef, keyBits: number): string {
  if (def.algo === '3DES') {
    return `3DES192|${def.mode}|${def.padding}`;
  }
  if (def.algo === 'SM4') {
    return `SM4_128|${def.mode}|${def.padding}`;
  }
  return `AES${keyBits}|${def.mode}|${def.padding}`;
}

async function deriveKey(password: string, h: Header, def: CipherDef): Promise<cryptoFramework.SymKey> {
  const kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
  const spec: cryptoFramework.PBKDF2Spec = {
    algName: 'PBKDF2',
    password: password,
    salt: h.salt,
    iterations: h.iterations,
    keySize: h.keySize / 8
  };
  const secret = await kdf.generateSecret(spec);
  return await convertKey(def, secret.data);
}

async function runCipher(def: CipherDef, key: cryptoFramework.SymKey, h: Header, aad: Uint8Array,
  input: Uint8Array, encrypt: boolean): Promise<Uint8Array> {
  const c = cryptoFramework.createCipher(cipherSpec(def, h.keySize));
  const mode = encrypt ? cryptoFramework.CryptoMode.ENCRYPT_MODE : cryptoFramework.CryptoMode.DECRYPT_MODE;
  if (def.mode === 'GCM') {
    let body = input;
    let tag = new Uint8Array(GCM_TAG_SIZE);
    if (!encrypt) {
      body = input.slice(0, input.length - GCM_TAG_SIZE);
      tag = input.slice(input.length - GCM_TAG_SIZE);
    }
    const spec: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: h.nonce },
      aad: { data: aad },
      authTag: { data: tag }
    };
    await c.init(mode, key, spec);
    const upd = await c.update({ data: body });
    const fin = await c.doFinal(null);
    const out = upd ? upd.data : new Uint8Array(0);
    if (encrypt) {
      return concat(out, fin ? fin.data : new Uint8Array(0));
    }
    return concat(out, fin ? fin.data : new Uint8Array(0));
  } else if (def.mode === 'CTR' || def.mode === 'CBC' || def.mode === 'OFB' || def.mode === 'CFB') {
    const spec: cryptoFramework.IvParamsSpec = { algName: 'IvParamsSpec', iv: { data: h.nonce } };
    await c.init(mode, key, spec);
  } else {
    await c.init(mode, key, null);
  }
  const fin = await c.doFinal({ data: input });
  return fin.data;
}

export async function encrypt(data: Uint8Array, password: string, def: CipherDef): Promise<Uint8Array> {
  const h = new Header();
  h.salt = randomBytes(SALT_SIZE);
  h.nonce = randomBytes(def.ivSize);
  h.cipher = def.name;
  h.keySize = def.keyBits;
  const header = encodeHeader(h);
  const key = await deriveKey(password, h, def);
  const body = await runCipher(def, key, h, header, data, true);
  return concat(header, body);
}

// WrongKeyException: shown as "Invalid password or chosen file is not encrypted"
export class WrongKeyError extends Error {
  constructor() {
    super('wrong key');
    this.name = 'WrongKeyError';
  }
}

// decryptLegacy: files without the header use the chosen algorithm with SHA-256(password) (MD5 for the
// AndroidCryptographyManager.MD5List names: DESEDE, SM4) as the key and its first block as the IV
// (Cipher.init(keySpec, IvParameterSpec(encodedKey, 0, blockSize)))
async function decryptLegacy(data: Uint8Array, password: string, def: CipherDef): Promise<Uint8Array> {
  const md = cryptoFramework.createMd(def.keyBits === 128 ? 'MD5' : 'SHA256');
  await md.update({ data: new util.TextEncoder().encodeInto(password) });
  const k = (await md.digest()).data;
  const key = await convertKey(def, k);
  const h = new Header();
  h.keySize = k.length * 8;
  h.nonce = k.slice(0, def.algo === '3DES' ? 8 : 16);
  return await runCipher(def, key, h, new Uint8Array(0), data, false);
}

// AndroidCryptographyManager.decrypt: versioned files carry their algorithm; others use the chosen one.
// Any failure (wrong key, not encrypted) -> WrongKeyError
export async function decrypt(data: Uint8Array, password: string, chosen: CipherDef): Promise<Uint8Array> {
  try {
    if (hasMagic(data)) {
      const h = decodeHeader(data);
      const def = cipherByName(h.cipher);
      if (!def) {
        throw new Error('unsupported cipher ' + h.cipher);
      }
      const key = await deriveKey(password, h, def);
      return await runCipher(def, key, h, data.slice(0, h.size), data.slice(h.size), false);
    }
    return await decryptLegacy(data, password, chosen);
  } catch (e) {
    throw new WrongKeyError();
  }
}

// Raw cipher run with a given key and IV/nonce (no header, no KDF): used by the DEBUG self-check
export async function cipherRaw(def: CipherDef, rawKey: Uint8Array, iv: Uint8Array, data: Uint8Array,
  isEncrypt: boolean): Promise<Uint8Array> {
  const key = await convertKey(def, rawKey);
  const h = new Header();
  h.keySize = rawKey.length * 8;
  h.nonce = iv;
  return await runCipher(def, key, h, new Uint8Array(0), data, isEncrypt);
}
