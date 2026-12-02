import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { showConfetti } from '../common/Confetti';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import { extOf, fileNameOf, humanSize, shareUris } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { SORT_TYPES, sortUris } from '../common/UriSort';
import { LargeTopBar } from '../components/LargeTopBar';
import { ImagePager, PreviewItem } from '../components/UrisPreview';
import { ModalSheet } from '../components/ModalSheet';
import { AlertOverlay } from '../components/AlertOverlay';
import { ProcessImagesSheet } from '../components/ProcessImagesSheet';
import { byIndex } from '../components/Shapes';
import { fabShadow, motion } from '../common/Container';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';

const CELL = 120;
const SPACING = 8;
const IMAGE_EXTS: string[] = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'gif', 'bmp', 'svg', 'avif', 'ico', 'jxl',
  'tif', 'tiff', 'dng', 'qoi'];

// Image Preview (feature/image-preview): a grid of the picked images (ImagePreviewGrid / ImagesPreviewWithSelection,
// adaptive 120 vp cells, 8 vp apart), a tap opens the ImagePager, a long press starts the selection (the FABs become
// Edit + Share, the bar shows select-all and the count chip). Sorting, adding (end tile) and folders (FolderOpen
// FAB with the loading dialog) as in the source; system back with images asks before closing.
@ComponentV2
export struct ImagePreviewTool {
  // Gallery (MediaPickerRootContentEmbeddable isGalleryMode): same grid and pager, "Gallery" title, the selection FAB
  // is Pick (Verified) and hands the selection to the tool chooser (onPicked = RootComponent.updateUris)
  @Param galleryMode: boolean = false;
  @Param uris: string[] = [];
  @Event onUrisChanged: (list: string[]) => void = () => {
  };
  @Event onPickLong: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local selected: number[] = [];
  @Local selectionMode: boolean = false;
  @Local pagerAt: number = -1;
  @Local showSort: boolean = false;
  @Local showEdit: boolean = false;
  @Local showExit: boolean = false;
  @Local loadingCount: number = -1;
  @Local w: number = 360;
  @Local sizes: Map<string, number> = new Map<string, number>();
  @Local navBarHeight: number = 0;
  private loadCancelled: boolean = false;
  private shown: boolean = true;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = true;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.onUris();
    // ImagePreviewGrid(initialShowImagePreviewDialog = initialUris != null): opened with images (Open with,
    // Screen.ImagePreview(uris)) -> the pager on the first one
    if (this.uris.length > 0) {
      this.pagerAt = 0;
    }
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  // the page is covered by another one (a tool opened from Edit): no back handler and no overlays then
  onShownChange(shown: boolean): void {
    this.shown = shown;
    if (!shown) {
      this.pagerAt = -1;
      this.showSort = false;
      this.showExit = false;
    }
    this.syncBackHandler();
  }

