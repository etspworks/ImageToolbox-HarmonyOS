import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { ColorScheme, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import {
  encode, encodeFormat, FORMATS, humanSize, loadImage, saveManyWithProgress, SaveProgress, shareUris, writeCache
} from '../common/ImageCore';
import { encodePngVariant } from '../common/PngTask';
import { PNG_QUANT } from '../common/PngEncoder';
import { showFailureToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { containerBorder, fabShadow } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ButtonGroup } from '../components/ButtonGroup';
import { ImageCounter } from '../components/ImageCounter';
import { ZoomView } from '../components/ZoomView';
import { CompareSheet } from '../components/CompareSheet';
import { DataSelector } from '../components/DataSelector';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { showConfetti } from '../common/Confetti';
import { channelMap, DiffResult, pixelsForDiff } from '../common/ImageDiff';
import { diffTask } from '../common/DiffTask';
import native from 'libitbnative.so';

// ImageFormat.entries with the quality range of their Quality compression type (null = no quality search)
class LabFormat {
  title: string;
  ext: string;
  mime: string;
  min: number;
  max: number;
  hasRange: boolean;
  // false: no encoder on HarmonyOS
  available: boolean;

  constructor(title: string, ext: string, mime: string, range: number[], available: boolean) {
    this.title = title;
    this.ext = ext;
    this.mime = mime;
    this.hasRange = range.length === 2;
    this.min = this.hasRange ? range[0] : 0;
    this.max = this.hasRange ? range[1] : 100;
    this.available = available;
  }
}

const Q = [0, 100];
const LAB_FORMATS: LabFormat[] = [
  new LabFormat('JPG', 'jpg', 'image/jpeg', Q, true),
  new LabFormat('JPEG', 'jpeg', 'image/jpeg', Q, true),
  new LabFormat('MozJPEG', 'jpg', 'image/jpeg', Q, false),
  new LabFormat('Jpegli', 'jpg', 'image/jpeg', Q, false),
  new LabFormat('PNG Lossless', 'png', 'image/png', [], true),
  new LabFormat('PNG Lossy', 'png', 'image/png', [], true),
  new LabFormat('OxiPNG', 'png', 'image/png', [], true),
  new LabFormat('ImageQuant', 'png', 'image/png', Q, true),
  new LabFormat('BMP', 'bmp', 'image/bmp', [], true),
  new LabFormat('WEBP Lossless', 'webp', 'image/webp', [], false),
  new LabFormat('WEBP Lossy', 'webp', 'image/webp', Q, true),
  new LabFormat('AV1 Lossless', 'avif', 'image/avif', [], false),
  new LabFormat('AV1 Lossy', 'avif', 'image/avif', [1, 100], false),
  new LabFormat('AV2 Lossless', 'avif', 'image/avif', [], false),
  new LabFormat('AV2 Lossy', 'avif', 'image/avif', [1, 100], false),
  new LabFormat('HEIC Lossless', 'heic', 'image/heic', [], false),
  new LabFormat('HEIC Lossy', 'heic', 'image/heic', Q, true),
  new LabFormat('HEIF Lossless', 'heif', 'image/heif', [], false),
  new LabFormat('HEIF Lossy', 'heif', 'image/heif', Q, true),
  new LabFormat('VVC Lossless', 'heif', 'image/heif', [], false),
  new LabFormat('VVC Lossy', 'heif', 'image/heif', [1, 100], false),
  new LabFormat('JXL Lossless', 'jxl', 'image/jxl', [], false),
  new LabFormat('JXL Lossy', 'jxl', 'image/jxl', [1, 100], false),
  new LabFormat('Jixel Lossless', 'jxl', 'image/jxl', [], false),
  new LabFormat('Jixel Lossy', 'jxl', 'image/jxl', [1, 100], false),
  new LabFormat('TIF', 'tif', 'image/tiff', [], true),
  new LabFormat('TIFF', 'tiff', 'image/tiff', [], true),
  new LabFormat('JP2', 'jp2', 'image/jp2', [20, 100], false),
  new LabFormat('J2K', 'j2k', 'image/jp2', [20, 100], false),
  new LabFormat('QOI', 'qoi', 'image/qoi', [], true),
  new LabFormat('ICO', 'ico', 'image/x-icon', [], true),
  new LabFormat('GIF', 'gif', 'image/gif', Q, true)
];

const DEFAULT_FORMATS: string[] = ['JPG', 'WEBP Lossy', 'AV1 Lossy', 'JXL Lossy'];
const MODE_MANUAL = 0;
const MODE_QUALITY = 1;
const MODE_SIZE = 2;

function labFormat(title: string): LabFormat {
  return LAB_FORMATS.find((f: LabFormat) => f.title === title) ?? LAB_FORMATS[0];
}

function formatByTitle(t: string): number {
  return FORMATS.findIndex((f) => f.variantTitle === t);
}

// ImageCompressor.compress(image, format, quality) with the encoders HarmonyOS has. probe: an ImageQuant file only
// decoded for its SSIM, deflated without compression (the same pixels; zlib level 9 takes seconds on 12 MP)
async function encodeLab(pm: image.PixelMap, f: LabFormat, quality: number, probe?: boolean): Promise<ArrayBuffer> {
  if (!f.available) {
    throw new Error(`${f.title} encoding is not available on HarmonyOS`);
  }
  switch (f.title) {
    case 'PNG Lossless':
    case 'PNG Lossy':
    case 'OxiPNG':
      return encodeFormat(pm, FORMATS[Math.max(1, formatByTitle(f.title))], 100);
    case 'ImageQuant':
      return encodePngVariant(pm, PNG_QUANT, 512, 0, quality,
        probe ? zlib.CompressLevel.COMPRESS_LEVEL_NO_COMPRESSION : undefined);
    case 'HEIF Lossy':
      return encode(pm, 'image/heic', quality);
    default:
      return encode(pm, f.mime, quality);
  }
}

async function decode(data: ArrayBuffer): Promise<image.PixelMap> {
  const src = image.createImageSource(data);
  try {
    return await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
  } finally {
    src.release();
  }
}

// The metric tasks still queued or running: cancelRunning cancels them (the source's analysisJob.cancel())
const metricTasks: Set<taskpool.Task> = new Set<taskpool.Task>();

function runMetricTask(t: taskpool.Task): Promise<Object> {
  metricTasks.add(t);
  return taskpool.execute(t).finally(() => {
    metricTasks.delete(t);
  });
}

function cancelMetricTasks(): void {
  metricTasks.forEach((t: taskpool.Task) => {
    try {
      taskpool.cancel(t);
    } catch (e) {
      // already finished
    }
  });
  metricTasks.clear();
}

// The four channel SSIM scores (ImageDiff channelMap(..., 'SSIM').score) summed in channel order: libitbnative's
// ssimTotal, the same maths in C++ with one thread per channel on the shared buffers (ArkTS takes tens of seconds per
// call on a 12 MP photo); the ArkTS channelMap when the native call is unavailable
@Concurrent
function ssimTask(first: ArrayBuffer, second: ArrayBuffer, w: number, h: number): number {
  try {
    const v = native.ssimTotal(first, second, w, h);
    if (typeof v === 'number' && v >= 0) {
      return v;
    }
  } catch (e) {
    // no native library: ArkTS below
  }
  let total = 0;
  for (let c = 0; c < 4; c++) {
    total += channelMap(new Uint8Array(first), new Uint8Array(second), w, h, c, 'SSIM').score;
  }
  return total;
}

// ImageDiffTool score of the result against the source (SSIM in one TaskPool task, PSNR natively)
async function metric(src: image.PixelMap, res: image.PixelMap, type: string): Promise<number> {
  const px = await pixelsForDiff(src, res);
  const s = src.getImageInfoSync().size;
  if (type === 'SSIM') {
    const total = (await runMetricTask(new taskpool.Task(ssimTask, px[0].buffer, px[1].buffer, s.width,
      s.height))) as number;
    return Math.min(1, Math.max(0, total / 4));
  }
  try {
    // highlightDifferences' PSNR score from its exact sum (its per-pixel blur and mask only feed the highlight)
    const sum = native.psnrSum(px[0].buffer, px[1].buffer, s.width, s.height);
    if (typeof sum === 'number' && sum >= 0) {
      const mse = Math.max(0, sum / (s.width * s.height));
      return mse <= 1e-6 ? Number.POSITIVE_INFINITY : 10 * Math.log10(255 * 255 / mse);
    }
  } catch (e) {
    // no native library: the ArkTS task below
  }
  const r = (await runMetricTask(new taskpool.Task(diffTask, px[0].buffer, px[1].buffer, s.width, s.height, type,
    0, 0))) as DiffResult;
  return r.score;
}

class Candidate {
  qualityValue: number = -1;
  quality: number = 100;
  data: ArrayBuffer = new ArrayBuffer(0);
  encodingTimeMillis: number = 0;
  ssim: number = -1;
  targetSatisfied: boolean = true;

  copy(): Candidate {
    const c = new Candidate();
    c.qualityValue = this.qualityValue;
    c.quality = this.quality;
    c.data = this.data;
    c.encodingTimeMillis = this.encodingTimeMillis;
    c.ssim = this.ssim;
    c.targetSatisfied = this.targetSatisfied;
    return c;
  }
}

class LabResult {
  format: LabFormat;
  qualityValue: number;
  quality: number;
  uri: string;
  pm: image.PixelMap;
  width: number;
  height: number;
  sizeBytes: number;
  encodingTimeMillis: number;
  ssim: number;
  psnr: number;
  targetSatisfied: boolean;

  constructor(format: LabFormat, c: Candidate, uri: string, pm: image.PixelMap, ssim: number, psnr: number) {
    this.format = format;
    this.qualityValue = c.qualityValue;
    this.quality = c.quality;
    this.uri = uri;
    this.pm = pm;
    const s = pm.getImageInfoSync().size;
    this.width = s.width;
    this.height = s.height;
    this.sizeBytes = c.data.byteLength;
    this.encodingTimeMillis = c.encodingTimeMillis;
    this.ssim = ssim;
    this.psnr = psnr;
    this.targetSatisfied = c.targetSatisfied;
  }
}

// Port of CompressionLabContent / CompressionLabControls / CompressionLabComponent: encode the benchmark image with
// every chosen format (fixed quality, the smallest at a target SSIM, or the best under a target size; binary search
// over the format's quality range), list size / encoder setting / time / SSIM / PSNR, pick one profile, then save,
// share or edit all picked images with it.
@ComponentV2
export struct CompressionLabTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local benchmark: number = 0;
  @Local source: image.PixelMap | undefined = undefined;
  @Local sourceSize: number = 0;
  @Local selectedFormats: string[] = DEFAULT_FORMATS.slice();
  @Local searchMode: number = MODE_MANUAL;
  @Local manualQuality: number = 85;
  @Local targetQuality: number = 95;
  @Local targetSizeKb: number = 500;
  @Local results: LabResult[] = [];
  @Local failedFormats: string[] = [];
  @Local selectedResult: number = 0;
  @Local loading: boolean = false;
  @Local done: number = 0;
  // the loading overlay's status: the format being encoded ("ImageQuant 2/3") and its current step ("Quality 47",
  // "SSIM", "PSNR")
  @Local progressFormat: string = '';
  @Local progressStep: string = '';
  @Local saving: boolean = false;
  @Local saveDone: number = 0;
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local showZoom: boolean = false;
  @Local showCompare: boolean = false;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private runId: number = 0;
  private benchmarkUri: string = '';
  private removedIndex: number = -1;
  private progress: SaveProgress = new SaveProgress();
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.setUris(true);
  }

  aboutToDisappear(): void {
    this.runId++;
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  @Monitor('uris')
  onUris(): void {
    if (this.removedIndex >= 0) {
      // removeUri: only a removed benchmark loads another one (without analysis)
      const removed = this.removedIndex;
      this.removedIndex = -1;
      if (this.uris.length === 0) {
        this.setUris(false);
        return;
      }
      const keep = this.uris.indexOf(this.benchmarkUri);
      if (keep >= 0) {
        this.benchmark = keep;
      } else {
        this.loadBenchmark(Math.min(removed, this.uris.length - 1), false);
      }
      return;
    }
    this.setUris(true);
  }

  registerChanges(v: boolean): void {
    this.haveChanges = v;
    if (v && !this.backPushed) {
      this.backPushed = true;
      pushBackHandler(this.backHandler);
    } else if (!v && this.backPushed) {
      this.backPushed = false;
      popBackHandler(this.backHandler);
    }
  }

  setUris(runAnalysis: boolean): void {
    if (this.uris.length === 0) {
      this.cancelRunning();
      this.source = undefined;
      this.clearResults();
      return;
    }
    // the benchmark stays when it is still picked, else the first image
    const keep = this.uris.indexOf(this.benchmarkUri);
    this.loadBenchmark(keep >= 0 ? keep : 0, runAnalysis);
  }

  async loadBenchmark(index: number, runAnalysis: boolean): Promise<void> {
    this.benchmark = index;
    this.benchmarkUri = this.uris[index];
    this.clearResults();
    const id = ++this.runId;
    this.loading = true;
    try {
      const img = await loadImage(this.uris[index]);
      if (id !== this.runId) {
        return;
      }
      this.source = img.pixelMap;
      this.sourceSize = img.size;
      autoContentColors(img.pixelMap);
      if (runAnalysis) {
        await this.analyze(id);
      }
    } catch (e) {
      showFailureToast((e as Error).message ?? '');
    } finally {
      if (id === this.runId) {
        this.loading = false;
      }
    }
  }

  selectBenchmarkByOffset(offset: number): void {
    if (this.uris.length < 2) {
      return;
    }
    const n = this.uris.length;
    this.loadBenchmark(((this.benchmark + offset) % n + n) % n, false);
  }

  clearResults(): void {
    this.runId++;
    this.loading = false;
    this.progressFormat = '';
    this.progressStep = '';
    cancelMetricTasks();
    this.results = [];
    this.failedFormats = [];
    this.selectedResult = 0;
    this.registerChanges(false);
  }

  cancelRunning(): void {
    this.runId++;
    this.loading = false;
    this.progressFormat = '';
    this.progressStep = '';
    cancelMetricTasks();
  }

  toggleFormat(title: string): void {
    if (this.selectedFormats.indexOf(title) >= 0) {
      const rest = this.selectedFormats.filter((t: string) => t !== title);
      if (rest.length > 0) {
        this.selectedFormats = rest;
      }
    } else {
      const order = (t: string): number => LAB_FORMATS.findIndex((f: LabFormat) => f.title === t);
      this.selectedFormats = this.selectedFormats.concat([title]).sort((a: string, b: string) => order(a) - order(b));
    }
    this.clearResults();
  }

  runLab(): void {
    if (!this.source) {
      return;
    }
    const id = ++this.runId;
    this.loading = true;
    this.analyze(id).finally(() => {
      if (id === this.runId) {
        this.loading = false;
      }
    });
  }

  async analyze(id: number): Promise<void> {
    const src = this.source;
    if (!src) {
      return;
    }
    this.done = 0;
    this.progressFormat = '';
    this.progressStep = '';
    this.failedFormats = [];
    this.results = [];
    this.selectedResult = 0;
    const ok: LabResult[] = [];
    const failed: string[] = [];
    let firstFailure: Error | undefined = undefined;
    const formats = this.selectedFormats.slice();
    for (let i = 0; i < formats.length; i++) {
      if (id !== this.runId) {
        return;
      }
      const f = labFormat(formats[i]);
      this.progressFormat = `${f.title} ${i + 1}/${formats.length}`;
      this.progressStep = '';
      try {
        const c = await this.findCandidate(src, f, id);
        if (id !== this.runId) {
          return;
        }
        const pm = await decode(c.data);
        if (c.ssim < 0) {
          this.progressStep = 'SSIM';
        }
        const ssim = c.ssim >= 0 ? c.ssim : await metric(src, pm, 'SSIM');
        if (id !== this.runId) {
          pm.release();
          return;
        }
        this.progressStep = 'PSNR';
        const psnr = await metric(src, pm, 'PSNR');
        const uri = writeCache(this.ctx(), `lab_${Date.now()}_${i}.${f.ext}`, c.data);
        ok.push(new LabResult(f, c, uri, pm, ssim, psnr));
        this.registerChanges(true);
      } catch (e) {
        failed.push(f.title);
        if (!firstFailure) {
          firstFailure = e as Error;
        }
      }
      if (id !== this.runId) {
        return;
      }
      this.results = ok.slice();
      this.failedFormats = failed.slice();
      this.done = i + 1;
    }
    if (firstFailure) {
      showFailureToast(firstFailure.message ?? '');
    }
  }

  async encodeAt(src: image.PixelMap, f: LabFormat, q: number, withSsim: boolean, id: number,
    probe?: boolean): Promise<Candidate> {
    const c = new Candidate();
    c.qualityValue = f.hasRange ? q : -1;
    c.quality = f.hasRange ? q : 100;
    if (id === this.runId) {
      this.progressStep = f.hasRange ? `${tr('quality')} ${q}` : '';
    }
    const t0 = Date.now();
    c.data = await encodeLab(src, f, c.quality, probe);
    c.encodingTimeMillis = Date.now() - t0;
    if (withSsim) {
      if (id !== this.runId) {
        throw new Error('cancelled');
      }
      this.progressStep = f.hasRange ? `${tr('quality')} ${q} · SSIM` : 'SSIM';
      const pm = await decode(c.data);
      try {
        c.ssim = await metric(src, pm, 'SSIM');
      } finally {
        pm.release();
      }
    }
    return c;
  }

  async findCandidate(src: image.PixelMap, f: LabFormat, id: number): Promise<Candidate> {
    if (!f.hasRange) {
      const c = await this.encodeAt(src, f, 100, this.searchMode === MODE_QUALITY, id);
      if (this.searchMode === MODE_QUALITY) {
        c.targetSatisfied = c.ssim >= this.targetQuality / 100;
      } else if (this.searchMode === MODE_SIZE) {
        c.targetSatisfied = c.data.byteLength <= this.targetSizeKb * 1024;
      }
      return c;
    }
    const cache = new Map<number, Candidate>();
    // ImageQuant's quality search only needs the SSIM of each step: stored PNG probes, the chosen one encoded for real
    const probe = this.searchMode === MODE_QUALITY && f.title === 'ImageQuant';
    const at = async (q: number, withSsim: boolean): Promise<Candidate> => {
      const hit = cache.get(q);
      if (hit && (!withSsim || hit.ssim >= 0)) {
        return hit;
      }
      if (id !== this.runId) {
        throw new Error('cancelled');
      }
      const c = await this.encodeAt(src, f, q, withSsim, id, probe);
      cache.set(q, c);
      return c;
    };
    if (this.searchMode === MODE_MANUAL) {
      return at(Math.max(f.min, Math.min(f.max, this.manualQuality)), false);
    }
    let low = f.min;
    let high = f.max;
    let best: Candidate | undefined = undefined;
    if (this.searchMode === MODE_QUALITY) {
      const target = this.targetQuality / 100;
      while (low <= high) {
        const q = Math.trunc((low + high) / 2);
        const c = await at(q, true);
        if (c.ssim >= target) {
          best = c;
          high = q - 1;
        } else {
          low = q + 1;
        }
      }
      let found: Candidate | undefined = best;
      if (!found) {
        found = (await at(f.max, true)).copy();
        found.targetSatisfied = false;
      }
      if (!probe) {
        return found;
      }
      if (id !== this.runId) {
        throw new Error('cancelled');
      }
      const full = await this.encodeAt(src, f, found.quality, false, id);
      full.ssim = found.ssim;
      full.targetSatisfied = found.targetSatisfied;
      return full;
    }
    const targetBytes = this.targetSizeKb * 1024;
    while (low <= high) {
      const q = Math.trunc((low + high) / 2);
      const c = await at(q, false);
      if (c.data.byteLength <= targetBytes) {
        best = c;
        low = q + 1;
      } else {
        high = q - 1;
      }
    }
    if (best) {
      return best;
    }
    const first = await at(f.min, false);
    const copy = first.copy();
    copy.targetSatisfied = false;
    return copy;
  }

  current(): LabResult | undefined {
    return this.selectedResult < this.results.length ? this.results[this.selectedResult] : undefined;
  }

  previewPm(): image.PixelMap | undefined {
    return this.current()?.pm ?? this.source;
  }

  // encodeWithProfile: the benchmark reuses the lab result, other images are encoded with its quality
  async encodeWithProfile(index: number, r: LabResult): Promise<ArrayBuffer> {
    if (index === this.benchmark) {
      const f = fs.openSync(r.uri, fs.OpenMode.READ_ONLY);
      try {
        const buf = new ArrayBuffer(fs.statSync(f.fd).size);
        fs.readSync(f.fd, buf);
        return buf;
      } finally {
        fs.closeSync(f);
      }
    }
    const img = await loadImage(this.uris[index]);
    return encodeLab(img.pixelMap!, r.format, r.quality);
  }

  names(r: LabResult): string[] {
    return this.uris.map((u: string, i: number) => constructImageFilename(
      SaveTarget.of(u, r.width, r.height, r.format.ext, this.uris.length > 1 ? i + 1 : -1)));
  }

  async save(): Promise<void> {
    const r = this.current();
    if (!r) {
      return;
    }
    this.progress = new SaveProgress();
    this.progress.onProgress = (d: number) => {
      this.saveDone = d;
    };
    this.saveDone = 0;
    this.saving = true;
    try {
      const n = await saveManyWithProgress(this.ctx(), this.names(r), (i: number) => this.encodeWithProfile(i, r),
        this.progress);
      if (n > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      showFailureToast((e as Error).message ?? '');
    } finally {
      this.saving = false;
    }
  }

  async cacheAll(): Promise<string[]> {
    const r = this.current();
    if (!r) {
      return [];
    }
    const res: string[] = [];
    const names = this.names(r);
    this.saveDone = 0;
    this.saving = true;
    this.progress = new SaveProgress();
    let firstFailure: Error | undefined = undefined;
    for (let i = 0; i < this.uris.length; i++) {
      if (this.progress.cancelled) {
        break;
      }
      try {
        res.push(writeCache(this.ctx(), names[i], await this.encodeWithProfile(i, r)));
      } catch (e) {
        if (!firstFailure) {
          firstFailure = e as Error;
        }
      }
      this.saveDone = i + 1;
    }
    this.saving = false;
    if (firstFailure) {
      showFailureToast(firstFailure.message ?? '');
    }
    return this.progress.cancelled ? [] : res;
  }

  async share(): Promise<void> {
    const uris = await this.cacheAll();
    if (uris.length > 0) {
      try {
        await shareUris(this.ctx(), uris, this.current()?.format.mime ?? 'image/*');
        showConfetti();
      } catch (e) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    }
  }

  canRun(): boolean {
    return this.source !== undefined && !this.loading && !this.saving;
  }

  // ------------------------------------------------------------------ UI

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  Title() {
    // TopAppBarTitle(input = source, isLoading, size = selected result, originalSize = benchmark file size)
    if (this.loading) {
      Text(tr('loading')).fontSize(this.titleSize()).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
    } else if (!this.source || !this.current()) {
      Text(tr('compression_lab')).fontSize(this.titleSize()).fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
    } else {
      Text() {
        Span(`${this.sourceSize > 0 ? humanSize(this.sourceSize) : '? B'} -> `).fontColor(this.colors.onBackground)
        Span(humanSize(this.current()!.sizeBytes))
          .fontColor(this.current()!.sizeBytes === this.sourceSize ? this.colors.onBackground :
            (this.current()!.sizeBytes > this.sourceSize ? mixColors(this.colors.error, this.colors.errorContainer, 0.5) :
            mixColors(this.colors.primary, '#FFBADB94', 0.2)))
      }
      .fontSize(this.titleSize())
      .fontWeight(FontWeight.Medium)
    }
  }

  titleSize(): number {
    return 28 - 6 * (this.collapse / 88);
  }

  previewAspect(): number {
    const pm = this.previewPm();
    if (!pm) {
      return 1;
    }
    const s = pm.getImageInfoSync().size;
    return Math.max(0.01, Math.min(100, s.width / Math.max(1, s.height)));
  }

  // Picture(container(shapes.medium), aspectRatio of the image, FillBounds)
  @Builder
  Preview() {
    Stack() {
      if (this.previewPm()) {
        Image(this.previewPm())
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
          .borderRadius(12)
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(this.previewAspect())
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
    .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 40 }).onActionEnd((e: GestureEvent) => {
      // detectSwipes: right = previous benchmark, left = next
      this.selectBenchmarkByOffset(e.offsetX > 0 ? -1 : 1);
    }))
  }

  // DataSelector (spanCount 3, shape large) with itemEqualityDelegate = selected formats
  @Builder
  FormatChips() {
    Column() {
      DataSelector({
        title: tr('compression_lab_formats'),
        icon: 'Outlined.Png',
        entries: LAB_FORMATS.map((f: LabFormat) => f.title),
        selectedIndices: LAB_FORMATS.map((f: LabFormat, i: number) => this.selectedFormats.indexOf(f.title) >= 0 ? i : -1)
          .filter((i: number) => i >= 0),
        spanCount: 3,
        behaveAsContainer: true,
        radius: 20,
        onSelect: (i: number) => this.toggleFormat(LAB_FORMATS[i].title)
      })
    }
    .width('100%')
    .borderRadius(20)
    .border(containerBorder(this.colors))
  }

  resultDetails(r: LabResult): string {
    const setting = r.qualityValue >= 0 ? `Q ${r.qualityValue}` : tr('compression_lab_fixed_settings');
    const psnr = isFinite(r.psnr) ? `${r.psnr.toFixed(2)} dB` : '∞ dB';
    const lines = [tr('compression_lab_result_details', setting, `${r.encodingTimeMillis}`, r.ssim.toFixed(4), psnr)];
    if (!r.targetSatisfied) {
      lines.push(tr('compression_lab_target_not_reached'));
    }
    return lines.join('\n');
  }

  @Builder
  ResultCard(r: LabResult, index: number) {
    Row() {
      Column() {
        Text(`${r.format.title} · ${humanSize(r.sizeBytes)}`)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Text(this.resultDetails(r))
          .fontSize(12)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      AppIcon({
        name: index === this.selectedResult ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
        color: this.colors.onSurface
      })
        .margin({ left: 8 })
    }
    .width('100%')
    .padding(16)
    .borderRadius({
      topLeft: index === 0 ? 16 : 4, topRight: index === 0 ? 16 : 4,
      bottomLeft: index === this.results.length - 1 ? 16 : 4, bottomRight: index === this.results.length - 1 ? 16 : 4
    })
    .backgroundColor(index === this.selectedResult ? this.colors.secondaryContainer : this.colors.surfaceContainer)
    .onClick(() => {
      if (index !== this.selectedResult) {
        this.selectedResult = index;
        this.registerChanges(true);
      }
    })
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      if (this.uris.length > 1) {
        ImageCounter({
          uris: this.uris,
          selected: this.benchmark,
          onSelect: (i: number) => {
            if (i !== this.benchmark) {
              this.loadBenchmark(i, false);
            }
          },
          onRemove: (i: number) => {
            const list = this.uris.slice();
            list.splice(i, 1);
            this.removedIndex = i;
            this.onUrisChanged(list);
          }
        })
      }
      this.FormatChips()
      Column() {
        ButtonGroup({
          title: tr('compression_lab_search_mode'),
          entries: [tr('compression_lab_mode_manual'), tr('compression_lab_mode_target_quality'),
            tr('compression_lab_mode_target_size')],
          selected: this.searchMode,
          onSelect: (i: number) => {
            if (i !== this.searchMode) {
              this.searchMode = i;
              this.clearResults();
            }
          }
        })
      }
      .width('100%')
      .borderRadius(Sh.sRadius(Sh.corner(20)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

      if (this.searchMode === MODE_MANUAL) {
        EnhancedSliderItem({
          value: this.manualQuality,
          title: tr('quality'),
          min: 0,
          max: 100,
          steps: 99,
          decimals: 0,
          onValue: (v: number) => {
            const n = Math.round(v);
            if (n !== this.manualQuality) {
              this.manualQuality = n;
              this.clearResults();
            }
          }
        })
      } else if (this.searchMode === MODE_QUALITY) {
        EnhancedSliderItem({
          value: this.targetQuality,
          title: tr('compression_lab_target_quality'),
          valueSuffix: '% SSIM',
          min: 50,
          max: 100,
          steps: 49,
          decimals: 0,
          onValue: (v: number) => {
            const n = Math.round(v);
            if (n !== this.targetQuality) {
              this.targetQuality = n;
              this.clearResults();
            }
          }
        })
      } else {
        EnhancedSliderItem({
          value: this.targetSizeKb,
          title: tr('compression_lab_target_size'),
          valueSuffix: ' kB',
          min: 10,
          max: 10000,
          decimals: 0,
          onValue: (v: number) => {
            const n = Math.max(1, Math.round(v));
            if (n !== this.targetSizeKb) {
              this.targetSizeKb = n;
              this.clearResults();
            }
          }
        })
      }

      // FilledTonalButton "Run comparison"
      Row() {
        AppIcon({ name: 'Rounded.Labs', color: this.colors.onSecondaryContainer })
        Text(tr('compression_lab_run'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSecondaryContainer)
          .margin({ left: 8 })
      }
      .width('100%')
      .height(40)
      .justifyContent(FlexAlign.Center)
      .borderRadius(20)
      .backgroundColor(this.colors.secondaryContainer)
      .opacity(!this.loading && !this.saving ? 1 : 0.38)
      .onClick(() => {
        if (!this.loading && !this.saving) {
          this.runLab();
        }
      })

      if (this.results.length > 0) {
        Column({ space: 4 }) {
          ForEach(this.results, (r: LabResult, i: number) => {
            this.ResultCard(r, i)
          }, (r: LabResult, i: number) => `${i}:${r.uri}:${i === this.selectedResult}`)
        }
        .width('100%')
        .margin({ top: 4 })
      }
      if (this.failedFormats.length > 0) {
        Text(tr('compression_lab_failed_formats', this.failedFormats.join(', ')))
          .fontSize(12)
          .fontColor(this.colors.error)
          .padding({ left: 8, right: 8 })
          .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  BottomBar() {
    Row() {
      ShareActions({
        canShare: this.current() !== undefined && !this.loading && !this.saving,
        withCopy: false,
        onShare: () => {
          this.share();
        },
        prepareEdit: () => this.cacheAll()
      })
      Blank()
      Row() {
        AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
      }
      .width(42)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(21)
      .backgroundColor(this.colors.tertiaryContainer)
      .shadow(fabShadow())
      .margin({ right: 8 })
      .accessibilityText(tr('pick_image_alt'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
        TapGesture().onAction(() => this.onPickMore())))
      Row() {
        AppIcon({
          name: this.current() ? 'Rounded.Save' : 'Rounded.Labs',
          color: this.colors.onPrimaryContainer
        })
      }
      .width(56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(Sh.sRadius(Sh.corner(16)))
      .backgroundColor(Sh.sBg(this.colors.primaryContainer))
      .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
      .shadow(Sh.sShadow(fabShadow()))
      .opacity(this.canRun() ? 1 : 0.38)
      .accessibilityText(this.current() ? tr('save') : tr('compression_lab_run'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => {
          // long press = OneTimeSaveLocationSelectionDialog (only with a result)
          if (this.canRun() && this.current()) {
            openOneTimeSave(() => this.save(), false);
          }
        }),
        TapGesture().onAction(() => {
          if (!this.canRun()) {
            return;
          }
          if (this.current()) {
            this.save();
          } else {
            this.runLab();
          }
        })))
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.previewPm(),
      onClose: () => {
        this.showZoom = false;
      }
    })
  }

  build() {
    Stack() {
      Column() {
        Column() {
          LargeTopBar({
            title: '',
            collapse: this.collapse,
            emoji: this.source === undefined ? 'show' : '',
            onBack: () => {
              if (this.haveChanges) {
                this.showExit = true;
              } else {
                AppNav.forceBack();
              }
            }
          }) {
            if (this.current() !== undefined) {
              this.IconBtn('Outlined.Compare', tr('compare'), () => true, () => {
                this.showCompare = true;
              })
            }
            if (this.source !== undefined) {
              this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => true, () => {
                this.showZoom = true;
              })
            }
          }
          Row() {
            this.Title()
          }
          .height(40)
          .position({
            x: 16 + 40 * (this.collapse / 88),
            y: (AppStorage.get<number>('statusBarHeight') ?? 0) + 84 - this.collapse * 68 / 88
          })
          .zIndex(2)
          .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

        if (this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState, expanded: false }) {
            this.Preview()
          }
        }
        Scroll(this.scroller) {
          Column() {
            if (!this.headerState.isBlocked) {
              ImageStickyHeader({ state: this.headerState, expanded: false }) {
                this.Preview()
              }
            }
            Column() {
              this.Controls()
            }
            .padding({ left: 20, right: 20, top: 20 })
          }
          .padding({ bottom: 100 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showCompare) {
        CompareSheet({
          before: this.source,
          after: this.current()?.pm,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }
      if (this.showExit) {
        AlertOverlay({
          icon: 'Outlined.Save',
          title: tr('image_not_saved'),
          text: tr('image_not_saved_sub'),
          confirmText: tr('stay'),
          dismissText: tr('exit'),
          onConfirm: () => {
            this.showExit = false;
          },
          onDismiss: () => {
            this.showExit = false;
          },
          onDismissButton: () => {
            this.showExit = false;
            AppNav.forceBack();
          }
        })
      }
      if (this.loading && this.source !== undefined) {
        // LoadingDialog(done, left, onCancelLoading = cancelRunning), plus the format / step being worked on and a
        // visible Cancel (the same cancelRunning)
        SavingOverlay({
          done: this.done,
          total: this.selectedFormats.length,
          status: this.progressFormat,
          detail: this.progressStep,
          cancelText: tr('cancel'),
          onCancel: () => this.cancelRunning()
        })
      }
      if (this.saving) {
        SavingOverlay({
          done: this.saveDone,
          total: this.uris.length,
          onCancel: () => {
            this.progress.cancelled = true;
            this.saving = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
