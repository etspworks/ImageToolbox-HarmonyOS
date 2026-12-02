import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { evalExpression } from '../common/Expressions';
import { showFailureToast } from '../common/Toast';
import { AlertOverlay } from './AlertOverlay';
import { AppIcon } from './AppIcon';
import { corner, sBg, sBorder, shaped, sRadius } from './Shapes';

// Outlined numeric text field with a label (RoundedTextField in the source). With `calculator` it is
// ResizeImageFieldImpl: while focused a Calculate button shows at the end; it opens CalculatorDialog
// (math expression, "Apply" evaluates it - the result goes in as an Int - errors show as a failure toast)
@ComponentV2
export struct NumField {
  @Param label: ResourceStr = '';
  @Param value: number = 0;
  @Param calculator: boolean = false;
  @Event onValue: (v: number) => void = () => {
  };
  @Local focused: boolean = false;
  @Local showCalc: boolean = false;
  @Local expr: string = '';
  colors: ColorScheme = appSettings.colors;

  applyCalc(): void {
    try {
      const v = evalExpression(this.expr);
      if (!Number.isFinite(v)) {
        throw new Error('Division by zero');
      }
      this.onValue(Math.trunc(v));
      this.showCalc = false;
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  @Builder
  CalcContent() {
    Column({ space: 4 }) {
      TextInput({ text: this.expr, placeholder: tr('math_expression') })
        .textAlign(TextAlign.Center)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .height(56)
        .maxLines(1)
        .borderRadius(12)
        .border({ width: 1, color: this.colors.outline })
        .backgroundColor(Color.Transparent)
        .defaultFocus(true)
        .onChange((v: string) => {
          this.expr = v.replace(/\s+/g, '');
        })
        .onSubmit(() => this.applyCalc())
      Text(tr('calculate_hint'))
        .fontSize(12)
        .fontColor(this.colors.onSurfaceVariant)
        .padding({ left: 16, right: 16 })
        .width('100%')
    }
    .width('100%')
  }

  @Builder
  CalcDialog() {
    AlertOverlay({
      icon: 'Outlined.Calculate',
      title: tr('calculate'),
      confirmText: tr('apply'),
      dismissText: tr('close'),
      onConfirm: () => this.applyCalc(),
      onDismissButton: () => {
        this.showCalc = false;
      },
      onDismiss: () => {
        this.showCalc = false;
      },
      content: () => {
        this.CalcContent()
      }
    })
  }

  build() {
    Row() {
      Column() {
        Text(this.label)
          .fontSize(12)
          .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
        TextInput({ text: this.value === 0 ? '' : `${this.value}` })
          .type(InputType.Number)
          .backgroundColor(Color.Transparent)
          .padding(0)
          .fontSize(18)
          .fontColor(this.colors.onSurface)
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onChange((v: string) => {
            const n = Number.parseInt(v);
            const nv = Number.isNaN(n) ? 0 : n;
            if (nv !== this.value) {
              this.onValue(nv);
            }
          })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.calculator && (this.focused || this.showCalc)) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Calculate', color: this.colors.onSurfaceVariant })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('calculate'))
        .transition(TransitionEffect.scale({ x: 0, y: 0 }).combine(TransitionEffect.OPACITY))
        .onClick(() => {
          this.expr = this.value === 0 ? '' : `${this.value}`;
          this.showCalc = true;
        })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 4, top: 8, bottom: 8 })
    .borderRadius(sRadius(corner(8)))
    .border(sBorder({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline }))
    .backgroundColor(sBg(this.colors.surfaceContainerHighest))
    .drawModifier(shaped(corner(8), this.colors.surfaceContainerHighest,
      { width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline }))
    .bindContentCover($$this.showCalc, this.CalcDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
