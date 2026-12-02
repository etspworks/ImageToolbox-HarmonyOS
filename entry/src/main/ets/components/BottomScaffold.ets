import { appSettings } from '../common/Settings';
import { blendArgb, ColorScheme } from '../common/Theme';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { flingFriction } from '../common/Container';

// AdaptiveBottomScaffoldLayoutScreen (portrait): the main content above a BottomSheetScaffold whose peek is the
// buttons block (80 dp + navigation bar). Expanded, the sheet shows the controls below the buttons, scrollable,
// at most 70 % of the screen height. Swipe the buttons up / down or set `expanded` (the Tune action) to move it;
// back collapses it first.
@ComponentV2
export struct BottomScaffold {
  @Param expanded: boolean = false;
  @Event onExpandedChange: (v: boolean) => void = () => {
  };
  @BuilderParam main: () => void = this.none;
  @BuilderParam buttons: () => void = this.none;
  @BuilderParam controls: () => void = this.none;
  colors: ColorScheme = appSettings.colors;
  @Local navBarHeight: number = 0;
  @Local screenHeight: number = 800;
  private registered: boolean = false;
  private scroller: Scroller = new Scroller();
  private dragFromTop: boolean = false;
  private backHandler: () => void = () => this.onExpandedChange(false);

  @Builder
  none() {
  }

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    const h = AppStorage.get<number>('screenHeightVp');
    if (h !== undefined && h > 0) {
      this.screenHeight = h;
    }
    this.syncBack();
  }

  aboutToDisappear(): void {
    if (this.registered) {
      popBackHandler(this.backHandler);
      this.registered = false;
    }
  }

  @Monitor('expanded')
  onExpanded(): void {
    this.syncBack();
  }

  syncBack(): void {
    if (this.expanded && !this.registered) {
      pushBackHandler(this.backHandler);
      this.registered = true;
    } else if (!this.expanded && this.registered) {
      popBackHandler(this.backHandler);
      this.registered = false;
    }
  }

  peek(): number {
    return 80 + this.navBarHeight;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.main()
      }
      .width('100%')
      .height('100%')
      .padding({ bottom: this.peek() })

      Column() {
        Column() {
          this.buttons()
        }
        .width('100%')
        .gesture(PanGesture({ direction: PanDirection.Vertical, distance: 12 })
          .onActionEnd((e: GestureEvent) => {
            if (e.offsetY < -30 && !this.expanded) {
              this.onExpandedChange(true);
            } else if (e.offsetY > 30 && this.expanded) {
              this.onExpandedChange(false);
            }
          }))

        // kept built while collapsed (the sheet content stays composed in BottomSheetScaffold): its scroll position
        // and the positions of the button rows inside are still there when it is opened again
        Scroll(this.scroller) {
          Column() {
            this.controls()
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: Math.max(120, this.screenHeight * 0.7 - this.peek()) })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .friction(flingFriction())
        // sheetSwipeEnabled = enableSheetGestures: the expanded sheet also follows a downward drag of its content
        // (while the controls are scrolled to the top)
        .parallelGesture(PanGesture({ direction: PanDirection.Down, distance: 24 })
          .onActionStart(() => {
            this.dragFromTop = this.scroller.currentOffset().yOffset <= 1;
          })
          .onActionEnd((e: GestureEvent) => {
            if (appSettings.getBool('ENABLE_SHEET_GESTURES', false) && this.dragFromTop && this.expanded &&
              e.offsetY > 60) {
              this.onExpandedChange(false);
            }
          }))
        .backgroundColor(this.colors.surfaceContainerLow)
        .visibility(this.expanded ? Visibility.Visible : Visibility.None)
      }
      .width('100%')
      .backgroundColor(this.colors.surfaceContainerLow)
    }
    .width('100%')
    .height('100%')
  }
}

// EnhancedBottomSheetDefaults.contentContainerColor: surfaceContainer blended with surfaceContainerHigh (0.3)
export function sheetContentColor(c: ColorScheme): string {
  return blendArgb(c.surfaceContainer, c.surfaceContainerHigh, 0.3);
}
