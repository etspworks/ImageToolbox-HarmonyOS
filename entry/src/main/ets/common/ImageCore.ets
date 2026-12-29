import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { fileIo as fs } from '@kit.CoreFileKit';
import { picker, fileUri } from '@kit.CoreFileKit';
import { bundleManager, common } from '@kit.AbilityKit';
import { applyMetadataSettings } from './Exif';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  encodeIcoFromPng, tiffContainer, TIFF_ADOBE_DEFLATE, TIFF_DEFLATE, TIFF_JPEG, TIFF_LZW, TIFF_PACKBITS
} from './Encoders';
import { zlib } from '@kit.BasicServicesKit';
import { encodeRawAsync } from './EncodeTask';
import { PNG_LOSSY, PNG_OXI, PNG_QUANT } from './PngEncoder';
import { encodePngVariant } from './PngTask';
import { resampleTo } from './Resample';
import { DecodeFailure, OverwriteResult, showFailureToast, showToast } from './Toast';
import { CUSTOM_NAME, forgetOneTimeLocation, OneTimeTarget, recordOneTimeLocation } from './OneTimeSave';
import { Logger } from './Logger';
import { showConfetti } from './Confetti';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from './Settings';
import { tr } from './Strings';
import { K_PICKER_MODE } from './Picker';
import { skippedImagesHost } from './SkippedImages';
import { keepAliveStart, keepAliveStop } from './KeepAlive';

export class ImageFormatInfo {
  // group title shown on the format chip (ImageFormatGroup.title)
  title: string;
  mime: string;
  ext: string;
  canChangeQuality: boolean;
  // compression type inside the group (ImageFormat.Png.Lossless/Lossy/OxiPNG/ImageQuant): 0 = plain encoder
  variant: number = 0;
  variantTitle: string = '';

  constructor(title: string, mime: string, ext: string, canChangeQuality: boolean, variant: number = 0,
    variantTitle: string = '') {
    this.title = title;
    this.mime = mime;
    this.ext = ext;
    this.canChangeQuality = canChangeQuality;
    this.variant = variant;
    this.variantTitle = variantTitle;
  }
}

// Params of the PNG compression types (Quality.PngLossy(maxColors 512, compressionLevel 7), OxiPNG effort,
// Quality.PngQuant(quality 85)); edited by the format selector's quality card
@ObservedV2
export class PngParams {
  @Trace lossyColors: number = 512;
  @Trace lossyEffort: number = 7;
  @Trace oxiEffort: number = 6;
  @Trace quantQuality: number = 85;
  // Quality.PngQuant(speed = 3, maxColors = 512)
  @Trace quantSpeed: number = 3;
  @Trace quantColors: number = 512;
  // Quality.Tiff(compressionScheme = 5): the TiffCompressionScheme ordinal (5 = JPEG)
  @Trace tiffScheme: number = 5;
}

export const pngParams: PngParams = new PngParams();

// ImageFormatGroup entries in the source's order: the ImagePacker ones plus the app's own encoders (Encoders.ets,
// PngEncoder.ets). AVIF, JXL and JPEG 2000 have no encoder on HarmonyOS. PNG is one chip with the four compression
// types (the first one is the group's default).
// The JPG group also has JPEG (.jpeg), TIFF has TIF and TIFF, HEIC has HEIC Lossy / HEIF Lossy (the system encoder);
// MozJPEG, Jpegli, WEBP Lossless and the lossless HEIC/HEIF/VVC types have no encoder here (as in Compression Lab).
// The extra types sit at the end so the indices used by the tools (0 = JPG, 1 = PNG Lossless) stay put; within
// each group the array order is still the source order.
export const FORMATS: ImageFormatInfo[] = [
  new ImageFormatInfo('JPG', 'image/jpeg', 'jpg', true, 0, 'JPG'),
  new ImageFormatInfo('PNG', 'image/png', 'png', false, 0, 'PNG Lossless'),
  new ImageFormatInfo('PNG', 'image/png', 'png', false, PNG_LOSSY, 'PNG Lossy'),
  new ImageFormatInfo('PNG', 'image/png', 'png', false, PNG_OXI, 'OxiPNG'),
  new ImageFormatInfo('PNG', 'image/png', 'png', false, PNG_QUANT, 'ImageQuant'),
  new ImageFormatInfo('WEBP', 'image/webp', 'webp', true),
  new ImageFormatInfo('HEIC', 'image/heic', 'heic', true, 0, 'HEIC Lossy'),
  new ImageFormatInfo('BMP', 'image/bmp', 'bmp', false),
  new ImageFormatInfo('TIFF', 'image/tiff', 'tif', false, 0, 'TIF'),
  new ImageFormatInfo('QOI', 'image/qoi', 'qoi', false),
  new ImageFormatInfo('ICO', 'image/x-icon', 'ico', false),
  new ImageFormatInfo('GIF', 'image/gif', 'gif', false),
  new ImageFormatInfo('JPG', 'image/jpeg', 'jpeg', true, 0, 'JPEG'),
  new ImageFormatInfo('HEIC', 'image/heic', 'heif', true, 0, 'HEIF Lossy'),
  new ImageFormatInfo('TIFF', 'image/tiff', 'tiff', false, 0, 'TIFF'),
];

