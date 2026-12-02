// Port of feature/duplicate-finder: AndroidDuplicateFinder + DHash + DuplicateGrouping + domain models
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileNameOf, extOf } from './ImageCore';

export const TYPE_EXACT = 'Exact';
export const TYPE_SIMILAR = 'Similar';

export const SCAN_EXACT_ONLY = 'ExactOnly';
export const SCAN_EXACT_AND_SIMILAR = 'ExactAndSimilar';
export const SCAN_MODES: string[] = [SCAN_EXACT_ONLY, SCAN_EXACT_AND_SIMILAR];

export const KEEP_BEST_QUALITY = 'BestQuality';
export const KEEP_SMALLEST_FILE = 'SmallestFile';
export const KEEP_NEWEST = 'Newest';
export const KEEP_OLDEST = 'Oldest';
export const KEEP_FIRST_SELECTED = 'FirstSelected';
export const KEEP_STRATEGIES: string[] = [KEEP_BEST_QUALITY, KEEP_SMALLEST_FILE, KEEP_NEWEST, KEEP_OLDEST,
  KEEP_FIRST_SELECTED];

export const PHASE_READING = 'Reading';
export const PHASE_GROUPING_EXACT = 'GroupingExact';
export const PHASE_GROUPING_SIMILAR = 'GroupingSimilar';
export const PHASE_COMPLETED = 'Completed';

export const MIN_SENSITIVITY = 0;
export const MAX_SENSITIVITY = 16;
export const DEFAULT_SENSITIVITY = 6;
const RATIO_TOLERANCE = 0.08;

// DHash.WIDTH x HEIGHT
const DH_W = 9;
const DH_H = 8;

export class DuplicateItem {
  uri: string = '';
  name: string = '';
  width: number = 0;
  height: number = 0;
  sizeBytes: number = 0;
  format: string = '';
  // null in the source -> -1
  lastModified: number = -1;
  sourceIndex: number = 0;
  sha256: string = '';
  // the 64-bit dHash as two 32-bit halves
  dHashHi: number = 0;
  dHashLo: number = 0;
  // null -> -1
  distance: number = -1;
  isCorrectSize: boolean = true;

  pixelCount(): number {
    return this.width * this.height;
  }

  aspectRatio(): number {
    return this.width > 0 && this.height > 0 ? this.width / this.height : 0;
  }

  copyWithDistance(d: number): DuplicateItem {
    const c = new DuplicateItem();
    c.uri = this.uri;
    c.name = this.name;
    c.width = this.width;
    c.height = this.height;
    c.sizeBytes = this.sizeBytes;
    c.format = this.format;
    c.lastModified = this.lastModified;
    c.sourceIndex = this.sourceIndex;
    c.sha256 = this.sha256;
    c.dHashHi = this.dHashHi;
    c.dHashLo = this.dHashLo;
    c.distance = d;
    c.isCorrectSize = this.isCorrectSize;
    return c;
  }
}

export class DuplicateGroup {
  type: string;
  items: DuplicateItem[];
  recommendedUri: string;
  sortedItems: DuplicateItem[];

  constructor(type: string, items: DuplicateItem[], recommendedUri: string) {
    this.type = type;
    this.items = items;
    this.recommendedUri = recommendedUri;
    // compareBy({ it.uri != recommendedUri }, { it.distance }) - stable
    this.sortedItems = items.slice().sort((a: DuplicateItem, b: DuplicateItem) => {
      const ra = a.uri !== recommendedUri ? 1 : 0;
      const rb = b.uri !== recommendedUri ? 1 : 0;
      if (ra !== rb) {
        return ra - rb;
      }
      return a.distance - b.distance;
    });
  }

  reclaimableBytes(): number {
    let s = 0;
    this.items.forEach((i: DuplicateItem) => {
      if (i.uri !== this.recommendedUri) {
        s += i.sizeBytes;
      }
    });
    return s;
  }
}

export class DuplicateAnalysisError {
  uri: string;
  message: string;

  constructor(uri: string, message: string) {
    this.uri = uri;
    this.message = message;
  }
}

export class DuplicateAnalysisResult {
  items: DuplicateItem[] = [];
  groups: DuplicateGroup[] = [];
  errors: DuplicateAnalysisError[] = [];
  requestedCount: number = 0;
}

export class DuplicateAnalysisProgress {
  phase: string = PHASE_READING;
  processed: number = 0;
  total: number = 0;
}

