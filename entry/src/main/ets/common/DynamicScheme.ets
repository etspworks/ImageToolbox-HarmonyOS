// Port of material-color-utilities DynamicScheme + MaterialDynamicColors (ColorSpec 2021, the default spec of
// materialkolor's Scheme* classes), DynamicColor tone solving (contrast curves, tone delta pairs),
// the scheme variants, TemperatureCache and DislikeAnalyzer.
import {
  clampDouble, contrastDarker, contrastLighter, darkerUnsafe, differenceDegrees, Hct, labFromArgb, lerp,
  lighterUnsafe, ratioOfTones, sanitizeDegreesDouble, sanitizeDegreesInt, TonalPalette
} from './Hct';

export const VARIANT_MONOCHROME = 0;
export const VARIANT_NEUTRAL = 1;
export const VARIANT_TONAL_SPOT = 2;
export const VARIANT_VIBRANT = 3;
export const VARIANT_EXPRESSIVE = 4;
export const VARIANT_FIDELITY = 5;
export const VARIANT_CONTENT = 6;
export const VARIANT_RAINBOW = 7;
export const VARIANT_FRUIT_SALAD = 8;

export class DynamicScheme {
  sourceColorHct: Hct;
  variant: number;
  isDark: boolean;
  contrastLevel: number;
  primaryPalette: TonalPalette;
  secondaryPalette: TonalPalette;
  tertiaryPalette: TonalPalette;
  neutralPalette: TonalPalette;
  neutralVariantPalette: TonalPalette;
  errorPalette: TonalPalette;

  constructor(source: Hct, variant: number, isDark: boolean, contrastLevel: number, p: TonalPalette,
    s: TonalPalette, t: TonalPalette, n: TonalPalette, nv: TonalPalette, e?: TonalPalette) {
    this.sourceColorHct = source;
    this.variant = variant;
    this.isDark = isDark;
    this.contrastLevel = contrastLevel;
    this.primaryPalette = p;
    this.secondaryPalette = s;
    this.tertiaryPalette = t;
    this.neutralPalette = n;
    this.neutralVariantPalette = nv;
    this.errorPalette = e ?? TonalPalette.fromHueAndChroma(25.0, 84.0);
  }
}

// DynamicScheme.getRotatedHue
export function getRotatedHue(sourceHue: number, hues: number[], rotations: number[]): number {
  if (rotations.length === 1) {
    return sanitizeDegreesDouble(sourceHue + rotations[0]);
  }
  for (let i = 0; i <= hues.length - 2; i++) {
    const thisHue = hues[i];
    const nextHue = hues[i + 1];
    if (thisHue < sourceHue && sourceHue < nextHue) {
      return sanitizeDegreesDouble(sourceHue + rotations[i]);
    }
  }
  return sourceHue;
}

// ------------------------------------------------------------------------------------------------ DislikeAnalyzer
export function isDisliked(hct: Hct): boolean {
  const huePasses = Math.round(hct.hue) >= 90.0 && Math.round(hct.hue) <= 111.0;
  const chromaPasses = Math.round(hct.chroma) > 16.0;
  const tonePasses = Math.round(hct.tone) < 65.0;
  return huePasses && chromaPasses && tonePasses;
}

export function fixIfDisliked(hct: Hct): Hct {
  return isDisliked(hct) ? Hct.from(hct.hue, hct.chroma, 70.0) : hct;
}

// ------------------------------------------------------------------------------------------------ TemperatureCache
class TemperatureCache {
  input: Hct;
  private byHue: Hct[] = [];
  private byTemp: Hct[] = [];
  private temps: Map<number, number> = new Map<number, number>();

  constructor(input: Hct) {
    this.input = input;
  }

  static rawTemperature(color: Hct): number {
    const lab = labFromArgb(color.toInt());
    const hue = sanitizeDegreesDouble(Math.atan2(lab[2], lab[1]) * 180 / Math.PI);
    const chroma = Math.hypot(lab[1], lab[2]);
    return -0.5 + 0.02 * Math.pow(chroma, 1.07) * Math.cos(sanitizeDegreesDouble(hue - 50.0) * Math.PI / 180);
  }

  temp(h: Hct): number {
    const k = h.toInt();
    const c = this.temps.get(k);
    if (c !== undefined) {
      return c;
    }
    const t = TemperatureCache.rawTemperature(h);
    this.temps.set(k, t);
    return t;
  }

  hctsByHue(): Hct[] {
    if (this.byHue.length > 0) {
      return this.byHue;
    }
    for (let hue = 0.0; hue <= 360.0; hue += 1.0) {
      this.byHue.push(Hct.from(hue, this.input.chroma, this.input.tone));
    }
    return this.byHue;
  }

  hctsByTemp(): Hct[] {
    if (this.byTemp.length > 0) {
      return this.byTemp;
    }
    const list = this.hctsByHue().slice();
    list.push(this.input);
    list.sort((a: Hct, b: Hct) => this.temp(a) - this.temp(b));
    this.byTemp = list;
    return list;
  }

  coldest(): Hct {
    return this.hctsByTemp()[0];
  }

  warmest(): Hct {
    const l = this.hctsByTemp();
    return l[l.length - 1];
  }

