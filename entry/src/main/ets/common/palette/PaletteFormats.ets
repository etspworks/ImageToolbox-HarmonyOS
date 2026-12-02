// PaletteFormat (lib/palette) + PaletteFormatCoder, and the palette-tools model (PaletteFormatHelper, NamedColor,
// NamedColorGroup, NamedPalette, toPalette / toNamed).
import { argbColor, ColorGroup, Palette, PaletteColor } from './PaletteModel';
import {
  CorelPainterCoder, CSVPaletteCoder, GIMPPaletteCoder, HEXPaletteCoder, HPLPaletteCoder, JSONPaletteCoder,
  KOfficePaletteCoder, KotlinPaletteCoder, PaintNETPaletteCoder, PaletteCoder, RGBAPaletteCoder, RGBPaletteCoder,
  SkencilPaletteCoder, SwiftPaletteCoder
} from './TextCoders';
import {
  AndroidColorsXMLCoder, BasicXMLCoder, CorelXMLPaletteCoder, KRITAPaletteCoder, OpenOfficePaletteCoder,
  ProcreateSwatchesCoder, ScribusXMLPaletteCoder, SimplePaletteCoder, SketchPaletteCoder, SVGPaletteCoder,
  SwatchbookerCoder
} from './XmlCoders';
import {
  ACBPaletteCoder, ACOPaletteCoder, ACTPaletteCoder, ASEPaletteCoder, RIFFPaletteCoder, VGA18BitPaletteCoder,
  VGA24BitPaletteCoder
} from './BinaryCoders';
import {
  AFPaletteCoder, AutodeskColorBookCoder, CLFPaletteCoder, CorelDraw3PaletteCoder, CPLPaletteCoder, DCPPaletteCoder,
  ImagePaletteCoder, InfinitePainterPaletteCoder, JCWPaletteCoder, PaintShopProPaletteCoder, SKPPaletteCoder
} from './MoreCoders';

export class PaletteFormat {
  name: string;
  fileExtension: string[];
  withPaletteName: boolean;

  constructor(name: string, ext: string[], withName: boolean) {
    this.name = name;
    this.fileExtension = ext;
    this.withPaletteName = withName;
  }

  // the longest extension (createPaletteFilename)
  longestExtension(): string {
    let e = this.fileExtension[0];
    this.fileExtension.forEach((x: string) => {
      if (x.length > e.length) {
        e = x;
      }
    });
    return e;
  }
}

function f(name: string, ext: string[], withName: boolean): PaletteFormat {
  return new PaletteFormat(name, ext, withName);
}

// PaletteFormat.entries (enum order)
export const PALETTE_FORMATS: PaletteFormat[] = [
  f('ACB', ['acb'], true), f('ACO', ['aco'], true), f('ACT', ['act'], false), f('ANDROID_XML', ['xml'], false),
  f('ASE', ['ase'], true), f('BASIC_XML', ['xml'], true), f('COREL_PAINTER', ['txt'], false),
  f('COREL_DRAW', ['xml'], true), f('SCRIBUS_XML', ['xml'], true), f('COREL_PALETTE', ['cpl'], true),
  f('CSV', ['csv'], false), f('DCP', ['dcp'], true), f('GIMP', ['gpl'], true), f('HEX_RGBA', ['hex'], false),
  f('IMAGE', ['png', 'jpg', 'jpeg'], false), f('JSON', ['jsoncolorpalette', 'json'], true),
  f('OPEN_OFFICE', ['soc'], false), f('PAINT_NET', ['txt'], true), f('PAINT_SHOP_PRO', ['psppalette', 'pal'], true),
  f('RGBA', ['rgba', 'txt'], false), f('RGB', ['rgb', 'txt'], false), f('RIFF', ['pal'], false),
  f('SKETCH', ['sketchpalette'], false), f('SKP', ['skp'], false), f('SVG', ['svg'], true),
  f('SWIFT', ['swift'], true), f('KOTLIN', ['kt'], true), f('COREL_DRAW_V3', ['pal'], true),
  f('CLF', ['clf'], true), f('SWATCHES', ['swatches'], true), f('INFINITE_PAINTER', ['clrs'], true),
  f('AUTODESK_COLOR_BOOK', ['acb'], true), f('SIMPLE_PALETTE', ['color-palette'], true),
  f('SWATCHBOOKER', ['sbz'], true), f('AFPALETTE', ['afpalette'], true), f('XARA', ['jcw'], true),
  f('KOFFICE', ['colors'], false), f('HPL', ['hpl'], true), f('SKENCIL', ['spl'], true),
  f('VGA_24BIT', ['vga24'], false), f('VGA_18BIT', ['vga18'], false), f('KRITA', ['kpl'], true)
];