  syncBackHandler(): void {
    // ExitBackHandler(enabled = uris not empty), only while this page is the visible one
    const want = this.uris.length > 0 && this.shown;
    if (want && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!want && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  @Monitor('uris')
  onUris(): void {
    this.syncBackHandler();
    this.selected = this.selected.filter((i: number) => i < this.uris.length);
    if (this.selected.length === 0) {
      this.selectionMode = false;
    }
    this.loadSizes();
  }

  loadSizes(): void {
    const m = new Map<string, number>();
    for (const u of this.uris) {
      const known = this.sizes.get(u);
      if (known !== undefined) {
        m.set(u, known);
        continue;
      }
      try {
        const f = fs.openSync(u, fs.OpenMode.READ_ONLY);
        m.set(u, fs.statSync(f.fd).size);
        fs.closeSync(f);
      } catch (e) {
        m.set(u, 0);
      }
    }
    this.sizes = m;
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  columns(): number {
    return Math.max(1, Math.floor((this.w - 24 + SPACING) / (CELL + SPACING)));
  }

  cell(): number {
    const c = this.columns();
    return (this.w - 24 - SPACING * (c - 1)) / c;
  }

  selectedUris(): string[] {
    return this.selected.slice().sort((a: number, b: number) => a - b).map((i: number) => this.uris[i]);
  }

  toggle(i: number): void {
    if (this.selected.indexOf(i) >= 0) {
      this.selected = this.selected.filter((k: number) => k !== i);
    } else {
      this.selected = this.selected.concat([i]);
    }
    if (this.selected.length === 0) {
      this.selectionMode = false;
    }
  }

  async pick(): Promise<void> {
    const res = await pickImages(this.galleryMode ? 500 : 50);
    if (res.length > 0) {
      this.selected = [];
      this.selectionMode = false;
      this.onUrisChanged(res);
    }
  }

  async addMore(): Promise<void> {
    const res = await pickImages(this.galleryMode ? 500 : 50);
    if (res.length > 0) {
      this.onUrisChanged(this.uris.concat(res.filter((u: string) => this.uris.indexOf(u) < 0)));
    }
  }

  // rememberFolderPicker + updateUrisFromTree: every loadable image in the folder (and below), with the count
  async pickFolder(): Promise<void> {
    let folders: string[] = [];
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      folders = await new picker.DocumentViewPicker(this.ctx()).select(opts);
    } catch (e) {
      return;
    }
    if (folders.length === 0) {
      return;
    }
    this.loadCancelled = false;
    this.loadingCount = 0;
    const found: string[] = [];
    try {
      const root = folders[0];
      const rootPath = new fileUri.FileUri(root).path;
      const files = fs.listFileSync(rootPath, { recursion: true });
      for (const rel of files) {
        if (this.loadCancelled) {
          break;
        }
        if (IMAGE_EXTS.indexOf(extOf(rel).toLowerCase()) >= 0) {
          found.push(fileUri.getUriFromPath(rootPath + (rel.startsWith('/') ? rel : '/' + rel)));
          if (found.length % 10 === 0) {
            this.loadingCount = found.length;
            await new Promise<void>((resolve: () => void) => setTimeout(resolve, 1));
          }
        }
      }
    } catch (e) {
    }
    const cancelled = this.loadCancelled;
    this.loadingCount = -1;
    if (!cancelled && found.length > 0) {
      this.selected = [];
      this.selectionMode = false;
      this.onUrisChanged(found);
    }
  }

  share(list: string[]): void {
    shareUris(this.ctx(), list, 'image/*').catch(() => {
    });
  }

  @Builder
  BarIcon(icon: string, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(40)
    .height(40)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  Actions() {
    if (this.selected.length === 0) {
      if (this.uris.length > 0) {
        this.BarIcon('Rounded.FilterAlt', tr('sorting'), () => {
          this.showSort = true;
        })
      }
    } else {
      if (this.selected.length !== this.uris.length) {
        this.BarIcon('Outlined.SelectAll', 'Select All', () => {
          this.selected = this.uris.map((_u: string, i: number) => i);
        })
      }
      Row() {
        Text(`${this.selected.length}`)
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 20 })
        this.BarIcon('Rounded.Close', tr('close'), () => {
          this.selected = [];
          this.selectionMode = false;
        })
      }
      .margin(8)
      .borderRadius(28)
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
  }

  @Builder
  Tile(u: string, i: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        Image(u)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .backgroundColor(this.colors.surface)
        if (this.selectionMode) {
          Column().width('100%').height('100%').backgroundColor('#52000000').zIndex(1)
        }
        Text(extOf(fileNameOf(u)).toUpperCase())
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .textShadow({ radius: 6, color: '#66000000' })
          .position({ x: '100%', y: 0 })
          .translate({ x: '-100%' })
          .padding({ top: 10, right: 10 })
          .zIndex(2)
        Text(humanSize(this.sizes.get(u) ?? 0))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .textShadow({ radius: 6, color: '#66000000' })
          .position({ x: 0, y: '100%' })
          .translate({ y: '-100%' })
          .padding({ left: 10, bottom: 10 })
          .zIndex(2)
      }
      .width('100%')
      .height('100%')
      .padding(this.selected.indexOf(i) >= 0 ? 10 : 0)
      .borderRadius(this.selected.indexOf(i) >= 0 ? 26 : 0)
      .clip(true)
      .animation({ duration: motion(200) })

      if (this.selectionMode) {
        if (this.selected.indexOf(i) >= 0) {
          Row() {
            AppIcon({ name: 'Rounded.CheckCircle', color: this.colors.primary })
          }
          .margin(4)
          .borderRadius(14)
          .border({ width: 2, color: this.colors.secondaryContainer })
          .backgroundColor(this.colors.secondaryContainer)
          .zIndex(3)
        } else {
          AppIcon({ name: 'Rounded.RadioButtonUnchecked', color: '#B3FFFFFF' })
            .margin(6)
            .zIndex(3)
        }
      }
    }
    .width(this.cell())
    .height(this.cell())
    .borderRadius(4)
    .clip(true)
    .backgroundColor(this.colors.secondaryContainer)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        this.selectionMode = true;
        if (this.selected.indexOf(i) < 0) {
          this.selected = this.selected.concat([i]);
        }
      }),
      TapGesture().onAction(() => {
        if (this.selectionMode) {
          this.toggle(i);
        } else {
          this.pagerAt = i;
        }
      })))
  }

  @Builder
  Grid() {
    Scroll() {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.uris, (u: string, i: number) => {
          Column() {
            this.Tile(u, i)
          }
          .margin({ right: (i + 1) % this.columns() === 0 ? 0 : SPACING, bottom: SPACING })
        }, (u: string, i: number) => `${i}-${u}-${this.selected.indexOf(i) >= 0}-${this.selectionMode}-` +
          `${this.sizes.get(u) ?? -1}`)
        if (!this.selectionMode && this.uris.length > 0) {
          Stack() {
            AppIcon({
              name: 'Rounded.AddPhotoAlt',
              color: hexAlpha(this.colors.onTertiaryContainer, 0.8),
              iconSize: this.cell() * 0.4
            })
          }
          .width(this.cell())
          .height(this.cell())
          .borderRadius(4)
          .backgroundColor(hexAlpha(this.colors.tertiaryContainer, 0.3))
          .accessibilityText(tr('pick_images'))
          .onClick(() => {
            this.addMore();
          })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 12, bottom: 88 + this.navBarHeight })
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .onAreaChange((_o: Area, n: Area) => {
      this.w = Number(n.width);
    })
  }

  @Builder
  NotPicked() {
    Column() {
      Column() {
        Stack() {
          Path()
            .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
            .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
            .stroke(Color.Transparent)
            .width(100)
            .height(100)
          AppIcon({
            name: 'TwoTone.Landscape',
            color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
            iconSize: 76
          })
        }
        .width(100)
        .height(100)

        Text(tr('pick_image'))
          .fontSize(16)
          .fontColor(this.colors.onSurfaceVariant)
          .padding(16)
      }
      .padding({ left: 4, right: 4, top: 20, bottom: 0 })
      .borderRadius(Sh.sRadius(Sh.corner(20)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
      .margin({ top: 12 })
      .onClick(() => {
        this.pick();
      })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  Fabs() {
    Row({ space: 8 }) {
      Row() {
        AppIcon({
          name: this.selected.length > 0 ? (this.galleryMode ? 'Outlined.Verified' : 'Outlined.ImageEdit') :
            'Rounded.AddPhotoAlt',
          color: this.colors.onPrimaryContainer
        })
        Text(this.selected.length > 0 ? (this.galleryMode ? tr('pick') : tr('edit')) : tr('pick_image_alt'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onPrimaryContainer)
          .margin({ left: 16 })
      }
      .padding({ left: 16, right: 20 })
      .height(56)
      .borderRadius(Sh.sRadius(Sh.corner(16)))
      .backgroundColor(Sh.sBg(this.colors.primaryContainer))
      .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
      .shadow(Sh.sShadow(fabShadow()))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => {
          if (this.selected.length === 0) {
            this.onPickLong();
          }
        }),
        TapGesture().onAction(() => {
          if (this.selected.length > 0) {
            this.showEdit = true;
          } else {
            this.pick();
          }
        })))

      Row() {
        AppIcon({
          name: this.selected.length > 0 ? 'Rounded.Share' : 'Rounded.FolderOpen',
          color: this.colors.onSecondaryContainer
        })
      }
      .width(42)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(16)
      .backgroundColor(this.colors.secondaryContainer)
      .shadow(fabShadow())
      .accessibilityText(this.selected.length > 0 ? tr('share') : tr('folder'))
      .onClick(() => {
        if (this.selected.length > 0) {
          this.share(this.selectedUris());
        } else {
          this.pickFolder();
        }
      })
    }
    .margin({
      bottom: 16 + this.navBarHeight,
      left: appSettings.num('alignment', 1) === 1 ? 0 : 16,
      right: appSettings.num('alignment', 1) === 1 ? 0 : 16
    })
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
            this.onUrisChanged(sortUris(this.uris, i));
          })
      }, (k: string) => k)
    }
    .padding(8)
  }

  @Builder
  Overlays() {
    if (this.pagerAt >= 0) {
      ImagePager({
        items: this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u))),
        start: this.pagerAt,
        withEdit: true,
        onClose: () => {
          this.pagerAt = -1;
        },
        onShare: (i: number) => {
          this.share([this.uris[i]]);
        }
      })
    } else if (this.showSort) {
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
    } else if (this.showExit) {
      AlertOverlay({
        icon: 'Outlined.ImageSearch',
        title: this.galleryMode ? tr('gallery_picker') : tr('image_preview'),
        text: tr('preview_closing'),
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
          AppNav.forceBack();
        }
      })
    } else if (this.loadingCount >= 0) {
      // FolderImagePickerLoadingDialog
      AlertOverlay({
        icon: 'Rounded.FolderOpen',
        title: tr('loading'),
        text: `${this.loadingCount}`,
        confirmText: tr('cancel'),
        onConfirm: () => {
          this.loadCancelled = true;
          this.loadingCount = -1;
        },
        onDismiss: () => {
        }
      })
    }
  }

  @Builder
  EditSheet() {
    ProcessImagesSheet({
      uris: this.selectedUris(),
      onDismiss: () => {
        this.showEdit = false;
      }
    })
  }

  build() {
    Stack({
      alignContent: appSettings.num('alignment', 1) === 0 ? Alignment.BottomStart :
        (appSettings.num('alignment', 1) === 2 ? Alignment.BottomEnd : Alignment.Bottom)
    }) {
      Column() {
        LargeTopBar({
          title: this.galleryMode ? tr('gallery_picker') : tr('image_preview'),
          collapse: 0,
          emoji: this.uris.length === 0 ? 'show' : '',
          badge: this.uris.length > 0 ? `${this.loadingCount >= 0 ? '~' : ''}${this.uris.length}` : '',
          onBadgeClick: () => {
            showConfetti();
          }
        }) {
          this.Actions()
        }

        if (this.uris.length > 0) {
          this.Grid()
        } else {
          this.NotPicked()
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.showEdit, this.EditSheet(), {
        height: SheetSize.LARGE,
        dragBar: true,
        showClose: false,
        backgroundColor: this.colors.surfaceContainerLow
      })

      this.Fabs()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
    .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean, ratio: number) => {
      this.onShownChange(isVisible && ratio > 0);
    })
    .bindContentCover(this.pagerAt >= 0 || this.showSort || this.showExit || this.loadingCount >= 0,
      this.Overlays(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
  }
}
