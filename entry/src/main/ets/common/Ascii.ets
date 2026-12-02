// Port of lib/ascii ASCIIConverter (com.t8rin.ascii): image -> ASCII string or ASCII-art bitmap
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';

// Gradient.entries in the source's order
export const ASCII_GRADIENTS: string[] = [
  '.:-=+*#%@',
  ' `.,-~+<>o=*%X@',
  '↖←↙↓↘→↗↑',
  '░▒▓█',
  '.:-~=+*^><)(][}{#%@',
  '.-+#',
  'π√∞≈≠=÷×-+',
  '7132546980'
];

// AsciiParams.Default.gradient = Gradient.OLD
export const DEFAULT_ASCII_GRADIENT = '░▒▓█';

// Gradient.toMap + AsciiMapperImpl: chars sorted by descending threshold, first with luma >= threshold
class AsciiMapper {
  private metrics: Array<[string, number]> = [];

  constructor(gradient: string) {
    const chars = Array.from(gradient);
    const n = chars.length;
    const map = new Map<string, number>();
    chars.forEach((c: string, i: number) => {
      map.set(c, 1.0 - i / Math.max(n - 1, 1));
    });
    map.forEach((v: number, k: string) => {
      this.metrics.push([k, v]);
    });
    this.metrics.sort((a: [string, number], b: [string, number]) => b[1] - a[1]);
  }

  map(luma: number): string {
    for (const m of this.metrics) {
      if (luma >= m[1]) {
        return m[0];
      }
    }
    return this.metrics.length > 0 ? this.metrics[0][0] : '';
  }
}

class Grid {
  w: number = 0;
  h: number = 0;
  // BGRA bytes of the scaled image
  px: Uint8Array = new Uint8Array(0);
}

// Pixel copy scaled to w x h (readPixelsSync(area) hands out BGRA_8888)
async function readScaled(src: image.PixelMap, w: number, h: number): Promise<Grid> {
  const info = src.getImageInfoSync();
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const copy = await image.createPixelMap(buf, {
    size: { width: info.size.width, height: info.size.height },
    srcPixelFormat: info.pixelFormat,
    pixelFormat: info.pixelFormat,
    editable: true
  });
  if (w !== info.size.width || h !== info.size.height) {
    await copy.scale(w / info.size.width, h / info.size.height, image.AntiAliasingLevel.LOW);
  }
  const ci = copy.getImageInfoSync();
  const gw = ci.size.width;
  const gh = ci.size.height;
  const out = new ArrayBuffer(gw * gh * 4);
  copy.readPixelsSync({ pixels: out, offset: 0, stride: gw * 4, region: { size: { width: gw, height: gh }, x: 0, y: 0 } });
  copy.release();
  const g = new Grid();
  g.w = gw;
  g.h = gh;
  g.px = new Uint8Array(out);
  return g;
}

export class AsciiConverter {
  private fontSize: number;
  private reverseLuma: boolean;
  private mapper: AsciiMapper;

  constructor(fontSize: number, gradient: string, reverseLuma: boolean = false) {
    this.fontSize = fontSize;
    this.reverseLuma = reverseLuma;
    this.mapper = new AsciiMapper(gradient);
  }

  // luma of a BGRA pixel, undefined when fully transparent
  private luma(p: Uint8Array, i: number): number | undefined {
    if (p[i + 3] <= 0) {
      return undefined;
    }
    const l = 0.2126 * (p[i + 2] / 255) + 0.7152 * (p[i + 1] / 255) + 0.0722 * (p[i] / 255);
    return this.reverseLuma ? 1 - l : l;
  }

  // checkColumns + resize: columns = round(width / fontSize) (>= 5), scaled to min(columns, min side) wide
  private async grid(src: image.PixelMap): Promise<Grid> {
    const size = src.getImageInfoSync().size;
    const columns = Math.round(size.width / this.fontSize);
    if (columns < 5) {
      throw new Error('Columns count is very small. Font size needs to be reduced');
    }
    if (columns <= 1) {
      return readScaled(src, size.width, size.height);
    }
    const min = Math.min(size.height, size.width);
    const scaleFactor = columns > min ? min : columns;
    const ratio = scaleFactor / size.width;
    return readScaled(src, scaleFactor, Math.max(1, Math.floor(ratio * size.height)));
  }

