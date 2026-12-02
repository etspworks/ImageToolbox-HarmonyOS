// Port of core/data/saving/AndroidFilenameCreator.kt + core/domain/saving/model/FilenamePattern.kt
import { appSettings } from './Settings';
import { trEnglish } from './Strings';
import { generateRandomString } from './Crypto';
import { hashHexSync } from './Digests';
import { util } from '@kit.ArkTS';
import { ItbInfo, rememberItbInfo } from './ItbMetadata';

export const FP_DEFAULT = '\\p_\\o(\\w)x(\\h)\\d{yyyy-MM-dd_HH-mm-ss}_\\r{4}[\\c]_\\i_\\m_\\s.\\e';
export const FP_FOR_ORIGINAL = '\\p_\\o(\\w)x(\\h)[\\c]_\\i_\\m_\\s.\\e';

// ImageSaveTarget (the parts the filename uses)
export class SaveTarget {
  originalUri: string = '';
  width: number = 0;
  height: number = 0;
  extension: string = 'png';
  sequenceNumber: number = -1; // -1 = null
  presetInfo: string = ''; // Preset.asString(), '' = none
  scaleModeTitleKey: string = ''; // ImageScaleMode title resource, '' = NotPresent
  data: Uint8Array | undefined = undefined;
  // the rest of the ImageInfo, for the "ImageToolbox parameters" metadata line (undefined = ImageInfo defaults)
  itb: ItbInfo | undefined = undefined;

  static of(originalUri: string, width: number, height: number, extension: string, seq: number = -1): SaveTarget {
    const t = new SaveTarget();
    t.originalUri = originalUri;
    t.width = width;
    t.height = height;
    t.extension = extension;
    t.sequenceNumber = seq;
    return t;
  }
}

// java.text.SimpleDateFormat subset: yyyy yy MM M dd d HH H hh h mm m ss s SSS a, 'quoted text'
export function formatDate(format: string, d: Date = new Date()): string {
  const p = (n: number, w: number): string => `${n}`.padStart(w, '0');
  let out = '';
  let i = 0;
  while (i < format.length) {
    const c = format.charAt(i);
    if (c === '\'') {
      const end = format.indexOf('\'', i + 1);
      if (end < 0) {
        out += format.substring(i + 1);
        break;
      }
      out += end === i + 1 ? '\'' : format.substring(i + 1, end);
      i = end + 1;
      continue;
    }
    if (!/[A-Za-z]/.test(c)) {
      out += c;
      i++;
      continue;
    }
    let j = i;
    while (j < format.length && format.charAt(j) === c) {
      j++;
    }
    const n = j - i;
    switch (c) {
      case 'y':
        out += n === 2 ? p(d.getFullYear() % 100, 2) : p(d.getFullYear(), n);
        break;
      case 'M':
        out += p(d.getMonth() + 1, n);
        break;
      case 'd':
        out += p(d.getDate(), n);
        break;
      case 'H':
        out += p(d.getHours(), n);
        break;
      case 'h':
        out += p(d.getHours() % 12 === 0 ? 12 : d.getHours() % 12, n);
        break;
      case 'm':
        out += p(d.getMinutes(), n);
        break;
      case 's':
        out += p(d.getSeconds(), n);
        break;
      case 'S':
        out += p(d.getMilliseconds(), 3).substring(0, n);
        break;
      case 'a':
        out += d.getHours() < 12 ? 'AM' : 'PM';
        break;
      default:
        throw new Error(`Illegal pattern character '${c}'`);
    }
    i = j;
  }
  return out;
}

function nameOf(uri: string): string {
  const s = decodeURIComponent(uri.split('?')[0]);
  return s.substring(s.lastIndexOf('/') + 1);
}

function parentFolderOf(uri: string): string {
  const s = decodeURIComponent(uri.split('?')[0]);
  const path = s.replace(/^[a-z]+:\/\/[^/]*/, '');
  if (path.indexOf('/') < 0) {
    return '';
  }
  const before = path.substring(0, path.lastIndexOf('/'));
  return before.substring(before.lastIndexOf('/') + 1);
}

