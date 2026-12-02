// Port of feature/markup-layers: MarkupLayersContent + MarkupLayersComponent (layers, history, grouping, saving,
// projects), MarkupLayersActions / TopAppBarActions / NoDataControls, MarkupLayersSideMenu (+ column, context
// actions, alignment dialog), AddTextLayerDialog, AddShapeLayerDialog, BackgroundCanvasSizeControls and the active
// layer gestures. Output: the layer stack is rendered by ArkUI and taken with componentSnapshot at the image's scale.
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, fileNameOf, formatForExt, ImageFormatInfo, loadImage, LoadedImage,
  saveWithPicker, shareData, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { showFailureToast, toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, formatDate, SaveTarget } from '../common/Filename';
import { readExif, withExif } from '../common/Exif';
import { buttonShadow, containerBorder, fabShadow, motion } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { IconBox } from '../components/IconBox';
import { AppSwitch } from '../components/AppSwitch';
import { LargeTopBar } from '../components/LargeTopBar';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { EnhancedSlider } from '../components/EnhancedSlider';
import { ModalSheet } from '../components/ModalSheet';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { showConfetti } from '../common/Confetti';
import { BottomScaffold, sheetContentColor } from '../components/BottomScaffold';
import { TransparencyChecker } from '../components/Checker';
import { pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { allEmojis, EmojiCategory, emojiCategories } from '../common/Emoji';
import { EmojiItem } from '../components/EmojiItem';
import { CloverContainer } from '../settings/IconShapeSheet';
import { K_MARKUP_TEXT_DEFAULTS } from '../settings/SettingsModel';
import { BLEND_SRC_OVER } from '../common/Blending';
import {
  BackgroundBehavior, BG_COLOR, BG_IMAGE, BG_NONE, combinedBounds, EditBoxState, groupPreview, LayerJson,
  layerFromJson, layerToJson, LayerType, LT_IMAGE, LT_SHAPE, LT_STICKER, LT_TEXT, MarkupLayer, parseTextDefaults,
  SHAPE_KIND_ICONS, ShapeMode, shapeTypeFor, Size2, snapshotKey, textDefaultsToType, Vec
} from '../common/markup/MarkupModel';
import { GroupLayerView, MarkupLayerView } from './markup/MarkupLayerView';
import { MarkupEditSheet, R_BOTTOM, R_CENTER, R_LARGE, R_TOP } from './markup/MarkupEditSheet';
import {
  buildProjectArchive, clearProjectCache, isMarkupProjectName, MARKUP_PROJECT_EXT, MarkupProjectData,
  openProjectArchive, ProjectHistoryEntry
} from '../common/markup/MarkupProject';

const K_PARAMS = 'fast_markupLayersParams';
const MAX_HISTORY = 50;
const PREVIEW_MAX = 2500;
const EXIF_EXTS = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'avif', 'jxl', 'jp2', 'tiff', 'tif'];
const LAYERS_ID = 'markup_layers_stack';
const CANVAS_ID = 'markup_canvas_box';
const ROW_H = 92;

class ParamsJson {
  sideMenuScale: number = 1;
  sideMenuAlpha: number = 0.9;
  sideMenuTranslationX: number = 0;
  sideMenuTranslationY: number = 0;
  isOptionsExpanded: boolean = false;
}

class HistorySnap {
  bg: BackgroundBehavior;
  bgUri: string;
  layers: LayerJson[];
  key: string;

  constructor(bg: BackgroundBehavior, bgUri: string, layers: LayerJson[]) {
    this.bg = bg;
    this.bgUri = bgUri;
    this.layers = layers;
    this.key = bg.key() + '#' + snapshotKey(layers);
  }
}

function round(v: number, digits: number): number {
  const k = Math.pow(10, digits);
  return Math.round(v * k) / k;
}

function normalizeForUi(r: number): number {
  const n = r % 360;
  if (n < 0) {
    return n + 360;
  }
  if (n === 0 && r > 0) {
    return 360;
  }
  return n;
}

