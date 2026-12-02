import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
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
import { BLEND_NAMES, BLEND_SRC_OVER, blendSelectorEntries, toDrawingBlend } from '../common/Blending';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { IconBox } from '../components/IconBox';
import { NumField } from '../components/NumField';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { ZoomView } from '../components/ZoomView';
import { ImageReorderCarousel } from '../components/ImageReorderCarousel';
import { containerBorder, fabShadow } from '../common/Container';
import { byIndex } from '../components/Shapes';

// Position.entries order + fractions (CanvasUtils.drawBitmap)
const POSITION_KEYS: string[] = ['center', 'top_left', 'top_right', 'bottom_left', 'bottom_right', 'top_center',
  'center_right', 'bottom_center', 'center_left'];
const POSITION_X: number[] = [0.5, 0, 1, 0, 1, 0.5, 1, 0.5, 0];
const POSITION_Y: number[] = [0.5, 0, 0, 1, 1, 0, 0.5, 1, 0.5];
const POS_TOP_LEFT = 1;
const POS_CUSTOM = 9;
// StackImage.Scale
const SCALE_KEYS: string[] = ['none', 'fill', 'fit', 'fit_width', 'fit_height', 'crop'];
const SCALE_FIT = 2;

class StackLayer {
  uri: string = '';
  alpha: number = 1;
  blend: number = BLEND_SRC_OVER;
  position: number = POS_TOP_LEFT; // 0..8, POS_CUSTOM = offsets
  posX: number = 0;
  posY: number = 0;
  scale: number = SCALE_FIT;

  copy(): StackLayer {
    const l = new StackLayer();
    l.uri = this.uri;
    l.alpha = this.alpha;
    l.blend = this.blend;
    l.position = this.position;
    l.posX = this.posX;
    l.posY = this.posY;
    l.scale = this.scale;
    return l;
  }
}

class StackSnap {
  layers: StackLayer[] = [];
  sizeW: number = -1; // -1 = use size of first frame
  sizeH: number = -1;
  format: ImageFormatInfo = FORMATS[0];
  quality: number = 100;
}

async function scaledLayer(src: image.PixelMap, scale: number, w: number, h: number): Promise<image.PixelMap> {
  const s = src.getImageInfoSync().size;
  let tw = s.width;
  let th = s.height;
  if (scale === 1) {
    tw = w;
    th = h;
  } else if (scale === 2) {
    const k = Math.min(w / s.width, h / s.height);
    tw = s.width * k;
    th = s.height * k;
  } else if (scale === 3) {
    tw = w;
    th = s.height * w / s.width;
  } else if (scale === 4) {
    th = h;
    tw = s.width * h / s.height;
  } else if (scale === 5) {
    // CenterCrop(transparent): the image at its size centred on a w x h canvas
    const out = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
      size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
    });
    new drawing.Canvas(out).drawImage(src, Math.floor((w - s.width) / 2), Math.floor((h - s.height) / 2));
    return out;
  }
  if (scale === 0) {
    return src;
  }
  tw = Math.max(1, Math.round(tw));
  th = Math.max(1, Math.round(th));
  const out = await image.createPixelMap(new ArrayBuffer(tw * th * 4), {
    size: { width: tw, height: th }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
  });
  const r: common2D.Rect = { left: 0, top: 0, right: tw, bottom: th };
  new drawing.Canvas(out).drawImageRect(src, r, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
  return out;
}

