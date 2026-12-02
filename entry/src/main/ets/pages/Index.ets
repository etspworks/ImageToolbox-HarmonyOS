import { appSettings, SettingsState } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { MainScreen, mainUi } from '../main/MainScreen';
import { AppNav } from '../common/Nav';
import { handleOverlayBack } from '../common/ToolGuard';
import { ToastHost } from '../components/ToastHost';
import { ConfettiHost } from '../components/ConfettiHost';
import { OneTimeSaveDialog } from '../components/OneTimeSaveDialog';
import { SkippedImagesSheetHost } from '../components/SkippedImagesHost';
import { FolderLoadingHost } from '../components/FolderLoadingHost';
import { GithubReviewHost } from '../components/GithubReviewHost';
import { refreshEmojiColor, refreshWallpaperColor } from '../common/ContentColors';

@Entry
@ComponentV2
struct Index {
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    // useEmojiAsPrimaryColor: the theme follows the emoji's colour
    appSettings.refreshEmojiTheme = () => {
      refreshEmojiColor();
    };
    setTimeout(() => refreshEmojiColor(), 500);
    refreshWallpaperColor();
  }

  onBackPress(): boolean | void {
    // sheets / dialogs open on the main screen or in the settings drawer close first
    if (AppNav.stack.size() === 0 && handleOverlayBack()) {
      return true;
    }
    if (AppNav.stack.size() === 0 && mainUi.showSettings) {
      mainUi.showSettings = false;
      return true;
    }
    return false;
  }

  build() {
    Stack() {
      Navigation(AppNav.stack) {
        MainScreen()
      }
      .hideTitleBar(true)
      .hideToolBar(true)
      .hideBackButton(true)
      .mode(NavigationMode.Stack)
      .backgroundColor(this.colors.background)
      .width('100%')
      .height('100%')

      // ConfettiHost + AppToastHost: above every screen
      // OneTimeSaveLocationSelectionDialog (long press on a save button)
      OneTimeSaveDialog()
      // SkippedImagesSheetHost (AppSkippedImagesHost)
      SkippedImagesSheetHost()
      // FolderImagePickerLoadingDialog (picking a folder of images)
      FolderLoadingHost()
      // GithubReviewDialog (ReviewHandler after saves)
      GithubReviewHost()
      ConfettiHost()
      ToastHost()
    }
    .width('100%')
    .height('100%')
  }
}
