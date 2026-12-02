// Port of feature/pdf-tools data (AndroidPdfHelper + AndroidPdfManager) on HarmonyOS PDF Kit (pdfService).
// PDF Kit works on file paths: every input uri is copied into <cache>/pdf first; every result is written there too
// and its path returned (the source returns a cached uri the same way).
import { pdfService } from '@kit.PDFKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { effectKit } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';
import { zlib } from '@kit.BasicServicesKit';
import { taskpool, util } from '@kit.ArkTS';
import { channelTask, combineTask, diffTask } from './DiffTask';
import { ChannelMap, DiffResult } from './ImageDiff';
import { fileNameOf } from './ImageCore';
import { tr } from './Strings';
import {
  decodePdfString, encodePdfString, fmtNum, PageInfo, PArr, PDict, PdfEditor, PName, PRef, PVal
} from './PdfRaw';
import { cleanPdfText } from './PdfFont';
import { loadPdfTtf, PdfFontWriter, TtfFont } from './PdfTtf';
import { PdfImageData, readPdfImage } from './PdfImages';
import { ArchiveSource, extractArchive, ExtractOptions, zipEntries } from './ArchiveEngine';

// SecurityException of the source: the PDF needs (another) password
export class PdfPasswordError extends Error {
  constructor() {
    super('password');
    this.name = 'PdfPasswordError';
  }
}

// AndroidPdfHelper.masterPassword
export class PdfSession {
  static masterPassword: string | undefined = undefined;
}

let seq = 0;

export function ctxNow(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

export function pdfDir(): string {
  const dir = ctxNow().cacheDir + '/pdf';
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir);
  }
  return dir;
}

export function isCachePath(p: string): boolean {
  return p.startsWith('/') && p.indexOf('/pdf/') >= 0;
}

// a readable path for PDF Kit: cached inputs are used as they are, uris are copied once (again when the file
// changed since - same uri, other size or modification time, e.g. replaced by a later save)
class CopyInfo {
  path: string = '';
  stamp: string = '';
}

const copies: Map<string, CopyInfo> = new Map();

export function pathOf(uri: string): string {
  if (uri.startsWith('/')) {
    return uri;
  }
  const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  let stamp = '';
  try {
    const st = fs.statSync(src.fd);
    stamp = `${st.size}_${st.mtime}`;
  } catch (e) {
  }
  const known = copies.get(uri);
  if (known !== undefined && known.stamp === stamp && fs.accessSync(known.path)) {
    fs.closeSync(src);
    return known.path;
  }
  const path = `${pdfDir()}/in_${Date.now()}_${seq++}.pdf`;
  const dst = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.copyFileSync(src.fd, dst.fd);
  fs.closeSync(src);
  fs.closeSync(dst);
  const info = new CopyInfo();
  info.path = path;
  info.stamp = stamp;
  copies.set(uri, info);
  return path;
}

export function readBytes(path: string): ArrayBuffer {
  const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
  const size = fs.statSync(f.fd).size;
  const buf = new ArrayBuffer(size);
  fs.readSync(f.fd, buf);
  fs.closeSync(f);
  return buf;
}

export function writeBytes(path: string, data: ArrayBuffer): void {
  ensureParent(path);
  const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(f.fd, data);
  fs.closeSync(f);
}

export function uriOfPath(path: string): string {
  return path.startsWith('/') ? fileUri.getUriFromPath(path) : path;
}

export function fileSizeOf(uri: string): number {
  try {
    if (uri.startsWith('/')) {
      return fs.statSync(uri).size;
    }
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const s = fs.statSync(f.fd).size;
    fs.closeSync(f);
    return s;
  } catch (e) {
    return 0;
  }
}

// a display name: the original file name (a cached copy keeps the name of the uri it came from)
const names: Map<string, string> = new Map();

export function rememberName(path: string, name: string): void {
  names.set(path, name);
}

export function displayName(uri: string): string {
  return names.get(uri) ?? fileNameOf(uri);
}

