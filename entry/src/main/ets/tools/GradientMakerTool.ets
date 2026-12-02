import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors, blendArgb } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, formatForExt, ImageFormatInfo, loadImage, LoadedImage, SaveProgress,
  saveManyWithProgress, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { pickImages } from '../common/Picker';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { TransparencyChecker } from '../components/Checker';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedSliderItem, filterDecimal, trimTrailingZero } from '../components/EnhancedSliderItem';
import { EnhancedSlider } from '../components/EnhancedSlider';
import { IconBox } from '../components/IconBox';
import { ButtonGroup } from '../components/ButtonGroup';
import { ImageCounter } from '../components/ImageCounter';
import { CompareSheet } from '../components/CompareSheet';
import { ColorPickerSheet } from '../components/ColorPickerSheet';
import { HexEditDialog, inverseOf } from '../components/ColorSelectionPanel';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { alphaOf, colorHex, cssColor, parseHex } from '../common/ColorUtil';
import { findScreen } from '../common/Screens';
import {
  ColorStop, generateMesh, GM_DEFAULT, GM_MESH, GM_MESH_OVERLAY, GM_OVERLAY, gmCanPickImage, gmIsMesh,
  GRADIENT_LINEAR, GRADIENT_PALETTES, GRADIENT_RADIAL, GRADIENT_SWEEP, GRADIENT_TYPE_KEYS, GradientPalette,
  GradientParams, meshPixelMap, MeshParams, MeshPoint, renderGradient, renderMesh, TILE_MODE_KEYS
} from '../common/Gradients';
import { decodePalette } from '../common/PaletteCodec';
import { pasteboard } from '@kit.BasicServicesKit';
import { showCopiedToast, showFailureToast } from '../common/Toast';

const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];
const PREVIEW_MAX = 640;
const HISTORY_DEBOUNCE = 500;

// GradientMakerComponent.HistorySnapshot
class GmSnapshot {
  params: GradientParams;
  mesh: MeshParams;
  w: number;
  h: number;
  alpha: number;
  keepExif: boolean;
  format: ImageFormatInfo;

  constructor(params: GradientParams, mesh: MeshParams, w: number, h: number, alpha: number, keepExif: boolean,
    format: ImageFormatInfo) {
    this.params = params.copy();
    this.mesh = mesh.copy();
    this.w = w;
    this.h = h;
    this.alpha = alpha;
    this.keepExif = keepExif;
    this.format = format;
  }
}

// one colour stop: ColorInfo (MiniEdit swatch -> picker, hex -> edit dialog, copy, paste), the position slider
// with its value text (tap -> value dialog, long press -> initial value); swipe left / hold reveals Delete
@ComponentV2
struct ColorStopItem {
  @Param pos: number = 0;
  @Param color: number = 0xFF000000;
  @Param canDelete: boolean = true;
  @Event onChange: (pos: number, color: number) => void = () => {
  };
  // a live slider move (the parent keeps this item while it is dragged)
  @Event onDrag: (pos: number) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  @Event onRemove: () => void = () => {
  };
  @Event onPickColor: () => void = () => {
  };
  @Event onEditHex: (hex: string) => void = () => {
  };
  @Local reveal: number = 0;
  @Local itemH: number = 0;
  @Local showDialog: boolean = false;
  @Local input: string = '';
  colors: ColorScheme = appSettings.colors;
  private initialPos: number = 0;
  private dragBase: number = 0;

  aboutToAppear(): void {
    this.initialPos = this.pos;
  }

  pasteHex(): void {
    pasteboard.getSystemPasteboard().getData().then((d: pasteboard.PasteData) => {
      const text = d.getRecordCount() > 0 ? (d.getPrimaryText() ?? '') : '';
      const c = parseHex(text.trim());
      if (c !== undefined) {
        this.onChange(this.pos, c);
        this.onFinished();
      }
    });
  }

  submitValue(): void {
    const v = parseFloat(this.input);
    if (!isNaN(v)) {
      this.showDialog = false;
      this.onChange(Math.round(Math.max(0, Math.min(100, v))) / 100, this.color);
      this.onFinished();
    }
  }

  @Builder
  ValueDialogContent() {
    TextInput({ text: this.input })
      .type(InputType.NUMBER_DECIMAL)
      .textAlign(TextAlign.Center)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .height(56)
      .borderRadius(20)
      .backgroundColor(Color.Transparent)
      .border({ width: 1, color: this.colors.outline })
      .defaultFocus(true)
      .selectAll(true)
      .enterKeyType(EnterKeyType.Done)
      .onChange((t: string) => {
        this.input = filterDecimal(t);
      })
      .onSubmit(() => this.submitValue())
  }