// ImageFormat.title: the compression type's name (PNG Lossy, HEIC Lossy, TIF) or, for one-type groups, the group's
export function formatName(f: ImageFormatInfo): string {
  return f.variantTitle.length > 0 ? f.variantTitle : f.title;
}

// ImageFormatGroup.entries flattened (ImageFormat entries in the source's order): the Settings default format chips
const GROUP_ORDER: string[] = ['JPG', 'PNG', 'WEBP', 'AVIF', 'HEIC', 'JXL', 'BMP', 'JPEG 2000', 'TIFF', 'QOI', 'ICO', 'GIF'];
export const FORMATS_SOURCE_ORDER: ImageFormatInfo[] = GROUP_ORDER.reduce((acc: ImageFormatInfo[], g: string) =>
  acc.concat(FORMATS.filter((f: ImageFormatInfo) => f.title === g)), []);

// DEFAULT_IMAGE_FORMAT holds a format name; older builds stored the group title, read as the group's first format
export function formatByName(name: string): ImageFormatInfo | undefined {
  if (name.length === 0) {
    return undefined;
  }
  return FORMATS.find((f: ImageFormatInfo) => formatName(f) === name) ??
  FORMATS.find((f: ImageFormatInfo) => f.title === name);
}

// the chip that shows as selected for a stored DEFAULT_IMAGE_FORMAT value ('' = Auto)
export function defaultFormatName(stored: string): string {
  const f = formatByName(stored);
  return f !== undefined ? formatName(f) : '';
}

// one entry per chip (the group's first compression type)
export function formatGroups(list: ImageFormatInfo[]): ImageFormatInfo[] {
  return list.filter((f: ImageFormatInfo, i: number) => list.findIndex((g: ImageFormatInfo) => g.title === f.title) === i);
}

// the compression types of a group (more than one only for PNG)
export function formatVariants(list: ImageFormatInfo[], group: string): ImageFormatInfo[] {
  return list.filter((f: ImageFormatInfo) => f.title === group);
}

// the last format a result was encoded with: the usage statistics count saves by the format's title
// (ImageSaveTarget.imageFormat.title, e.g. "PNG Lossless"), not by the file extension
let lastEncodedFormat: ImageFormatInfo | undefined = undefined;
let lastEncodedQuality: number = 100;

export function noteEncodedFormat(fmt: ImageFormatInfo): void {
  lastEncodedFormat = fmt;
}

// the format / quality of the last encodeFormat call (the metadata line of tools that pass no ImageInfo)
export function lastEncoded(): ImageFormatInfo | undefined {
  return lastEncodedFormat;
}

export function lastEncodedQualityValue(): number {
  return lastEncodedQuality;
}

function savedFormatLabel(name: string): string {
  const ext = extOf(name).toLowerCase();
  const f = lastEncodedFormat;
  if (f !== undefined && f.ext === ext) {
    return f.variantTitle.length > 0 ? f.variantTitle : f.title;
  }
  return ext;
}

// encode with the format's own compression type
export async function encodeFormat(pm: image.PixelMap, fmt: ImageFormatInfo, quality: number): Promise<ArrayBuffer> {
  lastEncodedFormat = fmt;
  lastEncodedQuality = quality;
  if (fmt.variant !== 0) {
    pm = withBackground(pm, fmt.mime);
  }
  if (fmt.variant === PNG_LOSSY) {
    return encodePngVariant(pm, PNG_LOSSY, pngParams.lossyColors, pngParams.lossyEffort, 100);
  }
  if (fmt.variant === PNG_OXI) {
    return encodePngVariant(pm, PNG_OXI, 256, pngParams.oxiEffort, 100);
  }
  if (fmt.variant === PNG_QUANT) {
    return encodePngVariant(pm, PNG_QUANT, pngParams.quantColors, pngParams.quantSpeed, pngParams.quantQuality);
  }
  return encode(pm, fmt.mime, quality);
}

export function formatForExt(ext: string): ImageFormatInfo {
  const e = ext.toLowerCase();
  const exact = FORMATS.find((f: ImageFormatInfo) => f.ext === e);
  if (exact !== undefined) {
    return exact;
  }
  for (const f of FORMATS) {
    if (f.ext === e || (e === 'jpeg' && f.ext === 'jpg') || (e === 'heif' && f.ext === 'heic') ||
      (e === 'tif' && f.ext === 'tiff')) {
      return f;
    }
  }
  return FORMATS[0];
}

export class LoadedImage {
  uri: string = '';
  name: string = '';
  ext: string = '';
  size: number = 0;
  width: number = 0;
  height: number = 0;
  pixelMap?: image.PixelMap;
}

export function fileNameOf(uri: string): string {
  const parts = decodeURIComponent(uri).split('/');
  return parts[parts.length - 1];
}

export function extOf(name: string): string {
  const i = name.lastIndexOf('.');
  return i >= 0 ? name.substring(i + 1).toLowerCase() : '';
}

