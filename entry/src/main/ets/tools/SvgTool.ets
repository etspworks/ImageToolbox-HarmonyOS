// Images to SVG (24): port of feature/svg-maker - SvgMakerContent, SvgMakerComponent (history, save, share),
// SvgParamsSelector, SvgParams and AndroidSvgManager. The tracing is the source's ImageTracer, ported to C++
// (common/SvgTask.ets -> libitbnative imageToSvg), run in the TaskPool.
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util, taskpool } from '@kit.ArkTS';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { fileNameOf } from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { showFailureToast } from '../common/Toast';
import { pickImages } from '../common/Picker';
import { APP_VERSION } from '../settings/SettingsActions';
import { svgTraceTask } from '../common/SvgTask';
import { AppIcon } from '../components/AppIcon';
import { AlertOverlay } from '../components/AlertOverlay';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ImagePager, PreviewItem, UrisPreview } from '../components/UrisPreview';
import { SwitchCard } from './markup/MarkupEditSheet';
import { PdfScaffold } from './pdf/PdfScaffold';
import { uriOfPath } from '../common/PdfOps';

const R24: BorderRadiuses = { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 };

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

// SvgParams
export class SvgParams {
  colorsCount: number = 16;
  isPaletteSampled: boolean = true;
  quantizationCyclesCount: number = 3;
  seed: number = 0;
  blurRadius: number = 0;
  blurDelta: number = 20;
  pathOmit: number = 8;
  linesThreshold: number = 1;
  quadraticThreshold: number = 1;
  minColorRatio: number = 0.02;
  coordinatesRoundingAmount: number = 1;
  svgPathsScale: number = 1;
  isImageSampled: boolean = true;

  copy(): SvgParams {
    const p = new SvgParams();
    p.colorsCount = this.colorsCount;
    p.isPaletteSampled = this.isPaletteSampled;
    p.quantizationCyclesCount = this.quantizationCyclesCount;
    p.seed = this.seed;
    p.blurRadius = this.blurRadius;
    p.blurDelta = this.blurDelta;
    p.pathOmit = this.pathOmit;
    p.linesThreshold = this.linesThreshold;
    p.quadraticThreshold = this.quadraticThreshold;
    p.minColorRatio = this.minColorRatio;
    p.coordinatesRoundingAmount = this.coordinatesRoundingAmount;
    p.svgPathsScale = this.svgPathsScale;
    p.isImageSampled = this.isImageSampled;
    return p;
  }

  key(): string {
    return [this.colorsCount, this.isPaletteSampled, this.quantizationCyclesCount, this.seed, this.blurRadius,
      this.blurDelta, this.pathOmit, this.linesThreshold, this.quadraticThreshold, this.minColorRatio,
      this.coordinatesRoundingAmount, this.svgPathsScale, this.isImageSampled].join('|');
  }

  equals(o: SvgParams): boolean {
    return this.key() === o.key();
  }

  static defaults(): SvgParams {
    return new SvgParams();
  }

  static detailed(): SvgParams {
    const p = new SvgParams();
    p.pathOmit = 0;
    p.linesThreshold = 0.5;
    p.quadraticThreshold = 0.5;
    p.coordinatesRoundingAmount = 3;
    p.colorsCount = 64;
    p.quantizationCyclesCount = 1;
    return p;
  }

  static grayscale(): SvgParams {
    const p = new SvgParams();
    p.isPaletteSampled = false;
    p.quantizationCyclesCount = 1;
    p.colorsCount = 7;
    return p;
  }

  // SvgParams.toOptions(): ImageTracer.Options
  toOptions(): number[] {
    return [this.linesThreshold, this.quadraticThreshold, this.pathOmit, this.isPaletteSampled ? 1 : 0,
      this.colorsCount, this.minColorRatio, this.quantizationCyclesCount, this.svgPathsScale,
      this.coordinatesRoundingAmount, 0, 0, 1, 0, this.blurRadius, this.blurDelta, this.seed];
  }
}

const PRESETS: SvgParams[] = [SvgParams.defaults(), SvgParams.detailed(), SvgParams.grayscale()];
const PRESET_NAMES: string[] = ['defaultt', 'detailed', 'gray_scale'];

class Snapshot {
  uris: string[] = [];
  params: SvgParams = new SvgParams();

  static of(uris: string[], params: SvgParams): Snapshot {
    const s = new Snapshot();
    s.uris = uris.slice();
    s.params = params.copy();
    return s;
  }
}