  relativeTemperature(hct: Hct): number {
    const range = this.temp(this.warmest()) - this.temp(this.coldest());
    const diff = this.temp(hct) - this.temp(this.coldest());
    if (range === 0.0) {
      return 0.5;
    }
    return diff / range;
  }

  static isBetween(angle: number, a: number, b: number): boolean {
    if (a < b) {
      return a <= angle && angle <= b;
    }
    return a <= angle || angle <= b;
  }

  complement(): Hct {
    const coldestHue = this.coldest().hue;
    const coldestTemp = this.temp(this.coldest());
    const warmestHue = this.warmest().hue;
    const warmestTemp = this.temp(this.warmest());
    const range = warmestTemp - coldestTemp;
    const startIsColdestToWarmest = TemperatureCache.isBetween(this.input.hue, coldestHue, warmestHue);
    const startHue = startIsColdestToWarmest ? warmestHue : coldestHue;
    const endHue = startIsColdestToWarmest ? coldestHue : warmestHue;
    const direction = 1.0;
    let smallestError = 1000.0;
    let answer = this.hctsByHue()[Math.round(this.input.hue)];
    const complementRelativeTemp = 1.0 - this.relativeTemperature(this.input);
    for (let hueAddend = 0.0; hueAddend <= 360.0; hueAddend += 1.0) {
      const hue = sanitizeDegreesDouble(startHue + direction * hueAddend);
      if (!TemperatureCache.isBetween(hue, startHue, endHue)) {
        continue;
      }
      const possible = this.hctsByHue()[Math.round(hue)];
      const relativeTemp = (this.temp(possible) - coldestTemp) / range;
      const error = Math.abs(complementRelativeTemp - relativeTemp);
      if (error < smallestError) {
        smallestError = error;
        answer = possible;
      }
    }
    return answer;
  }

  analogous(count: number, divisions: number): Hct[] {
    const startHue = Math.round(this.input.hue);
    const startHct = this.hctsByHue()[startHue];
    let lastTemp = this.relativeTemperature(startHct);
    const allColors: Hct[] = [startHct];
    let absoluteTotalTempDelta = 0.0;
    for (let i = 0; i < 360; i++) {
      const hue = sanitizeDegreesInt(startHue + i);
      const hct = this.hctsByHue()[hue];
      const temp = this.relativeTemperature(hct);
      absoluteTotalTempDelta += Math.abs(temp - lastTemp);
      lastTemp = temp;
    }
    let hueAddend = 1;
    const tempStep = absoluteTotalTempDelta / divisions;
    let totalTempDelta = 0.0;
    lastTemp = this.relativeTemperature(startHct);
    while (allColors.length < divisions) {
      const hue = sanitizeDegreesInt(startHue + hueAddend);
      const hct = this.hctsByHue()[hue];
      const temp = this.relativeTemperature(hct);
      totalTempDelta += Math.abs(temp - lastTemp);
      let desired = allColors.length * tempStep;
      let indexSatisfied = totalTempDelta >= desired;
      let indexAddend = 1;
      while (indexSatisfied && allColors.length < divisions) {
        allColors.push(hct);
        desired = (allColors.length + indexAddend) * tempStep;
        indexSatisfied = totalTempDelta >= desired;
        indexAddend++;
      }
      lastTemp = temp;
      hueAddend++;
      if (hueAddend > 360) {
        while (allColors.length < divisions) {
          allColors.push(hct);
        }
        break;
      }
    }
    const answers: Hct[] = [this.input];
    const ccwCount = Math.floor((count - 1) / 2.0);
    for (let i = 1; i < (ccwCount + 1); i++) {
      let index = 0 - i;
      while (index < 0) {
        index = allColors.length + index;
      }
      if (index >= allColors.length) {
        index = index % allColors.length;
      }
      answers.unshift(allColors[index]);
    }
    const cwCount = count - ccwCount - 1;
    for (let i = 1; i < (cwCount + 1); i++) {
      let index = i;
      while (index < 0) {
        index = allColors.length + index;
      }
      if (index >= allColors.length) {
        index = index % allColors.length;
      }
      answers.push(allColors[index]);
    }
    return answers;
  }
}

// ------------------------------------------------------------------------------------------------ Scheme variants
const VIBRANT_HUES: number[] = [0, 41, 61, 101, 131, 181, 251, 301, 360];
const VIBRANT_SEC: number[] = [18, 15, 10, 12, 15, 18, 15, 12, 12];
const VIBRANT_TER: number[] = [35, 30, 20, 25, 30, 35, 30, 25, 25];
const EXPRESSIVE_HUES: number[] = [0, 21, 51, 121, 151, 191, 271, 321, 360];
const EXPRESSIVE_SEC: number[] = [45, 95, 45, 20, 45, 90, 45, 45, 45];
const EXPRESSIVE_TER: number[] = [120, 120, 20, 45, 20, 15, 20, 120, 120];

