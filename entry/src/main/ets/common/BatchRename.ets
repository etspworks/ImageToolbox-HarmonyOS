// Port of feature/batch-rename: RenameFile, DateSource, RenamePatterns, FilenamePatternResolver, RenameValidator and
// AndroidRenameManager (readFiles / rename with staged temporary names and rollback).
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { formatDate } from './Filename';
import { humanSize } from './ImageCore';
import { FILE_SIZE_PATTERN, PATTERN_ENTRIES, PatternEntry } from '../settings/SettingsActions';

// DateSource.entries (titles: date_source_exif / _modified / _created / _current / _manual)
export const DATE_SOURCE_EXIF = 0;
export const DATE_SOURCE_MODIFIED = 1;
export const DATE_SOURCE_CREATED = 2;
export const DATE_SOURCE_CURRENT = 3;
export const DATE_SOURCE_MANUAL = 4;
export const DATE_SOURCE_KEYS: string[] = [
  'date_source_exif', 'date_source_modified', 'date_source_created', 'date_source_current', 'date_source_manual'
];

function entry(v: string): PatternEntry {
  return v === '\\z' ? FILE_SIZE_PATTERN : PATTERN_ENTRIES.find((p: PatternEntry) => p.value === v)!;
}

// RenamePatterns.entries
export const RENAME_PATTERN_ENTRIES: PatternEntry[] = [
  '\\p', '\\o', '\\w', '\\h', '\\d', '\\r', '\\c', '\\f', '\\z', '\\u', '\\s', '\\e'
].map((v: string) => entry(v));

// RenamePatterns.Default
export const RENAME_DEFAULT_PATTERN = '\\o.\\e';

const DISALLOWED: string[] = ['\\i', '\\m', '\\I', '\\M'];

export class RenameFile {
  uri: string = '';
  originalName: string = '';
  width: number = -1;
  height: number = -1;
  exifDateTaken: number = -1;
  modifiedDate: number = -1;
  createdDate: number = -1;
  fileSize: number = -1;
  parentFolder: string = '';

  get extension(): string {
    const i = this.originalName.lastIndexOf('.');
    return i >= 0 ? this.originalName.substring(i + 1) : '';
  }

  get nameWithoutExtension(): string {
    const i = this.originalName.lastIndexOf('.');
    return i >= 0 ? this.originalName.substring(0, i) : this.originalName;
  }

  // dateFor(source, currentDate, manualDate): -1 = null
  dateFor(source: number, currentDate: number, manualDate: number): number {
    switch (source) {
      case DATE_SOURCE_EXIF:
        return this.exifDateTaken;
      case DATE_SOURCE_MODIFIED:
        return this.modifiedDate;
      case DATE_SOURCE_CREATED:
        return this.createdDate;
      case DATE_SOURCE_CURRENT:
        return currentDate;
      default:
        return manualDate;
    }
  }
}

export class RenamePreview {
  uri: string = '';
  originalName: string = '';
  newName: string = '';
  usedFallbackDate: boolean = false;
  isChanged: boolean = false;
}

export class RenameTarget {
  file: RenameFile;
  newName: string;

  constructor(file: RenameFile, newName: string) {
    this.file = file;
    this.newName = newName;
  }
}

export function containsDisallowed(pattern: string): boolean {
  return DISALLOWED.some((t: string) => pattern.indexOf(t) >= 0);
}

function removeAll(s: string, what: string): string {
  return s.split(what).join('');
}

// RenamePatterns.sanitize
export function sanitizePattern(pattern: string): string {
  let r = pattern;
  for (const t of DISALLOWED) {
    r = removeAll(r, t);
  }
  r = removeAll(r, '[]');
  r = removeAll(r, '{}');
  r = removeAll(r, '()x()');
  r = removeAll(r, '()');
  r = r.split('___').join('_').split('__').join('_').split('_.').join('.');
  if (r.startsWith('_')) {
    r = r.substring(1);
  }
  if (r.endsWith('.')) {
    r = r.substring(0, r.length - 1);
  }
  return r;
}

