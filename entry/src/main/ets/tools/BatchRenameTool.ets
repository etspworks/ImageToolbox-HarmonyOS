import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import { containerBorder, fabShadow } from '../common/Container';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { IconBox } from '../components/IconBox';
import { ModalSheet } from '../components/ModalSheet';
import { DataSelector } from '../components/DataSelector';
import { byIndex } from '../components/Shapes';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { FilenamePatternContent } from '../components/FilenamePatternContent';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { showFailureToast, showToast } from '../common/Toast';
import { formatDate } from '../common/Filename';
import { showConfetti } from '../common/Confetti';
import {
  DATE_SOURCE_CURRENT, DATE_SOURCE_KEYS, DATE_SOURCE_MANUAL, ERR_NO_CHANGES, FilenamePatternResolver,
  readRenameFiles, RENAME_DEFAULT_PATTERN, RENAME_PATTERN_ENTRIES, RenameFile, RenamePreview, RenameTarget,
  renameFiles, sanitizePattern, validateRename, parentFolderUris
} from '../common/BatchRename';

// Port of BatchRenameContent + BatchRenameControls + RenamePreviewItem + BatchRenameComponent.
@ComponentV2
export struct BatchRenameTool {
  @Param initialUris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local files: RenameFile[] = [];
  @Local pattern: string = RENAME_DEFAULT_PATTERN;
  @Local dateSource: number = DATE_SOURCE_CURRENT;
  @Local manualDate: number = Date.now();
  @Local isLoading: boolean = false;
  @Local showEdit: boolean = false;
  @Local editValue: string = '';
  @Local showConfirm: boolean = false;
  @Local showExit: boolean = false;
  @Local collapse: number = 0;
  @Local failedThumbs: string[] = [];
  @Local navBarHeight: number = 0;
  private timestamp: number = Date.now();
  private scroller: Scroller = new Scroller();
  private cancelled: boolean = false;
  private writableFolders: string[] = [];
  @Local pendingPermission: boolean = false;
  private backPushed: boolean = false;
  // shouldDisableBackHandler = files.isEmpty()
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    if (this.initialUris.length > 0) {
      this.setUris(this.initialUris);
    }
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  syncBack(): void {
    const v = this.files.length > 0;
    markChanged(v);
    if (v && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!v && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  async setUris(uris: string[]): Promise<void> {
    this.isLoading = true;
    try {
      this.files = await readRenameFiles(uris);
    } catch (e) {
    }
    this.writableFolders = [];
    this.isLoading = false;
    this.syncBack();
  }

  // rememberFilePicker(onSuccess = setUris / addUris): the system document picker, any file type
  async pickFiles(add: boolean): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 500;
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (res.length === 0) {
        return;
      }
      if (add) {
        const all = this.files.map((f: RenameFile) => f.uri).concat(res);
        this.setUris(all.filter((u: string, i: number) => all.indexOf(u) === i));
      } else {
        this.setUris(res);
      }
    } catch (e) {
    }
  }

  // createTargets()
  targets(): RenameTarget[] {
    const resolver = new FilenamePatternResolver(appSettings.getStr('filename', 'ResizedImage'),
      appSettings.getStr('FILENAME_SUFFIX', ''), this.timestamp);
    const pattern = sanitizePattern(this.pattern);
    return this.files.map((f: RenameFile, i: number) => {
      const d = f.dateFor(this.dateSource, this.timestamp, this.manualDate);
      return new RenameTarget(f, resolver.resolve(pattern, f, i + 1, d >= 0 ? d : this.timestamp));
    });
  }

  previews(): RenamePreview[] {
    return this.targets().map((t: RenameTarget) => {
      const p = new RenamePreview();
      p.uri = t.file.uri;
      p.originalName = t.file.originalName;
      p.newName = t.newName;
      p.usedFallbackDate = t.file.dateFor(this.dateSource, this.timestamp, this.manualDate) < 0;
      p.isChanged = t.file.originalName !== t.newName;
      return p;
    });
  }

  hasDate(): boolean {
    return this.pattern.toLowerCase().indexOf('\\d') >= 0;
  }

