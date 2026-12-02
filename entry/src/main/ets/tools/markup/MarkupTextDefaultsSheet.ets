// MarkupLayerTextDefaultsSettingItem's sheet: decorations in the title, alignment, font, font scale, colours, text
// geometry, shadow and outline; every change is stored at once (MARKUP_LAYER_TEXT_DEFAULTS, the source's JSON).
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import { AppIcon } from '../../components/AppIcon';
import { ModalSheet } from '../../components/ModalSheet';
import { K_MARKUP_TEXT_DEFAULTS } from '../../settings/SettingsModel';
import {
  DECORATION_ICONS, LayerType, parseTextDefaults, textDefaultsToType, typeToTextDefaults
} from '../../common/markup/MarkupModel';
import { TextTypeSection } from './MarkupEditSheet';

@ComponentV2
export struct MarkupTextDefaultsSheet {
  @Event onDismiss: () => void = () => {
  };
  @Local type: LayerType = textDefaultsToType(parseTextDefaults(appSettings.str(K_MARKUP_TEXT_DEFAULTS, '')), 'Text');
  colors: ColorScheme = appSettings.colors;

  update(t: LayerType): void {
    this.type = t;
    appSettings.put(K_MARKUP_TEXT_DEFAULTS, JSON.stringify(typeToTextDefaults(t)));
  }

  @Builder
  Leading() {
    Row({ space: 4 }) {
      ForEach(DECORATION_ICONS, (icon: string, i: number) => {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: icon, color: this.type.has(i) ? this.colors.onSecondaryContainer : this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(this.type.has(i) ? this.colors.secondaryContainer : this.colors.surface)
        .onClick(() => {
          const t = this.type.copy();
          t.decorations = t.has(i) ? t.decorations.filter((d: number) => d !== i) : t.decorations.concat([i]);
          this.update(t);
        })
      }, (icon: string, i: number) => `${i}-${this.type.has(i)}`)
    }
  }

  @Builder
  Content() {
    Column() {
      TextTypeSection({
        type: this.type,
        withTextField: false,
        onChange: (t: LayerType) => this.update(t)
      })
    }
    .padding(16)
  }

  build() {
    ModalSheet({
      confirmText: tr('close'),
      maxContentHeight: 680,
      onConfirm: () => this.onDismiss(),
      onDismiss: () => this.onDismiss(),
      content: () => {
        this.Content()
      },
      leading: () => {
        this.Leading()
      }
    })
  }
}