function timestamp(): string {
  const d = new Date();
  const p = (n: number) => `${n}`.padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}-${p(d.getSeconds())}`;
}

// AndroidPdfHelper.tempName: "<original>_<key>.pdf", or "PDF_<key>_<timestamp>_<rand>.pdf" without an original
export function tempName(key: string, uri?: string): string {
  const keyFixed = key.length === 0 ? '_' : `_${key}_`;
  if (uri !== undefined && uri.length > 0) {
    const n = displayName(uri);
    const base = n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n;
    return `${base}${keyFixed.replace(/_$/, '')}.pdf`;
  }
  return `PDF${keyFixed}${timestamp()}_${`${Math.abs(Math.floor(Math.random() * 1e9))}`.substring(0, 4)}.pdf`;
}

export function outPath(name: string): string {
  return `${pdfDir()}/${Date.now()}_${seq++}/${name}`;
}

export function ensureParent(path: string): void {
  const dir = path.substring(0, path.lastIndexOf('/'));
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir, true);
  }
}

// ------------------------------------------------------------------------------------------- documents

export function openDocument(uri: string, password?: string): pdfService.PdfDocument {
  const doc = new pdfService.PdfDocument();
  const r = doc.loadDocument(pathOf(uri), password ?? PdfSession.masterPassword ?? '');
  if (r === pdfService.ParseResult.PARSE_ERROR_PASSWORD) {
    throw new PdfPasswordError();
  }
  if (r !== pdfService.ParseResult.PARSE_SUCCESS) {
    throw new Error(tr('file_is_corrupted_or_unsupported'));
  }
  return doc;
}

export function saveDocument(doc: pdfService.PdfDocument, name: string): string {
  const path = outPath(name);
  ensureParent(path);
  if (!doc.saveDocument(path)) {
    doc.releaseDocument();
    throw new Error(tr('smth_went_wrong', 'save'));
  }
  doc.releaseDocument();
  return path;
}

export function isEncryptedFile(uri: string): boolean {
  try {
    return new pdfService.PdfDocument().isEncrypted(pathOf(uri));
  } catch (e) {
    return false;
  }
}

export const CHECK_OPEN = 0;
export const CHECK_NEEDS_PASSWORD = 1;
export const CHECK_UNLOCKED = 2;
export const CHECK_FAILURE = 3;

export class PdfCheck {
  result: number = CHECK_OPEN;
  decryptedPath: string = '';
}

// AndroidPdfHelper.checkPdf: open (no password), needs a password, or opened with the master password (a
// decrypted copy is written and used from then on)
export function checkPdf(uri: string): PdfCheck {
  const c = new PdfCheck();
  try {
    const doc = openDocument(uri);
    if (PdfSession.masterPassword === undefined || PdfSession.masterPassword.length === 0) {
      doc.releaseDocument();
      c.result = CHECK_OPEN;
    } else {
      doc.removeSecurity();
      const path = saveDocument(doc, tempName('', uri));
      rememberName(path, displayName(uri));
      c.result = CHECK_UNLOCKED;
      c.decryptedPath = path;
    }
  } catch (e) {
    c.result = e instanceof PdfPasswordError ? CHECK_NEEDS_PASSWORD : CHECK_FAILURE;
  }
  return c;
}

export function pageCountOf(uri: string): number {
  try {
    const doc = openDocument(uri);
    const n = doc.getPageCount();
    doc.releaseDocument();
    return n;
  } catch (e) {
    return 0;
  }
}

// a page rendered to fit maxSide px on its longer side
// renderer.safeRenderDpi(pageIndex, dpi): the page at dpi / 72 pixels per point
export function renderPageScaled(doc: pdfService.PdfDocument, index: number, scale: number): image.PixelMap {
  const page = doc.getPage(index);
  const rot = page.getRotation();
  const turned = rot === pdfService.RotationAngle.ANGLE_90 || rot === pdfService.RotationAngle.ANGLE_270;
  const side = Math.max(turned ? page.getHeight() : page.getWidth(), turned ? page.getWidth() : page.getHeight());
  return renderPage(doc, index, Math.max(1, side * scale));
}

export function renderPage(doc: pdfService.PdfDocument, index: number, maxSide: number): image.PixelMap {
  const page = doc.getPage(index);
  const w = page.getWidth();
  const h = page.getHeight();
  const rot = page.getRotation();
  const pw = rot === pdfService.RotationAngle.ANGLE_90 || rot === pdfService.RotationAngle.ANGLE_270 ? h : w;
  const ph = rot === pdfService.RotationAngle.ANGLE_90 || rot === pdfService.RotationAngle.ANGLE_270 ? w : h;
  const k = maxSide / Math.max(pw, ph);
  const m = new pdfService.PdfMatrix();
  m.x = 0;
  m.y = 0;
  m.width = Math.max(1, Math.round(pw * k));
  m.height = Math.max(1, Math.round(ph * k));
  m.rotate = 0;
  return page.getCustomPagePixelMap(m, false, true);
}

// pages [indices] of src as a new document
function newDocFrom(src: pdfService.PdfDocument, indices: number[]): pdfService.PdfDocument {
  const out = new pdfService.PdfDocument();
  const first = src.getPage(indices.length > 0 ? indices[0] : 0);
  out.createDocument(first.getWidth(), first.getHeight());
  for (const i of indices) {
    out.insertPageFromDocument(src, i, 1, out.getPageCount());
  }
  // the blank page createDocument made
  out.deletePage(0, 1);
  return out;
}

// ------------------------------------------------------------------------------------------- operations

export function mergePdfs(uris: string[]): string {
  const docs = uris.map((u: string) => openDocument(u));
  const first = docs[0].getPage(0);
  const out = new pdfService.PdfDocument();
  out.createDocument(first.getWidth(), first.getHeight());
  for (const d of docs) {
    out.insertPageFromDocument(d, 0, d.getPageCount(), out.getPageCount());
  }
  out.deletePage(0, 1);
  const path = saveDocument(out, tempName('merged'));
  docs.forEach((d: pdfService.PdfDocument) => d.releaseDocument());
  return path;
}

export function splitPdf(uri: string, pages: number[] | undefined): string {
  const src = openDocument(uri);
  const all = Array.from<number>({ length: src.getPageCount() }).map((_v: number, i: number) => i);
  const out = newDocFrom(src, pages ?? all);
  const path = saveDocument(out, tempName('split', uri));
  src.releaseDocument();
  return path;
}

export function removePdfPages(uri: string, pages: number[]): string {
  const doc = openDocument(uri);
  const n = doc.getPageCount();
  const idx = Array.from(new Set(pages.filter((i: number) => i >= 0 && i < n))).sort((a: number, b: number) => b - a);
  if (idx.length >= n) {
    doc.releaseDocument();
    throw new Error(tr('cant_remove_all'));
  }
  for (const i of idx) {
    doc.deletePage(i, 1);
  }
  return saveDocument(doc, tempName('removed', uri));
}

function angleOf(deg: number): pdfService.RotationAngle {
  const d = ((deg % 360) + 360) % 360;
  return d === 90 ? pdfService.RotationAngle.ANGLE_90 : d === 180 ? pdfService.RotationAngle.ANGLE_180 :
    d === 270 ? pdfService.RotationAngle.ANGLE_270 : pdfService.RotationAngle.ANGLE_0;
}

export function rotatePdf(uri: string, rotations: number[]): string {
  const doc = openDocument(uri);
  for (let i = 0; i < doc.getPageCount(); i++) {
    const page = doc.getPage(i);
    page.setRotation(angleOf(page.getRotation() + (rotations[i] ?? 0)));
  }
  return saveDocument(doc, tempName('rotated', uri));
}

// RectModel of the source: fractions of the page as it is shown (left/top/right/bottom, 0..1)
export class CropFractions {
  left: number = 0.1;
  top: number = 0.1;
  right: number = 0.9;
  bottom: number = 0.9;
}

// cropPdf: PDRectangle.crop(rotation, rect) on each chosen page's crop box (lower-left origin, y up); the
// fractions are of the page as displayed, so a rotated page swaps / mirrors them as the source does
export function cropPdf(uri: string, pages: number[] | undefined, rect: CropFractions): string {
  const doc = openDocument(uri);
  const count = doc.getPageCount();
  const list = pages ?? Array.from<number>({ length: count }).map((_v: number, i: number) => i);
  for (const i of list) {
    if (i < 0 || i >= count) {
      continue;
    }
    const page = doc.getPage(i);
    let box = page.getBox(pdfService.BoxType.BOX_CROP);
    if (Math.abs(box.right - box.left) < 1 || Math.abs(box.top - box.bottom) < 1) {
      box = page.getBox(pdfService.BoxType.BOX_MEDIA);
    }
    const x0 = Math.min(box.left, box.right);
    const y0 = Math.min(box.top, box.bottom);
    const width = Math.abs(box.right - box.left);
    const height = Math.abs(box.top - box.bottom);
    const rot = ((page.getRotation() % 360) + 360) % 360;
    let x = 0;
    let y = 0;
    let w = 0;
    let h = 0;
    if (rot === 90) {
      x = x0 + rect.top * width;
      y = y0 + rect.left * height;
      w = (rect.bottom - rect.top) * width;
      h = (rect.right - rect.left) * height;
    } else if (rot === 180) {
      x = x0 + (1 - rect.right) * width;
      y = y0 + rect.top * height;
      w = (rect.right - rect.left) * width;
      h = (rect.bottom - rect.top) * height;
    } else if (rot === 270) {
      x = x0 + (1 - rect.bottom) * width;
      y = y0 + (1 - rect.right) * height;
      w = (rect.bottom - rect.top) * width;
      h = (rect.right - rect.left) * height;
    } else {
      x = x0 + rect.left * width;
      y = y0 + (1 - rect.bottom) * height;
      w = (rect.right - rect.left) * width;
      h = (rect.bottom - rect.top) * height;
    }
    const r = new pdfService.PdfRect();
    r.left = x;
    r.bottom = y;
    r.right = x + w;
    r.top = y + h;
    console.info(`cropPdf page ${i} rot ${rot} box ${box.left},${box.top},${box.right},${box.bottom} -> ` +
      `${r.left},${r.top},${r.right},${r.bottom}`);
    page.setBox(pdfService.BoxType.BOX_CROP, r);
  }
  return saveDocument(doc, tempName('cropped', uri));
}

export function rearrangePdf(uri: string, order: number[]): string {
  const src = openDocument(uri);
  const out = newDocFrom(src, order);
  const path = saveDocument(out, tempName('rearranged', uri));
  src.releaseDocument();
  return path;
}

export function protectPdf(uri: string, password: string): string {
  const doc = openDocument(uri);
  doc.setPdfPassword(password);
  return saveDocument(doc, tempName('protected', uri));
}

export function unlockPdf(uri: string, password: string): string {
  const doc = openDocument(uri, password);
  doc.removeSecurity();
  return saveDocument(doc, tempName('unlocked', uri));
}

// repairPdf: a broken file is parsed leniently and written again
export function repairPdf(uri: string): string {
  const doc = openDocument(uri);
  return saveDocument(doc, tempName('repaired', uri));
}

// a document whose pages are the given pictures, each page the picture's size (pt = px / scale)
// any pixel not fully opaque (RGBA_8888 / BGRA_8888: alpha is every 4th byte)
async function hasTransparency(pm: image.PixelMap): Promise<boolean> {
  const info = pm.getImageInfoSync();
  if (info.alphaType === image.AlphaType.OPAQUE) {
    return false;
  }
  const buf = new ArrayBuffer(pm.getPixelBytesNumber());
  await pm.readPixelsToBuffer(buf);
  const px = new Uint8Array(buf);
  for (let i = 3; i < px.length; i += 4) {
    if (px[i] !== 255) {
      return true;
    }
  }
  return false;
}

// Aire.saturation(bitmap, 0, tonemap = false): saturation scales the Oklab chroma, so 0 keeps only the Oklab
// lightness L; the grey is L^3 (linear) back in sRGB. (Compared on Android: red -> ~#888, blue -> ~#555, yellow ->
// almost white - a Rec. 709 luma matrix gives much darker greys.)
let toLinear: number[] = [];

function srgbToLinear(): number[] {
  if (toLinear.length === 0) {
    for (let i = 0; i < 256; i++) {
      const c = i / 255;
      toLinear.push(c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
    }
  }
  return toLinear;
}

function linearToSrgb8(v: number): number {
  const c = v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;
  return Math.max(0, Math.min(255, Math.round(c * 255)));
}

async function grayscaleOf(pm: image.PixelMap): Promise<image.PixelMap> {
  const info = pm.getImageInfoSync();
  const out = await image.createPixelMap(new ArrayBuffer(info.size.width * info.size.height * 4),
    { size: info.size, pixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: info.alphaType });
  const src = pm;
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const px = new Uint8Array(buf);
  const bgra = src.getImageInfoSync().pixelFormat === image.PixelMapFormat.BGRA_8888;
  const lin = srgbToLinear();
  for (let i = 0; i + 3 < px.length; i += 4) {
    const r = lin[px[bgra ? i + 2 : i]];
    const g = lin[px[i + 1]];
    const b = lin[px[bgra ? i : i + 2]];
    const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    const L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
    const v = linearToSrgb8(L * L * L);
    px[i] = v;
    px[i + 1] = v;
    px[i + 2] = v;
  }
  await out.writeBufferToPixels(buf);
  return out;
}

// PDDocument.transformImages(quality, transform): every image of every page through transform, then back in as
// JPEG at the quality (lossless when it has alpha). PDF Kit has no XObject access: the page's image objects are
// taken out (getGraphicsObjects / deleteGraphicsObject) and the new picture put at the same place
export async function transformPdfImages(uri: string, quality: number, gray: boolean, key: string): Promise<string> {
  const doc = openDocument(uri);
  const dir = `${pdfDir()}/tr_${Date.now()}_${seq++}`;
  fs.mkdirSync(dir, true);
  const packer = image.createImagePacker();
  let n = 0;
  try {
    for (let i = 0; i < doc.getPageCount(); i++) {
      const page = doc.getPage(i);
      const objs = page.getGraphicsObjects();
      for (const o of objs) {
        if (o.type !== pdfService.GraphicsObjectType.OBJECT_IMAGE) {
          continue;
        }
        const io = o as pdfService.ImageObject;
        if (io.pixelMap === undefined || io.pixelMap === null) {
          continue;
        }
        const pm = gray ? await grayscaleOf(io.pixelMap) : io.pixelMap;
        const lossless = await hasTransparency(pm);
        const data = await packer.packToData(pm,
          { format: lossless ? 'image/png' : 'image/jpeg', quality: lossless ? 100 : Math.round(quality * 100) });
        const p = `${dir}/i${n++}.${lossless ? 'png' : 'jpg'}`;
        writeBytes(p, data);
        const x = io.x;
        const y = io.y;
        const w = io.width;
        const h = io.height;
        console.warn(`transformPdfImages page ${i} image at ${x},${y} ${w}x${h} page ${page.getWidth()}x` +
          `${page.getHeight()}`);
        page.deleteGraphicsObject(o);
        page.addImageObject(p, x, y, w, h);
      }
    }
  } finally {
    await packer.release();
  }
  return saveDocument(doc, tempName(key, uri));
}

// flattenPdf: each page rendered at 72 + 228 * quality dpi and drawn (JPEG at the quality) into a new page of
// the page's size
export async function flattenPdf(uri: string, quality: number): Promise<string> {
  const doc = openDocument(uri);
  const scale = (72 + 228 * quality) / 72;
  const pages: image.PixelMap[] = [];
  const sizes: number[][] = [];
  try {
    for (let i = 0; i < doc.getPageCount(); i++) {
      const page = doc.getPage(i);
      pages.push(renderPageScaled(doc, i, scale));
      sizes.push([page.getWidth(), page.getHeight()]);
    }
  } finally {
    doc.releaseDocument();
  }
  const path = await pdfFromPixelMaps(tempName('flattened', uri), pages, sizes, Math.round(quality * 100));
  pages.forEach((p: image.PixelMap) => p.release());
  return path;
}

// ------------------------------------------------------------------------------------------- page numbers

// Position.entries: Center, TopLeft, TopRight, BottomLeft, BottomRight, TopCenter, CenterRight, BottomCenter,
// CenterLeft
export const POSITION_KEYS: string[] = ['center', 'top_left', 'top_right', 'bottom_left', 'bottom_right', 'top_center',
  'center_right', 'bottom_center', 'center_left'];

// -1 left / 0 centre / 1 right, -1 top / 0 centre / 1 bottom
export function positionColumn(p: number): number {
  return p === 1 || p === 3 || p === 8 ? -1 : (p === 2 || p === 4 || p === 6 ? 1 : 0);
}

export function positionRow(p: number): number {
  return p === 1 || p === 2 || p === 5 ? -1 : (p === 3 || p === 4 || p === 7 ? 1 : 0);
}

export class PageNumbersParams {
  labelFormat: string = 'Page {n} of {total}';
  position: number = 7;
  fontSize: number = 32;
  color: number = 0xFF888888;
}

function pageBox(page: pdfService.PdfPage): number[] {
  let box = page.getBox(pdfService.BoxType.BOX_CROP);
  if (Math.abs(box.right - box.left) < 1 || Math.abs(box.top - box.bottom) < 1) {
    box = page.getBox(pdfService.BoxType.BOX_MEDIA);
  }
  if (Math.abs(box.right - box.left) < 1 || Math.abs(box.top - box.bottom) < 1) {
    return [0, 0, page.getWidth(), page.getHeight()];
  }
  return [Math.min(box.left, box.right), Math.min(box.top, box.bottom), Math.abs(box.right - box.left),
    Math.abs(box.top - box.bottom)];
}

// addPageNumbers: "{n}" / "{total}" in the label; the text is fontSize % of the page width wide, 10 pt from the
// side, 20 pt from the top / bottom (the font's ascent / descent / middle on that line), in the app's PDF font
// setColor(Int): an rg fill colour, the alpha (when below 1) as an ExtGState ca
export function colorOps(ed: PdfEditor, res: PDict, color: number): string {
  const a = ((color >>> 24) & 0xFF) / 255;
  let ops = '';
  if (a < 1) {
    const name = `ITBAlpha${Math.round(a * 1000)}`;
    const gs = new PDict();
    gs.set('Type', new PName('ExtGState'));
    gs.set('ca', Math.round(a * 1000) / 1000);
    ed.subResources(res, 'ExtGState').set(name, gs);
    ops = `/${name} gs\n`;
  }
  return ops + rgbOp(color) + '\n';
}

export function boxOf(p: PageInfo): number[] {
  const b = p.cropBox ?? p.mediaBox;
  return [Math.min(b[0], b[2]), Math.min(b[1], b[3]), Math.abs(b[2] - b[0]), Math.abs(b[3] - b[1])];
}

export async function addPageNumbers(uri: string, params: PageNumbersParams): Promise<string> {
  const font = await loadPdfTtf();
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const fw = new PdfFontWriter(font, ed);
  const pages = ed.pages();
  const total = pages.length;
  const label = params.labelFormat.split('{total}').join(`${total}`);
  for (let i = 0; i < total; i++) {
    const t = font.clean(cleanPdfText(label.split('{n}').join(`${i + 1}`)));
    if (t.trim().length === 0) {
      continue;
    }
    const p = pages[i];
    const box = boxOf(p);
    const w = box[2];
    const h = box[3];
    const widthEm = Math.max(0.001, font.widthEm(t));
    const size = w * params.fontSize / 100 / widthEm;
    const textWidth = widthEm * size;
    const ascent = font.ascentEm() * size;
    const descent = font.descentEm() * size;
    const vCenter = (ascent + descent) / 2;
    const col = positionColumn(params.position);
    const row = positionRow(params.position);
    const baseX = col < 0 ? 10 : (col > 0 ? w - 10 : w / 2);
    const baseY = row < 0 ? h - 20 : (row > 0 ? 20 : h / 2);
    const x = (col === 0 ? baseX - textWidth / 2 : (col > 0 ? baseX - textWidth : baseX)) + box[0];
    const y = (row < 0 ? baseY - ascent : (row > 0 ? baseY - descent : baseY - vCenter)) + box[1];
    ed.appendContent(p, (res: PDict) => {
      ed.subResources(res, 'Font').set('ITBF1', fw.ref);
      return `BT\n/ITBF1 ${fmtNum(size)} Tf\n${colorOps(ed, res, params.color)}` +
        `${fmtNum(x)} ${fmtNum(y)} Td\n${fw.encode(t)} Tj\nET\n`;
    });
  }
  fw.finish(ed);
  const out = outPath(tempName('numbered', uri));
  ensureParent(out);
  ed.save(out);
  return out;
}

export class WatermarkParams {
  color: number = 0x000000;
  fontSize: number = 50;
  rotation: number = 315;
  opacity: number = 0.3;
  pages: number[] = [];
  text: string = 'Watermark';
}

// addWatermark: on the chosen pages (all when none) the text, fontSize % of the page width wide, centred on the
// page and turned by -rotation degrees (text matrix = rotation at the page centre), in the colour at the opacity
export async function addWatermark(uri: string, params: WatermarkParams): Promise<string> {
  const font = await loadPdfTtf();
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const fw = new PdfFontWriter(font, ed);
  const pages = ed.pages();
  const list = params.pages.length > 0 ? params.pages :
    Array.from<number>({ length: pages.length }).map((_v: number, i: number) => i);
  const color = ((Math.round(Math.max(0, Math.min(1, params.opacity)) * 255) << 24) | (params.color & 0xFFFFFF)) >>> 0;
  const done: Set<number> = new Set();
  for (const idx of list) {
    const pi = Math.max(0, Math.min(pages.length - 1, idx));
    if (done.has(pi)) {
      continue;
    }
    done.add(pi);
    const t = font.clean(cleanPdfText(params.text));
    if (t.trim().length === 0) {
      continue;
    }
    const p = pages[pi];
    const box = boxOf(p);
    const theta = -params.rotation * Math.PI / 180;
    const widthEm = Math.max(0.001, font.widthEm(t));
    const size = box[2] * params.fontSize / 100 / widthEm;
    const textWidth = widthEm * size;
    const vCenter = (font.ascentEm() + font.descentEm()) / 2 * size;
    const cx = box[0] + box[2] / 2;
    const cy = box[1] + box[3] / 2;
    const c = Math.cos(theta);
    const s = Math.sin(theta);
    ed.appendContent(p, (res: PDict) => {
      ed.subResources(res, 'Font').set('ITBF1', fw.ref);
      return `BT\n/ITBF1 ${fmtNum(size)} Tf\n${colorOps(ed, res, color)}` +
        `${fmtNum(c)} ${fmtNum(s)} ${fmtNum(-s)} ${fmtNum(c)} ${fmtNum(cx)} ${fmtNum(cy)} Tm\n` +
        `${fmtNum(-textWidth / 2)} ${fmtNum(-vCenter)} Td\n${fw.encode(t)} Tj\nET\n`;
    });
  }
  fw.finish(ed);
  const out = outPath(tempName('watermarked', uri));
  ensureParent(out);
  ed.save(out);
  return out;
}

// a recognized text line and its box on the page image (pixels = points)
export class OcrLine {
  text: string = '';
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;
}

// Write To Searchable PDF: each image is a page of its own size and every recognized line is written over its
// box as invisible text (render mode 3), stretched (Tz) to the box width, so the PDF can be searched and selected
export async function searchablePdf(base: string, pages: OcrLine[][]): Promise<string> {
  const font = await loadPdfTtf();
  const ed = new PdfEditor(base);
  const fw = new PdfFontWriter(font, ed);
  const list = ed.pages();
  for (let i = 0; i < list.length && i < pages.length; i++) {
    const p = list[i];
    const box = boxOf(p);
    const lines = pages[i];
    if (lines.length === 0) {
      continue;
    }
    let ops = '';
    for (const l of lines) {
      const t = font.clean(cleanPdfText(l.text));
      const w = l.right - l.left;
      const h = l.bottom - l.top;
      if (t.trim().length === 0 || w <= 0 || h <= 0) {
        continue;
      }
      const size = h;
      const widthEm = Math.max(0.001, font.widthEm(t));
      const scale = Math.max(1, Math.min(1000, 100 * w / (widthEm * size)));
      const x = box[0] + l.left;
      const y = box[1] + box[3] - l.bottom - font.descentEm() * size;
      ops += `BT\n/ITBOcr ${fmtNum(size)} Tf\n3 Tr\n${fmtNum(scale)} Tz\n${fmtNum(x)} ${fmtNum(y)} Td\n` +
        `${fw.encode(t)} Tj\nET\n`;
    }
    if (ops.length > 0) {
      ed.appendContent(p, (res: PDict) => {
        ed.subResources(res, 'Font').set('ITBOcr', fw.ref);
        return ops;
      });
    }
  }
  fw.finish(ed);
  const out = outPath(tempName('searchable'));
  ensureParent(out);
  ed.save(out);
  return out;
}

// ------------------------------------------------------------------------------------------- images in PDFs

async function deflate(data: Uint8Array): Promise<Uint8Array> {
  const z = zlib.createZipSync();
  const bound = await z.compressBound(data.length);
  const dest = new ArrayBuffer(bound);
  const src = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer;
  const r = await z.compress(dest, src, data.length);
  return new Uint8Array(dest, 0, r.destLen);
}

// LosslessFactory.createFromImage: the RGB samples (Flate) and, when the picture has transparency, its alpha as an
// SMask (Flate, DeviceGray)
export async function imageXObject(ed: PdfEditor, pm: image.PixelMap): Promise<PRef> {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(pm.getPixelBytesNumber());
  await pm.readPixelsToBuffer(buf);
  const px = new Uint8Array(buf);
  // the buffer's own row length (info.stride can report a padded row that readPixelsToBuffer does not keep)
  const stride = Math.max(w * 4, Math.floor(px.length / Math.max(1, h)));
  const bgra = info.pixelFormat === image.PixelMapFormat.BGRA_8888;
  const premul = info.alphaType === image.AlphaType.PREMUL;
  const rgb = new Uint8Array(w * h * 3);
  const alpha = new Uint8Array(w * h);
  let hasAlpha = false;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * stride + x * 4;
      const a = px[i + 3];
      let r = px[bgra ? i + 2 : i];
      let g = px[i + 1];
      let b = px[bgra ? i : i + 2];
      if (premul && a > 0 && a < 255) {
        r = Math.min(255, Math.round(r * 255 / a));
        g = Math.min(255, Math.round(g * 255 / a));
        b = Math.min(255, Math.round(b * 255 / a));
      }
      const o = y * w + x;
      rgb[o * 3] = r;
      rgb[o * 3 + 1] = g;
      rgb[o * 3 + 2] = b;
      alpha[o] = a;
      if (a !== 255) {
        hasAlpha = true;
      }
    }
  }
  const d = new PDict();
  d.set('Type', new PName('XObject'));
  d.set('Subtype', new PName('Image'));
  d.set('Width', w);
  d.set('Height', h);
  d.set('ColorSpace', new PName('DeviceRGB'));
  d.set('BitsPerComponent', 8);
  d.set('Filter', new PName('FlateDecode'));
  if (hasAlpha) {
    const m = new PDict();
    m.set('Type', new PName('XObject'));
    m.set('Subtype', new PName('Image'));
    m.set('Width', w);
    m.set('Height', h);
    m.set('ColorSpace', new PName('DeviceGray'));
    m.set('BitsPerComponent', 8);
    m.set('Filter', new PName('FlateDecode'));
    d.set('SMask', ed.addBinaryStream(await deflate(alpha), m));
  }
  return ed.addBinaryStream(await deflate(rgb), d);
}

export class SignatureParams {
  x: number = 0.1;
  y: number = 0.1;
  size: number = 0.25;
  pages: number[] = [];
  opacity: number = 0.3;
}

// addSignature: the picture (lossless) on the chosen pages (all when none): size of the page width at most (and
// at most the page height), centred on (x, y) of the page (from the bottom left), kept inside it, at the opacity
export async function addSignature(uri: string, picture: image.PixelMap, params: SignatureParams): Promise<string> {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const img = await imageXObject(ed, picture);
  const s = picture.getImageInfoSync().size;
  const aspect = s.width / Math.max(1, s.height);
  const pages = ed.pages();
  const list = params.pages.length > 0 ? params.pages :
    Array.from<number>({ length: pages.length }).map((_v: number, i: number) => i);
  const done: Set<number> = new Set();
  for (const idx of list) {
    const pi = Math.max(0, Math.min(pages.length - 1, idx));
    if (done.has(pi)) {
      continue;
    }
    done.add(pi);
    const p = pages[pi];
    const box = boxOf(p);
    const pw = box[2];
    const ph = box[3];
    const tw = Math.min(pw * params.size, ph * aspect);
    const th = tw / aspect;
    let x = pw * params.x - tw / 2;
    let y = ph * params.y - th / 2;
    x = Math.max(0, Math.min(Math.max(0, pw - tw), x)) + box[0];
    y = Math.max(0, Math.min(Math.max(0, ph - th), y)) + box[1];
    ed.appendContent(p, (res: PDict) => {
      ed.subResources(res, 'XObject').set('ITBSign', img);
      const a = Math.round(params.opacity * 1000) / 1000;
      const name = `ITBAlpha${Math.round(a * 1000)}`;
      const gs = new PDict();
      gs.set('Type', new PName('ExtGState'));
      gs.set('ca', a);
      ed.subResources(res, 'ExtGState').set(name, gs);
      return `q\n/${name} gs\n${fmtNum(tw)} 0 0 ${fmtNum(th)} ${fmtNum(x)} ${fmtNum(y)} cm\n/ITBSign Do\nQ\n`;
    });
  }
  const out = outPath(tempName('signed', uri));
  ensureParent(out);
  ed.save(out);
  return out;
}

// pdfManager.savedSignatures / saveSignature: PNGs in <files>/signatures, newest first, at most 20
const SIGNATURES_LIMIT = 20;

export function signaturesDir(): string {
  const dir = `${ctxNow().filesDir}/signatures`;
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir, true);
  }
  return dir;
}

export function savedSignatures(): string[] {
  const dir = signaturesDir();
  const names = fs.listFileSync(dir).filter((n: string) => n.endsWith('.png'));
  return names.map((n: string) => `${dir}/${n}`)
    .sort((a: string, b: string) => fs.statSync(b).mtime - fs.statSync(a).mtime);
}

export async function saveSignature(pm: image.PixelMap): Promise<string> {
  const current = savedSignatures();
  if (current.length + 1 > SIGNATURES_LIMIT) {
    fs.unlinkSync(current[current.length - 1]);
  }
  const packer = image.createImagePacker();
  const data = await packer.packToData(pm, { format: 'image/png', quality: 100 });
  await packer.release();
  const path = `${signaturesDir()}/signature_${Date.now()}.png`;
  writeBytes(path, data);
  return path;
}

// ------------------------------------------------------------------------------------------- metadata

// PdfMetadata: the document information fields (undefined = not set)
export const METADATA_KEYS: string[] = ['Title', 'Author', 'Subject', 'Keywords', 'Creator', 'Producer'];
export const METADATA_LABELS: string[] = ['title', 'author', 'subject', 'keywords', 'creator', 'producer'];

export class PdfMetadataValues {
  values: (string | undefined)[] = [undefined, undefined, undefined, undefined, undefined, undefined];
}

// PDDocument.metadata: documentInformation title / author / subject / keywords / creator / producer
export function getPdfMetadata(uri: string): PdfMetadataValues {
  const res = new PdfMetadataValues();
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const info = ed.resolve(ed.trailer.get('Info'));
  if (info instanceof PDict) {
    res.values = METADATA_KEYS.map((k: string) => decodePdfString(ed.resolve(info.get(k))));
  }
  return res;
}

function pdfDate(d: Date): string {
  const p = (n: number) => `${n}`.padStart(2, '0');
  const off = -d.getTimezoneOffset();
  const sign = off >= 0 ? '+' : '-';
  const a = Math.abs(off);
  return `D:${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}${p(d.getHours())}${p(d.getMinutes())}` +
    `${p(d.getSeconds())}${sign}${p(Math.floor(a / 60))}'${p(a % 60)}'`;
}

// changePdfMetadata: with values, every field set (an undefined one keeps the old value); without (deep clean) a
// new information dictionary with only the creation and modification dates
export function changePdfMetadata(uri: string, values: PdfMetadataValues | undefined): string {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const old = ed.resolve(ed.trailer.get('Info'));
  const info = values !== undefined && old instanceof PDict ? old.copy() : new PDict();
  if (values === undefined) {
    const now = encodePdfString(pdfDate(new Date()));
    info.set('CreationDate', now);
    info.set('ModDate', now);
  } else {
    METADATA_KEYS.forEach((k: string, i: number) => {
      const v = values.values[i];
      if (v !== undefined) {
        info.set(k, encodePdfString(v));
      }
    });
  }
  ed.trailer.set('Info', ed.addObject(info));
  const out = outPath(tempName('metadata', uri));
  ensureParent(out);
  // written again: the old document information does not stay in the file
  ed.saveFull(out);
  return out;
}

// ------------------------------------------------------------------------------------------- extract images

function fnvHash(b: Uint8Array): string {
  let h1 = 0x811C9DC5;
  let h2 = 0x01000193;
  for (let i = 0; i < b.length; i++) {
    h1 = Math.imul(h1 ^ b[i], 0x01000193) >>> 0;
    h2 = Math.imul(h2 ^ b[i], 0x5BD1E995) >>> 0;
  }
  return `${b.length}_${h1}_${h2}`;
}

// extractImagesFromPdf: every image XObject of the pages' resources once, as extracted_<i>.<suffix> in a ZIP
// (jpg / jp2 / tiff data as stored, the rest as PNG, equal PNGs once); undefined when there are none
export async function extractImagesFromPdf(uri: string): Promise<string | undefined> {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const seen: Set<string> = new Set();
  const entries: ArchiveSource[] = [];
  const packer = image.createImagePacker();
  let index = 0;
  try {
    for (const p of ed.pages()) {
      const res = p.resources;
      const xo = res ? ed.resolve(res.get('XObject')) : undefined;
      if (!(xo instanceof PDict)) {
        continue;
      }
      for (const v of xo.vals) {
        if (!(v instanceof PRef) || seen.has(`obj${v.num}`)) {
          continue;
        }
        seen.add(`obj${v.num}`);
        let img: PdfImageData | undefined = undefined;
        try {
          img = await readPdfImage(ed, v.num);
        } catch (e) {
          img = undefined;
        }
        if (img === undefined) {
          continue;
        }
        let data: Uint8Array;
        if (img.raw !== undefined) {
          data = img.raw;
        } else {
          data = new Uint8Array(await packer.packToData(img.pixels!, { format: 'image/png', quality: 100 }));
          img.pixels!.release();
          const key = fnvHash(data);
          if (seen.has(key)) {
            continue;
          }
          seen.add(key);
        }
        entries.push(new ArchiveSource(`extracted_${index++}.${img.suffix}`, data));
      }
    }
  } finally {
    await packer.release();
  }
  if (entries.length === 0) {
    return undefined;
  }
  const zip = await zipEntries(entries);
  const n = displayName(uri);
  const prefix = n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n;
  const out = outPath(`${prefix}_extracted.zip`);
  writeBytes(out, zip.buffer.slice(zip.byteOffset, zip.byteOffset + zip.byteLength) as ArrayBuffer);
  return out;
}

// ------------------------------------------------------------------------------------------- resize pages

export class PageSizeInfo {
  width: number;
  height: number;
  name: string;

  constructor(width: number, height: number, name: string) {
    this.width = width;
    this.height = height;
    this.name = name;
  }
}

function ps(w: number, h: number, n: string): PageSizeInfo {
  return new PageSizeInfo(w, h, n);
}

// PageSize.entries (points)
export const PAGE_SIZES: PageSizeInfo[] = [
  ps(2384, 3370, 'A0'), ps(1684, 2384, 'A1'), ps(1191, 1684, 'A2'), ps(842, 1191, 'A3'), ps(595, 842, 'A4'),
  ps(420, 595, 'A5'), ps(297, 420, 'A6'), ps(210, 297, 'A7'), ps(148, 210, 'A8'), ps(105, 148, 'A9'),
  ps(74, 105, 'A10'),
  ps(2835, 4008, 'B0'), ps(2004, 2835, 'B1'), ps(1417, 2004, 'B2'), ps(1001, 1417, 'B3'), ps(709, 1001, 'B4'),
  ps(499, 709, 'B5'), ps(354, 499, 'B6'), ps(249, 354, 'B7'), ps(176, 249, 'B8'), ps(125, 176, 'B9'),
  ps(88, 125, 'B10'),
  ps(2599, 3677, 'C0'), ps(1837, 2599, 'C1'), ps(1298, 1837, 'C2'), ps(918, 1298, 'C3'), ps(649, 918, 'C4'),
  ps(459, 649, 'C5'), ps(323, 459, 'C6'), ps(230, 323, 'C7'), ps(162, 230, 'C8'), ps(113, 162, 'C9'),
  ps(79, 113, 'C10'),
  ps(612, 792, 'Letter'), ps(612, 1008, 'Legal'), ps(792, 1224, 'Tabloid'), ps(612, 936, 'Statement'),
  ps(396, 612, 'Executive'),
  ps(612, 792, 'ANSI A'), ps(792, 1224, 'ANSI B'), ps(1224, 1584, 'ANSI C'), ps(1584, 2448, 'ANSI D'),
  ps(2448, 3168, 'ANSI E'),
  ps(432, 576, 'Arch A'), ps(576, 864, 'Arch B'), ps(864, 1152, 'Arch C'), ps(1152, 1728, 'Arch D'),
  ps(1728, 2304, 'Arch E'), ps(2304, 3240, 'Arch E1'),
  ps(280, 416, 'Business Card'), ps(255, 408, 'Business Card US'), ps(499, 709, 'A5+'), ps(595, 984, 'A4+'),
  ps(842, 1338, 'A3+'),
  ps(300, 450, 'Photo 4x6'), ps(450, 600, 'Photo 5x7'), ps(600, 720, 'Photo 6x8'), ps(720, 960, 'Photo 8x10'),
  ps(900, 1200, 'Photo 10x12'), ps(1200, 1800, 'Photo 12x18'),
  ps(700, 1000, 'F4'), ps(827, 1169, 'Quarto'), ps(649, 918, 'C5 Envelope'), ps(461, 648, 'DL Envelope'),
  ps(413, 610, 'Japanese Postcard'), ps(630, 882, 'ISO B6'),
  ps(420, 420, 'Square 15cm'), ps(595, 595, 'Square 21cm'), ps(842, 842, 'Square 30cm'),
  ps(768, 1024, 'iPad'), ps(600, 800, 'E-reader'), ps(1080, 1920, 'HD Video'),
  ps(1191, 1684, 'A2 Poster'), ps(842, 1191, 'A3 Poster'), ps(1684, 2384, 'A1 Poster'), ps(1224, 1584, 'ANSI C Poster'),
  ps(1584, 2448, 'ANSI D Poster'),
  ps(300, 500, 'Index Card 3x5'), ps(400, 600, 'Index Card 4x6'), ps(500, 800, 'Index Card 5x8')
];

export const RESIZE_FIT = 0;
export const RESIZE_FILL = 1;
export const RESIZE_STRETCH = 2;

// resizePdfPages: every page scaled (fit / fill / stretch) and centred into the target size by a matrix put before
// its content; annotation rectangles moved the same way; media and crop box = the target size
export function resizePdfPages(uri: string, size: PageSizeInfo, mode: number): string {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const tw = size.width;
  const th = size.height;
  for (const p of ed.pages()) {
    const box = boxOf(p);
    const sx = tw / Math.max(1e-6, box[2]);
    const sy = th / Math.max(1e-6, box[3]);
    const kx = mode === RESIZE_FIT ? Math.min(sx, sy) : (mode === RESIZE_FILL ? Math.max(sx, sy) : sx);
    const ky = mode === RESIZE_FIT ? Math.min(sx, sy) : (mode === RESIZE_FILL ? Math.max(sx, sy) : sy);
    const ox = (tw - box[2] * kx) / 2 - box[0] * kx;
    const oy = (th - box[3] * ky) / 2 - box[1] * ky;
    const pre = ed.addStream(`${fmtNum(kx)} 0 0 ${fmtNum(ky)} ${fmtNum(ox)} ${fmtNum(oy)} cm\n`);
    const contents = new PArr();
    contents.items.push(pre);
    const old = p.dict.get('Contents');
    const oldR = old instanceof PRef ? ed.resolve(old) : old;
    if (oldR instanceof PArr) {
      contents.items.push(...oldR.items);
    } else if (old instanceof PRef) {
      contents.items.push(old);
    }
    const nd = p.dict.copy();
    nd.set('Contents', contents);
    const mb = new PArr();
    mb.items = [0, 0, tw, th];
    nd.set('MediaBox', mb);
    const cb = new PArr();
    cb.items = [0, 0, tw, th];
    nd.set('CropBox', cb);
    // annotation.rectangle mapped through the same scale and offset
    const annots = ed.resolve(nd.get('Annots'));
    if (annots instanceof PArr) {
      const na = new PArr();
      for (const a of annots.items) {
        const ad = ed.resolve(a);
        if (!(ad instanceof PDict)) {
          na.items.push(a);
          continue;
        }
        const r = ed.resolve(ad.get('Rect'));
        const n = ad.copy();
        if (r instanceof PArr && r.items.length === 4) {
          const v = r.items.map((x: PVal) => {
            const q = ed.resolve(x);
            return typeof q === 'number' ? q : 0;
          });
          const rr = new PArr();
          rr.items = [Math.min(v[0], v[2]) * kx + ox, Math.min(v[1], v[3]) * ky + oy,
            Math.max(v[0], v[2]) * kx + ox, Math.max(v[1], v[3]) * ky + oy];
          n.set('Rect', rr);
        }
        if (a instanceof PRef) {
          ed.replaceObject(a, n);
          na.items.push(a);
        } else {
          na.items.push(n);
        }
      }
      nd.set('Annots', na);
    }
    ed.replaceObject(p.ref, nd);
  }
  const out = outPath(tempName('resized_pages', uri));
  ensureParent(out);
  ed.save(out);
  return out;
}

// ------------------------------------------------------------------------------------------- print

// PrintPdfParams.pagesMapping: pages per sheet -> rows x columns
export const PAGES_PER_SHEET: number[] = [1, 2, 4, 6, 8, 9, 12, 16];
const PAGES_GRID: number[][] = [[1, 1], [2, 1], [2, 2], [3, 2], [4, 2], [3, 3], [4, 3], [4, 4]];
export const ORIENT_ORIGINAL = 0;
export const ORIENT_VERTICAL = 1;
export const ORIENT_HORIZONTAL = 2;

export class PrintParams {
  orientation: number = ORIENT_ORIGINAL;
  // undefined = Auto
  pageSize: PageSizeInfo | undefined = undefined;
  pagesPerSheet: number = 1;
  marginPercent: number = 0;
  quality: number = 0.85;
}

// pageSizeFinal: no size for Auto or Original; the size for Vertical; turned for Horizontal
function finalSize(size: PageSizeInfo | undefined, orientation: number): number[] | undefined {
  if (size === undefined || orientation === ORIENT_ORIGINAL) {
    return undefined;
  }
  return orientation === ORIENT_VERTICAL ? [size.width, size.height] : [size.height, size.width];
}

// printPdf: the pages rendered (72 + 228 * quality dpi, scaled down with the page) and laid out pagesPerSheet to a
// sheet in a rows x columns grid with the margin; a sheet is the chosen size or the first page's size
export async function printPdf(uri: string, p: PrintParams): Promise<string> {
  const doc = openDocument(uri);
  const dpi = 72 + 228 * p.quality;
  const per = PAGES_PER_SHEET.indexOf(p.pagesPerSheet) >= 0 ? p.pagesPerSheet : 1;
  const g = PAGES_GRID[PAGES_PER_SHEET.indexOf(per)];
  const grid = p.orientation === ORIENT_HORIZONTAL ? [g[1], g[0]] : g;
  const total = doc.getPageCount();
  const sheets = Math.floor((total + per - 1) / per);
  const out = new pdfService.PdfDocument();
  const dir = `${pdfDir()}/print_${Date.now()}_${seq++}`;
  fs.mkdirSync(dir, true);
  const packer = image.createImagePacker();
  let n = 0;
  try {
    for (let s = 0; s < sheets; s++) {
      const start = s * per;
      const first = doc.getPage(start);
      // calculatePageSize: pageSizeFinal, or the first page's crop box (rounded) through the orientation
      let size = finalSize(p.pageSize, p.orientation);
      if (size === undefined) {
        const fw = Math.round(first.getWidth());
        const fh = Math.round(first.getHeight());
        size = finalSize(new PageSizeInfo(fw, fh, 'Auto'), p.orientation) ?? [first.getWidth(), first.getHeight()];
      }
      const pw = size[0];
      const ph = size[1];
      let page: pdfService.PdfPage;
      if (s === 0) {
        out.createDocument(pw, ph);
        page = out.getPage(0);
      } else {
        page = out.insertBlankPage(out.getPageCount(), pw, ph);
      }
      const rows = grid[0];
      const cols = grid[1];
      const cellW = pw / cols;
      const cellH = ph / rows;
      const margin = p.marginPercent > 0 ? Math.max(0, Math.min(pw, ph) * p.marginPercent / 100) : 0;
      const availW = margin > 0 ? (pw - (cols + 1) * margin) / cols : cellW;
      const availH = margin > 0 ? (ph - (rows + 1) * margin) / rows : cellH;
      for (let i = 0; i < per; i++) {
        const idx = start + i;
        if (idx >= total) {
          break;
        }
        const src = doc.getPage(idx);
        const sw = src.getWidth();
        const sh = src.getHeight();
        const scale = Math.min(1, Math.min(availW / sw, availH / sh));
        const w = sw * scale;
        const h = sh * scale;
        const col = i % cols;
        const row = Math.floor(i / cols);
        const cellLeft = col * cellW;
        const cellBottom = ph - (row + 1) * cellH;
        let x = 0;
        let y = 0;
        if (margin > 0) {
          x = cellLeft + margin + availW / 2 - w / 2;
          y = cellBottom + margin + availH / 2 - h / 2;
        } else {
          x = cellLeft + (cellW - w) / 2;
          y = cellBottom + (cellH - h) / 2;
        }
        const pm = renderPageScaled(doc, idx, Math.max(36, dpi * scale) / 72);
        const lossless = p.quality >= 1 || await hasTransparency(pm);
        const data = await packer.packToData(pm,
          { format: lossless ? 'image/png' : 'image/jpeg', quality: lossless ? 100 : Math.round(p.quality * 100) });
        pm.release();
        const path = `${dir}/p${n++}.${lossless ? 'png' : 'jpg'}`;
        writeBytes(path, data);
        page.addImageObject(path, x, y, w, h);
      }
    }
  } finally {
    await packer.release();
    doc.releaseDocument();
  }
  return saveDocument(out, tempName('printed', uri));
}

// convertToZip: the pages in groups of `interval`, each group a PDF <name>_<i>.pdf in a ZIP <name>.zip
export async function convertToZip(uri: string, interval: number): Promise<string> {
  const src = openDocument(uri);
  const n = displayName(uri);
  const prefix = n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n;
  const count = src.getPageCount();
  const step = Math.max(1, Math.round(interval));
  const entries: ArchiveSource[] = [];
  let index = 0;
  try {
    for (let start = 0; start < count; start += step) {
      const pages: number[] = [];
      for (let i = start; i < Math.min(count, start + step); i++) {
        pages.push(i);
      }
      const part = newDocFrom(src, pages);
      const path = saveDocument(part, `${prefix}_${index}.pdf`);
      entries.push(new ArchiveSource(`${prefix}_${index}.pdf`, new Uint8Array(readBytes(path))));
      index++;
    }
  } finally {
    src.releaseDocument();
  }
  const zip = await zipEntries(entries);
  const out = outPath(`${prefix}.zip`);
  writeBytes(out, zip.buffer.slice(zip.byteOffset, zip.byteOffset + zip.byteLength) as ArrayBuffer);
  return out;
}

// ------------------------------------------------------------------------------------------- sanitize

export class SanitizeParams {
  metadata: boolean = true;
  annotations: boolean = true;
  forms: boolean = true;
  attachments: boolean = true;
  scripts: boolean = true;
}

// sanitizePdf: document information + XMP (metadata), open / additional actions and document JavaScript
// (scripts), AcroForm + widgets (forms), embedded files + file attachment annotations (attachments), every
// annotation (annotations); page metadata / actions too
export function sanitizePdf(uri: string, p: SanitizeParams): string {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const rootRef = ed.rootRef();
  const root = ed.resolve(rootRef);
  if (rootRef !== undefined && root instanceof PDict) {
    const cat = root.copy();
    if (p.metadata) {
      ed.trailer.remove('Info');
      cat.remove('Metadata');
    }
    if (p.scripts) {
      cat.remove('OpenAction');
      cat.remove('AA');
    }
    if (p.forms) {
      cat.remove('AcroForm');
    }
    const namesV = cat.get('Names');
    const names = ed.resolve(namesV);
    if (names instanceof PDict && (p.attachments || p.scripts)) {
      const n = names.copy();
      if (p.attachments) {
        n.remove('EmbeddedFiles');
      }
      if (p.scripts) {
        n.remove('JavaScript');
      }
      if (namesV instanceof PRef) {
        ed.replaceObject(namesV, n);
      } else {
        cat.set('Names', n);
      }
    }
    ed.replaceObject(rootRef, cat);
  }
  for (const page of ed.pages()) {
    const nd = page.dict.copy();
    let changed = false;
    const annots = ed.resolve(nd.get('Annots'));
    if (annots instanceof PArr) {
      if (p.annotations) {
        nd.set('Annots', new PArr());
        changed = true;
      } else if (p.forms || p.attachments) {
        const kept = new PArr();
        for (const a of annots.items) {
          const ad = ed.resolve(a);
          const st = ad instanceof PDict ? ad.get('Subtype') : undefined;
          const subtype = st instanceof PName ? st.n : '';
          if (!((p.forms && subtype === 'Widget') || (p.attachments && subtype === 'FileAttachment'))) {
            kept.items.push(a);
          }
        }
        if (kept.items.length !== annots.items.length) {
          nd.set('Annots', kept);
          changed = true;
        }
      }
    }
    if (p.metadata && nd.get('Metadata') !== undefined) {
      nd.remove('Metadata');
      changed = true;
    }
    if (p.scripts && nd.get('AA') !== undefined) {
      nd.remove('AA');
      changed = true;
    }
    if (changed) {
      ed.replaceObject(page.ref, nd);
    }
  }
  const out = outPath(tempName('sanitized', uri));
  ensureParent(out);
  ed.saveFull(out);
  return out;
}

// ------------------------------------------------------------------------------------------- annotations

// PdfAnnotationType entries + their string keys
export const ANNOTATION_KEYS: string[] = ['annotation_link', 'annotation_file_attachment', 'annotation_line',
  'annotation_popup', 'annotation_stamp', 'annotation_shapes', 'annotation_text', 'annotation_text_markup',
  'annotation_widget', 'annotation_markup', 'annotation_unknown'];
const MARKUP_SUBTYPES: string[] = ['FileAttachment', 'Line', 'Stamp', 'Square', 'Circle', 'Text', 'Highlight',
  'Underline', 'Squiggly', 'StrikeOut', 'FreeText', 'Polygon', 'PolyLine', 'Caret', 'Ink', 'Sound'];
const KNOWN_SUBTYPES: string[] = ['Link', 'Popup', 'Widget'].concat(MARKUP_SUBTYPES);

// `annotation is PDAnnotationX` for an annotation's /Subtype (PDAnnotation.createAnnotation + the class tree:
// file attachment, line, stamp, square/circle, text and text markup are PDAnnotationMarkup too)
function annotationIs(subtype: string, type: number): boolean {
  switch (type) {
    case 0:
      return subtype === 'Link';
    case 1:
      return subtype === 'FileAttachment';
    case 2:
      return subtype === 'Line';
    case 3:
      return subtype === 'Popup';
    case 4:
      return subtype === 'Stamp';
    case 5:
      return subtype === 'Square' || subtype === 'Circle';
    case 6:
      return subtype === 'Text';
    case 7:
      return subtype === 'Highlight' || subtype === 'Underline' || subtype === 'Squiggly' || subtype === 'StrikeOut';
    case 8:
      return subtype === 'Widget';
    case 9:
      return MARKUP_SUBTYPES.indexOf(subtype) >= 0;
    default:
      return KNOWN_SUBTYPES.indexOf(subtype) < 0;
  }
}

// removeAnnotations: on the chosen pages (all when none) the annotations of the chosen types are taken out of
// /Annots (all of them when every type is chosen)
export function removeAnnotations(uri: string, pages: number[] | undefined, types: number[]): string {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  const all = ed.pages();
  const removeAll = ANNOTATION_KEYS.every((_k: string, i: number) => types.indexOf(i) >= 0);
  const list = pages ?? all.map((_p: PageInfo, i: number) => i);
  const done: Set<number> = new Set();
  for (const idx of list) {
    const pi = Math.max(0, Math.min(all.length - 1, idx));
    if (done.has(pi)) {
      continue;
    }
    done.add(pi);
    const p = all[pi];
    const annots = ed.resolve(p.dict.get('Annots'));
    if (!(annots instanceof PArr)) {
      continue;
    }
    const kept = new PArr();
    if (!removeAll) {
      for (const a of annots.items) {
        const ad = ed.resolve(a);
        const st = ad instanceof PDict ? ad.get('Subtype') : undefined;
        const subtype = st instanceof PName ? st.n : '';
        if (!types.some((t: number) => annotationIs(subtype, t))) {
          kept.items.push(a);
        }
      }
    }
    if (kept.items.length === annots.items.length) {
      continue;
    }
    const nd = p.dict.copy();
    nd.set('Annots', kept);
    ed.replaceObject(p.ref, nd);
  }
  const out = outPath(tempName('annotations_removed', uri));
  ensureParent(out);
  ed.save(out);
  return out;
}

// ------------------------------------------------------------------------------------------- dark mode

// PdfDarkModeTheme entries: background colours (-1 = none) and their string keys
export const DARK_THEME_COLORS: number[] = [0xFF2A2522, 0xFF000000, 0xFF202124, 0xFF101820, 0xFF191E2D, 0xFF19231E,
  0xFF2C241B, 0xFF241B2F, 0xFF2D181E, 0xFF1E2933, -1, -1];
export const DARK_THEME_KEYS: string[] = ['warm', 'classic', 'graphite', 'midnight', 'color_blue', 'color_green',
  'sepia', 'purple', 'burgundy', 'slate', 'negative', 'custom'];
export const DARK_NEGATIVE = 10;
export const DARK_CUSTOM = 11;
// PdfDarkModeParams.supportedBlendModes as BLEND_NAMES indices, and their PDF /BM names (toPdfBlendMode)
export const DARK_BLENDS: number[] = [14, 24, 15, 16, 17, 21, 22, 23, 25, 26, 27, 28];
const PDF_BM: Map<number, string> = new Map([[14, 'Screen'], [24, 'Multiply'], [15, 'Overlay'], [16, 'Darken'],
  [17, 'Lighten'], [21, 'SoftLight'], [22, 'Difference'], [23, 'Exclusion'], [25, 'Hue'], [26, 'Saturation'],
  [27, 'Color'], [28, 'Luminosity'], [18, 'ColorDodge'], [19, 'ColorBurn'], [20, 'HardLight']]);

export class DarkModeParams {
  theme: number = 0;
  customColor: number = 0xFF202124;
  customBlend: number = 14;

  overlayColor(): number {
    return this.theme === DARK_NEGATIVE ? -1 : (this.theme === DARK_CUSTOM ? this.customColor :
    DARK_THEME_COLORS[this.theme]);
  }

  overlayBlend(): number {
    return this.theme === DARK_CUSTOM ? this.customBlend : 14;
  }
}

function rgbOp(c: number): string {
  const f = (v: number) => fmtNum(Math.round(v / 255 * 10000) / 10000);
  return `${f((c >>> 16) & 0xFF)} ${f((c >>> 8) & 0xFF)} ${f(c & 0xFF)} rg`;
}

// convertToDarkMode: per page a white fill prepended; the page content kept in q/Q (resetContext); then fills of
// the crop box with blend modes appended: Saturation white (not Negative), Difference white, the overlay colour
// with Screen (or the custom mode). PDF Kit cannot write ExtGState blend modes: the file is written again by PDF
// Kit, then the change is appended as an incremental update (PdfRaw).
export function convertToDarkMode(uri: string, params: DarkModeParams): string {
  const doc = openDocument(uri);
  const base = saveDocument(doc, 'base.pdf');
  const ed = new PdfEditor(base);
  for (const p of ed.pages()) {
    const box = p.cropBox ?? p.mediaBox;
    const llx = Math.min(box[0], box[2]);
    const lly = Math.min(box[1], box[3]);
    const rect = `${fmtNum(llx)} ${fmtNum(lly)} ${fmtNum(Math.abs(box[2] - box[0]))} ` +
      `${fmtNum(Math.abs(box[3] - box[1]))} re`;
    const qRef = ed.addStream('q\n');
    const preRef = ed.addStream(`1 1 1 rg\n${rect}\nf\n`);
    const res = p.resources ? p.resources.copy() : new PDict();
    const egOld = ed.resolve(res.get('ExtGState'));
    const eg = egOld instanceof PDict ? egOld.copy() : new PDict();
    let post = 'Q\n';
    const fill = (blend: number, color: number) => {
      const bm = PDF_BM.get(blend) ?? 'Screen';
      const name = `ITBDark${bm}`;
      const gs = new PDict();
      gs.set('Type', new PName('ExtGState'));
      gs.set('BM', new PName(bm));
      eg.set(name, gs);
      post += `q\n/${name} gs\n${rgbOp(color)}\n${rect}\nf\nQ\n`;
    };
    if (params.theme !== DARK_NEGATIVE) {
      fill(26, 0xFFFFFFFF);
    }
    fill(22, 0xFFFFFFFF);
    const overlay = params.overlayColor();
    if (overlay !== -1) {
      fill(params.overlayBlend(), overlay);
    }
    const postRef = ed.addStream(post);
    res.set('ExtGState', eg);
    const contents = new PArr();
    contents.items.push(qRef, preRef);
    const old = p.dict.get('Contents');
    const oldR = old instanceof PRef ? ed.resolve(old) : old;
    if (oldR instanceof PArr) {
      contents.items.push(...oldR.items);
    } else if (old instanceof PRef) {
      contents.items.push(old);
    }
    contents.items.push(postRef);
    const nd = p.dict.copy();
    nd.set('Contents', contents);
    nd.set('Resources', res);
    ed.replaceObject(p.ref, nd);
  }
  // document.version = 1.4 at least (blend modes)
  const rootRef = ed.rootRef();
  const root = ed.resolve(rootRef);
  if (ed.version < 1.4 && rootRef !== undefined && root instanceof PDict) {
    const r = root.copy();
    r.set('Version', new PName('1.4'));
    ed.replaceObject(rootRef, r);
  }
  const out = outPath(tempName('dark_mode', uri));
  ensureParent(out);
  ed.save(out);
  return out;
}

// ------------------------------------------------------------------------------------------- compare

// a page drawn at 144 dpi as BGRA bytes (undefined past the document's end)
function pageBgra(doc: pdfService.PdfDocument, index: number): image.PixelMap | undefined {
  if (index >= doc.getPageCount()) {
    return undefined;
  }
  return renderPageScaled(doc, index, 2);
}

// the picture stretched to w x h as BGRA bytes; none = white (createBitmap + eraseColor(WHITE))
async function bgraOf(pm: image.PixelMap | undefined, w: number, h: number): Promise<Uint8Array> {
  const out = new Uint8Array(w * h * 4);
  if (pm === undefined) {
    out.fill(255);
    return out;
  }
  const s = pm.getImageInfoSync().size;
  await pm.scale(w / s.width, h / s.height);
  const info = pm.getImageInfoSync();
  const sw = Math.min(w, info.size.width);
  const sh = Math.min(h, info.size.height);
  const buf = new ArrayBuffer(info.size.width * info.size.height * 4);
  pm.readPixelsToBufferSync(buf);
  const src = new Uint8Array(buf);
  const rgba = info.pixelFormat === image.PixelMapFormat.RGBA_8888;
  out.fill(255);
  for (let y = 0; y < sh; y++) {
    for (let x = 0; x < sw; x++) {
      const si = (y * info.size.width + x) * 4;
      const di = (y * w + x) * 4;
      out[di] = rgba ? src[si + 2] : src[si];
      out[di + 1] = src[si + 1];
      out[di + 2] = rgba ? src[si] : src[si + 2];
      out[di + 3] = src[si + 3];
    }
  }
  return out;
}

// comparePdfs + createPdfDifferenceBitmap: page by page (up to the longer document) both pages drawn at 144 dpi
// (a missing page is white), stretched to the larger size capped at 1600 px, the differences highlighted
// (ImageDiffTool.highlightDifferences, threshold 4) and the result put on a page of its pixel size (JPEG 90)
export async function comparePdfs(firstUri: string, secondUri: string, highlightColor: number,
  comparisonType: string): Promise<string> {
  const first = openDocument(firstUri);
  let second: pdfService.PdfDocument;
  try {
    second = openDocument(secondUri);
  } catch (e) {
    first.releaseDocument();
    throw e as Error;
  }
  const out = new pdfService.PdfDocument();
  const dir = `${pdfDir()}/compare_${Date.now()}_${seq++}`;
  fs.mkdirSync(dir, true);
  const packer = image.createImagePacker();
  try {
    const pageCount = Math.max(first.getPageCount(), second.getPageCount());
    // two pages at a time (each already uses the task pool), written in order
    for (let start = 0; start < pageCount; start += 2) {
      const batch: Promise<DiffResult>[] = [];
      for (let i = start; i < Math.min(pageCount, start + 2); i++) {
        batch.push(comparePage(first, second, i, comparisonType, highlightColor));
      }
      const results = await Promise.all(batch);
      for (let k = 0; k < results.length; k++) {
        await addDiffPage(out, packer, dir, start + k, results[k]);
      }
    }
  } finally {
    await packer.release();
    first.releaseDocument();
    second.releaseDocument();
  }
  return saveDocument(out, tempName('compared'));
}

// createPdfDifferenceBitmap for page i of both documents
async function comparePage(first: pdfService.PdfDocument, second: pdfService.PdfDocument, i: number,
  comparisonType: string, highlightColor: number): Promise<DiffResult> {
  const a = pageBgra(first, i);
  const b = pageBgra(second, i);
  const as = a !== undefined ? a.getImageInfoSync().size : undefined;
  const bs = b !== undefined ? b.getImageInfoSync().size : undefined;
  const sourceWidth = Math.max(as !== undefined ? as.width : 1, bs !== undefined ? bs.width : 1);
  const sourceHeight = Math.max(as !== undefined ? as.height : 1, bs !== undefined ? bs.height : 1);
  const scale = Math.min(1, 1600 / Math.max(sourceWidth, sourceHeight));
  const w = Math.max(1, Math.round(sourceWidth * scale));
  const h = Math.max(1, Math.round(sourceHeight * scale));
  const pa = await bgraOf(a, w, h);
  const pb = await bgraOf(b, w, h);
  a?.release();
  b?.release();
  if (comparisonType === 'SSIM' || comparisonType === 'NCC') {
    // the Gaussian windows per channel run in parallel, then one pass combines them
    const tasks: Promise<Object>[] = [];
    for (let c = 0; c < 4; c++) {
      tasks.push(taskpool.execute(new taskpool.Task(channelTask, pa.buffer.slice(0), pb.buffer.slice(0), w, h, c,
        comparisonType)));
    }
    const maps = (await Promise.all(tasks)) as ChannelMap[];
    return (await taskpool.execute(new taskpool.Task(combineTask, pa.buffer,
      maps.map((m: ChannelMap): ArrayBuffer => m.map), maps.map((m: ChannelMap): number => m.score), w, h,
      comparisonType, highlightColor, 4))) as DiffResult;
  }
  return (await taskpool.execute(new taskpool.Task(diffTask, pa.buffer, pb.buffer, w, h, comparisonType,
    highlightColor, 4))) as DiffResult;
}

async function addDiffPage(out: pdfService.PdfDocument, packer: image.ImagePacker, dir: string, i: number,
  res: DiffResult): Promise<void> {
  const w = res.width;
  const h = res.height;
  {
      // setHasAlpha(false): the result is opaque
      const px = new Uint8Array(res.pixels);
      for (let k = 3; k < px.length; k += 4) {
        px[k] = 255;
      }
      const pm = await image.createPixelMap(res.pixels, {
        size: { width: w, height: h }, srcPixelFormat: image.PixelMapFormat.BGRA_8888,
        pixelFormat: image.PixelMapFormat.BGRA_8888, alphaType: image.AlphaType.OPAQUE
      });
      const data = await packer.packToData(pm, { format: 'image/jpeg', quality: 90 });
      pm.release();
      const path = `${dir}/p${i}.jpg`;
      writeBytes(path, data);
      let page: pdfService.PdfPage;
      if (i === 0) {
        out.createDocument(w, h);
        page = out.getPage(0);
      } else {
        page = out.insertBlankPage(out.getPageCount(), w, h);
      }
      page.addImageObject(path, 0, 0, w, h);
  }
}

// ------------------------------------------------------------------------------------------- contact sheet

export class ContactSheetParams {
  columns: number = 3;
  rows: number = 4;
  margin: number = 24;
  spacing: number = 8;
  quality: number = 0.85;
}

// replace(Regex("[\\p{Cc}\\p{Cf}]"), " "): control and format characters become spaces
function controlsToSpaces(s: string): string {
  let r = '';
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    const isCc = c < 0x20 || (c >= 0x7F && c <= 0x9F);
    const isCf = c === 0xAD || (c >= 0x600 && c <= 0x605) || c === 0x61C || c === 0x6DD || c === 0x70F ||
      c === 0x180E || (c >= 0x200B && c <= 0x200F) || (c >= 0x202A && c <= 0x202E) ||
      (c >= 0x2060 && c <= 0x2064) || (c >= 0x2066 && c <= 0x206F) || c === 0xFEFF ||
      (c >= 0xFFF9 && c <= 0xFFFB);
    r += isCc || isCf ? ' ' : s.charAt(i);
  }
  return r;
}

// fitPdfWidth: the text, or as much of it as fits with "…" after it
function fitPdfWidth(font: TtfFont, text: string, size: number, maxWidth: number): string {
  if (text.length === 0 || font.widthEm(text) * size <= maxWidth) {
    return text;
  }
  let result = text;
  while (result.length > 0) {
    result = result.substring(0, result.length - 1);
    const candidate = font.clean(result.trimEnd() + '…');
    if (font.widthEm(candidate) * size <= maxWidth) {
      return candidate;
    }
  }
  return '';
}

// createContactSheet: A4 pages, columns x rows cells inside the margin with spacing between them; each image
// decoded at up to 300 dpi of its cell, fitted and centred above its caption lines (9 pt, 11 pt apart, 4 pt
// below the image, centred, cut to the cell width); "PDF_contact_sheet_<time>.pdf"
export async function createContactSheet(imageUris: string[], captions: string[][],
  p: ContactSheetParams): Promise<string> {
  if (imageUris.length === 0) {
    throw new Error('No PDF created');
  }
  const columns = Math.min(10, Math.max(1, Math.round(p.columns)));
  const rows = Math.min(10, Math.max(1, Math.round(p.rows)));
  const pageWidth = 595.27563;
  const pageHeight = 841.8898;
  const margin = Math.min(Math.max(0, p.margin), Math.min(pageWidth, pageHeight) / 3);
  const spacing = Math.max(0, p.spacing);
  const cellWidth = (pageWidth - margin * 2 - spacing * (columns - 1)) / columns;
  const cellHeight = (pageHeight - margin * 2 - spacing * (rows - 1)) / rows;
  if (cellWidth <= 0 || cellHeight <= 0) {
    throw new Error('Invalid contact sheet layout');
  }
  let maxCaptionLines = 0;
  for (const c of captions) {
    maxCaptionLines = Math.max(maxCaptionLines, c.length);
  }
  const fontSize = 9;
  const lineHeight = 11;
  const captionGap = 4;
  const captionHeight = maxCaptionLines > 0 ? captionGap + maxCaptionLines * lineHeight : 0;
  const imageHeight = Math.max(1, cellHeight - captionHeight);
  const imageScale = 300 / 72;
  const decodeW = Math.min(4096, Math.max(64, Math.round(cellWidth * imageScale)));
  const decodeH = Math.min(4096, Math.max(64, Math.round(imageHeight * imageScale)));
  const perPage = columns * rows;
  const out = new pdfService.PdfDocument();
  const dir = `${pdfDir()}/sheet_${Date.now()}_${seq++}`;
  fs.mkdirSync(dir, true);
  const packer = image.createImagePacker();
  // where each caption goes: [page, x of the cell, y of the image bottom]
  const placed: number[][] = [];
  try {
    const pages = Math.ceil(imageUris.length / perPage);
    for (let pi = 0; pi < pages; pi++) {
      let page: pdfService.PdfPage;
      if (pi === 0) {
        out.createDocument(pageWidth, pageHeight);
        page = out.getPage(0);
      } else {
        page = out.insertBlankPage(out.getPageCount(), pageWidth, pageHeight);
      }
      for (let ci = 0; ci < perPage; ci++) {
        const index = pi * perPage + ci;
        if (index >= imageUris.length) {
          break;
        }
        const column = ci % columns;
        const row = Math.floor(ci / columns);
        const cellX = margin + column * (cellWidth + spacing);
        const cellTop = pageHeight - margin - row * (cellHeight + spacing);
        let pm: image.PixelMap | undefined = undefined;
        try {
          pm = await decodeFitted(imageUris[index], decodeW, decodeH);
        } catch (e) {
          pm = undefined;
        }
        if (pm === undefined) {
          placed.push([]);
          continue;
        }
        const size = pm.getImageInfoSync().size;
        const scale = Math.min(cellWidth / size.width, imageHeight / size.height);
        const drawWidth = size.width * scale;
        const drawHeight = size.height * scale;
        const drawX = cellX + (cellWidth - drawWidth) / 2;
        const drawY = cellTop - imageHeight + (imageHeight - drawHeight) / 2;
        const lossless = p.quality >= 1 || await hasTransparency(pm);
        const data = await packer.packToData(pm,
          { format: lossless ? 'image/png' : 'image/jpeg', quality: lossless ? 100 : Math.round(p.quality * 100) });
        pm.release();
        const path = `${dir}/i${index}.${lossless ? 'png' : 'jpg'}`;
        writeBytes(path, data);
        page.addImageObject(path, drawX, drawY, drawWidth, drawHeight);
        placed.push([pi, cellX, drawY]);
      }
    }
  } finally {
    await packer.release();
  }
  const name = tempName('contact_sheet');
  const base = saveDocument(out, name);
  if (maxCaptionLines === 0) {
    return base;
  }
  const font = await loadPdfTtf();
  const ed = new PdfEditor(base);
  const fw = new PdfFontWriter(font, ed);
  const edPages = ed.pages();
  // one content append per page (appendContent rewrites the page's content array each time)
  const pageOps: string[] = edPages.map((): string => '');
  for (let i = 0; i < placed.length; i++) {
    const at = placed[i];
    const lines = i < captions.length ? captions[i] : [];
    if (at.length === 0 || lines.length === 0 || at[0] >= edPages.length) {
      continue;
    }
    let ops = '';
    lines.forEach((raw: string, lineIndex: number) => {
      const caption = fitPdfWidth(font, font.clean(cleanPdfText(controlsToSpaces(raw).trim())), fontSize, cellWidth);
      if (caption.length === 0) {
        return;
      }
      const textWidth = font.widthEm(caption) * fontSize;
      const x = at[1] + (cellWidth - textWidth) / 2;
      const y = at[2] - captionGap - fontSize - lineIndex * lineHeight;
      ops += `BT\n/ITBF1 ${fmtNum(fontSize)} Tf\n0 g\n${fmtNum(x)} ${fmtNum(y)} Td\n${fw.encode(caption)} Tj\nET\n`;
    });
    pageOps[at[0]] += ops;
  }
  pageOps.forEach((ops: string, pi: number) => {
    if (ops.length > 0) {
      ed.appendContent(edPages[pi], (res: PDict) => {
        ed.subResources(res, 'Font').set('ITBF1', fw.ref);
        return ops;
      });
    }
  });
  fw.finish(ed);
  const outFile = outPath(name);
  ensureParent(outFile);
  ed.save(outFile);
  return outFile;
}

// imageGetter.getImage(uri, size): the image decoded no larger than w x h (aspect kept)
async function decodeFitted(uri: string, w: number, h: number): Promise<image.PixelMap> {
  const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const src = image.createImageSource(file.fd);
    try {
      const info = await src.getImageInfo();
      const k = Math.min(1, w / info.size.width, h / info.size.height);
      const opts: image.DecodingOptions = {
        desiredSize: {
          width: Math.max(1, Math.round(info.size.width * k)),
          height: Math.max(1, Math.round(info.size.height * k))
        }
      };
      return await src.createPixelMap(opts);
    } finally {
      await src.release();
    }
  } finally {
    fs.closeSync(file);
  }
}

// ------------------------------------------------------------------------------------------- text (OCR tool)

// stripText (PDFTextStripper per page, trimmed): PdfPage.getTextContent() (PDF Kit's own extraction, which also
// reads text inside form XObjects and nested blocks); when it fails or finds nothing, the page's top-level text
// objects in content order: a new line where the baseline moves, a space between pieces on one line that do not touch
export function stripPdfText(uri: string): string[] {
  const doc = openDocument(uri);
  const pages: string[] = [];
  try {
    for (let i = 0; i < doc.getPageCount(); i++) {
      const page = doc.getPage(i);
      try {
        let s = '';
        try {
          s = (page.getTextContent() ?? '').replace(/\r\n?/g, '\n');
        } catch (e) {
          s = '';
        }
        if (s.trim().length === 0) {
          s = graphicsObjectsText(page);
        }
        pages.push(s.trim());
      } finally {
        try {
          page.release();
        } catch (e) {
          // the page goes with the document below
        }
      }
    }
  } finally {
    doc.releaseDocument();
  }
  return pages;
}

function graphicsObjectsText(page: pdfService.PdfPage): string {
  const objs = page.getGraphicsObjects();
  let s = '';
  let lastY = Number.NaN;
  for (const o of objs) {
    if (o.type !== pdfService.GraphicsObjectType.OBJECT_TEXT) {
      continue;
    }
    const t = o as pdfService.TextObject;
    const piece = t.text ?? '';
    if (piece.length === 0) {
      continue;
    }
    if (s.length > 0) {
      if (Math.abs(t.y - lastY) > 1) {
        s += '\n';
      } else if (!s.endsWith(' ') && !piece.startsWith(' ')) {
        s += ' ';
      }
    }
    s += piece;
    lastY = t.y;
  }
  return s;
}

// OCRPdfToolComponent.stripText + createTargetFilename: "--- Page N ---\n<text>\n\n" per page, "<name>_extracted.txt"
export function pdfTextFile(uri: string): string {
  const text = stripPdfText(uri).map((t: string, i: number) => `--- ${tr('page')} ${i + 1} ---\n${t}\n\n`).join('');
  const n = displayName(uri);
  const base = n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n;
  const path = outPath(`${base}_extracted.txt`);
  const u8 = new util.TextEncoder().encodeInto(text);
  writeBytes(path, u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength) as ArrayBuffer);
  return path;
}

// extractPagesFromPdf: every page drawn at 72 dpi and cached as PNG
export async function extractPagesFromPdf(uri: string): Promise<string[]> {
  const doc = openDocument(uri);
  const dir = `${pdfDir()}/pages_${Date.now()}_${seq++}`;
  fs.mkdirSync(dir, true);
  const packer = image.createImagePacker();
  const out: string[] = [];
  try {
    for (let i = 0; i < doc.getPageCount(); i++) {
      const pm = renderPageScaled(doc, i, 1);
      const data = await packer.packToData(pm, { format: 'image/png', quality: 100 });
      pm.release();
      const p = `${dir}/page_${i + 1}.png`;
      writeBytes(p, data);
      out.push(uriOfPath(p));
    }
  } finally {
    doc.releaseDocument();
    await packer.release();
  }
  return out;
}

// ------------------------------------------------------------------------------------------- comic book to PDF

export const COMIC_LTR = 0;
export const COMIC_RTL = 1;

export class ComicParams {
  reversePageOrder: boolean = false;
  readingDirection: number = COMIC_LTR;
  splitWidePages: boolean = false;
  skipCover: boolean = false;
  quality: number = 100;
  // undefined = PageSize.Auto
  pageSize: PageSizeInfo | undefined = undefined;
}

const COMIC_IMAGE_EXT: string[] = ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'tif', 'tiff', 'heif', 'heic', 'avif',
  'jxl', 'jp2', 'qoi'];
const COMIC_ARCHIVE_EXT: string[] = ['cbr', 'cbz', 'cb7', 'cbt'];
const MAX_PDF_PAGE_SIZE = 14400;
const COMIC_SPREAD_RATIO = 1.2;

function extOf(name: string): string {
  const i = name.lastIndexOf('.');
  return i >= 0 ? name.substring(i + 1).toLowerCase() : '';
}

// Uri.isSupportedComicArchive
export function isSupportedComicArchive(uri: string): boolean {
  return COMIC_ARCHIVE_EXT.indexOf(extOf(displayName(uri))) >= 0;
}

function isDigit(c: string): boolean {
  return c >= '0' && c <= '9';
}

function firstNonDigit(s: string, start: number): number {
  let i = start;
  while (i < s.length && isDigit(s.charAt(i))) {
    i++;
  }
  return i;
}

function cmp(a: number, b: number): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

function cmpStr(a: string, b: string): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

// String.naturalCompareTo
export function naturalCompare(a: string, b: string): number {
  let i = 0;
  let j = 0;
  while (i < a.length && j < b.length) {
    const x = a.charAt(i);
    const y = b.charAt(j);
    if (isDigit(x) && isDigit(y)) {
      const ie = firstNonDigit(a, i);
      const je = firstNonDigit(b, j);
      const n1 = a.substring(i, ie);
      const n2 = b.substring(j, je);
      const s1 = n1.replace(/^0+/, '') || '0';
      const s2 = n2.replace(/^0+/, '') || '0';
      let r = cmp(s1.length, s2.length);
      if (r !== 0) {
        return r;
      }
      r = cmpStr(s1, s2);
      if (r !== 0) {
        return r;
      }
      r = cmp(n1.length, n2.length);
      if (r !== 0) {
        return r;
      }
      i = ie;
      j = je;
    } else {
      let r = cmpStr(x.toLowerCase(), y.toLowerCase());
      if (r !== 0) {
        return r;
      }
      r = cmpStr(x, y);
      if (r !== 0) {
        return r;
      }
      i++;
      j++;
    }
  }
  return cmp(a.length - i, b.length - j);
}

function readUriBytes(uri: string): Uint8Array {
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    let off = 0;
    while (off < size) {
      const n = fs.readSync(f.fd, buf, { offset: off, length: size - off });
      if (n <= 0) {
        break;
      }
      off += n;
    }
    return new Uint8Array(buf);
  } finally {
    fs.closeSync(f);
  }
}

function rmTree(dir: string): void {
  try {
    fs.rmdirSync(dir);
  } catch (e) {
    // already gone
  }
}

// convertComicBookToPdf: the archive's images (natural path order, cover skipped, order reversed), each one page
// (or two halves of a wide spread) fitted and centred on its page; the catalog's ViewerPreferences carry the
// reading direction. "<name>_comic.pdf"
export async function convertComicBookToPdf(uri: string, passphrase: string | undefined,
  params: ComicParams): Promise<string> {
  const tmp = `${pdfDir()}/comic_${Date.now()}_${seq++}`;
  fs.mkdirSync(tmp, true);
  try {
    const bytes = readUriBytes(uri);
    const opts = new ExtractOptions();
    opts.createSubfolder = false;
    const files: string[] = [];
    await extractArchive(bytes, displayName(uri), passphrase ?? '', opts,
      (segments: string[], isDir: boolean, data: Uint8Array) => {
        if (isDir || COMIC_IMAGE_EXT.indexOf(extOf(segments[segments.length - 1])) < 0) {
          return;
        }
        let rel = segments.join('/');
        // safeUniqueFile: "name (2).ext", "name (3).ext", ...
        if (files.indexOf(rel) >= 0) {
          const last = segments[segments.length - 1];
          const dot = last.lastIndexOf('.');
          const base = dot > 0 ? last.substring(0, dot) : last;
          const suffix = dot > 0 ? last.substring(dot) : '';
          const parent = segments.slice(0, segments.length - 1).join('/');
          let k = 2;
          do {
            rel = `${parent.length > 0 ? parent + '/' : ''}${base} (${k})${suffix}`;
            k++;
          } while (files.indexOf(rel) >= 0);
        }
        files.push(rel);
        writeBytes(`${tmp}/${rel}`, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as
        ArrayBuffer);
      }, () => false);
    let images = files.slice().sort(naturalCompare);
    if (params.skipCover) {
      images = images.slice(1);
    }
    if (params.reversePageOrder) {
      images = images.reverse();
    }
    if (images.length === 0) {
      throw new Error('No supported images found in comic book archive');
    }
    const out = new pdfService.PdfDocument();
    const packer = image.createImagePacker();
    let pageCount = 0;
    const addPage = (path: string, w: number, h: number): void => {
      let pw: number;
      let ph: number;
      if (params.pageSize === undefined) {
        const s = Math.min(1, MAX_PDF_PAGE_SIZE / Math.max(w, h));
        pw = w * s;
        ph = h * s;
      } else {
        pw = params.pageSize.width;
        ph = params.pageSize.height;
      }
      const scale = Math.min(pw / w, ph / h);
      const dw = w * scale;
      const dh = h * scale;
      let page: pdfService.PdfPage;
      if (pageCount === 0) {
        out.createDocument(pw, ph);
        page = out.getPage(0);
      } else {
        page = out.insertBlankPage(out.getPageCount(), pw, ph);
      }
      page.addImageObject(path, (pw - dw) / 2, (ph - dh) / 2, dw, dh);
      pageCount++;
    };
    const q = Math.min(100, Math.max(0, Math.round(params.quality)));
    try {
      let n = 0;
      for (const rel of images) {
        const file = `${tmp}/${rel}`;
        const ext = extOf(rel);
        let src: image.ImageSource | undefined = undefined;
        try {
          src = image.createImageSource(file);
          const info = await src.getImageInfo();
          const w = info.size.width;
          const h = info.size.height;
          if (w <= 0 || h <= 0) {
            continue;
          }
          if ((ext === 'jpg' || ext === 'jpeg') && q >= 100 && !params.splitWidePages) {
            // the original JPEG goes in as it is
            addPage(file, w, h);
            continue;
          }
          // toComicPages: a spread wider than 1.2 x its height is cut into halves, in reading order
          const regions: number[][] = [];
          if (params.splitWidePages && w > h * COMIC_SPREAD_RATIO) {
            const lw = Math.floor(w / 2);
            const left = [0, lw];
            const right = [lw, w - lw];
            if (params.readingDirection === COMIC_LTR) {
              regions.push(left, right);
            } else {
              regions.push(right, left);
            }
          } else {
            regions.push([0, w]);
          }
          for (const r of regions) {
            const opts: image.DecodingOptions = r[1] === w ? {} : {
              desiredRegion: { size: { width: r[1], height: h }, x: r[0], y: 0 }
            };
            const pm = await src.createPixelMap(opts);
            // asXObject: LosslessFactory at quality 100, JPEG below (an image with alpha stays lossless)
            const lossless = q >= 100 || await hasTransparency(pm);
            const data = await packer.packToData(pm,
              { format: lossless ? 'image/png' : 'image/jpeg', quality: lossless ? 100 : q });
            const size = pm.getImageInfoSync().size;
            pm.release();
            const p = `${tmp}/__page_${n++}.${lossless ? 'png' : 'jpg'}`;
            writeBytes(p, data);
            addPage(p, size.width, size.height);
          }
        } catch (e) {
          // imageGetter.getImage() == null: the image is skipped
        } finally {
          if (src !== undefined) {
            await src.release();
          }
        }
      }
    } finally {
      await packer.release();
    }
    if (pageCount === 0) {
      out.releaseDocument();
      throw new Error('No supported images found');
    }
    const name = tempName('comic', uri);
    const base = saveDocument(out, name);
    // documentCatalog.viewerPreferences.readingDirection
    const ed = new PdfEditor(base);
    const rootRef = ed.rootRef();
    const root = rootRef !== undefined ? ed.resolve(rootRef) : undefined;
    if (rootRef !== undefined && root instanceof PDict) {
      const vp = new PDict();
      vp.set('Direction', new PName(params.readingDirection === COMIC_LTR ? 'L2R' : 'R2L'));
      const nr = root.copy();
      nr.set('ViewerPreferences', vp);
      ed.replaceObject(rootRef, nr);
      const outFile = outPath(name);
      ensureParent(outFile);
      ed.save(outFile);
      return outFile;
    }
    return base;
  } finally {
    rmTree(tmp);
  }
}

export async function pdfFromPixelMaps(name: string, pages: image.PixelMap[], sizes: number[][],
  quality: number): Promise<string> {
  const out = new pdfService.PdfDocument();
  const dir = `${pdfDir()}/img_${Date.now()}_${seq++}`;
  fs.mkdirSync(dir, true);
  const packer = image.createImagePacker();
  for (let i = 0; i < pages.length; i++) {
    // asXObject: LosslessFactory at quality 100, JPEGFactory below - which keeps an image's alpha as a soft
    // mask; PDF Kit's JPEG image object cannot, so an image with alpha goes in losslessly to keep it
    const lossless = quality >= 100 || await hasTransparency(pages[i]);
    const data = await packer.packToData(pages[i],
      { format: lossless ? 'image/png' : 'image/jpeg', quality: lossless ? 100 : quality });
    const p = `${dir}/p${i}.${lossless ? 'png' : 'jpg'}`;
    writeBytes(p, data);
    const w = sizes[i][0];
    const h = sizes[i][1];
    let page: pdfService.PdfPage;
    if (i === 0) {
      out.createDocument(w, h);
      page = out.getPage(0);
    } else {
      page = out.insertBlankPage(out.getPageCount(), w, h);
    }
    page.addImageObject(p, 0, 0, w, h);
  }
  await packer.release();
  return saveDocument(out, name);
}
