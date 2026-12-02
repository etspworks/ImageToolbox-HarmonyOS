// LUT filters: the source's LUT group presets are LUT512x512Filter(strength, R.drawable.lookup_*) (Trickle.applyLut =
// the GPUImage lookup: an 8 x 8 grid of 64 x 64 tiles). The lookup images are the source's drawables, copied to
// rawfile/luts. They are decoded here (main thread, cached) and handed to the filter worker as BGRA buffers.
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

// filter id -> lookup image (rawfile/luts/<name>.webp)
export const LUT_PRESETS: Map<string, string> = new Map<string, string>([
  ['Amatorka', 'lookup_amatorka'],
  ['BleachBypass', 'lookup_bleach_bypass'],
  ['Candlelight', 'lookup_candlelight'],
  ['Celluloid', 'lookup_celluloid'],
  ['Coffee', 'lookup_coffee'],
  ['DropBlues', 'lookup_drop_blues'],
  ['EdgyAmber', 'lookup_edgy_amber'],
  ['FallColors', 'lookup_fall_colors'],
  ['FilmStock50', 'lookup_filmstock_50'],
  ['FoggyNight', 'lookup_foggy_night'],
  ['GoldenForest', 'lookup_golden_forest'],
  ['Greenish', 'lookup_greenish'],
  ['Kodak', 'lookup_kodak'],
  ['MissEtikate', 'lookup_miss_etikate'],
  ['RetroYellow', 'lookup_retro_yellow'],
  ['SoftElegance', 'lookup_soft_elegance_1'],
  ['SoftEleganceVariant', 'lookup_soft_elegance_2']
]);

const cache: Map<string, ArrayBuffer> = new Map<string, ArrayBuffer>();

function ctx(): common.UIAbilityContext | undefined {
  return AppStorage.get<common.UIAbilityContext>('abilityContext');
}

// decodes encoded image bytes to a 512 x 512 BGRA buffer (the source scales the lookup to 512 x 512)
export async function lutBufferFromBytes(bytes: ArrayBuffer): Promise<ArrayBuffer | undefined> {
  try {
    const src = image.createImageSource(bytes);
    const pm = await src.createPixelMap({
      desiredSize: { width: 512, height: 512 },
      desiredPixelFormat: image.PixelMapFormat.BGRA_8888
    });
    const info = pm.getImageInfoSync();
    if (info.size.width !== 512 || info.size.height !== 512) {
      await pm.scale(512 / info.size.width, 512 / info.size.height);
    }
    const buf = new ArrayBuffer(512 * 512 * 4);
    pm.readPixelsSync({ pixels: buf, offset: 0, stride: 512 * 4, region: { size: { width: 512, height: 512 }, x: 0, y: 0 } });
    pm.release();
    src.release();
    return buf;
  } catch (e) {
    return undefined;
  }
}

// an ImageModel ('raw:<rawfile>' or a uri) as a w x h BGRA buffer (Displacement maps: loadBitmap scaled to the
// picture), undefined when it can't be read
export async function modelImage(model: string, w: number, h: number): Promise<ArrayBuffer | undefined> {
  if (model.length === 0) {
    return undefined;
  }
  try {
    let bytes: ArrayBuffer | undefined = undefined;
    if (model.startsWith('raw:')) {
      const c = ctx();
      if (c === undefined) {
        return undefined;
      }
      const raw = c.resourceManager.getRawFileContentSync(model.substring(4));
      bytes = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
    } else {
      bytes = readUriBytes(model);
    }
    if (bytes === undefined) {
      return undefined;
    }
    const src = image.createImageSource(bytes);
    const pm = await src.createPixelMap({
      desiredSize: { width: w, height: h },
      desiredPixelFormat: image.PixelMapFormat.BGRA_8888
    });
    const info = pm.getImageInfoSync();
    if (info.size.width !== w || info.size.height !== h) {
      await pm.scale(w / info.size.width, h / info.size.height);
    }
    const buf = new ArrayBuffer(w * h * 4);
    pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
    pm.release();
    src.release();
    return buf;
  } catch (e) {
    return undefined;
  }
}

