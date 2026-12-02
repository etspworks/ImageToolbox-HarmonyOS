// Port of feature/palette-pdf AndroidPalettePdfExporter + PalettePdfRenderer: A4 pages (595 x 842 pt) with an
// optional header (source file name / palette name), the source image (first page, at most 220 pt high) and the
// colour cards (swatch + name + hex) in a grid; page numbers at the bottom right. Drawn as PDF vector content
// (PdfEditor content streams, the app's embedded font) like Android's PdfDocument canvas.
import { pdfService } from '@kit.PDFKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { displayName, ensureParent, imageXObject, outPath, saveDocument } from '../PdfOps';
import { fmtNum, PDict, PdfEditor, PName, PRef } from '../PdfRaw';
import { cleanPdfText } from '../PdfFont';
import { loadPdfTtf, PdfFontWriter, TtfFont } from '../PdfTtf';
import { loadImage } from '../ImageCore';
import { extractImageColorPalette, PaletteData } from './ImagePalette';
import { Palette, PaletteColor } from './PaletteModel';
import { entriesFor, getCoder, matchingFilename, paletteFormatByName, PaletteFormat } from
  './PaletteFormats';

export const SOURCE_IMAGE = 0;
export const SOURCE_PALETTE_FILE = 1;

export class PalettePdfParams {
  maximumColorCount: number = 32;
  columns: number = 3;
  margin: number = 24;
  spacing: number = 8;
  includeSourceImage: boolean = true;
  showSourceFilename: boolean = false;
  showPaletteName: boolean = true;
  showColorNames: boolean = true;
  showHexValues: boolean = true;

  copy(): PalettePdfParams {
    const p = new PalettePdfParams();
    p.maximumColorCount = this.maximumColorCount;
    p.columns = this.columns;
    p.margin = this.margin;
    p.spacing = this.spacing;
    p.includeSourceImage = this.includeSourceImage;
    p.showSourceFilename = this.showSourceFilename;
    p.showPaletteName = this.showPaletteName;
    p.showColorNames = this.showColorNames;
    p.showHexValues = this.showHexValues;
    return p;
  }
}

class PdfColor {
  argb: number;
  name: string;
  hex: string;

  constructor(argb: number, name: string) {
    this.argb = argb >>> 0;
    this.name = name;
    // Int.toHex: #RRGGBB when opaque, else #AARRGGBB
    this.hex = (this.argb >>> 24) === 0xFF ? `#${(this.argb & 0xFFFFFF).toString(16).toUpperCase().padStart(6, '0')}` :
      `#${this.argb.toString(16).toUpperCase().padStart(8, '0')}`;
  }
}

function readUriBytes(uri: string): Uint8Array | undefined {
  try {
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
      return new Uint8Array(buf, 0, off);
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
    return undefined;
  }
}

// decodePalette: the known format first, then the ones matching the file name, then every format
export async function decodePalette(uri: string, formatName: string | undefined): Promise<Palette | undefined> {
  const data = readUriBytes(uri);
  if (data === undefined) {
    return undefined;
  }
  const known = formatName !== undefined ? paletteFormatByName(formatName) : undefined;
  const list: PaletteFormat[] = [];
  (known !== undefined ? [known] : []).concat(entriesFor(displayName(uri))).forEach((f: PaletteFormat) => {
    if (list.indexOf(f) < 0) {
      list.push(f);
    }
  });
  for (const f of list) {
    try {
      const p = await getCoder(f).decode(data);
      if (p.totalColorCount > 0) {
        return p;
      }
    } catch (e) {
      // the next format
    }
  }
  return undefined;
}

// the image as RGBA_8888 (what imageXObject reads), EXIF orientation applied by loadImage
async function loadBitmap(uri: string): Promise<image.PixelMap | undefined> {
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const src = image.createImageSource(f.fd);
      try {
        return await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
      } finally {
        await src.release();
      }
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
    try {
      const li = await loadImage(uri);
      return li.pixelMap;
    } catch (e2) {
      return undefined;
    }
  }
}

