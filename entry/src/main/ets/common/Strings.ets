import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'BuildProfile';

// The source's own string resources (core/resources/src/main/res/values*/strings.xml), copied as they are into
// rawfile/strings and read at runtime: every text and all 38 translations without converting them.
// tr('key') follows Android's lookup: the chosen language's file, then values/strings.xml.

@ObservedV2
export class StringsState {
  @Trace version: number = 0;
  @Trace language: string = '';
}

export const stringsState: StringsState = new StringsState();

let base: Map<string, string> = new Map<string, string>();
let local: Map<string, string> = new Map<string, string>();
let basePlurals: Map<string, Map<string, string>> = new Map<string, Map<string, string>>();
let localPlurals: Map<string, Map<string, string>> = new Map<string, Map<string, string>>();
let ctxRef: common.Context | undefined = undefined;
let currentFolder: string = '';

// Android resource folder suffixes shipped by the source
export const LANGUAGE_FOLDERS: string[] = ['ar', 'be', 'bn', 'ca', 'cs', 'da', 'de', 'es', 'et', 'fa', 'fi', 'fil',
  'fr', 'hi', 'hu', 'in', 'it', 'iw', 'ja', 'kk', 'ko', 'lt', 'nl', 'pl', 'pt-rBR', 'ro', 'ru', 'sk', 'sr', 'sv', 'ta',
  'te', 'th', 'tr', 'uk', 'vi', 'zh-rCN', 'zh-rTW'];

function unescape(raw: string): string {
  let s = raw;
  const quoted = s.length >= 2 && s.startsWith('"') && s.endsWith('"');
  if (quoted) {
    s = s.substring(1, s.length - 1);
  } else {
    // Android collapses white space outside quotes
    s = s.replace(/\s+/g, ' ').trim();
  }
  // one pass, like aapt: \n \t \uXXXX, any other escaped char stands for itself (\\ -> \, \' -> ', \@ -> @)
  s = s.replace(/\\(u[0-9a-fA-F]{4}|[\s\S])/g, (_m: string, e: string) => {
    if (e === 'n') {
      return '\n';
    }
    if (e === 't') {
      return '\t';
    }
    if (e.length === 5) {
      return String.fromCharCode(parseInt(e.substring(1), 16));
    }
    return e;
  });
  s = s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, '\'')
    .replace(/&#(\d+);/g, (_m: string, d: string) => String.fromCharCode(parseInt(d, 10)))
    .replace(/&amp;/g, '&');
  // inline markup (<b>, <xliff:g ...>) is shown as plain text
  s = s.replace(/<\/?[a-zA-Z:][^>]*>/g, '');
  return s;
}

function parse(xml: string, strings: Map<string, string>, plurals: Map<string, Map<string, string>>): void {
  const re = /<string\s+name="([^"]+)"[^>]*>([\s\S]*?)<\/string>/g;
  let m: RegExpExecArray | null = re.exec(xml);
  while (m !== null) {
    strings.set(m[1], unescape(m[2]));
    m = re.exec(xml);
  }
  const pr = /<plurals\s+name="([^"]+)"[^>]*>([\s\S]*?)<\/plurals>/g;
  let p: RegExpExecArray | null = pr.exec(xml);
  while (p !== null) {
    const items = new Map<string, string>();
    const ir = /<item\s+quantity="([a-z]+)"[^>]*>([\s\S]*?)<\/item>/g;
    let it: RegExpExecArray | null = ir.exec(p[2]);
    while (it !== null) {
      items.set(it[1], unescape(it[2]));
      it = ir.exec(p[2]);
    }
    plurals.set(p[1], items);
    p = pr.exec(xml);
  }
}

function readRaw(path: string): string {
  if (!ctxRef) {
    return '';
  }
  try {
    const raw = ctxRef.resourceManager.getRawFileContentSync(path);
    return util.TextDecoder.create('utf-8').decodeToString(raw);
  } catch (e) {
    return '';
  }
}

