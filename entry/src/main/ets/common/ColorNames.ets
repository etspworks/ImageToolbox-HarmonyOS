import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { alphaOf, blueOf, colorHex, greenOf, redOf, toHsv } from './ColorUtil';

// Port of lib/colors ColorNameParser (rawfile/color_names.json from the source assets)
class NamedColor {
  r: number = 0;
  g: number = 0;
  b: number = 0;
  name: string = '';
}

let names: NamedColor[] = [];
let byHex: Map<string, string> = new Map<string, string>();

export function initColorNames(ctx: common.Context): void {
  if (names.length > 0) {
    return;
  }
  try {
    const raw = ctx.resourceManager.getRawFileContentSync('color_names.json');
    const text = util.TextDecoder.create('utf-8').decodeToString(raw);
    const obj = JSON.parse(text) as Record<string, string>;
    const list: NamedColor[] = [];
    const map = new Map<string, string>();
    Object.keys(obj).forEach((hex: string) => {
      const h = hex.replace('#', '');
      const v = Number.parseInt(h.length === 8 ? h.substring(2) : h, 16);
      const n = new NamedColor();
      n.r = ((v >> 16) & 0xFF) / 255;
      n.g = ((v >> 8) & 0xFF) / 255;
      n.b = (v & 0xFF) / 255;
      n.name = obj[hex];
      list.push(n);
      map.set(hex.toUpperCase(), n.name);
    });
    names = list;
    byHex = map;
  } catch (e) {
    names = [];
  }
}

export class ColorWithName {
  color: number;
  name: string;

  constructor(color: number, name: string) {
    this.color = color;
    this.name = name;
  }
}

// ColorNameParser.colorNames.values.sortedBy { it.name }
export function allColorNames(): ColorWithName[] {
  const list = names.map((n: NamedColor) => new ColorWithName(
    ((0xFF << 24) | (Math.round(n.r * 255) << 16) | (Math.round(n.g * 255) << 8) | Math.round(n.b * 255)) >>> 0,
    n.name));
  list.sort((a: ColorWithName, b: ColorWithName) => a.name < b.name ? -1 : (a.name > b.name ? 1 : 0));
  return list;
}

export function colorName(c: number): string {
  const hex = colorHex(c | 0xFF000000).toUpperCase().replace('#', '#FF');
  const exact = byHex.get(hex);
  if (exact) {
    return exact;
  }
  const r = redOf(c) / 255;
  const g = greenOf(c) / 255;
  const b = blueOf(c) / 255;
  let best = '?????';
  let bestD = Number.MAX_VALUE;
  for (const n of names) {
    const d = (n.r - r) * (n.r - r) + (n.g - g) * (n.g - g) + (n.b - b) * (n.b - b);
    if (d < bestD) {
      bestD = d;
      best = n.name;
    }
  }
  return best;
}

// parseColorFromNameSingle: exact name (ignoring case), else the first containing / contained name, else black
export function colorFromName(name: string): number {
  const n = name.trim().toLowerCase();
  const toArgb = (c: NamedColor): number =>
    ((0xFF << 24) | (Math.round(c.r * 255) << 16) | (Math.round(c.g * 255) << 8) | Math.round(c.b * 255)) >>> 0;
  const exact = names.find((c: NamedColor) => c.name.toLowerCase() === n);
  if (exact) {
    return toArgb(exact);
  }
  const part = names.find((c: NamedColor) => c.name.toLowerCase().includes(n) || n.includes(c.name.toLowerCase()));
  return part ? toArgb(part) : 0xFF000000;
}

function round2(v: number): string {
  const s = (Math.round(v * 100) / 100).toString();
  return s;
}

// ColorCopyFormat entries: title + text
export class CopyFormat {
  title: string = '';
  text: string = '';
  icon: string = '';
}

export function copyFormats(c: number, name: string, nameTitle: string): CopyFormat[] {
  const r = redOf(c);
  const g = greenOf(c);
  const b = blueOf(c);
  const a = alphaOf(c) / 255;
  const hsv = toHsv(c);
  // HSL
  const rf = r / 255;
  const gf = g / 255;
  const bf = b / 255;
  const max = Math.max(rf, gf, bf);
  const min = Math.min(rf, gf, bf);
  const l = (max + min) / 2;
  const d = max - min;
  const sl = d === 0 ? 0 : d / (1 - Math.abs(2 * l - 1));
  const k = 1 - max;
  const den = 1 - k;
  const cy = den === 0 ? 0 : (1 - rf - k) / den;
  const m = den === 0 ? 0 : (1 - gf - k) / den;
  const y = den === 0 ? 0 : (1 - bf - k) / den;
  const mk = (title: string, text: string, icon: string): CopyFormat => {
    const f = new CopyFormat();
    f.title = title;
    f.text = text;
    f.icon = icon;
    return f;
  };
  const p = (v: number): number => Math.round(v * 100);
  return [
    mk('HEX', colorHex(c), 'Rounded.HashTag'),
    mk(nameTitle, name, 'Outlined.TagText'),
    mk(`HEX + ${nameTitle}`, `${name} - ${colorHex(c)}`, 'Rounded.ShortText'),
    mk('RGB', `rgb(${r}, ${g}, ${b})`, 'Rounded.ShortText'),
    mk('RGBA', `rgba(${r}, ${g}, ${b}, ${round2(a)})`, 'Rounded.ShortText'),
    mk('HSL', `hsl(${Math.round(hsv.h)}, ${p(sl)}%, ${p(l)}%)`, 'Rounded.ShortText'),
    mk('HSV', `hsv(${Math.round(hsv.h)}, ${p(hsv.s)}%, ${p(hsv.v)}%)`, 'Rounded.ShortText'),
    mk('CMYK', `cmyk(${p(cy)}%, ${p(m)}%, ${p(y)}%, ${p(k)}%)`, 'Rounded.ShortText'),
  ];
}
