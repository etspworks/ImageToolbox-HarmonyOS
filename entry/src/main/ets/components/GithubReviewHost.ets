import { notShowReviewAgain, reviewState, ReviewState } from '../common/Review';
import { tr } from '../common/Strings';
import { APP_GITHUB_LINK, openUrl } from '../settings/SettingsActions';
import { AlertOverlay } from './AlertOverlay';
import { ANDROID_PROJECT_LINKS_VISIBLE } from '../settings/SettingsModel';

// GithubReviewDialog (RootDialogs): star icon, "Rate App", Rate (opens the GitHub page, the dialog stays) and
// Close (secondaryContainer; also "not show again" once the button is shown)
@ComponentV2
export struct GithubReviewHost {
  @Local state: ReviewState = reviewState;

  build() {
    // Rate opens the Android project's GitHub page: not shown on HarmonyOS (ANDROID_PROJECT_LINKS_VISIBLE in
    // SettingsModel)
    if (this.state.visible && ANDROID_PROJECT_LINKS_VISIBLE) {
      AlertOverlay({
        icon: 'Rounded.Star',
        title: tr('rate_app'),
        text: tr('rate_app_sub'),
        confirmText: tr('rate'),
        dismissText: tr('close'),
        onConfirm: () => {
          openUrl(APP_GITHUB_LINK);
        },
        onDismissButton: () => {
          if (this.state.showNotShowAgainButton) {
            notShowReviewAgain();
          }
          this.state.visible = false;
        },
        onDismiss: () => {
          this.state.visible = false;
        }
      })
    }
  }
}