// core/domain/utils timestamp(format, date): an invalid format gives the current time in millis
function timestamp(format: string, date: number): string {
  try {
    return formatDate(format, new Date(date));
  } catch (e) {
    return `${Date.now()}`;
  }
}

// String.slice(start, end) of core/domain/utils (negative = from the end, clamped)
function sliceName(s: string, start?: number, end?: number): string {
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

// kotlin.random.Random(seed) stand-in: a seeded generator so the preview keeps its digits between recompositions
class SeededRandom {
  private state: number;

  constructor(seed: number) {
    this.state = Math.floor(seed % 2147483647);
    if (this.state <= 0) {
      this.state += 2147483646;
    }
  }

  nextInt(bound: number): number {
    this.state = (this.state * 16807) % 2147483647;
    return Math.floor((this.state - 1) / 2147483646 * bound);
  }
}

// FilenamePatternResolver
export class FilenamePatternResolver {
  private prefix: string;
  private suffix: string;
  private random: SeededRandom;

  constructor(prefix: string, suffix: string, randomSeed: number) {
    this.prefix = prefix;
    this.suffix = suffix;
    this.random = new SeededRandom(randomSeed);
  }

  private randomDigits(count: number): string {
    let s = '';
    const n = Math.max(0, Math.min(500, count));
    for (let i = 0; i < n; i++) {
      s += `${this.random.nextInt(10)}`;
    }
    return s;
  }

  resolve(pattern: string, file: RenameFile, sequence: number, dateMillis: number): string {
    let result = pattern;
    result = result.replace(/\\d[{]([^}]*)[}]/g, (_m: string, f: string) => timestamp(f, dateMillis))
      .replace(/\\D[{]([^}]*)[}]/g, (_m: string, f: string) => timestamp(f, dateMillis).toUpperCase());

    result = result.replace(/\\c\{([^}]*)\}/g, (_m: string, p: string) => {
      const params = p.split(':');
      const toInt = (s: string | undefined): number | undefined => {
        if (s === undefined || !/^[+-]?\d+$/.test(s)) {
          return undefined;
        }
        return parseInt(s, 10);
      };
      const start = params.length === 1 ? 1 : (toInt(params[0]) ?? 1);
      const step = toInt(params[1]) ?? 1;
      const padding = toInt(params[2]) ?? (params.length === 1 ? (toInt(params[0]) ?? 0) : 0);
      const current = start + (sequence - 1) * step;
      return `${current}`.padStart(padding, '0');
    });

    result = result.replace(/\\r[{](\d+)[}]/g, (_m: string, n: string) => this.randomDigits(parseInt(n, 10) || 4));

    const extension = file.extension;
    const originalName = file.nameWithoutExtension;
    const defaultDate = timestamp('yyyy-MM-dd_HH-mm-ss', dateMillis);
    const num = (s?: string): number | undefined => s !== undefined && s.length > 0 ? parseInt(s, 10) : undefined;

    result = result.replace(/\\o\{(-?\d+)?:(-?\d+)?\}/g, (_m: string, a?: string, b?: string) =>
    sliceName(originalName, num(a), num(b)))
      .replace(/\\O\{(-?\d+)?:(-?\d+)?\}/g, (_m: string, a?: string, b?: string) =>
      sliceName(originalName.toUpperCase(), num(a), num(b)))
      .replace(/\\o\{t\}/g, () => transliterate(originalName))
      .replace(/\\O\{t\}/g, () => transliterate(originalName.toUpperCase()))
      .replace(/\\o\{s\/(.*?)\/(.*?)\/\}/g, (_m: string, o: string, n: string) => originalName.split(o).join(n))
      .replace(/\\O\{s\/(.*?)\/(.*?)\/\}/g, (_m: string, o: string, n: string) =>
      originalName.toUpperCase().split(o).join(n));

    const parentFolder = file.parentFolder;
    const fileSizeRaw = file.fileSize >= 0 ? file.fileSize : 0;
    result = result.replace(/\\z\{([^}]*)\}/g, (_m: string, u: string) => {
      switch (u.toLowerCase()) {
        case 'b':
          return `${fileSizeRaw}`;
        case 'kb':
          return (fileSizeRaw / 1024).toFixed(1);
        case 'mb':
          return (fileSizeRaw / (1024 * 1024)).toFixed(1);
        default:
          return humanSize(fileSizeRaw);
      }
    });
    const fileSize = humanSize(fileSizeRaw);

    const rep = (s: string, key: string, v: string): string => s.split(key).join(v);
    let r = result;
    r = rep(r, '\\w', file.width >= 0 ? `${file.width}` : '');
    r = rep(r, '\\h', file.height >= 0 ? `${file.height}` : '');
    r = rep(r, '\\p', this.prefix);
    r = rep(r, '\\s', this.suffix);
    r = rep(r, '\\o', originalName);
    r = rep(r, '\\c', `${sequence}`);
    r = rep(r, '\\e', extension);
    r = rep(r, '\\r', this.randomDigits(4));
    r = rep(r, '\\d', defaultDate);
    r = rep(r, '\\f', parentFolder);
    r = rep(r, '\\z', fileSize);
    r = rep(r, '\\u', util.generateRandomUUID(false));
    r = rep(r, '\\P', this.prefix.toUpperCase());
    r = rep(r, '\\S', this.suffix.toUpperCase());
    r = rep(r, '\\O', originalName.toUpperCase());
    r = rep(r, '\\E', extension.toUpperCase());
    r = rep(r, '\\D', defaultDate.toUpperCase());
    r = rep(r, '\\F', parentFolder.toUpperCase());
    r = rep(r, '\\Z', fileSize.toUpperCase());
    r = rep(r, '\\U', util.generateRandomUUID(false).toUpperCase());
    return r;
  }
}

