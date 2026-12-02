import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { containerBorder } from '../common/Container';
import { AlertOverlay } from '../components/AlertOverlay';
import { AppSwitch } from '../components/AppSwitch';
import { IconBox } from '../components/IconBox';
import { K_ALLOW_BETAS, K_SHOW_UPDATE_DIALOG } from './SettingsModel';
import { UPDATES_AVAILABLE } from '../common/Updates';

// Port of FirstLaunchSetupDialog (RootDialogs): shown once, when settingsState.isFirstLaunch(false)
// (appOpenCount <= 1); FOSS flavour -> "Attention" note (surfaceContainerHighest), then the "Check for updates"
// (ShapeDefaults.top) and "Allow betas" (ShapeDefaults.bottom, not a store build) switches; only "OK" closes it
// (onDismissRequest = {}).
@ComponentV2
export struct FirstLaunchDialog {
  @Local visible: boolean = false;
  @Local checkUpdates: boolean = false;
  @Local allowBetas: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.visible = appSettings.appOpenCount <= 1;
    this.checkUpdates = appSettings.getBool(K_SHOW_UPDATE_DIALOG, false);
    this.allowBetas = appSettings.getBool(K_ALLOW_BETAS, false);
  }

  build() {
    if (this.visible) {
      AlertOverlay({
        icon: 'Rounded.MobileArrowDown',
        title: tr('updates'),
        confirmText: tr('ok'),
        dismissOnScrim: false,
        onConfirm: () => {
          this.visible = false;
        },
        onDismiss: () => {
        },
        content: () => {
          this.Content()
        }
      })
    }
  }

  @Builder
  Content() {
    Scroll() {
      Column() {
        // PreferenceItem(attention, foss_update_checker_warning, Webhook, ShapeDefaults.default)
        Row() {
          IconBox({ name: 'Rounded.Webhook' })
          Column() {
            Text(tr('attention')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(tr('foss_update_checker_warning'))
              .fontSize(12)
              .fontColor(this.colors.onSurface)
              .opacity(0.5)
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 16 })
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerHighest)
        .margin({ bottom: 8 })

        this.SwitchRow('Rounded.ReleaseAlert', tr('check_updates'), tr('check_updates_sub'), () => this.checkUpdates,
          { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, () => {
            this.checkUpdates = !this.checkUpdates;
            appSettings.put(K_SHOW_UPDATE_DIALOG, this.checkUpdates);
          })
        this.SwitchRow('Rounded.Beta', tr('allow_betas'), tr('allow_betas_sub'), () => this.allowBetas,
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, () => {
            this.allowBetas = !this.allowBetas;
            appSettings.put(K_ALLOW_BETAS, this.allowBetas);
          })
      }
      .padding(2)
    }
    .constraintSize({ maxHeight: 420 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  // PreferenceRowSwitch
  @Builder
  SwitchRow(icon: string, title: string, subtitle: string, on: () => boolean, radius: BorderRadiuses,
    toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      // both rows are update switches: greyed out and inert on HarmonyOS, as Settings > Updates
      // (UPDATES_AVAILABLE in common/Updates.ets)
      AppSwitch({
        checked: on(), isEnabled: UPDATES_AVAILABLE, interactive: UPDATES_AVAILABLE, onChange: () => toggle()
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .margin({ top: radius.topLeft === 4 ? 4 : 0 })
    .opacity(UPDATES_AVAILABLE ? 1 : 0.5)
    .onClick(() => {
      if (UPDATES_AVAILABLE) {
        toggle();
      }
    })
  }
}
