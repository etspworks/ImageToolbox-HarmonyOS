// Port of feature/pdf-tools presentation/common: BasePdfToolContent (+ BasePdfToolComponent's saving / sharing /
// password handling) and PdfPreviewItem. A tool supplies its controls and `produce` (the processed files, in the
// cache); the scaffold saves them with the system save dialog, shares them, opens them in another tool, asks for a
// password when a PDF needs one, and shows the exit dialog while there are changes.
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { openOneTimeSave } from '../../common/OneTimeSave';
import { tr } from '../../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../../common/Theme';
import { AppIcon } from '../../components/AppIcon';
import { AppNav } from '../../common/Nav';
import { collapseFor, LARGE_TOP_BAR, LargeTopBar, SMALL_TOP_BAR, TOP_BAR_RANGE } from '../../components/LargeTopBar';
import { SavingOverlay } from '../../components/SavingOverlay';
import { availableHeight, ImageHeaderState, ImageStickyHeader } from '../../components/ImageStickyHeader';
import { ShareActions } from '../../components/ShareActions';
import { AlertOverlay } from '../../components/AlertOverlay';
import { TransparencyChecker } from '../../components/Checker';
import { containerBorder, fabShadow } from '../../common/Container';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../../common/IconShapes';
import { CIRCLE, corner, sBg, sBorder, shaped, sRadius, sShadow } from '../../components/Shapes';
import { saveManyWithProgress, SaveProgress, saveWithPicker, shareUris } from '../../common/ImageCore';
import { showFailureToast, showSavedToFolderToast } from '../../common/Toast';
import { showConfetti } from '../../common/Confetti';
import { markChanged, popBackHandler, pushBackHandler } from '../../common/ToolGuard';
import {
  displayName, fileSizeOf, openDocument, PdfPasswordError, PdfSession, readBytes, renderPage, uriOfPath
} from '../../common/PdfOps';

@Builder
function noBuilder() {
}

export function humanSize(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  const units = ['kB', 'MB', 'GB'];
  let v = bytes / 1024;
  let u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return `${v.toFixed(1)} ${units[u]}`;
}

// PdfPreviewItem: first page thumbnail, file name, "size • N pages", red delete button
@ComponentV2
export struct PdfPreviewItem {
  @Param uri: string = '';
  // ProvideContainerDefaults(color): another container colour ('' = surfaceContainerLow)
  @Param containerColor: string = '';
  @Event onRemove: () => void = () => {
  };
  @Local thumb?: image.PixelMap = undefined;
  @Local pages: number = 0;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.load();
  }

  @Monitor('uri')
  onUri(): void {
    this.load();
  }

  load(): void {
    try {
      const doc = openDocument(this.uri);
      this.pages = doc.getPageCount();
      this.thumb = this.pages > 0 ? renderPage(doc, 0, 360) : undefined;
      doc.releaseDocument();
    } catch (e) {
      this.pages = 0;
      this.thumb = undefined;
    }
  }

  build() {
    Row() {
      // Picture: height 80, defaultMinSize(minWidth 60) - the box stays 60 wide (seen on Android: a square page
      // is fitted in with the transparency checker above and below it)
      Stack() {
        TransparencyChecker().width('100%').height('100%')
        if (this.thumb) {
          Image(this.thumb).width('100%').height('100%').objectFit(ImageFit.Contain)
        }
      }
      .height(80)
      .width(60)
      .borderRadius(8)
      .clip(true)

      Column() {
        Text(displayName(this.uri))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Text(`${humanSize(fileSizeOf(this.uri))} • ${this.pages} ${tr('pages_short')}`)
          .fontSize(12)
          .lineHeight(14)
          .fontColor(hexAlpha(this.colors.onSurface, 0.5))
          .margin({ top: 4 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 16, right: 16 })

      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer })
      }
      .width(40)
      .height(40)
      .backgroundColor(hexAlpha(this.colors.errorContainer, 0.4))
      .margin({ top: 4 })
      .accessibilityText(tr('delete'))
      .onClick(() => this.onRemove())
    }
    .width('100%')
    .padding(8)
    .borderRadius(sRadius(corner(20)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.containerColor.length > 0 ? this.containerColor : this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(20), this.containerColor.length > 0 ? this.containerColor :
    this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }
}

