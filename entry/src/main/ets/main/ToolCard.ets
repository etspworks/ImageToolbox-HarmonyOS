import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { PDF_OPTIONS, ScreenInfo } from '../common/Screens';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { containerBorder, motion } from '../common/Container';
import { corner, sBg, sBorder, shaped, sRadius } from '../components/Shapes';

@ComponentV2
export struct ToolCard {
  @Param @Require screen: ScreenInfo;
  @Param showFavorite: boolean = false;
  @Param isFavorite: boolean = false;
  @Param uris: string[] = [];
  @Event onOpened: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local pressed: boolean = false;

  build() {
    Row() {
      IconBox({ name: this.screen.icon })
      Column() {
        Text(this.screen.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .lineHeight(18)
          .fontColor(this.colors.onSurface)
        Text(this.screen.subtitle)
          .fontSize(12)
          .lineHeight(14)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 16 })

      if (this.showFavorite) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({
            name: this.isFavorite ? 'Rounded.BookmarkRemove' : 'Outlined.Bookmark',
            color: this.colors.onSurface
          })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .margin({ right: -8 })
        .onClick(() => {
          appSettings.toggleFavorite(this.screen.id);
        })
      }
    }
    .width('100%')
    .padding(16)
    .border(sBorder(containerBorder(this.colors)))
    .borderRadius(sRadius(corner(this.pressed ? 6 : 16)))
    .animation({ duration: motion(150) })
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(this.pressed ? 6 : 16), this.colors.surfaceContainerLow,
      containerBorder(this.colors)))
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      this.onOpened();
      if (PDF_OPTIONS.indexOf(this.screen) >= 0 && this.screen.id !== 79) {
        AppNav.openPdfOption(this.screen, this.uris.length > 0 ? this.uris : undefined);
      } else if (this.uris.length > 0) {
        AppNav.openToolWith(this.screen.id, this.uris);
      } else {
        AppNav.openTool(this.screen);
      }
    })
  }
}
