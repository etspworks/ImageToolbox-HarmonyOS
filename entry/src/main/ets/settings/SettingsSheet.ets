import { appSettings, SettingsState } from '../common/Settings';
import * as S from '../common/Settings';
import { dismissConfetti, showConfetti } from '../common/Confetti';
import { blendArgb, ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { LAUNCHER_PATHS, launcherPath } from './EasterEggPage';
import { tr, stringsState, trEnglish } from '../common/Strings';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { IconBox } from '../components/IconBox';
import { byIndex, corner, sBg, sBorder, shapeClip, shaped, sRadius } from '../components/Shapes';
import { AlertOverlay } from '../components/AlertOverlay';
import { K_PICKER_MODE, PICKER_MODES, PickerModeInfo } from '../common/Picker';
import {
  CACHE_INTERVAL_KEYS, CACHE_LIMITS_MB, ChoiceStyle, DEBUG_MENU_ITEM, K_BORDER_WIDTH, K_CACHE_INTERVAL, K_CACHE_LIMIT,
  K_COLLAPSIBLE_GROUPS, K_DELETE_ORIGINALS, K_FULLSCREEN_SETTINGS, K_GROUP_VISIBILITY, K_SAVE_TO_ORIGINAL_FOLDER, Kind,
  Opt, SETTINGS_GROUPS, SGroup, SItem, K_FILENAME_BEHAVIOR, K_COPY_TO_CLIPBOARD_MODE, K_SCALE_MODE,
  K_SCALE_COLOR_SPACE, K_DRAW_COLOR, K_DRAW_PATH_MODE
} from './SettingsModel';
import { ANDROID_PROJECT_LINK_IDS, ANDROID_PROJECT_LINKS_VISIBLE } from './SettingsModel';
import { ScaleModeSelector } from '../components/ScaleModeSelector';
import { ColorRowSelector, COLOR_LIST } from '../components/ColorRowSelector';
import { IconButtonGroup } from '../components/IconButtonGroup';
import { pathModeIcon } from '../common/draw/DrawTypes';
import { DataSelector } from '../components/DataSelector';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ModalSheet } from '../components/ModalSheet';
import { applyStatusBarContent } from '../common/WindowUtil';
import { SettingsActions, SettingsOverlays } from './SettingsActions';
import { showToast, toasts } from '../common/Toast';
import { ColorTuplePreview } from './ColorSchemeSheet';
import { UPDATES_AVAILABLE } from '../common/Updates';
import { CloverContainer, IconShapePreviewView } from './IconShapeSheet';
import { containerBorder, fabShadow, flingFriction, motion, noShadow, switchShadow } from '../common/Container';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { EmojiItem } from '../components/EmojiItem';
import { emojiPath } from '../common/Emoji';
import { inverseOf } from '../components/ColorSelectionPanel';
import { ColorPickerSheet } from '../components/ColorPickerSheet';
import { cssColor } from '../common/ColorUtil';
import { defaultFormatName, FORMATS_SOURCE_ORDER, formatName, humanSize, ImageFormatInfo } from '../common/ImageCore';
import { materialStarPath } from '../components/ColorSelection';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { RAW_DEVELOPMENT_AVAILABLE } from './SettingsModel';
import { PathShape } from '@kit.ArkUI';
import BuildProfile from 'BuildProfile';
import { Algo, FILENAME_DIGEST_ALGOS } from '../common/Digests';

// DefaultDrawPathModeSettingItem ordinals
const SETTINGS_PATH_ORDINALS: number[] = [0, 17, 18, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];

export class FoundItem {
  group: SGroup;
  item: SItem;

  constructor(group: SGroup, item: SItem) {
    this.group = group;
    this.item = item;
  }
}

// SettingsContent: drawer (ModalNavigationDrawer content) or the standalone Settings screen
@ComponentV2
export struct SettingsSheet {
  @Param standalone: boolean = false;
  // Screen.Settings(targetSetting): a Setting name ('' = none)
  @Param targetSetting: string = '';
  @Local highlightOn: boolean = false;
  @Local drawerW: number = 0;
  @Local drawerH: number = 0;
  @Local blink: number = 0;
  // standalone large top bar collapse (exitUntilCollapsed)
  @Local collapse: number = 0;
  private jumping: boolean = false;
  private listScroller: ListScroller = new ListScroller();
  // landscape side panel (MainContent !isSheetSlideable): no scrim, full width of its slot, MenuOpen toggle
  @Param docked: boolean = false;
  @Param dockedExpanded: boolean = false;
  @Event onToggleExpanded: () => void = () => {
  };
  @Event onClose: () => void = () => {
  };
  @Event onNavigate: (route: string) => void = () => {
  };
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;
  @Local expanded: Map<number, boolean> = new Map();
  @Local searching: boolean = false;
  @Local showHarmonizerPicker: boolean = false;
  @Local keyword: string = '';
  // back while searching leaves the search (the source's BackHandler in the search bar)
  private searchBack: () => void = () => {
    this.searching = false;
    this.keyword = '';
  };

  @Monitor('searching')
  onSearchingChanged(): void {
    if (this.searching) {
      pushBackHandler(this.searchBack);
    } else {
      popBackHandler(this.searchBack);
    }
  }
  @Local gradientAngle: number = 45;
  private gradientTimer: number = -1;
  @Local choiceItem: SItem | undefined = undefined;
  @Local textItem: SItem | undefined = undefined;
  @Local textValue: string = '';
  @Local dragKey: string = '';
  @Local dragValue: number = 0;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  @Local actions: SettingsActions = new SettingsActions();

  aboutToDisappear(): void {
    clearInterval(this.gradientTimer);
    popBackHandler(this.searchBack);
  }

  aboutToAppear(): void {
    // AnimatedGradientBox: the gradient slowly turns
    this.gradientTimer = setInterval(() => {
      this.gradientAngle = (this.gradientAngle + 2) % 360;
    }, 50);
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    const vis = this.groupVisibility();
    const m = new Map<number, boolean>();
    for (const g of SETTINGS_GROUPS) {
      m.set(g.id, vis.get(g.id) ?? g.initialState);
    }
    this.expanded = m;
    this.actions.onNavigate = (route: string) => this.onNavigate(route);
    this.actions.refreshCache();
    this.startTargetHighlight();
  }

  // SETTINGS_GROUP_VISIBILITY: string set "id:true|false"
  groupVisibility(): Map<number, boolean> {
    const res = new Map<number, boolean>();
    const raw = this.settings.getStr(K_GROUP_VISIBILITY, '');
    for (const p of raw.split(',')) {
      const kv = p.split(':');
      if (kv.length === 2) {
        res.set(parseInt(kv[0], 10), kv[1] === 'true');
      }
    }
    return res;
  }

  toggleGroupVisibility(g: SGroup): void {
    const vis = this.groupVisibility();
    const initial = vis.get(g.id) ?? g.initialState;
    vis.set(g.id, !initial);
    const parts: string[] = [];
    vis.forEach((v: boolean, k: number) => parts.push(`${k}:${v}`));
    this.settings.put(K_GROUP_VISIBILITY, parts.join(','));
    toasts.showToast({
      message: tr(initial ? 'settings_group_visibility_hidden' : 'settings_group_visibility_visible', g.title)
    });
  }

  groups(): SGroup[] {
    this.settings.ver;
    // Shadows group is shown only while borders are off (borderWidth <= 0)
    const border = this.settings.getNum(K_BORDER_WIDTH, -1);
    return SETTINGS_GROUPS.filter((g: SGroup) => g.id !== 5 || border <= 0)
      // RAW development (26) is hidden while the port has no RAW decoder (RAW_DEVELOPMENT_AVAILABLE)
      .filter((g: SGroup) => g.id !== 26 || RAW_DEVELOPMENT_AVAILABLE);
  }