function bitCount32(v: number): number {
  let x = v >>> 0;
  x = x - ((x >>> 1) & 0x55555555);
  x = (x & 0x33333333) + ((x >>> 2) & 0x33333333);
  x = (x + (x >>> 4)) & 0x0F0F0F0F;
  return ((x * 0x01010101) >>> 24) & 0xFF;
}

export function hammingDistance(a: DuplicateItem, b: DuplicateItem): number {
  return bitCount32(a.dHashHi ^ b.dHashHi) + bitCount32(a.dHashLo ^ b.dHashLo);
}

// DHash.calculateFromArgb: luma (r*299 + g*587 + b*114) / 1000, one bit per left > right pair, 64 bits MSB first
export function dHashFromRgba(rgba: Uint8Array): number[] {
  const gray: number[] = [];
  for (let i = 0; i < DH_W * DH_H; i++) {
    const r = rgba[i * 4];
    const g = rgba[i * 4 + 1];
    const b = rgba[i * 4 + 2];
    gray.push(Math.trunc((r * 299 + g * 587 + b * 114) / 1000));
  }
  let hi = 0;
  let lo = 0;
  let bit = 0;
  for (let y = 0; y < DH_H; y++) {
    for (let x = 0; x < DH_W - 1; x++) {
      const set = gray[y * DH_W + x] > gray[y * DH_W + x + 1];
      if (bit < 32) {
        hi = ((hi << 1) | (set ? 1 : 0)) >>> 0;
      } else {
        lo = ((lo << 1) | (set ? 1 : 0)) >>> 0;
      }
      bit++;
    }
  }
  return [hi, lo];
}

// RecommendedItemComparator: pixelCount desc, size desc, lastModified desc, sourceIndex asc
function bestQuality(a: DuplicateItem, b: DuplicateItem): number {
  if (a.pixelCount() !== b.pixelCount()) {
    return b.pixelCount() - a.pixelCount();
  }
  if (a.sizeBytes !== b.sizeBytes) {
    return b.sizeBytes - a.sizeBytes;
  }
  const la = a.lastModified >= 0 ? a.lastModified : Number.MIN_SAFE_INTEGER;
  const lb = b.lastModified >= 0 ? b.lastModified : Number.MIN_SAFE_INTEGER;
  if (la !== lb) {
    return lb > la ? 1 : -1;
  }
  return a.sourceIndex - b.sourceIndex;
}

function cmpStr(a: string, b: string): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

function comparator(strategy: string): (a: DuplicateItem, b: DuplicateItem) => number {
  switch (strategy) {
    case KEEP_SMALLEST_FILE:
      return (a: DuplicateItem, b: DuplicateItem): number => {
        if (a.sizeBytes !== b.sizeBytes) {
          return a.sizeBytes - b.sizeBytes;
        }
        if (a.pixelCount() !== b.pixelCount()) {
          return b.pixelCount() - a.pixelCount();
        }
        return a.sourceIndex - b.sourceIndex;
      };
    case KEEP_NEWEST:
      return (a: DuplicateItem, b: DuplicateItem): number => {
        const na = a.lastModified < 0 ? 1 : 0;
        const nb = b.lastModified < 0 ? 1 : 0;
        if (na !== nb) {
          return na - nb;
        }
        if (a.lastModified !== b.lastModified) {
          return b.lastModified > a.lastModified ? 1 : -1;
        }
        return bestQuality(a, b);
      };
    case KEEP_OLDEST:
      return (a: DuplicateItem, b: DuplicateItem): number => {
        const na = a.lastModified < 0 ? 1 : 0;
        const nb = b.lastModified < 0 ? 1 : 0;
        if (na !== nb) {
          return na - nb;
        }
        if (a.lastModified !== b.lastModified) {
          return a.lastModified > b.lastModified ? 1 : -1;
        }
        return bestQuality(a, b);
      };
    case KEEP_FIRST_SELECTED:
      return (a: DuplicateItem, b: DuplicateItem): number => {
        if (a.sourceIndex !== b.sourceIndex) {
          return a.sourceIndex - b.sourceIndex;
        }
        return cmpStr(a.uri, b.uri);
      };
    default:
      return bestQuality;
  }
}

