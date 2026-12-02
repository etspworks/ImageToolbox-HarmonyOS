// XML / ZIP palette coders of lib/palette/coders: AndroidColorsXML, BasicXML, OpenOffice, SVG, Sketch, Simple,
// CorelXML, ScribusXML, KRITA, Swatchbooker, ProcreateSwatches. A small SAX-style parser stands in for
// javax.xml.parsers.SAXParser (entities decoded in attributes and text, comments / PIs / DOCTYPE skipped).
import {
  BF_ARGB, BF_RGB, BF_RGBA, bytesText, cmykColor, cmykHexColor, ColorGroup, CS_CMYK, CS_GRAY, CS_LAB, CS_RGB,
  CT_NORMAL, CT_SPOT, errInvalidFormat, errTooFewColors, extractHexRGBA, grayColor, hexColor, hsbColor, hslColor,
  kDouble, labColor, Palette, PaletteColor, rgbColor, rgbHexString, textBytes, toInt, utf8Decode, xmlDecoded,
  xmlEscaped
} from './PaletteModel';
import { decFmt, PaletteCoder } from './TextCoders';
import { ArchiveSource, readZip, zipEntries, zipEntriesStoring } from '../ArchiveEngine';

// ------------------------------------------------------------------------------------------- mini SAX

export class XmlAttrs {
  keys: string[] = [];
  vals: string[] = [];

  // Attributes.getValue(qName)
  get(name: string): string | undefined {
    const i = this.keys.indexOf(name);
    return i >= 0 ? this.vals[i] : undefined;
  }
}

export interface XmlHandler {
  start: (qName: string, attrs: XmlAttrs) => void;
  end: (qName: string) => void;
  chars: (text: string) => void;
}

function decodeEntities(s: string): string {
  if (s.indexOf('&') < 0) {
    return s;
  }
  return s.replace(/&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);/g, (m: string, e: string) => {
    if (e.startsWith('#x')) {
      return String.fromCodePoint(parseInt(e.substring(2), 16));
    }
    if (e.startsWith('#')) {
      return String.fromCodePoint(parseInt(e.substring(1), 10));
    }
    switch (e) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      default:
        return '\'';
    }
  });
}

export function parseXml(text: string, h: XmlHandler): void {
  let s = text.replace(/^﻿/, '');
  let i = 0;
  let depth = 0;
  let sawRoot = false;
  const n = s.length;
  while (i < n) {
    const lt = s.indexOf('<', i);
    if (lt < 0) {
      const tail = s.substring(i);
      if (tail.trim().length > 0) {
        if (depth === 0) {
          throw errInvalidFormat();
        }
        h.chars(decodeEntities(tail));
      }
      break;
    }
    if (lt > i) {
      const t = s.substring(i, lt);
      if (depth > 0) {
        h.chars(decodeEntities(t));
      } else if (t.trim().length > 0) {
        throw errInvalidFormat();
      }
    }
    if (s.startsWith('<!--', lt)) {
      const e = s.indexOf('-->', lt + 4);
      if (e < 0) {
        throw errInvalidFormat();
      }
      i = e + 3;
      continue;
    }
    if (s.startsWith('<![CDATA[', lt)) {
      const e = s.indexOf(']]>', lt + 9);
      if (e < 0) {
        throw errInvalidFormat();
      }
      h.chars(s.substring(lt + 9, e));
      i = e + 3;
      continue;
    }
    if (s.startsWith('<?', lt)) {
      const e = s.indexOf('?>', lt + 2);
      if (e < 0) {
        throw errInvalidFormat();
      }
      i = e + 2;
      continue;
    }
    if (s.startsWith('<!', lt)) {
      // DOCTYPE (with an optional internal subset)
      let k = lt + 2;
      let bracket = 0;
      while (k < n) {
        const c = s.charAt(k);
        if (c === '[') {
          bracket++;
        } else if (c === ']') {
          bracket--;
        } else if (c === '>' && bracket <= 0) {
          break;
        }
        k++;
      }
      i = k + 1;
      continue;
    }
    if (s.charAt(lt + 1) === '/') {
      const e = s.indexOf('>', lt);
      if (e < 0) {
        throw errInvalidFormat();
      }
      h.end(s.substring(lt + 2, e).trim());
      depth--;
      i = e + 1;
      continue;
    }
    // start tag
    let k = lt + 1;
    while (k < n && !/[\s/>]/.test(s.charAt(k))) {
      k++;
    }
    const name = s.substring(lt + 1, k);
    if (name.length === 0) {
      throw errInvalidFormat();
    }
    const attrs = new XmlAttrs();
    let selfClose = false;
    while (k < n) {
      while (k < n && /\s/.test(s.charAt(k))) {
        k++;
      }
      const c = s.charAt(k);
      if (c === '>') {
        k++;
        break;
      }
      if (c === '/' && s.charAt(k + 1) === '>') {
        selfClose = true;
        k += 2;
        break;
      }
      const ns = k;
      while (k < n && !/[\s=/>]/.test(s.charAt(k))) {
        k++;
      }
      const an = s.substring(ns, k);
      while (k < n && /\s/.test(s.charAt(k))) {
        k++;
      }
      if (s.charAt(k) !== '=') {
        throw errInvalidFormat();
      }
      k++;
      while (k < n && /\s/.test(s.charAt(k))) {
        k++;
      }
      const q = s.charAt(k);
      if (q !== '"' && q !== '\'') {
        throw errInvalidFormat();
      }
      const ve = s.indexOf(q, k + 1);
      if (ve < 0) {
        throw errInvalidFormat();
      }
      attrs.keys.push(an);
      attrs.vals.push(decodeEntities(s.substring(k + 1, ve)));
      k = ve + 1;
    }
    if (depth === 0 && sawRoot) {
      throw errInvalidFormat();
    }
    sawRoot = true;
    h.start(name, attrs);
    if (selfClose) {
      h.end(name);
    } else {
      depth++;
    }
    i = k;
  }
  if (!sawRoot || depth !== 0) {
    throw errInvalidFormat();
  }
  s = '';
}

