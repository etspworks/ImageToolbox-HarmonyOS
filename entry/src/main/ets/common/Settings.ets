import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { ConfigurationConstant } from '@kit.AbilityKit';
import BuildProfile from 'BuildProfile';
import { ColorScheme, ThemeOptions } from './Theme';
import { allEmojis } from './Emoji';

// Same key names as the Android DataStore (feature/settings/data/keys/SettingKeys.kt)
export const K_NIGHT_MODE = 'nightMode';
export const K_DYNAMIC_COLORS = 'dynamicColors';
export const K_AMOLED_MODE = 'amoledMode';
export const K_APP_COLOR_TUPLE = 'appColorTuple';
export const K_GROUP_OPTIONS = 'group_options';
export const K_SHOW_FAV_GROUPED = 'SHOW_FAVORITE_TOOLS_IN_GROUPED_MODE';
export const K_SHOW_FAV_LAST = 'SHOW_FAVORITE_AS_LAST';
export const K_SCREEN_ORDER = 'order';
export const K_FAVORITE_SCREENS = 'FAVORITE_SCREENS';
export const K_SCREEN_SEARCH = 'SCREEN_SEARCH_ENABLED';
export const K_ALLOW_AUTO_PASTE = 'ALLOW_AUTO_PASTE';
export const K_APP_OPEN_COUNT = 'APP_OPEN_COUNT';
export const K_MAIN_SCREEN_TITLE = 'MAIN_SCREEN_TITLE';
export const K_SHOW_TOOLS_HISTORY = 'SHOW_TOOLS_HISTORY';
export const K_LAUNCHER_MODE = 'IS_LAUNCHER_MODE';
export const K_LAST_USED_TOOLS = 'LAST_USED_TOOLS';
export const K_SUCCESSFUL_SAVES = 'SUCCESSFUL_SAVES_COUNT';
export const K_SAVED_BYTES = 'SAVED_BYTES';
export const K_LAST_ACTIVITY_DAY = 'LAST_ACTIVITY_DAY_EPOCH';
export const K_ACTIVITY_STREAK = 'CURRENT_ACTIVITY_STREAK';
export const K_SAVED_FORMATS = 'SAVED_FORMAT_COUNTERS';
export const K_INVERT_THEME = 'INVERT_THEME';
export const K_THEME_CONTRAST = 'THEME_CONTRAST_LEVEL';
export const K_FILENAME_PREFIX = 'filename';
export const K_FILENAME_SUFFIX = 'FILENAME_SUFFIX';
export const K_ADD_SIZE = 'add_size';
export const K_ADD_ORIGINAL_NAME = 'ADD_ORIGINAL_NAME';
export const K_ADD_SEQ_NUM = 'ADD_SEQ_NUM';
export const K_ADD_TIMESTAMP = 'ADD_TIMESTAMP_TO_FILENAME';
export const K_FORMATTED_TIMESTAMP = 'USE_FORMATTED_TIMESTAMP';
export const K_ENABLE_EXIT_CONFIRM = 'ENABLE_TOOL_EXIT_CONFIRMATION';
export const K_SNOWFALL_MODE = 'SNOWFALL_MODE';
export const K_FAB_ALIGNMENT = 'alignment';
export const K_CONFETTI = 'CONFETTI_ENABLED';
export const K_SECURE_MODE = 'SECURE_MODE';
export const K_DRAW_CONTAINER_SHADOWS = 'ALLOW_SHADOWS_INSTEAD_OF_BORDERS';
export const K_BORDER_WIDTH = 'borderWidth';
export const K_FONT_SCALE = 'font_scale';
export const K_USE_FULLSCREEN_SETTINGS = 'USE_FULLSCREEN_SETTINGS';
export const K_RECENT_COLORS = 'RECENT_COLORS';
export const K_FAVORITE_COLORS = 'FAVORITE_COLORS_KEY';
export const K_COLOR_TUPLES = 'color_tuples';
export const K_THEME_STYLE = 'THEME_STYLE';
export const K_USE_EMOJI_AS_PRIMARY = 'USE_EMOJI_AS_PRIMARY_COLOR';
export const K_ICON_SHAPE = 'ICON_SHAPE';
export const K_EMOJI_INDEX = 'emoji';
export const K_EMOJI_COUNT_KEY = 'em_count';
export const K_RANDOM_EMOJIS_KEY = 'USE_RANDOM_EMOJIS';
export const K_ANIMATED_EMOJIS_KEY = 'USE_ANIMATED_EMOJIS';

