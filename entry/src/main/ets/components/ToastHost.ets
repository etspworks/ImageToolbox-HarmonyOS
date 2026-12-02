import { appSettings } from '../common/Settings';
import { blendArgb, ColorScheme, hexAlpha } from '../common/Theme';
import { appToast, ToastData, ToastHostState } from '../common/Toast';
import { AppIcon } from './AppIcon';
import { display } from '@kit.ArkUI';
import { motion } from '../common/Container';

const THRESHOLD_PX = 300;

// Port of ToastHost + Toast (core/ui widget/other/ToastHost.kt): bottom centred card, inverse surface colours,
// optional icon in an icon container, swipe sideways to dismiss.
@ComponentV2
export struct ToastHost {
  state: ToastHostState = appToast;
  colors: ColorScheme = appSettings.colors;
  @Local offsetX: number = 0;
  @Local alphaV: number = 1;
  @Local sizeMin: number = 360;
  @Local navBar: number = 0;

  aboutToAppear(): void {
    try {
      const d = display.getDefaultDisplaySync();
      this.sizeMin = px2vp(Math.min(d.width, d.height));
    } catch (e) {
      this.sizeMin = 360;
    }
    this.navBar = AppStorage.get<number>('navBarHeight') ?? 0;
  }

  @Monitor('state.current')
  onToast(): void {
    // a new toast starts unswiped
    this.offsetX = 0;
    this.alphaV = 1;
  }

  @Builder
  ToastCard(data: ToastData) {
    Row() {
      if (data.icon.length > 0) {
        Stack() {
          AppIcon({ name: data.icon, color: this.colors.inverseOnSurface })
        }
        .width(32)
        .height(32)
        .borderRadius(10)
        .backgroundColor(blendArgb(blendArgb(this.colors.inverseSurface, this.colors.secondary, 0.5),
          this.colors.primaryContainer, 0.05))
        .margin({ right: 8 })
      }
      Text(data.message)
        .fontSize(12)
        .lineHeight(16)
        .fontColor(this.colors.inverseOnSurface)
        .textAlign(TextAlign.Center)
        // the card is at most 70 % of the short side: padding 2 x 16, icon 32 + 8
        .constraintSize({ maxWidth: this.sizeMin * 0.7 - 32 - (data.icon.length > 0 ? 40 : 0) })
    }
    .constraintSize({ minHeight: 48, maxWidth: this.sizeMin * 0.7 })
    .padding(16)
    .borderRadius(32)
    .backgroundColor(this.colors.inverseSurface)
    .border({ width: 1, color: hexAlpha(blendArgb(this.colors.outlineVariant, this.colors.inverseOnSurface, 0.3), 0.92) })
    .shadow(appSettings.bool('ALLOW_SHADOWS_INSTEAD_OF_BORDERS', true) ?
      { radius: 12, color: '#33000000', offsetY: 3 } : { radius: 0, color: Color.Transparent })
    .opacity(0.95 * this.alphaV)
    .translate({ x: this.offsetX })
    .gesture(PanGesture({ direction: PanDirection.Horizontal })
      .onActionUpdate((e: GestureEvent) => {
        this.offsetX = e.offsetX;
        const f = Math.min(1, Math.abs(vp2px(e.offsetX)) / THRESHOLD_PX);
        this.alphaV = 1 - 0.65 * f;
      })
      .onActionEnd(() => {
        if (Math.abs(vp2px(this.offsetX)) > THRESHOLD_PX) {
          this.state.dismiss();
        }
        this.getUIContext().animateTo({ duration: motion(250), curve: Curve.FastOutSlowIn }, () => {
          this.offsetX = 0;
          this.alphaV = 1;
        });
      }))
  }

  build() {
    Column() {
      if (this.state.current !== undefined) {
        Column() {
          this.ToastCard(this.state.current)
        }
        .padding({ bottom: this.sizeMin * 0.2 + this.navBar, left: 12, right: 12, top: 24 })
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(300) })
            .combine(TransitionEffect.translate({ y: 40 }))
            .combine(TransitionEffect.scale({ x: 0.8, y: 0.8, centerY: '100%' })))
      }
    }
    // only as large as the toast and pinned to the bottom: an idle full-screen host "covers" every PasteButton
    // (SecurityComponentCheckFail ... covered by another component)
    .width('100%')
    .position({ bottom: 0, left: 0 })
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
