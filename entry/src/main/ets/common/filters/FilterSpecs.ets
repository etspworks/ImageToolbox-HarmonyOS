// Filter registry: the source's UiFilter classes (core/filters presentation/model Ui*Filter.kt with
// @UiFilterInject group, title, default value and FilterParam ranges) as data. A value is a number[]: floats as is,
// booleans 0/1, colours ARGB (unsigned), enums their entry index. The pixel work is in FilterKernels.ets (keyed by
// the same id = the source's Filter interface name).
import { tr } from '../Strings';
import { CurvesState } from '../Curves';

export const P_FLOAT = 0;
export const P_BOOL = 1;
export const P_COLOR = 2;
export const P_ENUM = 3;
// an ImageModel value: FilterInstance.strs[strIndex] ('raw:<rawfile path>' or a uri); its number slot is unused
export const P_IMAGE = 4;
// a FileModel value: FilterInstance.strs[strIndex] (a uri, '' = none)
export const P_FILE = 5;
// a String value: FilterInstance.strs[strIndex]; `options` = preset values shown as chips (AsciiParams.gradient)
export const P_TEXT = 6;
// a FontType value: FilterInstance.strs[strIndex] (the app's font key, '' = the app font)
export const P_FONT = 7;
// a FloatPair: values[i] (x) and values[i + 1] (y) edited as two number fields; the next param is a P_SKIP
export const P_POINT = 8;
// the second slot of a P_POINT (no controls of its own)
export const P_SKIP = 9;
// a FloatArray (FloatArrayItem): values[i .. i + rows * rows - 1] in one text field, `rows` numbers per line; the
// following slots are P_SKIP
export const P_ARRAY = 10;
// an expandable header (ExpandableItem + TitleItem: title, options[0] = subtitle key, options[1] = icon); the params
// with `inSection` show only while it's open. Its value slot is not written to templates.
export const P_SECTION = 11;
// ShaderParams: strs[0] = the preset (.itshader JSON, '' = none), strs[1] = the values JSON (ShaderParamsItem)
export const P_SHADER = 12;
// a GradientPalette (GradientPaletteSelector): values[i] = the index in Gradients.GRADIENT_PALETTES
export const P_PALETTE = 13;
// ToneCurvesParams: the curves editor (strs[strIndex] = the control points, see toneCurvesText)
export const P_CURVES = 14;

// ToneCurvesParams.controlPoints as Mappings writes them: each list's numbers joined by "*", the lists by "$"
export function toneCurvesText(cp: number[][]): string {
  return cp.map((l: number[]) => l.join('*')).join('$');
}

export function parseToneCurves(text: string): number[][] | undefined {
  if (text.trim().length === 0) {
    return undefined;
  }
  return text.split('$').map((l: string) => l.split('*').map((v: string) => {
    const n = Number(v);
    return isNaN(n) ? 0 : n;
  }));
}

export class ParamSpec {
  kind: number = P_FLOAT;
  titleKey: string = '';
  min: number = 0;
  max: number = 1;
  roundTo: number = 2;
  options: string[] = [];
  strIndex: number = 0;
  // an Int property of a params class (written without ".0" in templates)
  isInt: boolean = false;
  // shown only while the boolean value at this index is on (-1 = always)
  visibleIf: number = -1;
  // enum entry names written to templates (default: BlurEdgeMode) and the enum's class name (Mappings toPart / fromPart)
  enumNames: string[] = [];
  enumType: string = 'BlurEdgeMode';
  // inside the P_SECTION of the spec (shown while it's open)
  inSection: boolean = false;

  get title(): string {
    return this.titleKey.length > 0 ? tr(this.titleKey) : '';
  }
}

function fp(titleKey: string, min: number, max: number, roundTo: number = 2): ParamSpec {
  const p = new ParamSpec();
  p.kind = P_FLOAT;
  p.titleKey = titleKey;
  p.min = min;
  p.max = max;
  p.roundTo = roundTo;
  return p;
}

// an Int property: slider rounded to 0 digits
function intp(titleKey: string, min: number, max: number): ParamSpec {
  const p = fp(titleKey, min, max, 0);
  p.isInt = true;
  return p;
}

function bp(titleKey: string): ParamSpec {
  const p = new ParamSpec();
  p.kind = P_BOOL;
  p.titleKey = titleKey;
  return p;
}

function cp(titleKey: string): ParamSpec {
  const p = new ParamSpec();
  p.kind = P_COLOR;
  p.titleKey = titleKey;
  return p;
}

function ip(titleKey: string, strIndex: number = 0): ParamSpec {
  const p = new ParamSpec();
  p.kind = P_IMAGE;
  p.titleKey = titleKey;
  p.strIndex = strIndex;
  return p;
}

function filep(titleKey: string, strIndex: number = 0): ParamSpec {
  const p = ip(titleKey, strIndex);
  p.kind = P_FILE;
  return p;
}

function tp(titleKey: string, strIndex: number, options: string[]): ParamSpec {
  const p = ip(titleKey, strIndex);
  p.kind = P_TEXT;
  p.options = options;
  return p;
}

function fontp(titleKey: string, strIndex: number): ParamSpec {
  const p = ip(titleKey, strIndex);
  p.kind = P_FONT;
  return p;
}

function pointp(titleKey: string, min?: number, max?: number): ParamSpec[] {
  const p = fp(titleKey, min ?? -100000, max ?? 100000, 3);
  p.kind = P_POINT;
  const s = new ParamSpec();
  s.kind = P_SKIP;
  return [p, s];
}

// UiFilter<FloatArray>(valueRange = rows..rows): a rows x rows matrix
function arrp(rows: number): ParamSpec[] {
  const p = new ParamSpec();
  p.kind = P_ARRAY;
  p.min = rows;
  p.max = rows;
  const ps: ParamSpec[] = [p];
  for (let i = 1; i < rows * rows; i++) {
    const s = new ParamSpec();
    s.kind = P_SKIP;
    ps.push(s);
  }
  return ps;
}

function ep(titleKey: string, options: string[]): ParamSpec {
  const p = new ParamSpec();
  p.kind = P_ENUM;
  p.titleKey = titleKey;
  p.options = options;
  return p;
}

// UiFilter.Group order (Template, Recent, Favorite are the sheet's extra tabs)
export const G_SIMPLE = 0;
export const G_COLOR = 1;
export const G_LUT = 2;
export const G_LIGHT = 3;
export const G_ENHANCEMENT = 4;
export const G_ARTISTIC = 5;
export const G_FRAMES = 6;
export const G_EFFECTS = 7;
export const G_BLUR = 8;
export const G_PIXELATION = 9;
export const G_DISTORTION = 10;
export const G_DITHERING = 11;

export class FilterGroupInfo {
  id: number;
  titleKey: string;
  icon: string;

  constructor(id: number, titleKey: string, icon: string) {
    this.id = id;
    this.titleKey = titleKey;
    this.icon = icon;
  }

  get title(): string {
    return tr(this.titleKey);
  }
}

export const FILTER_GROUPS: FilterGroupInfo[] = [
  new FilterGroupInfo(G_SIMPLE, 'simple_effects', 'Rounded.Bolt'),
  new FilterGroupInfo(G_COLOR, 'color', 'Rounded.FloodFill'),
  new FilterGroupInfo(G_LUT, 'lut', 'Rounded.TableEye'),
  new FilterGroupInfo(G_LIGHT, 'light_aka_illumination', 'Rounded.Lightbulb'),
  new FilterGroupInfo(G_ENHANCEMENT, 'enhancement', 'Rounded.StarShine'),
  new FilterGroupInfo(G_ARTISTIC, 'artistic', 'Rounded.FilterVintage'),
  new FilterGroupInfo(G_FRAMES, 'frames', 'Rounded.FilterFrames'),
  new FilterGroupInfo(G_EFFECTS, 'effect', 'Rounded.FilterHdr'),
  new FilterGroupInfo(G_BLUR, 'blur', 'Rounded.BlurCircular'),
  new FilterGroupInfo(G_PIXELATION, 'pixelation', 'Rounded.Cube'),
  new FilterGroupInfo(G_DISTORTION, 'distortion', 'Rounded.Animation'),
  new FilterGroupInfo(G_DITHERING, 'dithering', 'Rounded.Gradient'),
];

export class FilterSpec {
  id: string;
  titleKey: string;
  group: number;
  defaults: number[];
  params: ParamSpec[];
  // UiFilter.filterCanUseTemplate (PaletteTransfer, LUT512, Displacement, CubeLut, Shader, LensCorrection,
  // SeamCarving can't be in templates)
  canUseTemplate: boolean = true;
  // default ImageModel values (FilterInstance.strs)
  defaultStrs: string[] = [];
  // the value's params data class (ArcParams ...): the template codec writes `<class>` + the values in order
  paramsClass: string = '';
  // runs on the PixelMap (drawing API) instead of the worker kernels (Ascii)
  pixelMapStage: boolean = false;
  // the order the editor shows the params in, when it isn't the values' order (DropShadowParamsItem)
  displayOrder: number[] = [];

  constructor(id: string, titleKey: string, group: number, defaults: number[], params: ParamSpec[]) {
    this.id = id;
    this.titleKey = titleKey;
    this.group = group;
    this.defaults = defaults;
    this.params = params;
  }

  get title(): string {
    return tr(this.titleKey);
  }

  // value is Unit (no controls)
  isSimple(): boolean {
    return this.params.length === 0;
  }

  // value is a Number: one untitled slider with the value text + value dialog in the header
  isSingleFloat(): boolean {
    return this.params.length === 1 && this.params[0].kind === P_FLOAT && this.params[0].titleKey.length === 0;
  }
}

