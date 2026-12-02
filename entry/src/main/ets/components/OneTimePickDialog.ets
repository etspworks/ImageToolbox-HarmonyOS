import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { byIndex, sBg, shaped, sRadius } from './Shapes';
import { buttonShadow, containerShadow } from '../common/Container';
import { currentPickerMode, PICKER_MODES, PickerModeInfo } from '../common/Picker';

// OneTimeImagePickingDialog: choose the image source once (long press on pick buttons)
@ComponentV2
export struct OneTimePickContent {
  colors: ColorScheme = appSettings.colors;
  @Local selected: number = currentPickerMode();
  @Event onPick: (mode: number) => void = () => {
  };
  @Event onClose: () => void = () => {
  };
  private backHandler: () => void = () => this.onClose();

  aboutToAppear(): void {
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  build() {
    Column({ space: 4 }) {
      Stack() {
        AppIcon({ name: 'Outlined.ImageSearch', color: this.colors.onSurfaceVariant })
      }
      .padding(4)
      .borderRadius(8)
      .backgroundColor(this.colors.surfaceContainerLowest)
      Text(tr('image_source'))
        .fontSize(24)
        .fontColor(this.colors.onSurface)
        .margin({ top: 12, bottom: 12 })
      ForEach(PICKER_MODES, (m: PickerModeInfo, i: number) => {
        Row() {
          IconBox({ name: m.icon })
          Text(m.title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
            .margin({ left: 16 })
          AppIcon({
            name: this.selected === m.ordinal ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
            color: this.colors.onSurface
          })
        }
        .width('100%')
        .padding(16)
        .borderRadius(sRadius(byIndex(i, PICKER_MODES.length)))
        .backgroundColor(sBg(this.selected === m.ordinal ? this.colors.secondaryContainer :
        this.colors.surfaceContainerLow))
        .drawModifier(shaped(byIndex(i, PICKER_MODES.length), this.selected === m.ordinal ?
        this.colors.secondaryContainer : this.colors.surfaceContainerLow))
        .onClick(() => {
          this.selected = m.ordinal;
        })
      }, (m: PickerModeInfo) => `${m.ordinal}`)
      Row({ space: 8 }) {
        Blank()
        Button(tr('close'))
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .shadow(buttonShadow(0.5))
          .onClick(() => this.onClose())
        Button(tr('pick'))
          .fontColor(this.colors.onPrimary)
          .backgroundColor(this.colors.primary)
          .shadow(buttonShadow(0.5))
          .onClick(() => this.onPick(this.selected))
      }
      .width('100%')
      .margin({ top: 16 })
    }
    .padding(24)
    .borderRadius(28)
    .backgroundColor(this.colors.surfaceContainerHigh)
    .shadow(containerShadow(16))
  }
}
