// Material You colour scheme generated from a seed colour: HCT + DynamicScheme ports of material-color-utilities
// (common/Hct.ets, common/DynamicScheme.ets) with the dynamic-theme library's adjustments.
// The LCh helpers below remain for hue sorting.
import {
  blendCam16Ucs, calculateContrast, clampDouble, Hct, sanitizeDegreesDouble, TonalPalette as HctPalette
} from './Hct';
import {
  DynamicScheme, SchemeColors, schemeFor, toSchemeColors, VARIANT_CONTENT, VARIANT_EXPRESSIVE, VARIANT_FIDELITY,
  VARIANT_FRUIT_SALAD, VARIANT_MONOCHROME, VARIANT_NEUTRAL, VARIANT_RAINBOW, VARIANT_TONAL_SPOT, VARIANT_VIBRANT
} from './DynamicScheme';

// PaletteStyle ordinal -> materialkolor Variant
const VARIANT_OF_STYLE: number[] = [VARIANT_TONAL_SPOT, VARIANT_NEUTRAL, VARIANT_VIBRANT, VARIANT_EXPRESSIVE,
  VARIANT_RAINBOW, VARIANT_FRUIT_SALAD, VARIANT_MONOCHROME, VARIANT_FIDELITY, VARIANT_CONTENT];

// dynamic-theme Hct.dynamicErrorHue
export function dynamicErrorHue(hue: number): number {
  const breakpoints = [0.0, 3.0, 13.0, 23.0, 33.0, 43.0, 153.0, 273.0, 360.0];
  const hues = [12.0, 22.0, 32.0, 12.0, 22.0, 32.0, 22.0, 12.0];
  let idx = -1;
  for (let i = 0; i < breakpoints.length; i++) {
    if (hue >= breakpoints[i]) {
      idx = i;
    }
  }
  idx = Math.min(idx, hues.length - 1);
  return idx >= 0 ? hues[idx] : hues[hues.length - 1];
}

// dynamic-theme PaletteStyle.dynamicErrorChroma (style ordinals: 0 TonalSpot, 1 Neutral, 2 Vibrant, 3 Expressive)
export function dynamicErrorChroma(style: number): number {
  if (style === 1) {
    return 56.0;
  }
  if (style === 3) {
    return 76.0;
  }
  if (style === 2) {
    return 80.0;
  }
  return 72.0;
}

// dynamic-theme Color.expressiveOnColor: the first palette tone with contrast >= 4.5 against the colour
function expressiveOnColor(argb: number, dark: boolean): number | undefined {
  const palette = HctPalette.fromInt(argb);
  const tones = dark ? [22, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10] : [96, 97, 98];
  for (const t of tones) {
    const candidate = palette.tone(t);
    if (calculateContrast(candidate, argb) >= 4.5) {
      return candidate;
    }
  }
  return undefined;
}

function linearize(c: number): number {
  const v = c / 255;
  return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}

function delinearize(v: number): number {
  const c = v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055;
  return Math.round(c * 255);
}

function labF(t: number): number {
  const e = 216 / 24389;
  const k = 24389 / 27;
  return t > e ? Math.pow(t, 1 / 3) : (k * t + 16) / 116;
}

function labInvF(ft: number): number {
  const e = 216 / 24389;
  const k = 24389 / 27;
  const ft3 = ft * ft * ft;
  return ft3 > e ? ft3 : (116 * ft - 16) / k;
}

const WX = 0.95047;
const WY = 1.0;
const WZ = 1.08883;

export class Lch {
  l: number = 0;
  c: number = 0;
  h: number = 0;
}

export function argbToLch(argb: number): Lch {
  const r = linearize((argb >> 16) & 0xff);
  const g = linearize((argb >> 8) & 0xff);
  const b = linearize(argb & 0xff);
  const x = 0.41233895 * r + 0.35762064 * g + 0.18051042 * b;
  const y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  const z = 0.01932141 * r + 0.11916382 * g + 0.95034478 * b;
  const fx = labF(x / WX);
  const fy = labF(y / WY);
  const fz = labF(z / WZ);
  const L = 116 * fy - 16;
  const A = 500 * (fx - fy);
  const B = 200 * (fy - fz);
  const res = new Lch();
  res.l = L;
  res.c = Math.sqrt(A * A + B * B);
  let h = Math.atan2(B, A) * 180 / Math.PI;
  if (h < 0) {
    h += 360;
  }
  res.h = h;
  return res;
}

function lchToRgbRaw(l: number, c: number, h: number): number[] {
  const hr = h * Math.PI / 180;
  const A = c * Math.cos(hr);
  const B = c * Math.sin(hr);
  const fy = (l + 16) / 116;
  const fx = A / 500 + fy;
  const fz = fy - B / 200;
  const x = labInvF(fx) * WX;
  const y = labInvF(fy) * WY;
  const z = labInvF(fz) * WZ;
  const r = 3.2413774792388685 * x - 1.5376652402851851 * y - 0.49885366846268053 * z;
  const g = -0.9691452513005321 * x + 1.8758853451067872 * y + 0.04156585616912061 * z;
  const b = 0.05562093689691305 * x - 0.20395524564742123 * y + 1.0571799111220335 * z;
  return [r, g, b];
}