// items.minWithOrNull(comparator): the first minimal element
function recommendedItem(items: DuplicateItem[], strategy: string): DuplicateItem {
  const c = comparator(strategy);
  let best = items[0];
  for (let i = 1; i < items.length; i++) {
    if (c(items[i], best) < 0) {
      best = items[i];
    }
  }
  return best;
}

function createGroup(type: string, items: DuplicateItem[], strategy: string): DuplicateGroup {
  const rec = recommendedItem(items, strategy);
  const withDistance = items.map((i: DuplicateItem) =>
  i.copyWithDistance(type === TYPE_EXACT ? 0 : hammingDistance(i, rec)));
  return new DuplicateGroup(type, withDistance, rec.uri);
}

function aspectCompatible(a: DuplicateItem, b: DuplicateItem): boolean {
  const ra = a.aspectRatio();
  const rb = b.aspectRatio();
  if (ra <= 0 || rb <= 0) {
    return true;
  }
  return Math.abs(ra - rb) / Math.max(ra, rb) <= RATIO_TOLERANCE;
}

export function normalizeSensitivity(s: number): number {
  return Math.min(MAX_SENSITIVITY, Math.max(MIN_SENSITIVITY, s));
}

export function regroup(items: DuplicateItem[], sensitivity: number, strategy: string,
  scanMode: string): DuplicateGroup[] {
  const ordered = items.slice().sort((a: DuplicateItem, b: DuplicateItem) =>
  a.sourceIndex !== b.sourceIndex ? a.sourceIndex - b.sourceIndex : cmpStr(a.uri, b.uri));
  // groupBy(sha256) keeps first-appearance order
  const bySha = new Map<string, DuplicateItem[]>();
  ordered.forEach((i: DuplicateItem) => {
    const l = bySha.get(i.sha256);
    if (l) {
      l.push(i);
    } else {
      bySha.set(i.sha256, [i]);
    }
  });
  const exact: DuplicateGroup[] = [];
  bySha.forEach((l: DuplicateItem[]) => {
    if (l.length > 1) {
      exact.push(createGroup(TYPE_EXACT, l, strategy));
    }
  });
  const exactUris = new Set<string>();
  exact.forEach((g: DuplicateGroup) => g.items.forEach((i: DuplicateItem) => exactUris.add(i.uri)));
  const similar: DuplicateGroup[] = [];
  if (scanMode === SCAN_EXACT_AND_SIMILAR) {
    const s = normalizeSensitivity(sensitivity);
    const clusters: DuplicateItem[][] = [];
    ordered.filter((i: DuplicateItem) => !exactUris.has(i.uri)).forEach((candidate: DuplicateItem) => {
      const target = clusters.find((cluster: DuplicateItem[]) => cluster.every((e: DuplicateItem) =>
      aspectCompatible(candidate, e) && hammingDistance(candidate, e) <= s));
      if (target === undefined) {
        clusters.push([candidate]);
      } else {
        target.push(candidate);
      }
    });
    clusters.filter((c: DuplicateItem[]) => c.length > 1)
      .forEach((c: DuplicateItem[]) => similar.push(createGroup(TYPE_SIMILAR, c, strategy)));
  }
  return exact.concat(similar);
}

// selectAllDuplicates / selectAllExceptRecommended
export function selectAllDuplicates(groups: DuplicateGroup[]): string[] {
  const out: string[] = [];
  groups.forEach((g: DuplicateGroup) => g.items.forEach((i: DuplicateItem) => {
    if (i.uri !== g.recommendedUri && out.indexOf(i.uri) < 0) {
      out.push(i.uri);
    }
  }));
  return out;
}

function hex(b: Uint8Array): string {
  let s = '';
  b.forEach((v: number) => {
    s += (v < 16 ? '0' : '') + v.toString(16);
  });
  return s;
}

async function sha256Of(fd: number, size: number): Promise<string> {
  const md = cryptoFramework.createMd('SHA256');
  const chunk = 1 << 20;
  const buf = new ArrayBuffer(chunk);
  let off = 0;
  while (off < size) {
    const n = fs.readSync(fd, buf, { offset: off, length: Math.min(chunk, size - off) });
    if (n <= 0) {
      break;
    }
    await md.update({ data: new Uint8Array(buf, 0, n).slice() });
    off += n;
  }
  return hex((await md.digest()).data);
}

