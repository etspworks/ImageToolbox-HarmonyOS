import { appSettings } from '../common/Settings';
import { blendArgb, ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { ModalSheet } from '../components/ModalSheet';
import { currentLanguageTag, LANGUAGE_FOLDERS, loadLanguage, tr, folderForLanguage } from '../common/Strings';
import { AlertOverlay } from '../components/AlertOverlay';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { byIndex, sBg, sBorder, shaped, sRadius } from '../components/Shapes';
import { ScaleModesInfo } from '../components/ScaleModeSelector';
import { humanSize, saveWithPicker, shareUris } from '../common/ImageCore';
import { Logger, LOGS_FILENAME } from '../common/Logger';
import { tryGetUpdate, UPDATES_AVAILABLE } from '../common/Updates';
import { borderWidthSetting } from '../common/Container';
import {
  customFonts, defaultFonts, FontEntry, isFontFile, K_CUSTOM_FONTS, K_SELECTED_FONT, restartApp, selectedFont,
  selectedFontKey
} from '../common/AppFont';
import { zlib } from '@kit.BasicServicesKit';
import { fileUri } from '@kit.CoreFileKit';
import { ANDROID_PROJECT_LINKS_VISIBLE, K_BRIGHTNESS_SCREENS, K_HIDDEN_FOR_SHARE, K_SAVE_FOLDER_URI } from './SettingsModel';
import { EditPresetsSheet } from '../components/EditPresetsSheet';
import { presetValues } from '../components/PresetSelector';
import { ALL_ENTRIES, findScreen, ScreenInfo } from '../common/Screens';
import { applySystemBars } from '../common/WindowUtil';
import { constructImageFilename, FP_DEFAULT, FP_FOR_ORIGINAL, SaveTarget } from '../common/Filename';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { window } from '@kit.ArkUI';
import {
  appToast, OverwriteResult, showFailureToast, showSavedToFolderToast, showToast, toasts
} from '../common/Toast';
import { ColorSchemeSheet } from './ColorSchemeSheet';
import { IconShapeSheet } from './IconShapeSheet';
import { EmojiSheet } from './EmojiSheet';
import { MarkupTextDefaultsSheet } from '../tools/markup/MarkupTextDefaultsSheet';
import { ScreenOrderSheet } from './ScreenOrderSheet';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { openOneTimeSaveManager } from '../common/OneTimeSave';

// core/domain/Constants.kt
export const AUTHOR_NICK = 'T8RIN';
export const AUTHOR_EMAIL = 'open.t8rin@internet.ru';
export const AUTHOR_TELEGRAM = `http://t.me/${AUTHOR_NICK}`;
export const TELEGRAM_GROUP_LINK = 'https://t.me/t8rin_imagetoolbox';
export const TELEGRAM_CHANNEL_LINK = 'https://t.me/t8rin_imagetoolbox_ci';
export const AUTHOR_GITHUB = `https://github.com/${AUTHOR_NICK}`;
export const APP_GITHUB_LINK = `${AUTHOR_GITHUB}/ImageToolbox`;
export const ISSUE_TRACKER = `${APP_GITHUB_LINK}/issues`;
export const APP_RELEASES = `${APP_GITHUB_LINK}/releases`;
export const WEBLATE_LINK = 'https://hosted.weblate.org/engage/image-resizer/';
export const BACKUP_FILE_EXT = 'imtbx_backup';

// SettingsManager.restoreFromBackupFile: settings restore picker, or a backup file opened / shared into the app
export async function restoreBackupUri(uri: string): Promise<void> {
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const st = fs.statSync(f.fd);
    const buf = new ArrayBuffer(st.size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
    const obj = JSON.parse(text) as Record<string, Object>;
    if (obj === null || typeof obj !== 'object') {
      throw new Error(tr('wrong_backup_file'));
    }
    appSettings.clearAll();
    Object.keys(obj).forEach((k: string) => {
      const v = obj[k];
      if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') {
        appSettings.put(k, v);
      } else if (Array.isArray(v)) {
        appSettings.put(k, (v as Object[]).map((x: Object) => `${x}`));
      }
    });
    await appSettings.load(ctx());
    toasts.showToast({ message: tr('settings_restored') });
  } catch (e) {
    toasts.showToast({ message: tr('smth_went_wrong', `${(e as Error).message ?? e}`) });
  }
}
export const APP_VERSION = '4.2.0-foss';
export const VERSION_CODE = 267;

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

// a port-only text from resources/base/element/string.json (tr() reads only the upstream strings.xml)
function portString(name: string): string {
  try {
    return ctx().resourceManager.getStringByNameSync(name);
  } catch (e) {
    return name;
  }
}

// SafeUriHandler.openUri: the uri as it is, then (www. -> https://, no scheme -> https:// + uri), else the
// "Cannot open uri" failure toast
async function rawOpenUri(uri: string): Promise<void> {
  if (/^https?:\/\//i.test(uri)) {
    await ctx().openLink(uri, { appLinkingOnly: false });
  } else {
    await ctx().startAbility({ action: 'ohos.want.action.viewData', uri: uri });
  }
}

export async function openUrl(url: string): Promise<void> {
  try {
    await rawOpenUri(url);
    return;
  } catch (e) {
  }
  try {
    const t = url.trim();
    let modified = t;
    if (t.toLowerCase().startsWith('www.')) {
      modified = 'https://' + t.substring(4);
    } else if (!t.startsWith('http://') && !t.startsWith('https://')) {
      modified = 'https://' + t;
    }
    await rawOpenUri(modified);
    return;
  } catch (e) {
  }
  showFailureToast(tr('cannot_open_uri', url));
}