// localName.ifBlank { qName }.substringAfter(':').lowercase()
function localLower(q: string): string {
  const i = q.indexOf(':');
  return (i >= 0 ? q.substring(i + 1) : q).toLowerCase();
}

function attr(a: XmlAttrs, ...names: string[]): string | undefined {
  for (const nm of names) {
    const v = a.get(nm);
    if (v !== undefined) {
      return v;
    }
  }
  return undefined;
}

function intOf(s: string | undefined): number | undefined {
  if (s === undefined || !/^[+-]?\d+$/.test(s.trim())) {
    return undefined;
  }
  return parseInt(s, 10);
}

function dblOf(s: string | undefined): number | undefined {
  if (s === undefined || s.trim().length === 0) {
    return undefined;
  }
  const v = Number(s.trim());
  return isNaN(v) ? undefined : v;
}

// DecimalFormat("#.###") / ("0.######"): no trailing zeros
function trimFmt(v: number, n: number): string {
  let s = decFmt(v, n);
  if (s.indexOf('.') >= 0) {
    s = s.replace(/0+$/, '').replace(/\.$/, '');
  }
  return s === '-0' ? '0' : s;
}

// ------------------------------------------------------------------------------------------- Android colors.xml

export class AndroidColorsXMLCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    let inRes = false;
    let inColor = false;
    let curName: string | undefined = undefined;
    let chars = '';
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        chars = '';
        const e = localLower(q);
        if (e === 'resources') {
          inRes = true;
        } else if (e === 'color') {
          inColor = true;
          const nm = a.get('name');
          curName = nm !== undefined ? xmlDecoded(nm) : undefined;
        }
      },
      end: (q: string) => {
        const e = localLower(q);
        if (e === 'resources') {
          inRes = false;
        } else if (e === 'color') {
          if (inRes && inColor) {
            try {
              p.colors.push(hexColor(chars.trim(), BF_ARGB, curName ?? `color_${p.colors.length}`));
            } catch (err) {
              // skip invalid colors
            }
          }
          inColor = false;
          curName = undefined;
        }
        chars = '';
      },
      chars: (t: string) => {
        chars += t;
      }
    });
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let xml = '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n';
    palette.allColors().forEach((c: PaletteColor, i: number) => {
      const name = xmlEscaped((c.name.length > 0 ? c.name : `color_${i}`).replace(/ /g, '_'));
      xml += `   <color name="${name}">${c.hexString(BF_ARGB, true, true)}</color>\n`;
    });
    xml += '</resources>\n';
    return textBytes(xml);
  }
}

// ------------------------------------------------------------------------------------------- Basic XML

export class BasicXMLCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        const e = localLower(q);
        if (e === 'palette') {
          const nm = a.get('name');
          if (nm !== undefined) {
            p.name = xmlDecoded(nm);
          }
        } else if (e === 'color') {
          const name = xmlDecoded(a.get('name') ?? '');
          const hex = a.get('hex');
          const r = intOf(a.get('r'));
          const g = intOf(a.get('g'));
          const b = intOf(a.get('b'));
          const al = intOf(a.get('a')) ?? 255;
          try {
            if (hex !== undefined) {
              p.colors.push(hexColor(hex, BF_RGBA, name));
            } else if (r !== undefined && g !== undefined && b !== undefined) {
              p.colors.push(rgbColor(r / 255, g / 255, b / 255, al / 255, name));
            }
          } catch (err) {
            // skip
          }
        }
      },
      end: () => {
      },
      chars: () => {
      }
    });
    if (p.totalColorCount === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let xml = '<?xml version="1.0"?>\n<palette';
    if (palette.name.length > 0) {
      xml += ` name="${xmlEscaped(palette.name)}"`;
    }
    xml += '>\n';
    palette.allColors().forEach((c: PaletteColor) => {
      const rgb = c.toRgb();
      xml += '<color';
      if (c.name.length > 0) {
        xml += ` name="${xmlEscaped(c.name)}"`;
      }
      xml += ` hex="${rgbHexString(rgb, BF_RGBA, false, false)}"`;
      xml += ` r="${rgb.r255}" g="${rgb.g255}" b="${rgb.b255}" a="${rgb.a255}" />\n`;
    });
    xml += '</palette>\n';
    return textBytes(xml);
  }
}

// ------------------------------------------------------------------------------------------- OpenOffice (.soc)