function inGamut(rgb: number[]): boolean {
  return rgb.every((v: number) => v >= -0.0001 && v <= 1.0001);
}

export function lchToArgb(l: number, c: number, h: number): number {
  if (l <= 0) {
    return 0xff000000;
  }
  if (l >= 100) {
    return 0xffffffff;
  }
  let rgb = lchToRgbRaw(l, c, h);
  if (!inGamut(rgb)) {
    let lo = 0;
    let hi = c;
    for (let i = 0; i < 20; i++) {
      const mid = (lo + hi) / 2;
      const t = lchToRgbRaw(l, mid, h);
      if (inGamut(t)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    rgb = lchToRgbRaw(l, lo, h);
  }
  const r = Math.min(255, Math.max(0, delinearize(Math.min(1, Math.max(0, rgb[0])))));
  const g = Math.min(255, Math.max(0, delinearize(Math.min(1, Math.max(0, rgb[1])))));
  const b = Math.min(255, Math.max(0, delinearize(Math.min(1, Math.max(0, rgb[2])))));
  return ((0xff << 24) | (r << 16) | (g << 8) | b) >>> 0;
}

export function argbToHex(argb: number): string {
  const v = (argb >>> 0).toString(16).padStart(8, '0');
  return '#' + v.toUpperCase();
}

export function withAlpha(argb: number, alpha: number): string {
  const a = Math.round(Math.max(0, Math.min(1, alpha)) * 255);
  const v = (((a << 24) | (argb & 0xffffff)) >>> 0).toString(16).padStart(8, '0');
  return '#' + v.toUpperCase();
}

// '#AARRGGBB' colour string with a new alpha (Compose Color.copy(alpha))
export function hexAlpha(hex: string, alpha: number): string {
  const rgb = hex.length >= 9 ? hex.substring(3) : hex.substring(1);
  const a = Math.round(Math.max(0, Math.min(1, alpha)) * 255).toString(16).padStart(2, '0');
  return ('#' + a + rgb).toUpperCase();
}

function parseArgb(hex: string): number {
  const v = hex.length >= 9 ? hex.substring(1) : 'FF' + hex.substring(1);
  return parseInt(v, 16) >>> 0;
}

// a over b with fraction t of a (ColorUtils.blendARGB-like for opaque colours)
export function mixColors(a: string, b: string, t: number): string {
  const x = parseArgb(a);
  const y = parseArgb(b);
  const ch = (s: number): number => Math.round(((x >>> s) & 0xff) * t + ((y >>> s) & 0xff) * (1 - t));
  return argbToHex(((0xff << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0)) >>> 0);
}

// ColorUtils.blendARGB (alpha blended too) = Color.blend(color, fraction)
export function blendArgb(a: string, b: string, fraction: number): string {
  const x = parseArgb(a);
  const y = parseArgb(b);
  const ch = (s: number): number => Math.round(((x >>> s) & 0xff) * (1 - fraction) + ((y >>> s) & 0xff) * fraction);
  return argbToHex(((ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0)) >>> 0);
}

// core/ui theme/Color.kt primaryContainerFixed / onPrimaryContainerFixed
export function primaryContainerFixed(s: ColorScheme): string {
  return hexAlpha(s.isDark ? s.primaryContainer : s.primary, 0.6);
}

export function onPrimaryContainerFixed(s: ColorScheme): string {
  return blendArgb(s.isDark ? s.onPrimaryContainer : s.onPrimary, '#FFFFFFFF', 0.2);
}

// Material3 surfaceColorAtElevation: primary over surface with alpha ((4.5 * ln(e + 1)) + 2) / 100
export function surfaceAtElevation(s: ColorScheme, elevation: number): string {
  if (elevation <= 0) {
    return s.surface;
  }
  // Color.copy(alpha) keeps an 8-bit alpha in sRGB
  const alpha = Math.round((((4.5 * Math.log(elevation + 1)) + 2) / 100) * 255) / 255;
  return mixColors(s.primary, s.surface, alpha);
}

class TonalPalette {
  hue: number;
  chroma: number;

  constructor(hue: number, chroma: number) {
    this.hue = hue;
    this.chroma = chroma;
  }

  tone(t: number): number {
    return lchToArgb(t, this.chroma, this.hue);
  }
}

@ObservedV2
export class ColorScheme {
  @Trace primary: string = '#FF006A67';
  @Trace onPrimary: string = '#FFFFFFFF';
  @Trace primaryContainer: string = '#FF6FF7F1';
  @Trace onPrimaryContainer: string = '#FF00201F';
  @Trace secondary: string = '#FF4A6361';
  @Trace onSecondary: string = '#FFFFFFFF';
  @Trace secondaryContainer: string = '#FFCCE8E5';
  @Trace onSecondaryContainer: string = '#FF051F1E';
  @Trace tertiary: string = '#FF4B607C';
  @Trace onTertiary: string = '#FFFFFFFF';
  @Trace tertiaryContainer: string = '#FFD3E4FF';
  @Trace onTertiaryContainer: string = '#FF041C35';
  @Trace error: string = '#FFBA1A1A';
  @Trace onError: string = '#FFFFFFFF';
  @Trace errorContainer: string = '#FFFFDAD6';
  @Trace onErrorContainer: string = '#FF410002';
  @Trace background: string = '#FFFAFDFB';
  @Trace onBackground: string = '#FF191C1C';
  @Trace surface: string = '#FFFAFDFB';
  @Trace onSurface: string = '#FF191C1C';
  @Trace surfaceVariant: string = '#FFDAE5E3';
  @Trace onSurfaceVariant: string = '#FF3F4948';
  @Trace outline: string = '#FF6F7978';
  @Trace outlineVariant: string = '#FFBEC9C7';
  @Trace surfaceContainerLowest: string = '#FFFFFFFF';
  @Trace surfaceContainerLow: string = '#FFF4F7F5';
  @Trace surfaceContainer: string = '#FFEEF1EF';
  @Trace surfaceContainerHigh: string = '#FFE8EBEA';
  @Trace surfaceContainerHighest: string = '#FFE2E5E4';
  @Trace inverseSurface: string = '#FF2D3130';
  @Trace inverseOnSurface: string = '#FFEFF1F0';
  @Trace inversePrimary: string = '#FF4FDAD4';
  @Trace scrim: string = '#FF000000';
  @Trace surfaceBright: string = '#FFF8FAF9';
  @Trace surfaceDim: string = '#FFD8DBDA';
  @Trace isDark: boolean = false;
  @Trace primaryFixedDim: string = '#FF4FDAD4';
  @Trace primaryFixed: string = '#FF6FF7F1';
  @Trace onPrimaryFixed: string = '#FF00201F';
  // raw argb for alpha mixing
  @Trace onSurfaceArgb: number = 0xff191c1c;
  @Trace primaryArgb: number = 0xff006a67;

  // dynamic-theme getColorScheme (non-dynamic branch): HCT palettes, materialkolor DynamicScheme / Scheme* (spec
  // 2021) -> toColorScheme, withDynamicErrorColors, withExpressiveOnColors, withContrastingSurfaces, toAmoled,
  // toColorBlind, invertColors, outlineVariant = onSecondaryContainer 20 % over surfaceColorAtElevation(6),
  // background = surface
  apply(seed: number, dark: boolean, amoled: boolean, contrast: number = 0, invert: boolean = false,
    opts?: ThemeOptions): void {
    const o = opts ?? new ThemeOptions();
    const hct = Hct.fromInt(seed);
    let scheme: DynamicScheme;
    if (o.style === STYLE_TONAL_SPOT || o.style < 0 || o.style > STYLE_CONTENT) {
      const a1 = HctPalette.fromInt(seed);
      const a2 = o.secondary !== undefined ? HctPalette.fromInt(o.secondary) :
      HctPalette.fromHueAndChroma(hct.hue, clampDouble(14.0, 28.0, hct.chroma / 3.0));
      const a3 = o.tertiary !== undefined ? HctPalette.fromInt(o.tertiary) :
      HctPalette.fromHueAndChroma(sanitizeDegreesDouble(hct.hue + 60.0), clampDouble(20.0, 42.0, hct.chroma / 2.0));
      const n1 = o.surface !== undefined ? HctPalette.fromInt(o.surface) :
      HctPalette.fromHueAndChroma(hct.hue, Math.min(hct.chroma / 12.0, 4.0));
      const n2 = HctPalette.fromInt(n1.tone(90));
      const e = o.error !== undefined ? HctPalette.fromInt(o.error) : HctPalette.fromHueAndChroma(25.0, 84.0);
      scheme = new DynamicScheme(hct, VARIANT_TONAL_SPOT, dark, contrast, a1, a2, a3, n1, n2, e);
    } else {
      scheme = schemeFor(VARIANT_OF_STYLE[o.style], hct, dark, contrast);
    }
    const c = toSchemeColors(scheme);
    // withDynamicErrorColors
    const errorHue = o.error !== undefined ? Hct.fromInt(o.error).hue : dynamicErrorHue(Hct.fromInt(c.primary).hue);
    const ep = HctPalette.fromHueAndChroma(errorHue, dynamicErrorChroma(o.style));
    c.error = blendCam16Ucs(ep.tone(dark ? 70 : 30), c.primary, 0.15);
    c.onError = ep.tone(dark ? 22 : 84);
    c.errorContainer = blendCam16Ucs(ep.tone(dark ? 30 : 78), c.primaryContainer, 0.15);
    c.onErrorContainer = ep.tone(dark ? 84 : 22);
    // withExpressiveOnColors
    c.onPrimary = expressiveOnColor(c.primary, dark) ?? c.onPrimary;
    c.onSecondary = expressiveOnColor(c.secondary, dark) ?? c.onSecondary;
    c.onTertiary = expressiveOnColor(c.tertiary, dark) ?? c.onTertiary;
    // withContrastingSurfaces (light only)
    if (!dark) {
      const sh = Hct.fromInt(o.surface ?? c.surface);
      const sc = (tone: number, mul: number): number =>
      HctPalette.fromHueAndChroma(sh.hue, Math.min(sh.chroma * mul, 12.0)).tone(tone);
      c.surface = sc(97, 1.0);
      c.surfaceBright = sc(99, 1.0);
      c.surfaceDim = sc(82, 1.8);
      c.surfaceContainerLowest = sc(100, 1.0);
      c.surfaceContainerLow = sc(94, 1.2);
      c.surfaceContainer = sc(91, 1.4);
      c.surfaceContainerHigh = sc(88, 1.6);
      c.surfaceContainerHighest = sc(85, 1.8);
      c.surfaceVariant = sc(85, 1.8);
    }
    this.isDark = dark;
    this.fromSchemeColors(c);
    if (amoled && dark) {
      this.toAmoled();
    }
    if (o.colorBlind >= 0 && o.colorBlind < COLOR_BLIND_MATRICES.length) {
      this.toColorBlind(COLOR_BLIND_MATRICES[o.colorBlind]);
    }
    if (invert) {
      this.invertAll();
    }
    this.outlineVariant = mixColors(this.onSecondaryContainer, surfaceAtElevation(this, 6), 0.2);
    this.background = this.surface;
  }

  private fromSchemeColors(c: SchemeColors): void {
    const h = (v: number): string => argbToHex(v);
    this.primaryArgb = c.primary;
    this.primary = h(c.primary);
    this.onPrimary = h(c.onPrimary);
    this.primaryContainer = h(c.primaryContainer);
    this.onPrimaryContainer = h(c.onPrimaryContainer);
    this.inversePrimary = h(c.inversePrimary);
    this.secondary = h(c.secondary);
    this.onSecondary = h(c.onSecondary);
    this.secondaryContainer = h(c.secondaryContainer);
    this.onSecondaryContainer = h(c.onSecondaryContainer);
    this.tertiary = h(c.tertiary);
    this.onTertiary = h(c.onTertiary);
    this.tertiaryContainer = h(c.tertiaryContainer);
    this.onTertiaryContainer = h(c.onTertiaryContainer);
    this.error = h(c.error);
    this.onError = h(c.onError);
    this.errorContainer = h(c.errorContainer);
    this.onErrorContainer = h(c.onErrorContainer);
    this.background = h(c.background);
    this.onBackground = h(c.onBackground);
    this.surface = h(c.surface);
    this.onSurface = h(c.onSurface);
    this.onSurfaceArgb = c.onSurface;
    this.surfaceVariant = h(c.surfaceVariant);
    this.onSurfaceVariant = h(c.onSurfaceVariant);
    this.inverseSurface = h(c.inverseSurface);
    this.inverseOnSurface = h(c.inverseOnSurface);
    this.outline = h(c.outline);
    this.outlineVariant = h(c.outlineVariant);
    this.surfaceBright = h(c.surfaceBright);
    this.surfaceDim = h(c.surfaceDim);
    this.surfaceContainerLowest = h(c.surfaceContainerLowest);
    this.surfaceContainerLow = h(c.surfaceContainerLow);
    this.surfaceContainer = h(c.surfaceContainer);
    this.surfaceContainerHigh = h(c.surfaceContainerHigh);
    this.surfaceContainerHighest = h(c.surfaceContainerHighest);
    this.primaryFixed = h(c.primaryFixed);
    this.primaryFixedDim = h(c.primaryFixedDim);
    this.onPrimaryFixed = h(c.onPrimaryFixed);
  }

  // the former LCh approximation (kept for reference, unused)
  private applyLchApprox(seed: number, dark: boolean, amoled: boolean, contrast: number, invert: boolean,
    o: ThemeOptions): void {
    const lch = argbToLch(seed);
    const hue = lch.h;
    const c = lch.c;
    const pal = (argb: number): TonalPalette => {
      const l = argbToLch(argb);
      return new TonalPalette(l.h, l.c);
    };
    // getColorScheme TonalSpot: primary = TonalPalette.fromInt(primary), secondary chroma c/3 in 14..28,
    // tertiary hue + 60 with chroma c/2 in 20..42, neutral chroma min(c/12, 4)
    let p = new TonalPalette(hue, c);
    let s = new TonalPalette(hue, Math.max(14, Math.min(28, c / 3)));
    let t = new TonalPalette((hue + 60) % 360, Math.max(20, Math.min(42, c / 2)));
    let n = new TonalPalette(hue, Math.min(4, c / 12));
    let nv = new TonalPalette(hue, Math.min(4, c / 12));
    // PaletteStyle (materialkolor Scheme* hue/chroma rules)
    switch (o.style) {
      case STYLE_NEUTRAL:
        p = new TonalPalette(hue, 12);
        s = new TonalPalette(hue, 8);
        t = new TonalPalette(hue, 16);
        n = new TonalPalette(hue, 2);
        nv = new TonalPalette(hue, 2);
        break;
      case STYLE_VIBRANT:
        p = new TonalPalette(hue, 200);
        s = new TonalPalette(rotatedHue(hue, VIBRANT_HUES, VIBRANT_SEC), 24);
        t = new TonalPalette(rotatedHue(hue, VIBRANT_HUES, VIBRANT_TER), 32);
        n = new TonalPalette(hue, 10);
        nv = new TonalPalette(hue, 12);
        break;
      case STYLE_EXPRESSIVE:
        p = new TonalPalette((hue + 240) % 360, 40);
        s = new TonalPalette(rotatedHue(hue, EXPRESSIVE_HUES, EXPRESSIVE_SEC), 24);
        t = new TonalPalette(rotatedHue(hue, EXPRESSIVE_HUES, EXPRESSIVE_TER), 32);
        n = new TonalPalette((hue + 15) % 360, 8);
        nv = new TonalPalette((hue + 15) % 360, 12);
        break;
      case STYLE_RAINBOW:
        p = new TonalPalette(hue, 48);
        s = new TonalPalette(hue, 16);
        t = new TonalPalette((hue + 60) % 360, 24);
        n = new TonalPalette(hue, 0);
        nv = new TonalPalette(hue, 0);
        break;
      case STYLE_FRUIT_SALAD:
        p = new TonalPalette((hue + 310) % 360, 48);
        s = new TonalPalette((hue + 310) % 360, 36);
        t = new TonalPalette(hue, 36);
        n = new TonalPalette(hue, 10);
        nv = new TonalPalette(hue, 16);
        break;
      case STYLE_MONOCHROME:
        p = new TonalPalette(hue, 0);
        s = new TonalPalette(hue, 0);
        t = new TonalPalette(hue, 0);
        n = new TonalPalette(hue, 0);
        nv = new TonalPalette(hue, 0);
        break;
      case STYLE_FIDELITY:
      case STYLE_CONTENT:
        p = new TonalPalette(hue, c);
        s = new TonalPalette(hue, Math.max(c - 32, c * 0.5));
        t = new TonalPalette((hue + (o.style === STYLE_FIDELITY ? 180 : 60)) % 360, c);
        n = new TonalPalette(hue, c / 8);
        nv = new TonalPalette(hue, c / 8 + 4);
        break;
      default:
        // TonalSpot: a scheme's own secondary / tertiary / surface colours win
        if (o.secondary !== undefined) {
          s = pal(o.secondary);
        }
        if (o.tertiary !== undefined) {
          t = pal(o.tertiary);
        }
        if (o.surface !== undefined) {
          n = pal(o.surface);
          nv = new TonalPalette(n.hue, n.chroma);
        }
        break;
    }
    const e = new TonalPalette(25, 84);
    const pp = p;
    const tp = t;
    // contrastLevel -1..1: accent tones move away from the surface, containers too
    const k = Math.max(-1, Math.min(1, contrast));
    const acc = (tone: number): number => dark ? Math.min(100, tone + 10 * k) : Math.max(0, tone - 10 * k);
    const con = (tone: number): number => dark ? Math.max(0, tone - 10 * k) : Math.min(100, tone + 5 * k);
    this.isDark = dark;
    this.primaryFixedDim = argbToHex(pp.tone(80));
    this.primaryFixed = argbToHex(pp.tone(90));
    this.onPrimaryFixed = argbToHex(pp.tone(10));
    if (!dark) {
      this.primaryArgb = pp.tone(acc(40));
      this.primary = argbToHex(pp.tone(acc(40)));
      this.onPrimary = argbToHex(pp.tone(100));
      this.primaryContainer = argbToHex(pp.tone(con(90)));
      this.onPrimaryContainer = argbToHex(pp.tone(acc(10)));
      this.inversePrimary = argbToHex(pp.tone(80));
      this.secondary = argbToHex(s.tone(acc(40)));
      this.onSecondary = argbToHex(s.tone(100));
      this.secondaryContainer = argbToHex(s.tone(con(90)));
      this.onSecondaryContainer = argbToHex(s.tone(acc(10)));
      this.tertiary = argbToHex(tp.tone(acc(40)));
      this.onTertiary = argbToHex(tp.tone(100));
      this.tertiaryContainer = argbToHex(tp.tone(con(90)));
      this.onTertiaryContainer = argbToHex(tp.tone(acc(10)));
      this.error = argbToHex(e.tone(40));
      this.onError = argbToHex(e.tone(100));
      this.errorContainer = argbToHex(e.tone(90));
      this.onErrorContainer = argbToHex(e.tone(10));
      this.onBackground = argbToHex(n.tone(10));
      this.onSurface = argbToHex(n.tone(acc(10)));
      this.onSurfaceArgb = n.tone(acc(10));
      this.onSurfaceVariant = argbToHex(nv.tone(acc(30)));
      this.outline = argbToHex(nv.tone(acc(50)));
      this.outlineVariant = argbToHex(nv.tone(80));
      // withContrastingSurfaces: light surfaces from the surface seed, chroma x multiplier (max 12)
      const sc = Math.max(0, n.chroma);
      const sf = (tone: number, mul: number): string =>
        argbToHex(new TonalPalette(n.hue, Math.min(12, sc * mul)).tone(tone));
      this.surface = sf(97, 1);
      this.background = this.surface;
      this.surfaceContainerLowest = sf(100, 1);
      this.surfaceContainerLow = sf(94, 1.2);
      this.surfaceContainer = sf(91, 1.4);
      this.surfaceContainerHigh = sf(88, 1.6);
      this.surfaceContainerHighest = sf(85, 1.8);
      this.surfaceVariant = sf(85, 1.8);
      this.inverseSurface = argbToHex(n.tone(20));
      this.inverseOnSurface = argbToHex(n.tone(95));
      this.surfaceBright = sf(98, 1);
      this.surfaceDim = sf(87, 1);
    } else {
      this.primaryArgb = pp.tone(acc(80));
      this.primary = argbToHex(pp.tone(acc(80)));
      this.onPrimary = argbToHex(pp.tone(20));
      this.primaryContainer = argbToHex(pp.tone(con(30)));
      this.onPrimaryContainer = argbToHex(pp.tone(acc(90)));
      this.inversePrimary = argbToHex(pp.tone(40));
      this.secondary = argbToHex(s.tone(acc(80)));
      this.onSecondary = argbToHex(s.tone(20));
      this.secondaryContainer = argbToHex(s.tone(con(30)));
      this.onSecondaryContainer = argbToHex(s.tone(acc(90)));
      this.tertiary = argbToHex(tp.tone(acc(80)));
      this.onTertiary = argbToHex(tp.tone(20));
      this.tertiaryContainer = argbToHex(tp.tone(con(30)));
      this.onTertiaryContainer = argbToHex(tp.tone(acc(90)));
      this.error = argbToHex(e.tone(80));
      this.onError = argbToHex(e.tone(20));
      this.errorContainer = argbToHex(e.tone(30));
      this.onErrorContainer = argbToHex(e.tone(90));
      const bg = amoled ? 0xff000000 : n.tone(6);
      this.background = argbToHex(bg);
      this.onBackground = argbToHex(n.tone(90));
      this.surface = argbToHex(bg);
      this.onSurface = argbToHex(n.tone(90));
      this.onSurfaceArgb = n.tone(90);
      this.surfaceVariant = argbToHex(nv.tone(30));
      this.onSurfaceVariant = argbToHex(nv.tone(80));
      this.outline = argbToHex(nv.tone(60));
      this.outlineVariant = argbToHex(nv.tone(30));
      this.surfaceContainerLowest = argbToHex(amoled ? 0xff000000 : n.tone(4));
      this.surfaceContainerLow = argbToHex(n.tone(10));
      this.surfaceContainer = argbToHex(n.tone(12));
      this.surfaceContainerHigh = argbToHex(n.tone(17));
      this.surfaceContainerHighest = argbToHex(n.tone(22));
      this.inverseSurface = argbToHex(n.tone(90));
      this.inverseOnSurface = argbToHex(n.tone(20));
      this.surfaceBright = argbToHex(n.tone(24));
      this.surfaceDim = argbToHex(n.tone(6));
    }
    if (amoled && dark) {
      this.toAmoled();
    }
    if (invert) {
      this.invertAll();
    }
    if (o.colorBlind >= 0 && o.colorBlind < COLOR_BLIND_MATRICES.length) {
      this.toColorBlind(COLOR_BLIND_MATRICES[o.colorBlind]);
    }
  }

  // ColorScheme.toColorBlind: every role colour through the vision-type matrix
  private toColorBlind(m: number[]): void {
    const t = (h: string): string => colorBlindHex(h, m);
    this.primary = t(this.primary);
    this.primaryArgb = Number.parseInt(this.primary.replace('#', ''), 16) >>> 0;
    this.onPrimary = t(this.onPrimary);
    this.primaryContainer = t(this.primaryContainer);
    this.onPrimaryContainer = t(this.onPrimaryContainer);
    this.inversePrimary = t(this.inversePrimary);
    this.secondary = t(this.secondary);
    this.onSecondary = t(this.onSecondary);
    this.secondaryContainer = t(this.secondaryContainer);
    this.onSecondaryContainer = t(this.onSecondaryContainer);
    this.tertiary = t(this.tertiary);
    this.onTertiary = t(this.onTertiary);
    this.tertiaryContainer = t(this.tertiaryContainer);
    this.onTertiaryContainer = t(this.onTertiaryContainer);
    this.background = t(this.background);
    this.onBackground = t(this.onBackground);
    this.surface = t(this.surface);
    this.onSurface = t(this.onSurface);
    this.onSurfaceArgb = Number.parseInt(this.onSurface.replace('#', ''), 16) >>> 0;
    this.surfaceVariant = t(this.surfaceVariant);
    this.onSurfaceVariant = t(this.onSurfaceVariant);
    this.inverseSurface = t(this.inverseSurface);
    this.inverseOnSurface = t(this.inverseOnSurface);
    this.error = t(this.error);
    this.onError = t(this.onError);
    this.errorContainer = t(this.errorContainer);
    this.onErrorContainer = t(this.onErrorContainer);
    this.outline = t(this.outline);
    this.outlineVariant = t(this.outlineVariant);
    this.surfaceContainerLowest = t(this.surfaceContainerLowest);
    this.surfaceContainerLow = t(this.surfaceContainerLow);
    this.surfaceContainer = t(this.surfaceContainer);
    this.surfaceContainerHigh = t(this.surfaceContainerHigh);
    this.surfaceContainerHighest = t(this.surfaceContainerHighest);
    this.primaryFixed = t(this.primaryFixed);
    this.primaryFixedDim = t(this.primaryFixedDim);
    this.onPrimaryFixed = t(this.onPrimaryFixed);
  }

  // ColorScheme.toAmoled: colours blended towards black, surface and background pure black
  private toAmoled(): void {
    const d = (h: string, f: number): string => blendArgb(h, '#FF000000', f);
    this.primary = d(this.primary, 0.3);
    this.primaryArgb = Number.parseInt(this.primary.replace('#', ''), 16) >>> 0;
    this.onPrimary = d(this.onPrimary, 0.1);
    this.primaryContainer = d(this.primaryContainer, 0.3);
    this.onPrimaryContainer = d(this.onPrimaryContainer, 0.1);
    this.inversePrimary = d(this.inversePrimary, 0.3);
    this.secondary = d(this.secondary, 0.3);
    this.onSecondary = d(this.onSecondary, 0.1);
    this.secondaryContainer = d(this.secondaryContainer, 0.3);
    this.onSecondaryContainer = d(this.onSecondaryContainer, 0.1);
    this.tertiary = d(this.tertiary, 0.3);
    this.onTertiary = d(this.onTertiary, 0.1);
    this.tertiaryContainer = d(this.tertiaryContainer, 0.3);
    this.onTertiaryContainer = d(this.onTertiaryContainer, 0.1);
    this.background = '#FF000000';
    this.onBackground = d(this.onBackground, 0.1);
    this.surface = '#FF000000';
    this.onSurface = d(this.onSurface, 0.1);
    this.onSurfaceArgb = Number.parseInt(this.onSurface.replace('#', ''), 16) >>> 0;
    this.surfaceVariant = d(this.surfaceVariant, 0.1);
    this.onSurfaceVariant = d(this.onSurfaceVariant, 0.1);
    this.inverseSurface = d(this.inverseSurface, 0.5);
    this.inverseOnSurface = d(this.inverseOnSurface, 0.1);
    this.error = d(this.error, 0.3);
    this.onError = d(this.onError, 0.1);
    this.errorContainer = d(this.errorContainer, 0.3);
    this.onErrorContainer = d(this.onErrorContainer, 0.1);
    this.outline = d(this.outline, 0.2);
    this.outlineVariant = d(this.outlineVariant, 0.2);
    this.surfaceContainer = d(this.surfaceContainer, 0.5);
    this.surfaceContainerHigh = d(this.surfaceContainerHigh, 0.5);
    this.surfaceContainerHighest = d(this.surfaceContainerHighest, 0.5);
    this.surfaceContainerLow = d(this.surfaceContainerLow, 0.5);
    this.surfaceContainerLowest = d(this.surfaceContainerLowest, 0.5);
    this.primaryFixed = d(this.primaryFixed, 0.3);
    this.primaryFixedDim = d(this.primaryFixedDim, 0.3);
    this.onPrimaryFixed = d(this.onPrimaryFixed, 0.1);
  }

  // ColorScheme.invertColors: every role colour XOR 0x00FFFFFF
  private invertAll(): void {
    const inv = (h: string): string => {
      const v = Number.parseInt(h.replace('#', ''), 16);
      return argbToHex(((v ^ 0x00FFFFFF) >>> 0));
    };
    this.primary = inv(this.primary);
    this.primaryArgb = (this.primaryArgb ^ 0x00FFFFFF) >>> 0;
    this.onPrimary = inv(this.onPrimary);
    this.primaryContainer = inv(this.primaryContainer);
    this.onPrimaryContainer = inv(this.onPrimaryContainer);
    this.inversePrimary = inv(this.inversePrimary);
    this.secondary = inv(this.secondary);
    this.onSecondary = inv(this.onSecondary);
    this.secondaryContainer = inv(this.secondaryContainer);
    this.onSecondaryContainer = inv(this.onSecondaryContainer);
    this.tertiary = inv(this.tertiary);
    this.onTertiary = inv(this.onTertiary);
    this.tertiaryContainer = inv(this.tertiaryContainer);
    this.onTertiaryContainer = inv(this.onTertiaryContainer);
    this.background = inv(this.background);
    this.onBackground = inv(this.onBackground);
    this.surface = inv(this.surface);
    this.onSurface = inv(this.onSurface);
    this.onSurfaceArgb = (this.onSurfaceArgb ^ 0x00FFFFFF) >>> 0;
    this.surfaceVariant = inv(this.surfaceVariant);
    this.onSurfaceVariant = inv(this.onSurfaceVariant);
    this.inverseSurface = inv(this.inverseSurface);
    this.inverseOnSurface = inv(this.inverseOnSurface);
    this.error = inv(this.error);
    this.onError = inv(this.onError);
    this.errorContainer = inv(this.errorContainer);
    this.onErrorContainer = inv(this.onErrorContainer);
    this.outline = inv(this.outline);
    this.outlineVariant = inv(this.outlineVariant);
    this.surfaceContainerLowest = inv(this.surfaceContainerLowest);
    this.surfaceContainerLow = inv(this.surfaceContainerLow);
    this.surfaceContainer = inv(this.surfaceContainer);
    this.surfaceContainerHigh = inv(this.surfaceContainerHigh);
    this.surfaceContainerHighest = inv(this.surfaceContainerHighest);
    this.surfaceBright = inv(this.surfaceBright);
    this.surfaceDim = inv(this.surfaceDim);
  }
}

// dynamic-theme Color.calculate*Color (tones of palettes derived from a primary colour)
export function calculateSecondaryColor(argb: number): number {
  const h = Hct.fromInt(argb);
  return HctPalette.fromHueAndChroma(h.hue, clampDouble(14.0, 28.0, h.chroma / 3.0)).tone(80);
}

export function calculateTertiaryColor(argb: number): number {
  const h = Hct.fromInt(argb);
  return HctPalette.fromHueAndChroma(sanitizeDegreesDouble(h.hue + 60.0), clampDouble(20.0, 42.0, h.chroma / 2.0))
    .tone(80);
}

export function calculateSurfaceColor(argb: number): number {
  const h = Hct.fromInt(argb);
  return HctPalette.fromHueAndChroma(h.hue, Math.min(h.chroma / 12.0, 4.0)).tone(90);
}

export function calculateErrorColor(argb: number, style: number = 0): number {
  const h = Hct.fromInt(argb);
  return HctPalette.fromHueAndChroma(dynamicErrorHue(h.hue), dynamicErrorChroma(style)).tone(82);
}

// a scheme's surfaceVariant for a seed (ColorTuplePreview container), light or dark
export function surfaceVariantFor(argb: number, dark: boolean): string {
  const h = Hct.fromInt(argb);
  const chroma = Math.min(h.chroma / 12.0, 4.0);
  if (dark) {
    return argbToHex(HctPalette.fromHueAndChroma(h.hue, chroma).tone(30));
  }
  return argbToHex(HctPalette.fromHueAndChroma(h.hue, Math.min(chroma * 1.8, 12.0)).tone(85));
}

// PaletteStyle ordinals (stored as themeStyle)
export const STYLE_TONAL_SPOT = 0;
export const STYLE_NEUTRAL = 1;
export const STYLE_VIBRANT = 2;
export const STYLE_EXPRESSIVE = 3;
export const STYLE_RAINBOW = 4;
export const STYLE_FRUIT_SALAD = 5;
export const STYLE_MONOCHROME = 6;
export const STYLE_FIDELITY = 7;
export const STYLE_CONTENT = 8;

export class ThemeOptions {
  style: number = STYLE_TONAL_SPOT;
  secondary?: number;
  tertiary?: number;
  surface?: number;
  error?: number;
  // COLOR_BLIND_TYPE: ColorBlindType ordinal, -1 = none
  colorBlind: number = -1;
}

// ColorBlindUtils.kt matrices (ColorBlindType order: Protanomaly, Deuteranomaly, Tritanomaly, Protanopia,
// Deuteranopia, Tritanopia, Achromatomaly, Achromatopsia)
const COLOR_BLIND_MATRICES: number[][] = [
  [0.817, 0.183, 0.0, 0.333, 0.667, 0.0, 0.0, 0.125, 0.875],
  [0.8, 0.2, 0.0, 0.258, 0.742, 0.0, 0.0, 0.142, 0.858],
  [0.967, 0.033, 0.0, 0.0, 0.733, 0.267, 0.0, 0.183, 0.817],
  [0.567, 0.433, 0.0, 0.558, 0.442, 0.0, 0.0, 0.242, 0.758],
  [0.625, 0.375, 0.0, 0.7, 0.3, 0.0, 0.0, 0.3, 0.7],
  [0.95, 0.05, 0.0, 0.0, 0.433, 0.567, 0.0, 0.475, 0.525],
  [0.618, 0.320, 0.062, 0.163, 0.775, 0.062, 0.163, 0.320, 0.516],
  [0.299, 0.587, 0.114, 0.299, 0.587, 0.114, 0.299, 0.587, 0.114],
];

function colorBlindHex(h: string, m: number[]): string {
  const v = Number.parseInt(h.replace('#', ''), 16) >>> 0;
  const a = (v >>> 24) & 0xff;
  const r = ((v >> 16) & 0xff) / 255;
  const g = ((v >> 8) & 0xff) / 255;
  const b = (v & 0xff) / 255;
  const c = (x: number): number => Math.round(Math.min(1, Math.max(0, x)) * 255);
  const nr = c(m[0] * r + m[1] * g + m[2] * b);
  const ng = c(m[3] * r + m[4] * g + m[5] * b);
  const nb = c(m[6] * r + m[7] * g + m[8] * b);
  return argbToHex((((a << 24) | (nr << 16) | (ng << 8) | nb) >>> 0));
}

const VIBRANT_HUES: number[] = [0, 41, 61, 101, 131, 181, 251, 301, 360];
const VIBRANT_SEC: number[] = [18, 15, 10, 12, 15, 18, 15, 12, 12];
const VIBRANT_TER: number[] = [35, 30, 20, 25, 30, 35, 30, 25, 25];
const EXPRESSIVE_HUES: number[] = [0, 21, 51, 121, 151, 191, 271, 321, 360];
const EXPRESSIVE_SEC: number[] = [45, 95, 45, 20, 45, 90, 45, 45, 45];
const EXPRESSIVE_TER: number[] = [120, 120, 20, 45, 20, 15, 20, 120, 120];

// DynamicScheme.getRotatedHue
function rotatedHue(h: number, hues: number[], rotations: number[]): number {
  for (let i = 0; i < hues.length - 1; i++) {
    if (h >= hues[i] && h < hues[i + 1]) {
      return ((h + rotations[i]) % 360 + 360) % 360;
    }
  }
  return h;
}