// dynamic-theme ColorTuple (null = derived from primary)
export class ColorTuple {
  primary: number = 0;
  secondary?: number;
  tertiary?: number;
  surface?: number;
  neutralVariant?: number;
  error?: number;
}

function optInt(s: string | undefined): number | undefined {
  if (s === undefined || s === 'null' || s.length === 0) {
    return undefined;
  }
  const v = Number.parseInt(s);
  return Number.isNaN(v) ? undefined : (v >>> 0);
}

function fmtInt(v?: number): string {
  return v === undefined ? 'null' : `${v | 0}`;
}

export function sameTuple(a: ColorTuple, b: ColorTuple): boolean {
  return a.primary === b.primary && a.secondary === b.secondary && a.tertiary === b.tertiary &&
    a.surface === b.surface && a.neutralVariant === b.neutralVariant && a.error === b.error;
}

export function parseAppColorTuple(s: string): ColorTuple | undefined {
  if (!s) {
    return undefined;
  }
  const p = s.split('*');
  const primary = optInt(p[0]);
  if (primary === undefined) {
    return undefined;
  }
  const t = new ColorTuple();
  t.primary = primary;
  t.secondary = optInt(p[1]);
  t.tertiary = optInt(p[2]);
  t.surface = optInt(p[3]);
  t.neutralVariant = optInt(p[4]);
  t.error = optInt(p[5]);
  return t;
}

export function formatAppColorTuple(t: ColorTuple): string {
  return [fmtInt(t.primary), fmtInt(t.secondary), fmtInt(t.tertiary), fmtInt(t.surface), fmtInt(t.neutralVariant),
    fmtInt(t.error)].join('*');
}

function formatListTuple(t: ColorTuple): string {
  return [fmtInt(t.primary), fmtInt(t.secondary), fmtInt(t.tertiary), fmtInt(t.surface), fmtInt(t.neutralVariant),
    fmtInt(t.error)].join('/');
}

export function parseColorTupleList(s: string): ColorTuple[] {
  const res: ColorTuple[] = [];
  if (!s) {
    return res;
  }
  for (const part of s.split('*')) {
    const p = part.split('/');
    const primary = optInt(p[0]);
    if (primary === undefined) {
      continue;
    }
    const t = new ColorTuple();
    t.primary = primary;
    t.secondary = optInt(p[1]);
    t.tertiary = optInt(p[2]);
    t.surface = optInt(p[3]);
    t.neutralVariant = optInt(p[4]);
    t.error = optInt(p[5]);
    if (!res.some((x: ColorTuple) => sameTuple(x, t))) {
      res.push(t);
    }
  }
  return res;
}

export function defaultColorTuple(): ColorTuple {
  const t = new ColorTuple();
  t.primary = DEFAULT_SEED_VALUE;
  return t;
}

const DEFAULT_SEED_VALUE: number = BuildProfile.DEBUG ? 0xFF3ADBD6 : 0xFF8FDB3A;

export const DEFAULT_SEED: number = BuildProfile.DEBUG ? 0xFF3ADBD6 : 0xFF8FDB3A;

// NightMode ordinals: Light=0, Dark=1, System=2
@ObservedV2
export class SettingsState {
  @Trace nightMode: number = 2;
  @Trace isDynamicColors: boolean = true;
  @Trace isAmoledMode: boolean = false;
  @Trace appColorTuple: string = '';
  @Trace groupOptionsByTypes: boolean = true;
  @Trace showFavoriteToolsInGroupedMode: boolean = false;
  @Trace showFavoriteAsLast: boolean = false;
  @Trace screenList: number[] = [];
  @Trace favoriteScreenList: number[] = [];
  @Trace screensSearchEnabled: boolean = false;
  @Trace allowAutoClipboardPaste: boolean = false;
  @Trace appOpenCount: number = 0;
  @Trace mainScreenTitle: string = '';
  @Trace showToolsHistory: boolean = true;
  @Trace isScreenSelectionLauncherMode: boolean = false;
  @Trace lastUsedTools: string = '';
  @Trace isInvertThemeColors: boolean = false;
  @Trace themeContrastLevel: number = 0;
  @Trace themeStyle: number = 0;
  @Trace useEmojiAsPrimaryColor: boolean = false;
  @Trace iconShape: number = 0;
  @Trace randomEmoji: number = Math.floor(Math.random() * 10000);
  @Trace systemDark: boolean = false;
  @Trace loaded: boolean = false;
  @Trace colorsVersion: number = 0;
  @Trace ver: number = 0;
  colors: ColorScheme = new ColorScheme();
  private store?: preferences.Preferences;

