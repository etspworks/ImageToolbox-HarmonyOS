// Photomosaic (73): port of feature/photomosaic PhotomosaicContent + PhotomosaicComponent (target pictures with
// a counter, tile pictures carousel, columns / colour blend / repeat distance / max tiles, format and quality,
// preview of the selected picture, compare, zoom, undo / redo, save, share). The mosaic is
// common/PhotomosaicEngine.ets (AndroidPhotomosaicMaker + AdaptiveTileLayout).
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { containerBorder } from '../common/Container';
import { encodeFormat, FORMATS, ImageFormatInfo } from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { pickImages } from '../common/Picker';
import { autoContentColors } from '../common/ContentColors';
import {
  createPhotomosaic, loadFitted, MAX_COLOR_BLEND, MAX_COLUMNS, MAX_OUTPUT_SIZE, MAX_REPEAT_DISTANCE, MAX_TILES,
  MIN_COLUMNS, MIN_TILES, MosaicProgress, PhotomosaicParams, PREVIEW_TARGET_SIZE
} from '../common/PhotomosaicEngine';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { FormatSelector } from '../components/FormatSelector';
import { QualitySelector } from '../components/PresetSelector';
import { ImageCounter } from '../components/ImageCounter';
import { ImageReorderCarousel } from '../components/ImageReorderCarousel';
import { CompareSheet } from '../components/CompareSheet';
import { ZoomView } from '../components/ZoomView';
import { PdfScaffold } from './pdf/PdfScaffold';

const R24: BorderRadiuses = { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 };

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

class Snapshot {
  tiles: string[] = [];
  params: PhotomosaicParams = new PhotomosaicParams();

  static of(tiles: string[], params: PhotomosaicParams): Snapshot {
    const s = new Snapshot();
    s.tiles = tiles.slice();
    s.params = params.copy();
    return s;
  }
}

