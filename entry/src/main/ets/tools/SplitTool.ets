import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import {
  encode, encodeFormat, FORMATS, ImageFormatInfo, loadImage, LoadedImage, SaveProgress, saveManyWithProgress,
  shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { toasts } from '../common/Toast';
import { markChanged } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { IconBox } from '../components/IconBox';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { ImagePager, PreviewItem, UrisPreview } from '../components/UrisPreview';
import { containerBorder, fabShadow } from '../common/Container';

// SavableSplitParams kept by the ObjectSaver (DataStore key "fast_SavableSplitParams", JSON)
const K_SAVABLE = 'fast_SavableSplitParams';

class SplitParams {
  rows: number = 2;
  cols: number = 2;
  rowPct: number[] = [];
  colPct: number[] = [];
  format: ImageFormatInfo = FORMATS[0];
  quality: number = 100;

  copy(): SplitParams {
    const p = new SplitParams();
    p.rows = this.rows;
    p.cols = this.cols;
    p.rowPct = this.rowPct.slice();
    p.colPct = this.colPct.slice();
    p.format = this.format;
    p.quality = this.quality;
    return p;
  }

  same(o: SplitParams): boolean {
    return this.rows === o.rows && this.cols === o.cols && this.rowPct.join('/') === o.rowPct.join('/') &&
      this.colPct.join('/') === o.colPct.join('/') && this.format === o.format && this.quality === o.quality;
  }

  // SplitParams.withAspectRatio
  withAspectRatio(target: number): SplitParams {
    let bestRows = 1;
    let bestCols = 1;
    for (let r = 1; r <= this.rows; r++) {
      const tileH = 1 / r;
      const tileW = tileH * target;
      const c = Math.floor(1 / tileW);
      if (c >= 1 && c <= this.cols) {
        bestRows = r;
        bestCols = c;
      }
    }
    const p = this.copy();
    p.rows = bestRows;
    p.cols = bestCols;
    p.rowPct = even(bestRows);
    p.colPct = even(bestCols);
    return p;
  }
}

function even(n: number): number[] {
  const res: number[] = [];
  for (let i = 0; i < n - 1; i++) {
    res.push(1 / n);
  }
  let sum = 0;
  res.forEach((v: number) => {
    sum += v;
  });
  res.push(1 - sum);
  return res;
}

// roundToTwoDigits().toString(): 0.5 -> "0.5", 0.33 -> "0.33", 1 -> "1.0"
function twoDigits(v: number): string {
  const r = Math.round(v * 100) / 100;
  return Number.isInteger(r) ? `${r}.0` : `${r}`;
}

// AndroidImageSplitter.calculatePartSizes
function partSizes(total: number, pct: number[], count: number): number[] {
  if (pct.length === 0) {
    const part = Math.floor(total / count);
    const res: number[] = [];
    for (let i = 0; i < count; i++) {
      res.push(i === count - 1 ? total - part * (count - 1) : part);
    }
    return res;
  }
  let norm: number[] = pct.slice();
  if (pct.length < count) {
    let s = 0;
    pct.forEach((v: number) => {
      s += v;
    });
    const eq = (1 - s) / (count - pct.length);
    for (let i = pct.length; i < count; i++) {
      norm.push(eq);
    }
  } else if (pct.length > count) {
    norm = pct.slice(0, count);
  }
  let totalPct = 0;
  norm.forEach((v: number) => {
    totalPct += v;
  });
  const sizes = norm.map((p: number) => Math.trunc(total * (p / totalPct)));
  let sum = 0;
  sizes.forEach((v: number) => {
    sum += v;
  });
  if (sum !== total) {
    let head = 0;
    for (let i = 0; i < sizes.length - 1; i++) {
      head += sizes[i];
    }
    sizes[sizes.length - 1] = total - head;
  }
  return sizes;
}

async function cropOf(src: image.PixelMap, x: number, y: number, w: number, h: number): Promise<image.PixelMap> {
  const info = src.getImageInfoSync();
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const pm = await image.createPixelMap(buf, {
    size: { width: info.size.width, height: info.size.height },
    srcPixelFormat: info.pixelFormat,
    pixelFormat: info.pixelFormat,
    editable: true
  });
  await pm.crop({ x: x, y: y, size: { width: Math.max(1, w), height: Math.max(1, h) } });
  return pm;
}

// AndroidImageSplitter.split: rows first, then columns inside each row
export async function splitImage(src: image.PixelMap, p: SplitParams): Promise<image.PixelMap[]> {
  const size = src.getImageInfoSync().size;
  if (p.rows <= 1 && p.cols <= 1) {
    return [src];
  }
  const heights = p.rows <= 1 ? [size.height] : partSizes(size.height, p.rowPct, p.rows);
  const widths = p.cols <= 1 ? [size.width] : partSizes(size.width, p.colPct, p.cols);
  const res: image.PixelMap[] = [];
  let y = 0;
  for (let r = 0; r < heights.length; r++) {
    let x = 0;
    for (let c = 0; c < widths.length; c++) {
      res.push(await cropOf(src, x, y, widths[c], heights[r]));
      x += widths[c];
    }
    y += heights[r];
  }
  return res;
}

@ComponentV2
export struct SplitTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local img?: LoadedImage = undefined;
  @Local params: SplitParams = new SplitParams();
  @Local pieces: image.PixelMap[] = [];
  @Local names: string[] = [];
  @Local computing: boolean = false;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local collapse: number = 0;
  @Local aspectText: string = '';
  @Local rowText: string = '';
  @Local colText: string = '';
  @Local undoStack: SplitParams[] = [];
  @Local redoStack: SplitParams[] = [];
  @Local pagerAt: number = -1;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private computeTimer: number = -1;
  private computeId: number = 0;
  private liveRows: number = 0;
  private liveCols: number = 0;
  private liveQuality: number = 0;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    try {
      const saved = JSON.parse(appSettings.getStr(K_SAVABLE, '{}')) as Record<string, number>;
      if (saved['rowsCount'] !== undefined) {
        this.params.rows = Math.max(1, Math.min(20, saved['rowsCount']));
      }
      if (saved['columnsCount'] !== undefined) {
        this.params.cols = Math.max(1, Math.min(20, saved['columnsCount']));
      }
    } catch (e) {
    }
    this.load();
  }

  @Monitor('uris')
  onUris(): void {
    this.load();
  }

  async load(): Promise<void> {
    if (this.uris.length === 0) {
      return;
    }
    try {
      this.img = await loadImage(this.uris[0]);
      this.undoStack = [];
      this.redoStack = [];
      markChanged(false);
      this.recompute();
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  recompute(): void {
    if (this.computeTimer >= 0) {
      clearTimeout(this.computeTimer);
    }
    this.computing = true;
    const id = ++this.computeId;
    this.computeTimer = setTimeout(async () => {
      this.computeTimer = -1;
      if (!this.img?.pixelMap) {
        return;
      }
      const res = await splitImage(this.img.pixelMap, this.params);
      if (id !== this.computeId) {
        return;
      }
      this.pieces = res;
      this.names = res.map((pm: image.PixelMap) => {
        const s = pm.getImageInfoSync().size;
        return constructImageFilename(SaveTarget.of('share', s.width, s.height, this.params.format.ext));
      });
      this.computing = false;
    }, 300);
  }

  update(p: SplitParams): void {
    if (p.same(this.params)) {
      return;
    }
    this.undoStack = this.undoStack.concat([this.params]);
    this.redoStack = [];
    this.apply(p);
    markChanged(true);
  }

  apply(p: SplitParams): void {
    const countsChanged = p.rows !== this.params.rows || p.cols !== this.params.cols;
    this.params = p;
    appSettings.put(K_SAVABLE, `{"rowsCount":${p.rows},"columnsCount":${p.cols}}`);
    if (countsChanged) {
      this.rowText = p.rowPct.length > 0 ? p.rowPct.slice(0, p.rows).map((v: number) => twoDigits(v)).join('/') : '';
      this.colText = p.colPct.length > 0 ? p.colPct.slice(0, p.cols).map((v: number) => twoDigits(v)).join('/') : '';
    }
    this.recompute();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const prev = this.undoStack[this.undoStack.length - 1];
    this.redoStack = this.redoStack.concat([this.params]);
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.apply(prev);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const next = this.redoStack[this.redoStack.length - 1];
    this.undoStack = this.undoStack.concat([this.params]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(next);
  }

  parsePct(text: string): number[] {
    const res: number[] = [];
    text.split('/').forEach((s: string) => {
      const v = parseFloat(s);
      if (!isNaN(v) && s.trim().length > 0) {
        res.push(v);
      }
    });
    return res;
  }

  async encodePiece(i: number): Promise<ArrayBuffer> {
    return encodeFormat(this.pieces[i], this.params.format, this.params.format.canChangeQuality ?
    this.params.quality : 100);
  }

  async cacheAll(): Promise<string[]> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const res: string[] = [];
    for (let i = 0; i < this.pieces.length; i++) {
      res.push(writeCache(ctx, this.names[i] ?? `split_${i}.${this.params.format.ext}`, await this.encodePiece(i)));
    }
    return res;
  }

  async save(): Promise<void> {
    if (this.pieces.length === 0) {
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
      const names = this.pieces.map((pm: image.PixelMap, i: number) => {
        const s = pm.getImageInfoSync().size;
        return constructImageFilename(SaveTarget.of(this.names[i] ?? '', s.width, s.height, this.params.format.ext,
          i + 1));
      });
      const n = await saveManyWithProgress(ctx, names, (i: number) => this.encodePiece(i), this.progress);
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  async share(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    try {
      this.busy = true;
      this.saveTotal = 0;
      const uris = await this.cacheAll();
      this.busy = false;
      await shareUris(ctx, uris, this.params.format.mime);
    } catch (e) {
      this.busy = false;
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  items(): PreviewItem[] {
    return this.pieces.map((pm: image.PixelMap, i: number) => new PreviewItem(pm, '', this.names[i] ?? ''));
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
  TitleRow(icon: string, title: string) {
    Row() {
      IconBox({ name: icon })
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .margin({ left: 12 })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 4 })
  }

  @Builder
  Field(value: () => string, hint: string, label: string, onText: (v: string) => void) {
    TextInput({ text: value(), placeholder: label.length > 0 ? label : hint })
      .fontColor(this.colors.onSurface)
      .placeholderColor(this.colors.onSurfaceVariant)
      .backgroundColor(this.colors.surfaceContainerHigh)
      .borderRadius(12)
      .height(56)
      .margin(12)
      .onChange((v: string) => onText(v))
  }

  @Builder
  Controls() {
    Column() {
      // Compute percents: aspect ratio field with a confirm button
      Column() {
        this.TitleRow('Rounded.Percent', tr('compute_percents'))
        Row() {
          TextInput({ text: this.aspectText, placeholder: tr('aspect_ratio') })
            .type(InputType.NUMBER_DECIMAL)
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .backgroundColor(Color.Transparent)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.aspectText = v;
            })
          if ((parseFloat(this.aspectText.replace(',', '.')) || 0) > 0) {
            this.TopIcon('Outlined.CheckCircle', tr('ok'), () => true, () => {
              const v = parseFloat(this.aspectText.replace(',', '.'));
              this.update(this.params.withAspectRatio(v));
              this.aspectText = '';
            })
          }
        }
        .height(56)
        .margin(12)
        .padding({ right: 4 })
        .borderRadius(12)
        .backgroundColor(this.colors.surfaceContainerHigh)
      }
      .width('100%')
      .borderRadius({ topLeft: 24, topRight: 24, bottomLeft: 4, bottomRight: 4 })
      .backgroundColor(this.colors.surfaceContainerLow)

      Column() {
        EnhancedSliderItem({
          value: this.params.rows,
          title: tr('rows_count'),
          icon: 'Rounded.TableRows',
          min: 1,
          max: 20,
          steps: 18,
          decimals: 0,
          behaveAsContainer: false,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            this.liveRows = Math.round(v);
          },
          onFinished: () => {
            const p = this.params.copy();
            p.rows = this.liveRows > 0 ? this.liveRows : p.rows;
            this.update(p);
          }
        })
        if (this.params.rows > 1) {
          this.TitleRow('Rounded.Percent', tr('part_percents'))
          TextInput({ text: this.rowText, placeholder: even(this.params.rows).map((v: number) => twoDigits(v))
            .join('/') })
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .backgroundColor(this.colors.surfaceContainerHigh)
            .borderRadius(12)
            .height(56)
            .margin(12)
            .onChange((v: string) => {
              this.rowText = v;
              const p = this.params.copy();
              p.rowPct = this.parsePct(v);
              this.update(p);
            })
        }
      }
      .width('100%')
      .margin({ top: 4 })
      .borderRadius(4)
      .backgroundColor(this.colors.surfaceContainerLow)

      Column() {
        EnhancedSliderItem({
          value: this.params.cols,
          title: tr('columns_count'),
          icon: 'Rounded.ViewColumn',
          min: 1,
          max: 20,
          steps: 18,
          decimals: 0,
          behaveAsContainer: false,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            this.liveCols = Math.round(v);
          },
          onFinished: () => {
            const p = this.params.copy();
            p.cols = this.liveCols > 0 ? this.liveCols : p.cols;
            this.update(p);
          }
        })
        if (this.params.cols > 1) {
          this.TitleRow('Rounded.Percent', tr('part_percents'))
          TextInput({ text: this.colText, placeholder: even(this.params.cols).map((v: number) => twoDigits(v))
            .join('/') })
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .backgroundColor(this.colors.surfaceContainerHigh)
            .borderRadius(12)
            .height(56)
            .margin(12)
            .onChange((v: string) => {
              this.colText = v;
              const p = this.params.copy();
              p.colPct = this.parsePct(v);
              this.update(p);
            })
        }
      }
      .width('100%')
      .margin({ top: 4 })
      .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 24, bottomRight: 24 })
      .backgroundColor(this.colors.surfaceContainerLow)

      if (this.params.format.canChangeQuality) {
        Column() {
          EnhancedSliderItem({
            value: this.params.quality,
            title: tr('quality'),
            icon: this.params.quality > 80 ? 'Outlined.QualityHigh' :
              (this.params.quality > 40 ? 'Outlined.QualityMedium' : 'Outlined.QualityLow'),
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
              const p = this.params.copy();
              p.quality = this.liveQuality > 0 ? this.liveQuality : p.quality;
              this.update(p);
            }
          })
        }
        .width('100%')
        .margin({ top: 8 })
        .padding({ bottom: 6 })
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
      }

      FormatSelector({
        formats: FORMATS,
        selected: this.params.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          const p = this.params.copy();
          p.format = f;
          this.update(p);
        }
      })
        .margin({ top: 8 })
    }
    .width('100%')
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({ title: tr('image_splitting'), collapse: this.collapse, emoji: '' })

        Scroll(this.scroller) {
          Column() {
            if (this.img?.pixelMap) {
              // the original picture (max 200 vp high, container + 4 vp padding)
              Image(this.img.pixelMap)
                .height(200)
                .aspectRatio(this.img.width / Math.max(1, this.img.height))
                .objectFit(ImageFit.Contain)
                .borderRadius(12)
                .padding(4)
                .backgroundColor(this.colors.surfaceContainerLow)
                .borderRadius(16)
                .margin({ top: 20 })
            }
            Column() {
              UrisPreview({
                items: this.items(),
                loading: this.computing,
                onOpen: (i: number) => {
                  this.pagerAt = i;
                }
              })
            }
            .padding({ top: 24, bottom: 24 })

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

        // BottomButtonsBlock: share + undo/redo on the left, pick + save FABs
        Row() {
          ShareActions({
            withCopy: false,
            onShare: () => {
              this.share();
            },
            prepareEdit: () => this.cacheAll()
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
              openOneTimeSave(() => this.save());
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

      if (this.pagerAt >= 0) {
        ImagePager({
          items: this.items(),
          start: this.pagerAt,
          onClose: () => {
            this.pagerAt = -1;
          },
          onShare: async (i: number) => {
            const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
            const u = writeCache(ctx, this.names[i], await this.encodePiece(i));
            await shareUris(ctx, [u], this.params.format.mime);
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
