// ImageSaveTarget.imageToolboxMetadata() (AndroidFileController): the "ImageToolbox parameters: " UserComment line
// written with ADD_IMAGETOOLBOX_METADATA. The values are the Kotlin toString() of the save target's ImageInfo
// (data classes / data objects / class simple names), so they read the same as the source's.
import { ImageFormatInfo, lastEncoded, lastEncodedQualityValue, pngParams } from './ImageCore';
import { PNG_LOSSY, PNG_OXI, PNG_QUANT } from './PngEncoder';
import { formatTitleOf } from './ExportProfiles';

export const ITB_PREFIX = 'ImageToolbox parameters: ';

// ImageScaleMode value -> class simpleName
const SCALE_MODE_CLASS: Map<number, string> = new Map<number, string>([
  [-3, 'Base'], [-2, 'NotPresent'], [0, 'Bilinear'], [1, 'Nearest'], [2, 'Cubic'], [3, 'Mitchell'], [4, 'Catmull'],
  [5, 'Hermite'], [6, 'BSpline'], [7, 'Hann'], [8, 'Bicubic'], [9, 'Hamming'], [10, 'Hanning'], [11, 'Blackman'],
  [12, 'Welch'], [13, 'Quadric'], [14, 'Gaussian'], [15, 'Sphinx'], [16, 'Bartlett'], [17, 'Robidoux'],
  [18, 'RobidouxSharp'], [19, 'Spline16'], [20, 'Spline36'], [21, 'Spline64'], [22, 'Kaiser'], [23, 'BartlettHann'],
  [24, 'Box'], [25, 'Bohman'], [26, 'Lanczos2'], [27, 'Lanczos3'], [28, 'Lanczos4'], [29, 'Lanczos2Jinc'],
  [30, 'Lanczos3Jinc'], [31, 'Lanczos4Jinc'], [32, 'EwaHanning'], [33, 'EwaRobidoux'], [34, 'EwaBlackman'],
  [35, 'EwaQuadric'], [36, 'EwaRobidouxSharp'], [37, 'EwaLanczos3Jinc'], [38, 'Ginseng'], [39, 'EwaGinseng'],
  [40, 'EwaLanczosSharp'], [41, 'EwaLanczos4Sharpest'], [42, 'EwaLanczosSoft'], [43, 'HaasnSoft'], [44, 'Lagrange2'],
  [45, 'Lagrange3'], [46, 'Lanczos6'], [47, 'Lanczos6Jinc'], [48, 'Area'], [49, 'MagicKernel'],
  [50, 'MagicKernelSharp2013'], [51, 'MagicKernelSharp2021']
]);

// ScaleColorSpace.entries (ordinal order) data object names
const COLOR_SPACE_NAMES: string[] = ['Linear', 'SRGB', 'F32sRGB', 'XYZ', 'LAB', 'LUV', 'Sigmoidal', 'F32Rec709',
  'F32Gamma22', 'F32Gamma28', 'LCH', 'OklabSRGB', 'OklabRec709', 'OklabGamma22', 'OklabGamma28', 'JzazbzSRGB',
  'JzazbzRec709', 'JzazbzGamma22', 'JzazbzGamma28'];

// Position enum names in their ordinal order (the tools' position index)
const POSITION_NAMES: string[] = ['Center', 'TopLeft', 'TopRight', 'BottomLeft', 'BottomRight', 'TopCenter',
  'CenterRight', 'BottomCenter', 'CenterLeft'];
const ANCHOR_NAMES: string[] = ['Default', 'Width', 'Height', 'Max', 'Min'];

// the ImageInfo parts beyond the size (ImageInfo defaults: Quality.Base(), Explicit, 0f, false, Bilinear(Linear))
export class ItbInfo {
  formatTitle: string = '';
  quality: string = 'Base(qualityValue=100)';
  resizeType: string = 'Explicit';
  rotation: number = 0;
  flipped: boolean = false;
  scaleMode: number = 0;
  colorSpace: number = 0;
}

