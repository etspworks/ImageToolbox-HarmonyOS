import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, ImageFormatInfo, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { toasts } from '../common/Toast';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { IconBox } from '../components/IconBox';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { ModalSheet } from '../components/ModalSheet';
import { SwitchCard } from './markup/MarkupEditSheet';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { GRADIENT_PALETTES, GradientPalette } from '../common/Gradients';
import { cssColor } from '../common/ColorUtil';
import {
  CAT_ALL, CAT_FAVORITES, CATEGORY_TITLES, categoryOf, FastNoiseConfig, fastNoiseConfig, GRID_TYPES, isFastNoise,
  ORGANIC_PALETTES, ParamInfo, RD_MODES, readableName, T_BRUSHED_METAL, T_CAUSTICS, T_CELLULAR, T_CHECK, T_FBM,
  T_GMIC_RD, T_MARBLE, T_ORGANIC_FIBERS, T_PLASMA, T_QUILT, T_TRUCHET, T_WOOD, TEXTURE_TYPES, TextureParamsT,
  TRUCHET_COLOR_MODES, TRUCHET_TYPES, withDefaultsFor
} from '../common/texture/TextureModel';
import { generateTexture, TextureCancel } from '../common/texture/TextureTask';

const PREVIEW = 768;
const THUMB = 96;
const THUMB_SOURCE = 512;
const HISTORY_DEBOUNCE = 500;
const FAVORITES_KEY = 'FAVORITE_TEXTURES';

const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };

class TextureSnapshot {
  params: TextureParamsT;
  w: number;
  h: number;
  format: ImageFormatInfo;
  quality: number;

  constructor(params: TextureParamsT, w: number, h: number, format: ImageFormatInfo, quality: number) {
    this.params = params.copy();
    this.w = w;
    this.h = h;
    this.format = format;
    this.quality = quality;
  }
}

// one slider / colour / selector row of a type's parameters
class ParamRow {
  kind: number = 0; // 0 float, 1 int, 2 colour, 3 enum, 4 switch
  title: string = '';
  min: number = 0;
  max: number = 1;
  decimals: number = 2;
  entries: string[] = [];
  span: number = 1;
  get: (p: TextureParamsT) => number = () => 0;
  set: (p: TextureParamsT, v: number) => void = () => {
  };
}

function fl(title: string, min: number, max: number, get: (p: TextureParamsT) => number,
  set: (p: TextureParamsT, v: number) => void, decimals: number = 2): ParamRow {
  const r = new ParamRow();
  r.kind = 0;
  r.title = title;
  r.min = min;
  r.max = max;
  r.decimals = decimals;
  r.get = get;
  r.set = set;
  return r;
}

function int(title: string, min: number, max: number, get: (p: TextureParamsT) => number,
  set: (p: TextureParamsT, v: number) => void): ParamRow {
  const r = fl(title, min, max, get, set, 0);
  r.kind = 1;
  return r;
}

function col(title: string, get: (p: TextureParamsT) => number, set: (p: TextureParamsT, v: number) => void): ParamRow {
  const r = fl(title, 0, 1, get, set);
  r.kind = 2;
  return r;
}

function en(title: string, entries: string[], get: (p: TextureParamsT) => number,
  set: (p: TextureParamsT, v: number) => void): ParamRow {
  const r = fl(title, 0, 1, get, set);
  r.kind = 3;
  r.entries = entries;
  return r;
}

function roundTo(v: number, d: number): number {
  const k = Math.pow(10, d);
  return Math.round(v * k) / k;
}