  async rename(): Promise<void> {
    const list = this.previews();
    if (this.files.length === 0 || validateRename(this.pattern, list).length > 0) {
      return;
    }
    this.cancelled = false;
    this.isLoading = true;
    await new Promise<void>((r: () => void) => setTimeout(r, 50));
    if (this.cancelled) {
      return;
    }
    const targets = this.targets();
    const result = renameFiles(targets);
    if (this.cancelled) {
      return;
    }
    if (result.permissionRequired) {
      // RenameResult.PermissionRequired -> the system asks the user (here: the folder picker on the files' folder,
      // which grants the app write access to it); granted -> rename again, else "Permission was not granted"
      const folders = parentFolderUris(targets).filter((f: string) => this.writableFolders.indexOf(f) < 0);
      if (folders.length > 0) {
        this.pendingPermission = true;
        const granted = await this.requestFolders(folders);
        this.pendingPermission = false;
        this.isLoading = false;
        if (granted) {
          this.writableFolders = this.writableFolders.concat(folders);
          this.rename();
        } else {
          showFailureToast(tr('permission_not_granted'));
        }
        return;
      }
    }
    this.isLoading = false;
    if (result.success) {
      this.writableFolders = [];
      this.pattern = RENAME_DEFAULT_PATTERN;
      this.files = [];
      this.syncBack();
      showToast(tr('batch_rename_success'), 'Rounded.Save');
      showConfetti();
    } else if (result.cause.length > 0) {
      showFailureToast(tr('smth_went_wrong', result.cause));
    } else {
      showFailureToast(tr('batch_rename_failed'));
    }
  }

  async requestFolders(folders: string[]): Promise<boolean> {
    for (const f of folders) {
      try {
        const opts = new picker.DocumentSelectOptions();
        opts.selectMode = picker.DocumentSelectMode.FOLDER;
        opts.defaultFilePathUri = f;
        const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
        if (res.length === 0) {
          return false;
        }
      } catch (e) {
        return false;
      }
    }
    return true;
  }

