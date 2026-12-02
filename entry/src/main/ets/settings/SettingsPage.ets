import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { SettingsSheet } from './SettingsSheet';
import { SettingsArgs } from '../help/HelpPage';
import { navTransitions } from '../common/Container';

@Builder
export function SettingsPageBuilder(name: string, param: Object) {
  SettingsPage({ targetSetting: (param as SettingsArgs | null)?.target ?? '' })
}

// Screen.Settings(targetSetting): the standalone settings screen (USE_FULLSCREEN_SETTINGS, help deep links)
@ComponentV2
export struct SettingsPage {
  @Param targetSetting: string = '';
  colors: ColorScheme = appSettings.colors;
  @Local navX: number = 0;

  build() {
    NavDestination() {
      SettingsSheet({
        standalone: true,
        targetSetting: this.targetSetting,
        onClose: () => {
          AppNav.stack.pop();
        },
        onNavigate: (route: string) => {
          AppNav.openRoute(route);
        }
      })
    }
    .hideTitleBar(true)
    .translate({ x: `${this.navX}%` })
    .customTransition((op: NavigationOperation, isEnter: boolean) =>
      navTransitions(op, isEnter, (x: number) => {
        this.navX = x;
      }))
    .backgroundColor(this.colors.surface)
  }
}