// Port of TextureGenerationContent / TextureParamsSelection / TextureSearchSheet / TextureGenerationComponent:
// a 1000 x 1000 texture (the preview generated at up to 768 px), its type (favourites, categories, search) and
// parameters, format + quality; save, share / copy / edit, history. Back always asks (ExitWithoutSavingDialog).
@ComponentV2
export struct TextureGenerationTool {
  colors: ColorScheme = appSettings.colors;
  @Local params: TextureParamsT = new TextureParamsT();
  @Local tw: number = 1000;
  @Local th: number = 1000;
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local loading: boolean = false;
  @Local undoStack: TextureSnapshot[] = [];
  @Local redoStack: TextureSnapshot[] = [];
  @Local showExit: boolean = false;
  @Local busy: boolean = false;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  @Local wText: string = '1000';
  @Local hText: string = '1000';
  @Local category: number = CAT_ALL;
  @Local showCategories: boolean = false;
  @Local showSearch: boolean = false;
  @Local query: string = '';
  @Local searchResult: number[] = [];
  @Local favorites: string[] = [];
  @Local thumbs: (image.PixelMap | undefined)[] = [];
  private scroller: Scroller = new Scroller();
  private pendingTimer: number = -1;
  private renderTimer: number = -1;
  private searchTimer: number = -1;
  private renderId: number = 0;
  private cancel: TextureCancel | undefined = undefined;
  private thumbsStarted: boolean = false;
  private disposed: boolean = false;
  private backHandler: () => void = () => {
    if (this.showSearch) {
      this.showSearch = false;
      return;
    }
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    this.favorites = appSettings.getArr(FAVORITES_KEY).filter((n: string) =>
    TEXTURE_TYPES.findIndex((t: string[]) => t[0] === n) >= 0);
    this.thumbs = TEXTURE_TYPES.map(() => undefined);
    this.searchResult = TEXTURE_TYPES.map((_t: string[], i: number) => i);
    pushBackHandler(this.backHandler);
    this.updatePreview();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    popBackHandler(this.backHandler);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  snapshot(): TextureSnapshot {
    return new TextureSnapshot(this.params, this.tw, this.th, this.format, this.quality);
  }

  beginChange(): void {
    if (this.pendingTimer < 0) {
      this.undoStack = this.undoStack.concat([this.snapshot()]).slice(-50);
      this.redoStack = [];
    } else {
      clearTimeout(this.pendingTimer);
    }
    this.pendingTimer = setTimeout(() => {
      this.pendingTimer = -1;
    }, HISTORY_DEBOUNCE);
  }

  apply(s: TextureSnapshot): void {
    this.params = s.params.copy();
    this.tw = s.w;
    this.th = s.h;
    this.wText = `${s.w}`;
    this.hText = `${s.h}`;
    this.format = s.format;
    this.quality = s.quality;
    this.updatePreview();
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const prev = this.undoStack[this.undoStack.length - 1];
    this.redoStack = this.redoStack.concat([this.snapshot()]);
    this.undoStack = this.undoStack.slice(0, this.undoStack.length - 1);
    this.apply(prev);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const next = this.redoStack[this.redoStack.length - 1];
    this.undoStack = this.undoStack.concat([this.snapshot()]);
    this.redoStack = this.redoStack.slice(0, this.redoStack.length - 1);
    this.apply(next);
  }

  update(f: (p: TextureParamsT) => void): void {
    const p = this.params.copy();
    f(p);
    if (p.key() === this.params.key()) {
      return;
    }
    this.beginChange();
    this.params = p;
    this.updatePreview();
  }

  selectType(t: number): void {
    if (t === this.params.type) {
      return;
    }
    this.beginChange();
    this.params = withDefaultsFor(this.params, t);
    this.updatePreview();
  }

  // previewSize: the texture size flexibly fitted into 768 x 768; the texture is generated at that size
  previewSize(): number[] {
    const w = Math.max(1, this.tw);
    const h = Math.max(1, this.th);
    if (w > PREVIEW || h > PREVIEW) {
      const k = Math.min(PREVIEW / w, PREVIEW / h);
      return [Math.max(1, Math.round(w * k)), Math.max(1, Math.round(h * k))];
    }
    return [w, h];
  }

  updatePreview(): void {
    this.loading = true;
    this.preview = undefined;
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      const sz = this.previewSize();
      try {
        const pm = await generateTexture(this.params.copy(), sz[0], sz[1]);
        if (id === this.renderId && !this.disposed) {
          this.preview = pm;
          this.loading = false;
          this.startThumbs();
        } else {
          pm.release();
        }
      } catch (e) {
        if (id === this.renderId) {
          this.loading = false;
        }
      }
    }, 300);
  }

  // getTextureTransformation: each type with its defaults, as a 512 x 512 texture (sampled at 96 px here)
  async startThumbs(): Promise<void> {
    if (this.thumbsStarted) {
      return;
    }
    this.thumbsStarted = true;
    const base = new TextureParamsT();
    for (let i = 0; i < TEXTURE_TYPES.length; i++) {
      if (this.disposed) {
        return;
      }
      try {
        const pm = await generateTexture(withDefaultsFor(base, i), THUMB_SOURCE, THUMB_SOURCE, THUMB, THUMB);
        const list = this.thumbs.slice();
        list[i] = pm;
        this.thumbs = list;
      } catch (e) {
      }
    }
  }

  async full(): Promise<image.PixelMap> {
    this.cancel = new TextureCancel();
    return generateTexture(this.params.copy(), Math.max(1, this.tw), Math.max(1, this.th), undefined, undefined,
      this.cancel);
  }

  fileName(pm: image.PixelMap): string {
    const s = pm.getImageInfoSync().size;
    return constructImageFilename(SaveTarget.of('', s.width, s.height, this.format.ext, -1));
  }

  async save(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.full();
      const data = await encodeFormat(pm, this.format, this.quality);
      if (!this.busy) {
        return;
      }
      this.busy = false;
      const u = await saveWithPicker(this.ctx(), this.fileName(pm), data);
      if (u.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      if (this.busy) {
        toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      }
    } finally {
      this.busy = false;
    }
  }

  async cacheCurrent(): Promise<string[]> {
    this.busy = true;
    try {
      const pm = await this.full();
      const data = await encodeFormat(pm, this.format, this.quality);
      if (!this.busy) {
        return [];
      }
      return [writeCache(this.ctx(), this.fileName(pm), data)];
    } catch (e) {
      return [];
    } finally {
      this.busy = false;
    }
  }

  async share(): Promise<void> {
    try {
      const uris = await this.cacheCurrent();
      if (uris.length > 0) {
        await shareUris(this.ctx(), uris, this.format.mime);
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async copy(): Promise<void> {
    this.busy = true;
    try {
      const pm = await this.full();
      if (!this.busy) {
        return;
      }
      await copyImageToClipboard(pm);
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
    } finally {
      this.busy = false;
    }
  }

  // --- favourites / categories / search ----------------------------------------------------------------------

  isFavorite(t: number): boolean {
    return this.favorites.indexOf(TEXTURE_TYPES[t][0]) >= 0;
  }

  toggleFavorite(t: number): void {
    const n = TEXTURE_TYPES[t][0];
    const list = this.isFavorite(t) ? this.favorites.filter((f: string) => f !== n) : this.favorites.concat([n]);
    this.favorites = list;
    appSettings.put(FAVORITES_KEY, list);
    if (this.category === CAT_FAVORITES && list.length === 0) {
      this.category = CAT_ALL;
    }
  }

  categoryEntries(): number[] {
    return CATEGORY_TITLES.map((_t: string, i: number) => i)
      .filter((c: number) => !(c === CAT_FAVORITES && this.favorites.length === 0));
  }

  filtered(): number[] {
    const res: number[] = [];
    for (let i = 0; i < TEXTURE_TYPES.length; i++) {
      if (this.category === CAT_ALL || (this.category === CAT_FAVORITES ? this.isFavorite(i) :
        categoryOf(i) === this.category)) {
        res.push(i);
      }
    }
    return res;
  }

  runSearch(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
    }
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      const q = this.query.trim().toLowerCase();
      this.searchResult = TEXTURE_TYPES.map((_t: string[], i: number) => i).filter((i: number) =>
      q.length === 0 || tr(TEXTURE_TYPES[i][1]).toLowerCase().indexOf(q) >= 0);
    }, 400);
  }

  // --- parameter rows per type (BrushedMetalParams, CausticsParams, ...) -------------------------------------

  rows(): ParamRow[] {
    const t = this.params.type;
    if (t === T_BRUSHED_METAL) {
      return [
        col(tr('color'), (p: TextureParamsT) => p.color, (p: TextureParamsT, v: number) => {
          p.color = v;
        }),
        int(tr('radius'), 0, 50, (p: TextureParamsT) => p.radius, (p: TextureParamsT, v: number) => {
          p.radius = v;
        }),
        fl(tr('amount'), 0, 1, (p: TextureParamsT) => p.amount, (p: TextureParamsT, v: number) => {
          p.amount = v;
        }),
        fl(tr('shine'), 0, 1, (p: TextureParamsT) => p.shine, (p: TextureParamsT, v: number) => {
          p.shine = v;
        })
      ];
    }
    if (t === T_CAUSTICS) {
      return [
        col(tr('color'), (p: TextureParamsT) => p.backgroundColor, (p: TextureParamsT, v: number) => {
          p.backgroundColor = v;
        }),
        fl(tr('scale'), 1, 512, (p: TextureParamsT) => p.scale, (p: TextureParamsT, v: number) => {
          p.scale = v;
        }),
        int(tr('brightness'), 0, 100, (p: TextureParamsT) => p.brightness, (p: TextureParamsT, v: number) => {
          p.brightness = v;
        }),
        fl(tr('amount'), 0, 10, (p: TextureParamsT) => p.amount, (p: TextureParamsT, v: number) => {
          p.amount = v;
        }),
        fl(tr('turbulence'), 0, 10, (p: TextureParamsT) => p.turbulence, (p: TextureParamsT, v: number) => {
          p.turbulence = v;
        }),
        fl(tr('dispersion'), 0, 10, (p: TextureParamsT) => p.dispersion, (p: TextureParamsT, v: number) => {
          p.dispersion = v;
        }),
        fl(tr('time'), 0, 10, (p: TextureParamsT) => p.time, (p: TextureParamsT, v: number) => {
          p.time = v;
        })
      ];
    }
    if (t === T_CELLULAR) {
      return [
        col(tr('color'), (p: TextureParamsT) => p.color, (p: TextureParamsT, v: number) => {
          p.color = v;
        }),
        fl(tr('scale'), 1, 512, (p: TextureParamsT) => p.scale, (p: TextureParamsT, v: number) => {
          p.scale = v;
        }),
        fl(tr('stretch'), 0.1, 20, (p: TextureParamsT) => p.stretch, (p: TextureParamsT, v: number) => {
          p.stretch = v;
        }),
        fl(tr('angle'), -360, 360, (p: TextureParamsT) => p.angle, (p: TextureParamsT, v: number) => {
          p.angle = v;
        }),
        fl(tr('angle_coefficient'), -10, 10, (p: TextureParamsT) => p.angleCoefficient,
          (p: TextureParamsT, v: number) => {
            p.angleCoefficient = v;
          }),
        fl(tr('gradient_coefficient'), -10, 10, (p: TextureParamsT) => p.gradientCoefficient,
          (p: TextureParamsT, v: number) => {
            p.gradientCoefficient = v;
          }),
        fl('F1', -5, 5, (p: TextureParamsT) => p.f1, (p: TextureParamsT, v: number) => {
          p.f1 = v;
        }),
        fl('F2', -5, 5, (p: TextureParamsT) => p.f2, (p: TextureParamsT, v: number) => {
          p.f2 = v;
        }),
        fl(tr('randomness'), 0, 1, (p: TextureParamsT) => p.randomness, (p: TextureParamsT, v: number) => {
          p.randomness = v;
        }),
        en(tr('grid_type'), GRID_TYPES.map((g: string) => tr(g)), (p: TextureParamsT) => p.gridType,
          (p: TextureParamsT, v: number) => {
            p.gridType = v;
          }),
        fl(tr('distance_power'), 0.1, 10, (p: TextureParamsT) => p.distancePower, (p: TextureParamsT, v: number) => {
          p.distancePower = v;
        }),
        fl(tr('turbulence'), 0, 10, (p: TextureParamsT) => p.turbulence, (p: TextureParamsT, v: number) => {
          p.turbulence = v;
        }),
        fl(tr('amount'), -10, 10, (p: TextureParamsT) => p.amount, (p: TextureParamsT, v: number) => {
          p.amount = v;
        }),
        fl(tr('gain'), 0, 1, (p: TextureParamsT) => p.gain, (p: TextureParamsT, v: number) => {
          p.gain = v;
        }),
        fl(tr('bias'), 0, 1, (p: TextureParamsT) => p.bias, (p: TextureParamsT, v: number) => {
          p.bias = v;
        })
      ];
    }
    if (t === T_CHECK) {
      return [
        col(tr('light_color'), (p: TextureParamsT) => p.foregroundColor, (p: TextureParamsT, v: number) => {
          p.foregroundColor = v;
        }),
        col(tr('dark_color'), (p: TextureParamsT) => p.backgroundColor, (p: TextureParamsT, v: number) => {
          p.backgroundColor = v;
        }),
        int(tr('scale_x'), 1, 128, (p: TextureParamsT) => p.xScale, (p: TextureParamsT, v: number) => {
          p.xScale = v;
        }),
        int(tr('scale_y'), 1, 128, (p: TextureParamsT) => p.yScale, (p: TextureParamsT, v: number) => {
          p.yScale = v;
        }),
        int(tr('fuzziness'), 0, 128, (p: TextureParamsT) => p.fuzziness, (p: TextureParamsT, v: number) => {
          p.fuzziness = v;
        }),
        fl(tr('angle'), -360, 360, (p: TextureParamsT) => p.angle, (p: TextureParamsT, v: number) => {
          p.angle = v;
        })
      ];
    }
    if (t === T_FBM) {
      return [
        fl(tr('amount'), 0.01, 10, (p: TextureParamsT) => p.amount, (p: TextureParamsT, v: number) => {
          p.amount = v;
        }),
        fl(tr('scale'), 1, 512, (p: TextureParamsT) => p.scale, (p: TextureParamsT, v: number) => {
          p.scale = v;
        }),
        fl(tr('stretch'), 0.1, 20, (p: TextureParamsT) => p.stretch, (p: TextureParamsT, v: number) => {
          p.stretch = v;
        }),
        fl(tr('angle'), -360, 360, (p: TextureParamsT) => p.angle, (p: TextureParamsT, v: number) => {
          p.angle = v;
        })
      ];
    }
    if (t === T_MARBLE) {
      return [
        fl(tr('scale'), 1, 512, (p: TextureParamsT) => p.scale, (p: TextureParamsT, v: number) => {
          p.scale = v;
        }),
        fl(tr('stretch'), 0.1, 20, (p: TextureParamsT) => p.stretch, (p: TextureParamsT, v: number) => {
          p.stretch = v;
        }),
        fl(tr('angle'), -360, 360, (p: TextureParamsT) => p.angle, (p: TextureParamsT, v: number) => {
          p.angle = v;
        }),
        fl(tr('turbulence'), 0, 10, (p: TextureParamsT) => p.turbulence, (p: TextureParamsT, v: number) => {
          p.turbulence = v;
        }),
        fl(tr('turbulence_factor'), 0, 5, (p: TextureParamsT) => p.turbulenceFactor,
          (p: TextureParamsT, v: number) => {
            p.turbulenceFactor = v;
          })
      ];
    }
    if (t === T_PLASMA) {
      return [
        col(tr('color'), (p: TextureParamsT) => p.color, (p: TextureParamsT, v: number) => {
          p.color = v;
        }),
        fl(tr('turbulence'), 0, 10, (p: TextureParamsT) => p.turbulence, (p: TextureParamsT, v: number) => {
          p.turbulence = v;
        }),
        fl(tr('scaling'), 0, 1, (p: TextureParamsT) => p.scaling, (p: TextureParamsT, v: number) => {
          p.scaling = v;
        })
      ];
    }
    if (t === T_QUILT) {
      return [
        int(tr('iterations'), 1, 50000, (p: TextureParamsT) => p.iterations, (p: TextureParamsT, v: number) => {
          p.iterations = v;
        }),
        fl('A', -2, 2, (p: TextureParamsT) => p.a, (p: TextureParamsT, v: number) => {
          p.a = v;
        }),
        fl('B', -2, 2, (p: TextureParamsT) => p.b, (p: TextureParamsT, v: number) => {
          p.b = v;
        }),
        fl('C', -2, 2, (p: TextureParamsT) => p.c, (p: TextureParamsT, v: number) => {
          p.c = v;
        }),
        fl('D', -2, 2, (p: TextureParamsT) => p.d, (p: TextureParamsT, v: number) => {
          p.d = v;
        }),
        int('K', 0, 20, (p: TextureParamsT) => p.k, (p: TextureParamsT, v: number) => {
          p.k = v;
        })
      ];
    }
    if (t === T_WOOD) {
      return [
        fl(tr('rings'), 0, 5, (p: TextureParamsT) => p.rings, (p: TextureParamsT, v: number) => {
          p.rings = v;
        }),
        fl(tr('turbulence'), 0, 10, (p: TextureParamsT) => p.turbulence, (p: TextureParamsT, v: number) => {
          p.turbulence = v;
        }),
        fl(tr('gain'), 0, 1, (p: TextureParamsT) => p.gain, (p: TextureParamsT, v: number) => {
          p.gain = v;
        }),
        fl(tr('bias'), 0, 1, (p: TextureParamsT) => p.bias, (p: TextureParamsT, v: number) => {
          p.bias = v;
        }),
        fl(tr('scale'), 1, 512, (p: TextureParamsT) => p.scale, (p: TextureParamsT, v: number) => {
          p.scale = v;
        }),
        fl(tr('stretch'), 0.1, 20, (p: TextureParamsT) => p.stretch, (p: TextureParamsT, v: number) => {
          p.stretch = v;
        }),
        fl(tr('angle'), -360, 360, (p: TextureParamsT) => p.angle, (p: TextureParamsT, v: number) => {
          p.angle = v;
        })
      ];
    }
    if (t === T_ORGANIC_FIBERS) {
      return [
        fl(tr('gmic_param_agent_density'), 0, 50, (p: TextureParamsT) => p.gmic.of.agentDensity,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.agentDensity = v;
          }),
        int(tr('iterations'), 1, 256, (p: TextureParamsT) => p.gmic.of.iterations, (p: TextureParamsT, v: number) => {
          p.gmic.of.iterations = v;
        }),
        int(tr('orientation'), 2, 16, (p: TextureParamsT) => p.gmic.of.orientations,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.orientations = v;
          }),
        int(tr('gmic_param_sensor_distance'), 0, 400, (p: TextureParamsT) => p.gmic.of.sensorDistance,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.sensorDistance = v;
          }),
        fl(tr('gmic_param_sensor_angle'), 0, 180, (p: TextureParamsT) => p.gmic.of.sensorAngle,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.sensorAngle = v;
          }),
        int(tr('gmic_param_motion_distance'), 0, 400, (p: TextureParamsT) => p.gmic.of.motionDistance,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.motionDistance = v;
          }),
        fl(tr('gmic_param_motion_angle'), 0, 180, (p: TextureParamsT) => p.gmic.of.motionAngle,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.motionAngle = v;
          }),
        fl(tr('gmic_param_motion_moment'), 0, 100, (p: TextureParamsT) => p.gmic.of.motionMoment,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.motionMoment = v;
          }),
        fl(tr('gmic_param_trail_blur'), 0, 20, (p: TextureParamsT) => p.gmic.of.trailBlur,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.trailBlur = v;
          }),
        int(tr('gmic_param_particle_size'), 1, 128, (p: TextureParamsT) => p.gmic.of.particleSize,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.particleSize = v;
          }),
        fl(tr('gmic_param_particle_thickness'), 0, 100, (p: TextureParamsT) => p.gmic.of.particleThickness,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.particleThickness = v;
          }),
        int(tr('gmic_param_quantized_orientations'), 1, 32, (p: TextureParamsT) => p.gmic.of.quantizedOrientations,
          (p: TextureParamsT, v: number) => {
            p.gmic.of.quantizedOrientations = v;
          }),
        fl(tr('opacity'), 0, 100, (p: TextureParamsT) => p.gmic.of.opacity, (p: TextureParamsT, v: number) => {
          p.gmic.of.opacity = v;
        }),
        fl(tr('sharpen'), 0, 100, (p: TextureParamsT) => p.gmic.of.sharpening, (p: TextureParamsT, v: number) => {
          p.gmic.of.sharpening = v;
        }),
        en(tr('palette'), ORGANIC_PALETTES.map((n: string) => readableName(n)), (p: TextureParamsT) =>
        p.gmic.of.palette, (p: TextureParamsT, v: number) => {
          p.gmic.of.palette = v;
        })
      ];
    }
    if (t === T_GMIC_RD) {
      return [
        int(tr('iterations'), 1, 10, (p: TextureParamsT) => p.gmic.rdIterations, (p: TextureParamsT, v: number) => {
          p.gmic.rdIterations = v;
        }),
        fl(tr('just_size'), 0, 20, (p: TextureParamsT) => p.gmic.rdSize, (p: TextureParamsT, v: number) => {
          p.gmic.rdSize = v;
        }),
        en(tr('gmic_param_mode'), RD_MODES.map((n: string) => readableName(n)), (p: TextureParamsT) => p.gmic.rdMode,
          (p: TextureParamsT, v: number) => {
            p.gmic.rdMode = v;
          })
      ];
    }
    if (t === T_TRUCHET) {
      return [
        int(tr('scale'), 1, 256, (p: TextureParamsT) => p.gmic.trScale, (p: TextureParamsT, v: number) => {
          p.gmic.trScale = v;
        }),
        int(tr('radius'), 1, 64, (p: TextureParamsT) => p.gmic.trRadius, (p: TextureParamsT, v: number) => {
          p.gmic.trRadius = v;
        }),
        fl(tr('gmic_param_smoothness'), 0, 10, (p: TextureParamsT) => p.gmic.trSmoothness,
          (p: TextureParamsT, v: number) => {
            p.gmic.trSmoothness = v;
          }),
        en(tr('type'), TRUCHET_TYPES.map((n: string) => readableName(n)), (p: TextureParamsT) => p.gmic.trType,
          (p: TextureParamsT, v: number) => {
            p.gmic.trType = v;
          }),
        en(tr('gmic_param_color_mode'), TRUCHET_COLOR_MODES.map((n: string) => readableName(n)),
          (p: TextureParamsT) => p.gmic.trColorMode, (p: TextureParamsT, v: number) => {
            p.gmic.trColorMode = v;
          })
      ];
    }
    if (isFastNoise(t) && this.params.fast) {
      const cfg: FastNoiseConfig = fastNoiseConfig(t);
      const res: ParamRow[] = [];
      if (TEXTURE_TYPES[t][0] !== 'RingedPlanet') {
        res.push(fl(tr('scale'), 0.001, 0.05, (p: TextureParamsT) => p.fast!.scale, (p: TextureParamsT, v: number) => {
          p.fast!.scale = v;
        }, 4));
      }
      cfg.values.forEach((info: ParamInfo, i: number) => {
        res.push(fl(tr(info.title), info.min, info.max, (p: TextureParamsT) => p.fast!.values[i],
          (p: TextureParamsT, v: number) => {
            p.fast!.values[i] = v;
          }, info.roundTo));
      });
      cfg.colors.forEach((title: string, i: number) => {
        res.push(col(tr(title), (p: TextureParamsT) => p.fast!.colors[i], (p: TextureParamsT, v: number) => {
          p.fast!.colors[i] = v;
        }));
      });
      res.push(int(tr('seed'), -10000, 10000, (p: TextureParamsT) => p.fast!.seed, (p: TextureParamsT, v: number) => {
        p.fast!.seed = v;
      }));
      return res;
    }
    return [];
  }

  rowRadius(i: number, n: number): BorderRadiuses {
    if (n === 1) {
      return { topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 16 };
    }
    return i === 0 ? R_TOP : (i === n - 1 ? R_BOTTOM : R_CENTER);
  }

  // --- UI ------------------------------------------------------------------------------------------------------

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  Preview() {
    Stack() {
      if (this.preview) {
        Image(this.preview)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)          .borderRadius(12)
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(Math.max(0.01, Math.min(100, Math.max(1, this.tw) / Math.max(1, this.th))))
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
    .animation({ duration: motion(250) })
  }

  // ResizeImageField (no original size)
  @Builder
  SizeField() {
    Row({ space: 4 }) {
      ForEach([0, 1], (i: number) => {
        Column() {
          Text(tr(i === 0 ? 'width' : 'height', ' '))
            .fontSize(12)
            .fontColor(this.colors.onSurfaceVariant)
            .margin({ left: 16, top: 6 })
          TextInput({ text: i === 0 ? this.wText : this.hText })
            .type(InputType.Number)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .height(40)
            .onChange((v: string) => {
              const digits = v.replace(/[^0-9]/g, '');
              const n = Math.min(8192, parseInt(digits) || 0);
              if (i === 0) {
                this.wText = digits.length > 0 ? `${n}` : '';
                if (n !== this.tw) {
                  this.beginChange();
                  this.tw = n;
                  this.updatePreview();
                }
              } else {
                this.hText = digits.length > 0 ? `${n}` : '';
                if (n !== this.th) {
                  this.beginChange();
                  this.th = n;
                  this.updatePreview();
                }
              }
            })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .height(64)
        .borderRadius(i === 0 ? { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 } :
          { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
        .border({ width: 1, color: this.colors.outline })
        .backgroundColor(this.colors.surfaceContainer)
      }, (i: number) => `${i}`)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  CategoryMenu() {
    Column({ space: 4 }) {
      ForEach(this.categoryEntries(), (c: number, i: number) => {
        Text(tr(CATEGORY_TITLES[c]))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(c === this.category ? this.colors.onSecondary : this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .width('100%')
          .height(40)
          .padding({ left: 16, right: 16 })
          .borderRadius(i === 0 ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
            (i === this.categoryEntries().length - 1 ? { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 } :
              4))
          .backgroundColor(c === this.category ? this.colors.secondary : this.colors.surfaceContainerHigh)
          .onClick(() => {
            this.showCategories = false;
            this.category = c;
          })
      }, (c: number) => `${c}`)
    }
    .width(180)
    .padding(8)
  }

  @Builder
  BeforeExpand() {
    Row({ space: 4 }) {
      Stack() {
        AppIcon({
          name: 'Rounded.FilterAlt',
          color: this.category !== CAT_ALL ? this.colors.onSecondary : this.colors.onSecondaryContainer
        })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.category !== CAT_ALL ? this.colors.secondary : hexAlpha(this.colors.secondaryContainer,
        0.2))
      .accessibilityText(tr('filter'))
      .onClick(() => {
        this.showCategories = true;
      })
      .bindPopup(this.showCategories, {
        builder: () => {
          this.CategoryMenu()
        },
        placement: Placement.Bottom,
        popupColor: this.colors.surfaceContainer,
        enableArrow: false,
        radius: 24,
        backgroundBlurStyle: BlurStyle.NONE,
        onStateChange: (e) => {
          if (!e.isVisible) {
            this.showCategories = false;
          }
        }
      })

      Stack() {
        AppIcon({ name: 'Outlined.Search', color: this.colors.onTertiaryContainer })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(hexAlpha(this.colors.tertiaryContainer, 0.2))
      .accessibilityText(tr('search_here'))
      .onClick(() => {
        this.query = '';
        this.searchResult = TEXTURE_TYPES.map((_t: string[], i: number) => i);
        this.showSearch = true;
      })
    }
  }

  @Builder
  TypeSelector() {
    DataSelector({
      title: tr('texture_type'),
      icon: 'TwoTone.Brick',
      entries: this.filtered().map((i: number) => tr(TEXTURE_TYPES[i][1])),
      selected: this.filtered().indexOf(this.params.type),
      spanCount: 4,
      minSpanCount: 2,
      chipHeight: 46,
      badge: `${this.filtered().length}`,
      chipImages: this.filtered().map((i: number) => this.thumbs[i]),
      showBookmarks: true,
      favorites: this.filtered().map((i: number) => this.isFavorite(i)),
      hasBeforeExpand: true,
      beforeExpand: () => {
        this.BeforeExpand()
      },
      onBookmark: (k: number) => {
        this.toggleFavorite(this.filtered()[k]);
      },
      onSelect: (k: number) => {
        this.selectType(this.filtered()[k]);
      }
    })
      .borderRadius(16)
      .backgroundColor(this.colors.surface)
  }

  @Builder
  Row_(r: ParamRow, i: number, n: number) {
    if (r.kind === 2) {
      Column() {
        ColorRowSelector({
          value: r.get(this.params),
          title: r.title,
          onChange: (c: number) => this.update((p: TextureParamsT) => r.set(p, c))
        })
      }
      .width('100%')
      .padding({ top: 8, bottom: 8, left: 4, right: 4 })
      .borderRadius(this.rowRadius(i, n))
      .backgroundColor(this.colors.surface)
    } else if (r.kind === 3) {
      Column() {
        DataSelector({
          title: r.title,
          entries: r.entries,
          selected: r.get(this.params),
          spanCount: 1,
          onSelect: (k: number) => this.update((p: TextureParamsT) => r.set(p, k))
        })
      }
      .width('100%')
      .borderRadius(this.rowRadius(i, n))
      .backgroundColor(this.colors.surface)
    } else {
      EnhancedSliderItem({
        value: r.get(this.params),
        title: r.title,
        min: r.min,
        max: r.max,
        decimals: r.decimals,
        containerColor: this.colors.surface,
        radius: this.rowRadius(i, n),
        onValue: (v: number) => this.update((p: TextureParamsT) => r.set(p, r.kind === 1 ? Math.round(v) :
        roundTo(v, r.decimals)))
      })
    }
  }

  selectedPalette(): number {
    const f = this.params.fast;
    if (!f) {
      return -1;
    }
    return GRADIENT_PALETTES.findIndex((g: GradientPalette) => {
      const s = g.sampleColors(f.colors.length);
      return s.every((c: number, i: number) => (c >>> 0) === (f.colors[i] >>> 0));
    });
  }

  // GradientPaletteSelector
  @Builder
  PaletteSelector() {
    Column() {
      Text(tr('palette'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ left: 8, right: 8, top: 8 })
      List({ space: 2 }) {
        ForEach(GRADIENT_PALETTES, (g: GradientPalette, i: number) => {
          ListItem() {
            Column({ space: 4 }) {
              Column()
                .width(64)
                .height(18)
                .borderRadius(4)
                .linearGradient({
                  angle: 90,
                  colors: g.stops.map((c: number, k: number): [ResourceColor, number] =>
                  [cssColor(c), k / Math.max(1, g.stops.length - 1)])
                })
              Text(g.label)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.selectedPalette() === i ? this.colors.onTertiaryContainer : this.colors.onSurface)
                .maxLines(1)
            }
            .padding(8)
            .borderRadius(i === 0 ? { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 } :
              (i === GRADIENT_PALETTES.length - 1 ? { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 } : 4))
            .backgroundColor(this.selectedPalette() === i ? this.colors.tertiaryContainer : this.colors.surfaceContainer)
            .onClick(() => {
              this.update((p: TextureParamsT) => {
                if (p.fast) {
                  p.fast.colors = g.sampleColors(p.fast.colors.length).map((c: number) => c >>> 0);
                }
              });
            })
          }
        }, (g: GradientPalette) => g.name)
      }
      .listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(64)
      .contentStartOffset(8)
      .contentEndOffset(8)
      .margin({ top: 8, bottom: 8 })
      .fadingEdge(true)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(8)
    .borderRadius(24)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  TypeParams() {
    Column({ space: 4 }) {
      ForEach(this.rows(), (r: ParamRow, i: number) => {
        this.Row_(r, i, this.rows().length + (this.params.type === T_BRUSHED_METAL ? 1 : 0))
      }, (r: ParamRow, i: number) => `${this.params.type}:${i}:${r.title}`)
      if (this.params.type === T_BRUSHED_METAL) {
        SwitchCard({
          title: tr('monochrome'),
          checked: this.params.monochrome,
          radius: R_BOTTOM,
          onToggle: (v: boolean) => this.update((p: TextureParamsT) => {
            p.monochrome = v;
          })
        })
      }
      if (isFastNoise(this.params.type)) {
        this.PaletteSelector()
      }
    }
    .width('100%')
  }

  @Builder
  ParamsSelection() {
    Column({ space: 8 }) {
      Row() {
        IconBox({ name: 'Rounded.Build' })
        Text(tr('params'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 12 })
      }
      .width('100%')
      .margin({ bottom: 8 })

      Column({ space: 4 }) {
        this.TypeSelector()
        this.TypeParams()
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.SizeField()
      this.ParamsSelection()
      FormatSelector({
        forceEnabled: true,
        formats: FORMATS,
        selected: this.format,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.format) {
            this.beginChange();
            this.format = f;
          }
        }
      })
        .margin({ top: 4 })
      if (this.format.canChangeQuality) {
        EnhancedSliderItem({
          value: this.quality,
          title: tr('quality'),
          icon: this.quality > 80 ? 'Outlined.QualityHigh' :
            (this.quality > 40 ? 'Outlined.QualityMedium' : 'Outlined.QualityLow'),
          min: 1,
          max: 100,
          steps: 98,
          valueSuffix: ' %',
          decimals: 0,
          onValue: (v: number) => {
            const q = Math.round(v);
            if (q !== this.quality) {
              this.beginChange();
              this.quality = q;
            }
          }
        })
      }
    }
    .width('100%')
  }

  @Builder
  BottomBar() {
    Row() {
      ShareActions({
        onShare: () => {
          this.share();
        },
        onCopy: () => {
          this.copy();
        },
        prepareEdit: () => this.cacheCurrent()
      })
      Row() {
        this.IconBtn('Rounded.Undo', 'Undo', () => this.undoStack.length > 0, () => this.undo())
        this.IconBtn('Rounded.Redo', 'Redo', () => this.redoStack.length > 0, () => this.redo())
      }
      .padding(2)
      .margin({ left: 4 })
      .borderRadius(28)
      .backgroundColor(this.colors.surface)

      Blank()
      Row() {
        AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
      }
      .width(56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(Sh.sRadius(Sh.corner(16)))
      .backgroundColor(Sh.sBg(this.colors.primaryContainer))
      .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
      .shadow(Sh.sShadow(fabShadow()))
      .accessibilityText(tr('save'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => {
          openOneTimeSave(() => this.save(), false);
        }),
        TapGesture().onAction(() => {
          this.save();
        })))
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  // TextureSearchSheet content
  @Builder
  SearchContent() {
    if (this.searchResult.length > 0) {
      Column({ space: 4 }) {
        ForEach(this.searchResult, (t: number, i: number) => {
          Row() {
            Stack() {
              if (this.thumbs[t]) {
                Image(this.thumbs[t]).width('100%').height('100%').objectFit(ImageFit.Cover)
              }
            }
            .width(48)
            .height(48)
            .scale({ x: 1.2, y: 1.2 })
            .borderRadius(12)
            .clip(true)
            .backgroundColor(this.colors.surfaceContainerHighest)
            Text(tr(TEXTURE_TYPES[t][1]))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(t === this.params.type ? this.colors.onTertiaryContainer : this.colors.onSurface)
              .layoutWeight(1)
              .margin({ left: 20, right: 8 })
            Stack() {
              AppIcon({
                name: this.isFavorite(t) ? 'Rounded.BookmarkRemove' : 'Outlined.Bookmark',
                color: this.isFavorite(t) ? (t === this.params.type ? this.colors.onPrimaryContainer :
                this.colors.primary) : (t === this.params.type ? this.colors.onTertiaryContainer :
                this.colors.onSurface)
              })
                .opacity(this.isFavorite(t) ? 1 : (t === this.params.type ? 0.65 : 0.35))
            }
            .width(40)
            .height(40)
            .offset({ x: 8 })
            .onClick(() => this.toggleFavorite(t))
          }
          .width('100%')
          .padding(16)
          .borderRadius(i === 0 ? R_TOP : (i === this.searchResult.length - 1 ? R_BOTTOM : R_CENTER))
          .backgroundColor(t === this.params.type ? this.colors.tertiaryContainer : this.colors.surfaceContainer)
          .onClick(() => {
            this.selectType(t);
            this.showSearch = false;
          })
        }, (t: number) => `${t}`)
      }
      .width('100%')
      .padding({ top: 16, bottom: 16 })
    } else {
      Column() {
        Text(tr('nothing_found_by_search'))
          .fontSize(18)
          .fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .padding({ left: 24, right: 24, top: 8, bottom: 8 })
        AppIcon({ name: 'Outlined.SearchOff', iconSize: 140, color: this.colors.onSurface })
      }
      .width('100%')
      .height(360)
      .justifyContent(FlexAlign.Center)
    }
  }

  @Builder
  SearchField() {
    Row() {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
      }
      .width(40)
      .height(40)
      .margin({ left: 4 })
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('close'))
      .onClick(() => {
        this.showSearch = false;
      })
      TextInput({ text: this.query, placeholder: tr('search_here') })
        .layoutWeight(1)
        .fontSize(16)
        .fontColor(this.colors.onSurface)
        .placeholderColor(this.colors.onSurfaceVariant)
        .backgroundColor(Color.Transparent)
        .enterKeyType(EnterKeyType.Search)
        .onChange((v: string) => {
          this.query = v;
          this.runSearch();
        })
      if (this.query.length > 0) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .margin({ right: 4 })
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('close'))
        .onClick(() => {
          this.query = '';
          this.runSearch();
        })
      }
    }
    .width('100%')
    .height(56)
    .borderRadius(28)
    .border({ width: 1, color: this.colors.outlineVariant })
    .backgroundColor(this.colors.surfaceContainerHigh)
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('texture_generation'),
          collapse: this.collapse,
          emoji: 'show',
          onBack: () => {
            this.showExit = true;
          }
        })
        if (this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState, expanded: false }) {
            this.Preview()
          }
        }
        Scroll(this.scroller) {
          Column() {
            if (!this.headerState.isBlocked) {
              ImageStickyHeader({ state: this.headerState, expanded: false }) {
                this.Preview()
              }
            }
            Column() {
              this.Controls()
            }
            .padding({ left: 20, right: 20, top: 20 })
          }
          .padding({ bottom: 100 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })

        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showSearch) {
        ModalSheet({
          noConfirm: true,
          maxContentHeight: 640,
          onDismiss: () => {
            this.showSearch = false;
          },
          content: () => {
            this.SearchContent()
          },
          leading: () => {
            this.SearchField()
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
      if (this.busy) {
        SavingOverlay({
          done: 0,
          total: 0,
          onCancel: () => {
            this.cancel?.cancel();
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
