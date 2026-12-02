// Port of feature/load-net-image: LoadNetImageContent (AdaptiveLayoutScreen, portrait) + LoadNetImageComponent,
// ParsedImagePreview, LoadNetImageUrlTextField, ParsedImagesSelection (ImagesPreviewWithSelection),
// LoadNetImageTopAppBarActions (select all / count pill / clear), LoadNetImageAdaptiveActions (share, zoom),
// LoadNetImageActionButtons (paste link / edit + save).
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { AppNav } from '../common/Nav';
import { NetImage, parseImages } from '../common/NetImages';
import {
  copyImageToClipboard, encode, SaveProgress, saveManyWithProgress, shareUris, writeCache
} from '../common/ImageCore';
import { showFailureToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { showConfetti } from '../common/Confetti';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { SavingOverlay } from '../components/SavingOverlay';
import { ShareActions } from '../components/ShareActions';
import { ProcessImagesSheet } from '../components/ProcessImagesSheet';
import { ZoomView } from '../components/ZoomView';
import { TransparencyChecker } from '../components/Checker';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';

@ComponentV2
export struct LoadNetTool {
  @Param initialUrl: string = '';
  colors: ColorScheme = appSettings.colors;
  @Local targetUrl: string = '';
  @Local images: NetImage[] = [];
  // ImageFrames: All, or ManualSelection of 0-based positions
  @Local allSelected: boolean = true;
  @Local manual: number[] = [];
  @Local loading: boolean = false;
  @Local saving: boolean = false;
  @Local done: number = 0;
  @Local left: number = -1;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local fieldFocused: boolean = false;
  @Local showZoom: boolean = false;
  @Local showEdit: boolean = false;
  @Local editUris: string[] = [];
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private requestId: number = 0;
  private timer: number = -1;
  private progress: SaveProgress = new SaveProgress();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = 1;
    if (this.initialUrl.length > 0) {
      this.updateTargetUrl(this.initialUrl);
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
    appSettings.setContentColor(undefined);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  bitmap(): image.PixelMap | undefined {
    return this.images.length > 0 ? this.images[0].pixelMap : undefined;
  }

  // updateTargetUrl: debouncedImageCalculation (parse the page, the first image becomes the bitmap)
  updateTargetUrl(v: string): void {
    if (v === this.targetUrl) {
      return;
    }
    this.targetUrl = v;
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.load(v), 300);
  }

  async load(url: string): Promise<void> {
    const id = ++this.requestId;
    this.loading = true;
    let unknownHost = false;
    const list = url.trim().length === 0 ? [] : await parseImages(url, () => {
      unknownHost = true;
    });
    if (id !== this.requestId) {
      return;
    }
    if (unknownHost && url.trim().length > 0) {
      // AppToastHost.showNoConnection
      showFailureToast(tr('unknown_host'));
    }
    this.images = list;
    this.loading = false;
    const pm = this.bitmap();
    if (pm) {
      autoContentColors(pm);
    } else {
      appSettings.setContentColor(undefined);
    }
  }

  positions(): number[] {
    if (this.allSelected) {
      return this.images.map((_n: NetImage, i: number) => i);
    }
    return this.manual.filter((i: number) => i < this.images.length).sort((a: number, b: number) => a - b);
  }

  isSelected(i: number): boolean {
    return this.allSelected || this.manual.indexOf(i) >= 0;
  }

  toggle(i: number): void {
    const cur = this.positions();
    const next = cur.indexOf(i) >= 0 ? cur.filter((k: number) => k !== i) : cur.concat([i]);
    if (next.length === this.images.length) {
      this.allSelected = true;
      this.manual = [];
    } else {
      this.allSelected = false;
      this.manual = next;
    }
  }

  selectAll(): void {
    this.allSelected = true;
    this.manual = [];
  }

  clearSelection(): void {
    this.allSelected = false;
    this.manual = [];
  }

  async pngOf(i: number): Promise<ArrayBuffer> {
    return encode(this.images[i].pixelMap!, 'image/png', 100);
  }

  nameOf(i: number): string {
    const info = this.images[i].pixelMap!.getImageInfoSync();
    return constructImageFilename(SaveTarget.of('', info.size.width, info.size.height, 'png'));
  }

  async saveBitmaps(): Promise<void> {
    const pos = this.positions();
    if (pos.length === 0) {
      return;
    }
    this.progress = new SaveProgress();
    this.progress.onProgress = (d: number, t: number) => {
      this.done = d;
      this.left = t;
    };
    this.done = 0;
    this.left = pos.length;
    this.saving = true;
    try {
      const n = await saveManyWithProgress(this.ctx(), pos.map((i: number) => this.nameOf(i)),
        (k: number) => this.pngOf(pos[k]), this.progress);
      this.saving = false;
      if (n > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', `${(e as Error).message ?? e}`));
    }
    this.saving = false;
  }

  // cacheImages: the selected images as PNG files in the cache
  async cacheImages(): Promise<string[]> {
    const pos = this.positions();
    this.done = 0;
    this.left = pos.length;
    this.saving = true;
    this.progress = new SaveProgress();
    const out: string[] = [];
    try {
      for (const i of pos) {
        if (this.progress.cancelled) {
          break;
        }
        out.push(writeCache(this.ctx(), this.nameOf(i), await this.pngOf(i)));
        this.done++;
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', `${(e as Error).message ?? e}`));
    }
    const cancelled = this.progress.cancelled;
    this.saving = false;
    return cancelled ? [] : out;
  }

  async performSharing(): Promise<void> {
    const uris = await this.cacheImages();
    if (uris.length > 0) {
      await shareUris(this.ctx(), uris, 'image/png');
      showConfetti();
    }
  }

  // cacheCurrentImage + Clipboard.copy: the first selected image
  async copyCurrent(): Promise<void> {
    const pos = this.positions();
    if (pos.length === 0) {
      return;
    }
    try {
      await copyImageToClipboard(this.images[pos[0]].pixelMap!);
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', `${(e as Error).message ?? e}`));
    }
  }

  async edit(): Promise<void> {
    const uris = await this.cacheImages();
    if (uris.length > 0) {
      this.editUris = uris;
      this.showEdit = true;
    }
  }

  async paste(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const t = data.getPrimaryText();
      if (t) {
        this.updateTargetUrl(t);
      }
    } catch (e) {
    }
  }

  // ------------------------------------------------------------------ UI

  @Builder
  IconBtn(icon: string, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  // LoadNetImageTopAppBarActions
  @Builder
  TopActions() {
    if (this.bitmap() === undefined) {
      TopAppBarEmoji()
    } else if (this.images.length > 1) {
      Row() {
        if (this.positions().length !== this.images.length) {
          this.IconBtn('Outlined.SelectAll', 'Select All', () => this.selectAll())
        }
        if (this.positions().length !== 0) {
          Row() {
            Text(`${this.positions().length}`)
              .fontSize(20)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ left: 8 })
            this.IconBtn('Rounded.Close', tr('close'), () => this.clearSelection())
          }
          .padding({ left: 12 })
          .margin(8)
          .borderRadius(24)
          .backgroundColor(this.colors.surfaceContainerHighest)
        }
      }
    }
  }

  // ImageNotPickedWidget(text = type_image_link): tapping it pastes the clipboard text
  @Builder
  NotPicked() {
    Column() {
      Stack() {
        Path()
          .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
          .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
          .stroke(Color.Transparent)
          .width(100)
          .height(100)
        AppIcon({
          name: 'TwoTone.ImageDownload',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(tr('type_image_link'))
        .fontSize(16)
        .fontColor(this.colors.onSurfaceVariant)
        .textAlign(TextAlign.Center)
        .padding(16)
    }
    .padding({ left: 4, right: 4, top: 20, bottom: 0 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
    .margin(20)
  }

  // ParsedImagePreview: the picture in a container (8 dp padding), its own aspect ratio; 140 dp "No image" box
  @Builder
  Preview() {
    Column() {
      if (this.bitmap() !== undefined) {
        Stack() {
          TransparencyChecker()
          Image(this.bitmap()!)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
            .zIndex(1)
        }
        .width('100%')
        .aspectRatio(this.aspect())
        .borderRadius(8)
        .clip(true)
      } else if (this.loading) {
        Stack() {
          LoadingProgress().width(48).height(48).color(this.colors.primary)
        }
        .width('100%')
        .height(140)
      } else {
        Column() {
          AppIcon({ name: 'Rounded.BrokenImageAlt', color: this.colors.onSurface, iconSize: 64 })
            .margin({ top: 8, bottom: 8, left: 16, right: 16 })
          Text(tr('no_image')).fontSize(14).fontColor(this.colors.onSurface)
        }
        .width('100%')
        .height(140)
        .justifyContent(FlexAlign.Center)
        .borderRadius(8)
        .backgroundColor(this.colors.surfaceContainer)
      }
    }
    .constraintSize({ maxHeight: '100%' })
    .aspectRatio(this.bitmap() !== undefined ? this.aspect() : undefined)
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  aspect(): number {
    const pm = this.bitmap();
    if (!pm) {
      return 2;
    }
    const info = pm.getImageInfoSync();
    return info.size.width / Math.max(1, info.size.height);
  }

  // LoadNetImageUrlTextField: RoundedTextField(label = image_link, multi-line) + Cancel end icon in a container
  @Builder
  UrlField() {
    Column() {
      Row() {
        Column() {
          // OutlinedTextField label: inside the field while it is empty and unfocused, above the text otherwise
          if (this.fieldFocused || this.targetUrl.length > 0) {
            Text(tr('image_link'))
              .fontSize(12)
              .fontColor(this.fieldFocused ? this.colors.primary : this.colors.onSurfaceVariant)
              .margin({ left: 16, top: 8 })
          }
          TextArea({
            text: this.targetUrl,
            placeholder: this.fieldFocused || this.targetUrl.length > 0 ? '' : tr('image_link')
          })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .placeholderFont({ size: 16 })
            .backgroundColor(Color.Transparent)
            .padding({
              left: 16, right: 8,
              top: this.fieldFocused || this.targetUrl.length > 0 ? 2 : 16,
              bottom: this.fieldFocused || this.targetUrl.length > 0 ? 10 : 16
            })
            .onFocus(() => {
              this.fieldFocused = true;
            })
            .onBlur(() => {
              this.fieldFocused = false;
            })
            .onChange((v: string) => {
              if (this.fieldFocused) {
                this.updateTargetUrl(v);
              }
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.targetUrl.trim().length > 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Outlined.Cancel', color: this.colors.onSurfaceVariant })
          }
          .width(48)
          .height(48)
          .margin({ right: 4 })
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('cancel'))
          .onClick(() => this.updateTargetUrl(''))
        }
      }
      .width('100%')
      .borderRadius(16)
      .border({
        width: this.fieldFocused ? 2 : 1,
        color: this.fieldFocused ? this.colors.primary : this.colors.outline
      })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .padding(8)
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  gridRows(): number {
    const h = Math.min(130 * this.images.length, 420);
    return Math.max(1, Math.floor((h - 40 + 8) / 128));
  }


  gridCell(): number {
    const h = Math.min(130 * this.images.length, 420);
    const rows = this.gridRows();
    return (h - 40 - 8 * (rows - 1)) / rows;
  }

  @Builder
  Tile(i: number, cell: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        TransparencyChecker()
        Image(this.images[i].pixelMap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .zIndex(1)
      }
      .width('100%')
      .height('100%')
      .borderRadius(this.isSelected(i) ? 12 : 0)
      .clip(true)

      Column().width('100%').height('100%').backgroundColor('#52000000').zIndex(1)
        .borderRadius(this.isSelected(i) ? 12 : 0)
      Text(`${i + 1}`)
        .fontSize(24)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .position({ x: '50%', y: '50%' })
        .translate({ x: '-50%', y: '-50%' })
        .zIndex(2)
      if (this.isSelected(i)) {
        Row() {
          AppIcon({ name: 'Rounded.CheckCircle', color: this.colors.primary })
        }
        .margin(4)
        .borderRadius(14)
        .backgroundColor(this.colors.secondaryContainer)
        .zIndex(3)
      } else {
        AppIcon({ name: 'Rounded.RadioButtonUnchecked', color: '#B3FFFFFF' }).margin(6).zIndex(3)
      }
    }
    .width(cell)
    .height(cell)
    .padding(this.isSelected(i) ? 10 : 0)
    .borderRadius(4)
    .clip(true)
    .backgroundColor(this.colors.secondaryContainer)
    .animation({ duration: motion(200) })
    .onClick(() => this.toggle(i))
  }

  // ParsedImagesSelection: shown with more than one image
  @Builder
  Selection() {
    if (this.images.length > 1) {
      Grid() {
        ForEach(this.images, (_n: NetImage, i: number) => {
          GridItem() {
            this.Tile(i, this.gridCell())
          }
        }, (n: NetImage, i: number) => `${i}-${n.url}-${this.isSelected(i)}`)
      }
      .rowsTemplate(new Array<string>(this.gridRows()).fill('1fr').join(' '))
      .rowsGap(8)
      .columnsGap(8)
      // contentPadding 20 inside negativePadding(horizontal = 20): the tiles line up with the field above
      .padding({ top: 20, bottom: 20 })
      .width('100%')
      .height(Math.min(130 * this.images.length, 420))
      .scrollBar(BarState.Off)
    }
  }

  @Builder
  Fab(icon: string, text: string, label: string, color: string, content: string, action: () => void,
    longAction?: () => void) {
    Row() {
      AppIcon({ name: icon, color: content })
      if (text.length > 0) {
        Text(text).fontSize(16).fontWeight(FontWeight.Medium).fontColor(content).margin({ left: 12 })
      }
    }
    .height(56)
    .constraintSize({ minWidth: 56 })
    .padding({ left: 16, right: text.length > 0 ? 20 : 16 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(16)
    .backgroundColor(color)
    .shadow(fabShadow())
    .accessibilityText(label)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        if (longAction !== undefined) {
          longAction();
        }
      }),
      TapGesture().onAction(() => action())))
  }

  // BottomButtonsBlock: no data = the "Paste link" button as a container in the middle; else actions (share,
  // zoom) + Edit (secondary) + Save (primary)
  @Builder
  Buttons() {
    Row() {
      if (this.images.length === 0) {
        Blank()
        // HarmonyOS reads the clipboard only from the PasteButton security component (label: the system "Paste")
        PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Normal })
          .height(56)
          .padding({ left: 16, right: 20 })
          .borderRadius(16)
          .fontSize(16)
          .iconColor(this.colors.onPrimaryContainer)
          .fontColor(this.colors.onPrimaryContainer)
          .backgroundColor(this.colors.primaryContainer)
          .onClick((_e: ClickEvent, result: PasteButtonOnClickResult) => {
            if (result === PasteButtonOnClickResult.SUCCESS) {
              this.paste();
            }
          })
        Blank()
      } else {
        ShareActions({
          withEdit: false,
          onShare: () => {
            this.performSharing();
          },
          onCopy: () => {
            this.copyCurrent();
          }
        })
        if (this.bitmap() !== undefined) {
          this.IconBtn('Outlined.ZoomIn', tr('zoom'), () => {
            this.showZoom = true;
          })
        }
        Blank()
        this.Fab('Outlined.ImageEdit', '', tr('edit'), this.colors.tertiaryContainer, this.colors.onTertiaryContainer,
          () => {
            this.edit();
          })
        Blank().width(8).layoutWeight(0)
        // long press = OneTimeSaveLocationSelectionDialog
        this.Fab('Rounded.Save', '', tr('save'), this.colors.primaryContainer, this.colors.onPrimaryContainer, () => {
          this.saveBitmaps();
        }, () => {
          openOneTimeSave(() => this.saveBitmaps(), false);
        })
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.bitmap(),
      onClose: () => {
        this.showZoom = false;
      }
    })
  }

  @Builder
  EditSheet() {
    ProcessImagesSheet({
      uris: this.editUris,
      onDismiss: () => {
        this.showEdit = false;
      }
    })
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.loading ? tr('loading') : tr('load_image_from_net'),
          collapse: this.collapse,
          emoji: '',
          onBack: () => AppNav.forceBack()
        }) {
          this.TopActions()
        }

        if (this.targetUrl.length > 0 && this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState }) {
            this.Preview()
          }
        }
        Scroll(this.scroller) {
          Column({ space: 8 }) {
            if (this.targetUrl.length === 0) {
              this.NotPicked()
            } else if (!this.headerState.isBlocked) {
              ImageStickyHeader({ state: this.headerState }) {
                this.Preview()
              }
            }
            Column({ space: 8 }) {
              this.UrlField()
              this.Selection()
            }
            .padding({ left: 20, right: 20, bottom: 20 })
          }
          .width('100%')
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })

        this.Buttons()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
      .bindSheet($$this.showEdit, this.EditSheet(), {
        height: SheetSize.LARGE,
        dragBar: true,
        showClose: false,
        backgroundColor: this.colors.surfaceContainerLow
      })

      // LoadingDialog(isSaving, done, left, onCancelLoading)
      if (this.saving) {
        SavingOverlay({
          done: this.done,
          total: this.left < 0 ? 0 : this.left,
          onCancel: () => {
            this.progress.cancelled = true;
            this.saving = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })
  }
}