const EDGE_MODES: string[] = ['tile_mode_clamp', 'wrap', 'tile_mode_mirror', 'mirror_101'];
const DITHER_PARAMS = (): ParamSpec[] => [fp('threshold', 1, 255, 0), bp('gray_scale')];
const S = (id: string, title: string, group: number): FilterSpec => new FilterSpec(id, title, group, [], []);
const F1 = (id: string, title: string, group: number, def: number, min: number, max: number,
  roundTo: number = 2): FilterSpec => new FilterSpec(id, title, group, [def], [fp('', min, max, roundTo)]);

const LUT = (id: string, title: string): FilterSpec =>
  new FilterSpec(id, title, G_LUT, [1], [fp('strength', 0, 1)]);

// UiLUT512x512Filter: strength + the target LUT image (default R.drawable.lookup = the neutral LUT); can't be in
// templates (filterCanUseTemplate)
function lut512(): FilterSpec {
  const s = new FilterSpec('LUT512x512', 'lut512x512', G_LUT, [1, 0], [fp('strength', 0, 1), ip('target_lut_image')]);
  s.defaultStrs = ['raw:luts/lookup.webp'];
  s.canUseTemplate = false;
  return s;
}

// UiCubeLutFilter: strength + the target .cube file (FileModel(""), no file = unchanged)
function cubeLut(): FilterSpec {
  const s = new FilterSpec('CubeLut', 'cube_lut', G_LUT, [1, 0], [fp('strength', 0, 1), filep('target_cube_lut_file')]);
  s.defaultStrs = [''];
  s.canUseTemplate = false;
  return s;
}

function withClass(s: FilterSpec, cls: string, strs?: string[]): FilterSpec {
  s.paramsClass = cls;
  if (strs !== undefined) {
    s.defaultStrs = strs;
  }
  return s;
}

// Gradient.entries (com.t8rin.ascii) - same list as common/Ascii.ASCII_GRADIENTS
const ASCII_GRADIENT_ENTRIES: string[] = ['.:-=+*#%@', ' `.,-~+<>o=*%X@', '↖←↙↓↘→↗↑', '░▒▓█', '.:-~=+*^><)(][}{#%@',
  '.-+#', 'π√∞≈≠=÷×-+', '7132546980'];

// UiAsciiFilter: gradient (text + chips), font size 1..100, font, background colour, grayscale
function ascii(): FilterSpec {
  const s = new FilterSpec('Ascii', 'ascii', G_PIXELATION, [0, 10, 0, 0xFF000000, 0],
    [tp('gradient', 0, ASCII_GRADIENT_ENTRIES), fp('font_size', 1, 100), fontp('font', 1), cp('background_color'),
      bp('gray_scale')]);
  s.defaultStrs = ['░▒▓█', ''];
  s.paramsClass = 'AsciiParams';
  s.pixelMapStage = true;
  return s;
}

// UiClaheHSL/HSV/LAB/LUV/Oklab/Oklch/Jzazbz (ClaheParams: threshold, grid x, grid y, bins)
function claheVariant(id: string, title: string): FilterSpec {
  return withClass(new FilterSpec(id, title, G_LIGHT, [0.5, 8, 8, 128],
    [fp('threshold', -10, 10, 2), intp('grid_size_x', 1, 100), intp('grid_size_y', 1, 100),
      intp('bins_count', 2, 256)]), 'ClaheParams');
}

// UiCropOrPerspectiveFilter: four corner points (X / Y fields) + absolute
function cropOrPerspective(): FilterSpec {
  const ps: ParamSpec[] = [];
  ['top_left', 'top_right', 'bottom_left', 'bottom_right'].forEach((k: string) => {
    pointp(k).forEach((p: ParamSpec) => ps.push(p));
  });
  ps.push(bp('absolute'));
  return withClass(new FilterSpec('CropOrPerspective', 'crop_or_perspective', G_DISTORTION,
    [0.1, 0, 1, 0, 0, 1, 0.9, 1, 0], ps), 'CropOrPerspectiveParams');
}

// UiDistortPerspectiveFilter: four corners (0..1 X / Y fields) + clip
function distortPerspective(): FilterSpec {
  const ps: ParamSpec[] = [];
  ['top_left', 'top_right', 'bottom_left', 'bottom_right'].forEach((k: string) => {
    pointp(k, 0, 1).forEach((p: ParamSpec) => ps.push(p));
  });
  ps.push(bp('clip'));
  return withClass(new FilterSpec('DistortPerspective', 'distort_perspective', G_DISTORTION,
    [0.2, 0, 0.8, 0, 0, 1, 1, 1, 0], ps), 'DistortPerspectiveParams');
}

// UiDropShadowFilter / DropShadowParamsItem: shadow colour, then blur radius, offset X, offset Y (the values keep
// DropShadowParams' order: color, offsetX, offsetY, blurRadius)
function dropShadow(): FilterSpec {
  const s = withClass(new FilterSpec('DropShadow', 'drop_shadow', G_FRAMES, [0xFF000000, 0, 8, 18],
    [cp('shadow_color'), fp('offset_x', -150, 150), fp('offset_y', -150, 150), fp('blur_radius', 0, 200)]),
    'DropShadowParams');
  s.displayOrder = [0, 3, 1, 2];
  return s;
}

// UiEnhancedZoomBlurFilter: radius (Int) 1..100, sigma 1..100, centre X / Y, strength 0..3, angle 0..360
function enhancedZoomBlur(): FilterSpec {
  const r = fp('radius', 1, 100, 2);
  r.isInt = true;
  return withClass(new FilterSpec('EnhancedZoomBlur', 'enhanced_zoom_blur', G_BLUR, [25, 5, 0.5, 0.5, 1, 135],
    [r, fp('sigma', 1, 100, 2), fp('blur_center_x', 0, 1, 2), fp('blur_center_y', 0, 1, 2), fp('strength', 0, 3, 2),
      fp('angle', 0, 360, 0)]), 'EnhancedZoomBlurParams');
}

// UiFlareFilter / FlareParamsItem: 7 sliders + a colour row
function flareSpec(): FilterSpec {
  return withClass(new FilterSpec('Flare', 'flare', G_LIGHT, [0.3, 1, 0.2, 0.1, 1.6, 0.5, 0.5, 0xFFFFFFFF],
    [fp('radius', 0.01, 1), fp('base_amount', 0, 2), fp('ring_amount', 0, 2), fp('ray_amount', 0, 2),
      fp('ring_width', 0.01, 5), fp('center_x', 0, 1), fp('center_y', 0, 1), cp('color')]), 'FlareParams');
}

// UiEnhancedGlitchFilter / GlitchParamsItem
function enhancedGlitchSpec(): FilterSpec {
  const count = fp('amount', 1, 100, 0);
  count.isInt = true;
  return withClass(new FilterSpec('EnhancedGlitch', 'enhanced_glitch', G_DISTORTION, [-0.08, -0.08, 0.01, 60, -0.05, 0],
    [fp('channel_shift_x', -1, 1), fp('channel_shift_y', -1, 1), fp('corruption_size', 0, 1), count,
      fp('corruption_shift_x', -1, 1), fp('corruption_shift_y', -1, 1)]), 'GlitchParams');
}

// UiKaleidoscopeFilter / KaleidoscopeParamsItem
function kaleidoscopeSpec(): FilterSpec {
  const sides = fp('sides', 2, 12, 0);
  sides.isInt = true;
  return withClass(new FilterSpec('Kaleidoscope', 'kaleidoscope', G_DISTORTION, [0, 0, 0.5, 0.5, 5, 0],
    [fp('angle', 0, 360, 0), fp('secondary_angle', 0, 360, 0), fp('center_x', 0, 1), fp('center_y', 0, 1), sides,
      fp('radius', 0, 100)]), 'KaleidoscopeParams');
}

export const TRANSFER_FUNC_NAMES: string[] = ['SRGB', 'REC709', 'GAMMA2P2', 'GAMMA2P8'];

// TransferFuncSelector (TransferFunc.translatedName: sRGB, Rec.709, Gamma 2.2, Gamma 2.8)
function tfp(): ParamSpec {
  const p = ep('tag_transfer_function', ['=sRGB', '=Rec.709', 'gamma| 2.2', 'gamma| 2.8']);
  p.enumNames = TRANSFER_FUNC_NAMES;
  p.enumType = 'TransferFunc';
  return p;
}

// UiLinearGaussianBlurFilter: strength (kernel size 3..600, nearest odd), sigma, edge mode, transfer function
function linearGaussianSpec(): FilterSpec {
  const k = fp('strength', 3, 600, 0);
  k.isInt = true;
  const e = ep('edge_mode', EDGE_MODES);
  e.enumNames = ['Clamp', 'Wrap', 'Reflect', 'Reflect101'];
  return withClass(new FilterSpec('LinearGaussianBlur', 'linear_gaussian_blur', G_BLUR, [25, 10, 3, 0],
    [k, fp('sigma', 1, 50), e, tfp()]), 'LinearGaussianParams');
}

