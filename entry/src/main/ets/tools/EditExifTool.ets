import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { ExifTag, readExif, writeExifCopy, EXIF_KEYS } from '../common/Exif';
import { METADATA_TAGS } from '../common/MetadataTags';
import {
  copyImageToClipboard, fileNameOf, formatForExt, humanSize, loadImage, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { markChanged } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { ShareActions } from '../components/ShareActions';
import { SavingOverlay } from '../components/SavingOverlay';
import { ZoomView } from '../components/ZoomView';
import { EditExifSheet } from '../components/EditExifSheet';
import { image } from '@kit.ImageKit';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { toasts } from '../common/Toast';

@ComponentV2
export struct EditExifTool {
  @Param uris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local uri: string = '';
  @Local fileSize: number = 0;
  @Local tags: ExifTag[] = [];
  @Local removed: string[] = [];
  @Local showSheet: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local showZoom: boolean = false;
  @Local zoomPm: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local busy: boolean = false;
  private jobGen: number = 0;
  @Local changed: boolean = false;
  @Local statusBarHeight: number = 0;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    if (this.uris.length > 0) {
      this.setUri(this.uris[0]);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  async setUri(u: string): Promise<void> {
    this.uri = u;
    this.zoomPm = undefined;
    this.aspect = 1;
    markChanged(false);
    const f = fs.openSync(u, fs.OpenMode.READ_ONLY);
    this.fileSize = fs.statSync(f.fd).size;
    fs.closeSync(f);
    this.tags = await readExif(u);
    this.removed = [];
    this.changed = false;
  }

  async pick(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length > 0) {
      this.setUri(res[0]);
    }
  }

  async output(): Promise<ArrayBuffer> {
    return writeExifCopy(this.ctx(), this.uri, fileNameOf(this.uri), this.tags, this.removed, METADATA_TAGS);
  }

  async save(): Promise<void> {
    this.busy = true;
    const gen = ++this.jobGen;
    try {
      const data = await this.output();
      if (gen !== this.jobGen) {
        return;
      }
      this.busy = false;
      const u = await saveWithPicker(this.ctx(), this.outName(data), data, this.uri);
      if (u.length > 0) {
        this.changed = false;
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('something_went_wrong') });
    }
    if (gen === this.jobGen) {
      this.busy = false;
    }
  }

  // ImageSaveTarget(originalUri = uri): the name comes from the filename settings like every save
  outName(data: ArrayBuffer): string {
    let w = 0;
    let h = 0;
    try {
      const src = image.createImageSource(data);
      const info = src.getImageInfoSync();
      w = info.size.width;
      h = info.size.height;
      src.release();
    } catch (e) {
    }
    const ext = (fileNameOf(this.uri).split('.').pop() ?? 'jpg').toLowerCase();
    const t = SaveTarget.of(this.uri, w, h, ext === 'jpeg' ? 'jpg' : ext);
    t.data = new Uint8Array(data);
    return constructImageFilename(t);
  }

  // cacheCurrentImage: the image with the edited EXIF as a cache file
  async cached(): Promise<string[]> {
    const data = await this.output();
    return [writeCache(this.ctx(), fileNameOf(this.uri), data)];
  }

  mime(): string {
    return formatForExt(fileNameOf(this.uri).split('.').pop() ?? 'jpg').mime;
  }

  async share(): Promise<void> {
    const u = await this.cached();
    await shareUris(this.ctx(), u, this.mime());
  }

  async copy(): Promise<void> {
    const u = await this.cached();
    const img = await loadImage(u[0]);
    if (img.pixelMap) {
      await copyImageToClipboard(img.pixelMap);
    }
    toasts.showToast({ message: tr('copied') });
  }

  async openZoom(): Promise<void> {
    if (!this.zoomPm) {
      this.zoomPm = (await loadImage(this.uri)).pixelMap;
    }
    this.showZoom = true;
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.zoomPm, onClose: () => {
        this.showZoom = false;
      }
    })
  }

  updateTag(key: string, value: string): void {
    this.tags = this.tags.map((t: ExifTag) => {
      if (t.key === key) {
        const n = new ExifTag();
        n.key = key;
        n.value = value;
        return n;
      }
      return t;
    });
    this.changed = true;
    markChanged(true);
  }

  removeTag(key: string): void {
    this.tags = this.tags.filter((t: ExifTag) => t.key !== key);
    this.removed = this.removed.concat([key]);
    this.changed = true;
    markChanged(true);
  }

  clearExif(): void {
    this.removed = this.removed.concat(this.tags.map((t: ExifTag) => t.key));
    this.tags = [];
    this.changed = true;
    markChanged(true);
  }

  addTag(key: string): void {
    if (this.tags.find((t: ExifTag) => t.key === key)) {
      return;
    }
    const n = new ExifTag();
    n.key = key;
    n.value = '';
    this.tags = this.tags.concat([n]);
    this.removed = this.removed.filter((k: string) => k !== key);
    this.changed = true;
    markChanged(true);
  }

  build() {
    Stack() {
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
            // ZoomButton -> ZoomModalSheet
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Outlined.ZoomIn', color: this.colors.onSurface })
            }
            .width(48)
            .height(48)
            .backgroundColor(Color.Transparent)
            .accessibilityText(tr('zoom'))
            .onClick(() => this.openZoom())
          }
        }
        .width('100%')
        .height(64)
        .padding({ left: 4, right: 4 })
        .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

        Row() {
          // TopAppBarTitle: the screen title, "Size X" once an image is loaded
          Text(this.uri.length > 0 ? tr('size', humanSize(this.fileSize)) : tr('edit_exif_screen'))
            .fontSize(28)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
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
        Column({ space: 12 }) {
          if (this.uri.length === 0) {
            Column() {
              Stack() {
                AppIcon({ name: 'TwoTone.ExifEdit', color: this.colors.onSurfaceVariant, iconSize: 56 })
              }
              .width(100)
              .height(100)
              .borderRadius(36)
              .backgroundColor(this.colors.primaryContainer)

              Text(tr('pick_image'))
                .fontSize(16)
                .fontColor(this.colors.onSurface)
                .margin({ top: 16 })
            }
            .padding({ left: 20, right: 20, top: 20, bottom: 24 })
            .borderRadius(Sh.sRadius(Sh.corner(20)))
            .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
            .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
            .onClick(() => this.pick())
          } else {
            // Picture in a container (shapes.medium), sized by the image's aspect ratio
            Column() {
              Image(this.uri)
                .width('100%')
                .objectFit(ImageFit.Fill)
                .aspectRatio(this.aspect)
                .borderRadius(12)
                .onComplete((e) => {
                  if (e && e.width > 0 && e.height > 0) {
                    this.aspect = e.width / e.height;
                  }
                })
            }
            .padding(4)
            .borderRadius(16)
            .backgroundColor(this.colors.surfaceContainerLow)
            .constraintSize({ maxHeight: 360 })
            .aspectRatio(this.aspect)
            Row() {
              IconBox({ name: 'Rounded.Exif' })
              Column() {
                Text(tr('edit_exif')).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface)
                Text(tr('edit_exif_tag')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 16 })

              AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
            }
            .width('100%')
            .padding(16)
            .borderRadius(Sh.sRadius(Sh.corner(28)))
            .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
            .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
            .onClick(() => {
              this.showSheet = true;
            })
          }
        }
        .padding(16)
      }
      .layoutWeight(1)
      .align(Alignment.Top)

      Row({ space: 12 }) {
        if (this.uri.length === 0) {
          Blank()
          Row() {
            AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
            Text(tr('pick_image_alt'))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onPrimaryContainer)
              .margin({ left: 16 })
          }
          .padding({ left: 20, right: 24 })
          .height(64)
          .borderRadius(18)
          .backgroundColor(this.colors.primaryContainer)
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              this.showPickDialog = true;
            }),
            TapGesture().onAction(() => {
              this.pick();
            })))

          Blank()
        } else {
          // ShareButton: Share / Copy / Edit
          ShareActions({
            canShare: this.uri.length > 0,
            onShare: () => {
              this.share();
            },
            onCopy: () => {
              this.copy();
            },
            prepareEdit: () => this.cached()
          })

          Blank()
          Row() {
            AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
          }
          .width(42)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(21)
          .backgroundColor(this.colors.tertiaryContainer)
          .accessibilityText(tr('pick_image_alt'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              this.showPickDialog = true;
            }),
            TapGesture().onAction(() => {
              this.pick();
            })))

          // long press = one-time save location: the HarmonyOS save dialog asks for the folder on every save
          Row() {
            AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
          }
          .width(72)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .backgroundColor(this.colors.primaryContainer)
          .accessibilityText(tr('save'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => openOneTimeSave(() => this.save())),
            TapGesture().onAction(() => this.save())))
        }
      }
      .width('100%')
      .height(80 + (AppStorage.get<number>('navBarHeight') ?? 0))
      .padding({ left: 16, right: 16, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
      .backgroundColor(this.uri.length > 0 ? this.colors.surfaceContainer : Color.Transparent)
      .bindContentCover($$this.showPickDialog, this.PickDialog(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)

      if (this.showSheet) {
        EditExifSheet({
          tags: this.tags,
          onUpdate: (key: string, value: string) => this.updateTag(key, value),
          onRemove: (key: string) => this.removeTag(key),
          onAdd: (key: string) => this.addTag(key),
          onClear: () => this.clearExif(),
          onDismiss: () => {
            this.showSheet = false;
          }
        })
      }
      if (this.busy) {
        SavingOverlay({
          onCancel: () => {
            this.jobGen++;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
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
}
