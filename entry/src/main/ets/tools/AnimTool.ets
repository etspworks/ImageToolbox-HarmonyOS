import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import {
  encode, encodeFormat, FORMATS, humanSize, ImageFormatInfo, loadImage, SaveProgress, saveManyWithProgress, saveWithPicker,
  shareUris, writeCache, fileNameOf
} from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { toasts } from '../common/Toast';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { AppNav } from '../common/Nav';
import { AlertOverlay } from '../components/AlertOverlay';
import { constructImageFilename, formatDate, SaveTarget } from '../common/Filename';
import { LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { IconBox } from '../components/IconBox';
import { NumField } from '../components/NumField';
import { ShareActions } from '../components/ShareActions';
import { FormatSelector } from '../components/FormatSelector';
import { SavingOverlay } from '../components/SavingOverlay';
import { ImageReorderCarousel } from '../components/ImageReorderCarousel';
import { ImagePager, PreviewItem, UrisPreview } from '../components/UrisPreview';
import { containerBorder, fabShadow } from '../common/Container';
import { byIndex } from '../components/Shapes';
import { encodeGifAnimation } from '../common/GifTask';
import { WallpapersExportTool } from './WallpapersExportTool';
import {
  AnimData, AnimFrame, crossfadeFrame, decodeAnimation, DEFAULT_FRAME_DELAY, encodeAnimatedWebp, encodeApng,
  fitCrop, fitTopLeft, isApngData, isGifData, isWebpData, placeOnCanvas, readFileBytes, transformForMerge
} from '../common/Animation';

// operations of the GIF / APNG / WEBP tools (Screen.<X>Tools.Type)
const OP_CREATE = 0;
const OP_EXTRACT = 1;
const OP_CONVERT = 2;
const OP_MERGE = 3;
// JXL Tools operations: JPEG XL can be neither decoded nor encoded on HarmonyOS
const OP_JXL = 4;
const JXL_CODEC_UNSUPPORTED = 'JPEG XL decoding and encoding are not available on HarmonyOS';

// a port-only text from resources/base/element/string.json (tr() reads only the upstream strings.xml)
function portText(name: string): string {
  try {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ? ctx.resourceManager.getStringByNameSync(name) : name;
  } catch (e) {
    return name;
  }
}

// first tool arg "anim:<operation index>": open that operation with the other args (ScreenList's typed screens)
export const ANIM_OP_PREFIX = 'anim:';

export class AnimOp {
  title: string;
  sub: string;
  icon: string;
  op: number;
  target: string;

  constructor(title: string, sub: string, icon: string, op: number, target: string) {
    this.title = title;
    this.sub = sub;
    this.icon = icon;
    this.op = op;
    this.target = target;
  }

  // writing JPEG XL needs the source's jxl-coder library: HarmonyOS has no JPEG XL encoder, so the "to JXL"
  // conversions are listed greyed out instead of failing at Save
  available(): boolean {
    return this.target !== 'jxl' && this.op !== OP_JXL;
  }
}

const ICON: Record<string, string> = {
  'gif': 'Rounded.Gif', 'apng': 'Rounded.Apng', 'webp': 'Rounded.Webp', 'jxl': 'Filled.Jxl'
};

// Type.entries order of each tool
export function opsFor(kind: string): AnimOp[] {
  if (kind === 'gif') {
    return [
      new AnimOp('gif_type_to_gif', 'gif_type_to_gif_sub', ICON['gif'], OP_CREATE, 'gif'),
      new AnimOp('gif_type_to_image', 'gif_type_to_image_sub', 'Outlined.ArtTrack', OP_EXTRACT, ''),
      new AnimOp('gif_type_to_apng', 'gif_type_to_apng_sub', ICON['apng'], OP_CONVERT, 'apng'),
      new AnimOp('gif_type_to_jxl', 'gif_type_to_jxl_sub', ICON['jxl'], OP_CONVERT, 'jxl'),
      new AnimOp('gif_type_to_webp', 'gif_type_to_webp_sub', ICON['webp'], OP_CONVERT, 'webp'),
      new AnimOp('gif_type_merge', 'gif_type_merge_sub', 'Rounded.CompareArrows', OP_MERGE, 'gif'),
    ];
  }
  if (kind === 'jxl') {
    // Screen.JxlTools.Type.entries: every one needs the jxl-coder library (no JPEG XL codec on HarmonyOS)
    return [
      new AnimOp('jpeg_type_to_jxl', 'jpeg_type_to_jxl_sub', ICON['jxl'], OP_JXL, 'jxl'),
      new AnimOp('jxl_type_to_jpeg', 'jxl_type_to_jpeg_sub', 'Outlined.Jpg', OP_JXL, 'jpg'),
      new AnimOp('jxl_type_to_images', 'jxl_type_to_images_sub', 'Outlined.ArtTrack', OP_JXL, ''),
      new AnimOp('jxl_type_to_jxl', 'jxl_type_to_jxl_sub', 'Rounded.Animation', OP_JXL, 'jxl'),
      new AnimOp('jxl_type_to_gif', 'jxl_type_to_gif_sub', ICON['gif'], OP_JXL, 'gif'),
      new AnimOp('jxl_type_to_apng', 'jxl_type_to_apng_sub', ICON['apng'], OP_JXL, 'apng'),
      new AnimOp('jxl_type_to_webp', 'jxl_type_to_webp_sub', ICON['webp'], OP_JXL, 'webp'),
      new AnimOp('jxl_type_merge', 'jxl_type_merge_sub', 'Rounded.CompareArrows', OP_JXL, 'jxl'),
    ];
  }
  if (kind === 'webp') {
    return [
      new AnimOp('webp_type_to_webp', 'webp_type_to_webp_sub', ICON['webp'], OP_CREATE, 'webp'),
      new AnimOp('webp_type_to_image', 'webp_type_to_image_sub', 'Outlined.ArtTrack', OP_EXTRACT, ''),
      new AnimOp('webp_type_to_gif', 'webp_type_to_gif_sub', ICON['gif'], OP_CONVERT, 'gif'),
      new AnimOp('webp_type_to_apng', 'webp_type_to_apng_sub', ICON['apng'], OP_CONVERT, 'apng'),
      new AnimOp('webp_type_to_jxl', 'webp_type_to_jxl_sub', ICON['jxl'], OP_CONVERT, 'jxl'),
      new AnimOp('webp_type_merge', 'webp_type_merge_sub', 'Rounded.CompareArrows', OP_MERGE, 'webp'),
    ];
  }
  return [
    new AnimOp('apng_type_to_apng', 'apng_type_to_apng_sub', ICON['apng'], OP_CREATE, 'apng'),
    new AnimOp('apng_type_to_image', 'apng_type_to_image_sub', 'Outlined.ArtTrack', OP_EXTRACT, ''),
    new AnimOp('apng_type_to_gif', 'apng_type_to_gif_sub', ICON['gif'], OP_CONVERT, 'gif'),
    new AnimOp('apng_type_to_webp', 'apng_type_to_webp_sub', ICON['webp'], OP_CONVERT, 'webp'),
    new AnimOp('apng_type_to_jxl', 'apng_type_to_jxl_sub', ICON['jxl'], OP_CONVERT, 'jxl'),
    new AnimOp('apng_type_merge', 'apng_type_merge_sub', 'Rounded.CompareArrows', OP_MERGE, 'apng'),
  ];
}

// the source writes JXL with its jxl-coder library; HarmonyOS has no JPEG XL encoder
const JXL_UNSUPPORTED = 'JPEG XL encoding is not available on HarmonyOS';
const EXT: Record<string, string> = { 'gif': 'gif', 'apng': 'png', 'webp': 'webp', 'jxl': 'jxl' };
const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];

