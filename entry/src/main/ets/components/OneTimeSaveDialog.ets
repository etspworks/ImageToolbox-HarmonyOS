import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import {
  CUSTOM_NAME, forgetOneTimeLocation, OneTimeLocation, oneTimeLocations, OneTimeSaveState, oneTimeSaveState,
  OneTimeTarget
} from '../common/OneTimeSave';
import { AlertOverlay } from './AlertOverlay';
import { AppIcon } from './AppIcon';
import { AppSwitch } from './AppSwitch';
import { byIndex, sBg, shaped, sRadius } from './Shapes';

class LocationRow {
  uri: string = ''; // '' = the default target (system save dialog)
  title: string = '';
  subtitle: string = '';
  deletable: boolean = false;
}

const K_SAVE_FOLDER = 'saveFolder';

// uiPath: the folder's path below the storage root ("Download/Fusion")
function uiPath(uri: string): string {
  const d = decodeURIComponent(uri);
  const marker = '/currentUser/';
  const i = d.indexOf(marker);
  if (i >= 0) {
    return d.substring(i + marker.length);
  }
  return d.substring(d.lastIndexOf('/') + 1);
}

function dateText(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const dt = new Date(ms);
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
    'November', 'December'];
  const dd = dt.getDate() < 10 ? `0${dt.getDate()}` : `${dt.getDate()}`;
  return `${dd} ${months[dt.getMonth()]} ${dt.getFullYear()}`;
}

// OneTimeSaveLocationSelectionDialog: the folders saved into before, the default folder, "Add new folder", "Custom
// filename" and (with an original file) the overwrite / original folder / delete originals switches
@ComponentV2
export struct OneTimeSaveDialog {
  @Local temp: string = '';
  @Local selected: string = '';
  @Local revealed: string = '';
  @Local state: OneTimeSaveState = oneTimeSaveState;
  colors: ColorScheme = appSettings.colors;

  @Monitor('state.visible')
  onVisible(): void {
    if (this.state.visible) {
      const def = appSettings.getStr(K_SAVE_FOLDER, '');
      this.temp = def;
      this.selected = def;
      this.revealed = '';
    }
  }

  behavior(): string {
    appSettings.ver;
    return appSettings.getStr('FILENAME_BEHAVIOR', '');
  }

  canChoose(): boolean {
    appSettings.ver;
    return !oneTimeSaveState.hasOriginal ||
      (this.behavior() !== 'Overwrite' && !appSettings.getBool('SAVE_TO_ORIGINAL_FOLDER', false));
  }

  rows(): LocationRow[] {
    appSettings.ver;
    const def = appSettings.getStr(K_SAVE_FOLDER, '');
    const saved = oneTimeLocations();
    const uris: string[] = saved.map((l: OneTimeLocation) => l.uri);
    if (this.temp.length > 0) {
      uris.push(this.temp);
    }
    uris.push(def);
    const res: LocationRow[] = [];
    const seen = new Set<string>();
    for (const u of uris) {
      if (seen.has(u)) {
        continue;
      }
      seen.add(u);
      const r = new LocationRow();
      r.uri = u;
      r.title = u.length > 0 ? uiPath(u) : tr('default_folder');
      const l = saved.find((x: OneTimeLocation) => x.uri === u);
      if (u === def) {
        r.subtitle = tr('default_value');
      } else if (l !== undefined) {
        r.subtitle = `${dateText(l.date)} ${l.count > 0 ? `(${l.count})` : ''}`.trim();
      }
      r.deletable = l !== undefined;
      res.push(r);
    }
    return res;
  }