// UiVHSNtscFilter / NtscParamsItem. Values in NtscParams' template order (Mappings.kt); the editor order and groups
// follow NtscParamsItem: 9 sliders, then the "advanced settings" section (seed, the NtscSettings enums, the phase
// offset, switch groups with their sliders, snow / chroma sliders, VHS, scale, scale factors). Slot 65 = the section.
function ntscSpec(): FilterSpec {
  const ps: ParamSpec[] = [];
  const f = (key: string, min: number, max: number, r: number = 2): ParamSpec => {
    const p = fp(key, min, max, r);
    ps.push(p);
    return p;
  };
  const i = (key: string, min: number, max: number): ParamSpec => {
    const p = f(key, min, max, 0);
    p.isInt = true;
    return p;
  };
  const e = (key: string, options: string[]): ParamSpec => {
    const p = ep(key, options.map((o: string) => '=' + o));
    p.isInt = true;
    ps.push(p);
    return p;
  };
  const b = (key: string): ParamSpec => {
    const p = bp(key);
    ps.push(p);
    return p;
  };
  f('amount', 0, 3); // 0
  f('chroma_bleed', 0, 4);
  f('tape_wear', 0, 4);
  f('noise', 0, 4);
  f('tracking', 0, 4);
  i('seed', 0, 10000); // 5
  f('luma_smear', 0, 8);
  f('sharpen', 0, 8);
  f('ringing', 0, 16);
  f('snow', 0, 4);
  e('ntsc_use_field', ['Alternating', 'Upper', 'Lower', 'Both', 'Interleaved Upper', 'Interleaved Lower']); // 10
  e('ntsc_filter_type', ['Constant K', 'Butterworth']);
  e('ntsc_input_luma_filter', ['None', 'Box', 'Notch']);
  e('ntsc_chroma_lowpass_in', ['None', 'Light', 'Full']);
  e('ntsc_chroma_demodulation', ['Box', 'Notch', 'One Line Comb', 'Two Line Comb']);
  e('ntsc_phase_shift', ['0', '90', '180', '270']); // 15
  i('ntsc_phase_offset', -16, 16);
  i('ntsc_head_switching_height', 0, 160);
  i('ntsc_head_switching_offset', -80, 80);
  f('ntsc_head_switching_shift', -800, 800, 1);
  f('ntsc_midline_position', 0, 1); // 20
  f('ntsc_midline_jitter', 0, 2);
  i('ntsc_tracking_noise_height', 0, 160);
  f('ntsc_tracking_wave', 0, 160, 1);
  f('ntsc_tracking_snow', 0, 1, 3);
  f('ntsc_tracking_snow_anisotropy', 0, 1); // 25
  f('ntsc_tracking_noise_intensity', 0, 2);
  f('ntsc_composite_noise_frequency', 0, 8);
  f('ntsc_composite_noise_intensity', 0, 3);
  i('ntsc_composite_noise_detail', 0, 16);
  f('ntsc_ringing_frequency', 0, 8); // 30
  f('ntsc_ringing_power', 0, 20);
  f('ntsc_luma_noise_frequency', 0, 8);
  f('ntsc_luma_noise_intensity', 0, 3);
  i('ntsc_luma_noise_detail', 0, 16);
  f('ntsc_chroma_noise_frequency', 0, 8); // 35
  f('ntsc_chroma_noise_intensity', 0, 3);
  i('ntsc_chroma_noise_detail', 0, 16);
  f('ntsc_snow_intensity', 0, 0.1, 4);
  f('ntsc_snow_anisotropy', 0, 1);
  f('ntsc_chroma_phase_noise', 0, 0.25, 4); // 40
  f('ntsc_chroma_phase_error', -1, 1, 3);
  f('ntsc_chroma_delay_horizontal', -100, 100);
  i('ntsc_chroma_delay_vertical', -40, 40);
  e('ntsc_vhs_tape_speed', ['None', 'SP', 'LP', 'EP']);
  f('ntsc_vhs_chroma_loss', 0, 0.01, 5); // 45
  f('ntsc_vhs_sharpen_intensity', 0, 4);
  f('ntsc_vhs_sharpen_frequency', 0, 12);
  f('ntsc_vhs_edge_wave_intensity', 0, 6);
  f('ntsc_vhs_edge_wave_speed', 0, 24);
  f('ntsc_vhs_edge_wave_frequency', 0, 1, 3); // 50
  i('ntsc_vhs_edge_wave_detail', 0, 16);
  e('ntsc_chroma_lowpass_out', ['None', 'Light', 'Full']);
  f('ntsc_scale_horizontal', 0.1, 4);
  f('ntsc_scale_vertical', 0.1, 4);
  f('ntsc_scale_factor_x', 0.1, 4); // 55
  f('ntsc_scale_factor_y', 0.1, 4);
  b('ntsc_head_switching');
  b('ntsc_tracking_noise');
  b('ntsc_composite_noise');
  b('ringing'); // 60
  b('ntsc_luma_noise');
  b('ntsc_chroma_noise');
  b('vhs');
  b('scale');
  const sec = new ParamSpec(); // 65
  sec.kind = P_SECTION;
  sec.titleKey = 'ntsc_advanced_settings';
  sec.options = ['ntsc_advanced_settings_sub', 'Rounded.Tune'];
  ps.push(sec);
  // switch groups: the switch index -> its sliders
  const groups: number[][] = [[57, 17, 18, 19, 20, 21], [58, 22, 23, 24, 25, 26], [59, 27, 28, 29], [60, 30, 31],
    [61, 32, 33, 34], [62, 35, 36, 37], [63, 44, 45, 46, 47, 48, 49, 50, 51], [64, 53, 54]];
  groups.forEach((g: number[]) => {
    for (let k = 1; k < g.length; k++) {
      ps[g[k]].visibleIf = g[0];
    }
  });
  const order: number[] = [0, 2, 1, 4, 3, 9, 6, 7, 8, 65, 5, 10, 11, 12, 13, 14, 15, 52, 16];
  groups.slice(0, 6).forEach((g: number[]) => g.forEach((k: number) => order.push(k)));
  [38, 39, 40, 41, 42, 43].forEach((k: number) => order.push(k));
  groups.slice(6).forEach((g: number[]) => g.forEach((k: number) => order.push(k)));
  order.push(55, 56);
  order.slice(10).forEach((k: number) => {
    ps[k].inSection = true;
  });
  const s = withClass(new FilterSpec('VHSNtsc', 'vhs_ntsc', G_DISTORTION, [1, 1, 1, 1, 1, 0, 0.5, 1, 4, 1,
    4, 1, 2, 2, 1, 2, 0, 8, 3, 72, 0.95, 0.03, 12, 15, 0.025, 0.25, 0.25, 0.5, 0.05, 1, 0.45, 4, 0.5, 0.01, 1, 0.05,
    0.1, 2, 0.00025, 0.5, 0.001, 0, 0, 0, 2, 0.000025, 0.25, 1, 0.5, 4, 0.05, 2, 2, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 0], ps), 'NtscParams');
  s.displayOrder = order;
  return s;
}

// UiSeamCarvingFilter / SeamCarvingParamsItem: IntegerSizeParamsItem (ResizeImageField: width / height) + backward
// energy switch. Values [width, height, backward, useMaskAsRemoval], strs[0] = the mask file (set from the screen's
// SeamCarvingMaskItem / sheet). Not in Mappings.kt, so no templates.
function seamCarvingSpec(): FilterSpec {
  const size = pointp('', 0, 100000);
  size[0].options = ['width', 'height'];
  size[0].isInt = true;
  const back = bp('seam_carving_backward_energy');
  back.options = ['seam_carving_backward_energy_sub'];
  const removal = new ParamSpec();
  removal.kind = P_SKIP;
  const s = new FilterSpec('SeamCarving', 'seam_carving', G_DISTORTION, [0, 0, 0, 0], [size[0], size[1], back, removal]);
  s.defaultStrs = [''];
  s.canUseTemplate = false;
  return s;
}

function matrixSpec(id: string, titleKey: string, group: number, defaults: number[]): FilterSpec {
  return withClass(new FilterSpec(id, titleKey, group, defaults, arrp(Math.round(Math.sqrt(defaults.length)))),
    'FloatArray');
}

// UiDisplacementFilter: horizontal map, separate vertical map (switch + map), strengths, interpolation, boundary
function displacement(): FilterSpec {
  const vmap = ip('vertical_displacement_map', 1);
  vmap.visibleIf = 1;
  const s = new FilterSpec('Displacement', 'displacement', G_DISTORTION, [0, 0, 0, 0.1, 0.1, 1, 1],
    [ip('horizontal_displacement_map', 0), bp('use_separate_vertical_map'), vmap,
      fp('displacement_strength_x', -1, 1, 3), fp('displacement_strength_y', -1, 1, 3),
      ep('gmic_param_interpolation', ['nearest', 'linear', 'cubic']),
      ep('gmic_param_boundary', ['displacement_boundary_transparent', 'tile_mode_clamp', 'wrap',
        'tile_mode_mirror'])]);
  s.defaultStrs = ['', ''];
  s.canUseTemplate = false;
  return s;
}

// an enum param (ButtonGroup) with its template entry names and enum class
function enump(titleKey: string, options: string[], names: string[], type: string): ParamSpec {
  const p = ep(titleKey, options);
  p.enumNames = names;
  p.enumType = type;
  return p;
}

export const MIRROR_SIDE_NAMES: string[] = ['LeftToRight', 'RightToLeft', 'TopToBottom', 'BottomToTop'];
export const POP_ART_MODE_NAMES: string[] = ['MULTIPLY', 'COLOR_BURN', 'SOFT_LIGHT', 'HSL_COLOR', 'HSL_HUE', 'DIFFERENCE'];
export const PALETTE_SPACE_NAMES: string[] = ['OKLAB', 'LAB', 'LUV', 'LALPHABETA'];
export const FADE_SIDE_NAMES: string[] = ['Start', 'End', 'Top', 'Bottom'];
const BLUR_EDGE_NAMES: string[] = ['Clamp', 'Wrap', 'Reflect', 'Reflect101'];

function edgep(): ParamSpec {
  return enump('edge_mode', EDGE_MODES, BLUR_EDGE_NAMES, 'BlurEdgeMode');
}