  isDark(): boolean {
    if (this.nightMode === 1) {
      return true;
    }
    if (this.nightMode === 0) {
      return false;
    }
    return this.systemDark;
  }

  // DynamicThemeState.updateColor / updateColorByImage (AutoContentBasedColors): a colour taken from the screen's
  // content replaces the app colour until the user goes back. Dynamic colours ignore it, like the source.
  private contentSeed: number = -1;

  setContentColor(c?: number): void {
    const allowed = this.getBool('imageMonet', true);
    const v = c !== undefined && allowed ? (c >>> 0) : -1;
    if (v !== this.contentSeed) {
      this.contentSeed = v;
      this.applyTheme();
    }
  }

  private emojiSeed: number = -1;
  private wallpaperSeed: number = -1;

  setWallpaperColor(c?: number): void {
    const v = c === undefined ? -1 : (c >>> 0);
    if (v !== this.wallpaperSeed) {
      this.wallpaperSeed = v;
      this.applyTheme();
    }
  }

  setEmojiColor(c?: number): void {
    const v = c === undefined ? -1 : (c >>> 0);
    if (v !== this.emojiSeed) {
      this.emojiSeed = v;
      this.applyTheme();
    }
  }

  seedColor(): number {
    if (this.contentSeed >= 0 && !this.isDynamicColors) {
      return this.contentSeed;
    }
    if (this.useEmojiAsPrimaryColor && this.emojiSeed >= 0 && !this.isDynamicColors) {
      return this.emojiSeed;
    }
    if (this.isDynamicColors && this.wallpaperSeed >= 0) {
      return this.wallpaperSeed;
    }
    return this.currentTuple().primary;
  }

  // appColorTuple: "primary*secondary*tertiary*surface*neutralVariant*error" (signed ints or "null")
  currentTuple(): ColorTuple {
    const t = parseAppColorTuple(this.appColorTuple);
    return t ?? defaultColorTuple();
  }

  setAppColorTuple(t: ColorTuple): void {
    this.appColorTuple = formatAppColorTuple(t);
    this.put(K_APP_COLOR_TUPLE, this.appColorTuple);
    this.applyTheme();
  }

  // color_tuples: tuples joined by "*", each "p/s/t/surface/nv/error"
  colorTupleList(): ColorTuple[] {
    const _v = this.ver;
    const res = parseColorTupleList(this.getStr(K_COLOR_TUPLES, ''));
    return res.length > 0 ? res : [defaultColorTuple()];
  }

  setColorTupleList(list: ColorTuple[]): void {
    this.put(K_COLOR_TUPLES, list.map((t: ColorTuple) => formatListTuple(t)).join('*'));
  }

  applyTheme(): void {
    const opts = new ThemeOptions();
    opts.style = this.themeStyle;
    opts.colorBlind = this.getNum('COLOR_BLIND_TYPE', -1);
    if (!(this.contentSeed >= 0 && !this.isDynamicColors) &&
      !(this.useEmojiAsPrimaryColor && this.emojiSeed >= 0 && !this.isDynamicColors)) {
      const t = this.currentTuple();
      opts.secondary = t.secondary;
      opts.tertiary = t.tertiary;
      opts.surface = t.surface;
      opts.error = t.error;
    }
    this.colors.apply(this.seedColor(), this.isDark(), this.isAmoledMode, this.themeContrastLevel,
      this.isInvertThemeColors && !this.isDynamicColors, opts);
    this.colorsVersion++;
  }

