// DefaultPdfFont (core/resources): the app's "universal bold" TTF, shipped gzipped (raw/image_toolbox_universal_bold.gz),
// unpacked once into <files>/pdf-fonts/image_toolbox_universal_bold-<key>.ttf. Used for the text the PDF tools
// write (page numbers, watermark, captions) and by the previews (rememberPdfTextStyle).
import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { text } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';

const NAME = 'image_toolbox_universal_bold';
const CACHE_KEY = '5299e3b5fc3352dd';
const FILE_SIZE = 5359124;
export const PDF_FONT_FAMILY = 'ITBUniversalBold';

let cached: string = '';
let loaded: boolean = false;

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function isValid(path: string): boolean {
  try {
    return fs.accessSync(path) && fs.statSync(path).size === FILE_SIZE;
  } catch (e) {
    return false;
  }
}

export async function pdfFontPath(): Promise<string> {
  if (cached.length > 0 && isValid(cached)) {
    return cached;
  }
  const c = ctx();
  const dir = `${c.filesDir}/pdf-fonts`;
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir, true);
  }
  const target = `${dir}/${NAME}-${CACHE_KEY}.ttf`;
  if (isValid(target)) {
    cached = target;
    return target;
  }
  const gzPath = `${c.cacheDir}/${NAME}.gz`;
  const data = c.resourceManager.getRawFileContentSync(`fonts/${NAME}.gz`);
  const gf = fs.openSync(gzPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(gf.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
  fs.closeSync(gf);
  const tmp = `${dir}/${NAME}.tmp`;
  const out = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  const gz = zlib.createGZipSync();
  await gz.gzopen(gzPath, 'rb');
  const buf = new ArrayBuffer(256 * 1024);
  while (true) {
    const n = await gz.gzread(buf);
    if (n <= 0) {
      break;
    }
    fs.writeSync(out.fd, buf, { length: n });
  }
  await gz.gzclose();
  fs.closeSync(out);
  fs.unlinkSync(gzPath);
  if (fs.accessSync(target)) {
    fs.unlinkSync(target);
  }
  fs.renameSync(tmp, target);
  cached = target;
  return target;
}

// the font for measuring and for ArkUI Text (fontFamily PDF_FONT_FAMILY)
export async function ensurePdfFontLoaded(): Promise<void> {
  if (loaded) {
    return;
  }
  const path = await pdfFontPath();
  text.FontCollection.getGlobalInstance().loadFontSync(PDF_FONT_FAMILY, `file://${path}`);
  loaded = true;
}

export class TextMeasure {
  // advance width / ascent / descent per 1 unit of font size (ascent > 0, descent > 0 below the baseline)
  widthEm: number = 0;
  ascentEm: number = 0;
  descentEm: number = 0;
}

// font.getStringWidth(text) / 1000 and the font's ascent / descent, measured at size 100
export function measurePdfText(s: string): TextMeasure {
  const m = new TextMeasure();
  const style: text.TextStyle = { fontFamilies: [PDF_FONT_FAMILY], fontSize: 100 };
  const ps: text.ParagraphStyle = { textStyle: style, maxLines: 1 };
  const pb = new text.ParagraphBuilder(ps, text.FontCollection.getGlobalInstance());
  pb.pushStyle(style);
  pb.addText(s.length > 0 ? s : ' ');
  const p = pb.build();
  p.layoutSync(1000000);
  m.widthEm = Math.max(0.001, p.getMaxIntrinsicWidth() / 100);
  const lines = p.getLineMetrics();
  if (lines.length > 0) {
    m.ascentEm = lines[0].ascent / 100;
    m.descentEm = lines[0].descent / 100;
  } else {
    m.ascentEm = 0.93;
    m.descentEm = 0.25;
  }
  return m;
}

// the TTF's 'name' table entries (id -> string): 1 family, 4 full name, 6 PostScript name
export function ttfNames(path: string): Map<number, string> {
  const res: Map<number, string> = new Map();
  const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const head = new ArrayBuffer(12 + 16 * 64);
    fs.readSync(f.fd, head, { offset: 0 });
    const dv = new DataView(head);
    const numTables = dv.getUint16(4);
    let nameOff = -1;
    for (let i = 0; i < numTables && i < 64; i++) {
      const o = 12 + i * 16;
      const tag = String.fromCharCode(dv.getUint8(o), dv.getUint8(o + 1), dv.getUint8(o + 2), dv.getUint8(o + 3));
      if (tag === 'name') {
        nameOff = dv.getUint32(o + 8);
      }
    }
    if (nameOff < 0) {
      return res;
    }
    const nb = new ArrayBuffer(65536);
    const read = fs.readSync(f.fd, nb, { offset: nameOff });
    const nv = new DataView(nb, 0, read);
    const count = nv.getUint16(2);
    const strOff = nv.getUint16(4);
    for (let i = 0; i < count; i++) {
      const r = 6 + i * 12;
      const platform = nv.getUint16(r);
      const id = nv.getUint16(r + 6);
      const len = nv.getUint16(r + 8);
      const off = nv.getUint16(r + 10);
      if (res.has(id) || strOff + off + len > read) {
        continue;
      }
      let s = '';
      if (platform === 3 || platform === 0) {
        for (let k = 0; k + 1 < len; k += 2) {
          s += String.fromCharCode(nv.getUint16(strOff + off + k));
        }
      } else {
        for (let k = 0; k < len; k++) {
          s += String.fromCharCode(nv.getUint8(strOff + off + k));
        }
      }
      res.set(id, s);
    }
  } catch (e) {
  } finally {
    fs.closeSync(f);
  }
  return res;
}

// cleanPdfText: control characters removed, at most 2000 characters
export function cleanPdfText(s: string): string {
  return s.replace(/[\u0000-\u001F\u007F]/g, '').substring(0, 2000);
}