// UiPaletteTransferFilter (strength + target image) / UiPaletteTransferVariantFilter (+ colour space)
function paletteTransferSpec(variant: boolean): FilterSpec {
  const s = variant ?
    new FilterSpec('PaletteTransferVariant', 'palette_transfer_variant', G_COLOR, [1, 0, 0],
      [fp('strength', 0, 1), enump('tag_color_space', ['=OKLAB', '=LAB', '=LUV', '=Lαβ'], PALETTE_SPACE_NAMES,
        'PaletteTransferSpace'), ip('target_image')]) :
    new FilterSpec('PaletteTransfer', 'palette_transfer', G_COLOR, [1, 0], [fp('strength', 0, 1), ip('target_image')]);
  s.defaultStrs = ['raw:luts/filter_preview_source_2.webp'];
  s.canUseTemplate = false;
  return s;
}

// UiLensCorrectionFilter: strength -1..3 + the lens profile file (FloatFileModelPairItem + the profiles link)
function lensCorrectionSpec(): FilterSpec {
  const s = new FilterSpec('LensCorrection', 'lens_correction', G_DISTORTION, [1, 0],
    [fp('strength', -1, 3), filep('target_lens_profile')]);
  s.defaultStrs = [''];
  s.canUseTemplate = false;
  return s;
}

// UiSideFadeFilter / SideFadeRelativeItem: strength (scale) + side (FadeSide button group); default End, 0.5
function sideFadeSpec(): FilterSpec {
  return withClass(new FilterSpec('SideFade', 'side_fade', G_FRAMES, [0.5, 1],
    [fp('strength', 0, 1), enump('side', ['start', 'end', 'top', 'bottom'], FADE_SIDE_NAMES, 'FadeSide')]),
    'SideFadeParams');
}

// UiTornEdgeFilter / TornEdgeParamsItem: 3 sliders + 4 edge switches
function tornEdgeSpec(): FilterSpec {
  return withClass(new FilterSpec('TornEdge', 'torn_edge', G_FRAMES, [16, 22, 22, 1, 1, 1, 1],
    [intp('tooth_height', 1, 96), intp('horizontal_tooth_range', 2, 128), intp('vertical_tooth_range', 2, 128),
      bp('top_edge'), bp('right_edge'), bp('bottom_edge'), bp('left_edge')]), 'TornEdgeParams');
}

// UiShaderFilter (Effects): a saved / imported shader preset run by the GPUImage pass (here WebGL); no templates
function shaderSpec(): FilterSpec {
  const p = new ParamSpec();
  p.kind = P_SHADER;
  const s = new FilterSpec('Shader', 'shader', G_EFFECTS, [0], [p]);
  s.defaultStrs = ['', ''];
  s.canUseTemplate = false;
  s.pixelMapStage = true;
  return s;
}

const NEW_SPECS = (): FilterSpec[] => [
  shaderSpec(),
  withClass(new FilterSpec('Shear', 'shear', G_DISTORTION, [15, 0, 1],
    [fp('x_angle', -89, 89, 0), fp('y_angle', -89, 89, 0), bp('resize')]), 'ShearParams'),
  sideFadeSpec(),
  withClass(new FilterSpec('Smear', 'smear', G_PIXELATION, [45, 1, 1, 100, 0],
    [fp('angle', 0, 360, 0), fp('density', 0, 1), fp('mix', 0, 1), intp('distance', 0, 200), intp('shape', 0, 3)]),
    'SmearParams'),
  withClass(new FilterSpec('Sparkle', 'sparkle', G_LIGHT, [50, 50, 0.3, 25, 0.5, 0.5, 0xFFFFFFFF],
    [intp('amount', 0, 200), intp('rays', 0, 200), fp('radius', 0, 1), intp('randomness', 0, 100),
      fp('center_x', 0, 1), fp('center_y', 0, 1), cp('color')]), 'SparkleParams'),
  tornEdgeSpec(),
  withClass(new FilterSpec('VoronoiCrystallize', 'voronoi_crystallize', G_PIXELATION,
    [0.4, 32, 5, 0, 1, 0, 1, 1, 0xFF000000],
    [fp('border_thickness', 0, 5), fp('scale', 1, 300), fp('randomness', 0, 10), intp('shape', 0, 4),
      fp('turbulence', 0, 1), fp('angle', 0, 360, 0), fp('stretch', 1, 6), fp('amount', 0, 1), cp('border_color')]),
    'VoronoiCrystallizeParams'),
  withClass(new FilterSpec('WaterEffect', 'water_effect', G_DISTORTION, [0.2, 2, 2, 0.5, 0.5],
    [fp('just_size', 0, 1), fp('frequency_x', -4, 4), fp('frequency_y', -4, 4), fp('amplitude_x', -4, 4),
      fp('amplitude_y', -4, 4)]), 'WaterParams'),
  withClass(new FilterSpec('WaterDrop', 'water_drop', G_DISTORTION, [0.1, 0.05, 0, 0.5, 0.5, 0.5],
    [fp('wavelength', 0.01, 1), fp('amplitude', 0, 0.5), fp('phase', 0, 360, 0), fp('center_x', 0, 1),
      fp('center_y', 0, 1), fp('radius', 0.01, 1)]), 'WaterDropParams'),
  // UiMirrorFilter: Pair<Float, MirrorSide> (NumberMirrorSidePairItem)
  new FilterSpec('Mirror', 'tile_mode_mirror', G_DISTORTION, [0.5, 0],
    [fp('center', 0, 1), enump('side', ['left_to_right', 'right_to_left', 'top_to_bottom', 'bottom_to_top'],
      MIRROR_SIDE_NAMES, 'MirrorSide')]),
  // UiContourFilter: Quad<Float, Float, Float, ColorModel> (NumberColorModelQuadItem)
  new FilterSpec('Contour', 'contour', G_EFFECTS, [5, 1, 0, 0xFF000000],
    [fp('levels', 0, 50), fp('scale', 0, 1, 0), fp('offset', 0, 255, 0), cp('color')]),
  // UiTriToneFilter: Triple of colours (ColorModelTripleItem)
  new FilterSpec('TriTone', 'tri_tone', G_COLOR, [0xFFFF003B, 0xFF831111, 0xFFFF0099],
    [cp('first_color'), cp('second_color'), cp('third_color')]),
  // UiReplaceColorFilter: Triple<Float, ColorModel, ColorModel> (NumberColorModelColorModelTripleItem)
  new FilterSpec('ReplaceColor', 'replace_color', G_COLOR, [0, 0xFF000000, 0xFFFFFFFF],
    [fp('tolerance', 0, 1), cp('color_to_replace'), cp('target_color')]),
  // UiPopArtFilter: Triple<Float, ColorModel, PopArtBlendingMode> (NumberColorModelPopArtTripleItem)
  new FilterSpec('PopArt', 'pop_art', G_ARTISTIC, [1, 0xFFFF0000, 0],
    [fp('strength', 0, 1), cp('color'), enump('overlay_mode', ['=Multiply', '=Color Burn', '=Soft Light', '=HSL Color',
      '=HSL Hue', '=Difference'], POP_ART_MODE_NAMES, 'PopArtBlendingMode')]),
  paletteTransferSpec(false),
  paletteTransferSpec(true),
  lensCorrectionSpec(),
  // UiMotionBlurFilter: Triple<Int, Float, BlurEdgeMode> (NumberNumberBlurEdgeModeTripleItem), size = nearest odd
  new FilterSpec('MotionBlur', 'motion_blur', G_BLUR, [25, 45, 3],
    [intp('just_size', 0, 201), fp('angle', 0, 360), edgep()]),
  // UiLinearFastGaussianBlurFilter: Triple<Int, TransferFunc, BlurEdgeMode> (NumberTransferFuncBlurEdgeModeTripleItem)
  new FilterSpec('LinearFastGaussianBlur', 'linear_fast_gaussian_blur', G_BLUR, [10, 0, 3],
    [intp('radius', 1, 300), tfp(), edgep()]),
];

// UiColorMapFilter entries (Simple Effects, no value)
const COLOR_MAPS: string[][] = [['Autumn', 'autumn'], ['Bone', 'bone'], ['Jet', 'jet'], ['Winter', 'winter'],
  ['Rainbow', 'rainbow'], ['Ocean', 'ocean'], ['Summer', 'summer'], ['Spring', 'spring'],
  ['CoolVariant', 'cool_variant'], ['Hsv', 'hsv'], ['Pink', 'pink'], ['Hot', 'hot'], ['Parula', 'parula'],
  ['Magma', 'magma'], ['Inferno', 'inferno'], ['Plasma', 'plasma'], ['Viridis', 'viridis'], ['Cividis', 'cividis'],
  ['Twilight', 'twilight'], ['TwilightShifted', 'twilight_shifted'], ['Turbo', 'turbo'], ['DeepGreen', 'deep_green']];

// Ui<Dilation|Erode|...>Filter: Pair<Float, Boolean> = 25f to true (size 1..150, circle kernel)
function morphSpec(id: string, titleKey: string): FilterSpec {
  return new FilterSpec(id, titleKey, G_EFFECTS, [25, 1], [fp('just_size', 1, 150, 0), bp('use_circle_kernel')]);
}

// VoronoiCrystallizeParams (VoronoiCrystallize / Pointillize)
function voronoiParams(): ParamSpec[] {
  return [fp('border_thickness', 0, 5), fp('scale', 1, 300), fp('randomness', 0, 10), intp('shape', 0, 4),
    fp('turbulence', 0, 1), fp('angle', 0, 360, 0), fp('stretch', 1, 6), fp('amount', 0, 1), cp('border_color')];
}