  async load(context: common.Context): Promise<void> {
    this.store = await preferences.getPreferences(context, { name: 'image_toolbox' });
    const s = this.store;
    this.nightMode = s.getSync(K_NIGHT_MODE, 2) as number;
    this.isDynamicColors = s.getSync(K_DYNAMIC_COLORS, true) as boolean;
    this.isAmoledMode = s.getSync(K_AMOLED_MODE, false) as boolean;
    this.appColorTuple = s.getSync(K_APP_COLOR_TUPLE, '') as string;
    this.groupOptionsByTypes = s.getSync(K_GROUP_OPTIONS, true) as boolean;
    this.showFavoriteToolsInGroupedMode = s.getSync(K_SHOW_FAV_GROUPED, false) as boolean;
    this.showFavoriteAsLast = s.getSync(K_SHOW_FAV_LAST, false) as boolean;
    this.screenList = parseIds(s.getSync(K_SCREEN_ORDER, '') as string);
    this.favoriteScreenList = parseIds(s.getSync(K_FAVORITE_SCREENS, '') as string);
    this.screensSearchEnabled = s.getSync(K_SCREEN_SEARCH, false) as boolean;
    this.allowAutoClipboardPaste = s.getSync(K_ALLOW_AUTO_PASTE, false) as boolean;
    this.appOpenCount = s.getSync(K_APP_OPEN_COUNT, 0) as number;
    this.mainScreenTitle = s.getSync(K_MAIN_SCREEN_TITLE, '') as string;
    this.showToolsHistory = s.getSync(K_SHOW_TOOLS_HISTORY, true) as boolean;
    this.isScreenSelectionLauncherMode = s.getSync(K_LAUNCHER_MODE, false) as boolean;
    this.lastUsedTools = s.getSync(K_LAST_USED_TOOLS, '') as string;
    this.isInvertThemeColors = s.getSync(K_INVERT_THEME, false) as boolean;
    this.themeContrastLevel = s.getSync(K_THEME_CONTRAST, 0) as number;
    this.themeStyle = s.getSync(K_THEME_STYLE, 0) as number;
    this.useEmojiAsPrimaryColor = s.getSync(K_USE_EMOJI_AS_PRIMARY, false) as boolean;
    this.iconShape = s.getSync(K_ICON_SHAPE, 0) as number;
    this.appContext = context.getApplicationContext();
    this.systemFontScale = (context as common.UIAbilityContext).config?.fontSizeScale ?? 1;
    this.applyFontScale();
    this.systemDark = (context as common.UIAbilityContext).config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    this.applyTheme();
    this.loaded = true;
  }

  getNum(key: string, def: number): number {
    return this.store ? this.store.getSync(key, def) as number : def;
  }

  getBool(key: string, def: boolean): boolean {
    return this.store ? this.store.getSync(key, def) as boolean : def;
  }

  getStr(key: string, def: string): string {
    return this.store ? this.store.getSync(key, def) as string : def;
  }

  // stringSetPreferencesKey values are kept as string arrays
  getArr(key: string): string[] {
    if (!this.store) {
      return [];
    }
    const v = this.store.getSync(key, [] as string[]);
    return Array.isArray(v) ? (v as string[]).slice() : [];
  }

  put(key: string, value: preferences.ValueType): void {
    if (!this.store) {
      return;
    }
    this.store.putSync(key, value);
    this.store.flush();
    this.ver++;
    if (key === K_FONT_SCALE) {
      this.applyFontScale();
    } else if (key === 'COLOR_BLIND_TYPE') {
      this.applyTheme();
    }
  }

  private appContext: common.ApplicationContext | undefined = undefined;
  private systemFontScale: number = 1;

  // ComposeActivity.adjustFontSize: font_scale (default 1; < 0.5 = the system's scale) for all app text
  applyFontScale(): void {
    if (!this.appContext) {
      return;
    }
    const v = this.getNum(K_FONT_SCALE, 1);
    try {
      this.appContext.setFontSizeScale(v >= 0.5 ? v : this.systemFontScale);
    } catch (e) {
      // older systems without app font scaling keep the system scale
    }
  }

  remove(key: string): void {
    if (!this.store) {
      return;
    }
    this.store.deleteSync(key);
    this.store.flush();
    this.ver++;
  }

  has(key: string): boolean {
    return this.store ? this.store.hasSync(key) : false;
  }

  // reactive reads: they register the caller on `ver`, so a build re-runs after any put()
  bool(key: string, def: boolean): boolean {
    this.ver;
    return this.getBool(key, def);
  }

  num(key: string, def: number): number {
    this.ver;
    return this.getNum(key, def);
  }

  str(key: string, def: string): string {
    this.ver;
    return this.getStr(key, def);
  }

  allEntries(): Record<string, preferences.ValueType> {
    return this.store ? this.store.getAllSync() as Record<string, preferences.ValueType> : {};
  }

  clearAll(): void {
    if (!this.store) {
      return;
    }
    this.store.clearSync();
    this.store.flush();
    this.ver++;
  }

