// Port of core/settings SettingsGroup.kt + feature/settings components (titles, icons, keys, defaults).
// Keys are the DataStore keys of feature/settings/data/keys/SettingKeys.kt.
import { tr } from '../common/Strings';

export enum Kind {
  SWITCH,
  CLICK,
  SLIDER,
  CHOICE,
  TEXT,
  NIGHT_MODE,
  PICKER_MODE,
  SAVING_FOLDER
}

// how a CHOICE shows its options: a bottom sheet with a radio list, a segmented button row, or flow chips
export enum ChoiceStyle {
  SHEET,
  BUTTONS,
  CHIPS,
  // DataSelector (span 1, or DATA2 = 2 lanes expanded) with secondary selection
  DATA,
  DATA2
}

export class Opt {
  value: number;
  titleKey: string; // string resource key, or '=Text' for a literal title
  subKey: string;
  icon: string;

  constructor(value: number, titleKey: string, subKey: string = '', icon: string = '') {
    this.value = value;
    this.titleKey = titleKey;
    this.subKey = subKey;
    this.icon = icon;
  }

  get title(): string {
    return this.titleKey.startsWith('=') ? this.titleKey.substring(1) : tr(this.titleKey);
  }
}

// ScaleColorSpace.entries titles
const COLOR_SPACE_TITLES: string[] = ['Linear', 'sRGB', 'F32 sRGB', 'XYZ', 'LAB', 'LUV', 'Sigmoidal', 'F32 Rec.709',
  'F32 Gamma 2.2', 'F32 Gamma 2.8', 'LCH', 'Oklab sRGB', 'Oklab Rec.709', 'Oklab Gamma 2.2', 'Oklab Gamma 2.8',
  'Jzazbz sRGB', 'Jzazbz Rec.709', 'Jzazbz Gamma 2.2', 'Jzazbz Gamma 2.8'];

export class SItem {
  id: string = '';
  titleKey: string = '';
  subKey: string = '';
  icon: string = '';
  kind: Kind = Kind.CLICK;
  key: string = '';
  defB: boolean = false;
  defN: number = 0;
  defS: string = '';
  min: number = 0;
  max: number = 1;
  steps: number = 0; // number of stops between min and max (Compose Slider steps)
  suffix: string = '';
  decimals: number = 0;
  options: Opt[] = [];
  style: ChoiceStyle = ChoiceStyle.SHEET;
  container: string = ''; // 'primary' | 'secondary' | 'tertiary' (contact items)

  get title(): string {
    return tr(this.titleKey);
  }

  get subtitle(): string {
    return this.subKey.length > 0 ? tr(this.subKey) : '';
  }
}

export class SGroup {
  id: number;
  titleKey: string;
  icon: string;
  items: SItem[];
  initialState: boolean;

  constructor(id: number, titleKey: string, icon: string, items: SItem[], initialState: boolean) {
    this.id = id;
    this.titleKey = titleKey;
    this.icon = icon;
    this.items = items;
    this.initialState = initialState;
  }

  get title(): string {
    return tr(this.titleKey);
  }
}

function sw(id: string, title: string, sub: string, icon: string, key: string, def: boolean): SItem {
  const s = new SItem();
  s.id = id;
  s.titleKey = title;
  s.subKey = sub;
  s.icon = icon;
  s.kind = Kind.SWITCH;
  s.key = key;
  s.defB = def;
  return s;
}

function click(id: string, title: string, sub: string, icon: string, container: string = ''): SItem {
  const s = new SItem();
  s.id = id;
  s.titleKey = title;
  s.subKey = sub;
  s.icon = icon;
  s.kind = Kind.CLICK;
  s.container = container;
  return s;
}

function slider(id: string, title: string, icon: string, key: string, def: number, min: number, max: number,
  steps: number, suffix: string = '', decimals: number = 0): SItem {
  const s = new SItem();
  s.id = id;
  s.titleKey = title;
  s.icon = icon;
  s.kind = Kind.SLIDER;
  s.key = key;
  s.defN = def;
  s.min = min;
  s.max = max;
  s.steps = steps;
  s.suffix = suffix;
  s.decimals = decimals;
  return s;
}

function choice(id: string, title: string, icon: string, key: string, def: number, options: Opt[],
  style: ChoiceStyle = ChoiceStyle.SHEET, sub: string = ''): SItem {
  const s = new SItem();
  s.id = id;
  s.titleKey = title;
  s.subKey = sub;
  s.icon = icon;
  s.kind = Kind.CHOICE;
  s.key = key;
  s.defN = def;
  s.options = options;
  s.style = style;
  return s;
}

function text(id: string, title: string, icon: string, key: string, def: string): SItem {
  const s = new SItem();
  s.id = id;
  s.titleKey = title;
  s.icon = icon;
  s.kind = Kind.TEXT;
  s.key = key;
  s.defS = def;
  return s;
}

function special(id: string, kind: Kind, title: string, icon: string): SItem {
  const s = new SItem();
  s.id = id;
  s.kind = kind;
  s.titleKey = title;
  s.icon = icon;
  return s;
}