const OO_HEADER = '<?xml version="1.0" encoding="UTF-8"?>\n<office:color-table ' +
  'xmlns:office="http://openoffice.org/2000/office" xmlns:style="http://openoffice.org/2000/style" ' +
  'xmlns:text="http://openoffice.org/2000/text" xmlns:table="http://openoffice.org/2000/table" ' +
  'xmlns:draw="http://openoffice.org/2000/drawing" xmlns:fo="http://www.w3.org/1999/XSL/Format" ' +
  'xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:dc="http://purl.org/dc/elements/1.1/" ' +
  'xmlns:meta="http://openoffice.org/2000/meta" xmlns:number="http://openoffice.org/2000/datastyle" ' +
  'xmlns:svg="http://www.w3.org/2000/svg" xmlns:chart="http://openoffice.org/2000/chart" ' +
  'xmlns:dr3d="http://openoffice.org/2000/dr3d" xmlns:math="http://www.w3.org/1998/Math/MathML" ' +
  'xmlns:form="http://openoffice.org/2000/form" xmlns:script="http://openoffice.org/2000/script">\n';

export class OpenOfficePaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        if (q === 'draw:color') {
          try {
            p.colors.push(hexColor(a.get('draw:color') ?? '', BF_RGB, xmlDecoded(a.get('draw:name') ?? '')));
          } catch (err) {
            // skip
          }
        }
      },
      end: () => {
      },
      chars: () => {
      }
    });
    if (p.totalColorCount === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let xml = OO_HEADER;
    palette.allColors().forEach((c: PaletteColor) => {
      xml += `<draw:color draw:name="${xmlEscaped(c.name)}" draw:color="${c.hexString(BF_RGB, true, true)}"/>\n`;
    });
    xml += '</office:color-table>\n';
    return textBytes(xml);
  }
}

// ------------------------------------------------------------------------------------------- SVG

export class SVGPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        if (q.trim().toLowerCase() !== 'rect') {
          return;
        }
        const fill = a.get('fill');
        const op = dblOf(a.get('fill-opacity')) ?? 1;
        const name = a.get('id') ?? '';
        if (fill === undefined || fill.length === 0) {
          return;
        }
        try {
          if (fill.startsWith('#')) {
            const rgb = extractHexRGBA(fill, BF_RGB);
            if (rgb !== undefined) {
              p.colors.push(rgbColor(rgb.rf, rgb.gf, rgb.bf, op, name));
            }
          } else if (fill.startsWith('rgb')) {
            const m = /rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)/.exec(fill);
            if (m !== null) {
              p.colors.push(rgbColor(Number(m[1]) / 255, Number(m[2]) / 255, Number(m[3]) / 255,
                dblOf(m[4]) ?? op, name));
            }
          }
        } catch (err) {
          // skip
        }
      },
      end: () => {
      },
      chars: () => {
      }
    });
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const sw = 40;
    const sh = 40;
    const maxW = 600;
    const inset = 4;
    let x = inset;
    let y = inset;
    const f = (v: number): string => trimFmt(v, 3);
    const grouping = (colors: PaletteColor[]): string => {
      let r = '';
      colors.forEach((c: PaletteColor) => {
        const hex = rgbHexString(c.toRgb(), BF_RGB, true, true);
        r += `      <rect x="${f(x)}" y="${f(y)}" width="${f(sw)}" height="${f(sh)}" `;
        if (c.name.length > 0) {
          r += `id="${xmlEscaped(c.name)}" `;
        }
        r += `fill="${hex}" fill-opacity="${f(c.alpha)}" />\n`;
        x += sw + 1;
        if (x + sw + inset > maxW) {
          y += sh + 1;
          x = inset;
        }
      });
      return r;
    };
    let body = grouping(palette.colors);
    palette.groups.forEach((g: ColorGroup) => {
      x = inset;
      body += grouping(g.colors);
      if (g.name.length > 0) {
        y += sh + 10;
        body += `      <text x='5' y='${f(y)}' font-size='8' alignment-baseline='middle'>${xmlEscaped(g.name)}` +
          `</text>\n\n`;
      }
      y += 10;
    });
    y += inset;
    const head = `<?xml version="1.0" encoding="utf-8"?>\n\t<svg xmlns="http://www.w3.org/2000/svg" ` +
      `xmlns:xlink="http://www.w3.org/1999/xlink" version="1.1" viewBox="0 0 ${f(maxW)} ${f(y + sh)}" ` +
      `xml:space="preserve">\n\n`;
    return textBytes(head + body + '</svg>\n');
  }
}

// ------------------------------------------------------------------------------------------- Sketch (JSON)

export class SketchPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const o = JSON.parse(bytesText(data)) as Record<string, Object>;
    if (o === null || typeof o !== 'object' || typeof o['compatibleVersion'] !== 'string' ||
      typeof o['pluginVersion'] !== 'string' || !Array.isArray(o['colors'])) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    (o['colors'] as Object[]).forEach((c: Object) => {
      const r = c as Record<string, Object>;
      const need = (k: string): number => {
        if (typeof r[k] !== 'number') {
          throw errInvalidFormat();
        }
        return r[k] as number;
      };
      p.colors.push(rgbColor(need('red'), need('green'), need('blue'), need('alpha'),
        typeof r['name'] === 'string' ? r['name'] as string : ''));
    });
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const cs = palette.allColors().map((c: PaletteColor) => {
      const rgb = c.toRgb();
      const parts: string[] = [];
      if (c.name.length > 0) {
        parts.push(`"name":${JSON.stringify(c.name)}`);
      }
      parts.push(`"red":${kDouble(rgb.rf)}`, `"green":${kDouble(rgb.gf)}`, `"blue":${kDouble(rgb.bf)}`,
        `"alpha":${kDouble(rgb.af)}`);
      return `{${parts.join(',')}}`;
    });
    return textBytes(`{"compatibleVersion":"1.4","pluginVersion":"1.4","colors":[${cs.join(',')}]}`);
  }
}

