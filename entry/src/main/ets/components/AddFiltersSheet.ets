import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { copyImageToClipboard, encode, loadImage, saveWithPicker, shareUris, writeCache } from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { showConfetti } from '../common/Confetti';
import { toasts } from '../common/Toast';
import { openOneTimeSave } from '../common/OneTimeSave';
import { ShareActions } from './ShareActions';
import { AlertOverlay } from './AlertOverlay';
import { EnhancedLoadingIndicator } from './LoadingIndicator';
import { CubeLutRow, LutLibrarySheet } from './CubeLutLibrary';
import {
  CUBE_LUT, DownloadProgress, downloadResources, getResources, RemoteResource
} from '../common/RemoteResources';
import { humanSize } from '../common/ImageCore';
import { showFailureToast } from '../common/Toast';
import { pickImages } from '../common/Picker';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { buttonShadow, containerBorder, motion } from '../common/Container';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { FILTER_GROUPS, FilterSpec, findSpec, G_LUT, G_SIMPLE, groupFilters } from '../common/filters/FilterSpecs';
import {
  addRecent, allSpecsSorted, favoriteIds, FilterInstance, recentIds, setFavoriteOrder, specsFor, toggleFavorite
} from '../common/filters/FilterModel';
import { applyChain, ChainStep } from '../common/filters/FilterTask';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { byIndex } from './Shapes';
import { iconShapeEntries, scaledCommands } from '../common/IconShapes';
import { FilterItemView } from './FilterItemView';
import { TemplatesTabContent } from './TemplateParts';
import { TemplateFilter } from '../common/filters/FilterTemplates';

// tab indices before the groups: Template, Recent, Favorite (UiFilter.Group.Template / Recent / Favorite)
const T_TEMPLATE = 0;
const T_RECENT = 1;
const T_FAVORITE = 2;
const THUMB = 160;

class TabInfo {
  icon: string;
  title: string;

  constructor(icon: string, title: string) {
    this.icon = icon;
    this.title = title;
  }
}

// LocalFilterPreviewModelProvider: PREVIEW_MODEL "0" = filter_preview_source (default), "1" =
// filter_preview_source_3, else a picked image (copied at 300 px to filterPreview.png);
// CAN_SET_DYNAMIC_FILTER_PREVIEW: the image the tool shows instead
export function previewModel(): string {
  return appSettings.str('FILTER_PREVIEW_MODEL', '0');
}

export function dynamicPreview(): boolean {
  return appSettings.bool('CAN_SET_DYNAMIC_FILTER_PREVIEW', false);
}

// FilterPreviewPicture's model through each filter at 160 x 160
export class FilterThumbs {
  base: image.PixelMap | undefined = undefined;
  cache: Map<string, image.PixelMap> = new Map();
  private pending: Map<string, Promise<image.PixelMap | undefined>> = new Map();
  private ready: Promise<void> | undefined = undefined;

  setBase(dynamicImage: image.PixelMap | undefined): Promise<void> {
    this.ready = this.loadBase(dynamicPreview() ? dynamicImage : undefined);
    return this.ready;
  }

  private async loadBase(pm: image.PixelMap | undefined): Promise<void> {
    this.cache.clear();
    this.pending.clear();
    if (pm === undefined) {
      this.base = await loadPreviewModel(previewModel());
      return;
    }
    const info = pm.getImageInfoSync();
    const k = THUMB / Math.max(1, Math.min(info.size.width, info.size.height));
    const buf = new ArrayBuffer(pm.getPixelBytesNumber());
    await pm.readPixelsToBuffer(buf);
    const copy = await image.createPixelMap(buf, {
      size: { width: info.size.width, height: info.size.height },
      srcPixelFormat: info.pixelFormat,
      pixelFormat: info.pixelFormat,
      editable: true
    });
    if (k < 1) {
      await copy.scale(k, k);
    }
    this.base = copy;
  }

