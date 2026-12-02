// Per tool page state shared with AppNav: "have changes" for the exit-without-saving dialog
// (source: component.haveChanges + ExitWithoutSavingDialog, setting ENABLE_TOOL_EXIT_CONFIRMATION)
@ObservedV2
export class ToolGuard {
  @Trace dirty: boolean = false;
  @Trace showExit: boolean = false;
}

const guards: ToolGuard[] = [];

export function pushGuard(): ToolGuard {
  const g = new ToolGuard();
  guards.push(g);
  return g;
}

export function popGuard(g: ToolGuard): void {
  const i = guards.indexOf(g);
  if (i >= 0) {
    guards.splice(i, 1);
  }
}

export function currentGuard(): ToolGuard | undefined {
  return guards.length > 0 ? guards[guards.length - 1] : undefined;
}

// In-screen overlays (sheets, dialogs) close on a back press before the screen does (Compose BackHandler of
// the source's sheets/dialogs): they register while shown; the newest one gets the back press.
const backHandlers: (() => void)[] = [];

export function pushBackHandler(h: () => void): void {
  backHandlers.push(h);
}

export function popBackHandler(h: () => void): void {
  const i = backHandlers.lastIndexOf(h);
  if (i >= 0) {
    backHandlers.splice(i, 1);
  }
}

// true when an overlay took the back press
export function handleOverlayBack(): boolean {
  if (backHandlers.length === 0) {
    return false;
  }
  backHandlers[backHandlers.length - 1]();
  return true;
}

// Tools call this when the user changed something that is not saved yet
export function markChanged(dirty: boolean = true): void {
  const g = currentGuard();
  if (g) {
    g.dirty = dirty;
  }
}