// ---- keys (SettingKeys.kt) ----
export const K_SAVE_FOLDER_URI = 'saveFolder';
export const K_SAVE_TO_ORIGINAL_FOLDER = 'SAVE_TO_ORIGINAL_FOLDER';
export const K_DELETE_ORIGINALS = 'DELETE_ORIGINALS_AFTER_SAVE';
export const K_RETURN_TO_EXTERNAL = 'RETURN_TO_EXTERNAL_APP_AFTER_SAVE';
export const K_IMAGE_MONET = 'imageMonet';
export const K_BORDER_WIDTH = 'borderWidth';
export const K_PRESETS = 'presets';
export const K_FAB_ALIGNMENT = 'alignment';
export const K_SHOW_UPDATE_DIALOG = 'showDialog';
export const K_EMOJI = 'emoji';
export const K_EMOJI_COUNT = 'em_count';
export const K_AUTO_CACHE_CLEAR = 'auto_clear';
export const K_CACHE_LIMIT = 'CACHE_AUTO_CLEAR_LIMIT_BYTES';
export const K_CACHE_INTERVAL = 'CACHE_AUTO_CLEAR_INTERVAL';
export const K_LAST_CACHE_CLEAR = 'LAST_CACHE_AUTO_CLEAR_TIMESTAMP_MILLIS';
export const K_SELECTED_FONT = 'SELECTED_FONT';
export const K_FONT_SCALE = 'font_scale';
export const K_ALLOW_BETAS = 'allow_betas';
export const K_CONTAINER_SHADOWS = 'ALLOW_SHADOWS_INSTEAD_OF_BORDERS';
export const K_LOCK_DRAW_ORIENTATION = 'LOCK_DRAW_ORIENTATION';
export const K_THEME_STYLE = 'THEME_STYLE';
export const K_BUTTON_SHADOWS = 'DRAW_BUTTON_SHADOWS';
export const K_FAB_SHADOWS = 'DRAW_FAB_SHADOWS';
export const K_SWITCH_SHADOWS = 'DRAW_SWITCH_SHADOWS';
export const K_SLIDER_SHADOWS = 'DRAW_SLIDER_SHADOWS';
export const K_APPBAR_SHADOWS = 'DRAW_APPBAR_SHADOWS';
export const K_COPY_TO_CLIPBOARD_MODE = 'COPY_TO_CLIPBOARD_MODE';
export const K_VIBRATION = 'VIBRATION_STRENGTH';
export const K_SCALE_MODE = 'IMAGE_SCALE_MODE';
export const K_MAGNIFIER = 'MAGNIFIER_ENABLED';
export const K_DRAW_BITMAP_BORDER = 'DRAW_BITMAP_BORDER';
export const K_EXIF_WIDGET_STATE = 'EXIF_WIDGET_INITIAL_STATE';
export const K_BRIGHTNESS_SCREENS = 'SCREENS_WITH_BRIGHTNESS_ENFORCEMENT';
export const K_CONFETTI = 'CONFETTI_ENABLED';
export const K_SECURE_MODE = 'SECURE_MODE';
export const K_RANDOM_EMOJIS = 'USE_RANDOM_EMOJIS';
export const K_ANIMATED_EMOJIS = 'USE_ANIMATED_EMOJIS';
export const K_ICON_SHAPE = 'ICON_SHAPE';
export const K_EMOJI_AS_PRIMARY = 'USE_EMOJI_AS_PRIMARY_COLOR';
export const K_DRAG_HANDLE_WIDTH = 'DRAG_HANDLE_WIDTH';
export const K_CONFETTI_TYPE = 'CONFETTI_TYPE';
export const K_CONFETTI_HARMONIZER = 'CONFETTI_HARMONIZER';
export const K_CONFETTI_LEVEL = 'CONFETTI_HARMONIZATION_LEVEL';
export const K_SKIP_PICKING = 'SKIP_IMAGE_PICKER';
export const K_GENERATE_PREVIEWS = 'GENERATE_PREVIEWS';
export const K_SHEET_GESTURES = 'ENABLE_SHEET_GESTURES';
export const K_SHEET_NESTED_SCROLL = 'SHEET_NESTED_SCROLL';
export const K_SETTINGS_IN_LANDSCAPE = 'SHOW_SETTINGS_IN_LANDSCAPE';
export const K_FULLSCREEN_SETTINGS = 'USE_FULLSCREEN_SETTINGS';
export const K_COLLAPSIBLE_GROUPS = 'ALLOW_COLLAPSING_SETTINGS_GROUPS';
export const K_SWITCH_TYPE = 'SWITCH_TYPE';
export const K_DRAW_LINE_WIDTH = 'DEFAULT_DRAW_LINE_WIDTH';
export const K_EDIT_INSTEAD_OF_PREVIEW = 'OPEN_EDIT_INSTEAD_OF_PREVIEW';
export const K_PRESETS_BY_TEXT = 'CAN_ENTER_PRESETS_BY_TEXT_FIELD';
export const K_COLOR_BLIND = 'COLOR_BLIND_TYPE';
export const K_LINK_PREVIEW = 'IS_LINK_PREVIEW_ENABLED';
export const K_DRAW_COLOR = 'DEFAULT_DRAW_COLOR';
export const K_DRAW_PATH_MODE = 'DEFAULT_DRAW_PATH_MODE';
export const K_RESIZE_TYPE = 'DEFAULT_RESIZE_TYPE';
export const K_SYSTEM_BARS = 'SYSTEM_BARS_VISIBILITY';
export const K_BARS_BY_SWIPE = 'IS_SYSTEM_BARS_VISIBLE_BY_SWIPE';
export const K_COMPACT_SELECTORS = 'USE_COMPACT_SELECTORS_LAYOUT';
export const K_SLIDER_TYPE = 'SLIDER_TYPE';
export const K_CENTER_DIALOG_BUTTONS = 'CENTER_ALIGN_DIALOG_BUTTONS';
export const K_FAST_SETTINGS_SIDE = 'FAST_SETTINGS_SIDE';
export const K_GROUP_VISIBILITY = 'SETTINGS_GROUP_VISIBILITY';
export const K_CUSTOM_FONTS = 'CUSTOM_FONTS';
export const K_BG_FOR_NA_FORMATS = 'BACKGROUND_COLOR_FOR_NA_FORMATS';
export const K_SCALE_COLOR_SPACE = 'IMAGE_SCALE_COLOR_SPACE';
export const K_ADD_PRESET_TO_NAME = 'ADD_PRESET_TO_FILENAME';
export const K_ADD_SCALE_MODE_TO_NAME = 'ADD_SCALE_MODE_TO_FILENAME';
export const K_SKIP_IF_LARGER = 'ALLOW_SKIP_IF_LARGER';
export const K_DEFAULT_QUALITY = 'DEFAULT_QUALITY';
export const K_DEFAULT_FORMAT = 'DEFAULT_IMAGE_FORMAT';
export const K_SHAPES_TYPE = 'SHAPES_TYPE_NEW';
export const K_SHAPE_THROTTLE = 'SHAPE_BY_INTERACTION_THROTTLE';
export const K_FILENAME_PATTERN = 'FILENAME_PATTERN';
export const K_FILENAME_BEHAVIOR = 'FILENAME_BEHAVIOR';
export const K_FLING_TYPE = 'FLING_TYPE';
export const K_HIDDEN_FOR_SHARE = 'HIDDEN_FOR_SHARE_SCREENS';
export const K_KEEP_DATE_TIME = 'KEEP_DATE_TIME';
export const K_ALWAYS_CLEAR_EXIF = 'ALWAYS_CLEAR_EXIF';
export const K_ADD_ITB_METADATA = 'ADD_IMAGETOOLBOX_METADATA';
export const K_BG_FOR_ALPHA_FORMATS = 'ENABLE_BACKGROUND_COLOR_FOR_ALPHA_FORMATS';
export const K_MOTION_SCALE = 'MOTION_DURATION_SCALE';
export const K_MARKUP_TEXT_DEFAULTS = 'MARKUP_LAYER_TEXT_DEFAULTS';
export const K_ALLOW_CRASHLYTICS = 'allow_crashlytics';
export const K_ALLOW_ANALYTICS = 'allow_analytics';
export const K_RAW_EMBEDDED_PREVIEW = 'RAW_USE_EMBEDDED_PREVIEW';
export const K_RAW_WB = 'RAW_WHITE_BALANCE';
export const K_RAW_COLOR_SPACE = 'RAW_OUTPUT_COLOR_SPACE';
export const K_RAW_HL_RECOVERY = 'RAW_HIGHLIGHT_RECOVERY_TYPE';
export const K_RAW_EXPOSURE = 'RAW_EXPOSURE_COMPENSATION';
export const K_RAW_HL_PRESERVATION = 'RAW_HIGHLIGHT_PRESERVATION';
export const K_RAW_AUTO_BRIGHTNESS = 'RAW_AUTO_BRIGHTNESS';
export const K_RAW_DEMOSAIC = 'RAW_DEMOSAIC_QUALITY';
export const K_RAW_HALF_SIZE = 'RAW_HALF_SIZE';
export const K_RAW_APPLY_ORIENTATION = 'RAW_APPLY_ORIENTATION';