  itemsOf(g: SGroup): SItem[] {
    if (g.id === 19) {
      // the Android project's links are hidden on HarmonyOS (ANDROID_PROJECT_LINKS_VISIBLE in SettingsModel)
      const about = ANDROID_PROJECT_LINKS_VISIBLE ? g.items :
        g.items.filter((it: SItem) => ANDROID_PROJECT_LINK_IDS.indexOf(it.id) < 0);
      return BuildProfile.DEBUG ? about.concat([DEBUG_MENU_ITEM]) : about;
    }
    if (g.id === 26) {
      // AnimatedVisibility parts of the RAW items: custom multipliers, reconstruction level, manual brightness
      this.settings.ver;
      const s = this.settings;
      const embedded = s.getBool('RAW_USE_EMBEDDED_PREVIEW', false);
      return g.items.filter((it: SItem) => {
        if (it.id.startsWith('RawWb')) {
          return !embedded && s.getNum('RAW_WHITE_BALANCE', 0) === 3;
        }
        if (it.id === 'RawReconstructionLevel') {
          return !embedded && s.getNum('RAW_HIGHLIGHT_RECOVERY_TYPE', 0) === 3;
        }
        if (it.id === 'RawBrightness') {
          return !embedded && !s.getBool('RAW_AUTO_BRIGHTNESS', true);
        }
        return true;
      });
    }
    return g.items;
  }

  // SettingsComponent.filterSettings: keywords = group title, Setting.title, their English texts, Setting.subtitle
  // (+ English); results in settings order
  found(): FoundItem[] {
    stringsState.version;
    const k = this.keyword.toLowerCase();
    const scored: FoundItem[] = [];
    const scores: number[] = [];
    for (const g of this.groups()) {
      for (const it of this.itemsOf(g)) {
        const keys = SEARCH_KEYS.get(it.id);
        const t = keys ? keys[0] : it.titleKey;
        const sub = keys ? keys[1] : it.subKey;
        const words: string[] = [tr(g.titleKey), tr(t), trEnglish(g.titleKey), trEnglish(t)];
        if (sub.length > 0) {
          words.push(tr(sub));
          words.push(trEnglish(sub));
        }
        const start = words.join(', ').toLowerCase().indexOf(k);
        if (start >= 0) {
          scored.push(new FoundItem(g, it));
          // the source sorts by (substringEnd - substringStart) = the keyword length: a stable no-op, so the
          // results keep the groups' order
          scores.push(k.length);
        }
      }
    }
    const idx = scored.map((_f: FoundItem, i: number) => i);
    idx.sort((a: number, b: number) => scores[a] - scores[b]);
    return idx.map((i: number) => scored[i]);
  }

  // ---------- values ----------
  behavior(): string {
    return this.settings.str(K_FILENAME_BEHAVIOR, '');
  }

  switchOn(it: SItem): boolean {
    this.settings.ver;
    if (it.id === 'OverwriteFiles') {
      return this.behavior() === 'Overwrite';
    }
    if (it.id === 'RandomizeFilename') {
      return this.behavior() === 'Random';
    }
    if (it.id === 'ChecksumAsFilename') {
      return this.behavior().startsWith('Checksum');
    }
    if (it.id === 'AutoPinClipboard') {
      return this.settings.getNum(K_COPY_TO_CLIPBOARD_MODE, 0) !== 0;
    }
    if (it.id === 'AutoPinClipboardOnlyClip') {
      return this.settings.getNum(K_COPY_TO_CLIPBOARD_MODE, 0) === 1;
    }
    return this.settings.getBool(it.key, it.defB);
  }

  // the `enabled = ...` conditions of the source's setting items
  switchEnabled(it: SItem): boolean {
    this.settings.ver;
    const s = this.settings;
    const b = this.behavior();
    const none = b === '';
    const border = s.getNum(K_BORDER_WIDTH, -1);
    const confetti = s.getBool('CONFETTI_ENABLED', true);
    const embedded = s.getBool('RAW_USE_EMBEDDED_PREVIEW', false);
    const clearExif = s.getBool('ALWAYS_CLEAR_EXIF', false);
    switch (it.id) {
      // Updates group: shown, greyed out and inert on HarmonyOS until the port has its own release channel
      // (UPDATES_AVAILABLE in common/Updates.ets)
      case 'AutoCheckUpdates':
      case 'AllowBetas':
      case 'CheckUpdatesButton':
        return UPDATES_AVAILABLE;
      case 'AllowCollapsingSettingsGroups':
        return s.getBool(K_FULLSCREEN_SETTINGS, false);
      case 'ShowSettingsInLandscape':
        return !s.getBool(K_FULLSCREEN_SETTINGS, false);
      case 'AutoPinClipboardOnlyClip':
        return s.getNum(K_COPY_TO_CLIPBOARD_MODE, 0) !== 0;
      case 'SaveToOriginalFolder':
      case 'DeleteOriginalsAfterSave':
        return b !== 'Overwrite';
      case 'SavingFolder':
        return !s.getBool(K_SAVE_TO_ORIGINAL_FOLDER, false);
      case 'OverwriteFiles':
        return !s.getBool(K_DELETE_ORIGINALS, false) && !s.getBool(K_SAVE_TO_ORIGINAL_FOLDER, false) &&
          (none || b === 'Overwrite');
      case 'RandomizeFilename':
        return none || b === 'Random';
      case 'ChecksumAsFilename':
        return none || b.startsWith('Checksum');
      case 'AddFileSize':
      case 'AddImageScaleModeToFilename':
      case 'AddTimestampToFilename':
      case 'AddPresetToFilename':
      case 'AddOriginalFilename':
      case 'ReplaceSequenceNumber':
      case 'FilenameSuffix':
      case 'FilenamePrefix':
      case 'FilenamePattern':
        return none;
      case 'UseFormattedFilenameTimestamp':
        return none && s.getBool('ADD_TIMESTAMP_TO_FILENAME', true);
      case 'AddImageToolboxMetadata':
      case 'KeepDateTime':
      case 'ExifWidgetInitialState':
        return !clearExif;
      case 'AllowImageMonet':
      case 'ColorScheme':
        return !s.isDynamicColors;
      case 'ContainerShadows':
      case 'AppBarShadows':
      case 'ButtonShadows':
      case 'FABShadows':
      case 'SwitchShadows':
      case 'SliderShadows':
        return border <= 0;
      case 'CacheAutoClearInterval':
      case 'CacheAutoClearLimit':
        return s.getBool('auto_clear', false);
      case 'ConfettiHarmonizer':
      case 'ConfettiHarmonizationLevel':
      case 'ConfettiType':
        return confetti;
      case 'Emoji':
        return !s.getBool('USE_RANDOM_EMOJIS', false);
      case 'EmojisCount':
      case 'UseAnimatedEmojis':
      case 'UseRandomEmojis':
        return s.getNum('emoji', 0) >= 0;
      case 'RawWhiteBalance':
      case 'RawOutputColorSpace':
      case 'RawHighlightRecovery':
      case 'RawHighlightPreservation':
      case 'RawHalfSize':
      case 'RawExposureCompensation':
      case 'RawDemosaicQuality':
      case 'RawAutoBrightness':
      case 'RawApplyOrientation':
        return !embedded;
      case 'ScreenOrder':
        return !s.groupOptionsByTypes;
      case 'FavoriteToolsInGroupedMode':
        return s.groupOptionsByTypes;
      case 'ShowFavoriteAsLast':
        return s.showFavoriteToolsInGroupedMode || !s.groupOptionsByTypes;
      default:
        return true;
    }
  }

  toggle(it: SItem): void {
    if (!this.switchEnabled(it)) {
      return;
    }
    if (it.id === 'OverwriteFiles' || it.id === 'RandomizeFilename') {
      const target = it.id === 'OverwriteFiles' ? 'Overwrite' : 'Random';
      if (target === 'Overwrite' && !(this.behavior() === '' || this.behavior() === 'Overwrite')) {
        return;
      }
      this.settings.put(K_FILENAME_BEHAVIOR, this.behavior() === target ? '' : target);
      return;
    }
    if (it.id === 'ChecksumAsFilename') {
      this.settings.put(K_FILENAME_BEHAVIOR, this.switchOn(it) ? '' : `Checksum:${HASH_ALGOS[0]}`);
      return;
    }
    if (it.id === 'AutoPinClipboard') {
      this.settings.put(K_COPY_TO_CLIPBOARD_MODE, this.switchOn(it) ? 0 : 2);
      return;
    }
    if (it.id === 'AutoPinClipboardOnlyClip') {
      this.settings.put(K_COPY_TO_CLIPBOARD_MODE, this.switchOn(it) ? 2 : 1);
      return;
    }
    const enabling = !this.switchOn(it);
    this.settings.put(it.key, enabling);
    if (it.id === 'Confetti' && enabling) {
      // ConfettiSettingItem: wait for the setting to be applied, then show the confetti
      setTimeout(() => showConfetti(), 200);
    }
    this.settings.reloadFlags();
    this.actions.afterChange(it.id);
  }