class MergeItem {
  reverse: boolean = false;
  boomerang: boolean = false;
}

// GIF / APNG / WEBP Tools (feature/gif-tools, apng-tools, webp-tools): the start list of operations, then
// images -> animation (reorder carousel + params), animation -> frames (selectable grid + format / quality),
// animation -> other animation format (preview list + quality) and merge clips (AnimationMergeControls).
@ComponentV2
export struct AnimTool {
  @Param kind: string = 'apng';
  @Param initialUris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local opIndex: number = -1;
  @Local uris: string[] = [];
  @Local frames: image.PixelMap[] = [];
  @Local selected: number[] = [];
  // the frames are cached in the format chosen when they were extracted (extractFramesFromX): its size labels
  @Local frameSizes: number[] = [];
  @Local extractExt: string = 'png';
  @Local loading: boolean = false;
  // ImageToX params
  @Local sizeW: number = -1;
  @Local sizeH: number = -1;
  @Local repeat: number = 1;
  @Local delay: number = 1000;
  @Local effort: number = 5;
  @Local quality: number = 50;
  @Local fps: number = 12;
  @Local dontStack: boolean = false;
  @Local crossfade: number = 0;
  // XToImage
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local frameQuality: number = 100;
  // XToY
  @Local convQuality: number = 50;
  // merge
  @Local mergeItems: Map<string, MergeItem> = new Map<string, MergeItem>();
  @Local mergeExpanded: string[] = [];
  @Local transitionDelay: number = 0;
  @Local mergeRepeat: number = 0;
  @Local mergeQuality: number = 50;
  @Local normalize: boolean = true;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local pagerAt: number = -1;
  @Local navBarHeight: number = 0;
  @Local changed: boolean = false;
  @Local showExit: boolean = false;
  private progress: SaveProgress = new SaveProgress();
  private live: number = NaN;
  private loadId: number = 0;
  private shown: boolean = true;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = true;
  };

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  // haveChanges + ExitWithoutSavingDialog (onExit = clearAll): only while this page is the visible one
  setChanged(v: boolean): void {
    this.changed = v;
    this.syncBack();
  }

  syncBack(): void {
    const want = this.changed && this.shown;
    if (want && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!want && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  clearAll(): void {
    this.resetParams();
    this.opIndex = -1;
    this.uris = [];
    this.showExit = false;
  }

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.format = this.kind === 'gif' ? FORMATS[0] : FORMATS[1];
    if (this.initialUris.length > 1 && this.initialUris[0].startsWith(ANIM_OP_PREFIX)) {
      // Screen.GifTools(Type.GifToImage(uri) / GifToApng(uris) ...): open that operation with the given files
      this.openOpWith(parseInt(this.initialUris[0].substring(ANIM_OP_PREFIX.length), 10), this.initialUris.slice(1));
    } else if (this.initialUris.length > 0) {
      this.setCreate(this.initialUris);
    }
  }

  openOpWith(i: number, list: string[]): void {
    const o = this.ops()[i];
    if (!o || !o.available()) {
      return;
    }
    this.resetParams();
    this.opIndex = i;
    this.uris = o.op === OP_EXTRACT ? list.slice(0, 1) : list;
    if (o.op === OP_EXTRACT) {
      this.extract(list[0]);
    } else if (o.op === OP_MERGE) {
      const m = new Map<string, MergeItem>();
      list.forEach((u: string) => m.set(u, new MergeItem()));
      this.mergeItems = m;
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  ops(): AnimOp[] {
    return opsFor(this.kind);
  }

  op(): AnimOp | undefined {
    return this.opIndex >= 0 ? this.ops()[this.opIndex] : undefined;
  }

  title(): string {
    if (this.loading) {
      return tr('loading');
    }
    const o = this.op();
    return o ? tr(o.title) : tr(`${this.kind}_tools`);
  }

  kindExt(): string {
    return EXT[this.kind];
  }

  isOwnFormat(b: Uint8Array): boolean {
    if (this.kind === 'apng') {
      return isApngData(b);
    }
    if (this.kind === 'gif') {
      return isGifData(b);
    }
    return isWebpData(b);
  }

  noFileToast(): void {
    toasts.showToast({ message: tr(`select_${this.kind}_image_to_start`) });
  }

  // clearAll + default params of the tool
  resetParams(): void {
    this.frames = [];
    this.selected = [];
    this.sizeW = -1;
    this.sizeH = -1;
    if (this.kind === 'gif') {
      this.repeat = 0;
      this.quality = 50;
      this.fps = 12;
      this.dontStack = false;
      this.crossfade = 0;
    } else if (this.kind === 'webp') {
      this.repeat = 1;
      this.delay = 1000;
      this.quality = 100;
    } else {
      this.repeat = 1;
      this.delay = 1000;
      this.effort = 5;
    }
    this.mergeItems = new Map<string, MergeItem>();
    this.mergeExpanded = [];
    this.transitionDelay = 0;
    this.mergeRepeat = 0;
    this.mergeQuality = 50;
    this.normalize = true;
    this.convQuality = this.kind === 'webp' || this.kind === 'apng' ? 50 : 50;
    this.setChanged(false);
  }

  setCreate(list: string[]): void {
    this.resetParams();
    this.opIndex = 0;
    this.uris = list;
  }

  // rememberFilePicker(mimeType) for the tool's own animation format
  async pickAnimations(max: number): Promise<string[]> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = max;
      opts.fileSuffixFilters = this.kind === 'apng' ? ['PNG|.png,.apng'] :
        (this.kind === 'gif' ? ['GIF|.gif'] : ['WEBP|.webp']);
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      return res.filter((u: string) => {
        try {
          return this.isOwnFormat(readFileBytes(u));
        } catch (e) {
          return false;
        }
      });
    } catch (e) {
      return [];
    }
  }

  async startOp(i: number): Promise<void> {
    const o = this.ops()[i];
    if (!o.available()) {
      return;
    }
    if (o.op === OP_CREATE) {
      const res = await pickImages(50);
      if (res.length > 0) {
        this.setCreate(res);
      }
      return;
    }
    const list = await this.pickAnimations(o.op === OP_EXTRACT ? 1 : 50);
    if (list.length === 0) {
      if (o.op !== OP_MERGE) {
        this.noFileToast();
      }
      return;
    }
    this.resetParams();
    this.opIndex = i;
    this.uris = list;
    if (o.op === OP_EXTRACT) {
      this.extract(list[0]);
    } else if (o.op === OP_MERGE) {
      const m = new Map<string, MergeItem>();
      list.forEach((u: string) => m.set(u, new MergeItem()));
      this.mergeItems = m;
    }
  }

  async extract(uri: string): Promise<void> {
    const id = ++this.loadId;
    this.loading = true;
    try {
      const data = await decodeAnimation(uri);
      if (id !== this.loadId) {
        return;
      }
      this.frames = data.frames.map((f: AnimFrame) => f.pm);
      this.selected = this.frames.map((_p: image.PixelMap, i: number) => i);
      // updateApngFrames(ImageFrames.All) registers changes
      this.setChanged(true);
      this.extractExt = this.format.ext;
      this.frameSizes = [];
      this.loading = false;
      const sizes: number[] = [];
      for (const pm of this.frames) {
        if (id !== this.loadId) {
          return;
        }
        const enc = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.frameQuality : 100);
        sizes.push(enc.byteLength);
        this.frameSizes = sizes.slice();
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.loading = false;
  }

  // ---------- encoding ----------

  async loadPm(uri: string): Promise<image.PixelMap> {
    return (await loadImage(uri)).pixelMap!;
  }

  // create<X>FromImageUris
  async createAnimation(onStep: () => void): Promise<ArrayBuffer> {
    const first = await this.loadPm(this.uris[0]);
    const s = first.getImageInfoSync().size;
    const w = this.sizeW > 0 ? this.sizeW : s.width;
    const h = this.sizeH > 0 ? this.sizeH : s.height;
    if (w <= 0 || h <= 0) {
      throw new Error('Width and height must be > 0');
    }
    const frames: image.PixelMap[] = [];
    const delays: number[] = [];
    if (this.kind === 'gif') {
      const frameDelay = Math.round(1000 / Math.max(1, this.fps));
      let prev: image.PixelMap | undefined = undefined;
      for (let i = 0; i < this.uris.length; i++) {
        const pm = await fitTopLeft(i === 0 ? first : await this.loadPm(this.uris[i]), w, h);
        if (prev && this.crossfade > 1) {
          const alphas = new Set<number>([0, 255]);
          const step = Math.max(1, Math.floor(255 / this.crossfade));
          for (let a = 0; a <= 255; a += step) {
            alphas.add(a);
          }
          const sorted = Array.from(alphas).sort((a: number, b: number) => b - a);
          for (const a of sorted) {
            frames.push(await crossfadeFrame(prev, pm, a));
            delays.push(frameDelay);
          }
        }
        frames.push(pm);
        delays.push(frameDelay);
        prev = pm;
        onStep();
      }
      return encodeGifAnimation(frames, delays, this.repeat, this.dontStack ? 2 : 0);
    }
    for (let i = 0; i < this.uris.length; i++) {
      frames.push(await fitCrop(i === 0 ? first : await this.loadPm(this.uris[i]), w, h));
      delays.push(this.delay);
      onStep();
    }
    if (this.kind === 'webp') {
      return encodeAnimatedWebp(frames, delays, this.repeat, this.quality);
    }
    return encodeApng(frames, delays, this.repeat);
  }

  async encodeTo(target: string, data: AnimData, frames: AnimFrame[], loop: number, quality: number):
    Promise<ArrayBuffer> {
    const pms = frames.map((f: AnimFrame) => f.pm);
    const delays = frames.map((f: AnimFrame) => f.delay);
    if (target === 'gif') {
      return encodeGifAnimation(pms, delays, loop, 2);
    }
    if (target === 'webp') {
      return encodeAnimatedWebp(pms, delays, loop, quality);
    }
    if (target === 'apng') {
      return encodeApng(pms, delays, loop);
    }
    // JXL: the source uses its jxl-coder; HarmonyOS has no JPEG XL encoder
    throw new Error(JXL_UNSUPPORTED);
  }

  async convertOne(uri: string): Promise<ArrayBuffer> {
    const data = await decodeAnimation(uri);
    if (data.frames.length === 0) {
      throw new Error('no frames');
    }
    return this.encodeTo(this.op()!.target, data, data.frames, data.loop, this.convQuality);
  }

  async mergeAll(onStep: () => void): Promise<ArrayBuffer> {
    const clips: AnimData[] = [];
    for (const u of this.uris) {
      clips.push(await decodeAnimation(u));
    }
    const w = Math.max(...clips.map((c: AnimData) => c.width));
    const h = Math.max(...clips.map((c: AnimData) => c.height));
    const all: AnimFrame[] = [];
    for (let ci = 0; ci < clips.length; ci++) {
      const item = this.mergeItems.get(this.uris[ci]) ?? new MergeItem();
      const t = transformForMerge(clips[ci].frames, item.reverse, item.boomerang);
      for (let fi = 0; fi < t.length; fi++) {
        const placed = await placeOnCanvas(t[fi].pm, w, h, this.normalize);
        const extra = fi === t.length - 1 && ci < clips.length - 1 ? Math.max(0, this.transitionDelay) : 0;
        all.push(new AnimFrame(placed, t[fi].delay + extra));
      }
      onStep();
    }
    const merged = new AnimData();
    merged.width = w;
    merged.height = h;
    merged.frames = all;
    return this.encodeTo(this.kind, merged, all, this.mergeRepeat, this.mergeQuality);
  }

  stamp(): string {
    return formatDate('yyyy-MM-dd_HH-mm-ss');
  }

  convertedName(uri: string, target: string, seq: number): string {
    return constructImageFilename(SaveTarget.of(uri, 0, 0, EXT[target], seq));
  }

  canSave(): boolean {
    const o = this.op();
    if (!o || this.loading) {
      return false;
    }
    if (o.op === OP_EXTRACT) {
      return this.selected.length > 0;
    }
    if (o.op === OP_MERGE) {
      return this.uris.length >= 2;
    }
    return this.uris.length > 0;
  }

  startProgress(total: number): void {
    this.progress = new SaveProgress();
    this.saveDone = 0;
    this.saveTotal = total;
    this.busy = true;
  }

  step(): () => void {
    return () => {
      if (this.progress.cancelled) {
        throw new Error('cancelled');
      }
      this.saveDone = Math.min(this.saveTotal, this.saveDone + 1);
    };
  }

  fail(e: Object): void {
    if (!this.progress.cancelled) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? `${e}`) });
    }
  }

  async save(): Promise<void> {
    const o = this.op();
    if (!o || !this.canSave()) {
      return;
    }
    try {
      if (o.op === OP_CREATE || o.op === OP_MERGE) {
        this.startProgress(this.uris.length);
        const data = o.op === OP_CREATE ? await this.createAnimation(this.step()) : await this.mergeAll(this.step());
        this.busy = false;
        if (this.progress.cancelled) {
          return;
        }
        const name = o.op === OP_CREATE ? `${this.kind.toUpperCase()}_${this.stamp()}.${this.kindExt()}` :
          `Merged_${this.kind.toUpperCase()}_${this.stamp()}.${this.kindExt()}`;
        const u = await saveWithPicker(this.ctx(), name, data);
        if (u.length > 0) {
          this.setChanged(false);
          toasts.showToast({ message: tr('saved_to_custom') });
        }
      } else if (o.op === OP_EXTRACT) {
        const idx = this.selected.slice().sort((a: number, b: number) => a - b);
        const names = idx.map((i: number, k: number) => {
          const s = this.frames[i].getImageInfoSync().size;
          return constructImageFilename(SaveTarget.of(this.uris[0], s.width, s.height, this.format.ext, k + 1));
        });
        this.progress = new SaveProgress();
        this.progress.onProgress = (done: number, total: number) => {
          this.busy = true;
          this.saveDone = done;
          this.saveTotal = total;
        };
        const n = await saveManyWithProgress(this.ctx(), names, (k: number) =>
        encodeFormat(this.frames[idx[k]], this.format, this.format.canChangeQuality ? this.frameQuality : 100),
          this.progress);
        if (n > 0) {
          this.setChanged(false);
          toasts.showToast({ message: tr('saved_to_custom') });
        }
      } else {
        if (o.target === 'jxl') {
          throw new Error(JXL_UNSUPPORTED);
        }
        const names = this.uris.map((u: string, i: number) => this.convertedName(u, o.target, i + 1));
        this.progress = new SaveProgress();
        this.progress.onProgress = (done: number, total: number) => {
          this.busy = true;
          this.saveDone = done;
          this.saveTotal = total;
        };
        // FileSaveTarget(originalUri = uri): save next to / delete the converted originals
        const n = await saveManyWithProgress(this.ctx(), names, (k: number) => this.convertOne(this.uris[k]),
          this.progress, this.uris.slice());
        if (n > 0) {
          this.setChanged(false);
          toasts.showToast({ message: tr('saved_to_custom') });
        }
      }
    } catch (e) {
      this.fail(e as Object);
    }
    this.busy = false;
  }

  // cacheImages / performSharing
  async cacheOutputs(): Promise<string[]> {
    const o = this.op()!;
    const res: string[] = [];
    if (o.op === OP_EXTRACT) {
      const idx = this.selected.slice().sort((a: number, b: number) => a - b);
      this.startProgress(idx.length);
      for (let k = 0; k < idx.length; k++) {
        const pm = this.frames[idx[k]];
        const s = pm.getImageInfoSync().size;
        const data = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.frameQuality : 100);
        res.push(writeCache(this.ctx(), constructImageFilename(SaveTarget.of(this.uris[0], s.width, s.height,
          this.format.ext, k + 1)), data));
        this.step()();
      }
    } else if (o.op === OP_CONVERT) {
      if (o.target === 'jxl') {
        throw new Error(JXL_UNSUPPORTED);
      }
      this.startProgress(this.uris.length);
      for (let i = 0; i < this.uris.length; i++) {
        const data = await this.convertOne(this.uris[i]);
        res.push(writeCache(this.ctx(), this.convertedName(this.uris[i], o.target, i + 1), data));
        this.step()();
      }
    } else {
      this.startProgress(this.uris.length);
      const data = o.op === OP_CREATE ? await this.createAnimation(this.step()) : await this.mergeAll(this.step());
      const name = o.op === OP_CREATE ? `temp_${this.kind}.${this.kindExt()}` :
        `Merged_${this.kind.toUpperCase()}_${this.stamp()}.${this.kindExt()}`;
      res.push(writeCache(this.ctx(), name, data));
    }
    this.busy = false;
    return res;
  }

  async share(): Promise<void> {
    try {
      const list = await this.cacheOutputs();
      const o = this.op()!;
      const mime = o.op === OP_EXTRACT ? this.format.mime :
        (o.op === OP_CONVERT ? `image/${o.target === 'apng' ? 'png' : o.target}` :
          `image/${this.kind === 'apng' ? 'png' : this.kind}`);
      await shareUris(this.ctx(), list, mime);
    } catch (e) {
      this.busy = false;
      this.fail(e as Object);
    }
  }

  async pickAgain(): Promise<void> {
    const o = this.op();
    if (this.kind === 'jxl') {
      // pickImage(null) = pickJxlsLauncher (JXL to JPEG)
      toasts.showToast({ message: tr('smth_went_wrong', JXL_CODEC_UNSUPPORTED) });
      return;
    }
    if (!o || o.op === OP_CREATE) {
      const res = await pickImages(50);
      if (res.length > 0) {
        this.setCreate(res);
      }
      return;
    }
    await this.startOp(this.opIndex);
  }

  async addAnimations(): Promise<void> {
    const list = await this.pickAnimations(50);
    if (list.length === 0) {
      this.noFileToast();
      return;
    }
    const merged = this.uris.concat(list.filter((u: string) => this.uris.indexOf(u) < 0));
    if (this.op()?.op === OP_MERGE) {
      const m = new Map<string, MergeItem>(this.mergeItems);
      list.forEach((u: string) => {
        if (!m.has(u)) {
          m.set(u, new MergeItem());
        }
      });
      this.mergeItems = m;
    }
    this.uris = merged;
    this.setChanged(true);
  }

  // ---------- UI ----------

  @Builder
  OpItem(o: AnimOp, i: number) {
    Row() {
      IconBox({ name: o.icon })
      Column() {
        Text(tr(o.title)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(o.available() ? tr(o.sub) : portText('not_available_on_harmonyos')).fontSize(12)
          .fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .opacity(o.available() ? 1 : 0.38)
    .enabled(o.available())
    .onClick(() => {
      this.startOp(i);
    })
  }

  @Builder
  NoData() {
    Scroll() {
      Column({ space: 8 }) {
        ForEach(this.ops(), (o: AnimOp, i: number) => {
          this.OpItem(o, i)
        }, (o: AnimOp) => o.title)
      }
      .padding({ left: 12, right: 12, top: 12, bottom: 100 + this.navBarHeight })
    }
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, checked: () => boolean, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: checked(), interactive: true, onChange: () => action() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(action)
  }

  @Builder
  Slider(title: string, icon: string, value: () => number, min: number, max: number, steps: number,
    apply: (v: number) => void, custom: () => string = () => '') {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      steps: steps,
      decimals: 0,
      customText: custom(),
      containerColor: this.colors.surfaceContainerLow,
      radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
      onValue: (v: number) => {
        this.live = v;
      },
      onFinished: () => {
        if (!isNaN(this.live)) {
          apply(Math.round(this.live));
          this.live = NaN;
          this.setChanged(true);
        }
      }
    })
  }

  @Builder
  QualitySlider(value: () => number, apply: (v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: tr('quality'),
      icon: value() > 80 ? 'Outlined.QualityHigh' : (value() > 40 ? 'Outlined.QualityMedium' : 'Outlined.QualityLow'),
      min: 1,
      max: 100,
      steps: 98,
      valueSuffix: ' %',
      decimals: 0,
      containerColor: this.colors.surfaceContainerLow,
      radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
      onValue: (v: number) => {
        this.live = v;
      },
      onFinished: () => {
        if (!isNaN(this.live)) {
          apply(Math.round(this.live));
          this.live = NaN;
          this.setChanged(true);
        }
      }
    })
  }

  @Builder
  SizeFields() {
    if (this.sizeW > 0) {
      Row({ space: 4 }) {
        NumField({
          label: tr('width', ' '),
          value: this.sizeW,
          onValue: (v: number) => {
            this.sizeW = Math.max(1, v);
            this.setChanged(true);
          }
        })
          .layoutWeight(1)
        NumField({
          label: tr('height', ' '),
          value: this.sizeH,
          onValue: (v: number) => {
            this.sizeH = Math.max(1, v);
            this.setChanged(true);
          }
        })
          .layoutWeight(1)
      }
      .width('100%')
      .padding(8)
      .borderRadius(Sh.sRadius(Sh.corner(24)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
    }
    this.SwitchRow('Outlined.PhotoSizeSelectLarge', tr('use_size_of_first_frame'), tr('use_size_of_first_frame_sub'),
      () => this.sizeW <= 0, () => {
        if (this.sizeW > 0) {
          this.sizeW = -1;
          this.sizeH = -1;
        } else {
          this.sizeW = 1000;
          this.sizeH = 1000;
        }
        this.setChanged(true);
      })
  }

  @Builder
  CreateControls() {
    Column({ space: 8 }) {
      ImageReorderCarousel({
        uris: this.uris,
        onReorder: (list: string[]) => {
          this.uris = list;
          this.setChanged(true);
        },
        onAdd: async () => {
          const res = await pickImages(50);
          if (res.length > 0) {
            this.uris = this.uris.concat(res.filter((u: string) => this.uris.indexOf(u) < 0));
            this.setChanged(true);
          }
        },
        onRemoveAt: (i: number) => {
          this.uris = this.uris.filter((_u: string, k: number) => k !== i);
          this.setChanged(true);
        }
      })
      this.SizeFields()
      if (this.kind === 'gif') {
        this.SwitchRow('Outlined.Stacks', tr('dont_stack_frames'), tr('dont_stack_frames_sub'),
          () => this.dontStack, () => {
            this.dontStack = !this.dontStack;
            this.setChanged(true);
          })
        this.QualitySlider(() => this.quality, (v: number) => {
          this.quality = v;
        })
        this.Slider(tr('repeat_count'), 'Rounded.RepeatOne', () => this.repeat, 0, 10, 9, (v: number) => {
          this.repeat = v;
        }, () => this.repeat === 0 ? '∞' : '')
        this.Slider(tr('fps'), 'Outlined.FilterFrames', () => this.fps, 1, 120, 118, (v: number) => {
          this.fps = v;
        })
        this.SwitchRow('Rounded.Opacity', tr('crossfade'), tr('crossfade_sub'), () => this.crossfade > 1, () => {
          this.crossfade = this.crossfade > 1 ? 0 : 2;
          this.setChanged(true);
        })
        if (this.crossfade > 1) {
          this.Slider(tr('crossfade_count'), 'Outlined.Counter', () => this.crossfade, 2, 20, 17, (v: number) => {
            this.crossfade = v;
          })
        }
      } else {
        if (this.kind === 'apng') {
          Column() {
            this.Slider(tr('effort'), 'Rounded.Stream', () => this.effort, 0, 9, 8, (v: number) => {
              this.effort = v;
            })
            Text(tr('effort_sub', 0, 9))
              .fontSize(12)
              .lineHeight(12)
              .textAlign(TextAlign.Center)
              .fontColor(this.colors.onSurface)
              .opacity(0.5)
              .padding(8)
              .margin({ left: 8, right: 8, bottom: 8 })
              .borderRadius(16)
              // .container() takes the surrounding container colour: invisible on the slider card
              .backgroundColor(this.colors.surfaceContainerLow)
          }
          .borderRadius(Sh.sRadius(Sh.corner(24)))
          .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
          .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
        } else {
          this.QualitySlider(() => this.quality, (v: number) => {
            this.quality = v;
          })
        }
        this.Slider(tr('repeat_count'), 'Rounded.RepeatOne', () => this.repeat, 1, 10, 8, (v: number) => {
          this.repeat = v;
        })
        this.Slider(tr('frame_delay'), 'Outlined.Timelapse', () => this.delay, 1, 10000, 0, (v: number) => {
          this.delay = v;
        })
      }
    }
    .width('100%')
  }

  @Builder
  FrameTile(i: number, cell: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      // selected: the picture shrinks inside the tile with rounded corners (ImagesPreviewWithSelection)
      Image(this.frames[i]).width('100%').height('100%').objectFit(ImageFit.Cover)
        .borderRadius(this.selected.indexOf(i) >= 0 ? 12 : 0)
        .clip(true)
      Column().width('100%').height('100%').backgroundColor('#52000000').zIndex(1)
        .borderRadius(this.selected.indexOf(i) >= 0 ? 12 : 0)
      Text(`${i + 1}`)
        .fontSize(24)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .position({ x: '50%', y: '50%' })
        .translate({ x: '-50%', y: '-50%' })
        .zIndex(2)
      Text(this.extractExt.toUpperCase())
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .textShadow({ radius: 6, color: '#66000000' })
        .position({ x: '100%', y: 0 })
        .translate({ x: '-100%' })
        .padding({ top: 10, right: 10 })
        .zIndex(2)
      if ((this.frameSizes[i] ?? 0) > 0) {
        Text(humanSize(this.frameSizes[i]))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .textShadow({ radius: 6, color: '#66000000' })
          .position({ x: 0, y: '100%' })
          .translate({ y: '-100%' })
          .padding({ left: 10, bottom: 10 })
          .zIndex(2)
      }
      if (this.selected.indexOf(i) >= 0) {
        Row() {
          AppIcon({ name: 'Rounded.CheckCircle', color: this.colors.primary })
        }
        .margin(4)
        .borderRadius(14)
        .backgroundColor(this.colors.secondaryContainer)
        .zIndex(3)
      } else {
        AppIcon({ name: 'Rounded.RadioButtonUnchecked', color: '#B3FFFFFF' }).margin(6).zIndex(3)
      }
    }
    .width(cell)
    .height(cell)
    .padding(this.selected.indexOf(i) >= 0 ? 10 : 0)
    .borderRadius(4)
    .clip(true)
    .backgroundColor(this.colors.secondaryContainer)
    .onClick(() => {
      if (this.selected.indexOf(i) >= 0) {
        this.selected = this.selected.filter((k: number) => k !== i);
      } else {
        this.selected = this.selected.concat([i]);
      }
      this.setChanged(true);
    })
  }

  // GIF to images: every format (JPG first); APNG / WEBP: ImageFormatGroup.alphaContainedEntries
  frameFormats(): ImageFormatInfo[] {
    return this.kind === 'gif' ? FORMATS : FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0);
  }

  gridRows(): number {
    const h = Math.min(130 * this.frames.length, 420);
    return Math.max(1, Math.floor((h - 24 + 8) / 128));
  }

  gridCell(): number {
    const h = Math.min(130 * this.frames.length, 420);
    const rows = this.gridRows();
    return (h - 24 - 8 * (rows - 1)) / rows;
  }

  @Builder
  FramesGrid() {
    // ImagesPreviewWithSelection (portrait): LazyHorizontalGrid, Adaptive(120) rows filling a min(130 * n, 420) high
    // box, square tiles
    if (this.frames.length > 0) {
      Grid() {
        ForEach(this.frames, (_p: image.PixelMap, i: number) => {
          GridItem() {
            this.FrameTile(i, this.gridCell())
          }
        }, (_p: image.PixelMap, i: number) => `${i}-${this.selected.indexOf(i) >= 0}-${this.frameSizes[i] ?? 0}`)
      }
      .rowsTemplate(new Array<string>(this.gridRows()).fill('1fr').join(' '))
      .rowsGap(8)
      .columnsGap(8)
      .padding(12)
      .width('100%')
      .height(Math.min(130 * this.frames.length, 420))
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  ExtractControls() {
    Column({ space: 8 }) {
      this.FramesGrid()
      Column({ space: 8 }) {
      FormatSelector({
        formats: this.frameFormats(),
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          this.format = f;
          this.setChanged(true);
        }
      })

      if (this.format.canChangeQuality) {
        this.QualitySlider(() => this.frameQuality, (v: number) => {
          this.frameQuality = v;
        })
      }
      }
      .padding({ left: 20, right: 20 })
    }
    .width('100%')
  }

  @Builder
  ConvertControls() {
    Column({ space: 8 }) {
      UrisPreview({
        items: this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u))),
        addable: true,
        removable: true,
        onOpen: (i: number) => {
          this.pagerAt = i;
        },
        onAdd: () => {
          this.addAnimations();
        },
        onRemove: (i: number) => {
          // setType(Type(uris - it)): no registerChanges in the source
          this.uris = this.uris.filter((_u: string, k: number) => k !== i);
        }
      })
      if (this.op()!.target !== 'apng') {
        this.QualitySlider(() => this.convQuality, (v: number) => {
          this.convQuality = v;
        })
      }
    }
    .width('100%')
  }

  @Builder
  MergeClip(u: string, i: number) {
    Column() {
      Row({ space: 12 }) {
        Stack() {
          Image(u).width(42).height(42).objectFit(ImageFit.Cover)
          Text(`${i + 1}`).fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.colors.onSurface)
            .width(42).height(42).textAlign(TextAlign.Center)
            .backgroundColor(hexAlpha(this.colors.surfaceContainer, 0.6)).zIndex(1)
        }
        .width(42)
        .height(42)
        .borderRadius(12)
        .clip(true)

        Text(fileNameOf(u)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          .layoutWeight(1).maxLines(2)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
            .rotate({ angle: this.mergeExpanded.indexOf(u) >= 0 ? 180 : 0 })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.mergeExpanded = this.mergeExpanded.indexOf(u) >= 0 ?
            this.mergeExpanded.filter((x: string) => x !== u) : this.mergeExpanded.concat([u]);
        })
      }
      .width('100%')

      if (this.mergeExpanded.indexOf(u) >= 0) {
        Column({ space: 4 }) {
          ForEach([0, 1], (k: number) => {
            Row() {
              IconBox({ name: k === 0 ? 'Rounded.RotateLeft' : 'Rounded.Repeat' })
              Column() {
                Text(tr(k === 0 ? 'reverse' : 'boomerang')).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface)
                Text(tr(k === 0 ? 'reverse_sub' : 'boomerang_sub')).fontSize(12).fontColor(this.colors.onSurface)
                  .opacity(0.5)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 16, right: 8 })

              AppSwitch({
                checked: k === 0 ? (this.mergeItems.get(u)?.reverse ?? false) : (this.mergeItems.get(u)?.boomerang ?? false)
              })
            }
            .width('100%')
            .padding(12)
            .borderRadius(byIndex(k, 2))
            .backgroundColor(this.colors.surfaceContainerLow)
            .onClick(() => {
              const m = new Map<string, MergeItem>(this.mergeItems);
              const cur = m.get(u) ?? new MergeItem();
              const n = new MergeItem();
              n.reverse = k === 0 ? !cur.reverse : cur.reverse;
              n.boomerang = k === 1 ? !cur.boomerang : cur.boomerang;
              m.set(u, n);
              this.mergeItems = m;
              this.setChanged(true);
            })
          }, (k: number) => `${k}-${this.mergeItems.get(u)?.reverse}-${this.mergeItems.get(u)?.boomerang}`)
        }
        .padding({ top: 12 })
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(16)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  MergeControls() {
    // AnimationMergeControls
    Column({ space: 8 }) {
      ImageReorderCarousel({
        uris: this.uris,
        title: tr('animation_clips_order'),
        onReorder: (list: string[]) => {
          this.uris = list;
          this.setChanged(true);
        },
        onAdd: () => {
          this.addAnimations();
        },
        onRemoveAt: (i: number) => {
          this.uris = this.uris.filter((_u: string, k: number) => k !== i);
          this.setChanged(true);
        }
      })
      Column({ space: 8 }) {
        Row() {
          IconBox({ name: 'Rounded.Build' })
          Text(tr('params')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            .margin({ left: 12 })
        }
        .width('100%')
        .padding({ bottom: 8 })

        ForEach(this.uris, (u: string, i: number) => {
          this.MergeClip(u, i)
        }, (u: string, i: number) => `${i}-${u}-${this.mergeExpanded.indexOf(u) >= 0}`)
      }
      .width('100%')
      .padding(12)
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)

      this.SwitchRow('Outlined.FitScreen', tr('normalize_gif_frames'), tr('normalize_gif_frames_sub'),
        () => this.normalize, () => {
          this.normalize = !this.normalize;
          this.setChanged(true);
        })
      this.Slider(tr('delay_between_clips'), 'Outlined.Timelapse', () => this.transitionDelay, 0, 10000, 0,
        (v: number) => {
          this.transitionDelay = v;
        })
      if (this.kind !== 'apng') {
        this.QualitySlider(() => this.mergeQuality, (v: number) => {
          this.mergeQuality = v;
        })
      }
      this.Slider(tr('repeat_count'), 'Rounded.RepeatOne', () => this.mergeRepeat, 0, 10, 9, (v: number) => {
        this.mergeRepeat = v;
      }, () => this.mergeRepeat === 0 ? '∞' : '')
    }
    .width('100%')
  }

  @Builder
  Actions() {
    if (this.op()?.op === OP_EXTRACT && this.frames.length > 0) {
      if (this.selected.length !== this.frames.length) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.SelectAll', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.selected = this.frames.map((_p: image.PixelMap, i: number) => i);
        })
      }
      if (this.selected.length > 0) {
        Row() {
          Text(`${this.selected.length}`).fontSize(20).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            .margin({ left: 20 })
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.selected = [];
          })
        }
        .margin(8)
        .borderRadius(28)
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
    }
  }

  @Builder
  Buttons() {
    Row() {
      if (this.op()) {
        ShareActions({
          canShare: this.canSave(),
          withCopy: false,
          onShare: () => {
            this.share();
          },
          prepareEdit: async () => {
            try {
              return await this.cacheOutputs();
            } catch (e) {
              this.busy = false;
              this.fail(e as Object);
              return [];
            }
          }
        })
      }
      Blank()
      Row() {
        AppIcon({
          name: 'Rounded.AddPhotoAlt',
          color: this.op() ? this.colors.onTertiaryContainer : this.colors.onPrimaryContainer
        })
        if (!this.op()) {
          Text(tr('pick_image_alt')).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onPrimaryContainer).margin({ left: 16 })
        }
      }
      .width(this.op() ? (this.canSave() ? 42 : 56) : undefined)
      .height(56)
      .padding({ left: this.op() ? 0 : 16, right: this.op() ? 0 : 20 })
      .justifyContent(FlexAlign.Center)
      .borderRadius(this.op() && this.canSave() ? 21 : 16)
      .backgroundColor(this.op() ? this.colors.tertiaryContainer : this.colors.primaryContainer)
      .shadow(fabShadow())
      .margin({ right: this.canSave() ? 8 : 0 })
      .accessibilityText(tr('pick_image_alt'))
      .onClick(() => {
        this.pickAgain();
      })
      if (!this.op()) {
        Blank()
      }
      if (this.canSave()) {
        Row() {
          AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
        }
        .width(56)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(Sh.sRadius(Sh.corner(16)))
        .backgroundColor(Sh.sBg(this.colors.primaryContainer))
        .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
        .shadow(Sh.sShadow(fabShadow()))
        .accessibilityText(tr('save'))
        .onClick(() => {
          this.save();
        })
        .gesture(LongPressGesture({ duration: 400 }).onAction(() => openOneTimeSave(() => this.save())))
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: this.op() ? 8 : 16, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  build() {
    Stack() {
      if (this.kind === 'jxl') {
        // Screen.JxlTools needs the jxl-coder library for every operation; HarmonyOS has no JPEG XL codec, so the
        // tool shows FeatureNotAvailableContent instead of operations that could only fail
        WallpapersExportTool({
          titleKey: 'jxl_tools',
          message: portText('jxl_tools_not_available'),
          showGithub: false
        })
      } else {
        Column() {
          LargeTopBar({
            title: this.title(), collapse: 0, emoji: this.op() ? '' : 'show',
            onBack: () => {
              if (this.changed) {
                this.showExit = true;
              } else {
                AppNav.back();
              }
            }
          }) {
            this.Actions()
          }
          if (!this.op()) {
            this.NoData()
          } else {
            Scroll() {
              Column() {
                if (this.loading) {
                  LoadingProgress().width(56).height(56).color(this.colors.primary).margin(32)
                } else if (this.op()!.op === OP_CREATE) {
                  this.CreateControls()
                } else if (this.op()!.op === OP_EXTRACT) {
                  this.ExtractControls()
                } else if (this.op()!.op === OP_CONVERT) {
                  this.ConvertControls()
                } else {
                  this.MergeControls()
                }
              }
              .padding({
                left: this.op()!.op === OP_EXTRACT ? 0 : 20,
                right: this.op()!.op === OP_EXTRACT ? 0 : 20,
                top: 16,
                bottom: 24
              })
            }
            .layoutWeight(1)
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
          }
          this.Buttons()
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.colors.surface)
      }

      if (this.busy) {
        SavingOverlay({
          done: this.saveDone,
          total: this.saveTotal,
          onCancel: () => {
            this.progress.cancelled = true;
            this.busy = false;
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
            this.clearAll();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean, ratio: number) => {
      this.shown = isVisible && ratio > 0;
      if (!this.shown) {
        this.pagerAt = -1;
      }
      this.syncBack();
    })
    .bindContentCover(this.pagerAt >= 0, this.Pager(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  @Builder
  Pager() {
    if (this.pagerAt >= 0) {
      ImagePager({
        items: this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u))),
        start: this.pagerAt,
        onClose: () => {
          this.pagerAt = -1;
        },
        onShare: (i: number) => {
          shareUris(this.ctx(), [this.uris[i]], 'image/*');
        }
      })
    }
  }
}
