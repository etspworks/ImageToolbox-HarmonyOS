import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { fabShadow } from '../common/Container';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { loadImage } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { markChanged } from '../common/ToolGuard';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ZoomView } from '../components/ZoomView';
import { byIndex } from '../components/Shapes';
import { ASCII_GRADIENTS, AsciiConverter, DEFAULT_ASCII_GRADIENT, fitWithin, negative } from '../common/Ascii';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';
import { toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';

const K_ASCII_CUSTOM_GRADIENTS = 'ASCII_CUSTOM_GRADIENTS';
// AsciiParams.Default: fontSize 10, black background; the ASCII Art screen uses isGrayscale = true
const DEFAULT_FONT_SIZE = 10;
const BG_BLACK = 0xFF000000;
// the preview is rendered on the image scaled to this longer side (Coil loads a display-sized bitmap)
const PREVIEW_SIDE = 1024;
const ZOOM_SIDE = 2048;

class AsciiSnapshot {
  gradient: string = DEFAULT_ASCII_GRADIENT;
  fontSize: number = DEFAULT_FONT_SIZE;
  invert: boolean = false;

  constructor(g: string, f: number, i: boolean) {
    this.gradient = g;
    this.fontSize = f;
    this.invert = i;
  }

  same(o: AsciiSnapshot): boolean {
    return o.gradient === this.gradient && o.fontSize === this.fontSize && o.invert === this.invert;
  }
}

// Port of feature/ascii-art AsciiArtContent + AsciiArtControls + AsciiArtComponent
@ComponentV2
export struct AsciiArtTool {
  @Param initialUri: string = '';
  colors: ColorScheme = appSettings.colors;
  @Local uri: string = '';
  @Local source: image.PixelMap | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local zoomPm: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local loading: boolean = false;
  @Local gradient: string = DEFAULT_ASCII_GRADIENT;
  @Local fontSize: number = DEFAULT_FONT_SIZE;
  @Local isInvert: boolean = false;
  @Local customGradients: string[] = [];
  @Local undoStack: AsciiSnapshot[] = [];
  @Local redoStack: AsciiSnapshot[] = [];
  @Local showZoom: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local statusBarHeight: number = 0;
  private small: image.PixelMap | undefined = undefined;
  private gen: number = 0;
  private pendingBefore: AsciiSnapshot | undefined = undefined;
  private pendingTimer: number = -1;
  private renderTimer: number = -1;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.customGradients = appSettings.getArr(K_ASCII_CUSTOM_GRADIENTS);
    if (this.initialUri.length > 0) {
      this.setUri(this.initialUri);
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.pendingTimer);
    clearTimeout(this.renderTimer);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  async pick(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length > 0) {
      this.setUri(res[0]);
    }
  }

  // setUri: clears the history and the changes flag
  async setUri(u: string): Promise<void> {
    this.undoStack = [];
    this.redoStack = [];
    this.pendingBefore = undefined;
    // shouldDisableBackHandler = true: no exit confirmation on this screen
    markChanged(false);
    this.loading = true;
    this.uri = u;
    try {
      const li = await loadImage(u);
      this.source = li.pixelMap;
      autoContentColors(li.pixelMap);
      this.aspect = li.width / Math.max(1, li.height);
      this.small = li.pixelMap ? await fitWithin(li.pixelMap, PREVIEW_SIDE) : undefined;
      await this.render();
    } catch (e) {
      this.preview = undefined;
    }
    this.loading = false;
  }

  snapshot(): AsciiSnapshot {
    return new AsciiSnapshot(this.gradient, this.fontSize, this.isInvert);
  }

  apply(s: AsciiSnapshot): void {
    this.gradient = s.gradient;
    this.fontSize = s.fontSize;
    this.isInvert = s.invert;
    this.scheduleRender();
  }

  // getAsciiTransformations: negative (when inverted) then the ASCII filter (grayscale on black)
  async transformed(src: image.PixelMap): Promise<image.PixelMap> {
    const input = this.isInvert ? await negative(src) : src;
    return new AsciiConverter(this.fontSize, this.gradient).toBitmap(input, BG_BLACK, true);
  }

  async render(): Promise<void> {
    const src = this.small;
    if (!src) {
      return;
    }
    const id = ++this.gen;
    try {
      const pm = await this.transformed(src);
      if (id === this.gen) {
        this.preview = pm;
      }
    } catch (e) {
      // too few columns: the transformation fails and Coil shows the source image
      if (id === this.gen) {
        this.preview = src;
      }
    }
  }

  scheduleRender(): void {
    clearTimeout(this.renderTimer);
    this.renderTimer = setTimeout(() => {
      this.render();
    }, 150);
  }

  // beginPendingHistoryTransaction + schedulePendingHistoryCommit
  beginPending(): void {
    if (!this.pendingBefore) {
      this.pendingBefore = this.snapshot();
    }
    clearTimeout(this.pendingTimer);
    this.pendingTimer = setTimeout(() => this.finalizePending(), 500);
  }

  finalizePending(): void {
    clearTimeout(this.pendingTimer);
    const before = this.pendingBefore;
    this.pendingBefore = undefined;
    if (before && !before.same(this.snapshot())) {
      this.undoStack = this.undoStack.concat([before]);
      this.redoStack = [];
    }
  }

  setGradient(g: string): void {
    if (g !== this.gradient) {
      this.beginPending();
      this.gradient = g;
      this.scheduleRender();
    }
  }

  setFontSize(v: number): void {
    const r = Math.round(v * 100) / 100;
    if (r !== this.fontSize) {
      this.beginPending();
      this.fontSize = r;
      this.scheduleRender();
    }
  }

  toggleInvert(): void {
    this.finalizePending();
    const before = this.snapshot();
    this.isInvert = !this.isInvert;
    this.undoStack = this.undoStack.concat([before]);
    this.redoStack = [];
    this.scheduleRender();
  }

  undo(): void {
    this.finalizePending();
    if (this.undoStack.length === 0) {
      return;
    }
    const s = this.undoStack[this.undoStack.length - 1];
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.redoStack = this.redoStack.concat([this.snapshot()]);
    this.apply(s);
  }

  redo(): void {
    this.finalizePending();
    if (this.redoStack.length === 0) {
      return;
    }
    const s = this.redoStack[this.redoStack.length - 1];
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.undoStack = this.undoStack.concat([this.snapshot()]);
    this.apply(s);
  }

  // convertToAsciiString (on the full image, luma reversed when inverted)
  async asciiString(): Promise<string | undefined> {
    if (!this.source) {
      return undefined;
    }
    try {
      return await new AsciiConverter(this.fontSize, this.gradient, this.isInvert).toText(this.source);
    } catch (e) {
      return undefined;
    }
  }

  async copy(): Promise<void> {
    const s = await this.asciiString();
    if (s === undefined) {
      return;
    }
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, s));
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
      toasts.showToast({ message: tr('data_is_too_large_to_copy') });
    }
  }

  // ContextUtils.shareText: system share sheet with the text
  async share(): Promise<void> {
    const s = await this.asciiString();
    if (s === undefined) {
      return;
    }
    const data = new systemShare.SharedData({ utd: utd.UniformDataType.PLAIN_TEXT, content: s });
    const controller = new systemShare.ShareController(data);
    await controller.show(this.ctx(), {
      previewMode: systemShare.SharePreviewMode.DEFAULT,
      selectionMode: systemShare.SelectionMode.SINGLE
    });
  }

  async openZoom(): Promise<void> {
    if (!this.source) {
      return;
    }
    this.zoomPm = this.preview;
    this.showZoom = true;
    try {
      const big = await fitWithin(this.source, ZOOM_SIDE);
      this.zoomPm = await this.transformed(big);
    } catch (e) {
    }
  }

  // filter like the source: distinct chars, no whitespace
  cleanGradient(v: string): string {
    const seen = new Set<string>();
    const out: string[] = [];
    Array.from(v).forEach((c: string) => {
      if (c.trim().length > 0 && !seen.has(c)) {
        seen.add(c);
        out.push(c);
      }
    });
    return out.join('');
  }

  gradientItems(): string[] {
    const custom = this.customGradients.filter((g: string) => ASCII_GRADIENTS.indexOf(g) < 0);
    return ASCII_GRADIENTS.concat(custom);
  }

  // toggleCustomAsciiGradient
  toggleCustom(g: string): void {
    const i = this.customGradients.indexOf(g);
    if (i >= 0) {
      this.customGradients = this.customGradients.filter((x: string) => x !== g);
    } else {
      this.customGradients = this.customGradients.concat([g]);
    }
    appSettings.put(K_ASCII_CUSTOM_GRADIENTS, this.customGradients);
  }

  @Builder
  PickDialog() {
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
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.zoomPm, onClose: () => {
        this.showZoom = false;
      }
    })
  }

  @Builder
  IconBtn(icon: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.4)
    .backgroundColor(Color.Transparent)
    .onClick(action)
  }

  @Builder
  GradientGroup() {
    Column({ space: 8 }) {
      // RoundedTextField with the label and the save / delete button for custom gradients
      Row() {
        Column() {
          Text(tr('gradient')).fontSize(12).fontColor(this.colors.onSurfaceVariant)
          TextInput({ text: this.gradient })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding(0)
            .height(28)
            .onChange((v: string) => {
              const c = this.cleanGradient(v);
              this.setGradient(c);
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.gradient.length > 1 && ASCII_GRADIENTS.indexOf(this.gradient) < 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({
              name: this.customGradients.indexOf(this.gradient) >= 0 ? 'Outlined.Delete' : 'Outlined.Save',
              color: this.colors.onSurface
            })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .accessibilityText(this.customGradients.indexOf(this.gradient) >= 0 ? 'delete' : 'add')
          .onClick(() => this.toggleCustom(this.gradient))
        }
      }
      .width('100%')
      .padding({ left: 16, right: 4, top: 8, bottom: 8 })
      .borderRadius(18)
      .border({ width: 1, color: this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)

      // EnhancedButtonGroup (scrolls horizontally)
      Scroll() {
        Row({ space: 2 }) {
          ForEach(this.gradientItems(), (g: string, i: number) => {
            Text(g)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .maxLines(1)
              .fontColor(g === this.gradient ? this.colors.onPrimary : this.colors.onSurface)
              .padding({ left: 16, right: 16 })
              .height(40)
              .borderRadius(g === this.gradient ? 20 :
                (i === 0 ? { topLeft: 20, bottomLeft: 20, topRight: 4, bottomRight: 4 } :
                  (i === this.gradientItems().length - 1 ?
                    { topLeft: 4, bottomLeft: 4, topRight: 20, bottomRight: 20 } : 4)))
              .backgroundColor(g === this.gradient ? this.colors.primary : this.colors.surfaceContainerHigh)
              .onClick(() => this.setGradient(g))
          }, (g: string) => g)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
    .padding(8)
    .borderRadius(byIndex(0, 3))
    .backgroundColor(this.colors.surface)
  }

  @Builder
  Controls() {
    Column({ space: 4 }) {
      // TitleItem(params, Build)
      Row() {
        IconBox({ name: 'Rounded.Build' })
        Text(tr('params')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          .margin({ left: 12 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 12 })

      Column({ space: 4 }) {
        this.GradientGroup()
        EnhancedSliderItem({
          value: this.fontSize,
          title: tr('font_size'),
          min: 1,
          max: 100,
          decimals: 2,
          behaveAsContainer: true,
          containerColor: this.colors.surface,
          radius: byIndex(1, 3),
          onValue: (v: number) => this.setFontSize(v),
          onFinished: (v: number) => this.setFontSize(v)
        })
        // PreferenceRowSwitch(invert_colors)
        Row() {
          IconBox({ name: 'Rounded.InvertColors' })
          Column() {
            Text(tr('invert_colors')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(tr('invert_colors_ascii_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 16, right: 8 })

          AppSwitch({ checked: this.isInvert, interactive: true, onChange: () => this.toggleInvert() })
        }
        .width('100%')
        .padding(16)
        .borderRadius(byIndex(2, 3))
        .backgroundColor(this.colors.surface)
        .onClick(() => this.toggleInvert())
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 12 })
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
  }

  @Builder
  PickFab(extended: boolean) {
    Row() {
      AppIcon({ name: 'Rounded.AddPhotoAlt', color: extended ? this.colors.onPrimaryContainer : this.colors.onTertiaryContainer })
      if (extended) {
        Text(tr('pick_image_alt')).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onPrimaryContainer).margin({ left: 16 })
      }
    }
    .height(extended ? 64 : 56)
    .width(extended ? undefined : 56)
    .justifyContent(FlexAlign.Center)
    .padding({ left: extended ? 20 : 0, right: extended ? 24 : 0 })
    .borderRadius(extended ? 18 : 16)
    .backgroundColor(extended ? this.colors.primaryContainer : this.colors.tertiaryContainer)
    .shadow(fabShadow())
    .accessibilityText(tr('pick_image_alt'))
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        this.showPickDialog = true;
      }),
      TapGesture().onAction(() => {
        this.pick();
      })))
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Column() {
          Row() {
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
            }
            .width(48)
            .height(48)
            .backgroundColor(Color.Transparent)
            .onClick(() => AppNav.back())

            Blank()
            if (this.uri.length === 0) {
              TopAppBarEmoji()
            } else {
              this.IconBtn('Outlined.ZoomIn', () => true, () => {
                this.openZoom();
              })
            }
          }
          .width('100%')
          .height(64)
          .padding({ left: 4, right: 4 })
          .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

          Row() {
            Text(tr('ascii_art'))
              .fontSize(28)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
            if (this.loading) {
              LoadingProgress().width(28).height(28).color(this.colors.primary).margin({ left: 8 })
            }
          }
          .padding({ left: 16, right: 16 })
          .margin({ top: 20 })
          .alignSelf(ItemAlign.Start)
        }
        .width('100%')
        .height(152 + this.statusBarHeight)
        .padding({ top: this.statusBarHeight })
        .backgroundColor(this.colors.surfaceContainer)

        Scroll() {
          Column({ space: 16 }) {
            if (this.uri.length === 0) {
              if (!this.loading) {
                // ImageNotPickedWidget
                Column() {
                  Stack() {
                    AppIcon({ name: 'Outlined.Ascii', color: this.colors.onSurfaceVariant, iconSize: 56 })
                  }
                  .width(100)
                  .height(100)
                  .borderRadius(36)
                  .backgroundColor(this.colors.primaryContainer)

                  Text(tr('pick_image')).fontSize(16).fontColor(this.colors.onSurface).margin({ top: 16 })
                }
                .padding({ left: 20, right: 20, top: 20, bottom: 24 })
                .borderRadius(Sh.sRadius(Sh.corner(20)))
                .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
                .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
                .onClick(() => this.pick())
              }
            } else {
              // Picture(container medium, aspect ratio of the image, FillBounds) with the transformations
              Stack() {
                if (this.preview) {
                  Image(this.preview)
                    .width('100%')
                    .height('100%')
                    .objectFit(ImageFit.Fill)
                    .borderRadius(12)
                }
              }
              .height(210)
              .aspectRatio(this.aspect)
              .padding(4)
              .borderRadius(16)
              .backgroundColor(this.colors.surfaceContainerLow)

              this.Controls()
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 20, bottom: 120 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)

        if (this.uri.length > 0) {
          // BottomButtonsBlock: [share, undo/redo] .. [pick (secondary)] [copy (primary)]
          Row() {
            this.IconBtn('Outlined.Share', () => this.source !== undefined, () => {
              this.share();
            })
            Row() {
              this.IconBtn('Rounded.Undo', () => this.undoStack.length > 0 || this.pendingBefore !== undefined,
                () => this.undo())
              this.IconBtn('Rounded.Redo', () => this.redoStack.length > 0, () => this.redo())
            }
            .padding(2)
            .margin({ left: 4 })
            .borderRadius(28)
            .backgroundColor(this.colors.surfaceContainerHigh)

            Blank()
            this.PickFab(false)
            Row() {
              AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onPrimaryContainer })
            }
            .width(72)
            .height(56)
            .margin({ left: 8 })
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(this.colors.primaryContainer)
            .accessibilityText(tr('copy'))
            .onClick(() => {
              this.copy();
            })
          }
          .width('100%')
          .height(80 + (AppStorage.get<number>('navBarHeight') ?? 0))
          .padding({ left: 8, right: 12, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
          .backgroundColor(this.colors.surfaceContainer)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.uri.length === 0) {
        Column() {
          this.PickFab(true)
        }
        .margin({ bottom: 24 + (AppStorage.get<number>('navBarHeight') ?? 0) })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
