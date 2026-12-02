import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { ModalSheet } from './ModalSheet';
import { image } from '@kit.ImageKit';
import { RectShape } from '@kit.ArkUI';

// CompareSheet + BeforeAfterLayout: "before" on the left of the divider, "after" on the right; dragging moves the
// divider (progress 0..100, starts at 50)
@ComponentV2
export struct CompareSheet {
  @Param before: image.PixelMap | undefined = undefined;
  @Param after: image.PixelMap | undefined = undefined;
  @Event onDismiss: () => void = () => {
  };
  @Local progress: number = 50;
  @Local boxW: number = 1;
  @Local boxH: number = 1;
  colors: ColorScheme = appSettings.colors;

  aspect(): number {
    const pm = this.before ?? this.after;
    if (!pm) {
      return 1;
    }
    const s = pm.getImageInfoSync().size;
    return s.height > 0 ? s.width / s.height : 1;
  }

  @Builder
  Content() {
    Stack() {
      Image(this.before).width('100%').height('100%').objectFit(ImageFit.Fill)
      Image(this.after)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Fill)
        .clipShape(new RectShape({
          width: this.boxW * (100 - this.progress) / 100,
          height: this.boxH
        }).offset({ x: this.boxW * this.progress / 100, y: 0 }))
      // divider + handle
      Column()
        .width(2)
        .height('100%')
        .backgroundColor(this.colors.primary)
        .position({ x: this.boxW * this.progress / 100 - 1, y: 0 })
      Stack() {
        AppIcon({ name: 'Rounded.CompareArrows', color: this.colors.onPrimary, iconSize: 20 })
      }
      .width(36)
      .height(36)
      .borderRadius(18)
      .backgroundColor(this.colors.primary)
      .position({ x: this.boxW * this.progress / 100 - 18, y: this.boxH / 2 - 18 })
    }
    .width('100%')
    .aspectRatio(this.aspect())
    .borderRadius(12)
    .clip(true)
    .margin({ top: 8, bottom: 8 })
    .onAreaChange((o: Area, n: Area) => {
      this.boxW = Math.max(1, Number(n.width));
      this.boxH = Math.max(1, Number(n.height));
    })
    .gesture(PanGesture({ direction: PanDirection.All, distance: 1 })
      .onActionUpdate((e: GestureEvent) => {
        const x = e.fingerList.length > 0 ? e.fingerList[0].localX : 0;
        this.progress = Math.max(0, Math.min(100, x / this.boxW * 100));
      }))
  }

  build() {
    ModalSheet({
      titleIcon: 'Outlined.Compare',
      title: tr('compare'),
      maxContentHeight: 600,
      onDismiss: () => this.onDismiss(),
      onConfirm: () => this.onDismiss(),
      content: () => {
        this.Content()
      }
    })
  }
}
