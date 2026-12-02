import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { findScreen, PDF_OPTIONS, ScreenInfo } from '../common/Screens';
import { copyToCache, imagesToPdf, openPdf, PdfPages, renderPage } from '../common/PdfCore';
import { encode, fileNameOf, saveManyWithPicker, saveWithPicker } from '../common/ImageCore';
import { picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { showSavedToFolderToast, toasts } from '../common/Toast';
import { ModalSheet } from '../components/ModalSheet';
import { containerBorder } from '../common/Container';
import { pickPdfFiles } from './pdf/PdfBasicTools';

@ComponentV2
export struct PdfTools {
  @Param screenId: number = 16;
  colors: ColorScheme = appSettings.colors;
  @Local statusBarHeight: number = 0;
  @Local pages: image.PixelMap[] = [];
  @Local pdfName: string = '';
  @Local imageUris: string[] = [];
  @Local busy: boolean = false;
  @Local hubUri: string = '';
  @Local showHubSheet: boolean = false;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  screen(): ScreenInfo {
    return findScreen(this.screenId)!;
  }

  isImageInput(): boolean {
    return this.screenId === 65;
  }

  async pickPdf(): Promise<void> {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    opts.fileSuffixFilters = ['PDF|.pdf'];
    const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
    if (res.length === 0) {
      return;
    }
    this.busy = true;
    this.pdfName = fileNameOf(res[0]);
    const path = copyToCache(this.ctx(), res[0], 'in.pdf');
    const p: PdfPages | undefined = openPdf(path);
    const list: image.PixelMap[] = [];
    if (p) {
      for (let i = 0; i < p.count; i++) {
        list.push(renderPage(p, i));
      }
      p.doc.releaseDocument();
    }
    this.pages = list;
    this.busy = false;
  }

  async pickImages(): Promise<void> {
    const opts = new photoAccessHelper.PhotoSelectOptions();
    opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    opts.maxSelectNumber = 100;
    const res = await new photoAccessHelper.PhotoViewPicker().select(opts);
    if (res.photoUris.length > 0) {
      this.imageUris = this.imageUris.concat(res.photoUris);
    }
  }

  // RootPdfToolsContent: Pick file -> a sheet with every PDF tool for that file
  async pickForHub(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.hubUri = r[0];
      this.showHubSheet = true;
    }
  }

  // RootPdfToolsComponent.navigate: the picked file goes to every tool but Images to PDF / Palette PDF
  openFromHub(s: ScreenInfo): void {
    this.showHubSheet = false;
    if (s.id === 65 || s.id === 79) {
      AppNav.openTool(s);
    } else {
      AppNav.openPdfOption(s, [this.hubUri]);
    }
  }

  @Builder
  HubSheetContent() {
    Column({ space: 12 }) {
      ForEach(PDF_OPTIONS, (s: ScreenInfo) => {
        this.HubItem(s, () => this.openFromHub(s))
      }, (s: ScreenInfo) => `${s.id}`)
    }
    .padding(12)
  }

  @Builder
  HubSheet() {
    Column() {
      if (this.showHubSheet) {
        ModalSheet({
          headerTitle: tr('pick_file'),
          headerIcon: 'Rounded.FileOpen',
          confirmText: tr('close'),
          onConfirm: () => {
            this.showHubSheet = false;
          },
          onDismiss: () => {
            this.showHubSheet = false;
          },
          content: () => {
            this.HubSheetContent()
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  HubItem(s: ScreenInfo, action: () => void) {
    Row() {
      IconBox({ name: s.icon })
      Column() {
        Text(s.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(s.subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(action)
  }

  pick(): void {
    if (this.screenId === 16) {
      this.pickForHub();
      return;
    }
    if (this.isImageInput()) {
      this.pickImages();
    } else {
      this.pickPdf();
    }
  }

  async save(): Promise<void> {
    this.busy = true;
    try {
      if (this.screenId === 65) {
        const data = await imagesToPdf(this.ctx(), this.imageUris);
        const u = await saveWithPicker(this.ctx(), `PDF_${Date.now()}.pdf`, data);
        if (u.length > 0) {
          showSavedToFolderToast();
        }
      } else if (this.screenId === 66) {
        const base = this.pdfName.replace(/\.pdf$/i, '');
        const names = this.pages.map((_: image.PixelMap, i: number) => `${base}_${i + 1}.png`);
        const n = await saveManyWithPicker(this.ctx(), names, (i: number) => encode(this.pages[i], 'image/png', 100));
        if (n > 0) {
          showSavedToFolderToast();
        }
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', `${e}`) });
    }
    this.busy = false;
  }

  hasInput(): boolean {
    return this.isImageInput() ? this.imageUris.length > 0 : this.pages.length > 0;
  }

  @Builder
  TopBar() {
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
        TopAppBarEmoji()
      }
      .width('100%')
      .height(64)
      .padding({ left: 4, right: 4 })

      Row() {
        Text(this.screen().title)
          .fontSize(28)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        if (this.screenId === 16) {
          Text(`${PDF_OPTIONS.length}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onTertiary)
            .backgroundColor(this.colors.tertiary)
            .borderRadius(8)
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .margin({ left: 2, bottom: 12 })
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
  }

  @Builder
  Hub() {
    List({ space: 12 }) {
      ForEach(PDF_OPTIONS, (s: ScreenInfo) => {
        ListItem() {
          this.HubItem(s, () => AppNav.openPdfOption(s))
        }
      }, (s: ScreenInfo) => `${s.id}`)
    }
    .layoutWeight(1)
    .padding({ left: 16, right: 16 })
    .contentStartOffset(16)
    .contentEndOffset(16)
    .scrollBar(BarState.Off)
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.TopBar()
        if (this.screenId === 16) {
          this.Hub()
          // BottomButtonsBlock(isNoData, showNullDataButtonAsContainer) in the Scaffold's bottom bar
          Row() {
            Row() {
              AppIcon({ name: 'Rounded.FileOpen', color: this.colors.onPrimaryContainer })
              Text(tr('pick_file'))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onPrimaryContainer)
                .margin({ left: 16 })
            }
            .padding({ left: 16, right: 20 })
            .height(56)
            .borderRadius(16)
            .backgroundColor(this.colors.primaryContainer)
            .onClick(() => this.pick())
          }
          .width('100%')
          .height(80 + (AppStorage.get<number>('navBarHeight') ?? 0))
          .justifyContent(FlexAlign.Center)
          .padding({ bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
          .backgroundColor(this.colors.surfaceContainer)
        } else if (!this.hasInput()) {
          Column() {
            Stack() {
              if (this.busy) {
                LoadingProgress().width(56).height(56).color(this.colors.primary)
              } else {
                AppIcon({ name: this.screen().twoToneIcon, color: this.colors.onSurfaceVariant, iconSize: 56 })
              }
            }
            .width(100)
            .height(100)
            .borderRadius(36)
            .backgroundColor(this.colors.primaryContainer)

            Text(this.isImageInput() ? tr('pick_image') : tr('pick_file_to_start'))
              .fontSize(16)
              .fontColor(this.colors.onSurface)
              .margin({ top: 16 })
          }
          .padding({ left: 20, right: 20, top: 20, bottom: 24 })
          .borderRadius(Sh.sRadius(Sh.corner(20)))
          .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
          .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
          .margin({ top: 20 })
          .onClick(() => this.pick())
        } else {
          Grid() {
            if (this.isImageInput()) {
              ForEach(this.imageUris, (u: string, i: number) => {
                GridItem() {
                  Image(u).width('100%').aspectRatio(0.75).objectFit(ImageFit.Cover).borderRadius(12)
                }
              }, (u: string, i: number) => `${i}_${u}`)
            } else {
              ForEach(this.pages, (p: image.PixelMap, i: number) => {
                GridItem() {
                  Image(p).width('100%').aspectRatio(0.75).objectFit(ImageFit.Contain).borderRadius(12)
                    .backgroundColor(this.colors.surfaceContainerLow)
                }
              }, (p: image.PixelMap, i: number) => `${i}`)
            }
          }
          .columnsTemplate('1fr 1fr 1fr')
          .columnsGap(8)
          .rowsGap(8)
          .padding(16)
          .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')

      Row({ space: 12 }) {
        if (this.screenId === 16) {
          // the hub's button lives in its bottom bar
        } else if (!this.hasInput()) {
          Button({ type: ButtonType.Normal }) {
            Row() {
              AppIcon({
                name: this.isImageInput() ? 'Rounded.AddPhotoAlt' : 'Rounded.FileOpen',
                color: this.colors.onPrimaryContainer
              })
              Text(this.isImageInput() ? tr('pick_image_alt') : tr('pick_file'))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onPrimaryContainer)
                .margin({ left: 16 })
            }
            .padding({ left: 20, right: 24 })
          }
          .height(64)
          .borderRadius(18)
          .backgroundColor(this.colors.primaryContainer)
          .onClick(() => this.pick())
        } else {
          Blank()
          Button({ type: ButtonType.Normal }) {
            AppIcon({
              name: this.isImageInput() ? 'Rounded.AddPhotoAlt' : 'Rounded.FileOpen',
              color: this.colors.onTertiaryContainer
            })
          }
          .width(56)
          .height(56)
          .borderRadius(16)
          .backgroundColor(this.colors.tertiaryContainer)
          .onClick(() => this.pick())

          Button({ type: ButtonType.Normal }) {
            if (this.busy) {
              LoadingProgress().width(28).height(28).color(this.colors.onPrimaryContainer)
            } else {
              AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
            }
          }
          .width(72)
          .height(56)
          .borderRadius(16)
          .backgroundColor(this.colors.primaryContainer)
          .onClick(() => this.save())
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ left: 16, right: 16, bottom: 24 + (AppStorage.get<number>('navBarHeight') ?? 0) })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
    .bindContentCover($$this.showHubSheet, this.HubSheet(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