  async get(spec: FilterSpec): Promise<image.PixelMap | undefined> {
    const c = this.cache.get(spec.id);
    if (c !== undefined) {
      return c;
    }
    const p = this.pending.get(spec.id);
    if (p !== undefined) {
      return p;
    }
    if (this.ready !== undefined) {
      await this.ready;
    }
    const again = this.pending.get(spec.id) ?? this.cache.get(spec.id);
    if (again !== undefined) {
      return again;
    }
    const base = this.base;
    if (base === undefined) {
      return undefined;
    }
    const w = base.getImageInfoSync().size.width;
    const job = applyChain(base, [new ChainStep(spec.id, spec.defaults, spec.defaultStrs)], w / 1000).then((pm: image.PixelMap) => {
      this.cache.set(spec.id, pm);
      this.pending.delete(spec.id);
      return pm;
    }).catch(() => undefined);
    this.pending.set(spec.id, job);
    return job;
  }
}

export async function loadPreviewModel(model: string): Promise<image.PixelMap | undefined> {
  try {
    let src: image.ImageSource;
    if (model === '0' || model === '1') {
      const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
      const bytes = await ctx.resourceManager.getMediaContent(model === '0' ?
        $r('app.media.filter_preview_source').id : $r('app.media.filter_preview_source_3').id);
      src = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    } else {
      src = image.createImageSource(model);
    }
    const info = src.getImageInfoSync();
    const k = THUMB / Math.max(1, Math.min(info.size.width, info.size.height));
    const pm = await src.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(info.size.width * Math.min(1, k))),
        height: Math.max(1, Math.round(info.size.height * Math.min(1, k)))
      },
      editable: true
    });
    src.release();
    return pm;
  } catch (e) {
    if (model !== '0') {
      return loadPreviewModel('0');
    }
    return undefined;
  }
}

// setFilterPreviewModel with a picked image: a 300 px PNG copy in the app files (filterPreview.png)
export async function savePickedPreview(uri: string): Promise<string> {
  const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  const li = await loadImage(uri);
  const pm = li.pixelMap!;
  const k = 300 / Math.max(1, Math.max(li.width, li.height));
  if (k < 1) {
    await pm.scale(k, k);
  }
  const data = await encode(pm, 'image/png', 100);
  const path = `${ctx.filesDir}/filterPreview_${Date.now()}.png`;
  const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(f.fd, data);
  } finally {
    fs.closeSync(f);
  }
  const old = previewModel();
  if (old !== '0' && old !== '1' && fs.accessSync(old)) {
    fs.unlinkSync(old);
  }
  return path;
}

// FilterPreviewPicture: 48 dp rounded preview, a tap opens the preview sheet
@ComponentV2
struct FilterThumb {
  @Param spec: FilterSpec | undefined = undefined;
  @Param thumbs: FilterThumbs = new FilterThumbs();
  @Param version: number = 0;
  @Param canOpenPreview: boolean = false;
  @Event onOpenPreview: () => void = () => {
  };
  @Local pm: image.PixelMap | undefined = undefined;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.load();
  }

  @Monitor('version')
  load(): void {
    this.pm = undefined;
    if (this.spec !== undefined) {
      this.thumbs.get(this.spec).then((pm: image.PixelMap | undefined) => {
        this.pm = pm;
      });
    }
  }

  build() {
    Stack() {
      Stack() {
        if (this.pm !== undefined) {
          Image(this.pm).width('100%').height('100%').objectFit(ImageFit.Cover)
        }
      }
      .width(48)
      .height(48)
      .scale({ x: 1.2, y: 1.2 })
      .borderRadius(12)
      .clip(true)
      .backgroundColor(this.colors.surfaceContainerHigh)

      if (this.canOpenPreview) {
        // a dashed rounded square with a play arrow (secondaryFixed on onSecondaryFixed at 30 %)
        Stack() {
          Polygon({ width: 12, height: 14 })
            .points([[1, 1], [11, 7], [1, 13]])
            .fill(Color.White)
            .stroke(Color.Black)
            .strokeWidth(1.5)
            .strokeLineJoin(LineJoinStyle.Round)
        }
        .width(28)
        .height(28)
        .borderRadius(8)
        .backgroundColor('#4D000000')
        .border({ width: 2, color: Color.White, style: BorderStyle.Dashed, radius: 8 })
        .accessibilityText(tr('image_preview'))
        .onClick(() => this.onOpenPreview())
      }
    }
    .width(58)
    .height(58)
  }
}

