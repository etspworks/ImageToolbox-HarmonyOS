import { appSettings } from '../common/Settings';
import { corner, sBg, shaped, sRadius } from './Shapes';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { AlertOverlay } from './AlertOverlay';
import { EnhancedSliderItem } from './EnhancedSliderItem';

// SettingsState.presets: PRESETS = "v*v*..." (default List(6) { 100 - it * 10 })
export function presetValues(): number[] {
  const raw = appSettings.str('presets', '');
  const list = raw.split('*').map((s: string) => parseInt(s, 10)).filter((n: number) => !Number.isNaN(n));
  return list.length > 0 ? list : [100, 90, 80, 70, 60, 50];
}

// PresetSelector(includeTelegramOption = false) for Preset.Percentage only: "Presets" with the info button, the
// percentage chips (and the text field when CAN_ENTER_PRESETS_BY_TEXT_FIELD), in a container
@ComponentV2
export struct PresetSelector {
  @Param value: number = 100;
  @Event onValueChange: (v: number) => void = () => {
  };
  @Local showInfo: boolean = false;
  colors: ColorScheme = appSettings.colors;

  @Builder
  InfoDialog() {
    Column() {
      if (this.showInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('presets'),
          text: tr('presets_sub'),
          confirmText: tr('ok'),
          confirmTonal: true,
          onConfirm: () => {
            this.showInfo = false;
          },
          onDismiss: () => {
            this.showInfo = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  // the card wraps its content and sits centred (Column with container(extraLarge), no fillMaxWidth); title
  // "Presets" + SupportingButton, then a LazyRow of EnhancedChips (8 dp apart, primary when selected)
  build() {
    Column() {
      Column() {
        Row() {
          Text(tr('presets'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Stack() {
            AppIcon({ name: 'Outlined.Info', color: this.colors.onSurfaceVariant, iconSize: 16 })
          }
          .width(22)
          .height(22)
          .borderRadius(11)
          .backgroundColor(this.colors.secondaryContainer)
          .margin({ left: 8 })
          .onClick(() => {
            this.showInfo = true;
          })
        }
        .margin({ top: 8, bottom: 8 })

        Scroll() {
          Row({ space: 8 }) {
            ForEach(presetValues(), (p: number) => {
              Text(`${p}`)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.value === p ? this.colors.onPrimary : this.colors.onSurface)
                .constraintSize({ minWidth: 36 })
                .height(36)
                .padding({ left: 4, right: 4 })
                .textAlign(TextAlign.Center)
                .borderRadius(sRadius(corner(12)))
                .backgroundColor(sBg(this.value === p ? this.colors.primary : this.colors.surfaceContainerHigh))
                .drawModifier(shaped(corner(12), this.value === p ? this.colors.primary : this.colors.surfaceContainerHigh))
                .onClick(() => this.onValueChange(p))
            }, (p: number) => `${p}`)
          }
          .padding({ left: 8, right: 8 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .margin({ bottom: 8 })

      if (appSettings.getBool('CAN_ENTER_PRESETS_BY_TEXT_FIELD', false)) {
        TextInput({
          text: this.value > 0 ? `${this.value}` : '',
          placeholder: tr('enter_percentage')
        })
          .type(InputType.Number)
          .onChange((v: string) => {
            const n = parseInt(v.replace(/\D/g, ''), 10);
            if (!Number.isNaN(n)) {
              this.onValueChange(Math.max(0, Math.min(500, n)));
            }
          })
          .margin({ left: 8, right: 8, bottom: 8 })
      }
      }
      .constraintSize({ maxWidth: '100%' })
      .padding(4)
      .borderRadius(sRadius(corner(24)))
      .backgroundColor(sBg(this.colors.surfaceContainerLow))
      .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .bindContentCover($$this.showInfo, this.InfoDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}

// QualitySelector for a format whose quality can change: EnhancedSliderItem (Quality / QualityHigh-Medium-Low
// icon, " %", 1..100) in a container
@ComponentV2
export struct QualitySelector {
  @Param value: number = 100;
  @Event onValueChange: (v: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      EnhancedSliderItem({
        value: this.value,
        title: tr('quality'),
        // isHighQuality / isMidQuality: above 4/5 and 2/5 of the 0..100 range
        icon: this.value > 80 ? 'Outlined.QualityHigh' :
          (this.value > 40 ?'Outlined.QualityMedium' : 'Outlined.QualityLow'),
        min: 1,
        max: 100,
        steps: 98,
        valueSuffix: ' %',
        decimals: 0,
        behaveAsContainer: false,
        containerColor: this.colors.surfaceContainerLow,
        onValue: (v: number) => this.onValueChange(Math.round(v))
      })
    }
    .width('100%')
    .padding({ bottom: 6 })
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
  }
}
