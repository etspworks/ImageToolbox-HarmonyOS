import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { argb, colorHex, cssColor } from '../common/ColorUtil';
import { colorName, initColorNames } from '../common/ColorNames';
import { AppIcon } from './AppIcon';
import { ModalSheet } from './ModalSheet';
import { TransparencyChecker } from './Checker';
import { ColorSelection, COLOR_SELECTION_BOX } from './ColorSelection';
import { inverseOf } from './ColorSelectionPanel';
import { CopyColorDialog } from './CopyColorDialog';

// Port of PickColorFromImageSheet: the image in a sheet, touching it picks the colour under the finger
// (ImageColorDetector); the title shows the colour, its hex code and name (tap -> copy dialog); pan mode button
@ComponentV2
export struct PickColorFromImageSheet {
  @Param bitmap: image.PixelMap | undefined = undefined;
  @Param color: number = 0xFF000000;
  @Event onColorChange: (c: number) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Local current: number = 0xFF000000;
  @Local touchX: number = -1;
  @Local touchY: number = -1;
  @Local boxW: number = 1;
  @Local boxH: number = 1;
  @Local panMode: boolean = false;
  @Local zoom: number = 1;
  @Local offX: number = 0;
  @Local offY: number = 0;
  @Local showCopy: boolean = false;
  colors: ColorScheme = appSettings.colors;
  private baseZoom: number = 1;
  private baseX: number = 0;
  private baseY: number = 0;

  aboutToAppear(): void {
    this.current = this.color;
    initColorNames(AppStorage.get<common.UIAbilityContext>('abilityContext')!);
  }

  bitmapSize(): number[] {
    const s = this.bitmap?.getImageInfoSync().size;
    return [s?.width ?? 1, s?.height ?? 1];
  }

  fit(): number[] {
    const s = this.bitmapSize();
    const k =Math.min(this.boxW / Math.max(1, s[0]), this.boxH / Math.max(1, s[1]));
    return [(this.boxW - s[0] * k) / 2, (this.boxH - s[1] * k) / 2, k];
  }

  pickAt(x: number, y: number): void {
    const pm = this.bitmap;
    if (!pm) {
      return;
    }
    const f = this.fit();
    const cx = this.boxW / 2;
    const cy = this.boxH / 2;
    const bx = (x - this.offX - cx) / this.zoom + cx;
    const by = (y - this.offY - cy) / this.zoom + cy;
    const s = this.bitmapSize();
    const px = Math.max(0, Math.min(s[0] - 1, Math.floor((bx - f[0]) / f[2])));
    const py = Math.max(0, Math.min(s[1] - 1, Math.floor((by - f[1]) / f[2])));
    this.touchX = x;
    this.touchY = y;
    const buf = new ArrayBuffer(4);
    try {
      pm.readPixelsSync({ pixels: buf, offset: 0, stride: 4, region: { size: { width: 1, height: 1 }, x: px, y: py } });
      const p = new Uint8Array(buf);
      this.current = argb(p[3], p[2], p[1], p[0]);
      this.onColorChange(this.current);
    } catch (e) {
    }
  }

  @Builder
  Title() {
    Row() {
      Stack() {
        AppIcon({ name: 'Rounded.ContentCopy', color: inverseOf(this.current), iconSize: 20 })
      }
      .width(40)
      .height(40)
      .borderRadius(8)
      .backgroundColor(cssColor(this.current))
      .border({ width: 1, color: this.colors.outlineVariant })

      Column() {
        Text(colorHex(this.current))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .borderRadius(4)
          .padding({ left: 8, right: 8 })
        Text(colorName(this.current))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 4 })
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 8 })
      .layoutWeight(1)
    }
    .padding(8)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
    .margin({ right: 8 })
    .onClick(() => {
      this.showCopy = true;
    })
  }

  @Builder
  PanButton() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({
        name: this.panMode ? 'Rounded.FrontHand' : 'Outlined.FrontHand',
        color: this.panMode ? this.colors.onPrimary : this.colors.onSurface
      })
    }
    .width(44)
    .height(44)
    .margin({ right: 8 })
    .backgroundColor(this.panMode ? this.colors.primary : Color.Transparent)
    .onClick(() => {
      this.panMode = !this.panMode;
    })
  }

  @Builder
  Detector() {
    Stack() {
      TransparencyChecker()
      if (this.bitmap) {
        Image(this.bitmap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom })
          .translate({ x: this.offX, y: this.offY })
      }
      if (this.touchX >= 0 && !this.panMode) {
        Column() {
          ColorSelection({ selected: this.current })
        }
        .zIndex(2)
        .position({ x: this.touchX - COLOR_SELECTION_BOX / 2, y: this.touchY - COLOR_SELECTION_BOX / 2 })
      }
    }
    .width('100%')
    .height((AppStorage.get<number>('screenHeightVp') ?? 800) * 0.55)
    .borderRadius(12)
    .clip(true)
    .margin({ top: 8, bottom: 16 })
    .onAreaChange((_o: Area, n: Area) => {
      this.boxW = Number(n.width);
      this.boxH = Number(n.height);
    })
    .onTouch((e: TouchEvent) => {
      if (this.panMode || e.touches.length !== 1) {
        return;
      }
      if (e.type === TouchType.Down || e.type === TouchType.Move) {
        this.pickAt(e.touches[0].x, e.touches[0].y);
      }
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
            this.pickAt(e.fingerList[0].localX, e.fingerList[0].localY);
          }
        })))
  }

  build() {
    Stack() {
      ModalSheet({
        confirmText: tr('close'),
        maxContentHeight: 720,
        onDismiss: () => this.onDismiss(),
        onConfirm: () => this.onDismiss(),
        content: () => {
          this.Detector()
        },
        leading: () => {
          this.Title()
        },
        actions: () => {
          this.PanButton()
        }
      })
      if (this.showCopy) {
        CopyColorDialog({
          color: this.current,
          onClose: () => {
            this.showCopy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
