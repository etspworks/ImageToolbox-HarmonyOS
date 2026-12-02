import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import {
  copyImageToClipboard, encode, encodeFormat, FORMATS, humanSize, ImageFormatInfo, loadImage, LoadedImage,
  SaveProgress, saveManyWithProgress, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { pickImages } from '../common/Picker';
import { toasts } from '../common/Toast';
import { markChanged } from '../common/ToolGuard';
import { autoContentColors } from '../common/ContentColors';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { BLEND_NAMES, blendSelectorEntries } from '../common/Blending';
import {
  combinedDims, combineImages, FADE_NONE, MODE_HGRID, MODE_SCREENSHOT, MODE_VGRID, STITCH_MODE_KEYS, STITCH_MODES,
  StitchParams
} from '../common/Stitcher';
import { runAutoStitch } from '../common/StitchTask';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { IconBox } from '../components/IconBox';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { ZoomView } from '../components/ZoomView';
import { ImageReorderCarousel } from '../components/ImageReorderCarousel';
import { ButtonGroup } from '../components/ButtonGroup';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { containerBorder, fabShadow } from '../common/Container';

// SavableCombiningParams kept by the ObjectSaver (DataStore key "fast_SavableCombiningParams", JSON)
const K_SAVABLE = 'fast_SavableCombiningParams';
const PREVIEW_H = 196;

class StitchSnap {
  uris: string[] = [];
  params: StitchParams = new StitchParams();
  format: ImageFormatInfo = FORMATS[1];
  quality: number = 100;
}

const R_TOP: BorderRadiuses = { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 };
const R_ALL: BorderRadiuses = { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 };

@ComponentV2
export struct StitchTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local images: Map<string, LoadedImage> = new Map<string, LoadedImage>();
  @Local params: StitchParams = new StitchParams();
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  @Local result?: image.PixelMap = undefined;
  @Local fullW: number = 0;
  @Local fullH: number = 0;
  @Local byteSize: number = 0;
  @Local loading: boolean = true;
  @Local collapse: number = 0;
  @Local undoStack: StitchSnap[] = [];
  @Local redoStack: StitchSnap[] = [];
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local showZoom: boolean = false;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private renderTimer: number = -1;
  private renderId: number = 0;
  private live: number = NaN;
  private ownUris: string = '';

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.params = StitchParams.fromJson(appSettings.getStr(K_SAVABLE, '{}'));
    this.syncUris();
  }

  @Monitor('uris')
  onUris(): void {
    // updateUris (a new pick) clears the history; the tool's own changes (reorder / add / remove / undo) keep it
    if (this.uris.join('|') !== this.ownUris) {
      this.undoStack = [];
      this.redoStack = [];
      markChanged(false);
    }
    this.syncUris();
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  async syncUris(): Promise<void> {
    for (const u of this.uris) {
      if (!this.images.has(u)) {
        try {
          this.images.set(u, await loadImage(u));
        } catch (e) {
          toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
        }
      }
    }
    this.scheduleRender();
  }

  setUris(list: string[]): void {
    this.ownUris = list.join('|');
    this.onUrisChanged(list);
  }

  sources(): image.PixelMap[] {
    const res: image.PixelMap[] = [];
    for (const u of this.uris) {
      const pm = this.images.get(u)?.pixelMap;
      if (pm) {
        res.push(pm);
      }
    }
    return res;
  }

  snap(): StitchSnap {
    const s = new StitchSnap();
    s.uris = this.uris.slice();
    s.params = this.params.copy();
    s.format = this.format;
    s.quality = this.quality;
    return s;
  }

  remember(): void {
    this.undoStack = this.undoStack.concat([this.snap()]);
    this.redoStack = [];
    markChanged(true);
  }

  restore(s: StitchSnap): void {
    this.params = s.params.copy();
    appSettings.put(K_SAVABLE, this.params.toJson());
    this.format = s.format;
    this.quality = s.quality;
    if (s.uris.join('|') !== this.uris.join('|')) {
      this.setUris(s.uris);
    }
    this.scheduleRender();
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

  // updateCombiningParams
  update(change: (p: StitchParams) => void): void {
    const p = this.params.copy();
    change(p);
    if (p.toJson() === this.params.toJson()) {
      return;
    }
    this.remember();
    this.params = p;
    appSettings.put(K_SAVABLE, p.toJson());
    this.scheduleRender();
  }

  // calculatePreview: a 0.2 (0.5 for the automatic modes) preview, the full size and the estimated byte size
  scheduleRender(): void {
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      this.loading = true;
      const srcs = this.sources();
      if (srcs.length === 0) {
        this.loading = false;
        return;
      }
      const p = this.params.copy();
      const scale = p.isAuto() ? 0.5 : 0.2;
      try {
        const pm = await combineImages(srcs, p, scale, () => {
        }, runAutoStitch);
        if (id !== this.renderId) {
          return;
        }
        const s = pm.getImageInfoSync().size;
        if (p.isAuto()) {
          this.fullW = Math.round(s.width / scale);
          this.fullH = Math.round(s.height / scale);
        } else {
          const d = combinedDims(srcs.map((x: image.PixelMap) => [x.getImageInfoSync().size.width,
            x.getImageInfoSync().size.height]), p);
          this.fullW = Math.round(d[0] / p.outputScale);
          this.fullH = Math.round(d[1] / p.outputScale);
        }
        this.result = pm;
        autoContentColors(pm);
        const data = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100);
        if (id === this.renderId) {
          this.byteSize = Math.round(data.byteLength / (scale * scale) * p.outputScale * p.outputScale);
        }
      } catch (e) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
      if (id === this.renderId) {
        this.loading = false;
      }
    }, 300);
  }

  async output(onProgress: () => void): Promise<ArrayBuffer> {
    const pm = await combineImages(this.sources(), this.params.copy(), this.params.outputScale, onProgress,
      runAutoStitch);
    if (this.progress.cancelled) {
      throw new Error('cancelled');
    }
    return encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100);
  }

  outName(): string {
    const w = Math.round(this.fullW * this.params.outputScale);
    const h = Math.round(this.fullH * this.params.outputScale);
    return constructImageFilename(SaveTarget.of('', w, h, this.format.ext));
  }

  progressStep(): () => void {
    return () => {
      if (this.progress.cancelled) {
        throw new Error('cancelled');
      }
      this.saveDone = Math.min(this.saveTotal, this.saveDone + 1);
    };
  }

  startProgress(): void {
    this.progress = new SaveProgress();
    this.saveDone = 0;
    this.saveTotal = this.uris.length;
  }

  async save(): Promise<void> {
    if (this.uris.length === 0) {
      return;
    }
    this.startProgress();
    this.progress.onProgress = () => {
      this.busy = true;
    };
    try {
      const n = await saveManyWithProgress(this.ctx(), [this.outName()], () => this.output(this.progressStep()),
        this.progress);
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      if (!this.progress.cancelled) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    }
    this.busy = false;
  }

  async cacheCurrent(): Promise<string[]> {
    this.startProgress();
    this.busy = true;
    try {
      const data = await this.output(this.progressStep());
      return [writeCache(this.ctx(), this.outName(), data)];
    } finally {
      this.busy = false;
    }
  }

  async share(): Promise<void> {
    try {
      const uris = await this.cacheCurrent();
      await shareUris(this.ctx(), uris, this.format.mime);
    } catch (e) {
      if (!this.progress.cancelled) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    }
  }

  async addImages(): Promise<void> {
    const res = await pickImages(50);
    if (res.length > 0) {
      this.remember();
      this.setUris(this.uris.concat(res.filter((u: string) => this.uris.indexOf(u) < 0)));
    }
  }

  removeAt(i: number): void {
    this.remember();
    const list = this.uris.filter((_u: string, k: number) => k !== i);
    if (list.length < 2) {
      this.result = undefined;
    }
    this.setUris(list);
  }

  hasNegativeSpacing(): boolean {
    const p = this.params;
    return p.isGrid() ? p.hasNegativeSpacing() : p.spacingFor(p.isHorizontal()) < 0;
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
    radius: BorderRadiuses, color: string, apply: (p: StitchParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      steps: steps,
      decimals: decimals,
      containerColor: color,
      radius: radius,
      onValue: (v: number) => {
        this.live = v;
      },
      onFinished: () => {
        if (!isNaN(this.live)) {
          const v = decimals === 0 ? Math.round(this.live) : Math.round(this.live * 100) / 100;
          this.live = NaN;
          this.update((p: StitchParams) => apply(p, v));
        }
      }
    })
  }

  @Builder
  SwitchRow(icon: string, title: string, subtitle: string, checked: () => boolean, radius: BorderRadiuses,
    color: string, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: checked(), interactive: true, onChange: () => action() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(color)
    .onClick(action)
  }

  @Builder
  SizeBox(label: string, value: () => number) {
    Column({ space: 8 }) {
      Text(label).fontSize(16).fontColor(this.colors.onSurface)
      Text(`${value()}`).fontSize(16).fontColor(this.colors.onSurface).opacity(0.5)
    }
    .layoutWeight(1)
    .padding(4)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
    .shadow({ radius: 1, color: '#22000000', offsetY: 0.5 })
  }

  @Builder
  ScaleSizes() {
    // ImageScaleSelector additional content: the approximate output width / height
    if (this.fullW > 0) {
      Row({ space: 8 }) {
        this.SizeBox(tr('width', ''), () => Math.round(this.fullW * this.params.outputScale))
        this.SizeBox(tr('height', ''), () => Math.round(this.fullH * this.params.outputScale))
      }
      .width('100%')
      .padding(4)
      .margin({ left: 4, right: 4, bottom: 4 })
      .borderRadius(16)
      .backgroundColor(this.colors.surface)
    } else {
      Text(tr('loading'))
        .width('100%')
        .padding(6)
        .margin(4)
        .borderRadius(16)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurface)
        .opacity(0.5)
        .backgroundColor(this.colors.surface)
    }
  }

  @Builder
  ModeSelector() {
    // StitchModeSelector
    Column() {
      ButtonGroup({
        title: tr('stitch_mode'),
        entries: STITCH_MODE_KEYS.map((k: string) => tr(k)),
        selected: STITCH_MODES.indexOf(this.params.mode),
        onSelect: (i: number) => {
          // a new StitchMode with its defaults; setStitchMode also turns scaleSmallImagesToLarge off
          this.update((p: StitchParams) => {
            const d = new StitchParams();
            p.mode = STITCH_MODES[i];
            p.cells = d.cells;
            p.topDrop = 0;
            p.bottomDrop = 0;
            p.startDrop = 0;
            p.endDrop = 0;
            p.cropToContent = false;
            p.blendRadius = 0;
            p.scaleSmall = false;
          });
        }
      })
        .width('100%')
        .padding({ left: 3, right: 2 })
      if (this.params.mode === MODE_HGRID || this.params.mode === MODE_VGRID) {
        Column() {
          this.Slider(tr(this.params.mode === MODE_HGRID ? 'rows_count' : 'columns_count'),
            this.params.mode === MODE_HGRID ? 'Rounded.TableRows' : 'Rounded.ViewColumn',
            () => this.params.cells, 2, 20, 17, 0, R_TOP, this.colors.surface,
            (p: StitchParams, v: number) => {
              p.cells = v;
            })
        }
        .padding(8)
      }
      if (this.params.isAuto()) {
        Column({ space: 4 }) {
          this.Slider(tr('top_drop'), 'Rounded.BorderTop', () => this.params.topDrop, 0, 512, 0, 0, R_TOP,
            this.colors.surface, (p: StitchParams, v: number) => {
              p.topDrop = v;
            })
          this.Slider(tr('bottom_drop'), 'Rounded.BorderBottom', () => this.params.bottomDrop, 0, 512, 0, 0, R_CENTER,
            this.colors.surface, (p: StitchParams, v: number) => {
              p.bottomDrop = v;
            })
          this.Slider(tr('start_drop'), 'Rounded.BorderLeft', () => this.params.startDrop, 0, 512, 0, 0, R_CENTER,
            this.colors.surface, (p: StitchParams, v: number) => {
              p.startDrop = v;
            })
          this.Slider(tr('end_drop'), 'Rounded.BorderRight', () => this.params.endDrop, 0, 512, 0, 0, R_CENTER,
            this.colors.surface, (p: StitchParams, v: number) => {
              p.endDrop = v;
            })
          if (this.params.mode !== MODE_SCREENSHOT) {
            this.Slider(tr('seam_blending'), 'Rounded.Blender', () => this.params.blendRadius, 0, 128, 0, 0, R_CENTER,
              this.colors.surface, (p: StitchParams, v: number) => {
                p.blendRadius = v;
              })
          }
          this.SwitchRow('Outlined.ScissorsSmall', tr('crop_to_content'), tr('crop_stitched_image_sub'),
            () => this.params.cropToContent, R_BOTTOM, this.colors.surface, () => {
              this.update((p: StitchParams) => {
                p.cropToContent = !p.cropToContent;
              });
            })
        }
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      ImageReorderCarousel({
        uris: this.uris,
        onReorder: (list: string[]) => {
          this.remember();
          this.setUris(list);
        },
        onAdd: () => {
          this.addImages();
        },
        onRemoveAt: (i: number) => this.removeAt(i)
      })

      // ImageScaleSelector
      Column() {
      EnhancedSliderItem({
        value: this.params.outputScale,
        title: tr('output_image_scale'),
        icon: 'Outlined.PhotoSizeSelectSmall',
        min: 0.1,
        max: 1,
        decimals: 2,
        containerColor: this.colors.surfaceContainerLow,
        radius: R_ALL,
        onValue: (v: number) => {
          this.live = v;
        },
        onFinished: () => {
          if (!isNaN(this.live)) {
            const v = Math.round(this.live * 100) / 100;
            this.live = NaN;
            this.update((p: StitchParams) => {
              p.outputScale = v;
            });
          }
        }
      }) {
        this.ScaleSizes()
      }
      }
      .margin({ top: 8 })

      this.ModeSelector()

      if (!this.params.isAuto()) {
        if (this.params.isGrid()) {
          Column({ space: 4 }) {
            this.Slider(tr('horizontal_spacing'), 'Rounded.FormatLineSpacing', () => this.params.hSpacing, -512, 256, 0,
              0, R_TOP, this.colors.surfaceContainerLow, (p: StitchParams, v: number) => {
                p.hSpacing = v;
              })
            this.Slider(tr('vertical_spacing'), 'Rounded.FormatLineSpacing', () => this.params.vSpacing, -512, 256, 0,
              0, R_BOTTOM, this.colors.surfaceContainerLow, (p: StitchParams, v: number) => {
                p.vSpacing = v;
              })
          }
        } else {
          this.Slider(tr('spacing'), 'Rounded.FormatLineSpacing',
            () => this.params.spacingFor(this.params.isHorizontal()), -512, 256, 0, 0, R_ALL,
            this.colors.surfaceContainerLow, (p: StitchParams, v: number) => {
              // updateImageSpacing sets both
              p.hSpacing = v;
              p.vSpacing = v;
            })
        }
      }

      if (this.hasNegativeSpacing() && !this.params.isAuto()) {
        Column() {
          ButtonGroup({
            title: tr('fading_edges'),
            entries: [tr('disabled'), tr('start'), tr('end'), tr('both')],
            selected: this.params.fade,
            onSelect: (i: number) => this.update((p: StitchParams) => {
              p.fade = i;
            })
          })
            .width('100%')
            .padding(8)
        }
        .width('100%')
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      }
      if (this.hasNegativeSpacing() && this.params.fade !== FADE_NONE && !this.params.isAuto()) {
        this.Slider(tr('fade_strength'), 'Outlined.Exercise', () => this.params.fadeStrength, 0, 1, 0, 2, R_ALL,
          this.colors.surfaceContainerLow, (p: StitchParams, v: number) => {
            p.fadeStrength = v;
          })
      }
      if (!this.params.isAuto()) {
        this.SwitchRow('Rounded.LinearScale', tr('scale_small_images_to_large'), tr('scale_small_images_to_large_sub'),
          () => this.params.scaleSmall, R_ALL, this.colors.surfaceContainerLow, () => {
            this.update((p: StitchParams) => {
              p.scaleSmall = !p.scaleSmall;
            });
          })
      }
      if (this.hasNegativeSpacing() && !this.params.isAuto()) {
        Column() {
          DataSelector({
            title: tr('overlay_mode'),
            icon: 'Outlined.Layers',
            entries: blendSelectorEntries().map((b: number) => BLEND_NAMES[b]),
            selected: blendSelectorEntries().indexOf(this.params.blend),
            spanCount: 2,
            onSelect: (k: number) => this.update((p: StitchParams) => {
              p.blend = blendSelectorEntries()[k];
            })
          })
        }
        .padding(8)
        .borderRadius(16)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerLow)
      }
      if (!this.params.scaleSmall && !this.params.isAuto()) {
        Column() {
          ButtonGroup({
            title: tr('alignment'),
            entries: [tr('start'), tr('center'), tr('end')],
            selected: this.params.alignment,
            scrollable: false,
            onSelect: (i: number) => this.update((p: StitchParams) => {
              p.alignment = i;
            })
          })
            .padding({ left: 3, right: 2, top: 8, bottom: 2 })
        }
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      }
      ColorRowSelector({
        value: this.params.bg,
        title: tr('background_color'),
        icon: 'Outlined.Palette',
        onChange: (c: number) => this.update((p: StitchParams) => {
          p.bg = c >>> 0;
        })
      })
        .padding({ bottom: 12 })
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))

      if (this.format.canChangeQuality) {
        Column() {
          EnhancedSliderItem({
            value: this.quality,
            title: tr('quality'),
            icon: this.quality > 80 ? 'Outlined.QualityHigh' :
              (this.quality > 40 ? 'Outlined.QualityMedium' : 'Outlined.QualityLow'),
            min: 1,
            max: 100,
            steps: 98,
            valueSuffix: ' %',
            decimals: 0,
            behaveAsContainer: false,
            containerColor: this.colors.surfaceContainerLow,
            onValue: (v: number) => {
              this.live = v;
            },
            onFinished: () => {
              if (!isNaN(this.live)) {
                this.remember();
                this.quality = Math.round(this.live);
                this.live = NaN;
                this.scheduleRender();
              }
            }
          })
        }
        .width('100%')
        .padding({ bottom: 6 })
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
      }

      FormatSelector({
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          this.remember();
          this.format = f;
          this.scheduleRender();
        }
      })
    }
    .width('100%')
  }

  previewSize(): number[] {
    const maxW = (AppStorage.get<number>('screenWidthVp') ?? 360) - 40 - 16;
    if (!this.result) {
      return [maxW, PREVIEW_H];
    }
    const s = this.result.getImageInfoSync().size;
    const ar = s.width / Math.max(1, s.height);
    let h = PREVIEW_H;
    let w = h * ar;
    if (w > maxW) {
      w = maxW;
      h = w / ar;
    }
    return [w, h];
  }

  @Builder
  Preview() {
    Stack() {
      if (!previewsEnabled() && !this.loading) {
        // generatePreviews off: the combiner returns no preview, ImageContainer shows the BadImageWidget
        BadImageWidget()
      } else if (this.result) {
        Column() {
          Image(this.result)
            .width(this.previewSize()[0])
            .height(this.previewSize()[1])
            .objectFit(ImageFit.Contain)
            .borderRadius(12)
        }
        .padding(8)
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
      }
      if (this.loading) {
        LoadingProgress().width(56).height(56).color(this.colors.primary).zIndex(1)
      }
    }
    .width('100%')
    .height(PREVIEW_H + 16)
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.loading ? tr('loading') :
            (this.byteSize > 0 ? `${tr('size', humanSize(this.byteSize))}` : tr('image_stitching')),
          collapse: this.collapse, emoji: ''
        })

        Stack({ alignContent: Alignment.Top }) {
          Scroll(this.scroller) {
            Column() {
              Column().height(PREVIEW_H + 16 + 40)
              this.Controls()
            }
            .padding({ left: 20, right: 20, bottom: 100 })
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
          .onDidScroll(() => {
            this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
          })

          // the preview stays above the scrolling controls (ImageContainer, imageInside)
          Column() {
            this.Preview()
          }
          .padding({ left: 20, right: 20 })
          .margin({ top: 20 })
          .hitTestBehavior(HitTestMode.Transparent)
          .zIndex(1)
        }
        .layoutWeight(1)
        .width('100%')

        Row() {
          ShareActions({
            canShare: this.result !== undefined,
            onShare: () => {
              this.share();
            },
            onCopy: async () => {
              try {
                this.startProgress();
                this.busy = true;
                const pm = await combineImages(this.sources(), this.params.copy(), this.params.outputScale,
                  this.progressStep(), runAutoStitch);
                this.busy = false;
                await copyImageToClipboard(pm);
                toasts.showToast({ message: tr('copied') });
              } catch (e) {
                this.busy = false;
              }
            },
            prepareEdit: () => this.cacheCurrent()
          })
          if (this.result) {
            this.TopIcon('Outlined.ZoomIn', tr('zoom'), () => true, () => {
              this.showZoom = true;
            })
          }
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
          .borderRadius(Sh.sRadius(Sh.corner(16)))
          .backgroundColor(Sh.sBg(this.colors.tertiaryContainer))
          .drawModifier(Sh.shaped(Sh.corner(16), this.colors.tertiaryContainer, undefined, fabShadow()))
          .shadow(Sh.sShadow(fabShadow()))
          .margin({ right: 8 })
          .accessibilityText(tr('pick_image_alt'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
            TapGesture().onAction(() => this.onPickMore())))

          if (this.result) {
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
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ duration: 400 }).onAction(() => {
                openOneTimeSave(() => this.save(), false);
              }),
              TapGesture().onAction(() => {
                this.save();
              })))
          }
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
          pixelMap: this.result, onClose: () => {
            this.showZoom = false;
          }
        })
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
    }
    .width('100%')
    .height('100%')
  }
}
