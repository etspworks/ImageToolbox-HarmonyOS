import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { AlertOverlay } from './AlertOverlay';
import { ModalSheet } from './ModalSheet';
import { presetValues } from './PresetSelector';
import { corner } from './Shapes';

// SettingsManager.setPresets: kept only with more than 3 values, each 10..500, unique, largest first, "*"-joined
export function savePresets(list: number[]): void {
  if (list.length <= 3) {
    return;
  }
  const set = new Set<number>(list.map((v: number) => Math.max(10, Math.min(500, Math.round(v)))));
  const sorted = Array.from(set).sort((a: number, b: number) => b - a);
  appSettings.put('presets', sorted.join('*'));
}

// EditPresetsSheet (root dialogs): the preset chips (tap one to remove it) and an add chip that asks for a value
@ComponentV2
export struct EditPresetsSheet {
  @Event onDismiss: () => void = () => {
  };
  @Local adding: boolean = false;
  @Local value: string = '';
  colors: ColorScheme = appSettings.colors;

  @Builder
  Chips() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center, alignItems: ItemAlign.Center }) {
      ForEach(this.list(), (p: number) => {
        Text(`${p}`)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .constraintSize({ minWidth: 48 })
          .height(36)
          .padding({ left: 12, right: 12 })
          .textAlign(TextAlign.Center)
          .borderRadius(corner(12))
          .backgroundColor(this.colors.surfaceContainerHigh)
          .margin(4)
          .onClick(() => {
            savePresets(this.list().filter((x: number) => x !== p));
          })
      }, (p: number) => `${p}`)
      Stack() {
        AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSurface, iconSize: 20 })
      }
      .width(48)
      .height(36)
      .borderRadius(corner(12))
      .backgroundColor(this.colors.surfaceContainerHigh)
      .margin(4)
      .onClick(() => {
        this.value = '';
        this.adding = true;
      })
    }
    .width('100%')
    .padding(16)
  }

  @Builder
  AddContent() {
    TextInput({ text: this.value, placeholder: tr('enter_percent') })
      .type(InputType.Number)
      .textAlign(TextAlign.Center)
      .fontSize(16)
      .maxLength(3)
      .onChange((v: string) => {
        const digits = v.replace(/\D/g, '');
        const n = parseInt(digits, 10);
        this.value = digits.length === 0 || isNaN(n) ? '' : `${Math.min(500, n)}`;
      })
  }

  list(): number[] {
    appSettings.ver;
    return presetValues();
  }

  build() {
    Stack() {
      ModalSheet({
        titleIcon: 'Rounded.LabelPercent',
        title: tr('presets'),
        confirmText: tr('close'),
        onConfirm: () => this.onDismiss(),
        onDismiss: () => this.onDismiss(),
        content: () => {
          this.Chips()
        }
      })
      if (this.adding) {
        AlertOverlay({
          icon: 'Outlined.PhotoSizeSelectSmall',
          title: tr('presets'),
          confirmText: tr('add'),
          confirmTonal: true,
          confirmEnabled: this.value.length > 0,
          onConfirm: () => {
            const n = parseInt(this.value, 10);
            if (!isNaN(n)) {
              savePresets(this.list().concat([n]));
            }
            this.adding = false;
          },
          onDismiss: () => {
            this.adding = false;
          },
          content: () => {
            this.AddContent()
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
