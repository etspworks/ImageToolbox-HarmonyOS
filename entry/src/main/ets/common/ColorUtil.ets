// Port of lib/colors ColorUtil (hex, HSV) for ARGB numbers (unsigned 32 bit)

export function alphaOf(c: number): number {
  return (c >>> 24) & 0xFF;
}

export function redOf(c: number): number {
  return (c >>> 16) & 0xFF;
}

export function greenOf(c: number): number {
  return (c >>> 8) & 0xFF;
}

export function blueOf(c: number): number {
  return c & 0xFF;
}

export function argb(a: number, r: number, g: number, b: number): number {
  return (((a & 0xFF) << 24) | ((r & 0xFF) << 16) | ((g & 0xFF) << 8) | (b & 0xFF)) >>> 0;
}

function h2(n: number): string {
  return n.toString(16).padStart(2, '0').toUpperCase();
}

// Color.hex(): "#RRGGBB" when opaque, else "#AARRGGBB"
export function colorHex(c: number): string {
  const a = alphaOf(c);
  const rgb = h2(redOf(c)) + h2(greenOf(c)) + h2(blueOf(c));
  return a === 0xFF ? `#${rgb}` : `#${h2(a)}${rgb}`;
}

// '#AARRGGBB' string for ArkUI colours
export function cssColor(c: number): string {
  return `#${h2(alphaOf(c))}${h2(redOf(c))}${h2(greenOf(c))}${h2(blueOf(c))}`;
}

// HexUtil.hexToColor: #RGB, #RRGGBB, #AARRGGBB
export function parseHex(s: string): number | undefined {
  let h = s.trim().replace('#', '');
  if (!/^[0-9a-fA-F]+$/.test(h)) {
    return undefined;
  }
  if (h.length === 3) {
    h = h.split('').map((ch: string) => ch + ch).join('');
  }
  if (h.length === 6) {
    h = 'FF' + h;
  }
  if (h.length !== 8) {
    return undefined;
  }
  return Number.parseInt(h, 16) >>> 0;
}

export class Hsv {
  h: number = 0; // 0..360
  s: number = 0; // 0..1
  v: number = 0; // 0..1
}

export function toHsv(c: number): Hsv {
  const r = redOf(c) / 255;
  const g = greenOf(c) / 255;
  const b = blueOf(c) / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const d = max - min;
  const res = new Hsv();
  res.v = max;
  res.s = max === 0 ? 0 : d / max;
  if (d === 0) {
    res.h = 0;
  } else if (max === r) {
    res.h = 60 * (((g - b) / d) % 6);
  } else if (max === g) {
    res.h = 60 * ((b - r) / d + 2);
  } else {
    res.h = 60 * ((r - g) / d + 4);
  }
  if (res.h < 0) {
    res.h += 360;
  }
  return res;
}

export function fromHsv(h: number, s: number, v: number, alpha: number): number {
  const c = v * s;
  const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
  const m = v - c;
  let r = 0;
  let g = 0;
  let b = 0;
  if (h < 60) {
    r = c;
    g = x;
  } else if (h < 120) {
    r = x;
    g = c;
  } else if (h < 180) {
    g = c;
    b = x;
  } else if (h < 240) {
    g = x;
    b = c;
  } else if (h < 300) {
    r = x;
    b = c;
  } else {
    r = c;
    b = x;
  }
  return argb(Math.round(alpha * 255), Math.round((r + m) * 255), Math.round((g + m) * 255),
    Math.round((b + m) * 255));
}

export function luminance(c: number): number {
  const lin = (v: number): number => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * lin(redOf(c)) + 0.7152 * lin(greenOf(c)) + 0.0722 * lin(blueOf(c));
}

// readable icon colour on top of c (Color.inverse in the source)
export function onColor(c: number): string {
  return luminance(c) < 0.3 ? '#E6FFFFFF' : '#CC000000';
}

// ColorSelectionRowDefaults.colorList
export const BASIC_COLORS: number[] = [
  0xFF7a000b, 0xFF8a000b, 0xFF97000c, 0xFFa5000d, 0xFFb2070d, 0xFFbf100e, 0xFFca120e, 0xFFd8150e, 0xFFf8130d,
  0xFFff3306, 0xFFff4f05, 0xFFff6b02, 0xFFff7900, 0xFFf89c08, 0xFFf8b40c, 0xFFfcf721, 0xFFe0e11c, 0xFFc9e11a,
  0xFFc0dc18, 0xFFaee020, 0xFF96df20, 0xFF88dd20, 0xFF50cbb5, 0xFF36c0b3, 0xFF1eb0b0, 0xFF01a0a3, 0xFF05bfc0,
  0xFF07cfd3, 0xFF59cbf0, 0xFF3b9df0, 0xFF1c7fff, 0xFF005FFF, 0xFF034087, 0xFF022b6d, 0xFF2d1d9c, 0xFF3f1f9a,
  0xFF642bec, 0xFF7b2bec, 0xFF8e36f4, 0xFF9836f5, 0xFFaa3ef8, 0xFFb035f8, 0xFFc78afe, 0xFFd294fe, 0xFFdb94fe,
  0xFFe76cd9, 0xFFfa64e1, 0xFFfc50a6, 0xFFe10076, 0xFFd7036a, 0xFFFFFFFF, 0xFF768484, 0xFF333333, 0xFF000000,
];
