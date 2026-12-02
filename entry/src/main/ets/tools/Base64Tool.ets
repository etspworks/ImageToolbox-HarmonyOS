import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { fabShadow } from '../common/Container';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { EnhancedSlider } from '../components/EnhancedSlider';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encode, encodeFormat, FORMATS, ImageFormatInfo, loadImage, saveWithPicker, shareUris,
  writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { ShareActions } from '../components/ShareActions';
import { ZoomView } from '../components/ZoomView';
import { SavingOverlay } from '../components/SavingOverlay';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { showCopiedToast, showFailureToast, showSavedToast, showToast } from '../common/Toast';

const BASE64_PATTERN = /^(?=(.{4})*$)[A-Za-z0-9+/]*={0,2}$/;

// KotlinUtils.trimToBase64 / isBase64
export function trimToBase64(raw: string): string {
  const s = raw.replace(/\s/g, '');
  const i = s.indexOf(',');
  return i >= 0 ? s.substring(i + 1) : s;
}

export function isBase64(s: string): boolean {
  return s.length > 0 && BASE64_PATTERN.test(s);
}

function two(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// source timestamp(): yyyy-MM-dd_HH-mm-ss
export function timestamp(): string {
  const d = new Date();
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}_${two(d.getHours())}-${two(d.getMinutes())}-${two(d.getSeconds())}`;
}

@ComponentV2
export struct Base64Tool {
  colors: ColorScheme = appSettings.colors;
  @Local uri: string = '';
  @Local base64: string = '';
  @Local pixelMap: image.PixelMap | undefined = undefined;
  @Local broken: boolean = false;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local busy: boolean = false;
  @Local showZoom: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local statusBarHeight: number = 0;
  private gen: number = 0;

  @Param initialUri: string = '';

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    if (this.initialUri.length > 0) {
      this.setUri(this.initialUri);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  toast(res: string): void {
    if (res === tr('saved_to_custom')) {
      showSavedToast(res);
    } else if (res === tr('copied')) {
      showCopiedToast(res);
    } else {
      // not valid base64 messages carry the Base64 icon
      showToast(res, 'Rounded.Base64');
    }
  }

  async pick(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length > 0) {
      this.setUri(res[0]);
    }
  }

  // image -> Base64 of the image encoded with the chosen format/quality (shareProvider.cacheImage + encode)
  async setUri(u: string): Promise<void> {
    this.uri = u;
    const id = ++this.gen;
    try {
      const li = await loadImage(u);
      if (id !== this.gen) {
        return;
      }
      this.pixelMap = li.pixelMap;
      this.broken = false;
      await this.updateBase64();
    } catch (e) {
      this.broken = true;
    }
  }

  async updateBase64(): Promise<void> {
    if (!this.pixelMap) {
      return;
    }
    const data = await encodeFormat(this.pixelMap, this.format, this.format.canChangeQuality ? this.quality : 100);
    this.base64 = new util.Base64Helper().encodeToStringSync(new Uint8Array(data));
  }

  // Base64 -> image (AndroidBase64Converter.decode: decoded bytes re-saved as PNG in cache)
  async setBase64(text: string): Promise<void> {
    this.base64 = text;
    const id = ++this.gen;
    try {
      const bytes = new util.Base64Helper().decodeSync(text);
      const src = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
      const pm = await src.createPixelMap();
      await src.release();
      if (id !== this.gen) {
        return;
      }
      const png = await encode(pm, 'image/png', 100);
      this.uri = writeCache(this.ctx(), `Base64_decoded_${Date.now()}.png`, png);
      this.pixelMap = pm;
      this.broken = false;
    } catch (e) {
      this.pixelMap = undefined;
      this.broken = true;
      this.uri = '';
    }
  }

  paste(): void {
    pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData) => {
      const text = trimToBase64(data.getPrimaryText() ?? '');
      if (isBase64(text)) {
        this.setBase64(text);
      } else {
        this.toast(tr('not_a_valid_base_64'));
      }
    }).catch(() => {
      this.toast(tr('not_a_valid_base_64'));
    });
  }

  async importTxt(): Promise<void> {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    opts.fileSuffixFilters = ['Text|.txt'];
    const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
    if (res.length === 0) {
      return;
    }
    const f = fs.openSync(res[0], fs.OpenMode.READ_ONLY);
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    const text = trimToBase64(util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf)));
    if (isBase64(text)) {
      this.setBase64(text);
    } else {
      this.toast(tr('not_a_valid_base_64'));
    }
  }

  copyBase64(): void {
    if (!isBase64(this.base64)) {
      this.toast(tr('copy_not_a_valid_base_64'));
      return;
    }
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.base64))
      .then(() => this.toast(tr('copied')));
  }

  textBytes(): ArrayBuffer {
    const u8 = new util.TextEncoder().encodeInto(this.base64);
    return u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength);
  }

  async shareBase64(): Promise<void> {
    if (this.base64.length === 0) {
      return;
    }
    const u = writeCache(this.ctx(), `Base64_${timestamp()}.txt`, this.textBytes());
    await shareUris(this.ctx(), [u], 'text/plain');
  }

  async saveBase64(): Promise<void> {
    if (this.base64.length === 0) {
      return;
    }
    const u = await saveWithPicker(this.ctx(), `Base64_${timestamp()}.txt`, this.textBytes());
    if (u.length > 0) {
      this.toast(tr('saved_to_custom'));
    }
  }

  async imageData(): Promise<ArrayBuffer | undefined> {
    if (!this.pixelMap) {
      return undefined;
    }
    return encodeFormat(this.pixelMap, this.format, this.format.canChangeQuality ? this.quality : 100);
  }

  imageName(): string {
    return `image_${timestamp()}.${this.format.ext}`;
  }

  async saveImage(): Promise<void> {
    const data = await this.imageData();
    if (!data) {
      return;
    }
    try {
      // ImageSaveTarget(originalUri = uri): the picked image (a decoded base64 picture only lives in the cache)
      const picked = this.uri.startsWith('file://media/') || this.uri.startsWith('file://docs/');
      const u = await saveWithPicker(this.ctx(), this.imageName(), data, picked ? this.uri : undefined);
      if (u.length > 0) {
        this.toast(tr('saved_to_custom'));
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
  }

  async cacheImage(): Promise<string[]> {
    const data = await this.imageData();
    return data ? [writeCache(this.ctx(), this.imageName(), data)] : [];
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

  // HarmonyOS only lets apps read the clipboard from the PasteButton security component (or with the
  // restricted READ_PASTEBOARD permission), so the "Paste Base64" tile is a PasteButton: its label is the
  // system "Paste" text
  @Builder
  PasteTile(big: () => boolean) {
    Row() {
      this.PasteBtn(big)
    }
    .layoutWeight(1)
  }

  @Builder
  PasteBtn(big: () => boolean) {
    PasteButton({
      icon: PasteIconStyle.LINES,
      text: big() ? PasteDescription.PASTE : undefined,
      buttonType: big() ? ButtonType.Normal : ButtonType.Capsule
    })
      .width('100%')
      .height(big() ? 64 : 44)
      .borderRadius(big() ? 20 : 22)
      .fontSize(13)
      .iconColor(this.colors.onSecondaryContainer)
      .fontColor(this.colors.onSecondaryContainer)
      .backgroundColor(this.colors.secondaryContainer)
      .onClick((_e: ClickEvent, result: PasteButtonOnClickResult) => {
        if (result === PasteButtonOnClickResult.SUCCESS) {
          this.paste();
        }
      })
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.pixelMap, onClose: () => {
        this.showZoom = false;
      }
    })
  }

  // Base64ToolsTiles: big tiles without an image, round icon buttons with one
  @Builder
  Tile(icon: string, title: string, big: () => boolean, start: boolean, action: () => void) {
    if (big()) {
      Row() {
        AppIcon({ name: icon, color: this.colors.onSecondaryContainer })
        Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.colors.onSecondaryContainer)
          .margin({ left: 8 })
      }
      .layoutWeight(1)
      .height(64)
      .justifyContent(FlexAlign.Center)
      .borderRadius(start ? { topLeft: 20, bottomLeft: 20, topRight: 6, bottomRight: 6 } :
        { topLeft: 6, bottomLeft: 6, topRight: 20, bottomRight: 20 })
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.5))
      .onClick(action)
    } else {
      Button({ type: ButtonType.Capsule }) {
        AppIcon({ name: icon, color: this.colors.onSecondaryContainer })
      }
      .layoutWeight(1)
      .height(44)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.5))
      .accessibilityText(title)
      .onClick(action)
    }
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
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Outlined.ZoomIn', color: this.colors.onSurface })
              }
              .width(44)
              .height(44)
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.showZoom = true;
              })
            }
          }
          .width('100%')
          .height(64)
          .padding({ left: 4, right: 4 })
          .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

          Text(tr('base_64_tools'))
            .fontSize(28)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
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
            if (this.base64.length === 0) {
              // ImageNotPickedWidget
              Column() {
                Stack() {
                  AppIcon({ name: 'TwoTone.Base64', color: this.colors.onSurfaceVariant, iconSize: 56 })
                }
                .width(100)
                .height(100)
                .borderRadius(36)
                .backgroundColor(this.colors.primaryContainer)

                Text(tr('pick_image_or_base64'))
                  .fontSize(16)
                  .fontColor(this.colors.onSurface)
                  .textAlign(TextAlign.Center)
                  .margin({ top: 16 })
              }
              .padding({ left: 20, right: 20, top: 20, bottom: 24 })
              .borderRadius(Sh.sRadius(Sh.corner(20)))
              .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
              .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
              .onClick(() => this.pick())
            } else {
              Stack() {
                if (this.pixelMap && !this.broken) {
                  Image(this.pixelMap).width('100%').objectFit(ImageFit.Contain).borderRadius(12)
                } else {
                  Stack() {
                    AppIcon({ name: 'Rounded.BrokenImageAlt', color: this.colors.onErrorContainer, iconSize: 96 })
                  }
                  .width('100%')
                  .aspectRatio(1)
                  .backgroundColor(this.colors.errorContainer)
                  .borderRadius(12)
                }
              }
              .width('100%')
              .constraintSize({ maxHeight: 360 })
              .padding(4)
              .borderRadius(16)
              .backgroundColor(this.colors.surfaceContainerLow)
            }

            if (this.uri.length === 0) {
              Row({ space: 4 }) {
                this.PasteTile(() => true)
                this.Tile('Outlined.FileOpen', tr('import_base_64'), () => true, false,
                  () => {
                    this.importTxt();
                  })
              }
              .width('100%')
            } else {
              Column({ space: 8 }) {
                Text(tr('base_64_actions')).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface)
                Row({ space: 4 }) {
                  this.PasteTile(() => false)
                  this.Tile('Outlined.FileOpen', tr('import_base_64'), () => false, false,
                    () => {
                      this.importTxt();
                    })
                  this.Tile('Outlined.CopyAll', tr('copy_base_64'), () => false, false,
                    () => this.copyBase64())
                  this.Tile('Outlined.Share', tr('share_base_64'), () => false, false,
                    () => {
                      this.shareBase64();
                    })
                  this.Tile('Outlined.Save', tr('save_base_64'), () => false, false,
                    () => {
                      this.saveBase64();
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 12, bottom: 12 })
              .borderRadius(Sh.sRadius(Sh.corner(28)))
              .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
              .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow))
            }

            if (this.uri.length > 0) {
              if (this.format.canChangeQuality) {
                Column() {
                  Row() {
                    Text(tr('quality')).fontSize(16).fontWeight(FontWeight.Medium)
                      .fontColor(this.colors.onSurface).layoutWeight(1)
                    Text(`${Math.round(this.quality)}`).fontColor(this.colors.onSurface)
                  }
                  .width('100%')

                  EnhancedSlider({
                    value: this.quality,
                    min: 1,
                    max: 100,
                    containerColor: this.colors.surfaceContainerLow,
                    onValue: (v: number) => {
                      this.quality = Math.round(v);
                    },
                    onFinished: () => this.updateBase64()
                  })
                  .margin({ top: 8 })
                }
                .width('100%')
                .padding(16)
                .borderRadius(Sh.sRadius(Sh.corner(24)))
                .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
                .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
              }
              FormatSelector({
                formats: FORMATS,
                selected: this.format,
                onSelect: (f: ImageFormatInfo) => {
                  this.format = f;
                  this.updateBase64();
                }
              })
            } else {
              Row() {
                AppIcon({ name: 'Outlined.Info', color: this.colors.onSurfaceVariant })
                Text(tr('base_64_tips')).fontSize(14).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface).opacity(0.5).textAlign(TextAlign.Center).layoutWeight(1)
                  .margin({ left: 12 })
              }
              .width('100%')
              .padding(16)
              .borderRadius(20)
              .backgroundColor(this.colors.surfaceContainerLowest)
            }
          }
          .padding({ left: 16, right: 16, top: 16, bottom: 120 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)

        // BottomButtonsBlock: with data = [actions] .. [pick] [save]; without = one extended Pick Image button
        if (this.base64.length > 0) {
          Row() {
            ShareActions({
              canShare: this.pixelMap !== undefined,
              onShare: () => {
                this.cacheImage().then((u: string[]) => shareUris(this.ctx(), u, this.format.mime));
              },
              onCopy: () => {
                if (this.pixelMap) {
                  copyImageToClipboard(this.pixelMap).then(() => this.toast(tr('copied')));
                }
              },
              prepareEdit: () => this.cacheImage()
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
            .margin({ right: 12 })
            .accessibilityText(tr('pick_image_alt'))
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ duration: 400 }).onAction(() => {
                this.showPickDialog = true;
              }),
              TapGesture().onAction(() => {
                this.pick();
              })))

            Row() {
              AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
            }
            .width(72)
            .height(56)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .backgroundColor(this.colors.primaryContainer)
            .opacity(this.pixelMap ? 1 : 0.4)
            .accessibilityText(tr('save'))
            .gesture(GestureGroup(GestureMode.Exclusive,
              // long press = OneTimeSaveLocationSelectionDialog
              LongPressGesture({ duration: 400 }).onAction(() => {
                if (this.pixelMap) {
                  openOneTimeSave(() => this.saveImage(), false);
                }
              }),
              TapGesture().onAction(() => {
                this.saveImage();
              })))
          }
          .width('100%')
          .height(80 + (AppStorage.get<number>('navBarHeight') ?? 0))
          .padding({ left: 16, right: 16, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
          .backgroundColor(this.colors.surfaceContainer)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.base64.length === 0) {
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
        .shadow(fabShadow())
        .margin({ bottom: 24 + (AppStorage.get<number>('navBarHeight') ?? 0) })
        .gesture(GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ duration: 400 }).onAction(() => {
            this.showPickDialog = true;
          }),
          TapGesture().onAction(() => {
            this.pick();
          })))
      }

      if (this.busy) {
        SavingOverlay({
          onCancel: () => {
            this.busy = false;
          }
        })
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