const MORE_SPECS = (): FilterSpec[] => [
  ...COLOR_MAPS.map((m: string[]) => S(m[0], m[1], G_SIMPLE)),
  morphSpec('Dilation', 'dilation'),
  morphSpec('Erode', 'erode'),
  morphSpec('Opening', 'opening'),
  morphSpec('Closing', 'closing'),
  morphSpec('TopHat', 'top_hat'),
  morphSpec('BlackHat', 'black_hat'),
  morphSpec('MorphologicalGradient', 'morphological_gradient'),
  new FilterSpec('Canny', 'canny', G_EFFECTS, [100, 200],
    [fp('threshold_one', 0, 1000), fp('threshold_two', 0, 1000)]),
  S('LaplacianSimple', 'laplacian_simple', G_SIMPLE),
  S('SobelSimple', 'sobel_simple', G_SIMPLE),
  S('Equalize', 'equalize', G_SIMPLE),
  S('EqualizeHistogram', 'equalize_histogram', G_SIMPLE),
  new FilterSpec('EqualizeHistogramHSV', 'equalize_histogram_hsv', G_LIGHT, [128], [fp('bins_count', 2, 256, 0)]),
  new FilterSpec('EqualizeHistogramPixelation', 'equalize_histogram_pixelation', G_PIXELATION, [50, 50],
    [fp('grid_size_x', 1, 200, 0), fp('grid_size_y', 1, 200, 0)]),
  F1('HighPass', 'high_pass', G_ENHANCEMENT, 10, 1, 100),
  new FilterSpec('Offset', 'offset', G_DISTORTION, [0.25, 0.25], [fp('offset_x', 0, 1), fp('offset_y', 0, 1)]),
  new FilterSpec('PolarCoordinates', 'polar_coordinates', G_DISTORTION, [0],
    [enump('', ['rect_to_polar', 'polar_to_rect', 'invert_in_circle'],
      ['RECT_TO_POLAR', 'POLAR_TO_RECT', 'INVERT_IN_CIRCLE'], 'PolarCoordinatesType')]),
  new FilterSpec('Ripple', 'ripple', G_DISTORTION, [5, 16, 5, 16],
    [fp('x_amplitude', 0, 100, 1), fp('x_wavelength', 1, 200, 1), fp('y_amplitude', 0, 100, 1),
      fp('y_wavelength', 1, 200, 1)]),
  new FilterSpec('Twirl', 'twirl', G_DISTORTION, [45, 0.5, 0.5, 0.5],
    [fp('angle', -360, 360), fp('center_x', 0, 1), fp('center_y', 0, 1), fp('radius', 0, 1)]),
  new FilterSpec('Diffuse', 'diffuse', G_BLUR, [50], [fp('scale', 0, 500)]),
  new FilterSpec('Dissolve', 'dissolve', G_EFFECTS, [0.75, 0.1], [fp('density', 0, 1), fp('softness', 0, 1)]),
  new FilterSpec('Levels', 'levels', G_LIGHT, [0, 1, 0, 1],
    [fp('low_input', 0, 1), fp('high_input', 0, 1), fp('low_output', 0, 1), fp('high_output', 0, 1)]),
  new FilterSpec('Weave', 'weave', G_PIXELATION, [16, 16, 6, 6],
    [fp('x_width', 0, 100), fp('y_wdth', 0, 100), fp('x_gap', 0, 100), fp('y_gap', 0, 100)]),
  new FilterSpec('ColorHalftone', 'color_halftone', G_DITHERING, [2, 108, 162, 90],
    [fp('radius', 0, 50, 2), fp('cyan', 0, 360, 0), fp('magenta', 0, 360, 0), fp('yellow', 0, 360, 0)]),
  withClass(new FilterSpec('Pointillize', 'pointillize', G_ARTISTIC, [0.4, 32, 5, 0, 1, 0, 1, 1, 0xFF000000],
    voronoiParams()), 'VoronoiCrystallizeParams'),
];

const MORE2_SPECS = (): FilterSpec[] => [
  new FilterSpec('AdaptiveBlur', 'adaptive_blur', G_BLUR, [15, 35],
    [fp('radius', 1, 100, 0), fp('threshold', 0, 255, 0)]),
  new FilterSpec('ColorMask', 'color_mask', G_COLOR, [0xFF00FFFF], [cp('')]),
  new FilterSpec('Chrome', 'chrome', G_EFFECTS, [0.5, 1], [fp('amount', 0, 1), fp('exposure', 0, 5)]),
  new FilterSpec('Feedback', 'feedback', G_DISTORTION, [10, 0, 3, 0.05],
    [fp('distance', -100, 100, 0), fp('angle', -180, 180, 0), fp('rotation', -180, 180, 0), fp('zoom', -1, 1)]),
  S('JavaLookAndFeel', 'java_look_and_feel', G_SIMPLE),
  S('ReduceNoise', 'reduce_noise', G_SIMPLE),
  S('Despeckle', 'despeckle', G_SIMPLE),
  new FilterSpec('DoG', 'dog', G_EFFECTS, [1, 2], [fp('radius', 0, 100), fp('second_radius', 0, 100)]),
  S('SimpleSolarize', 'simple_solarize', G_SIMPLE),
  new FilterSpec('Rays', 'rays', G_LIGHT, [0.75, 0.25, 1],
    [fp('opacity', 0, 1), fp('threshold', 0, 1), fp('strength', 0, 5)]),
  new FilterSpec('Glow', 'glow', G_LIGHT, [0.5], [fp('amount', 0, 1)]),
  new FilterSpec('SphereLensDistortion', 'sphere_lensh_distortion', G_DISTORTION, [2.5, 0.5, 0.5, 0.5],
    [fp('refraction_index', 1, 10), fp('radius', 0, 1), fp('center_x', 0, 1), fp('center_y', 0, 1)]),
  S('CGAColorSpace', 'cga_colorspace', G_SIMPLE),
  S('NonMaximumSuppression', 'non_maximum_suppression', G_SIMPLE),
  S('WeakPixel', 'weak_pixel_inclusion', G_SIMPLE),
  new FilterSpec('SmoothToon', 'smooth_toon', G_ARTISTIC, [0.5, 0.2, 10],
    [fp('blur_size', 0, 100), fp('threshold', 0, 5), fp('quantizationLevels', 0, 100)]),
  new FilterSpec('GaussianBoxBlur', 'gaussian_box_blur', G_BLUR, [10], [fp('sigma', 1, 300, 0)]),
  new FilterSpec('FastGaussianBlur2D', 'fast_gaussian_blur_2d', G_BLUR, [10, 3], [fp('radius', 1, 300, 0), edgep()]),
  new FilterSpec('FastGaussianBlur3D', 'fast_gaussian_blur_3d', G_BLUR, [10, 3], [fp('radius', 1, 500, 0), edgep()]),
  F1('FastGaussianBlur4D', 'fast_gaussian_blur_4d', G_BLUR, 10, 1, 100),
  F1('NativeStackBlur', 'native_stack_blur', G_BLUR, 25, 3, 250, 0),
  new FilterSpec('LinearBoxBlur', 'linear_box_blur', G_BLUR, [10, 0], [intp('radius', 1, 300), tfp()]),
  new FilterSpec('LinearTentBlur', 'linear_tent_blur', G_BLUR, [11, 0], [fp('sigma', 1, 300, 0), tfp()]),
  new FilterSpec('LinearStackBlur', 'linear_stack_blur', G_BLUR, [10, 0], [intp('radius', 1, 300), tfp()]),
  F1('Uchimura', 'uchimura', G_LIGHT, 1, 0, 2),
  new FilterSpec('Aldridge', 'aldridge', G_LIGHT, [1, 0.025], [fp('exposure', 0, 2), fp('cutoff', -1, 1, 3)]),
  new FilterSpec('Drago', 'drago', G_LIGHT, [1, 250], [fp('exposure', 0, 2), fp('threshold', 0, 500)]),
];

const PIXELIZATIONS: string[][] = [['CrossPixelization', 'cross_pixelization'],
  ['MicroMacroPixelization', 'micro_macro_pixelization'], ['NucleusPixelization', 'nucleus_pixelization'],
  ['OrbitalPixelization', 'orbital_pixelization'], ['PulseGridPixelization', 'pulse_grid_pixelization'],
  ['RadialWeavePixelization', 'radial_weave_pixelization'], ['SimpleWeavePixelization', 'simple_weave_pixelization'],
  ['StaggeredPixelization', 'staggered_pixelization'], ['VortexPixelization', 'vortex_pixelization']];

const MORE3_SPECS = (): FilterSpec[] => [
  ...PIXELIZATIONS.map((p: string[]) => F1(p[0], p[1], G_PIXELATION, 25, 5, 200)),
  F1('EnhancedPixelation', 'enhanced_pixelation', G_PIXELATION, 48, 10, 200),
  F1('EnhancedDiamondPixelation', 'enhanced_diamond_pixelation', G_PIXELATION, 48, 20, 200),
  F1('EnhancedCirclePixelation', 'enhanced_circle_pixelation', G_PIXELATION, 32, 15, 200),
  new FilterSpec('StrokePixelation', 'stroke_pixelation', G_PIXELATION, [20, 0xFF000000],
    [fp('pixel_size', 5, 200), cp('background_color')]),
  F1('CircleBlur', 'circle_blur', G_BLUR, 25, 3, 200, 0),
  F1('CrossBlur', 'cross_blur', G_BLUR, 25, 3, 200, 0),
  F1('RingBlur', 'ring_blur', G_BLUR, 25, 3, 200, 0),
  F1('StarBlur', 'star_blur', G_BLUR, 25, 3, 200, 0),
  F1('PoissonBlur', 'poisson_blur', G_BLUR, 10, 3, 200, 0),
  new FilterSpec('Bokeh', 'bokeh', G_BLUR, [6, 6], [fp('just_size', 1, 150, 0), fp('amount', 3, 40, 0)]),
  new FilterSpec('LensBlur', 'lens_blur', G_BLUR, [10, 5, 2, 255],
    [fp('radius', 0, 50, 0), fp('sides', 3, 12, 0), fp('bloom', 0, 10), fp('threshold', 0, 255, 0)]),
  new FilterSpec('FastBilaterialBlur', 'fast_bilaterial_blur', G_BLUR, [11, 10, 3],
    [fp('just_size', 1, 200, 0), fp('sigma', 1, 100, 1), fp('spatial_sigma', 1, 100, 1)]),
  new FilterSpec('Clustered2x2Dithering', 'clustered_2x2_dithering', G_DITHERING, [0], [bp('gray_scale')]),
  new FilterSpec('Clustered4x4Dithering', 'clustered_4x4_dithering', G_DITHERING, [0], [bp('gray_scale')]),
  new FilterSpec('Clustered8x8Dithering', 'clustered_8x8_dithering', G_DITHERING, [0], [bp('gray_scale')]),
  new FilterSpec('YililomaDithering', 'yililoma_dithering', G_DITHERING, [0], [bp('gray_scale')]),
];