export function schemeFor(variant: number, source: Hct, isDark: boolean, contrast: number): DynamicScheme {
  const h = source.hue;
  const c = source.chroma;
  const pal = (hue: number, chroma: number): TonalPalette => TonalPalette.fromHueAndChroma(hue, chroma);
  switch (variant) {
    case VARIANT_NEUTRAL:
      return new DynamicScheme(source, variant, isDark, contrast, pal(h, 12), pal(h, 8), pal(h, 16), pal(h, 2),
        pal(h, 2));
    case VARIANT_VIBRANT:
      return new DynamicScheme(source, variant, isDark, contrast, pal(h, 200),
        pal(getRotatedHue(h, VIBRANT_HUES, VIBRANT_SEC), 24), pal(getRotatedHue(h, VIBRANT_HUES, VIBRANT_TER), 32),
        pal(h, 10), pal(h, 12));
    case VARIANT_EXPRESSIVE:
      return new DynamicScheme(source, variant, isDark, contrast, pal(sanitizeDegreesDouble(h + 240.0), 40),
        pal(getRotatedHue(h, EXPRESSIVE_HUES, EXPRESSIVE_SEC), 24),
        pal(getRotatedHue(h, EXPRESSIVE_HUES, EXPRESSIVE_TER), 32),
        pal(sanitizeDegreesDouble(h + 15.0), 8), pal(sanitizeDegreesDouble(h + 15.0), 12));
    case VARIANT_RAINBOW:
      return new DynamicScheme(source, variant, isDark, contrast, pal(h, 48), pal(h, 16),
        pal(sanitizeDegreesDouble(h + 60.0), 24), pal(h, 0), pal(h, 0));
    case VARIANT_FRUIT_SALAD:
      return new DynamicScheme(source, variant, isDark, contrast, pal(sanitizeDegreesDouble(h - 50.0), 48),
        pal(sanitizeDegreesDouble(h - 50.0), 36), pal(h, 36), pal(h, 10), pal(h, 16));
    case VARIANT_MONOCHROME:
      return new DynamicScheme(source, variant, isDark, contrast, pal(h, 0), pal(h, 0), pal(h, 0), pal(h, 0),
        pal(h, 0));
    case VARIANT_FIDELITY:
      return new DynamicScheme(source, variant, isDark, contrast, pal(h, c), pal(h, Math.max(c - 32.0, c * 0.5)),
        TonalPalette.fromInt(fixIfDisliked(new TemperatureCache(source).complement()).toInt()),
        pal(h, c / 8.0), pal(h, c / 8.0 + 4.0));
    case VARIANT_CONTENT:
      return new DynamicScheme(source, variant, isDark, contrast, pal(h, c), pal(h, Math.max(c - 32.0, c * 0.5)),
        TonalPalette.fromInt(fixIfDisliked(new TemperatureCache(source).analogous(3, 6)[2]).toInt()),
        pal(h, c / 8.0), pal(h, c / 8.0 + 4.0));
    default:
      return new DynamicScheme(source, VARIANT_TONAL_SPOT, isDark, contrast, pal(h, 36), pal(h, 16),
        pal(sanitizeDegreesDouble(h + 60.0), 24), pal(h, 6), pal(h, 8));
  }
}

// ------------------------------------------------------------------------------------------------ DynamicColor
class ContrastCurve {
  low: number;
  normal: number;
  medium: number;
  high: number;

  constructor(low: number, normal: number, medium: number, high: number) {
    this.low = low;
    this.normal = normal;
    this.medium = medium;
    this.high = high;
  }

  get(contrastLevel: number): number {
    if (contrastLevel <= -1.0) {
      return this.low;
    } else if (contrastLevel < 0.0) {
      return lerp(this.low, this.normal, (contrastLevel - -1) / 1);
    } else if (contrastLevel < 0.5) {
      return lerp(this.normal, this.medium, (contrastLevel - 0) / 0.5);
    } else if (contrastLevel < 1.0) {
      return lerp(this.medium, this.high, (contrastLevel - 0.5) / 0.5);
    }
    return this.high;
  }
}

const POLARITY_NEARER = 0;
const POLARITY_LIGHTER = 1;
const POLARITY_DARKER = 2;

class ToneDeltaPair {
  roleA: DynamicColor;
  roleB: DynamicColor;
  delta: number;
  polarity: number;
  stayTogether: boolean;

  constructor(a: DynamicColor, b: DynamicColor, delta: number, polarity: number, stayTogether: boolean) {
    this.roleA = a;
    this.roleB = b;
    this.delta = delta;
    this.polarity = polarity;
    this.stayTogether = stayTogether;
  }
}

type PaletteFn = (s: DynamicScheme) => TonalPalette;
type ToneFn = (s: DynamicScheme) => number;
type ColorFn = (s: DynamicScheme) => DynamicColor | undefined;
type CurveFn = (s: DynamicScheme) => ContrastCurve | undefined;
type PairFn = (s: DynamicScheme) => ToneDeltaPair | undefined;

export function tonePrefersLightForeground(tone: number): boolean {
  return Math.round(tone) < 60.0;
}

export function foregroundTone(bgTone: number, ratio: number): number {
  const lighterTone = lighterUnsafe(bgTone, ratio);
  const darkerTone = darkerUnsafe(bgTone, ratio);
  const lighterRatio = ratioOfTones(lighterTone, bgTone);
  const darkerRatio = ratioOfTones(darkerTone, bgTone);
  if (tonePrefersLightForeground(bgTone)) {
    const negligible = Math.abs(lighterRatio - darkerRatio) < 0.1 && lighterRatio < ratio && darkerRatio < ratio;
    return lighterRatio >= ratio || lighterRatio >= darkerRatio || negligible ? lighterTone : darkerTone;
  }
  return darkerRatio >= ratio || darkerRatio >= lighterRatio ? darkerTone : lighterTone;
}