// RenameValidationError -> message key ('' = valid)
export const ERR_EMPTY = 'rename_error_empty_pattern';
export const ERR_INVALID = 'rename_error_invalid_name';
export const ERR_DUPLICATE = 'rename_error_duplicate_name';
export const ERR_NO_CHANGES = 'rename_error_no_changes';
export const ERR_UNSUPPORTED = 'rename_error_unsupported_pattern';

function utf8Length(s: string): number {
  return new util.TextEncoder().encodeInto(s).length;
}

function isInvalidFilename(name: string): boolean {
  return name.trim().length === 0 || name === '.' || name === '..' || name.indexOf('/') >= 0 ||
    name.indexOf('\u0000') >= 0 || utf8Length(name) > 255;
}

// RenameValidator.validate
export function validateRename(pattern: string, previews: RenamePreview[]): string {
  if (pattern.trim().length === 0) {
    return ERR_EMPTY;
  }
  if (containsDisallowed(pattern)) {
    return ERR_UNSUPPORTED;
  }
  const names = previews.map((p: RenamePreview) => p.newName);
  if (names.some((n: string) => isInvalidFilename(n))) {
    return ERR_INVALID;
  }
  const seen = new Set<string>();
  for (const n of names) {
    const k = n.toLowerCase();
    if (seen.has(k)) {
      return ERR_DUPLICATE;
    }
    seen.add(k);
  }
  if (!previews.some((p: RenamePreview) => p.isChanged)) {
    return ERR_NO_CHANGES;
  }
  return '';
}

// ---- data: AndroidRenameManager ----

function pathOf(uri: string): string {
  try {
    return new fileUri.FileUri(uri).path;
  } catch (e) {
    return decodeURIComponent(uri.replace(/^file:\/\/[^/]*/, ''));
  }
}

function nameOfUri(uri: string): string {
  const p = pathOf(uri);
  return p.substring(p.lastIndexOf('/') + 1);
}

// EXIF_DATE_FORMATS: "yyyy:MM:dd HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy:MM:dd HH:mm:ssXXX"
function parseExifDate(raw: string): number {
  const m = /^(\d{4})[:-](\d{2})[:-](\d{2}) (\d{2}):(\d{2}):(\d{2})(Z|[+-]\d{2}:?\d{2})?/.exec(raw.trim());
  if (m === null) {
    return -1;
  }
  const y = parseInt(m[1], 10);
  const mo = parseInt(m[2], 10) - 1;
  const d = parseInt(m[3], 10);
  const h = parseInt(m[4], 10);
  const mi = parseInt(m[5], 10);
  const s = parseInt(m[6], 10);
  if (m[7] === undefined) {
    return new Date(y, mo, d, h, mi, s).getTime();
  }
  const utc = Date.UTC(y, mo, d, h, mi, s);
  if (m[7] === 'Z') {
    return utc;
  }
  const sign = m[7].startsWith('-') ? -1 : 1;
  const digits = m[7].substring(1).replace(':', '');
  const off = (parseInt(digits.substring(0, 2), 10) * 60 + parseInt(digits.substring(2), 10)) * 60000;
  return utc - sign * off;
}