export async function loadImage(uri: string): Promise<LoadedImage> {
  const res = new LoadedImage();
  res.uri = uri;
  res.name = fileNameOf(uri);
  res.ext = extOf(res.name);
  const file: fs.File = await fs.open(uri, fs.OpenMode.READ_ONLY);
  try {
    res.size = (await fs.stat(file.fd)).size;
    const src = image.createImageSource(file.fd);
    if (src === undefined || src === null) {
      throw new DecodeFailure();
    }
    let info: image.ImageInfo;
    try {
      info = await src.getImageInfo();
      res.width = info.size.width;
      res.height = info.size.height;
      res.pixelMap = await src.createPixelMap({ editable: true });
    } catch (e) {
      src.release();
      throw new DecodeFailure();
    }
    const pmInfo = res.pixelMap.getImageInfoSync();
    if (pmInfo.size.width > 0) {
      res.width = pmInfo.size.width;
      res.height = pmInfo.size.height;
    }
    await src.release();
  } finally {
    await fs.close(file);
  }
  return res;
}

export async function transform(src: image.PixelMap, width: number, height: number, rotation: number,
  flipH: boolean): Promise<image.PixelMap> {
  const info = await src.getImageInfo();
  // copy
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const pm = await image.createPixelMap(buf, {
    size: { width: info.size.width, height: info.size.height },
    srcPixelFormat: info.pixelFormat,
    pixelFormat: info.pixelFormat,
    editable: true
  });
  if (rotation % 360 !== 0) {
    await pm.rotate(rotation);
  }
  if (flipH) {
    await pm.flip(true, false);
  }
  const cur = await pm.getImageInfo();
  if (width > 0 && height > 0 && (cur.size.width !== width || cur.size.height !== height)) {
    await pm.scale(width / cur.size.width, height / cur.size.height);
  }
  return pm;
}

// settings: backgroundForNoAlphaImageFormats (ARGB, default black) and enableBackgroundColorForAlphaFormats
export const K_BG_COLOR_NA = 'BACKGROUND_COLOR_FOR_NA_FORMATS';
export const K_BG_COLOR_ALPHA = 'ENABLE_BACKGROUND_COLOR_FOR_ALPHA_FORMATS';
const NON_ALPHA_MIMES: string[] = ['image/jpeg', 'image/bmp', 'image/tiff'];

export function backgroundForNoAlpha(): number {
  return appSettings.getNum(K_BG_COLOR_NA, 0xFF000000) >>> 0;
}

// a format outside ImageFormat.alphaContainedEntries (JPG, BMP, TIFF)
export function isNonAlphaMime(mime: string): boolean {
  return NON_ALPHA_MIMES.indexOf(mime) >= 0;
}