// Port of core/filters widget/addFilters/AddFiltersSheet (+ OtherContent, FavoritesContent, FilterSelectionItem,
// FilterPreviewSheet): scrollable tabs Template / Recent / Favorite / the 12 groups over pages that swipe; each
// filter row = preview picture | title | bookmark; tap adds the filter, long press or the picture opens the preview
// sheet (the filter on the image with its controls, Done adds it with those values); search over all filters.
@ComponentV2
export struct AddFiltersSheet {
  @Param previewImage: image.PixelMap | undefined = undefined;
  @Param canAddTemplates: boolean = true;
  @Event onDismiss: () => void = () => {
  };
  @Event onPick: (f: FilterInstance) => void = () => {
  };
  // a template's filters (all added at once)
  @Event onPickMany: (list: FilterInstance[]) => void = () => {
  };
  @Event onOpenTemplateInfo: (t: TemplateFilter) => void = () => {
  };
  @Event onCreateTemplate: () => void = () => {
  };
  // bumped by the host when templates change (info sheet edits / deletes, creation)
  @Param templatesVersion: number = 0;
  colors: ColorScheme = appSettings.colors;
  @Local tab: number = T_FAVORITE + 1;
  @Local favorites: string[] = [];
  @Local recents: string[] = [];
  @Local searching: boolean = false;
  @Local keyword: string = '';
  @Local found: FilterSpec[] = [];
  @Local preview: FilterInstance | undefined = undefined;
  @Local previewPm: image.PixelMap | undefined = undefined;
  @Local previewRev: number = 0;
  @Local navBarHeight: number = 0;
  @Local dragY: number = 0;
  @Local thumbsVersion: number = 0;
  @Local model: string = '0';
  @Local dynamic: boolean = false;
  @Local modelPm: image.PixelMap | undefined = undefined;
  // 3D LUT library (RemoteResources CUBE_LUT): the downloaded .cube files, the download dialog / progress, the sheet
  @Local cubeLuts: RemoteResource[] = [];
  @Local cubeDialog: boolean = false;
  @Local cubeOnlyNew: boolean = false;
  @Local cubeProgress: DownloadProgress | undefined = undefined;
  @Local showLutLibrary: boolean = false;
  thumbs: FilterThumbs = new FilterThumbs();
  private tabsController: TabsController = new TabsController();
  private tabScroller: Scroller = new Scroller();
  private searchTimer: number = -1;
  private previewBusy: boolean = false;
  private previewAgain: boolean = false;
  private backHandler: () => void = () => {
    if (this.preview !== undefined) {
      this.preview = undefined;
    } else if (this.searching) {
      this.searching = false;
      this.keyword = '';
    } else {
      this.onDismiss();
    }
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.tab = T_FAVORITE + 1 - this.tabShift();
    this.favorites = favoriteIds();
    this.recents = recentIds();
    this.found = allSpecsSorted();
    this.model = previewModel();
    this.dynamic = dynamicPreview();
    this.reloadThumbs();
    pushBackHandler(this.backHandler);
    // updateCubeLuts(startDownloadIfNeeded = false): what is on disk
    getResources(CUBE_LUT, false, async () => []).then((r: RemoteResource[]) => {
      this.cubeLuts = r;
    });
  }

  // updateCubeLuts(startDownloadIfNeeded = true, ...): download, then the list; failures show the failure toast
  async downloadCubeLuts(): Promise<void> {
    this.cubeDialog = false;
    this.cubeProgress = new DownloadProgress(0, -1);
    const before = this.cubeLuts.length;
    const r = await downloadResources(CUBE_LUT, (p: DownloadProgress) => {
      this.cubeProgress = p;
    });
    this.cubeProgress = undefined;
    if (r.length > 0) {
      this.cubeLuts = r;
    }
    if (r.length === 0 || (this.cubeOnlyNew && r.length === before && before === 0)) {
      showFailureToast(tr('smth_went_wrong'));
    }
  }

  reloadThumbs(): void {
    this.thumbs.setBase(this.previewImage).then(() => {
      this.thumbsVersion++;
    });
    loadPreviewModel(this.model).then((pm: image.PixelMap | undefined) => {
      this.modelPm = pm;
    });
  }

  setModel(m: string): void {
    appSettings.put('FILTER_PREVIEW_MODEL', m);
    appSettings.put('CAN_SET_DYNAMIC_FILTER_PREVIEW', false);
    this.model = m;
    this.dynamic = false;
    this.reloadThumbs();
  }