// HarmonyOS language tag (e.g. 'zh-Hans-CN', 'pt-BR', 'he') -> Android values-* folder suffix, '' for English
export function folderForLanguage(tag: string): string {
  const t = tag.toLowerCase();
  if (t.length === 0 || t.startsWith('en')) {
    return '';
  }
  if (t.startsWith('zh')) {
    return t.includes('hant') || t.includes('-tw') || t.includes('-hk') || t.includes('-mo') ? 'zh-rTW' : 'zh-rCN';
  }
  if (t.startsWith('pt')) {
    return 'pt-rBR';
  }
  const lang = t.split('-')[0];
  const mapped = lang === 'he' ? 'iw' : lang === 'id' ? 'in' : lang === 'tl' ? 'fil' : lang;
  return LANGUAGE_FOLDERS.indexOf(mapped) >= 0 ? mapped : '';
}

export function currentLanguageTag(): string {
  try {
    const app = i18n.System.getAppPreferredLanguage();
    if (app && app.length > 0) {
      return app;
    }
  } catch (e) {
  }
  try {
    return i18n.System.getSystemLanguage();
  } catch (e) {
    return 'en';
  }
}

// LayoutDirection.Rtl: the app's language is written right to left (for absolute positions, which don't mirror)
export function isRtlLayout(): boolean {
  stringsState.version;
  try {
    return i18n.isRTL(currentLanguageTag());
  } catch (e) {
    return false;
  }
}

export function initStrings(ctx: common.Context): void {
  ctxRef = ctx;
  if (base.size === 0) {
    parse(readRaw('strings/values/strings.xml'), base, basePlurals);
  }
  loadLanguage(currentLanguageTag());
}

export function loadLanguage(tag: string): void {
  const folder = folderForLanguage(tag);
  if (folder === currentFolder && stringsState.version > 0) {
    return;
  }
  const l = new Map<string, string>();
  const lp = new Map<string, Map<string, string>>();
  if (folder.length > 0) {
    parse(readRaw(`strings/values-${folder}/strings.xml`), l, lp);
  }
  local = l;
  localPlurals = lp;
  currentFolder = folder;
  stringsState.language = tag;
  stringsState.version++;
}

export function hasString(key: string): boolean {
  return local.has(key) || base.has(key);
}

function format(s: string, args: Object[]): string {
  if (args.length === 0) {
    return s;
  }
  let seq = 0;
  return s.replace(/%(\d+\$)?([-#+ 0,(]*\d*(?:\.\d+)?)([sdfx%])/g,
    (_m: string, pos: string | undefined, flags: string, conv: string) => {
      if (conv === '%') {
        return '%';
      }
      const idx = pos ? parseInt(pos, 10) - 1 : seq++;
      const v: Object | undefined = idx < args.length ? args[idx] : undefined;
      if (v === undefined) {
        return '';
      }
      if (conv === 'd') {
        return `${Math.round(Number(v))}`;
      }
      if (conv === 'f') {
        const prec = /\.(\d+)/.exec(flags);
        return Number(v).toFixed(prec ? parseInt(prec[1], 10) : 6);
      }
      if (conv === 'x') {
        return Math.round(Number(v)).toString(16);
      }
      return `${v}`;
    });
}

// tr('pick_image'), tr('size', '232.8 kB'): reading stringsState.version makes the UI follow a language change
export function tr(key: string, ...args: Object[]): string {
  stringsState.version;
  const s = local.get(key) ?? base.get(key);
  if (s === undefined) {
    if (BuildProfile.DEBUG && base.size > 0) {
      hilog.warn(0, 'Strings', 'missing string %{public}s', key);
    }
    return format(key, args);
  }
  return format(s, args);
}

// the English (values/strings.xml) text: getStringLocalized(id, "en")
export function trEnglish(key: string): string {
  return base.get(key) ?? key;
}

function pluralCategory(n: number): string {
  const folder = currentFolder;
  if (n === 1 && !(folder === 'ja' || folder === 'ko' || folder === 'zh-rCN' || folder === 'zh-rTW' ||
    folder === 'th' || folder === 'vi' || folder === 'in')) {
    return 'one';
  }
  if (folder === 'ru' || folder === 'uk' || folder === 'be' || folder === 'sr') {
    const m10 = n % 10;
    const m100 = n % 100;
    if (m10 === 1 && m100 !== 11) {
      return 'one';
    }
    if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) {
      return 'few';
    }
    return 'many';
  }
  return 'other';
}

export function trPlural(key: string, n: number, ...args: Object[]): string {
  stringsState.version;
  const items = localPlurals.get(key) ?? basePlurals.get(key);
  if (!items) {
    return format(key, args);
  }
  const s = items.get(pluralCategory(n)) ?? items.get('other') ?? '';
  return format(s, args);
}