// Quality toString for the chosen format (quality = the slider value)
export function qualityStringOf(f: ImageFormatInfo, quality: number): string {
  const q = Math.round(quality);
  if (f.title === 'PNG') {
    if (f.variant === PNG_LOSSY) {
      return `PngLossy(maxColors=${pngParams.lossyColors}, compressionLevel=${pngParams.lossyEffort})`;
    }
    if (f.variant === PNG_QUANT) {
      return `PngQuant(quality=${pngParams.quantQuality}, speed=${pngParams.quantSpeed}, maxColors=${pngParams.quantColors})`;
    }
    if (f.variant === PNG_OXI) {
      return `Base(qualityValue=${pngParams.oxiEffort})`;
    }
    return 'Base(qualityValue=100)';
  }
  if (f.title === 'TIFF') {
    return `Tiff(compressionScheme=${pngParams.tiffScheme})`;
  }
  if (f.title === 'HEIC') {
    return `Heic(qualityValue=${q}, chromaSubsampling=Yuv420, screenContentCoding=false, useGbrLossless=false)`;
  }
  return `Base(qualityValue=${q})`;
}

function argbInt(c: number): number {
  // Kotlin Int of an ARGB colour (signed)
  return c | 0;
}

// ResizeType toString: 0 Explicit, 1 Flexible, 2 CenterCrop, 3 Fit
export function resizeTypeString(type: number, anchor: number, position: number, blurBg: boolean, blurRadius: number,
  canvasColor: number, upscale: boolean, originalW: number, originalH: number): string {
  const canvas = blurBg ? 'null' : `${argbInt(canvasColor)}`;
  const pos = POSITION_NAMES[position] ?? 'Center';
  if (type === 1) {
    return `Flexible(resizeAnchor=${ANCHOR_NAMES[anchor] ?? 'Default'})`;
  }
  if (type === 2) {
    return `CenterCrop(canvasColor=${canvas}, blurRadius=${blurRadius}, originalSize=IntegerSize(width=${originalW}, ` +
      `height=${originalH}), scaleFactor=1.0, position=${pos}, upscaleToFitCanvas=${upscale})`;
  }
  if (type === 3) {
    return `Fit(canvasColor=${canvas}, blurRadius=${blurRadius}, position=${pos})`;
  }
  return 'Explicit';
}

// Kotlin Float toString for whole and simple values ("90.0")
function floatString(v: number): string {
  return Number.isInteger(v) ? `${v}.0` : `${v}`;
}

// saves in flight: the filename built by constructImageFilename -> its ImageInfo parts and preset
class Pending {
  info: ItbInfo;
  preset: string;

  constructor(info: ItbInfo, preset: string) {
    this.info = info;
    this.preset = preset;
  }
}

const pending: Map<string, Pending> = new Map<string, Pending>();

export function rememberItbInfo(fileName: string, info: ItbInfo | undefined, preset: string): void {
  if (info === undefined) {
    return;
  }
  if (pending.size > 200) {
    pending.clear();
  }
  pending.set(fileName, new Pending(info, preset));
}

// the line for a saved file; the tools that pass no ImageInfo get the ImageInfo defaults
export function itbParametersLine(fileName: string, width: number, height: number): string {
  const p = pending.get(fileName);
  pending.delete(fileName);
  const dot = fileName.lastIndexOf('.');
  let info = p?.info;
  if (info === undefined) {
    // ImageInfo defaults, with the format and quality the tool just encoded with
    info = new ItbInfo();
    const f = lastEncoded();
    if (f !== undefined && dot >= 0 && f.ext === fileName.substring(dot + 1).toLowerCase()) {
      info.formatTitle = formatTitleOf(f);
      info.quality = qualityStringOf(f, lastEncodedQualityValue());
    }
  }
  const fmt = info.formatTitle.length > 0 ? info.formatTitle :
    (dot >= 0 ? fileName.substring(dot + 1).toUpperCase() : '');
  const parts: string[] = [
    `format=${fmt}`,
    `size=${width}x${height}`,
    `quality=${info.quality}`,
    `resizeType=${info.resizeType}`,
    `rotationDegrees=${floatString(info.rotation)}`,
    `isFlipped=${info.flipped}`,
    `imageScaleMode=${SCALE_MODE_CLASS.get(info.scaleMode) ?? 'Bilinear'}`,
    `scaleColorSpace=${COLOR_SPACE_NAMES[info.colorSpace] ?? 'Linear'}`
  ];
  if (p !== undefined && p.preset.length > 0) {
    parts.push(`preset=${p.preset}`);
  }
  return ITB_PREFIX + parts.join('; ');
}
