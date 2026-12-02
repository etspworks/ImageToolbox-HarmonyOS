// Port of feature/filters AddEditMaskSheet (+ AddEditMaskSheetControls, AddMaskSheetBitmapPreview,
// AddMaskSheetComponent), MaskItem and PathPaintPreview: draw the area of a mask on the picture (BitmapDrawer, pen,
// the mask colour), pick its filters, inverse fill type, mask preview (the filtered result instead of the paths).
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { buttonShadow, containerBorder, motion, noShadow } from '../common/Container';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { FilterInstance } from '../common/filters/FilterModel';
import { applyMasks, copyPicture, FilterMask } from '../common/filters/FilterMask';
import {
  DM_PEN, DrawLineStyle, DrawMode, DrawPathMode, LS_NONE, PathPaint, pathModeIcon, pathModeSubtitle, pathModeTitle,
  PM_FLOOD_FILL, PM_FREE, PM_LASSO, PM_OVAL, PM_POLYGON, PM_RECT, PM_SPRAY, PM_STAR, PM_TRIANGLE, ptToPx
} from '../common/draw/DrawTypes';
import { c2d } from '../common/draw/DrawEngine';
import { AppIcon } from './AppIcon';
import { TransparencyChecker } from './Checker';
import { AppSwitch } from './AppSwitch';
import { IconBox } from './IconBox';
import { AlertOverlay } from './AlertOverlay';
import { BitmapDrawer } from './BitmapDrawer';
import { IconButtonGroup } from './IconButtonGroup';
import { ColorRowSelector } from './ColorRowSelector';
import { EnhancedSliderItem } from './EnhancedSliderItem';
import { FilterItemView } from './FilterItemView';
import { AddFiltersSheet } from './AddFiltersSheet';
import { HistogramChart, computeHistogram, HistogramData } from './Histogram';
import { ImageHeaderState, ImageStickyHeader } from './ImageStickyHeader';
import { ModalSheet } from './ModalSheet';
import { InfoSheetList, PathModeParams } from './PathModeParams';
import { TemplateCreationSheet } from './FilterTemplateSheets';
import { TemplateFilter } from '../common/filters/FilterTemplates';
import { byIndex } from './Shapes';

function maskHeaderState(): ImageHeaderState {
  const s = new ImageHeaderState();
  s.position = 2;
  return s;
}

// DrawPathModeSelector values of the mask sheet
const MASK_PATH_MODES: number[] = [PM_FREE, PM_FLOOD_FILL, PM_SPRAY, PM_LASSO, PM_RECT, PM_OVAL, PM_TRIANGLE,
  PM_POLYGON, PM_STAR];
// Color.Red, Green, Blue, Yellow, Cyan, Magenta
const MASK_COLORS: number[] = [0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFFFF00, 0xFF00FFFF, 0xFFFF00FF];

class PathPreviewModifier extends DrawModifier {
  paths: PathPaint[] = [];

  drawFront(ctx: DrawContext): void {
    const w = ctx.size.width;
    const h = ctx.size.height;
    if (this.paths.length === 0 || w <= 0 || h <= 0) {
      return;
    }
    // PathPaintPreview: the whole drawing canvas fitted into the box, the strokes at their real width
    const pw = vp2px(w);
    const ph = vp2px(h);
    const canvas = ctx.canvas;
    for (const p of this.paths) {
      const k = Math.min(pw / Math.max(1, p.canvasW), ph / Math.max(1, p.canvasH));
      const path = new drawing.Path(p.path);
      const m = new drawing.Matrix();
      m.setScale(k, k, 0, 0);
      path.transform(m);
      const m2 = new drawing.Matrix();
      m2.setTranslation((pw - p.canvasW * k) / 2, (ph - p.canvasH * k) / 2);
      path.transform(m2);
      const pen = new drawing.Pen();
      pen.setAntiAlias(true);
      pen.setColor(c2d(p.isErasing ? 0x00000000 : p.drawColor));
      pen.setStrokeWidth(Math.max(1, p.pathMode.strokePx(p.strokeWidth, p.canvasW, p.canvasH) * k));
      pen.setCapStyle(drawing.CapStyle.ROUND_CAP);
      pen.setJoinStyle(drawing.JoinStyle.ROUND_JOIN);
      // BlurMaskFilter(brushSoftness.toPx(currentSize)) like the source preview
      const soft = ptToPx(p.brushSoftness, p.canvasW, p.canvasH) * k;
      const blur = soft > 0 ?
        drawing.MaskFilter.createBlurMaskFilter(drawing.BlurType.NORMAL, soft * 0.57735 + 0.5) : undefined;
      if (blur !== undefined) {
        pen.setMaskFilter(blur);
      }
      if (p.pathMode.isFilled() && !p.isErasing) {
        const brush = new drawing.Brush();
        brush.setAntiAlias(true);
        brush.setColor(c2d(p.drawColor));
        if (blur !== undefined) {
          brush.setMaskFilter(blur);
        }
        canvas.attachBrush(brush);
        canvas.drawPath(path);
        canvas.detachBrush();
      } else {
        canvas.attachPen(pen);
        canvas.drawPath(path);
        canvas.detachPen();
      }
    }
  }
}

