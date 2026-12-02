// Modifier.container's border: settingsState.borderWidth (the "Border thickness" setting, <= 0 = none) in
// outlineVariant(luminance 0.1) = onSecondaryContainer at 10 % over the container
import { appSettings } from './Settings';
import { ColorScheme, hexAlpha } from './Theme';

export function borderWidthSetting(): number {
  return appSettings.num('borderWidth', -1);
}

export function containerBorder(c: ColorScheme, color?: string): BorderOptions {
  const w = borderWidthSetting();
  if (w <= 0) {
    return { width: 0 };
  }
  return { width: w, color: color ?? hexAlpha(c.onSecondaryContainer, 0.1) };
}

// MOTION_DURATION_SCALE (ComposeActivity's MotionDurationScale, 0..3, 1 = default): an animation length scaled by it
export function motion(ms: number): number {
  const s = appSettings.num('MOTION_DURATION_SCALE', 1);
  return Math.round(ms * (isNaN(s) ? 1 : Math.max(0, s)));
}

// a spring's response time (s) under the same scale; springs need a positive response, so 0 becomes a near-instant one
export function springResponse(seconds: number): number {
  return Math.max(0.001, motion(seconds * 1000) / 1000);
}

// Screen transitions under MOTION_DURATION_SCALE (the source's scale covers its screen slides too): at 1 the system
// transition stays; otherwise NavDestination.customTransition replays a slide with the scaled length. `setX` moves the
// destination (percent of its width): new screens come in from the right, the covered one shifts 30 % left.
export function navTransitions(op: NavigationOperation, isEnter: boolean,
  setX: (percent: number) => void): Array<NavDestinationTransition> | undefined {
  const s = appSettings.num('MOTION_DURATION_SCALE', 1);
  if (isNaN(s) || s === 1) {
    return undefined;
  }
  const d = motion(400);
  const out: Array<NavDestinationTransition> = [];
  if (op === NavigationOperation.PUSH) {
    if (isEnter) {
      setX(100);
      out.push({ duration: d, curve: Curve.FastOutSlowIn, event: () => setX(0) });
    } else {
      out.push({ duration: d, curve: Curve.FastOutSlowIn, event: () => setX(-30), onTransitionEnd: () => setX(0) });
    }
  } else if (op === NavigationOperation.POP) {
    if (isEnter) {
      setX(-30);
      out.push({ duration: d, curve: Curve.FastOutSlowIn, event: () => setX(0) });
    } else {
      out.push({ duration: d, curve: Curve.FastOutSlowIn, event: () => setX(100) });
    }
  } else {
    return undefined;
  }
  return out;
}

// FLING_TYPE (EnhancedFlingBehavior presets) as scroll friction: lower glides further, higher stops sooner
const FLING_FRICTIONS: number[] = [0.6, 0.45, 0.5, 0.5, 1.2, 0.4, 0.3, 0.9, 0.35, 0.6, 0.8, 1.5];

export function flingFriction(): number {
  const t = appSettings.num('FLING_TYPE', 0);
  return FLING_FRICTIONS[t] ?? FLING_FRICTIONS[0];
}

// Shadows settings group (DataStore keys of the source)
export const K_SH_CONTAINER = 'ALLOW_SHADOWS_INSTEAD_OF_BORDERS';
export const K_SH_APPBAR = 'DRAW_APPBAR_SHADOWS';
export const K_SH_BUTTON = 'DRAW_BUTTON_SHADOWS';
export const K_SH_FAB = 'DRAW_FAB_SHADOWS';
export const K_SH_SWITCH = 'DRAW_SWITCH_SHADOWS';

export function noShadow(): ShadowOptions {
  return { radius: 0, color: Color.Transparent };
}

// Material elevation (dp) as an ArkUI shadow: blur grows with the elevation, a small downward offset
export function elevationShadow(elevation: number): ShadowOptions {
  if (elevation <= 0) {
    return noShadow();
  }
  return { radius: elevation * 2.5, color: elevation >= 3 ? '#33000000' : '#26000000', offsetY: elevation * 0.6 };
}

// autoElevatedBorder / container(): the shadow only shows while borders are off
function elevated(key: string, elevation: number): ShadowOptions {
  if (borderWidthSetting() > 0 || !appSettings.bool(key, true)) {
    return noShadow();
  }
  return elevationShadow(elevation);
}

// standalone Modifier.container (1 dp) when "Containers" shadows are on
export function containerShadow(elevation: number = 1): ShadowOptions {
  return elevated(K_SH_CONTAINER, elevation);
}

// EnhancedFloatingActionButton autoElevation (default 1.5 dp)
export function fabShadow(elevation: number = 1.5): ShadowOptions {
  return elevated(K_SH_FAB, elevation);
}

export function buttonShadow(elevation: number = 1): ShadowOptions {
  return elevated(K_SH_BUTTON, elevation);
}

export function switchShadow(): ShadowOptions {
  return elevated(K_SH_SWITCH, 1);
}

// drawHorizontalStroke: app bar shadow (6 dp) while borders are off, else a border-width line
export function appBarShadow(): ShadowOptions {
  return elevated(K_SH_APPBAR, 6);
}