// ------------------------------------------------------------------------------------------- Simple palette (JSON)

// kotlin.math.round: half to even
function roundHalfEven(x: number): number {
  const r = Math.round(x);
  if (Math.abs(x % 1) === 0.5 && r % 2 !== 0) {
    return r - 1;
  }
  return r;
}

function roundPlaces(v: number, places: number): number {
  const m = Math.pow(10, places);
  return roundHalfEven(v * m) / m;
}

function srgbToLinear(v: number): number {
  return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}

function linearToSrgb(v: number): number {
  return v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;
}

export class SimplePaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const o = JSON.parse(bytesText(data)) as Record<string, Object>;
    if (o === null || typeof o !== 'object' || !Array.isArray(o['colors'])) {
      throw errInvalidFormat();
    }
    const p = new Palette(typeof o['name'] === 'string' ? o['name'] as string : '');
    (o['colors'] as Object[]).forEach((c: Object) => {
      const r = c as Record<string, Object>;
      if (!Array.isArray(r['components'])) {
        throw errInvalidFormat();
      }
      const comps = (r['components'] as Object[]).map((v: Object) => roundPlaces(Number(v), 4));
      if (comps.length < 3 || comps.length > 4) {
        return;
      }
      const la = comps.length === 4 ? Math.min(1, Math.max(0, comps[3])) : 1;
      p.colors.push(rgbColor(linearToSrgb(comps[0]), linearToSrgb(comps[1]), linearToSrgb(comps[2]), la,
        typeof r['name'] === 'string' ? r['name'] as string : ''));
    });
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    // kotlinx prettyPrint: 4 spaces, one array element per line
    let s = '{\n';
    if (palette.name.length > 0) {
      s += `    "name": ${JSON.stringify(palette.name)},\n`;
    }
    const all = palette.allColors();
    if (all.length === 0) {
      s += '    "colors": []\n}';
      return textBytes(s);
    }
    s += '    "colors": [\n';
    all.forEach((c: PaletteColor, i: number) => {
      const rgb = c.toRgb();
      const comps = [roundPlaces(srgbToLinear(rgb.rf), 4), roundPlaces(srgbToLinear(rgb.gf), 4),
        roundPlaces(srgbToLinear(rgb.bf), 4)];
      if (roundPlaces(rgb.af, 4) !== 1) {
        comps.push(roundPlaces(rgb.af, 4));
      }
      s += '        {\n';
      if (c.name.length > 0) {
        s += `            "name": ${JSON.stringify(c.name)},\n`;
      }
      s += '            "components": [\n';
      s += comps.map((v: number) => `                ${kDouble(v)}`).join(',\n') + '\n';
      s += '            ]\n';
      s += `        }${i < all.length - 1 ? ',' : ''}\n`;
    });
    s += '    ]\n}';
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- CorelDraw XML

class CorelSpace {
  name: string;
  colors: PaletteColor[] = [];

  constructor(name: string) {
    this.name = name;
  }
}