  // ValueDialog (roundTo = 0, 0..100); the content must be a @Builder method (an inline lambda crashed the app)
  @Builder
  ValueDialog() {
    AlertOverlay({
      icon: 'Outlined.Counter',
      title: tr('value_in_range', '0', '100'),
      confirmText: tr('ok'),
      confirmTonal: true,
      onConfirm: () => this.submitValue(),
      onDismiss: () => {
        this.showDialog = false;
      },
      content: () => {
        this.ValueDialogContent()
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      // revealedContentEnd: errorContainer with the delete icon
      if (this.canDelete) {
        Row() {
          AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
        }
        .width('100%')
        // the item's measured height (a percentage height made the stack grow)
        .height(this.itemH)
        .visibility(this.reveal < 0 ? Visibility.Visible : Visibility.Hidden)
        .justifyContent(FlexAlign.End)
        .padding({ right: 24 })
        .borderRadius(16)
        .backgroundColor(this.colors.errorContainer)
        .accessibilityText(tr('delete'))
        .onClick(() => {
          this.reveal = 0;
          this.onRemove();
        })
      }
      Column() {
        Row() {
          Stack() {
            if (alphaOf(this.color) < 255) {
              TransparencyChecker({ cell: 8 }).width('100%').height('100%')
            }
            Column().width('100%').height('100%').backgroundColor(cssColor(this.color))
            AppIcon({ name: 'Rounded.MiniEdit', color: inverseOf(this.color), iconSize: 24 })
              .padding(2)
              .borderRadius(6)
              .backgroundColor(cssColor((this.color | 0xFF000000) >>> 0))
          }
          .width(56)
          .height(56)
          .borderRadius(16)
          .clip(true)
          .border({ width: 1, color: this.colors.outlineVariant })
          .onClick(() => this.onPickColor())

          Row() {
            Text(colorHex(this.color))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .maxLines(1)
              .padding(4)
              .layoutWeight(1)
              .onClick(() => this.onEditHex(colorHex(this.color)))
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurface })
            }
            .width(40)
            .height(40)
            .backgroundColor(Color.Transparent)
            .accessibilityText(tr('copy'))
            .onClick(() => {
              pasteboard.getSystemPasteboard()
                .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, colorHex(this.color)))
                .then(() => showCopiedToast(tr('color_copied')));
            })
            PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Circle })
              .width(40)
              .height(40)
              .iconSize(22)
              .iconColor(this.colors.onSurface)
              .backgroundColor(this.colors.surfaceContainerLow)
              .onClick((_e: ClickEvent, r: PasteButtonOnClickResult) => {
                if (r === PasteButtonOnClickResult.SUCCESS) {
                  this.pasteHex();
                }
              })
          }
          .layoutWeight(1)
          .height(60)
          .margin({ left: 16 })
          .padding({ left: 8, right: 8 })
          .borderRadius(16)
          // ColorInfo's info card: container(color = Unspecified) = the item's own surfaceContainerLow
          .backgroundColor(this.colors.surfaceContainerLow)
        }
        .width('100%')

        Row() {
          EnhancedSlider({
            value: this.pos,
            min: 0,
            max: 1,
            onValue: (v: number) => this.onDrag(v),
            onFinished: () => this.onFinished()
          })
            .layoutWeight(1)
          Text(`${Math.trunc(this.pos * 100)}`)
            .fontSize(14)
            .fontColor(hexAlpha(this.colors.onSurface, 0.5))
            .padding({ left: 16, right: 16, top: 6, bottom: 6 })
            .borderRadius(16)
            .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.25))
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ duration: 500 }).onAction(() => {
                this.onChange(this.initialPos, this.color);
                this.onFinished();
              }),
              TapGesture().onAction(() => {
                this.input = `${Math.trunc(this.pos * 100)}`;
                this.showDialog = true;
              })))
        }
        .width('100%')
        .margin({ top: 8 })
      }
      .width('100%')
      .padding(8)
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
      .onAreaChange((_o: Area, n: Area) => {
        this.itemH = Number(n.height);
      })
      .translate({ x: this.reveal })
      .animation({ duration: motion(200) })
      // SwipeToReveal (enableSwipe = canDelete) + a press of 200 ms reveals it too
      .parallelGesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 200 }).onAction(() => {
          if (this.canDelete) {
            this.reveal = this.reveal === 0 ? -88 : 0;
          }
        }),
        PanGesture({ direction: PanDirection.Horizontal, distance: 8 })
          .onActionStart(() => {
            this.dragBase = this.reveal;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (this.canDelete) {
              this.reveal = Math.max(-88, Math.min(0, this.dragBase + e.offsetX));
            }
          })
          .onActionEnd(() => {
            this.reveal = this.reveal < -44 ? -88 : 0;
          })))
    }
    .width('100%')
    .borderRadius(16)
    .clip(true)
    .bindContentCover($$this.showDialog, this.ValueDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}