export function paletteFormatByName(name: string): PaletteFormat | undefined {
  return PALETTE_FORMATS.find((x: PaletteFormat) => x.name === name);
}

// PaletteFormat.getCoder()
export function getCoder(fmt: PaletteFormat): PaletteCoder {
  switch (fmt.name) {
    case 'ACB':
      return new ACBPaletteCoder();
    case 'ACO':
      return new ACOPaletteCoder();
    case 'ACT':
      return new ACTPaletteCoder();
    case 'ANDROID_XML':
      return new AndroidColorsXMLCoder();
    case 'ASE':
      return new ASEPaletteCoder();
    case 'BASIC_XML':
      return new BasicXMLCoder();
    case 'COREL_PAINTER':
      return new CorelPainterCoder();
    case 'COREL_DRAW':
      return new CorelXMLPaletteCoder();
    case 'SCRIBUS_XML':
      return new ScribusXMLPaletteCoder();
    case 'COREL_PALETTE':
      return new CPLPaletteCoder();
    case 'CSV':
      return new CSVPaletteCoder();
    case 'DCP':
      return new DCPPaletteCoder();
    case 'GIMP':
      return new GIMPPaletteCoder();
    case 'HEX_RGBA':
      return new HEXPaletteCoder();
    case 'IMAGE':
      return new ImagePaletteCoder();
    case 'JSON':
      return new JSONPaletteCoder();
    case 'OPEN_OFFICE':
      return new OpenOfficePaletteCoder();
    case 'PAINT_NET':
      return new PaintNETPaletteCoder();
    case 'PAINT_SHOP_PRO':
      return new PaintShopProPaletteCoder();
    case 'RGBA':
      return new RGBAPaletteCoder();
    case 'RGB':
      return new RGBPaletteCoder();
    case 'RIFF':
      return new RIFFPaletteCoder();
    case 'SKETCH':
      return new SketchPaletteCoder();
    case 'SKP':
      return new SKPPaletteCoder();
    case 'SVG':
      return new SVGPaletteCoder();
    case 'SWIFT':
      return new SwiftPaletteCoder();
    case 'KOTLIN':
      return new KotlinPaletteCoder();
    case 'COREL_DRAW_V3':
      return new CorelDraw3PaletteCoder();
    case 'CLF':
      return new CLFPaletteCoder();
    case 'SWATCHES':
      return new ProcreateSwatchesCoder();
    case 'INFINITE_PAINTER':
      return new InfinitePainterPaletteCoder();
    case 'AUTODESK_COLOR_BOOK':
      return new AutodeskColorBookCoder();
    case 'SIMPLE_PALETTE':
      return new SimplePaletteCoder();
    case 'SWATCHBOOKER':
      return new SwatchbookerCoder();
    case 'AFPALETTE':
      return new AFPaletteCoder();
    case 'XARA':
      return new JCWPaletteCoder();
    case 'KOFFICE':
      return new KOfficePaletteCoder();
    case 'HPL':
      return new HPLPaletteCoder();
    case 'SKENCIL':
      return new SkencilPaletteCoder();
    case 'VGA_24BIT':
      return new VGA24BitPaletteCoder();
    case 'VGA_18BIT':
      return new VGA18BitPaletteCoder();
    default:
      return new KRITAPaletteCoder();
  }
}