class DynamicColor {
  name: string;
  palette: PaletteFn;
  tone: ToneFn;
  isBackground: boolean;
  background: ColorFn;
  secondBackground: ColorFn;
  contrastCurve: CurveFn;
  toneDeltaPair: PairFn;

  constructor(name: string, palette: PaletteFn, tone: ToneFn, isBackground: boolean, background: ColorFn,
    secondBackground: ColorFn, contrastCurve: CurveFn, toneDeltaPair: PairFn) {
    this.name = name;
    this.palette = palette;
    this.tone = tone;
    this.isBackground = isBackground;
    this.background = background;
    this.secondBackground = secondBackground;
    this.contrastCurve = contrastCurve;
    this.toneDeltaPair = toneDeltaPair;
  }

  getArgb(s: DynamicScheme): number {
    return this.palette(s).getHct(this.getTone(s)).toInt();
  }

  getTone(scheme: DynamicScheme): number {
    const decreasingContrast = scheme.contrastLevel < 0;
    const pair = this.toneDeltaPair(scheme);
    if (pair !== undefined) {
      const roleA = pair.roleA;
      const roleB = pair.roleB;
      const delta = pair.delta;
      const polarity = pair.polarity;
      const stayTogether = pair.stayTogether;
      const bg = this.background(scheme)!;
      const bgTone = bg.getTone(scheme);
      const aIsNearer = polarity === POLARITY_NEARER || (polarity === POLARITY_LIGHTER && !scheme.isDark) ||
        (polarity === POLARITY_DARKER && scheme.isDark);
      const nearer = aIsNearer ? roleA : roleB;
      const farther = aIsNearer ? roleB : roleA;
      const amNearer = this.name === nearer.name;
      const expansionDir = scheme.isDark ? 1 : -1;
      const nContrast = nearer.contrastCurve(scheme)!.get(scheme.contrastLevel);
      const fContrast = farther.contrastCurve(scheme)!.get(scheme.contrastLevel);
      const nInitialTone = nearer.tone(scheme);
      let nTone = ratioOfTones(bgTone, nInitialTone) >= nContrast ? nInitialTone : foregroundTone(bgTone, nContrast);
      const fInitialTone = farther.tone(scheme);
      let fTone = ratioOfTones(bgTone, fInitialTone) >= fContrast ? fInitialTone : foregroundTone(bgTone, fContrast);
      if (decreasingContrast) {
        nTone = foregroundTone(bgTone, nContrast);
        fTone = foregroundTone(bgTone, fContrast);
      }
      if ((fTone - nTone) * expansionDir < delta) {
        fTone = clampDouble(0, 100, nTone + delta * expansionDir);
        if ((fTone - nTone) * expansionDir < delta) {
          nTone = clampDouble(0, 100, fTone - delta * expansionDir);
        }
      }
      if (50 <= nTone && nTone < 60) {
        if (expansionDir > 0) {
          nTone = 60;
          fTone = Math.max(fTone, nTone + delta * expansionDir);
        } else {
          nTone = 49;
          fTone = Math.min(fTone, nTone + delta * expansionDir);
        }
      } else if (50 <= fTone && fTone < 60) {
        if (stayTogether) {
          if (expansionDir > 0) {
            nTone = 60;
            fTone = Math.max(fTone, nTone + delta * expansionDir);
          } else {
            nTone = 49;
            fTone = Math.min(fTone, nTone + delta * expansionDir);
          }
        } else {
          fTone = expansionDir > 0 ? 60 : 49;
        }
      }
      return amNearer ? nTone : fTone;
    }
    let answer = this.tone(scheme);
    const bgColor = this.background(scheme);
    if (bgColor === undefined) {
      return answer;
    }
    const bgTone = bgColor.getTone(scheme);
    const desiredRatio = this.contrastCurve(scheme)!.get(scheme.contrastLevel);
    if (ratioOfTones(bgTone, answer) < desiredRatio) {
      answer = foregroundTone(bgTone, desiredRatio);
    }
    if (decreasingContrast) {
      answer = foregroundTone(bgTone, desiredRatio);
    }
    if (this.isBackground && 50 <= answer && answer < 60) {
      answer = ratioOfTones(49, bgTone) >= desiredRatio ? 49 : 60;
    }
    const second = this.secondBackground(scheme);
    if (second !== undefined) {
      const bgTone1 = bgColor.getTone(scheme);
      const bgTone2 = second.getTone(scheme);
      const upper = Math.max(bgTone1, bgTone2);
      const lower = Math.min(bgTone1, bgTone2);
      if (ratioOfTones(upper, answer) >= desiredRatio && ratioOfTones(lower, answer) >= desiredRatio) {
        return answer;
      }
      const lightOption = contrastLighter(upper, desiredRatio);
      const darkOption = contrastDarker(lower, desiredRatio);
      const availables: number[] = [];
      if (lightOption !== -1) {
        availables.push(lightOption);
      }
      if (darkOption !== -1) {
        availables.push(darkOption);
      }
      if (tonePrefersLightForeground(bgTone1) || tonePrefersLightForeground(bgTone2)) {
        return lightOption < 0 ? 100 : lightOption;
      }
      if (availables.length === 1) {
        return availables[0];
      }
      return darkOption < 0 ? 0 : darkOption;
    }
    return answer;
  }
}