// cache auto clear limits (CacheAutoClearLimitSettingItem: CacheLimits)
export const CACHE_LIMITS_MB: number[] = [20, 50, 100, 250, 500, 1024, 2048];
export const CACHE_INTERVAL_KEYS: string[] = ['on_app_launch', 'day', 'week', 'month'];

// HarmonyOS port: the RAW development group (26) is hidden in Settings as a stopgap. Upstream applies these values
// in its native raw-coder decoder; the port has no RAW decoder, so the switches and sliders would change nothing.
// The group and its RAW_* keys stay defined below: set this to true once a RAW decoder reads them.
export const RAW_DEVELOPMENT_AVAILABLE: boolean = false;

export const SETTINGS_GROUPS: SGroup[] = [
  new SGroup(0, 'contact_me', 'Rounded.MobileCast', [
    click('Author', 'app_developer', 'app_developer_nick', 'Outlined.Forum', 'secondary'),
    click('SendLogs', 'send_logs', 'send_logs_sub', 'Outlined.MobileShare', 'mixed'),
  ], true),
  new SGroup(1, 'customization', 'Rounded.DesignServices', [
    click('ColorScheme', 'color_scheme', 'pick_accent_color', 'Outlined.PaletteBox'),
    sw('DynamicColors', 'dynamic_colors', 'dynamic_colors_sub', 'Rounded.FormatColorFill', 'dynamicColors', true),
    sw('AmoledMode', 'amoled_mode', 'amoled_mode_sub', 'Outlined.Brightness4', 'amoledMode', false),
    click('IconShape', 'icon_shape', 'icon_shape_sub', 'Outlined.FormatShapes'),
  ], true),
  new SGroup(2, 'secondary_customization', 'TwoTone.DesignServices', [
    choice('ColorBlindScheme', 'color_blind_scheme', 'Outlined.Visibility', K_COLOR_BLIND, -1, [
      new Opt(-1, 'not_use_color_blind_scheme', 'not_use_color_blind_scheme_sub'),
      new Opt(0, 'protonomaly', 'protanomaly_sub'),
      new Opt(1, 'deutaromaly', 'deuteranomaly_sub'),
      new Opt(2, 'tritonomaly', 'tritanomaly_sub'),
      new Opt(3, 'protanopia', 'protanopia_sub'),
      new Opt(4, 'deuteranopia', 'deuteranopia_sub'),
      new Opt(5, 'tritanopia', 'tritanopia_sub'),
      new Opt(6, 'achromatomaly', 'achromatomaly_sub'),
      new Opt(7, 'achromatopsia', 'achromatopsia_sub'),
    ]),
    sw('AllowImageMonet', 'allow_image_monet', 'allow_image_monet_sub', 'Outlined.WaterDrop', K_IMAGE_MONET, true),
    slider('BorderThickness', 'border_thickness', 'Rounded.BorderStyle', K_BORDER_WIDTH, 0, 0, 1.5, 14, ' Dp', 1),
    text('MainScreenTitle', 'main_screen_title', 'Rounded.Title', 'MAIN_SCREEN_TITLE', ''),
  ], false),
  new SGroup(4, 'night_mode', 'Rounded.Routine', [
    special('NightMode', Kind.NIGHT_MODE, 'night_mode', 'Rounded.Routine'),
  ], false),
  new SGroup(3, 'layout', 'Rounded.MobileLayout', [
    choice('SwitchType', 'switch_type', 'Outlined.ToggleOn', K_SWITCH_TYPE, 1, [
      new Opt(0, 'material_you', 'material_you_switch_sub', 'Outlined.MaterialDesign'),
      new Opt(1, 'compose', 'compose_switch_sub', 'Outlined.Cube'),
      new Opt(2, 'pixel_switch', 'use_pixel_switch_sub', 'Rounded.Android'),
      new Opt(3, 'fluent_switch', 'fluent_switch_sub', 'Rounded.Windows'),
      new Opt(4, 'cupertino_switch', 'cupertino_switch_sub', 'Rounded.IOS'),
      new Opt(5, 'liquid_glass', 'liquid_glass_sub', 'Rounded.Water'),
      new Opt(6, 'hyper_os', 'hyper_os_sub', 'Outlined.HyperOS'),
      new Opt(7, 'one_ui', 'one_ui_sub', 'Outlined.SamsungLetter'),
    ]),
    choice('SliderType', 'slider_type', 'Rounded.Slider', K_SLIDER_TYPE, 1, [
      new Opt(0, 'material_you', 'material_you_slider_sub', 'Outlined.MaterialDesign'),
      new Opt(1, 'fancy', 'fancy_sub', 'Rounded.AutoAwesome'),
      new Opt(2, 'material_2', 'material_2_sub', 'Rounded.Android'),
      new Opt(3, 'hyper_os', 'hyper_os_sub', 'Outlined.HyperOS'),
    ]),
    choice('ShapeType', 'shapes_type', 'Rounded.RoundedCorner', K_SHAPES_TYPE, 0, [
      new Opt(0, 'rounded', 'rounded_shapes_sub'),
      new Opt(1, 'cut', 'cut_shapes_sub'),
      new Opt(2, 'squircle', 'squircle_shapes_sub'),
      new Opt(3, 'smooth', 'smooth_shapes_sub'),
      new Opt(4, 'wavy', 'wavy_shapes_sub'),
      new Opt(5, 'scoop', 'scoop_shapes_sub'),
      new Opt(6, 'notch', 'notch_shapes_sub'),
    ]),
    slider('CornersSize', 'corners_size', 'Rounded.Percent', 'SHAPES_STRENGTH', 1, 0, 2, 0, '', 2),
    slider('ShapeByInteractionThrottle', 'shape_by_interaction_throttle', 'Outlined.Timelapse', K_SHAPE_THROTTLE,
      200, 0, 500, 0, ' ms'),
    choice('FlingType', 'fling_type', 'Rounded.Animation', K_FLING_TYPE, 0, [
      new Opt(0, 'android_native', 'android_native_sub'),
      new Opt(1, 'smooth', 'smooth_sub'),
      new Opt(2, 'ios_style', 'ios_style_sub'),
      new Opt(3, 'smooth_curve', 'smooth_curve_sub'),
      new Opt(4, 'quick_stop', 'quick_stop_sub'),
      new Opt(5, 'bouncy', 'bouncy_sub'),
      new Opt(6, 'floaty', 'floaty_sub'),
      new Opt(7, 'snappy', 'snappy_sub'),
      new Opt(8, 'ultra_smooth', 'ultra_smooth_sub'),
      new Opt(9, 'adaptive', 'adaptive_sub'),
      new Opt(10, 'accessibility_aware', 'accessibility_aware_sub'),
      new Opt(11, 'reduced_motion', 'reduced_motion_sub'),
    ]),
    slider('MotionDurationScale', 'motion_duration_scale', 'Outlined.MotionPlay', K_MOTION_SCALE, 1, 0, 5, 19, 'x',
      2),
    sw('UseCompactSelectors', 'compact_selectors', 'compact_selectors_sub', 'Rounded.FullscreenExit',
      K_COMPACT_SELECTORS, false),
    slider('DragHandleWidth', 'drag_handle_width', 'Rounded.DragHandle', K_DRAG_HANDLE_WIDTH, 64, 0, 128, 0, ' Dp'),
    sw('CenterAlignDialogButtons', 'center_align_dialog_buttons', 'center_align_dialog_buttons_sub',
      'Outlined.PictureInPictureCenter', K_CENTER_DIALOG_BUTTONS, false),
    choice('FabAlignment', 'fab_alignment', 'Rounded.AlignVerticalCenter', K_FAB_ALIGNMENT, 1, [
      new Opt(0, 'start'), new Opt(1, 'center'), new Opt(2, 'end'),
    ], ChoiceStyle.BUTTONS),
  ], false),
  new SGroup(23, 'emoji', 'Rounded.Cool', [
    click('Emoji', 'emoji', 'emoji_sub', 'Outlined.Cool'),
    slider('EmojisCount', 'emojis_count', 'Outlined.EmojiMultiple', K_EMOJI_COUNT, 1, 1, 5, 3),
    sw('UseAnimatedEmojis', 'animated_emojis', 'animated_emojis_sub', 'Outlined.MotionMode', K_ANIMATED_EMOJIS, true),
    sw('UseRandomEmojis', 'random_emojis', 'random_emojis_sub', 'Outlined.Casino', K_RANDOM_EMOJIS, false),
  ], false),
  new SGroup(24, 'confetti', 'Rounded.Celebration', [
    sw('Confetti', 'confetti', 'confetti_sub', 'Outlined.Celebration', K_CONFETTI, true),
    choice('ConfettiHarmonizer', 'harmonization_color', 'Outlined.Palette', K_CONFETTI_HARMONIZER, 1, [
      new Opt(1, 'primary'), new Opt(2, 'secondary'), new Opt(3, 'tertiary'), new Opt(0, 'custom'),
    ], ChoiceStyle.CHIPS),
    slider('ConfettiHarmonizationLevel', 'harmonization_level', 'Outlined.Exercise', K_CONFETTI_LEVEL, 0.5, 0, 1, 0,
      '', 2),
    choice('ConfettiType', 'confetti_type', 'Outlined.Celebration', K_CONFETTI_TYPE, 0, [
      new Opt(0, 'defaultt'), new Opt(1, 'festive'), new Opt(2, 'explode'), new Opt(3, 'rain'),
      new Opt(4, 'side'), new Opt(5, 'corners'), new Opt(6, 'app_name'),
    ], ChoiceStyle.CHIPS),
  ], false),
  new SGroup(5, 'shadows', 'Outlined.Shadow', [
    sw('ContainerShadows', 'containers_shadow', 'containers_shadow_sub', 'Outlined.ViewComfy', K_CONTAINER_SHADOWS,
      true),
    sw('AppBarShadows', 'app_bars_shadow', 'app_bars_shadow_sub', 'Rounded.HorizontalSplit', K_APPBAR_SHADOWS, true),
    sw('ButtonShadows', 'buttons_shadow', 'buttons_shadow_sub', 'Outlined.Gamepad', K_BUTTON_SHADOWS, true),
    sw('FABShadows', 'fabs_shadow', 'fabs_shadow_sub', 'Outlined.FabCorner', K_FAB_SHADOWS, true),
    sw('SwitchShadows', 'switches_shadow', 'switches_shadow_sub', 'Outlined.ToggleOff', K_SWITCH_SHADOWS, true),
    sw('SliderShadows', 'sliders_shadow', 'sliders_shadow_sub', 'Rounded.Slider', K_SLIDER_SHADOWS, true),
  ], false),
  new SGroup(21, 'vibration', 'Rounded.MobileVibrate', [
    slider('VibrationStrength', 'vibration_strength', 'Outlined.Exercise', K_VIBRATION, 1, 0, 2, 1),
  ], false),
  new SGroup(22, 'screen', 'Rounded.Mobile', [
    click('BrightnessEnforcement', 'brightness_enforcement', '', 'Outlined.BrightnessHigh'),
    sw('SecureMode', 'secure_mode', 'secure_mode_sub', 'Rounded.Security', K_SECURE_MODE, false),
    choice('SystemBarsVisibility', 'system_bars_visibility', 'Outlined.TelevisionAmbientLight', K_SYSTEM_BARS, 0, [
      new Opt(0, 'auto'), new Opt(1, 'show_all'), new Opt(2, 'hide_all'), new Opt(3, 'hide_nav_bar'),
      new Opt(4, 'hide_status_bar'),
    ], ChoiceStyle.CHIPS),
    sw('ShowSystemBarsBySwipe', 'show_system_bars_by_swipe', 'show_system_bars_by_swipe_sub',
      'Outlined.SwipeVertical', K_BARS_BY_SWIPE, true),
  ], false),
  new SGroup(6, 'text', 'Outlined.Glyphs', [
    click('ChangeLanguage', 'language', '', 'Rounded.Language'),
    click('ChangeFont', 'font', '', 'Rounded.FontFamily'),
    slider('FontScale', 'font_scale', 'Rounded.TextFields', K_FONT_SCALE, 1, 0.45, 1.5, 20, '', 2),
  ], false),
  new SGroup(25, 'behavior', 'Rounded.Psychology', [
    sw('SkipFilePicking', 'skip_file_picking', 'skip_file_picking_sub', 'Outlined.SkipNext', K_SKIP_PICKING, false),
    sw('ReturnToExternalAppAfterSave', 'return_to_external_app_after_save', 'return_to_external_app_after_save_sub',
      'Outlined.DoorBack', K_RETURN_TO_EXTERNAL, false),
    sw('AllowSkipIfLarger', 'allow_skip_if_larger', 'allow_skip_if_larger_sub', 'Outlined.NextPlan',
      K_SKIP_IF_LARGER, false),
    click('ToolsHiddenForShare', 'hidden_for_share', '', 'Outlined.ShareOff'),
    sw('EnableToolExitConfirmation', 'tool_exit_confirmation', 'tool_exit_confirmation_sub', 'Outlined.SaveConfirm',
      'ENABLE_TOOL_EXIT_CONFIRMATION', true),
    sw('EnableBackgroundColorForAlphaFormats', 'background_color_for_alpha_formats',
      'background_color_for_alpha_formats_sub', 'Outlined.Gradient', K_BG_FOR_ALPHA_FORMATS, false),
    sw('ShowSettingsInLandscape', 'show_settings_in_landscape', 'show_settings_in_landscape_sub',
      'Outlined.MobileLandscape', K_SETTINGS_IN_LANDSCAPE, true),
    sw('UseFullscreenSettings', 'fullscreen_settings', 'fullscreen_settings_sub', 'Rounded.Fullscreen',
      K_FULLSCREEN_SETTINGS, false),
    sw('AllowCollapsingSettingsGroups', 'collapsible_settings_groups', 'collapsible_settings_groups_sub',
      'Rounded.KeyboardArrowDown', K_COLLAPSIBLE_GROUPS, false),
    choice('FastSettingsSide', 'fast_settings_side', 'Outlined.SettingsTimelapse', K_FAST_SETTINGS_SIDE, 1, [
      new Opt(2, 'start'), new Opt(1, 'end'),
    ], ChoiceStyle.BUTTONS, 'fast_settings_side_sub'),
    sw('OpenEditInsteadOfPreview', 'open_edit_instead_of_preview', 'open_edit_instead_of_preview_sub',
      'Rounded.EditAlt', K_EDIT_INSTEAD_OF_PREVIEW, false),
    choice('SnowfallMode', 'snowfall_mode', 'Outlined.Snowflake', 'SNOWFALL_MODE', 0, [
      new Opt(0, 'auto'), new Opt(1, 'enabled'), new Opt(2, 'disabled'),
    ], ChoiceStyle.BUTTONS),
    sw('EnableLinksPreview', 'links_preview', 'links_preview_sub', 'Rounded.Link', K_LINK_PREVIEW, true),
    sw('GeneratePreviews', 'generate_previews', 'generate_previews_sub', 'Outlined.Preview', K_GENERATE_PREVIEWS,
      true),
    sw('EnableSheetGestures', 'sheet_gestures', 'sheet_gestures_sub', 'Outlined.SwipeDown', K_SHEET_GESTURES, false),
    sw('SheetNestedScroll', 'sheet_nested_scroll', 'sheet_nested_scroll_sub', 'Outlined.TiltArrowDown',
      K_SHEET_NESTED_SCROLL, false),
  ], false),
  new SGroup(7, 'tools_arrangement', 'Rounded.ResponsiveLayout', [
    click('ScreenOrder', 'order', 'order_sub', 'Rounded.FormatLineSpacing'),
    sw('ShowToolsHistory', 'show_recent_tools', 'show_recent_tools_sub', 'Rounded.History', 'SHOW_TOOLS_HISTORY',
      true),
    sw('ScreenSearch', 'search_option', 'search_option_sub', 'Outlined.LayersSearchOutline', 'SCREEN_SEARCH_ENABLED',
      false),
    sw('EnableLauncherMode', 'launcher_mode', 'launcher_mode_sub', 'Outlined.Apps', 'IS_LAUNCHER_MODE', false),
    sw('GroupOptions', 'group_tools_by_type', 'group_tools_by_type_sub', 'Outlined.BatchPrediction', 'group_options',
      true),
    sw('FavoriteToolsInGroupedMode', 'favorite_tools_in_grouped_mode', 'favorite_tools_in_grouped_mode_sub',
      'Outlined.Bookmark', 'SHOW_FAVORITE_TOOLS_IN_GROUPED_MODE', false),
    sw('ShowFavoriteAsLast', 'show_favorite_as_last', 'show_favorite_as_last_sub', 'Outlined.LastPage',
      'SHOW_FAVORITE_AS_LAST', false),
  ], false),
  new SGroup(8, 'presets', 'Rounded.LabelPercent', [
    click('Presets', 'values', '', 'Rounded.HashTag'),
    sw('CanEnterPresetsByTextField', 'allow_enter_by_text_field', 'allow_enter_by_text_field_sub', 'Rounded.WrapText',
      K_PRESETS_BY_TEXT, false),
  ], false),
  new SGroup(9, 'default_values', 'Rounded.SquareFoot', [
    click('DefaultScaleMode', 'scale_mode', '', 'Outlined.FitScreen'),
    choice('DefaultColorSpace', 'tag_color_space', 'Outlined.Palette', K_SCALE_COLOR_SPACE, 0,
      COLOR_SPACE_TITLES.map((t: string, i: number) => new Opt(i, `=${t}`)), ChoiceStyle.DATA2),
    click('DefaultImageFormat', 'image_format', '', 'Outlined.ImageFormat'),
    slider('DefaultQuality', 'quality', 'Outlined.ShineDiamond', K_DEFAULT_QUALITY, 100, 1, 100, 98, ' %'),
    choice('DefaultResizeType', 'resize_type', 'Outlined.PhotoSizeSelectLarge', K_RESIZE_TYPE, 0, [
      new Opt(0, 'explicit'), new Opt(1, 'flexible'), new Opt(2, 'crop'), new Opt(3, 'fit'),
    ], ChoiceStyle.BUTTONS),
    click('MarkupLayerTextDefaults', 'markup_layers', 'markup_layer_text_defaults_sub', 'Outlined.TextSticky'),
  ], false),
  new SGroup(26, 'raw_development', 'Rounded.Raw', [
    sw('RawUseEmbeddedPreview', 'raw_use_embedded_preview', 'raw_use_embedded_preview_sub', 'Outlined.Preview',
      K_RAW_EMBEDDED_PREVIEW, false),
    choice('RawWhiteBalance', 'white_balance', 'Outlined.Thermostat', K_RAW_WB, 0, [
      new Opt(0, 'camera'), new Opt(1, 'auto'), new Opt(2, 'raw_white_balance_daylight'),
      new Opt(3, 'custom'),
    ], ChoiceStyle.DATA),
    // RawWhiteBalance.Custom multipliers (shown while Custom is selected)
    slider('RawWbRed', 'raw_white_balance_red', 'Outlined.Thermostat', 'RAW_WHITE_BALANCE_RED', 1, 0.1, 4, 38, '', 2),
    slider('RawWbGreen', 'raw_white_balance_green', 'Outlined.Thermostat', 'RAW_WHITE_BALANCE_GREEN', 1, 0.1, 4, 38,
      '', 2),
    slider('RawWbBlue', 'raw_white_balance_blue', 'Outlined.Thermostat', 'RAW_WHITE_BALANCE_BLUE', 1, 0.1, 4, 38, '',
      2),
    slider('RawWbSecondGreen', 'raw_white_balance_second_green', 'Outlined.Thermostat',
      'RAW_WHITE_BALANCE_SECOND_GREEN', 1, 0.1, 4, 38, '', 2),
    choice('RawOutputColorSpace', 'raw_output_color_space', 'Outlined.Palette', K_RAW_COLOR_SPACE, 0, [
      new Opt(0, '=sRGB'), new Opt(1, 'raw_color_space_adobe_rgb'), new Opt(2, 'raw_color_space_wide_gamut_rgb'),
      new Opt(3, 'raw_color_space_pro_photo_rgb'), new Opt(4, '=CIE XYZ'), new Opt(5, '=ACES'),
    ], ChoiceStyle.DATA),
    choice('RawHighlightRecovery', 'raw_highlight_recovery', 'Outlined.Highlight', K_RAW_HL_RECOVERY, 0, [
      new Opt(0, 'clip'), new Opt(1, 'raw_highlight_recovery_unclip'), new Opt(2, 'raw_highlight_recovery_blend'),
      new Opt(3, 'raw_highlight_recovery_reconstruct'),
    ], ChoiceStyle.DATA),
    slider('RawReconstructionLevel', 'raw_highlight_reconstruction_level', 'Outlined.Highlight',
      'RAW_HIGHLIGHT_RECONSTRUCTION_LEVEL', 5, 3, 9, 5, '', 0),
    slider('RawExposureCompensation', 'raw_exposure_compensation', 'Outlined.Exposure', K_RAW_EXPOSURE, 0, -2, 3, 0,
      ' EV', 2),
    slider('RawHighlightPreservation', 'raw_highlight_preservation', 'Outlined.Highlight', K_RAW_HL_PRESERVATION, 0,
      0, 1, 0, '', 2),
    sw('RawAutoBrightness', 'raw_auto_brightness', 'raw_auto_brightness_sub', 'Outlined.BrightnessAuto',
      K_RAW_AUTO_BRIGHTNESS, true),
    slider('RawBrightness', 'raw_brightness', 'Outlined.BrightnessAuto', 'RAW_BRIGHTNESS', 1, 0.1, 4, 38, '', 2),
    choice('RawDemosaicQuality', 'raw_demosaic_quality', 'Outlined.QualityHigh', K_RAW_DEMOSAIC, 3, [
      new Opt(0, 'raw_demosaic_linear'), new Opt(1, '=VNG'), new Opt(2, '=PPG'),
      new Opt(3, '=AHD'), new Opt(4, '=DCB'), new Opt(5, '=DHT'),
      new Opt(6, '=AAHD'),
    ], ChoiceStyle.DATA),
    sw('RawHalfSize', 'raw_half_size', 'raw_half_size_sub', 'Outlined.PhotoSizeSelectSmall', K_RAW_HALF_SIZE, false),
    sw('RawApplyOrientation', 'raw_apply_orientation', 'raw_apply_orientation_sub', 'Rounded.ScreenRotationAlt',
      K_RAW_APPLY_ORIENTATION, true),
  ], false),
  new SGroup(10, 'draw', 'Rounded.Draw', [
    sw('LockDrawOrientation', 'lock_draw_orientation', 'lock_draw_orientation_sub', 'Outlined.MobileRotateLock',
      K_LOCK_DRAW_ORIENTATION, false),
    slider('DefaultDrawLineWidth', 'default_line_width', 'Rounded.LineWeight', K_DRAW_LINE_WIDTH, 20, 1, 100, 0,
      ' Pt'),
    click('DefaultDrawColor', 'default_draw_color', '', 'Outlined.Palette'),
    click('DefaultDrawPathMode', 'default_draw_path_mode', '', 'Outlined.Draw'),
    sw('Magnifier', 'magnifier', 'magnifier_sub', 'Outlined.ZoomIn', K_MAGNIFIER, false),
    sw('DrawBitmapBorder', 'draw_bitmap_border', 'draw_bitmap_border_sub', 'Outlined.FilterFrames',
      K_DRAW_BITMAP_BORDER, true),
  ], false),
  new SGroup(11, 'exif', 'Rounded.Exif', [
    sw('AlwaysClearExif', 'always_clear_exif', 'always_clear_exif_sub', 'Outlined.DeleteSweep', K_ALWAYS_CLEAR_EXIF,
      false),
    sw('ExifWidgetInitialState', 'force_exif_widget_initial_value', 'force_exif_widget_initial_value_sub',
      'Rounded.DataSaverOff', K_EXIF_WIDGET_STATE, false),
    sw('KeepDateTime', 'keep_date_time', 'keep_date_time_sub', 'Outlined.AccessTime', K_KEEP_DATE_TIME, false),
    sw('AddImageToolboxMetadata', 'add_imagetoolbox_metadata', 'add_imagetoolbox_metadata_sub', 'Outlined.Info',
      K_ADD_ITB_METADATA, false),
  ], false),
  new SGroup(12, 'folder', 'Rounded.FolderOpen', [
    special('SavingFolder', Kind.SAVING_FOLDER, 'folder', 'Outlined.FolderSpecial'),
    sw('SaveToOriginalFolder', 'save_to_original_folder', 'save_to_original_folder_sub', 'Outlined.FolderOpen',
      K_SAVE_TO_ORIGINAL_FOLDER, false),
    sw('DeleteOriginalsAfterSave', 'delete_originals_after_save', 'delete_originals_after_save_sub',
      'Outlined.Delete', K_DELETE_ORIGINALS, false),
    click('OneTimeSaveLocation', 'one_time_save_location', 'one_time_save_location_sub', 'Rounded.LocationSearching'),
  ], false),
  new SGroup(13, 'filename', 'Rounded.Description', [
    text('FilenamePrefix', 'prefix', 'Filled.Prefix', 'filename', 'ResizedImage'),
    text('FilenameSuffix', 'suffix', 'Filled.Suffix', 'FILENAME_SUFFIX', ''),
    click('FilenamePattern', 'filename_format', '', 'Outlined.Description'),
    sw('AddFileSize', 'add_file_size', 'add_file_size_sub', 'Outlined.ScaleUnbalanced', 'add_size', false),
    sw('AddOriginalFilename', 'add_original_filename', 'add_original_filename_sub', 'Outlined.Difference',
      'ADD_ORIGINAL_NAME', false),
    sw('ReplaceSequenceNumber', 'replace_sequence_number', 'replace_sequence_number_sub', 'Filled.Numeric',
      'ADD_SEQ_NUM', true),
    sw('AddTimestampToFilename', 'add_timestamp', 'add_timestamp_sub', 'Outlined.Timer', 'ADD_TIMESTAMP_TO_FILENAME',
      true),
    sw('UseFormattedFilenameTimestamp', 'formatted_timestamp', 'formatted_timestamp_sub', 'Rounded.FormatParagraph',
      'USE_FORMATTED_TIMESTAMP', true),
    sw('AddPresetToFilename', 'add_preset_to_filename', 'add_preset_to_filename_sub', 'Outlined.LabelPercent',
      K_ADD_PRESET_TO_NAME, false),
    sw('AddImageScaleModeToFilename', 'add_image_scale_mode_to_filename', 'add_image_scale_mode_to_filename_sub',
      'Outlined.FitScreen', K_ADD_SCALE_MODE_TO_NAME, false),
    sw('OverwriteFiles', 'overwrite_files', 'overwrite_files_sub', 'Outlined.FileReplace', 'OVERWRITE_FILES', false),
    sw('ChecksumAsFilename', 'checksum_as_filename', 'checksum_as_filename_sub', 'Rounded.HashTag',
      'FILENAME_BEHAVIOR', false),
    sw('RandomizeFilename', 'randomize_filename', 'randomize_filename_sub', 'Rounded.Symbol', 'RANDOMIZE_FILENAME',
      false),
  ], false),
  new SGroup(20, 'clipboard', 'Rounded.ClipboardFile', [
    sw('AutoPinClipboard', 'auto_pin', 'auto_pin_sub', 'Outlined.PushPin', 'AUTO_PIN_CLIPBOARD', false),
    sw('AutoPinClipboardOnlyClip', 'only_clip', 'only_clip_sub', 'Outlined.SaveAs', 'AUTO_PIN_ONLY_CLIP', false),
    sw('AllowAutoClipboardPaste', 'auto_paste', 'auto_paste_sub', 'Rounded.ContentPasteGo', 'ALLOW_AUTO_PASTE', false),
  ], false),
  new SGroup(14, 'storage', 'Rounded.Database', [
    click('ClearCache', 'cache_size', '', 'Outlined.Memory'),
    sw('AutoCacheClear', 'auto_cache_clearing', 'auto_cache_clearing_sub', 'Outlined.AutoDelete', K_AUTO_CACHE_CLEAR,
      false),
    slider('CacheAutoClearLimit', 'cache_auto_clear_limit', 'Outlined.Speed', K_CACHE_LIMIT, 0, 0,
      CACHE_LIMITS_MB.length - 1, CACHE_LIMITS_MB.length - 2),
    choice('CacheAutoClearInterval', 'cache_auto_clear_interval', 'Outlined.AvTimer', K_CACHE_INTERVAL, 0, [
      new Opt(0, 'cache_auto_clear_on_app_launch'), new Opt(1, 'cache_auto_clear_after_day'),
      new Opt(2, 'cache_auto_clear_after_week'), new Opt(3, 'cache_auto_clear_after_month'),
    ], ChoiceStyle.SHEET),
  ], false),
  new SGroup(15, 'image_source', 'Rounded.ImageSearch', [
    special('ImagePickerMode', Kind.PICKER_MODE, 'image_source', 'Rounded.ImageSearch'),
  ], false),
  new SGroup(16, 'backup_and_restore', 'Rounded.HardDrive', [
    click('Backup', 'backup', 'backup_sub', 'Outlined.UploadFile'),
    click('Restore', 'restore', 'restore_sub', 'Outlined.DownloadFile'),
    click('Reset', 'reset', 'reset_settings_sub', 'Rounded.RestartAlt', 'error'),
  ], false),
  new SGroup(18, 'updates', 'Rounded.MobileArrowDown', [
    sw('AutoCheckUpdates', 'check_updates', 'check_updates_sub', 'Outlined.ReleaseAlert', K_SHOW_UPDATE_DIALOG, false),
    sw('AllowBetas', 'allow_betas', 'allow_betas_sub', 'Rounded.Beta', K_ALLOW_BETAS, false),
    click('CheckUpdatesButton', 'check_for_updates', '', 'Outlined.SyncArrowDown', 'mixedFull'),
  ], false),
  new SGroup(19, 'about_app', 'Rounded.Info', [
    click('CurrentVersionCode', 'version', '', 'Outlined.Verified'),
    click('AppUsageStatistics', 'usage_statistics', 'usage_statistics_sub', 'Outlined.FinanceMode'),
    click('AppLogs', 'app_logs', 'app_logs_sub', 'Outlined.Book2'),
    click('OpenSourceLicenses', 'open_source_licenses', 'open_source_licenses_sub', 'Outlined.License'),
    click('HelpTranslate', 'help_translate', 'help_translate_sub', 'Rounded.Translate'),
    click('IssueTracker', 'issue_tracker', 'issue_tracker_sub', 'Outlined.BugReport'),
    click('TelegramGroup', 'tg_chat', 'tg_chat_sub', 'Rounded.Telegram', 'secondary50'),
    click('TelegramChannel', 'ci_channel', 'ci_channel_sub', 'Rounded.RssFeed', 'primary70'),
    click('SourceCode', 'check_source_code', 'check_source_code_sub', 'Rounded.Github', 'tertiary70'),
    click('HelpTips', 'help_tips', 'help_tips_settings_sub', 'TwoTone.Lightbulb', 'gradient'),
  ], true),
];

// HarmonyOS port: the About app items that open the Android project's channels (Weblate project, GitHub issue
// tracker, Telegram group, CI channel with Android APK builds, GitHub source code) are hidden, and so is the
// launch-time Telegram group dialog (TelegramGroupDialog). The items, their links and click cases stay in place:
// set this to true, or point the links at the port's own pages, once the HarmonyOS repo is public.
export const ANDROID_PROJECT_LINKS_VISIBLE: boolean = false;
export const ANDROID_PROJECT_LINK_IDS: string[] = [
  'HelpTranslate', 'IssueTracker', 'TelegramGroup', 'TelegramChannel', 'SourceCode'
];

// debug-only About app item (Setting.DebugMenu.takeIf { BuildConfig.DEBUG })
export const DEBUG_MENU_ITEM: SItem = click('DebugMenu', 'debug_menu', 'debug_menu_sub', 'TwoTone.BugReport');