// PaletteFormat.matchingFilename
export function matchingFilename(filename: string): PaletteFormat[] {
  const n = filename.split('?')[0].split('#')[0].toLowerCase();
  return PALETTE_FORMATS.filter((x: PaletteFormat) => x.fileExtension.some((e: string) => n.endsWith(`.${e}`)));
}

// PaletteFormatHelper.entries: the enum order with HEX_RGBA and CSV moved to the end
export const HELPER_FORMATS: PaletteFormat[] = PALETTE_FORMATS.filter((x: PaletteFormat) => x.name !== 'CSV' &&
  x.name !== 'HEX_RGBA').concat([paletteFormatByName('HEX_RGBA')!, paletteFormatByName('CSV')!]);

export function entriesFor(filename: string): PaletteFormat[] {
  const out: PaletteFormat[] = [];
  matchingFilename(filename).concat(HELPER_FORMATS).forEach((x: PaletteFormat) => {
    if (out.indexOf(x) < 0) {
      out.push(x);
    }
  });
  return out;
}

// ------------------------------------------------------------------------------------------- named palette

@ObservedV2
export class NamedColor {
  @Trace color: number;
  @Trace name: string;

  constructor(color: number, name: string) {
    this.color = color;
    this.name = name;
  }

  key(): string {
    return `${this.color}|${this.name}`;
  }
}

export class NamedColorGroup {
  name: string;
  colors: NamedColor[];

  constructor(name: string, colors: NamedColor[]) {
    this.name = name;
    this.colors = colors;
  }

  key(): string {
    return `${this.name}#${this.colors.map((c: NamedColor) => c.key()).join(',')}`;
  }
}

export class NamedPalette {
  name: string;
  colors: NamedColor[];
  groups: NamedColorGroup[];

  constructor(name: string = '', colors: NamedColor[] = [], groups: NamedColorGroup[] = []) {
    this.name = name;
    this.colors = colors;
    this.groups = groups;
  }

  isNotEmpty(): boolean {
    return this.name.trim().length > 0 || this.colors.length > 0 || this.groups.length > 0;
  }

  copy(): NamedPalette {
    return new NamedPalette(this.name, this.colors.slice(), this.groups.slice());
  }
}

function distinctBy<T>(list: T[], key: (t: T) => string): T[] {
  const seen = new Set<string>();
  const out: T[] = [];
  list.forEach((t: T) => {
    const k = key(t);
    if (!seen.has(k)) {
      seen.add(k);
      out.push(t);
    }
  });
  return out;
}

export function toPalette(p: NamedPalette): Palette {
  const groups = distinctBy(p.groups, (g: NamedColorGroup) => g.key()).map((g: NamedColorGroup) =>
  new ColorGroup(g.name, g.colors.map((c: NamedColor) => argbColor(c.color, c.name))));
  return new Palette(p.name, p.colors.map((c: NamedColor) => argbColor(c.color, c.name)), groups);
}

export function toNamedColor(c: PaletteColor): NamedColor {
  return new NamedColor(c.toArgb(), c.name);
}

export function toNamed(p: Palette): NamedPalette | undefined {
  if (p.name.length === 0 && p.colors.length === 0 && p.groups.length === 0) {
    return undefined;
  }
  const visible = (c: NamedColor): boolean => ((c.color >>> 24) & 0xFF) > 0;
  return new NamedPalette(p.name,
    distinctBy(p.colors.map(toNamedColor).filter(visible), (c: NamedColor) => c.key()),
    distinctBy(p.groups.map((g: ColorGroup) => new NamedColorGroup(g.name, g.colors.map(toNamedColor).filter(visible))),
      (g: NamedColorGroup) => g.key()));
}