  @Builder
  NotPicked() {
    Column() {
      Stack() {
        Path()
          .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
          .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
          .stroke(Color.Transparent)
          .width(100)
          .height(100)
        AppIcon({
          name: 'TwoTone.FileRename',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(tr('pick_files_to_rename'))
        .fontSize(16)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurfaceVariant)
        .maxLines(3)
        .padding(16)
    }
    .padding({ left: 4, right: 4, top: 20, bottom: 0 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ top: 20 })
    .onClick(() => {
      this.pickFiles(false);
    })
  }

  // PreferenceItem(title, subtitle, startIcon, endIcon / onClick)
  @Builder
  Pref(icon: string, title: string, subtitle: () => string, endIcon: string, radius: BorderRadiuses | number,
    action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        if (subtitle().length > 0) {
          Text(subtitle()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      if (endIcon.length > 0) {
        AppIcon({ name: endIcon, color: this.colors.onSurface })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .onClick(action)
  }

  @Builder
  Info(text: () => string, container: string, content: string, full: boolean = false) {
    Row() {
      AppIcon({ name: 'Outlined.Info', color: content })
      Text(text())
        .fontSize(12)
        .fontWeight(600)
        .lineHeight(14)
        .textAlign(TextAlign.Center)
        .fontColor(content)
        .flexShrink(1)
        .layoutWeight(full ? 1 : 0)
        .margin({ left: 8 })
    }
    .width(full ? '100%' : undefined)
    .padding(12)
    .borderRadius(full ? 20 : 16)
    .backgroundColor(container)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  Item(p: RenamePreview, index: number, size: number) {
    Column() {
      Row() {
        Stack() {
          if (this.failedThumbs.indexOf(p.uri) >= 0) {
            AppIcon({ name: 'Rounded.CheckBoxOutlineBlank', color: this.colors.primary, iconSize: 37 })
          } else {
            Image(p.uri)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Cover)
              .onError(() => {
                this.failedThumbs = this.failedThumbs.concat([p.uri]);
              })
          }
          Text(`${index + 1}`)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.colors.onSurface)
            .textAlign(TextAlign.Center)
            .width('100%')
            .height('100%')
            .backgroundColor(hexAlpha(this.colors.surfaceContainer, 0.3))
            .zIndex(1)
        }
        .width(52)
        .height(52)
        .borderRadius(8)
        .clip(true)
        .backgroundColor(this.colors.surface)

        Text(p.originalName)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(p.isChanged ? 1 : 0.55)
          .decoration({ type: p.isChanged ? TextDecorationType.LineThrough : TextDecorationType.None })
          .layoutWeight(1)
          .margin({ left: 12, right: 16 })

        Stack() {
          AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onSurface })
        }
        .margin({ right: 4 })
        .borderRadius(20)
        .accessibilityText(tr('delete'))
        .onClick(() => {
          this.files = this.files.filter((f: RenameFile) => f.uri !== p.uri);
          this.syncBack();
        })
      }
      .width('100%')

      if (!p.isChanged || p.newName.length > 0) {
        Text(p.isChanged ? p.newName : tr('rename_unchanged'))
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .lineHeight(16)
          .width('100%')
          .textAlign(TextAlign.Start)
          .fontColor(p.isChanged ? this.colors.primary : hexAlpha(this.colors.onSurface, 0.5))
          .margin({ top: 8 })
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(byIndex(index, size))
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.Pref('Outlined.Description', tr('filename_pattern'), () =>
      this.previews().length > 0 && this.previews()[0].newName.trim().length > 0 ? this.previews()[0].newName :
      this.pattern, 'Rounded.MiniEdit', 20, () => {
        this.editValue = this.pattern;
        this.showEdit = true;
      })

      if (validateRename(this.pattern, this.previews()).length > 0) {
        if (validateRename(this.pattern, this.previews()) === ERR_NO_CHANGES) {
          this.Info(() => tr(validateRename(this.pattern, this.previews())), this.colors.secondaryContainer,
            this.colors.onSecondaryContainer)
        } else {
          this.Info(() => tr(validateRename(this.pattern, this.previews())), this.colors.errorContainer,
            this.colors.onErrorContainer)
        }
      }

      if (this.hasDate()) {
        Column({ space: 8 }) {
          DataSelector({
            title: tr('date_source'),
            icon: 'Rounded.CalendarMonth',
            entries: DATE_SOURCE_KEYS.map((k: string) => tr(k)),
            selected: this.dateSource,
            spanCount: 2,
            behaveAsContainer: true,
            selectedColor: this.colors.secondaryContainer,
            selectedContentColor: this.colors.onSecondaryContainer,
            onSelect: (i: number) => {
              this.dateSource = i;
            }
          })
          if (this.dateSource === DATE_SOURCE_MANUAL) {
            Column({ space: 4 }) {
              this.Pref('Rounded.CalendarMonth', tr('manual_date'),
                () => formatDate('yyyy-MM-dd', new Date(this.manualDate)),
                '', { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, () => this.pickDate())
              this.Pref('Outlined.AccessTime', tr('manual_time'), () => formatDate('HH:mm', new Date(this.manualDate)),
                '',
                { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, () => this.pickTime())
            }
          }
          if (this.previews().some((p: RenamePreview) => p.usedFallbackDate)) {
            this.Info(() => tr('date_source_fallback'), hexAlpha(this.colors.secondaryContainer, 0.2),
              hexAlpha(this.colors.onSecondaryContainer, 0.5), true)
          }
        }
        .width('100%')
      }

      Column({ space: 4 }) {
        ForEach(this.previews(), (p: RenamePreview, i: number) => {
          this.Item(p, i, this.files.length)
        }, (p: RenamePreview, i: number) => `${i}_${p.uri}_${p.newName}_${this.files.length}_${this.failedThumbs.length}`)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: 20 })
  }

  // EnhancedDatePickerDialog -> the system date picker dialog; keeps the time of day
  pickDate(): void {
    const cur = new Date(this.manualDate);
    this.getUIContext().showDatePickerDialog({
      selected: cur,
      onDateAccept: (d: Date) => {
        const r = new Date(this.manualDate);
        r.setFullYear(d.getFullYear(), d.getMonth(), d.getDate());
        this.manualDate = r.getTime();
      }
    });
  }

  // EnhancedTimePickerDialog -> the system time picker dialog; seconds and millis reset
  pickTime(): void {
    const cur = new Date(this.manualDate);
    this.getUIContext().showTimePickerDialog({
      selected: cur,
      useMilitaryTime: true,
      onAccept: (v: TimePickerResult) => {
        const r = new Date(this.manualDate);
        r.setHours(v.hour ?? r.getHours(), v.minute ?? r.getMinutes(), 0, 0);
        this.manualDate = r.getTime();
      }
    });
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.files.length === 0) {
        Row() {
          AppIcon({ name: 'Rounded.FileOpen', color: this.colors.onSecondaryContainer })
          Text(tr('pick_files'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSecondaryContainer)
            .margin({ left: 16 })
        }
        .height(56)
        .padding({ left: 20, right: 24 })
        .borderRadius(16)
        .backgroundColor(this.colors.secondaryContainer)
        .shadow(fabShadow())
        .onClick(() => {
          this.pickFiles(false);
        })
      } else {
        // actions: EnhancedChip(selected, secondaryContainer) with the file count
        Text(`${this.files.length}`)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSecondaryContainer)
          .textAlign(TextAlign.Center)
          .constraintSize({ minWidth: 36 })
          .height(36)
          .padding({ left: 12, right: 12 })
          .borderRadius(12)
          .backgroundColor(this.colors.secondaryContainer)
          .margin(8)
        Blank()
        Row() {
          AppIcon({ name: 'Rounded.FileOpen', color: this.colors.onTertiaryContainer })
        }
        .width(42)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(21)
        .backgroundColor(this.colors.tertiaryContainer)
        .shadow(fabShadow())
        .margin({ right: 8 })
        .accessibilityText(tr('pick_files'))
        .onClick(() => {
          this.pickFiles(true);
        })

        Row() {
          AppIcon({
            name: 'Outlined.FileRename',
            color: this.isValid() ? this.colors.onPrimaryContainer : this.colors.outline
          })
          Text(tr('rename'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.isValid() ? this.colors.onPrimaryContainer : this.colors.outline)
            .margin({ left: 16 })
        }
        .height(56)
        .padding({ left: 20, right: 24 })
        .borderRadius(16)
        .backgroundColor(this.isValid() ? this.colors.primaryContainer : this.colors.surfaceContainerHighest)
        .shadow(fabShadow())
        .onClick(() => {
          if (this.isValid()) {
            this.showConfirm = true;
          }
        })
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .justifyContent(this.files.length === 0 ? FlexAlign.Center : FlexAlign.Start)
    .backgroundColor(this.files.length === 0 ? Color.Transparent : this.colors.surfaceContainer)
  }

  isValid(): boolean {
    return validateRename(this.pattern, this.previews()).length === 0;
  }

  @Builder
  EditContent() {
    FilenamePatternContent({
      value: this.editValue,
      entries: RENAME_PATTERN_ENTRIES,
      example: this.previews().length > 0 ? this.previews()[0].newName : '',
      onValueChange: (v: string) => {
        // onValueChange = updatePattern: the previews follow while typing
        this.editValue = v;
        this.pattern = v;
      }
    })
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('batch_rename'),
          collapse: this.collapse,
          onBack: () => {
            if (this.files.length > 0) {
              this.showExit = true;
            } else {
              AppNav.forceBack();
            }
          }
        })

        Scroll(this.scroller) {
          Column() {
            if (this.files.length === 0) {
              this.NotPicked()
            } else {
              this.Controls()
            }
          }
          .width('100%')
          .padding({ left: 20, right: 20, bottom: 120 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      Column() {
        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .hitTestBehavior(HitTestMode.Transparent)

      if (this.showEdit) {
        ModalSheet({
          titleIcon: 'Outlined.Description',
          title: tr('filename_format'),
          confirmText: tr('save'),
          onConfirm: () => {
            this.pattern = this.editValue.trim();
            this.showEdit = false;
          },
          onDismiss: () => {
            this.showEdit = false;
          },
          content: () => {
            this.EditContent()
          }
        })
      }
      if (this.showConfirm) {
        // ResetDialog(title = confirm_rename_title, text = rename_cannot_undone, dismissText = rename)
        AlertOverlay({
          icon: 'Outlined.FileRename',
          title: tr('confirm_rename_title'),
          text: tr('rename_cannot_undone'),
          confirmText: tr('close'),
          dismissText: tr('rename'),
          onConfirm: () => {
            this.showConfirm = false;
          },
          onDismiss: () => {
            this.showConfirm = false;
          },
          onDismissButton: () => {
            this.showConfirm = false;
            this.rename();
          }
        })
      }
      if (this.showExit) {
        AlertOverlay({
          icon: 'Outlined.Save',
          title: tr('image_not_saved'),
          text: tr('image_not_saved_sub'),
          confirmText: tr('stay'),
          dismissText: tr('exit'),
          onConfirm: () => {
            this.showExit = false;
          },
          onDismiss: () => {
            this.showExit = false;
          },
          onDismissButton: () => {
            this.showExit = false;
            AppNav.forceBack();
          }
        })
      }
      if (this.isLoading) {
        SavingOverlay({
          done: 0,
          total: 0,
          onCancel: () => {
            this.cancelled = true;
            this.isLoading = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