export class CorelXMLPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    let group: ColorGroup | undefined = undefined;
    let inSpaces = false;
    const spaces: CorelSpace[] = [];
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        const e = q.trim().toLowerCase();
        if (e === 'palette') {
          const nm = a.get('name');
          if (nm !== undefined && nm.length > 0) {
            p.name = xmlDecoded(nm);
          }
        } else if (e === 'colorspaces') {
          inSpaces = true;
        } else if (e === 'cs') {
          spaces.push(new CorelSpace(xmlDecoded(a.get('name') ?? '').toLowerCase()));
        } else if (e === 'page') {
          group = new ColorGroup(xmlDecoded(a.get('name') ?? ''));
        } else if (e === 'color') {
          const cs = a.get('cs')?.toLowerCase();
          const name = xmlDecoded(a.get('name') ?? '');
          const comps: number[] = [];
          (a.get('tints') ?? '').split(',').forEach((t: string) => {
            const v = dblOf(t);
            if (v !== undefined) {
              comps.push(v);
            }
          });
          let color: PaletteColor | undefined = undefined;
          try {
            if (cs === 'cmyk') {
              color = comps.length >= 4 ? cmykColor(comps[0], comps[1], comps[2], comps[3], 1, name) : undefined;
            } else if (cs === 'rgb') {
              color = comps.length >= 3 ? rgbColor(comps[0], comps[1], comps[2], 1, name) : undefined;
            } else if (cs === 'lab') {
              color = comps.length >= 3 ? labColor(comps[0] * 100, comps[1] * 256 - 128, comps[2] * 256 - 128, 1,
                name) : undefined;
            } else if (cs === 'gray' || cs === 'grey') {
              color = comps.length > 0 ? grayColor(comps[0], 1, name) : undefined;
            } else if (cs !== undefined && cs.length > 0) {
              const sp = spaces.find((x: CorelSpace) => x.name === cs);
              if (sp !== undefined && sp.colors.length > 0) {
                const ex = sp.colors[0];
                color = new PaletteColor(name, ex.colorType, ex.colorSpace, ex.colorComponents.slice(), ex.alpha);
              }
            }
          } catch (err) {
            color = undefined;
          }
          if (color !== undefined) {
            if (inSpaces) {
              if (spaces.length > 0) {
                spaces[spaces.length - 1].colors.push(color);
              }
            } else {
              if (group === undefined) {
                group = new ColorGroup();
              }
              group.colors.push(color);
            }
          }
        }
      },
      end: (q: string) => {
        const e = q.trim().toLowerCase();
        if (e === 'page') {
          const g = group;
          if (g !== undefined && g.colors.length > 0) {
            if (g.name.length === 0 && p.colors.length === 0 && p.groups.length === 0) {
              p.colors = p.colors.concat(g.colors);
            } else if (g.name.length > 0) {
              p.groups.push(g);
            } else {
              p.colors = p.colors.concat(g.colors);
            }
          }
          group = undefined;
        } else if (e === 'colorspaces') {
          inSpaces = false;
        }
      },
      chars: () => {
      }
    });
    if (p.colors.length === 0 && p.groups.length > 0) {
      p.colors = p.groups[0].colors;
      p.groups.splice(0, 1);
    }
    if (p.colors.length === 0 && p.groups.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  private page(name: string, colors: PaletteColor[]): string {
    let r = '<page';
    if (name.length > 0) {
      r += ` name="${xmlEscaped(name)}"`;
    }
    r += '>';
    colors.forEach((c: PaletteColor) => {
      r += '<color';
      if (c.name.length > 0) {
        r += ` name="${xmlEscaped(c.name)}"`;
      }
      let cs: string;
      let tints: string;
      const f6 = (v: number): string => v.toFixed(6);
      if (c.colorSpace === CS_CMYK) {
        cs = 'CMYK';
        tints = c.colorComponents.map(f6).join(',');
      } else if (c.colorSpace === CS_RGB) {
        cs = 'RGB';
        tints = c.colorComponents.map(f6).join(',');
      } else if (c.colorSpace === CS_GRAY) {
        cs = 'GRAY';
        tints = c.colorComponents.map(f6).join(',');
      } else {
        cs = 'LAB';
        const k = c.colorComponents;
        tints = [k[0] / 100, (k[1] + 128) / 256, (k[2] + 128) / 256].map(f6).join(',');
      }
      r += ` cs="${cs}"`;
      if (tints.length > 0) {
        r += ` tints="${tints}"`;
      }
      r += '/>\n';
    });
    return r + '</page>\n';
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let s = `<?xml version="1.0"?>\n<palette guid="${new ColorGroup().id}"`;
    if (palette.name.length > 0) {
      s += ` name="${xmlEscaped(palette.name)}"`;
    }
    s += '>\n<colors>\n';
    if (palette.colors.length > 0) {
      s += this.page('', palette.colors);
    }
    palette.groups.forEach((g: ColorGroup) => s += this.page(g.name, g.colors));
    s += '</colors>\n</palette>\n';
    return textBytes(s);
  }
}

// ------------------------------------------------------------------------------------------- Scribus XML

export class ScribusXMLPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    const p = new Palette();
    parseXml(utf8Decode(data), {
      start: (q: string, a: XmlAttrs) => {
        const e = q.toLowerCase();
        if (e === 'scribuscolors' || e === 'scolors') {
          p.name = xmlDecoded(attr(a, 'Name', 'name') ?? '');
        } else if (e === 'color') {
          const name = xmlDecoded(attr(a, 'NAME', 'name') ?? '');
          const rgbHex = attr(a, 'RGB', 'rgb');
          const cmykHex = attr(a, 'CMYK', 'cmyk');
          try {
            if (rgbHex !== undefined) {
              p.colors.push(hexColor(rgbHex, BF_RGB, name));
            } else if (cmykHex !== undefined) {
              p.colors.push(cmykHexColor(cmykHex, name));
            }
          } catch (err) {
            // skip
          }
        }
      },
      end: () => {
      },
      chars: () => {
      }
    });
    if (p.colors.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    let xml = '<?xml version="1.0"?>\n<SCRIBUSCOLORS';
    if (palette.name.length > 0) {
      xml += ` Name="${xmlEscaped(palette.name)}"`;
    }
    xml += ' >\n';
    palette.allColors().forEach((c: PaletteColor) => {
      if (c.colorSpace === CS_CMYK) {
        const k = c.toCmyk();
        const h = (v: number): string => Math.min(255, Math.max(0, toInt(v * 255))).toString(16).padStart(2, '0');
        xml += `<COLOR CMYK="#${h(k.c)}${h(k.m)}${h(k.y)}${h(k.k)}"`;
      } else {
        xml += `<COLOR RGB="${rgbHexString(c.toRgb(), BF_RGB, true, false)}"`;
      }
      if (c.name.length > 0) {
        xml += ` NAME="${xmlEscaped(c.name)}"`;
      }
      xml += ' />\n';
    });
    xml += '</SCRIBUSCOLORS>\n';
    return textBytes(xml);
  }
}

// ------------------------------------------------------------------------------------------- KRITA (.kpl)

class Positioned {
  row: number;
  column: number;
  color: PaletteColor;

