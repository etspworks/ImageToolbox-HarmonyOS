// Port of core/ui widget/other/ToastHost.kt ToastHostState + AppToastHost
import { tr } from './Strings';
import { Logger } from './Logger';
import { showConfetti } from './Confetti';
import { requestReview } from './Review';

export const TOAST_SHORT = 3500;
export const TOAST_MEDIUM = 5000;
export const TOAST_LONG = 6500;

export class ToastData {
  message: string = '';
  icon: string = '';
  duration: number = TOAST_SHORT;
  id: number = 0;
}

@ObservedV2
export class ToastHostState {
  @Trace current: ToastData | undefined = undefined;
  // bumped when the same toast is shown again: its timeout restarts
  @Trace restartKey: number = 0;
  private queue: ToastData[] = [];
  private timer: number = -1;
  private nextId: number = 1;

  show(message: string, icon: string = '', duration: number = TOAST_SHORT): void {
    const cur = this.current;
    if (cur !== undefined && cur.message === message && cur.icon === icon) {
      this.restartKey++;
      this.schedule(cur);
      return;
    }
    const d = new ToastData();
    d.message = message;
    d.icon = icon;
    d.duration = duration;
    d.id = this.nextId++;
    if (cur === undefined) {
      this.current = d;
      this.schedule(d);
    } else {
      // Mutex: toasts are shown one after another
      this.queue.push(d);
    }
  }

  private schedule(d: ToastData): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
    }
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (this.current === d) {
        this.dismiss();
      }
    }, d.duration);
  }

  dismiss(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    this.current = undefined;
    const next = this.queue.shift();
    if (next !== undefined) {
      // let the exit animation of the previous toast run first
      setTimeout(() => {
        this.current = next;
        this.schedule(next);
      }, 300);
    }
  }
}

export const appToast: ToastHostState = new ToastHostState();

// AppToastHost.showToast
export function showToast(message: string, icon: string = '', duration: number = TOAST_SHORT): void {
  appToast.show(message, icon, duration);
}

export interface ToastOptions {
  message: string;
  duration?: number;
}

function startsWithTemplate(msg: string, key: string): boolean {
  const t = tr(key, '');
  const prefix = t.length > 12 ? t.substring(0, 12) : t;
  return prefix.length > 0 && msg.startsWith(prefix);
}

// Names the last save wrote over (FilenameBehavior.Overwrite): the next "saved" toast becomes the source's
// SaveResult(isOverwritten) text - saved_to_original(name) for one file, images_overwritten for several.
export class OverwriteResult {
  static names: string[] = [];
  // the output folder the last save went into ('' = the save dialog): the "saved" toast names it
  static folder: string = '';
  // the file name when one file went into that folder: "Saved to X folder with name Y" (saved_to)
  static fileName: string = '';
  // CopyToClipboardMode.Enabled.WithoutSaving: nothing was written, the result is SaveResult.Success("Copied")
  static copiedOnly: boolean = false;
}

// The tools' toasts go through this: the kind of message picks the icon/duration the source gives it
// (SaveResultHandler: Save + Long, Clipboard.copy: CopyAll, showFailureToast: Error + Medium).
export class toasts {
  static showToast(o: ToastOptions): void {
    const m = o.message;
    if (OverwriteResult.copiedOnly && (m === tr('saved_to_custom') || startsWithTemplate(m, 'saved_to_without_filename'))) {
      showSavedToast(m);
      return;
    }
    if (OverwriteResult.names.length > 0 && (m === tr('saved_to_custom') ||
      startsWithTemplate(m, 'saved_to_without_filename'))) {
      const names = OverwriteResult.names;
      OverwriteResult.names = [];
      showSavedToast(names.length === 1 ? tr('saved_to_original', names[0]) : tr('images_overwritten'));
      return;
    }
    if (OverwriteResult.folder.length > 0 && m === tr('saved_to_custom')) {
      const folder = OverwriteResult.folder;
      const fileName = OverwriteResult.fileName;
      OverwriteResult.folder = '';
      OverwriteResult.fileName = '';
      showSavedToast(fileName.length > 0 ? tr('saved_to', folder, fileName) : tr('saved_to_without_filename', folder));
      return;
    }
    if (m === tr('saved_to_custom') || startsWithTemplate(m, 'saved_to_without_filename') ||
      m === tr('settings_restored')) {
      showSavedToast(m);
    } else if (m === tr('values_reset')) {
      // ResetDialog: AppToastHost.showToast(values_reset, icon = Icons.Rounded.Done)
      appToast.show(m, 'Rounded.Done', o.duration ?? TOAST_SHORT);
    } else if (m === tr('copied') || m === tr('color_copied')) {
      showCopiedToast(m);
    } else if (m === tr('something_went_wrong') || startsWithTemplate(m, 'smth_went_wrong')) {
      showFailureToast(m);
    } else {
      appToast.show(m, '', o.duration ?? TOAST_SHORT);
    }
  }
}

