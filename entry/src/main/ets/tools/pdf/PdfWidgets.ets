// Ports used by the PDF tools: PageSelectionItem + PageInputDialog/PageInputField (PagesSelectionParser),
// PdfPagesRemoveGrid, PdfPagesRotationGrid, ImagesPreviewWithSelection over PDF pages, FileReorderVerticalList.
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme, hexAlpha } from '../../common/Theme';
import { AppIcon } from '../../components/AppIcon';
import { IconBox } from '../../components/IconBox';
import { TransparencyChecker } from '../../components/Checker';
import { ReorderMoveMenu } from '../../components/ReorderMoveMenu';
import { AlertOverlay } from '../../components/AlertOverlay';
import { ModalSheet } from '../../components/ModalSheet';
import { byIndex, CIRCLE, corner, sBg, sBorder, shaped, sRadius, sShadow } from '../../components/Shapes';
import { buttonShadow, containerBorder, motion } from '../../common/Container';
import { SORT_TYPES, sortUris } from '../../common/UriSort';
import { displayName, fileSizeOf, openDocument, renderPage } from '../../common/PdfOps';
import { humanSize } from './PdfScaffold';

// ------------------------------------------------------------------------------------------- parser

export function parsePageInput(input: string): number[] {
  const pages = new Set<number>();
  const re = /\d+(-\d+)?/g;
  let m: RegExpExecArray | null = re.exec(input);
  while (m !== null) {
    const parts = m[0].split('-').map((s: string) => parseInt(s)).filter((n: number) => !isNaN(n));
    if (parts.length === 1) {
      pages.add(parts[0] - 1);
    } else if (parts.length === 2 && parts[0] <= parts[1]) {
      for (let i = parts[0] - 1; i < parts[1]; i++) {
        pages.add(i);
      }
    }
    m = re.exec(input);
  }
  return Array.from(pages).sort((a: number, b: number) => a - b);
}

export function formatPageOutput(input: number[]): string {
  if (input.length === 0) {
    return '';
  }
  const pages = input.slice().sort((a: number, b: number) => a - b);
  const out: string[] = [];
  let start = pages[0];
  let prev = pages[0];
  for (let i = 1; i < pages.length; i++) {
    if (pages[i] !== prev + 1) {
      out.push(start === prev ? `${start + 1}` : `${start + 1}-${prev + 1}`);
      start = pages[i];
    }
    prev = pages[i];
  }
  out.push(start === prev ? `${start + 1}` : `${start + 1}-${prev + 1}`);
  return out.join(', ');
}

// page pictures of a PDF (PdfImageRequest), longer side maxSide px
export function loadPageThumbs(uri: string, maxSide: number): image.PixelMap[] {
  const out: image.PixelMap[] = [];
  try {
    const doc = openDocument(uri);
    for (let i = 0; i < doc.getPageCount(); i++) {
      out.push(renderPage(doc, i, maxSide));
    }
    doc.releaseDocument();
  } catch (e) {
  }
  return out;
}

export function toggleIn(list: number[], v: number): number[] {
  return list.indexOf(v) >= 0 ? list.filter((x: number) => x !== v) : list.concat([v]);
}

// ------------------------------------------------------------------------------------------- PageSwitcher

@Builder
function noSwitcherContent() {
}

// PageSwitcher: the page picture, a horizontal swipe goes to the next / previous page (wrapping round), and with
// more than one page an "n / N" badge (secondary, or outline colours with a VisibilityOff mark when the page is
// not among the active ones)
@ComponentV2
export struct PageSwitcher {
  @Param page: number = 0;
  @Param pageCount: number = 0;
  @Param activePages: number[] | undefined = undefined;
  @Event onPage: (p: number) => void = () => {
  };
  @BuilderParam content: () => void = noSwitcherContent;
  colors: ColorScheme = appSettings.colors;
  private dx: number = 0;

  isActive(): boolean {
    return this.activePages === undefined || this.activePages.indexOf(this.page) >= 0;
  }

