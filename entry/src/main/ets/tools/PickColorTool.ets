import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { fabShadow } from '../common/Container';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AlertOverlay } from '../components/AlertOverlay';
import { AppNav } from '../common/Nav';
import { loadImage } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { argb, colorHex, cssColor } from '../common/ColorUtil';
import { colorName, initColorNames } from '../common/ColorNames';
import { CopyColorDialog } from '../components/CopyColorDialog';
import { TransparencyChecker } from '../components/Checker';
import { ColorSelection, COLOR_SELECTION_BOX } from '../components/ColorSelection';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { common } from '@kit.AbilityKit';

const K_MAGNIFIER = 'MAGNIFIER_ENABLED';
// Modifier.magnifier(size = 100.dp, zoom = 2f / scale, centre 100.dp above the finger)
const MAG_SIZE = 100;
const MAG_ZOOM = 2;

// Port of PickColorFromImageContent (ImageColorDetector with magnifier + pan mode, copy-as dialog)
@ComponentV2
export struct PickColorTool {
  @Param initialUri: string = '';
  colors: ColorScheme = appSettings.colors;
  @Local pixelMap: image.PixelMap | undefined = undefined;
  @Local imgW: number = 0;
  @Local imgH: number = 0;
  @Local color: number = 0x00000000;
  @Local boxW: number = 1;
  @Local boxH: number = 1;
  @Local touchX: number = -1;
  @Local touchY: number = -1;
  @Local touching: boolean = false;
  @Local u: number = 0;
  @Local v: number = 0;
  @Local panMode: boolean = false;
  @Local zoom: number = 1;
  @Local offX: number = 0;
  @Local offY: number = 0;
  @Local magnifier: boolean = false;
  @Local showCopy: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local statusBarHeight: number = 0;
  private baseZoom: number = 1;
  private baseX: number = 0;
  private baseY: number = 0;
  private bgra: boolean = false;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.magnifier = appSettings.getBool(K_MAGNIFIER, false);
    initColorNames(AppStorage.get<common.UIAbilityContext>('abilityContext')!);
    if (this.initialUri.length > 0) {
      this.setUri(this.initialUri);
    }
  }

  async pick(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length > 0) {
      this.setUri(res[0]);
    }
  }

  async setUri(u: string): Promise<void> {
    const li = await loadImage(u);
    this.pixelMap = li.pixelMap;
    autoContentColors(li.pixelMap);
    this.imgW = li.width;
    this.imgH = li.height;
    this.bgra = li.pixelMap?.getImageInfoSync().pixelFormat === image.PixelMapFormat.BGRA_8888;
    this.zoom = 1;
    this.offX = 0;
    this.offY = 0;
    this.touching = false;
    this.touchX = -1;
    // nothing picked yet: transparent, like the source (#00000000)
    this.color = 0;
  }

  // fitted (objectFit Contain) image rectangle inside the box, before zoom/pan
  fit(): number[] {
    const k = Math.min(this.boxW / Math.max(1, this.imgW), this.boxH / Math.max(1, this.imgH));
    const dw = this.imgW * k;
    const dh = this.imgH * k;
    return [(this.boxW - dw) / 2, (this.boxH - dh) / 2, k];
  }

  pickAt(px: number, py: number): void {
    const pm = this.pixelMap;
    if (!pm || this.imgW === 0) {
      return;
    }
    const x = Math.max(0, Math.min(this.imgW - 1, Math.floor(px)));
    const y = Math.max(0, Math.min(this.imgH - 1, Math.floor(py)));
    this.u = x;
    this.v = y;
    const buf = new ArrayBuffer(4);
    try {
      pm.readPixelsSync({ pixels: buf, offset: 0, stride: 4, region: { size: { width: 1, height: 1 }, x: x, y: y } });
      const p = new Uint8Array(buf);
      // readPixels(area) always returns BGRA_8888, whatever the pixel map format
      this.color = argb(p[3], p[2], p[1], p[0]);
    } catch (e) {
    }
  }

  onPickTouch(x: number, y: number): void {
    const f = this.fit();
    const cx = this.boxW / 2;
    const cy = this.boxH / 2;
    // undo zoom (about the centre) and pan
    const bx = (x - this.offX - cx) / this.zoom + cx;
    const by = (y - this.offY - cy) / this.zoom + cy;
    this.touchX = x;
    this.touchY = y;
    this.pickAt((bx - f[0]) / f[2], (by - f[1]) / f[2]);
  }

  copyText(t: string): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, t))
      .then(() => toasts.showToast({ message: tr('color_copied') }));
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
    .padding(24)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  CopyDialog() {
    CopyColorDialog({
      color: this.color,
      onClose: () => {
        this.showCopy = false;
      }
    })
  }

  @Builder
  MagnifierBtn() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: 'Outlined.ZoomIn', color: this.magnifier ? this.colors.onSecondary : this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .backgroundColor(this.magnifier ? this.colors.secondary : this.colors.surfaceContainer)
    .accessibilityText(tr('magnifier'))
    .onClick(() => {
      this.magnifier = !this.magnifier;
      appSettings.put(K_MAGNIFIER, this.magnifier);
    })
  }

  @Builder
  PickFab(extended: boolean) {
    Row() {
      AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
      if (extended) {
        Text(tr('pick_image_alt')).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onPrimaryContainer).margin({ left: 16 })
      }
    }
    .height(extended ? 64 : 56)
    .padding({ left: extended ? 20 : 16, right: extended ? 24 : 16 })
    .borderRadius(18)
    .backgroundColor(this.colors.primaryContainer)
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
        if (!this.pixelMap) {
          // large top bar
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

            Text(tr('pick_color')).fontSize(28).fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface).padding({ left: 16, right: 16 }).margin({ top: 20 })
              .alignSelf(ItemAlign.Start)
          }
          .width('100%')
          .height(152 + this.statusBarHeight)
          .padding({ top: this.statusBarHeight })
          .backgroundColor(this.colors.surfaceContainer)

          Column() {
            Stack() {
              AppIcon({ name: 'TwoTone.Eyedropper', color: this.colors.onSurfaceVariant, iconSize: 56 })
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
          .margin({ top: 20 })
          .onClick(() => this.pick())
        } else {
          // top bar: back + magnifier, then "Color #HEX ... [swatch]"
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
              this.MagnifierBtn()
            }
            .width('100%')
            .padding({ left: 4, right: 8, top: 8 })

            Row() {
              Text(tr('color')).fontSize(24).fontColor(this.colors.onSurface)
              Text(colorHex(this.color))
                .fontSize(24)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.colors.onSecondaryContainer)
                .backgroundColor(this.colors.secondaryContainer)
                .borderRadius(6)
                .padding({ left: 6, right: 6 })
                .margin({ left: 8, right: 8 })
                .onClick(() => {
                  this.showCopy = true;
                })
              Blank()
              Column()
                .width(72)
                .height(40)
                .borderRadius(12)
                .backgroundColor(cssColor(this.color))
                .border({ width: 1, color: this.colors.outlineVariant })
                .onClick(() => {
                  this.showCopy = true;
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 16 })
          }
          .width('100%')
          .padding({ top: this.statusBarHeight })
          .backgroundColor(this.colors.surfaceContainer)

          // ImageColorDetector
          Column() {
          Stack() {
            TransparencyChecker()
            Image(this.pixelMap)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .scale({ x: this.zoom, y: this.zoom })
              .translate({ x: this.offX, y: this.offY })

            if (this.touchX >= 0 && !this.panMode) {
              // selector (stays at the last picked point)
              Column() {
                ColorSelection({ selected: this.color })
              }
              .scale({ x: 1, y: 1 })
              .position({ x: this.touchX - COLOR_SELECTION_BOX / 2, y: this.touchY - COLOR_SELECTION_BOX / 2 })
              if (this.magnifier && this.touching && this.zoom <= 3) {
                Stack() {
                  Image(this.pixelMap)
                    .width(this.imgW * this.fit()[2] * MAG_ZOOM)
                    .height(this.imgH * this.fit()[2] * MAG_ZOOM)
                    .objectFit(ImageFit.Fill)
                    .interpolation(ImageInterpolation.None)
                    .position({
                      x: MAG_SIZE / 2 - (this.u + 0.5) * this.fit()[2] * MAG_ZOOM,
                      y: MAG_SIZE / 2 - (this.v + 0.5) * this.fit()[2] * MAG_ZOOM
                    })
                  Column().width(10).height(10).borderRadius(5).border({ width: 2, color: Color.White })
                    .position({ x: MAG_SIZE / 2 - 5, y: MAG_SIZE / 2 - 5 })
                }
                .width(MAG_SIZE)
                .height(MAG_SIZE)
                .borderRadius(MAG_SIZE / 2)
                .clip(true)
                .border({ width: 3, color: cssColor(this.color) })
                .backgroundColor(this.colors.surfaceContainerLowest)
                .position({ x: this.touchX - MAG_SIZE / 2, y: this.touchY - 100 - MAG_SIZE / 2 })
              }
            }
          }
          .width('100%')
          .height('100%')
          .borderRadius(12)
          .clip(true)
          .onAreaChange((_o: Area, n: Area) => {
            this.boxW = Number(n.width);
            this.boxH = Number(n.height);
          })
          .onTouch((e: TouchEvent) => {
            if (this.panMode || e.touches.length !== 1) {
              return;
            }
            if (e.type === TouchType.Down || e.type === TouchType.Move) {
              this.touching = true;
              this.onPickTouch(e.touches[0].x, e.touches[0].y);
            } else if (e.type === TouchType.Up) {
              this.touching = false;
            }
            // Cancel arrives when the pan gesture takes over; it keeps picking below
          })
          .gesture(GestureGroup(GestureMode.Parallel,
            PinchGesture()
              .onActionStart(() => {
                this.baseZoom = this.zoom;
              })
              .onActionUpdate((e: GestureEvent) => {
                if (this.panMode) {
                  this.zoom = Math.max(1, Math.min(20, this.baseZoom * e.scale));
                }
              }),
            PanGesture()
              .onActionStart(() => {
                this.baseX = this.offX;
                this.baseY = this.offY;
              })
              .onActionUpdate((e: GestureEvent) => {
                if (this.panMode) {
                  this.offX = this.baseX + e.offsetX;
                  this.offY = this.baseY + e.offsetY;
                } else if (e.fingerList.length > 0) {
                  this.touching = true;
                  this.onPickTouch(e.fingerList[0].localX, e.fingerList[0].localY);
                }
              })
              .onActionEnd(() => {
                this.touching = false;
              })
              .onActionCancel(() => {
                this.touching = false;
              })))
          }
          .layoutWeight(1)
          .width('100%')
          .margin(16)
          .padding(8)
          .borderRadius(16)
          .backgroundColor(this.colors.surfaceContainerLow)

          // bottom bar: pan switch, colour name, pick FAB
          Row() {
            Button({ type: ButtonType.Circle }) {
              AppIcon({
                name: this.panMode ? 'Rounded.FrontHand' : 'Outlined.FrontHand',
                color: this.panMode ? this.colors.onPrimary : this.colors.onSurface
              })
            }
            .width(48)
            .height(48)
            .backgroundColor(this.panMode ? this.colors.primary : Color.Transparent)
            .onClick(() => {
              this.panMode = !this.panMode;
            })

            Text(colorName(this.color))
              .fontSize(16)
              .fontColor(this.colors.onSurface)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .padding(2)
            this.PickFab(false)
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

      if (!this.pixelMap) {
        Column() {
          this.PickFab(true)
        }
        .margin({ bottom: 24 + (AppStorage.get<number>('navBarHeight') ?? 0) })
      }

      // in-tree dialog: a content cover would hide the screen under the scrim
      if (this.showCopy) {
        this.CopyDialog()
      }
      if (this.showPickDialog) {
        Stack() {
          Column().width('100%').height('100%').backgroundColor('#99000000')
            .onClick(() => {
              this.showPickDialog = false;
            })
          this.PickDialog()
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}