async function readOne(uri: string): Promise<RenameFile | undefined> {
  const name = nameOfUri(uri);
  if (name.trim().length === 0) {
    return undefined;
  }
  const f = new RenameFile();
  f.uri = uri;
  f.originalName = name;
  const path = pathOf(uri);
  const parent = path.indexOf('/') >= 0 ? path.substring(0, path.lastIndexOf('/')) : '';
  f.parentFolder = parent.substring(parent.lastIndexOf('/') + 1);
  let file: fs.File | undefined = undefined;
  try {
    file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const st = fs.statSync(file.fd);
    f.fileSize = st.size;
    f.modifiedDate = st.mtime > 0 ? st.mtime * 1000 : -1;
    // creationDate(): only for direct file paths on Android (picked documents have none -> fallback date);
    // HarmonyOS stat has no birth time (ctime is the change time), so it stays unavailable here too
    f.createdDate = -1;
    try {
      const src = image.createImageSource(file.fd);
      try {
        const info = src.getImageInfoSync();
        if (info && info.size.width > 0) {
          f.width = info.size.width;
          f.height = info.size.height;
        }
        let raw = '';
        try {
          raw = await src.getImageProperty(image.PropertyKey.DATE_TIME_ORIGINAL);
        } catch (e) {
        }
        if (raw.length === 0) {
          try {
            raw = await src.getImageProperty(image.PropertyKey.DATE_TIME_DIGITIZED);
          } catch (e) {
          }
        }
        if (raw.length > 0) {
          f.exifDateTaken = parseExifDate(raw);
        }
      } finally {
        src.release();
      }
    } catch (e) {
    }
  } catch (e) {
  } finally {
    if (file !== undefined) {
      fs.closeSync(file);
    }
  }
  return f;
}

export async function readRenameFiles(uris: string[]): Promise<RenameFile[]> {
  const out: RenameFile[] = [];
  const distinct = uris.filter((u: string, i: number) => uris.indexOf(u) === i);
  for (const u of distinct) {
    const f = await readOne(u);
    if (f !== undefined) {
      out.push(f);
    }
  }
  return out;
}

export class RenameResult {
  success: boolean = false;
  renamed: number = 0;
  unchanged: number = 0;
  cause: string = '';
  // RenameResult.PermissionRequired
  permissionRequired: boolean = false;
}

// file:// URI of a path in the same authority as the picked one (file://docs/...)
function uriLike(original: string, newPath: string): string {
  const m = /^file:\/\/([^/]*)/.exec(original);
  const authority = m !== null ? m[1] : '';
  return `file://${authority}${newPath.split('/').map((s: string) => encodeURIComponent(s)).join('/')}`;
}

// renameOne(uri, newName): the file next to it with the new name; fails if that name is taken
function renameOne(uri: string, newName: string): string {
  const path = pathOf(uri);
  const dir = path.substring(0, path.lastIndexOf('/'));
  const dest = `${dir}/${newName}`;
  if (fs.accessSync(dest)) {
    throw new Error(`A file named ${newName} already exists`);
  }
  fs.renameSync(path, dest);
  return uriLike(uri, dest);
}

function temporaryName(extension: string): string {
  let s = 'ImageToolbox_temp_' + util.generateRandomUUID(false).split('-').join('');
  if (extension.length > 0) {
    s += '.' + extension;
  }
  return s;
}

class Staged {
  temporaryUri: string;
  originalName: string;
  finalName: string;

  constructor(temporaryUri: string, originalName: string, finalName: string) {
    this.temporaryUri = temporaryUri;
    this.originalName = originalName;
    this.finalName = finalName;
  }
}