// Port of GradientMakerContent (+ NoDataControls, Controls, ImagePreview, BottomButtons, CompareButton,
// ColorStopSelection, GradientTypeSelector, GradientPropertiesSelector, TileModeSelector, GradientSizeSelector,
// MeshGradientEditor, GradientPaletteSelector, AlphaSelector) and GradientMakerComponent
@ComponentV2
export struct GradientMakerTool {
  @Param initialUris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local screenType: number = -1;
  @Local params: GradientParams = new GradientParams();
  @Local mesh: MeshParams = new MeshParams();
  @Local gw: number = 1000;
  @Local gh: number = 1000;
  @Local alpha: number = 1;
  @Local keepExif: boolean = false;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local uris: string[] = [];
  @Local selected: number = 0;
  @Local img: LoadedImage | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local meshPreview: image.PixelMap | undefined = undefined;
  @Local showOriginal: boolean = false;
  @Local undoStack: GmSnapshot[] = [];
  @Local redoStack: GmSnapshot[] = [];
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local stopsExpanded: boolean = true;
  @Local stopsVersion: number = 0;
  @Local propsExpanded: boolean = false;
  @Local pickerFor: number = -2; // -2 none, -1 add stop, >= 0 stop index, 1000 mesh point
  @Local pickerColor: number = 0xFFFF0000;
  @Local editHexFor: number = -1;
  @Local editHex: string = '';
  @Local selPoint: number = -1; // flattened mesh point index
  @Local meshBox: number = 1;
  @Local showCompare: boolean = false;
  @Local compareAfter: image.PixelMap | undefined = undefined;
  @Local showPickDialog: boolean = false;
  @Local navBarHeight: number = 0;
  @Local loading: boolean = false;
  private scroller: Scroller = new Scroller();
  private progress: SaveProgress = new SaveProgress();
  private pendingTimer: number = -1;
  private renderTimer: number = -1;
  private renderId: number = 0;
  private requestedType: number = -1;
  private addColor: number = 0xFFFF0000;
  private dragStart: MeshPoint | undefined = undefined;
  private backHandler: () => void = () => this.goBackRequest();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    // SaveExifWidget: exifWidgetInitialState turns "keep EXIF" on when the screen opens
    if (appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false)) {
      this.keepExif = true;
    }
    // rememberImageState: generatePreviews ? middle (1) : 0
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    if (this.initialUris.length > 0) {
      this.setUris(this.initialUris);
    }
    this.resetState();
  }

  aboutToDisappear(): void {
    if (this.screenType >= 0) {
      popBackHandler(this.backHandler);
    }
  }

  // GradientMakerAppColorSchemeHandler: the first stops come from the theme
  initialStops(): ColorStop[] {
    const c = this.colors;
    const toNum = (hex: string): number => parseInt(hex.substring(1), 16) >>> 0;
    return [
      new ColorStop(0, toNum(blendArgb(c.primary, c.primaryContainer, 0.5))),
      new ColorStop(0.5, toNum(blendArgb(c.secondary, c.secondaryContainer, 0.5))),
      new ColorStop(1, toNum(blendArgb(c.tertiary, c.tertiaryContainer, 0.5)))
    ];
  }

  resetState(): void {
    this.uris = [];
    this.img = undefined;
    this.selected = 0;
    this.alpha = 1;
    const p = new GradientParams();
    p.stops = this.initialStops();
    this.params = p;
    this.mesh = new MeshParams();
    this.undoStack = [];
    this.redoStack = [];
    this.haveChanges = false;
    this.setScreenType(-1);
  }

  setScreenType(t: number): void {
    const was = this.screenType;
    this.screenType = t;
    if (was < 0 && t >= 0) {
      pushBackHandler(this.backHandler);
    } else if (was >= 0 && t < 0) {
      popBackHandler(this.backHandler);
    }
    this.selPoint = -1;
    if (was < 0 && t >= 0) {
      // the source registers changes right after a mode opens, so back asks before leaving even without edits;
      // in the plain modes this also leaves a (no-op) history entry (Undo enabled), not in the overlay modes
      // (both seen on the Android app)
      if (gmCanPickImage(t)) {
        this.haveChanges = true;
      } else {
        this.beginChange();
      }
    }
    this.scheduleRender();
  }

  // onGoBack: exit dialog when there are changes; else back to the start options (or leave the tool)
  goBackRequest(): void {
    if (this.showExit) {
      this.showExit = false;
      return;
    }
    if (this.haveChanges) {
      this.showExit = true;
    } else {
      this.goBack();
    }
  }

  goBack(): void {
    this.showExit = false;
    if (this.screenType >= 0) {
      this.resetState();
      autoContentColors(undefined);
    } else {
      AppNav.back();
    }
  }

  // ---------------------------------------------------------------- history

  snapshot(): GmSnapshot {
    return new GmSnapshot(this.params, this.mesh, this.gw, this.gh, this.alpha, this.keepExif, this.format);
  }

  // updateWithHistory: one history entry for a burst of changes (debounced transaction)
  beginChange(): void {
    if (this.pendingTimer < 0) {
      this.undoStack = this.undoStack.concat([this.snapshot()]).slice(-50);
      this.redoStack = [];
    } else {
      clearTimeout(this.pendingTimer);
    }
    this.pendingTimer = setTimeout(() => {
      this.pendingTimer = -1;
    }, HISTORY_DEBOUNCE);
    this.haveChanges = true;
  }

  apply(s: GmSnapshot): void {
    this.params = s.params.copy();
    this.stopsVersion++;
    this.mesh = s.mesh.copy();
    this.gw = s.w;
    this.gh = s.h;
    this.alpha = s.alpha;
    this.keepExif = s.keepExif;
    this.format = s.format;
    this.scheduleRender();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const prev = this.undoStack[this.undoStack.length - 1];
    this.redoStack = this.redoStack.concat([this.snapshot()]);
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.apply(prev);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const next = this.redoStack[this.redoStack.length - 1];
    this.undoStack = this.undoStack.concat([this.snapshot()]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(next);
  }

  // dragging = a live stop slider move: the stop items are kept (rebuilding them would end the drag)
  setParams(f: (p: GradientParams) => void, dragging?: boolean): void {
    const p = this.params.copy();
    f(p);
    if (p.key() === this.params.key()) {
      return;
    }
    this.beginChange();
    this.params = p;
    if (!dragging) {
      this.stopsVersion++;
    }
    this.scheduleRender();
  }

  setMesh(f: (m: MeshParams) => void): void {
    const m = this.mesh.copy();
    f(m);
    if (m.key() === this.mesh.key()) {
      return;
    }
    this.beginChange();
    this.mesh = m;
    this.scheduleRender();
  }

  // ---------------------------------------------------------------- images

  async setUris(list: string[]): Promise<void> {
    this.uris = list;
    if (list.length > 0) {
      await this.selectUri(0);
    }
  }

  async selectUri(i: number): Promise<void> {
    if (i < 0 || i >= this.uris.length) {
      return;
    }
    this.selected = i;
    this.loading = true;
    try {
      this.img = await loadImage(this.uris[i]);
      // setDetectedImageFormat (history snapshots get it too)
      this.format = formatForExt(this.img.ext);
      this.undoStack.forEach((s: GmSnapshot) => {
        s.format = this.format;
      });
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.loading = false;
    this.scheduleRender();
  }

  // updateUrisSilently
  removeUri(i: number): void {
    const list = this.uris.slice();
    list.splice(i, 1);
    this.uris = list;
    if (list.length === 0) {
      this.img = undefined;
      this.selected = 0;
    } else {
      this.selectUri(Math.max(0, Math.min(i === 0 ? 0 : i - 1, list.length - 1)));
    }
  }

  async pick(mode?: number): Promise<void> {
    const res = await pickImages(50, mode);
    if (res.length > 0) {
      if (this.requestedType >= 0) {
        this.setScreenType(this.requestedType);
        this.requestedType = -1;
      }
      await this.setUris(res);
      // setInitialGradientAlpha(0.5f)
      this.alpha = 0.5;
      this.undoStack.forEach((s: GmSnapshot) => {
        s.alpha = 0.5;
      });
      this.scheduleRender();
    }
  }

  // ---------------------------------------------------------------- rendering

  previewSize(): number[] {
    if (gmCanPickImage(this.screenType) && this.img) {
      const k = Math.min(1, PREVIEW_MAX / Math.max(this.img.width, this.img.height));
      return [Math.max(1, Math.round(this.img.width * k)), Math.max(1, Math.round(this.img.height * k))];
    }
    const w = Math.max(1, this.gw);
    const h = Math.max(1, this.gh);
    const k = PREVIEW_MAX / Math.max(w, h);
    return [Math.max(1, Math.round(w * k)), Math.max(1, Math.round(h * k))];
  }

  scheduleRender(): void {
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      if (this.screenType < 0) {
        return;
      }
      const s = this.previewSize();
      let pm: image.PixelMap | undefined = undefined;
      if (gmIsMesh(this.screenType)) {
        pm = await meshPixelMap(this.mesh, s[0], s[1], 1);
        if (id === this.renderId) {
          this.meshPreview = await meshPixelMap(this.mesh, 300, 300, 1);
        }
      } else {
        pm = await renderGradient(this.params, s[0], s[1]);
      }
      if (id !== this.renderId) {
        return;
      }
      this.preview = pm;
      // AutoContentBasedColors on the gradient bitmap
      autoContentColors(pm);
    }, 30);
  }

  async createBitmap(uri: string | undefined): Promise<image.PixelMap | undefined> {
    if (uri === undefined) {
      return gmIsMesh(this.screenType) ? renderMesh(this.mesh, Math.max(1, this.gw), Math.max(1, this.gh)) :
      renderGradient(this.params, Math.max(1, this.gw), Math.max(1, this.gh));
    }
    const li = await loadImage(uri);
    if (!li.pixelMap) {
      return undefined;
    }
    return gmIsMesh(this.screenType) ? renderMesh(this.mesh, 0, 0, li.pixelMap, this.alpha) :
    renderGradient(this.params, 0, 0, li.pixelMap, this.alpha);
  }

  async encodeOne(pm: image.PixelMap, uri: string | undefined): Promise<ArrayBuffer> {
    let data = await encodeFormat(pm, this.format, 100);
    if (uri !== undefined && this.keepExif) {
      try {
        data = await withExif(AppStorage.get<common.UIAbilityContext>('abilityContext')!, data, await readExif(uri));
      } catch (e) {
      }
    }
    return data;
  }

  nameFor(pm: image.PixelMap, uri: string, seq: number): string {
    const s = pm.getImageInfoSync().size;
    return constructImageFilename(SaveTarget.of(uri, s.width, s.height, this.format.ext, seq));
  }

  async save(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    try {
      if (this.uris.length === 0) {
        this.busy = true;
        this.saveTotal = 0;
        const pm = await this.createBitmap(undefined);
        if (!pm) {
          this.busy = false;
          return;
        }
        const data = await this.encodeOne(pm, undefined);
        this.busy = false;
        const u = await saveWithPicker(ctx, this.nameFor(pm, '', -1), data);
        if (u.length > 0) {
          this.haveChanges = false;
          toasts.showToast({ message: tr('saved_to_custom') });
        }
        return;
      }
      this.progress = new SaveProgress();
      this.progress.onProgress = (done: number, total: number) => {
        this.busy = true;
        this.saveDone = done;
        this.saveTotal = total;
      };
      const names = this.uris.map((u: string, i: number) => {
        const isSel = i === this.selected && this.img;
        return constructImageFilename(SaveTarget.of(u, isSel ? this.img!.width : 0, isSel ? this.img!.height : 0,
          this.format.ext, i + 1));
      });
      const n = await saveManyWithProgress(ctx, names, async (i: number) => {
        const pm = await this.createBitmap(this.uris[i]);
        return pm ? this.encodeOne(pm, this.uris[i]) : new ArrayBuffer(0);
        // ImageSaveTarget(originalUri = uri): next to / deleting the images the gradient was drawn over
      }, this.progress, this.uris.slice());
      this.busy = false;
      if (n > 0) {
        this.haveChanges = false;
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.busy = false;
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async cacheAll(): Promise<string[]> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const res: string[] = [];
    this.busy = true;
    this.saveTotal = 0;
    try {
      if (this.uris.length === 0) {
        const pm = await this.createBitmap(undefined);
        if (pm) {
          res.push(writeCache(ctx, this.nameFor(pm, '', -1), await this.encodeOne(pm, undefined)));
        }
      } else {
        for (let i = 0; i < this.uris.length; i++) {
          const pm = await this.createBitmap(this.uris[i]);
          if (pm) {
            res.push(writeCache(ctx, this.nameFor(pm, this.uris[i], i + 1), await this.encodeOne(pm, this.uris[i])));
          }
        }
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
      await shareUris(ctx, uris, this.format.mime);
    } catch (e) {
      this.busy = false;
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async copy(): Promise<void> {
    try {
      this.busy = true;
      this.saveTotal = 0;
      const pm = await this.createBitmap(this.uris.length > 0 ? this.uris[this.selected] : undefined);
      this.busy = false;
      if (pm) {
        await copyImageToClipboard(pm);
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
      this.busy = false;
    }
  }

  async openCompare(): Promise<void> {
    if (!this.img) {
      return;
    }
    const s = this.previewSize();
    const layer = gmIsMesh(this.screenType) ? await meshPixelMap(this.mesh, s[0], s[1], this.alpha) : undefined;
    this.compareAfter = gmIsMesh(this.screenType) ?
      await renderMesh(this.mesh, 0, 0, this.img.pixelMap, this.alpha) :
      await renderGradient(this.params, 0, 0, this.img.pixelMap, this.alpha);
    layer?.release();
    this.showCompare = true;
  }

  async importPalette(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    try {
      // rememberFilePicker: one file
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(ctx).select(opts);
      if (uris.length === 0) {
        return;
      }
      this.loading = true;
      const f = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const size = fs.statSync(f.fd).size;
      const buf = new ArrayBuffer(size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const colors = decodePalette(new Uint8Array(buf), decodeURIComponent(uris[0]));
      this.loading = false;
      if (!colors) {
        showFailureToast(tr('smth_went_wrong', 'Invalid palette format'));
        return;
      }
      this.setParams((p: GradientParams) => {
        p.stops = colors.map((c: number, i: number) => new ColorStop(colors.length === 1 ? 0 : i / (colors.length - 1),
          c));
      });
    } catch (e) {
      this.loading = false;
    }
  }

  selectedPalette(): GradientPalette | undefined {
    const cs = this.params.stops.map((s: ColorStop) => s.color);
    return GRADIENT_PALETTES.find((p: GradientPalette) => p.stops.length === cs.length &&
    p.stops.every((c: number, i: number) => c === cs[i]));
  }

  selectedMeshPalette(): GradientPalette | undefined {
    const cs: number[] = [];
    this.mesh.points.forEach((row: MeshPoint[]) => row.forEach((pt: MeshPoint) => cs.push(pt.color)));
    if (cs.length === 0) {
      return undefined;
    }
    return GRADIENT_PALETTES.find((p: GradientPalette) => p.sampleColors(cs.length).every((c: number, i: number) =>
    c === cs[i]));
  }

  title(): string {
    if (this.screenType === GM_OVERLAY) {
      return tr('gradient_maker_type_image');
    } else if (this.screenType === GM_MESH) {
      return tr('mesh_gradients');
    } else if (this.screenType === GM_MESH_OVERLAY) {
      return tr('gradient_maker_type_image_mesh');
    }
    return tr('gradient_maker');
  }

  formats(): ImageFormatInfo[] {
    return gmCanPickImage(this.screenType) ? FORMATS :
    FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0);
  }

  // ---------------------------------------------------------------- UI pieces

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
  PrefItem(icon: string, title: string, sub: string, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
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
    .onClick(action)
  }

  @Builder
  NoData() {
    Column({ space: 8 }) {
      this.PrefItem(findScreen(18)?.icon ?? 'Outlined.Gradient', tr('gradient_maker'), tr('gradient_maker_sub'), () => {
        this.setScreenType(GM_DEFAULT);
      })
      this.PrefItem('Outlined.ImagesMode', tr('gradient_maker_type_image'), tr('gradient_maker_type_image_sub'), () => {
        this.requestedType = GM_OVERLAY;
        this.pick();
      })
      this.PrefItem('Outlined.MeshGradient', tr('mesh_gradients'), tr('mesh_gradients_sub'), () => {
        this.setScreenType(GM_MESH);
      })
      this.PrefItem('Outlined.ImageOverlay', tr('gradient_maker_type_image_mesh'),
        tr('gradient_maker_type_image_mesh_sub'), () => {
          this.requestedType = GM_MESH_OVERLAY;
          this.pick();
        })
      this.PrefItem('Outlined.MeshDownload', tr('collection_mesh_gradients'), tr('collection_mesh_gradients_sub'),
        () => {
          // Screen.MeshGradients is not a tool of the list: no recent-tools entry
          AppNav.open('Tool', 84);
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12 })
  }

  @Builder
  Preview() {
    Stack() {
      if (gmCanPickImage(this.screenType)) {
        if (this.img?.pixelMap) {
          Image(this.img.pixelMap)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
        }
        if (this.preview) {
          Image(this.preview)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
            .opacity(this.showOriginal ? 0 : this.alpha)
            .animation({ duration: motion(200) })
            .zIndex(1)
        }
      } else {
        TransparencyChecker().width('100%').height('100%')
        if (this.preview) {
          Image(this.preview)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
            .zIndex(1)
        }
      }
    }
    .aspectRatio(gmCanPickImage(this.screenType) ? (this.img ? this.img.width / Math.max(1, this.img.height) : 1) :
    Math.max(0.01, Math.min(100, Math.round(this.gw / Math.max(1, this.gh) * 100) / 100)))
    .borderRadius(12)
    .clip(true)
    .padding(4)
    .backgroundColor(this.colors.surfaceContainerLow)
    .borderRadius(16)
    .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
      // detectSwipes: left -> next image, right -> previous (wraps)
      if (this.uris.length > 1) {
        if (e.offsetX < -40) {
          this.selectUri((this.selected + 1) % this.uris.length);
        } else if (e.offsetX > 40) {
          this.selectUri((this.selected - 1 + this.uris.length) % this.uris.length);
        }
      }
    }))
  }

  @Builder
  ExpandHeader(icon: string, title: string, expanded: () => boolean, toggle: () => void) {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: icon.length > 0 ? 12 : 4 })
      AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
        .rotate({ angle: expanded() ? 180 : 0 })
        .animation({ duration: motion(200) })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .onClick(toggle)
  }

  @Builder
  SizeSelector() {
    Row({ space: 4 }) {
      ForEach([0, 1], (i: number) => {
        Column() {
          Text(tr(i === 0 ? 'width' : 'height', ' '))
            .fontSize(12)
            .fontColor(this.colors.onSurfaceVariant)
            .margin({ left: 16, top: 6 })
          TextInput({ text: `${i === 0 ? (this.gw !== 0 ? this.gw : '') : (this.gh !== 0 ? this.gh : '')}` })
            .type(InputType.Number)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .height(40)
            .onChange((v: string) => {
              // restrict(8192)
              const n = Math.min(8192, parseInt(v.replace(/[^0-9]/g, '')) || 0);
              const cur = i === 0 ? this.gw : this.gh;
              if (n !== cur) {
                this.beginChange();
                if (i === 0) {
                  this.gw = n;
                } else {
                  this.gh = n;
                }
                this.scheduleRender();
              }
            })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .height(64)
        .borderRadius(i === 0 ? { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 } :
          { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
        .border({ width: 1, color: this.colors.outline })
        .backgroundColor(this.colors.surfaceContainer)
      }, (i: number) => `${i}`)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  PaletteSelector(mesh: boolean) {
    Column() {
      Text(tr('palette'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ left: 8, right: 8, top: 8 })
      List({ space: 2 }) {
        ForEach(GRADIENT_PALETTES, (p: GradientPalette, i: number) => {
          ListItem() {
            Column({ space: 4 }) {
              Column()
                .width(64)
                .height(18)
                .borderRadius(4)
                .linearGradient({
                  angle: 90,
                  colors: p.stops.map((c: number, k: number): [ResourceColor, number] =>
                  [cssColor(c), k / Math.max(1, p.stops.length - 1)])
                })
              Text(p.label)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor((mesh ? this.selectedMeshPalette() : this.selectedPalette()) === p ?
                this.colors.onTertiaryContainer : this.colors.onSurface)
                .maxLines(1)
            }
            .padding(8)
            .borderRadius(i === 0 ? { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 } :
              (i === GRADIENT_PALETTES.length - 1 ? { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 } : 4))
            .backgroundColor((mesh ? this.selectedMeshPalette() : this.selectedPalette()) === p ?
            this.colors.tertiaryContainer : this.colors.surfaceContainer)
            .onClick(() => {
              if (mesh) {
                this.setMesh((m: MeshParams) => {
                  let n = 0;
                  m.points.forEach((row: MeshPoint[]) => {
                    n += row.length;
                  });
                  const cs = p.sampleColors(n);
                  let k = 0;
                  m.points = m.points.map((row: MeshPoint[]) => row.map((pt: MeshPoint) =>
                  new MeshPoint(pt.x, pt.y, cs[k++])));
                });
              } else {
                this.setParams((g: GradientParams) => {
                  g.stops = p.stops.map((c: number, k: number) => new ColorStop(k / (p.stops.length - 1), c));
                });
              }
            })
          }
        }, (p: GradientPalette) => p.name)
      }
      .listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(64)
      .contentStartOffset(8)
      .contentEndOffset(8)
      .margin({ top: 8, bottom: 8 })
      .fadingEdge(true)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  TypeSelector() {
    Column() {
      ButtonGroup({
        title: tr('gradient_type'),
        entries: GRADIENT_TYPE_KEYS.map((k: string) => tr(k)),
        selected: this.params.type,
        onSelect: (i: number) => this.setParams((p: GradientParams) => {
          p.type = i;
        })
      })
        .padding(8)
      Column() {
        this.ExpandHeader('Rounded.Tune', tr('properties'), () => this.propsExpanded, () => {
          this.propsExpanded = !this.propsExpanded;
        })
        if (this.propsExpanded) {
          Column() {
            if (this.params.type === GRADIENT_LINEAR) {
              EnhancedSliderItem({
                value: this.params.angle,
                title: tr('angle'),
                min: 0,
                max: 360,
                decimals: 0,
                behaveAsContainer: false,
                containerColor: this.colors.surface,
                onValue: (v: number) => this.setParams((p: GradientParams) => {
                  p.angle = Math.round(v);
                })
              })
            } else {
              EnhancedSliderItem({
                value: this.params.cx,
                title: tr('center_x'),
                min: 0,
                max: 1,
                decimals: 2,
                behaveAsContainer: false,
                containerColor: this.colors.surface,
                onValue: (v: number) => this.setParams((p: GradientParams) => {
                  p.cx = v;
                })
              })
              EnhancedSliderItem({
                value: this.params.cy,
                title: tr('center_y'),
                min: 0,
                max: 1,
                decimals: 2,
                behaveAsContainer: false,
                containerColor: this.colors.surface,
                onValue: (v: number) => this.setParams((p: GradientParams) => {
                  p.cy = v;
                })
              })
              if (this.params.type === GRADIENT_RADIAL) {
                EnhancedSliderItem({
                  value: this.params.radius,
                  title: tr('radius'),
                  min: 0,
                  max: 1,
                  decimals: 2,
                  behaveAsContainer: false,
                  containerColor: this.colors.surface,
                  onValue: (v: number) => this.setParams((p: GradientParams) => {
                    p.radius = v;
                  })
                })
              }
            }
          }
          .padding({ left: 8, right: 8, bottom: 8 })
        }
      }
      .margin({ left: 8, right: 8, bottom: 8 })
      .borderRadius(20)
      .backgroundColor(this.colors.surface)
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  ColorStops() {
    Column() {
      this.ExpandHeader('', tr('color_stops'), () => this.stopsExpanded, () => {
        this.stopsExpanded = !this.stopsExpanded;
      })
      if (this.stopsExpanded) {
        Column({ space: 8 }) {
          ForEach(this.params.stops, (s: ColorStop, i: number) => {
            ColorStopItem({
              pos: s.pos,
              color: s.color,
              canDelete: this.params.stops.length > 2,
              onChange: (pos: number, color: number) => this.setParams((p: GradientParams) => {
                p.stops[i] = new ColorStop(pos, color);
              }),
              onDrag: (pos: number) => this.setParams((p: GradientParams) => {
                if (p.stops[i]) {
                  p.stops[i] = new ColorStop(pos, p.stops[i].color);
                }
              }, true),
              onFinished: () => {
                this.stopsVersion++;
              },
              onRemove: () => this.setParams((p: GradientParams) => {
                if (p.stops.length > 2) {
                  p.stops.splice(i, 1);
                }
              }),
              onPickColor: () => {
                this.pickerColor = s.color;
                this.pickerFor = i;
              },
              onEditHex: (hex: string) => {
                this.editHexFor = i;
                this.editHex = hex;
              }
            })
          }, (s: ColorStop, i: number) => `${i}_${this.params.stops.length}_${this.stopsVersion}`)
          Row() {
            AppIcon({ name: 'Rounded.Palette', color: mixColors(this.colors.onPrimaryContainer,
              this.colors.onTertiaryContainer, 0.4) })
            Text(tr('add_color'))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
              .margin({ left: 8 })
          }
          .height(40)
          .padding({ left: 16, right: 24 })
          .borderRadius(20)
          .backgroundColor(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4))
          .onClick(() => {
            this.pickerColor = this.addColor;
            this.pickerFor = -1;
          })
        }
        .alignItems(HorizontalAlign.Center)
        .padding(8)
      }
    }
    .width('100%')
    .borderRadius(28)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
  }

  flatPoints(): MeshPoint[] {
    const res: MeshPoint[] = [];
    this.mesh.points.forEach((row: MeshPoint[]) => row.forEach((pt: MeshPoint) => res.push(pt)));
    return res;
  }

  hitPoint(x: number, y: number): number {
    const pts = this.flatPoints();
    // the source's 60 px radius
    const r = px2vp(60);
    return pts.findIndex((pt: MeshPoint) => Math.hypot(pt.x * this.meshBox - x, pt.y * this.meshBox - y) < r);
  }

  movePoint(index: number, nx: number, ny: number): void {
    this.setMesh((m: MeshParams) => {
      let k = 0;
      m.points = m.points.map((row: MeshPoint[]) => row.map((pt: MeshPoint) => {
        const res = k === index ? new MeshPoint(nx, ny, pt.color) : pt;
        k++;
        return res;
      }));
    });
  }

  setPointColor(index: number, c: number): void {
    this.setMesh((m: MeshParams) => {
      let k = 0;
      m.points = m.points.map((row: MeshPoint[]) => row.map((pt: MeshPoint) => {
        const res = k === index ? new MeshPoint(pt.x, pt.y, c) : pt;
        k++;
        return res;
      }));
    });
  }

  @Builder
  MeshEditor() {
    Column() {
      Row() {
        IconBox({ name: 'Rounded.Build' })
        Text(tr('points_customization'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 12 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16 })

      Stack() {
        TransparencyChecker().width('100%').height('100%')
        if (this.meshPreview) {
          Image(this.meshPreview).width('100%').height('100%').objectFit(ImageFit.Fill).zIndex(1)
        }
        ForEach(this.flatPoints(), (pt: MeshPoint, i: number) => {
          Stack() {
            // the shadow layer under the point (setShadowLayer on a 27/32 px circle)
            Column()
              .width(px2vp(i === this.selPoint ? 64 : 54))
              .height(px2vp(i === this.selPoint ? 64 : 54))
              .borderRadius(px2vp(40))
              .backgroundColor(cssColor((pt.color | 0xFF000000) >>> 0))
              .shadow({
                radius: px2vp(i === this.selPoint ? 36 : 31),
                color: i === this.selPoint ? '#CC000000' : '#66000000'
              })
            if (i === this.selPoint) {
              Column()
                .width(px2vp(80))
                .height(px2vp(80))
                .borderRadius(px2vp(40))
                .backgroundColor(inverseOf(pt.color))
            }
            Column()
              .width(px2vp(i === this.selPoint ? 70 : 60))
              .height(px2vp(i === this.selPoint ? 70 : 60))
              .borderRadius(px2vp(35))
              .backgroundColor(cssColor(pt.color))
            if (i === this.selPoint) {
              AppIcon({ name: 'Outlined.MiniEditLarge', color: inverseOf(pt.color), iconSize: px2vp(50) })
            }
          }
          .width(px2vp(80))
          .height(px2vp(80))
          .position({ x: pt.x * this.meshBox - px2vp(40), y: pt.y * this.meshBox - px2vp(40) })
          .hitTestBehavior(HitTestMode.None)
          .zIndex(2)
        }, (pt: MeshPoint, i: number) => `${i}_${pt.x}_${pt.y}_${pt.color}_${this.selPoint}`)
      }
      .width('100%')
      .aspectRatio(1)
      .margin(16)
      .borderRadius(4)
      .clip(true)
      .onAreaChange((_o: Area, n: Area) => {
        this.meshBox = Number(n.width);
      })
      .gesture(GestureGroup(GestureMode.Exclusive,
        PanGesture({ distance: 4 })
          .onActionStart((e: GestureEvent) => {
            this.dragStart = undefined;
            if (this.selPoint < 0 || e.fingerList.length === 0) {
              return;
            }
            const hit = this.hitPoint(e.fingerList[0].localX, e.fingerList[0].localY);
            if (hit >= 0) {
              this.selPoint = hit;
              const p = this.flatPoints()[hit];
              this.dragStart = new MeshPoint(p.x, p.y, p.color);
            }
          })
          .onActionUpdate((e: GestureEvent) => {
            if (this.dragStart && this.selPoint >= 0) {
              const nx = Math.max(0, Math.min(1, this.dragStart.x + e.offsetX / this.meshBox));
              const ny = Math.max(0, Math.min(1, this.dragStart.y + e.offsetY / this.meshBox));
              this.movePoint(this.selPoint, nx, ny);
            }
          }),
        TapGesture().onAction((e: GestureEvent) => {
          if (e.fingerList.length === 0) {
            return;
          }
          const hit = this.hitPoint(e.fingerList[0].localX, e.fingerList[0].localY);
          if (hit >= 0 && hit === this.selPoint) {
            this.pickerColor = this.flatPoints()[hit].color;
            this.pickerFor = 1000;
          }
          this.selPoint = hit;
        })))
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  SwitchItem(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(toggle)
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      if (this.uris.length > 1) {
        ImageCounter({
          uris: this.uris,
          selected: this.selected,
          onSelect: (i: number) => {
            this.selectUri(i);
          },
          onRemove: (i: number) => this.removeUri(i)
        })
      }
      if (!gmCanPickImage(this.screenType)) {
        this.SizeSelector()
      } else {
        EnhancedSliderItem({
          value: this.alpha,
          title: tr('paint_alpha'),
          icon: 'Rounded.Opacity',
          min: 0,
          max: 1,
          decimals: 2,
          onValue: (v: number) => {
            const r = Math.round(v * 100) / 100;
            if (r !== this.alpha) {
              this.beginChange();
              this.alpha = r;
            }
          }
        })
      }
      if (gmIsMesh(this.screenType)) {
        this.PaletteSelector(true)
        this.MeshEditor()
        EnhancedSliderItem({
          value: this.mesh.gridSize,
          title: tr('grid_size'),
          icon: 'Outlined.GridOn',
          min: 2,
          max: 6,
          steps: 3,
          decimals: 0,
          onValue: (v: number) => {
            const size = Math.max(2, Math.min(6, Math.round(v)));
            if (size !== this.mesh.gridSize) {
              this.selPoint = -1;
              this.setMesh((m: MeshParams) => {
                m.points = generateMesh(size);
                const res = Math.max(1, Math.min(m.resolutionMax, Math.round(1 + (16 - 1) * (2 / size))));
                m.resX = res;
                m.resY = res;
              });
            }
          }
        })
        EnhancedSliderItem({
          value: this.mesh.resX,
          title: tr('resolution'),
          icon: 'Rounded.DensitySmall',
          min: 1,
          max: this.mesh.resolutionMax,
          steps: this.mesh.resolutionMax - 2,
          decimals: 0,
          onValue: (v: number) => {
            const r = Math.max(1, Math.min(this.mesh.resolutionMax, Math.round(v)));
            this.setMesh((m: MeshParams) => {
              m.resX = r;
              m.resY = r;
            });
          }
        })
      } else {
        this.TypeSelector()
        this.PaletteSelector(false)
        this.ColorStops()
        Row() {
          IconBox({ name: 'Outlined.FileOpen' })
          Text(tr('import_palette'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
            .margin({ left: 16 })
          AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSurface })
        }
        .width('100%')
        .padding(16)
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
        .onClick(() => {
          this.importPalette();
        })
        Column() {
          ButtonGroup({
            title: tr('tile_mode'),
            entries: TILE_MODE_KEYS.map((k: string) => tr(k)),
            selected: this.params.tile,
            onSelect: (i: number) => this.setParams((p: GradientParams) => {
              p.tile = i;
            })
          })
        }
        .width('100%')
        .padding(8)
        .borderRadius(Sh.sRadius(Sh.corner(24)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      }
      if (gmCanPickImage(this.screenType)) {
        this.SwitchItem('Rounded.Exif', tr('keep_exif'), tr('keep_exif_sub'), () => this.keepExif, () => {
          this.beginChange();
          this.keepExif = !this.keepExif;
        })
      }
      FormatSelector({
        // forceEnabled = screenType != null && !screenType.canPickImage(): the plain modes (no image) create a new
        // picture, the overlay modes edit a picked one
        forceEnabled: this.img === undefined,
        formats: this.formats(),
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.format) {
            this.beginChange();
            this.format = f;
          }
        }
      })
    }
    .width('100%')
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.screenType >= 0) {
        if (this.uris.length > 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.History', color: this.colors.onSurface })
          }
          .width(44)
          .height(44)
          .backgroundColor(this.showOriginal ? this.colors.secondaryContainer : Color.Transparent)
          .onTouch((e: TouchEvent) => {
            if (e.type === TouchType.Down) {
              this.showOriginal = true;
            } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
              this.showOriginal = false;
            }
          })
        }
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
          this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
          this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
        }
        .padding(2)
        .margin({ left: 4 })
        .borderRadius(28)
        .backgroundColor(this.colors.surface)
      }
      Blank()
      if (this.screenType < 0 || gmCanPickImage(this.screenType)) {
        Row() {
          AppIcon({
            name: 'Rounded.AddPhotoAlt',
            color: this.screenType < 0 ? this.colors.onPrimaryContainer : this.colors.onTertiaryContainer
          })
          if (this.screenType < 0) {
            Text(tr('pick_image_alt')).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onPrimaryContainer).margin({ left: 16 })
          }
        }
        .width(this.screenType < 0 ? undefined : 42)
        .height(56)
        .padding({ left: this.screenType < 0 ? 16 : 0, right: this.screenType < 0 ? 20 : 0 })
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(this.screenType < 0 ? this.colors.primaryContainer : this.colors.tertiaryContainer)
        .shadow(fabShadow())
        .margin({ right: this.screenType >= 0 ? 8 : 0 })
        .accessibilityText(tr('pick_image_alt'))
        .gesture(GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ duration: 400 }).onAction(() => {
            this.showPickDialog = true;
          }),
          TapGesture().onAction(() => {
            this.pick();
          })))
      }
      if (this.screenType < 0) {
        Blank()
      }
      if (this.screenType >= 0) {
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

  @Builder
  TopActions() {
    if (gmCanPickImage(this.screenType) && this.img) {
      this.IconBtn('Outlined.Compare', tr('compare'), () => true, () => {
        this.openCompare();
      })
    }
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.title(),
          collapse: this.collapse,
          emoji: this.screenType < 0 ? 'show' : '',
          onBack: () => {
            if (this.screenType >= 0) {
              this.goBackRequest();
            } else {
              AppNav.back();
            }
          }
        }) {
          this.TopActions()
        }

        if (this.screenType >= 0 && this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState, expanded: this.showOriginal }) {
            this.Preview()
          }
        }
        Scroll(this.scroller) {
          Column() {
            if (this.screenType < 0) {
              this.NoData()
            } else {
              if (!this.headerState.isBlocked) {
                ImageStickyHeader({ state: this.headerState, expanded: this.showOriginal }) {
                  this.Preview()
                }
              }
              Column() {
                this.Controls()
              }
              .padding({ left: 20, right: 20, top: 20 })
            }
          }
          .padding({ bottom: 100 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.pickerFor !== -2) {
        ColorPickerSheet({
          color: this.pickerColor,
          allowAlpha: true,
          pipetteImage: this.img?.pixelMap,
          onSelected: (c: number) => {
            if (this.pickerFor === -1) {
              this.addColor = c;
              this.setParams((p: GradientParams) => {
                p.stops.push(new ColorStop(1, c));
              });
            } else if (this.pickerFor === 1000) {
              if (this.selPoint >= 0) {
                this.setPointColor(this.selPoint, c);
              }
            } else if (this.pickerFor >= 0) {
              const i = this.pickerFor;
              this.setParams((p: GradientParams) => {
                if (p.stops[i]) {
                  p.stops[i] = new ColorStop(p.stops[i].pos, c);
                }
              });
            }
          },
          onDismiss: () => {
            this.pickerFor = -2;
          }
        })
      }
      if (this.editHexFor >= 0) {
        HexEditDialog({
          initial: this.editHex,
          onApply: (c: number) => {
            const i = this.editHexFor;
            this.setParams((p: GradientParams) => {
              if (p.stops[i]) {
                p.stops[i] = new ColorStop(p.stops[i].pos, c);
              }
            });
          },
          onDismiss: () => {
            this.editHexFor = -1;
          }
        })
      }
      if (this.showCompare && this.img?.pixelMap) {
        CompareSheet({
          before: this.img.pixelMap,
          after: this.compareAfter,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }
      if (this.showPickDialog) {
        Stack() {
          Column().width('100%').height('100%').backgroundColor('#99000000')
            .onClick(() => {
              this.showPickDialog = false;
            })
          Column() {
            OneTimePickContent({
              onPick: (mode: number) => {
                this.showPickDialog = false;
                this.pick(mode);
              },
              onClose: () => {
                this.showPickDialog = false;
              }
            })
          }
          .padding(24)
        }
        .width('100%')
        .height('100%')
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
            this.goBack();
          }
        })
      }
      if (this.busy || this.loading) {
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
