// Multi-frame fusion (77): port of MultiFrameFusionContent, FusionParamsSelector, MultiFrameFusionComponent and
// AndroidMultiFrameFusionProcessor. Frames (2..12, distinct) are fused by common/FusionEngine in a TaskPool worker:
// the preview from frames of at most 1024 px, save / share / copy / edit from the original size (the loading dialog
// counts the frames read, then the fusion).
import { image } from '@kit.ImageKit';
import { taskpool } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { IconBox } from '../components/IconBox';
import {
  copyImageToClipboard, encodeFormat, FORMATS, ImageFormatInfo, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { formatByName } from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { QualitySelector } from '../components/PresetSelector';
import { pickImages } from '../common/Picker';
import { showToast, toasts } from '../common/Toast';
import { markChanged } from '../common/ToolGuard';
import { autoContentColors } from '../common/ContentColors';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ButtonGroup } from '../components/ButtonGroup';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { ZoomView } from '../components/ZoomView';
import { CompareSheet } from '../components/CompareSheet';
import { ImageReorderCarousel } from '../components/ImageReorderCarousel';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { containerBorder, fabShadow } from '../common/Container';
import {
  AlignedFrame, alignFrame, cropToCommon, FeatureData, featuresOf, FrameSet, fuseOther, FusionParams, MAX_IMAGES,
  mertensCollapse, mertensLevels, mertensPyramid, mertensWeight, MIN_IMAGES, MODE_EXPOSURE, MODE_FOCUS,
  MODE_LIGHT_TRAILS, MODE_MOTION_TRAILS, rgbOf
} from '../common/FusionEngine';

const PREVIEW_SIZE = 1024;
const MODE_KEYS: string[] = ['exposure_fusion', 'focus_stacking', 'median_stack', 'long_exposure', 'light_trails',
  'motion_trails'];

@Concurrent
function rgbTask(bgra: ArrayBuffer, w: number, h: number): ArrayBuffer {
  return rgbOf(bgra, w, h);
}

@Concurrent
function featuresTask(rgb: ArrayBuffer, w: number, h: number): FeatureData {
  return featuresOf(rgb, w, h);
}

@Concurrent
function alignTask(rgb: ArrayBuffer, w: number, h: number, ref: FeatureData): AlignedFrame {
  return alignFrame(rgb, w, h, ref);
}

@Concurrent
function cropTask(frames: ArrayBuffer[], masks: ArrayBuffer[], w: number, h: number): FrameSet {
  return cropToCommon(frames, masks, w, h);
}

@Concurrent
function weightTask(rgb: ArrayBuffer, w: number, h: number, params: FusionParams): ArrayBuffer {
  return mertensWeight(rgb, w, h, params);
}

@Concurrent
function pyramidTask(rgb: ArrayBuffer, w: number, h: number, weight: ArrayBuffer, levels: number): ArrayBuffer {
  return mertensPyramid(rgb, w, h, weight, levels);
}

@Concurrent
function collapseTask(sum: ArrayBuffer, w: number, h: number, levels: number): ArrayBuffer {
  return mertensCollapse(sum, w, h, levels);
}

@Concurrent
function otherTask(frames: ArrayBuffer[], w: number, h: number, params: FusionParams): ArrayBuffer {
  return fuseOther(frames, w, h, params);
}

// the buffers are moved into the worker (a copy would hit the 16 MB serialization limit): callers pass copies of
// the buffers they keep (cp)
function runTask(t: taskpool.Task): Promise<Object> {
  return taskpool.execute(t);
}

function cp(b: ArrayBuffer): ArrayBuffer {
  return b.slice(0);
}

function cloneFeatures(f: FeatureData): FeatureData {
  const c = new FeatureData();
  c.x = f.x.slice();
  c.y = f.y.slice();
  c.desc = f.desc.slice();
  c.count = f.count;
  return c;
}

// the aligned (and cropped) RGB frames of a frame list, kept while only the fusion settings change
class AlignedSet {
  key: string = '';
  set: FrameSet = new FrameSet();
}

class FramesRead {
  buffers: ArrayBuffer[] = [];
  w: number = 0;
  h: number = 0;
}

class FusionSnap {
  uris: string[] = [];
  params: FusionParams = new FusionParams();
  format: ImageFormatInfo = FORMATS[1];
  quality: number = 100;
}

