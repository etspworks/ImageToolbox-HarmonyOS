import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { ModalSheet } from '../components/ModalSheet';
import { DataSelector } from '../components/DataSelector';
import { ButtonGroup } from '../components/ButtonGroup';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { ImagePager, PreviewItem } from '../components/UrisPreview';
import { byIndex } from '../components/Shapes';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { showFailureToast, showToast } from '../common/Toast';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { fileNameOf, humanSize, shareUris } from '../common/ImageCore';
import {
  DEFAULT_SENSITIVITY, DuplicateAnalysisError, DuplicateAnalysisProgress, DuplicateAnalysisResult, DuplicateGroup,
  DuplicateItem, findDuplicates, KEEP_BEST_QUALITY, KEEP_FIRST_SELECTED, KEEP_NEWEST, KEEP_OLDEST,
  KEEP_SMALLEST_FILE, KEEP_STRATEGIES, MAX_SENSITIVITY, MIN_SENSITIVITY, normalizeSensitivity, regroup,
  SCAN_EXACT_AND_SIMILAR, SCAN_EXACT_ONLY, SCAN_MODES, selectAllDuplicates, TYPE_EXACT, TYPE_SIMILAR
} from '../common/DuplicateFinder';

function keepTitle(k: string): string {
  switch (k) {
    case KEEP_SMALLEST_FILE:
      return tr('duplicate_keep_smallest_file');
    case KEEP_NEWEST:
      return tr('duplicate_keep_newest');
    case KEEP_OLDEST:
      return tr('duplicate_keep_oldest');
    case KEEP_FIRST_SELECTED:
      return tr('duplicate_keep_first_selected');
    default:
      return tr('duplicate_keep_best_quality');
  }
}

class GroupRow {
  group: DuplicateGroup;
  index: number;

  constructor(group: DuplicateGroup, index: number) {
    this.group = group;
    this.index = index;
  }
}

