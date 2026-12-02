import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { isReadOnlyTag, METADATA_TAGS } from './MetadataTags';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'BuildProfile';
import { ITB_PREFIX, itbParametersLine } from './ItbMetadata';

// EXIF tags HarmonyOS ImageSource can read/write (subset of androidx ExifInterface tags)
export const EXIF_KEYS: image.PropertyKey[] = [
  image.PropertyKey.MAKE, image.PropertyKey.MODEL, image.PropertyKey.SOFTWARE, image.PropertyKey.ARTIST,
  image.PropertyKey.COPYRIGHT, image.PropertyKey.IMAGE_DESCRIPTION, image.PropertyKey.DATE_TIME,
  image.PropertyKey.DATE_TIME_ORIGINAL, image.PropertyKey.ORIENTATION, image.PropertyKey.IMAGE_WIDTH,
  image.PropertyKey.IMAGE_LENGTH, image.PropertyKey.F_NUMBER, image.PropertyKey.EXPOSURE_TIME,
  image.PropertyKey.ISO_SPEED_RATINGS, image.PropertyKey.FOCAL_LENGTH, image.PropertyKey.FLASH,
  image.PropertyKey.WHITE_BALANCE, image.PropertyKey.GPS_LATITUDE, image.PropertyKey.GPS_LATITUDE_REF,
  image.PropertyKey.GPS_LONGITUDE, image.PropertyKey.GPS_LONGITUDE_REF, image.PropertyKey.USER_COMMENT,
];

export class ExifTag {
  key: string = '';
  value: string = '';
}

// all MetadataTag entries (in their order) that the image has
export async function readExif(uri: string): Promise<ExifTag[]> {
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  const src = image.createImageSource(f.fd);
  const res: ExifTag[] = [];
  for (const k of METADATA_TAGS) {
    try {
      const v = await src.getImageProperty(k as image.PropertyKey);
      if (v && v.length > 0) {
        const t = new ExifTag();
        t.key = k;
        t.value = v;
        res.push(t);
      }
    } catch (e) {
    }
  }
  await src.release();
  fs.closeSync(f);
  return res;
}

// "Keep EXIF": writes the original tags into freshly encoded data (size/orientation tags are not copied
// because the pixels were already transformed)
export async function withExif(ctx: common.Context, data: ArrayBuffer, tags: ExifTag[]): Promise<ArrayBuffer> {
  const skip: string[] = [image.PropertyKey.IMAGE_WIDTH, image.PropertyKey.IMAGE_LENGTH,
    image.PropertyKey.ORIENTATION];
  const keep = tags.filter((t: ExifTag) => skip.indexOf(t.key) < 0 && !isReadOnlyTag(t.key));
  if (keep.length === 0) {
    return data;
  }
  const path = ctx.cacheDir + '/keep_exif_tmp';
  const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, data);
    const isrc = image.createImageSource(f.fd);
    for (const t of keep) {
      try {
        await isrc.modifyImageProperty(t.key as image.PropertyKey, t.value);
      } catch (e) {
      }
    }
    await isrc.release();
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    fs.readSync(f.fd, buf, { offset: 0 });
    return buf;
  } catch (e) {
    return data;
  } finally {
    fs.closeSync(f);
  }
}

function readAll(uri: string): ArrayBuffer {
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    fs.readSync(f.fd, buf, { offset: 0 });
    return buf;
  } finally {
    fs.closeSync(f);
  }
}

function ascii(u8: Uint8Array, off: number, len: number): string {
  let s = '';
  for (let i = 0; i < len && off + i < u8.length; i++) {
    s += String.fromCharCode(u8[off + i]);
  }
  return s;
}