  setDynamic(): void {
    appSettings.put('CAN_SET_DYNAMIC_FILTER_PREVIEW', true);
    this.dynamic = true;
    this.reloadThumbs();
  }

  async pickModel(): Promise<void> {
    const res = await pickImages(1);
    if (res.length > 0) {
      try {
        this.setModel(await savePickedPreview(res[0]));
      } catch (e) {
      }
    }
  }

  // the neutral LUT (R.drawable.lookup) as a 512 x 512 lossless PNG
  async neutralLutPng(): Promise<ArrayBuffer | undefined> {
    try {
      const c = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
      const raw = c.resourceManager.getRawFileContentSync('luts/lookup.webp');
      const src = image.createImageSource(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength));
      const pm = await src.createPixelMap();
      const data = await encode(pm, 'image/png', 100);
      pm.release();
      src.release();
      return data;
    } catch (e) {
      return undefined;
    }
  }

  async shareNeutralLut(): Promise<void> {
    const data = await this.neutralLutPng();
    if (data !== undefined) {
      const c = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
      const uri = writeCache(c, constructImageFilename(SaveTarget.of('', 512, 512, 'png', -1)), data);
      await shareUris(c, [uri], 'image/png');
      showConfetti();
    }
  }

  async copyNeutralLut(): Promise<void> {
    try {
      const c = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
      const raw = c.resourceManager.getRawFileContentSync('luts/lookup.webp');
      const pm = await image.createImageSource(raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength))
        .createPixelMap();
      await copyImageToClipboard(pm);
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
    }
  }

  async saveNeutralLut(): Promise<void> {
    const data = await this.neutralLutPng();
    if (data !== undefined) {
      const c = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
      const u = await saveWithPicker(c, constructImageFilename(SaveTarget.of('', 512, 512, 'png', -1)), data);
      if (u.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    }
  }

  // lutAdditionalSection: "Get Neutral LUT image" with the lookup picture, share (+ copy) and save (long press =
  // one-time save location)
  @Builder
  NeutralLutCard() {
    Row() {
      Column() {
        Text(tr('save_empty_lut')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr('save_empty_lut_sub'))
          .fontSize(12)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ right: 8 })

      Column() {
        Image($rawfile('luts/lookup.webp'))
          .width(48)
          .height(48)
          .objectFit(ImageFit.Cover)
          .scale({ x: 1.1, y: 1.1 })
          .borderRadius(4)
          .clip(true)
        Row() {
          ShareActions({
            withEdit: false,
            onShare: () => {
              this.shareNeutralLut();
            },
            onCopy: () => {
              this.copyNeutralLut();
            }
          })
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Save', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('save'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => openOneTimeSave(() => {
              this.saveNeutralLut();
            }, false)),
            TapGesture().onAction(() => {
              this.saveNeutralLut();
            })))
        }
        .margin({ top: 8 })
      }
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .padding(16)
    .margin({ bottom: 8 })
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
  }

  // simpleAdditionalSection: ImageSelector (Preview Image) | dynamic preview (ImageSearch) | 1 / 2
  @Builder
  PreviewModelCard() {
    Row({ space: 4 }) {
      Row() {
        Stack() {
          if (this.modelPm !== undefined) {
            Image(this.modelPm).width('100%').height('100%').objectFit(ImageFit.Cover)
          }
        }
        // ImageSelector start icon: Picture in CloverShape, 48 dp
        .width(48)
        .height(48)
        .clipShape(new Path().commands(scaledCommands(iconShapeEntries()[8], vp2px(48), vp2px(48))))
        .backgroundColor(this.colors.surfaceContainerHigh)

        Column() {
          Text(tr('filter_preview_image'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(tr('filter_preview_image_sub'))
            .fontSize(12)
            .lineHeight(16)
            .fontColor(this.colors.onSurface)
            .opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        AppIcon({ name: 'Rounded.EditAlt', color: this.colors.onSurface })
      }
      .layoutWeight(1)
      .height('100%')
      .padding(16)
      .borderRadius({ topLeft: 20, bottomLeft: 20, topRight: 4, bottomRight: 4 })
      .backgroundColor(this.colors.surfaceContainer)
      .onClick(() => {
        this.pickModel();
      })

      Stack() {
        AppIcon({
          name: 'Outlined.ImageSearch',
          color: this.dynamic ? this.colors.onSecondary : this.colors.onSecondaryContainer
        })
      }
      .height('100%')
      .padding({ left: 8, right: 8 })
      .borderRadius(4)
      .backgroundColor(this.dynamic ? this.colors.secondary : this.colors.secondaryContainer)
      .onClick(() => this.setDynamic())

      Column({ space: 4 }) {
        ForEach([0, 1], (i: number) => {
          Stack() {
            Text(`${i + 1}`)
              .fontSize(16)
              .fontColor(!this.dynamic && this.model === `${i}` ? this.colors.onSecondary :
                this.colors.onSecondaryContainer)
          }
          .layoutWeight(1)
          .padding({ left: 12, right: 12 })
          .borderRadius(i === 0 ? { topLeft: 4, bottomLeft: 4, topRight: 20, bottomRight: 4 } :
            { topLeft: 4, bottomLeft: 4, topRight: 4, bottomRight: 20 })
          .backgroundColor(!this.dynamic && this.model === `${i}` ? this.colors.secondary :
            this.colors.secondaryContainer)
          .onClick(() => this.setModel(`${i}`))
        }, (i: number) => `${i}`)
      }
      .height('100%')
    }
    .width('100%')
    .height(96)
    .margin({ bottom: 8 })
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  // without the Template tab (template creation) every page index moves one down
  tabShift(): number {
    return this.canAddTemplates ? 0 : 1;
  }

  tabs(): TabInfo[] {
    const res: TabInfo[] = [];
    if (this.canAddTemplates) {
      res.push(new TabInfo('Rounded.Extension', tr('template')));
    }
    res.push(new TabInfo('Rounded.Schedule', tr('recent')));
    res.push(new TabInfo('Rounded.Bookmark', tr('favorite')));
    for (const g of FILTER_GROUPS) {
      res.push(new TabInfo(g.icon, g.title));
    }
    return res;
  }

  pick(spec: FilterSpec, values?: number[]): void {
    addRecent(spec.id);
    this.onPick(new FilterInstance(spec, values));
    this.onDismiss();
  }

  search(k: string): void {
    this.keyword = k;
    clearTimeout(this.searchTimer);
    // the source waits 400 ms, then matches the translated and the English title
    this.searchTimer = setTimeout(() => {
      const q = this.keyword.trim().toLowerCase();
      const all = allSpecsSorted();
      this.found = q.length === 0 ? all : all.filter((s: FilterSpec) => s.title.toLowerCase().indexOf(q) >= 0 ||
        s.titleKey.replace(/_/g, ' ').indexOf(q) >= 0 || s.id.toLowerCase().indexOf(q) >= 0);
    }, 400);
  }

  openPreview(spec: FilterSpec): void {
    this.preview = new FilterInstance(spec);
    this.previewPm = undefined;
    this.renderPreview();
  }

  async renderPreview(): Promise<void> {
    if (this.previewBusy) {
      this.previewAgain = true;
      return;
    }
    this.previewBusy = true;
    do {
      this.previewAgain = false;
      const f = this.preview;
      const base = this.previewImage ?? this.thumbs.base;
      if (f === undefined || base === undefined) {
        break;
      }
      try {
        const w = base.getImageInfoSync().size.width;
        const pm = await applyChain(base, [new ChainStep(f.spec.id, f.values, f.strs)],
          this.previewImage !== undefined ? 1 : w / 1000);
        if (this.preview === f) {
          this.previewPm = pm;
        }
      } catch (e) {
      }
    } while (this.previewAgain);
    this.previewBusy = false;
  }

  @Builder
  SelectionItem(spec: FilterSpec, i: number, n: number, favoritePage: boolean) {
    if (spec.id === 'CubeLut') {
      // FilterSelectionItem with the cube LUT bottom content
      Column() {
        this.SelectionRow(spec, i, n, favoritePage, true)
        CubeLutRow({
          count: this.cubeLuts.length,
          onDownload: (force: boolean, onlyNew: boolean) => {
            this.cubeOnlyNew = onlyNew;
            this.cubeDialog = true;
          },
          onView: () => {
            this.showLutLibrary = true;
          }
        })
          .padding({ left: 8, right: 8, bottom: 8 })
      }
      .width('100%')
      .borderRadius(byIndex(i, n))
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)
    } else {
      this.SelectionRow(spec, i, n, favoritePage, false)
    }
  }

  @Builder
  SelectionRow(spec: FilterSpec, i: number, n: number, favoritePage: boolean, inner: boolean) {
    if (favoritePage) {
      // the favourites page has no long-press preview (onLongClick = null): a long press drags the item
      Row() {
        this.RowContent(spec, favoritePage)
      }
      .width('100%')
      .padding({ left: 12, right: 8, top: 12, bottom: 12 })
      .borderRadius(inner ? 0 : byIndex(i, n))
      .border(inner ? { width: 0 } : containerBorder(this.colors))
      .backgroundColor(inner ? Color.Transparent : this.colors.surfaceContainer)
      .onClick(() => this.pick(spec))
    } else {
      Row() {
        this.RowContent(spec, favoritePage)
      }
      .width('100%')
      .padding({ left: 12, right: 8, top: 12, bottom: 12 })
      .borderRadius(inner ? 0 : byIndex(i, n))
      .border(inner ? { width: 0 } : containerBorder(this.colors))
      .backgroundColor(inner ? Color.Transparent : this.colors.surfaceContainer)
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500 }).onAction(() => this.openPreview(spec)),
        TapGesture().onAction(() => this.pick(spec))))
    }
  }

  @Builder
  RowContent(spec: FilterSpec, favoritePage: boolean) {
      FilterThumb({
        spec: spec,
        thumbs: this.thumbs,
        version: this.thumbsVersion,
        canOpenPreview: this.previewImage !== undefined,
        onOpenPreview: () => this.openPreview(spec)
      })
      Column().width(1).height(36).backgroundColor(this.colors.outlineVariant).margin({ left: 16 })
      Text(spec.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: this.favorites.indexOf(spec.id) >= 0 ? (favoritePage ? 'Rounded.BookmarkRemove' : 'Rounded.Bookmark') :
            'Outlined.Bookmark',
          color: this.colors.onSurface
        })
      }
      .width(40)
      .height(40)
      .backgroundColor(Color.Transparent)
      .onClick(() => {
        toggleFavorite(spec.id);
        this.favorites = favoriteIds();
      })
  }

  // FavoritesContent: reorderable (longPressDraggableHandle); the new order is stored when the drag ends
  @Builder
  FavoriteList() {
    List({ space: 4 }) {
      ForEach(this.favorites, (id: string, i: number) => {
        ListItem() {
          if (specsFor([id]).length > 0) {
            this.SelectionItem(specsFor([id])[0], i, this.favorites.length, true)
          }
        }
      }, (id: string) => id)
        .onMove((from: number, to: number) => {
          const list = this.favorites.slice();
          const moved = list.splice(from, 1);
          list.splice(to, 0, ...moved);
          this.favorites = list;
          setFavoriteOrder(list);
        })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .contentStartOffset(16)
    .contentEndOffset(16)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  FilterList(list: () => FilterSpec[], favoritePage: boolean, withModelCard: boolean = false,
    withLutCard: boolean = false) {
    List({ space: 4 }) {
      if (withModelCard) {
        ListItem() {
          this.PreviewModelCard()
        }
      }
      if (withLutCard) {
        ListItem() {
          this.NeutralLutCard()
        }
      }
      ForEach(list(), (s: FilterSpec, i: number) => {
        ListItem() {
          this.SelectionItem(s, i, list().length, favoritePage)
        }
      }, (s: FilterSpec, i: number) => `${s.id}_${i}_${list().length}_${this.favorites.indexOf(s.id) >= 0}`)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .contentStartOffset(16)
    .contentEndOffset(16)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  Empty(icon: string, text: string) {
    Column() {
      Text(text)
        .fontSize(18)
        .fontColor(this.colors.onSurface)
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24, top: 8, bottom: 8 })
      AppIcon({ name: icon, color: this.colors.onSurface, iconSize: 140 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  Page(t: number) {
    if (t === T_TEMPLATE) {
      TemplatesTabContent({
        version: this.templatesVersion,
        onPick: (list: FilterInstance[]) => {
          this.onPickMany(list);
          this.onDismiss();
        },
        onOpenInfo: (tf: TemplateFilter) => this.onOpenTemplateInfo(tf),
        onCreate: () => this.onCreateTemplate()
      })
    } else if (t === T_RECENT) {
      if (this.recents.length === 0) {
        this.Empty('Outlined.HistoryToggleOff', tr('no_recent_filters'))
      } else {
        this.FilterList(() => specsFor(this.recents), false)
      }
    } else if (t === T_FAVORITE) {
      if (this.favorites.length === 0) {
        this.Empty('Outlined.Bookmark', tr('no_favorite_filters'))
      } else {
        this.FavoriteList()
      }
    } else {
      this.FilterList(() => groupFilters(FILTER_GROUPS[t - 3].id), false, FILTER_GROUPS[t - 3].id === G_SIMPLE,
        FILTER_GROUPS[t - 3].id === G_LUT)
    }
  }

  @Builder
  TabRow() {
    Scroll(this.tabScroller) {
      Row() {
        ForEach(this.tabs(), (ti: TabInfo, i: number) => {
          Column() {
            AppIcon({ name: ti.icon, color: this.tab === i ? this.colors.primary : this.colors.onSurface })
            Text(ti.title)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.tab === i ? this.colors.primary : this.colors.onSurface)
              .margin({ top: 4 })
          }
          .padding({ left: 16, right: 16, top: 8, bottom: 6 })
          .borderWidth({ bottom: 4 })
          .borderColor({ bottom: this.tab === i ? this.colors.primary : Color.Transparent })
          .margin({ left: 4, right: 4 })
          .borderRadius(24)
          .onClick(() => {
            this.tab = i;
            this.tabsController.changeIndex(i);
          })
        }, (ti: TabInfo, i: number) => `${i}`)
      }
      .padding({ left: 12, right: 12 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .onAppear(() => {
      setTimeout(() => {
        this.tabScroller.scrollTo({ xOffset: Math.max(0, this.tab * 110 - 120), yOffset: 0 });
      }, 50);
    })
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.searching) {
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.searching = false;
            this.keyword = '';
          })

          TextInput({ text: this.keyword, placeholder: tr('search_here') })
            .layoutWeight(1)
            .backgroundColor(Color.Transparent)
            .defaultFocus(true)
            .enterKeyType(EnterKeyType.Search)
            .onChange((t: string) => this.search(t))
          if (this.keyword.length > 0) {
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
            }
            .width(40)
            .height(40)
            .backgroundColor(Color.Transparent)
            .onClick(() => this.search(''))
          }
        }
        .layoutWeight(1)
        .height(52)
        .padding({ left: 4, right: 4 })
        .borderRadius(26)
        .backgroundColor(this.colors.surfaceContainerHighest)
      } else {
        IconBox({ name: 'Rounded.AutoFixHigh' })
        Text(tr('filter'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 12 })
          .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Search', color: this.colors.onTertiaryContainer })
        }
        .width(40)
        .height(40)
        .margin({ right: 8 })
        .backgroundColor(this.colors.tertiaryContainer)
        .accessibilityText(tr('search_here'))
        .onClick(() => {
          this.searching = true;
          this.search('');
        })

        Button(tr('close'))
          .height(44)
          .shadow(buttonShadow(0.5))
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .onClick(() => this.onDismiss())
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 + this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  PreviewSheet() {
    Column() {
      // EnhancedTopAppBar (center): close | title | done
      Row() {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.preview = undefined;
        })

        Text(this.preview?.spec.title ?? tr('filter_preview'))
          .fontSize(20)
          .fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Done', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText('Done')
        .onClick(() => {
          const f = this.preview;
          this.preview = undefined;
          if (f !== undefined) {
            this.pick(f.spec, f.values);
          }
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 8, bottom: 8 })
      .backgroundColor(this.colors.surfaceContainer)

      Scroll() {
        Column({ space: 16 }) {
          Stack() {
            if (this.previewPm !== undefined) {
              Image(this.previewPm).width('100%').objectFit(ImageFit.Contain).borderRadius(4)
            } else {
              LoadingProgress().width(48).height(48).color(this.colors.primary)
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 200, maxHeight: 420 })
          .padding(16)

          if (this.preview !== undefined && !this.preview.spec.isSimple()) {
            FilterItemView({
              item: this.preview,
              revision: this.previewRev,
              canHide: false,
              onChange: (v: number[]) => {
                if (this.preview !== undefined) {
                  this.preview.values = v;
                  this.renderPreview();
                }
              },
              onRemove: () => {
                this.preview = undefined;
              }
            })
              .padding({ left: 16, right: 16 })
          }
        }
        .padding({ bottom: 16 + this.navBarHeight })
      }
      .width('100%')
      .constraintSize({ maxHeight: 640 })
      .scrollBar(BarState.Off)
      .backgroundColor(this.colors.surfaceContainerLow)
    }
    .width('100%')
    .borderRadius({ topLeft: 28, topRight: 28 })
    .clip(true)
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .onClick(() => this.onDismiss())

      Column() {
        Column() {
          Column().width(32).height(4).borderRadius(2).backgroundColor(this.colors.onSurfaceVariant).opacity(0.4)
            .margin({ top: 12, bottom: 4 })
          if (!this.searching) {
            this.TabRow()
          }
        }
        .width('100%')
        .backgroundColor(this.colors.surfaceContainer)
        .gesture(PanGesture({ direction: PanDirection.Vertical })
          .onActionUpdate((e: GestureEvent) => {
            this.dragY = Math.max(0, e.offsetY);
          })
          .onActionEnd(() => {
            if (this.dragY > 80) {
              this.onDismiss();
            }
            this.dragY = 0;
          }))

        Stack() {
          if (this.searching) {
            if (this.found.length > 0) {
              this.FilterList(() => this.found, false)
            } else {
              this.Empty('Outlined.SearchOff', tr('nothing_found_by_search'))
            }
          } else {
            Tabs({ index: this.tab, controller: this.tabsController }) {
              ForEach(this.tabs(), (ti: TabInfo, i: number) => {
                TabContent() {
                  this.Page(i + this.tabShift())
                }
              }, (ti: TabInfo, i: number) => `${i}`)
            }
            .barHeight(0)
            .animationDuration(250)
            .onChange((i: number) => {
              this.tab = i;
              this.tabScroller.scrollTo({ xOffset: Math.max(0, i * 110 - 120), yOffset: 0, animation: true });
            })
          }
        }
        .width('100%')
        .height('62%')
        .backgroundColor(this.colors.surfaceContainerLow)

        this.BottomBar()
      }
      .width('100%')
      .borderRadius({ topLeft: 28, topRight: 28 })
      .clip(true)
      .translate({ y: this.dragY })
      .transition(TransitionEffect.translate({ y: 800 }).animation({ duration: motion(250), curve: Curve.EaseOut }))

      if (this.preview !== undefined) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#52000000')
          .onClick(() => {
            this.preview = undefined;
          })
        this.PreviewSheet()
      }
      if (this.showLutLibrary) {
        LutLibrarySheet({
          list: this.cubeLuts,
          // ImageRequest.data(previewModel.data): the filter preview picture
          base: this.modelPm ?? this.thumbs.base,
          onDismiss: () => {
            this.showLutLibrary = false;
          },
          onPick: (uri: string) => {
            this.showLutLibrary = false;
            const spec = findSpec('CubeLut');
            if (spec !== undefined) {
              addRecent(spec.id);
              this.onPick(new FilterInstance(spec, [1, 0], [uri]));
              this.onDismiss();
            }
          }
        })
      }
      if (this.cubeDialog) {
        AlertOverlay({
          icon: 'Rounded.TableChart',
          title: tr('cube_lut'),
          text: tr(this.cubeOnlyNew ? 'lut_library_update_sub' : 'lut_library_sub'),
          confirmText: tr('download'),
          dismissText: tr('close'),
          dismissOnScrim: false,
          onConfirm: () => {
            this.downloadCubeLuts();
          },
          onDismiss: () => {
          },
          onDismissButton: () => {
            this.cubeDialog = false;
          }
        })
      }
      if (this.cubeProgress !== undefined) {
        // BasicEnhancedAlertDialog with EnhancedLoadingIndicator(progress, 72 dp) + the total size
        Stack() {
          EnhancedLoadingIndicator({
            boxSize: 108,
            progress: this.cubeProgress.currentPercent,
            loaderSize: 72,
            caption: humanSize(Math.max(0, this.cubeProgress.currentTotalSize))
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
      }
    }
    .width('100%')
    .height('100%')
  }
}