// AndroidImageCompressor.compress: Trickle.drawColorBehind(backgroundForNoAlphaImageFormats) for a format without
// alpha, or for every format when enableBackgroundColorForAlphaFormats
function withBackground(pm: image.PixelMap, mime: string): image.PixelMap {
  if (!isNonAlphaMime(mime) && !appSettings.getBool(K_BG_COLOR_ALPHA, false)) {
    return pm;
  }
  const c = backgroundForNoAlpha();
  const s = pm.getImageInfoSync().size;
  const out = image.createPixelMapSync({
    size: { width: Math.max(1, s.width), height: Math.max(1, s.height) },
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
  const canvas = new drawing.Canvas(out);
  canvas.drawColor({ alpha: (c >>> 24) & 0xff, red: (c >>> 16) & 0xff, green: (c >>> 8) & 0xff, blue: c & 0xff });
  canvas.drawImage(pm, 0, 0);
  return out;
}

// TiffSaver with Quality.Tiff.compressionScheme: none / LZW / PackBits in the worker, Deflate (zlib, tag 32946 or
// Adobe 8) and JPEG (one baseline JPEG strip, YCbCr 2 x 2) here
async function encodeTiffScheme(pm: image.PixelMap, scheme: number): Promise<ArrayBuffer> {
  if (scheme === TIFF_LZW) {
    return encodeRawAsync(pm, 'tiff-lzw');
  }
  if (scheme === TIFF_PACKBITS) {
    return encodeRawAsync(pm, 'tiff-packbits');
  }
  const s = pm.getImageInfoSync().size;
  if (scheme === TIFF_DEFLATE || scheme === TIFF_ADOBE_DEFLATE) {
    const raw = new Uint8Array(await encodeRawAsync(pm, 'rgba'));
    const z = zlib.createZipSync();
    const bound = await z.compressBound(raw.length);
    const dest = new ArrayBuffer(bound);
    const r = await z.compress(dest, raw.buffer as ArrayBuffer, raw.length);
    return tiffContainer(s.width, s.height, 4, new Uint8Array(dest, 0, r.destLen),
      scheme === TIFF_DEFLATE ? 32946 : 8, 2);
  }
  if (scheme === TIFF_JPEG) {
    const packer = image.createImagePacker();
    const jpg = await packer.packToData(pm, { format: 'image/jpeg', quality: 75 });
    await packer.release();
    return tiffContainer(s.width, s.height, 3, new Uint8Array(jpg), 7, 6);
  }
  return encodeRawAsync(pm, 'tiff');
}

export async function encode(pm: image.PixelMap, mime: string, quality: number): Promise<ArrayBuffer> {
  pm = withBackground(pm, mime);
  // own encoders: in a TaskPool worker (EncodeTask)
  if (mime === 'image/bmp') {
    return encodeRawAsync(pm, 'bmp');
  }
  if (mime === 'image/tiff') {
    return encodeTiffScheme(pm, pngParams.tiffScheme);
  }
  if (mime === 'image/qoi') {
    return encodeRawAsync(pm, 'qoi');
  }
  if (mime === 'image/gif') {
    return encodeRawAsync(pm, 'gif');
  }
  if (mime === 'image/x-icon') {
    // ICO entries are at most 256 x 256
    const info = pm.getImageInfoSync();
    const k = Math.min(1, 256 / Math.max(info.size.width, info.size.height));
    let src = pm;
    if (k < 1) {
      src = await transform(pm, Math.max(1, Math.round(info.size.width * k)),
        Math.max(1, Math.round(info.size.height * k)), 0, false);
    }
    const si = src.getImageInfoSync();
    const png = await encode(src, 'image/png', 100);
    return encodeIcoFromPng(png, si.size.width, si.size.height);
  }
  const packer = image.createImagePacker();
  const data = await packer.packToData(pm, { format: mime, quality: Math.round(quality) });
  await packer.release();
  return data;
}

// FilenameBehavior.Overwrite: results are written over the picked files instead of a save dialog
export function overwriteMode(): boolean {
  return appSettings.getStr('FILENAME_BEHAVIOR', '') === 'Overwrite';
}

function canOverwrite(originals?: string[]): boolean {
  return overwriteMode() && originals !== undefined && originals.length > 0 &&
  originals.every((u: string) => u.length > 0 && u.indexOf('://') > 0);
}

// AndroidFileController: openFileDescriptor(originalUri, WriteTruncate); without write access the picker mode
// is switched to File explorer and "use the Explorer image source" is reported
function overwriteOriginal(uri: string, data: ArrayBuffer): void {
  let f: fs.File;
  try {
    f = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  } catch (e) {
    appSettings.put(K_PICKER_MODE, 3);
    throw new Error(tr('overwrite_file_requirements'));
  }
  try {
    fs.writeSync(f.fd, data);
  } finally {
    fs.closeSync(f);
  }
  appSettings.registerSuccessfulSave(data.byteLength, savedFormatLabel(fileNameOf(uri)));
  OverwriteResult.names.push(fileNameOf(uri));
}

let appVersion: string = '';

function versionString(): string {
  if (appVersion.length === 0) {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      appVersion = `${info.versionName} (${info.versionCode})`;
    } catch (e) {
      appVersion = '?';
    }
  }
  return appVersion;
}

// the metadata settings (ALWAYS_CLEAR_EXIF, KEEP_DATE_TIME, ADD_IMAGETOOLBOX_METADATA) applied to every saved file
async function metadataPolicy(context: common.UIAbilityContext, name: string, data: ArrayBuffer,
  original?: string): Promise<ArrayBuffer> {
  return applyMetadataSettings(context, data, name, original, appSettings.getBool('ALWAYS_CLEAR_EXIF', false),
    appSettings.getBool('KEEP_DATE_TIME', false), appSettings.getBool('ADD_IMAGETOOLBOX_METADATA', false),
    versionString());
}

function withMetadataPolicy(context: common.UIAbilityContext, names: string[],
  produce: (index: number) => Promise<ArrayBuffer>, originals?: string[]): (index: number) => Promise<ArrayBuffer> {
  return async (i: number): Promise<ArrayBuffer> => {
    const d = await produce(i);
    const original = originals !== undefined && i < originals.length ? originals[i] : undefined;
    return metadataPolicy(context, names[i] ?? '', d, original);
  };
}

// writes a saved result and counts it in the usage statistics (registerSuccessfulSave)
function writeSaved(uri: string, name: string, data: ArrayBuffer): void {
  const f = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, data);
  } finally {
    fs.closeSync(f);
  }
  appSettings.registerSuccessfulSave(data.byteLength, savedFormatLabel(name));
}