// Drops the EXIF block without touching the pixels (androidx ExifInterface writes a file "without metadata"
// the same way). JPEG: APP1 "Exif" (+ APP1 XMP when withXmp); PNG: eXIf chunk; WebP: EXIF chunk.
// Returns undefined for other formats.
export function stripExifBlock(data: ArrayBuffer, withXmp: boolean): ArrayBuffer | undefined {
  const u8 = new Uint8Array(data);
  if (u8.length > 4 && u8[0] === 0xFF && u8[1] === 0xD8) {
    const parts: Uint8Array[] = [u8.subarray(0, 2)];
    let p = 2;
    while (p + 4 <= u8.length && u8[p] === 0xFF) {
      const marker = u8[p + 1];
      if (marker === 0xDA) {
        break; // start of scan: the rest is image data
      }
      const len = (u8[p + 2] << 8) | u8[p + 3];
      const isExif = marker === 0xE1 && ascii(u8, p + 4, 4) === 'Exif';
      const isXmp = marker === 0xE1 && ascii(u8, p + 4, 4) === 'http';
      if (!isExif && !(withXmp && isXmp)) {
        parts.push(u8.subarray(p, p + 2 + len));
      }
      p += 2 + len;
    }
    parts.push(u8.subarray(p));
    return concat(parts);
  }
  if (u8.length > 8 && u8[0] === 0x89 && ascii(u8, 1, 3) === 'PNG') {
    const parts: Uint8Array[] = [u8.subarray(0, 8)];
    let p = 8;
    while (p + 12 <= u8.length) {
      const len = ((u8[p] << 24) | (u8[p + 1] << 16) | (u8[p + 2] << 8) | u8[p + 3]) >>> 0;
      const type = ascii(u8, p + 4, 4);
      const end = p + 12 + len;
      const isXmp = type === 'iTXt' && ascii(u8, p + 8, 17) === 'XML:com.adobe.xmp';
      if (type !== 'eXIf' && !(withXmp && isXmp)) {
        parts.push(u8.subarray(p, end));
      }
      p = end;
    }
    return concat(parts);
  }
  if (u8.length > 12 && ascii(u8, 0, 4) === 'RIFF' && ascii(u8, 8, 4) === 'WEBP') {
    const parts: Uint8Array[] = [];
    let p = 12;
    while (p + 8 <= u8.length) {
      const type = ascii(u8, p, 4);
      const len = (u8[p + 4] | (u8[p + 5] << 8) | (u8[p + 6] << 16) | (u8[p + 7] << 24)) >>> 0;
      const end = p + 8 + len + (len % 2);
      if (type === 'VP8X') {
        // clear the EXIF (0x08) and XMP (0x04) flags
        const chunk = new Uint8Array(u8.subarray(p, end));
        const mask: number = withXmp ? 0xF3 : 0xF7;
        chunk[8] = chunk[8] & mask;
        parts.push(chunk);
      } else if (type !== 'EXIF' && !(withXmp && type === 'XMP ')) {
        parts.push(u8.subarray(p, end));
      }
      p = end;
    }
    const body = concat(parts);
    const head = new Uint8Array(12);
    head.set(u8.subarray(0, 12));
    const size = body.byteLength + 4;
    head[4] = size & 0xFF;
    head[5] = (size >> 8) & 0xFF;
    head[6] = (size >> 16) & 0xFF;
    head[7] = (size >>> 24) & 0xFF;
    return concat([head, new Uint8Array(body)]);
  }
  return undefined;
}

function concat(parts: Uint8Array[]): ArrayBuffer {
  let n = 0;
  for (const p of parts) {
    n += p.length;
  }
  const out = new Uint8Array(n);
  let o = 0;
  for (const p of parts) {
    out.set(p, o);
    o += p.length;
  }
  return out.buffer;
}

// Reads every tag of the list the ImageSource knows
async function readTags(src: image.ImageSource, keys: string[]): Promise<ExifTag[]> {
  const res: ExifTag[] = [];
  for (const k of keys) {
    try {
      const v = await src.getImageProperty(k as image.PropertyKey);
      if (v && v.length > 0) {
        const t = new ExifTag();
        t.key = k;
        t.value = v;
        res.push(t);
      }
    } catch (e) {
    }
  }
  return res;
}

// Copy of the original bytes with the given tags written and the "removed" ones gone (no recompression).
// HarmonyOS has no call to delete one tag, so when tags are removed the EXIF block is dropped and every
// other readable tag is written back.
export async function writeExifCopy(ctx: common.Context, uri: string, name: string, tags: ExifTag[],
  removed: string[], allKeys?: string[]): Promise<ArrayBuffer> {
  const path = ctx.cacheDir + '/exif_' + name;
  let data = readAll(uri);
  let rewrite: ExifTag[] = tags;
  if (removed.length > 0) {
    const s0 = image.createImageSource(data);
    const keys = (allKeys ?? EXIF_KEYS.map((k: image.PropertyKey) => k as string))
      .filter((k: string) => removed.indexOf(k) < 0 && k !== 'ImageWidth' && k !== 'ImageLength');
    const keep = await readTags(s0, keys);
    await s0.release();
    const stripped = stripExifBlock(data, false);
    if (stripped) {
      data = stripped;
      // explicit edits win over the kept values
      rewrite = keep.filter((t: ExifTag) => !tags.find((x: ExifTag) => x.key === t.key)).concat(tags);
    }
  }
  const dst = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(dst.fd, data);
  const isrc = image.createImageSource(dst.fd);
  for (const t of rewrite) {
    if (isReadOnlyTag(t.key)) {
      continue;
    }
    try {
      await isrc.modifyImageProperty(t.key as image.PropertyKey, t.value);
    } catch (e) {
      if (BuildProfile.DEBUG) {
        hilog.warn(0, 'Exif', 'write %{public}s=%{public}s failed %{public}s', t.key, t.value, JSON.stringify(e));
      }
    }
  }
  await isrc.release();
  const size = fs.statSync(dst.fd).size;
  const buf = new ArrayBuffer(size);
  fs.readSync(dst.fd, buf, { offset: 0 });
  fs.closeSync(dst);
  return buf;
}