  reloadFlags(): void {
    const s = this.store;
    if (!s) {
      return;
    }
    this.isDynamicColors = s.getSync(K_DYNAMIC_COLORS, true) as boolean;
    this.isAmoledMode = s.getSync(K_AMOLED_MODE, false) as boolean;
    this.groupOptionsByTypes = s.getSync(K_GROUP_OPTIONS, true) as boolean;
    this.showFavoriteToolsInGroupedMode = s.getSync(K_SHOW_FAV_GROUPED, false) as boolean;
    this.showFavoriteAsLast = s.getSync(K_SHOW_FAV_LAST, false) as boolean;
    this.screensSearchEnabled = s.getSync(K_SCREEN_SEARCH, false) as boolean;
    this.allowAutoClipboardPaste = s.getSync(K_ALLOW_AUTO_PASTE, false) as boolean;
    this.showToolsHistory = s.getSync(K_SHOW_TOOLS_HISTORY, true) as boolean;
    this.isScreenSelectionLauncherMode = s.getSync(K_LAUNCHER_MODE, false) as boolean;
    this.iconShape = s.getSync(K_ICON_SHAPE, 0) as number;
    this.applyTheme();
  }

  // selectedEmojiIndex: "emoji" (-1 = disabled); with random emojis a random index, re-picked on navigation
  selectedEmojiIndex(): number {
    const v = this.num(K_EMOJI_INDEX, 0);
    const count = allEmojis().length;
    if (v < 0 || count === 0) {
      return -1;
    }
    if (this.bool(K_RANDOM_EMOJIS_KEY, false)) {
      return this.randomEmoji % count;
    }
    return v < count ? v : -1;
  }

  rerollEmoji(): void {
    if (this.getBool(K_RANDOM_EMOJIS_KEY, false)) {
      this.randomEmoji = Math.floor(Math.random() * Math.max(1, allEmojis().length));
      this.refreshEmojiTheme();
    }
  }

  // useEmojiAsPrimaryColor follows the shown emoji
  refreshEmojiTheme: () => void = () => {
  };

  emojisCount(): number {
    return this.num(K_EMOJI_COUNT_KEY, 1);
  }

  // ICON_SHAPE: index into IconShape.entries (-1 = no container)
  setIconShape(i: number): void {
    this.iconShape = i;
    this.put(K_ICON_SHAPE, i);
  }

  incrementOpenCount(): void {
    this.appOpenCount = this.appOpenCount + 1;
    this.put(K_APP_OPEN_COUNT, this.appOpenCount);
  }

  // SCREEN_ORDER "id/id/..." (ScreenOrderSettingItem)
  setScreenList(ids: number[]): void {
    this.screenList = ids.slice();
    this.put(K_SCREEN_ORDER, ids.join('/'));
  }

  toggleFavorite(id: number): void {
    const list = this.favoriteScreenList.slice();
    const idx = list.indexOf(id);
    if (idx >= 0) {
      list.splice(idx, 1);
    } else {
      list.push(id);
    }
    this.favoriteScreenList = list;
    this.put(K_FAVORITE_SCREENS, list.join('/'));
  }

  setBool(key: string, value: boolean): void {
    this.put(key, value);
  }

  // AppHistoryRepository.registerSuccessfulSave: SUCCESSFUL_SAVES_COUNT, SAVED_BYTES, SAVED_FORMAT_COUNTERS
  // (json {"jpg":3,...})
  registerSuccessfulSave(savedBytes: number, savedFormat: string): void {
    this.put(K_SUCCESSFUL_SAVES, this.getNum(K_SUCCESSFUL_SAVES, 0) + 1);
    this.put(K_SAVED_BYTES, this.getNum(K_SAVED_BYTES, 0) + Math.max(0, savedBytes));
    const format = savedFormat.toLowerCase().trim();
    if (format.length > 0) {
      const counters = this.savedFormatCounts();
      counters[format] = (counters[format] ?? 0) + 1;
      this.put(K_SAVED_FORMATS, JSON.stringify(counters));
    }
    this.ver++;
    // FileControllerEventsHandler: successfulSaveEvents -> shouldReturnToExternalAppAfterSave -> 1 s -> finishAffinity
    if (this.externalLaunch && this.getBool('RETURN_TO_EXTERNAL_APP_AFTER_SAVE', false)) {
      setTimeout(() => {
        const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
        ctx?.terminateSelf();
      }, 1000);
    }
  }

  // RootComponent.isExternalLaunch: the app was started (or brought back) by another app with data
  externalLaunch: boolean = false;

  savedFormatCounts(): Record<string, number> {
    try {
      const raw = this.getStr(K_SAVED_FORMATS, '');
      return raw.length > 0 ? JSON.parse(raw) as Record<string, number> : {};
    } catch (e) {
      return {};
    }
  }