// The output folder chosen in Settings (saveFolder): files go straight into it while the app may write there (the
// picked folder's grant lasts for the session); otherwise the setting is cleared (the source does the same when
// the folder is gone) and the system save dialog is used.
function folderTargets(names: string[]): string[] | undefined {
  const folder = appSettings.getStr('saveFolder', '');
  if (folder.length === 0) {
    return undefined;
  }
  try {
    const res: string[] = [];
    // the picked folder's grant covers its path: new files are made through the path, then used by uri
    const dir = new fileUri.FileUri(folder).path;
    for (const name of names) {
      const dot = name.lastIndexOf('.');
      const base = dot > 0 ? name.substring(0, dot) : name;
      const ext = dot > 0 ? name.substring(dot) : '';
      let fname = name;
      let n = 1;
      const exists = (p: string): boolean => {
        try {
          return fs.accessSync(p);
        } catch (e) {
          return false;
        }
      };
      while (exists(`${dir}/${fname}`) || res.indexOf(`${folder}/${encodeURIComponent(fname)}`) >= 0) {
        fname = `${base}(${n})${ext}`;
        n++;
      }
      const f = fs.openSync(`${dir}/${fname}`, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      fs.closeSync(f);
      res.push(`${folder}/${encodeURIComponent(fname)}`);
    }
    const d = decodeURIComponent(folder);
    OverwriteResult.folder = d.substring(d.lastIndexOf('/') + 1);
    OverwriteResult.fileName = res.length === 1 ? decodeURIComponent(res[0].substring(res[0].lastIndexOf('/') + 1)) : '';
    return res;
  } catch (e) {
    Logger.log('FileController', `output folder not writable: ${(e as Error).message} (${(e as BusinessError).code})`,
      'Warn');
    appSettings.remove('saveFolder');
    return undefined;
  }
}

function pathExists(p: string): boolean {
  try {
    return fs.accessSync(p);
  } catch (e) {
    return false;
  }
}

function parentUriOf(uri: string): string {
  const i = uri.lastIndexOf('/');
  return i > 0 ? uri.substring(0, i) : uri;
}

// a folder the user grants once through the folder picker (opened at that folder): the source's
// RecoverableSecurityException / write-permission request
async function requestFolderAccess(context: common.UIAbilityContext, folderUri: string): Promise<boolean> {
  try {
    const opts = new picker.DocumentSelectOptions();
    opts.selectMode = picker.DocumentSelectMode.FOLDER;
    opts.defaultFilePathUri = folderUri;
    const res = await new picker.DocumentViewPicker(context).select(opts);
    return res.length > 0;
  } catch (e) {
    return false;
  }
}

function createIn(folderUri: string, name: string, taken: string[]): string {
  const dir = new fileUri.FileUri(folderUri).path;
  const dot = name.lastIndexOf('.');
  const base = dot > 0 ? name.substring(0, dot) : name;
  const ext = dot > 0 ? name.substring(dot) : '';
  let fname = name;
  let n = 1;
  while (pathExists(`${dir}/${fname}`) || taken.indexOf(`${folderUri}/${encodeURIComponent(fname)}`) >= 0) {
    fname = `${base}(${n})${ext}`;
    n++;
  }
  const f = fs.openSync(`${dir}/${fname}`, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
  fs.closeSync(f);
  return `${folderUri}/${encodeURIComponent(fname)}`;
}

// saveToOriginalFolder: each output next to its source file. Picked documents only: gallery photos have no
// folder an app can write into, so they use the normal target.
async function originalFolderTargets(context: common.UIAbilityContext, names: string[],
  originals?: string[]): Promise<string[] | undefined> {
  if (!appSettings.getBool('SAVE_TO_ORIGINAL_FOLDER', false) || originals === undefined ||
    originals.length !== names.length || originals.some((u: string) => !u.startsWith('file://docs/'))) {
    return undefined;
  }
  const res: string[] = [];
  const granted: string[] = [];
  for (let i = 0; i < names.length; i++) {
    const folder = parentUriOf(originals[i]);
    try {
      res.push(createIn(folder, names[i], res));
    } catch (e) {
      if (granted.indexOf(folder) >= 0 || !(await requestFolderAccess(context, folder))) {
        return undefined;
      }
      granted.push(folder);
      try {
        res.push(createIn(folder, names[i], res));
      } catch (e2) {
        return undefined;
      }
    }
  }
  const first = decodeURIComponent(parentUriOf(originals[0]));
  OverwriteResult.folder = first.substring(first.lastIndexOf('/') + 1);
  return res;
}

function deleteOne(uri: string): boolean {
  if (!uri.startsWith('file://docs/')) {
    return false;
  }
  const p = new fileUri.FileUri(uri).path;
  try {
    if (!pathExists(p)) {
      return true;
    }
    fs.unlinkSync(p);
    return true;
  } catch (e) {
    return !pathExists(p);
  }
}

// deleteOriginalsAfterSave: only the sources that were saved successfully; the result toast is the source's
// FileControllerEvent.OriginalFilesDeleteResult
async function deleteOriginalsAfterSave(context: common.UIAbilityContext, originals: string[],
  outputs: string[]): Promise<void> {
  if (!appSettings.getBool('DELETE_ORIGINALS_AFTER_SAVE', false) || originals.length === 0) {
    return;
  }
  let deleted = 0;
  let failed = 0;
  const granted: string[] = [];
  for (const u of originals) {
    if (outputs.indexOf(u) >= 0) {
      continue;
    }
    let ok = deleteOne(u);
    if (!ok && u.startsWith('file://docs/')) {
      const folder = parentUriOf(u);
      if (granted.indexOf(folder) < 0 && await requestFolderAccess(context, folder)) {
        granted.push(folder);
      }
      ok = deleteOne(u);
    }
    if (ok) {
      deleted++;
    } else {
      failed++;
    }
  }
  if (deleted + failed > 0) {
    const msg = failed === 0 ? tr('original_files_deleted', deleted) :
      (deleted === 0 ? tr('original_files_delete_failed', failed) :
      tr('original_files_delete_result', deleted, failed));
    setTimeout(() => showToast(msg, 'Outlined.Delete'), 2500);
  }
}

// a folder picked in the one-time save dialog: the files go into it (asking for access again when the grant of an
// earlier session is gone); a folder that can't be used any more leaves the list (no_such_directory)
async function oneTimeFolderTargets(context: common.UIAbilityContext, names: string[],
  folder: string): Promise<string[]> {
  const make = (): string[] => {
    const res: string[] = [];
    for (const n of names) {
      res.push(createIn(folder, n, res));
    }
    return res;
  };
  let res: string[] | undefined = undefined;
  try {
    res = make();
  } catch (e) {
    if (await requestFolderAccess(context, folder)) {
      try {
        res = make();
      } catch (e2) {
        res = undefined;
      }
    }
  }
  const d = decodeURIComponent(folder);
  if (res === undefined) {
    forgetOneTimeLocation(folder);
    showFailureToast(tr('no_such_directory', d.substring(d.indexOf('/', 'file://'.length))));
    return [];
  }
  recordOneTimeLocation(folder);
  OverwriteResult.folder = d.substring(d.lastIndexOf('/') + 1);
  OverwriteResult.fileName = res.length === 1 ? decodeURIComponent(res[0].substring(res[0].lastIndexOf('/') + 1)) : '';
  return res;
}

async function saveTargets(context: common.UIAbilityContext, names: string[],
  originals?: string[]): Promise<string[]> {
  OverwriteResult.folder = '';
  OverwriteResult.fileName = '';
  const once = OneTimeTarget.take();
  const nextToOriginals = await originalFolderTargets(context, names, originals);
  if (nextToOriginals !== undefined) {
    return nextToOriginals;
  }
  if (once.length > 0 && once !== CUSTOM_NAME) {
    return oneTimeFolderTargets(context, names, once);
  }
  const direct = once === CUSTOM_NAME ? undefined : folderTargets(names);
  if (direct !== undefined) {
    return direct;
  }
  const opts = new picker.DocumentSaveOptions();
  opts.newFileNames = names;
  const picked = await new picker.DocumentViewPicker(context).save(opts);
  // one file picked in the save dialog = the source's "isFile" case (saved_to_custom); several files go into the
  // folder chosen in the dialog -> "Saved to <folder> folder"
  if (names.length > 1 && picked.length > 0) {
    const d = decodeURIComponent(picked[0]);
    const parent = d.substring(0, d.lastIndexOf('/'));
    OverwriteResult.folder = parent.substring(parent.lastIndexOf('/') + 1);
  }
  return picked;
}

// CopyToClipboardMode (AndroidFileController.saveImpl): 0 Disabled, 1 Enabled.WithoutSaving, 2 Enabled.WithSaving.
// Enabled: the saved bytes go to the clipboard as an image; WithoutSaving: nothing is written ("Copied").
function clipboardMode(): number {
  return appSettings.getNum('COPY_TO_CLIPBOARD_MODE', 0);
}

async function copySavedToClipboard(data: ArrayBuffer): Promise<void> {
  try {
    const src = image.createImageSource(data);
    const pm = await src.createPixelMap();
    await src.release();
    await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pm));
  } catch (e) {
  }
}

