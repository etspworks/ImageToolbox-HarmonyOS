// BlendingMode (core/domain): values 0..28 = Skia / drawing.BlendMode ordinals, names = toString()
import { drawing } from '@kit.ArkGraphics2D';

export const BLEND_NAMES: string[] = ['Clear', 'Src', 'Dst', 'SrcOver', 'DstOver', 'SrcIn', 'DstIn', 'SrcOut', 'DstOut',
  'SrcAtop', 'DstAtop', 'Xor', 'Plus', 'Modulate', 'Screen', 'Overlay', 'Darken', 'Lighten', 'ColorDodge',
  'ColorBurn', 'HardLight', 'Softlight', 'Difference', 'Exclusion', 'Multiply', 'Hue', 'Saturation', 'Color',
  'Luminosity'];

export const BLEND_SRC_OVER = 3;

// BlendingModeSelector default entries: SrcOver first, then all others but Clear / Src / Dst
export function blendSelectorEntries(): number[] {
  const res: number[] = [BLEND_SRC_OVER];
  for (let i = 0; i < BLEND_NAMES.length; i++) {
    if (i !== BLEND_SRC_OVER && i > 2) {
      res.push(i);
    }
  }
  return res;
}

export function toDrawingBlend(v: number): drawing.BlendMode {
  return v as drawing.BlendMode;
}