function messageOf(e: Object): string {
  const err = e as Error;
  return err.message ?? `${e}`;
}

// 13900012 Permission denied / 13900001 Operation not permitted: the folder was not granted to the app
function isPermissionError(e: Object): boolean {
  const code = (e as BusinessError).code;
  const m = messageOf(e).toLowerCase();
  return code === 13900012 || code === 13900001 || m.indexOf('permission denied') >= 0 ||
    m.indexOf('operation not permitted') >= 0;
}

// the folders of the files (as file:// URIs) - the PermissionRequired request asks for these
export function parentFolderUris(files: RenameTarget[]): string[] {
  const out: string[] = [];
  for (const t of files) {
    const p = pathOf(t.file.uri);
    const u = uriLike(t.file.uri, p.substring(0, p.lastIndexOf('/')));
    if (out.indexOf(u) < 0) {
      out.push(u);
    }
  }
  return out;
}

export function renameFiles(files: RenameTarget[]): RenameResult {
  const res = new RenameResult();
  const changed = files.filter((t: RenameTarget) => t.file.originalName !== t.newName);
  res.unchanged = files.length - changed.length;
  if (changed.length === 0) {
    res.success = true;
    return res;
  }
  const originalNames = new Set<string>(changed.map((t: RenameTarget) => t.file.originalName.toLowerCase()));
  const hasCycleOrOverlap = changed.some((t: RenameTarget) =>
  t.newName.toLowerCase() !== t.file.originalName.toLowerCase() && originalNames.has(t.newName.toLowerCase()));

  if (!hasCycleOrOverlap) {
    const done: string[][] = [];
    for (const t of changed) {
      try {
        const finalUri = renameOne(t.file.uri, t.newName);
        done.push([finalUri, t.file.originalName]);
      } catch (e) {
        for (let i = done.length - 1; i >= 0; i--) {
          try {
            renameOne(done[i][0], done[i][1]);
          } catch (e2) {
          }
        }
        res.permissionRequired = isPermissionError(e);
        res.cause = messageOf(e);
        return res;
      }
    }
    res.success = true;
    res.renamed = done.length;
    return res;
  }

  const staged: Staged[] = [];
  for (const t of changed) {
    try {
      const tmp = renameOne(t.file.uri, temporaryName(t.file.extension));
      staged.push(new Staged(tmp, t.file.originalName, t.newName));
    } catch (e) {
      for (let i = staged.length - 1; i >= 0; i--) {
        try {
          renameOne(staged[i].temporaryUri, staged[i].originalName);
        } catch (e2) {
        }
      }
      res.permissionRequired = isPermissionError(e);
      res.cause = messageOf(e);
      return res;
    }
  }
  const renamed: string[][] = [];
  for (let index = 0; index < staged.length; index++) {
    const item = staged[index];
    try {
      renamed.push([renameOne(item.temporaryUri, item.finalName), item.originalName]);
    } catch (e) {
      let rollbackFailed = false;
      const finalized: string[][] = [];
      for (const r of renamed) {
        try {
          const ext = r[1].lastIndexOf('.') >= 0 ? r[1].substring(r[1].lastIndexOf('.') + 1) : '';
          finalized.push([renameOne(r[0], temporaryName(ext)), r[1]]);
        } catch (e2) {
          rollbackFailed = true;
        }
      }
      try {
        renameOne(item.temporaryUri, item.originalName);
      } catch (e2) {
        rollbackFailed = true;
      }
      for (const pending of staged.slice(index + 1)) {
        try {
          renameOne(pending.temporaryUri, pending.originalName);
        } catch (e2) {
          rollbackFailed = true;
        }
      }
      for (let i = finalized.length - 1; i >= 0; i--) {
        try {
          renameOne(finalized[i][0], finalized[i][1]);
        } catch (e2) {
          rollbackFailed = true;
        }
      }
      res.renamed = rollbackFailed ? renamed.length : 0;
      res.cause = messageOf(e);
      return res;
    }
  }
  res.success = true;
  res.renamed = renamed.length;
  return res;
}