@ComponentV2
export struct MarkupTool {
  @Param uris: string[] = [];
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local behavior: BackgroundBehavior = new BackgroundBehavior();
  @Local bgPm?: image.PixelMap = undefined;
  @Local bgUri: string = '';
  @Local loading: boolean = false;
  @Local layers: MarkupLayer[] = [];
  @Local groupingIds: number[] = [];
  @Local histLen: number = 1;
  @Local redoLen: number = 0;
  @Local haveChanges: boolean = false;
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local keepExif: boolean = false;
  @Local params: ParamsJson = new ParamsJson();
  @Local showLayers: boolean = false;
  @Local contextVisible: boolean = false;
  @Local editId: number = -1;
  @Local showText: boolean = false;
  @Local textInput: string = '';
  @Local showShape: boolean = false;
  @Local shapeSel: number = -1;
  @Local emojiTarget: number = 0; // 0 none, 1 add sticker, 2 change sticker of the edited layer
  @Local emojiExpanded: string[] = [];
  @Local emojiGridW: number = 0;
  @Local showBgSetup: boolean = false;
  @Local bgW: string = '';
  @Local bgH: string = '';
  @Local bgSheetColor: number = 0xFFFFFFFF;
  @Local canvasEditW: string = '';
  @Local canvasEditH: string = '';
  @Local valueDialog: number = 0; // 1 rotation, 2 scale, 3 position x, 4 position y
  @Local valueText: string = '';
  @Local adjustable: number = 0; // 1 rotation, 2 scale
  @Local showAlign: boolean = false;
  @Local sheetOpen: boolean = false;
  @Local busy: boolean = false;
  @Local showExit: boolean = false;
  @Local mainW: number = 0;
  @Local mainH: number = 0;
  @Local zoom: number = 1;
  @Local zoomX: number = 0;
  @Local zoomY: number = 0;
  @Local menuW: number = 0;
  @Local menuH: number = 0;
  @Local rootW: number = 0;
  @Local rootH: number = 0;
  @Local wrenchX: number = 0;
  @Local wrenchY: number = 0;
  @Local dragId: number = -1;
  @Local dragDy: number = 0;
  @Local showPickDialog: boolean = false;
  @Local pickForLayer: boolean = false;
  @Local navBarHeight: number = 0;
  @Local statusBarHeight: number = 0;
  private history: HistorySnap[] = [];
  private redoHistory: HistorySnap[] = [];
  private pending: HistorySnap | null = null;
  private cancelled: boolean = false;
  private bgImage?: LoadedImage = undefined;
  private backHandler: () => void = () => this.onBack();
  private backPushed: boolean = false;
  private menuBackHandler: () => void = () => this.closeLayersSelection();
  private menuPushed: boolean = false;
  private gestureLayer: MarkupLayer | null = null;
  private lastPanX: number = 0;
  private lastPanY: number = 0;
  private lastPinch: number = 1;
  private lastRotation: number = 0;
  private menuDragX: number = 0;
  private menuDragY: number = 0;
  private holdTimer: number = -1;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    if (appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false)) {
      this.keepExif = true;
    }
    try {
      const s = appSettings.str(K_PARAMS, '');
      if (s.length > 0) {
        const j = JSON.parse(s) as ParamsJson;
        const p = new ParamsJson();
        p.sideMenuScale = j.sideMenuScale ?? 1;
        p.sideMenuAlpha = j.sideMenuAlpha ?? 0.9;
        p.sideMenuTranslationX = j.sideMenuTranslationX ?? 0;
        p.sideMenuTranslationY = j.sideMenuTranslationY ?? 0;
        p.isOptionsExpanded = j.isOptionsExpanded ?? false;
        this.params = p;
      }
    } catch (e) {
    }
    this.history = [this.currentSnapshot()];
    if (this.uris.length > 0) {
      this.setUri(this.uris[0]);
    }
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    if (this.menuPushed) {
      popBackHandler(this.menuBackHandler);
    }
    if (this.holdTimer >= 0) {
      clearInterval(this.holdTimer);
    }
  }

  @Monitor('uris')
  onUris(): void {
    if (this.uris.length > 0) {
      this.setUri(this.uris[this.uris.length - 1]);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  saveParams(p: ParamsJson): void {
    this.params = p;
    appSettings.put(K_PARAMS, JSON.stringify(p));
  }

  updateParams(fn: (p: ParamsJson) => void): void {
    const p = new ParamsJson();
    p.sideMenuScale = this.params.sideMenuScale;
    p.sideMenuAlpha = this.params.sideMenuAlpha;
    p.sideMenuTranslationX = this.params.sideMenuTranslationX;
    p.sideMenuTranslationY = this.params.sideMenuTranslationY;
    p.isOptionsExpanded = this.params.isOptionsExpanded;
    fn(p);
    this.saveParams(p);
  }

  // ------------------------------------------------------------------ changes / back

  // the back handler stays while a background is set (shouldDisableBackHandler = behaviour None)
  syncBackHandler(): void {
    const want = this.behavior.kind !== BG_NONE;
    if (want && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!want && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  registerChanges(): void {
    this.haveChanges = true;
    markChanged(true);
  }

  registerChangesCleared(): void {
    this.haveChanges = false;
    markChanged(false);
  }

  onBack(): void {
    if (this.behavior.kind !== BG_NONE && this.haveChanges) {
      this.showExit = true;
    } else if (this.behavior.kind !== BG_NONE) {
      this.resetState();
      appSettings.setContentColor(undefined);
    } else {
      AppNav.forceBack();
    }
  }

  setBehavior(b: BackgroundBehavior): void {
    this.behavior = b;
    this.syncBackHandler();
  }

  // ------------------------------------------------------------------ history (runEditorChange)

  currentSnapshot(): HistorySnap {
    return new HistorySnap(this.behavior.copy(), this.bgUri, this.layers.map((l: MarkupLayer) => layerToJson(l)));
  }

  private updateHistoryCounts(): void {
    this.histLen = this.history.length;
    this.redoLen = this.redoHistory.length;
  }

  commitHistoryFrom(before: HistorySnap): void {
    this.pending = null;
    const after = this.currentSnapshot();
    if (after.key === before.key) {
      return;
    }
    let states = this.history;
    if (states.length === 0) {
      states = [before];
    } else if (states[states.length - 1].key !== before.key) {
      states = states.concat([before]).slice(-MAX_HISTORY);
    }
    this.history = states.concat([after]).slice(-MAX_HISTORY);
    this.redoHistory = [];
    this.updateHistoryCounts();
    this.registerChanges();
  }

  runEditorChange(block: () => void): void {
    const before = this.pending ?? this.currentSnapshot();
    this.pending = null;
    block();
    this.normalizeGrouping();
    this.commitHistoryFrom(before);
  }

  beginHistoryTransaction(): void {
    if (this.pending === null) {
      this.pending = this.currentSnapshot();
    }
  }

  commitHistoryTransaction(): void {
    if (this.pending !== null) {
      this.commitHistoryFrom(this.pending);
    }
  }

  finalizePending(): void {
    if (this.pending !== null) {
      this.commitHistoryFrom(this.pending);
    }
  }

  applySnapshot(s: HistorySnap): void {
    this.setBehavior(s.bg.copy());
    this.layers = s.layers.map((j: LayerJson) => layerFromJson(j));
    this.groupingIds = [];
  }

  canUndo(): boolean {
    return this.histLen > 1;
  }

  canRedo(): boolean {
    return this.redoLen > 0;
  }

  undo(): void {
    this.finalizePending();
    if (this.history.length <= 1) {
      return;
    }
    const current = this.history[this.history.length - 1];
    const previous = this.history[this.history.length - 2];
    this.history = this.history.slice(0, this.history.length - 1);
    this.redoHistory = this.redoHistory.concat([current]).slice(-MAX_HISTORY);
    this.applySnapshot(previous);
    this.updateHistoryCounts();
    this.registerChanges();
  }

  redo(): void {
    this.finalizePending();
    if (this.redoHistory.length === 0) {
      return;
    }
    const s = this.redoHistory[this.redoHistory.length - 1];
    this.redoHistory = this.redoHistory.slice(0, this.redoHistory.length - 1);
    this.history = this.history.concat([s]).slice(-MAX_HISTORY);
    this.applySnapshot(s);
    this.updateHistoryCounts();
    this.registerChanges();
  }

  resetHistory(): void {
    this.pending = null;
    this.history = [this.currentSnapshot()];
    this.redoHistory = [];
    this.updateHistoryCounts();
  }

  // ------------------------------------------------------------------ layer operations

  activeLayer(): MarkupLayer | undefined {
    return this.layers.find((l: MarkupLayer) => l.state.isActive);
  }

  isGrouping(): boolean {
    return this.groupingIds.length > 0;
  }

  normalizeGrouping(): void {
    if (this.groupingIds.length === 0) {
      return;
    }
    const valid = this.layers.map((l: MarkupLayer) => l.id);
    this.groupingIds = this.groupingIds.filter((id: number) => valid.indexOf(id) >= 0);
  }

  cancelGrouping(): void {
    this.groupingIds = [];
  }

  deactivateAll(): void {
    this.layers.forEach((l: MarkupLayer) => {
      l.state.isActive = false;
    });
  }

  activateLayer(l: MarkupLayer): void {
    if (l.isLocked) {
      return;
    }
    this.deactivateAll();
    l.state.isActive = true;
  }

  clearSelections(): void {
    this.cancelGrouping();
    this.deactivateAll();
  }

  addLayer(l: MarkupLayer): void {
    this.cancelGrouping();
    this.deactivateAll();
    this.runEditorChange(() => {
      this.layers = this.layers.concat([l]);
    });
  }

  clearLayers(): void {
    if (this.layers.length === 0) {
      return;
    }
    this.cancelGrouping();
    this.runEditorChange(() => {
      this.layers = [];
    });
  }

  copyLayer(l: MarkupLayer): void {
    this.cancelGrouping();
    this.runEditorChange(() => {
      const copied = l.deepDuplicate();
      const i = this.layers.indexOf(l);
      const list = this.layers.slice();
      list.splice(Math.max(0, i), 0, copied);
      this.layers = list;
      this.activateLayer(copied);
    });
  }

  removeLayer(l: MarkupLayer): void {
    this.cancelGrouping();
    if (this.editId === l.id) {
      this.editId = -1;
    }
    this.runEditorChange(() => {
      this.layers = this.layers.filter((x: MarkupLayer) => x !== l);
    });
  }

  reorderLayers(list: MarkupLayer[]): void {
    this.runEditorChange(() => {
      this.layers = list;
    });
  }

  // updateLayerAt
  updateLayerAt(index: number, layer: MarkupLayer, commit: boolean): void {
    const current = this.layers[index];
    if (current === undefined) {
      return;
    }
    if (current.isLocked) {
      return;
    }
    const replace = (): void => {
      const list = this.layers.slice();
      list[index] = layer;
      this.layers = list;
    };
    if (commit) {
      this.runEditorChange(replace);
    } else {
      replace();
    }
  }

  replaceLayer(l: MarkupLayer, commit: boolean): void {
    const i = this.layers.findIndex((x: MarkupLayer) => x.id === l.id);
    if (i < 0) {
      return;
    }
    if (!commit) {
      this.beginHistoryTransaction();
    }
    this.updateLayerAt(i, l, commit);
  }

  updateLayerState(l: MarkupLayer, commit: boolean, block: (s: EditBoxState) => void, allowLocked: boolean = false):
    void {
    if (l.isLocked && !allowLocked) {
      return;
    }
    if (commit) {
      this.runEditorChange(() => {
        block(l.state);
        l.coerceGroupToBounds();
      });
    } else {
      block(l.state);
      l.coerceGroupToBounds();
    }
  }

  toggleLayerLock(l: MarkupLayer): void {
    this.cancelGrouping();
    this.runEditorChange(() => {
      const c = l.copy();
      c.isLocked = !l.isLocked;
      c.state.isActive = false;
      const i = this.layers.indexOf(l);
      if (i >= 0) {
        const list = this.layers.slice();
        list[i] = c;
        this.layers = list;
      }
    });
  }

  moveLayerBy(l: MarkupLayer, dx: number, dy: number): void {
    this.updateLayerState(l, true, (s: EditBoxState) => {
      if (l.isGroup()) {
        l.applyGroupGlobalChanges(1, dx, dy, 0);
      } else {
        s.moveBy(dx, dy, l.uiCornerRadiusPercent());
      }
    });
  }

  setLayerScale(l: MarkupLayer, scale: number, commit: boolean): void {
    this.updateLayerState(l, commit, (s: EditBoxState) => {
      if (l.isGroup()) {
        l.setGroupScalePrecisely(scale);
      } else {
        s.setScalePrecisely(scale, l.uiCornerRadiusPercent());
      }
    });
  }

  setLayerNormalizedPosition(l: MarkupLayer, x: number | null, y: number | null): void {
    this.updateLayerState(l, true, (s: EditBoxState) => {
      s.setNormalizedPosition(x, y, l.uiCornerRadiusPercent());
    });
  }

  toggleGroupingSelection(l: MarkupLayer): void {
    if (l.isLocked || this.layers.findIndex((x: MarkupLayer) => x.id === l.id) < 0) {
      return;
    }
    this.deactivateAll();
    this.groupingIds = this.groupingIds.indexOf(l.id) >= 0 ? this.groupingIds.filter((i: number) => i !== l.id) :
      this.groupingIds.concat([l.id]);
  }

  startGroupingSelection(l: MarkupLayer): void {
    if (l.isLocked || this.layers.findIndex((x: MarkupLayer) => x.id === l.id) < 0) {
      return;
    }
    const active = this.layers.find((x: MarkupLayer) => x.state.isActive && !x.isLocked);
    this.deactivateAll();
    const ids = this.groupingIds;
    let seeded = ids;
    if (ids.length === 0) {
      seeded = [];
      if (active !== undefined) {
        seeded.push(active.id);
      }
      if (seeded.indexOf(l.id) < 0) {
        seeded.push(l.id);
      }
    }
    if (seeded.length === 0) {
      this.groupingIds = [l.id];
    } else if (ids.length === 0) {
      this.groupingIds = seeded;
    } else if (seeded.indexOf(l.id) >= 0) {
      this.groupingIds = seeded.filter((i: number) => i !== l.id);
    } else {
      this.groupingIds = seeded.concat([l.id]);
    }
  }

  groupSelected(): void {
    const selected = this.layers.filter((l: MarkupLayer) => this.groupingIds.indexOf(l.id) >= 0);
    if (selected.length < 2) {
      return;
    }
    const bounds = combinedBounds(selected);
    if (bounds === null) {
      return;
    }
    const canvasOf = selected.find((l: MarkupLayer) => l.state.canvasW > 0 && l.state.canvasH > 0);
    if (canvasOf === undefined) {
      return;
    }
    const coerce = selected.every((l: MarkupLayer) => l.effectiveCoerceToBounds());
    const t = new LayerType(LT_SHAPE);
    t.color = 0;
    const st = new EditBoxState();
    st.isActive = true;
    st.canvasW = canvasOf.state.canvasW;
    st.canvasH = canvasOf.state.canvasH;
    const size = bounds.toSize();
    st.contentW = size.w;
    st.contentH = size.h;
    st.offsetX = bounds.cx();
    st.offsetY = bounds.cy();
    st.coerceToBounds = coerce;
    let group = new MarkupLayer(t, st);
    group.groupedLayers = selected.map((l: MarkupLayer) => l.childAt(bounds.cx(), bounds.cy()));
    group = group.withCoerceToBoundsRecursively(coerce);
    group.state.isActive = true;
    this.runEditorChange(() => {
      const ids = selected.map((l: MarkupLayer) => l.id);
      const first = this.layers.findIndex((l: MarkupLayer) => ids.indexOf(l.id) >= 0);
      const out: MarkupLayer[] = [];
      this.layers.forEach((l: MarkupLayer, i: number) => {
        if (i === first) {
          out.push(group);
        }
        if (ids.indexOf(l.id) < 0) {
          out.push(l);
        }
      });
      this.layers = out;
    });
    this.cancelGrouping();
  }

  ungroupLayer(l: MarkupLayer): void {
    if (!l.isGroup()) {
      return;
    }
    this.cancelGrouping();
    this.runEditorChange(() => {
      const restored = l.groupedLayers.map((c: MarkupLayer) => c.composeToParent(l));
      const list = this.layers.slice();
      const i = list.indexOf(l);
      if (i >= 0) {
        list.splice(i, 1, ...restored);
      }
      this.layers = list;
      if (restored.length > 0) {
        this.activateLayer(restored[0]);
      }
    });
  }

  // ------------------------------------------------------------------ background

  async setUri(uri: string): Promise<void> {
    if (isMarkupProjectName(fileNameOf(uri))) {
      await this.loadProject(uri);
    } else {
      await this.setImageUri(uri);
    }
  }

  async setImageUri(uri: string): Promise<void> {
    this.cancelGrouping();
    this.layers = [];
    this.loading = true;
    try {
      const li = await loadImage(uri);
      this.bgImage = li;
      let pm = li.pixelMap!;
      const m = Math.max(li.width, li.height);
      if (m > PREVIEW_MAX) {
        await pm.scale(PREVIEW_MAX / m, PREVIEW_MAX / m);
      }
      this.bgUri = uri;
      const b = new BackgroundBehavior();
      b.kind = BG_IMAGE;
      b.width = li.width;
      b.height = li.height;
      this.setBehavior(b);
      this.bgPm = pm;
      this.format = formatForExt(li.ext);
      autoContentColors(pm);
      this.resetHistory();
      this.registerChangesCleared();
    } catch (e) {
      if (this.bgPm === undefined) {
        this.resetState();
      }
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.loading = false;
  }

  resetState(): void {
    clearProjectCache(this.ctx());
    this.bgPm = undefined;
    this.bgImage = undefined;
    this.bgUri = '';
    this.setBehavior(new BackgroundBehavior());
    this.layers = [];
    this.editId = -1;
    this.cancelGrouping();
    this.closeLayersSelection();
    this.resetHistory();
    this.registerChangesCleared();
    this.zoom = 1;
    this.zoomX = 0;
    this.zoomY = 0;
  }

  openBgSetup(): void {
    this.bgW = `${Math.round(vp2px(AppStorage.get<number>('screenWidthVp') ?? 400))}`;
    this.bgH = `${Math.round(vp2px(AppStorage.get<number>('screenHeightVp') ?? 800))}`;
    this.bgSheetColor = 0xFFFFFFFF;
    this.showBgSetup = true;
  }

  startDrawOnBackground(): void {
    const w = parseInt(this.bgW);
    const h = parseInt(this.bgH);
    const b = new BackgroundBehavior();
    b.kind = BG_COLOR;
    b.width = isNaN(w) || w <= 0 ? 1 : w;
    b.height = isNaN(h) || h <= 0 ? 1 : h;
    b.color = this.bgSheetColor;
    this.showBgSetup = false;
    this.bgUri = '';
    this.bgImage = undefined;
    this.bgPm = undefined;
    this.layers = [];
    this.cancelGrouping();
    this.format = FORMATS[1];
    this.setBehavior(b);
    this.resetHistory();
    this.registerChangesCleared();
  }

  updateBackgroundColor(c: number): void {
    this.runEditorChange(() => {
      if (this.behavior.kind === BG_COLOR) {
        const b = this.behavior.copy();
        b.color = c;
        this.behavior = b;
      }
    });
  }

  resizeBackgroundCanvas(reqW: number, reqH: number): void {
    if (this.behavior.kind !== BG_COLOR) {
      return;
    }
    const w = reqW > 0 ? reqW : this.behavior.width;
    const h = reqH > 0 ? reqH : this.behavior.height;
    if (w === this.behavior.width && h === this.behavior.height) {
      return;
    }
    this.runEditorChange(() => {
      const b = this.behavior.copy();
      b.width = w;
      b.height = h;
      this.behavior = b;
      this.layers.forEach((l: MarkupLayer) => {
        l.state.preserveGeometryOnNextCanvasResize = true;
      });
    });
  }

  // ------------------------------------------------------------------ projects

  createProjectFilename(): string {
    let base = 'Markup';
    if (this.behavior.kind === BG_IMAGE && this.bgUri.length > 0) {
      const n = fileNameOf(this.bgUri);
      const i = n.lastIndexOf('.');
      const b = i > 0 ? n.substring(0, i) : n;
      if (b.trim().length > 0) {
        base = b;
      }
    }
    return `${base}_${formatDate('yyyy-MM-dd_HH-mm-ss')}.${MARKUP_PROJECT_EXT}`;
  }

  projectData(): MarkupProjectData {
    const p = new MarkupProjectData();
    p.background = this.behavior.copy();
    p.backgroundUri = this.bgUri;
    p.layers = this.layers;
    const prev = this.history.length >= 2 ? this.history[this.history.length - 2] : undefined;
    p.lastLayers = prev !== undefined ? prev.layers.map((j: LayerJson) => layerFromJson(j)) : [];
    const undone = this.redoHistory.length > 0 ? this.redoHistory[this.redoHistory.length - 1] : undefined;
    p.undoneLayers = undone !== undefined ? undone.layers.map((j: LayerJson) => layerFromJson(j)) : [];
    const toEntry = (s: HistorySnap): ProjectHistoryEntry => {
      const e = new ProjectHistoryEntry();
      e.background = s.bg.copy();
      e.backgroundUri = s.bgUri;
      e.layers = s.layers.map((j: LayerJson) => layerFromJson(j));
      return e;
    };
    p.history = this.history.map(toEntry);
    p.redoHistory = this.redoHistory.map(toEntry);
    return p;
  }

  async saveProject(): Promise<void> {
    let uri = '';
    try {
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [this.createProjectFilename()];
      const res = await new picker.DocumentViewPicker(this.ctx()).save(opts);
      if (res.length === 0) {
        return;
      }
      uri = res[0];
    } catch (e) {
      return;
    }
    this.busy = true;
    try {
      this.finalizePending();
      const bytes = await buildProjectArchive(this.projectData());
      const f = fs.openSync(uri, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer);
      fs.closeSync(f);
      this.registerChangesCleared();
      showConfetti();
      toasts.showToast({ message: tr('saved_to_custom') });
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async openProjectPicker(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = [`Image Toolbox|.${MARKUP_PROJECT_EXT},.zip`];
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (res.length > 0) {
        await this.setUri(res[0]);
      }
    } catch (e) {
    }
  }

  async loadProject(uri: string): Promise<void> {
    this.loading = true;
    const res = await openProjectArchive(this.ctx(), uri);
    if (res.project !== undefined) {
      const p = res.project;
      this.cancelGrouping();
      this.layers = [];
      if (p.background.kind === BG_IMAGE) {
        try {
          const li = await loadImage(p.backgroundUri);
          this.bgImage = li;
          let pm = li.pixelMap!;
          const m = Math.max(li.width, li.height);
          if (m > PREVIEW_MAX) {
            await pm.scale(PREVIEW_MAX / m, PREVIEW_MAX / m);
          }
          this.bgPm = pm;
          p.background.width = li.width;
          p.background.height = li.height;
          this.format = formatForExt(li.ext);
          autoContentColors(pm);
        } catch (e) {
          this.bgPm = undefined;
        }
        this.bgUri = p.backgroundUri;
      } else {
        this.bgPm = undefined;
        this.bgImage = undefined;
        this.bgUri = '';
      }
      this.setBehavior(p.background);
      this.layers = p.layers;
      if (p.history.length > 0 || p.redoHistory.length > 0) {
        const toSnap = (e: ProjectHistoryEntry): HistorySnap =>
        new HistorySnap(e.background, e.backgroundUri, e.layers.map((l: MarkupLayer) => layerToJson(l)));
        const current = this.currentSnapshot();
        let hist = p.history.map(toSnap);
        if (hist.length === 0) {
          hist = [current];
        } else if (hist[hist.length - 1].key !== current.key) {
          hist = hist.concat([current]).slice(-MAX_HISTORY);
        }
        this.history = hist.slice(-MAX_HISTORY);
        this.redoHistory = p.redoHistory.map(toSnap).slice(-MAX_HISTORY);
      } else {
        const current = this.currentSnapshot();
        const prev = new HistorySnap(current.bg, current.bgUri,
          p.lastLayers.map((l: MarkupLayer) => layerToJson(l)));
        const redone = new HistorySnap(current.bg, current.bgUri,
          p.undoneLayers.map((l: MarkupLayer) => layerToJson(l)));
        this.history = prev.key !== current.key ? [prev, current] : [current];
        this.redoHistory = redone.key !== current.key ? [redone] : [];
      }
      this.pending = null;
      this.updateHistoryCounts();
      setTimeout(() => this.registerChangesCleared(), 2000);
    } else {
      showFailureToast(res.error);
    }
    this.loading = false;
  }

  // ------------------------------------------------------------------ output

  canWriteExif(): boolean {
    return EXIF_EXTS.indexOf(this.format.ext) >= 0;
  }

  canvasSizeVp(): Size2 {
    const ratio = this.canvasRatio();
    const aw = Math.max(1, this.mainW - 32);
    const ah = Math.max(1, this.mainH - 32);
    let w = aw;
    let h = w / ratio;
    if (h > ah) {
      h = ah;
      w = h * ratio;
    }
    return new Size2(w, h);
  }

  canvasRatio(): number {
    if (this.behavior.kind === BG_IMAGE && this.bgPm !== undefined) {
      const i = this.bgPm.getImageInfoSync();
      return i.size.width / Math.max(1, i.size.height);
    }
    if (this.behavior.kind === BG_COLOR) {
      return this.behavior.width / Math.max(1, this.behavior.height);
    }
    const sw = AppStorage.get<number>('screenWidthVp') ?? 400;
    const sh = AppStorage.get<number>('screenHeightVp') ?? 800;
    return sw / sh;
  }

  canvasPx(): Size2 {
    const s = this.canvasSizeVp();
    return new Size2(Math.round(vp2px(s.w)), Math.round(vp2px(s.h)));
  }

  async fullBackground(): Promise<image.PixelMap | undefined> {
    if (this.behavior.kind === BG_IMAGE && this.bgUri.length > 0) {
      const li = await loadImage(this.bgUri);
      return li.pixelMap;
    }
    if (this.behavior.kind === BG_COLOR) {
      const w = this.behavior.width;
      const h = this.behavior.height;
      const pm = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
        size: { width: w, height: h },
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: true
      });
      const c = new drawing.Canvas(pm);
      const col = this.behavior.color;
      c.drawColor({ alpha: (col >>> 24) & 0xFF, red: (col >>> 16) & 0xFF, green: (col >>> 8) & 0xFF, blue: col & 0xFF });
      return pm;
    }
    return undefined;
  }

  sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, ms);
    });
  }

  // renderLayers: the layers (deactivated) taken from the screen at the image's scale and drawn over the full
  // background; with a non-SrcOver layer the whole canvas is taken (the blend needs the background under it)
  async renderLayers(): Promise<image.PixelMap | undefined> {
    this.cancelled = false;
    this.deactivateAll();
    this.contextVisible = false;
    await this.sleep(320);
    const bg = await this.fullBackground();
    if (bg === undefined || this.cancelled) {
      return undefined;
    }
    const visible = this.layers.filter((l: MarkupLayer) => l.state.isVisible);
    if (visible.length === 0) {
      return bg;
    }
    const info = bg.getImageInfoSync();
    const W = info.size.width;
    const H = info.size.height;
    const cv = this.canvasPx();
    const ratio = Math.min(W / Math.max(1, cv.w), H / Math.max(1, cv.h));
    const allSrcOver = this.layers.every((l: MarkupLayer) => l.flatten().every((x: MarkupLayer) =>
    x.blendingMode === BLEND_SRC_OVER));
    const snapshot = this.getUIContext().getComponentSnapshot();
    if (allSrcOver) {
      const snap = await snapshot.get(LAYERS_ID, { scale: ratio, waitUntilRenderFinished: true });
      if (this.cancelled) {
        return undefined;
      }
      const c = new drawing.Canvas(bg);
      const si = snap.getImageInfoSync();
      const dw = si.size.width;
      const dh = si.size.height;
      c.drawImageRect(snap, { left: (W - dw) / 2, top: (H - dh) / 2, right: (W + dw) / 2, bottom: (H + dh) / 2 });
      snap.release();
      return bg;
    }
    const snap = await snapshot.get(CANVAS_ID, { scale: ratio, waitUntilRenderFinished: true });
    bg.release();
    return snap;
  }

  async output(): Promise<ArrayBuffer | undefined> {
    const pm = await this.renderLayers();
    if (pm === undefined || this.cancelled) {
      return undefined;
    }
    let data = await encodeFormat(pm, this.format, 100);
    pm.release();
    if (this.keepExif && this.canWriteExif() && this.bgImage !== undefined) {
      try {
        data = await withExif(this.ctx(), data, await readExif(this.bgImage.uri));
      } catch (e) {
      }
    }
    return data;
  }

  outName(data: ArrayBuffer): string {
    let w = this.behavior.width;
    let h = this.behavior.height;
    try {
      const src = image.createImageSource(data);
      const info = src.getImageInfoSync();
      w = info.size.width;
      h = info.size.height;
      src.release();
    } catch (e) {
    }
    const t = SaveTarget.of(this.bgImage?.uri ?? '', w, h, this.format.ext);
    t.data = new Uint8Array(data);
    return constructImageFilename(t);
  }

  async save(): Promise<void> {
    this.busy = true;
    try {
      const data = await this.output();
      this.busy = false;
      if (!data || this.cancelled) {
        return;
      }
      const uri = await saveWithPicker(this.ctx(), this.outName(data), data,
        this.bgImage ? this.bgImage.uri : undefined);
      if (uri.length > 0) {
        this.registerChangesCleared();
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async share(): Promise<void> {
    this.busy = true;
    try {
      const data = await this.output();
      this.busy = false;
      if (data && !this.cancelled) {
        await shareData(this.ctx(), this.outName(data), data, this.format.mime);
        showConfetti();
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async copy(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.renderLayers();
      if (pm && !this.cancelled) {
        await copyImageToClipboard(pm);
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
    }
    this.busy = false;
  }

  async cacheCurrent(): Promise<string[]> {
    this.busy = true;
    try {
      const data = await this.output();
      if (!data || this.cancelled) {
        return [];
      }
      return [writeCache(this.ctx(), this.outName(data), data)];
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as BusinessError).message ?? ''));
      return [];
    } finally {
      this.busy = false;
    }
  }

  // ------------------------------------------------------------------ side menu state

  closeLayersSelection(): void {
    this.showLayers = false;
    this.contextVisible = false;
    this.adjustable = 0;
    this.cancelGrouping();
    if (this.menuPushed) {
      popBackHandler(this.menuBackHandler);
      this.menuPushed = false;
    }
  }

  openLayersSelection(): void {
    this.showLayers = true;
    if (!this.menuPushed) {
      pushBackHandler(this.menuBackHandler);
      this.menuPushed = true;
    }
  }

  toggleLayersSelection(): void {
    if (this.showLayers) {
      this.closeLayersSelection();
    } else {
      this.openLayersSelection();
    }
  }

  requestContextOptions(waitForActive: boolean): void {
    this.openLayersSelection();
    if (waitForActive || this.activeLayer() !== undefined) {
      setTimeout(() => {
        if (this.activeLayer() !== undefined) {
          this.contextVisible = true;
        }
      }, 50);
    }
  }

  // coerceSideMenuTranslation
  coerceMenu(tx: number, ty: number, scale: number): Vec {
    const pw = this.rootW;
    const ph = this.rootH;
    const mw = this.menuW;
    const mh = this.menuH;
    if (pw <= 0 || ph <= 0 || mw <= 0 || mh <= 0) {
      return new Vec(tx, ty);
    }
    const shw = mw * scale / 2;
    const shh = mh * scale / 2;
    const icx = pw - mw / 2;
    const icy = ph / 2;
    const safe = (v: number, lo: number, hi: number): number => lo <= hi ? Math.max(lo, Math.min(hi, v)) : (lo + hi) / 2;
    const cx = safe(icx + tx, shw, pw - shw);
    const cy = safe(icy + ty, shh, ph - shh);
    return new Vec(cx - icx, cy - icy);
  }

  // ------------------------------------------------------------------ gestures on the canvas

  onLayerGestureStart(): void {
    const a = this.activeLayer();
    this.gestureLayer = a !== undefined ? a : null;
    if (this.gestureLayer !== null) {
      this.beginHistoryTransaction();
    }
  }

  applyGesture(zoom: number, dxVp: number, dyVp: number, rot: number): void {
    const l = this.gestureLayer;
    if (l === null) {
      return;
    }
    const cv = this.canvasPx();
    this.updateLayerState(l, false, (s: EditBoxState) => {
      if (l.isGroup()) {
        l.applyGroupGlobalChanges(zoom, vp2px(dxVp), vp2px(dyVp), rot);
      } else if (s.contentW > 0 && s.contentH > 0) {
        s.applyGlobalChanges(s.canvasW > 0 ? s.canvasW : cv.w, s.canvasH > 0 ? s.canvasH : cv.h, s.content(),
          l.uiCornerRadiusPercent(), zoom, vp2px(dxVp), vp2px(dyVp), rot);
      }
    });
  }

  onLayerGestureEnd(): void {
    if (this.gestureLayer !== null) {
      this.commitHistoryTransaction();
    }
  }

  // ------------------------------------------------------------------ UI: small pieces

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void, bg: () => string = () => '',
    fg: () => string = () => '', size: number = 48) {
    MkIconButton({
      icon: icon,
      label: label,
      isEnabled: enabled(),
      bg: bg(),
      fg: fg(),
      btnSize: size,
      onTap: action
    })
  }

  @Builder
  Pref(icon: string, title: string, sub: string, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub)
          .fontSize(12)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(action)
  }

  @Builder
  NoData() {
    Column({ space: 12 }) {
      this.Pref('Outlined.ImagesMode', tr('layers_on_image'), tr('layers_on_image_sub'), () => this.onPickMore())
      this.Pref('Outlined.ImagesearchRoller', tr('layers_on_background'), tr('layers_on_background_sub'),
        () => this.openBgSetup())
      this.Pref('Outlined.Unarchive', tr('open_markup_project'), tr('open_markup_project_sub'),
        () => this.openProjectPicker())
    }
    .width('100%')
    .padding(12)
  }

  @Builder
  TopBar() {
    Row() {
      this.IconBtn('Rounded.ArrowBack', tr('exit'), () => true, () => this.onBack())
      Text(this.loading ? tr('loading') : tr('markup_layers'))
        .fontSize(22)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 8 })
        .maxLines(1)
      this.IconBtn('Rounded.Tune', tr('properties'), () => true, () => {
        this.sheetOpen = !this.sheetOpen;
      })
      this.IconBtn('Outlined.DeleteSweep', tr('clear'), () => this.layers.length > 0, () => this.clearLayers())
      ShareActions({
        onShare: () => {
          this.share();
        },
        onCopy: () => {
          this.copy();
        },
        prepareEdit: () => this.cacheCurrent()
      })
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Fab(icon: string, label: string, color: string, content: string, action: () => void, long: () => void) {
    Row() {
      AppIcon({ name: icon, color: content })
    }
    .width(56)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(16)
    .backgroundColor(color)
    .shadow(fabShadow())
    .accessibilityText(label)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => long()),
      TapGesture().onAction(() => action())))
  }

  // MarkupLayersActions: layers toggle, the add-layer options, undo / redo
  @Builder
  Actions() {
    Scroll() {
      Row() {
        Row() {
          AppIcon({
            name: 'Rounded.Layers',
            color: this.showLayers ? this.colors.onTertiary : this.colors.onSurface
          })
        }
        .width(48)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(24)
        .backgroundColor(this.showLayers ? this.colors.tertiary : Color.Transparent)
        .enabled(this.layers.length > 0)
        .opacity(this.layers.length > 0 ? 1 : 0.38)
        .gesture(GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ duration: 400 }).onAction(() => this.requestContextOptions(false)),
          TapGesture().onAction(() => this.toggleLayersSelection())))

        Row() {
          this.IconBtn('Outlined.AddSticky', tr('add'), () => true, () => {
            this.updateParams((p: ParamsJson) => {
              p.isOptionsExpanded = !p.isOptionsExpanded;
            });
          }, () => this.params.isOptionsExpanded ? this.colors.secondaryContainer : '',
            () => this.params.isOptionsExpanded ? this.colors.onSecondaryContainer : '')
          if (this.params.isOptionsExpanded) {
            Row() {
              this.IconBtn('Outlined.TextSticky', tr('text'), () => true, () => {
                this.textInput = '';
                this.showText = true;
              }, () => '', () => '', 40)
              this.IconBtn('Outlined.ImageSticky', tr('image'), () => true, () => {
                this.pickLayerImage();
              }, () => '', () => '', 40)
              this.IconBtn('Outlined.EmojiSticky', tr('emoji'), () => true, () => {
                this.emojiTarget = 1;
              }, () => '', () => '', 40)
              this.IconBtn('Outlined.StarSticky', tr('shape'), () => true, () => {
                this.shapeSel = -1;
                this.showShape = true;
              }, () => '', () => '', 40)
            }
            .padding({ right: 4 })
            .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0 })))
          }
        }
        .borderRadius(24)
        .backgroundColor(this.params.isOptionsExpanded ? this.colors.surface : Color.Transparent)
        .animation({ duration: motion(250) })

        Blank().width(8)
        Row() {
          this.IconBtn('Rounded.Undo', 'Undo', () => this.canUndo(), () => this.undo())
          this.IconBtn('Rounded.Redo', 'Redo', () => this.canRedo(), () => this.redo())
        }
        .borderRadius(24)
        .backgroundColor(this.colors.surface)

        Blank().width(8)
      }
      .padding({ bottom: 2 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .layoutWeight(1)
    .align(Alignment.Start)
  }

  @Builder
  Buttons() {
    Row() {
      this.Actions()
      if (this.behavior.kind !== BG_COLOR) {
        this.Fab('Rounded.AddPhotoAlt', tr('pick_image_alt'), this.colors.tertiaryContainer,
          this.colors.onTertiaryContainer, () => this.onPickMore(), () => this.onPickMoreLong())
        Blank().width(8).layoutWeight(0)
      }
      this.Fab('Rounded.Save', tr('save'), this.colors.primaryContainer, this.colors.onPrimaryContainer,
        () => this.save(), () => openOneTimeSave(() => this.save()))
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  // ------------------------------------------------------------------ canvas

  @Builder
  LayerItem(l: MarkupLayer, i: number) {
    if (l.isGroup()) {
      GroupLayerView({
        layer: l,
        canvasW: this.canvasPx().w,
        canvasH: this.canvasPx().h,
        interactive: !l.isLocked,
        primary: this.colors.primary,
        onTap: () => this.onLayerTap(l),
        onLongTap: () => this.onLayerLongTap(l)
      })
    } else {
      MarkupLayerView({
        layer: l,
        canvasW: this.canvasPx().w,
        canvasH: this.canvasPx().h,
        interactive: !l.isLocked,
        primary: this.colors.primary,
        onTap: () => this.onLayerTap(l),
        onLongTap: () => this.onLayerLongTap(l)
      })
    }
  }

  onLayerTap(l: MarkupLayer): void {
    if (l.state.isActive) {
      this.editId = l.id;
    } else {
      this.activateLayer(l);
    }
  }

  onLayerLongTap(l: MarkupLayer): void {
    if (!l.state.isActive) {
      this.activateLayer(l);
    }
    this.requestContextOptions(true);
  }

  @Builder
  Main() {
    Stack() {
      Stack() {
        Stack() {
          TransparencyChecker()
          if (this.behavior.kind === BG_COLOR) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor('#' + (this.behavior.color >>> 0).toString(16).padStart(8, '0'))
          } else if (this.bgPm !== undefined) {
            Image(this.bgPm)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Fill)
              .interpolation(ImageInterpolation.High)
          }
          Stack() {
            ForEach(this.layers, (l: MarkupLayer, i: number) => {
              this.LayerItem(l, i)
            }, (l: MarkupLayer) => `${l.id}-${l.uid}`)
          }
          .id(LAYERS_ID)
          .width('100%')
          .height('100%')
          .clip(true)
          .hitTestBehavior(HitTestMode.Transparent)
        }
        .id(CANVAS_ID)
        .width(this.canvasSizeVp().w)
        .height(this.canvasSizeVp().h)
        .clip(true)
        .borderRadius(2)
        .border({ width: 1, color: this.colors.outlineVariant, radius: 2 })
        .backgroundColor(this.colors.surfaceContainerLow)
        .blendMode(BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN)
        .gesture(GestureGroup(GestureMode.Parallel,
          PanGesture({ distance: 4 })
            .onActionStart(() => {
              this.lastPanX = 0;
              this.lastPanY = 0;
              if (this.activeLayer() !== undefined) {
                this.onLayerGestureStart();
              }
            })
            .onActionUpdate((e: GestureEvent) => {
              const dx = e.offsetX - this.lastPanX;
              const dy = e.offsetY - this.lastPanY;
              this.lastPanX = e.offsetX;
              this.lastPanY = e.offsetY;
              if (this.gestureLayer !== null) {
                // the canvas may be zoomed: the finger moves in screen space
                this.applyGesture(1, dx / this.zoom, dy / this.zoom, 0);
              } else if (this.zoom > 1) {
                this.zoomX += dx;
                this.zoomY += dy;
              }
            })
            .onActionEnd(() => {
              this.onLayerGestureEnd();
              this.gestureLayer = null;
            }),
          PinchGesture()
            .onActionStart(() => {
              this.lastPinch = 1;
              if (this.activeLayer() !== undefined && this.gestureLayer === null) {
                this.onLayerGestureStart();
              }
            })
            .onActionUpdate((e: GestureEvent) => {
              const z = e.scale / Math.max(0.0001, this.lastPinch);
              this.lastPinch = e.scale;
              if (this.gestureLayer !== null) {
                this.applyGesture(z, 0, 0, 0);
              } else {
                this.zoom = Math.max(1, Math.min(10, this.zoom * z));
                if (this.zoom === 1) {
                  this.zoomX = 0;
                  this.zoomY = 0;
                }
              }
            })
            .onActionEnd(() => {
              this.onLayerGestureEnd();
              this.gestureLayer = null;
            }),
          RotationGesture()
            .onActionStart(() => {
              this.lastRotation = 0;
              if (this.activeLayer() !== undefined && this.gestureLayer === null) {
                this.onLayerGestureStart();
              }
            })
            .onActionUpdate((e: GestureEvent) => {
              const r = e.angle - this.lastRotation;
              this.lastRotation = e.angle;
              if (this.gestureLayer !== null) {
                this.applyGesture(1, 0, 0, r);
              }
            })
            .onActionEnd(() => {
              this.onLayerGestureEnd();
              this.gestureLayer = null;
            })))
      }
      .scale({ x: this.zoom, y: this.zoom })
      .translate({ x: this.zoomX, y: this.zoomY })
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .onAreaChange((_o: Area, n: Area) => {
      this.mainW = n.width as number;
      this.mainH = n.height as number;
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      TapGesture({ count: 2 }).onAction(() => {
        if (this.activeLayer() === undefined) {
          this.getUIContext().animateTo({ duration: motion(250) }, () => {
            if (this.zoom > 1) {
              this.zoom = 1;
              this.zoomX = 0;
              this.zoomY = 0;
            } else {
              this.zoom = 2.5;
            }
          });
        }
      }),
      TapGesture().onAction(() => {
        this.deactivateAll();
      })))
  }

  // ------------------------------------------------------------------ controls

  @Builder
  SwitchRow(icon: string, title: string, sub: () => string, on: () => boolean, toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(sheetContentColor(this.colors))
    .onClick(toggle)
  }

  // ResizeImageField + Apply (BackgroundCanvasSizeControls)
  @Builder
  CanvasSizeControls() {
    Column({ space: 4 }) {
      Row({ space: 4 }) {
        this.SizeField(tr('width', ' '), this.canvasEditW.length > 0 ? this.canvasEditW : `${this.behavior.width}`,
          (v: string) => {
            this.canvasEditW = v;
          }, { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 })
        this.SizeField(tr('height', ' '), this.canvasEditH.length > 0 ? this.canvasEditH : `${this.behavior.height}`,
          (v: string) => {
            this.canvasEditH = v;
          }, { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
      }
      .width('100%')
      .padding(8)
      .borderRadius(this.canApplyCanvas() ? { topLeft: 24, topRight: 24, bottomLeft: 4, bottomRight: 4 } : 24)
      .backgroundColor(sheetContentColor(this.colors))
      .border(containerBorder(this.colors))

      if (this.canApplyCanvas()) {
        Button(tr('apply'))
          .width('100%')
          .height(48)
          .shadow(buttonShadow(0.5))
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 24, bottomRight: 24 })
          .onClick(() => {
            this.resizeBackgroundCanvas(this.editedW(), this.editedH());
            this.canvasEditW = '';
            this.canvasEditH = '';
          })
      }
    }
    .width('100%')
  }

  editedW(): number {
    const v = parseInt(this.canvasEditW);
    return this.canvasEditW.length === 0 ? this.behavior.width : (isNaN(v) ? 0 : v);
  }

  editedH(): number {
    const v = parseInt(this.canvasEditH);
    return this.canvasEditH.length === 0 ? this.behavior.height : (isNaN(v) ? 0 : v);
  }

  canApplyCanvas(): boolean {
    const w = this.editedW();
    const h = this.editedH();
    return w > 0 && h > 0 && (w !== this.behavior.width || h !== this.behavior.height);
  }

  @Builder
  SizeField(label: string, value: string, onChange: (v: string) => void, radius: BorderRadiuses) {
    Column() {
      Text(label.trim())
        .fontSize(12)
        .fontColor(this.colors.onSurfaceVariant)
        .padding({ left: 16, top: 8 })
      TextInput({ text: value })
        .type(InputType.Number)
        .fontSize(18)
        .fontColor(this.colors.onSurface)
        .backgroundColor(Color.Transparent)
        .onChange((v: string) => {
          const n = parseInt(v.replace(/[^0-9]/g, ''));
          const r = isNaN(n) ? '' : `${Math.min(8192, n)}`;
          if (r !== value) {
            onChange(r.length === 0 ? '0' : r);
          }
        })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(radius)
    .border({ width: 1, color: this.colors.outline, radius: radius })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      if (this.behavior.kind === BG_COLOR) {
        Column() {
          ColorRowSelector({
            value: this.behavior.color,
            title: tr('background_color'),
            icon: 'Outlined.BackgroundColor',
            onChange: (c: number) => this.updateBackgroundColor(c)
          })
        }
        .width('100%')
        .borderRadius(24)
        .border(containerBorder(this.colors))
        .backgroundColor(sheetContentColor(this.colors))

        this.CanvasSizeControls()
      }
      Column() {
        this.SwitchRow('Outlined.Exif', tr('keep_exif'),
          () => appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? tr('always_clear_exif_sub') :
            (this.canWriteExif() ? tr('keep_exif_sub') : tr('image_exif_warning', this.format.title)),
          () => this.keepExif, () => {
            if (this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
              this.keepExif = !this.keepExif;
              this.registerChanges();
            }
          })
      }
      .opacity(this.canWriteExif() && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false) ? 1 : 0.5)

      Row() {
        IconBox({ name: 'Outlined.Archive' })
        Column() {
          Text(tr('save_markup_project')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('save_markup_project_sub'))
            .fontSize(12)
            .lineHeight(16)
            .fontColor(this.colors.onSurface)
            .opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16 })
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .border(containerBorder(this.colors))
      .backgroundColor(sheetContentColor(this.colors))
      .onClick(() => {
        this.saveProject();
      })

      Column({ space: 4 }) {
        EnhancedSliderItem({
          value: this.params.sideMenuScale,
          title: tr('markup_layers_side_menu_scale'),
          icon: 'Outlined.ImageResize',
          min: 0.5,
          max: 1,
          decimals: 2,
          radius: R_TOP,
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => this.updateParams((p: ParamsJson) => {
            p.sideMenuScale = round(v, 2);
          })
        })
        EnhancedSliderItem({
          value: this.params.sideMenuAlpha,
          title: tr('markup_layers_side_menu_alpha'),
          icon: 'Rounded.Opacity',
          min: 0.5,
          max: 1,
          decimals: 2,
          radius: R_BOTTOM,
          containerColor: sheetContentColor(this.colors),
          onValue: (v: number) => this.updateParams((p: ParamsJson) => {
            p.sideMenuAlpha = round(v, 2);
          })
        })
      }

      FormatSelector({
        // forceEnabled = backgroundBehavior is BackgroundBehavior.Color
        forceEnabled: this.behavior.kind === BG_COLOR,
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        cardColor: sheetContentColor(this.colors),
        onSelect: (f: ImageFormatInfo) => {
          this.format = f;
          this.registerChanges();
        }
      })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
  }

  // ------------------------------------------------------------------ side menu

  @Builder
  LayerPreview(l: MarkupLayer) {
    Stack() {
      if (l.isGroup()) {
        this.GroupPreview(l)
      } else {
        Stack() {
          MarkupLayerView({
            layer: this.previewCopy(l),
            canvasW: l.state.canvasW > 0 ? l.state.canvasW : this.canvasPx().w,
            canvasH: l.state.canvasH > 0 ? l.state.canvasH : this.canvasPx().h,
            interactive: false,
            editable: false,
            showSelectionBackground: false,
            primary: this.colors.primary
          })
        }
        .width(px2vp(Math.max(1, l.state.contentW)) * 2)
        .height(px2vp(Math.max(1, l.state.contentH)) * 2)
        .scale({ x: this.previewFit(l), y: this.previewFit(l) })
      }
    }
    .width(ROW_H - 12)
    .height(ROW_H - 12)
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
  }

  // the layer content fitted into the preview box with its rotation, flips and alpha (no offset)
  previewCopy(l: MarkupLayer): MarkupLayer {
    const c = l.renderCopy();
    c.state.scale = 1;
    c.state.offsetX = 0;
    c.state.offsetY = 0;
    c.state.isVisible = true;
    return c;
  }

  // calculatePreviewFitScale: the rotated content fitted into the preview box (never enlarged)
  previewFit(l: MarkupLayer): number {
    const cw = px2vp(Math.max(1, l.state.contentW));
    const ch = px2vp(Math.max(1, l.state.contentH));
    const a = l.state.rotation * Math.PI / 180;
    const cs = Math.abs(Math.cos(a));
    const sn = Math.abs(Math.sin(a));
    const rw = cw * cs + ch * sn;
    const rh = cw * sn + ch * cs;
    const box = (ROW_H - 12) * 0.96 - 8;
    return Math.max(0, Math.min(1, Math.min(box / Math.max(1, rw), box / Math.max(1, rh))));
  }

  @Builder
  GroupPreview(g: MarkupLayer) {
    Stack() {
      ForEach(groupPreview(g).layers, (l: MarkupLayer) => {
        MarkupLayerView({
          layer: l,
          canvasW: l.state.canvasW,
          canvasH: l.state.canvasH,
          referenceSize: groupPreview(g).referenceSize,
          interactive: false,
          editable: false,
          showSelectionBackground: false,
          primary: this.colors.primary
        })
      }, (l: MarkupLayer, i: number) => `${l.id}-${i}`)
    }
    .width(px2vp(groupPreview(g).size.w))
    .height(px2vp(groupPreview(g).size.h))
    .scale({
      x: Math.min(1, ((ROW_H - 12) * 0.96 - 8) / Math.max(1, px2vp(groupPreview(g).size.w)),
        ((ROW_H - 12) * 0.96 - 8) / Math.max(1, px2vp(groupPreview(g).size.h))),
      y: Math.min(1, ((ROW_H - 12) * 0.96 - 8) / Math.max(1, px2vp(groupPreview(g).size.w)),
        ((ROW_H - 12) * 0.96 - 8) / Math.max(1, px2vp(groupPreview(g).size.h)))
    })
  }

  typeIcon(l: MarkupLayer): string {
    if (l.isGroup()) {
      return 'Outlined.StackSticky';
    }
    switch (l.type.kind) {
      case LT_IMAGE:
        return 'Outlined.ImageSticky';
      case LT_STICKER:
        return 'Outlined.EmojiSticky';
      case LT_TEXT:
        return 'Outlined.TextSticky';
      default:
        return 'Outlined.StarSticky';
    }
  }

  @Builder
  LayerRow(l: MarkupLayer) {
    Row() {
      AppIcon({ name: l.state.isVisible ? 'Rounded.Visibility' : 'Rounded.VisibilityOff', color: this.colors.onSurface })
        .onClick(() => {
          this.updateLayerState(l, true, (s: EditBoxState) => s.setVisible(!s.isVisible), true);
        })
      Stack({ alignContent: Alignment.TopStart }) {
        Stack() {
          TransparencyChecker()
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(hexAlpha(this.colors.primary,
              0.16 * (l.state.isActive || this.groupingIds.indexOf(l.id) >= 0 ? 1 : 0)))
          this.LayerPreview(l)
        }
        .width(ROW_H)
        .height(ROW_H)

        Column()
          .width(ROW_H)
          .height(ROW_H)
          .borderRadius(4)
          .border({ width: 1.5, color: this.colors.primary, style: BorderStyle.Dashed })
          .opacity(l.state.isActive || this.groupingIds.indexOf(l.id) >= 0 ? 1 : 0)
          .animation({ duration: motion(200) })
          .hitTestBehavior(HitTestMode.None)
        Row() {
          AppIcon({ name: this.typeIcon(l), color: this.colors.onPrimaryContainer, iconSize: 13 })
        }
        .padding(2)
        .margin(3)
        .borderRadius(4)
        .backgroundColor(hexAlpha(this.colors.primaryContainer, 0.8))
        .hitTestBehavior(HitTestMode.None)

        if (l.isLocked) {
          Row() {
            AppIcon({ name: 'Rounded.Lock', color: this.colors.onSurface, iconSize: 16 })
          }
          .padding(4)
          .borderRadius(4)
          .backgroundColor(this.colors.surfaceContainerHigh)
          .position({ x: ROW_H - 34, y: 6 })
          .onClick(() => this.toggleLayerLock(l))
        }
      }
      .width(ROW_H)
      .height(ROW_H)
      .borderRadius(4)
      .clip(true)
      .margin({ left: 8, right: 8 })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => this.startGroupingSelection(l)),
        TapGesture().onAction(() => {
          if (this.isGrouping()) {
            this.toggleGroupingSelection(l);
          } else if (!l.isLocked) {
            this.activateLayer(l);
          }
        })))

      AppIcon({ name: 'Rounded.DragHandle', color: this.colors.onSurface })
        .opacity(this.isGrouping() ? 0.35 : 1)
        .gesture(GestureGroup(GestureMode.Sequence,
          LongPressGesture({ duration: 300 }).onAction(() => {
            if (!this.isGrouping()) {
              this.dragId = l.id;
              this.dragDy = 0;
            }
          }),
          PanGesture({ direction: PanDirection.Vertical, distance: 1 })
            .onActionUpdate((e: GestureEvent) => {
              if (this.dragId === l.id) {
                this.dragDy = e.offsetY;
              }
            })
            .onActionEnd(() => this.finishDrag())
            .onActionCancel(() => this.finishDrag())))
    }
    .height(ROW_H)
    .translate({ y: this.dragId === l.id ? this.dragDy : 0 })
    .zIndex(this.dragId === l.id ? 2 : 0)
  }

  finishDrag(): void {
    const id = this.dragId;
    if (id < 0) {
      return;
    }
    const from = this.layers.findIndex((l: MarkupLayer) => l.id === id);
    // reverseLayout: dragging up moves the layer to a higher index
    const steps = Math.round(-this.dragDy / (ROW_H + 4));
    const to = Math.max(0, Math.min(this.layers.length - 1, from + steps));
    this.dragId = -1;
    this.dragDy = 0;
    if (from >= 0 && to !== from) {
      const list = this.layers.slice();
      const moved = list.splice(from, 1)[0];
      list.splice(to, 0, moved);
      this.reorderLayers(list);
    }
  }

  @Builder
  SideMenu() {
    Stack({ alignContent: Alignment.End }) {
      // tapping outside closes it
      Column()
        .width('100%')
        .height('100%')
        .onClick(() => this.closeLayersSelection())

      Column() {
        // top bar: delete, group / ungroup, context options; alpha slider. Dragging it moves the menu.
        Column() {
          Row() {
            this.IconBtn('Rounded.Delete', tr('delete'),
              () => this.activeLayer() !== undefined && !this.isGrouping() && !this.contextVisible, () => {
                const a = this.activeLayer();
                if (a !== undefined) {
                  this.removeLayer(a);
                }
              })
            Blank()
            if (this.groupingIds.length >= 2) {
              this.IconBtn('Outlined.StackSticky', tr('group'), () => !this.contextVisible, () => this.groupSelected())
            } else if (this.activeLayer()?.isGroup() === true && !this.isGrouping()) {
              this.IconBtn('Outlined.StackStickyOff', tr('ungroup'), () => !this.contextVisible, () => {
                const a = this.activeLayer();
                if (a !== undefined) {
                  this.ungroupLayer(a);
                }
              })
            } else {
              Blank().width(48).height(48)
            }
            Stack() {
              this.IconBtn('Rounded.Build', tr('properties'), () => this.activeLayer() !== undefined || this.isGrouping(),
                () => {
                  this.contextVisible = true;
                })
            }
            .onAreaChange((_o: Area, n: Area) => {
              this.wrenchX = (n.globalPosition.x as number) + (n.width as number);
              this.wrenchY = (n.globalPosition.y as number) + (n.height as number);
            })
          }
          .width('100%')

          EnhancedSlider({
            value: this.activeLayer()?.state.alpha ?? 1,
            min: 0,
            max: 1,
            isEnabled: this.activeLayer() !== undefined && this.activeLayer()?.isLocked !== true && !this.isGrouping(),
            drawContainer: false,
            onValue: (v: number) => {
              const a = this.activeLayer();
              if (a !== undefined) {
                this.beginHistoryTransaction();
                this.updateLayerState(a, false, (s: EditBoxState) => {
                  s.alpha = v;
                });
              }
            },
            onFinished: () => this.commitHistoryTransaction()
          })
            .padding({ left: 8, right: 8 })
        }
        .width('100%')
        .backgroundColor(hexAlpha(this.colors.surfaceContainerHigh, this.params.sideMenuAlpha * 0.9))
        .gesture(PanGesture({ distance: 2 })
          .onActionStart(() => {
            this.menuDragX = 0;
            this.menuDragY = 0;
          })
          .onActionUpdate((e: GestureEvent) => {
            const dx = vp2px(e.offsetX - this.menuDragX);
            const dy = vp2px(e.offsetY - this.menuDragY);
            this.menuDragX = e.offsetX;
            this.menuDragY = e.offsetY;
            const s = this.params.sideMenuScale;
            const v = this.coerceMenu(this.params.sideMenuTranslationX + dx * s,
              this.params.sideMenuTranslationY + dy * s, s);
            this.updateParams((p: ParamsJson) => {
              p.sideMenuTranslationX = v.x;
              p.sideMenuTranslationY = v.y;
            });
          }))

        // MarkupLayersSideMenuColumn: reverseLayout, newest layer on top
        List({ space: 4 }) {
          ForEach(this.layers.slice().reverse(), (l: MarkupLayer) => {
            ListItem() {
              this.LayerRow(l)
            }
          }, (l: MarkupLayer) => `${l.id}-${l.uid}`)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ top: 12, bottom: 12, left: 8, right: 4 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .listDirection(Axis.Vertical)
        .alignListItem(ListItemAlign.Center)
        .contentEndOffset(0)
        // reverseLayout: the rows sit at the bottom of the menu when they don't fill it
        .stackFromEnd(true)
      }
      .width(168)
      .height(Math.min(Math.max(1, px2vp(this.rootH) - this.statusBarHeight - this.navBarHeight - 16), 480))
      .borderRadius(24)
      .clip(true)
      .backgroundColor(hexAlpha(this.colors.surfaceContainer, this.params.sideMenuAlpha))
      .margin(8)
      .onAreaChange((_o: Area, n: Area) => {
        this.menuW = vp2px(n.width as number);
        this.menuH = vp2px(n.height as number);
      })
      .scale({ x: this.params.sideMenuScale, y: this.params.sideMenuScale })
      .translate({ x: px2vp(this.params.sideMenuTranslationX), y: px2vp(this.params.sideMenuTranslationY) })
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.6, y: 1 })))
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.statusBarHeight, bottom: this.navBarHeight })
  }

  // ClickableTile
  @Builder
  Tile(icon: () => string, label: string, enabled: () => boolean, action: () => void, color: () => string = () => '',
    w: number = 66, h: number = 50) {
    Column() {
      AppIcon({ name: icon(), color: this.colors.onSurface })
    }
    .width(w)
    .height(h)
    .justifyContent(FlexAlign.Center)
    .borderRadius(4)
    .backgroundColor(color().length > 0 ? color() : this.colors.surfaceContainerLow)
    .opacity(enabled() ? 1 : 0.5)
    .accessibilityText(label)
    .onClick(() => {
      if (enabled()) {
        action();
      }
    })
  }

  // ClickableTile with onHoldStep: one step on press, repeats while held (faster and faster)
  @Builder
  HoldTile(icon: string, enabled: () => boolean, step: () => void, w: number, h: number) {
    Column() {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(w)
    .height(h)
    .justifyContent(FlexAlign.Center)
    .borderRadius(4)
    .backgroundColor(blendColor(this.colors.surfaceContainerLow, this.colors.primaryContainer, 0.2))
    .opacity(enabled() ? 1 : 0.5)
    .onTouch((e: TouchEvent) => {
      if (!enabled()) {
        return;
      }
      if (e.type === TouchType.Down) {
        step();
        this.startHold(step);
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.stopHold();
      }
    })
  }

  private holdStart: number = 0;
  private holdDelay: number = 140;

  startHold(step: () => void): void {
    this.stopHold();
    this.holdStart = Date.now();
    this.holdDelay = 140;
    const tick = (): void => {
      const progress = Math.max(0, Math.min(1, (Date.now() - this.holdStart) / 3000));
      const n = Math.max(1, Math.min(20, Math.round(1 + 9 * progress)));
      for (let i = 0; i < n; i++) {
        step();
      }
      this.holdDelay = Math.max(45, Math.round(this.holdDelay * 0.94));
      this.holdTimer = setTimeout(tick, this.holdDelay);
    };
    this.holdTimer = setTimeout(tick, 240);
  }

  stopHold(): void {
    if (this.holdTimer >= 0) {
      clearTimeout(this.holdTimer);
      this.holdTimer = -1;
    }
  }

  @Builder
  AdjustableCard(title: string, value: () => number, min: number, max: number, onValue: (v: number) => void,
    onClickValue: () => void) {
    Column({ space: 8 }) {
      Row() {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).layoutWeight(1)
        Text(`${round(value(), 2)}`)
          .fontSize(14)
          .fontColor(this.colors.onSurface)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(12)
          .backgroundColor(this.colors.surfaceContainerHigh)
          .onClick(onClickValue)
      }
      .width('100%')
      .padding({ left: 8, right: 8 })

      EnhancedSlider({
        value: value(),
        min: min,
        max: max,
        drawContainer: false,
        onValue: onValue,
        onFinished: () => this.commitHistoryTransaction()
      })
        .padding({ left: 8, right: 8 })
    }
    .width('100%')
    .padding(6)
    .borderRadius(4)
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  @Builder
  ContextPanel() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .onClick(() => {
          if (this.adjustable !== 0) {
            this.adjustable = 0;
          } else {
            this.contextVisible = false;
          }
        })
      Column({ space: 4 }) {
        Row({ space: 4 }) {
          this.Tile(() => 'Rounded.MiniEdit', tr('edit'), () => this.transformEnabled(), () => {
            const a = this.activeLayer();
            if (a !== undefined && !a.isLocked) {
              this.editId = a.id;
            }
            this.contextVisible = false;
          })
          this.Tile(() => 'Rounded.ContentCopy', tr('copy'), () => !this.isGrouping(), () => {
            const a = this.activeLayer();
            if (a !== undefined) {
              this.copyLayer(a);
            }
          })
          this.Tile(() => 'Rounded.Delete', tr('delete'), () => !this.isGrouping(), () => {
            const a = this.activeLayer();
            if (a !== undefined) {
              this.removeLayer(a);
            }
          })
        }

        Row({ space: 4 }) {
          this.Tile(() => 'Outlined.Deselect', tr('clear_selection'),
            () => !this.isGrouping() || this.groupingIds.length > 0, () => this.clearSelections())
          this.Tile(() => 'Outlined.Flip', tr('horizontal_flip'), () => this.transformEnabled(), () => {
            const a = this.activeLayer();
            if (a !== undefined) {
              this.updateLayerState(a, true, (s: EditBoxState) => {
                s.flipH = !s.flipH;
              });
            }
          })
          this.Tile(() => 'Outlined.FlipVertical', tr('vertical_flip'), () => this.transformEnabled(), () => {
            const a = this.activeLayer();
            if (a !== undefined) {
              this.updateLayerState(a, true, (s: EditBoxState) => {
                s.flipV = !s.flipV;
              });
            }
          })
        }

        Row({ space: 4 }) {
          this.Tile(() => this.activeLayer()?.isLocked === true ? 'Rounded.LockOpen' : 'Rounded.Lock',
            tr('lock'), () => !this.isGrouping(), () => {
              const a = this.activeLayer();
              if (a !== undefined) {
                this.toggleLayerLock(a);
              }
              this.contextVisible = false;
            })
          this.Tile(() => 'Rounded.ScreenRotationAlt', tr('rotation'), () => this.transformEnabled(), () => {
            this.adjustable = this.adjustable === 1 ? 0 : 1;
          }, () => this.adjustable === 1 ?
            blendColor(this.colors.surfaceContainerLow, this.colors.tertiaryContainer, 0.7) : '')
          this.Tile(() => 'Outlined.FitScreen', tr('scale'), () => this.transformEnabled(), () => {
            this.adjustable = this.adjustable === 2 ? 0 : 2;
          }, () => this.adjustable === 2 ?
            blendColor(this.colors.surfaceContainerLow, this.colors.tertiaryContainer, 0.7) : '')
        }

        if (this.adjustable === 1) {
          this.AdjustableCard(tr('rotation'), () => round(normalizeForUi(this.activeLayer()?.state.rotation ?? 0), 1),
            0, 360,
            (v: number) => {
              const a = this.activeLayer();
              if (a !== undefined) {
                this.beginHistoryTransaction();
                this.updateLayerState(a, false, (s: EditBoxState) => {
                  s.rotation = round(v, 1);
                });
              }
            }, () => this.openValueDialog(1))
        } else if (this.adjustable === 2) {
          this.AdjustableCard(tr('scale'), () => round(this.activeLayer()?.state.scale ?? 1, 3), 0.1, 10, (v: number) => {
            const a = this.activeLayer();
            if (a !== undefined) {
              this.beginHistoryTransaction();
              this.setLayerScale(a, v, false);
            }
          }, () => this.openValueDialog(2))
        }

        Row({ space: 4 }) {
          this.HoldTile('Rounded.ArrowLeft', () => this.transformEnabled(), () => this.moveActive(-1, 0), 66, 100)
          Column({ space: 4 }) {
            this.HoldTile('Rounded.ArrowDropUp', () => this.transformEnabled(), () => this.moveActive(0, -1), 66, 48)
            this.HoldTile('Rounded.ArrowDropDown', () => this.transformEnabled(), () => this.moveActive(0, 1), 66, 48)
          }
          this.HoldTile('Rounded.ArrowRight', () => this.transformEnabled(), () => this.moveActive(1, 0), 66, 100)
        }
        .direction(Direction.Ltr)

        if (this.normalizedPos() !== null) {
          Row() {
            Text(`X: ${round(this.normalizedPos()!.x, 3)}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .opacity(this.transformEnabled() ? 1 : 0.5)
              .padding({ left: 8, top: 8, bottom: 8, right: 4 })
              .onClick(() => {
                if (this.transformEnabled()) {
                  this.openValueDialog(3);
                }
              })
            Text(`Y: ${round(this.normalizedPos()!.y, 3)}`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .opacity(this.transformEnabled() ? 1 : 0.5)
              .padding({ left: 4, top: 8, bottom: 8, right: 8 })
              .onClick(() => {
                if (this.transformEnabled()) {
                  this.openValueDialog(4);
                }
              })
            Blank()
            // LayerAlignmentSupportingButton
            Row() {
              AppIcon({
                name: 'Outlined.Place',
                color: this.isAlignmentPos() ? this.colors.onSecondary : this.colors.onSecondaryContainer,
                iconSize: 18
              })
            }
            .width(32)
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(16)
            .margin(4)
            .backgroundColor(this.isAlignmentPos() ? this.colors.secondary : this.colors.secondaryContainer)
            .opacity(this.transformEnabled() ? 1 : 0.5)
            .onClick(() => {
              if (this.transformEnabled()) {
                this.contextVisible = false;
                this.showAlign = true;
              }
            })
            Row() {
              AppIcon({ name: 'Rounded.CenterFocusStrong', color: this.colors.onTertiaryContainer, iconSize: 18 })
            }
            .width(32)
            .height(32)
            .justifyContent(FlexAlign.Center)
            .borderRadius(2)
            .margin(4)
            .backgroundColor(this.colors.tertiaryContainer)
            .opacity(this.transformEnabled() ? 1 : 0.5)
            .onClick(() => {
              const a = this.activeLayer();
              if (a !== undefined && this.transformEnabled()) {
                this.updateLayerState(a, true, (s: EditBoxState) => {
                  s.offsetX = 0;
                  s.offsetY = 0;
                });
              }
            })
          }
          .width(206)
          .borderRadius(4)
          .backgroundColor(blendColor(this.colors.surfaceContainerLow, this.colors.tertiaryContainer, 0.3))
        }
      }
      .width(222)
      .padding(8)
      .borderRadius(16)
      .backgroundColor(this.colors.surface)
      .shadow({ radius: 12, color: '#33000000', offsetY: 2 })
      .position({ x: Math.max(8, this.wrenchX - 222), y: this.wrenchY })
    }
    .width('100%')
    .height('100%')
  }

  transformEnabled(): boolean {
    const a = this.activeLayer();
    return a !== undefined && !a.isLocked && !this.isGrouping();
  }

  moveActive(dx: number, dy: number): void {
    const a = this.activeLayer();
    if (a !== undefined) {
      this.moveLayerBy(a, dx, dy);
    }
  }

  normalizedPos(): Vec | null {
    const a = this.activeLayer();
    if (a === undefined) {
      return null;
    }
    return a.state.normalizedPosition(a.uiCornerRadiusPercent());
  }

  isAlignmentPos(): boolean {
    const p = this.normalizedPos();
    if (p === null) {
      return false;
    }
    const near = (v: number): boolean => [0, 0.5, 1].some((x: number) => Math.abs(v - x) < 0.0001);
    return near(p.x) && near(p.y);
  }

  openValueDialog(kind: number): void {
    const a = this.activeLayer();
    this.adjustable = 0;
    this.contextVisible = false;
    if (a === undefined) {
      return;
    }
    if (kind === 1) {
      this.valueText = `${round(normalizeForUi(a.state.rotation), 1)}`;
    } else if (kind === 2) {
      this.valueText = `${round(a.state.scale, 3)}`;
    } else {
      const p = this.normalizedPos();
      this.valueText = `${p !== null ? round(kind === 3 ? p.x : p.y, 3) : 0}`;
    }
    this.valueDialog = kind;
  }

  applyValueDialog(): void {
    const a = this.activeLayer();
    const v = parseFloat(this.valueText.replace(',', '.'));
    const kind = this.valueDialog;
    this.valueDialog = 0;
    if (a === undefined || isNaN(v)) {
      return;
    }
    if (kind === 1) {
      this.beginHistoryTransaction();
      this.updateLayerState(a, false, (s: EditBoxState) => {
        s.rotation = round(Math.max(0, Math.min(360, v)), 1);
      });
      this.commitHistoryTransaction();
    } else if (kind === 2) {
      this.beginHistoryTransaction();
      this.setLayerScale(a, Math.max(0.1, Math.min(10, round(v, 3))), false);
      this.commitHistoryTransaction();
    } else if (kind === 3) {
      this.setLayerNormalizedPosition(a, Math.max(-2, Math.min(2, round(v, 3))), null);
    } else if (kind === 4) {
      this.setLayerNormalizedPosition(a, null, Math.max(-2, Math.min(2, round(v, 3))));
    }
  }

  // ------------------------------------------------------------------ dialogs

  textDefaults(): LayerType {
    return textDefaultsToType(parseTextDefaults(appSettings.str(K_MARKUP_TEXT_DEFAULTS, '')), this.textInput);
  }

  @Builder
  TextDialogContent() {
    TextInput({ text: this.textInput })
      .width('100%')
      .height(56)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .textAlign(TextAlign.Center)
      .fontColor(this.colors.onSurface)
      .backgroundColor(Color.Transparent)
      .borderRadius(16)
      .border({ width: 1, color: this.colors.outline })
      .defaultFocus(true)
      .onChange((v: string) => {
        this.textInput = v;
      })
  }

  @Builder
  ShapeDialogContent() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
      ForEach(SHAPE_KIND_ICONS, (icon: string, i: number) => {
        Row() {
          AppIcon({ name: icon, color: i === this.shapeSel ? this.colors.onTertiaryContainer : this.colors.onSurface })
        }
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .margin(4)
        .borderRadius(8)
        .border({ width: i === this.shapeSel ? 0 : 1, color: this.colors.outlineVariant })
        .backgroundColor(i === this.shapeSel ? this.colors.tertiaryContainer : this.colors.surface)
        .onClick(() => {
          this.shapeSel = i;
        })
      }, (icon: string, i: number) => `${i}-${i === this.shapeSel}`)
    }
    .width('100%')
  }

  @Builder
  AlignDialogContent() {
    Column({ space: 4 }) {
      ForEach([0, 1, 2], (row: number) => {
        Row({ space: 4 }) {
          ForEach([0, 1, 2], (col: number) => {
            this.AlignTile(row, col)
          }, (col: number) => `${row}-${col}-${this.isAlignSelected(row, col)}`)
        }
        .width('100%')
      }, (row: number) => `r${row}-${this.normalizedPos()?.x}-${this.normalizedPos()?.y}`)
    }
    .width('100%')
    .direction(Direction.Ltr)
  }

  isAlignSelected(row: number, col: number): boolean {
    const p = this.normalizedPos();
    const vals = [0, 0.5, 1];
    return p !== null && Math.abs(p.x - vals[col]) < 0.0001 && Math.abs(p.y - vals[row]) < 0.0001;
  }

  @Builder
  AlignTile(row: number, col: number) {
    Column() {
      Stack({
        alignContent: row === 0 ? (col === 0 ? Alignment.TopStart : (col === 1 ? Alignment.Top : Alignment.TopEnd)) :
          (row === 1 ? (col === 0 ? Alignment.Start : (col === 1 ? Alignment.Center : Alignment.End)) :
            (col === 0 ? Alignment.BottomStart : (col === 1 ? Alignment.Bottom : Alignment.BottomEnd)))
      }) {
        Column()
          .width(12)
          .height(12)
          .borderRadius(2)
          .backgroundColor(this.isAlignSelected(row, col) ? this.colors.onSecondary : this.colors.onSurface)
      }
      .width(32)
      .height(32)
      .padding(4)
      .borderRadius(6)
      .border({
        width: 2,
        color: hexAlpha(this.isAlignSelected(row, col) ? this.colors.onSecondary : this.colors.onSurface, 0.6)
      })
    }
    .layoutWeight(1)
    .padding(12)
    .borderRadius(this.alignTileRadius(row, col))
    .backgroundColor(this.isAlignSelected(row, col) ? this.colors.secondary : this.colors.surfaceContainerLow)
    .onClick(() => {
      const a = this.activeLayer();
      const vals = [0, 0.5, 1];
      if (a !== undefined) {
        this.setLayerNormalizedPosition(a, vals[col], vals[row]);
      }
    })
  }

  // ShapeDefaults.byGridIndex (3 x 3)
  alignTileRadius(row: number, col: number): BorderRadiuses {
    const big = 16;
    const small = 4;
    return {
      topLeft: row === 0 && col === 0 ? big : small,
      topRight: row === 0 && col === 2 ? big : small,
      bottomLeft: row === 2 && col === 0 ? big : small,
      bottomRight: row === 2 && col === 2 ? big : small
    };
  }

  @Builder
  ValueDialogContent() {
    TextInput({ text: this.valueText })
      .width('100%')
      .height(56)
      .type(InputType.NUMBER_DECIMAL)
      .fontSize(18)
      .textAlign(TextAlign.Center)
      .fontColor(this.colors.onSurface)
      .backgroundColor(Color.Transparent)
      .border({ width: 1, color: this.colors.outline })
      .borderRadius(16)
      .defaultFocus(true)
      .selectAll(true)
      .onSubmit(() => this.applyValueDialog())
      .onChange((v: string) => {
        this.valueText = v;
      })
  }

  valueRangeText(): string {
    switch (this.valueDialog) {
      case 1:
        return tr('value_in_range', '0', '360');
      case 2:
        return tr('value_in_range', '0.1', '10');
      default:
        return tr('value_in_range', '-2', '2');
    }
  }

  // EmojiSelectionSheet (selectedEmojiIndex = null): collapsible categories of emojis on clovers
  @Builder
  EmojiContent() {
    Column({ space: 6 }) {
      ForEach(emojiCategories(), (c: EmojiCategory) => {
        Column() {
          Row() {
            IconBox({ name: c.icon })
            Text(tr(c.titleKey))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .layoutWeight(1)
              .margin({ left: 16 })
            AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
              .rotate({ angle: this.emojiExpanded.indexOf(c.folder) >= 0 ? 180 : 0 })
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(this.colors.surfaceContainerHigh)
          .onClick(() => {
            this.emojiExpanded = this.emojiExpanded.indexOf(c.folder) >= 0 ?
            this.emojiExpanded.filter((f: string) => f !== c.folder) : this.emojiExpanded.concat([c.folder]);
          })

          if (this.emojiExpanded.indexOf(c.folder) >= 0 && this.emojiGridW > 0) {
            Grid() {
              ForEach(c.files, (path: string) => {
                GridItem() {
                  Stack() {
                    CloverContainer(this.emojiCell(), this.colors.surfaceContainer,
                      hexAlpha(this.colors.onSecondaryContainer, 0.1))
                    EmojiItem({ path: path, animated: false })
                  }
                  .width(this.emojiCell())
                  .height(this.emojiCell())
                  .onClick(() => this.onEmojiPicked(path))
                }
              }, (path: string) => path)
            }
            .columnsTemplate(new Array<string>(this.emojiColumns()).fill('1fr').join(' '))
            .columnsGap(6)
            .rowsGap(6)
            .width('100%')
            .height(Math.ceil(c.files.length / this.emojiColumns()) * (this.emojiCell() + 6) - 6)
            .edgeEffect(EdgeEffect.None)
            .margin({ top: 8, bottom: 8 })
          }
        }
        .width('100%')
      }, (c: EmojiCategory) => `${c.folder}-${this.emojiExpanded.indexOf(c.folder) >= 0}`)
    }
    .width('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
    .onAreaChange((_o: Area, n: Area) => {
      this.emojiGridW = (n.width as number) - 32;
    })
  }

  // the sheet title: the app's emoji on a squircle + "Emoji"
  @Builder
  EmojiLeading() {
    if (appSettings.selectedEmojiIndex() >= 0) {
      Row() {
        EmojiItem({
          path: allEmojis()[appSettings.selectedEmojiIndex()] ?? '',
          containerColor: this.colors.surface,
          contentPadding: 4,
          squircle: true
        })
          .margin({ right: 4 })
        Text(tr('emoji'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
      }
    }
  }

  emojiColumns(): number {
    return Math.max(1, Math.floor((this.emojiGridW + 6) / (55 + 6)));
  }

  emojiCell(): number {
    const n = this.emojiColumns();
    return (this.emojiGridW - 6 * (n - 1)) / n;
  }

  onEmojiPicked(path: string): void {
    if (this.emojiTarget === 1) {
      const t = new LayerType(LT_STICKER);
      t.imageData = path;
      this.addLayer(new MarkupLayer(t));
    } else if (this.emojiTarget === 2) {
      const l = this.layers.find((x: MarkupLayer) => x.id === this.editId);
      if (l !== undefined) {
        const c = l.copy();
        const t = l.type.copy();
        t.imageData = path;
        c.type = t;
        this.replaceLayer(c, true);
      }
    }
    this.emojiTarget = 0;
  }

  async pickLayerImage(mode?: number): Promise<void> {
    const res = await pickImages(1, mode);
    if (res.length === 0) {
      return;
    }
    if (this.pickForLayer) {
      this.pickForLayer = false;
      const l = this.layers.find((x: MarkupLayer) => x.id === this.editId);
      if (l !== undefined) {
        const c = l.copy();
        const t = l.type.copy();
        t.imageData = res[0];
        c.type = t;
        this.replaceLayer(c, true);
      }
      return;
    }
    const t = new LayerType(LT_IMAGE);
    t.imageData = res[0];
    this.addLayer(new MarkupLayer(t));
  }

  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showPickDialog = false;
          this.pickLayerImage(mode);
        },
        onClose: () => {
          this.showPickDialog = false;
          this.pickForLayer = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }

  @Builder
  BgSetupContent() {
    Column({ space: 16 }) {
      Row({ space: 4 }) {
        this.SizeField(tr('width', ' '), this.bgW, (v: string) => {
          this.bgW = v;
        }, { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 })
        this.SizeField(tr('height', ' '), this.bgH, (v: string) => {
          this.bgH = v;
        }, { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
      }
      .width('100%')
      .padding(8)
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainerHigh)

      Column() {
        ColorRowSelector({
          value: this.bgSheetColor,
          title: tr('background_color'),
          icon: 'Outlined.BackgroundColor',
          onChange: (c: number) => {
            this.bgSheetColor = c;
          }
        })
      }
      .width('100%')
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainerHigh)
    }
    .padding(16)
  }

  editingLayer(): MarkupLayer | undefined {
    if (this.editId < 0) {
      return undefined;
    }
    const l = this.layers.find((x: MarkupLayer) => x.id === this.editId);
    return l !== undefined && !l.isLocked ? l : undefined;
  }

  // ------------------------------------------------------------------ build

  build() {
    Stack() {
      Column() {
        if (this.behavior.kind === BG_NONE) {
          LargeTopBar({
            title: tr('markup_layers'),
            emoji: 'show',
            onBack: () => AppNav.forceBack()
          })
          Scroll() {
            this.NoData()
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)

          Row() {
            Row() {
              AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
              Text(tr('pick_image_alt'))
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onPrimaryContainer)
                .margin({ left: 16 })
            }
            .padding({ left: 16, right: 20 })
            .height(56)
            .borderRadius(Sh.sRadius(Sh.corner(16)))
            .backgroundColor(Sh.sBg(this.colors.primaryContainer))
            .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
            .shadow(Sh.sShadow(fabShadow()))
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
              TapGesture().onAction(() => this.onPickMore())))
          }
          .width('100%')
          .height(80 + this.navBarHeight)
          .justifyContent(appSettings.num('alignment', 1) === 0 ? FlexAlign.Start :
            (appSettings.num('alignment', 1) === 2 ? FlexAlign.End : FlexAlign.Center))
          .padding({ left: 16, right: 16, bottom: this.navBarHeight })
          .backgroundColor(this.colors.surfaceContainer)
        } else {
          this.TopBar()
          BottomScaffold({
            expanded: this.sheetOpen,
            onExpandedChange: (v: boolean) => {
              this.sheetOpen = v;
            },
            main: () => {
              this.Main()
            },
            buttons: () => {
              this.Buttons()
            },
            controls: () => {
              this.Controls()
            }
          })
            .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showLayers && this.behavior.kind !== BG_NONE) {
        this.SideMenu()
      }
      if (this.contextVisible && this.showLayers && (this.activeLayer() !== undefined || this.isGrouping())) {
        this.ContextPanel()
      }
      if (this.editingLayer() !== undefined) {
        MarkupEditSheet({
          layer: this.editingLayer()!,
          onReplace: (l: MarkupLayer, commit: boolean) => this.replaceLayer(l, commit),
          onAlpha: (v: number) => {
            const l = this.editingLayer();
            if (l !== undefined) {
              this.beginHistoryTransaction();
              this.updateLayerState(l, false, (s: EditBoxState) => {
                s.alpha = v;
              });
            }
          },
          onFinished: () => this.commitHistoryTransaction(),
          onPickImage: () => {
            this.pickForLayer = true;
            this.pickLayerImage();
          },
          onPickImageLong: () => {
            this.pickForLayer = true;
            this.showPickDialog = true;
          },
          onChangeSticker: () => {
            this.emojiTarget = 2;
          },
          onClose: () => {
            this.commitHistoryTransaction();
            this.editId = -1;
          }
        })
      }
      if (this.emojiTarget !== 0) {
        ModalSheet({
          titleIcon: appSettings.selectedEmojiIndex() >= 0 ? '' : 'Outlined.EmojiSticky',
          title: appSettings.selectedEmojiIndex() >= 0 ? '' : tr('emoji'),
          confirmText: tr('close'),
          maxContentHeight: 640,
          onConfirm: () => {
            this.emojiTarget = 0;
          },
          onDismiss: () => {
            this.emojiTarget = 0;
          },
          content: () => {
            this.EmojiContent()
          },
          leading: () => {
            this.EmojiLeading()
          }
        })
      }
      if (this.showBgSetup) {
        ModalSheet({
          titleIcon: 'Rounded.Stacks',
          title: tr('markup_layers'),
          confirmText: tr('ok'),
          onDismiss: () => {
            this.showBgSetup = false;
          },
          onConfirm: () => this.startDrawOnBackground(),
          content: () => {
            this.BgSetupContent()
          }
        })
      }
      if (this.showText) {
        AlertOverlay({
          icon: 'Outlined.TextSticky',
          title: tr('text'),
          confirmText: tr('add'),
          confirmEnabled: this.textInput.length > 0,
          dismissText: tr('close'),
          onConfirm: () => {
            const t = this.textDefaults();
            this.showText = false;
            this.addLayer(new MarkupLayer(t));
          },
          onDismissButton: () => {
            this.showText = false;
          },
          onDismiss: () => {
            this.showText = false;
          },
          content: () => {
            this.TextDialogContent()
          }
        })
      }
      if (this.showShape) {
        AlertOverlay({
          icon: 'Outlined.StarSticky',
          title: tr('shape'),
          confirmText: tr('add'),
          confirmEnabled: this.shapeSel >= 0,
          dismissText: tr('close'),
          onConfirm: () => {
            const sel = this.shapeSel;
            this.showShape = false;
            if (sel >= 0) {
              this.addLayer(new MarkupLayer(shapeTypeFor(new ShapeMode(sel))));
            }
          },
          onDismissButton: () => {
            this.showShape = false;
          },
          onDismiss: () => {
            this.showShape = false;
          },
          content: () => {
            this.ShapeDialogContent()
          }
        })
      }
      if (this.showAlign) {
        AlertOverlay({
          icon: 'Outlined.Place',
          title: tr('position'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.showAlign = false;
          },
          onDismiss: () => {
            this.showAlign = false;
          },
          content: () => {
            this.AlignDialogContent()
          }
        })
      }
      if (this.valueDialog !== 0) {
        AlertOverlay({
          icon: 'Outlined.Counter',
          title: this.valueRangeText(),
          confirmText: tr('ok'),
          confirmTonal: true,
          onConfirm: () => this.applyValueDialog(),
          onDismiss: () => {
            this.valueDialog = 0;
          },
          content: () => {
            this.ValueDialogContent()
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
            if (this.behavior.kind !== BG_NONE) {
              this.resetState();
              appSettings.setContentColor(undefined);
            } else {
              AppNav.forceBack();
            }
          }
        })
      }
      if (this.busy || this.loading) {
        SavingOverlay({
          done: 0,
          total: 0,
          canCancel: this.busy,
          onCancel: () => {
            this.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_o: Area, n: Area) => {
      this.rootW = vp2px(n.width as number);
      this.rootH = vp2px(n.height as number);
    })
    .bindContentCover($$this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}

@ComponentV2
struct MkIconButton {
  @Param icon: string = '';
  @Param label: string = '';
  @Param isEnabled: boolean = true;
  @Param bg: string = '';
  @Param fg: string = '';
  @Param btnSize: number = 48;
  @Event onTap: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: this.icon, color: this.fg.length > 0 ? this.fg : this.colors.onSurface })
    }
    .width(this.btnSize)
    .height(this.btnSize)
    .enabled(this.isEnabled)
    .opacity(this.isEnabled ? 1 : 0.38)
    .backgroundColor(this.bg.length > 0 ? this.bg : Color.Transparent)
    .animation({ duration: motion(200) })
    .accessibilityText(this.label)
    .onClick(() => this.onTap())
  }
}

function blendColor(a: string, b: string, fraction: number): string {
  return mixColors(b, a, fraction);
}