  // convertToAscii: rows of chars joined by spaces, rows joined by new lines
  async toText(src: image.PixelMap): Promise<string> {
    const g = await this.grid(src);
    const lines: string[] = [];
    for (let y = 0; y < g.h; y++) {
      const row: string[] = [];
      for (let x = 0; x < g.w; x++) {
        const l = this.luma(g.px, (y * g.w + x) * 4);
        row.push(l === undefined ? ' ' : this.mapper.map(l));
      }
      lines.push(row.join(' '));
    }
    return lines.join('\n');
  }

  // convertToAsciiBitmap: a bitmap of the source size, each block drawn as its char at (x, y) * fontSize
  async toBitmap(src: image.PixelMap, backgroundColor: number, isGrayscale: boolean,
    typeface?: drawing.Typeface): Promise<image.PixelMap> {
    const size = src.getImageInfoSync().size;
    const g = await this.grid(src);
    const out = await image.createPixelMap(new ArrayBuffer(size.width * size.height * 4), {
      size: { width: size.width, height: size.height },
      srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      alphaType: image.AlphaType.PREMUL,
      editable: true
    });
    const canvas = new drawing.Canvas(out);
    if (((backgroundColor >>> 24) & 0xff) !== 0) {
      canvas.clear({
        alpha: (backgroundColor >>> 24) & 0xff,
        red: (backgroundColor >> 16) & 0xff,
        green: (backgroundColor >> 8) & 0xff,
        blue: backgroundColor & 0xff
      });
    }
    const font = new drawing.Font();
    font.setSize(this.fontSize);
    if (typeface !== undefined) {
      font.setTypeface(typeface);
    }
    const blobs = new Map<string, drawing.TextBlob>();
    const brush = new drawing.Brush();
    brush.setAntiAlias(true);
    for (let x = 0; x < g.w; x++) {
      for (let y = 0; y < g.h; y++) {
        const i = (y * g.w + x) * 4;
        const l = this.luma(g.px, i);
        const ch = l === undefined ? ' ' : this.mapper.map(l);
        if (ch === ' ') {
          continue;
        }
        if (isGrayscale && l !== undefined) {
          // Color.GRAY with alpha = luma
          brush.setColor({ alpha: Math.floor(l * 255), red: 0x88, green: 0x88, blue: 0x88 });
        } else {
          brush.setColor({ alpha: g.px[i + 3], red: g.px[i + 2], green: g.px[i + 1], blue: g.px[i] });
        }
        let blob = blobs.get(ch);
        if (!blob) {
          blob = drawing.TextBlob.makeFromString(ch, font, drawing.TextEncoding.TEXT_ENCODING_UTF8);
          blobs.set(ch, blob);
        }
        canvas.attachBrush(brush);
        canvas.drawTextBlob(blob, x * this.fontSize, y * this.fontSize);
        canvas.detachBrush();
      }
    }
    return out;
  }
}

// UiNegativeFilter: inverts the colours, keeps alpha
export async function negative(src: image.PixelMap): Promise<image.PixelMap> {
  const info = src.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(w * h * 4);
  src.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  const p = new Uint8Array(buf);
  for (let i = 0; i < p.length; i += 4) {
    p[i] = 255 - p[i];
    p[i + 1] = 255 - p[i + 1];
    p[i + 2] = 255 - p[i + 2];
  }
  return image.createPixelMap(buf, {
    size: { width: w, height: h },
    srcPixelFormat: image.PixelMapFormat.BGRA_8888,
    pixelFormat: image.PixelMapFormat.BGRA_8888,
    editable: true
  });
}

// downscaled copy whose longer side is at most maxSide (keeps the source when it is smaller)
export async function fitWithin(src: image.PixelMap, maxSide: number): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  const k = Math.min(1, maxSide / Math.max(s.width, s.height));
  if (k >= 1) {
    return src;
  }
  const info = src.getImageInfoSync();
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const copy = await image.createPixelMap(buf, {
    size: { width: s.width, height: s.height },
    srcPixelFormat: info.pixelFormat,
    pixelFormat: info.pixelFormat,
    editable: true
  });
  await copy.scale(k, k, image.AntiAliasingLevel.MEDIUM);
  return copy;
}