function slice(s: string, start?: number, end?: number): string {
  const len = s.length;
  const norm = (v: number | undefined, def: number): number => {
    if (v === undefined || Number.isNaN(v)) {
      return def;
    }
    return Math.max(0, Math.min(len, v < 0 ? len + v : v));
  };
  const a = norm(start, 0);
  const b = norm(end, len);
  return a <= b ? s.substring(a, b) : '';
}

// String.transliterate(): Cyrillic -> Latin, other letters stripped of accents
function transliterate(s: string): string {
  const map: Record<string, string> = {
    'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'e', 'ж': 'zh', 'з': 'z', 'и': 'i', 'й': 'y',
    'к': 'k', 'л': 'l', 'м': 'm', 'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u', 'ф': 'f',
    'х': 'h', 'ц': 'ts', 'ч': 'ch', 'ш': 'sh', 'щ': 'sch', 'ъ': '', 'ы': 'y', 'ь': '', 'э': 'e', 'ю': 'yu', 'я': 'ya'
  };
  let out = '';
  for (const ch of s) {
    const lower = ch.toLowerCase();
    const t = map[lower];
    if (t !== undefined) {
      out += ch === lower ? t : (t.length > 0 ? t.charAt(0).toUpperCase() + t.substring(1) : '');
    } else {
      out += ch.normalize('NFD').replace(/[̀-ͯ]/g, '');
    }
  }
  return out;
}

function clean(s: string): string {
  let r = s.split('[]').join('').split('{}').join('').split('()x()').join('').split('()').join('')
    .split('___').join('_').split('__').join('_').split('_.').join('.');
  if (r.startsWith('_')) {
    r = r.substring(1);
  }
  return r;
}

function uuid(): string {
  return util.generateRandomUUID(false);
}

// constructImageFilename(saveTarget, oneTimePrefix, pattern)
export function constructImageFilename(t: SaveTarget, oneTimePrefix?: string, pattern?: string): string {
  const name = constructImageFilenameImpl(t, oneTimePrefix, pattern);
  // the savers find the target's ImageInfo by this name when they write the metadata line
  rememberItbInfo(name, t.itb, t.presetInfo);
  return name;
}

function constructImageFilenameImpl(t: SaveTarget, oneTimePrefix?: string, pattern?: string): string {
  const behavior = appSettings.getStr('FILENAME_BEHAVIOR', '');
  if (behavior.startsWith('Checksum') && t.data !== undefined) {
    return `${hashHexSync(behavior.split(':')[1] ?? 'SHA-256', t.data)}.${t.extension}`;
  }
  if (behavior === 'Random') {
    return `${generateRandomString(32)}.${t.extension}`;
  }
  const addOriginal = appSettings.getBool('ADD_ORIGINAL_NAME', false);
  let pat = (pattern ?? appSettings.getStr('FILENAME_PATTERN', '')).trim();
  if (pat.length === 0) {
    pat = addOriginal ? FP_FOR_ORIGINAL : FP_DEFAULT;
  }
  return construct(t, oneTimePrefix, pat);
}