// detectSourceType: a palette extension that decodes, else an image, else any palette format
export async function detectSourceType(uri: string): Promise<number | undefined> {
  const name = displayName(uri);
  const paletteExt = matchingFilename(name).some((f: PaletteFormat) => f.name !== 'IMAGE');
  if (paletteExt && await decodePalette(uri, undefined) !== undefined) {
    return SOURCE_PALETTE_FILE;
  }
  if (await loadBitmap(uri) !== undefined) {
    return SOURCE_IMAGE;
  }
  return await decodePalette(uri, undefined) !== undefined ? SOURCE_PALETTE_FILE : undefined;
}

const PAGE_W = 595;
const PAGE_H = 842;
const FOOTER = 12;
const CORNER = 8;

function rgb(c: number): string {
  return `${fmtNum(((c >>> 16) & 0xFF) / 255)} ${fmtNum(((c >>> 8) & 0xFF) / 255)} ${fmtNum((c & 0xFF) / 255)}`;
}

// a rounded rectangle path in PDF space (x, y = bottom left)
function roundRect(x: number, y: number, w: number, h: number, r0: number): string {
  const r = Math.max(0, Math.min(r0, w / 2, h / 2));
  const k = 0.5522847498 * r;
  const n = fmtNum;
  return `${n(x + r)} ${n(y)} m\n${n(x + w - r)} ${n(y)} l\n` +
    `${n(x + w - r + k)} ${n(y)} ${n(x + w)} ${n(y + r - k)} ${n(x + w)} ${n(y + r)} c\n` +
    `${n(x + w)} ${n(y + h - r)} l\n` +
    `${n(x + w)} ${n(y + h - r + k)} ${n(x + w - r + k)} ${n(y + h)} ${n(x + w - r)} ${n(y + h)} c\n` +
    `${n(x + r)} ${n(y + h)} l\n` +
    `${n(x + r - k)} ${n(y + h)} ${n(x)} ${n(y + h - r + k)} ${n(x)} ${n(y + h - r)} c\n` +
    `${n(x)} ${n(y + r)} l\n` +
    `${n(x)} ${n(y + r - k)} ${n(x + r - k)} ${n(y)} ${n(x + r)} ${n(y)} c\nh\n`;
}

class Renderer {
  font: TtfFont;
  fw: PdfFontWriter;
  ed: PdfEditor;
  p: PalettePdfParams;
  columns: number;
  margin: number;
  spacing: number;

  constructor(font: TtfFont, fw: PdfFontWriter, ed: PdfEditor, p: PalettePdfParams) {
    this.font = font;
    this.fw = fw;
    this.ed = ed;
    this.p = p;
    this.columns = Math.min(6, Math.max(1, Math.round(p.columns)));
    this.margin = Math.min(PAGE_W / 3, Math.max(0, p.margin));
    this.spacing = Math.min(36, Math.max(0, p.spacing));
  }

  width(t: string, size: number): number {
    return this.font.widthEm(t) * size;
  }

  // String.ellipsize with "..."
  ellipsize(t0: string, size: number, maxWidth: number): string {
    const t = this.font.clean(cleanPdfText(t0));
    if (this.width(t, size) <= maxWidth) {
      return t;
    }
    let end = t.length;
    while (end > 0 && this.width(t.substring(0, end) + '...', size) > maxWidth) {
      end--;
    }
    return t.substring(0, end) + '...';
  }

  // drawText at the Android baseline (top-left origin)
  text(t: string, x: number, baseline: number, size: number, color: number): string {
    if (t.length === 0) {
      return '';
    }
    return `BT\n/ITBF1 ${fmtNum(size)} Tf\n${rgb(color)} rg\n${fmtNum(x)} ${fmtNum(PAGE_H - baseline)} Td\n` +
      `${this.fw.encode(t)} Tj\nET\n`;
  }

  // border: Color.argb(28, 0, 0, 0), 1 pt
  border(x: number, top: number, w: number, h: number): string {
    return `q\n/ITBBorder gs\n0 0 0 RG\n1 w\n${roundRect(x, PAGE_H - top - h, w, h, CORNER)}S\nQ\n`;
  }
}