@ComponentV2
export struct PdfScaffold {
  @Param title: string = '';
  @Param noDataIcon: string = 'TwoTone.Pdf';
  @Param noDataText: string = '';
  @Param canShowScreenData: boolean = false;
  @Param canSave: boolean = true;
  // canShare = canSave unless the tool says otherwise (BasePdfToolContent)
  @Param canShare: boolean | undefined = undefined;
  @Param haveChanges: boolean = false;
  @Param secondaryIcon: string = 'Rounded.FileOpen';
  @Param secondaryText: string = '';
  // BottomButtonsBlock(middleFab, showMiddleFabInRow = true): a SecondaryHorizontal FAB after the secondary one
  // ('' = none), tertiaryContainer without data, secondaryContainer with it (Document Scanner's add images)
  @Param middleIcon: string = '';
  // ShareButton(onEdit = null): the share button shares right away (Document Scanner)
  @Param shareWithEdit: boolean = true;
  @Event onMiddle: () => void = () => {
  };
  @Event onMiddleLong: () => void = () => {
  };
  // the files produced are PDFs ('pdf'), images ('image') or other files ('file') - for the share mime / Edit sheet
  @Param outputKind: string = 'pdf';
  @Param outputMime: string = 'application/pdf';
  // image outputs: the picked file each one came from (SaveTarget.originalUri: save next to it / delete it)
  @Param originals: string[] = [];
  // createTargetFilename() when it differs from the produced file's name (tools without getKey(): "PDF_<time>")
  @Event targetName: (() => string) | undefined = undefined;
  // the preview above the controls (placeImagePreview) and the controls themselves
  @BuilderParam preview: () => void = noBuilder;
  @BuilderParam controls: () => void = noBuilder;
  @BuilderParam topActions: () => void = noBuilder;
  // BottomButtonsBlock actions after the share button (portrait AdaptiveLayoutScreen actions)
  @BuilderParam bottomActions: () => void = noBuilder;
  // noDataControls of AdaptiveLayoutScreen (instead of the "pick file" widget) when hasNoDataControls
  @BuilderParam noDataControls: () => void = noBuilder;
  @Param hasNoDataControls: boolean = false;
  // the scaffold's share button (a tool with its own share action turns it off)
  @Param showShare: boolean = true;
  // onPrimary replaces the save action only while usePrimary (an @Event keeps its first value, this follows state)
  @Param usePrimary: boolean = true;
  // the primary FAB's icon (Save, or e.g. CopyAll for OCR extraction)
  @Param primaryIcon: string = 'Rounded.Save';
  @Param primaryLabel: string = '';
  @Param fillControls: boolean = false;
  // topAppBarPersistentActions = TopAppBarEmoji (portrait): the emoji stays with data too
  @Param alwaysEmoji: boolean = false;
  // showImagePreviewAsStickyHeader (portrait): the preview in an image sticky header (size slider + lock)
  @Param stickyPreview: boolean = false;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  // the viewer's find field has the keyboard: the bottom bar stays under it (Preview PDF)
  @Param hideButtons: boolean = false;
  // updateProgress(done, total) of a tool working page by page (the loading dialog's counter)
  @Param progressDone: number = 0;
  @Param progressTotal: number = 0;
  @Event onCancelRun: () => void = () => {
  };
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  private saveProgress: SaveProgress = new SaveProgress();
  @Event onPick: () => void = () => {
  };
  @Event produce: () => Promise<string[]> = async () => [];
  @Event onPrimary: (() => void) | undefined = undefined;
  @Event onFilledPassword: () => void = () => {
  };
  // registerSave: the tool has no unsaved changes any more
  @Event onSaved: () => void = () => {
  };
  @Event onPasswordDismiss: () => void = () => AppNav.forceBack();
  @Param showPasswordRequest: boolean = false;
  colors: ColorScheme = appSettings.colors;
  @Local collapse: number = 0;
  @Local busy: boolean = false;
  @Local showExit: boolean = false;
  @Local passwordAsked: boolean = false;
  @Local password: string = '';
  @Local hidePassword: boolean = true;
  @Local navBarHeight: number = 0;
  // the height of the area between the screen top and the bottom bar (the top bar + the content)
  @Local contentH: number = 0;
  private cancelled: boolean = false;
  private scroller: Scroller = new Scroller();
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };
  private passwordBack: () => void = () => this.dismissPassword();
  private pushed: boolean = false;

  headerPinned(): boolean {
    return this.stickyPreview && this.canShowScreenData && this.headerState.isBlocked;
  }

  // rememberFullHeight: the space between the collapsed top bar and the bottom bar (0 until measured)
  previewFullHeight(): number {
    return this.contentH > 0 ?
      this.contentH - SMALL_TOP_BAR - (AppStorage.get<number>('statusBarHeight') ?? 0) : 0;
  }

  // AdaptiveLayoutScreen: an expanded (locked, size 4) preview or forceImagePreviewToMax keeps the bar collapsed,
  // so the full-height preview and its size slider fit above the bottom bar
  barForcedCollapsed(): boolean {
    return (this.fillControls && this.canShowScreenData) || (this.headerPinned() && this.headerState.position === 4);
  }

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.syncBack();
    // AutoFilePicker(onAutoPick = contentPicker::pickFile, isPickedAlready): with "Skip file picking" the picker
    // opens once when the tool appears without a file
    if (!this.canShowScreenData && appSettings.getBool('SKIP_IMAGE_PICKER', false)) {
      setTimeout(() => this.onPick(), 300);
    }
  }

  aboutToDisappear(): void {
    if (this.pushed) {
      popBackHandler(this.backHandler);
    }
    PdfSession.masterPassword = undefined;
  }

  @Monitor('haveChanges')
  syncBack(): void {
    markChanged(this.haveChanges);
    if (this.haveChanges && !this.pushed) {
      pushBackHandler(this.backHandler);
      this.pushed = true;
    } else if (!this.haveChanges && this.pushed) {
      popBackHandler(this.backHandler);
      this.pushed = false;
    }
  }

  @Monitor('showPasswordRequest')
  onPasswordRequest(): void {
    if (this.showPasswordRequest) {
      this.askPassword();
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  askPassword(): void {
    if (!this.passwordAsked) {
      this.password = '';
      this.passwordAsked = true;
      pushBackHandler(this.passwordBack);
    }
  }

  dismissPassword(): void {
    this.passwordAsked = false;
    popBackHandler(this.passwordBack);
    this.onPasswordDismiss();
  }

  fillPassword(): void {
    this.passwordAsked = false;
    popBackHandler(this.passwordBack);
    PdfSession.masterPassword = this.password;
    this.onFilledPassword();
  }

  async run(): Promise<string[] | undefined> {
    this.cancelled = false;
    this.busy = true;
    // let the loading dialog show before a long synchronous PDF Kit call
    await new Promise<void>((r: () => void) => setTimeout(r, 60));
    try {
      const out = await this.produce();
      this.busy = false;
      return this.cancelled ? undefined : out;
    } catch (e) {
      this.busy = false;
      if (e instanceof PdfPasswordError) {
        this.askPassword();
      } else {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
      }
      return undefined;
    }
  }

  async save(): Promise<void> {
    const out = await this.run();
    if (!out || out.length === 0) {
      return;
    }
    if (this.outputKind === 'image') {
      // images go through the app's image saving (output folder, filename pattern), as fileController.save
      await this.saveImages(out);
      return;
    }
    try {
      // rememberFileCreator: one system save dialog with the tool's file name
      const p = out[0];
      const name = this.targetName ? this.targetName() : p.substring(p.lastIndexOf('/') + 1);
      const u = await saveWithPicker(this.ctx(), name, readBytes(p));
      if (u.length > 0) {
        this.onSaved();
        showSavedToFolderToast();
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  async saveImages(paths: string[]): Promise<void> {
    this.saveProgress = new SaveProgress();
    this.saveProgress.onProgress = (d: number, t: number) => {
      this.saveDone = d;
      this.saveTotal = t;
    };
    this.saveDone = 0;
    this.saveTotal = paths.length;
    this.busy = true;
    try {
      const n = await saveManyWithProgress(this.ctx(), paths.map((p: string) => p.substring(p.lastIndexOf('/') + 1)),
        async (i: number) => readBytes(paths[i]), this.saveProgress,
        this.originals.length === paths.length ? this.originals.slice() : undefined);
      if (n > 0) {
        this.onSaved();
        showSavedToFolderToast();
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
    this.busy = false;
    this.saveTotal = 0;
  }

  async share(): Promise<void> {
    const out = await this.run();
    if (out && out.length > 0) {
      await shareUris(this.ctx(), out.map((p: string) => uriOfPath(p)), this.outputMime);
      this.onSaved();
      showConfetti();
    }
  }

  async prepareEdit(): Promise<string[]> {
    const out = await this.run();
    return out ? out.map((p: string) => uriOfPath(p)) : [];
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
          name: this.noDataIcon,
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(this.noDataText.length > 0 ? this.noDataText : tr('pick_file_to_start'))
        .fontSize(16)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurfaceVariant)
        .maxLines(3)
        .padding(16)
    }
    .padding({ left: 4, right: 4, top: 16, bottom: 0 })
    .borderRadius(sRadius(corner(20)))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ top: 20 })
    .onClick(() => this.onPick())
  }

  @Builder
  Fab(icon: string, label: string, secondary: boolean, action: () => void, longAction?: () => void) {
    // builder params are by value: the colours read this.canSave here so they follow it
    Row() {
      AppIcon({
        name: icon,
        color: secondary && this.canSave ? this.colors.onTertiaryContainer : this.colors.onPrimaryContainer
      })
    }
    // secondary next to the save button: EnhancedFloatingActionButtonType.SecondaryHorizontal (42 x 56, pill)
    .width(secondary && this.canSave ? 42 : 56)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(secondary && this.canSave ? 21 : 16)
    .backgroundColor(secondary && this.canSave ? this.colors.tertiaryContainer : this.colors.primaryContainer)
    .shadow(fabShadow())
    .accessibilityText(label)
    .onClick(action)
    .gesture(LongPressGesture({ duration: 400 }).onAction(() => {
      if (longAction !== undefined) {
        longAction();
      }
    }))
  }

  @Builder
  MiddleFab(bg: string, fg: string) {
    Row() {
      AppIcon({ name: this.middleIcon, color: fg })
    }
    .width(42)
    .height(56)
    .margin({ left: 8 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(sRadius(CIRCLE))
    .backgroundColor(sBg(bg))
    .drawModifier(shaped(CIRCLE, bg, undefined, fabShadow()))
    .shadow(sShadow(fabShadow()))
    .onClick(() => this.onMiddle())
    .gesture(LongPressGesture({ duration: 400 }).onAction(() => this.onMiddleLong()))
  }

  // BottomButtonsBlock
  @Builder
  Buttons() {
    Row() {
      if (!this.canShowScreenData) {
        Blank()
        Row() {
          AppIcon({ name: this.secondaryIcon, color: this.colors.onPrimaryContainer })
          Text(this.secondaryText.length > 0 ? this.secondaryText : tr('pick_file'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onPrimaryContainer)
            .margin({ left: 16 })
        }
        .padding({ left: 16, right: 20 })
        .height(56)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.primaryContainer))
        .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
        .shadow(sShadow(fabShadow()))
        .onClick(() => this.onPick())
        if (this.middleIcon.length > 0) {
          this.MiddleFab(this.colors.tertiaryContainer, this.colors.onTertiaryContainer)
        }
        Blank()
      } else {
        if (this.showShare) {
        ShareActions({
          canShare: this.canShare ?? this.canSave,
          withCopy: false,
          withEdit: this.shareWithEdit,
          editKind: this.outputKind,
          onShare: () => {
            this.share();
          },
          prepareEdit: () => this.prepareEdit()
        })
        }
        this.bottomActions()
        Blank()
        // the secondary FAB is primaryContainer when there is no primary (Save) button
        this.Fab(this.secondaryIcon, this.secondaryText.length > 0 ? this.secondaryText : tr('pick_file'),
          true, () => this.onPick())
        if (this.middleIcon.length > 0) {
          this.MiddleFab(this.colors.secondaryContainer, this.colors.onSecondaryContainer)
        }
        if (this.canSave) {
          Blank().width(8).layoutWeight(0)
          this.Fab(this.primaryIcon, this.primaryLabel.length > 0 ? this.primaryLabel : tr('save'), false, () => {
            if (this.onPrimary && this.usePrimary) {
              this.onPrimary();
            } else {
              this.save();
            }
          }, () => {
            // OneTimeSaveLocationSelectionDialog (the file savers of the PDF tools: no original to overwrite)
            if (this.onPrimary && this.usePrimary) {
              this.onPrimary();
            } else if (this.canSave) {
              openOneTimeSave(() => this.save(), false);
            }
          })
        }
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    // without data the button floats (BottomButtonsBlock isNoData: no bar)
    .backgroundColor(this.canShowScreenData ? this.colors.surfaceContainer : Color.Transparent)
  }

  // PasswordRequestDialog
  @Builder
  PasswordContent() {
    // RoundedTextField in a container: Password start icon, the hint "pdf_is_protected", show/hide end icon
    Row() {
      AppIcon({ name: 'Rounded.Password', color: this.colors.onSurfaceVariant })
        .margin({ left: 12 })
      TextInput({ text: this.password, placeholder: tr('pdf_is_protected') })
        .type(this.hidePassword ? InputType.Password : InputType.Normal)
        .showPasswordIcon(false)
        .textAlign(TextAlign.Center)
        .fontSize(16)
        .placeholderFont({ size: 16 })
        .padding({ left: 4, right: 4 })
        .layoutWeight(1)
        .backgroundColor(Color.Transparent)
        .placeholderColor(this.colors.onSurfaceVariant)
        .onChange((v: string) => {
          this.password = v;
        })
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: this.hidePassword ? 'Outlined.VisibilityOff' : 'Outlined.Visibility',
          color: this.colors.onSurfaceVariant
        })
      }
      .width(40)
      .height(40)
      .margin({ right: 4 })
      .backgroundColor(Color.Transparent)
      .onClick(() => {
        this.hidePassword = !this.hidePassword;
      })
    }
    .width('100%')
    .height(56)
    .borderRadius(sRadius(corner(16)))
    .border(sBorder({ width: 1, color: this.colors.outline }))
    .backgroundColor(sBg(this.colors.surfaceContainerHighest))
    .drawModifier(shaped(corner(16), this.colors.surfaceContainerHighest, { width: 1, color: this.colors.outline }))
  }

  // the field's container (8 dp around, surfaceContainerLow) - the inner box seen on Android
  @Builder
  PasswordBox() {
    Column() {
      this.PasswordContent()
    }
    .width('100%')
    .padding(8)
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
  }

  @Builder
  TopBar() {
    LargeTopBar({
      title: this.title,
      // forceImagePreviewToMax: a full-height viewer keeps the bar collapsed
      collapse: this.barForcedCollapsed() ? TOP_BAR_RANGE : this.collapse,
      emoji: this.canShowScreenData && !this.alwaysEmoji ? '' : 'show',
      onBack: () => {
        if (this.haveChanges) {
          this.showExit = true;
        } else {
          AppNav.forceBack();
        }
      }
    }) {
      if (this.canShowScreenData) {
        this.topActions()
      }
    }
  }

  build() {
    Stack() {
      Column() {
        if (this.fillControls && this.canShowScreenData) {
          this.TopBar()
          Column() {
            this.controls()
          }
          .layoutWeight(1)
          .width('100%')
        } else {
          // exitUntilCollapsed: the bar lies over the scroll, whose content starts below the expanded bar, so the
          // scroll's viewport (and extent) does not change while the bar collapses
          Stack({ alignContent: Alignment.Top }) {
            Scroll(this.scroller) {
              Column() {
                Column().width('100%').height(LARGE_TOP_BAR + (AppStorage.get<number>('statusBarHeight') ?? 0) +
                  (this.headerPinned() ? availableHeight(this.headerState, false, this.previewFullHeight()) : 0))
                if (!this.canShowScreenData && this.hasNoDataControls) {
                  Column() {
                    this.noDataControls()
                  }
                  .width('100%')
                  .padding({ left: 12, right: 12, top: 12, bottom: 100 })
                } else if (!this.canShowScreenData) {
                  this.NotPicked()
                } else if (this.stickyPreview) {
                  if (!this.headerState.isBlocked) {
                    ImageStickyHeader({
                      state: this.headerState,
                      expanded: false,
                      fullHeight: this.previewFullHeight()
                    }) {
                      this.preview()
                    }
                  }
                } else {
                  this.preview()
                }
                if (this.canShowScreenData) {
                  Column({ space: 8 }) {
                    this.controls()
                  }
                  .width('100%')
                  // AdaptiveLayoutScreen's list: 100 dp below the controls in portrait
                  .padding({ left: 20, right: 20, top: this.stickyPreview ? 0 : 20, bottom: 100 })
                }
              }
              .width('100%')
            }
            .width('100%')
            .height('100%')
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
            .onDidScroll(() => {
              this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
            })

            Column() {
              this.TopBar()
              // showImagePreviewAsStickyHeader: the locked preview stays under the bar while the controls scroll
              if (this.headerPinned()) {
                ImageStickyHeader({ state: this.headerState, expanded: false, fullHeight: this.previewFullHeight() }) {
                  this.preview()
                }
              }
            }
            .width('100%')
          }
          .width('100%')
          .layoutWeight(1)
          .onAreaChange((_o: Area, n: Area) => {
            this.contentH = n.height as number;
          })
        }
        if (!this.hideButtons) {
          this.Buttons()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.busy) {
        SavingOverlay({
          done: this.saveTotal > 0 ? this.saveDone : this.progressDone,
          total: this.saveTotal > 0 ? this.saveTotal : this.progressTotal,
          onCancel: () => {
            this.cancelled = true;
            this.saveProgress.cancelled = true;
            this.busy = false;
            this.onCancelRun();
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
            markChanged(false);
            AppNav.forceBack();
          }
        })
      }
      if (this.passwordAsked) {
        AlertOverlay({
          icon: 'Outlined.Shield',
          title: tr('password'),
          confirmText: tr('unlock'),
          confirmEnabled: this.password.length > 0,
          dismissText: tr('close'),
          onConfirm: () => {
            if (this.password.length > 0) {
              this.fillPassword();
            }
          },
          onDismiss: () => this.dismissPassword(),
          onDismissButton: () => this.dismissPassword(),
          content: () => {
            this.PasswordBox()
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