  async addFolder(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const res = await new picker.DocumentViewPicker(ctx).select(opts);
      if (res.length > 0) {
        this.temp = res[0];
        this.selected = res[0];
      }
    } catch (e) {
    }
  }

  isRevealed(uri: string): boolean {
    return this.revealed.length > 0 && this.revealed === uri;
  }

  close(): void {
    oneTimeSaveState.visible = false;
  }

  @Builder
  LocRow(r: LocationRow, i: number, size: number) {
    Row() {
      Row() {
        AppIcon({
          name: this.selected === r.uri ? 'Rounded.Folder' : 'Rounded.FolderOpen',
          color: this.colors.onSurface
        })
        Column() {
          Text(r.title)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          if (r.subtitle.length > 0) {
            Text(r.subtitle)
              .fontSize(12)
              .fontColor(this.colors.onSurfaceVariant)
              .margin({ top: 2 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 12, right: 8 })

        AppIcon({
          name: this.selected === r.uri ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
          color: this.selected === r.uri ? this.colors.primary : this.colors.onSurfaceVariant
        })
      }
      .layoutWeight(1)
      .padding(12)
      .borderRadius(sRadius(byIndex(i, size)))
      .backgroundColor(sBg(this.selected === r.uri ? this.colors.surface : this.colors.surfaceContainer))
      .drawModifier(shaped(byIndex(i, size), this.selected === r.uri ? this.colors.surface :
      this.colors.surfaceContainer))
      .opacity(this.canChoose() ? 1 : 0.5)
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => {
          if (r.deletable && this.canChoose()) {
            this.revealed = this.revealed === r.uri ? '' : r.uri;
          }
        }),
        TapGesture().onAction(() => {
          if (!this.canChoose()) {
            return;
          }
          this.revealed = '';
          if (r.uri.length > 0) {
            this.temp = r.uri;
          }
          this.selected = r.uri;
        })))

      // SwipeToReveal end content: delete the location
      if (this.isRevealed(r.uri)) {
        Stack() {
          AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
        }
        .width(56)
        .alignSelf(ItemAlign.Stretch)
        .margin({ left: 4 })
        .borderRadius(16)
        .backgroundColor(this.colors.errorContainer)
        .onClick(() => {
          forgetOneTimeLocation(r.uri);
          if (this.selected === r.uri) {
            this.selected = '';
            this.temp = '';
          }
          this.revealed = '';
        })
      }
    }
    .width('100%')
    .margin({ top: 2, bottom: 2 })
  }

  @Builder
  ActionRow(icon: string, title: string, subtitle: string, onTap: () => void) {
    Row() {
      AppIcon({ name: icon, color: this.colors.onSurface })
      Column() {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        if (subtitle.length > 0) {
          Text(subtitle).fontSize(12).fontColor(this.colors.onSurfaceVariant).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 12 })
    }
    .width('100%')
    .padding(12)
    .margin({ top: 2, bottom: 2 })
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainer)
    .opacity(this.canChoose() ? 1 : 0.5)
    .onClick(() => {
      if (this.canChoose()) {
        onTap();
      }
    })
  }

  @Builder
  SwitchRow(icon: string, title: string, subtitle: string, checked: boolean, enabled: boolean, onTap: () => void) {
    Row() {
      AppIcon({ name: icon, color: this.colors.onSurface })
      Column() {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(subtitle).fontSize(12).fontColor(this.colors.onSurfaceVariant).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 12, right: 8 })

      AppSwitch({ checked: checked, isEnabled: enabled })
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .padding(12)
    .margin({ top: 2, bottom: 2 })
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainer)
    .opacity(enabled ? 1 : 0.5)
    .onClick(() => {
      if (enabled) {
        onTap();
      }
    })
  }

  @Builder
  Content() {
    Scroll() {
      Column() {
        ForEach(this.rows(), (r: LocationRow, i: number) => {
          this.LocRow(r, i, this.rows().length + 1)
        }, (r: LocationRow) => `${r.uri}|${this.selected}|${this.revealed}|${r.subtitle}`)
        this.ActionRow('Outlined.CreateNewFolder', tr('add_new_folder'), '', () => {
          this.addFolder();
        })
        // filenameSelectionData == null when opened from Settings (no save to name)
        if (oneTimeSaveState.onSave !== undefined) {
          this.ActionRow('Outlined.FileRename', tr('custom_filename'), tr('custom_filename_sub'), () => {
            const save = oneTimeSaveState.onSave;
            this.close();
            OneTimeTarget.folder = CUSTOM_NAME;
            save?.();
          })
        }
        if (oneTimeSaveState.hasOriginal) {
          this.SwitchRow('Outlined.FileReplace', tr('overwrite_files'), tr('overwrite_files_sub_short'),
            this.behavior() === 'Overwrite',
            !appSettings.getBool('DELETE_ORIGINALS_AFTER_SAVE', false) &&
              !appSettings.getBool('SAVE_TO_ORIGINAL_FOLDER', false) &&
              (this.behavior() === 'Overwrite' || this.behavior() === ''), () => {
              appSettings.put('FILENAME_BEHAVIOR', this.behavior() === 'Overwrite' ? '' : 'Overwrite');
            })
          this.SwitchRow('Outlined.FolderOpen', tr('save_to_original_folder'), tr('save_to_original_folder_sub'),
            appSettings.getBool('SAVE_TO_ORIGINAL_FOLDER', false), this.behavior() !== 'Overwrite', () => {
              appSettings.put('SAVE_TO_ORIGINAL_FOLDER', !appSettings.getBool('SAVE_TO_ORIGINAL_FOLDER', false));
            })
          this.SwitchRow('Outlined.Delete', tr('delete_originals_after_save'), tr('delete_originals_after_save_sub'),
            appSettings.getBool('DELETE_ORIGINALS_AFTER_SAVE', false), this.behavior() !== 'Overwrite', () => {
              appSettings.put('DELETE_ORIGINALS_AFTER_SAVE',
                !appSettings.getBool('DELETE_ORIGINALS_AFTER_SAVE', false));
            })
        }
      }
      .width('100%')
    }
    .constraintSize({ maxHeight: 420 })
    .scrollBar(BarState.Off)
  }

  build() {
    if (this.state.visible) {
      AlertOverlay({
        icon: 'Outlined.SaveAs',
        title: tr('folder'),
        // onSaveRequest?.let { Save }: no Save button when opened from Settings
        confirmText: oneTimeSaveState.onSave !== undefined ? tr('save') : '',
        dismissText: tr('close'),
        onConfirm: () => {
          const save = oneTimeSaveState.onSave;
          if (save === undefined) {
            return;
          }
          const def = appSettings.getStr(K_SAVE_FOLDER, '');
          this.close();
          OneTimeTarget.folder = this.canChoose() && this.selected !== def ?
            (this.selected.length > 0 ? this.selected : CUSTOM_NAME) : '';
          save();
        },
        onDismissButton: () => this.close(),
        onDismiss: () => this.close(),
        content: () => {
          this.Content()
        }
      })
    }
  }
}
