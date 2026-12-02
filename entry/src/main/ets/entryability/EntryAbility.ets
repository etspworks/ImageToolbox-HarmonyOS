import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { display, KeyboardAvoidMode, window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import { initIcons } from '../common/Icons';
import { initEmoji } from '../common/Emoji';
import { initLottieEmoji } from '../common/LottieEmoji';
import { currentLanguageTag, initStrings, loadLanguage } from '../common/Strings';
import { APP_VERSION, clearCacheIfNeeded, VERSION_CODE } from '../settings/SettingsActions';
import { Logger } from '../common/Logger';
import { registerAppFonts } from '../common/AppFont';
import { errorManager } from '@kit.AbilityKit';
import { applyStatusBarContent, applySystemBars } from '../common/WindowUtil';
import { handleWant } from '../common/Incoming';
import { registerClickHaptics } from '../common/Haptics';
import { CrashInfo, crashInfoOf, crashInfoOfMessage, setCurrentCrash } from '../common/Crash';
import BuildProfile from 'BuildProfile';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, 'App', 'onCreate');
    AppStorage.setOrCreate('abilityContext', this.context);
    initIcons(this.context);
    initEmoji(this.context);
    initLottieEmoji(this.context);
    initStrings(this.context);
    Logger.init(this.context, APP_VERSION, VERSION_CODE);
    // GlobalExceptionHandler: an uncaught error is logged (FATAL_EXCEPTION) and the crash screen replaces the app.
    // The observer keeps the process alive, so the window's content is swapped for pages/CrashPage.
    try {
      errorManager.on('error', {
        onUnhandledException: (msg: string) => {
          Logger.log('UncaughtException', msg, 'Error');
          // onException (with the Error itself) normally follows; the text is the fallback
          setTimeout(() => this.showCrash(crashInfoOfMessage(msg)), 50);
        },
        onException: (err: Error) => {
          this.showCrash(crashInfoOf(err.name ?? 'Error', err.message ?? '', err.stack ?? ''));
        }
      });
    } catch (e) {
    }
    Logger.log('handleDeeplinks', `Want { action=${want.action ?? ''} uri=${want.uri ?? ''} }`);
    this.pendingWant = want;
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    loadLanguage(currentLanguageTag());
    appSettings.systemDark = newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    appSettings.applyTheme();
    applyStatusBarContent();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.stage = windowStage;
    appSettings.load(this.context).then(() => {
      appSettings.incrementOpenCount();
      clearCacheIfNeeded();
      const win = windowStage.getMainWindowSync();
      try {
        win.setWindowLayoutFullScreen(true);
        const avoid = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
        const nav = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
        const density = display.getDefaultDisplaySync().densityPixels;
        AppStorage.setOrCreate('statusBarHeight', avoid.topRect.height / density);
        AppStorage.setOrCreate('navBarHeight', nav.bottomRect.height / density);
        AppStorage.setOrCreate('screenHeightVp', display.getDefaultDisplaySync().height / density);
        AppStorage.setOrCreate('screenWidthVp', display.getDefaultDisplaySync().width / density);
      } catch (e) {
        hilog.error(0x0000, 'App', 'window setup failed');
      }
      applySystemBars();
      applyStatusBarContent();
      if (appSettings.getBool('SECURE_MODE', false)) {
        win.setWindowPrivacyMode(true).catch(() => {
        });
      }
      windowStage.loadContent('pages/Index', (err: BusinessError) => {
        if (err.code) {
          hilog.error(0x0000, 'App', 'loadContent failed, code: %{public}d', err.code);
          return;
        }
        // ChangeFont: the app font (and every font for its preview in the font sheet)
        registerAppFonts(windowStage.getMainWindowSync().getUIContext());
        // hapticsClickable: vibration on every tap (VIBRATION_STRENGTH)
        registerClickHaptics(windowStage.getMainWindowSync().getUIContext());
        // the activity uses adjustResize: the keyboard shrinks the screen instead of pushing it up
        try {
          windowStage.getMainWindowSync().getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
        } catch (e) {
          hilog.error(0x0000, 'App', 'setKeyboardAvoidMode failed');
        }
        // cold start with a file / share: handleDeeplinks once the root is shown
        const w = this.pendingWant;
        this.pendingWant = undefined;
        if (w) {
          this.maybeTestCrash(w);
          setTimeout(() => handleWant(w), 300);
        }
      });
    });
  }

  private pendingWant: Want | undefined = undefined;
  private stage: window.WindowStage | undefined = undefined;
  private crashShown: boolean = false;

  private showCrash(info: CrashInfo): void {
    if (this.crashShown || this.stage === undefined) {
      return;
    }
    this.crashShown = true;
    Logger.log('FATAL_EXCEPTION', info.stackTrace, 'Error');
    setCurrentCrash(info);
    this.stage.loadContent('pages/CrashPage', (err: BusinessError) => {
      if (err.code) {
        hilog.error(0x0000, 'App', 'crash screen failed, code: %{public}d', err.code);
      }
    });
  }

  // a debug build started with --bool crash_test true throws once the main screen is up (to see the crash screen)
  private maybeTestCrash(want: Want): void {
    if (BuildProfile.DEBUG && want.parameters?.['crash_test'] === true) {
      setTimeout(() => {
        throw new Error('Crash screen test');
      }, 1000);
    }
  }

  // singleTop: a new file / share while running
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.maybeTestCrash(want);
    handleWant(want);
  }
}