  constructor(row: number, column: number, color: PaletteColor) {
    this.row = row;
    this.column = column;
    this.color = color;
  }
}

function sortPositioned(list: Positioned[]): PaletteColor[] {
  return list.slice().sort((a: Positioned, b: Positioned) => a.row !== b.row ? a.row - b.row : a.column - b.column)
    .map((x: Positioned) => x.color);
}

const INT_MAX = 2147483647;

export class KRITAPaletteCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    let xmlData: Uint8Array | undefined = undefined;
    let entries: ArchiveSource[] = [];
    try {
      entries = await readZip(data);
    } catch (e) {
      throw errInvalidFormat();
    }
    for (const e of entries) {
      const n = e.name.toLowerCase();
      if (n === 'colorset.xml' || n.endsWith('/colorset.xml')) {
        xmlData = e.data;
        break;
      }
    }
    if (xmlData === undefined) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    const global: Positioned[] = [];
    let group: Positioned[] | undefined = undefined;
    let groupName = '';
    let entryName = '';
    let spot = false;
    let color: PaletteColor | undefined = undefined;
    let row = INT_MAX;
    let col = INT_MAX;
    const type = (): string => spot ? CT_SPOT : CT_NORMAL;
    parseXml(utf8Decode(xmlData), {
      start: (q: string, a: XmlAttrs) => {
        const e = localLower(q).trim();
        if (e === 'colorset') {
          const nm = a.get('name');
          if (nm !== undefined && nm.length > 0) {
            p.name = xmlDecoded(nm);
          }
        } else if (e === 'group') {
          group = [];
          groupName = xmlDecoded(a.get('name') ?? '');
        } else if (e === 'colorsetentry') {
          entryName = xmlDecoded(a.get('name') ?? '');
          spot = (a.get('spot') ?? '').toLowerCase() === 'true';
          color = undefined;
          row = INT_MAX;
          col = INT_MAX;
        } else if (e === 'position') {
          row = intOf(a.get('row')) ?? INT_MAX;
          col = intOf(a.get('column')) ?? INT_MAX;
        } else if (e === 'srgb' || e === 'rgb') {
          const r = dblOf(a.get('r'));
          const g = dblOf(a.get('g'));
          const b = dblOf(a.get('b'));
          color = r !== undefined && g !== undefined && b !== undefined ? rgbColor(r, g, b, 1, entryName, type()) :
            undefined;
        } else if (e === 'cmyk') {
          const c = dblOf(a.get('c'));
          const m = dblOf(a.get('m'));
          const y = dblOf(a.get('y'));
          const k = dblOf(a.get('k'));
          color = c !== undefined && m !== undefined && y !== undefined && k !== undefined ?
            cmykColor(c, m, y, k, 1, entryName, type()) : undefined;
        } else if (e === 'lab') {
          const l = dblOf(attr(a, 'L', 'l'));
          const aa = dblOf(a.get('a'));
          const b = dblOf(a.get('b'));
          color = l !== undefined && aa !== undefined && b !== undefined ? labColor(l, aa, b, 1, entryName, type()) :
            undefined;
        } else if (e === 'gray') {
          const g = dblOf(attr(a, 'g', 'gray'));
          color = g !== undefined ? grayColor(g, 1, entryName, type()) : undefined;
        }
      },
      end: (q: string) => {
        const e = localLower(q).trim();
        if (e === 'colorsetentry') {
          if (color !== undefined) {
            const pc = new Positioned(row, col, color);
            if (group !== undefined) {
              group.push(pc);
            } else {
              global.push(pc);
            }
          }
          color = undefined;
          entryName = '';
          spot = false;
          row = INT_MAX;
          col = INT_MAX;
        } else if (e === 'group') {
          if (group !== undefined && group.length > 0) {
            p.groups.push(new ColorGroup(groupName, sortPositioned(group)));
          }
          group = undefined;
        }
      },
      chars: () => {
      }
    });
    p.colors = sortPositioned(global);
    if (p.colors.length === 0 && p.groups.length === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    if (palette.totalColorCount === 0) {
      throw errTooFewColors();
    }
    const san = (v: string): string => v.replace(/[\r\n\t]+/g, ' ').trim();
    const sanId = (v: string): string => {
      const s = v.replace(/[^A-Za-z0-9_.-]+/g, '_').replace(/^_+|_+$/g, '');
      return s.length > 0 ? s : 'color';
    };
    const unit = (v: number): string => trimFmt(Math.min(1, Math.max(0, v)), 6);
    let maxCount = Math.max(palette.colors.length, 1);
    palette.groups.forEach((g: ColorGroup) => maxCount = Math.max(maxCount, g.colors.length));
    const columns = Math.max(1, Math.ceil(Math.sqrt(maxCount)));
    const rows = (n: number): number => n <= 0 ? 0 : Math.ceil(n / columns);
    const entries = (colors: PaletteColor[], indent: string, prefix: string): string => {
      let r = '';
      colors.forEach((c: PaletteColor, i: number) => {
        const rgb = c.toRgb();
        r += `${indent}<ColorSetEntry name="${xmlEscaped(san(c.name))}" id="${sanId(`${prefix}_${i + 1}`)}" ` +
          `bitdepth="F32" spot="${c.colorType === CT_SPOT}">\n`;
        r += `${indent}  <sRGB r="${unit(rgb.rf)}" g="${unit(rgb.gf)}" b="${unit(rgb.bf)}"/>\n`;
        r += `${indent}  <Position row="${Math.floor(i / columns)}" column="${i % columns}"/>\n`;
        r += `${indent}</ColorSetEntry>\n`;
      });
      return r;
    };
    let xml = '<?xml version="1.0" encoding="UTF-8"?>\n';
    xml += `<Colorset name="${xmlEscaped(san(palette.name))}" comment="" columns="${columns}" ` +
      `rows="${rows(palette.colors.length)}" readonly="false" version="1.0">\n`;
    xml += entries(palette.colors, '  ', 'global');
    palette.groups.forEach((g: ColorGroup, i: number) => {
      xml += `  <Group name="${xmlEscaped(san(g.name))}" rows="${rows(g.colors.length)}">\n`;
      xml += entries(g.colors, '    ', `group_${i + 1}`);
      xml += '  </Group>\n';
    });
    xml += '</Colorset>\n';
    const profiles = '<?xml version="1.0" encoding="UTF-8"?>\n<Profiles/>\n';
    return await zipEntriesStoring([
      new ArchiveSource('mimetype', textBytes('application/x-krita-palette')),
      new ArchiveSource('colorset.xml', textBytes(xml)),
      new ArchiveSource('profiles.xml', textBytes(profiles))
    ], ['mimetype']);
  }
}