// Writes data to a file the user chose in the system save dialog; returns the uri or ''
// (original: the picked file, written over in Overwrite mode)
export async function saveWithPicker(context: common.UIAbilityContext, fileName: string,
  data: ArrayBuffer, original?: string): Promise<string> {
  data = await metadataPolicy(context, fileName, data, original);
  const clipMode = clipboardMode();
  if (clipMode !== 0) {
    await copySavedToClipboard(data);
    if (clipMode === 1) {
      OverwriteResult.copiedOnly = true;
      return 'clipboard://' + fileName;
    }
  }
  if (original !== undefined && canOverwrite([original])) {
    OverwriteResult.names = [];
    overwriteOriginal(original, data);
    return original;
  }
  const uris = await saveTargets(context, [fileName], original !== undefined ? [original] : undefined);
  if (uris.length === 0) {
    return '';
  }
  writeSaved(uris[0], fileName, data);
  if (original !== undefined) {
    await deleteOriginalsAfterSave(context, [original], uris);
  }
  return uris[0];
}

// One save dialog for several files; returns how many were written
export async function saveManyWithPicker(context: common.UIAbilityContext, names: string[],
  produce: (index: number) => Promise<ArrayBuffer>, originals?: string[]): Promise<number> {
  produce = withMetadataPolicy(context, names, produce, originals);
  const clipMode = clipboardMode();
  if (clipMode !== 0) {
    const inner = produce;
    produce = async (i: number): Promise<ArrayBuffer> => {
      const d = await inner(i);
      await copySavedToClipboard(d);
      return d;
    };
    if (clipMode === 1) {
      for (let i = 0; i < names.length; i++) {
        await produce(i);
      }
      OverwriteResult.copiedOnly = names.length > 0;
      return names.length;
    }
  }
  if (canOverwrite(originals) && originals!.length === names.length) {
    OverwriteResult.names = [];
    for (let i = 0; i < originals!.length; i++) {
      overwriteOriginal(originals![i], await produce(i));
    }
    return originals!.length;
  }
  const own = originals !== undefined && originals.length === names.length ? originals : undefined;
  const uris = await saveTargets(context, names, own);
  let n = 0;
  for (let i = 0; i < uris.length; i++) {
    const data = await produce(i);
    writeSaved(uris[i], names[i] ?? fileNameOf(uris[i]), data);
    n++;
  }
  if (own !== undefined && n > 0) {
    await deleteOriginalsAfterSave(context, own.slice(0, n), uris);
  }
  return n;
}