// "All metadata": the original bytes without EXIF/XMP; undefined when the format is not handled
export function stripAllMetadata(uri: string): ArrayBuffer | undefined {
  return stripExifBlock(readAll(uri), true);
}

// MetadataTag.dateEntries
const DATE_KEYS: string[] = ['DateTime', 'DateTimeOriginal', 'DateTimeDigitized', 'OffsetTime', 'OffsetTimeOriginal',
  'OffsetTimeDigitized', 'SubsecTime', 'SubsecTimeOriginal', 'SubsecTimeDigitized', 'GPSDateStamp'];

function exifCapable(name: string): boolean {
  const n = name.toLowerCase();
  return n.endsWith('.jpg') || n.endsWith('.jpeg') || n.endsWith('.png') || n.endsWith('.webp');
}

// AndroidFileController.copyMetadata's settings part, done on the bytes before they are written:
// ALWAYS_CLEAR_EXIF drops the EXIF block; otherwise KEEP_DATE_TIME copies the original's date tags into an output
// that has none, and ADD_IMAGETOOLBOX_METADATA writes Software + an "ImageToolbox parameters" UserComment line.
export async function applyMetadataSettings(ctx: common.Context, data: ArrayBuffer, name: string,
  original: string | undefined, clearExif: boolean, keepDateTime: boolean, addItb: boolean,
  version: string): Promise<ArrayBuffer> {
  if (!exifCapable(name)) {
    return data;
  }
  if (clearExif) {
    return stripExifBlock(data, false) ?? data;
  }
  if (!keepDateTime && !addItb) {
    return data;
  }
  const writes: ExifTag[] = [];
  try {
    const out = image.createImageSource(data);
    const has = await readTags(out, ['DateTimeOriginal', 'DateTime', 'UserComment']);
    const info = await out.getImageInfo();
    await out.release();
    if (keepDateTime && original !== undefined && !has.some((t: ExifTag) => t.key.startsWith('DateTime'))) {
      try {
        const f = fs.openSync(original, fs.OpenMode.READ_ONLY);
        const src = image.createImageSource(f.fd);
        writes.push(...await readTags(src, DATE_KEYS));
        await src.release();
        fs.closeSync(f);
      } catch (e) {
      }
    }
    if (addItb) {
      const t = new ExifTag();
      t.key = 'Software';
      t.value = `ImageToolbox ${version}`;
      writes.push(t);
      const old = has.find((x: ExifTag) => x.key === 'UserComment')?.value ?? '';
      const kept = old.split('\n').filter((l: string) => l.trim().length > 0 && !l.startsWith(ITB_PREFIX));
      const line = itbParametersLine(name, info.size.width, info.size.height);
      if (BuildProfile.DEBUG) {
        console.warn(`ItbLine ${line}`);
      }
      kept.push(line);
      const c = new ExifTag();
      c.key = 'UserComment';
      c.value = kept.join('\n');
      writes.push(c);
    }
  } catch (e) {
    return data;
  }
  if (writes.length === 0) {
    return data;
  }
  const path = ctx.cacheDir + '/meta_policy_tmp';
  const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, data);
    const isrc = image.createImageSource(f.fd);
    for (const t of writes) {
      try {
        await isrc.modifyImageProperty(t.key as image.PropertyKey, t.value);
      } catch (e) {
        if (BuildProfile.DEBUG) {
          hilog.warn(0, 'Exif', 'policy write %{public}s failed %{public}s', t.key, JSON.stringify(e));
        }
      }
    }
    await isrc.release();
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    fs.readSync(f.fd, buf, { offset: 0 });
    return buf;
  } catch (e) {
    return data;
  } finally {
    fs.closeSync(f);
  }
}