// PathPaintPreview: the drawn shape of a mask, scaled into a small box
@ComponentV2
export struct PathPaintPreview {
  @Param paths: PathPaint[] = [];
  @Param side: number = 30;
  private modifier: PathPreviewModifier = new PathPreviewModifier();

  @Monitor('paths')
  onPaths(): void {
    this.modifier.paths = this.paths;
    this.modifier.invalidate();
  }

  aboutToAppear(): void {
    this.modifier.paths = this.paths;
  }

  // aspectRatio(first.canvasSize.aspectRatio) at the given height
  aspect(): number {
    const f = this.paths.length > 0 ? this.paths[0] : undefined;
    return f !== undefined && f.canvasH > 0 ? f.canvasW / f.canvasH : 1;
  }

  build() {
    Stack() {
      TransparencyChecker({ cell: 2 }).width('100%').height('100%')
      Column()
        .width('100%')
        .height('100%')
        .drawModifier(this.modifier)
    }
    .width(this.side * this.aspect())
    .height(this.side)
    .borderRadius(4)
    .clip(true)
    .border({ width: 1, color: appSettings.colors.outlineVariant })
  }
}

// AddEditMaskSheet: the picture with the previous masks applied (or with this mask too in preview mode) and the
// drawing layer; Save with paths and filters, back = exit dialog when something was drawn or picked
@ComponentV2
export struct AddEditMaskSheet {
  // imageStickyHeader with ImageHeaderState(2)
  headerState: ImageHeaderState = maskHeaderState();
  @Param picture: image.PixelMap | undefined = undefined;
  // the masks before this one (applied under the drawing)
  @Param previousMasks: FilterMask[] = [];
  @Param initial: FilterMask | undefined = undefined;
  @Param previewScale: number = 1;
  @Event onDismiss: () => void = () => {
  };
  @Event onSave: (m: FilterMask) => void = () => {
  };
  @Local paths: PathPaint[] = [];
  @Local lastPaths: PathPaint[] = [];
  @Local undonePaths: PathPaint[] = [];
  @Local filters: FilterInstance[] = [];
  @Local revision: number = 0;
  @Local inverse: boolean = false;
  @Local maskColor: number = 0xFFFF0000;
  @Local pathMode: DrawPathMode = new DrawPathMode(PM_FREE);
  @Local strokeWidth: number = 20;
  @Local brushSoftness: number = 20;
  @Local isEraserOn: boolean = false;
  @Local panEnabled: boolean = false;
  @Local previewMode: boolean = false;
  @Local shown: image.PixelMap | undefined = undefined;
  @Local histogram: HistogramData | undefined = undefined;
  @Local showAdd: boolean = false;
  @Local showFilterReorder: boolean = false;
  @Local showTemplateCreation: boolean = false;
  @Local templateInitial: TemplateFilter | undefined = undefined;
  @Local showExit: boolean = false;
  @Local showPathInfo: boolean = false;
  @Local navBarHeight: number = 0;
  @Local imageW: number = 1;
  @Local imageH: number = 1;
  colors: ColorScheme = appSettings.colors;
  private renderGen: number = 0;
  private renderTimer: number = -1;
  private backHandler: () => void = () => this.back();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.strokeWidth = appSettings.num('DEFAULT_DRAW_LINE_WIDTH', 20);
    if (this.picture !== undefined) {
      const s = this.picture.getImageInfoSync().size;
      this.imageW = s.width;
      this.imageH = s.height;
    }
    if (this.initial !== undefined) {
      this.paths = this.initial.paths.slice();
      this.filters = this.initial.filters.map((f: FilterInstance) => f.snapshot());
      this.inverse = this.initial.inverse;
      this.maskColor = this.initial.color(0xFFFF0000);
    }
    pushBackHandler(this.backHandler);
    this.updatePreview();
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
    clearTimeout(this.renderTimer);
  }

  dirty(): boolean {
    return this.paths.length > 0 || this.filters.length > 0;
  }

  canSave(): boolean {
    return this.paths.length > 0 && this.filters.length > 0;
  }

  back(): void {
    if (this.showTemplateCreation) {
      return; // the creation sheet handles its own back
    }
    if (this.showPathInfo) {
      this.showPathInfo = false;
    } else if (this.showFilterReorder) {
      this.showFilterReorder = false;
    } else if (this.showAdd) {
      this.showAdd = false;
    } else if (this.showExit) {
      this.showExit = false;
    } else if (this.dirty()) {
      this.showExit = true;
    } else {
      this.onDismiss();
    }
  }

  current(): FilterMask {
    return new FilterMask(this.paths.slice(), this.filters.map((f: FilterInstance) => f.snapshot()), this.inverse);
  }

  // updatePreview: previous masks (+ this one in preview mode), debounced
  updatePreview(): void {
    if (this.filters.length === 0 || this.paths.length === 0) {
      this.previewMode = false;
    }
    clearTimeout(this.renderTimer);
    const gen = ++this.renderGen;
    this.renderTimer = setTimeout(async () => {
      const pic = this.picture;
      if (pic === undefined) {
        return;
      }
      try {
        const masks = this.previewMode ? this.previousMasks.concat([this.current()]) : this.previousMasks;
        const src = masks.length > 0 ? await copyPicture(pic) : pic;
        const pm = masks.length > 0 ? await applyMasks(src, masks, this.previewScale) : pic;
        if (gen === this.renderGen) {
          this.shown = pm;
          this.histogram = await computeHistogram(pm);
        }
      } catch (e) {
      }
    }, 150);
  }

  addPath(pp: PathPaint): void {
    this.paths = this.paths.concat([pp]);
    this.undonePaths = [];
    if (this.previewMode) {
      this.updatePreview();
    }
  }

  undo(): void {
    if (this.paths.length === 0 && this.lastPaths.length > 0) {
      this.paths = this.lastPaths;
      this.lastPaths = [];
      if (this.previewMode) {
        this.updatePreview();
      }
      return;
    }
    if (this.paths.length === 0) {
      return;
    }
    const last = this.paths[this.paths.length - 1];
    this.paths = this.paths.slice(0, this.paths.length - 1);
    this.undonePaths = this.undonePaths.concat([last]);
    if (this.previewMode || this.paths.length === 0) {
      this.updatePreview();
    }
  }

  redo(): void {
    if (this.undonePaths.length === 0) {
      return;
    }
    const last = this.undonePaths[this.undonePaths.length - 1];
    this.paths = this.paths.concat([last]);
    this.undonePaths = this.undonePaths.slice(0, this.undonePaths.length - 1);
    if (this.previewMode) {
      this.updatePreview();
    }
  }

  // updateMaskColor: every path takes the new colour
  setMaskColor(c: number): void {
    this.maskColor = c;
    this.paths = this.paths.map((p: PathPaint) => new PathPaint(p.path, p.strokeWidth, p.brushSoftness, c,
      p.isErasing, p.drawMode, p.canvasW, p.canvasH, p.pathMode, p.lineStyle));
  }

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
  ModeButtons() {
    Row({ space: 4 }) {
      // PanModeButton
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: this.panEnabled ? 'Rounded.FrontHand' : 'Outlined.FrontHand',
          color: this.panEnabled ? this.colors.onPrimary : this.colors.onSurface
        })
      }
      .width(48)
      .height(48)
      .backgroundColor(this.panEnabled ? this.colors.primary : Color.Transparent)
      .animation({ duration: motion(200) })
      .accessibilityText(tr('draw'))
      .onClick(() => {
        this.panEnabled = !this.panEnabled;
      })
      this.IconBtn('Rounded.Undo', 'Undo', () => this.lastPaths.length > 0 || this.paths.length > 0, () => this.undo())
      this.IconBtn('Rounded.Redo', 'Redo', () => this.undonePaths.length > 0, () => this.redo())
      // EraseModeButton
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: 'Rounded.Eraser',
          color: this.isEraserOn ? mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4) :
          this.colors.onSurface
        })
      }
      .width(48)
      .height(48)
      .enabled(!this.panEnabled)
      .opacity(this.panEnabled ? 0.38 : 1)
      .backgroundColor(this.isEraserOn ? mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4) :
      Color.Transparent)
      .animation({ duration: motion(200) })
      .accessibilityText(tr('erase_mode'))
      .onClick(() => {
        this.isEraserOn = !this.isEraserOn;
      })
    }
    .padding(8)
    .borderRadius(32)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
    .margin({ top: 16, bottom: 8 })
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void, active: () => boolean) {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Column() {
        Text(title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(active() ? this.colors.primary : this.colors.onSurface)
        Text(sub)
          .fontSize(12)
          .lineHeight(16)
          .fontColor(active() ? this.colors.primary : this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: icon.length > 0 ? 16 : 0, right: 8 })

      AppSwitch({ checked: on(), onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(active() ? this.colors.onPrimary : this.colors.surfaceContainer)
    .animation({ duration: motion(200) })
    .onClick(() => toggle())
  }

  @Builder
  AddFilterButton() {
    Row({ space: 8 }) {
      // AddFilterButton(onCreateTemplate): the whole chain as a template named after its first filter
      if (this.filters.length > 0) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Extension', color: this.colors.onTertiaryContainer })
        }
        .width(44)
        .height(44)
        .backgroundColor(this.colors.tertiaryContainer)
        .accessibilityText(tr('create_template'))
        .onClick(() => {
          this.templateInitial = new TemplateFilter(this.filters[0].spec.title,
            this.filters.map((f: FilterInstance) => f.copy()));
          this.showTemplateCreation = true;
        })
      }
      this.AddFilterPill()
    }
  }

  @Builder
  AddFilterPill() {
    Row() {
      AppIcon({
        name: 'Rounded.AutoFixHigh',
        color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
      })
      Text(tr('add_filter'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
        .margin({ left: 8 })
    }
    .height(44)
    .padding({ left: 16, right: 24 })
    .borderRadius(22)
    .backgroundColor(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4))
    .onClick(() => {
      this.showAdd = true;
    })
  }

  @Builder
  Filters() {
    if (this.filters.length > 0) {
      Column() {
        Text(tr('filters'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding(16)
          .alignSelf(ItemAlign.Start)
        Column({ space: 8 }) {
          ForEach(this.filters, (f: FilterInstance, i: number) => {
            FilterItemView({
              item: f,
              revision: this.revision,
              bg: this.colors.surface,
              onChange: (v: number[]) => {
                f.values = v;
                this.updatePreview();
              },
              onVisibility: (v: boolean) => {
                f.visible = v;
                this.updatePreview();
              },
              onRemove: () => {
                this.filters = this.filters.filter((_x: FilterInstance, k: number) => k !== i);
                this.revision++;
                this.updatePreview();
              },
              onLongPress: () => {
                this.showFilterReorder = true;
              },
              hasTemplate: true,
              onCreateTemplate: () => {
                this.templateInitial = new TemplateFilter(f.spec.title, [f.copy()]);
                this.showTemplateCreation = true;
              }
            })
          }, (f: FilterInstance, i: number) => `${f.uid}_${this.revision}`)
          this.AddFilterButton()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(8)
      }
      .width('100%')
      .borderRadius(28)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)
    } else {
      this.AddFilterButton()
    }
  }

  // FilterReorderSheet: preview-only filters with a drag handle, long press drags
  @Builder
  FilterReorderContent() {
    List({ space: 8 }) {
      ForEach(this.filters, (f: FilterInstance, i: number) => {
        ListItem() {
          FilterItemView({
            item: f,
            revision: this.revision,
            previewOnly: true,
            showDragHandle: true,
            bg: this.colors.surface,
            radius: 20
          })
            .borderRadius(byIndex(i, this.filters.length))
        }
      }, (f: FilterInstance, i: number) => `${f.uid}_${i}_${this.filters.length}`)
    }
    .width('100%')
    .height(Math.min(560, this.filters.length * 82 + 32))
    .padding({ top: 16, bottom: 16 })
    .scrollBar(BarState.Off)
    .onItemDragStart((_e: ItemDragInfo, index: number) => {
      return this.FilterDragPreview(index);
    })
    .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
      if (ok && to >= 0 && from !== to) {
        const list = this.filters.slice();
        const it = list.splice(from, 1)[0];
        list.splice(Math.min(to, list.length), 0, it);
        this.filters = list;
        this.revision++;
        this.updatePreview();
      }
    })
  }

  @Builder
  FilterDragPreview(index: number) {
    Column() {
      if (index >= 0 && index < this.filters.length) {
        FilterItemView({
          item: this.filters[index],
          previewOnly: true,
          showDragHandle: true,
          bg: this.colors.surfaceContainerHigh,
          radius: 20
        })
      }
    }
    .width('92%')
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.ModeButtons()
      if (this.canSave()) {
        if (this.previewMode) {
          Row() {
            Column() {
              Text(tr('histogram')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
              Text(tr('histogram_sub'))
                .fontSize(12)
                .lineHeight(16)
                .fontColor(this.colors.onSurface)
                .opacity(0.5)
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .margin({ right: 16 })

            if (this.histogram !== undefined) {
              Column() {
                HistogramChart({ data: this.histogram })
              }
              .width(100)
              .height(65)
              .backgroundColor(this.colors.background)
            } else {
              LoadingProgress().width(56).height(56).color(this.colors.primary)
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(28)
          .border(containerBorder(this.colors))
          .backgroundColor(this.colors.surfaceContainer)
        }
        this.SwitchRow('Outlined.Preview', tr('mask_preview'), tr('mask_preview_sub'), () => this.previewMode, () => {
          this.previewMode = !this.previewMode;
          this.updatePreview();
        }, () => this.previewMode)
      }
      // DrawColorSelector "Mask Color"
      Column() {
        ColorRowSelector({
          value: this.maskColor,
          title: tr('mask_color'),
          icon: 'Outlined.BrushColor',
          defaultColors: MASK_COLORS,
          onChange: (c: number) => this.setMaskColor(c)
        })
      }
      .width('100%')
      .borderRadius(24)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)

      Column() {
        IconButtonGroup({
          title: tr('draw_path_mode'),
          icons: MASK_PATH_MODES.map((o: number) => pathModeIcon(o)),
          selected: MASK_PATH_MODES.indexOf(this.pathMode.ordinal),
          active: this.colors.surfaceContainerHighest,
          activeContent: this.colors.onSurface,
          onSelect: (i: number) => {
            this.pathMode = new DrawPathMode(MASK_PATH_MODES[i]).saveState(this.pathMode);
          },
          onInfo: () => {
            this.showPathInfo = true;
          }
        })
        // DrawPathModeSelector: the selected mode's parameters (no fill colour in masks)
        PathModeParams({
          pathMode: this.pathMode,
          canChangeFillColor: false,
          onChange: (p: DrawPathMode) => {
            this.pathMode = p;
          }
        })
      }
      .width('100%')
      .borderRadius(24)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)

      if (this.pathMode.canChangeStrokeWidth()) {
        EnhancedSliderItem({
          value: this.strokeWidth,
          title: tr('line_width'),
          icon: 'Rounded.LineWeight',
          min: 1,
          max: 100,
          decimals: 2,
          valueSuffix: ' Pt',
          radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
          containerColor: this.colors.surfaceContainer,
          onValue: (v: number) => {
            this.strokeWidth = Math.round(v * 100) / 100;
          }
        })
      }
      EnhancedSliderItem({
        value: this.brushSoftness,
        title: tr('brush_softness'),
        icon: 'Rounded.Dots',
        min: 0,
        max: 100,
        decimals: 2,
        valueSuffix: ' Pt',
        radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
        containerColor: this.colors.surfaceContainer,
        onValue: (v: number) => {
          this.brushSoftness = Math.round(v * 100) / 100;
        }
      })
      this.SwitchRow('', tr('inverse_fill_type'), tr('inverse_fill_type_sub'), () => this.inverse, () => {
        this.inverse = !this.inverse;
        this.updatePreview();
      }, () => false)
      this.Filters()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 16, right: 16, bottom: 16 })
  }

  @Builder
  PathInfoContent() {
    InfoSheetList({
      titles: MASK_PATH_MODES.map((o: number) => pathModeTitle(o)),
      subs: MASK_PATH_MODES.map((o: number) => pathModeSubtitle(o)),
      icons: MASK_PATH_MODES.map((o: number) => pathModeIcon(o))
    })
  }

  @Builder
  Header() {
    ImageStickyHeader({
      state: this.headerState,
      expanded: false,
      pad: 0,
      bg: this.colors.surfaceContainerLow,
      controlsAlways: true
    }) {
      this.Drawer()
    }
  }

  @Builder
  Drawer() {
    Stack() {
      if (this.shown === undefined) {
        LoadingProgress().width(48).height(48).color(this.colors.primary)
      } else {
        BitmapDrawer({
          picture: this.shown,
          imageW: this.imageW,
          imageH: this.imageH,
          fullW: this.imageW,
          paths: this.previewMode ? [] : this.paths,
          strokeWidth: this.strokeWidth,
          brushSoftness: this.brushSoftness,
          drawColor: this.maskColor,
          isEraserOn: this.isEraserOn,
          drawMode: new DrawMode(DM_PEN),
          pathMode: this.pathMode,
          lineStyle: new DrawLineStyle(LS_NONE),
          panEnabled: this.panEnabled,
          onAddPath: (pp: PathPaint) => this.addPath(pp)
        })
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius({ bottomLeft: 28, bottomRight: 28 })
    .clip(true)
    .backgroundColor(mixColors(this.colors.surfaceContainer, this.colors.surfaceContainerLow, 0.8))
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')

      Column() {
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('exit'))
          .onClick(() => this.back())
        }
        .width('100%')
        .padding(8)
        .backgroundColor(this.colors.surfaceContainerHigh)

        // imageStickyHeader (ImageHeaderState(2), size slider + lock): the drawing stays on top while the
        // controls scroll; unlocked, it scrolls with them
        if (this.headerState.isBlocked) {
          this.Header()
        }

        Scroll() {
          Column() {
            if (!this.headerState.isBlocked) {
              this.Header()
            }
            this.Controls()
          }
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)

        Row() {
          IconBox({ name: 'Outlined.Texture' })
          Text(tr('add_mask'))
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 12 })
            .layoutWeight(1)
          Button(tr('save'))
            .height(48)
            .shadow(this.canSave() ? buttonShadow(0.5) : noShadow())
            .padding({ left: 24, right: 24 })
            .enabled(this.canSave())
            .fontColor(this.canSave() ? this.colors.onSecondaryContainer :
            mixColors(this.colors.onSurface, this.colors.surfaceContainerHigh, 0.38))
            .backgroundColor(this.canSave() ? this.colors.secondaryContainer :
            mixColors(this.colors.onSurface, this.colors.surfaceContainerHigh, 0.12))
            .onClick(() => {
              this.onSave(this.current());
              this.onDismiss();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 + this.navBarHeight })
        .backgroundColor(this.colors.surfaceContainerHigh)
      }
      .width('100%')
      .height('96%')
      .borderRadius({ topLeft: 28, topRight: 28 })
      .clip(true)
      .backgroundColor(this.colors.surfaceContainerLow)
      .transition(TransitionEffect.translate({ y: 800 }).animation({ duration: motion(250), curve: Curve.EaseOut }))

      if (this.showTemplateCreation) {
        TemplateCreationSheet({
          initial: this.templateInitial,
          onDismiss: () => {
            this.showTemplateCreation = false;
          }
        })
      }
      if (this.showPathInfo) {
        ModalSheet({
          title: tr('draw_path_mode'),
          confirmText: tr('close'),
          onDismiss: () => {
            this.showPathInfo = false;
          },
          onConfirm: () => {
            this.showPathInfo = false;
          },
          content: () => {
            this.PathInfoContent()
          }
        })
      }
      if (this.showFilterReorder) {
        ModalSheet({
          titleIcon: 'Rounded.Reorder',
          title: tr('reorder'),
          onDismiss: () => {
            this.showFilterReorder = false;
          },
          onConfirm: () => {
            this.showFilterReorder = false;
          },
          content: () => {
            this.FilterReorderContent()
          }
        })
      }
      if (this.showAdd) {
        AddFiltersSheet({
          previewImage: this.shown,
          onDismiss: () => {
            this.showAdd = false;
          },
          onPick: (f: FilterInstance) => {
            this.filters = this.filters.concat([f]);
            this.revision++;
            this.updatePreview();
          },
          onPickMany: (list: FilterInstance[]) => {
            this.filters = this.filters.concat(list);
            this.revision++;
            this.updatePreview();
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
            this.onDismiss();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

// MaskItem: the shape preview, "Mask n", remove (with dialog) and edit; the filters in an expandable list with their
// controls and an Add filter button
@ComponentV2
export struct MaskItemView {
  @Param item: FilterMask = new FilterMask([], [], false);
  @Param title: string = '';
  @Param revision: number = 0;
  @Event onChange: (m: FilterMask) => void = () => {
  };
  @Event onRemove: () => void = () => {
  };
  @Event onEdit: () => void = () => {
  };
  @Event onAddFilter: () => void = () => {
  };
  @Event onLongPress: () => void = () => {
  };
  // MaskReorderSheet: previewOnly (content at 50 % alpha, not interactive) + the drag handle
  @Param previewOnly: boolean = false;
  @Param showDragHandle: boolean = false;
  @Param bg: string = '';
  @Local expanded: boolean = false;
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      if (this.showDragHandle) {
        AppIcon({ name: 'Rounded.DragHandle', color: this.colors.onSurface })
          .margin({ left: 8, right: 8 })
        Column()
          .width(Math.max(0.25, appSettings.num('borderWidth', 0)))
          .height(32)
          .backgroundColor(mixColors(this.colors.onSecondaryContainer, this.bg.length > 0 ? this.bg :
          this.colors.surface, 0.3))
      }
      this.Content()
    }
    .width('100%')
    .borderRadius(28)
    .border(containerBorder(this.colors))
    .backgroundColor(this.bg.length > 0 ? this.bg : this.colors.surface)
    .gesture(LongPressGesture().onAction(() => this.onLongPress()))
    // previewOnly (reorder sheet): the list item takes the long press that starts the drag
    .hitTestBehavior(this.previewOnly ? HitTestMode.None : HitTestMode.Default)
  }

  @Builder
  Content() {
    Column() {
      Row() {
        PathPaintPreview({ paths: this.item.paths, side: 30 })
          .margin({ left: 12 })
        Text(this.title)
          .fontSize(16)
          .fontWeight(600)
          .fontColor(this.colors.onSurface)
          .margin({ left: 16, right: 8 })
          .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('remove'))
        .onClick(() => this.onRemove())
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.EditAlt', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('edit'))
        .onClick(() => this.onEdit())
      }
      .width('100%')

      if (this.item.filters.length > 0) {
        Column() {
          Row() {
            Text(`${tr('filters')} (${this.item.filters.length})`)
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .layoutWeight(1)
            AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
              .rotate({ angle: this.expanded ? 180 : 0 })
              .animation({ duration: motion(200) })
          }
          .width('100%')
          .padding(16)
          .onClick(() => {
            this.expanded = !this.expanded;
          })

          if (this.expanded) {
            Column({ space: 8 }) {
              ForEach(this.item.filters, (f: FilterInstance, i: number) => {
                FilterItemView({
                  item: f,
                  revision: this.revision,
                  bg: this.colors.surface,
                  onChange: (v: number[]) => {
                    const m = this.item.copy();
                    m.filters[i].values = v;
                    this.onChange(m);
                  },
                  onVisibility: (v: boolean) => {
                    const m = this.item.copy();
                    m.filters[i].visible = v;
                    this.onChange(m);
                  },
                  onRemove: () => {
                    const m = this.item.copy();
                    m.filters = m.filters.filter((_x: FilterInstance, k: number) => k !== i);
                    this.onChange(m);
                  }
                })
              }, (f: FilterInstance, i: number) => `${i}_${this.revision}`)
              Row() {
                AppIcon({
                  name: 'Rounded.AutoFixHigh',
                  color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
                })
                Text(tr('add_filter'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
                  .margin({ left: 8 })
              }
              .height(44)
              .padding({ left: 16, right: 24 })
              .borderRadius(22)
              .backgroundColor(this.colors.surfaceContainerHighest)
              .onClick(() => this.onAddFilter())
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ left: 8, right: 8, bottom: 8 })
          }
        }
        .width('100%')
        .margin({ left: 8, right: 8, bottom: 8 })
        .borderRadius(20)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerLow)
      }
    }
    .layoutWeight(1)
    .opacity(this.previewOnly ? 0.5 : 1)
    .hitTestBehavior(this.previewOnly ? HitTestMode.None : HitTestMode.Default)
  }
}