  sliderValue(it: SItem): number {
    this.settings.ver;
    if (it.id === 'CacheAutoClearLimit') {
      const bytes = this.settings.getNum(K_CACHE_LIMIT, 20 * 1024 * 1024);
      const mb = bytes / (1024 * 1024);
      let idx = 0;
      CACHE_LIMITS_MB.forEach((v: number, i: number) => {
        if (Math.abs(v - mb) < Math.abs(CACHE_LIMITS_MB[idx] - mb)) {
          idx = i;
        }
      });
      return idx;
    }
    if (it.id === 'BorderThickness') {
      return Math.max(0, this.settings.getNum(it.key, -1));
    }
    if (it.id === 'DefaultQuality') {
      return this.settings.getNum(it.key, 100);
    }
    if (it.id === 'FontScale') {
      // 0 (system scale) shows at the start of the range
      const f = this.settings.getNum(it.key, 1);
      return f > 0 ? f : 0.45;
    }
    return this.settings.getNum(it.key, it.defN);
  }

  sliderText(it: SItem): string {
    return this.sliderTextOf(it, this.sliderValue(it));
  }

  sliderTextOf(it: SItem, v: number): string {
    if (it.id === 'CacheAutoClearLimit') {
      return humanSize((CACHE_LIMITS_MB[v] ?? 20) * 1024 * 1024);
    }
    if (it.id === 'VibrationStrength') {
      return v === 0 ? tr('disabled') : `${v}`;
    }
    if (it.id === 'FontScale' && v < 0.5) {
      return tr('defaultt');
    }
    return `${it.decimals > 0 ? (Math.round(v * Math.pow(10, it.decimals)) / Math.pow(10, it.decimals)) : Math.round(v)}${it.suffix}`;
  }

  setSlider(it: SItem, raw: number): void {
    let v = raw;
    if (it.decimals === 0) {
      v = Math.round(raw);
    } else {
      const f = Math.pow(10, it.decimals);
      v = Math.round(raw * f) / f;
    }
    if (it.id === 'CacheAutoClearLimit') {
      this.settings.put(K_CACHE_LIMIT, (CACHE_LIMITS_MB[Math.round(raw)] ?? 0) * 1024 * 1024);
      return;
    }
    if (it.id === 'BorderThickness') {
      this.settings.put(it.key, v > 0 ? v : -1);
      return;
    }
    if (it.id === 'FontScale') {
      this.settings.put(it.key, v < 0.5 ? 0 : v);
      return;
    }
    this.settings.put(it.key, v);
    this.actions.afterChange(it.id);
  }

  choiceValue(it: SItem): number {
    this.settings.ver;
    if (it.id === 'CacheAutoClearInterval') {
      const k = this.settings.getStr(K_CACHE_INTERVAL, CACHE_INTERVAL_KEYS[0]);
      return Math.max(0, CACHE_INTERVAL_KEYS.indexOf(k));
    }
    if (it.id === 'ConfettiHarmonizer') {
      // ColorHarmonizer.fromInt: 1/2/3 = Primary/Secondary/Tertiary, any other int = Custom(argb) -> chip 0
      const v = this.settings.getNum(it.key, it.defN);
      return v === 1 || v === 2 || v === 3 ? v : 0;
    }
    return this.settings.getNum(it.key, it.defN);
  }

  // ConfettiHarmonizationColorSettingItem chip colours: the scheme colour itself / the custom colour blended
  // 10 % toward surface (its content = inverse)
  harmonizerChipColor(v: number): string {
    if (v === 1) {
      return this.colors.primary;
    }
    if (v === 2) {
      return this.colors.secondary;
    }
    if (v === 3) {
      return this.colors.tertiary;
    }
    return blendArgb(this.customHarmonizerColor(), this.colors.surface, 0.1);
  }

  harmonizerChipContent(v: number): string {
    if (v === 1) {
      return this.colors.onPrimary;
    }
    if (v === 2) {
      return this.colors.onSecondary;
    }
    if (v === 3) {
      return this.colors.onTertiary;
    }
    return inverseOf(parseInt(this.harmonizerChipColor(0).replace('#', ''), 16) >>> 0);
  }

  // tempColor: the custom colour, else Color.Black
  customHarmonizerArgb(): number {
    const v = this.settings.getNum('CONFETTI_HARMONIZER', 1);
    if (v === 1 || v === 2 || v === 3) {
      return 0xFF000000;
    }
    return parseInt(this.customHarmonizerColor().replace('#', ''), 16) >>> 0;
  }

  customHarmonizerColor(): string {
    this.settings.ver;
    const v = this.settings.getNum('CONFETTI_HARMONIZER', 1);
    if (v === 1 || v === 2 || v === 3) {
      return this.colors.primary;
    }
    return '#' + (v >>> 0).toString(16).padStart(8, '0').toUpperCase();
  }

  setChoice(it: SItem, v: number): void {
    if (it.id === 'CacheAutoClearInterval') {
      this.settings.put(K_CACHE_INTERVAL, CACHE_INTERVAL_KEYS[v]);
      return;
    }
    if (it.id === 'ConfettiHarmonizer' && v === 0) {
      // Custom: the colour sheet (RecentAndFavoriteColorsCard + ColorSelection), OK applies it
      this.showHarmonizerPicker = true;
      return;
    }
    if (it.id === 'ConfettiType' || it.id === 'ConfettiHarmonizer') {
      // dismissToasts(), change, showConfetti() 200 ms later
      dismissConfetti();
      this.settings.put(it.key, v);
      setTimeout(() => showConfetti(), 200);
      return;
    }
    this.settings.put(it.key, v);
    this.actions.afterChange(it.id);
  }

  choiceTitle(it: SItem): string {
    const v = this.choiceValue(it);
    const o = it.options.find((x: Opt) => x.value === v);
    return o ? o.title : '';
  }

  clickSubtitle(it: SItem): string {
    this.settings.ver;
    stringsState.version;
    const custom = this.actions.subtitleFor(it.id);
    return custom !== undefined ? custom : it.subtitle;
  }

  // Screen.Settings(targetSetting): the target item blinks between surfaceContainerLow and primaryContainer
  // (0..0.75, 500 ms each way) for 3 s
  itemContainer(it: SItem): string {
    if (this.highlightOn && it.id === this.targetSetting) {
      return mixColors(this.colors.surfaceContainerLow, this.colors.primaryContainer, this.blink);
    }
    return this.baseItemContainer(it);
  }

  startTargetHighlight(): void {
    if (this.targetSetting.length === 0) {
      return;
    }
    const groups = this.groups();
    const index = groups.findIndex((g: SGroup) => this.itemsOf(g).some((it: SItem) => it.id === this.targetSetting));
    if (index < 0) {
      return;
    }
    // forceExpanded = targetSetting in group.settingsList
    const m = new Map<number, boolean>(this.expanded);
    m.set(groups[index].id, true);
    this.expanded = m;
    // the jump to the target is not a nested scroll on Android: the large top bar stays expanded
    this.jumping = true;
    setTimeout(() => {
      this.listScroller.scrollToIndex(index);
      setTimeout(() => {
        this.jumping = false;
      }, 100);
    }, 100);
    this.highlightOn = true;
    let up = true;
    const timer = setInterval(() => {
      this.blink = up ? 0.75 : 0;
      up = !up;
    }, 500);
    setTimeout(() => {
      clearInterval(timer);
      this.highlightOn = false;
      this.blink = 0;
    }, 3000);
  }

