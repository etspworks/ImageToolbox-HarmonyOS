import { vibrator } from '@kit.SensorServiceKit';
import { accessibility } from '@kit.AccessibilityKit';
import { appSettings } from './Settings';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import BuildProfile from 'BuildProfile';

// Port of EnhancedHapticFeedback / hapticsClickable: every click in the app vibrates with the
// VIBRATION_STRENGTH setting (0 = none, 1 = CONTEXT_CLICK -> soft preset, 2 = LONG_PRESS -> hard preset), skipped
// while a screen reader (touch exploration) is on. HarmonyOS reports every component click through the UIObserver
// 'willClick' event, so the taps don't each need to call it like the Compose modifiers do.
const K_VIBRATION = 'VIBRATION_STRENGTH';

function presetSupported(id: string): boolean {
  try {
    return vibrator.isSupportEffectSync(id);
  } catch (e) {
    return false;
  }
}

export function performHaptic(strength?: number): void {
  const s = strength ?? appSettings.num(K_VIBRATION, 1);
  if (s <= 0) {
    return;
  }
  try {
    if (accessibility.isScreenReaderOpenSync()) {
      return;
    }
  } catch (e) {
  }
  const id = s >= 2 ? 'haptic.effect.hard' : 'haptic.effect.soft';
  const attr: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
  const effect: vibrator.VibrateEffect = presetSupported(id) ?
    { type: 'preset', effectId: id, count: 1 } as vibrator.VibratePreset :
    { type: 'time', duration: s >= 2 ? 30 : 12 } as vibrator.VibrateTime;
  vibrator.startVibration(effect, attr).then(() => {
    if (BuildProfile.DEBUG) {
      hilog.warn(0x0000, 'Haptics', 'vibrated %{public}s', presetSupported(id) ? id : 'time');
    }
  }).catch((e: BusinessError) => {
    if (BuildProfile.DEBUG) {
      hilog.warn(0x0000, 'Haptics', 'vibration failed %{public}d %{public}s', e.code, e.message);
    }
  });
}

let registered = false;

export function registerClickHaptics(ui: UIContext): void {
  if (registered) {
    return;
  }
  registered = true;
  try {
    ui.getUIObserver().on('willClick', () => performHaptic());
  } catch (e) {
  }
}