// ------------------------------------------------------------------------------------------------ MaterialDynamicColors
function isFidelity(s: DynamicScheme): boolean {
  return s.variant === VARIANT_FIDELITY || s.variant === VARIANT_CONTENT;
}

function isMonochrome(s: DynamicScheme): boolean {
  return s.variant === VARIANT_MONOCHROME;
}

function findDesiredChromaByTone(hue: number, chroma: number, tone: number, byDecreasingTone: boolean): number {
  let answer = tone;
  let closest = Hct.from(hue, chroma, tone);
  if (closest.chroma < chroma) {
    let chromaPeak = closest.chroma;
    while (closest.chroma < chroma) {
      answer += byDecreasingTone ? -1.0 : 1.0;
      const potential = Hct.from(hue, chroma, answer);
      if (chromaPeak > potential.chroma) {
        break;
      }
      if (Math.abs(potential.chroma - chroma) < 0.4) {
        break;
      }
      const potentialDelta = Math.abs(potential.chroma - chroma);
      const currentDelta = Math.abs(closest.chroma - chroma);
      if (potentialDelta < currentDelta) {
        closest = potential;
      }
      chromaPeak = Math.max(chromaPeak, potential.chroma);
    }
  }
  return answer;
}

const NONE_COLOR: ColorFn = () => undefined;
const NONE_CURVE: CurveFn = () => undefined;
const NONE_PAIR: PairFn = () => undefined;
const P_PRIMARY: PaletteFn = (s: DynamicScheme) => s.primaryPalette;
const P_SECONDARY: PaletteFn = (s: DynamicScheme) => s.secondaryPalette;
const P_TERTIARY: PaletteFn = (s: DynamicScheme) => s.tertiaryPalette;
const P_NEUTRAL: PaletteFn = (s: DynamicScheme) => s.neutralPalette;
const P_NV: PaletteFn = (s: DynamicScheme) => s.neutralVariantPalette;
const P_ERROR: PaletteFn = (s: DynamicScheme) => s.errorPalette;

function curve(a: number, b: number, c: number, d: number): CurveFn {
  const cc = new ContrastCurve(a, b, c, d);
  return () => cc;
}

function bgSurface(name: string, dark: number, light: number): DynamicColor {
  return new DynamicColor(name, P_NEUTRAL, (s: DynamicScheme) => s.isDark ? dark : light, true, NONE_COLOR,
    NONE_COLOR, NONE_CURVE, NONE_PAIR);
}

function bgSurfaceCurve(name: string, dark: ContrastCurve | number, light: ContrastCurve | number): DynamicColor {
  const v = (x: ContrastCurve | number, s: DynamicScheme): number =>
    typeof x === 'number' ? x : (x as ContrastCurve).get(s.contrastLevel);
  return new DynamicColor(name, P_NEUTRAL, (s: DynamicScheme) => s.isDark ? v(dark, s) : v(light, s), true,
    NONE_COLOR, NONE_COLOR, NONE_CURVE, NONE_PAIR);
}

export class MaterialColors {
  background: DynamicColor = bgSurface('background', 6.0, 98.0);
  surface: DynamicColor = bgSurface('surface', 6.0, 98.0);
  surfaceDim: DynamicColor = bgSurfaceCurve('surface_dim', 6.0, new ContrastCurve(87.0, 87.0, 80.0, 75.0));
  surfaceBright: DynamicColor = bgSurfaceCurve('surface_bright', new ContrastCurve(24.0, 24.0, 29.0, 34.0), 98.0);
  surfaceContainerLowest: DynamicColor =
    bgSurfaceCurve('surface_container_lowest', new ContrastCurve(4.0, 4.0, 2.0, 0.0), 100.0);
  surfaceContainerLow: DynamicColor = bgSurfaceCurve('surface_container_low',
    new ContrastCurve(10.0, 10.0, 11.0, 12.0), new ContrastCurve(96.0, 96.0, 96.0, 95.0));
  surfaceContainer: DynamicColor = bgSurfaceCurve('surface_container',
    new ContrastCurve(12.0, 12.0, 16.0, 20.0), new ContrastCurve(94.0, 94.0, 92.0, 90.0));
  surfaceContainerHigh: DynamicColor = bgSurfaceCurve('surface_container_high',
    new ContrastCurve(17.0, 17.0, 21.0, 25.0), new ContrastCurve(92.0, 92.0, 88.0, 85.0));
  surfaceContainerHighest: DynamicColor = bgSurfaceCurve('surface_container_highest',
    new ContrastCurve(22.0, 22.0, 26.0, 30.0), new ContrastCurve(90.0, 90.0, 84.0, 80.0));
  highestSurface: ColorFn = (s: DynamicScheme) => s.isDark ? this.surfaceBright : this.surfaceDim;