  // resetUsageStatistics
  resetUsageStatistics(): void {
    [K_LAST_USED_TOOLS, K_SUCCESSFUL_SAVES, K_SAVED_BYTES, K_LAST_ACTIVITY_DAY, K_ACTIVITY_STREAK, K_SAVED_FORMATS]
      .forEach((k: string) => this.remove(k));
    this.lastUsedTools = '';
    this.ver++;
  }

  // LAST_USED_TOOLS: Android stores a json list; we keep "id:count:time" entries joined by ','
  recordToolUse(id: number): void {
    // pushLastTool: the activity streak grows on consecutive days and restarts after a gap
    const today = Math.floor((Date.now() - new Date().getTimezoneOffset() * 60000) / 86400000);
    const lastDay = this.getNum(K_LAST_ACTIVITY_DAY, 0);
    if (lastDay !== today) {
      this.put(K_ACTIVITY_STREAK, lastDay === today - 1 ? this.getNum(K_ACTIVITY_STREAK, 0) + 1 : 1);
      this.put(K_LAST_ACTIVITY_DAY, today);
    }
    const entries = parseLastUsed(this.lastUsedTools);
    const now = Date.now();
    let found = false;
    for (const e of entries) {
      if (e.id === id) {
        e.count += 1;
        e.time = now;
        found = true;
      }
    }
    if (!found) {
      const e = new LastUsedEntry();
      e.id = id;
      e.count = 1;
      e.time = now;
      entries.push(e);
    }
    this.lastUsedTools = entries.map((e: LastUsedEntry) => `${e.id}:${e.count}:${e.time}`).join(',');
    this.put(K_LAST_USED_TOOLS, this.lastUsedTools);
  }

  // RECENT_COLORS: string set of signed color ints (newest first, max 30);
  // FAVORITE_COLORS_KEY: color ints joined by "/" (same as AndroidSettingsManager)
  recentColors(): number[] {
    if (!this.store) {
      return [];
    }
    const raw = this.store.getSync(K_RECENT_COLORS, [] as string[]);
    const list = Array.isArray(raw) ? raw as string[] : [];
    return list.map((s: string) => Number.parseInt(s)).filter((n: number) => !Number.isNaN(n))
      .map((n: number) => n >>> 0);
  }

  addRecentColor(argb: number): void {
    const list = [argb >>> 0].concat(this.recentColors().filter((c: number) => c !== (argb >>> 0))).slice(0, 30);
    this.put(K_RECENT_COLORS, list.map((c: number) => `${c | 0}`));
    this.colorsVersion++;
  }

  clearRecentColors(): void {
    this.put(K_RECENT_COLORS, [] as string[]);
    this.colorsVersion++;
  }

  favoriteColors(): number[] {
    return parseIds(this.getStr(K_FAVORITE_COLORS, '')).map((n: number) => n >>> 0);
  }

  toggleFavoriteColor(argb: number): void {
    const c = argb >>> 0;
    const list = this.favoriteColors();
    const res = list.indexOf(c) >= 0 ? list.filter((x: number) => x !== c) : [c].concat(list);
    this.put(K_FAVORITE_COLORS, res.map((x: number) => `${x | 0}`).join('/'));
    this.colorsVersion++;
  }

  recentToolIds(limit: number): number[] {
    const entries = parseLastUsed(this.lastUsedTools);
    entries.sort((a: LastUsedEntry, b: LastUsedEntry) => b.time - a.time);
    return entries.slice(0, limit).map((e: LastUsedEntry) => e.id);
  }
}

export class LastUsedEntry {
  id: number = 0;
  count: number = 0;
  time: number = 0;
}

export function parseLastUsed(s: string): LastUsedEntry[] {
  const res: LastUsedEntry[] = [];
  if (!s) {
    return res;
  }
  for (const part of s.split(',')) {
    const p = part.split(':');
    if (p.length >= 3) {
      const e = new LastUsedEntry();
      e.id = Number.parseInt(p[0]);
      e.count = Number.parseInt(p[1]);
      e.time = Number.parseInt(p[2]);
      if (!Number.isNaN(e.id)) {
        res.push(e);
      }
    }
  }
  return res;
}

function parseIds(s: string): number[] {
  if (!s) {
    return [];
  }
  const res: number[] = [];
  for (const p of s.split('/')) {
    const v = Number.parseInt(p);
    if (!Number.isNaN(v)) {
      res.push(v);
    }
  }
  return res;
}

export const appSettings: SettingsState = new SettingsState();