// Writes data into the app cache; returns its file:// uri (used for share, edit in another tool)
export function writeCache(context: common.UIAbilityContext, fileName: string, data: ArrayBuffer): string {
  const dir = context.cacheDir + '/out';
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir);
  }
  const path = dir + '/' + fileName;
  const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(f.fd, data);
  fs.closeSync(f);
  return fileUri.getUriFromPath(path);
}

// Opens the system share sheet with several files (source: shareBitmaps / shareUris)
export async function shareUris(context: common.UIAbilityContext, uris: string[], mime: string): Promise<void> {
  if (uris.length === 0) {
    return;
  }
  const typeId = utd.getUniformDataTypeByMIMEType(mime);
  const data = new systemShare.SharedData({ utd: typeId, uri: uris[0] });
  for (let i = 1; i < uris.length; i++) {
    data.addRecord({ utd: typeId, uri: uris[i] });
  }
  const controller = new systemShare.ShareController(data);
  await controller.show(context, {
    previewMode: systemShare.SharePreviewMode.DEFAULT,
    selectionMode: uris.length > 1 ? systemShare.SelectionMode.BATCH : systemShare.SelectionMode.SINGLE
  });
}

// Puts an image on the system clipboard (source: Clipboard.copy(uri))
export async function copyImageToClipboard(pm: image.PixelMap): Promise<void> {
  const data = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pm);
  await pasteboard.getSystemPasteboard().setData(data);
  // Clipboard.copy(uri) onSuccess: confetti
  showConfetti();
}

// Save dialog for several files with progress + cancel (source: LoadingDialog done/left + cancelSaving)
export class SaveProgress {
  cancelled: boolean = false;
  onProgress: (done: number, total: number) => void = () => {
  };
}

// ImageSaveTarget.canSkipIfLarger + ALLOW_SKIP_IF_LARGER: an output larger than its original file is not written
// (SaveResult.Skipped -> "skipped_saving" toast, Info icon, short)
function skipIfLarger(sizes: number[] | undefined, i: number, data: ArrayBuffer): boolean {
  return sizes !== undefined && i < sizes.length && sizes[i] > 0 && data.byteLength > sizes[i] &&
  appSettings.getBool('ALLOW_SKIP_IF_LARGER', false);
}

function removeEmptyTarget(uri: string): void {
  try {
    const p = new fileUri.FileUri(uri).path;
    if (fs.statSync(p).size === 0) {
      fs.unlinkSync(p);
    }
  } catch (e) {
  }
}

// AndroidFileController + KeepAliveService: the batch keeps running while the app is in the background (a
// continuous task with the system's notification, see KeepAlive.ets)
export async function saveManyWithProgress(context: common.UIAbilityContext, names: string[],
  produce: (index: number) => Promise<ArrayBuffer>, progress: SaveProgress, originals?: string[],
  originalSizes?: number[]): Promise<number> {
  await keepAliveStart(context);
  try {
    return await saveManyWithProgressImpl(context, names, produce, progress, originals, originalSizes);
  } finally {
    keepAliveStop(context);
  }
}