// SaveResultHandler success: Save icon, Long
export function showSavedToast(message: string): void {
  if (OverwriteResult.copiedOnly) {
    OverwriteResult.copiedOnly = false;
    message = tr('copied');
  }
  appToast.show(message, 'Rounded.Save', TOAST_LONG);
  // SaveResultHandler: every successful save also shows the confetti and asks ReviewHandler.requestReview()
  showConfetti();
  requestReview();
}

// SaveResultHandler for a save whose folder is unknown (the system save dialog): saved_to_without_filename with an
// empty folder, i.e. "Saved to folder" (the gap left by the missing folder name closed). A known folder, overwritten
// files or copy-only saves keep the existing saved_to_custom rewrites above.
export function showSavedToFolderToast(): void {
  if (OverwriteResult.folder.length > 0 || OverwriteResult.names.length > 0 || OverwriteResult.copiedOnly) {
    toasts.showToast({ message: tr('saved_to_custom') });
    return;
  }
  showSavedToast(tr('saved_to_without_filename', '').replace(/\s{2,}/g, ' ').trim());
}

// Clipboard.copy(text, message, icon = Outlined.CopyAll). Android 13+ shows its own clipboard confirmation
// instead; HarmonyOS has none, so the app's toast is shown (as on Android < 13).
export function showCopiedToast(message: string, icon: string = 'Outlined.CopyAll'): void {
  appToast.show(message, icon, TOAST_SHORT);
}

// Thrown by the decoders when a file isn't a readable image (the source's EOFException / "Failed to create
// image decoder"): its message is the localized text, so a tool's "Something went wrong: <message>" toast is
// recognised below.
export class DecodeFailure extends Error {
  constructor() {
    super(tr('file_is_corrupted_or_unsupported'));
    this.name = 'DecodeFailure';
  }
}

class KnownFailure {
  message: string;
  icon: string;

  constructor(message: string, icon: string) {
    this.message = message;
    this.icon = icon;
  }
}

// ToastFailureResolver.knownFailure: a known error is shown with its own text and icon
function knownFailure(message: string): KnownFailure | undefined {
  const corrupted = tr('file_is_corrupted_or_unsupported');
  if (message.indexOf(corrupted) >= 0) {
    return new KnownFailure(corrupted, 'Rounded.BrokenImageAlt');
  }
  const m = message.toLowerCase();
  if (m.indexOf('no such file or directory') >= 0) {
    return new KnownFailure(tr('file_not_found'), 'Rounded.FileOpen');
  }
  if (m.indexOf('no space left') >= 0) {
    return new KnownFailure(tr('storage_is_full'), 'Rounded.DiscFull');
  }
  if (m.indexOf('permission denied') >= 0 || m.indexOf('operation not permitted') >= 0) {
    return new KnownFailure(tr('permission_not_granted'), 'Rounded.PolicyAlert');
  }
  if (m.indexOf('out of memory') >= 0) {
    return new KnownFailure(tr('oom_description'), 'Rounded.Memory');
  }
  return undefined;
}

// showFailureToast: Error icon, Medium duration, cancellations are not shown
export function showFailureToast(message: string, icon: string = ''): void {
  if (message.toLowerCase().indexOf('cancel') >= 0) {
    return;
  }
  Logger.log('AppToastHost', message, 'Error');
  const known = knownFailure(message);
  if (known !== undefined) {
    appToast.show(known.message, known.icon, TOAST_MEDIUM);
    return;
  }
  appToast.show(message, icon.length > 0 ? icon : 'Rounded.Error', TOAST_MEDIUM);
}