  baseItemContainer(it: SItem): string {
    if (it.container === 'mixed') {
      // mixedContainer.copy(0.9f)
      return hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.9);
    }
    if (it.container === 'mixedFull') {
      // CheckUpdatesButtonSettingItem: mixedContainer
      return mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4);
    }
    if (it.container === 'secondary50') {
      return hexAlpha(this.colors.secondaryContainer, 0.5);
    }
    if (it.container === 'primary70') {
      return hexAlpha(this.colors.primaryContainer, 0.7);
    }
    if (it.container === 'tertiary70') {
      return hexAlpha(this.colors.tertiaryContainer, 0.7);
    }
    if (it.container === 'secondary') {
      return this.colors.secondaryContainer;
    }
    if (it.container === 'tertiary') {
      return this.colors.tertiaryContainer;
    }
    if (it.container === 'gradient') {
      return Color.Transparent.toString();
    }
    if (it.container === 'error') {
      return hexAlpha(this.colors.errorContainer, 0.5);
    }
    return this.standalone ? this.colors.surfaceContainerLow : this.colors.surface;
  }

  // the PreferenceRow contentColor that goes with the container
  itemContent(it: SItem): string {
    switch (it.container) {
      case 'mixedFull':
      case 'mixed':
        return mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4);
      case 'secondary50':
      case 'secondary':
        return this.colors.onSecondaryContainer;
      case 'primary70':
        return this.colors.onPrimaryContainer;
      case 'tertiary70':
      case 'tertiary':
        return this.colors.onTertiaryContainer;
      default:
        return this.colors.onSurface;
    }
  }

  // ---------- builders ----------
  @Builder
  Row(it: SItem, index: number, size: number) {
    if (it.kind === Kind.PICKER_MODE) {
      Column({ space: 4 }) {
        // ImagePickerModeSettingItemGroup: PreferenceItems with subtitles; the selected one in
        // secondaryContainer(0.7) with onSecondaryContainer content; the others take the container colour (the
        // target highlight when the help deep link points here)
        ForEach(PICKER_MODES, (m: PickerModeInfo, i: number) => {
          this.RadioRow(m.icon, m.title, m.subtitle, () => this.settings.num(K_PICKER_MODE, 0) === m.ordinal, i,
            PICKER_MODES.length,
            () => {
              this.settings.put(K_PICKER_MODE, m.ordinal);
            }, this.highlightOn && it.id === this.targetSetting ? this.itemContainer(it) : '', true)
        }, (m: PickerModeInfo) => `${m.ordinal}`)
      }
      .padding({ left: 8, right: 8 })
    } else if (it.kind === Kind.NIGHT_MODE) {
      Column({ space: 4 }) {
        this.RadioRow('Outlined.DarkMode', tr('dark'), '', () => this.settings.nightMode === 1, 0, 3,
          () => this.setNight(1))
        this.RadioRow('Outlined.LightMode', tr('light'), '', () => this.settings.nightMode === 0, 1, 3,
          () => this.setNight(0))
        this.RadioRow('Outlined.SettingsSuggest', tr('system'), '', () => this.settings.nightMode === 2, 2, 3,
          () => this.setNight(2))
      }
      .padding({ left: 8, right: 8 })
    } else if (it.kind === Kind.SAVING_FOLDER) {
      this.SavingFolder()
    } else if (it.id === 'DefaultImageFormat') {
      // DefaultImageFormatSettingItem: ImageFormatSelector inline with an "Auto" chip (no default format)
      Column({ space: 8 }) {
        Row() {
          IconBox({ name: 'Outlined.Png' })
          Text(tr('image_format'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 8 })
        }
        .width('100%')

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          // enableItemsCardBackground = false: every ImageFormat (the ones this build can write) as its own chip
          ForEach([''].concat(FORMATS_SOURCE_ORDER.map((f: ImageFormatInfo) => formatName(f))), (t: string) => {
            Text(t.length > 0 ? t : tr('auto'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .height(40)
              .padding({ left: 14, right: 14 })
              .margin(4)
              .borderRadius(defaultFormatName(this.settings.str('DEFAULT_IMAGE_FORMAT', '')) === t ? 14 : 12)
              .fontColor(defaultFormatName(this.settings.str('DEFAULT_IMAGE_FORMAT', '')) === t ?
              this.colors.onTertiary : this.colors.onSurface)
              .backgroundColor(defaultFormatName(this.settings.str('DEFAULT_IMAGE_FORMAT', '')) === t ?
              this.colors.tertiary :
              this.colors.surfaceContainerHigh)
              .onClick(() => {
                if (t.length > 0) {
                  this.settings.put('DEFAULT_IMAGE_FORMAT', t);
                } else {
                  this.settings.remove('DEFAULT_IMAGE_FORMAT');
                }
              })
          }, (t: string) => t)
        }
        .width('100%')
      }
      .width('100%')
      .padding(12)
      .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
      .backgroundColor(sBg(this.itemContainer(it)))
      .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    } else if (it.id === 'DefaultScaleMode') {
      // DefaultScaleModeSettingItem: the ScaleModeSelector inline, without the colour space part
      Column() {
        ScaleModeSelector({
          value: this.settings.num(K_SCALE_MODE, 0),
          colorSpace: this.settings.num(K_SCALE_COLOR_SPACE, 0),
          inSettings: true,
          onChange: (v: number) => {
            this.settings.put(K_SCALE_MODE, v);
          },
          onInfo: () => {
            this.actions.dialog = 'scaleInfo';
          }
        })
      }
      .width('100%')
      .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
      .backgroundColor(sBg(this.itemContainer(it)))
      .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    } else if (it.id === 'DefaultDrawColor') {
      // DefaultDrawColorSettingItem: ColorRowSelector(icon BrushColor, ColorSelectionRowDefaults.colorList)
      Column() {
        ColorRowSelector({
          value: this.settings.num(K_DRAW_COLOR, 0xFF000000) >>> 0,
          title: tr('default_draw_color'),
          icon: 'Outlined.BrushColor',
          defaultColors: COLOR_LIST,
          onChange: (c: number) => {
            this.settings.put(K_DRAW_COLOR, c >>> 0);
          }
        })
      }
      .width('100%')
      .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
      .backgroundColor(sBg(this.itemContainer(it)))
      .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    } else if (it.id === 'DefaultDrawPathMode') {
      // DefaultDrawPathModeSettingItem: TitleItem(TouchApp) + EnhancedButtonGroup of the path mode icons
      Column() {
        Row() {
          IconBox({ name: 'Outlined.TouchApp' })
          Text(tr('default_draw_path_mode'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 14 })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12 })
        IconButtonGroup({
          title: '',
          icons: SETTINGS_PATH_ORDINALS.map((o: number) => pathModeIcon(o)),
          selected: SETTINGS_PATH_ORDINALS.indexOf(this.settings.num(K_DRAW_PATH_MODE, 0)),
          active: this.colors.surfaceContainerHighest,
          activeContent: this.colors.onSurface,
          inactive: this.colors.surfaceContainer,
          onSelect: (i: number) => {
            this.settings.put(K_DRAW_PATH_MODE, SETTINGS_PATH_ORDINALS[i]);
          }
        })
      }
      .width('100%')
      .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
      .backgroundColor(sBg(this.itemContainer(it)))
      .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    } else if (it.kind === Kind.SLIDER) {
      this.SliderRow(it, index, size)
    } else if (it.kind === Kind.CHOICE && it.style !== ChoiceStyle.SHEET) {
      this.InlineChoice(it, index, size)
    } else {
      this.Pref(it, index, size)
    }
  }

  setNight(mode: number): void {
    this.settings.nightMode = mode;
    this.settings.put(S.K_NIGHT_MODE, mode);
    this.settings.applyTheme();
    applyStatusBarContent();
  }

  @Builder
  Pref(it: SItem, index: number, size: number) {
    Column() {
      this.PrefRow(it)
      if (it.id === 'ChecksumAsFilename' && this.switchOn(it)) {
        // DataSelector of HashingType entries
        Column({ space: 8 }) {
          Row() {
            Text(tr('algorithms')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(`${HASH_ALGOS.length}`)
              .fontSize(12)
              .fontColor(this.colors.onTertiary)
              .backgroundColor(this.colors.tertiary)
              .borderRadius(8)
              .padding({ left: 6, right: 6 })
              .margin({ left: 6 })
          }
          .width('100%')

          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(HASH_ALGOS, (a: string) => {
              Text(a)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.behavior() === `Checksum:${a}` ? this.colors.onTertiary : this.colors.onSurfaceVariant)
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .margin(4)
                .borderRadius(10)
                .backgroundColor(this.behavior() === `Checksum:${a}` ? this.colors.tertiary : Color.Transparent)
                .border({ width: this.behavior() === `Checksum:${a}` ? 0 : 1, color: this.colors.outlineVariant })
                .onClick(() => {
                  this.settings.put(K_FILENAME_BEHAVIOR, `Checksum:${a}`);
                })
            }, (a: string) => a)
          }
        }
        .padding(12)
        .margin({ left: 8, right: 8, bottom: 8 })
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainerLowest)
      }
    }
    .width('100%')
    .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.itemContainer(it)))
    .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    // AnimatedGradientBox (HelpTipsSettingItem)
    .linearGradient(it.container === 'gradient' ? {
      angle: this.gradientAngle,
      colors: this.helpGradient()
    } : { colors: [] })
    .opacity(this.switchEnabled(it) ? 1 : 0.5)
  }

  helpGradient(): Array<[ResourceColor, number]> {
    const c = this.colors;
    const list: string[] = this.settings.isDark() ?
      [mixColors(c.primary, c.primaryContainer, 0.8), mixColors(c.primary, c.secondaryContainer, 0.65), c.tertiary] :
      [mixColors(c.primaryContainer, c.primary, 0.8), mixColors(c.primaryContainer, c.secondary, 0.65),
        c.tertiaryContainer];
    return [[list[0], 0], [list[1], 0.5], [list[2], 1]];
  }

  @Builder
  PrefRow(it: SItem) {
    Row() {
      IconBox({
        name: it.icon,
        containerColor: it.container === 'error' ? this.colors.errorContainer : '',
        contentColor: it.container === 'error' ? this.colors.onErrorContainer : ''
      })
      Column() {
        Text(it.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.itemContent(it))
        if (it.kind === Kind.CHOICE) {
          Text(this.choiceTitle(it)).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        } else if (it.kind === Kind.TEXT) {
          if (this.settings.str(it.key, it.defS).length > 0 || it.id !== 'MainScreenTitle') {
            Text(this.settings.str(it.key, it.defS).length > 0 ? this.settings.str(it.key, it.defS) : tr('empty'))
              .fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
          }
        } else if (this.clickSubtitle(it).length > 0) {
          Text(this.clickSubtitle(it))
            .fontSize(12)
            .fontColor(this.itemContent(it))
            .opacity(0.5)
            .margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      if (it.id === 'ColorScheme') {
        // the current scheme on a star (primary / tertiary / secondary; style != TonalSpot -> all primary)
        Stack() {
          ColorTuplePreview({
            tuple: this.settings.currentTuple(),
            itemSize: 72,
            secondaryAsPrimary: this.settings.themeStyle !== 0,
            containerColor: hexAlpha(this.colors.surfaceVariant, 0.5)
          })
          Column()
            .width(28)
            .height(28)
            .borderRadius(14)
            .backgroundColor(inverseOf(this.settings.currentTuple().primary))
          AppIcon({ name: 'Rounded.MiniEdit', color: cssColor(this.settings.currentTuple().primary) })
        }
        .margin({ right: 8 })
        .opacity(this.switchEnabled(it) ? 1 : 0.5)
      } else if (it.id === 'Emoji') {
        // the selected emoji on a clover (surfaceVariant 50 %); none -> Block icon
        Stack() {
          CloverContainer(64, hexAlpha(this.colors.surfaceVariant, 0.5), hexAlpha(this.colors.outlineVariant, 0.2))
          if (this.settings.selectedEmojiIndex() >= 0) {
            EmojiItem({ path: emojiPath(this.settings.selectedEmojiIndex()) ?? '' })
          } else {
            AppIcon({ name: 'Rounded.Block', color: this.colors.onSurface, iconSize: 32 })
          }
        }
        .width(64)
        .height(64)
        .margin({ right: 8 })
        .opacity(this.switchEnabled(it) ? 1 : 0.5)
      } else if (it.id === 'IconShape') {
        // the current shape outlined on a clover (surfaceVariant 50 %, outlineVariant border)
        Stack() {
          CloverContainer(64, hexAlpha(this.colors.surfaceVariant, 0.5), hexAlpha(this.colors.outlineVariant, 0.2))
          IconShapePreviewView({ index: this.settings.iconShape, colors: this.colors })
        }
        .width(64)
        .height(64)
        .margin({ right: 8 })
      } else if (it.id === 'CurrentVersionCode') {
        // CurrentVersionCodeSettingItem: the launcher foreground (x1.25) on a MaterialStar container
        Stack() {
          Path()
            .commands(materialStarPath(64))
            .fill(this.settings.isDark() ? blendArgb(this.colors.secondaryContainer, '#FF000000', 0.3) :
            this.colors.primaryContainer)
            .stroke(hexAlpha(this.colors.outlineVariant, 0.5))
            .strokeWidth(1)
            .width(64)
            .height(64)
            .position({ x: 0, y: 0 })
          ForEach(LAUNCHER_PATHS, (d: string) => {
            Path()
              .commands(launcherPath(d, 80))
              .fill(this.settings.isDark() ? this.colors.primary : blendArgb(this.colors.primary, '#FF000000', 0.5))
              .stroke(Color.Transparent)
              .width(80)
              .height(80)
              .position({ x: -8, y: -8 })
          }, (d: string, i: number) => `${i}`)
        }
        .width(64)
        .height(64)
        .margin({ right: 8 })
      } else if (it.id === 'Author') {
        Image($r('app.media.avatar'))
          .width(64)
          .height(64)
          .margin({ right: 8 })
          .clipShape(new PathShape({ commands: materialStarPath(64) }))
      } else if (it.kind === Kind.SWITCH) {
        AppSwitch({
          checked: this.switchOn(it),
          isEnabled: this.switchEnabled(it),
          interactive: this.switchEnabled(it),
          onChange: () => this.toggle(it)
        })
      } else if (it.kind === Kind.CHOICE || it.kind === Kind.TEXT || this.actions.hasEditIcon(it.id)) {
        AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurfaceVariant })
      } else if (it.id === 'ClearCache') {
        AppIcon({ name: 'Outlined.Delete', color: this.colors.onSurfaceVariant })
      }
    }
    .width('100%')
    .padding(16)
    .onClick(() => {
      if (!this.switchEnabled(it)) {
        if (it.id === 'ColorScheme') {
          showToast(tr('cannot_change_palette_while_dynamic_colors_applied'), 'Rounded.Palette');
        } else if (it.id === 'Emoji') {
          showToast(tr('emoji_selection_error'), 'Rounded.Casino');
        } else if (it.id === 'UseRandomEmojis') {
          showToast(tr('random_emojis_error'), 'Outlined.Casino');
        } else if (it.id === 'ScreenOrder') {
          showToast(tr('cannot_change_arrangement_while_options_grouping_enabled'), 'Outlined.BatchPrediction');
        }
        return;
      }
      if (it.kind === Kind.SWITCH) {
        this.toggle(it);
      } else if (it.kind === Kind.CHOICE) {
        // the search field loses focus so the keyboard closes (the source's sheet takes the focus)
        this.getUIContext().getFocusController().clearFocus();
        this.choiceItem = it;
      } else if (it.kind === Kind.TEXT) {
        this.textValue = this.settings.getStr(it.key, it.defS);
        this.textItem = it;
      } else {
        this.actions.click(it.id);
      }
    })
  }

  @Builder
  SliderRow(it: SItem, index: number, size: number) {
    // EnhancedSliderItem; the dragged value stays local until the finger lifts, then it is stored
    EnhancedSliderItem({
      value: this.dragKey === it.key ? this.dragValue : this.sliderValue(it),
      title: it.title,
      icon: it.icon,
      min: it.min,
      max: it.max,
      steps: it.steps,
      customText: this.dragKey === it.key ? this.sliderTextOf(it, this.dragValue) : this.sliderText(it),
      isEnabled: this.switchEnabled(it),
      containerColor: this.itemContainer(it),
      radius: byIndex(index, size),
      warning: it.id === 'FontScale' &&
        (this.dragKey === it.key ? this.dragValue : this.sliderValue(it)) > 1.2 ? tr('using_large_fonts_warn') : '',
      onValue: (v: number) => {
        this.dragKey = it.key;
        this.dragValue = it.decimals > 0 ? Math.round(v * Math.pow(10, it.decimals)) / Math.pow(10, it.decimals) :
          Math.round(v);
      },
      onFinished: (v: number) => {
        this.setSlider(it, this.dragKey === it.key ? this.dragValue : v);
        this.dragKey = '';
      }
    })
  }

  @Builder
  InlineChoice(it: SItem, index: number, size: number) {
    if (it.style === ChoiceStyle.DATA || it.style === ChoiceStyle.DATA2) {
      Column() {
        DataSelector({
          title: it.title,
          icon: it.icon,
          entries: it.options.map((o: Opt) => o.title),
          selected: it.options.findIndex((o: Opt) => o.value === this.choiceValue(it)),
          spanCount: it.style === ChoiceStyle.DATA2 ? 2 : 1,
          initialExpanded: true,
          selectedColor: this.colors.secondary,
          selectedContentColor: this.colors.onSecondary,
          isEnabled: this.switchEnabled(it),
          onSelect: (i: number) => this.setChoice(it, it.options[i].value)
        })
      }
      .width('100%')
      .padding({ bottom: 4 })
      .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
      .backgroundColor(sBg(this.itemContainer(it)))
      .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    } else {
      this.ChipsChoice(it, index, size)
    }
  }

  @Builder
  ChipsChoice(it: SItem, index: number, size: number) {
    Row() {
    Column({ space: 12 }) {
      Row() {
        IconBox({ name: it.icon })
        Column() {
          Text(it.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          if (it.subtitle.length > 0) {
            Text(it.subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })
        // FastSettingsSideSettingItem: PreferenceRowSwitch (off = None, on = CenterEnd)
        if (it.id === 'FastSettingsSide') {
          AppSwitch({ checked: this.choiceValue(it) !== 0, interactive: true,
            onChange: (v: boolean) => this.setChoice(it, v ? 1 : 0) })
            .margin({ left: 8 })
        }
      }
      .width('100%')
      .onClick(() => {
        if (it.id === 'FastSettingsSide') {
          this.setChoice(it, this.choiceValue(it) !== 0 ? 0 : 1);
        }
      })

      if (it.id === 'FastSettingsSide') {
        // Start / End PreferenceRows with radio icons, shown while the strip is on
        if (this.choiceValue(it) !== 0) {
          Row({ space: 4 }) {
            ForEach(it.options, (o: Opt, i: number) => {
              Row() {
                AppIcon({
                  name: this.choiceValue(it) === o.value ? 'Rounded.RadioButtonChecked' :
                    'Rounded.RadioButtonUnchecked',
                  color: this.choiceValue(it) === o.value ? hexAlpha(this.colors.onTertiaryContainer, 0.8) :
                  this.colors.onSurface
                })
                Text(o.title)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .textAlign(TextAlign.Center)
                  .layoutWeight(1)
                  .fontColor(this.choiceValue(it) === o.value ? hexAlpha(this.colors.onTertiaryContainer, 0.8) :
                  this.colors.onSurface)
              }
              .layoutWeight(1)
              .padding(16)
              .borderRadius({
                topLeft: i === 0 ? 16 : 4, bottomLeft: i === 0 ? 16 : 4,
                topRight: i === it.options.length - 1 ? 16 : 4, bottomRight: i === it.options.length - 1 ? 16 : 4
              })
              .backgroundColor(this.choiceValue(it) === o.value ? hexAlpha(this.colors.tertiaryContainer, 0.5) :
              this.colors.surfaceContainer)
              .onClick(() => this.setChoice(it, o.value))
            }, (o: Opt) => `${o.value}_${this.choiceValue(it)}`)
          }
          .width('100%')
          .margin({ top: 4 })
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
        }
      } else if (it.style === ChoiceStyle.BUTTONS) {
        // EnhancedButtonGroup (connected): selected = primary pill, others surfaceContainer with small inner
        // corners
        Row({ space: 4 }) {
          ForEach(it.options, (o: Opt, i: number) => {
            Text(o.title)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.Center)
              .fontColor(this.choiceValue(it) === o.value ? this.colors.onPrimary : this.colors.onSurface)
              .layoutWeight(1)
              .height(40)
              .borderRadius(this.choiceValue(it) === o.value ? 20 : {
                topLeft: i === 0 ? 20 : 8, bottomLeft: i === 0 ? 20 : 8,
                topRight: i === it.options.length - 1 ? 20 : 8, bottomRight: i === it.options.length - 1 ? 20 : 8
              })
              .backgroundColor(this.choiceValue(it) === o.value ? this.colors.primary : this.colors.surfaceContainer)
              .animation({ duration: motion(200) })
              .onClick(() => this.setChoice(it, o.value))
          }, (o: Opt, i: number) => `${o.value}_${this.choiceValue(it) === o.value}`)
        }
        .width('100%')
      } else {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          ForEach(it.options, (o: Opt) => {
            Text(o.title)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.choiceValue(it) === o.value ?
                (it.id === 'ConfettiHarmonizer' ? this.harmonizerChipContent(o.value) : this.colors.onTertiary) :
                (it.id === 'ConfettiHarmonizer' ? this.colors.onSurfaceVariant : this.colors.onSurface))
              .height(40)
              .padding({ left: 14, right: 14 })
              .margin(4)
              .borderRadius(this.choiceValue(it) === o.value ? 14 : 12)
              .backgroundColor(this.choiceValue(it) === o.value ?
                (it.id === 'ConfettiHarmonizer' ? this.harmonizerChipColor(o.value) : this.colors.tertiary) :
              this.colors.surfaceContainerHigh)
              .onClick(() => this.setChoice(it, o.value))
          }, (o: Opt) => `${o.value}`)
        }
        .width('100%')
      }
    }
    .layoutWeight(1)
    .justifyContent(FlexAlign.SpaceBetween)
    .height(it.id === 'FabAlignment' ? '100%' : 'auto')
    if (it.id === 'FabAlignment') {
      this.FabPreview(this.choiceValue(it))
    }
    }
    .width('100%')
    .height(it.id === 'FabAlignment' ? 140 : 'auto')
    .padding(12)
    .border(sBorder(containerBorder(this.colors))).borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.itemContainer(it)))
    .drawModifier(shaped(byIndex(index, size), this.itemContainer(it), containerBorder(this.colors)))
    .opacity(this.switchEnabled(it) ? 1 : 0.5)
    .enabled(this.switchEnabled(it))
  }

  // FabPreview: a tiny screen (surfaceContainerLowest) with the "pick image" card and the FAB at the chosen side
  @Builder
  FabPreview(alignment: number) {
    Column() {
      Column() {
        Stack() {
          AppIcon({ name: 'TwoTone.Image', color: this.colors.onSurfaceVariant, iconSize: 19 })
        }
        .width(25)
        .height(25)
        .margin({ top: 4 })
        Text(tr('pick_image'))
          .fontSize(3)
          .fontColor(this.colors.onSurfaceVariant)
          .textAlign(TextAlign.Center)
          .padding(4)
      }
      .width('100%')
      .borderRadius(8)
      .backgroundColor(this.colors.surfaceContainer)
      Row() {
        Stack() {
          AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer, iconSize: 10 })
        }
        .width(22)
        .height(22)
        .borderRadius(8)
        .backgroundColor(this.colors.primaryContainer)
        .shadow(fabShadow(1))
      }
      .width('100%')
      .justifyContent(alignment === 0 ? FlexAlign.Start : (alignment === 2 ? FlexAlign.End : FlexAlign.Center))
      .animation({ duration: motion(250) })
    }
    .width(67)
    .height('100%')
    .padding(8)
    .margin({ left: 12 })
    .justifyContent(FlexAlign.SpaceBetween)
    .borderRadius(12)
    .backgroundColor(this.colors.surfaceContainerLowest)
    .shadow({ radius: 2, color: '#1F000000', offsetY: 1 })
  }

  radioBg(selected: boolean, baseBg: string, secondary70: boolean): string {
    return selected ?
      (secondary70 ? hexAlpha(this.colors.secondaryContainer, 0.7) : this.colors.secondaryContainer) :
      (baseBg.length > 0 ? baseBg : this.colors.surfaceContainer);
  }

  @Builder
  RadioRow(icon: string, title: string, sub: string, isSelected: () => boolean, index: number, size: number,
    action: () => void, baseBg: string = '', secondary70: boolean = false) {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor(secondary70 && isSelected() ? this.colors.onSecondaryContainer : this.colors.onSurface)
        if (sub.length > 0) {
          Text(sub).fontSize(12)
            .fontColor(secondary70 && isSelected() ? this.colors.onSecondaryContainer : this.colors.onSurface)
            .opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: icon.length > 0 ? 16 : 0, right: 8 })

      AppIcon({
        name: isSelected() ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
        color: secondary70 && isSelected() ? this.colors.onSecondaryContainer : this.colors.onSurface
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(index, size)))
    // selected: secondaryContainer, else the container colour; border = the BORDER_WIDTH setting (0 by default)
    .backgroundColor(sBg(this.radioBg(isSelected(), baseBg, secondary70)))
    .border(sBorder({
      width: isSelected() ? Math.max(0, this.settings.num('BORDER_WIDTH', -1)) : 0,
      color: mixColors(this.colors.onSecondaryContainer, this.colors.secondaryContainer, 0.5),
      radius: byIndex(index, size)
    }))
    .drawModifier(shaped(byIndex(index, size), this.radioBg(isSelected(), baseBg, secondary70), {
      width: isSelected() ? Math.max(0, this.settings.num('BORDER_WIDTH', -1)) : 0,
      color: mixColors(this.colors.onSecondaryContainer, this.colors.secondaryContainer, 0.5)
    }))
    .onClick(action)
  }

  @Builder
  SavingFolder() {
    Column({ space: 4 }) {
      this.RadioRow('Outlined.FolderSpecial', tr('def'), tr('default_folder'),
        () => this.settings.str('saveFolder', '').length === 0, 0, 2, () => {
          this.settings.remove('saveFolder');
        })
      // (@Builder arguments are copied: one call per state so the subtitle follows the setting)
      if (this.settings.str('saveFolder', '').length > 0) {
        this.RadioRow('Outlined.FolderShared', tr('custom'),
          decodeURIComponent(this.settings.str('saveFolder', '')).replace(/^file:\/\/[^/]*/, ''),
          () => this.settings.str('saveFolder', '').length > 0, 1, 2, () => {
            this.actions.pickSaveFolder();
          })
      } else {
        this.RadioRow('Outlined.FolderShared', tr('custom'), tr('unspecified'),
          () => this.settings.str('saveFolder', '').length > 0, 1, 2, () => {
            this.actions.pickSaveFolder();
          })
      }
    }
    .padding({ left: 8, right: 8 })
  }

  @Builder
  Group(g: SGroup) {
    Column({ space: 4 }) {
      Row() {
        IconBox({ name: g.icon })

        Text(g.title)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
          .margin({ left: 16 })
        AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
          .rotate({ angle: this.expanded.get(g.id) ? 180 : 0 })
          .animation({ duration: motion(200) })
      }
      .width('100%')
      .padding(16)
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture().onAction(() => this.toggleGroupVisibility(g)),
        TapGesture().onAction(() => {
          const m = new Map<number, boolean>(this.expanded);
          m.set(g.id, !(this.expanded.get(g.id) ?? false));
          this.expanded = m;
        })))

      if (this.expanded.get(g.id)) {
        Column({ space: 4 }) {
          ForEach(this.itemsOf(g), (it: SItem, i: number) => {
            this.Row(it, i, this.itemsOf(g).length)
          }, (it: SItem) => it.id)
        }
        .padding({ left: it2(g) ? 0 : 8, right: it2(g) ? 0 : 8, bottom: 8 })
      }
    }
    .width('100%')
    .border(sBorder(containerBorder(this.colors)))
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(mixColors(this.colors.surfaceContainer, this.colors.surfaceContainerLowest, 0.6)))
    .drawModifier(shaped(corner(24), mixColors(this.colors.surfaceContainer, this.colors.surfaceContainerLowest, 0.6),
      containerBorder(this.colors)))
  }

  // standalone (fullscreen) layout: title item + items, groups collapsible only when the setting allows it
  @Builder
  StandaloneGroup(g: SGroup) {
    Column({ space: 4 }) {
      Row() {
        Stack() {
          AppIcon({ name: g.icon, color: mixColors(this.colors.onPrimary, this.colors.onTertiary, 0.5) })
        }
        .width(32)
        .height(32)
        .borderRadius(10)
        .backgroundColor(mixColors(this.colors.primary, this.colors.tertiary, 0.5))

        Text(g.title)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
          .margin({ left: 16 })
        if (this.settings.bool(K_COLLAPSIBLE_GROUPS, false)) {
          AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
            .rotate({ angle: this.expanded.get(g.id) ? 180 : 0 })
            .animation({ duration: motion(200) })
            .onClick(() => {
              const m = new Map<number, boolean>(this.expanded);
              m.set(g.id, !(this.expanded.get(g.id) ?? false));
              this.expanded = m;
            })
        }
      }
      .width('100%')
      .padding(8)

      if (!this.settings.bool(K_COLLAPSIBLE_GROUPS, false) || this.expanded.get(g.id)) {
        Column({ space: 4 }) {
          ForEach(this.itemsOf(g), (it: SItem, i: number) => {
            this.Row(it, i, this.itemsOf(g).length)
          }, (it: SItem) => it.id)
        }
      }
    }
    .width('100%')
  }

  @Builder
  SearchAction() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: 'Outlined.Search', color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .backgroundColor(Color.Transparent)
    .accessibilityText(tr('search_here'))
    .onClick(() => {
      this.searching = true;
    })
  }

  @Builder
  Header() {
    if (this.standalone && !this.searching) {
      // EnhancedTopAppBar(type = Large, exitUntilCollapsed): "Settings" + TopAppBarEmoji, search action
      LargeTopBar({
        title: tr('settings'),
        collapse: this.collapse,
        emoji: '',
        titleEmoji: true,
        onBack: () => this.onClose()
      }) {
        this.SearchAction()
      }
    } else {
      this.SmallHeader()
    }
  }

  @Builder
  SmallHeader() {
    Row() {
      if (this.standalone || this.searching) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('exit'))
        .onClick(() => {
          if (this.searching) {
            this.searching = false;
            this.keyword = '';
          } else {
            this.onClose();
          }
        })
      }
      // appBarNavigationIcon while docked: MenuOpen, turned 180° when expanded
      if (this.docked && !this.searching) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.MenuOpen', color: this.colors.onSurface })
            .rotate({ angle: this.dockedExpanded ? 180 : 0 })
            .animation({ duration: motion(250) })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText('Expand')
        .onClick(() => this.onToggleExpanded())
      }
      if (this.searching) {
        TextInput({ text: this.keyword, placeholder: tr('search_here') })
          .layoutWeight(1)
          .height(48)
          .fontSize(18)
          .fontColor(this.colors.onSurface)
          .placeholderColor(hexAlpha(this.colors.onSurface, 0.5))
          .caretColor(this.colors.primary)
          .backgroundColor(Color.Transparent)
          .defaultFocus(true)
          .onChange((v: string) => {
            this.keyword = v;
          })
        if (this.keyword.length > 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('close'))
          .onClick(() => {
            this.keyword = '';
          })
        }
      } else {
        Text(tr('settings'))
          .fontSize(this.standalone ? 28 : 22)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
          .margin({ left: this.standalone || this.docked ? 4 : 16 })
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Search', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('search_here'))
        .onClick(() => {
          this.searching = true;
        })
      }
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ left: 4, right: 8, top: this.statusBarHeight })
    .backgroundColor(this.standalone ? this.colors.surface :
    mixColors(this.colors.surfaceContainerHigh, this.colors.surfaceContainer, 0.5))
  }

  @Builder
  ChoiceSheet() {
    // EnhancedModalBottomSheet: options list, TitleItem(icon, title) + tonal Close in the bottom bar
    ModalSheet({
      titleIcon: this.choiceItem?.icon ?? '',
      title: this.choiceItem?.title ?? '',
      onDismiss: () => {
        this.choiceItem = undefined;
      },
      onConfirm: () => {
        this.choiceItem = undefined;
      },
      content: () => {
        this.ChoiceList()
      }
    })
  }

  @Builder
  ChoiceList() {
    Column({ space: 4 }) {
      ForEach(this.choiceItem?.options ?? [], (o: Opt, i: number) => {
        this.RadioRow(this.choiceItem?.id === 'ShapeType' ? `shape:${o.value}` : o.icon, o.title,
          o.subKey.length > 0 ? tr(o.subKey) : '',
          () => this.choiceItem !== undefined && this.choiceValue(this.choiceItem) === o.value, i,
          (this.choiceItem?.options ?? []).length, () => {
            if (this.choiceItem) {
              this.setChoice(this.choiceItem, o.value);
            }
          })
      }, (o: Opt) => `${o.value}`)
    }
    .padding({ top: 8, bottom: 8 })
  }

  @Builder
  TextDialog() {
    AlertOverlay({
      icon: this.textItem?.icon ?? '',
      title: this.textItem?.title ?? '',
      confirmText: tr('ok'),
      confirmTonal: true,
      onConfirm: () => {
        if (this.textItem) {
          this.settings.put(this.textItem.key, this.textValue.trim());
          if (this.textItem.id === 'MainScreenTitle') {
            this.settings.mainScreenTitle = this.textValue.trim();
          }
        }
        this.textItem = undefined;
      },
      onDismissButton: () => {
        this.textItem = undefined;
      },
      onDismiss: () => {
        this.textItem = undefined;
      },
      content: () => {
        this.TextField()
      }
    })
  }

  @Builder
  TextField() {
    TextInput({
      text: this.textValue,
      placeholder: this.textItem?.id === 'FilenamePrefix' ? tr('default_prefix') :
        (this.textItem?.id === 'MainScreenTitle' ? tr('app_name') : '')
    })
      .width('100%')
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .textAlign(TextAlign.Center)
      .onChange((v: string) => {
        this.textValue = v;
      })
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      if (!this.standalone && !this.docked) {
        // the part of the screen beside the drawer closes it
        Column()
          .width('100%')
          .height('100%')
          .onClick(() => this.onClose())
      }
      Column() {
        this.Header()
        if (this.keyword.trim().length === 0) {
          List({ space: this.standalone ? 8 : 2, scroller: this.listScroller }) {
            ForEach(this.groups(), (g: SGroup) => {
              ListItem() {
                if (this.standalone) {
                  this.StandaloneGroup(g)
                } else {
                  this.Group(g)
                }
              }
            }, (g: SGroup) => `${g.id}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 8, right: 8 })
          .contentStartOffset(8)
          .contentEndOffset(8 + this.navBarHeight)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .friction(flingFriction())
          .onDidScroll((delta: number) => {
            if (!this.standalone || this.jumping) {
              return;
            }
            // exitUntilCollapsed: collapses with every upward drag, expands again only near the top
            const offset = this.listScroller.currentOffset().yOffset + 8;
            this.collapse = delta > 0 ? collapseFor(this.collapse + delta) :
              Math.min(this.collapse, collapseFor(offset));
          })
        } else if (this.found().length > 0) {
          List({ space: 4 }) {
            ForEach(this.found(), (f: FoundItem, i: number) => {
              ListItem() {
                // SearchableSettingItem: group label (16 icon, 12 sp) over the item
                Column() {
                  Row() {
                    Stack() {
                      AppIcon({ name: f.group.icon, color: this.colors.onSurface, iconSize: 16 })
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(8)
                    .backgroundColor(this.colors.surfaceContainerHigh)

                    Text(f.group.title).fontSize(12).fontColor(this.colors.onSurface).margin({ left: 8 })
                  }
                  .width('100%')
                  .padding(8)

                  this.Row(f.item, -1, 1)
                }
                .width('100%')
                .padding({ left: 8, right: 8, bottom: 8 })
                .border(containerBorder(this.colors))
                .borderRadius(sRadius(byIndex(i, this.found().length)))
                .backgroundColor(sBg(this.colors.surfaceContainerLow))
                .drawModifier(shaped(byIndex(i, this.found().length), this.colors.surfaceContainerLow))
              }
            }, (f: FoundItem) => f.item.id)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 8, right: 8 })
          .contentStartOffset(8)
          .contentEndOffset(8 + this.navBarHeight)
          .scrollBar(BarState.Off)
        } else {
          Column() {
            Blank()
            Text(tr('nothing_found_by_search'))
              .fontSize(18)
              .textAlign(TextAlign.Center)
              .fontColor(this.colors.onSurface)
              .padding({ left: 24, right: 24, top: 8, bottom: 8 })
            AppIcon({ name: 'Outlined.SearchOff', color: this.colors.onSurface, iconSize: 140 })
            Blank()
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
      .width(this.standalone || this.docked ? '100%' : '85%')
      // MainDrawerContent: min(85 % of the screen, DrawerDefaults.MaximumDrawerWidth = 360)
      .constraintSize({ maxWidth: this.standalone || this.docked ? '100%' : 360 })
      .height('100%')
      .backgroundColor(this.colors.surface)
      .borderRadius(this.standalone || this.docked ? 0 : sRadius({ topLeft: corner(28), bottomLeft: corner(28) }))
      .clip(true)
      .clipShape(shapeClip(this.standalone || this.docked ? 0 : { topLeft: corner(28), bottomLeft: corner(28) },
        this.drawerW, this.drawerH))
      .onSizeChange((o: SizeOptions, n: SizeOptions) => {
        this.drawerW = n.width as number;
        this.drawerH = n.height as number;
      })

      if (this.choiceItem !== undefined) {
        this.ChoiceSheet()
      }
      if (this.showHarmonizerPicker) {
        ColorPickerSheet({
          color: this.customHarmonizerArgb(),
          allowAlpha: false,
          simple: true,
          onSelected: (c: number) => {
            dismissConfetti();
            this.settings.put('CONFETTI_HARMONIZER', c | 0);
            setTimeout(() => showConfetti(), 200);
          },
          onDismiss: () => {
            this.showHarmonizerPicker = false;
          }
        })
      }
      if (this.textItem !== undefined) {
        this.TextDialog()
      }
      SettingsOverlays({ actions: this.actions })
    }
    .width('100%')
    .height('100%')
  }
}

// HashingType.entries: the Checksum tool's list (every digest this build can compute) minus the Haraka digests
const HASH_ALGOS: string[] = FILENAME_DIGEST_ALGOS.map((a: Algo) => a.title);

// Setting.kt title/subtitle where they differ from the shown item
const SEARCH_KEYS: Map<string, string[]> = new Map<string, string[]>([
  ['ClearCache', ['cache', 'cache_size']],
  ['ColorScheme', ['color_scheme', 'color_scheme']],
  ['CurrentVersionCode', ['app_name', 'version']],
  ['CheckUpdatesButton', ['check_updates', 'check_updates_sub']],
  ['ImagePickerMode', ['photo_picker', 'photo_picker_sub']],
  ['Presets', ['presets', 'presets_sub']],
  ['CacheAutoClearInterval', ['cache_auto_clear_interval', 'cache_auto_clear_interval_sub']],
  ['NightMode', ['night_mode', '']],
  ['SavingFolder', ['folder', '']],
  ['BrightnessEnforcement', ['brightness_enforcement', '']],
]);

function it2(g: SGroup): boolean {
  // radio groups (night mode / image source / folder) add their own side padding
  return g.id === 4 || g.id === 15;
}
