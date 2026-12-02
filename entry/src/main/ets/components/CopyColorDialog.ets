import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AlertOverlay } from './AlertOverlay';
import { IconBox } from './IconBox';
import { byIndex, sBg, shaped, sRadius } from './Shapes';
import { cssColor } from '../common/ColorUtil';
import { colorName, copyFormats, CopyFormat } from '../common/ColorNames';
import { pasteboard } from '@kit.BasicServicesKit';
import { toasts } from '../common/Toast';

// Port of ColorCopyFormatSelectionDialog (core/ui/widget/dialogs)
@ComponentV2
export struct CopyColorDialog {
  @Param color: number = 0;
  @Param name: string = '';
  @Event onClose: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  copyText(t: string): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, t))
      .then(() => toasts.showToast({ message: tr('color_copied') }));
  }

  @Builder
  List() {
    Scroll() {
      Column({ space: 4 }) {
        ForEach(copyFormats(this.color, this.name.length > 0 ? this.name : colorName(this.color),
          tr('name')),
          (f: CopyFormat, i: number) => {
            Row() {
              IconBox({ name: f.icon })
              Column() {
                Text(f.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
                Text(f.text).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 16 })
              .layoutWeight(1)
            }
            .width('100%')
            .padding(16)
            .borderRadius(sRadius(byIndex(i, 8)))
            .backgroundColor(sBg(this.colors.surfaceContainerLow))
            .drawModifier(shaped(byIndex(i, 8), this.colors.surfaceContainerLow))
            .onClick(() => {
              this.copyText(f.text);
              this.onClose();
            })
          }, (f: CopyFormat) => f.title)
      }
      .padding({ left: 8, right: 8 })
    }
    .constraintSize({ maxHeight: 520 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    AlertOverlay({
      iconSwatch: cssColor(this.color),
      title: tr('copy_color_as'),
      confirmText: tr('close'),
      confirmTonal: true,
      onConfirm: () => this.onClose(),
      onDismiss: () => this.onClose(),
      content: () => {
        this.List()
      }
    })
  }
}
