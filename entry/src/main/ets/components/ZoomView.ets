import { image } from '@kit.ImageKit';
import { tr } from '../common/Strings';
import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { buttonShadow } from '../common/Container';

// Port of ZoomModalSheet: the preview with pinch zoom + pan, double tap resets
@ComponentV2
export struct ZoomView {
  @Param pixelMap: image.PixelMap | undefined = undefined;
  @Event onClose: () => void = () => {
  };
  @Local zoom: number = 1;
  @Local baseZoom: number = 1;
  @Local offX: number = 0;
  @Local offY: number = 0;
  @Local baseX: number = 0;
  @Local baseY: number = 0;
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Row() {
        AppIcon({ name: 'Outlined.ZoomIn', color: this.colors.onSurface })
        Text(tr('zoom')).fontSize(18).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          .margin({ left: 12 })
        Blank()
        Button(tr('close'))
          .shadow(buttonShadow(0.5))
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .height(40)
          .onClick(() => this.onClose())
      }
      .width('100%')
      .height(64)
      .padding({ left: 16, right: 16 })

      Stack() {
        if (this.pixelMap) {
          Image(this.pixelMap)
            .objectFit(ImageFit.Contain)
            .width('100%')
            .height('100%')
            .scale({ x: this.zoom, y: this.zoom })
            .translate({ x: this.offX, y: this.offY })
        }
      }
      .layoutWeight(1)
      .width('100%')
      .clip(true)
      .backgroundColor(this.colors.surfaceContainerLowest)
      .gesture(GestureGroup(GestureMode.Parallel,
        PinchGesture()
          .onActionStart(() => {
            this.baseZoom = this.zoom;
          })
          .onActionUpdate((e: GestureEvent) => {
            this.zoom = Math.max(1, Math.min(10, this.baseZoom * e.scale));
          }),
        PanGesture()
          .onActionStart(() => {
            this.baseX = this.offX;
            this.baseY = this.offY;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (this.zoom > 1) {
              this.offX = this.baseX + e.offsetX;
              this.offY = this.baseY + e.offsetY;
            }
          }),
        TapGesture({ count: 2 }).onAction(() => {
          this.zoom = this.zoom > 1 ? 1 : 3;
          this.offX = 0;
          this.offY = 0;
        })))
    }
    .width('100%')
    .height('100%')
    .padding({ top: AppStorage.get<number>('statusBarHeight') ?? 0, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
    .backgroundColor(this.colors.surfaceContainerLow)
  }
}