  build() {
    Column() {
      Column() {
        this.content()
      }
      .flexShrink(1)
      .alignItems(HorizontalAlign.Center)
      .justifyContent(FlexAlign.Center)

      if (this.pageCount > 1) {
        Row() {
          Text(`${this.page + 1} / ${this.pageCount}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.isActive() ? this.colors.onSecondary : this.colors.outline)
            .padding({ left: 4, right: 4 })
            .constraintSize({ minWidth: 16 })
            .height(16)
            .textAlign(TextAlign.Center)
            .borderRadius(8)
            .backgroundColor(this.isActive() ? this.colors.secondary : this.colors.outlineVariant)
          if (!this.isActive()) {
            Row() {
              AppIcon({ name: 'Outlined.VisibilityOff', color: this.colors.outline, iconSize: 12 })
            }
            .width(16)
            .height(16)
            .margin({ left: 4 })
            .borderRadius(8)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.colors.outlineVariant)
            .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
          }
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .margin({ top: 6 })
      }
    }
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal })
        .onActionUpdate((e: GestureEvent) => {
          this.dx = e.offsetX;
        })
        .onActionEnd(() => {
          if (this.pageCount > 0) {
            this.onPage(this.dx > 0 ? (this.page - 1 + this.pageCount) % this.pageCount :
              (this.page + 1) % this.pageCount);
          }
          this.dx = 0;
        })
    )
  }
}

// ------------------------------------------------------------------------------------------- CropFrameBorder

// CropFrameBorder: black 30 % (night 50 %) over the page with the crop rect cleared, a 1.5 vp primary stroke and
// a dashed primaryContainer stroke over it (rememberAnimatedBorder: 20 / 20 px, phase 0..80 px a second)
@ComponentV2
export struct CropFrameBorder {
  @Param left: number = 0.1;
  @Param top: number = 0.1;
  @Param right: number = 0.9;
  @Param bottom: number = 0.9;
  colors: ColorScheme = appSettings.colors;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private w: number = 0;
  private h: number = 0;
  private phase: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.timer = setInterval(() => {
      this.phase = (this.phase + 80 / 30) % 80;
      this.draw();
    }, 33);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
    }
  }

  @Monitor('left', 'top', 'right', 'bottom')
  onRect(): void {
    this.draw();
  }

  draw(): void {
    const c = this.ctx;
    const w = this.w;
    const h = this.h;
    if (w <= 0 || h <= 0) {
      return;
    }
    c.clearRect(0, 0, w, h);
    const x = this.left * w;
    const y = this.top * h;
    const rw = (this.right - this.left) * w;
    const rh = (this.bottom - this.top) * h;
    c.fillStyle = appSettings.isDark() ? 'rgba(0,0,0,0.5)' : 'rgba(0,0,0,0.3)';
    c.fillRect(0, 0, w, y);
    c.fillRect(0, y + rh, w, h - y - rh);
    c.fillRect(0, y, x, rh);
    c.fillRect(x + rw, y, w - x - rw, rh);
    c.lineWidth = 1.5;
    c.setLineDash([]);
    c.strokeStyle = this.colors.primary;
    c.strokeRect(x, y, rw, rh);
    const d = px2vp(20);
    c.setLineDash([d, d]);
    c.lineDashOffset = -px2vp(this.phase);
    c.strokeStyle = this.colors.primaryContainer;
    c.strokeRect(x, y, rw, rh);
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .onAreaChange((_o: Area, n: Area) => {
        this.w = Number(n.width);
        this.h = Number(n.height);
        this.draw();
      })
      .onReady(() => this.draw())
      .hitTestBehavior(HitTestMode.Transparent)
  }
}

// ------------------------------------------------------------------------------------------- PageInputDialog

@ComponentV2
export struct PageInputDialog {
  @Param value: number[] = [];
  @Param pagesCount: number = 0;
  @Event onApply: (pages: number[]) => void = () => {
  };
  @Event onClose: () => void = () => {
  };
  @Local text: string = '';
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;
  private pages: number[] = [];

  aboutToAppear(): void {
    this.pages = this.value;
    this.text = formatPageOutput(this.value);
  }

  // PageInputField: RoundedTextField(label = custom_pages, multi-line) in a container
  @Builder
  Field() {
    Column() {
      Column() {
        Text(tr('custom_pages'))
          .fontSize(12)
          .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
          .margin({ left: 16, top: 8 })
        TextArea({ text: this.text })
          .fontSize(16)
          .fontColor(this.colors.onSurface)
          .backgroundColor(Color.Transparent)
          .padding({ left: 16, right: 16, top: 2, bottom: 10 })
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onChange((v: string) => {
            this.text = v;
            this.pages = parsePageInput(v);
          })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .borderRadius(sRadius(corner(16)))
      .border(sBorder({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline }))
      .backgroundColor(sBg(this.colors.surfaceContainerHighest))
      .drawModifier(shaped(corner(16), this.colors.surfaceContainerHighest,
        { width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline }))
    }
    .padding(8)
    .borderRadius(sRadius(corner(16)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(16), this.colors.surfaceContainerLow))
  }

  build() {
    AlertOverlay({
      icon: 'Rounded.Pages',
      title: tr('pages_selection'),
      confirmText: tr('apply'),
      dismissText: tr('close'),
      onConfirm: () => {
        this.onApply(this.pages.filter((p: number) => p < this.pagesCount));
        this.onClose();
      },
      onDismiss: () => this.onClose(),
      onDismissButton: () => this.onClose(),
      content: () => {
        this.Field()
      }
    })
  }
}

// PageSelectionItem: PreferenceItem(pages_selection, "All" / "1-3, 5" / "None", Pages, MiniEdit)
@ComponentV2
export struct PageSelectionItem {
  @Param value: number[] | undefined = undefined;
  @Param pageCount: number = 0;
  @Event onValueChange: (pages: number[]) => void = () => {
  };
  @Local showSelector: boolean = false;
  colors: ColorScheme = appSettings.colors;

  subtitle(): string {
    const v = this.value;
    if (v === undefined || v.length === 0) {
      return tr('none');
    }
    return v.length === this.pageCount ? tr('all') : formatPageOutput(v);
  }

  @Builder
  Dialog() {
    Column() {
      if (this.showSelector) {
        PageInputDialog({
          value: this.value ?? [],
          pagesCount: this.pageCount,
          onApply: (p: number[]) => this.onValueChange(p),
          onClose: () => {
            this.showSelector = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Row() {
      IconBox({ name: 'Rounded.Pages' })
      Column() {
        Text(tr('pages_selection')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(this.subtitle()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 16, right: 8 })

      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(corner(20)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(() => {
      this.showSelector = true;
    })
    .bindContentCover($$this.showSelector, this.Dialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}

// ------------------------------------------------------------------------------------------- page grids

// GridCells.Adaptive(150) inside the screen padding and the container: columns that fit
function adaptiveColumns(): number {
  const w = (AppStorage.get<number>('screenWidthVp') ?? 360) - 40 - 24;
  return Math.max(1, Math.floor((w + 8) / (150 + 8)));
}

// the grid wraps its rows of square tiles (a Grid without a height fills its max constraint)
function adaptiveGridHeight(count: number): number {
  const n = adaptiveColumns();
  const w = (AppStorage.get<number>('screenWidthVp') ?? 360) - 40 - 24;
  const cell = (w - (n - 1) * 8) / n;
  const rows = Math.ceil(count / n);
  const content = rows * cell + Math.max(0, rows - 1) * 8 + 24;
  return Math.min(content, (AppStorage.get<number>('screenHeightVp') ?? 800) * 0.7);
}

// width of a thumbnail shown 80vp high, kept between 60 and 120 like the source's widthIn
function thumbWidth(p: image.PixelMap | undefined): number {
  if (!p) {
    return 60;
  }
  try {
    const s = p.getImageInfoSync().size;
    return Math.min(120, Math.max(60, s.height > 0 ? 80 * s.width / s.height : 60));
  } catch (e) {
    return 60;
  }
}

export const GRID_REMOVE = 0;
export const GRID_ROTATE = 1;

@ComponentV2
export struct PdfPagesGrid {
  @Param mode: number = GRID_REMOVE;
  @Param thumbs: image.PixelMap[] = [];
  @Param marked: number[] = [];
  @Param rotations: number[] = [];
  @Param title: string = '';
  @Event onClickPage: (i: number) => void = () => {
  };
  @Event onClearAll: () => void = () => {
  };
  @Event onRotateAll: () => void = () => {
  };
  @Event onAuto: () => void = () => {
  };
  @Event onUpdatePages: (pages: number[]) => void = () => {
  };
  @Local showSelector: boolean = false;
  colors: ColorScheme = appSettings.colors;

  @Builder
  HeaderButton(icon: string, text: string, bg: string, fg: string, action: () => void) {
    Row() {
      AppIcon({ name: icon, color: fg, iconSize: 20 })
      Text(text).fontSize(14).fontWeight(FontWeight.Medium).fontColor(fg).margin({ left: 4 })
    }
    .height(30)
    .padding({ left: 8, right: 12 })
    .borderRadius(sRadius(CIRCLE))
    .backgroundColor(sBg(bg))
    .drawModifier(shaped(CIRCLE, bg, undefined, buttonShadow(0.5)))
    .shadow(sShadow(buttonShadow(0.5)))
    .margin({ left: 8 })
    .onClick(action)
  }

  @Builder
  Tile(i: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.mode === GRID_REMOVE) {
        // Modifier.padding(12 when marked) around the container: the tile shrinks inside its cell
        Column() {
          Stack() {
            // Picture with Modifier.transparencyChecker, ContentScale.Inside
            Stack() {
              TransparencyChecker().width('100%').height('100%')
              Image(this.thumbs[i]).width('100%').height('100%').objectFit(ImageFit.Contain)
            }
            .width('100%')
            .height('100%')
            .borderRadius(this.marked.indexOf(i) >= 0 ? 4 : 12)
            .clip(true)
            Column().width('100%').height('100%').backgroundColor(hexAlpha(this.colors.surfaceContainer, 0.6))
            Text(`${i + 1}`).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.colors.onSurface)
          }
          .width('100%')
          .height('100%')
          .padding(8)
          .borderRadius(this.marked.indexOf(i) >= 0 ? 8 : 16)
          .backgroundColor(this.colors.surface)
          .clip(true)
        }
        .width('100%')
        .height('100%')
        .padding(this.marked.indexOf(i) >= 0 ? 12 : 0)
        .animation({ duration: motion(200) })

        if (this.marked.indexOf(i) >= 0) {
          Row() {
            AppIcon({ name: 'Rounded.CheckCircle', color: this.colors.error })
          }
          .borderRadius(14)
          .backgroundColor(this.colors.errorContainer)
          .margin(6)
        } else {
          AppIcon({ name: 'Rounded.RadioButtonUnchecked', color: '#CCFFFFFF' }).margin(12)
        }
      } else {
        Stack() {
          // the checker is part of the picture, so it turns with it
          Stack() {
            TransparencyChecker().width('100%').height('100%')
            Image(this.thumbs[i]).width('100%').height('100%').objectFit(ImageFit.Contain)
          }
          .width('100%')
          .height('100%')
          .rotate({ angle: this.rotations[i] ?? 0 })
          .animation({ duration: motion(300), curve: Curve.EaseOut })
          Column().width('100%').height('100%').backgroundColor(hexAlpha(this.colors.surfaceContainer, 0.6))
          Text(`${i + 1}`).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.colors.onSurface)
        }
        .width('100%')
        .height('100%')
        .borderRadius(8)
        .clip(true)
        .padding(8)
        .backgroundColor(this.colors.surface)
      }
    }
    .width('100%')
    .aspectRatio(1)
    .borderRadius(16)
    .backgroundColor(this.mode === GRID_REMOVE ? this.colors.errorContainer : this.colors.surface)
    .onClick(() => this.onClickPage(i))
  }

  @Builder
  Dialog() {
    Column() {
      if (this.showSelector) {
        PageInputDialog({
          value: this.marked,
          pagesCount: this.thumbs.length,
          onApply: (p: number[]) => this.onUpdatePages(p),
          onClose: () => {
            this.showSelector = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  columns(): string {
    return new Array<string>(adaptiveColumns()).fill('1fr').join(' ');
  }

  gridHeight(): number {
    return adaptiveGridHeight(this.thumbs.length);
  }

  build() {
    Column() {
      Row() {
        Text(this.title.length > 0 ? this.title : tr(this.mode === GRID_REMOVE ? 'pages_selection' : 'pages'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
        if (this.mode === GRID_REMOVE) {
          this.HeaderButton('Rounded.Pages', tr('manually'), this.colors.surfaceContainerHigh,
            this.colors.onSurfaceVariant, () => {
              this.showSelector = true;
            })
        } else {
          this.HeaderButton('Rounded.AutoMode', tr('auto'), this.colors.secondaryContainer,
            this.colors.onSecondaryContainer, () => this.onAuto())
          this.HeaderButton('Rounded.RotateRight', tr('all'), this.colors.surfaceContainerHigh,
            this.colors.onSurfaceVariant, () => this.onRotateAll())
        }
        this.HeaderButton('Rounded.Restore', tr('reset'), this.colors.surface, this.colors.onSurface,
          () => this.onClearAll())
      }
      .width('100%')
      .padding({ top: 16, bottom: 8, left: 16, right: 8 })

      Grid() {
        ForEach(this.thumbs, (_p: image.PixelMap, i: number) => {
          GridItem() {
            this.Tile(i)
          }
        }, (_p: image.PixelMap, i: number) =>
        `${i}-${this.marked.indexOf(i) >= 0}-${this.rotations[i] ?? 0}-${this.thumbs.length}`)
      }
      .columnsTemplate(this.columns())
      .columnsGap(8)
      .rowsGap(8)
      .padding(12)
      .height(this.gridHeight())
      .scrollBar(BarState.Off)
      // nestedScroll to the PdfScaffold Scroll: an upward swipe first collapses the large title (exitUntilCollapsed)
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    }
    .width('100%')
    .borderRadius(sRadius(corner(24)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .bindContentCover($$this.showSelector, this.Dialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}

// ImagesPreviewWithSelection over PDF pages (portrait: rows of square tiles, horizontally scrolling)
@ComponentV2
export struct PdfPagesSelection {
  @Param thumbs: image.PixelMap[] = [];
  @Param selected: number[] = [];
  @Event onToggle: (i: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  rows(): number {
    const h = Math.min(130 * this.thumbs.length, 420);
    return Math.max(1, Math.floor((h - 40 + 8) / 128));
  }

  cell(): number {
    const h = Math.min(130 * this.thumbs.length, 420);
    const r = this.rows();
    return (h - 40 - 8 * (r - 1)) / r;
  }

  @Builder
  Tile(i: number, cell: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        Image(this.thumbs[i]).width('100%').height('100%').objectFit(ImageFit.Contain)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Color.White)
      .borderRadius(this.selected.indexOf(i) >= 0 ? 12 : 0)
      .clip(true)

      Column().width('100%').height('100%').backgroundColor('#52000000')
        .borderRadius(this.selected.indexOf(i) >= 0 ? 12 : 0)
      Text(`${i + 1}`)
        .fontSize(24)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .position({ x: '50%', y: '50%' })
        .translate({ x: '-50%', y: '-50%' })
      if (this.selected.indexOf(i) >= 0) {
        Row() {
          AppIcon({ name: 'Rounded.CheckCircle', color: this.colors.primary })
        }
        .margin(4)
        .borderRadius(14)
        .backgroundColor(this.colors.secondaryContainer)
      } else {
        AppIcon({ name: 'Rounded.RadioButtonUnchecked', color: '#B3FFFFFF' }).margin(6)
      }
    }
    .width(cell)
    .height(cell)
    .padding(this.selected.indexOf(i) >= 0 ? 10 : 0)
    .borderRadius(4)
    .clip(true)
    .backgroundColor(this.colors.secondaryContainer)
    .animation({ duration: motion(200) })
    .onClick(() => this.onToggle(i))
  }

  build() {
    Grid() {
      ForEach(this.thumbs, (_p: image.PixelMap, i: number) => {
        GridItem() {
          this.Tile(i, this.cell())
        }
      }, (_p: image.PixelMap, i: number) => `${i}-${this.selected.indexOf(i) >= 0}-${this.thumbs.length}`)
    }
    .rowsTemplate(new Array<string>(this.rows()).fill('1fr').join(' '))
    .rowsGap(8)
    .columnsGap(8)
    .padding(20)
    .width(this.gridWidth())
    .height(Math.min(130 * this.thumbs.length, 420))
    .scrollBar(BarState.Off)
    // nestedScroll to the PdfScaffold Scroll: an upward swipe first collapses the large title (exitUntilCollapsed)
    .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
  }

  // the grid wraps its columns and is centred, up to the screen width
  gridWidth(): number {
    const cols = Math.ceil(this.thumbs.length / this.rows());
    const content = cols * this.cell() + Math.max(0, cols - 1) * 8 + 40;
    return Math.min(content, AppStorage.get<number>('screenWidthVp') ?? 360);
  }
}

// PdfPagesRearrangeGrid: "Hold, drag and drop" + Reset, square tiles (Adaptive 150) dragged after a long press;
// each tile keeps its original page number
@ComponentV2
export struct PdfPagesRearrangeGrid {
  @Param thumbs: image.PixelMap[] = [];
  @Param order: number[] = [];
  @Event onReorder: (order: number[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  columns(): string {
    return new Array<string>(adaptiveColumns()).fill('1fr').join(' ');
  }

  @Builder
  Tile(page: number, dragging: boolean) {
    Stack() {
      // Picture (showTransparencyChecker = true by default), ContentScale.Inside, in a ShapeDefaults.small box
      Stack() {
        TransparencyChecker().width('100%').height('100%')
        Image(this.thumbs[page]).width('100%').height('100%').objectFit(ImageFit.Contain)
      }
      .width('100%')
      .height('100%')
      .borderRadius(8)
      .clip(true)
      Column().width('100%').height('100%').backgroundColor(hexAlpha(this.colors.surfaceContainer,
        dragging ? 0.3 : 0.6))
      Text(`${page + 1}`).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.colors.onSurface)
    }
    .width(dragging ? 150 : '100%')
    .aspectRatio(1)
    .padding(8)
    .borderRadius(16)
    .backgroundColor(this.colors.surface)
    .clip(true)
    .scale({ x: dragging ? 1.05 : 1, y: dragging ? 1.05 : 1 })
  }

  build() {
    Column() {
      Row() {
        Text(tr('hold_drag_drop'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
        Row() {
          AppIcon({ name: 'Rounded.Restore', color: this.colors.onSurface, iconSize: 20 })
          Text(tr('reset')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            .margin({ left: 4 })
        }
        .height(30)
        .padding({ left: 8, right: 12 })
        .borderRadius(15)
        .backgroundColor(this.colors.surface)
        .margin({ left: 8 })
        .onClick(() => this.onReorder(this.order.slice().sort((a: number, b: number) => a - b)))
      }
      .width('100%')
      .padding({ top: 16, bottom: 8, left: 16, right: 8 })

      Grid() {
        ForEach(this.order, (page: number) => {
          GridItem() {
            this.Tile(page, false)
          }
        }, (page: number, i: number) => `${page}-${i}`)
      }
      .columnsTemplate(this.columns())
      .columnsGap(8)
      .rowsGap(8)
      .padding(12)
      .editMode(true)
      .supportAnimation(true)
      .height(adaptiveGridHeight(this.order.length))
      .scrollBar(BarState.Off)
      // nestedScroll to the PdfScaffold Scroll: an upward swipe first collapses the large title (exitUntilCollapsed)
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      .onItemDragStart((_e: ItemDragInfo, index: number) => {
        return this.DragTile(index);
      })
      .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
        if (ok && to >= 0 && to < this.order.length && from !== to) {
          const list = this.order.slice();
          const x = list.splice(from, 1)[0];
          list.splice(to, 0, x);
          this.onReorder(list);
        }
      })
    }
    .width('100%')
    .borderRadius(sRadius(corner(24)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  DragTile(index: number) {
    Column() {
      if (index >= 0 && index < this.order.length) {
        this.Tile(this.order[index], true)
      }
    }
  }
}

// ------------------------------------------------------------------------------------------- FileReorderVerticalList

class FileInfo {
  uri: string = '';
  thumb?: image.PixelMap = undefined;
  pages: number = 0;
  size: number = 0;
}

@ComponentV2
export struct PdfFileReorderList {
  @Param files: string[] = [];
  @Param title: string = '';
  @Event onReorder: (files: string[]) => void = () => {
  };
  @Event onAdd: () => void = () => {
  };
  @Event onRemoveAt: (i: number) => void = () => {
  };
  @Local infos: FileInfo[] = [];
  @Local showSort: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.load();
  }

  @Monitor('files')
  load(): void {
    this.infos = this.files.map((u: string) => {
      const f = new FileInfo();
      f.uri = u;
      f.size = fileSizeOf(u);
      try {
        const doc = openDocument(u);
        f.pages = doc.getPageCount();
        f.thumb = f.pages > 0 ? renderPage(doc, 0, 300) : undefined;
        doc.releaseDocument();
      } catch (e) {
      }
      return f;
    });
  }

  move(from: number, to: number): void {
    const list = this.files.slice();
    const x = list.splice(from, 1)[0];
    list.splice(to, 0, x);
    this.onReorder(list);
  }

  @Builder
  FileRow(f: FileInfo, i: number, dragging: boolean) {
    Row() {
      Stack() {
        if (f.thumb) {
          Image(f.thumb).width('100%').height('100%').objectFit(ImageFit.Contain)
        }
        Column().width('100%').height('100%').backgroundColor(hexAlpha(this.colors.surfaceContainer,
          dragging ? 0.3 : 0.6))
        Text(`${i + 1}`).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.colors.onSurface)
      }
      // the picture's own width at 80vp high (an overlay at 100% would otherwise stretch the box)
      .height(80)
      .width(thumbWidth(f.thumb))
      .borderRadius(8)
      .clip(true)

      Column() {
        Text(displayName(f.uri)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(`${humanSize(f.size)} • ${f.pages} ${tr('pages_short')}`)
          .fontSize(12)
          .fontColor(hexAlpha(this.colors.onSurface, 0.5))
          .margin({ top: 4 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 16, right: 16 })

      ReorderMoveMenu({
        canMoveToStart: i > 0,
        canMoveToEnd: i < this.files.length - 1,
        onMoveToStart: () => this.move(i, 0),
        onMoveToEnd: () => this.move(i, this.files.length - 1)
      })
      if (this.files.length >= 2) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
        }
        .width(40)
        .height(40)
        .margin({ left: 8 })
        .backgroundColor(hexAlpha(this.colors.errorContainer, 0.4))
        .onClick(() => this.onRemoveAt(i))
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(20)
    .backgroundColor(this.colors.surface)
    .scale({ x: dragging ? 1.05 : 1, y: dragging ? 1.05 : 1 })
  }

  @Builder
  SortSheet() {
    Column({ space: 4 }) {
      ForEach(SORT_TYPES, (k: string, i: number) => {
        Text(tr(k))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .width('100%')
          .padding(16)
          .borderRadius(byIndex(i, SORT_TYPES.length))
          .backgroundColor(this.colors.surfaceContainer)
          .onClick(() => {
            this.showSort = false;
            this.onReorder(sortUris(this.files, i));
          })
      }, (k: string) => k)
    }
    .padding(8)
  }

  @Builder
  SortOverlay() {
    Column() {
      if (this.showSort) {
        ModalSheet({
          titleIcon: 'Rounded.FilterAlt',
          title: tr('sorting'),
          confirmText: tr('close'),
          onConfirm: () => {
            this.showSort = false;
          },
          onDismiss: () => {
            this.showSort = false;
          },
          content: () => {
            this.SortSheet()
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  DragPreview(i: number) {
    Column() {
      if (i >= 0 && i < this.infos.length) {
        this.FileRow(this.infos[i], i, true)
      }
    }
    .width((AppStorage.get<number>('screenWidthVp') ?? 360) - 64)
  }

  build() {
    Column() {
      Row() {
        Text(this.title.length > 0 ? this.title : tr('files_order'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Add', color: this.colors.onSurfaceVariant, iconSize: 20 })
        }
        .width(30)
        .height(30)
        .margin({ left: 8, right: 8 })
        .backgroundColor(this.colors.surfaceContainerHigh)
        .accessibilityText(tr('add'))
        .onClick(() => this.onAdd())
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.FilterAlt', color: this.colors.onSurfaceVariant, iconSize: 20 })
        }
        .width(30)
        .height(30)
        .margin({ right: 8 })
        .backgroundColor(this.colors.surfaceContainerHigh)
        .accessibilityText(tr('sorting'))
        .onClick(() => {
          this.showSort = true;
        })
      }
      .width('100%')
      .padding({ top: 16, bottom: 8, left: 16, right: 8 })

      List({ space: 8 }) {
        ForEach(this.infos, (f: FileInfo, i: number) => {
          ListItem() {
            this.FileRow(f, i, false)
          }
        }, (f: FileInfo, i: number) => `${i}-${f.uri}-${this.files.length}`)
      }
      .padding(12)
      .height(Math.min(this.infos.length * 104 + 24, (AppStorage.get<number>('screenHeightVp') ?? 800) * 0.7))
      .scrollBar(BarState.Off)
      // nestedScroll to the PdfScaffold Scroll: an upward swipe first collapses the large title (exitUntilCollapsed)
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      .onItemDragStart((_e: ItemDragInfo, index: number) => {
        return this.DragPreview(index);
      })
      .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
        if (ok && to >= 0 && from !== to) {
          this.move(from, to);
        }
      })
    }
    .width('100%')
    .borderRadius(sRadius(corner(24)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .bindContentCover($$this.showSort, this.SortOverlay(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