@ComponentV2
export struct PhotomosaicTool {
  @Param initialUris: string[] = [];
  @Local uris: string[] = [];
  @Local selected: number = 0;
  @Local tileUris: string[] = [];
  @Local params: PhotomosaicParams = new PhotomosaicParams();
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local original?: image.PixelMap = undefined;
  @Local preview?: image.PixelMap = undefined;
  @Local loading: boolean = false;
  @Local haveChanges: boolean = false;
  @Local undoStack: Snapshot[] = [];
  @Local redoStack: Snapshot[] = [];
  @Local showCompare: boolean = false;
  @Local showZoom: boolean = false;
  @Local progressDone: number = 0;
  @Local progressTotal: number = 0;
  colors: ColorScheme = appSettings.colors;
  private gen: number = 0;
  private cancel: MosaicProgress = new MosaicProgress();
  private pending: Snapshot | undefined = undefined;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUris(this.initialUris);
    }
  }

  // setUris: new targets, the first one selected
  setUris(l: string[]): void {
    this.uris = l.filter((u: string, i: number) => l.indexOf(u) === i);
    this.selected = 0;
    this.loadSelected();
  }

  async loadSelected(): Promise<void> {
    if (this.uris.length === 0) {
      return;
    }
    this.loading = true;
    this.original = await loadFitted(this.uris[this.selected], PREVIEW_TARGET_SIZE);
    autoContentColors(this.original);
    this.render();
  }

  // the preview: the selected picture as a mosaic (preview sizes)
  async render(): Promise<void> {
    const id = ++this.gen;
    if (this.original === undefined || this.tileUris.length === 0) {
      this.preview = undefined;
      this.loading = false;
      return;
    }
    this.loading = true;
    const pr = new MosaicProgress();
    const out = await createPhotomosaic(this.original, this.tileUris, this.params, true, pr);
    if (id !== this.gen) {
      return;
    }
    this.preview = out;
    this.loading = false;
  }

  current(): Snapshot {
    return Snapshot.of(this.tileUris, this.params);
  }

  commit(before: Snapshot): void {
    this.undoStack = this.undoStack.concat([before]);
    this.redoStack = [];
    this.haveChanges = true;
    this.render();
  }

  updateParams(p: PhotomosaicParams): void {
    if (p.equals(this.params)) {
      return;
    }
    const before = this.current();
    this.params = p;
    this.commit(before);
  }

  setTiles(l: string[]): void {
    const before = this.current();
    this.tileUris = l;
    this.commit(before);
  }

  async addTiles(): Promise<void> {
    const l = await pickImages(500);
    if (l.length > 0) {
      const all = this.tileUris.concat(l);
      this.setTiles(all.filter((u: string, i: number) => all.indexOf(u) === i));
    }
  }

  apply(s: Snapshot): void {
    this.tileUris = s.tiles.slice();
    this.params = s.params.copy();
    this.render();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    this.redoStack = this.redoStack.concat([this.current()]);
    const s = this.undoStack[this.undoStack.length - 1];
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.apply(s);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    this.undoStack = this.undoStack.concat([this.current()]);
    const s = this.redoStack[this.redoStack.length - 1];
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(s);
  }

  async pick(): Promise<void> {
    const l = await pickImages(100);
    if (l.length > 0) {
      this.setUris(l);
    }
  }

  // save / share: every target as a full-size mosaic in the chosen format
  async produce(): Promise<string[]> {
    this.cancel = new MosaicProgress();
    const dir = `${ctx().cacheDir}/mosaic`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
    const out: string[] = [];
    this.progressTotal = this.uris.length;
    for (let i = 0; i < this.uris.length; i++) {
      this.progressDone = i;
      const target = await loadFitted(this.uris[i], MAX_OUTPUT_SIZE);
      if (target === undefined) {
        continue;
      }
      const pm = await createPhotomosaic(target, this.tileUris, this.params, false, this.cancel);
      if (this.cancel.cancelled) {
        return [];
      }
      if (pm === undefined) {
        continue;
      }
      const info = pm.getImageInfoSync();
      const data = await encodeFormat(pm, this.format, this.quality);
      pm.release();
      target.release();
      const st = SaveTarget.of(this.uris[i], info.size.width, info.size.height, this.format.ext,
        this.uris.length > 1 ? i + 1 : -1);
      st.data = new Uint8Array(data);
      const path = `${dir}/${constructImageFilename(st)}`;
      const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, data);
      fs.closeSync(f);
      out.push(path);
    }
    this.progressDone = this.uris.length;
    return out;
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

  @Builder
  Preview() {
    Column() {
      Stack() {
        if (this.tileUris.length === 0) {
          if (this.original !== undefined) {
            Image(this.original).width('100%').objectFit(ImageFit.Contain).borderRadius(12)
          }
        } else if (this.preview !== undefined) {
          Image(this.preview).width('100%').objectFit(ImageFit.Contain).borderRadius(12)
        }
        if (!previewsEnabled() && !this.loading) {
          BadImageWidget()
        }
        if (this.loading) {
          LoadingProgress().width(56).height(56).color(this.colors.primary)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 120 })
      .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
        // detectSwipes: right = previous picture, left = next one
        if (this.uris.length < 2) {
          return;
        }
        if (e.offsetX > 60 && this.selected > 0) {
          this.selected--;
          this.loadSelected();
        } else if (e.offsetX < -60 && this.selected < this.uris.length - 1) {
          this.selected++;
          this.loadSelected();
        }
      }))
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 20 })
  }

  @Builder
  TopActions() {
    if (this.preview !== undefined) {
      this.IconBtn('Outlined.Compare', tr('compare'), () => true, () => {
        this.showCompare = true;
      })
      this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => true, () => {
        this.showZoom = true;
      })
    }
  }

  @Builder
  Slider(title: string, icon: string, value: () => number, min: number, max: number, steps: number, suffix: string,
    set: (p: PhotomosaicParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      steps: steps,
      decimals: 0,
      valueSuffix: suffix,
      radius: R24,
      onValue: (v: number) => {
        // onValueChange = {}: the slider follows the finger, the mosaic waits for the release
        if (this.pending === undefined) {
          this.pending = this.current();
        }
        const p = this.params.copy();
        set(p, v);
        this.params = p;
      },
      onFinished: () => {
        if (this.pending !== undefined) {
          const before = this.pending;
          this.pending = undefined;
          if (!before.params.equals(this.params)) {
            this.commit(before);
          }
        }
      }
    })
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      if (this.uris.length > 1) {
        ImageCounter({
          uris: this.uris,
          selected: this.selected,
          onSelect: (i: number) => {
            this.selected = i;
            this.loadSelected();
          },
          onRemove: (i: number) => {
            this.uris = this.uris.filter((_u: string, k: number) => k !== i);
            this.selected = Math.min(this.selected, this.uris.length - 1);
            this.loadSelected();
          }
        })
      }
      if (this.tileUris.length === 0) {
        // PreferenceItem: Tiles, empty subtitle, ViewQuilt + MiniEdit
        Row() {
          IconBox({ name: 'TwoTone.ViewQuilt' })
          Column() {
            Text(tr('photomosaic_tiles')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(tr('photomosaic_tiles_empty_sub'))
              .fontSize(12)
              .fontColor(this.colors.onSurface)
              .opacity(0.5)
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 16, right: 8 })

          AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
        }
        .width('100%')
        .padding(16)
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
        .onClick(() => {
          this.addTiles();
        })
      } else {
        ImageReorderCarousel({
          uris: this.tileUris,
          title: tr('photomosaic_tiles'),
          minimum: 1,
          onReorder: (l: string[]) => this.setTiles(l),
          onAdd: () => {
            this.addTiles();
          },
          onRemoveAt: (i: number) => this.setTiles(this.tileUris.filter((_u: string, k: number) => k !== i))
        })
      }
      this.Slider(tr('photomosaic_columns'), 'Outlined.PhotoSizeSelectSmall', () => this.params.columns, MIN_COLUMNS,
        MAX_COLUMNS, MAX_COLUMNS - MIN_COLUMNS - 1, '', (p: PhotomosaicParams, v: number) => {
          p.columns = Math.round(v);
        })
      this.Slider(tr('photomosaic_color_blend'), 'Rounded.Opacity', () => Math.round(this.params.colorBlend * 100), 0,
        MAX_COLOR_BLEND * 100, 0, '%', (p: PhotomosaicParams, v: number) => {
          p.colorBlend = Math.round(v) / 100;
        })
      this.Slider(tr('photomosaic_repeat_distance'), 'Rounded.RepeatOne', () => this.params.repeatDistance, 0,
        MAX_REPEAT_DISTANCE, MAX_REPEAT_DISTANCE - 1, '', (p: PhotomosaicParams, v: number) => {
          p.repeatDistance = Math.round(v);
        })
      this.Slider(tr('photomosaic_max_tiles'), 'Rounded.HashTag', () => this.params.maxTiles, MIN_TILES, MAX_TILES, 48,
        '', (p: PhotomosaicParams, v: number) => {
          p.maxTiles = Math.round(v / 10) * 10;
        })
      if (this.format.canChangeQuality) {
        QualitySelector({
          value: this.quality,
          onValueChange: (v: number) => {
            this.quality = Math.round(v);
          }
        })
      }
      FormatSelector({
        formats: FORMATS,
        selected: this.format,
        forceEnabled: true,
        onSelect: (f: ImageFormatInfo) => {
          this.format = f;
        }
      })
    }
    .width('100%')
  }

  @Builder
  BottomActions() {
    Row() {
      this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
      this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
    }
    .padding(2)
    .margin({ left: 4 })
    .borderRadius(28)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.preview,
      onClose: () => {
        this.showZoom = false;
      }
    })
  }

  build() {
    Stack() {
      PdfScaffold({
        title: tr('photomosaic'),
        noDataIcon: 'TwoTone.ViewQuilt',
        noDataText: tr('pick_image'),
        canShowScreenData: this.uris.length > 0,
        canSave: this.preview !== undefined,
        canShare: this.preview !== undefined,
        haveChanges: this.haveChanges,
        alwaysEmoji: false,
        secondaryIcon: 'Rounded.AddPhotoAlt',
        secondaryText: tr('pick_image_alt'),
        outputKind: 'image',
        outputMime: this.format.mime,
        progressDone: this.progressDone,
        progressTotal: this.progressTotal,
        onCancelRun: () => {
          this.cancel.cancelled = true;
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
        topActions: () => {
          this.TopActions()
        },
        bottomActions: () => {
          this.BottomActions()
        }
      })
      if (this.showCompare) {
        CompareSheet({
          before: this.original,
          after: this.preview,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover(this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })
  }
}