// imageGetter.getImage(uri, size = IntegerSize(1000, 1000) when sampled): straight RGBA pixels
async function loadPixels(uri: string, sampled: boolean): Promise<[ArrayBuffer, number, number]> {
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const src = image.createImageSource(f.fd);
    try {
      const info = await src.getImageInfo();
      let w = info.size.width;
      let h = info.size.height;
      if (sampled && (w > 1000 || h > 1000)) {
        const s = Math.min(1000 / w, 1000 / h);
        w = Math.max(1, Math.round(w * s));
        h = Math.max(1, Math.round(h * s));
      }
      const pm = await src.createPixelMap({
        desiredSize: { width: w, height: h },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      const pi = await pm.getImageInfo();
      const buf = new ArrayBuffer(pi.size.width * pi.size.height * 4);
      await pm.readPixelsToBuffer(buf);
      pm.release();
      return [buf, pi.size.width, pi.size.height];
    } finally {
      await src.release();
    }
  } finally {
    fs.closeSync(f);
  }
}

@ComponentV2
export struct SvgTool {
  @Param initialUris: string[] = [];
  @Local uris: string[] = [];
  @Local params: SvgParams = new SvgParams();
  @Local haveChanges: boolean = false;
  @Local undoStack: Snapshot[] = [];
  @Local redoStack: Snapshot[] = [];
  @Local showReset: boolean = false;
  @Local progressDone: number = 0;
  @Local progressTotal: number = 0;
  @Local pagerAt: number = -1;
  colors: ColorScheme = appSettings.colors;
  private cancelled: boolean = false;
  // the snapshot before a slider drag (beginPendingHistoryTransaction)
  private pending: Snapshot | undefined = undefined;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUris(this.initialUris);
    }
  }

  distinct(l: string[]): string[] {
    return l.filter((u: string, i: number) => l.indexOf(u) === i);
  }

  // setUris: history cleared, no changes
  setUris(l: string[]): void {
    this.undoStack = [];
    this.redoStack = [];
    this.pending = undefined;
    this.haveChanges = false;
    this.uris = this.distinct(l);
  }

  current(): Snapshot {
    return Snapshot.of(this.uris, this.params);
  }

  commit(before: Snapshot): void {
    if (before.uris.join('\n') === this.uris.join('\n') && before.params.equals(this.params)) {
      return;
    }
    this.undoStack = this.undoStack.concat([before]);
    this.redoStack = [];
  }

  apply(s: Snapshot): void {
    this.uris = s.uris.slice();
    this.params = s.params.copy();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const s = this.undoStack[this.undoStack.length - 1];
    this.redoStack = this.redoStack.concat([this.current()]);
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.apply(s);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const s = this.redoStack[this.redoStack.length - 1];
    this.undoStack = this.undoStack.concat([this.current()]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(s);
  }

  // updateParams: a change (sliders commit when released)
  updateParams(p: SvgParams, live: boolean = false): void {
    if (this.params.equals(p)) {
      return;
    }
    if (this.pending === undefined) {
      this.pending = this.current();
    }
    this.params = p;
    this.haveChanges = true;
    if (!live) {
      this.finishChange();
    }
  }

  finishChange(): void {
    if (this.pending !== undefined) {
      this.commit(this.pending);
      this.pending = undefined;
    }
  }

  edit(f: (p: SvgParams) => void, live: boolean = false): void {
    const p = this.params.copy();
    f(p);
    this.updateParams(p, live);
  }

  async pick(): Promise<void> {
    const l = await pickImages(100);
    if (l.length > 0) {
      this.setUris(l);
    }
  }

  async pickMore(): Promise<void> {
    const l = await pickImages(100);
    if (l.length > 0) {
      const before = this.current();
      this.uris = this.distinct(this.uris.concat(l));
      this.commit(before);
    }
  }

  removeUri(i: number): void {
    const before = this.current();
    this.uris = this.uris.filter((_u: string, k: number) => k !== i);
    this.commit(before);
  }

  // convertToSvg: one SVG per image (failures are skipped and shown), cached as the saved file names
  async produce(): Promise<string[]> {
    this.cancelled = false;
    this.progressDone = 0;
    this.progressTotal = this.uris.length;
    const dir = `${ctx().cacheDir}/svg`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
    const out: string[] = [];
    const params = this.params.copy();
    for (let i = 0; i < this.uris.length; i++) {
      if (this.cancelled) {
        return [];
      }
      try {
        const px = await loadPixels(this.uris[i], params.isImageSampled);
        const svg = await taskpool.execute(svgTraceTask, px[0], px[1], px[2], params.toOptions(), APP_VERSION) as
          string;
        if (svg.length === 0) {
          throw new Error(tr('smth_went_wrong', ''));
        }
        const data = new util.TextEncoder().encodeInto(svg);
        const t = SaveTarget.of(this.uris[i], 0, 0, 'svg', i + 1);
        const path = `${dir}/${constructImageFilename(t)}`;
        const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
        fs.closeSync(f);
        out.push(path);
      } catch (e) {
        showFailureToast((e as Error).message ?? `${e}`);
      }
      this.progressDone = i + 1;
    }
    return out;
  }

  items(): PreviewItem[] {
    return this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u)));
  }

  @Builder
  Preview() {
    Column() {
      UrisPreview({
        items: this.items(),
        addable: true,
        removable: true,
        onAdd: () => {
          this.pickMore();
        },
        onRemove: (i: number) => this.removeUri(i),
        onOpen: (i: number) => {
          this.pagerAt = i;
        }
      })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 20 })
  }

  @Builder
  Slider(title: string, icon: string, value: () => number, min: number, max: number, steps: number, decimals: number,
    set: (p: SvgParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      steps: steps,
      decimals: decimals,
      radius: R24,
      onValue: (v: number) => this.edit((p: SvgParams) => set(p, v), true),
      onFinished: () => this.finishChange()
    })
      .margin({ top: 8 })
  }

  @Builder
  Controls() {
    Column() {
      // presets
      Column() {
        Text(tr('presets'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ top: 8 })
        Scroll() {
          Row({ space: 8 }) {
            ForEach(PRESETS, (p: SvgParams, i: number) => {
              Text(tr(PRESET_NAMES[i]))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .maxLines(1)
                .fontColor(this.params.equals(p) ? this.colors.onPrimary : this.colors.onSurface)
                .height(36)
                .padding({ left: 12, right: 12 })
                .borderRadius(12)
                .backgroundColor(this.params.equals(p) ? this.colors.primary : this.colors.surfaceContainerHigh)
                .onClick(() => this.updateParams(p.copy()))
            }, (p: SvgParams, i: number) => `${i}:${this.params.equals(p)}`)
          }
          .padding({ left: 8, right: 8, top: 1, bottom: 1 })
          .constraintSize({ minWidth: '100%' })
          .justifyContent(FlexAlign.Center)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .margin({ top: 12, bottom: 8 })
      }
      .width('100%')
      .padding(4)
      .borderRadius(Sh.sRadius(Sh.corner(24)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))

      SwitchCard({
        icon: 'Outlined.PhotoSizeSelectSmall',
        title: tr('downscale_image'),
        subtitle: tr('downscale_image_sub'),
        checked: this.params.isImageSampled,
        radius: R24,
        color: this.colors.surfaceContainerLow,
        onToggle: (v: boolean) => this.edit((p: SvgParams) => {
          p.isImageSampled = v;
        })
      })
        .margin({ top: 8 })
      if (!this.params.isImageSampled) {
        Text(tr('svg_warning'))
          .fontSize(12)
          .lineHeight(14)
          .fontWeight(FontWeight.Bold)
          .textAlign(TextAlign.Center)
          .fontColor(hexAlpha(this.colors.onErrorContainer, 0.5))
          .width('100%')
          .padding(8)
          .margin({ top: 8 })
          .borderRadius(20)
          .border({ width: 1, color: hexAlpha(this.colors.onErrorContainer, 0.4) })
          .backgroundColor(hexAlpha(this.colors.errorContainer, 0.7))
      }
      this.Slider(tr('max_colors_count'), 'Outlined.Palette', () => this.params.colorsCount, 2, 64, 61, 0,
        (p: SvgParams, v: number) => {
          p.colorsCount = Math.round(v);
        })
      this.Slider(tr('min_color_ratio'), 'Outlined.Eyedropper', () => this.params.minColorRatio, 0, 0.1, 0, 3,
        (p: SvgParams, v: number) => {
          p.minColorRatio = Math.round(v * 1000) / 1000;
        })
      this.Slider(tr('repeat_count'), 'Rounded.RepeatOne', () => this.params.quantizationCyclesCount, 1, 10, 8, 0,
        (p: SvgParams, v: number) => {
          p.quantizationCyclesCount = Math.round(v);
        })
      this.Slider(tr('seed'), 'Rounded.SettingsEthernet', () => this.params.seed, -10000, 10000, 0, 0,
        (p: SvgParams, v: number) => {
          p.seed = Math.round(v);
        })
      SwitchCard({
        icon: 'Rounded.FormatColorFill',
        title: tr('use_sampled_palette'),
        subtitle: tr('use_sampled_palette_sub'),
        checked: this.params.isPaletteSampled,
        radius: R24,
        color: this.colors.surfaceContainerLow,
        onToggle: (v: boolean) => this.edit((p: SvgParams) => {
          p.isPaletteSampled = v;
        })
      })
        .margin({ top: 8 })
      this.Slider(tr('path_scale'), 'Rounded.LinearScale', () => this.params.svgPathsScale, 0.01, 100, 0, 2,
        (p: SvgParams, v: number) => {
          p.svgPathsScale = Math.round(v * 100) / 100;
        })
      this.Slider(tr('blur_radius'), 'Outlined.BlurCircular', () => this.params.blurRadius, 0, 5, 4, 0,
        (p: SvgParams, v: number) => {
          p.blurRadius = Math.round(v);
        })
      this.Slider(tr('blur_size'), 'Outlined.ChangeHistory', () => this.params.blurDelta, 0, 255, 0, 0,
        (p: SvgParams, v: number) => {
          p.blurDelta = Math.round(v);
        })
      this.Slider(tr('path_omit'), 'Outlined.Upcoming', () => this.params.pathOmit, 0, 64, 63, 0,
        (p: SvgParams, v: number) => {
          p.pathOmit = Math.round(v);
        })
      this.Slider(tr('lines_threshold'), 'Rounded.Line', () => this.params.linesThreshold, 0, 10, 0, 2,
        (p: SvgParams, v: number) => {
          p.linesThreshold = Math.round(v * 100) / 100;
        })
      this.Slider(tr('quadratic_threshold'), 'Rounded.FreeDraw', () => this.params.quadraticThreshold, 0, 10, 0, 2,
        (p: SvgParams, v: number) => {
          p.quadraticThreshold = Math.round(v * 100) / 100;
        })
      this.Slider(tr('coordinates_rounding_tolerance'), 'Outlined.Calculate', () => this.params.coordinatesRoundingAmount,
        0, 8, 7, 0, (p: SvgParams, v: number) => {
          p.coordinatesRoundingAmount = Math.round(v);
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void) {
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

  // actions: reset properties, undo / redo
  @Builder
  BottomActions() {
    Row() {
      this.IconBtn('Rounded.ImageReset', tr('reset_image'), () => !this.params.equals(SvgParams.defaults()), () => {
        this.showReset = true;
      })
      Row() {
        this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
        this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
      }
      .padding(2)
      .margin({ left: 4 })
      .borderRadius(28)
      .backgroundColor(this.colors.surface)
    }
  }

  build() {
    Stack() {
      PdfScaffold({
        title: tr('images_to_svg'),
        noDataIcon: 'TwoTone.VectorPolyline',
        noDataText: tr('pick_image'),
        canShowScreenData: this.uris.length > 0,
        canSave: this.uris.length > 0,
        canShare: this.uris.length > 0,
        haveChanges: this.haveChanges,
        shareWithEdit: false,
        secondaryIcon: 'Rounded.AddPhotoAlt',
        secondaryText: tr('pick_image_alt'),
        outputKind: 'image',
        outputMime: 'image/svg+xml',
        // SvgMakerComponent: FileSaveTarget(originalUri = uri) per traced image
        originals: this.uris,
        progressDone: this.progressDone,
        progressTotal: this.progressTotal,
        onCancelRun: () => {
          this.cancelled = true;
        },
        onPick: () => {
          this.pick();
        },
        onSaved: () => {
          this.haveChanges = false;
        },
        produce: () => this.produce(),
        preview: () => {
          this.Preview()
        },
        controls: () => {
          this.Controls()
        },
        bottomActions: () => {
          this.BottomActions()
        }
      })
      if (this.pagerAt >= 0) {
        ImagePager({
          items: this.items(),
          start: this.pagerAt,
          onClose: () => {
            this.pagerAt = -1;
          }
        })
      }
      if (this.showReset) {
        AlertOverlay({
          icon: 'Rounded.ImageReset',
          title: tr('reset_properties'),
          text: tr('reset_properties_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.showReset = false;
          },
          onDismiss: () => {
            this.showReset = false;
          },
          onDismissButton: () => {
            this.showReset = false;
            this.updateParams(SvgParams.defaults());
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
