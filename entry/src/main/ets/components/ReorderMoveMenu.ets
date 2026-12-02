import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from './AppIcon';

// Port of ReorderItemMoveMenu (core/ui/widget/controls/ReorderItemMoveMenu.kt): a MoreVert button opening a
// dropdown (ShapeDefaults.large) with two full-width secondary buttons, "Move to start" (LastPage mirrored, top
// shape) and "Move to end" (LastPage, bottom shape), 4 dp apart; a button that cannot move is disabled but shown.
// The move runs 300 ms after the menu closes.
@ComponentV2
export struct ReorderMoveMenu {
  @Param canMoveToStart: boolean = false;
  @Param canMoveToEnd: boolean = false;
  @Param buttonSize: number = 40;
  @Param compact: boolean = false;
  @Event onMoveToStart: () => void = () => {
  };
  @Event onMoveToEnd: () => void = () => {
  };
  @Local expanded: boolean = false;
  colors: ColorScheme = appSettings.colors;

  run(action: () => void): void {
    this.expanded = false;
    setTimeout(() => action(), 300);
  }

  @Builder
  MoveButton(mirror: boolean, label: string, enabled: boolean, top: boolean, action: () => void) {
    Row() {
      Row() {
        AppIcon({
          name: 'Outlined.LastPage',
          color: enabled ? this.colors.onSecondary : hexAlpha(this.colors.onSurface, 0.38)
        })
      }
      .scale({ x: mirror ? -1 : 1, y: 1 })

      Text(label)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(enabled ? this.colors.onSecondary : hexAlpha(this.colors.onSurface, 0.38))
        .margin({ left: 8 })
    }
    .width('100%')
    .height(48)
    .padding({ left: 24, right: 24 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(top ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
      { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
    .backgroundColor(enabled ? this.colors.secondary : hexAlpha(this.colors.onSurface, 0.12))
    .enabled(enabled)
    .onClick(action)
  }

  @Builder
  MenuContent() {
    Column({ space: 4 }) {
      this.MoveButton(true, tr('move_to_start'), this.canMoveToStart, true, () => this.run(() => this.onMoveToStart()))
      this.MoveButton(false, tr('move_to_end'), this.canMoveToEnd, false, () => this.run(() => this.onMoveToEnd()))
    }
    .width(180)
    .padding(8)
  }

  @Builder
  Trigger() {
    if (this.compact) {
      // ImageReorderCarousel's button: 30 dp, secondaryContainer 40 %, the outer bottom corner rounded
      Row() {
        AppIcon({ name: 'Rounded.MoreVert', color: hexAlpha(this.colors.onSecondaryContainer, 0.8), iconSize: 20 })
      }
      .width(30)
      .height(30)
      .justifyContent(FlexAlign.Center)
      .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 16 })
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.4))
    } else {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.MoreVert', color: this.colors.onSurface })
      }
      .width(this.buttonSize)
      .height(this.buttonSize)
      .backgroundColor(Color.Transparent)
      .hitTestBehavior(HitTestMode.None)
    }
  }

  build() {
    Row() {
      this.Trigger()
    }
    .onClick(() => {
      this.expanded = true;
    })
    .bindPopup(this.expanded, {
      builder: this.MenuContent,
      placement: Placement.Bottom,
      enableArrow: false,
      radius: 24,
      popupColor: this.colors.surfaceContainer,
      backgroundBlurStyle: BlurStyle.NONE,
      onStateChange: (e) => {
        if (!e.isVisible) {
          this.expanded = false;
        }
      }
    })
  }
}