// readImage
async function readImage(uri: string, sourceIndex: number, perceptual: boolean): Promise<DuplicateItem> {
  const item = new DuplicateItem();
  item.uri = uri;
  item.sourceIndex = sourceIndex;
  const name = fileNameOf(uri);
  item.name = name.length > 0 ? name : `image_${sourceIndex + 1}`;
  const ext = extOf(item.name);
  item.format = ext.length > 0 ? ext.toUpperCase() : 'IMAGE';
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const st = fs.statSync(f.fd);
    item.sizeBytes = st.size;
    item.lastModified = st.mtime > 0 ? st.mtime * 1000 : -1;
    item.sha256 = await sha256Of(f.fd, st.size);
    if (item.sha256.length === 0) {
      throw new Error('SHA-256 must not be empty');
    }
    const src = image.createImageSource(f.fd);
    let originalOk = false;
    try {
      const info = await src.getImageInfo();
      if (info.size.width > 0 && info.size.height > 0) {
        item.width = info.size.width;
        item.height = info.size.height;
        originalOk = true;
      }
    } catch (e) {
      originalOk = false;
    }
    item.isCorrectSize = originalOk;
    if (perceptual) {
      // getImage(size = 128): longest side 128, then drawn into 9x8 with bitmap filtering
      const w = originalOk ? item.width : 128;
      const h = originalOk ? item.height : 128;
      const k = Math.min(1, 128 / Math.max(w, h));
      let pm: image.PixelMap;
      try {
        pm = await src.createPixelMap({
          desiredSize: { width: Math.max(1, Math.round(w * k)), height: Math.max(1, Math.round(h * k)) },
          desiredPixelFormat: image.PixelMapFormat.RGBA_8888
        });
      } catch (e) {
        await src.release();
        throw new Error(`Unable to decode image ${item.name}`);
      }
      const pmInfo = pm.getImageInfoSync();
      if (!originalOk) {
        item.width = pmInfo.size.width;
        item.height = pmInfo.size.height;
      }
      pm.scaleSync(DH_W / pmInfo.size.width, DH_H / pmInfo.size.height, image.AntiAliasingLevel.LOW);
      const buf = new ArrayBuffer(DH_W * DH_H * 4);
      await pm.readPixelsToBuffer(buf);
      const isBgra = pm.getImageInfoSync().pixelFormat === image.PixelMapFormat.BGRA_8888;
      const px = new Uint8Array(buf);
      if (isBgra) {
        for (let i = 0; i < DH_W * DH_H; i++) {
          const t = px[i * 4];
          px[i * 4] = px[i * 4 + 2];
          px[i * 4 + 2] = t;
        }
      }
      const h2 = dHashFromRgba(px);
      item.dHashHi = h2[0];
      item.dHashLo = h2[1];
      await pm.release();
    }
    await src.release();
  } finally {
    fs.closeSync(f);
  }
  return item;
}

// findDuplicates
export async function findDuplicates(uris: string[], sensitivity: number, scanMode: string,
  onProgress: (p: DuplicateAnalysisProgress) => void, cancelled: () => boolean): Promise<DuplicateAnalysisResult> {
  const target = uris.filter((u: string, i: number) => uris.indexOf(u) === i);
  const res = new DuplicateAnalysisResult();
  res.requestedCount = target.length;
  let processed = 0;
  const report = (phase: string) => {
    const p = new DuplicateAnalysisProgress();
    p.phase = phase;
    p.processed = processed;
    p.total = target.length;
    onProgress(p);
  };
  report(PHASE_READING);
  for (let i = 0; i < target.length; i++) {
    if (cancelled()) {
      throw new Error('cancelled');
    }
    try {
      res.items.push(await readImage(target[i], i, scanMode === SCAN_EXACT_AND_SIMILAR));
    } catch (e) {
      if (cancelled()) {
        throw new Error('cancelled');
      }
      const m = (e as Error).message;
      res.errors.push(new DuplicateAnalysisError(target[i], m && m.length > 0 ? m : 'Error'));
    }
    processed++;
    report(PHASE_READING);
    await new Promise<void>((r: () => void) => setTimeout(r, 0));
  }
  report(PHASE_GROUPING_EXACT);
  if (scanMode === SCAN_EXACT_AND_SIMILAR) {
    report(PHASE_GROUPING_SIMILAR);
  }
  res.groups = regroup(res.items, sensitivity, KEEP_BEST_QUALITY, scanMode);
  report(PHASE_COMPLETED);
  return res;
}
