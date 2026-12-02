import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { containerBorder, motion } from '../common/Container';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { ModalSheet } from './ModalSheet';
import { AlertOverlay } from './AlertOverlay';
import { shareUris, writeCache } from '../common/ImageCore';
import {
  BUILT_IN_PROFILES, BuiltInProfile, customProfiles, deleteProfile, ExportProfile, importProfileJson, PLATFORMS,
  platformIcon, platformIconSize, ProfileInfo, ProfilePreset, profileFileJson, profileFileName, profileSummary
} from '../common/ExportProfiles';

// ShapeDefaults.byIndex for a vertical group
function groupRadius(i: number, n: number): BorderRadiuses {
  const big = 16;
  const small = 4;
  if (n === 1) {
    return { topLeft: big, topRight: big, bottomLeft: big, bottomRight: big };
  }
  if (i === 0) {
    return { topLeft: big, topRight: big, bottomLeft: small, bottomRight: small };
  }
  if (i === n - 1) {
    return { topLeft: small, topRight: small, bottomLeft: big, bottomRight: big };
  }
  return { topLeft: small, topRight: small, bottomLeft: small, bottomRight: small };
}

// ImageExportProfileSelector's sheet: "Export profiles" with the built-in group (expandable, by platform), the
// "Save export profile" block (when the current settings are not a saved profile), the saved profiles (radio,
// summary, menu Export / Share, swipe left -> Delete with a confirmation), Import + Close
@ComponentV2
export struct ExportProfilesSheet {
  // the current settings and which profile they match ('' none, 'b:<id>' built-in, 'c:<name>' custom)
  @Param currentInfo: ProfileInfo = new ProfileInfo();
  @Param currentPreset: ProfilePreset = new ProfilePreset();
  @Param selectedKey: string = '';
  @Event onApply: (profile: ExportProfile, key: string) => void = () => {
  };
  @Event onSave: (name: string) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Event onDeleted: (name: string) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local builtInExpanded: boolean = false;
  @Local name: string = '';
  @Local menuFor: string = '';
  @Local revealed: string = '';
  @Local toDelete: ExportProfile | undefined = undefined;

  profiles(): ExportProfile[] {
    appSettings.str('PRESETS_KEY', '');
    return customProfiles();
  }

  ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  showAddBlock(): boolean {
    return !this.selectedKey.startsWith('c:') && !this.selectedKey.startsWith('b:');
  }