// LUT512x512's ImageModel: 'raw:<rawfile path>' or a uri; loadBitmap(512).takeIf { aspect == 1 } - a non-square
// image leaves the picture unchanged
export async function modelLut(model: string): Promise<ArrayBuffer | undefined> {
  const hit = cache.get(model);
  if (hit !== undefined) {
    return hit;
  }
  let bytes: ArrayBuffer | undefined = undefined;
  try {
    if (model.startsWith('raw:')) {
      const c = ctx();
      if (c === undefined) {
        return undefined;
      }
      const raw = c.resourceManager.getRawFileContentSync(model.substring(4));
      bytes = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
    } else {
      const f = fs.openSync(model, fs.OpenMode.READ_ONLY);
      const st = fs.statSync(f.fd);
      const buf = new ArrayBuffer(st.size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      bytes = buf;
    }
  } catch (e) {
    return undefined;
  }
  try {
    const info = await image.createImageSource(bytes).getImageInfo();
    if (info.size.width !== info.size.height) {
      return undefined;
    }
  } catch (e) {
    return undefined;
  }
  const res = await lutBufferFromBytes(bytes);
  if (res !== undefined) {
    cache.set(model, res);
  }
  return res;
}

const cubeCache: Map<string, ArrayBuffer> = new Map<string, ArrayBuffer>();

function readUriBytes(uri: string): ArrayBuffer | undefined {
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const st = fs.statSync(f.fd);
    const buf = new ArrayBuffer(st.size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    return buf;
  } catch (e) {
    return undefined;
  }
}

// Trickle.applyCubeLut's .cube reader: LUT_3D_SIZE n, optional DOMAIN_MIN / DOMAIN_MAX, then n^3 "r g b" rows with
// red changing fastest. Packed for the worker as Float32 [n, minR, minG, minB, maxR, maxG, maxB, r, g, b, ...].
export function cubeLutData(uri: string): ArrayBuffer | undefined {
  if (uri.length === 0) {
    return undefined;
  }
  const hit = cubeCache.get(uri);
  if (hit !== undefined) {
    return hit;
  }
  const bytes = readUriBytes(uri);
  if (bytes === undefined) {
    return undefined;
  }
  const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes));
  let size = 0;
  const dmin: number[] = [0, 0, 0];
  const dmax: number[] = [1, 1, 1];
  const vals: number[] = [];
  for (const raw of text.split('\n')) {
    const line = raw.trim();
    if (line.length === 0 || line.startsWith('#')) {
      continue;
    }
    const parts = line.split(/\s+/);
    const head = parts[0].toUpperCase();
    if (head === 'LUT_3D_SIZE') {
      size = parseInt(parts[1]);
    } else if (head === 'DOMAIN_MIN' && parts.length >= 4) {
      dmin[0] = parseFloat(parts[1]);
      dmin[1] = parseFloat(parts[2]);
      dmin[2] = parseFloat(parts[3]);
    } else if (head === 'DOMAIN_MAX' && parts.length >= 4) {
      dmax[0] = parseFloat(parts[1]);
      dmax[1] = parseFloat(parts[2]);
      dmax[2] = parseFloat(parts[3]);
    } else if (parts.length >= 3 && !isNaN(parseFloat(parts[0]))) {
      vals.push(parseFloat(parts[0]), parseFloat(parts[1]), parseFloat(parts[2]));
    }
  }
  if (size < 2 || vals.length < size * size * size * 3) {
    return undefined;
  }
  const out = new Float32Array(7 + size * size * size * 3);
  out[0] = size;
  out[1] = dmin[0];
  out[2] = dmin[1];
  out[3] = dmin[2];
  out[4] = dmax[0];
  out[5] = dmax[1];
  out[6] = dmax[2];
  for (let i = 0; i < size * size * size * 3; i++) {
    out[7 + i] = vals[i];
  }
  const packed: ArrayBuffer = out.buffer as ArrayBuffer;
  cubeCache.set(uri, packed);
  return packed;
}

// LensCorrection's profile (LensProfile.fromJson: fisheye_params.camera_matrix 3x3, distortion_coeffs x4,
// calib_dimension / orig_dimension / output_dimension w, h) packed as Float64 [K(9), D(4), w, h]; undefined when the
// file is missing or not a valid profile
export function lensProfileData(uri: string): ArrayBuffer | undefined {
  if (uri.length === 0) {
    return undefined;
  }
  const bytes = readUriBytes(uri);
  if (bytes === undefined) {
    return undefined;
  }
  try {
    const json = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes))) as Record<string,
    Object>;
    const fp = json['fisheye_params'] as Record<string, Object> | undefined;
    if (fp === undefined || fp === null) {
      return undefined;
    }
    const k = fp['camera_matrix'] as number[][] | undefined;
    const dc = fp['distortion_coeffs'] as number[] | undefined;
    const dimOf = (key: string): Record<string, number> | undefined => {
      const o = json[key];
      return o !== undefined && o !== null && typeof o === 'object' ? o as Record<string, number> : undefined;
    };
    const dim = dimOf('calib_dimension') ?? dimOf('orig_dimension') ?? dimOf('output_dimension');
    if (k === undefined || k.length !== 3 || dc === undefined || dc.length !== 4 || dim === undefined) {
      return undefined;
    }
    const w = Number(dim['w']);
    const h = Number(dim['h']);
    if (!(w > 0 && h > 0)) {
      return undefined;
    }
    const out = new Float64Array(15);
    for (let i = 0; i < 3; i++) {
      if (k[i].length !== 3) {
        return undefined;
      }
      for (let j = 0; j < 3; j++) {
        out[i * 3 + j] = Number(k[i][j]);
      }
    }
    for (let i = 0; i < 4; i++) {
      out[9 + i] = Number(dc[i]);
    }
    out[13] = w;
    out[14] = h;
    return out.buffer as ArrayBuffer;
  } catch (e) {
    return undefined;
  }
}

// the lookup of a LUT preset filter id (undefined for other filters)
export async function presetLut(id: string): Promise<ArrayBuffer | undefined> {
  const name = LUT_PRESETS.get(id);
  if (name === undefined) {
    return undefined;
  }
  const hit = cache.get(name);
  if (hit !== undefined) {
    return hit;
  }
  const c = ctx();
  if (c === undefined) {
    return undefined;
  }
  try {
    const raw = c.resourceManager.getRawFileContentSync(`luts/${name}.webp`);
    const bytes = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength) as ArrayBuffer;
    const buf = await lutBufferFromBytes(bytes);
    if (buf !== undefined) {
      cache.set(name, buf);
    }
    return buf;
  } catch (e) {
    return undefined;
  }
}
