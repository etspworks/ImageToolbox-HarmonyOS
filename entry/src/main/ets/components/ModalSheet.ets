import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { CIRCLE, corner, sBg, shapeClip, shaped, sRadius, sShadow } from './Shapes';
import { buttonShadow, containerShadow, flingFriction, motion, noShadow } from '../common/Container';

// EnhancedModalBottomSheet: drag handle, scrollable content, bottom bar with a TitleItem and the confirm button
@ComponentV2
export struct ModalSheet {
  @Param titleIcon: string = '';
  @Param title: string = '';
  @Param confirmText: string = '';
  // EnhancedButton with its default colours (primary) instead of secondaryContainer
  @Param confirmPrimary: boolean = false;
  @Param maxContentHeight: number = 560;
  // confirmButton = {} (no button in the bottom bar)
  @Param noConfirm: boolean = false;
  // EnhancedButton(enabled)
  @Param confirmEnabled: boolean = true;
  @Event onDismiss: () => void = () => {
  };
  @Event onConfirm: () => void = () => {
  };
  @BuilderParam content: () => void = this.noContent;
  // extra buttons before the confirm button (confirmButton row of the source)
  @BuilderParam actions: () => void = this.noContent;
  // the bottom bar's title slot filled with buttons instead of a TitleItem (title = '')
  @BuilderParam leading: () => void = this.noContent;
  // a TitleItem inside the drag handle (EnhancedModalSheetDragHandle content)
  @Param headerTitle: string = '';
  @Param headerIcon: string = '';
  colors: ColorScheme = appSettings.colors;
  @Local navBarHeight: number = 0;
  @Local dragY: number = 0;
  @Local sheetW: number = 0;
  @Local sheetH: number = 0;
  private scroller: Scroller = new Scroller();
  private contentDragFromTop: boolean = false;
  private nested: boolean = appSettings.getBool('SHEET_NESTED_SCROLL', false);

  private backHandler: () => void = () => this.onDismiss();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  @Builder
  noContent() {
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .onClick(() => this.onDismiss())

      Column() {
        // drag handle: swipe down closes the sheet
        Column() {
          // BendableDragHandle: settingsState.dragHandleWidth wide (none at 0), 22 dp above and below
          if (appSettings.num('DRAG_HANDLE_WIDTH', 64) > 0) {
            Column()
              .width(appSettings.num('DRAG_HANDLE_WIDTH', 64))
              .height(4)
              .borderRadius(2)
              .backgroundColor(this.colors.onSurfaceVariant)
              .opacity(0.4)
              .margin({ top: 22, bottom: 22 })
          }
          if (this.headerTitle.length > 0) {
            Row() {
              if (this.headerIcon.length > 0) {
                IconBox({ name: this.headerIcon })
              }
              Text(this.headerTitle)
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .margin({ left: this.headerIcon.length > 0 ? 12 : 0 })
            }
            .margin({ top: 16, bottom: 4 })
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 16 })
        .padding(this.headerTitle.length > 0 ? { top: 0, bottom: 8 } : { top: 0, bottom: 0 })
        .justifyContent(FlexAlign.Center)
        // EnhancedBottomSheetDefaults.barContainerColor
        .backgroundColor(this.colors.surfaceContainerHigh)
        .gesture(PanGesture({ direction: PanDirection.Vertical })
          .onActionUpdate((e: GestureEvent) => {
            this.dragY = Math.max(0, e.offsetY);
          })
          .onActionEnd(() => {
            if (this.dragY > 80) {
              this.onDismiss();
            }
            this.dragY = 0;
          }))

        Scroll(this.scroller) {
          Column() {
            this.content()
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }
        .width('100%')
        .constraintSize({ maxHeight: this.maxContentHeight })
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(this.nested ? EdgeEffect.None : EdgeEffect.Spring)
        .friction(flingFriction())
        // SHEET_NESTED_SCROLL: a downward drag of the content at its top moves the sheet (and closes it past 80 vp)
        .parallelGesture(PanGesture({ direction: PanDirection.Down, distance: 8 })
          .onActionStart(() => {
            this.contentDragFromTop = this.nested && this.scroller.currentOffset().yOffset <= 0;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (this.contentDragFromTop) {
              this.dragY = Math.max(0, e.offsetY);
            }
          })
          .onActionEnd(() => {
            if (this.contentDragFromTop && this.dragY > 80) {
              this.onDismiss();
            }
            this.contentDragFromTop = false;
            this.dragY = 0;
          })
          .onActionCancel(() => {
            this.contentDragFromTop = false;
            this.dragY = 0;
          }))
        .backgroundColor(this.colors.surfaceContainerLow)

        Row() {
          if (this.titleIcon.length > 0) {
            // TitleItem: the icon in its IconShapeContainer
            IconBox({ name: this.titleIcon })
          }
          if (this.title.length > 0) {
            Text(this.title)
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .maxLines(2)
              .layoutWeight(1)
              .margin({ left: this.titleIcon.length > 0 ? 12 : 0, right: 8 })
          } else {
            Row() {
              this.leading()
            }
            .layoutWeight(1)
          }
          this.actions()
          if (!this.noConfirm) {
            Button(this.confirmText.length > 0 ? this.confirmText : tr('close'))
              .height(44)
              .fontColor(this.confirmPrimary ? this.colors.onPrimary : this.colors.onSecondaryContainer)
              .backgroundColor(sBg(this.confirmPrimary ? this.colors.primary : this.colors.secondaryContainer))
              .drawModifier(shaped(CIRCLE, this.confirmPrimary ? this.colors.primary : this.colors.secondaryContainer,
                undefined, this.confirmEnabled ? buttonShadow(0.5) : noShadow()))
              .opacity(this.confirmEnabled ? 1 : 0.38)
              .shadow(sShadow(this.confirmEnabled ? buttonShadow(0.5) : noShadow()))
              .enabled(this.confirmEnabled)
              .onClick(() => this.onConfirm())
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 + this.navBarHeight })
        .backgroundColor(this.colors.surfaceContainerHigh)
      }
      .width('100%')
      .borderRadius(sRadius({ topLeft: corner(28), topRight: corner(28) }))
      .clip(true)
      .clipShape(shapeClip({ topLeft: corner(28), topRight: corner(28) }, this.sheetW, this.sheetH))
      .onSizeChange((o: SizeOptions, n: SizeOptions) => {
        this.sheetW = n.width as number;
        this.sheetH = n.height as number;
      })
      // EnhancedModalBottomSheet shadowElevation: 16 dp with "Containers" shadows (borders off)
      .shadow(containerShadow(16))
      .translate({ y: this.dragY })
      .transition(TransitionEffect.translate({ y: 800 }).animation({ duration: motion(250), curve: Curve.EaseOut }))
    }
    .width('100%')
    .height('100%')
  }
}