function glitchSpec(): FilterSpec {
  const s = new FilterSpec('Glitch', 'glitch', G_DISTORTION, [20, 15, 9],
    [fp('amount', 0, 100, 0), fp('seed', 0, 100, 0), fp('repeat_count', 0, 100, 0)]);
  s.pixelMapStage = true;
  return s;
}

const MORE4_SPECS = (): FilterSpec[] => [
  F1('Anaglyph', 'anaglyph', G_DISTORTION, 20, 0, 100, 0),
  glitchSpec(),
  new FilterSpec('AnisotropicDiffusion', 'anisotropic_diffusion', G_ENHANCEMENT, [20, 0.6, 0.5],
    [fp('repeat_count', 1, 100, 0), fp('conduction', 0.1, 1), fp('diffusion', 0.01, 1)]),
  new FilterSpec('Dehaze', 'dehaze', G_ENHANCEMENT, [17, 0.45], [fp('radius', 1, 50, 0), fp('omega', 0, 1)]),
  new FilterSpec('AutoWhiteBalance', 'auto_white_balance', G_ENHANCEMENT, [1, 0.05],
    [fp('strength', 0, 1), fp('clipping', 0, 2)]),
  new FilterSpec('Mobius', 'mobius', G_LIGHT, [1, 0.9, 1],
    [fp('exposure', 0, 2), fp('transition', -2, 2), fp('peak', -2, 2)]),
  new FilterSpec('Oil', 'oil', G_ARTISTIC, [4, 1], [fp('radius', 1, 20, 0), fp('strength', 0, 4, 1)]),
  new FilterSpec('EnhancedOil', 'enhanced_oil', G_ARTISTIC, [10], [fp('strength', 1, 25, 0)]),
  new FilterSpec('Marble', 'marble', G_DISTORTION, [0.02, 1, 1],
    [fp('strength', 0, 1), fp('turbulence', 0, 1), fp('amplitude', 0, 1)]),
  new FilterSpec('PerlinDistortion', 'perlin_distortion', G_DISTORTION, [0.02, 1, 1],
    [fp('strength', 0, 1), fp('turbulence', 0, 1), fp('amplitude', 0, 1)]),
  new FilterSpec('FractalGlass', 'fractal_glass', G_DISTORTION, [0.02, 0.02],
    [fp('strength', 0, 1), fp('amplitude', 0, 1)]),
  new FilterSpec('CrtCurvature', 'crt_curvature', G_DISTORTION, [0.25, 0.65, 0.015],
    [fp('curvature', -1, 1), fp('vignette', 0, 1), fp('chroma', 0, 1)]),
  new FilterSpec('VHS', 'vhs', G_DISTORTION, [2, 3], [fp('seed', 0, Math.PI), fp('strength', 0, 10)]),
  S('SimpleOldTv', 'simple_old_tv', G_SIMPLE),
  S('SimpleSketch', 'simple_sketch', G_SIMPLE),
  S('HDR', 'hdr', G_SIMPLE),
  S('Gotham', 'gotham', G_SIMPLE),
  new FilterSpec('GlitchVariant', 'glitch_variant', G_DISTORTION, [30, 0.25, 0.3],
    [fp('repeat_count', 0, 100, 0), fp('max_offset', 0, 1, 3), fp('channel_shift', 0, 1, 3)]),
  new FilterSpec('BlockGlitch', 'block_glitch', G_DISTORTION, [0.02, 0.5],
    [fp('block_size', 0, 1), fp('strength', 0, 1)]),
  new FilterSpec('PixelMelt', 'pixel_melt', G_DISTORTION, [20, 0.5],
    [fp('max_drop', 0, 250, 0), fp('strength', 0, 1, 3)]),
  new FilterSpec('PolkaDot', 'polka_dot', G_PIXELATION, [10, 8, 0xFF000000],
    [intp('radius', 1, 40), intp('spacing', 1, 40), cp('background_color')]),
  new FilterSpec('SandPainting', 'sand_painting', G_ARTISTIC, [5000, 50, 0xFF000000],
    [intp('strength', 50, 75000), intp('threshold', 30, 90), cp('background_color')]),
  new FilterSpec('ColorPoster', 'color_poster', G_COLOR, [0.5, 0xFF4DFFE4], [fp('strength', 0, 1), cp('color')]),
  new FilterSpec('CropToContent', 'crop_to_content', G_DISTORTION, [0, 0xFF000000],
    [fp('tolerance', 0, 1), cp('color_to_ignore')]),
  F1('Quantizier', 'quantizier', G_DITHERING, 256, 2, 4096, 0),
  new FilterSpec('HorizontalWindStagger', 'horizontal_wind_stagger', G_DISTORTION, [0.2, 90, 0],
    [fp('strength', 0, 100, 1), intp('amount', 10, 200), cp('color')]),
  new FilterSpec('Crystallize', 'crystallize', G_PIXELATION, [1, 0], [fp('amount', 0.01, 2), cp('stroke_color')]),
  F1('Convex', 'spline', G_DISTORTION, 3, 0, 30),
];

function paletteSpec(): FilterSpec {
  const p = new ParamSpec();
  p.kind = P_PALETTE;
  // GradientPalette.Spectral
  return new FilterSpec('GradientMap', 'gradient_map', G_COLOR, [14], [p]);
}

function pixelStage(s: FilterSpec): FilterSpec {
  s.pixelMapStage = true;
  return s;
}

function adaptiveEq(id: string, title: string): FilterSpec {
  return new FilterSpec(id, title, G_LIGHT, [3, 3, 128],
    [fp('grid_size_x', 1, 100, 0), fp('grid_size_y', 1, 100, 0), fp('bins_count', 2, 256, 0)]);
}

const MORE5_SPECS = (): FilterSpec[] => [
  paletteSpec(),
  new FilterSpec('BorderFrame', 'border_frame', G_FRAMES, [20, 40, 0xFFFFFFFF],
    [fp('horizontal_border_thickness', 0, 500, 0), fp('vertical_border_thickness', 0, 500, 0), cp('border_color')]),
  new FilterSpec('RemoveColor', 'remove_color', G_COLOR, [0, 0xFF000000],
    [fp('tolerance', 0, 1), cp('color_to_remove')]),
  S('OldTv', 'old_tv', G_SIMPLE),
  F1('ColorAnomaly', 'color_anomaly', G_DISTORTION, 0.56, 0.56, 0.8, 3),
  new FilterSpec('ExpandImage', 'expand_image', G_DISTORTION, [64, 64, 64, 64],
    [fp('top', 0, 1024, 0), fp('start', 0, 1024, 0), fp('end', 0, 1024, 0), fp('bottom', 0, 1024, 0)]),
  new FilterSpec('LightEffects', 'light_effects', G_LIGHT, [1, 5],
    [fp('bump_height', 0, 10), fp('bump_softness', 0, 50)]),
  new FilterSpec('AutoCrop', 'auto_crop', G_DISTORTION, [5], [fp('tolerance', 0, 10, 0)]),
  new FilterSpec('Deskew', 'deskew', G_DISTORTION, [15, 1], [fp('max', 0, 89, 0), bp('allow_crop')]),
  S('AutoPerspective', 'auto_perspective', G_SIMPLE),
  new FilterSpec('AutoRemoveRedEyes', 'auto_remove_red_eyes', G_ENHANCEMENT, [150], [fp('threshold', 0, 255)]),
  S('Moire', 'moire', G_SIMPLE),
  S('AverageDistance', 'average_distance', G_SIMPLE),
  S('LuminanceGradient', 'luminance_gradient', G_SIMPLE),
  new FilterSpec('CopyMoveDetection', 'copy_move_detection', G_EFFECTS, [4, 0],
    [fp('retain', 1, 40), fp('coefficent', 0, 1)]),
  pixelStage(new FilterSpec('ErrorLevelAnalysis', 'error_level_analysis', G_EFFECTS, [90],
    [fp('quality', 0, 100, 0)])),
  new FilterSpec('Distortion', 'distortion_filter', G_DISTORTION, [50], [fp('strength', 0, 95, 0)]),
  new FilterSpec('LinearFastGaussianBlurNext', 'linear_fast_gaussian_blur_next', G_BLUR, [10, 0, 3],
    [intp('radius', 1, 300), tfp(), edgep()]),
  new FilterSpec('EqualizeHistogramAdaptive', 'equalize_histogram_adaptive', G_LIGHT, [3, 3],
    [fp('grid_size_x', 1, 100, 0), fp('grid_size_y', 1, 100, 0)]),
  adaptiveEq('EqualizeHistogramAdaptiveHSL', 'equalize_histogram_adaptive_hsl'),
  adaptiveEq('EqualizeHistogramAdaptiveHSV', 'equalize_histogram_adaptive_hsv'),
  adaptiveEq('EqualizeHistogramAdaptiveLAB', 'equalize_histogram_adaptive_lab'),
  adaptiveEq('EqualizeHistogramAdaptiveLUV', 'equalize_histogram_adaptive_luv'),
];