// ------------------------------------------------------------------------------------------- Swatchbooker (.sbz)

export class SwatchbookerCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    let xmlData: Uint8Array | undefined = undefined;
    let entries: ArchiveSource[] = [];
    try {
      entries = await readZip(data);
    } catch (e) {
      throw errInvalidFormat();
    }
    for (const e of entries) {
      if (e.name.toLowerCase() === 'swatchbook.xml') {
        xmlData = e.data;
        break;
      }
    }
    if (xmlData === undefined || xmlData.length === 0) {
      throw errInvalidFormat();
    }
    const p = new Palette();
    const stack: string[] = [];
    let title: string | undefined = undefined;
    let cid: string | undefined = undefined;
    let mode: string | undefined = undefined;
    let comps: number[] = [];
    const materialMap = new Map<string, string>();
    const ordering: string[] = [];
    let chars = '';
    const inStack = (n: string): boolean => stack.some((s: string) => s.toLowerCase() === n);
    parseXml(utf8Decode(xmlData), {
      start: (q: string, a: XmlAttrs) => {
        chars = '';
        const e = q.trim();
        if (e.length === 0) {
          return;
        }
        stack.push(e);
        const el = e.toLowerCase();
        if (el === 'color' && inStack('materials')) {
          title = undefined;
          cid = undefined;
          mode = undefined;
          comps = [];
        } else if (el === 'values') {
          mode = attr(a, 'model', 'MODEL', 'Model');
          comps = [];
        } else if (el === 'swatch' && inStack('book')) {
          const m = a.get('material');
          if (m !== undefined) {
            ordering.push(m.trim());
          }
        }
      },
      end: (q: string) => {
        const e = q.trim();
        const content = chars.trim();
        const el = e.toLowerCase();
        if (el === 'dc:title') {
          if (inStack('materials')) {
            title = content;
          } else {
            p.name = content;
          }
        } else if (el === 'dc:identifier') {
          cid = content;
        } else if (el === 'values') {
          comps = [];
          content.split(/\s+/).forEach((t: string) => {
            const v = dblOf(t);
            if (v !== undefined) {
              comps.push(v);
            }
          });
        } else if (el === 'color' && inStack('materials')) {
          const name = title ?? cid ?? `Color ${p.colors.length + 1}`;
          const md = (mode ?? '').toLowerCase();
          let color: PaletteColor | undefined = undefined;
          if (md === 'rgb' && comps.length >= 3) {
            color = rgbColor(comps[0], comps[1], comps[2], comps.length >= 4 ? comps[3] : 1, name);
          } else if (md === 'lab' && comps.length >= 3) {
            color = labColor(comps[0], comps[1], comps[2], 1, name);
          } else if (md === 'cmyk' && comps.length >= 4) {
            color = cmykColor(comps[0], comps[1], comps[2], comps[3], 1, name);
          } else if (md === 'gray' && comps.length > 0) {
            color = grayColor(comps[0], 1, name);
          } else if (md === 'hsv' && comps.length >= 3) {
            color = hsbColor(comps[0], comps[1], comps[2], 1, name);
          } else if (md === 'hsl' && comps.length >= 3) {
            color = hslColor(comps[0], comps[1], comps[2], 1, name);
          }
          if (color !== undefined) {
            materialMap.set(cid ?? `color_${p.colors.length}`, color.id);
            p.colors.push(color);
          }
        }
        if (stack.length > 0) {
          stack.pop();
        }
        chars = '';
      },
      chars: (t: string) => {
        chars += t;
      }
    });
    const ordered: PaletteColor[] = [];
    const remaining = p.colors.slice();
    ordering.forEach((mid: string) => {
      const colorId = materialMap.get(mid);
      if (colorId !== undefined) {
        const idx = remaining.findIndex((c: PaletteColor) => c.id === colorId);
        if (idx >= 0) {
          ordered.push(remaining.splice(idx, 1)[0]);
        }
      }
    });
    p.colors = ordered.concat(remaining);
    if (p.totalColorCount === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    const esc = (t: string): string => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&apos;');
    const model = (c: PaletteColor): string => c.colorSpace === CS_RGB ? 'RGB' : (c.colorSpace === CS_CMYK ? 'CMYK' :
      (c.colorSpace === CS_LAB ? 'Lab' : 'GRAY'));
    const values = (c: PaletteColor): string => {
      const v = c.colorComponents.slice();
      if (c.colorSpace === CS_RGB) {
        v.push(c.alpha);
      }
      return v.map(kDouble).join(' ');
    };
    const all = palette.allColors();
    let x = '<?xml version="1.0" encoding="UTF-8"?>\n';
    x += '<SwatchBook xmlns="http://www.selapa.net/swatchbook/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">\n';
    x += `  <metadata>\n    <dc:title>${esc(palette.name)}</dc:title>\n  </metadata>\n  <materials>\n`;
    all.forEach((c: PaletteColor, i: number) => {
      x += '    <color usage="standard">\n      <metadata>\n';
      x += `        <dc:title>${esc(c.name)}</dc:title>\n        <dc:identifier>color_${i}</dc:identifier>\n`;
      x += `      </metadata>\n      <values model="${model(c)}">\n        ${values(c)}\n      </values>\n`;
      x += '    </color>\n';
    });
    x += '  </materials>\n  <book>\n';
    all.forEach((_c: PaletteColor, i: number) => x += `    <swatch material="color_${i}"/>\n`);
    x += '  </book>\n</SwatchBook>\n';
    return await zipEntries([new ArchiveSource('swatchbook.xml', textBytes(x))]);
  }
}

