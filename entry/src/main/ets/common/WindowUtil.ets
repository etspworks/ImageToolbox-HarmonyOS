import { appSettings } from './Settings';
import { common } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function withWindow(action: (w: window.Window) => void): void {
  window.getLastWindow(ctx()).then((w: window.Window) => {
    try {
      action(w);
    } catch (e) {
    }
  }).catch(() => {
  });
}

// screenListWithMaxBrightnessEnforcement: full brightness while such a tool is open
export function enforceBrightness(screenId: number): boolean {
  const ids = appSettings.getStr('SCREENS_WITH_BRIGHTNESS_ENFORCEMENT', '').split('/');
  if (ids.indexOf(`${screenId}`) < 0) {
    return false;
  }
  withWindow((w: window.Window) => {
    w.setWindowBrightness(1.0).catch(() => {
    });
  });
  return true;
}

export function releaseBrightness(): void {
  withWindow((w: window.Window) => {
    w.setWindowBrightness(-1).catch(() => {
    });
  });
}

// DrawLockScreenOrientation: with "Lock draw orientation" on, the window keeps its current orientation while a
// drawing screen is shown (Activity.lockOrientation), and gets its previous preferred orientation back after.
let lockedFrom: window.Orientation | undefined = undefined;
let lockDepth = 0;

export function lockDrawOrientation(): void {
  if (!appSettings.bool('LOCK_DRAW_ORIENTATION', false)) {
    return;
  }
  lockDepth++;
  if (lockDepth > 1) {
    return;
  }
  withWindow((w: window.Window) => {
    lockedFrom = w.getPreferredOrientation();
    w.setPreferredOrientation(window.Orientation.LOCKED).catch(() => {
    });
  });
}

export function unlockDrawOrientation(): void {
  if (lockDepth === 0) {
    return;
  }
  lockDepth--;
  if (lockDepth > 0) {
    return;
  }
  const back = lockedFrom ?? window.Orientation.UNSPECIFIED;
  lockedFrom = undefined;
  withWindow((w: window.Window) => {
    w.setPreferredOrientation(back).catch(() => {
    });
  });
}

// ComposeActivity.handleSystemBarsBehavior: Auto = status bar shown, navigation bar hidden in landscape;
// ShowAll; HideAll; HideNavigationBar; HideStatusBar
export function applySystemBars(): void {
  const v = appSettings.getNum('SYSTEM_BARS_VISIBILITY', 0);
  let landscape = false;
  try {
    const d = display.getDefaultDisplaySync();
    landscape = d.width > d.height;
  } catch (e) {
  }
  let status = true;
  let nav = true;
  if (v === 0) {
    nav = !landscape;
  } else if (v === 2) {
    status = false;
    nav = false;
  } else if (v === 3) {
    nav = false;
  } else if (v === 4) {
    status = false;
  }
  withWindow((w: window.Window) => {
    w.setSpecificSystemBarEnabled('status', status).catch(() => {
    });
    w.setSpecificSystemBarEnabled('navigationIndicator', nav).catch(() => {
    });
  });
}

// a black screen (the document scanner's crop screen: isAppearanceLightStatusBars = false): white icons
export function lightStatusBarContent(): void {
  withWindow((w: window.Window) => {
    w.setWindowSystemBarProperties({ statusBarContentColor: '#FFFFFFFF' }).catch(() => {
    });
  });
}

// light status bar icons on a dark theme (enableEdgeToEdge's SystemBarStyle.auto)
export function applyStatusBarContent(): void {
  withWindow((w: window.Window) => {
    w.setWindowSystemBarProperties({
      // useDarkIcons = if (dynamicColor) light else if (invert) dark else light
      statusBarContentColor: (appSettings.isInvertThemeColors && !appSettings.isDynamicColors ?
        !appSettings.isDark() : appSettings.isDark()) ? '#FFFFFFFF' : '#FF000000'
    }).catch(() => {
    });
  });
}