// Aire ColorMatrices presets (Simple Effects, no value; matrices in FilterKernels COLOR_BLIND)
const AIRE_PRESETS: string[][] = [['AutumnTones', 'autumn_tones'], ['CaramelDarkness', 'caramel_darkness'],
  ['ColorExplosion', 'color_explosion'], ['ColorfulSwirl', 'colorful_swirl'], ['Cyberpunk', 'cyberpunk'],
  ['DeepPurple', 'deep_purple'], ['DigitalCode', 'digital_code'], ['ElectricGradient', 'electric_gradient'],
  ['FantasyLandscape', 'fantasy_landscape'], ['FuturisticGradient', 'futuristic_gradient'],
  ['GoldenHour', 'golden_hour'], ['GreenSun', 'green_sun'], ['HotSummer', 'hot_summer'],
  ['LavenderDream', 'lavender_dream'], ['LemonadeLight', 'lemonade_light'], ['NightMagic', 'night_magic'],
  ['OrangeHaze', 'orange_haze'], ['Pastel', 'pastel'], ['PinkDream', 'pink_dream'], ['PurpleMist', 'purple_mist'],
  ['RainbowWorld', 'rainbow_world'], ['RedSwirl', 'red_swirl'], ['SoftSpringLight', 'soft_spring_light'],
  ['SpacePortal', 'space_portal'], ['SpectralFire', 'spectral_fire'], ['Sunrise', 'sunrise']];

const MORE6_SPECS = (): FilterSpec[] => [
  ...AIRE_PRESETS.map((m: string[]) => S(m[0], m[1], G_SIMPLE)),
  // UiLookupFilter: Float = -1 (-10..10)
  F1('Lookup', 'lookup', G_EFFECTS, -1, -10, 10),
  // UiNeonFilter: Triple<Float, Float, ColorModel> = 1 to 0.26 to Magenta
  new FilterSpec('Neon', 'neon', G_COLOR, [1, 0.26, 0xFFFF00FF],
    [fp('amount', 1, 25, 0), fp('strength', 0, 1), cp('color')]),
  // UiLowPolyFilter: Pair<Float, Boolean> = 2000 to true
  new FilterSpec('LowPoly', 'low_poly', G_ARTISTIC, [2000, 1], [fp('strength', 50, 30000, 0), bp('fill')]),
  // UiShuffleBlurFilter: Pair<Float, Float> = 35 to 1
  new FilterSpec('ShuffleBlur', 'shuffle_blur', G_BLUR, [35, 1], [fp('radius', 0, 70, 0), fp('threshold', -1, 1)]),
  toneCurvesSpec(),
];

// UiToneCurvesFilter: ToneCurvesParams (ImageCurvesEditorState.Default.controlPoints), edited in place by the curves
// editor (ToneCurvesParamsItem); applied with the curves passes on the PixelMap
function toneCurvesSpec(): FilterSpec {
  const p = new ParamSpec();
  p.kind = P_CURVES;
  p.strIndex = 0;
  const s = withClass(new FilterSpec('ToneCurves', 'tone_curves', G_COLOR, [0], [p]), 'ToneCurvesParams',
    [toneCurvesText(new CurvesState().controlPoints())]);
  return pixelStage(s);
}