// ------------------------------------------------------------------------------------------- Procreate (.swatches)

class SwatchSet {
  name: string;
  colors: PaletteColor[];

  constructor(name: string, colors: PaletteColor[]) {
    this.name = name;
    this.colors = colors;
  }
}

export class ProcreateSwatchesCoder implements PaletteCoder {
  async decode(data: Uint8Array): Promise<Palette> {
    let jsonData: Uint8Array | undefined = undefined;
    let entries: ArchiveSource[] = [];
    try {
      entries = await readZip(data);
    } catch (e) {
      throw errInvalidFormat();
    }
    for (const e of entries) {
      if (e.name === 'Swatches.json') {
        jsonData = e.data;
        break;
      }
    }
    if (jsonData === undefined || jsonData.length === 0) {
      throw errInvalidFormat();
    }
    let parsed: Object;
    try {
      parsed = JSON.parse(utf8Decode(jsonData)) as Object;
    } catch (e) {
      throw errInvalidFormat();
    }
    const list: Object[] = Array.isArray(parsed) ? parsed as Object[] : [parsed];
    const sets: SwatchSet[] = list.map((o: Object) => {
      const r = o as Record<string, Object>;
      if (typeof r['name'] !== 'string' || !Array.isArray(r['swatches'])) {
        throw errInvalidFormat();
      }
      const colors: PaletteColor[] = [];
      (r['swatches'] as Object[]).forEach((s: Object) => {
        if (s === null || s === undefined) {
          return;
        }
        const w = s as Record<string, Object>;
        if (typeof w['hue'] !== 'number' || typeof w['saturation'] !== 'number' ||
          typeof w['brightness'] !== 'number') {
          throw errInvalidFormat();
        }
        colors.push(hsbColor(w['hue'] as number, w['saturation'] as number, w['brightness'] as number,
          typeof w['alpha'] === 'number' ? w['alpha'] as number : 1,
          typeof w['name'] === 'string' ? w['name'] as string : ''));
      });
      return new SwatchSet(r['name'] as string, colors);
    });
    const p = new Palette();
    sets.forEach((s: SwatchSet) => {
      if (s.colors.length === 0) {
        return;
      }
      if (p.colors.length === 0 && p.groups.length === 0) {
        p.colors = s.colors;
        p.name = s.name;
      } else {
        p.groups.push(new ColorGroup(s.name, s.colors));
      }
    });
    if (p.totalColorCount === 0) {
      throw errInvalidFormat();
    }
    return p;
  }

  async encode(palette: Palette): Promise<Uint8Array> {
    if (palette.totalColorCount === 0) {
      throw errTooFewColors();
    }
    const groups = [new ColorGroup(palette.name, palette.colors)].concat(palette.groups);
    const mapped: string[] = [];
    groups.forEach((g: ColorGroup) => {
      if (g.colors.length === 0) {
        return;
      }
      const sw = g.colors.map((c: PaletteColor) => {
        const h = c.toHsb();
        const parts: string[] = [];
        if (c.name.length > 0) {
          parts.push(`"name":${JSON.stringify(c.name)}`);
        }
        parts.push(`"hue":${kDouble(h.hf)}`, `"saturation":${kDouble(h.sf)}`, `"brightness":${kDouble(h.bf)}`);
        if (h.af !== 1) {
          parts.push(`"alpha":${kDouble(h.af)}`);
        }
        return `{${parts.join(',')}}`;
      });
      mapped.push(`{"name":${JSON.stringify(g.name)},"swatches":[${sw.join(',')}]}`);
    });
    return await zipEntries([new ArchiveSource('Swatches.json', textBytes(`[${mapped.join(',')}]`))]);
  }
}
