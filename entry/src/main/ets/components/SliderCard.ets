import { appSettings } from '../common/Settings';
import { corner, sBg, shaped, sRadius } from './Shapes';
import { ColorScheme } from '../common/Theme';
import { EnhancedSlider } from './EnhancedSlider';

// EnhancedSliderItem-like card: title, value, slider. onCommit fires when the drag ends.
@ComponentV2
export struct SliderCard {
  @Param title: ResourceStr = '';
  @Param value: number = 0;
  @Param min: number = 0;
  @Param max: number = 1;
  @Param step: number = 0.01;
  @Param digits: number = 2;
  @Event onValue: (v: number) => void = () => {
  };
  @Event onCommit: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Row() {
        Text(this.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).layoutWeight(1)
        Text(this.value.toFixed(this.digits)).fontColor(this.colors.onSurface)
      }
      .width('100%')

      EnhancedSlider({
        value: this.value,
        min: this.min,
        max: this.max,
        containerColor: this.colors.surfaceContainerLow,
        onValue: (v: number) => {
          this.onValue(this.step > 0 ? Math.round(v / this.step) * this.step : v);
        },
        onFinished: () => this.onCommit()
      })
      .margin({ top: 8 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
  }
}