// Port of feature/duplicate-finder: DuplicateFinderContent + DuplicateFinderControls + DuplicateItemRow +
// ResultSummary + DuplicateSelectionActions + DuplicateAnalysisErrorsSheet + DuplicateFinderComponent
@ComponentV2
export struct DuplicateFinderTool {
  @Param initialUris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local sourceUris: string[] = [];
  @Local result: DuplicateAnalysisResult | undefined = undefined;
  @Local groups: DuplicateGroup[] = [];
  @Local sensitivity: number = DEFAULT_SENSITIVITY;
  @Local keepStrategy: string = KEEP_BEST_QUALITY;
  @Local scanMode: string = SCAN_EXACT_AND_SIMILAR;
  @Local selected: string[] = [];
  @Local progress: DuplicateAnalysisProgress | undefined = undefined;
  @Local isAnalyzing: boolean = false;
  @Local isDeleting: boolean = false;
  @Local showDeleteConfirmation: boolean = false;
  @Local previewAt: number = -1;
  @Local showExit: boolean = false;
  @Local showErrors: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local collapse: number = 0;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private job: number = 0;
  private backPushed: boolean = false;
  private writableFolders: string[] = [];
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    if (this.initialUris.length > 0) {
      this.setUris(this.initialUris);
    } else if (appSettings.getBool('SKIP_IMAGE_PICKER', false)) {
      // AutoFilePicker: only with settingsState.skipImagePicking
      setTimeout(() => this.pick(), 300);
    }
  }

  aboutToDisappear(): void {
    this.job++;
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // shouldDisableBackHandler = sourceUris.isEmpty()
  updateGuard(): void {
    const changed = this.sourceUris.length > 0;
    markChanged(changed);
    if (changed && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!changed && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  async pick(mode?: number): Promise<void> {
    try {
      const res = await pickImages(500, mode);
      if (res.length > 0) {
        this.addUris(res);
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  setUris(uris: string[]): void {
    const distinct = uris.filter((u: string, i: number) => uris.indexOf(u) === i);
    this.sourceUris = distinct;
    this.selected = [];
    this.updateGuard();
    if (distinct.length === 0) {
      this.cancelAnalysis();
      this.result = undefined;
      this.groups = [];
    } else {
      this.analyze();
    }
  }

  addUris(uris: string[]): void {
    this.setUris(this.sourceUris.concat(uris));
  }

  async analyze(): Promise<void> {
    if (this.sourceUris.length === 0) {
      return;
    }
    const job = ++this.job;
    this.isAnalyzing = true;
    this.progress = undefined;
    try {
      const res = await findDuplicates(this.sourceUris, this.sensitivity, this.scanMode,
        (p: DuplicateAnalysisProgress) => {
          if (job === this.job) {
            this.progress = p;
          }
        }, () => job !== this.job);
      if (job !== this.job) {
        return;
      }
      res.groups = regroup(res.items, this.sensitivity, this.keepStrategy, this.scanMode);
      this.result = res;
      this.updateGroups(res.groups);
    } catch (e) {
      if (job === this.job) {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
      }
    }
    if (job === this.job) {
      this.isAnalyzing = false;
    }
  }

  cancelAnalysis(): void {
    this.job++;
    this.isAnalyzing = false;
    this.progress = undefined;
  }

  reapply(): void {
    const r = this.result;
    if (r === undefined) {
      return;
    }
    const next = new DuplicateAnalysisResult();
    next.items = r.items;
    next.errors = r.errors;
    next.requestedCount = r.requestedCount;
    next.groups = regroup(r.items, this.sensitivity, this.keepStrategy, this.scanMode);
    this.result = next;
    this.updateGroups(next.groups);
  }

  updateSensitivity(v: number): void {
    const n = normalizeSensitivity(Math.round(v));
    if (n === this.sensitivity) {
      return;
    }
    this.sensitivity = n;
    this.reapply();
  }

  updateKeepStrategy(v: string): void {
    if (v === this.keepStrategy) {
      return;
    }
    this.keepStrategy = v;
    this.selected = [];
    this.reapply();
  }

  updateScanMode(v: string): void {
    if (v === this.scanMode) {
      return;
    }
    this.scanMode = v;
    this.selected = [];
    this.analyze();
  }

  updateGroups(groups: DuplicateGroup[]): void {
    this.groups = groups;
    const available = new Set<string>();
    groups.forEach((g: DuplicateGroup) => g.items.forEach((i: DuplicateItem) => available.add(i.uri)));
    this.selected = this.selected.filter((u: string) => available.has(u));
  }

  isSelected(uri: string): boolean {
    return this.selected.indexOf(uri) >= 0;
  }

  toggleSelection(uri: string): void {
    this.selected = this.isSelected(uri) ? this.selected.filter((u: string) => u !== uri) :
    this.selected.concat([uri]);
  }

  groupDuplicates(g: DuplicateGroup): string[] {
    return g.items.map((i: DuplicateItem) => i.uri).filter((u: string) => u !== g.recommendedUri);
  }

  isGroupSelected(g: DuplicateGroup): boolean {
    const d = this.groupDuplicates(g);
    return d.length > 0 && d.every((u: string) => this.isSelected(u));
  }

  toggleGroupSelection(g: DuplicateGroup): void {
    const all = g.items.map((i: DuplicateItem) => i.uri);
    const rest = this.selected.filter((u: string) => all.indexOf(u) < 0);
    this.selected = this.isGroupSelected(g) ? rest : rest.concat(this.groupDuplicates(g));
  }

  canSelectExact(): boolean {
    return this.groups.some((g: DuplicateGroup) => g.type === TYPE_EXACT &&
    g.items.some((i: DuplicateItem) => i.uri !== g.recommendedUri && !this.isSelected(i.uri)));
  }

  canSelectAll(): boolean {
    return this.groups.some((g: DuplicateGroup) =>
    g.items.some((i: DuplicateItem) => i.uri !== g.recommendedUri && !this.isSelected(i.uri)));
  }

  selectedSizeBytes(): number {
    let s = 0;
    (this.result?.items ?? []).forEach((i: DuplicateItem) => {
      if (this.isSelected(i.uri)) {
        s += i.sizeBytes;
      }
    });
    return s;
  }

  previewUris(): string[] {
    const out: string[] = [];
    this.groups.forEach((g: DuplicateGroup) => g.sortedItems.forEach((i: DuplicateItem) => {
      if (out.indexOf(i.uri) < 0) {
        out.push(i.uri);
      }
    }));
    return out;
  }

  // OriginalFileDeletionHelper.deleteFile: document files are unlinked (with the folder granted like the
  // source's permission request); gallery photos need ohos.permission.WRITE_IMAGEVIDEO
  async deleteOne(uri: string): Promise<boolean> {
    if (uri.startsWith('file://media/')) {
      try {
        await photoAccessHelper.MediaAssetChangeRequest.deleteAssets(this.ctx(), [uri]);
        return true;
      } catch (e) {
        return false;
      }
    }
    const path = new fileUri.FileUri(uri).path;
    try {
      if (!fs.accessSync(path)) {
        return true;
      }
      fs.unlinkSync(path);
      return true;
    } catch (e) {
      try {
        return !fs.accessSync(path);
      } catch (e2) {
        return false;
      }
    }
  }

  parentFolder(uri: string): string {
    const i = uri.lastIndexOf('/');
    return i > 0 ? uri.substring(0, i) : uri;
  }

  async requestFolder(folder: string): Promise<boolean> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      opts.defaultFilePathUri = folder;
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      return res.length > 0;
    } catch (e) {
      return false;
    }
  }

  async deleteSelected(): Promise<void> {
    if (this.selected.length === 0 || this.isDeleting) {
      return;
    }
    const uris = this.selected.slice();
    this.isDeleting = true;
    const deleted: string[] = [];
    let failed: string[] = [];
    for (const u of uris) {
      if (await this.deleteOne(u)) {
        deleted.push(u);
      } else {
        failed.push(u);
      }
    }
    // the source asks the system for the delete permission once; here: the files' folders
    const folders = failed.filter((u: string) => !u.startsWith('file://media/'))
      .map((u: string) => this.parentFolder(u))
      .filter((f: string, i: number, a: string[]) => a.indexOf(f) === i && this.writableFolders.indexOf(f) < 0);
    for (const f of folders) {
      if (await this.requestFolder(f)) {
        this.writableFolders.push(f);
        const retry = failed.filter((u: string) => this.parentFolder(u) === f);
        for (const u of retry) {
          if (await this.deleteOne(u)) {
            deleted.push(u);
            failed = failed.filter((x: string) => x !== u);
          }
        }
      }
    }
    this.handleDeletionResult(deleted, failed);
  }

  handleDeletionResult(deleted: string[], failed: string[]): void {
    if (deleted.length > 0) {
      const gone = new Set<string>(deleted);
      this.sourceUris = this.sourceUris.filter((u: string) => !gone.has(u));
      const r = this.result;
      if (r !== undefined) {
        const next = new DuplicateAnalysisResult();
        next.items = r.items.filter((i: DuplicateItem) => !gone.has(i.uri));
        next.errors = r.errors;
        next.requestedCount = r.requestedCount;
        next.groups = regroup(next.items, this.sensitivity, this.keepStrategy, this.scanMode);
        this.result = next;
        this.updateGroups(next.groups);
      }
    }
    const available = new Set<string>();
    this.groups.forEach((g: DuplicateGroup) => g.items.forEach((i: DuplicateItem) => available.add(i.uri)));
    this.selected = failed.filter((u: string) => available.has(u));
    this.isDeleting = false;
    this.updateGuard();
    // FileControllerEventsHandler.OriginalFilesDeleteResult
    if (deleted.length + failed.length > 0) {
      const msg = failed.length === 0 ? tr('original_files_deleted', deleted.length) :
        (deleted.length === 0 ? tr('original_files_delete_failed', failed.length) :
        tr('original_files_delete_result', deleted.length, failed.length));
      showToast(msg, 'Outlined.Delete');
    }
  }

  // ImageNotPickedWidget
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
          name: 'TwoTone.ImageSearch',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(tr('pick_images_for_duplicates'))
        .fontSize(16)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurfaceVariant)
        .maxLines(3)
        .padding(16)
    }
    .padding({ left: 4, right: 4, top: 16, bottom: 0 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ top: 20, left: 20, right: 20 })
    .onClick(() => this.pick())
  }

  @Builder
  Pref(icon: string, title: () => string, subtitle: () => string, radius: BorderRadiuses | number, color: string,
    contentColor: string, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title()).fontSize(16).fontWeight(FontWeight.Medium).fontColor(contentColor)
        if (subtitle().length > 0) {
          Text(subtitle()).fontSize(12).fontColor(contentColor).opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(color)
    .onClick(() => action())
  }

  @Builder
  StaticControls() {
    Column({ space: 4 }) {
      Column() {
        Row() {
          AppIcon({ name: 'Outlined.ImageSearch', color: this.colors.onSurface })
          Text(tr('duplicate_scan_mode'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 16 })
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 12, bottom: 8 })

        ButtonGroup({
          entries: [tr('duplicate_scan_exact_only'), tr('duplicate_scan_exact_and_similar')],
          selected: SCAN_MODES.indexOf(this.scanMode),
          scrollable: false,
          onSelect: (i: number) => this.updateScanMode(SCAN_MODES[i])
        })
      }
      .width('100%')
      .padding({ bottom: 8 })
      .borderRadius(Sh.sRadius(Sh.corner(20)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

      DataSelector({
        title: tr('duplicate_keep_strategy'),
        icon: 'Outlined.BookmarkStar',
        entries: KEEP_STRATEGIES.map((k: string) => keepTitle(k)),
        selected: KEEP_STRATEGIES.indexOf(this.keepStrategy),
        spanCount: 2,
        behaveAsContainer: true,
        onSelect: (i: number) => this.updateKeepStrategy(KEEP_STRATEGIES[i])
      })

      if (this.scanMode === SCAN_EXACT_AND_SIMILAR) {
        EnhancedSliderItem({
          value: this.sensitivity,
          title: tr('duplicate_finder_sensitivity'),
          icon: 'Outlined.DataThresholding',
          min: MIN_SENSITIVITY,
          max: MAX_SENSITIVITY,
          steps: MAX_SENSITIVITY - MIN_SENSITIVITY - 1,
          decimals: 0,
          onValue: (v: number) => this.updateSensitivity(v)
        })
      }
    }
    .width('100%')
  }

  @Builder
  GroupTitle(g: DuplicateGroup) {
    Row() {
      Column().width(8)
      AppIcon({
        name: g.type === TYPE_EXACT ? 'Rounded.FolderMatch' : 'Rounded.ImageSearch',
        color: this.colors.onSurface
      })
      Column().width(8)
      Text(tr('duplicate_group_summary',
        `${g.items.length} ${g.type === TYPE_EXACT ? tr('exact_copies') : tr('similar_images')}`,
        humanSize(g.reclaimableBytes())))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .flexShrink(1)
      Checkbox()
        .select(this.isGroupSelected(g))
        .selectedColor(this.colors.primary)
        .shape(CheckBoxShape.ROUNDED_SQUARE)
        .width(20)
        .height(20)
        .margin({ left: 12, right: 8 })
        .onChange((v: boolean) => {
          if (v !== this.isGroupSelected(g)) {
            this.toggleGroupSelection(g);
          }
        })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .margin({ top: 4, bottom: 4 })
    .borderRadius(28)
    .border(containerBorder(this.colors))
    .backgroundColor(this.isGroupSelected(g) ? hexAlpha(this.colors.secondaryContainer, 0.5) :
    this.colors.surfaceContainer)
  }

  subtitleOf(item: DuplicateItem, recommended: boolean): string {
    const parts: string[] = [];
    if (item.isCorrectSize) {
      parts.push(`${item.width} × ${item.height}`);
    }
    parts.push(humanSize(item.sizeBytes));
    parts.push(item.format);
    if (!recommended) {
      parts.push(`Δ = ${item.distance}`);
    }
    return parts.join(' • ');
  }

  // DuplicateItemRow
  @Builder
  ItemRow(g: DuplicateGroup, item: DuplicateItem, index: number) {
    Row() {
      Stack() {
        Image(item.uri)
          .width(56)
          .height(56)
          .objectFit(ImageFit.Cover)
          .autoResize(true)
        Stack() {
          AppIcon({ name: 'Outlined.Visibility', color: this.colors.onSurface })
        }
        .width(56)
        .height(56)
        .backgroundColor(hexAlpha(this.colors.surfaceContainer, 0.6))
      }
      .width(56)
      .height(56)
      .borderRadius(8)
      .clip(true)
      .margin({ right: 12 })
      .onClick(() => {
        this.previewAt = Math.max(0, this.previewUris().indexOf(item.uri));
      })

      Column() {
        Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subtitleOf(item, item.uri === g.recommendedUri)).fontSize(12)
          .fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (item.uri === g.recommendedUri) {
        Row() {
          AppIcon({ name: 'Rounded.BookmarkStar', color: this.colors.onTertiary, iconSize: 13 })
          Text(tr('keep')).fontSize(11).fontColor(this.colors.onTertiary).margin({ left: 2 })
        }
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(10)
        .backgroundColor(this.colors.tertiary)
        .margin({ left: 8 })
      }
      Checkbox()
        .select(this.isSelected(item.uri))
        .selectedColor(this.colors.primary)
        .shape(CheckBoxShape.ROUNDED_SQUARE)
        .width(20)
        .height(20)
        .margin({ left: 12, right: 4 })
        .onChange((v: boolean) => {
          if (v !== this.isSelected(item.uri)) {
            this.toggleSelection(item.uri);
          }
        })
    }
    .width('100%')
    .padding(12)
    .borderRadius(byIndex(index, g.sortedItems.length))
    .border(containerBorder(this.colors))
    .backgroundColor(this.isSelected(item.uri) ? this.colors.secondaryContainer : this.colors.surfaceContainer)
    .onClick(() => this.toggleSelection(item.uri))
  }

  @Builder
  Groups(type: string) {
    ForEach(this.groups.filter((g: DuplicateGroup) => g.type === type)
      .map((g: DuplicateGroup, i: number) => new GroupRow(g, i)), (r: GroupRow) => {
      Column({ space: 4 }) {
        this.GroupTitle(r.group)
        ForEach(r.group.sortedItems, (item: DuplicateItem, i: number) => {
          this.ItemRow(r.group, item, i)
        }, (item: DuplicateItem) => `${type}-${r.index}-${item.uri}-${r.group.recommendedUri}-${item.distance}`)
      }
      .width('100%')
    }, (r: GroupRow) => `group-${type}-${r.index}-${r.group.recommendedUri}-${r.group.items.length}`)
  }

  @Builder
  Controls() {
    Column({ space: 4 }) {
      this.StaticControls()
      if (this.result !== undefined) {
        // ResultSummary
        Column({ space: 4 }) {
          this.Pref('Outlined.FolderMatch', () => tr('exact_copies'),
            () => this.groups.filter((g: DuplicateGroup) => g.type === TYPE_EXACT).length > 0 ?
              `${this.groups.filter((g: DuplicateGroup) => g.type === TYPE_EXACT).length}` : tr('not_found'),
            { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 }, this.colors.surfaceContainerLow,
            this.colors.onSurface, () => {
            })
          this.Pref('Outlined.ImageSearch', () => tr('similar_images'),
            () => tr('duplicate_groups_summary', this.groups.length,
              humanSize(this.groups.reduce((s: number, g: DuplicateGroup) => s + g.reclaimableBytes(), 0))),
            { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 }, this.colors.surfaceContainerLow,
            this.colors.onSurface, () => {
            })
        }
        .width('100%')

        if ((this.result?.errors ?? []).length > 0) {
          this.Pref('Outlined.WarningAmber',
            () => tr('duplicate_analysis_errors', (this.result?.errors ?? []).length), () => '',
            20, this.colors.errorContainer, this.colors.onErrorContainer, () => {
              this.showErrors = true;
            })
        }

        if (this.groups.length === 0) {
          this.Pref('Outlined.ImageSearch', () => tr('no_duplicates_found'),
            () => this.scanMode === SCAN_EXACT_ONLY ? tr('no_exact_duplicates_found_sub') :
            tr('no_duplicates_found_sub'),
            20, this.colors.surfaceContainerLow, this.colors.onSurface, () => this.pick())
        } else {
          this.Groups(TYPE_EXACT)
          this.Groups(TYPE_SIMILAR)
        }
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 20, bottom: 128 })
  }

  // DuplicateSelectionActions (+ TopAppBarEmoji when nothing is picked)
  @Builder
  TopActions() {
    Row() {
      if (this.groups.length > 0) {
        if (this.canSelectExact()) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Outlined.FolderMatch', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('select_all_duplicates'))
          .onClick(() => {
            this.selected = selectAllDuplicates(this.groups.filter((g: DuplicateGroup) => g.type === TYPE_EXACT));
          })
        }
        if (this.canSelectAll()) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Outlined.SelectAll', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('select_all_except_best'))
          .onClick(() => {
            this.selected = selectAllDuplicates(this.groups);
          })
        }
        if (this.selected.length > 0) {
          Row() {
            Text(`${this.selected.length}`).fontSize(20).fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface).margin({ left: 20 })
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
            }
            .width(40)
            .height(40)
            .backgroundColor(Color.Transparent)
            .accessibilityText(tr('clear_selection'))
            .onClick(() => {
              this.selected = [];
            })
          }
          .margin(8)
          .borderRadius(24)
          .backgroundColor(this.colors.surfaceContainerHighest)
        }
      }
    }
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.sourceUris.length === 0) {
        Row() {
          AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onSecondaryContainer })
          Text(tr('pick_image_alt'))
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
        .onClick(() => this.pick())
        .gesture(LongPressGesture().onAction(() => {
          this.showPickDialog = true;
        }))
      } else {
        if (this.selected.length > 0) {
          Text(tr('duplicate_selected_summary', this.selected.length, humanSize(this.selectedSizeBytes())))
            .fontSize(14)
            .fontColor(this.colors.onSurface)
            .padding({ left: 8, right: 8, top: 6, bottom: 6 })
            .borderRadius(8)
            .backgroundColor(this.colors.surface)
            .margin(8)
            .flexShrink(1)
            .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
        }
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Refresh', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .enabled(!this.isAnalyzing && !this.isDeleting)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('refresh'))
        .onClick(() => this.analyze())
        Blank()
        Row() {
          AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
        }
        .width(42)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(21)
        .backgroundColor(this.colors.tertiaryContainer)
        .shadow(fabShadow())
        .margin({ right: 8 })
        .accessibilityText(tr('pick_image_alt'))
        .onClick(() => this.pick())
        .gesture(LongPressGesture().onAction(() => {
          this.showPickDialog = true;
        }))

        Row() {
          AppIcon({
            name: 'Outlined.Delete',
            color: this.selected.length > 0 ? this.colors.onPrimaryContainer : this.colors.outline
          })
        }
        .width(56)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(this.selected.length > 0 ? this.colors.primaryContainer :
        this.colors.surfaceContainerHighest)
        .shadow(fabShadow())
        .accessibilityText(tr('delete'))
        .onClick(() => {
          if (this.selected.length > 0 && !this.isDeleting) {
            this.showDeleteConfirmation = true;
          }
        })
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .justifyContent(this.sourceUris.length === 0 ? FlexAlign.Center : FlexAlign.Start)
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  ErrorsContent() {
    Column({ space: 4 }) {
      ForEach(this.result?.errors ?? [], (e: DuplicateAnalysisError, i: number) => {
        Row() {
          IconBox({ name: 'Outlined.WarningAmber' })
          Column() {
            Text(fileNameOf(e.uri)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onErrorContainer)
            Text(e.message).fontSize(12).fontColor(this.colors.onErrorContainer).opacity(0.5).margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 16 })
        }
        .width('100%')
        .padding(16)
        .borderRadius(byIndex(i, (this.result?.errors ?? []).length))
        .backgroundColor(this.colors.errorContainer)
      }, (e: DuplicateAnalysisError, i: number) => `${i}-${e.uri}`)
    }
    .width('100%')
    .padding(16)
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('duplicate_finder'),
          collapse: this.collapse,
          emoji: this.sourceUris.length === 0 ? 'show' : '',
          onBack: () => {
            if (this.sourceUris.length === 0) {
              AppNav.forceBack();
            } else {
              this.showExit = true;
            }
          },
          actions: () => {
            this.TopActions()
          }
        })

        Scroll(this.scroller) {
          Column() {
            if (this.sourceUris.length === 0) {
              this.NotPicked()
            } else {
              this.Controls()
            }
          }
          .width('100%')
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

      // OneTimeImagePickingDialog (long press on the pick button)
      if (this.showPickDialog) {
        Stack() {
          Column().width('100%').height('100%').backgroundColor('#99000000')
            .onClick(() => {
              this.showPickDialog = false;
            })
          Column() {
            OneTimePickContent({
              onPick: (mode: number) => {
                this.showPickDialog = false;
                this.pick(mode);
              },
              onClose: () => {
                this.showPickDialog = false;
              }
            })
          }
          .padding(24)
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .height('100%')
      }
      if (this.showErrors) {
        ModalSheet({
          titleIcon: 'Outlined.WarningAmber',
          title: tr('duplicate_analysis_errors', (this.result?.errors ?? []).length),
          confirmText: tr('close'),
          confirmPrimary: true,
          onConfirm: () => {
            this.showErrors = false;
          },
          onDismiss: () => {
            this.showErrors = false;
          },
          content: () => {
            this.ErrorsContent()
          }
        })
      }
      if (this.showDeleteConfirmation) {
        AlertOverlay({
          icon: 'Outlined.Delete',
          title: tr('delete'),
          text: tr('confirm_duplicate_deletion_text'),
          confirmText: tr('delete'),
          dismissText: tr('cancel'),
          onConfirm: () => {
            this.showDeleteConfirmation = false;
            this.deleteSelected();
          },
          onDismiss: () => {
            this.showDeleteConfirmation = false;
          },
          onDismissButton: () => {
            this.showDeleteConfirmation = false;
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
      if (this.previewAt >= 0) {
        ImagePager({
          items: this.previewUris().map((u: string) => new PreviewItem(undefined, u, fileNameOf(u))),
          start: this.previewAt,
          onClose: () => {
            this.previewAt = -1;
          },
          onShare: (i: number) => {
            shareUris(this.ctx(), [this.previewUris()[i]], 'image/*');
          }
        })
      }
      if (this.isAnalyzing) {
        SavingOverlay({
          done: this.progress?.processed ?? 0,
          total: this.progress?.total ?? this.sourceUris.length,
          onCancel: () => this.cancelAnalysis()
        })
      }
      if (this.isDeleting) {
        SavingOverlay({ canCancel: false })
      }
    }
    .width('100%')
    .height('100%')
  }
}
