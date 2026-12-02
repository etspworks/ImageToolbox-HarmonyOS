import { image } from '@kit.ImageKit';
import { drawing, common2D } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { LengthMetricsUnit } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import {
  copyImageToClipboard, encode, encodeFormat, FORMATS, ImageFormatInfo, loadImage, LoadedImage, SaveProgress,
  saveManyWithProgress, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { toasts } from '../common/Toast';
import { markChanged } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { EnhancedRangeSliderItem } from '../components/EnhancedRangeSlider';
import { IconBox } from '../components/IconBox';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { ImageCounter } from '../components/ImageCounter';
import { CompareSheet } from '../components/CompareSheet';
import { ZoomView } from '../components/ZoomView';
import { containerBorder, fabShadow } from '../common/Container';

// CutParams: vertical / horizontal PivotPair (fractions, 0..1 = no cut) + inverse flags
class CutParams {
  vs: number = 0;
  ve: number = 1;
  hs: number = 0;
  he: number = 1;
  vInv: boolean = false;
  hInv: boolean = false;
  format: ImageFormatInfo = FORMATS[0];
  quality: number = 100;

  copy(): CutParams {
    const p = new CutParams();
    p.vs = this.vs;
    p.ve = this.ve;
    p.hs = this.hs;
    p.he = this.he;
    p.vInv = this.vInv;
    p.hInv = this.hInv;
    p.format = this.format;
    p.quality = this.quality;
    return p;
  }

  same(o: CutParams): boolean {
    return this.vs === o.vs && this.ve === o.ve && this.hs === o.hs && this.he === o.he && this.vInv === o.vInv &&
      this.hInv === o.hInv && this.format === o.format && this.quality === o.quality;
  }
}

// PivotPair.toCutBounds: [start, end) in px, or undefined when the pair is 0..1 or empty
function cutBounds(s: number, e: number, size: number): number[] | undefined {
  if (s === 0 && e === 1) {
    return undefined;
  }
  const a = Math.round(s * size);
  const b = Math.round(e * size);
  return a >= 0 && b <= size && a < b ? [a, b] : undefined;
}

// kept [from, to) segments along one axis (AndroidImageCutter.cutVertically / cutHorizontally)
function keptSegments(len: number, b: number[] | undefined, inverse: boolean): number[][] {
  if (!b) {
    return [[0, len]];
  }
  if (inverse) {
    return [[b[0], b[1]]];
  }
  const res: number[][] = [];
  if (b[0] > 0) {
    res.push([0, b[0]]);
  }
  if (b[1] < len) {
    res.push([b[1], len]);
  }
  return res.length > 0 ? res : [[0, len]];
}

export async function cutImage(src: image.PixelMap, p: CutParams): Promise<image.PixelMap> {
  const size = src.getImageInfoSync().size;
  const cols = keptSegments(size.width, cutBounds(p.vs, p.ve, size.width), p.vInv);
  const rows = keptSegments(size.height, cutBounds(p.hs, p.he, size.height), p.hInv);
  let w = 0;
  cols.forEach((c: number[]) => {
    w += c[1] - c[0];
  });
  let h = 0;
  rows.forEach((r: number[]) => {
    h += r[1] - r[0];
  });
  const out = await image.createPixelMap(new ArrayBuffer(Math.max(1, w) * Math.max(1, h) * 4), {
    size: { width: Math.max(1, w), height: Math.max(1, h) }, pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  });
  const canvas = new drawing.Canvas(out);
  let y = 0;
  rows.forEach((r: number[]) => {
    let x = 0;
    cols.forEach((c: number[]) => {
      const s: common2D.Rect = { left: c[0], top: r[0], right: c[1], bottom: r[1] };
      const d: common2D.Rect = { left: x, top: y, right: x + c[1] - c[0], bottom: y + r[1] - r[0] };
      canvas.drawImageRectWithSrc(src, s, d);
      x += c[1] - c[0];
    });
    y += r[1] - r[0];
  });
  return out;
}

function rgba(hex: string, alpha: number = -1): string {
  const h = hex.replace('#', '');
  const v = parseInt(h, 16);
  const a = alpha >= 0 ? alpha : (h.length === 8 ? ((v >>> 24) & 255) / 255 : 1);
  return `rgba(${(v >>> 16) & 255},${(v >>> 8) & 255},${v & 255},${a})`;
}

// segments of the preview (fractions) for one axis (CutPreview.toPreviewSegments)
function previewSegments(s: number, e: number, inverse: boolean): number[][] {
  if (s === 0 && e === 1) {
    return [[0, 1]];
  }
  if (inverse) {
    return [[s, e]];
  }
  const res: number[][] = [];
  if (s > 0) {
    res.push([0, s]);
  }
  if (e < 1) {
    res.push([e, 1]);
  }
  return res;
}

@ComponentV2
export struct CutTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local images: LoadedImage[] = [];
  @Local index: number = 0;
  @Local params: CutParams = new CutParams();
  @Local undoStack: CutParams[] = [];
  @Local redoStack: CutParams[] = [];
  @Local collapse: number = 0;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local showCompare: boolean = false;
  @Local showZoom: boolean = false;
  @Local result?: image.PixelMap = undefined;
  @Local pw: number = 0;
  @Local ph: number = 0;
  @Local navBarHeight: number = 0;
  @Local dimCells: number[][] = [];
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  private liveQuality: number = 0;
  private dragBefore: CutParams | undefined = undefined;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.load();
  }

  @Monitor('uris')
  onUris(): void {
    this.load();
  }

  async load(): Promise<void> {
    const list: LoadedImage[] = [];
    for (const u of this.uris) {
      try {
        list.push(await loadImage(u));
      } catch (e) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    }
    this.images = list;
    this.index = Math.min(this.index, Math.max(0, list.length - 1));
    this.drawOverlay();
  }

  current(): LoadedImage | undefined {
    return this.images.length > 0 ? this.images[this.index] : undefined;
  }

  update(p: CutParams, record: boolean = true): void {
    if (p.same(this.params)) {
      return;
    }
    if (record) {
      this.undoStack = this.undoStack.concat([this.params]);
      this.redoStack = [];
    }
    this.params = p;
    markChanged(true);
    this.drawOverlay();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    this.redoStack = this.redoStack.concat([this.params]);
    this.params = this.undoStack[this.undoStack.length - 1];
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.drawOverlay();
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    this.undoStack = this.undoStack.concat([this.params]);
    this.params = this.redoStack[this.redoStack.length - 1];
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.drawOverlay();
  }

  // CutFrameBorder: dim everything, clear the kept rects, outline their inner edges (primary + primaryContainer dash)
  drawOverlay(): void {
    const c = this.ctx;
    const d = vp2px(1);
    const W = this.pw * d;
    const H = this.ph * d;
    c.clearRect(0, 0, W, H);
    const p = this.params;
    if ((p.vs === 0 && p.ve === 1) && (p.hs === 0 && p.he === 1)) {
      this.dimCells = [];
      return;
    }
    const xs = previewSegments(p.vs, p.ve, p.vInv);
    const ys = previewSegments(p.hs, p.he, p.hInv);
    // dim everything but the kept rects: cells of the grid made by all pivot lines
    const bx: number[] = [0, p.vs, p.ve, 1].sort((a: number, b: number) => a - b);
    const by: number[] = [0, p.hs, p.he, 1].sort((a: number, b: number) => a - b);
    const inSeg = (segs: number[][], a: number, b: number): boolean =>
    segs.some((s: number[]) => a >= s[0] - 0.0001 && b <= s[1] + 0.0001);
    const cells: number[][] = [];
    for (let i = 0; i < 3; i++) {
      for (let j = 0; j < 3; j++) {
        const x0 = bx[i];
        const x1 = bx[i + 1];
        const y0 = by[j];
        const y1 = by[j + 1];
        if (x1 <= x0 || y1 <= y0) {
          continue;
        }
        if (!(inSeg(xs, x0, x1) && inSeg(ys, y0, y1))) {
          cells.push([x0, y0, x1 - x0, y1 - y0]);
        }
      }
    }
    this.dimCells = cells;
    c.lineWidth = 1.5 * d;
    const near = (a: number, b: number): boolean => Math.abs(a - b) <= 0.001;
    const line = (x1: number, y1: number, x2: number, y2: number): void => {
      c.setLineDash([]);
      c.strokeStyle = rgba(this.colors.primary);
      c.beginPath();
      c.moveTo(x1, y1);
      c.lineTo(x2, y2);
      c.stroke();
      c.setLineDash([20, 20]);
      c.strokeStyle = rgba(this.colors.primaryContainer);
      c.beginPath();
      c.moveTo(x1, y1);
      c.lineTo(x2, y2);
      c.stroke();
    };
    xs.forEach((x: number[]) => {
      ys.forEach((y: number[]) => {
        if (x[1] - x[0] <= 0 || y[1] - y[0] <= 0) {
          return;
        }
        if (!near(y[0], 0)) {
          line(x[0] * W, y[0] * H, x[1] * W, y[0] * H);
        }
        if (!near(x[1], 1)) {
          line(x[1] * W, y[0] * H, x[1] * W, y[1] * H);
        }
        if (!near(y[1], 1)) {
          line(x[1] * W, y[1] * H, x[0] * W, y[1] * H);
        }
        if (!near(x[0], 0)) {
          line(x[0] * W, y[1] * H, x[0] * W, y[0] * H);
        }
      });
    });
    c.setLineDash([]);
  }

  async process(img: LoadedImage): Promise<ArrayBuffer> {
    const pm = await cutImage(img.pixelMap!, this.params);
    const data = await encodeFormat(pm, this.params.format, this.params.format.canChangeQuality ?
    this.params.quality : 100);
    pm.release();
    return data;
  }

  outName(img: LoadedImage, i: number): string {
    const size = this.cutSize(img);
    return constructImageFilename(SaveTarget.of(img.uri, size[0], size[1], this.params.format.ext, i + 1));
  }

  cutSize(img: LoadedImage): number[] {
    const p = this.params;
    const cols = keptSegments(img.width, cutBounds(p.vs, p.ve, img.width), p.vInv);
    const rows = keptSegments(img.height, cutBounds(p.hs, p.he, img.height), p.hInv);
    let w = 0;
    cols.forEach((c: number[]) => {
      w += c[1] - c[0];
    });
    let h = 0;
    rows.forEach((r: number[]) => {
      h += r[1] - r[0];
    });
    return [w, h];
  }

  async save(): Promise<void> {
    if (this.images.length === 0) {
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
      const n = await saveManyWithProgress(ctx, this.images.map((img: LoadedImage, i: number) => this.outName(img, i)),
        (i: number) => this.process(this.images[i]), this.progress, this.images.map((img: LoadedImage) => img.uri));
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  async cacheAll(): Promise<string[]> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    this.busy = true;
    this.saveTotal = 0;
    const res: string[] = [];
    try {
      for (let i = 0; i < this.images.length; i++) {
        res.push(writeCache(ctx, this.outName(this.images[i], i), await this.process(this.images[i])));
      }
    } finally {
      this.busy = false;
    }
    return res;
  }

  async share(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    try {
      const uris = await this.cacheAll();
      await shareUris(ctx, uris, this.params.format.mime);
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async copy(): Promise<void> {
    const img = this.current();
    if (!img) {
      return;
    }
    await copyImageToClipboard(await cutImage(img.pixelMap!, this.params));
    toasts.showToast({ message: tr('copied') });
  }

  async openResult(compare: boolean): Promise<void> {
    const img = this.current();
    if (!img) {
      return;
    }
    this.result = await cutImage(img.pixelMap!, this.params);
    if (compare) {
      this.showCompare = true;
    } else {
      this.showZoom = true;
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
  TopActions() {
    this.TopIcon('Outlined.Compare', tr('compare'), () => true, () => {
      this.openResult(true);
    })
    this.TopIcon('Outlined.ZoomIn', tr('zoom'), () => true, () => {
      this.openResult(false);
    })
  }

  @Builder
  InverseSwitch(sub: string, on: () => boolean, toggle: () => void) {
    Row() {
      IconBox({ name: 'Rounded.SelectInverse' })
      Column() {
        Text(tr('inverse_selection')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(12)
    .backgroundColor(this.colors.surface)
    .onClick(toggle)
  }

  @Builder
  VerticalInverse() {
    Column() {
      this.InverseSwitch(tr('inverse_vertical_selection_sub'), () => this.params.vInv, () => {
        const p = this.params.copy();
        p.vInv = !p.vInv;
        this.update(p);
      })
    }
    .padding({ left: 4, right: 4, bottom: 4 })
  }

  @Builder
  HorizontalInverse() {
    Column() {
      this.InverseSwitch(tr('inverse_horizontal_selection_sub'), () => this.params.hInv, () => {
        const p = this.params.copy();
        p.hInv = !p.hInv;
        this.update(p);
      })
    }
    .padding({ left: 4, right: 4, bottom: 4 })
  }

  @Builder
  Preview() {
    if (this.current()?.pixelMap) {
      Stack() {
        Image(this.current()!.pixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
        ForEach(this.dimCells, (cell: number[]) => {
          Column()
            .position({ x: `${cell[0] * 100}%`, y: `${cell[1] * 100}%` })
            .width(`${cell[2] * 100}%`)
            .height(`${cell[3] * 100}%`)
            .backgroundColor(this.colors.isDark ? '#80000000' : '#4D000000')
            .hitTestBehavior(HitTestMode.None)
            .zIndex(1)
        }, (cell: number[]) => cell.join(','))
        Canvas(this.ctx)
          .width('100%')
          .height('100%')
          .onReady(() => this.drawOverlay())
          .hitTestBehavior(HitTestMode.None)
          .zIndex(2)
      }
      // portrait AdaptiveLayoutScreen preview: about 210 vp high, never wider than the screen
      .width(Math.min(210 * this.current()!.width / Math.max(1, this.current()!.height), 320))
      .aspectRatio(this.current()!.width / Math.max(1, this.current()!.height))
      .borderRadius(12)
      .clip(true)
      .onAreaChange((_o: Area, n: Area) => {
        this.pw = Number(n.width);
        this.ph = Number(n.height);
        this.drawOverlay();
      })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 40 }).onActionEnd((e: GestureEvent) => {
        // detectSwipes: right = previous image, left = next
        if (this.images.length < 2) {
          return;
        }
        this.index = e.offsetX > 0 ? (this.index - 1 + this.images.length) % this.images.length :
          (this.index + 1) % this.images.length;
      }))
    }
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({ title: tr('image_cutting'), collapse: this.collapse, emoji: '' }) {
          this.TopActions()
        }

        Scroll(this.scroller) {
          Column() {
            Column() {
              this.Preview()
            }
            .padding(4)
            .borderRadius(16)
            .backgroundColor(this.colors.surfaceContainerLow)
            .margin({ top: 20, bottom: 20 })

            if (this.images.length > 1) {
              ImageCounter({
                uris: this.uris,
                selected: this.index,
                onSelect: (i: number) => {
                  this.index = i;
                },
                onRemove: (i: number) => {
                  this.onUrisChanged(this.uris.filter((_u: string, k: number) => k !== i));
                }
              })
                .margin({ bottom: 8 })
            }

            EnhancedRangeSliderItem({
              start: this.params.vs,
              end: this.params.ve,
              title: tr('vertical_pivot_line'),
              icon: 'Rounded.BorderVertical',
              containerColor: this.colors.surfaceContainerLow,
              onRange: (s: number, e: number) => {
                if (!this.dragBefore) {
                  this.dragBefore = this.params;
                }
                const p = this.params.copy();
                p.vs = s;
                p.ve = e;
                this.update(p, false);
              },
              onFinished: () => {
                if (this.dragBefore && !this.dragBefore.same(this.params)) {
                  this.undoStack = this.undoStack.concat([this.dragBefore]);
                  this.redoStack = [];
                }
                this.dragBefore = undefined;
              },
              additional: () => {
                this.VerticalInverse()
              }
            })
            EnhancedRangeSliderItem({
              start: this.params.hs,
              end: this.params.he,
              title: tr('horizontal_pivot_line'),
              icon: 'Rounded.BorderHorizontal',
              containerColor: this.colors.surfaceContainerLow,
              onRange: (s: number, e: number) => {
                if (!this.dragBefore) {
                  this.dragBefore = this.params;
                }
                const p = this.params.copy();
                p.hs = s;
                p.he = e;
                this.update(p, false);
              },
              onFinished: () => {
                if (this.dragBefore && !this.dragBefore.same(this.params)) {
                  this.undoStack = this.undoStack.concat([this.dragBefore]);
                  this.redoStack = [];
                }
                this.dragBefore = undefined;
              },
              additional: () => {
                this.HorizontalInverse()
              }
            })
              .margin({ top: 8 })

            // ImageFormatSelector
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
            onShare: () => {
              this.share();
            },
            onCopy: () => {
              this.copy();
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

      if (this.showCompare) {
        CompareSheet({
          before: this.current()?.pixelMap,
          after: this.result,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }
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