async function saveManyWithProgressImpl(context: common.UIAbilityContext, names: string[],
  produce: (index: number) => Promise<ArrayBuffer>, progress: SaveProgress, originals?: string[],
  originalSizes?: number[]): Promise<number> {
  produce = withMetadataPolicy(context, names, produce, originals);
  let skipped = 0;
  const skippedUris: string[] = [];
  // SaveResultHandler: one result -> "skipped_saving", several -> "skipped_saving_count"; both open the
  // skipped-images sheet (AppSkippedImagesHost) with the originals
  const reportSkipped = () => {
    if (skipped > 0) {
      showToast(names.length === 1 ? tr('skipped_saving') : tr('skipped_saving_count', `${skipped}`),
        'Outlined.Info');
      skippedImagesHost.show(skippedUris);
    }
  };
  const noteSkipped = (i: number) => {
    skipped++;
    if (originals !== undefined && i < originals.length) {
      skippedUris.push(originals[i]);
    }
  };
  const clipMode = clipboardMode();
  if (clipMode !== 0) {
    const inner = produce;
    produce = async (i: number): Promise<ArrayBuffer> => {
      const d = await inner(i);
      await copySavedToClipboard(d);
      return d;
    };
    if (clipMode === 1) {
      let done = 0;
      progress.onProgress(0, names.length);
      for (let i = 0; i < names.length; i++) {
        await new Promise<void>((resolve: () => void) => setTimeout(resolve, 120));
        if (progress.cancelled) {
          break;
        }
        await produce(i);
        done++;
        progress.onProgress(done, names.length);
      }
      OverwriteResult.copiedOnly = done > 0;
      return done;
    }
  }
  if (canOverwrite(originals) && originals!.length === names.length) {
    OverwriteResult.names = [];
    progress.onProgress(0, originals!.length);
    let done = 0;
    for (let i = 0; i < originals!.length; i++) {
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 120));
      if (progress.cancelled) {
        break;
      }
      const d = await produce(i);
      if (skipIfLarger(originalSizes, i, d)) {
        noteSkipped(i);
      } else {
        overwriteOriginal(originals![i], d);
        done++;
      }
      progress.onProgress(done + skipped, originals!.length);
    }
    reportSkipped();
    return done;
  }
  const uris = await saveTargets(context, names, originals);
  let n = 0;
  const written: string[] = [];
  progress.onProgress(0, uris.length);
  for (let i = 0; i < uris.length; i++) {
    // let the UI thread draw the progress and take a tap on the loading dialog (Wait / Cancel) between files
    await new Promise<void>((resolve: () => void) => setTimeout(resolve, 120));
    if (progress.cancelled) {
      break;
    }
    const data = await produce(i);
    if (skipIfLarger(originalSizes, i, data)) {
      noteSkipped(i);
      removeEmptyTarget(uris[i]);
    } else {
      writeSaved(uris[i], names[i] ?? fileNameOf(uris[i]), data);
      written.push(originals !== undefined ? originals[i] : '');
      n++;
    }
    progress.onProgress(n + skipped, uris.length);
  }
  if (originals !== undefined && n > 0) {
    await deleteOriginalsAfterSave(context, written, uris);
  }
  reportSkipped();
  return n;
}

// Writes to the app cache and opens the system share sheet
export async function shareData(context: common.UIAbilityContext, fileName: string, data: ArrayBuffer,
  mime: string): Promise<void> {
  const path = context.cacheDir + '/' + fileName;
  const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(f.fd, data);
  fs.closeSync(f);
  const typeId = utd.getUniformDataTypeByMIMEType(mime);
  const shareData = new systemShare.SharedData({
    utd: typeId,
    uri: fileUri.getUriFromPath(path)
  });
  const controller = new systemShare.ShareController(shareData);
  await controller.show(context, {
    previewMode: systemShare.SharePreviewMode.DEFAULT,
    selectionMode: systemShare.SelectionMode.SINGLE
  });
}

// Port of AndroidWeightImageScaler.scaleByMaxBytes
export async function scaleByMaxBytes(src: image.PixelMap, fmt: ImageFormatInfo, maxBytes: number,
  saveIfSmaller: boolean, scaleMode?: number, colorSpace?: number): Promise<ArrayBuffer | undefined> {
  const info = await src.getImageInfo();
  let w = info.size.width;
  let h = info.size.height;
  const initial = await encodeFormat(src, fmt, 100);
  const initialSize = initial.byteLength;
  const normalization = 2048 * Math.max(1, Math.floor(initialSize / (5 * 1024 * 1024)));
  const target = Math.max(1024, maxBytes - normalization);
  if (initialSize > target) {
    let out: ArrayBuffer = initial;
    let q = 100;
    if (fmt.canChangeQuality) {
      while (out.byteLength > target) {
        out = await encodeFormat(src, fmt, q);
        q -= 1;
        if (q < 15) {
          break;
        }
      }
      q = 15;
    }
    // the 0.93 steps are searched with the system scaler (an ArkTS kernel resample of a full photo per step took
    // minutes); the found size is then rendered once with imageScaleMode
    let scaled = false;
    while (out.byteLength > target) {
      w = Math.round(w * 0.93);
      h = Math.round(h * 0.93);
      if (w < 1 || h < 1) {
        break;
      }
      const pm = await transform(src, w, h, 0, false);
      out = await encodeFormat(pm, fmt, q);
      pm.release();
      scaled = true;
    }
    if (scaled && scaleMode !== undefined && scaleMode !== -3 && w >= 1 && h >= 1) {
      // scaleImage(image, w, h, imageScaleMode)
      const copy = await transform(src, 0, 0, 0, false);
      const pm = await resampleTo(copy, w, h, scaleMode, colorSpace ?? 0);
      if (pm !== copy) {
        copy.release();
      }
      const kernelOut = await encodeFormat(pm, fmt, q);
      pm.release();
      if (kernelOut.byteLength <= target) {
        out = kernelOut;
      }
    }
    return out;
  } else if (saveIfSmaller) {
    return initial;
  }
  return undefined;
}

// core/domain/utils/ByteUtils.kt humanFileSize: "%.1f %cB" over 1024 steps, ",0" dropped
export function humanSize(bytes: number): string {
  let temp = Math.trunc(bytes);
  if (temp > -1024 && temp < 1024) {
    return `${temp} B`;
  }
  const units = 'kMGTPE';
  let i = 0;
  while (temp <= -999950 || temp >= 999950) {
    temp = Math.trunc(temp / 1024);
    i++;
  }
  return `${(temp / 1024).toFixed(1)} ${units.charAt(i)}B`.replace(',0', '');
}