function construct(t: SaveTarget, oneTimePrefix: string | undefined, pattern: string): string {
  const s = appSettings;
  const ext = t.extension;
  const originalEmpty = t.originalUri.length === 0;
  const addSize = s.getBool('add_size', false);
  const w = addSize && !originalEmpty ? `${t.width}` : '';
  const h = addSize && !originalEmpty ? `${t.height}` : '';
  const prefix = oneTimePrefix ?? s.getStr('filename', 'ResizedImage');
  const suffix = s.getStr('FILENAME_SUFFIX', '');
  const addOriginal = s.getBool('ADD_ORIGINAL_NAME', false);
  let originalName = '';
  if (addOriginal && !originalEmpty) {
    const n = nameOf(t.originalUri);
    originalName = n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n;
  }
  const presetInfo = s.getBool('ADD_PRESET_TO_FILENAME', false) ? t.presetInfo : '';
  const scaleInfo = s.getBool('ADD_SCALE_MODE_TO_FILENAME', false) && t.scaleModeTitleKey.length > 0 ?
  trEnglish(t.scaleModeTitleKey).split(' ').join('-') : '';
  const rnd = (count: number): string => {
    let r = '';
    for (let i = 0; i < Math.min(count, 500); i++) {
      r += `${Math.floor(Math.random() * 10)}`;
    }
    return r;
  };
  const addTs = s.getBool('ADD_TIMESTAMP_TO_FILENAME', true);
  const ts = addTs ? (s.getBool('USE_FORMATTED_TIMESTAMP', true) ? `${formatDate('yyyy-MM-dd_HH-mm-ss')}_${rnd(4)}` :
    `${Date.now()}`) : '';
  const seq = t.sequenceNumber >= 0 ? `${t.sequenceNumber}` : '';

  let r = pattern;
  try {
    r = r.replace(/\\d\{(.*?)\}/g, (_m: string, f: string) => addTs ? formatDate(f) : '');
    r = r.replace(/\\D\{(.*?)\}/g, (_m: string, f: string) => addTs ? formatDate(f).toUpperCase() : '');
  } catch (e) {
  }
  r = r.replace(/\\r\{(\d+)\}/g, (_m: string, n: string) => rnd(parseInt(n, 10) || 4));
  r = r.replace(/\\c\{([^}]*)\}/g, (_m: string, p: string) => {
    const params = p.split(':');
    const start = params.length === 1 ? 1 : (parseInt(params[0], 10) || 1);
    const step = params.length > 1 ? (parseInt(params[1], 10) || 1) : 1;
    const padding = params.length > 2 ? (parseInt(params[2], 10) || 0) :
      (params.length === 1 ? (parseInt(params[0], 10) || 0) : 0);
    const current = start + ((t.sequenceNumber >= 0 ? t.sequenceNumber : 1) - 1) * step;
    return `${current}`.padStart(padding, '0');
  });
  const useOriginal = addOriginal && !originalEmpty;
  r = r.replace(/\\o\{(-?\d+)?:(-?\d+)?\}/g, (_m: string, a?: string, b?: string) =>
  useOriginal ? slice(originalName, a ? parseInt(a, 10) : undefined, b ? parseInt(b, 10) : undefined) : '');
  r = r.replace(/\\O\{(-?\d+)?:(-?\d+)?\}/g, (_m: string, a?: string, b?: string) =>
  useOriginal ? slice(originalName.toUpperCase(), a ? parseInt(a, 10) : undefined, b ? parseInt(b, 10) : undefined) :
    '');
  r = r.replace(/\\o\{t\}/g, () => useOriginal ? transliterate(originalName) : '');
  r = r.replace(/\\O\{t\}/g, () => useOriginal ? transliterate(originalName.toUpperCase()) : '');
  r = r.replace(/\\o\{s\/(.*?)\/(.*?)\/\}/g, (_m: string, o: string, n: string) =>
  useOriginal ? originalName.split(o).join(n) : '');
  r = r.replace(/\\O\{s\/(.*?)\/(.*?)\/\}/g, (_m: string, o: string, n: string) =>
  useOriginal ? originalName.toUpperCase().split(o).join(n) : '');

  const parent = originalEmpty ? '' : parentFolderOf(t.originalUri);
  const rep = (str: string, key: string, v: string): string => str.split(key).join(v);
  r = rep(r, '\\w', w);
  r = rep(r, '\\h', h);
  r = rep(r, '\\p', prefix);
  r = rep(r, '\\s', suffix);
  r = rep(r, '\\o', originalName);
  r = rep(r, '\\c', seq);
  r = rep(r, '\\i', presetInfo);
  r = rep(r, '\\m', scaleInfo);
  r = rep(r, '\\e', ext);
  r = rep(r, '\\r', rnd(4));
  r = rep(r, '\\d', ts);
  r = rep(r, '\\f', parent);
  r = rep(r, '\\u', uuid());
  r = rep(r, '\\P', prefix.toUpperCase());
  r = rep(r, '\\S', suffix.toUpperCase());
  r = rep(r, '\\O', originalName.toUpperCase());
  r = rep(r, '\\I', presetInfo.toUpperCase());
  r = rep(r, '\\M', scaleInfo.toUpperCase());
  r = rep(r, '\\E', ext.toUpperCase());
  r = rep(r, '\\D', ts.toUpperCase());
  r = rep(r, '\\F', parent.toUpperCase());
  r = rep(r, '\\U', uuid().toUpperCase());
  r = clean(r);
  if (r.split('.').filter((x: string) => x.trim().length > 0).length < 2) {
    r = `image${rnd(4)}.${ext}`;
  }
  return clean(r);
}
