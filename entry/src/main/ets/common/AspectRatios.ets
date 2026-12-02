// DomainAspectRatio + settingsState.aspectRatios: the default list with the saved custom ratios
// (CUSTOM_ASPECT_RATIOS = "w:h*w:h", newest first) inserted after Free, Original and Custom.
import { appSettings } from './Settings';

export const AR_FREE = 0;
export const AR_ORIGINAL = 1;
export const AR_CUSTOM = 2;
export const AR_NUMERIC = 3;
export const AR_SAVED = 4;
export const K_CUSTOM_ASPECT_RATIOS = 'CUSTOM_ASPECT_RATIOS';
export const ASPECT_RATIO_TOLERANCE = 0.0001;

export class AspectRatioItem {
  kind: number;
  w: number;
  h: number;

  constructor(kind: number, w: number, h: number) {
    this.kind = kind;
    this.w = w;
    this.h = h;
  }

  value(): number {
    return this.w / this.h;
  }

  key(): string {
    return `${this.kind}-${this.w}-${this.h}`;
  }
}

// Float.toString().trimTrailingZero(): 16.0 -> "16", 18.5 -> "18.5"
export function ratioPart(v: number): string {
  return `${Math.round(v * 1000) / 1000}`;
}

const DEFAULTS: number[][] = [
  [1, 1], [10, 16], [9, 16], [9, 18.5], [9, 20], [9, 21], [1, 1.91], [2, 3], [1, 2], [5, 3], [5, 4], [4, 3],
  [21, 9], [20, 9], [18.5, 9], [16, 9], [16, 10], [1.91, 1], [3, 2], [3, 4], [4, 5], [3, 5], [2, 1]
];

export function savedAspectRatios(): AspectRatioItem[] {
  const s = appSettings.str(K_CUSTOM_ASPECT_RATIOS, '');
  const res: AspectRatioItem[] = [];
  if (s.length === 0) {
    return res;
  }
  s.split('*').forEach((p: string) => {
    const parts = p.split(':');
    if (parts.length !== 2) {
      return;
    }
    const w = parseFloat(parts[0]);
    const h = parseFloat(parts[1]);
    if (isFinite(w) && isFinite(h) && w >= 1 && h >= 1) {
      res.push(new AspectRatioItem(AR_SAVED, w, h));
    }
  });
  return res;
}

export function aspectRatioList(): AspectRatioItem[] {
  const list: AspectRatioItem[] = [
    new AspectRatioItem(AR_FREE, -2, 1),
    new AspectRatioItem(AR_ORIGINAL, -1, 1),
    new AspectRatioItem(AR_CUSTOM, 1, 1)
  ];
  savedAspectRatios().forEach((a: AspectRatioItem) => list.push(a));
  DEFAULTS.forEach((d: number[]) => list.push(new AspectRatioItem(AR_NUMERIC, d[0], d[1])));
  return list;
}

// setAspectRatios: valid, distinct, joined "w:h" with "*" (Kotlin Float.toString keeps ".0")
export function setSavedAspectRatios(list: AspectRatioItem[]): void {
  const seen: string[] = [];
  const parts: string[] = [];
  list.forEach((a: AspectRatioItem) => {
    if (!isFinite(a.w) || !isFinite(a.h) || a.w < 1 || a.h < 1) {
      return;
    }
    const k = `${a.w}:${a.h}`;
    if (seen.indexOf(k) >= 0) {
      return;
    }
    seen.push(k);
    parts.push(`${kotlinFloat(a.w)}:${kotlinFloat(a.h)}`);
  });
  appSettings.put(K_CUSTOM_ASPECT_RATIOS, parts.join('*'));
}

function kotlinFloat(v: number): string {
  return Number.isInteger(v) ? `${v}.0` : `${v}`;
}
