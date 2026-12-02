// Filter chain implemented with effectKit (color matrices + blur), subset of core/filters
import { effectKit } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import { tr } from './Strings';

export class FilterDef {
  key: string;
  titleKey: string;
  min: number;
  max: number;
  def: number;
  hasValue: boolean;

  get title(): string {
    return tr(this.titleKey);
  }

  constructor(key: string, title: string, min: number, max: number, def: number, hasValue: boolean = true) {
    this.key = key;
    this.titleKey = title;
    this.min = min;
    this.max = max;
    this.def = def;
    this.hasValue = hasValue;
  }
}

export const FILTERS: FilterDef[] = [
  new FilterDef('brightness', ('brightness'), -1, 1, 0),
  new FilterDef('contrast', ('contrast'), 0, 4, 1),
  new FilterDef('saturation', ('saturation'), 0, 2, 1),
  new FilterDef('exposure', ('exposure'), -10, 10, 1),
  new FilterDef('hue', ('hue'), 0, 360, 90),
  new FilterDef('grayscale', ('grayscale'), 0, 0, 0, false),
  new FilterDef('sepia', ('sepia'), 0, 0, 0, false),
  new FilterDef('negative', ('negative'), 0, 0, 0, false),
  new FilterDef('blur', ('gaussian_blur'), 1, 100, 25),
];

@ObservedV2
export class FilterItem {
  def: FilterDef;
  @Trace value: number;

  constructor(def: FilterDef) {
    this.def = def;
    this.value = def.def;
  }
}

function matrixFor(item: FilterItem): number[] | undefined {
  const v = item.value;
  switch (item.def.key) {
    case 'brightness': {
      const o = v; // offset in 0..1 colour units
      return [1, 0, 0, 0, o, 0, 1, 0, 0, o, 0, 0, 1, 0, o, 0, 0, 0, 1, 0];
    }
    case 'contrast': {
      const t = (1 - v) / 2;
      return [v, 0, 0, 0, t, 0, v, 0, 0, t, 0, 0, v, 0, t, 0, 0, 0, 1, 0];
    }
    case 'saturation': {
      const s = v;
      const lr = 0.2126 * (1 - s);
      const lg = 0.7152 * (1 - s);
      const lb = 0.0722 * (1 - s);
      return [lr + s, lg, lb, 0, 0, lr, lg + s, lb, 0, 0, lr, lg, lb + s, 0, 0, 0, 0, 0, 1, 0];
    }
    case 'exposure': {
      const e = Math.pow(2, v / 2.2) / 1.0;
      const f = Math.min(e, 8);
      return [f, 0, 0, 0, 0, 0, f, 0, 0, 0, 0, 0, f, 0, 0, 0, 0, 0, 1, 0];
    }
    case 'hue': {
      const a = v * Math.PI / 180;
      const c = Math.cos(a);
      const s = Math.sin(a);
      return [
        0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0,
        0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
        0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0,
        0, 0, 0, 1, 0];
    }
    case 'sepia':
      return [0.393, 0.769, 0.189, 0, 0, 0.349, 0.686, 0.168, 0, 0, 0.272, 0.534, 0.131, 0, 0, 0, 0, 0, 1, 0];
    case 'negative':
      return [-1, 0, 0, 0, 1, 0, -1, 0, 0, 1, 0, 0, -1, 0, 1, 0, 0, 0, 1, 0];
    default:
      return undefined;
  }
}

export async function applyFilters(src: image.PixelMap, items: FilterItem[]): Promise<image.PixelMap> {
  let f = effectKit.createEffect(src);
  for (const it of items) {
    if (it.def.key === 'grayscale') {
      f = f.grayscale();
    } else if (it.def.key === 'blur') {
      f = f.blur(it.value);
    } else {
      const m = matrixFor(it);
      if (m) {
        f = f.setColorMatrix(m);
      }
    }
  }
  return await f.getEffectPixelMap();
}
