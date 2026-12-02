import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';

// Single Edit's FullscreenEditOption top bar: EnhancedTopAppBar(type = Center) with the close button as the
// navigation icon, the option's title and a Done button (tertiaryContainer) shown once there is a result
@ComponentV2
export struct EditOptionTopBar {
  @Param title: string = '';
  @Param showDone: boolean = false;
  @Event onClose: () => void = () => {
  };
  @Event onDone: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local statusBarHeight: number = 0;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
  }

  build() {
    Row() {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('close'))
      .onClick(() => this.onClose())

      Text(this.title)
        .fontSize(22)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.MARQUEE })

      Stack() {
        if (this.showDone) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Done', color: this.colors.onTertiaryContainer })
          }
          .width(40)
          .height(40)
          .backgroundColor(this.colors.tertiaryContainer)
          .accessibilityText('Done')
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0, y: 0 })))
          .onClick(() => this.onDone())
        }
      }
      .width(48)
      .height(48)
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }
}