const R_ONLY: BorderRadiuses = { topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20 };
const R_TOP: BorderRadiuses = { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 };
const R_MID: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 };

@ComponentV2
export struct FusionTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local params: FusionParams = new FusionParams();
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  @Local preview?: image.PixelMap = undefined;
  @Local first?: image.PixelMap = undefined;
  @Local loading: boolean = false;
  @Local collapse: number = 0;
  @Local undoStack: FusionSnap[] = [];
  @Local redoStack: FusionSnap[] = [];
  @Local busy: boolean = false;
  @Local done: number = 0;
  @Local total: number = 0;
  @Local showZoom: boolean = false;
  @Local showCompare: boolean = false;
  @Local navBarHeight: number = 0;
  // imageStickyHeader: a tap on the preview shows the size slider and the lock button
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  // the slider being dragged and its live value (EnhancedSliderItem keeps no value of its own)
  @Local dragTitle: string = '';
  @Local dragValue: number = 0;
  private scroller: Scroller = new Scroller();
  private renderTimer: number = -1;
  private renderId: number = 0;
  private cancelled: boolean = false;
  private lastUris: string = '';
  private aligned: AlignedSet | undefined = undefined;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    // defaultImageFormat ?: PNG Lossless
    const def = appSettings.str('DEFAULT_IMAGE_FORMAT', '');
    const f = formatByName(def);
    if (f) {
      this.format = f;
    }
    this.onUris();
  }

  @Monitor('uris')
  onUris(): void {
    const key = this.uris.join('|');
    if (key === this.lastUris) {
      return;
    }
    this.lastUris = key;
    this.preview = undefined;
    this.calculatePreview();
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  frames(): string[] {
    return this.uris.filter((u: string, i: number) => this.uris.indexOf(u) === i).slice(0, MAX_IMAGES);
  }

  snap(): FusionSnap {
    const s = new FusionSnap();
    s.uris = this.uris.slice();
    s.params = this.params.copy();
    s.format = this.format;
    s.quality = this.quality;
    return s;
  }

  remember(): void {
    this.undoStack = this.undoStack.concat([this.snap()]).slice(-50);
    this.redoStack = [];
    markChanged(true);
  }

  restore(s: FusionSnap): void {
    this.params = s.params.copy();
    this.format = s.format;
    this.quality = s.quality;
    if (s.uris.join('|') !== this.uris.join('|')) {
      this.onUrisChanged(s.uris);
    } else {
      this.calculatePreview();
    }
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    this.redoStack = this.redoStack.concat([this.snap()]);
    const s = this.undoStack[this.undoStack.length - 1];
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.restore(s);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    this.undoStack = this.undoStack.concat([this.snap()]);
    const s = this.redoStack[this.redoStack.length - 1];
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.restore(s);
  }

  update(f: (p: FusionParams) => void): void {
    const p = this.params.copy();
    f(p);
    const n = p.normalized();
    if (n.key() === this.params.key()) {
      return;
    }
    this.remember();
    this.params = n;
    this.calculatePreview();
  }

  // read every frame at the first frame's size (normalizeSizes), as BGRA bytes
  async readFrames(maxSide: number, onRead: (i: number) => void): Promise<FramesRead> {
    const list = this.frames();
    const read = new FramesRead();
    const out: ArrayBuffer[] = read.buffers;
    let tw = 0;
    let th = 0;
    for (let i = 0; i < list.length; i++) {
      if (this.cancelled) {
        return new FramesRead();
      }
      try {
        const file = fs.openSync(list[i], fs.OpenMode.READ_ONLY);
        const src = image.createImageSource(file.fd);
        const info = await src.getImageInfo();
        let w = info.size.width;
        let h = info.size.height;
        if (i === 0) {
          const k = maxSide > 0 ? Math.min(1, maxSide / Math.max(w, h)) : 1;
          tw = Math.max(1, Math.round(w * k));
          th = Math.max(1, Math.round(h * k));
        }
        w = tw;
        h = th;
        const pm = await src.createPixelMap({
          desiredSize: { width: tw, height: th }, desiredPixelFormat: image.PixelMapFormat.BGRA_8888
        });
        await src.release();
        fs.closeSync(file);
        const s = pm.getImageInfoSync().size;
        let use = pm;
        if (s.width !== tw || s.height !== th) {
          await pm.scale(tw / s.width, th / s.height);
          use = pm;
        }
        const buf = new ArrayBuffer(tw * th * 4);
        await use.readPixelsToBuffer(buf);
        if (i === 0 && maxSide > 0) {
          this.first = use;
        } else {
          use.release();
        }
        out.push(buf);
      } catch (e) {
      }
      onRead(i + 1);
    }
    read.w = tw;
    read.h = th;
    return read;
  }

  async fuse(maxSide: number, onProgress: (done: number, total: number) => void): Promise<image.PixelMap | undefined> {
    const n = this.frames().length;
    const total = n * 2 + 1;
    const p = this.params.normalized();
    const key = `${this.frames().join('|')}#${maxSide}#${p.alignImages}#${p.cropToOverlap}`;
    let set: FrameSet;
    if (this.aligned && this.aligned.key === key) {
      set = this.aligned.set;
      onProgress(n * 2, total);
    } else {
      const read = await this.readFrames(maxSide, (i: number) => onProgress(i, total));
      if (read.buffers.length < MIN_IMAGES || this.cancelled) {
        return undefined;
      }
      const w = read.w;
      const h = read.h;
      const rgb: ArrayBuffer[] = await Promise.all(read.buffers.map((b: ArrayBuffer) =>
      runTask(new taskpool.Task(rgbTask, b, w, h)) as Promise<ArrayBuffer>));
      set = new FrameSet();
      set.frames = rgb;
      set.w = w;
      set.h = h;
      if (p.alignImages) {
        const ref = await runTask(new taskpool.Task(featuresTask, cp(rgb[0]), w, h)) as FeatureData;
        onProgress(n + 1, total);
        let doneAligned = 1;
        const aligned: AlignedFrame[] = await Promise.all(rgb.slice(1).map((b: ArrayBuffer) =>
        (runTask(new taskpool.Task(alignTask, b, w, h, cloneFeatures(ref))) as Promise<AlignedFrame>).then(
          (a: AlignedFrame) => {
            doneAligned++;
            onProgress(n + doneAligned, total);
            return a;
          })));
        if (this.cancelled) {
          return undefined;
        }
        const frames: ArrayBuffer[] = [rgb[0]].concat(aligned.map((a: AlignedFrame) => a.rgb));
        if (p.cropToOverlap) {
          set = await runTask(new taskpool.Task(cropTask, frames,
            aligned.map((a: AlignedFrame) => a.mask), w, h)) as FrameSet;
        } else {
          set.frames = frames;
        }
      }
      const cache = new AlignedSet();
      cache.key = key;
      cache.set = set;
      this.aligned = cache;
    }
    if (this.cancelled) {
      return undefined;
    }
    const w = set.w;
    const h = set.h;
    let bgra: ArrayBuffer;
    if (p.mode === MODE_EXPOSURE) {
      const weights: ArrayBuffer[] = await Promise.all(set.frames.map((b: ArrayBuffer) =>
      runTask(new taskpool.Task(weightTask, cp(b), w, h, p)) as Promise<ArrayBuffer>));
      const sum = new Float32Array(w * h);
      const ws = weights.map((b: ArrayBuffer) => new Float32Array(b));
      ws.forEach((a: Float32Array) => {
        for (let i = 0; i < a.length; i++) {
          sum[i] += a[i];
        }
      });
      ws.forEach((a: Float32Array) => {
        for (let i = 0; i < a.length; i++) {
          a[i] /= sum[i];
        }
      });
      const levels = mertensLevels(w, h);
      const pyrs: ArrayBuffer[] = await Promise.all(set.frames.map((b: ArrayBuffer, i: number) =>
      runTask(new taskpool.Task(pyramidTask, cp(b), w, h, ws[i].buffer, levels)) as Promise<ArrayBuffer>));
      const acc = new Float32Array(pyrs[0].byteLength / 4);
      pyrs.forEach((b: ArrayBuffer) => {
        const a = new Float32Array(b);
        for (let i = 0; i < a.length; i++) {
          acc[i] += a[i];
        }
      });
      bgra = await runTask(new taskpool.Task(collapseTask, acc.buffer, w, h, levels)) as ArrayBuffer;
    } else {
      bgra = await runTask(new taskpool.Task(otherTask, set.frames.map((b: ArrayBuffer) => cp(b)), w, h,
        p)) as ArrayBuffer;
    }
    if (this.cancelled) {
      return undefined;
    }
    onProgress(total, total);
    return await image.createPixelMap(bgra, {
      size: { width: w, height: h },
      pixelFormat: image.PixelMapFormat.BGRA_8888,
      alphaType: image.AlphaType.OPAQUE,
      editable: true
    });
  }

  calculatePreview(): void {
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    if (this.frames().length < MIN_IMAGES) {
      this.renderId++;
      this.preview = undefined;
      this.loading = false;
      return;
    }
    this.loading = true;
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      try {
        this.cancelled = false;
        const pm = await this.fuse(PREVIEW_SIZE, () => {
        });
        if (id !== this.renderId) {
          pm?.release();
          return;
        }
        if (pm) {
          this.preview = pm;
          autoContentColors(pm);
        }
      } catch (e) {
      }
      if (id === this.renderId) {
        this.loading = false;
      }
    }, 350);
  }

  async result(): Promise<image.PixelMap | undefined> {
    this.cancelled = false;
    this.busy = true;
    this.done = 0;
    this.total = this.frames().length * 2 + 1;
    try {
      return await this.fuse(0, (d: number, t: number) => {
        this.done = d;
        this.total = t;
      });
    } finally {
      if (this.cancelled) {
        this.busy = false;
      }
    }
  }

  outName(pm: image.PixelMap): string {
    const s = pm.getImageInfoSync().size;
    return constructImageFilename(SaveTarget.of(this.frames()[0] ?? '', s.width, s.height, this.format.ext));
  }

  async save(): Promise<void> {
    try {
      const pm = await this.result();
      if (this.cancelled) {
        return;
      }
      this.busy = false;
      if (!pm) {
        toasts.showToast({ message: tr('smth_went_wrong', 'Unable to fuse images') });
        return;
      }
      const data = await encodeFormat(pm, this.format, this.quality);
      const u = await saveWithPicker(this.ctx(), this.outName(pm), data);
      pm.release();
      if (u.length > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.busy = false;
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async cache(): Promise<string[]> {
    try {
      const pm = await this.result();
      this.busy = false;
      if (!pm || this.cancelled) {
        return [];
      }
      const data = await encodeFormat(pm, this.format, this.quality);
      const uri = writeCache(this.ctx(), this.outName(pm), data);
      pm.release();
      return [uri];
    } catch (e) {
      this.busy = false;
      return [];
    }
  }

  async share(): Promise<void> {
    const uris = await this.cache();
    if (uris.length > 0) {
      await shareUris(this.ctx(), uris, this.format.mime);
    }
  }

  async copy(): Promise<void> {
    try {
      const pm = await this.result();
      this.busy = false;
      if (pm && !this.cancelled) {
        await copyImageToClipboard(pm);
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
      this.busy = false;
    }
  }

  async addImages(): Promise<void> {
    if (this.frames().length >= MAX_IMAGES) {
      showToast(tr('fusion_image_limit', MAX_IMAGES));
      return;
    }
    const res = await pickImages(MAX_IMAGES);
    if (res.length > 0) {
      const list = this.uris.concat(res);
      const next = list.filter((u: string, i: number) => list.indexOf(u) === i).slice(0, MAX_IMAGES);
      if (next.join('|') !== this.uris.join('|')) {
        this.remember();
        this.onUrisChanged(next);
      }
    }
  }

  @Builder
  TopIcon(icon: string, label: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  Slider(title: string, icon: string, value: () => number, min: number, max: number, steps: number, decimals: number,
    radius: BorderRadiuses, set: (p: FusionParams, v: number) => void) {
    EnhancedSliderItem({
      value: this.dragTitle === title ? this.dragValue : value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      steps: steps,
      decimals: decimals,
      containerColor: this.colors.surfaceContainerLow,
      radius: radius,
      onValue: (v: number) => {
        this.dragTitle = title;
        this.dragValue = v;
      },
      onFinished: (v: number) => {
        this.dragTitle = '';
        this.update((p: FusionParams) => set(p, v));
      }
    })
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, isOn: () => boolean, radius: BorderRadiuses,
    toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: isOn(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .onClick(toggle)
  }

  @Builder
  ModeControls() {
    if (this.params.mode === MODE_EXPOSURE) {
      this.Slider(tr('contrast_weight'), 'Rounded.Contrast', () => this.params.contrastWeight, 0, 2, 0, 1, R_TOP,
        (p: FusionParams, v: number) => {
          p.contrastWeight = Math.round(v * 10) / 10;
        })
      this.Slider(tr('saturation_weight'), 'Rounded.Opacity', () => this.params.saturationWeight, 0, 2, 0, 1, R_MID,
        (p: FusionParams, v: number) => {
          p.saturationWeight = Math.round(v * 10) / 10;
        })
      this.Slider(tr('exposure_weight'), 'Rounded.FilterHdr', () => this.params.exposureWeight, 0, 2, 0, 1,
        R_BOTTOM, (p: FusionParams, v: number) => {
          p.exposureWeight = Math.round(v * 10) / 10;
        })
    } else if (this.params.mode === MODE_FOCUS) {
      this.Slider(tr('focus_radius'), 'Rounded.CenterFocusStrong', () => this.params.focusRadius, 1, 21, 9, 0, R_TOP,
        (p: FusionParams, v: number) => {
          p.focusRadius = Math.floor(Math.round(v) / 2) * 2 + 1;
        })
      this.Slider(tr('focus_strength'), 'Rounded.Contrast', () => this.params.focusStrength, 1, 6, 9, 1, R_BOTTOM,
        (p: FusionParams, v: number) => {
          p.focusStrength = Math.round(v * 2) / 2;
        })
    } else if (this.params.mode === MODE_LIGHT_TRAILS) {
      this.Slider(tr('light_threshold'), 'Outlined.LightMode', () => this.params.lightTrailThreshold, 0, 0.5, 9, 2,
        R_TOP, (p: FusionParams, v: number) => {
          p.lightTrailThreshold = Math.round(v * 20) / 20;
        })
      this.Slider(tr('strength'), 'Outlined.Exercise', () => this.params.trailStrength, 0, 1, 9, 1, R_BOTTOM,
        (p: FusionParams, v: number) => {
          p.trailStrength = Math.round(v * 10) / 10;
        })
    } else if (this.params.mode === MODE_MOTION_TRAILS) {
      this.Slider(tr('trail_persistence'), 'Rounded.MotionPhotosAuto', () => this.params.trailPersistence, 0.1, 1, 8,
        1, R_TOP, (p: FusionParams, v: number) => {
          p.trailPersistence = Math.round(v * 10) / 10;
        })
      this.Slider(tr('strength'), 'Outlined.Exercise', () => this.params.trailStrength, 0, 1, 9, 1, R_BOTTOM,
        (p: FusionParams, v: number) => {
          p.trailStrength = Math.round(v * 10) / 10;
        })
    }
  }

  // FusionParamsSelector
  @Builder
  ParamsSelector() {
    Column({ space: 4 }) {
      ButtonGroup({
        title: tr('fusion_mode'),
        entries: MODE_KEYS.map((k: string) => tr(k)),
        selected: this.params.mode,
        onSelect: (i: number) => this.update((p: FusionParams) => {
          p.mode = i;
        })
      })
        .padding({ left: 3, right: 3 })
      // InfoContainer (secondaryContainer 50 %): info icon + text
      Row() {
        AppIcon({ name: 'Outlined.Info', color: hexAlpha(this.colors.onSecondaryContainer, 0.85), iconSize: 24 })
        Text(tr(`${MODE_KEYS[this.params.mode]}_sub`))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(hexAlpha(this.colors.onSecondaryContainer, 0.85))
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .margin({ left: 12 })
      }
      .width('100%')
      .padding(12)
      .borderRadius(16)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.5))
      .margin({ left: 8, right: 8, bottom: 8, top: 4 })
      .constraintSize({ maxWidth: '96%' })
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    if (this.params.mode !== 2 && this.params.mode !== 3) {
      Column({ space: 4 }) {
        this.ModeControls()
      }
      .width('100%')
      .margin({ top: 8 })
    }

    Column({ space: 4 }) {
      this.SwitchRow('Rounded.AutoMode', tr('automatic_alignment'), tr('automatic_alignment_sub'),
        () => this.params.alignImages, this.params.alignImages ? R_TOP : R_ONLY, () => this.update(
          (p: FusionParams) => {
            p.alignImages = !p.alignImages;
          }))
      if (this.params.alignImages) {
        this.SwitchRow('Rounded.CropSmall', tr('crop_to_overlap'), tr('crop_to_overlap_sub'),
          () => this.params.cropToOverlap, R_BOTTOM, () => this.update((p: FusionParams) => {
            p.cropToOverlap = !p.cropToOverlap;
          }))
      }
    }
    .width('100%')
    .margin({ top: 8 })
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      ImageReorderCarousel({
        uris: this.uris,
        title: tr('source_frames'),
        minimum: MIN_IMAGES,
        onReorder: (list: string[]) => {
          if (list.join('|') !== this.uris.join('|')) {
            this.remember();
            this.onUrisChanged(list);
          }
        },
        onAdd: () => {
          this.addImages();
        },
        onRemoveAt: (i: number) => {
          this.remember();
          this.onUrisChanged(this.uris.filter((_u: string, k: number) => k !== i));
        }
      })
      Column() {
        this.ParamsSelector()
      }
      .width('100%')
      if (this.format.canChangeQuality) {
        QualitySelector({
          value: this.quality,
          onValueChange: (v: number) => {
            if (v !== this.quality) {
              this.remember();
              this.quality = v;
            }
          }
        })
      }
      FormatSelector({
        forceEnabled: true,
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.format) {
            this.remember();
            this.format = f;
          }
        }
      })
    }
    .width('100%')
  }

  // ImageContainer (imageInside): the fused preview, a loading indicator while it is computed
  @Builder
  Preview() {
    Stack() {
      if (this.preview) {
        Image(this.preview).width('100%').height('100%').objectFit(ImageFit.Contain).borderRadius(12)
      }
      if (!previewsEnabled() && !this.loading) {
        BadImageWidget()
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(this.preview ? Math.max(0.01, this.preview.getImageInfoSync().size.width /
    Math.max(1, this.preview.getImageInfoSync().size.height)) : 1.4)
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.loading ? tr('loading') : tr('multi_frame_fusion'),
          collapse: this.collapse,
          emoji: this.uris.length === 0 ? 'show' : ''
        }) {
          if (this.preview) {
            this.TopIcon('Outlined.Compare', tr('compare'), () => true, () => {
              this.showCompare = true;
            })
            this.TopIcon('Outlined.ZoomIn', tr('zoom'), () => true, () => {
              this.showZoom = true;
            })
          }
        }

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

        Row() {
          ShareActions({
            canShare: this.preview !== undefined,
            onShare: () => {
              this.share();
            },
            onCopy: () => {
              this.copy();
            },
            prepareEdit: () => this.cache()
          })
          Row() {
            this.TopIcon('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
            this.TopIcon('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
          }
          .padding(2)
          .margin({ left: 4 })
          .borderRadius(28)
          .backgroundColor(this.colors.surface)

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
          .accessibilityText(tr('pick_images'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
            TapGesture().onAction(() => this.onPickMore())))

          Row() {
            AppIcon({
              name: 'Rounded.Save',
              color: this.preview ? this.colors.onPrimaryContainer : hexAlpha(this.colors.onSurface, 0.38)
            })
          }
          .width(56)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(this.preview ? this.colors.primaryContainer : hexAlpha(this.colors.onSurface, 0.12))
          .shadow(this.preview ? fabShadow() : { radius: 0 })
          .enabled(this.preview !== undefined)
          .accessibilityText(tr('save'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              openOneTimeSave(() => this.save(), false);
            }),
            TapGesture().onAction(() => {
              this.save();
            })))
        }
        .width('100%')
        .height(80 + this.navBarHeight)
        .padding({ left: 8, right: 16, bottom: this.navBarHeight })
        .backgroundColor(this.colors.surfaceContainer)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showZoom) {
        ZoomView({
          pixelMap: this.preview, onClose: () => {
            this.showZoom = false;
          }
        })
      }
      if (this.showCompare) {
        CompareSheet({
          before: this.first,
          after: this.preview,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }
      if (this.busy) {
        SavingOverlay({
          done: this.done,
          total: this.total,
          onCancel: () => {
            this.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
