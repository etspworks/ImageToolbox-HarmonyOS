import { appSettings } from './Settings';

// OneTimeSaveLocation: "uri\ndate\ncount", the list joined with ", " (ONE_TIME_SAVE_LOCATIONS)
export class OneTimeLocation {
  uri: string = '';
  date: number = 0;
  count: number = 0;
}

const K_LOCATIONS = 'ONE_TIME_SAVE_LOCATIONS';

export function oneTimeLocations(): OneTimeLocation[] {
  appSettings.ver;
  const raw = appSettings.getStr(K_LOCATIONS, '');
  if (raw.length === 0) {
    return [];
  }
  const res: OneTimeLocation[] = [];
  for (const s of raw.split(', ')) {
    const p = s.split('\n');
    if (p.length === 0 || p[0].length === 0) {
      continue;
    }
    const l = new OneTimeLocation();
    l.uri = p[0];
    l.date = p.length > 1 ? (parseInt(p[1], 10) || 0) : 0;
    l.count = p.length > 2 ? (parseInt(p[2], 10) || 0) : 0;
    res.push(l);
  }
  return res;
}

// setOneTimeSaveLocations: entries with a uri and a date, one per uri
export function setOneTimeLocations(list: OneTimeLocation[]): void {
  const seen = new Set<string>();
  const parts: string[] = [];
  for (const l of list) {
    if (l.uri.length === 0 || l.date <= 0 || seen.has(l.uri)) {
      continue;
    }
    seen.add(l.uri);
    parts.push(`${l.uri}\n${l.date}\n${l.count}`);
  }
  appSettings.put(K_LOCATIONS, parts.join(', '));
}

// a successful save into a one-time location: date = now, count + 1
export function recordOneTimeLocation(uri: string): void {
  const list = oneTimeLocations();
  const cur = list.find((l: OneTimeLocation) => l.uri === uri);
  const rest = list.filter((l: OneTimeLocation) => l.uri !== uri);
  const l = new OneTimeLocation();
  l.uri = uri;
  l.date = Date.now();
  l.count = (cur?.count ?? 0) + 1;
  rest.push(l);
  setOneTimeLocations(rest);
}

export function forgetOneTimeLocation(uri: string): void {
  setOneTimeLocations(oneTimeLocations().filter((l: OneTimeLocation) => l.uri !== uri));
}

// the save that follows the dialog: a folder uri, CUSTOM_NAME (the system save dialog, where the name can be
// changed) or '' (the normal target); read once by the savers
export const CUSTOM_NAME = 'custom-filename';

export class OneTimeTarget {
  static folder: string = '';

  static take(): string {
    const f = OneTimeTarget.folder;
    OneTimeTarget.folder = '';
    return f;
  }
}

// OneTimeSaveLocationSelectionDialog state (shown by OneTimeSaveDialog in Index, above every screen)
@ObservedV2
export class OneTimeSaveState {
  @Trace visible: boolean = false;
  hasOriginal: boolean = true;
  // undefined = opened from Settings (onSaveRequest = null): manage the locations only, no Save / Custom filename
  onSave?: () => void = undefined;
}

export const oneTimeSaveState: OneTimeSaveState = new OneTimeSaveState();

// long press on a tool's save button
export function openOneTimeSave(onSave: () => void, hasOriginal: boolean = true): void {
  oneTimeSaveState.onSave = onSave;
  oneTimeSaveState.hasOriginal = hasOriginal;
  oneTimeSaveState.visible = true;
}

// OneTimeSaveLocationSettingItem: the same dialog from Settings > Folder, with onSaveRequest = null and
// hasOriginalUri = false (the folder list and "Add new folder", only a Close button)
export function openOneTimeSaveManager(): void {
  oneTimeSaveState.onSave = undefined;
  oneTimeSaveState.hasOriginal = false;
  oneTimeSaveState.visible = true;
}
