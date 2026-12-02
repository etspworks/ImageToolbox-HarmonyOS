import { appSettings } from '../common/Settings';
import { motion } from '../common/Container';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { EnhancedSlider } from './EnhancedSlider';

// ImageHeaderState (position 0..4, isBlocked) + rememberAvailableHeight: the preview height is a part of the space
// between the top app bar and the bottom app bar (0.2 / 0.35 / 0.5 / 0.7 / 1)
@ObservedV2
export class ImageHeaderState {
  @Trace position: number = 1;
  @Trace isBlocked: boolean = true;
}

// fullHeight: the measured space for the preview (rememberFullHeight); 0 = the screen less the status bar, the
// collapsed top bar (64), the bottom bar (80) and the navigation bar
export function availableHeight(state: ImageHeaderState, expanded: boolean, fullHeight: number = 0): number {
  const screen = AppStorage.get<number>('screenHeightVp') ?? 800;
  const status = AppStorage.get<number>('statusBarHeight') ?? 0;
  const nav = AppStorage.get<number>('navBarHeight') ?? 0;
  const full = fullHeight > 0 ? Math.max(100, fullHeight) : Math.max(100, screen - status - nav - 64 - 80);
  const p = state.position;
  const f = expanded || p === 4 ? 1 : (p === 3 ? 0.7 : (p === 2 ? 0.5 : (p === 1 ? 0.35 : 0.2)));
  return full * f;
}

@Builder
function noImage() {
}

// Port of imageStickyHeader content: the preview on a 85 % surface, padding 20; a tap shows the size slider
// (0..4, 3 steps, 70 % wide) and the lock button for 2.5 s
@ComponentV2
export struct ImageStickyHeader {
  @Param state: ImageHeaderState = new ImageHeaderState();
  @Param expanded: boolean = false;
  // imageStickyHeader(padding = ..., backgroundColor = ...): 20 vp and the surface at 85 % by default
  @Param pad: number = 20;
  @Param bg: ResourceColor | undefined = undefined;
  // isControlsVisibleIndefinitely: the slider and lock never hide (taps on the image don't toggle them)
  @Param controlsAlways: boolean = false;
  // the measured space between the top bar and the bottom bar (0 = estimated from the screen size)
  @Param fullHeight: number = 0;
  @BuilderParam imageBlock: () => void = noImage;
  @Local controlsVisible: boolean = true;
  colors: ColorScheme = appSettings.colors;
  private hideTimer: number = -1;
  private dragging: boolean = false;

  aboutToAppear(): void {
    this.scheduleHide();
  }

  aboutToDisappear(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
    }
  }

  scheduleHide(): void {
    if (this.hideTimer >= 0) {
      clearTimeout(this.hideTimer);
    }
    this.hideTimer = setTimeout(() => {
      this.hideTimer = -1;
      if (!this.dragging && !this.controlsAlways) {
        this.controlsVisible = false;
      }
    }, 2500);
  }

  show(): void {
    this.controlsVisible = true;
    this.scheduleHide();
  }

  build() {
    Column() {
      Column() {
        this.imageBlock()
      }
      .layoutWeight(1)
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .onClick(() => this.show())

      if (this.controlsVisible) {
        Row() {
          EnhancedSlider({
            value: this.state.position,
            min: 0,
            max: 4,
            steps: 3,
            // SliderDefaults.colors: tertiary at 50 % active, outlineVariant(onTopOf = tertiaryContainer) at 50 %
            // inactive, onTertiary star (Fancy) else tertiary thumb
            activeTrackColor: hexAlpha(this.colors.tertiary, 0.5),
            inactiveTrackColor: hexAlpha(mixColors(this.colors.onSecondaryContainer, this.colors.tertiaryContainer, 0.3),
              0.5),
            thumbColor: appSettings.num('SLIDER_TYPE', 1) === 1 ? this.colors.onTertiary : this.colors.tertiary,
            activeTickColor: this.colors.tertiaryContainer,
            inactiveTickColor: hexAlpha(this.colors.tertiary, 0.5),
            onValue: (v: number) => {
              this.dragging = true;
              this.controlsVisible = true;
              this.state.position = Math.round(v);
            },
            onFinished: () => {
              this.dragging = false;
              this.scheduleHide();
            }
          })
            .layoutWeight(1)
            .padding({ left: 10, right: 10 })
          Button({ type: ButtonType.Circle }) {
            AppIcon({
              name: this.state.isBlocked ? 'Rounded.Lock' : 'Rounded.LockOpen',
              color: this.state.isBlocked ? this.colors.onTertiary : this.colors.onSurfaceVariant
            })
          }
          .width(40)
          .height(40)
          .backgroundColor(this.state.isBlocked ? hexAlpha(this.colors.tertiary, 0.8) :
          hexAlpha(this.colors.surfaceVariant, 0.5))
          .accessibilityText(this.state.isBlocked ? 'Lock Image' : 'Unlock Image')
          .onClick(() => {
            this.state.isBlocked = !this.state.isBlocked;
            this.show();
          })
        }
        .width('70%')
        .padding({ top: 12, bottom: 12 })
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
    }
    .width('100%')
    .height(availableHeight(this.state, this.expanded, this.fullHeight))
    .padding({ left: this.pad, right: this.pad, top: this.pad, bottom: this.controlsVisible ? this.pad / 2 : this.pad })
    .backgroundColor(this.bg ?? hexAlpha(this.colors.surface, 0.85))
    .animation({ duration: motion(250), curve: Curve.EaseOut })
  }
}