  async importProfile(): Promise<void> {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    try {
      const r = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (r.length === 0) {
        return;
      }
      const f = fs.openSync(r[0], fs.OpenMode.READ_ONLY);
      const st = fs.statSync(f.fd);
      const buf = new ArrayBuffer(st.size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
      importProfileJson(text);
    } catch (e) {
      // cancelled or unreadable
    }
  }

  async exportProfile(p: ExportProfile): Promise<void> {
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = [profileFileName(p)];
    try {
      const r = await new picker.DocumentViewPicker(this.ctx()).save(opts);
      if (r.length === 0) {
        return;
      }
      const data = new util.TextEncoder().encodeInto(profileFileJson(p));
      const f = fs.openSync(r[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, data.buffer);
      fs.closeSync(f);
    } catch (e) {
      // cancelled
    }
  }

  async shareProfile(p: ExportProfile): Promise<void> {
    const data = new util.TextEncoder().encodeInto(profileFileJson(p));
    const ab = new ArrayBuffer(data.length);
    new Uint8Array(ab).set(data);
    const uri = writeCache(this.ctx(), profileFileName(p), ab);
    await shareUris(this.ctx(), [uri], 'application/octet-stream');
  }

  @Builder
  Radio(selected: boolean, color: string) {
    AppIcon({
      name: selected ? 'Rounded.RadioButtonChecked' : 'Rounded.RadioButtonUnchecked',
      color: color
    })
  }

  @Builder
  BuiltInItem(item: BuiltInProfile, i: number, n: number) {
    Row() {
      this.Radio(this.selectedKey === `b:${item.id}`,
        this.selectedKey === `b:${item.id}` ? this.colors.onPrimaryContainer : this.colors.onSurface)
      Column({ space: 2 }) {
        Text(tr(item.titleKey))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selectedKey === `b:${item.id}` ? this.colors.onPrimaryContainer : this.colors.onSurface)
        Text(profileSummary(item.profile.info, item.profile.preset))
          .fontSize(12)
          .fontColor(hexAlpha(this.selectedKey === `b:${item.id}` ? this.colors.onPrimaryContainer :
          this.colors.onSurface, 0.5))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(groupRadius(i, n))
    .backgroundColor(this.selectedKey === `b:${item.id}` ? this.colors.primaryContainer :
    this.colors.surfaceContainerLow)
    .onClick(() => this.onApply(item.profile, `b:${item.id}`))
  }

  @Builder
  BuiltInGroup() {
    Column() {
      Row() {
        IconBox({ name: 'Outlined.Build' })
        Column({ space: 2 }) {
          Text(tr('built_in_export_profiles'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(`${BUILT_IN_PROFILES.length}`)
            .fontSize(12)
            .fontColor(hexAlpha(this.colors.onSurface, 0.5))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })
        AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
          .rotate({ angle: this.builtInExpanded ? 180 : 0 })
          .animation({ duration: motion(200) })
      }
      .width('100%')
      .padding(16)
      .onClick(() => {
        this.builtInExpanded = !this.builtInExpanded;
      })

      if (this.builtInExpanded) {
        Column({ space: 4 }) {
          ForEach(PLATFORMS, (platform: string) => {
            Row() {
              // TitleItem: the icon in its shape container
              Stack() {
                AppIcon({ name: platformIcon(platform), color: this.colors.onSurface,
                  iconSize: platformIconSize(platform) })
              }
              .width(40)
              .height(40)
              .borderRadius(12)
              .backgroundColor(this.colors.surfaceContainerHigh)
              Text(platform)
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .margin({ left: 12 })
            }
            .padding({ left: 4, right: 4, top: 8, bottom: 8 })
            .width('100%')
            Column({ space: 4 }) {
              ForEach(BUILT_IN_PROFILES.filter((b: BuiltInProfile) => b.platform === platform),
                (b: BuiltInProfile, i: number) => {
                  this.BuiltInItem(b, i, BUILT_IN_PROFILES.filter((x: BuiltInProfile) => x.platform === platform)
                    .length)
                }, (b: BuiltInProfile) => b.id + (this.selectedKey === `b:${b.id}` ? 's' : ''))
            }
          }, (platform: string) => platform + this.selectedKey)
        }
        .padding({ left: 12, right: 12, top: 8, bottom: 12 })
        .margin({ left: 10, right: 10, bottom: 2 })
        .borderRadius(20)
        .backgroundColor(this.colors.surface)
      }
    }
    .width('100%')
    .borderRadius(24)
    .border(containerBorder(this.colors))
    // container() inside a sheet: surfaceContainer
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  AddBlock() {
    Column() {
      Row() {
        IconBox({ name: 'Outlined.Loyalty' })
        Column({ space: 2 }) {
          Text(tr('save_export_profile'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(profileSummary(this.currentInfo, this.currentPreset))
            .fontSize(12)
            .fontColor(hexAlpha(this.colors.onSurface, 0.5))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })
      }
      .width('100%')
      Row() {
        TextInput({ text: this.name, placeholder: tr('name') })
          .layoutWeight(1)
          .height(56)
          .fontSize(16)
          .backgroundColor(Color.Transparent)
          .placeholderColor(hexAlpha(this.colors.onSurface, 0.5))
          .maxLines(1)
          .onChange((v: string) => {
            this.name = v;
          })
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Save', color: this.name.trim().length > 0 ? this.colors.onSurface :
          hexAlpha(this.colors.onSurface, 0.38) })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .enabled(this.name.trim().length > 0)
        .accessibilityText(tr('save'))
        .onClick(() => {
          this.onSave(this.name);
          this.name = '';
        })
      }
      .width('100%')
      .margin({ top: 12 })
      .padding({ left: 8, right: 4 })
      .borderRadius(16)
      .border({ width: 1, color: hexAlpha(this.colors.outline, 0.6) })
      .backgroundColor(Color.Transparent)
    }
    .width('100%')
    .padding(12)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  CustomItem(p: ExportProfile, i: number, n: number) {
    Stack({ alignContent: Alignment.End }) {
      Row() {
        this.Radio(this.selectedKey === `c:${p.name}`,
          this.selectedKey === `c:${p.name}` ? this.colors.onPrimaryContainer : this.colors.onSurface)
        Column({ space: 2 }) {
          Text(p.name)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.selectedKey === `c:${p.name}` ? this.colors.onPrimaryContainer : this.colors.onSurface)
          Text(profileSummary(p.info, p.preset))
            .fontSize(12)
            .fontColor(hexAlpha(this.selectedKey === `c:${p.name}` ? this.colors.onPrimaryContainer :
            this.colors.onSurface, 0.5))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.MoreVert', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .margin({ right: -8 })
        .bindMenu(this.menuFor === p.name, this.ItemMenu(p), {
          backgroundColor: this.colors.surfaceContainerHigh,
          backgroundBlurStyle: BlurStyle.NONE,
          onDisappear: () => {
            this.menuFor = '';
          }
        })
        .onClick(() => {
          this.menuFor = p.name;
        })
      }
      .width('100%')
      .padding(16)
      .borderRadius(groupRadius(i, n))
      .border(containerBorder(this.colors))
      .backgroundColor(this.selectedKey === `c:${p.name}` ? this.colors.primaryContainer :
      this.colors.surfaceContainerLow)
      .translate({ x: this.revealed === p.name ? -88 : 0 })
      .animation({ duration: motion(200) })
      .onClick(() => {
        this.revealed = '';
        this.onApply(p, `c:${p.name}`);
      })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 8 })
        .onActionEnd((e: GestureEvent) => {
          this.revealed = e.offsetX < -40 ? p.name : '';
        }))
    }
    .width('100%')
    // revealedContentEnd: errorContainer with the delete icon, sized to the item (a tap on the uncovered end
    // reaches the Stack, the item itself handles its own taps)
    .background(this.DeleteBg(p, i, n))
    .accessibilityText(this.revealed === p.name ? tr('delete') : '')
    .onClick(() => {
      if (this.revealed === p.name) {
        this.revealed = '';
        this.toDelete = p;
      }
    })
  }

  @Builder
  DeleteBg(p: ExportProfile, i: number, n: number) {
    Row() {
      AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .padding({ right: 24 })
    .borderRadius(groupRadius(i, n))
    .backgroundColor(this.colors.errorContainer)
    .visibility(this.revealed === p.name ? Visibility.Visible : Visibility.Hidden)
  }

  @Builder
  ItemMenu(p: ExportProfile) {
    Column({ space: 4 }) {
      Button() {
        Row() {
          AppIcon({ name: 'Outlined.DownloadFile', color: this.colors.onPrimary })
          Text(tr('export')).fontColor(this.colors.onPrimary).margin({ left: 8 })
        }
      }
      .width('100%')
      .height(44)
      .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
      .backgroundColor(this.colors.primary)
      .onClick(() => {
        this.menuFor = '';
        this.exportProfile(p);
      })
      Button() {
        Row() {
          AppIcon({ name: 'Outlined.Share', color: this.colors.onSecondary })
          Text(tr('share')).fontColor(this.colors.onSecondary).margin({ left: 8 })
        }
      }
      .width('100%')
      .height(44)
      .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
      .backgroundColor(this.colors.secondary)
      .onClick(() => {
        this.menuFor = '';
        this.shareProfile(p);
      })
    }
    .padding(8)
    .width(180)
  }

  @Builder
  Content() {
    Column({ space: 4 }) {
      this.BuiltInGroup()
      if (this.showAddBlock()) {
        Column() {
          this.AddBlock()
        }
        .margin({ top: 8, bottom: 4 })
      }
      ForEach(this.profiles(), (p: ExportProfile, i: number) => {
        this.CustomItem(p, i, this.profiles().length)
      }, (p: ExportProfile) => p.name + (this.selectedKey === `c:${p.name}` ? 's' : '') + this.revealed +
      this.menuFor)
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  @Builder
  Actions() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: 'Outlined.UploadFile', color: this.colors.onSecondaryContainer })
    }
    .width(44)
    .height(44)
    .margin({ right: 8 })
    .backgroundColor(this.colors.secondaryContainer)
    .accessibilityText(tr('import_word'))
    .onClick(() => {
      this.importProfile();
    })
  }

  build() {
    Stack() {
      ModalSheet({
        titleIcon: 'Rounded.Loyalty',
        title: tr('export_profiles'),
        confirmText: tr('close'),
        onConfirm: () => this.onDismiss(),
        onDismiss: () => this.onDismiss(),
        maxContentHeight: 640,
        content: () => {
          this.Content()
        },
        actions: () => {
          this.Actions()
        }
      })
      if (this.toDelete !== undefined) {
        AlertOverlay({
          icon: 'Outlined.Delete',
          title: tr('delete_export_profile'),
          text: tr('delete_export_profile_sub', this.toDelete.name),
          confirmText: tr('confirm'),
          dismissText: tr('cancel'),
          onConfirm: () => {
            const p = this.toDelete;
            this.toDelete = undefined;
            if (p !== undefined) {
              deleteProfile(p);
              this.onDeleted(p.name);
            }
          },
          onDismissButton: () => {
            this.toDelete = undefined;
          },
          onDismiss: () => {
            this.toDelete = undefined;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
