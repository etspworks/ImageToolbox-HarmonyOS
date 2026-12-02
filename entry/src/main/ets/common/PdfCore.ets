import { pdfService } from '@kit.PDFKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { encode } from './ImageCore';

// Copies any uri into the app cache so PDF Kit (path based) can read it
export function copyToCache(ctx: common.Context, uri: string, name: string): string {
  const path = ctx.cacheDir + '/' + name;
  const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  const dst = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.copyFileSync(src.fd, dst.fd);
  fs.closeSync(src);
  fs.closeSync(dst);
  return path;
}

export function readFile(path: string): ArrayBuffer {
  const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
  const size = fs.statSync(f.fd).size;
  const buf = new ArrayBuffer(size);
  fs.readSync(f.fd, buf);
  fs.closeSync(f);
  return buf;
}

// Images to PDF: one page per image, page size = image size (pt)
export async function imagesToPdf(ctx: common.Context, uris: string[]): Promise<ArrayBuffer> {
  const doc = new pdfService.PdfDocument();
  let created = false;
  for (let i = 0; i < uris.length; i++) {
    const src = fs.openSync(uris[i], fs.OpenMode.READ_ONLY);
    const isrc = image.createImageSource(src.fd);
    const pm = await isrc.createPixelMap();
    await isrc.release();
    fs.closeSync(src);
    const info = pm.getImageInfoSync();
    const data = await encode(pm, 'image/jpeg', 95);
    pm.release();
    const imgPath = `${ctx.cacheDir}/pdf_img_${i}.jpg`;
    const f = fs.openSync(imgPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, data);
    fs.closeSync(f);
    const w = info.size.width;
    const h = info.size.height;
    let page: pdfService.PdfPage;
    if (!created) {
      doc.createDocument(w, h);
      created = true;
      page = doc.getPage(0);
    } else {
      page = doc.insertBlankPage(doc.getPageCount(), w, h);
    }
    page.addImageObject(imgPath, 0, 0, w, h);
  }
  const out = `${ctx.cacheDir}/out.pdf`;
  doc.saveDocument(out);
  doc.releaseDocument();
  return readFile(out);
}

export class PdfPages {
  doc: pdfService.PdfDocument = new pdfService.PdfDocument();
  count: number = 0;
}

export function openPdf(path: string, password?: string): PdfPages | undefined {
  const p = new PdfPages();
  const r = p.doc.loadDocument(path, password ?? '');
  if (r !== pdfService.ParseResult.PARSE_SUCCESS) {
    return undefined;
  }
  p.count = p.doc.getPageCount();
  return p;
}

export function renderPage(p: PdfPages, index: number): image.PixelMap {
  return p.doc.getPage(index).getPagePixelMap();
}