export const FILTER_SPECS: FilterSpec[] = [
  ...MORE6_SPECS(),
  ...NEW_SPECS(),
  ...MORE_SPECS(),
  ...MORE2_SPECS(),
  ...MORE3_SPECS(),
  ...MORE4_SPECS(),
  ...MORE5_SPECS(),
  withClass(new FilterSpec('Clahe', 'clahe', G_LIGHT, [0.5, 8, 8],
    [fp('threshold', -10, 10, 2), fp('grid_size_x', 1, 100, 0), fp('grid_size_y', 1, 100, 0)]), ''),
  claheVariant('ClaheHSL', 'clahe_hsl'),
  claheVariant('ClaheHSV', 'clahe_hsv'),
  claheVariant('ClaheLAB', 'clahe_lab'),
  claheVariant('ClaheLUV', 'clahe_luv'),
  claheVariant('ClaheOklab', 'clahe_oklab'),
  claheVariant('ClaheOklch', 'clahe_oklch'),
  claheVariant('ClaheJzazbz', 'clahe_jzazbz'),
  cropOrPerspective(),
  displacement(),
  distortPerspective(),
  dropShadow(),
  enhancedZoomBlur(),
  flareSpec(),
  enhancedGlitchSpec(),
  kaleidoscopeSpec(),
  linearGaussianSpec(),
  ntscSpec(),
  withClass(new FilterSpec('Pinch', 'whirl_and_pinch', G_DISTORTION, [15, 0.5, 0.5, 1, 0.5],
    [fp('angle', 0, 360, 0), fp('center_x', 0, 1), fp('center_y', 0, 1), fp('radius', 0, 2), fp('amount', -1, 1)]),
    'PinchParams'),
  withClass(new FilterSpec('RubberStamp', 'rubber_stmp', G_ARTISTIC, [0.3, 0.1, 0.05, 0xFF3FA08F, 0xFF003027],
    [fp('threshold', 0, 1), fp('brush_softness', 0, 1), fp('radius', 0, 2), cp('first_color'), cp('second_color')]),
    'RubberStampParams'),
  seamCarvingSpec(),
  withClass(new FilterSpec('LinearTiltShift', 'linear_tilt_shift', G_BLUR, [25, 10, 0.5, 0.5, 0.2, 45],
    [fp('blur_radius', 1, 100, 0), fp('sigma', 1, 50), fp('center_x', 0, 1), fp('center_y', 0, 1), fp('size', 0, 1),
      fp('angle', 0, 360, 0)]), 'LinearTiltShiftParams'),
  withClass(new FilterSpec('RadialTiltShift', 'tilt_shift', G_BLUR, [25, 10, 0.5, 0.5, 0.2],
    [fp('blur_radius', 1, 100, 0), fp('sigma', 1, 50), fp('center_x', 0, 1), fp('center_y', 0, 1),
      fp('radius', 0, 1)]), 'RadialTiltShiftParams'),
  // UiLinearGaussianBoxBlurFilter: Pair<Float, TransferFunc> (sigma 1..300)
  new FilterSpec('LinearGaussianBoxBlur', 'linear_gaussian_box_blur', G_BLUR, [10, 0], [fp('sigma', 1, 300, 0), tfp()]),
  matrixSpec('ColorBalance', 'color_balance', G_COLOR, [0, 0, 0, 0, 0, 0, 0, 0, 0]),
  matrixSpec('ColorMatrix3x3', 'color_matrix_3x3', G_COLOR, [1, 0, 0, 0, 1, 0, 0, 0, 1]),
  matrixSpec('ColorMatrix4x4', 'color_matrix_4x4', G_COLOR, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
  matrixSpec('Convolution3x3', 'convolution3x3', G_EFFECTS, [0, 0, 0, 0, 1, 0, 0, 0, 0]),
  // ---- ADDED (params classes)
  withClass(new FilterSpec('Arc', 'arc', G_DISTORTION, [0.2, 0.3, 0, 360, 0.5, 0.5],
    [fp('radius', 0, 1), fp('just_size', 0, 1), fp('angle', 0, 360), fp('spread_angle', 0, 360),
      fp('center_x', 0, 1), fp('center_y', 0, 1)]), 'ArcParams'),
  ascii(),
  withClass(new FilterSpec('BilaterialBlur', 'bilaterial_blur', G_BLUR, [12, 10, 3, 3],
    [intp('radius', 1, 50), fp('sigma', 1, 100, 1), fp('spatial_sigma', 1, 100, 1), ep('edge_mode', EDGE_MODES)]),
    'BilaterialBlurParams'),
  withClass(new FilterSpec('Bloom', 'bloom', G_LIGHT, [0.6, 1.5, 25, 0.5, 0.02, 1.1],
    [fp('threshold', 0, 1), fp('strength', 0, 3), intp('radius', 1, 100), fp('soft_knee', 0, 1),
      fp('exposure', 0, 1), fp('gamma', 0, 2)]), 'BloomParams'),
  withClass(new FilterSpec('ChannelMix', 'channel_mix', G_COLOR, [255, 255, 255, 255, 255, 127],
    [intp('blue_green', 0, 255), intp('red_blue', 0, 255), intp('green_red', 0, 255), intp('into_red', 0, 255),
      intp('into_green', 0, 255), intp('into_blue', 0, 255)]), 'ChannelMixParams'),
  // ---- SIMPLE
  S('BlackAndWhite', 'black_and_white', G_SIMPLE),
  S('Negative', 'negative', G_SIMPLE),
  S('Sepia', 'sepia', G_SIMPLE),
  S('Laplacian', 'laplacian', G_SIMPLE),
  S('Polaroid', 'polaroid', G_SIMPLE),
  S('Cool', 'cool', G_SIMPLE),
  S('Warm', 'warm', G_SIMPLE),
  S('NightVision', 'night_vision', G_SIMPLE),
  S('CodaChrome', 'coda_chrome', G_SIMPLE),
  S('Browni', 'browni', G_SIMPLE),
  S('Vintage', 'vintage', G_SIMPLE),
  S('Protonomaly', 'protonomaly', G_SIMPLE),
  S('Deutaromaly', 'deutaromaly', G_SIMPLE),
  S('Tritonomaly', 'tritonomaly', G_SIMPLE),
  S('Protanopia', 'protanopia', G_SIMPLE),
  S('Deuteranopia', 'deuteranopia', G_SIMPLE),
  S('Tritanopia', 'tritanopia', G_SIMPLE),
  S('Achromatopsia', 'achromatopsia', G_SIMPLE),
  S('Achromatomaly', 'achromatomaly', G_SIMPLE),
  // ---- COLOR
  F1('Hue', 'hue', G_COLOR, 90, 0, 255),
  new FilterSpec('Saturation', 'saturation', G_COLOR, [2, 1], [fp('strength', 0, 2), bp('enable_tonemapping')]),
  F1('Vibrance', 'vibrance', G_COLOR, 3, -5, 5),
  F1('Solarize', 'solarize', G_COLOR, 0.5, 0, 1),
  F1('Opacity', 'opacity', G_COLOR, 0.5, 0, 1),
  F1('Posterize', 'posterize', G_COLOR, 5, 1, 40, 0),
  new FilterSpec('Grayscale', 'gray_scale', G_COLOR, [0.299, 0.587, 0.114],
    [fp('color_red', 0, 1), fp('color_green', 0, 1), fp('color_blue', 0, 1)]),
  new FilterSpec('Monochrome', 'monochrome', G_COLOR, [1, 0xFF997359], [fp('strength', 0, 1), cp('color')]),
  new FilterSpec('RGB', 'rgb_filter', G_COLOR, [0xFF00FF00], [cp('')]),
  new FilterSpec('ColorOverlay', 'color_filter', G_COLOR, [0x4DFFFF00], [cp('')]),
  new FilterSpec('FalseColor', 'false_color', G_COLOR, [0xFFFFFF00, 0xFFFF00FF],
    [cp('first_color'), cp('second_color')]),
  // ---- LUT (LUT512x512 presets: strength 0..1, default 1)
  lut512(),
  cubeLut(),
  LUT('Amatorka', 'amatorka'),
  LUT('BleachBypass', 'bleach_bypass'),
  LUT('Candlelight', 'candlelight'),
  LUT('Celluloid', 'celluloid'),
  LUT('Coffee', 'coffee'),
  LUT('DropBlues', 'drop_blues'),
  LUT('EdgyAmber', 'edgy_amber'),
  LUT('FallColors', 'fall_colors'),
  LUT('FilmStock50', 'film_stock_50'),
  LUT('FoggyNight', 'foggy_night'),
  LUT('GoldenForest', 'golden_forest'),
  LUT('Greenish', 'greenish'),
  LUT('Kodak', 'kodak'),
  LUT('MissEtikate', 'miss_etikate'),
  LUT('RetroYellow', 'retro_yellow'),
  LUT('SoftElegance', 'soft_elegance'),
  LUT('SoftEleganceVariant', 'soft_elegance_variant'),
  // ---- LIGHT
  F1('Brightness', 'brightness', G_LIGHT, 0.5, -1, 1),
  F1('Contrast', 'contrast', G_LIGHT, 2, 0, 2),
  F1('Exposure', 'exposure', G_LIGHT, 1, -4, 4),
  F1('Gamma', 'gamma', G_LIGHT, 1, 0, 2),
  F1('HighlightsAndShadows', 'highlights_shadows', G_LIGHT, 0.25, 0, 2),
  new FilterSpec('Haze', 'haze', G_LIGHT, [0.2, 0], [fp('distance', -0.3, 0.3), fp('slope', -0.3, 0.3)]),
  new FilterSpec('WhiteBalance', 'white_balance', G_LIGHT, [7000, 100],
    [fp('temperature', 1000, 10000, 0), fp('tint', -100, 100, 2)]),
  new FilterSpec('Vignette', 'vignette', G_LIGHT, [0.3, 0.75, 0xFF000000],
    [fp('start', -2, 2), fp('end', -2, 2), cp('color')]),
  F1('AcesFilmicToneMapping', 'aces_filmic_tone_mapping', G_LIGHT, 1, -4, 4),
  F1('AcesHillToneMapping', 'aces_hill_tone_mapping', G_LIGHT, 1, -4, 4),
  F1('HableFilmicToneMapping', 'hable_filmic_tone_mapping', G_LIGHT, 1, -4, 4),
  F1('HejlBurgessToneMapping', 'heji_burgess_tone_mapping', G_LIGHT, 1, 0, 4),
  F1('LogarithmicToneMapping', 'logarithmic_tone_mapping', G_LIGHT, 1, 0, 4),
  // ---- ENHANCEMENT
  F1('Sharpen', 'sharpen', G_ENHANCEMENT, 1, -1, 1),
  F1('Unsharp', 'unsharp', G_ENHANCEMENT, 0.5, 0, 1),
  F1('Kuwahara', 'kuwahara', G_ENHANCEMENT, 9, 0, 10, 0),
  // ---- ARTISTIC
  F1('Sketch', 'sketch', G_ARTISTIC, 5, 3, 9, 0),
  new FilterSpec('Toon', 'toon', G_ARTISTIC, [0.2, 10], [fp('threshold', 0, 5), fp('quantizationLevels', 0, 100)]),
  // ---- EFFECTS
  F1('Emboss', 'emboss', G_EFFECTS, 1, 0, 4),
  F1('SobelEdgeDetection', 'sobel_edge', G_EFFECTS, 1, 1, 25, 0),
  F1('Threshold', 'luminance_threshold', G_EFFECTS, 128, 0, 255, 0),
  F1('Noise', 'noise', G_EFFECTS, 128, 0, 255, 0),
  F1('Grain', 'grain', G_EFFECTS, 0.75, 0, 2),
  // ---- BLUR
  new FilterSpec('GaussianBlur', 'gaussian_blur', G_BLUR, [25, 10, 3],
    [fp('radius', 0, 100, 0), fp('sigma', 1, 100), ep('edge_mode', EDGE_MODES)]),
  F1('BoxBlur', 'box_blur', G_BLUR, 10, 0, 100, 0),
  new FilterSpec('StackBlur', 'stack_blur', G_BLUR, [0.5, 10], [fp('scale', 0.1, 1), fp('radius', 0, 100, 0)]),
  new FilterSpec('FastBlur', 'fast_blur', G_BLUR, [0.5, 5], [fp('scale', 0.1, 1), fp('radius', 0, 100, 0)]),
  F1('MedianBlur', 'median_blur', G_BLUR, 10, 0, 100, 0),
  F1('TentBlur', 'tent_blur', G_BLUR, 10, 1, 300, 0),
  new FilterSpec('ZoomBlur', 'zoom_blur', G_BLUR, [0.5, 0.5, 5],
    [fp('blur_center_x', 0, 1), fp('blur_center_y', 0, 1), fp('blur_size', 0, 10)]),
  // ---- PIXELATION
  F1('Pixelation', 'pixelation', G_PIXELATION, 25, 5, 200),
  F1('CirclePixelation', 'circle_pixelation', G_PIXELATION, 24, 5, 200),
  F1('DiamondPixelation', 'diamond_pixelation', G_PIXELATION, 24, 10, 200),
  // ---- DISTORTION
  new FilterSpec('SwirlDistortion', 'swirl', G_DISTORTION, [0.5, 1, 0.5, 0.5],
    [fp('radius', 0, 1), fp('angle', -1, 1), fp('center_x', 0.01, 1), fp('center_y', 0.01, 1)]),
  new FilterSpec('BulgeDistortion', 'bulge', G_DISTORTION, [0.25, 0.5], [fp('radius', 0, 1), fp('scale', -1, 1)]),
  new FilterSpec('SphereRefraction', 'sphere_refraction', G_DISTORTION, [0.25, 0.71],
    [fp('radius', 0, 1), fp('refractive_index', 0, 1)]),
  new FilterSpec('GlassSphereRefraction', 'glass_sphere_refraction', G_DISTORTION, [0.25, 0.71],
    [fp('radius', 0, 1), fp('refractive_index', 0, 1)]),
  // ---- DITHERING
  F1('Halftone', 'halftone', G_DITHERING, 0.005, 0.001, 0.02, 4),
  new FilterSpec('Crosshatch', 'crosshatch', G_DITHERING, [0.01, 0.003],
    [fp('spacing', 0.001, 0.05, 4), fp('line_width', 0.001, 0.02, 4)]),
  new FilterSpec('FloydSteinbergDithering', 'floyd_steinberg_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('FalseFloydSteinbergDithering', 'false_floyd_steinberg_dithering', G_DITHERING, [200, 0],
    DITHER_PARAMS()),
  new FilterSpec('JarvisJudiceNinkeDithering', 'jarvis_judice_ninke_dithering', G_DITHERING, [200, 0],
    DITHER_PARAMS()),
  new FilterSpec('SierraDithering', 'sierra_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('TwoRowSierraDithering', 'two_row_sierra_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('SierraLiteDithering', 'sierra_lite_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('AtkinsonDithering', 'atkinson_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('StuckiDithering', 'stucki_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('BurkesDithering', 'burkes_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('LeftToRightDithering', 'left_to_right_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('RandomDithering', 'random_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('SimpleThresholdDithering', 'simple_threshold_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('BayerTwoDithering', 'bayer_two_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('BayerThreeDithering', 'bayer_three_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('BayerFourDithering', 'bayer_four_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
  new FilterSpec('BayerEightDithering', 'bayer_eight_dithering', G_DITHERING, [200, 0], DITHER_PARAMS()),
];

export function findSpec(id: string): FilterSpec | undefined {
  return FILTER_SPECS.find((s: FilterSpec) => s.id === id);
}

// UiFilter.Group.filters: the group's filters sorted by their (translated) title
export function groupFilters(group: number): FilterSpec[] {
  return FILTER_SPECS.filter((s: FilterSpec) => s.group === group)
    .sort((a: FilterSpec, b: FilterSpec) => a.title.localeCompare(b.title));
}