  onBackground: DynamicColor = new DynamicColor('on_background', P_NEUTRAL,
    (s: DynamicScheme) => s.isDark ? 90.0 : 10.0, false, () => this.background, NONE_COLOR,
    curve(3.0, 3.0, 4.5, 7.0), NONE_PAIR);
  onSurface: DynamicColor = new DynamicColor('on_surface', P_NEUTRAL,
    (s: DynamicScheme) => s.isDark ? 90.0 : 10.0, false, this.highestSurface, NONE_COLOR,
    curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
  surfaceVariant: DynamicColor = new DynamicColor('surface_variant', P_NV,
    (s: DynamicScheme) => s.isDark ? 30.0 : 90.0, true, NONE_COLOR, NONE_COLOR, NONE_CURVE, NONE_PAIR);
  onSurfaceVariant: DynamicColor = new DynamicColor('on_surface_variant', P_NV,
    (s: DynamicScheme) => s.isDark ? 80.0 : 30.0, false, this.highestSurface, NONE_COLOR,
    curve(3.0, 4.5, 7.0, 11.0), NONE_PAIR);
  inverseSurface: DynamicColor = new DynamicColor('inverse_surface', P_NEUTRAL,
    (s: DynamicScheme) => s.isDark ? 90.0 : 20.0, false, NONE_COLOR, NONE_COLOR, NONE_CURVE, NONE_PAIR);
  inverseOnSurface: DynamicColor = new DynamicColor('inverse_on_surface', P_NEUTRAL,
    (s: DynamicScheme) => s.isDark ? 20.0 : 95.0, false, () => this.inverseSurface, NONE_COLOR,
    curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
  outline: DynamicColor = new DynamicColor('outline', P_NV,
    (s: DynamicScheme) => s.isDark ? 60.0 : 50.0, false, this.highestSurface, NONE_COLOR,
    curve(1.5, 3.0, 4.5, 7.0), NONE_PAIR);
  outlineVariant: DynamicColor = new DynamicColor('outline_variant', P_NV,
    (s: DynamicScheme) => s.isDark ? 30.0 : 80.0, false, this.highestSurface, NONE_COLOR,
    curve(1.0, 1.0, 3.0, 4.5), NONE_PAIR);

  // ---------------- primary
  primary: DynamicColor = new DynamicColor('primary', P_PRIMARY,
    (s: DynamicScheme) => isMonochrome(s) ? (s.isDark ? 100.0 : 0.0) : (s.isDark ? 80.0 : 40.0), true,
    this.highestSurface, NONE_COLOR, curve(3.0, 4.5, 7.0, 7.0),
    () => new ToneDeltaPair(this.primaryContainer, this.primary, 10.0, POLARITY_NEARER, false));
  onPrimary: DynamicColor = new DynamicColor('on_primary', P_PRIMARY,
    (s: DynamicScheme) => isMonochrome(s) ? (s.isDark ? 10.0 : 90.0) : (s.isDark ? 20.0 : 100.0), false,
    () => this.primary, NONE_COLOR, curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
  primaryContainer: DynamicColor = new DynamicColor('primary_container', P_PRIMARY,
    (s: DynamicScheme) => {
      if (isFidelity(s)) {
        return s.sourceColorHct.tone;
      }
      if (isMonochrome(s)) {
        return s.isDark ? 85.0 : 25.0;
      }
      return s.isDark ? 30.0 : 90.0;
    }, true, this.highestSurface, NONE_COLOR, curve(1.0, 1.0, 3.0, 4.5),
    () => new ToneDeltaPair(this.primaryContainer, this.primary, 10.0, POLARITY_NEARER, false));
  onPrimaryContainer: DynamicColor = new DynamicColor('on_primary_container', P_PRIMARY,
    (s: DynamicScheme) => {
      if (isFidelity(s)) {
        return foregroundTone(this.primaryContainer.tone(s), 4.5);
      }
      if (isMonochrome(s)) {
        return s.isDark ? 0.0 : 100.0;
      }
      return s.isDark ? 90.0 : 30.0;
    }, false, () => this.primaryContainer, NONE_COLOR, curve(3.0, 4.5, 7.0, 11.0), NONE_PAIR);
  inversePrimary: DynamicColor = new DynamicColor('inverse_primary', P_PRIMARY,
    (s: DynamicScheme) => s.isDark ? 40.0 : 80.0, false, () => this.inverseSurface, NONE_COLOR,
    curve(3.0, 4.5, 7.0, 7.0), NONE_PAIR);

  // ---------------- secondary
  secondary: DynamicColor = new DynamicColor('secondary', P_SECONDARY,
    (s: DynamicScheme) => s.isDark ? 80.0 : 40.0, true, this.highestSurface, NONE_COLOR, curve(3.0, 4.5, 7.0, 7.0),
    () => new ToneDeltaPair(this.secondaryContainer, this.secondary, 10.0, POLARITY_NEARER, false));
  onSecondary: DynamicColor = new DynamicColor('on_secondary', P_SECONDARY,
    (s: DynamicScheme) => isMonochrome(s) ? (s.isDark ? 10.0 : 100.0) : (s.isDark ? 20.0 : 100.0), false,
    () => this.secondary, NONE_COLOR, curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
  secondaryContainer: DynamicColor = new DynamicColor('secondary_container', P_SECONDARY,
    (s: DynamicScheme) => {
      const initialTone = s.isDark ? 30.0 : 90.0;
      if (isMonochrome(s)) {
        return s.isDark ? 30.0 : 85.0;
      }
      if (!isFidelity(s)) {
        return initialTone;
      }
      return findDesiredChromaByTone(s.secondaryPalette.hue, s.secondaryPalette.chroma, initialTone, !s.isDark);
    }, true, this.highestSurface, NONE_COLOR, curve(1.0, 1.0, 3.0, 4.5),
    () => new ToneDeltaPair(this.secondaryContainer, this.secondary, 10.0, POLARITY_NEARER, false));
  onSecondaryContainer: DynamicColor = new DynamicColor('on_secondary_container', P_SECONDARY,
    (s: DynamicScheme) => {
      if (isMonochrome(s)) {
        return s.isDark ? 90.0 : 10.0;
      }
      if (!isFidelity(s)) {
        return s.isDark ? 90.0 : 30.0;
      }
      return foregroundTone(this.secondaryContainer.tone(s), 4.5);
    }, false, () => this.secondaryContainer, NONE_COLOR, curve(3.0, 4.5, 7.0, 11.0), NONE_PAIR);

  // ---------------- tertiary
  tertiary: DynamicColor = new DynamicColor('tertiary', P_TERTIARY,
    (s: DynamicScheme) => isMonochrome(s) ? (s.isDark ? 90.0 : 25.0) : (s.isDark ? 80.0 : 40.0), true,
    this.highestSurface, NONE_COLOR, curve(3.0, 4.5, 7.0, 7.0),
    () => new ToneDeltaPair(this.tertiaryContainer, this.tertiary, 10.0, POLARITY_NEARER, false));
  onTertiary: DynamicColor = new DynamicColor('on_tertiary', P_TERTIARY,
    (s: DynamicScheme) => isMonochrome(s) ? (s.isDark ? 10.0 : 90.0) : (s.isDark ? 20.0 : 100.0), false,
    () => this.tertiary, NONE_COLOR, curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
  tertiaryContainer: DynamicColor = new DynamicColor('tertiary_container', P_TERTIARY,
    (s: DynamicScheme) => {
      if (isMonochrome(s)) {
        return s.isDark ? 60.0 : 49.0;
      }
      if (!isFidelity(s)) {
        return s.isDark ? 30.0 : 90.0;
      }
      return fixIfDisliked(s.tertiaryPalette.getHct(s.sourceColorHct.tone)).tone;
    }, true, this.highestSurface, NONE_COLOR, curve(1.0, 1.0, 3.0, 4.5),
    () => new ToneDeltaPair(this.tertiaryContainer, this.tertiary, 10.0, POLARITY_NEARER, false));
  onTertiaryContainer: DynamicColor = new DynamicColor('on_tertiary_container', P_TERTIARY,
    (s: DynamicScheme) => {
      if (isMonochrome(s)) {
        return s.isDark ? 0.0 : 100.0;
      }
      if (!isFidelity(s)) {
        return s.isDark ? 90.0 : 30.0;
      }
      return foregroundTone(this.tertiaryContainer.tone(s), 4.5);
    }, false, () => this.tertiaryContainer, NONE_COLOR, curve(3.0, 4.5, 7.0, 11.0), NONE_PAIR);

  // ---------------- error
  error: DynamicColor = new DynamicColor('error', P_ERROR,
    (s: DynamicScheme) => s.isDark ? 80.0 : 40.0, true, this.highestSurface, NONE_COLOR, curve(3.0, 4.5, 7.0, 7.0),
    () => new ToneDeltaPair(this.errorContainer, this.error, 10.0, POLARITY_NEARER, false));
  onError: DynamicColor = new DynamicColor('on_error', P_ERROR,
    (s: DynamicScheme) => s.isDark ? 20.0 : 100.0, false, () => this.error, NONE_COLOR,
    curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
  errorContainer: DynamicColor = new DynamicColor('error_container', P_ERROR,
    (s: DynamicScheme) => s.isDark ? 30.0 : 90.0, true, this.highestSurface, NONE_COLOR, curve(1.0, 1.0, 3.0, 4.5),
    () => new ToneDeltaPair(this.errorContainer, this.error, 10.0, POLARITY_NEARER, false));
  onErrorContainer: DynamicColor = new DynamicColor('on_error_container', P_ERROR,
    (s: DynamicScheme) => isMonochrome(s) ? (s.isDark ? 90.0 : 10.0) : (s.isDark ? 90.0 : 30.0), false,
    () => this.errorContainer, NONE_COLOR, curve(3.0, 4.5, 7.0, 11.0), NONE_PAIR);

  // ---------------- fixed
  primaryFixed: DynamicColor = new DynamicColor('primary_fixed', P_PRIMARY,
    (s: DynamicScheme) => isMonochrome(s) ? 40.0 : 90.0, true, this.highestSurface, NONE_COLOR,
    curve(1.0, 1.0, 3.0, 4.5),
    () => new ToneDeltaPair(this.primaryFixed, this.primaryFixedDim, 10.0, POLARITY_LIGHTER, true));
  primaryFixedDim: DynamicColor = new DynamicColor('primary_fixed_dim', P_PRIMARY,
    (s: DynamicScheme) => isMonochrome(s) ? 30.0 : 80.0, true, this.highestSurface, NONE_COLOR,
    curve(1.0, 1.0, 3.0, 4.5),
    () => new ToneDeltaPair(this.primaryFixed, this.primaryFixedDim, 10.0, POLARITY_LIGHTER, true));
  onPrimaryFixed: DynamicColor = new DynamicColor('on_primary_fixed', P_PRIMARY,
    (s: DynamicScheme) => isMonochrome(s) ? 100.0 : 10.0, false, () => this.primaryFixedDim,
    () => this.primaryFixed, curve(4.5, 7.0, 11.0, 21.0), NONE_PAIR);
}

export const MDC: MaterialColors = new MaterialColors();

// scheme.toColorScheme(): the role colours as argb
export class SchemeColors {
  primary: number = 0;
  onPrimary: number = 0;
  primaryContainer: number = 0;
  onPrimaryContainer: number = 0;
  inversePrimary: number = 0;
  secondary: number = 0;
  onSecondary: number = 0;
  secondaryContainer: number = 0;
  onSecondaryContainer: number = 0;
  tertiary: number = 0;
  onTertiary: number = 0;
  tertiaryContainer: number = 0;
  onTertiaryContainer: number = 0;
  error: number = 0;
  onError: number = 0;
  errorContainer: number = 0;
  onErrorContainer: number = 0;
  background: number = 0;
  onBackground: number = 0;
  surface: number = 0;
  onSurface: number = 0;
  surfaceVariant: number = 0;
  onSurfaceVariant: number = 0;
  inverseSurface: number = 0;
  inverseOnSurface: number = 0;
  outline: number = 0;
  outlineVariant: number = 0;
  surfaceBright: number = 0;
  surfaceDim: number = 0;
  surfaceContainerLowest: number = 0;
  surfaceContainerLow: number = 0;
  surfaceContainer: number = 0;
  surfaceContainerHigh: number = 0;
  surfaceContainerHighest: number = 0;
  primaryFixed: number = 0;
  primaryFixedDim: number = 0;
  onPrimaryFixed: number = 0;
}

export function toSchemeColors(s: DynamicScheme): SchemeColors {
  const m = MDC;
  const r = new SchemeColors();
  r.primary = m.primary.getArgb(s);
  r.onPrimary = m.onPrimary.getArgb(s);
  r.primaryContainer = m.primaryContainer.getArgb(s);
  r.onPrimaryContainer = m.onPrimaryContainer.getArgb(s);
  r.inversePrimary = m.inversePrimary.getArgb(s);
  r.secondary = m.secondary.getArgb(s);
  r.onSecondary = m.onSecondary.getArgb(s);
  r.secondaryContainer = m.secondaryContainer.getArgb(s);
  r.onSecondaryContainer = m.onSecondaryContainer.getArgb(s);
  r.tertiary = m.tertiary.getArgb(s);
  r.onTertiary = m.onTertiary.getArgb(s);
  r.tertiaryContainer = m.tertiaryContainer.getArgb(s);
  r.onTertiaryContainer = m.onTertiaryContainer.getArgb(s);
  r.error = m.error.getArgb(s);
  r.onError = m.onError.getArgb(s);
  r.errorContainer = m.errorContainer.getArgb(s);
  r.onErrorContainer = m.onErrorContainer.getArgb(s);
  r.background = m.background.getArgb(s);
  r.onBackground = m.onBackground.getArgb(s);
  r.surface = m.surface.getArgb(s);
  r.onSurface = m.onSurface.getArgb(s);
  r.surfaceVariant = m.surfaceVariant.getArgb(s);
  r.onSurfaceVariant = m.onSurfaceVariant.getArgb(s);
  r.inverseSurface = m.inverseSurface.getArgb(s);
  r.inverseOnSurface = m.inverseOnSurface.getArgb(s);
  r.outline = m.outline.getArgb(s);
  r.outlineVariant = m.outlineVariant.getArgb(s);
  r.surfaceBright = m.surfaceBright.getArgb(s);
  r.surfaceDim = m.surfaceDim.getArgb(s);
  r.surfaceContainerLowest = m.surfaceContainerLowest.getArgb(s);
  r.surfaceContainerLow = m.surfaceContainerLow.getArgb(s);
  r.surfaceContainer = m.surfaceContainer.getArgb(s);
  r.surfaceContainerHigh = m.surfaceContainerHigh.getArgb(s);
  r.surfaceContainerHighest = m.surfaceContainerHighest.getArgb(s);
  r.primaryFixed = m.primaryFixed.getArgb(s);
  r.primaryFixedDim = m.primaryFixedDim.getArgb(s);
  r.onPrimaryFixed = m.onPrimaryFixed.getArgb(s);
  return r;
}

// keeps differenceDegrees referenced for future harmonize use
export function hueDistance(a: number, b: number): number {
  return differenceDegrees(a, b);
}
