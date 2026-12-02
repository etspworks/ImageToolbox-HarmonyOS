import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { containerBorder, motion } from '../common/Container';
import { AppIcon } from './AppIcon';

// EnhancedButtonGroup with icon items: a centred title with the SupportingButton (info), then a horizontally
// scrolling row of connected buttons; the selected one is a pill in `active`.
@ComponentV2
export struct IconButtonGroup {
  @Param title: string = '';
  @Param icons: string[] = [];
  @Param selected: number = 0;
  @Param active: string = '';
  @Param activeContent: string = '';
  // '' = colors.surface (inactiveButtonColor)
  @Param inactive: string = '';
  @Event onSelect: (i: number) => void = () => {
  };
  @Event onInfo: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      // title = {} (empty): no title row
      if (this.title.length > 0) {
      Row() {
        Text(this.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Info', color: this.colors.primary, iconSize: 20 })
        }
        .width(32)
        .height(32)
        .margin({ left: 8 })
        .backgroundColor(Color.Transparent)
        .accessibilityText('Outlined.Info')
        .onClick(() => this.onInfo())
      }
      .padding({ top: 8 })
      }

      Scroll() {
        Row({ space: 2 }) {
          ForEach(this.icons, (ic: string, i: number) => {
            Row() {
              AppIcon({ name: ic, color: i === this.selected ? this.activeContent : this.colors.onSurface })
            }
            .width(56)
            .height(44)
            .justifyContent(FlexAlign.Center)
            .borderRadius(i === this.selected ? 22 : {
              topLeft: i === 0 ? 22 : 8, bottomLeft: i === 0 ? 22 : 8,
              topRight: i === this.icons.length - 1 ? 22 : 8, bottomRight: i === this.icons.length - 1 ? 22 : 8
            })
            .border(containerBorder(this.colors))
            .backgroundColor(i === this.selected ? this.active :
              (this.inactive.length > 0 ? this.inactive : this.colors.surface))
            .animation({ duration: motion(200) })
            .onClick(() => this.onSelect(i))
          }, (ic: string, i: number) => `${i}-${ic}-${i === this.selected}-${this.icons.length}`)
        }
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}