@ComponentV2
export struct StackTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local images: Map<string, LoadedImage> = new Map<string, LoadedImage>();
  @Local layers: StackLayer[] = [];
  @Local sizeW: number = -1;
  @Local sizeH: number = -1;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local result?: image.PixelMap = undefined;
  @Local byteSize: number = 0;
  @Local loading: boolean = false;
  @Local collapse: number = 0;
  @Local expanded: boolean[] = [];
  @Local undoStack: StackSnap[] = [];
  @Local redoStack: StackSnap[] = [];
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local showZoom: boolean = false;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private renderTimer: number = -1;
  private renderId: number = 0;
  private liveAlpha: number = -1;
  private liveQuality: number = 0;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.syncUris();
  }

  @Monitor('uris')
  onUris(): void {
    this.syncUris();
  }

  // keep the settings of layers whose uri is still there (updateUris / addUrisToEnd / reorder)
  async syncUris(): Promise<void> {
    const old = this.layers;
    const next: StackLayer[] = this.uris.map((u: string) => {
      const found = old.find((l: StackLayer) => l.uri === u);
      if (found) {
        return found;
      }
      const l = new StackLayer();
      l.uri = u;
      return l;
    });
    for (const u of this.uris) {
      if (!this.images.has(u)) {
        try {
          this.images.set(u, await loadImage(u));
        } catch (e) {
          toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
        }
      }
    }
    this.layers = next.filter((l: StackLayer) => this.images.has(l.uri));
    this.expanded = this.layers.map(() => true);
    this.scheduleRender();
  }

  snap(): StackSnap {
    const s = new StackSnap();
    s.layers = this.layers.map((l: StackLayer) => l.copy());
    s.sizeW = this.sizeW;
    s.sizeH = this.sizeH;
    s.format = this.format;
    s.quality = this.quality;
    return s;
  }

  remember(): void {
    this.undoStack = this.undoStack.concat([this.snap()]);
    this.redoStack = [];
    markChanged(true);
  }

  restore(s: StackSnap): void {
    this.layers = s.layers.map((l: StackLayer) => l.copy());
    this.sizeW = s.sizeW;
    this.sizeH = s.sizeH;
    this.format = s.format;
    this.quality = s.quality;
    const list = this.layers.map((l: StackLayer) => l.uri);
    if (list.join('|') !== this.uris.join('|')) {
      this.onUrisChanged(list);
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

  updateLayer(i: number, l: StackLayer, record: boolean = true): void {
    if (record) {
      this.remember();
    }
    const list = this.layers.slice();
    list[i] = l;
    this.layers = list;
    this.scheduleRender();
  }

  scheduleRender(): void {
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    this.loading = true;
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      const pm = await this.stack();
      if (id !== this.renderId) {
        return;
      }
      this.result = pm;
      if (pm) {
        autoContentColors(pm);
        try {
          const data = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100);
          this.byteSize = data.byteLength;
        } catch (e) {
        }
      }
      this.loading = false;
    }, 300);
  }

  resultSize(): number[] {
    if (this.sizeW > 0 && this.sizeH > 0) {
      return [this.sizeW, this.sizeH];
    }
    const first = this.layers.length > 0 ? this.images.get(this.layers[0].uri) : undefined;
    return first ? [first.width, first.height] : [0, 0];
  }

  // AndroidImageStacker.stackImages
  async stack(): Promise<image.PixelMap | undefined> {
    const size = this.resultSize();
    const w = size[0];
    const h = size[1];
    if (w <= 0 || h <= 0) {
      return undefined;
    }
    const out = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
      size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true
    });
    const canvas = new drawing.Canvas(out);
    for (const l of this.layers) {
      const img = this.images.get(l.uri);
      if (!img?.pixelMap) {
        continue;
      }
      const pm = await scaledLayer(img.pixelMap, l.scale, w, h);
      const s = pm.getImageInfoSync().size;
      const fx = l.position === POS_CUSTOM ? Math.max(0, Math.min(1, l.posX)) : POSITION_X[l.position];
      const fy = l.position === POS_CUSTOM ? Math.max(0, Math.min(1, l.posY)) : POSITION_Y[l.position];
      const brush = new drawing.Brush();
      brush.setAlpha(Math.round(l.alpha * 255));
      brush.setBlendMode(toDrawingBlend(l.blend));
      canvas.attachBrush(brush);
      canvas.drawImage(pm, (w - s.width) * fx, (h - s.height) * fy,
        new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
      canvas.detachBrush();
    }
    return out;
  }

  async output(): Promise<ArrayBuffer> {
    const pm = this.result ?? await this.stack();
    return encodeFormat(pm!, this.format, this.format.canChangeQuality ? this.quality : 100);
  }

  outName(data?: ArrayBuffer): string {
    const size = this.resultSize();
    const t = SaveTarget.of('', size[0], size[1], this.format.ext);
    if (data) {
      t.data = new Uint8Array(data);
    }
    return constructImageFilename(t);
  }

  async save(): Promise<void> {
    if (this.layers.length === 0) {
      return;
    }
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    this.progress = new SaveProgress();
    this.progress.onProgress = (done: number, total: number) => {
      this.busy = true;
      this.saveDone = done;
      this.saveTotal = total;
    };
    try {
      const n = await saveManyWithProgress(ctx, [this.outName()], () => this.output(), this.progress);
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  async cacheCurrent(): Promise<string[]> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const data = await this.output();
    return [writeCache(ctx, this.outName(data), data)];
  }

  async share(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    try {
      this.busy = true;
      this.saveTotal = 0;
      const uris = await this.cacheCurrent();
      this.busy = false;
      await shareUris(ctx, uris, this.format.mime);
    } catch (e) {
      this.busy = false;
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async addImages(): Promise<void> {
    const res = await pickImages(50);
    if (res.length > 0) {
      this.remember();
      this.onUrisChanged(this.uris.concat(res));
    }
  }

  removeAt(i: number): void {
    this.remember();
    this.onUrisChanged(this.uris.filter((_u: string, k: number) => k !== i));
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
  LayerItem(l: StackLayer, i: number) {
    Column() {
      Row() {
        if (this.layers.length > 2) {
          this.TopIcon('Outlined.RemoveCircle', tr('remove'), () => true, () => this.removeAt(i))
        }
        Stack() {
          Image(l.uri).width(112).height(56).objectFit(ImageFit.Cover)
          Column().width(112).height(56).backgroundColor(mixColors(this.colors.surfaceContainer, '#00000000', 0.3))
            .opacity(0.3).zIndex(1)
          Text(`${i + 1}`).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.colors.onSurface).zIndex(2)
        }
        .width(112)
        .height(56)
        .borderRadius(8)
        .clip(true)
        .margin({ left: 16, top: 8, bottom: 8 })

        Blank()
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
            .rotate({ angle: this.expanded[i] ? 180 : 0 })
        }
        .width(44)
        .height(44)
        .backgroundColor(Color.Transparent)
        .accessibilityText('Expand')
        .onClick(() => {
          const e = this.expanded.slice();
          e[i] = !e[i];
          this.expanded = e;
        })
      }
      .width('100%')

      if (this.expanded[i]) {
        Column({ space: 4 }) {
          EnhancedSliderItem({
            value: l.alpha,
            title: tr('paint_alpha'),
            icon: 'Rounded.Opacity',
            min: 0,
            max: 1,
            decimals: 2,
            containerColor: this.colors.surfaceContainerLow,
            radius: { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 },
            onValue: (v: number) => {
              this.liveAlpha = Math.round(v * 100) / 100;
            },
            onFinished: () => {
              if (this.liveAlpha >= 0) {
                const n = l.copy();
                n.alpha = this.liveAlpha;
                this.liveAlpha = -1;
                this.updateLayer(i, n);
              }
            }
          })
          Column() {
            DataSelector({
              title: tr('overlay_mode'),
              icon: 'Outlined.Layers',
              entries: blendSelectorEntries().map((b: number) => BLEND_NAMES[b]),
              selected: blendSelectorEntries().indexOf(l.blend),
              spanCount: 2,
              onSelect: (k: number) => {
                const n = l.copy();
                n.blend = blendSelectorEntries()[k];
                this.updateLayer(i, n);
              }
            })
          }
          .padding(8)
          .borderRadius(4)
          .backgroundColor(this.colors.surfaceContainerLow)

          Column() {
            DataSelector({
              title: tr('position'),
              icon: 'Outlined.Place',
              entries: POSITION_KEYS.map((k: string) => tr(k)).concat([tr('custom')]),
              selected: l.position,
              spanCount: 2,
              onSelect: (k: number) => {
                const n = l.copy();
                n.position = k;
                this.updateLayer(i, n);
              }
            })
          }
          .padding(8)
          .borderRadius(4)
          .backgroundColor(this.colors.surfaceContainerLow)

          if (l.position === POS_CUSTOM) {
            EnhancedSliderItem({
              value: l.posX,
              title: tr('offset_x'),
              icon: 'Rounded.Percent',
              min: 0,
              max: 1,
              decimals: 2,
              containerColor: this.colors.surfaceContainerLow,
              radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
              onValue: (v: number) => {
                const n = l.copy();
                n.posX = Math.round(v * 100) / 100;
                this.updateLayer(i, n, false);
              }
            })
            EnhancedSliderItem({
              value: l.posY,
              title: tr('offset_y'),
              icon: 'Rounded.Percent',
              min: 0,
              max: 1,
              decimals: 2,
              containerColor: this.colors.surfaceContainerLow,
              radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
              onValue: (v: number) => {
                const n = l.copy();
                n.posY = Math.round(v * 100) / 100;
                this.updateLayer(i, n, false);
              }
            })
          }

          Column() {
            DataSelector({
              title: tr('scale'),
              icon: 'Outlined.PhotoSizeSelectLarge',
              entries: SCALE_KEYS.map((k: string) => tr(k)),
              selected: l.scale,
              spanCount: 1,
              onSelect: (k: number) => {
                const n = l.copy();
                n.scale = k;
                this.updateLayer(i, n);
              }
            })
          }
          .padding(8)
          .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
          .backgroundColor(this.colors.surfaceContainerLow)
        }
        .padding(8)
      }
    }
    .width('100%')
    .borderRadius(byIndex(i, this.layers.length))
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surface)
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      ImageReorderCarousel({
        uris: this.uris,
        onReorder: (list: string[]) => {
          this.remember();
          this.onUrisChanged(list);
        },
        onAdd: () => {
          this.addImages();
        },
        onRemoveAt: (i: number) => this.removeAt(i)
      })

      // StackingParamsSelector
      if (this.sizeW > 0 && this.sizeH > 0) {
        Row({ space: 4 }) {
          NumField({
            label: tr('width', ' '),
            value: this.sizeW,
            onValue: (v: number) => {
              this.remember();
              this.sizeW = Math.max(1, v);
              this.scheduleRender();
            }
          })
            .layoutWeight(1)
          NumField({
            label: tr('height', ' '),
            value: this.sizeH,
            onValue: (v: number) => {
              this.remember();
              this.sizeH = Math.max(1, v);
              this.scheduleRender();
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
      Row() {
        IconBox({ name: 'Outlined.PhotoSizeSelectLarge' })
        Column() {
          Text(tr('use_size_of_first_frame')).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(tr('use_size_of_first_frame_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        AppSwitch({ checked: this.sizeW <= 0 })
      }
      .width('100%')
      .padding(16)
      .borderRadius(Sh.sRadius(Sh.corner(24)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      .onClick(() => {
        this.remember();
        if (this.sizeW > 0) {
          this.sizeW = -1;
          this.sizeH = -1;
        } else {
          this.sizeW = 1000;
          this.sizeH = 1000;
        }
        this.scheduleRender();
      })

      Column() {
        Text(tr('images', this.layers.length))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding({ left: 16, right: 16, top: 16 })
          .alignSelf(ItemAlign.Start)
        Column({ space: 4 }) {
          ForEach(this.layers, (l: StackLayer, i: number) => {
            this.LayerItem(l, i)
          }, (l: StackLayer, i: number) => `${i}-${l.uri}-${l.alpha}-${l.blend}-${l.position}-${l.posX}-${l.posY}-` +
            `${l.scale}-${this.expanded[i]}-${this.layers.length}`)
          Row() {
            AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSurface })
            Text(tr('add_image')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
              .margin({ left: 8 })
          }
          .padding({ left: 16, right: 20, top: 10, bottom: 10 })
          .margin({ top: 4 })
          .borderRadius(20)
          .backgroundColor(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.5))
          .onClick(() => {
            this.addImages();
          })
        }
        .padding(8)
      }
      .width('100%')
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
              this.liveQuality = Math.round(v);
            },
            onFinished: () => {
              if (this.liveQuality > 0) {
                this.remember();
                this.quality = this.liveQuality;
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

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.byteSize > 0 ? `${tr('size', humanSize(this.byteSize))}` : tr('image_stacking'),
          collapse: this.collapse, emoji: ''
        }) {
          this.TopIcon('Outlined.ZoomIn', tr('zoom'), () => this.result !== undefined, () => {
            this.showZoom = true;
          })
        }

        Scroll(this.scroller) {
          Column() {
            Stack() {
              if (this.result) {
                Image(this.result).width('100%').height('100%').objectFit(ImageFit.Contain)
              }
              if (!previewsEnabled() && !this.loading) {
                BadImageWidget()
              }
              if (this.loading) {
                LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
              }
            }
            .width('100%')
            .height(240)
            .padding(4)
            .borderRadius(16)
            .backgroundColor(this.colors.surfaceContainerLow)
            .margin({ top: 20, bottom: 20 })

            this.Controls()
          }
          .padding({ left: 20, right: 20, bottom: 100 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })

        Row() {
          ShareActions({
            canShare: this.result !== undefined,
            onShare: () => {
              this.share();
            },
            onCopy: async () => {
              if (this.result) {
                await copyImageToClipboard(this.result);
                toasts.showToast({ message: tr('copied') });
              }
            },
            prepareEdit: () => this.cacheCurrent()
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
          .borderRadius(Sh.sRadius(Sh.corner(16)))
          .backgroundColor(Sh.sBg(this.colors.tertiaryContainer))
          .drawModifier(Sh.shaped(Sh.corner(16), this.colors.tertiaryContainer, undefined, fabShadow()))
          .shadow(Sh.sShadow(fabShadow()))
          .margin({ right: 8 })
          .accessibilityText(tr('pick_image_alt'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
            TapGesture().onAction(() => this.onPickMore())))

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