// yyyy-MM-dd_HH-mm-ss (core/domain/utils/TimeUtils.kt timestamp())
export function timestamp(d: Date = new Date()): string {
  const p = (n: number): string => n < 10 ? `0${n}` : `${n}`;
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}-` +
    `${p(d.getSeconds())}`;
}

// SettingsManager.createLogsExport + shareUri: a zip of the log file and a settings backup, shared
export async function shareLogsExport(): Promise<void> {
  Logger.log('SettingsManager', 'Start Logs Export');
  const c = ctx();
  const dir = `${c.cacheDir}/logs_export`;
  try {
    fs.rmdirSync(dir);
  } catch (e) {
  }
  fs.mkdirSync(dir);
  const logs = `${dir}/${LOGS_FILENAME}`;
  if (Logger.filePath().length > 0 && fs.accessSync(Logger.filePath())) {
    fs.copyFileSync(Logger.filePath(), logs);
  } else {
    fs.closeSync(fs.openSync(logs, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE));
  }
  const backup = `${dir}/image_toolbox_${timestamp()}.${BACKUP_FILE_EXT}`;
  const bf = fs.openSync(backup, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.writeSync(bf.fd, JSON.stringify(appSettings.allEntries()));
  fs.closeSync(bf);
  const zip = `${c.cacheDir}/image_toolbox_logs_${timestamp()}.zip`;
  await zlib.compressFiles([logs, backup], zip, {});
  await shareUris(c, [fileUri.getUriFromPath(zip)], 'application/zip');
}

function dirSize(path: string): number {
  let total = 0;
  try {
    for (const name of fs.listFileSync(path)) {
      const p = `${path}/${name}`;
      const st = fs.statSync(p);
      total += st.isDirectory() ? dirSize(p) : st.size;
    }
  } catch (e) {
  }
  return total;
}

export function cacheSize(): number {
  return dirSize(ctx().cacheDir);
}

export function clearCacheDir(): void {
  const dir = ctx().cacheDir;
  try {
    for (const name of fs.listFileSync(dir)) {
      const p = `${dir}/${name}`;
      try {
        if (fs.statSync(p).isDirectory()) {
          fs.rmdirSync(p);
        } else {
          fs.unlinkSync(p);
        }
      } catch (e) {
      }
    }
  } catch (e) {
  }
}

// AutoCacheCleanupUseCaseImpl.clearCacheIfNeeded (called at app launch)
export function clearCacheIfNeeded(): void {
  if (!appSettings.getBool('auto_clear', false)) {
    return;
  }
  const limit = appSettings.getNum('CACHE_AUTO_CLEAR_LIMIT_BYTES', 20 * 1024 * 1024);
  if (cacheSize() <= limit) {
    return;
  }
  const now = Date.now();
  const key = appSettings.getStr('CACHE_AUTO_CLEAR_INTERVAL', 'on_app_launch');
  const days = key === 'day' ? 1 : key === 'week' ? 7 : key === 'month' ? 30 : 0;
  const last = appSettings.getNum('LAST_CACHE_AUTO_CLEAR_TIMESTAMP_MILLIS', 0);
  const elapsed = days === 0 || last <= 0 || now - last >= days * 24 * 3600 * 1000;
  if (!elapsed) {
    return;
  }
  clearCacheDir();
  appSettings.put('LAST_CACHE_AUTO_CLEAR_TIMESTAMP_MILLIS', now);
}

// language folder -> BCP 47 tag for i18n
export function tagForFolder(folder: string): string {
  if (folder === 'in') {
    return 'id';
  }
  if (folder === 'iw') {
    return 'he';
  }
  if (folder === 'pt-rBR') {
    return 'pt-BR';
  }
  if (folder === 'zh-rCN') {
    return 'zh-Hans';
  }
  if (folder === 'zh-rTW') {
    return 'zh-Hant';
  }
  return folder;
}

export class LangEntry {
  tag: string = '';
  name: string = '';
}

export function languageEntries(): LangEntry[] {
  const res: LangEntry[] = [];
  const add = (tag: string): void => {
    const e = new LangEntry();
    e.tag = tag;
    try {
      const n = i18n.System.getDisplayLanguage(tag, tag, true);
      e.name = n.length > 0 ? n.substring(0, 1).toUpperCase() + n.substring(1) : tag;
    } catch (err) {
      e.name = tag;
    }
    res.push(e);
  };
  add('en');
  LANGUAGE_FOLDERS.forEach((f: string) => add(tagForFolder(f)));
  return res;
}

function appPreferredLanguage(): string {
  try {
    return i18n.System.getAppPreferredLanguage();
  } catch (e) {
    return '';
  }
}

// FilenamePattern.entries (value, title suffix, description key, has upper variant)
export class PatternEntry {
  value: string;
  title: string;
  descKey: string;
  upper: boolean;

  constructor(value: string, title: string, descKey: string, upper: boolean) {
    this.value = value;
    this.title = title;
    this.descKey = descKey;
    this.upper = upper;
  }
}

export const PATTERN_ENTRIES: PatternEntry[] = [
  new PatternEntry('\\p', '\\p', 'prefix_pattern_description', true),
  new PatternEntry('\\o', '\\o{start:end}', 'original_filename_pattern_description', true),
  new PatternEntry('\\w', '\\w', 'width_pattern_description', false),
  new PatternEntry('\\h', '\\h', 'height_pattern_description', false),
  new PatternEntry('\\d', '\\d{pattern}', 'formatted_timestamp_pattern_description', true),
  new PatternEntry('\\r', '\\r{count}', 'random_numbers_pattern_description', false),
  new PatternEntry('\\c', '\\c{start:step:padding}', 'sequence_number_pattern_description', false),
  new PatternEntry('\\f', '\\f', 'parent_folder_pattern_description', true),
  new PatternEntry('\\u', '\\u', 'uuid_pattern_description', true),
  new PatternEntry('\\i', '\\i', 'preset_info_pattern_description', true),
  new PatternEntry('\\m', '\\m', 'scale_mode_pattern_description', true),
  new PatternEntry('\\s', '\\s', 'suffix_pattern_description', true),
  new PatternEntry('\\e', '\\e', 'extension_pattern_description', true),
];

// FilenamePattern.FileSize (only offered by Batch Rename)
export const FILE_SIZE_PATTERN = new PatternEntry('\\z', '\\z{unit}', 'file_size_pattern_description', false);

// PATTERN_TOKENS (kind 1) / UPPER_PATTERN_TOKENS (kind 2); kind 0 = plain text
export class PatternSegment {
  text: string;
  kind: number;

  constructor(text: string, kind: number) {
    this.text = text;
    this.kind = kind;
  }
}

// PatternHighlightTransformation.default() / forPatterns(allowed): lower = the allowed tokens' letters, upper = the
// letters of FilenamePattern.upperEntries among them
export function patternSegments(v: string, lower: string = 'pwdhrcoimsefu', upper: string = 'PDOIMSEFU'):
  PatternSegment[] {
  const out: PatternSegment[] = [];
  const re = new RegExp(`\\\\([${lower}]|[${upper}])(\\{[^}]*\\})?`, 'g');
  let last = 0;
  let m = re.exec(v);
  while (m !== null) {
    if (m.index > last) {
      out.push(new PatternSegment(v.substring(last, m.index), 0));
    }
    const letter = m[1];
    out.push(new PatternSegment(m[0], letter === letter.toLowerCase() ? 1 : 2));
    last = m.index + m[0].length;
    m = re.exec(v);
  }
  if (last < v.length) {
    out.push(new PatternSegment(v.substring(last), 0));
  }
  return out;
}

export const JAVA_FORMAT_SPECIFICATION = 'https://docs.oracle.com/javase/7/docs/api/java/text/SimpleDateFormat.html';

// FilenamePatternSettingItem's example: aasparkles.svg 123x456, sequence 1, preset 95 %
export function exampleFilename(pattern: string): string {
  // ImageInfo() defaults to the JPG format
  const t = SaveTarget.of('file:///android_asset/svg/emotions/aasparkles.svg', 123, 456, 'jpg', 1);
  t.presetInfo = '95%';
  t.data = new Uint8Array(1);
  try {
    return constructImageFilename(t, undefined, pattern);
  } catch (e) {
    return '';
  }
}

export function currentPattern(): string {
  const p = appSettings.getStr('FILENAME_PATTERN', '').trim();
  if (p.length > 0) {
    return p;
  }
  return appSettings.getBool('ADD_ORIGINAL_NAME', false) ? FP_FOR_ORIGINAL : FP_DEFAULT;
}

@ObservedV2
export class SettingsActions {
  @Trace dialog: string = '';
  @Trace patternValue: string = '';
  @Trace patternCaret: number = 0;
  @Trace cache: string = '';
  @Trace langVersion: number = 0;
  onNavigate: (route: string) => void = () => {
  };

  refreshCache(): void {
    this.cache = humanSize(cacheSize());
  }

  @Trace fontKey: string = '0';
  @Trace revealedFont: string = '';
  @Trace fontsVersion: number = 0;

  customFontList(): FontEntry[] {
    this.fontsVersion;
    return customFonts();
  }

  // setFont + recreate()
  selectFont(f: FontEntry): void {
    this.revealedFont = '';
    if (f.key === this.fontKey) {
      return;
    }
    appSettings.put(K_SELECTED_FONT, f.key);
    this.fontKey = f.key;
    setTimeout(() => restartApp(), 300);
  }

  // importCustomFont: copied to filesDir/customFonts; anything but a TTF/OTF is refused ("wrong_font")
  async importFont(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['Fonts|.ttf,.otf', 'All|.*'];
      const uris = await new picker.DocumentViewPicker(ctx()).select(opts);
      if (uris.length === 0) {
        return;
      }
      const dir = `${ctx().filesDir}/customFonts`;
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      const decoded = decodeURIComponent(uris[0]);
      const filename = decoded.substring(decoded.lastIndexOf('/') + 1) || `font${Math.floor(Math.random() * 1e9)}.ttf`;
      const path = `${dir}/${filename}`;
      const src = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      try {
        fs.copyFileSync(src.fd, path);
      } finally {
        fs.closeSync(src);
      }
      if (!isFontFile(path)) {
        fs.unlinkSync(path);
        showToast(tr('wrong_font'), 'Rounded.TextFields');
        return;
      }
      const name = filename.replace(/\.[^.]*$/, '').replace(/[:\-_.,]/g, ' ');
      const key = `${name}:${path}`;
      const list = appSettings.getArr(K_CUSTOM_FONTS).filter((s: string) => !s.endsWith(`:${path}`));
      list.push(key);
      appSettings.put(K_CUSTOM_FONTS, list);
      this.fontsVersion++;
      appSettings.put(K_SELECTED_FONT, key);
      this.fontKey = key;
      setTimeout(() => restartApp(), 300);
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as Error).message ?? '') });
    }
  }

  // removeCustomFont: the file goes, the app font falls back to System
  removeFont(f: FontEntry): void {
    try {
      fs.unlinkSync(f.file);
    } catch (e) {
    }
    appSettings.put(K_CUSTOM_FONTS, appSettings.getArr(K_CUSTOM_FONTS).filter((s: string) => s !== f.key));
    this.fontsVersion++;
    this.revealedFont = '';
    const wasSelected = this.fontKey === f.key;
    appSettings.put(K_SELECTED_FONT, '0');
    this.fontKey = '0';
    if (wasSelected) {
      setTimeout(() => restartApp(), 300);
    }
  }

  // createCustomFontsExport: a zip of the imported fonts, saved where the user chooses
  async exportFonts(): Promise<void> {
    try {
      const dir = `${ctx().filesDir}/customFonts`;
      const files = fs.listFileSync(dir).map((n: string) => `${dir}/${n}`);
      const zip = `${ctx().cacheDir}/fonts_export.zip`;
      await zlib.compressFiles(files, zip, {});
      const f = fs.openSync(zip, fs.OpenMode.READ_ONLY);
      const buf = new ArrayBuffer(fs.statSync(f.fd).size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const u = await saveWithPicker(ctx(), `FONTS_EXPORT_${timestamp()}.zip`, buf);
      if (u.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as Error).message ?? '') });
    }
  }

  private versionClicks: number = 0;
  private versionTimer: number = -1;

  // CurrentVersionCode: 3 quick taps open the easter egg; a single tap (500 ms debounce) checks for updates
  versionClick(): void {
    this.versionClicks++;
    if (this.versionClicks >= 3) {
      this.versionClicks = 0;
      clearTimeout(this.versionTimer);
      this.onNavigate('EasterEgg');
      return;
    }
    clearTimeout(this.versionTimer);
    this.versionTimer = setTimeout(() => {
      const n = this.versionClicks;
      this.versionClicks = 0;
      if (n === 1) {
        appToast.dismiss();
        tryGetUpdate(true);
      }
    }, 500);
  }

  hasEditIcon(id: string): boolean {
    return id === 'ChangeLanguage' || id === 'ChangeFont' || id === 'FilenamePattern' || id === 'BrightnessEnforcement' || id === 'DefaultImageFormat' ||
      id === 'DefaultScaleMode' || id === 'ScreenOrder';
  }

  subtitleFor(id: string): string | undefined {
    if (id === 'ClearCache') {
      return tr('found_s', this.cache);
    }
    if (id === 'BrightnessEnforcement' || id === 'ToolsHiddenForShare') {
      appSettings.ver;
      const names = appSettings.getStr(id === 'BrightnessEnforcement' ? K_BRIGHTNESS_SCREENS : K_HIDDEN_FOR_SHARE, '')
        .split('/')
        .map((s: string) => findScreen(parseInt(s, 10)))
        .filter((s?: ScreenInfo) => s !== undefined).map((s?: ScreenInfo) => s!.title);
      return names.length > 0 ? names.join(', ') : tr('disabled');
    }
    if (id === 'Presets') {
      appSettings.ver;
      return presetValues().join(', ');
    }
    if (id === 'FilenamePattern') {
      appSettings.ver;
      return exampleFilename(currentPattern());
    }
    if (id === 'CurrentVersionCode') {
      return `${APP_VERSION} (${VERSION_CODE})`;
    }
    if (id === 'CheckUpdatesButton' && !UPDATES_AVAILABLE) {
      // the Updates group is greyed out on HarmonyOS (UPDATES_AVAILABLE in common/Updates.ets)
      return portString('not_available_on_harmonyos');
    }
    if (id === 'ChangeFont') {
      appSettings.ver;
      const f = selectedFont();
      return f.name.length > 0 ? f.name : tr('system');
    }
    if (id === 'ChangeLanguage') {
      this.langVersion;
      const pref = appPreferredLanguage();
      const tag = pref.length > 0 && pref !== 'default' ? pref : '';
      if (tag.length === 0) {
        return tr('system');
      }
      const e = languageEntries().find((l: LangEntry) => folderForLanguage(l.tag) === folderForLanguage(tag));
      return e ? e.name : tag;
    }
    return undefined;
  }

  afterChange(id: string): void {
    if (id === 'SecureMode') {
      applySecureMode();
    }
    if (id === 'SystemBarsVisibility') {
      applySystemBars();
    }
    // AllowBetasSettingItem: toggleAllowBetas() then tryGetUpdate()
    if (id === 'AllowBetas') {
      tryGetUpdate();
    }
  }

  click(id: string): void {
    switch (id) {
      case 'Author':
        this.dialog = 'author';
        break;
      case 'ColorScheme':
        this.dialog = 'colorScheme';
        break;
      case 'IconShape':
        this.dialog = 'iconShape';
        break;
      case 'Emoji':
        this.dialog = 'emoji';
        break;
      case 'MarkupLayerTextDefaults':
        this.dialog = 'markupDefaults';
        break;
      case 'ScreenOrder':
        this.dialog = 'screenOrder';
        break;
      case 'ClearCache':
        clearCacheDir();
        this.refreshCache();
        break;
      case 'Backup':
        this.backup();
        break;
      case 'Restore':
        this.restore();
        break;
      case 'Reset':
        this.dialog = 'reset';
        break;
      case 'ChangeLanguage':
        this.dialog = 'language';
        break;
      case 'BrightnessEnforcement':
        this.dialog = 'brightness';
        break;
      case 'ToolsHiddenForShare':
        this.dialog = 'hiddenForShare';
        break;
      case 'Presets':
        this.dialog = 'presets';
        break;
      case 'FilenamePattern':
        this.patternValue = currentPattern();
        this.patternCaret = this.patternValue.length;
        this.dialog = 'pattern';
        break;
      case 'HelpTranslate':
        openUrl(WEBLATE_LINK);
        break;
      case 'IssueTracker':
        openUrl(ISSUE_TRACKER);
        break;
      case 'TelegramGroup':
        openUrl(TELEGRAM_GROUP_LINK);
        break;
      case 'TelegramChannel':
        openUrl(TELEGRAM_CHANNEL_LINK);
        break;
      case 'SourceCode':
        openUrl(APP_GITHUB_LINK);
        break;
      case 'CheckUpdatesButton':
        tryGetUpdate(true);
        break;
      case 'ChangeFont':
        this.fontKey = selectedFontKey();
        this.revealedFont = '';
        this.dialog = 'font';
        break;
      case 'CurrentVersionCode':
        this.versionClick();
        break;
      case 'AppUsageStatistics':
        this.onNavigate('UsageStatistics');
        break;
      case 'SendLogs':
        shareLogsExport().catch((e: Error) => Logger.error('SettingsManager', e));
        break;
      case 'OneTimeSaveLocation':
        // OneTimeSaveLocationSettingItem: OneTimeSaveLocationSelectionDialog(onSaveRequest = null)
        openOneTimeSaveManager();
        break;
      default:
        this.onNavigate(id);
        break;
    }
  }

  // createBackupFile(): the whole settings store; HarmonyOS writes it as JSON (the Android file is a DataStore
  // protobuf, which only the Android app can read)
  async backup(): Promise<void> {
    try {
      const all = appSettings.allEntries();
      const json = JSON.stringify(all);
      const enc = new util.TextEncoder();
      const data = enc.encodeInto(json).buffer;
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [`image_toolbox_${timestamp()}.${BACKUP_FILE_EXT}`];
      const uris = await new picker.DocumentViewPicker(ctx()).save(opts);
      if (uris.length === 0) {
        return;
      }
      const f = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, data);
      fs.closeSync(f);
      // parseFileSaveResult: saved_to_without_filename with an empty folder ("Saved to folder"), Save icon and
      // confetti; the folder of an earlier tool save must not leak into this toast
      OverwriteResult.folder = '';
      OverwriteResult.fileName = '';
      OverwriteResult.names = [];
      OverwriteResult.copiedOnly = false;
      showSavedToFolderToast();
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', `${e}`) });
    }
  }

  async restore(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(ctx()).select(opts);
      if (uris.length === 0) {
        return;
      }
      await restoreBackupUri(uris[0]);
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', `${(e as Error).message ?? e}`) });
    }
  }

  async resetSettings(): Promise<void> {
    appSettings.clearAll();
    // registerAppOpen()
    await appSettings.load(ctx());
    appSettings.incrementOpenCount();
  }

  async pickSaveFolder(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris = await new picker.DocumentViewPicker(ctx()).select(opts);
      if (uris.length > 0) {
        appSettings.put(K_SAVE_FOLDER_URI, uris[0]);
      }
    } catch (e) {
    }
  }

  setLanguage(tag: string): void {
    try {
      i18n.System.setAppPreferredLanguage(tag.length > 0 ? tag : 'default');
    } catch (e) {
    }
    loadLanguage(tag.length > 0 ? tag : currentLanguageTag());
    this.langVersion++;
    this.dialog = '';
  }
}

// SECURE_MODE = WindowManager FLAG_SECURE -> window privacy mode (blank in screenshots / recent apps)
export function applySecureMode(): void {
  const on = appSettings.getBool('SECURE_MODE', false);
  window.getLastWindow(ctx()).then((w: window.Window) => {
    w.setWindowPrivacyMode(on).catch(() => {
    });
  }).catch(() => {
  });
}

// dialogs and sheets of the settings screen (rendered over it)
@ComponentV2
export struct SettingsOverlays {
  @Param actions: SettingsActions = new SettingsActions();
  colors: ColorScheme = appSettings.colors;

  // ScaleModesInfo through a member @Builder: a global @Builder called straight from a @BuilderParam lambda
  // runs without its component (this === undefined) and throws, which opened the crash screen
  @Builder
  ScaleInfoContent() {
    ScaleModesInfo(this.colors)
  }

  @Builder
  LinkRow(icon: string, title: string, sub: string, index: number, size: number, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        if (sub.length > 0) {
          Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(byIndex(index, size), this.colors.surfaceContainerLow))
    .onClick(action)
  }

  @Builder
  ColoredLink(icon: string, title: string, sub: string, index: number, size: number, container: string,
    iconContainer: string, iconContent: string, action: () => void) {
    Row() {
      IconBox({ name: icon, containerColor: iconContainer, contentColor: iconContent })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })

      AppIcon({ name: 'Rounded.Link', color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(container))
    .drawModifier(shaped(byIndex(index, size), container))
    .onClick(action)
  }

  // AuthorLinksSheet
  @Builder
  AuthorContent() {
    Column({ space: 4 }) {
      this.ColoredLink('Rounded.Telegram', tr('telegram'), tr('app_developer_nick'), 0, 3,
        this.colors.tertiaryContainer,
        mixColors(this.colors.tertiary, this.colors.tertiaryContainer, this.colors.isDark ? 0.2 : 0.1),
        this.colors.onTertiaryContainer, () => openUrl(AUTHOR_TELEGRAM))
      this.ColoredLink('Rounded.AlternateEmail', tr('email'), AUTHOR_EMAIL, 1, 3, this.colors.secondaryContainer, '',
        '', () => openUrl(`mailto:${AUTHOR_EMAIL}`))
      this.ColoredLink('Rounded.Github', tr('github'), tr('app_developer_nick'), 2, 3, this.colors.primaryContainer, '',
        '', () => openUrl(AUTHOR_GITHUB))
    }
    .padding({ top: 16, bottom: 16 })
  }

  @Builder
  LanguageContent() {
    Scroll() {
      Column({ space: 4 }) {
        this.LangRow('', tr('system'), 0, languageEntries().length + 1)
        ForEach(languageEntries(), (l: LangEntry, i: number) => {
          this.LangRow(l.tag, l.name, i + 1, languageEntries().length + 1)
        }, (l: LangEntry) => l.tag)
      }
    }
    .constraintSize({ maxHeight: 460 })
    .scrollBar(BarState.Off)
  }

  @Builder
  LangRow(tag: string, name: string, index: number, size: number) {
    Row() {
      Text(name)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
      AppIcon({
        name: this.isLang(tag) ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
        color: this.colors.onSurface
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.isLang(tag) ? this.colors.secondaryContainer : this.colors.surfaceContainerLow))
    .drawModifier(shaped(byIndex(index, size), this.isLang(tag) ? this.colors.secondaryContainer :
    this.colors.surfaceContainerLow))
    .onClick(() => this.actions.setLanguage(tag))
  }

  screenIds(key: string): number[] {
    appSettings.ver;
    return appSettings.getStr(key, '').split('/').map((s: string) => parseInt(s, 10))
      .filter((n: number) => !Number.isNaN(n));
  }

  toggleScreen(key: string, id: number): void {
    const list = this.screenIds(key);
    const i = list.indexOf(id);
    if (i >= 0) {
      list.splice(i, 1);
    } else {
      list.push(id);
    }
    appSettings.put(key, list.join('/'));
  }

  // Screen.entries with checkboxes (BrightnessEnforcementSettingItem / ToolsHiddenForShareSettingItem)
  @Builder
  ScreensContent(key: string) {
    Column({ space: 8 }) {
      ForEach(ALL_ENTRIES, (s: ScreenInfo) => {
        Row() {
          AppIcon({ name: s.icon, color: this.colors.onSurface })
          Column() {
            Text(s.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(s.subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 16, right: 8 })

          Checkbox({ name: `${s.id}` })
            .select(this.screenIds(key).indexOf(s.id) >= 0)
            .shape(CheckBoxShape.ROUNDED_SQUARE)
            .selectedColor(this.colors.primary)
            .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainerLowest)
        .onClick(() => this.toggleScreen(key, s.id))
      }, (s: ScreenInfo) => `${s.id}`)
    }
    .padding({ top: 8, bottom: 8 })
  }

  // FontSelectionItem: the font's own family, " (Regular)" for a static font, secondaryContainer + border when chosen
  @Builder
  FontRow(f: FontEntry, index: number, size: number) {
    Row() {
      Column() {
        Text((f.name.length > 0 ? f.name : tr('system')) + (f.variable ? '' : ` (${tr('regular')})`))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontFamily(f.family())
          .fontColor(this.colors.onSurface)
        Text(tr('alphabet_and_numbers'))
          .fontSize(12)
          .fontFamily(f.family())
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      AppIcon({
        name: this.actions.fontKey === f.key ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
        color: this.colors.onSurface
      })
      if (f.custom && this.actions.revealedFont === f.key) {
        Stack() {
          AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
        }
        .width(48)
        .height(48)
        .margin({ left: 12 })
        .borderRadius(12)
        .backgroundColor(this.colors.errorContainer)
        .accessibilityText(tr('delete'))
        .onClick(() => this.actions.removeFont(f))
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.actions.fontKey === f.key ? this.colors.secondaryContainer :
    this.colors.surfaceContainer))
    .border(sBorder({
      width: this.actions.fontKey === f.key ? borderWidthSetting() : 0,
      color: hexAlpha(this.colors.onSecondaryContainer, 0.5),
      radius: byIndex(index, size)
    }))
    .drawModifier(shaped(byIndex(index, size), this.actions.fontKey === f.key ? this.colors.secondaryContainer :
    this.colors.surfaceContainer, {
      width: this.actions.fontKey === f.key ? borderWidthSetting() : 0,
      color: hexAlpha(this.colors.onSecondaryContainer, 0.5)
    }))
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture().onAction(() => {
        if (f.custom) {
          this.actions.revealedFont = this.actions.revealedFont === f.key ? '' : f.key;
        }
      }),
      TapGesture().onAction(() => this.actions.selectFont(f))))
  }

  @Builder
  FontButton(icon: string, title: string, enabled: boolean, left: boolean, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .textAlign(TextAlign.Center)
        .fontColor(enabled ? this.colors.onPrimaryContainer : this.colors.onSurfaceVariant)
        .layoutWeight(1)
    }
    .layoutWeight(1)
    .padding(16)
    .borderRadius(left ? { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 } :
      { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
    .backgroundColor(enabled ? this.colors.primaryContainer : this.colors.surfaceVariant)
    .opacity(enabled ? 1 : 0.6)
    .onClick(() => {
      if (enabled) {
        action();
      }
    })
  }

  @Builder
  FontContent() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        this.FontButton('Rounded.FileImport', tr('import_font'), true, true, () => this.actions.importFont())
        this.FontButton('Rounded.FileExport', tr('export_fonts'), this.actions.customFontList().length > 0, false,
          () => this.actions.exportFonts())
      }
      .width('100%')
      .margin({ top: 12, bottom: 8 })
      ForEach(defaultFonts(), (f: FontEntry, i: number) => {
        this.FontRow(f, -1, 1)
      }, (f: FontEntry) => `${f.key}_${this.actions.fontKey}`)
      if (this.actions.customFontList().length > 0) {
        Row() {
          AppIcon({ name: 'Outlined.Extension', color: hexAlpha(this.colors.onTertiaryContainer, 0.6), iconSize: 20 })
          Text(tr('imported_fonts'))
            .fontSize(12)
            .fontColor(hexAlpha(this.colors.onTertiaryContainer, 0.6))
            .margin({ left: 8 })
        }
        .width('100%')
        .padding(12)
        .margin(8)
        .borderRadius(16)
        .backgroundColor(hexAlpha(this.colors.tertiaryContainer, 0.4))
        ForEach(this.actions.customFontList(), (f: FontEntry) => {
          this.FontRow(f, -1, 1)
        }, (f: FontEntry) => `${f.key}_${this.actions.fontKey}_${this.actions.revealedFont}`)
      }
    }
    .padding({ left: 16, right: 16, bottom: 16 })
  }

  insertPattern(insertion: string): void {
    const v = this.actions.patternValue;
    const at = Math.max(0, Math.min(v.length, this.actions.patternCaret));
    this.actions.patternValue = v.substring(0, at) + insertion + v.substring(at);
    this.actions.patternCaret = at + insertion.length;
  }

  // FilenamePatternEditSheet
  @Builder
  PatternContent() {
    Column({ space: 4 }) {
      Column() {
        Text(tr('filename')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(exampleFilename(this.actions.patternValue))
          .fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor(this.colors.surfaceContainer)

      // RoundedTextField in a container, PatternHighlightTransformation.default(): the tokens are drawn by a
      // Text of Spans under the TextArea (same font, padding and line height; the TextArea's own text is clear)
      Column() {
        Stack({ alignContent: Alignment.TopStart }) {
          Text() {
            ForEach(patternSegments(this.actions.patternValue), (s: PatternSegment) => {
              if (s.kind === 0) {
                Span(s.text).fontColor(this.colors.onSurface)
              } else {
                Span(s.text)
                  .fontColor(s.kind === 1 ? this.tokenColor() : this.tokenUpperColor())
                  .textBackgroundStyle({
                    color: hexAlpha(s.kind === 1 ? this.tokenColor() : this.tokenUpperColor(), 0.15),
                    radius: 0
                  })
              }
            }, (s: PatternSegment, i: number) => `${i}_${s.kind}_${s.text}`)
          }
          .width('100%')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .lineHeight(24)
          .padding({ left: 16, right: 16, top: 16, bottom: 16 })

          TextArea({ text: this.actions.patternValue, placeholder: tr('format_pattern') })
            .width('100%')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .lineHeight(24)
            .fontColor(Color.Transparent)
            .caretColor(this.colors.primary)
            .placeholderColor(this.colors.onSurfaceVariant)
            .placeholderFont({ size: 16, weight: FontWeight.Medium })
            .padding({ left: 16, right: 16, top: 16, bottom: 16 })
            .borderRadius(0)
            .backgroundColor(Color.Transparent)
            .onChange((v: string) => {
              this.actions.patternValue = v;
            })
            .onTextSelectionChange((start: number, end: number) => {
              this.actions.patternCaret = Math.max(start, end);
            })
        }
        .width('100%')
        .borderRadius(24)
        .border({ width: 1, color: this.colors.outline })
        .clip(true)
      }
      .width('100%')
      .padding(8)
      .borderRadius(20)
      .backgroundColor(this.colors.surfaceContainer)

      Column({ space: 4 }) {
        ForEach(PATTERN_ENTRIES, (p: PatternEntry, i: number) => {
          Row() {
            Column() {
              Row() {
                Text(p.title).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.patternUsed(p) ? this.colors.onSecondaryContainer : this.colors.onSurface)
                if (p.upper) {
                  Text('A/a')
                    .fontSize(11)
                    .fontColor(this.colors.onSecondary)
                    .backgroundColor(this.colors.secondary)
                    .borderRadius(8)
                    .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                    .margin({ left: 6 })
                }
              }

              Text(tr(p.descKey))
                .fontSize(12)
                .fontColor(this.patternUsed(p) ? this.colors.onSecondaryContainer : this.colors.onSurface)
                .opacity(0.5)
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (p.value === '\\d') {
              AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface })
                .onClick(() => openUrl(JAVA_FORMAT_SPECIFICATION))
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(sRadius(byIndex(i, PATTERN_ENTRIES.length)))
          .backgroundColor(sBg(this.patternUsed(p) ? this.colors.secondaryContainer : this.colors.surfaceContainer))
          .drawModifier(shaped(byIndex(i, PATTERN_ENTRIES.length), this.patternUsed(p) ?
          this.colors.secondaryContainer : this.colors.surfaceContainer))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture().onAction(() => {
              if (p.upper) {
                this.insertPattern(p.value.toUpperCase());
              }
            }),
            TapGesture().onAction(() => this.insertPattern(p.value))))
        }, (p: PatternEntry) => p.value)
      }
      .margin({ top: 4 })
    }
    .padding({ top: 8, bottom: 8 })
  }

  // primary.blend(primaryContainer, 0.1f) / tertiary.blend(tertiaryContainer, 0.1f)
  tokenColor(): string {
    return blendArgb(this.colors.primary, this.colors.primaryContainer, 0.1);
  }

  tokenUpperColor(): string {
    return blendArgb(this.colors.tertiary, this.colors.tertiaryContainer, 0.1);
  }

  patternUsed(p: PatternEntry): boolean {
    return this.actions.patternValue.toLowerCase().indexOf(p.value.toLowerCase()) >= 0;
  }

  isLang(tag: string): boolean {
    this.actions.langVersion;
    const pref = appPreferredLanguage();
    const cur = pref.length > 0 && pref !== 'default' ? pref : '';
    if (tag.length === 0 || cur.length === 0) {
      return tag.length === 0 && cur.length === 0;
    }
    return folderForLanguage(tag) === folderForLanguage(cur) && (tag === 'en') === (folderForLanguage(cur) === '');
  }

  build() {
    Stack() {
      if (this.actions.dialog === 'reset') {
        AlertOverlay({
          icon: 'Rounded.RestartAlt',
          title: tr('reset'),
          text: tr('reset_settings_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          onDismissButton: () => {
            this.actions.dialog = '';
            this.actions.resetSettings();
            toasts.showToast({ message: tr('values_reset') });
          }
        })
      } else if (this.actions.dialog === 'scaleInfo') {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('scale_mode'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          content: () => {
            this.ScaleInfoContent()
          }
        })
      } else if (this.actions.dialog === 'colorScheme') {
        ColorSchemeSheet({
          onDismiss: () => {
            this.actions.dialog = '';
          }
        })
      } else if (this.actions.dialog === 'screenOrder') {
        ScreenOrderSheet({
          onDismiss: () => {
            this.actions.dialog = '';
          }
        })
      } else if (this.actions.dialog === 'emoji') {
        EmojiSheet({
          onDismiss: () => {
            this.actions.dialog = '';
          }
        })
      } else if (this.actions.dialog === 'markupDefaults') {
        MarkupTextDefaultsSheet({
          onDismiss: () => {
            this.actions.dialog = '';
          }
        })
      } else if (this.actions.dialog === 'presets') {
        EditPresetsSheet({
          onDismiss: () => {
            this.actions.dialog = '';
          }
        })
      } else if (this.actions.dialog === 'iconShape') {
        IconShapeSheet({
          onDismiss: () => {
            this.actions.dialog = '';
          }
        })
      } else if (this.actions.dialog === 'author') {
        ModalSheet({
          titleIcon: 'Rounded.Forum',
          title: tr('app_developer_nick'),
          onConfirm: () => {
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          content: () => {
            this.AuthorContent()
          }
        })
      } else if (this.actions.dialog === 'brightness' || this.actions.dialog === 'hiddenForShare') {
        ModalSheet({
          titleIcon: this.actions.dialog === 'brightness' ? 'Outlined.BrightnessHigh' : 'Outlined.ShareOff',
          title: this.actions.dialog === 'brightness' ? tr('brightness') : tr('hidden_for_share'),
          onConfirm: () => {
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          content: () => {
            this.ScreensContent(this.actions.dialog === 'brightness' ? K_BRIGHTNESS_SCREENS : K_HIDDEN_FOR_SHARE)
          }
        })
      } else if (this.actions.dialog === 'font') {
        // PickFontFamilySheet
        ModalSheet({
          titleIcon: 'Rounded.FontDownload',
          title: tr('font'),
          confirmText: tr('close'),
          onConfirm: () => {
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          content: () => {
            this.FontContent()
          }
        })
      } else if (this.actions.dialog === 'pattern') {
        ModalSheet({
          titleIcon: 'Outlined.Description',
          title: tr('filename_format'),
          confirmText: tr('save'),
          onConfirm: () => {
            appSettings.put('FILENAME_PATTERN', this.actions.patternValue.trim());
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          content: () => {
            this.PatternContent()
          }
        })
      } else if (this.actions.dialog === 'language') {
        AlertOverlay({
          icon: 'Rounded.Language',
          title: tr('language'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.actions.dialog = '';
          },
          onDismiss: () => {
            this.actions.dialog = '';
          },
          content: () => {
            this.LanguageContent()
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(this.actions.dialog.length > 0 ? HitTestMode.Default : HitTestMode.Transparent)
  }
}

export const K_IS_TELEGRAM_GROUP_OPENED = 'IS_TELEGRAM_GROUP_OPENED';

// Port of TelegramGroupDialog (RootComponent): every 6th app start until any of its buttons is used
// (IS_TELEGRAM_GROUP_OPENED); tapping outside only hides it for this start.
@ComponentV2
export struct TelegramGroupDialog {
  @Local visible: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    const opens = appSettings.appOpenCount;
    // hidden on HarmonyOS: the group is the Android project's (ANDROID_PROJECT_LINKS_VISIBLE in SettingsModel)
    this.visible = ANDROID_PROJECT_LINKS_VISIBLE && opens % 6 === 0 && opens !== 0 &&
      !appSettings.bool(K_IS_TELEGRAM_GROUP_OPENED, false);
  }

  private register(): void {
    appSettings.put(K_IS_TELEGRAM_GROUP_OPENED, true);
    this.visible = false;
  }

  build() {
    if (this.visible) {
      AlertOverlay({
        icon: 'Rounded.Telegram',
        title: tr('image_toolbox_in_telegram'),
        text: tr('image_toolbox_in_telegram_sub'),
        confirmText: tr('group'),
        dismissIcon: 'Rounded.Cancel',
        dismissText: tr('close'),
        dismissColor: this.colors.errorContainer,
        dismissContentColor: this.colors.onErrorContainer,
        extraText: tr('ci_channel'),
        extraColor: this.colors.tertiaryContainer,
        extraContentColor: this.colors.onTertiaryContainer,
        onConfirm: () => {
          this.register();
          openUrl(TELEGRAM_GROUP_LINK);
        },
        onExtra: () => {
          this.register();
          openUrl(TELEGRAM_CHANNEL_LINK);
        },
        onDismissButton: () => this.register(),
        onDismiss: () => {
          this.visible = false;
        }
      })
    }
  }
}

