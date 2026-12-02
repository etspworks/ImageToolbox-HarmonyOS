import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { CIRCLE, corner, sBg, shaped, sRadius, sShadow } from './Shapes';
import { buttonShadow, containerShadow, noShadow } from '../common/Container';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';

// EnhancedAlertDialog look: icon, title, text, [dismiss] [confirm]; scrim closes it
@ComponentV2
export struct AlertOverlay {
  @Param icon: string = '';
  @Param title: ResourceStr = '';
  @Param text: ResourceStr = '';
  @Param confirmText: ResourceStr = '';
  @Param confirmEnabled: boolean = true;
  @Param dismissText: ResourceStr = '';
  // a colour circle (24, in a container) instead of an icon, e.g. ColorCopyFormatSelectionDialog
  @Param iconSwatch: string = '';
  // confirm button with secondaryContainer (EnhancedButton(containerColor = secondaryContainer))
  @Param confirmTonal: boolean = false;
  // explicit button colours (EnhancedButton containerColor), '' = defaults
  @Param confirmColor: string = '';
  @Param confirmContentColor: string = '';
  @Param dismissColor: string = '';
  @Param dismissContentColor: string = '';
  // false: tapping outside does nothing (onDismissRequest = {})
  @Param dismissOnScrim: boolean = true;
  // the dismiss button as an EnhancedIconButton with this icon (e.g. the usage statistics reset)
  @Param dismissIcon: string = '';
  // a second button in the dismiss slot, after the dismiss one (e.g. TelegramGroupDialog's "CI channel")
  @Param extraText: string = '';
  @Param extraColor: string = '';
  @Param extraContentColor: string = '';
  @Event onExtra: () => void = () => {
  };
  @Event onConfirm: () => void = () => {
  };
  @Event onDismissButton: () => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @BuilderParam content: () => void = this.noContent;
  colors: ColorScheme = appSettings.colors;
  private backHandler: () => void = () => this.onDismiss();

  aboutToAppear(): void {
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  @Builder
  noContent() {
  }

  confirmBg(): string {
    return !this.confirmEnabled ? hexAlpha(this.colors.onSurface, 0.12) :
      this.confirmColor.length > 0 ? this.confirmColor :
        (this.confirmTonal ? this.colors.secondaryContainer : this.colors.primary);
  }

  centerButtons(): boolean {
    return (this.dismissIcon.length > 0 || this.dismissText !== '') &&
    appSettings.bool('CENTER_ALIGN_DIALOG_BUTTONS', false);
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
        .onClick(() => {
          if (this.dismissOnScrim) {
            this.onDismiss();
          }
        })

      Column({ space: 16 }) {
        if (this.icon.length > 0) {
          Stack() {
            AppIcon({ name: this.icon, color: this.colors.onSurfaceVariant })
          }
          .padding(4)
          .borderRadius(8)
          .backgroundColor(this.colors.surfaceContainerLowest)
        }
        if (this.iconSwatch.length > 0) {
          Stack() {
            Column().width(24).height(24).borderRadius(12).backgroundColor(this.iconSwatch)
          }
          .padding(4)
          .borderRadius(8)
          .backgroundColor(this.colors.surfaceContainerLowest)
        }
        if (this.title !== '') {
          Text(this.title).fontSize(24).fontColor(this.colors.onSurface).textAlign(TextAlign.Center)
        }
        if (this.text !== '') {
          Text(this.text).fontSize(14).fontColor(this.colors.onSurfaceVariant).textAlign(TextAlign.Center)
        }
        this.content()
        // FlowRow of [dismiss] [confirm]: End, or centred with CENTER_ALIGN_DIALOG_BUTTONS when there is a dismiss
        Row({ space: 8 }) {
          if (this.dismissIcon.length > 0) {
            Button({ type: ButtonType.Circle }) {
              AppIcon({
                name: this.dismissIcon,
                color: this.dismissContentColor.length > 0 ? this.dismissContentColor : this.colors.onSurface
              })
            }
            .width(40)
            .height(40)
            .backgroundColor(this.dismissColor.length > 0 ? this.dismissColor : Color.Transparent)
            .accessibilityText(typeof this.dismissText === 'string' ? this.dismissText as string : '')
            .onClick(() => this.onDismissButton())
          } else if (this.dismissText !== '') {
            Button(this.dismissText)
              .fontColor(this.dismissContentColor.length > 0 ? this.dismissContentColor :
              this.colors.onSecondaryContainer)
              .backgroundColor(sBg(this.dismissColor.length > 0 ? this.dismissColor : this.colors.secondaryContainer))
              .drawModifier(shaped(CIRCLE, this.dismissColor.length > 0 ? this.dismissColor :
              this.colors.secondaryContainer, undefined, buttonShadow(0.5)))
              .height(40)
              .shadow(sShadow(buttonShadow(0.5)))
              .onClick(() => this.onDismissButton())
          }
          if (this.extraText !== '') {
            Button(this.extraText)
              .fontColor(this.extraContentColor.length > 0 ? this.extraContentColor : this.colors.onSecondaryContainer)
              .backgroundColor(sBg(this.extraColor.length > 0 ? this.extraColor : this.colors.secondaryContainer))
              .drawModifier(shaped(CIRCLE, this.extraColor.length > 0 ? this.extraColor :
              this.colors.secondaryContainer, undefined, buttonShadow(0.5)))
              .height(40)
              .shadow(sShadow(buttonShadow(0.5)))
              .onClick(() => this.onExtra())
          }
          if (this.confirmText !== '') {
            // EnhancedButton(enabled = false): onSurface 12 % container, 38 % content
            Button(this.confirmText)
              .fontColor(!this.confirmEnabled ? hexAlpha(this.colors.onSurface, 0.38) :
                this.confirmContentColor.length > 0 ? this.confirmContentColor :
                  (this.confirmTonal ? this.colors.onSecondaryContainer : this.colors.onPrimary))
              .backgroundColor(sBg(this.confirmBg()))
              .drawModifier(shaped(CIRCLE, this.confirmBg(), undefined,
                this.confirmEnabled ? buttonShadow(0.5) : noShadow()))
              .height(40)
              .shadow(sShadow(this.confirmEnabled ? buttonShadow(0.5) : noShadow()))
              .enabled(this.confirmEnabled)
              .onClick(() => this.onConfirm())
          }
        }
        .width('100%')
        .justifyContent(this.centerButtons() ? FlexAlign.Center : FlexAlign.End)
      }
      // the platform dialog window: the screen width less 48 dp each side (315 of 411 dp on the Android phone),
      // AlertDialog's 280..560 dp
      .width(Math.max(280, Math.min(560, (AppStorage.get<number>('screenWidthVp') ?? 411) - 96)))
      .padding(24)
      .borderRadius(sRadius(corner(28)))
      .backgroundColor(sBg(this.colors.surfaceContainerHigh))
      .drawModifier(shaped(corner(28), this.colors.surfaceContainerHigh, undefined, containerShadow(16)))
      // alertDialogBorder autoElevation: 16 dp while "Containers" shadows are on and borders are off
      .shadow(sShadow(containerShadow(16)))
    }
    .width('100%')
    .height('100%')
  }
}
