// AutoContentBasedColors / DynamicThemeState.updateColorByImage: the app colours follow the image a tool shows
// (setting "imageMonet"). The source saturates the bitmap (x2, at most 600 px) and takes AndroidX Palette's
// dominant colour blended 50 % with its vibrant colour; HarmonyOS's own palette extractor is effectKit's
// ColorPicker (largest-proportion colour ~ dominant, highest-saturation colour ~ vibrant).
import { effectKit } from '@kit.ArkGraphics2D';
import { image } from '@kit.ImageKit';
import { appSettings } from './Settings';
import { fitWithin } from './Ascii';
import { argb } from './ColorUtil';
import { wallpaper } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { emojiBytes, emojiPath } from './Emoji';

function saturationMatrix(s: number): number[] {
  return [
    0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0, 0,
    0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0, 0,
    0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0, 0,
    0, 0, 0, 1, 0
  ];
}

function toArgb(c: effectKit.Color): number {
  return argb(255, c.red, c.green, c.blue);
}

let generation = 0;

export async function extractPrimaryColor(src: image.PixelMap): Promise<number | undefined> {
  const small = await fitWithin(src, 600);
  try {
    const saturated = await effectKit.createEffect(small).setColorMatrix(saturationMatrix(2)).getEffectPixelMap();
    const picker = await effectKit.createColorPicker(saturated);
    const dominant = toArgb(picker.getLargestProportionColor());
    const vibrant = toArgb(picker.getHighestSaturationColor());
    const mix = (a: number, b: number, sh: number): number => {
      const x = (a >>> sh) & 255;
      const y = (b >>> sh) & 255;
      return Math.trunc(x * 0.5 + y * 0.5);
    };
    return argb(255, mix(dominant, vibrant, 16), mix(dominant, vibrant, 8), mix(dominant, vibrant, 0));
  } catch (e) {
    return undefined;
  } finally {
    if (small !== src) {
      small.release();
    }
  }
}

// AutoContentBasedColors(model): pixel map of the shown image, or undefined for "no image" (app colours)
export function autoContentColors(pm: image.PixelMap | undefined): void {
  const gen = ++generation;
  if (pm === undefined || !appSettings.getBool('imageMonet', true) || appSettings.isDynamicColors) {
    appSettings.setContentColor(undefined);
    return;
  }
  extractPrimaryColor(pm).then((c: number | undefined) => {
    if (gen === generation) {
      appSettings.setContentColor(c);
    }
  });
}

// useEmojiAsPrimaryColor: the shown emoji (SVG) decoded into a bitmap, its primary colour (extractPrimaryColor)
export async function refreshEmojiColor(): Promise<void> {
  const path = emojiPath(appSettings.selectedEmojiIndex());
  if (!appSettings.useEmojiAsPrimaryColor || path === undefined) {
    appSettings.setEmojiColor(undefined);
    return;
  }
  try {
    const bytes = emojiBytes(path);
    if (bytes === undefined) {
      appSettings.setEmojiColor(undefined);
      return;
    }
    const copy = new Uint8Array(bytes.length);
    copy.set(bytes);
    const src = image.createImageSource(copy.buffer);
    const pm = await src.createPixelMap({ desiredSize: { width: 96, height: 96 } });
    src.release();
    const picker = await effectKit.createColorPicker(pm);
    const dominant = toArgb(picker.getLargestProportionColor());
    const vibrant = toArgb(picker.getHighestSaturationColor());
    const mix = (a: number, b: number, sh: number): number =>
      Math.trunc(((a >>> sh) & 255) * 0.5 + ((b >>> sh) & 255) * 0.5);
    appSettings.setEmojiColor(argb(255, mix(dominant, vibrant, 16), mix(dominant, vibrant, 8), mix(dominant, vibrant, 0)));
    pm.release();
  } catch (e) {
    appSettings.setEmojiColor(undefined);
  }
}

// isDynamicColors: the system wallpaper's main colour (Android: dynamic / wallpaper colour scheme)
export async function refreshWallpaperColor(): Promise<void> {
  try {
    const list = await wallpaper.getColors(wallpaper.WallpaperType.WALLPAPER_SYSTEM);
    if (list.length > 0) {
      const c = list[0];
      appSettings.setWallpaperColor(argb(255, c.red, c.green, c.blue));
      return;
    }
  } catch (e) {
    hilog.warn(0, 'Theme', 'wallpaper colors unavailable: %{public}s', JSON.stringify(e));
  }
  appSettings.setWallpaperColor(undefined);
}

// AutoContentBasedColors(model: Color)
export function autoContentColor(c: number | undefined): void {
  ++generation;
  appSettings.setContentColor(c);
}