export async function exportPalettePdf(uri: string, sourceType: number, formatName: string | undefined,
  params: PalettePdfParams, outName: string): Promise<string> {
  // prepareSource
  let img: image.PixelMap | undefined = undefined;
  let colors: PdfColor[] = [];
  let paletteName: string | undefined = undefined;
  const filename = displayName(uri);
  if (sourceType === SOURCE_IMAGE) {
    img = await loadBitmap(uri);
    if (img === undefined) {
      throw new Error('Unable to load palette source image');
    }
    const data: PaletteData[] = await extractImageColorPalette(img, params.maximumColorCount);
    colors = data.map((d: PaletteData) => new PdfColor(d.color, d.name));
  } else {
    const pal = await decodePalette(uri, formatName);
    if (pal === undefined) {
      throw new Error('Unable to decode palette source');
    }
    paletteName = pal.name;
    const seen = new Set<string>();
    pal.allColors().filter((c: PaletteColor) => c.alpha > 0).forEach((c: PaletteColor) => {
      const pc = new PdfColor(c.toArgb(), c.name);
      const key = `${pc.argb}|${pc.name}`;
      if (!seen.has(key)) {
        seen.add(key);
        colors.push(pc);
      }
    });
  }
  if (colors.length === 0) {
    throw new Error('Palette must contain at least one color');
  }
  const p = params.copy();
  p.includeSourceImage = p.includeSourceImage && img !== undefined;

  const font = await loadPdfTtf();
  const columns = Math.min(6, Math.max(1, Math.round(p.columns)));
  const margin = Math.min(PAGE_W / 3, Math.max(0, p.margin));
  const spacing = Math.min(36, Math.max(0, p.spacing));
  const cellWidth = (PAGE_W - margin * 2 - spacing * (columns - 1)) / columns;
  if (cellWidth <= 0) {
    throw new Error('Invalid palette PDF layout');
  }
  const captionHeight = p.showColorNames && p.showHexValues ? 38 : (p.showColorNames || p.showHexValues ? 26 : 0);
  const cellHeight = Math.min(160, Math.max(64, cellWidth * 0.62 + captionHeight));

  // header lines
  const lines: string[] = [];
  if (p.showSourceFilename && filename.trim().length > 0) {
    lines.push(filename);
  }
  if (p.showPaletteName && paletteName !== undefined && paletteName.trim().length > 0) {
    lines.push(paletteName);
  }
  const contentTop = lines.length === 0 ? margin : margin + 22 + (lines.length > 1 ? 30 : 18);

  // page count (the same pagination loop as render())
  const pageCaps: number[] = [];
  let imageBottom = 0;
  let imgW = 0;
  let imgH = 0;
  let imgLeft = 0;
  if (p.includeSourceImage && img !== undefined) {
    const s = img.getImageInfoSync().size;
    const width = PAGE_W - margin * 2;
    const scale = Math.min(width / s.width, 220 / s.height);
    imgW = s.width * scale;
    imgH = s.height * scale;
    imgLeft = margin + (width - imgW) / 2;
    imageBottom = contentTop + imgH;
  }
  let index = 0;
  let pageNo = 1;
  do {
    const gridTop = p.includeSourceImage && img !== undefined && pageNo === 1 ? imageBottom + spacing : contentTop;
    const gridBottom = PAGE_H - margin - FOOTER;
    const rows = Math.max(1, Math.floor((gridBottom - gridTop + spacing) / (cellHeight + spacing)));
    pageCaps.push(rows * columns);
    index += rows * columns;
    pageNo++;
  } while (index < colors.length);

  // blank pages, then the drawing as appended content
  const doc = new pdfService.PdfDocument();
  doc.createDocument(PAGE_W, PAGE_H);
  for (let i = 1; i < pageCaps.length; i++) {
    doc.insertBlankPage(i, PAGE_W, PAGE_H);
  }
  const base = saveDocument(doc, 'palette_base.pdf');
  const ed = new PdfEditor(base);
  const fw = new PdfFontWriter(font, ed);
  const r = new Renderer(font, fw, ed, p);
  let imgRef: PRef | undefined = undefined;
  if (p.includeSourceImage && img !== undefined) {
    imgRef = await imageXObject(ed, img);
  }
  const pages = ed.pages();
  index = 0;
  for (let pi = 0; pi < pages.length; pi++) {
    let ops = `${rgb(0xFFF7F7F9)} rg\n0 0 ${PAGE_W} ${PAGE_H} re\nf\n`;
    // drawHeader
    if (lines.length > 0) {
      ops += r.text(r.ellipsize(lines[0], 22, PAGE_W - margin * 2), margin, margin + 22, 22, 0xFF1E1E22);
      if (lines.length > 1) {
        ops += r.text(r.ellipsize(lines.slice(1).join(' · '), 12, PAGE_W - margin * 2), margin, margin + 22 + 12 + 6,
          12, 0xFF5F5F66);
      }
    }
    let gridTop = contentTop;
    if (imgRef !== undefined && pi === 0) {
      const y = PAGE_H - contentTop - imgH;
      ops += `1 1 1 rg\n${roundRect(imgLeft, y, imgW, imgH, CORNER)}f\n`;
      ops += `q\n${roundRect(imgLeft, y, imgW, imgH, CORNER)}W n\n${fmtNum(imgW)} 0 0 ${fmtNum(imgH)} ` +
        `${fmtNum(imgLeft)} ${fmtNum(y)} cm\n/ITBImg Do\nQ\n`;
      ops += r.border(imgLeft, contentTop, imgW, imgH);
      gridTop = imageBottom + spacing;
    }
    const cap = pageCaps[pi];
    colors.slice(index, index + cap).forEach((c: PdfColor, i: number) => {
      const col = i % columns;
      const row = Math.floor(i / columns);
      const left = margin + col * (cellWidth + spacing);
      const top = gridTop + row * (cellHeight + spacing);
      const y = PAGE_H - top - cellHeight;
      // card, swatch clipped to the card, caption, border
      ops += `1 1 1 rg\n${roundRect(left, y, cellWidth, cellHeight, CORNER)}f\n`;
      const alpha = ((c.argb >>> 24) & 0xFF) / 255;
      const swatchH = cellHeight - captionHeight;
      ops += `q\n${roundRect(left, y, cellWidth, cellHeight, CORNER)}W n\n` +
        (alpha < 1 ? `/ITBA${Math.round(alpha * 1000)} gs\n` : '') +
        `${rgb(c.argb)} rg\n${fmtNum(left)} ${fmtNum(y + captionHeight)} ${fmtNum(cellWidth)} ${fmtNum(swatchH)} re\nf\nQ\n`;
      if (captionHeight > 0) {
        const textLeft = left + 10;
        const maxW = cellWidth - 20;
        const swatchBottom = top + swatchH;
        if (p.showColorNames && p.showHexValues) {
          ops += r.text(r.ellipsize(c.name, 10, maxW), textLeft, swatchBottom + 15, 10, 0xFF232327);
          ops += r.text(r.ellipsize(c.hex.toUpperCase(), 9, maxW), textLeft, swatchBottom + 29, 9, 0xFF5F5F66);
        } else if (p.showColorNames) {
          ops += r.text(r.ellipsize(c.name, 10, maxW), textLeft, swatchBottom + 17, 10, 0xFF232327);
        } else {
          ops += r.text(r.ellipsize(c.hex.toUpperCase(), 9, maxW), textLeft, swatchBottom + 17, 9, 0xFF5F5F66);
        }
      }
      ops += r.border(left, top, cellWidth, cellHeight);
    });
    index += cap;
    // page number, right aligned
    const num = `${pi + 1}`;
    ops += r.text(num, PAGE_W - margin - r.width(num, 8), PAGE_H - margin / 2, 8, 0xFF73737A);
    const usedAlphas = new Set<number>();
    colors.forEach((c: PdfColor) => {
      const a = ((c.argb >>> 24) & 0xFF) / 255;
      if (a < 1) {
        usedAlphas.add(Math.round(a * 1000));
      }
    });
    const content = ops;
    ed.appendContent(pages[pi], (res: PDict) => {
      ed.subResources(res, 'Font').set('ITBF1', fw.ref);
      const gs = ed.subResources(res, 'ExtGState');
      const b = new PDict();
      b.set('Type', new PName('ExtGState'));
      b.set('CA', Math.round(28 / 255 * 1000) / 1000);
      gs.set('ITBBorder', b);
      usedAlphas.forEach((a: number) => {
        const d = new PDict();
        d.set('Type', new PName('ExtGState'));
        d.set('ca', a / 1000);
        gs.set(`ITBA${a}`, d);
      });
      if (imgRef !== undefined && pi === 0) {
        ed.subResources(res, 'XObject').set('ITBImg', imgRef);
      }
      return content;
    });
  }
  fw.finish(ed);
  const out = outPath(outName);
  ensureParent(out);
  ed.save(out);
  return out;
}
