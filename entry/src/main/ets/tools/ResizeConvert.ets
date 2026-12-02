import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { buttonShadow, containerBorder, motion } from '../common/Container';
import { BadImageWidget, previewsEnabled } from '../components/BadImageWidget';
import { ItbInfo, qualityStringOf, resizeTypeString } from '../common/ItbMetadata';
import { DrawTool } from './DrawTool';
import { CropTool } from './CropTool';
import { CurvesTool } from './CurvesTool';
import { FilterTool } from './FilterTool';
import { EraseBgTool } from './EraseBgTool';
import { AppIcon } from '../components/AppIcon';
import { CIRCLE, corner, sBg, sBorder, shapeClip, shaped, sRadius } from '../components/Shapes';
import { AppSwitch } from '../components/AppSwitch';
import { EnhancedSlider } from '../components/EnhancedSlider';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encode, encodeFormat, FORMATS, formatForExt, humanSize, ImageFormatInfo, loadImage, LoadedImage,
  SaveProgress, saveManyWithProgress, scaleByMaxBytes, shareUris, transform, writeCache
} from '../common/ImageCore';
import { formatByName } from '../common/ImageCore';
import { ExifTag, readExif, stripAllMetadata, withExif, writeExifCopy } from '../common/Exif';
import {
  METADATA_TAGS, PRESET_ALL, PRESET_CUSTOM, PRESET_KEEP_DATE_COPYRIGHT, PRESET_LOCATION, PRESET_PRIVACY, presetTags,
  tagLabel
} from '../common/MetadataTags';
import { markChanged } from '../common/ToolGuard';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { effectKit } from '@kit.ArkGraphics2D';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { EditExifSheet } from '../components/EditExifSheet';
import { CompareSheet } from '../components/CompareSheet';
import { IconBox, iconContainerColor, iconContentColor } from '../components/IconBox';
import { SliderCard } from '../components/SliderCard';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NumField } from '../components/NumField';
import { toasts } from '../common/Toast';
import { autoContentColors } from '../common/ContentColors';
import { BusinessError } from '@kit.BasicServicesKit';
import { ShareActions } from '../components/ShareActions';
import { FormatSelector } from '../components/FormatSelector';
import { ImageCounter } from '../components/ImageCounter';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedLoadingIndicator } from '../components/LoadingIndicator';
import { ZoomView } from '../components/ZoomView';
import { AlertOverlay } from '../components/AlertOverlay';
import { resampleTo, scaleModeTitleKey } from '../common/Resample';
import { ScaleModeSelector, ScaleModesInfo } from '../components/ScaleModeSelector';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import {
  BUILT_IN_PROFILES, BuiltInProfile, customProfiles, ExportProfile, formatOfTitle, formatTitleOf, K_EXPORT_PROFILES,
  platformIcon, platformIconSize, ProfileInfo, ProfilePreset, upsertProfile
} from '../common/ExportProfiles';
import { ExportProfilesSheet } from '../components/ExportProfilesSheet';
import { EditPresetsSheet } from '../components/EditPresetsSheet';
import { TransparencyChecker } from '../components/Checker';
import { AspectRatioSelector } from '../components/AspectRatioSelector';
import { AR_CUSTOM, AR_FREE, AR_NUMERIC, AR_ORIGINAL, AR_SAVED, AspectRatioItem, aspectRatioList } from '../common/AspectRatios';
import { backgroundForNoAlpha, K_BG_COLOR_NA, PngParams, pngParams } from '../common/ImageCore';

const PRESET_TELEGRAM = -2;
// Preset.AspectRatio(ratio, isFit) (presetRatio / presetFit hold the values)
const PRESET_ASPECT = -3;

// ResizeType entries (DEFAULT_RESIZE_TYPE ordinal)
const RT_EXPLICIT = 0;
const RT_FLEXIBLE = 1;
const RT_CROP = 2;
const RT_FIT = 3;
// ResizeAnchor entries
const ANCHOR_DEFAULT = 0;
const ANCHOR_WIDTH = 1;
const ANCHOR_HEIGHT = 2;
const ANCHOR_MAX = 3;
const ANCHOR_MIN = 4;
const ANCHOR_KEYS: string[] = ['basic', 'width', 'height', 'max', 'min'];
// Position entries (Center, TopLeft, TopRight, BottomLeft, BottomRight, TopCenter, CenterRight, BottomCenter,
// CenterLeft) with their x/y alignment (0 start, 0.5 centre, 1 end)
const POSITION_KEYS: string[] = ['center', 'top_left', 'top_right', 'bottom_left', 'bottom_right', 'top_center',
  'center_right', 'bottom_center', 'center_left'];
const POSITION_X: number[] = [0.5, 0, 1, 0, 1, 0.5, 1, 0.5, 0];
const POSITION_Y: number[] = [0.5, 0, 0, 1, 1, 0, 0.5, 1, 0.5];

// SettingsState.presets: PRESETS = "v*v*..." (default List(6) { 100 - it * 10 })
function presetValues(): number[] {
  const raw = appSettings.str('presets', '');
  const list = raw.split('*').map((s: string) => parseInt(s, 10)).filter((n: number) => !Number.isNaN(n));
  return list.length > 0 ? list : [100, 90, 80, 70, 60, 50];
}

// LimitsResizeType: Skip / Recode / Zoom (+ autoRotateLimitBox)
const LIMIT_SKIP = 0;
const LIMIT_RECODE = 1;
const LIMIT_ZOOM = 2;

class Snapshot {
  outW: number = 0;
  outH: number = 0;
  rotation: number = 0;
  flipH: boolean = false;
  formatExt: string = 'png';
  quality: number = 100;
  maxKb: number = 0;
  keepExif: boolean = false;
  limitType: number = LIMIT_RECODE;
  autoRotate: boolean = false;
  resizeType: number = 0;
  scaleMode: number = 0;
  colorSpace: number = 0;
  rtAnchor: number = 0;
  rtPosition: number = 0;
  rtUpscale: boolean = false;
  rtBlurBg: boolean = true;
  rtBlurRadius: number = 35;
  rtCanvasColor: number = 0;
  preset: number = -1;
  presetRatio: number = 1;
  presetFit: boolean = false;
  formatIndex: number = 0;
  // Single Edit: the edited bitmap (updateBitmapAfterEditing is part of the history)
  pm: image.PixelMap | undefined = undefined;
  pmW: number = 0;
  pmH: number = 0;
}

// Single Edit's ImageExtraTransformBar options
const EDIT_NONE = 0;
const EDIT_CROP = 1;
const EDIT_CURVES = 2;
const EDIT_FILTER = 3;
const EDIT_DRAW = 4;
const EDIT_ERASE = 5;

@ComponentV2
export struct ResizeConvert {
  @Param uris: string[] = [];
  @Param showWidthHeight: boolean = true;
  @Param weightMode: boolean = false;
  @Param limitsMode: boolean = false;
  @Param deleteExifMode: boolean = false;
  // Single Edit (SingleEditContent): one image, ImageExtraTransformBar (crop / curves / filter / draw / erase
  // background) opening the tools as FullscreenEditOptions over the screen
  @Param singleEdit: boolean = false;
  @Local editOption: number = EDIT_NONE;
  @Local picW: number = 0;
  @Local picH: number = 0;
  // AdaptiveLayoutScreen's imageStickyHeader: the preview pinned under the top bar (size 0..4, lock)
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  // the space between the top bar and the bottom bar (the sticky header's full height)
  @Local previewAreaH: number = 0;
  // the aspect ratio of the shown picture (the decoded preview once it is ready)
  @Local previewAr: number = 0;
  // isImageLoading: the preview is being recomputed for the current options
  @Local previewLoading: boolean = false;
  @Local editUri: string = '';
  @Event onPickMore: () => void = () => {
  };
  @Event onPickMoreLong: () => void = () => {
  };
  @Event onUrisChanged: (uris: string[]) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  // the PNG compression-type options (format selector's quality card) also refresh the size estimate
  @Local png: PngParams = pngParams;
  @Local maxKb: number = 0;
  @Local images: LoadedImage[] = [];
  @Local index: number = 0;
  @Local outW: number = 0;
  @Local presetValue: number = -1;
  @Local presetRatio: number = 1;
  @Local presetFit: boolean = false;
  @Local showProfiles: boolean = false;
  // PresetSelector's SwipeToReveal (end to start, 88 dp): the edit-presets button behind the card
  @Local presetsRevealed: boolean = false;
  @Local showEditPresets: boolean = false;
  // the profile the user applied last ('b:<id>' / 'c:<name>'), kept while the settings still match it
  @Local preferredProfile: string = '';
  @Local outSize: number = -1;
  @Local showPresetInfo: boolean = false;
  @Local showResizeTypeInfo: boolean = false;
  @Local resizeType: number = appSettings.getNum('DEFAULT_RESIZE_TYPE', 0);
  @Local scaleMode: number = appSettings.getNum('IMAGE_SCALE_MODE', 0);
  @Local colorSpace: number = appSettings.getNum('IMAGE_SCALE_COLOR_SPACE', 0);
  @Local showScaleInfo: boolean = false;
  @Local showResetDialog: boolean = false;
  @Local showExifSheet: boolean = false;
  @Local showCompare: boolean = false;
  @Local previewPm: image.PixelMap | undefined = undefined;
  @Local exifEdit: ExifTag[] = [];
  @Local showOriginal: boolean = false;
  // ResizeType.Flexible(resizeAnchor) / CenterCrop & Fit (canvasColor, blurRadius, position, upscaleToFitCanvas)
  @Local rtAnchor: number = ANCHOR_DEFAULT;
  @Local rtPosition: number = 0;
  @Local rtUpscale: boolean = false;
  @Local rtBlurBg: boolean = true;
  @Local rtBlurRadius: number = 35;
  @Local rtCanvasColor: number = 0;
  private estimateTimer: number = -1;
  private estimateGen: number = 0;
  @Local outH: number = 0;
  @Local rotation: number = 0;
  @Local flipH: boolean = false;
  // updateWidth / updateHeight of the source change only that side (the Flexible type keeps the aspect)
  @Local keepAspect: boolean = false;
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  private qualityDragging: boolean = false;
  @Local keepExif: boolean = false;
  @Local limitType: number = LIMIT_RECODE;
  @Local autoRotate: boolean = false;
  @Local busy: boolean = false;
  @Local saveDone: number = 0;
  @Local saveTotal: number = 0;
  @Local showZoom: boolean = false;
  @Local statusBarHeight: number = 0;
  // Delete EXIF: removal preset + selected tags (empty = all metadata)
  @Local exifPreset: number = PRESET_ALL;
  @Local exifTags: string[] = [];
  @Local showTagSheet: boolean = false;
  @Local tagSearch: string = '';
  @Local undoStack: Snapshot[] = [];
  @Local redoStack: Snapshot[] = [];
  private progress: SaveProgress = new SaveProgress();
  private loadedFor: string = '';

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    // rememberImageState: the middle size with generatePreviews, the smallest without
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    // SaveExifWidget: exifWidgetInitialState turns "keep EXIF" on when the screen opens
    if (appSettings.getBool('EXIF_WIDGET_INITIAL_STATE', false)) {
      this.keepExif = true;
    }
    this.load();
  }

  @Monitor('uris')
  onUris(): void {
    this.load();
  }

  // the compressed size of the current image with the current options (debounced like the source's preview job)
  @Monitor('index', 'outW', 'outH', 'rotation', 'flipH', 'format', 'quality', 'keepExif', 'maxKb', 'images', 'resizeType',
    'scaleMode', 'colorSpace', 'rtAnchor', 'rtPosition', 'rtUpscale', 'rtBlurBg', 'rtBlurRadius', 'rtCanvasColor',
    'png.lossyColors', 'png.lossyEffort', 'png.oxiEffort', 'png.quantQuality', 'png.quantSpeed', 'png.quantColors', 'png.tiffScheme')
  onOptions(): void {
    if (this.deleteExifMode) {
      return;
    }
    clearTimeout(this.estimateTimer);
    const gen = ++this.estimateGen;
    // isImageLoading: the preview shows the loading indicator until the new preview is ready
    this.previewLoading = this.current()?.pixelMap !== undefined;
    this.estimateTimer = setTimeout(async () => {
      const img = this.current();
      if (!img || !img.pixelMap) {
        if (gen === this.estimateGen) {
          this.previewLoading = false;
        }
        return;
      }
      try {
        const data = await this.process(img);
        if (gen === this.estimateGen) {
          this.outSize = data ? data.byteLength : -1;
          // previewBitmap: the compressed result decoded again (compare / zoom)
          let pm: image.PixelMap | undefined;
          if (data && data.byteLength > 0 && (this.isMainMode() || this.formatMode())) {
            try {
              const src = image.createImageSource(data);
              pm = await src.createPixelMap();
              src.release();
            } catch (e) {
              pm = undefined;
            }
          }
          if (gen !== this.estimateGen) {
            // newer options arrived while this preview decoded: drop it, the newer run owns the preview
            pm?.release();
            return;
          }
          let ar = 0;
          if (pm !== undefined) {
            try {
              const sz = pm.getImageInfoSync().size;
              ar = sz.width / Math.max(1, sz.height);
            } catch (e) {
              ar = 0;
            }
          }
          const old = this.previewPm;
          this.previewAr = ar;
          this.previewPm = pm;
          old?.release();
        }
      } catch (e) {
      }
      if (gen === this.estimateGen) {
        this.previewLoading = false;
      }
    }, 400);
  }

  async load(): Promise<void> {
    const key = this.uris.join('|');
    if (key === this.loadedFor) {
      return;
    }
    this.loadedFor = key;
    const list: LoadedImage[] = [];
    for (const u of this.uris) {
      try {
        list.push(await loadImage(u));
      } catch (e) {
        hilog.error(0, 'RC', 'load failed %{public}s', JSON.stringify(e));
      }
    }
    if (list.length === 0 && this.uris.length > 0) {
      // nothing could be decoded: back to the "pick image" screen, as the source's empty image list
      this.loadedFor = '';
      this.onUrisChanged([]);
      return;
    }
    this.images = list;
    autoContentColors(list.length > 0 ? list[0].pixelMap : undefined);
    this.exifEdit = [];
    if (this.isMainMode() && list.length === 1 && !appSettings.getBool('ALWAYS_CLEAR_EXIF', false)) {
      try {
        this.exifEdit = await readExif(list[0].uri);
      } catch (e) {
      }
    }
    if (this.deleteExifMode && list.length > 0) {
      // DeleteExifContent: onGoBack shows the exit dialog whenever images are picked
      markChanged(true);
    }
    this.undoStack = [];
    this.redoStack = [];
    // settingsState.defaultImageFormat ?: the picked image's format
    if (list.length > 0 && !this.deleteExifMode) {
      this.format = this.defaultFormat(list[0]);
      const q = parseInt(appSettings.getStr('DEFAULT_QUALITY', ''), 10);
      this.quality = Number.isNaN(q) ? 100 : q;
    }
    this.select(0);
    this.onOptions();
  }

  select(i: number): void {
    this.index = i;
    const img = this.images[i];
    if (img) {
      if (this.limitsMode) {
        // ResizeImageField starts from the image size; limits only act on images above them
        this.outW = img.width;
        this.outH = img.height;
      } else {
        this.outW = img.width;
        this.outH = img.height;
      }
      // ImageGetter's ImageInfo: settingsState.defaultImageFormat ?: the image's own format
      if (!this.deleteExifMode) {
        this.format = this.defaultFormat(img);
      }
    }
  }

  defaultFormat(img: LoadedImage): ImageFormatInfo {
    const def = appSettings.getStr('DEFAULT_IMAGE_FORMAT', '');
    const byTitle = formatByName(def);
    const own = FORMATS.find((f: ImageFormatInfo) => f === formatForExt(img.ext) &&
      (f.ext === img.ext || img.ext === 'jpeg' || img.ext === 'heif' || img.ext === 'tif'));
    return byTitle ?? own ?? FORMATS[0];
  }

  current(): LoadedImage | undefined {
    return this.images[this.index];
  }

  // ---- undo / redo (source: UndoRedoButtons + history of image info) ----
  snapshot(): Snapshot {
    const s = new Snapshot();
    s.outW = this.outW;
    s.outH = this.outH;
    s.rotation = this.rotation;
    s.flipH = this.flipH;
    s.formatExt = this.format.ext;
    s.formatIndex = Math.max(0, FORMATS.indexOf(this.format));
    s.presetRatio = this.presetRatio;
    s.presetFit = this.presetFit;
    s.quality = this.quality;
    s.maxKb = this.maxKb;
    s.keepExif = this.keepExif;
    s.limitType = this.limitType;
    s.autoRotate = this.autoRotate;
    s.resizeType = this.resizeType;
    s.scaleMode = this.scaleMode;
    s.colorSpace = this.colorSpace;
    s.rtAnchor = this.rtAnchor;
    s.rtPosition = this.rtPosition;
    s.rtUpscale = this.rtUpscale;
    s.rtBlurBg = this.rtBlurBg;
    s.rtBlurRadius = this.rtBlurRadius;
    s.rtCanvasColor = this.rtCanvasColor;
    s.preset = this.presetValue;
    const img = this.current();
    if (img) {
      s.pm = img.pixelMap;
      s.pmW = img.width;
      s.pmH = img.height;
    }
    return s;
  }

  // replaces the working bitmap of the current image (Single Edit history)
  setBitmap(pm: image.PixelMap | undefined, w: number, h: number): void {
    const img = this.current();
    if (!img || pm === undefined || img.pixelMap === pm) {
      return;
    }
    const n = new LoadedImage();
    n.uri = img.uri;
    n.name = img.name;
    n.ext = img.ext;
    n.size = img.size;
    n.width = w;
    n.height = h;
    n.pixelMap = pm;
    const list = this.images.slice();
    list[this.index] = n;
    this.images = list;
  }

  // ImageExtraTransformBar: the current bitmap (rotation / flip applied) goes to the option as a cached PNG
  async openEdit(option: number): Promise<void> {
    const img = this.current();
    if (!img || !img.pixelMap || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const base = await transform(img.pixelMap, 0, 0, this.rotation, this.flipH);
      const data = await encode(base, 'image/png', 100);
      if (base !== img.pixelMap) {
        base.release();
      }
      this.editUri = writeCache(this.ctx(), `single_edit_${Date.now()}.png`, data);
      this.editOption = option;
    } catch (e) {
      hilog.error(0, 'RC', 'edit option failed %{public}s', JSON.stringify(e));
    }
    this.busy = false;
  }

  // updateBitmapAfterEditing: the result becomes the bitmap, its size the output size
  applyEdit(pm: image.PixelMap): void {
    this.remember();
    const info = pm.getImageInfoSync();
    this.rotation = 0;
    this.flipH = false;
    this.setBitmap(pm, info.size.width, info.size.height);
    this.outW = info.size.width;
    this.outH = info.size.height;
    this.presetValue = -1;
    this.editOption = EDIT_NONE;
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  restore(s: Snapshot): void {
    this.outW = s.outW;
    this.outH = s.outH;
    this.rotation = s.rotation;
    this.flipH = s.flipH;
    this.format = FORMATS[s.formatIndex] ?? formatForExt(s.formatExt);
    this.quality = s.quality;
    this.presetRatio = s.presetRatio;
    this.presetFit = s.presetFit;
    this.maxKb = s.maxKb;
    this.keepExif = s.keepExif;
    this.limitType = s.limitType;
    this.autoRotate = s.autoRotate;
    this.resizeType = s.resizeType;
    this.scaleMode = s.scaleMode;
    this.colorSpace = s.colorSpace;
    this.rtAnchor = s.rtAnchor;
    this.rtPosition = s.rtPosition;
    this.rtUpscale = s.rtUpscale;
    this.rtBlurBg = s.rtBlurBg;
    this.rtBlurRadius = s.rtBlurRadius;
    this.rtCanvasColor = s.rtCanvasColor;
    this.presetValue = s.preset;
    if (this.singleEdit) {
      this.setBitmap(s.pm, s.pmW, s.pmH);
    }
  }

  // call before a change
  remember(): void {
    const list = this.undoStack.slice();
    list.push(this.snapshot());
    if (list.length > 50) {
      list.shift();
    }
    this.undoStack = list;
    this.redoStack = [];
    markChanged(true);
  }

  // the Resize and Convert screen itself (not limits / weight / delete EXIF / format conversion)
  // Format Conversion (FormatConversionContent): image counter, Keep EXIF, Image Format, Quality only
  formatMode(): boolean {
    return !this.showWidthHeight && !this.limitsMode && !this.weightMode && !this.deleteExifMode;
  }

  isMainMode(): boolean {
    return this.showWidthHeight && !this.limitsMode && !this.weightMode && !this.deleteExifMode;
  }

  // resetValues(): ImageInfo(width/height = original size, imageFormat = ImageFormat.Default (JPG)), preset
  // cleared; the rest back to the ImageInfo defaults
  resetValues(): void {
    const img = this.current();
    if (!img) {
      return;
    }
    this.remember();
    this.outW = img.width;
    this.outH = img.height;
    this.rotation = 0;
    this.flipH = false;
    this.format = FORMATS[0];
    this.quality = 100;
    this.resizeType = RT_EXPLICIT;
    this.rtAnchor = ANCHOR_DEFAULT;
    this.rtPosition = 0;
    this.rtUpscale = false;
    this.rtBlurBg = true;
    this.rtBlurRadius = 35;
    this.rtCanvasColor = 0;
    this.scaleMode = appSettings.getNum('IMAGE_SCALE_MODE', 0);
    this.colorSpace = appSettings.getNum('IMAGE_SCALE_COLOR_SPACE', 0);
    this.presetValue = -1;
    if (this.singleEdit) {
      // resetValues(newBitmapComes = true): the edits are dropped, the picked image comes back
      loadImage(img.uri).then((li: LoadedImage) => {
        this.setBitmap(li.pixelMap, li.width, li.height);
        this.outW = li.width;
        this.outH = li.height;
      }).catch(() => {
      });
    }
    toasts.showToast({ message: tr('values_reset') });
  }

  undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    const u = this.undoStack.slice();
    const s = u.pop()!;
    this.redoStack = this.redoStack.concat([this.snapshot()]);
    this.undoStack = u;
    this.restore(s);
  }

  redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    const r = this.redoStack.slice();
    const s = r.pop()!;
    this.undoStack = this.undoStack.concat([this.snapshot()]);
    this.redoStack = r;
    this.restore(s);
  }

  // Preset.Telegram: fit into 512 x 512 (Flexible), PNG, quality 100
  applyTelegram(): void {
    const img = this.current();
    if (!img) {
      return;
    }
    this.remember();
    this.presetValue = PRESET_TELEGRAM;
    const k = Math.min(512 / img.width, 512 / img.height);
    this.outW = Math.round(img.width * k);
    this.outH = Math.round(img.height * k);
    this.format = formatForExt('png');
    this.quality = 100;
  }

  applyPreset(p: number): void {
    const img = this.current();
    if (!img) {
      return;
    }
    this.remember();
    this.presetValue = p;
    this.outW = Math.round(img.width * p / 100);
    this.outH = Math.round(img.height * p / 100);
    if (this.format.canChangeQuality) {
      this.quality = p;
    }
  }

  // ---- presets: aspect ratio and image export profiles ----

  // applyPresetBy(Preset.AspectRatio): the original size (rotated when turned) cut to the ratio, or grown to it
  // when isFit; a ratio other than 1 resets the rotation first (updateProfile)
  applyAspect(ratio: number, fit: boolean, record: boolean = true): void {
    const img = this.current();
    if (!img) {
      return;
    }
    if (record) {
      this.remember();
    }
    if (ratio !== 1) {
      this.rotation = 0;
    }
    this.presetValue = PRESET_ASPECT;
    this.presetRatio = ratio;
    this.presetFit = fit;
    const turned = Math.abs(this.rotation) % 180 !== 0;
    const ow = turned ? img.height : img.width;
    const oh = turned ? img.width : img.height;
    const cond = fit ? ratio > ow / oh : ratio < ow / oh;
    if (cond) {
      this.outW = Math.round(oh * ratio);
      this.outH = oh;
    } else {
      this.outW = ow;
      this.outH = Math.round(ow / ratio);
    }
  }

  currentPreset(): ProfilePreset {
    const p = new ProfilePreset();
    if (this.presetValue === PRESET_TELEGRAM) {
      p.type = 'telegram';
    } else if (this.presetValue === PRESET_ASPECT) {
      p.type = 'aspect_ratio';
      p.ratio = this.presetRatio;
      p.isFit = this.presetFit;
    } else if (this.presetValue > 0) {
      p.type = 'percentage';
      p.value = this.presetValue;
    }
    return p;
  }

  currentProfileInfo(): ProfileInfo {
    const i = new ProfileInfo();
    i.width = this.outW;
    i.height = this.outH;
    i.quality = this.quality;
    i.format = formatTitleOf(this.format);
    i.resizeType = ['explicit', 'flexible', 'center_crop', 'fit'][this.resizeType] ?? 'explicit';
    i.resizeAnchor = this.rtAnchor;
    i.canvasColor = this.rtBlurBg ? null : this.rtCanvasColor;
    i.blurRadius = this.rtBlurRadius;
    i.position = this.rtPosition;
    i.upscaleToFitCanvas = this.rtUpscale;
    i.rotation = this.rotation;
    i.isFlipped = this.flipH;
    i.scaleMode = this.scaleMode;
    i.scaleColorSpace = this.colorSpace;
    return i;
  }

  // ImageExportProfile.matchesCurrentPreset
  profileMatches(p: ExportProfile): boolean {
    const preset = this.currentPreset();
    if (!p.preset.equals(preset)) {
      return false;
    }
    if (p.keepExif !== null && p.keepExif !== this.keepExif) {
      return false;
    }
    if (p.bgColor !== null && ((p.bgColor >>> 0) !== (backgroundForNoAlpha() >>> 0))) {
      return false;
    }
    return p.info.comparableKey(preset) === this.currentProfileInfo().comparableKey(preset);
  }

  // the chip's selected profile: the one applied last while it still matches, else the first match
  selectedProfileKey(): string {
    appSettings.str(K_EXPORT_PROFILES, '');
    if (this.preferredProfile.startsWith('b:')) {
      const b = BUILT_IN_PROFILES.find((x: BuiltInProfile) => `b:${x.id}` === this.preferredProfile);
      if (b !== undefined && this.profileMatches(b.profile)) {
        return this.preferredProfile;
      }
    } else if (this.preferredProfile.startsWith('c:')) {
      const c = customProfiles().find((x: ExportProfile) => `c:${x.name}` === this.preferredProfile);
      if (c !== undefined && this.profileMatches(c)) {
        return this.preferredProfile;
      }
    }
    const b = BUILT_IN_PROFILES.find((x: BuiltInProfile) => this.profileMatches(x.profile));
    if (b !== undefined) {
      return `b:${b.id}`;
    }
    const c = customProfiles().find((x: ExportProfile) => this.profileMatches(x));
    return c !== undefined ? `c:${c.name}` : '';
  }

  selectedPlatformIcon(): string {
    const key = this.selectedProfileKey();
    if (key.startsWith('b:')) {
      const b = BUILT_IN_PROFILES.find((x: BuiltInProfile) => `b:${x.id}` === key);
      if (b !== undefined) {
        return platformIcon(b.platform);
      }
    }
    return 'Outlined.Loyalty';
  }

  selectedPlatformIconSize(): number {
    const key = this.selectedProfileKey();
    const b = BUILT_IN_PROFILES.find((x: BuiltInProfile) => `b:${x.id}` === key);
    return b !== undefined ? platformIconSize(b.platform) : 24;
  }

  // applyProfile: the profile's background colour setting, its size (without a preset), the preset, then its
  // export settings (format, quality, resize type, scale mode, rotation, flip) and Keep EXIF
  applyProfile(p: ExportProfile, key: string): void {
    const img = this.current();
    if (!img) {
      return;
    }
    this.remember();
    this.preferredProfile = key;
    if (p.bgColor !== null) {
      appSettings.put(K_BG_COLOR_NA, p.bgColor);
    }
    const i = p.info;
    this.rotation = i.rotation;
    this.flipH = i.isFlipped;
    if (p.preset.isEmpty()) {
      this.presetValue = -1;
      this.outW = i.width;
      this.outH = i.height;
    } else if (p.preset.type === 'telegram') {
      this.presetValue = PRESET_TELEGRAM;
      this.outW = 512;
      this.outH = 512;
    } else if (p.preset.type === 'percentage') {
      this.presetValue = p.preset.value;
      const turned = Math.abs(this.rotation) % 180 !== 0;
      this.outW = Math.trunc((turned ? img.height : img.width) * p.preset.value / 100);
      this.outH = Math.trunc((turned ? img.width : img.height) * p.preset.value / 100);
    } else {
      this.applyAspect(p.preset.ratio, p.preset.isFit, false);
      this.rotation = i.rotation;
    }
    this.format = formatOfTitle(i.format);
    this.quality = i.quality;
    this.resizeType = Math.max(0, ['explicit', 'flexible', 'center_crop', 'fit'].indexOf(i.resizeType));
    this.rtAnchor = i.resizeAnchor;
    this.rtBlurBg = i.canvasColor === null;
    this.rtCanvasColor = i.canvasColor ?? 0;
    this.rtBlurRadius = i.blurRadius;
    this.rtPosition = i.position;
    this.rtUpscale = i.upscaleToFitCanvas;
    this.scaleMode = i.scaleMode;
    this.colorSpace = i.scaleColorSpace;
    if (p.keepExif !== null) {
      this.keepExif = p.keepExif;
    }
  }

  // saveProfile(name): ImageExportProfile.from(name, imageInfo, preset, keepExif, background colour)
  saveProfile(name: string): void {
    const p = new ExportProfile();
    p.name = name.trim();
    p.info = this.currentProfileInfo();
    p.preset = this.currentPreset();
    p.keepExif = this.keepExif;
    p.bgColor = backgroundForNoAlpha();
    upsertProfile(p);
    this.preferredProfile = `c:${p.name}`;
  }

  aspectItem(): AspectRatioItem {
    const list = aspectRatioList().filter((a: AspectRatioItem) => a.kind === AR_NUMERIC || a.kind === AR_SAVED);
    const m = list.find((a: AspectRatioItem) => Math.abs(a.value() - this.presetRatio) < 0.0001);
    return m ?? new AspectRatioItem(AR_CUSTOM, this.presetRatio, 1);
  }

  // EnhancedChip selectedColor: primary, or primaryContainer while the settings match an export profile
  chipSelectedColor(): string {
    return this.isMainMode() && this.selectedProfileKey().length > 0 ? this.colors.primaryContainer :
    this.colors.primary;
  }

  chipSelectedContent(): string {
    return this.isMainMode() && this.selectedProfileKey().length > 0 ? this.colors.onPrimaryContainer :
    this.colors.onPrimary;
  }

  @Builder
  CheckerBg() {
    TransparencyChecker()
  }

  // revealedContentEnd of the presets card: surfaceContainerLowest with the EditAlt button at the end
  @Builder
  PresetsRevealBg() {
    Row() {
      Stack() {
        AppIcon({ name: 'Rounded.EditAlt', color: this.colors.onSecondaryContainer })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.colors.surfaceContainerHighest)
      .margin({ right: 16 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(this.colors.surfaceContainerLowest))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLowest))
  }

  // a preset chip with an icon (getters: @Builder arguments are copies and would not refresh)
  @Builder
  PresetChipIcon(icon: () => string, selected: () => boolean, label: string, size: () => number, onTap: () => void,
    profileChip: boolean) {
    Stack() {
      AppIcon({
        name: icon(),
        color: selected() ? (profileChip ? this.colors.onPrimary : this.chipSelectedContent()) : this.colors.onSurface,
        iconSize: size()
      })
    }
    .width(48)
    .height(48)
    .borderRadius(sRadius(corner(12)))
    .backgroundColor(sBg(selected() ? (profileChip ? this.colors.primary : this.chipSelectedColor()) :
    this.colors.surfaceContainerHigh))
    .drawModifier(shaped(corner(12), selected() ? (profileChip ? this.colors.primary : this.chipSelectedColor()) :
    this.colors.surfaceContainerHigh))
    .accessibilityText(label)
    .onClick(() => onTap())
  }

  // ---- processing ----
  // Port of AndroidLimitsImageScaler.resizeWithLimits; returns undefined for "Skip"
  limitsSize(img: LoadedImage): number[] | undefined {
    const w = this.outW > 0 ? this.outW : Number.MAX_SAFE_INTEGER;
    const h = this.outH > 0 ? this.outH : Number.MAX_SAFE_INTEGER;
    // the rotation buttons turn the picture first
    const turned = this.rotation % 180 !== 0;
    const iw = turned ? img.height : img.width;
    const ih = turned ? img.width : img.height;
    const aspect = iw / ih;
    let lw = w;
    let lh = h;
    if (this.autoRotate && aspect < 1) {
      lw = h;
      lh = w;
    }
    const limitAspect = lw / lh;
    if (ih > lh || iw > lw) {
      if (aspect > limitAspect) {
        return [lw, Math.floor(lw / aspect)];
      } else if (aspect < limitAspect) {
        return [Math.floor(lh * aspect), lh];
      }
      return [lw, lh];
    }
    if (this.limitType === LIMIT_RECODE) {
      return [iw, ih];
    }
    if (this.limitType === LIMIT_ZOOM) {
      if (lh === Number.MAX_SAFE_INTEGER) {
        return [lw, Math.floor(lw / aspect)];
      }
      if (lw === Number.MAX_SAFE_INTEGER) {
        return [Math.floor(lh * aspect), lh];
      }
      const ratio = Math.min(lw / iw, lh / ih);
      return [Math.floor(iw * ratio), Math.floor(ih * ratio)];
    }
    return undefined;
  }

  // AndroidImageScaler.scaleImage by ResizeType: Explicit (stretch), Flexible (ResizeAnchor.Default: the
  // bigger of width/height on the image's longer side), CenterCrop (cover + center crop), Fit (contain, centred
  // on a transparent canvas)
  // DataSelector(spanCount = 2) = LazyHorizontalStaggeredGrid: each entry goes to the shorter lane
  positionLanes(): number[][] {
    const lanes: number[][] = [[], []];
    const lens: number[] = [0, 0];
    POSITION_KEYS.forEach((k: string, i: number) => {
      const lane = lens[1] < lens[0] ? 1 : 0;
      lanes[lane].push(i);
      lens[lane] += tr(k).length * 8 + 36;
    });
    return lanes;
  }

  async scaleTo(pm: image.PixelMap, w: number, h: number): Promise<image.PixelMap> {
    const out = await resampleTo(pm, Math.max(1, w), Math.max(1, h), this.scaleMode, this.colorSpace);
    if (out !== pm) {
      pm.release();
    }
    return out;
  }

  async resized(img: LoadedImage): Promise<image.PixelMap> {
    const w = Math.max(1, this.outW);
    const h = Math.max(1, this.outH);
    let base = await transform(img.pixelMap!, 0, 0, this.rotation, this.flipH);
    const info = base.getImageInfoSync();
    const iw = info.size.width;
    const ih = info.size.height;
    const aspect = iw / ih;
    if (this.resizeType === RT_EXPLICIT) {
      return this.scaleTo(base, w, h);
    }
    if (this.resizeType === RT_FLEXIBLE) {
      // flexibleResize(resizeAnchor)
      const byWidth = this.rtAnchor === ANCHOR_WIDTH || (this.rtAnchor === ANCHOR_MAX && w >= h) ||
        (this.rtAnchor === ANCHOR_MIN && w < h);
      const byHeight = this.rtAnchor === ANCHOR_HEIGHT || (this.rtAnchor === ANCHOR_MAX && w < h) ||
        (this.rtAnchor === ANCHOR_MIN && w >= h);
      if (byWidth) {
        return this.scaleTo(base, w, Math.trunc(w / aspect));
      }
      if (byHeight) {
        return this.scaleTo(base, Math.trunc(h * aspect), h);
      }
      const max = Math.max(w, h);
      const tw = ih >= iw ? Math.trunc(max * aspect) : max;
      const th = ih >= iw ? max : Math.trunc(max / aspect);
      return this.scaleTo(base, tw, th);
    }
    if (w === iw && h === ih) {
      return base;
    }
    let dw: number;
    let dh: number;
    if (this.resizeType === RT_CROP) {
      // performCenterCrop: the image keeps its size (or is enlarged to cover with upscaleToFitCanvas) and is
      // placed on the target canvas at `position`
      const f = this.rtUpscale ? Math.max(1, Math.max(w / iw, h / ih)) : 1;
      dw = Math.trunc(iw * f);
      dh = Math.trunc(ih * f);
    } else if (aspect > w / h) {
      // fitResize
      dw = w;
      dh = Math.trunc(w / aspect);
    } else {
      dw = Math.trunc(h * aspect);
      dh = h;
    }
    // blurred background: the image scaled to cover the canvas, stack blur of blurRadius / 1000 * max(w, h)
    let blurred: image.PixelMap | undefined;
    if (this.rtBlurBg) {
      const cover = Math.max(w / iw, h / ih);
      const copy = await base.clone();
      const bg = await this.scaleTo(copy, Math.max(1, Math.trunc(cover * iw)), Math.max(1, Math.trunc(cover * ih)));
      blurred = await effectKit.createEffect(bg).blur(this.rtBlurRadius / 1000 * Math.max(w, h)).getEffectPixelMap();
      if (blurred !== bg) {
        bg.release();
      }
    }
    const drawImage = (dw === iw && dh === ih) ? base : await this.scaleTo(base, Math.max(1, dw), Math.max(1, dh));
    const dst = await image.createPixelMap(new ArrayBuffer(w * h * 4),
      { size: { width: w, height: h }, pixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: image.AlphaType.PREMUL });
    const canvas = new drawing.Canvas(dst);
    if (blurred) {
      const bi = blurred.getImageInfoSync().size;
      canvas.drawImage(blurred, Math.floor((w - bi.width) / 2), Math.floor((h - bi.height) / 2));
      blurred.release();
    } else {
      const c = this.rtCanvasColor;
      canvas.drawColor({ alpha: (c >>> 24) & 255, red: (c >>> 16) & 255, green: (c >>> 8) & 255, blue: c & 255 });
    }
    const di = drawImage.getImageInfoSync().size;
    canvas.drawImage(drawImage, Math.floor((w - di.width) * POSITION_X[this.rtPosition]),
      Math.floor((h - di.height) * POSITION_Y[this.rtPosition]));
    drawImage.release();
    return dst;
  }

  async process(img: LoadedImage): Promise<ArrayBuffer | undefined> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    let data: ArrayBuffer | undefined;
    if (this.deleteExifMode) {
      if (this.exifTags.length > 0) {
        // clear only the chosen tags in a copy of the original bytes (no recompression)
        return writeExifCopy(ctx, img.uri, img.name, [], this.exifTags, METADATA_TAGS);
      }
      // all metadata: the original bytes without the EXIF/XMP blocks; other formats are re-encoded
      // from pixels, which writes no metadata at all
      const stripped = stripAllMetadata(img.uri);
      if (stripped) {
        return stripped;
      }
      const fmt = formatForExt(img.ext);
      return encode(img.pixelMap!, fmt.mime, 100);
    }
    if (this.limitsMode) {
      const size = this.limitsSize(img);
      if (!size) {
        return undefined;
      }
      const pm = await this.scaleTo(await transform(img.pixelMap!, 0, 0, this.rotation, this.flipH), size[0], size[1]);
      data = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100);
      pm.release();
    } else if (this.weightMode) {
      const base = await transform(img.pixelMap!, 0, 0, this.rotation, this.flipH);
      const r = await scaleByMaxBytes(base, this.format, this.maxKb * 1024, true);
      base.release();
      data = r ?? new ArrayBuffer(0);
    } else {
      const pm = await this.resized(img);
      data = await encodeFormat(pm, this.format, this.format.canChangeQuality ? this.quality : 100);
      pm.release();
    }
    if (this.isMainMode() && this.images.length === 1 && data) {
      // one image: metadata = the (edited) exif, unless ALWAYS_CLEAR_EXIF
      if (!appSettings.getBool('ALWAYS_CLEAR_EXIF', false) && this.exifEdit.length > 0) {
        data = await withExif(ctx, data, this.exifEdit);
      }
    } else if (this.keepExif && data) {
      let tags: ExifTag[] = [];
      try {
        tags = await readExif(img.uri);
      } catch (e) {
      }
      data = await withExif(ctx, data, tags);
    }
    return data;
  }

  // FilenameCreator.constructImageFilename(ImageSaveTarget(imageInfo, originalUri, sequenceNumber = done + 1, data))
  outName(img: LoadedImage, index: number = 0, data?: ArrayBuffer): string {
    const ext = this.deleteExifMode ? formatForExt(img.ext).ext : this.format.ext;
    let w = img.width;
    let h = img.height;
    if (this.limitsMode) {
      const s = this.limitsSize(img);
      if (s) {
        w = s[0];
        h = s[1];
      }
    } else if (!this.weightMode && !this.deleteExifMode && this.outW > 0 && this.outH > 0) {
      w = this.outW;
      h = this.outH;
    }
    const t = SaveTarget.of(img.uri, w, h, ext, index + 1);
    // Preset.Percentage.asString() = "<value>%"
    t.presetInfo = this.presetValue > 0 ? `${this.presetValue}%` :
      (this.presetValue === PRESET_TELEGRAM ? 'telegram' : '');
    if (!this.deleteExifMode) {
      t.scaleModeTitleKey = scaleModeTitleKey(this.scaleMode);
      // ImageInfo of the save target (imageToolboxMetadata line)
      const itb = new ItbInfo();
      itb.formatTitle = formatTitleOf(this.format);
      itb.quality = qualityStringOf(this.format, this.quality);
      itb.scaleMode = this.scaleMode;
      itb.colorSpace = this.colorSpace;
      if (this.isMainMode()) {
        itb.resizeType = resizeTypeString(this.resizeType, this.rtAnchor, this.rtPosition, this.rtBlurBg,
          this.rtBlurRadius, this.rtCanvasColor, this.rtUpscale, img.width, img.height);
        itb.rotation = this.rotation;
        itb.flipped = this.flipH;
      }
      t.itb = itb;
    }
    if (data) {
      t.data = new Uint8Array(data);
    }
    return constructImageFilename(t);
  }

  // images that produce output (Limits "Skip" leaves some out)
  outputImages(): LoadedImage[] {
    if (!this.limitsMode) {
      return this.images;
    }
    return this.images.filter((img: LoadedImage) => this.limitsSize(img) !== undefined);
  }

  async save(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const list = this.outputImages();
    if (list.length === 0) {
      return;
    }
    this.progress = new SaveProgress();
    this.progress.onProgress = (done: number, total: number) => {
      this.busy = true;
      this.saveDone = done;
      this.saveTotal = total;
    };
    try {
      // checksum filenames need the encoded bytes before the save dialog asks for the names
      let pre: ArrayBuffer[] | undefined = undefined;
      if (appSettings.getStr('FILENAME_BEHAVIOR', '').startsWith('Checksum')) {
        const all: ArrayBuffer[] = [];
        for (const img of list) {
          all.push((await this.process(img)) ?? new ArrayBuffer(0));
        }
        pre = all;
      }
      const ready = pre;
      const n = await saveManyWithProgress(ctx,
        list.map((img: LoadedImage, i: number) => this.outName(img, i, ready ? ready[i] : undefined)),
        async (i: number) => ready ? ready[i] : ((await this.process(list[i])) ?? new ArrayBuffer(0)),
        this.progress, list.map((img: LoadedImage) => img.uri),
        // ResizeAndConvertComponent: ImageSaveTarget(canSkipIfLarger = true)
        list.map((img: LoadedImage) => img.size));
      if (n > 0) {
        markChanged(false);
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
    this.busy = false;
  }

  // processed images written to cache (share all / edit)
  async cacheAll(): Promise<string[]> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const res: string[] = [];
    const list = this.outputImages();
    for (let i = 0; i < list.length; i++) {
      const img = list[i];
      const data = await this.process(img);
      if (data) {
        res.push(writeCache(ctx, this.outName(img, i, data), data));
      }
    }
    return res;
  }

  async share(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    try {
      this.busy = true;
      this.saveTotal = 0;
      const uris = await this.cacheAll();
      this.busy = false;
      await shareUris(ctx, uris, this.format.mime);
    } catch (e) {
      this.busy = false;
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    }
  }

  async copy(): Promise<void> {
    const img = this.current();
    if (!img) {
      return;
    }
    const data = await this.process(img);
    if (!data) {
      return;
    }
    const src = image.createImageSource(data);
    const pm = await src.createPixelMap();
    await copyImageToClipboard(pm);
    await src.release();
    toasts.showToast({ message: tr('copied') });
  }

  async edit(): Promise<string[]> {
    this.busy = true;
    this.saveTotal = 0;
    try {
      return await this.cacheAll();
    } finally {
      this.busy = false;
    }
  }

  removeAt(i: number): void {
    const list = this.uris.filter((_u: string, k: number) => k !== i);
    this.onUrisChanged(list);
  }

  @Builder
  RoundBtn(icon: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSecondaryContainer })
    }
    .width(48)
    .height(48)
    .backgroundColor(sBg(this.colors.secondaryContainer))
    .drawModifier(shaped(CIRCLE, this.colors.secondaryContainer))
    .onClick(action)
  }

  @Builder
  TopIcon(icon: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.4)
    .backgroundColor(Color.Transparent)
    .onClick(action)
  }

  presetName(p: number): string {
    if (p === PRESET_ALL) {
      return tr('exif_preset_all_metadata');
    }
    if (p === PRESET_PRIVACY) {
      return tr('exif_preset_privacy');
    }
    if (p === PRESET_LOCATION) {
      return tr('exif_preset_location_only');
    }
    if (p === PRESET_KEEP_DATE_COPYRIGHT) {
      return tr('exif_preset_keep_date_copyright');
    }
    return tr('custom');
  }

  tagsSubtitle(): string {
    if (this.exifPreset === PRESET_ALL && this.exifTags.length === 0) {
      return tr('all');
    }
    if (this.exifPreset !== PRESET_CUSTOM) {
      return tr('exif_tags_selected', this.presetName(this.exifPreset), this.exifTags.length);
    }
    return this.exifTags.map((k: string) => tagLabel(k)).join(', ');
  }

  toggleTag(k: string): void {
    // AddExifSheet: picking a tag switches the preset to Custom
    this.exifPreset = PRESET_CUSTOM;
    const i = this.exifTags.indexOf(k);
    this.exifTags = i >= 0 ? this.exifTags.filter((t: string) => t !== k) : this.exifTags.concat([k]);
    markChanged(true);
  }

  @Builder
  TagSheet() {
    Column({ space: 8 }) {
      Row() {
        AppIcon({ name: 'Rounded.Exif', color: this.colors.onSurface })
        Text(tr('tags_to_remove')).fontSize(18).fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface).margin({ left: 12 })
        Blank()
        Button(tr('close'))
          .shadow(buttonShadow(0.5))
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .height(40)
          .onClick(() => {
            this.showTagSheet = false;
          })
      }
      .width('100%')
      .height(56)

      TextInput({ text: this.tagSearch, placeholder: tr('search_here') })
        .fontColor(this.colors.onSurface)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .onChange((v: string) => {
          this.tagSearch = v;
        })

      List({ space: 4 }) {
        ForEach(METADATA_TAGS.filter((k: string) => this.tagSearch.trim().length === 0 ||
          tagLabel(k).toLowerCase().indexOf(this.tagSearch.trim().toLowerCase()) >= 0), (k: string) => {
          ListItem() {
            Row() {
              Text(tagLabel(k)).fontSize(15).fontColor(this.colors.onSurface).layoutWeight(1)
              Checkbox()
                .select(this.exifTags.indexOf(k) >= 0)
                .selectedColor(this.colors.primary)
                .hitTestBehavior(HitTestMode.None)
            }
            .width('100%')
            .padding({ left: 16, right: 12, top: 10, bottom: 10 })
            .borderRadius(12)
            .backgroundColor(this.exifTags.indexOf(k) >= 0 ? this.colors.secondaryContainer :
            this.colors.surfaceContainer)
            .onClick(() => this.toggleTag(k))
          }
        }, (k: string) => k)
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 8 })
  }

  @Builder
  ZoomCover() {
    ZoomView({
      // ZoomButton shows the preview (the result) like the source
      pixelMap: this.previewPm ?? this.current()?.pixelMap, onClose: () => {
        this.showZoom = false;
      }
    })
  }

  // QualitySelector: EnhancedSliderItem (Quality / QualityHigh-Medium-Low icon, " %", 1..100) in a container
  @Builder
  QualityCard() {
    if (this.format.canChangeQuality && !this.weightMode && !this.deleteExifMode) {
      Column() {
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
          behaveAsContainer: false,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            if (!this.qualityDragging) {
              this.qualityDragging = true;
              this.remember();
            }
            this.quality = Math.round(v);
          },
          onFinished: () => {
            this.qualityDragging = false;
          }
        })
      }
      .width('100%')
      .padding({ bottom: 6 })
      .borderRadius(sRadius(corner(24)))
      .backgroundColor(sBg(this.colors.surfaceContainerLow))
      .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
    }
  }

  // ImageFormatSelector: title, chips in an inner container
  @Builder
  FormatCard() {
    if (!this.deleteExifMode) {
      FormatSelector({
        formats: FORMATS,
        selected: this.format,
        onSelect: (f: ImageFormatInfo) => {
          this.remember();
          this.format = f;
        }
      })
    }
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, isOn: () => boolean, toggle: () => void) {
    Row() {
      AppIcon({ name: icon, color: this.colors.onSurface })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.6)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: isOn(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
    .onClick(toggle)
  }

  @Builder
  LimitTypeChip(type: number, title: string) {
    Text(title)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.limitType === type ? this.colors.onSecondary : this.colors.onSurface)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(44)
      .borderRadius(this.limitType === type ? 22 : 12)
      .backgroundColor(this.limitType === type ? this.colors.secondary : this.colors.surfaceContainerHigh)
      .onClick(() => {
        this.remember();
        this.limitType = type;
      })
  }

  // ScaleModesInfo through a member @Builder: a global @Builder called straight from a @BuilderParam lambda
  // runs without its component (this === undefined) and throws, which opened the crash screen
  @Builder
  ScaleInfoContent() {
    ScaleModesInfo(this.colors)
  }

  // the aspect ratio of the picture the preview shows (the original's until the decoded preview is ready)
  picAspect(): number {
    const img = this.current();
    if (this.previewPm !== undefined && !this.showOriginal && this.previewAr > 0) {
      return this.previewAr;
    }
    return img && img.width > 0 && img.height > 0 ? img.width / img.height : 1;
  }

  // ImageContainer inside imageStickyHeader: the picture (or the BadImageWidget) centred in the header
  @Builder
  PreviewBlock() {
    Stack() {
      if (this.current()?.pixelMap && !previewsEnabled() && !this.showOriginal) {
        // ImageContainer with generatePreviews off: no preview bitmap, only the BadImageWidget
        BadImageWidget()
      } else if (this.current()?.pixelMap) {
        // SimplePicture: the picture (shapes.medium) inside container() with 4 dp padding
        Stack() {
        // ImageContainer shows previewBitmap (the processed output) once it is ready, the original otherwise
        Image(this.previewPm !== undefined && !this.showOriginal ? this.previewPm : this.current()!.pixelMap!)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          // Picture(...).transparencyChecker(): erased / transparent parts show the checker
          .background(this.CheckerBg())
          .borderRadius(sRadius(corner(12)))
          .clip(true)
          .clipShape(shapeClip(corner(12), this.picW, this.picH))
          .onSizeChange((o: SizeOptions, n: SizeOptions) => {
            this.picW = n.width as number;
            this.picH = n.height as number;
          })
          // output = rotate then mirror; ArkUI mirrors first, and mirror . R(a) = R(-a) . mirror
          .rotate({ angle: this.showOriginal || this.previewPm !== undefined ? 0 :
            (this.flipH ? -this.rotation : this.rotation) })
          .scale({ x: this.flipH && !this.showOriginal && this.previewPm === undefined ? -1 : 1 })
          .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
            // detectSwipes: left -> next image, right -> previous
            if (e.offsetX < -40 && this.index < this.images.length - 1) {
              this.select(this.index + 1);
            } else if (e.offsetX > 40 && this.index > 0) {
              this.select(this.index - 1);
            }
          }))
        }
        .padding(4)
        .borderRadius(sRadius(corner(16)))
        .border(sBorder(containerBorder(this.colors)))
        .backgroundColor(sBg(this.colors.surfaceContainerLow))
        .aspectRatio(this.picAspect())
        .drawModifier(shaped(corner(16), this.colors.surfaceContainerLow, containerBorder(this.colors)))
        // SimplePicture(loading = true): the picture fades while the preview is recomputed
        .opacity(this.previewLoading ? 0.5 : 1)
        .animation({ duration: motion(200) })
      }
      if (this.previewLoading) {
        // ImageContainer: EnhancedLoadingIndicator over the picture while isImageLoading
        EnhancedLoadingIndicator()
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ResizeTypeInfo() {
    Scroll() {
      Column({ space: 4 }) {
        ForEach([['explicit', 'explicit_description'], ['flexible', 'flexible_description'],
          ['crop', 'crop_description'], ['fit', 'fit_description']], (p: string[], i: number) => {
          Column() {
            Text(tr(p[0])).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(tr(p[1])).fontSize(12).fontColor(this.colors.onSurface).opacity(0.6).margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(16)
          .borderRadius(i === 0 ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
            (i === 3 ? { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 } : 4))
          .backgroundColor(this.colors.surfaceContainerLow)
        }, (p: string[]) => p[0])
      }
    }
    .constraintSize({ maxHeight: 420 })
    .scrollBar(BarState.Off)
  }

  // ImageExtraTransformBar: circle container with mixedContainer (60 %) buttons
  @Builder
  ExtraBtn(icon: string, label: string, option: number) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4) })
    }
    .width(40)
    .height(40)
    .margin(4)
    .backgroundColor(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.6))
    .accessibilityText(label)
    .onClick(() => {
      this.openEdit(option);
    })
  }

  @Builder
  ExtraTransformBar() {
    Row() {
      this.ExtraBtn('Rounded.CropSmall', tr('crop'), EDIT_CROP)
      this.ExtraBtn('Outlined.Curve', tr('tone_curves'), EDIT_CURVES)
      this.ExtraBtn('Rounded.AutoFixHigh', tr('filter'), EDIT_FILTER)
      this.ExtraBtn('Rounded.Draw', tr('draw'), EDIT_DRAW)
      this.ExtraBtn('Rounded.Eraser', tr('erase_background'), EDIT_ERASE)
    }
    .padding(4)
    .borderRadius(32)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  // FullscreenEditOption: the option's tool over the whole screen
  @Builder
  EditOverlay() {
    Stack() {
      if (this.editOption === EDIT_DRAW) {
        DrawTool({
          uris: [this.editUri],
          embedded: true,
          onEmbeddedDone: (pm: image.PixelMap) => this.applyEdit(pm),
          onEmbeddedClose: () => {
            this.editOption = EDIT_NONE;
          }
        })
      } else if (this.editOption === EDIT_CROP) {
        CropTool({
          uris: [this.editUri],
          embedded: true,
          onEmbeddedDone: (pm: image.PixelMap) => this.applyEdit(pm),
          onEmbeddedClose: () => {
            this.editOption = EDIT_NONE;
          }
        })
      } else if (this.editOption === EDIT_CURVES) {
        CurvesTool({
          uris: [this.editUri],
          embedded: true,
          onEmbeddedDone: (pm: image.PixelMap) => this.applyEdit(pm),
          onEmbeddedClose: () => {
            this.editOption = EDIT_NONE;
          }
        })
      } else if (this.editOption === EDIT_FILTER) {
        FilterTool({
          initialUris: [this.editUri],
          embedded: true,
          onEmbeddedDone: (pm: image.PixelMap) => this.applyEdit(pm),
          onEmbeddedClose: () => {
            this.editOption = EDIT_NONE;
          }
        })
      } else if (this.editOption === EDIT_ERASE) {
        EraseBgTool({
          uris: [this.editUri],
          embedded: true,
          onEmbeddedDone: (pm: image.PixelMap) => this.applyEdit(pm),
          onEmbeddedClose: () => {
            this.editOption = EDIT_NONE;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
    .transition(TransitionEffect.OPACITY.animation({ duration: motion(400) }))
  }

  build() {
    Stack() {
      Column() {
        // top bar
        Column() {
          Row() {
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
            }
            .width(48)
            .height(48)
            .backgroundColor(Color.Transparent)
            .onClick(() => AppNav.back())

            Blank()
            // CompareButton: visible with a preview of the result
            // (no preview bitmap with generatePreviews off: both buttons hide)
            if ((this.isMainMode() || this.formatMode()) && this.previewPm !== undefined && previewsEnabled()) {
              this.TopIcon('Outlined.Compare', () => true, () => {
                this.showCompare = true;
              })
            }
            if (previewsEnabled()) {
              this.TopIcon('Outlined.ZoomIn', () => this.current()?.pixelMap !== undefined, () => {
                this.showZoom = true;
              })
            }
          }
          .width('100%')
          .height(64)
          .padding({ left: 4, right: 4 })
          .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })

          // TopAppBarTitle: "original -> compressed" (green when smaller, error tint when larger)
          // isSizesEqual: same bytes or the same readable size
          if (this.outSize < 0 || this.outSize === (this.current()?.size ?? 0) || this.deleteExifMode ||
            humanSize(this.outSize) === humanSize(this.current()?.size ?? 0)) {
            Text(tr('size', humanSize(this.current()?.size ?? 0)))
              .fontSize(28)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .padding({ left: 16, right: 16 })
              .margin({ top: 20 })
              .alignSelf(ItemAlign.Start)
          } else {
            Text() {
              Span(`${humanSize(this.current()?.size ?? 0)} -> `).fontColor(this.colors.onBackground)
              Span(humanSize(this.outSize)).fontColor(this.outSize > (this.current()?.size ?? 0) ?
              mixColors(this.colors.error, this.colors.errorContainer, 0.5) :
              mixColors(this.colors.primary, '#FFBADB94', 0.2))
            }
            .fontSize(28)
            .fontWeight(FontWeight.Medium)
            .padding({ left: 16, right: 16 })
            .margin({ top: 20 })
            .alignSelf(ItemAlign.Start)
          }
        }
        .width('100%')
        .height(152 + this.statusBarHeight)
        .padding({ top: this.statusBarHeight })
        .backgroundColor(this.colors.surfaceContainer)

        // AdaptiveLayoutScreen (portrait): the imageStickyHeader pinned under the top bar while it is locked,
        // scrolling with the controls once unlocked
        Column() {
        if (this.current()?.pixelMap && this.headerState.isBlocked) {
          ImageStickyHeader({ state: this.headerState, expanded: false, fullHeight: this.previewAreaH }) {
            this.PreviewBlock()
          }
        }
        Scroll() {
          Column() {
          if (this.current()?.pixelMap && !this.headerState.isBlocked) {
            ImageStickyHeader({ state: this.headerState, expanded: false, fullHeight: this.previewAreaH }) {
              this.PreviewBlock()
            }
          }
          Column({ space: 12 }) {
            if (this.images.length > 1) {
              ImageCounter({
                uris: this.uris,
                selected: this.index,
                onSelect: (i: number) => this.select(i),
                onRemove: (i: number) => this.removeAt(i)
              })
            }

            if (this.deleteExifMode) {
              Column({ space: 8 }) {
                Row() {
                  AppIcon({ name: 'Rounded.WandStars', color: this.colors.onSurface })
                  Text(tr('exif_removal_preset')).fontSize(16).fontWeight(FontWeight.Medium)
                    .fontColor(this.colors.onSurface).margin({ left: 12 })
                }
                .width('100%')

                ForEach([PRESET_ALL, PRESET_PRIVACY, PRESET_LOCATION, PRESET_KEEP_DATE_COPYRIGHT], (p: number) => {
                  Text(this.presetName(p))
                    .width('100%')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .textAlign(TextAlign.Center)
                    .padding(12)
                    .borderRadius(this.exifPreset === p ? 22 : 12)
                    .fontColor(this.exifPreset === p ? this.colors.onSecondary : this.colors.onSurface)
                    .backgroundColor(this.exifPreset === p ? this.colors.secondary : this.colors.surfaceContainerHigh)
                    .onClick(() => {
                      this.exifPreset = p;
                      this.exifTags = presetTags(p);
                      markChanged(true);
                    })
                }, (p: number) => `${p}`)
              }
              .width('100%')
              .padding(16)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))

              Row() {
                AppIcon({ name: 'Rounded.Exif', color: this.colors.onSurface })
                Column() {
                  Text(tr('tags_to_remove')).fontSize(16).fontWeight(FontWeight.Medium)
                    .fontColor(this.colors.onSurface)
                  Text(this.tagsSubtitle()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.6).maxLines(3)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .margin({ left: 16, right: 8 })

                AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
              }
              .width('100%')
              .padding(16)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
              .onClick(() => {
                this.showTagSheet = true;
              })
              .bindSheet($$this.showTagSheet, this.TagSheet(), {
                height: SheetSize.LARGE,
                dragBar: true,
                showClose: false,
                backgroundColor: this.colors.surfaceContainerLow
              })
            }

            if (!this.deleteExifMode && !this.limitsMode && !this.formatMode()) {
              // rotate / flip row
              Row({ space: 8 }) {
                if (this.isMainMode() && this.images.length === 1) {
                  // ImageTransformBar onEditExif: tonal "Edit EXIF" button
                  Row() {
                    AppIcon({ name: 'Rounded.Exif', color: this.colors.onTertiaryContainer })
                    Text(tr('edit_exif'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.colors.onTertiaryContainer)
                      .margin({ left: 8 })
                  }
                  .height(48)
                  .padding({ left: 16, right: 16 })
                  .borderRadius(sRadius(CIRCLE))
                  // EnhancedButton(containerColor = tertiaryContainer)
                  .backgroundColor(sBg(this.colors.tertiaryContainer))
                  .drawModifier(shaped(CIRCLE, this.colors.tertiaryContainer))
                  .onClick(() => {
                    this.showExifSheet = true;
                  })
                  Blank()
                }
                this.RoundBtn('Rounded.RotateLeft', () => {
                  this.remember();
                  this.rotation = (this.rotation + 270) % 360;
                  const w = this.outW;
                  this.outW = this.outH;
                  this.outH = w;
                })
                this.RoundBtn('Outlined.Flip', () => {
                  this.remember();
                  this.flipH = !this.flipH;
                })
                this.RoundBtn('Rounded.RotateRight', () => {
                  this.remember();
                  this.rotation = (this.rotation + 90) % 360;
                  const w = this.outW;
                  this.outW = this.outH;
                  this.outH = w;
                })
              }
              // ImageTransformBar: wraps its buttons; only the Edit EXIF button makes it fill the width
              .width(this.isMainMode() && this.images.length === 1 ? '100%' : undefined)
              .padding(8)
              .borderRadius(sRadius(corner(28)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(28), this.colors.surfaceContainerLow))

              if (this.singleEdit && appSettings.bool('GENERATE_PREVIEWS', true)) {
                this.ExtraTransformBar()
              }

              // PresetSelector (includeTelegramOption), swipe / long press / double tap reveals the edit button
              Stack({ alignContent: Alignment.End }) {
              Column({ space: 8 }) {
                Row() {
                  Text(tr('presets'))
                    .fontSize(18)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.colors.onSurface)
                  Stack() {
                    AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface, iconSize: 18 })
                  }
                  .width(28)
                  .height(28)
                  .borderRadius(sRadius(CIRCLE))
                  .backgroundColor(sBg(this.colors.surfaceContainerHigh))
                  .drawModifier(shaped(CIRCLE, this.colors.surfaceContainerHigh))
                  .margin({ left: 8 })
                  .onClick(() => {
                    this.showPresetInfo = true;
                  })
                }

                // includeAspectRatioOption: the ratio cards and "Fit to bounds" while the aspect preset is on
                if (this.isMainMode() && this.presetValue === PRESET_ASPECT) {
                  Column({ space: 4 }) {
                    AspectRatioSelector({
                      selected: this.aspectItem(),
                      excludedKinds: [AR_FREE, AR_ORIGINAL],
                      showTitle: false,
                      topShape: true,
                      containerColor: this.colors.surface,
                      unselectedCardColor: this.colors.surfaceContainerHigh,
                      onChange: (item: AspectRatioItem) => {
                        if (item.w > 0 && item.h > 0) {
                          this.applyAspect(item.w / item.h, this.presetFit);
                        }
                      }
                    })
                    Row() {
                      IconBox({ name: 'Outlined.FitScreen' })
                      Column({ space: 2 }) {
                        Text(tr('fit_to_bounds'))
                          .fontSize(16)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.colors.onSurface)
                        Text(tr('fit_to_bounds_sub'))
                          .fontSize(12)
                          .fontColor(hexAlpha(this.colors.onSurface, 0.5))
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      .margin({ left: 16, right: 8 })
                      AppSwitch({
                        checked: this.presetFit,
                        onChange: (v: boolean) => this.applyAspect(this.presetRatio, v)
                      })
                    }
                    .width('100%')
                    .padding(16)
                    .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 24, bottomRight: 24 })
                    .backgroundColor(this.colors.surface)
                    .onClick(() => this.applyAspect(this.presetRatio, !this.presetFit))
                  }
                  .padding({ left: 8, right: 8 })
                }

                Scroll() {
                  Row({ space: 8 }) {
                    if (appSettings.getStr('FILENAME_BEHAVIOR', '') !== 'Overwrite') {
                      this.PresetChipIcon(() => 'Rounded.Telegram', () => this.presetValue === PRESET_TELEGRAM,
                        tr('telegram'), () => 24, () => this.applyTelegram(), false)
                    }
                    if (this.isMainMode()) {
                      this.PresetChipIcon(() => 'Outlined.AspectRatio', () => this.presetValue === PRESET_ASPECT,
                        tr('aspect_ratio'), () => 24, () => this.applyAspect(1, false), false)
                      // ImageExportProfileSelector chip: the platform icon of the matched built-in profile
                      this.PresetChipIcon(() => this.selectedPlatformIcon(), () => this.selectedProfileKey().length > 0,
                        tr('export_profiles'), () => this.selectedPlatformIconSize(), () => {
                          this.showProfiles = true;
                        }, true)
                    }
                    ForEach(presetValues(), (p: number) => {
                      Text(`${p}`)
                        .fontSize(16)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.presetValue === p ? this.chipSelectedContent() : this.colors.onSurface)
                        .width(48)
                        .height(48)
                        .textAlign(TextAlign.Center)
                        .borderRadius(sRadius(corner(12)))
                        .backgroundColor(sBg(this.presetValue === p ? this.chipSelectedColor() :
                        this.colors.surfaceContainerHigh))
                        .drawModifier(shaped(corner(12), this.presetValue === p ? this.chipSelectedColor() :
                        this.colors.surfaceContainerHigh))
                        .onClick(() => this.applyPreset(p))
                    }, (p: number) => `${p}-${this.presetValue}-${this.selectedProfileKey()}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)

                if (appSettings.getBool('CAN_ENTER_PRESETS_BY_TEXT_FIELD', false)) {
                  TextInput({
                    text: this.presetValue > 0 ? `${this.presetValue}` : '',
                    placeholder: tr('enter_percentage')
                  })
                    .type(InputType.Number)
                    .onChange((v: string) => {
                      const n = parseInt(v.replace(/\D/g, ''), 10);
                      if (!Number.isNaN(n)) {
                        this.applyPreset(Math.max(0, Math.min(500, n)));
                      }
                    })
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
              .translate({ x: this.presetsRevealed ? -88 : 0 })
              .animation({ duration: motion(250), curve: Curve.FastOutSlowIn })
              .gesture(GestureGroup(GestureMode.Exclusive,
                PanGesture({ direction: PanDirection.Horizontal, distance: 12 })
                  .onActionEnd((e: GestureEvent) => {
                    if (e.offsetX < -40) {
                      this.presetsRevealed = true;
                    } else if (e.offsetX > 40) {
                      this.presetsRevealed = false;
                    }
                  }),
                LongPressGesture().onAction(() => {
                  this.presetsRevealed = true;
                }),
                TapGesture({ count: 2 }).onAction(() => {
                  this.presetsRevealed = true;
                }),
                TapGesture({ count: 1 }).onAction(() => {
                  this.presetsRevealed = false;
                })))
              }
              .width('100%')
              .background(this.PresetsRevealBg())
              .onClick(() => {
                if (this.presetsRevealed) {
                  this.presetsRevealed = false;
                  this.showEditPresets = true;
                }
              })
            }

            if (this.weightMode) {
              Row() {
                NumField({
                  label: tr('max_bytes'), value: this.maxKb,
                  onValue: (v: number) => {
                    this.remember();
                    this.maxKb = v;
                  }
                }).layoutWeight(1)
              }
              .width('100%')
              .padding(12)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
            }

            // SaveExifWidget (above the size fields) only while several images are picked; one image keeps and
            // edits its EXIF through Edit EXIF
            if (this.isMainMode() && this.images.length > 1) {
              this.SwitchRow('Rounded.Exif', tr('keep_exif'), tr('keep_exif_sub'), () => this.keepExif,
                () => {
                  this.remember();
                  this.keepExif = !this.keepExif;
                })
            }

            if (this.showWidthHeight && !this.weightMode && !this.deleteExifMode) {
              Row({ space: 8 }) {
                NumField({
                  label: tr('width', `${this.current()?.width ?? 0}`), value: this.outW, calculator: true,
                  onValue: (v: number) => {
                    const img = this.current();
                    this.remember();
                    this.outW = v;
                    if (this.keepAspect && img && img.width > 0 && !this.limitsMode) {
                      this.outH = Math.round(v * img.height / img.width);
                    }
                  }
                }).layoutWeight(1)
                NumField({
                  label: tr('height', `${this.current()?.height ?? 0}`), value: this.outH, calculator: true,
                  onValue: (v: number) => {
                    const img = this.current();
                    this.remember();
                    this.outH = v;
                    if (this.keepAspect && img && img.height > 0 && !this.limitsMode) {
                      this.outW = Math.round(v * img.width / img.height);
                    }
                  }
                }).layoutWeight(1)
              }
              .width('100%')
              .padding(12)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
            }

            if (!this.deleteExifMode && !this.isMainMode()) {
              this.SwitchRow('Rounded.Exif', tr('keep_exif'), tr('keep_exif_sub'), () => this.keepExif,
                () => {
                  this.remember();
                  this.keepExif = !this.keepExif;
                })
            }

            // FormatConversionContent: Image Format above Quality; the resize screens keep quality first
            if (this.formatMode()) {
              this.FormatCard()
              this.QualityCard()
            } else {
              this.QualityCard()
              this.FormatCard()
            }

            if (this.showWidthHeight && !this.limitsMode) {
              // ResizeTypeSelector
              Column({ space: 8 }) {
                Row() {
                  Text(tr('resize_type')).fontSize(18).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
                  Stack() {
                    AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface, iconSize: 18 })
                  }
                  .width(28)
                  .height(28)
                  .borderRadius(sRadius(CIRCLE))
                  .backgroundColor(sBg(this.colors.surfaceContainerHigh))
                  .drawModifier(shaped(CIRCLE, this.colors.surfaceContainerHigh))
                  .margin({ left: 8 })
                  .onClick(() => {
                    this.showResizeTypeInfo = true;
                  })
                }

                Row({ space: 2 }) {
                  ForEach([RT_EXPLICIT, RT_FLEXIBLE, RT_CROP, RT_FIT], (t: number) => {
                    Text(tr(t === RT_EXPLICIT ? 'explicit' : t === RT_FLEXIBLE ? 'flexible' : t === RT_CROP ? 'crop' :
                      'fit'))
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .maxLines(1)
                      .textAlign(TextAlign.Center)
                      .layoutWeight(1)
                      .height(44)
                      .borderRadius(22)
                      .fontColor(this.resizeType === t ? this.colors.onSecondary : this.colors.onSurface)
                      .backgroundColor(this.resizeType === t ? this.colors.secondary :
                      this.colors.surfaceContainerLowest)
                      .onClick(() => {
                        if (this.resizeType !== t) {
                          this.remember();
                          this.resizeType = t;
                        }
                      })
                  }, (t: number) => `${t}`)
                }
                .width('100%')

                if (this.resizeType === RT_FLEXIBLE) {
                  // Resize Anchor button group
                  Column({ space: 8 }) {
                    Text(tr('resize_anchor')).fontSize(16).fontWeight(FontWeight.Medium)
                      .fontColor(this.colors.onSurface)
                    Row({ space: 2 }) {
                      ForEach(ANCHOR_KEYS, (k: string, i: number) => {
                        Text(tr(k, ''))
                          .fontSize(14)
                          .fontWeight(FontWeight.Medium)
                          .maxLines(1)
                          .textAlign(TextAlign.Center)
                          .layoutWeight(1)
                          .height(40)
                          .borderRadius(this.rtAnchor === i ? 20 : 10)
                          .fontColor(this.rtAnchor === i ? this.colors.onSecondary : this.colors.onSurface)
                          .backgroundColor(this.rtAnchor === i ? this.colors.secondary :
                          this.colors.surfaceContainer)
                          .onClick(() => {
                            if (this.rtAnchor !== i) {
                              this.remember();
                              this.rtAnchor = i;
                            }
                          })
                      }, (k: string) => k)
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(8)
                  .borderRadius(16)
                  .backgroundColor(this.colors.surface)
                }

                if (this.resizeType === RT_CROP || this.resizeType === RT_FIT) {
                  Column({ space: 4 }) {
                    // PositionSelector (DataSelector, 2 rows, tertiary)
                    Column({ space: 8 }) {
                      Row() {
                        Stack() {
                          AppIcon({ name: 'Outlined.Place', color: iconContentColor(this.colors) })
                        }
                        .padding(6)
                        .borderRadius(10)
                        .backgroundColor(iconContainerColor(this.colors))

                        Text(tr('position'))
                          .fontSize(16)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.colors.onSurface)
                          .margin({ left: 12 })
                      }
                      .width('100%')

                      Scroll() {
                        Column({ space: 8 }) {
                          ForEach([0, 1], (r: number) => {
                            Row({ space: 8 }) {
                              ForEach(this.positionLanes()[r],
                                (i: number) => {
                                  Text(tr(POSITION_KEYS[i]))
                                    .fontSize(14)
                                    .fontWeight(FontWeight.Medium)
                                    .maxLines(1)
                                    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                                    .borderRadius(12)
                                    .fontColor(this.rtPosition === i ? this.colors.onTertiary : this.colors.onSurface)
                                    .backgroundColor(this.rtPosition === i ? this.colors.tertiary :
                                    this.colors.surfaceContainerHigh)
                                    .onClick(() => {
                                      if (this.rtPosition !== i) {
                                        this.remember();
                                        this.rtPosition = i;
                                      }
                                    })
                                }, (i: number) => `${i}`)
                            }
                          }, (r: number) => `${r}`)
                        }
                        .alignItems(HorizontalAlign.Start)
                      }
                      .scrollable(ScrollDirection.Horizontal)
                      .scrollBar(BarState.Off)
                      .width('100%')
                    }
                    .width('100%')
                    .padding(12)
                    .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
                    .backgroundColor(this.colors.surface)

                    if (this.resizeType === RT_CROP) {
                      this.SwitchRow('Rounded.LinearScale', tr('upscale_to_fit_canvas'), tr('upscale_to_fit_canvas_sub'),
                        () => this.rtUpscale, () => {
                          this.remember();
                          this.rtUpscale = !this.rtUpscale;
                        })
                    }
                    this.SwitchRow('Outlined.BlurLinear', tr('blur_edges'), tr('blur_edges_sub'),
                      () => this.rtBlurBg, () => {
                        this.remember();
                        this.rtBlurBg = !this.rtBlurBg;
                      })
                    if (this.rtBlurBg) {
                      SliderCard({
                        title: tr('blur_radius'),
                        value: this.rtBlurRadius,
                        min: 5,
                        max: 100,
                        step: 1,
                        digits: 0,
                        onValue: (v: number) => {
                          this.rtBlurRadius = Math.round(v);
                        }
                      })
                    } else {
                      Column() {
                        ColorRowSelector({
                          value: this.rtCanvasColor,
                          title: tr('background_color'),
                          onChange: (c: number) => {
                            this.remember();
                            this.rtCanvasColor = c;
                          }
                        })
                      }
                      .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
                      .backgroundColor(this.colors.surface)
                    }
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
            }

            if (!this.deleteExifMode && !this.formatMode()) {
              ScaleModeSelector({
                value: this.scaleMode,
                colorSpace: this.colorSpace,
                onChange: (v: number, c: number) => {
                  if (v !== this.scaleMode || c !== this.colorSpace) {
                    this.remember();
                    this.scaleMode = v;
                    this.colorSpace = c;
                  }
                },
                onInfo: () => {
                  this.showScaleInfo = true;
                }
              })
            }

            if (this.limitsMode) {
              this.SwitchRow('Rounded.ScreenRotationAlt', tr('auto_rotate_limits'),
                tr('auto_rotate_limits_sub'), () => this.autoRotate, () => {
                  this.remember();
                  this.autoRotate = !this.autoRotate;
                })
              Column({ space: 8 }) {
                Text(tr('fallback_option')).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface)
                Row({ space: 4 }) {
                  this.LimitTypeChip(LIMIT_SKIP, tr('skip'))
                  this.LimitTypeChip(LIMIT_RECODE, tr('recode'))
                  this.LimitTypeChip(LIMIT_ZOOM, tr('zoom'))
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .borderRadius(sRadius(corner(24)))
              .backgroundColor(sBg(this.colors.surfaceContainerLow))
              .drawModifier(shaped(corner(24), this.colors.surfaceContainerLow))
            }
          }
          .padding({ left: 16, right: 16, top: 16, bottom: 120 })
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        }
        .width('100%')
        .layoutWeight(1)
        .onAreaChange((_o: Area, n: Area) => {
          this.previewAreaH = n.height as number;
        })

        // bottom bar (BottomButtonsBlock; in portrait the screen actions sit on its left)
        Row() {
          if (this.current()?.pixelMap) {
            ShareActions({
              onShare: () => {
                this.share();
              },
              onCopy: () => {
                this.copy();
              },
              prepareEdit: () => this.edit()
            })
          }
          if (!this.deleteExifMode && !this.limitsMode && !this.weightMode && this.showWidthHeight) {
            // reset image (ResetDialog) + ShowOriginalButton (hold)
            this.TopIcon('Rounded.ImageReset', () => this.current()?.pixelMap !== undefined, () => {
              this.showResetDialog = true;
            })
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.History', color: this.colors.onSurface })
            }
            .width(44)
            .height(44)
            .enabled(this.current()?.pixelMap !== undefined)
            .backgroundColor(this.showOriginal ? this.colors.secondaryContainer : Color.Transparent)
            .onTouch((e: TouchEvent) => {
              if (e.type === TouchType.Down) {
                this.showOriginal = true;
              } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
                this.showOriginal = false;
              }
            })
          }
          if (!this.deleteExifMode) {
            // UndoRedoButtons pill
            Row() {
              this.TopIcon('Rounded.Undo', () => this.undoStack.length > 0, () => this.undo())
              this.TopIcon('Rounded.Redo', () => this.redoStack.length > 0, () => this.redo())
            }
            .padding(2)
            .borderRadius(sRadius(CIRCLE))
            .backgroundColor(sBg(this.colors.surface))
            .drawModifier(shaped(CIRCLE, this.colors.surface))
          }
          Blank()
          Row() {
            AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onTertiaryContainer })
          }
          .width(this.showWidthHeight && !this.limitsMode && !this.weightMode ? 46 : 56)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.tertiaryContainer))
          .drawModifier(shaped(corner(16), this.colors.tertiaryContainer))
          .margin({ right: 8 })
          .accessibilityText(tr('pick_image_alt'))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => this.onPickMoreLong()),
            TapGesture().onAction(() => this.onPickMore())))

          Row() {
            if (this.busy) {
              LoadingProgress().width(32).height(32).color(this.colors.onPrimaryContainer)
            } else {
              AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
            }
          }
          .width(this.showWidthHeight && !this.limitsMode && !this.weightMode ? 60 : 72)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.primaryContainer))
          .drawModifier(shaped(corner(16), this.colors.primaryContainer))
          .opacity(this.outputImages().length > 0 ? 1 : 0.4)
          .accessibilityText(tr('save'))
          // long press = OneTimeSaveLocationSelectionDialog
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              if (this.outputImages().length > 0) {
                openOneTimeSave(() => this.save());
              }
            }),
            TapGesture().onAction(() => this.save())))
        }
        .width('100%')
        .height(80 + (AppStorage.get<number>('navBarHeight') ?? 0))
        .padding({ left: 8, right: 12, bottom: AppStorage.get<number>('navBarHeight') ?? 0 })
        .backgroundColor(this.colors.surfaceContainer)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showPresetInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('presets'),
          text: this.weightMode ? tr('presets_sub_bytes') : tr('presets_sub'),
          confirmText: tr('ok'),
          confirmTonal: true,
          onConfirm: () => {
            this.showPresetInfo = false;
          },
          onDismiss: () => {
            this.showPresetInfo = false;
          }
        })
      }

      if (this.showResizeTypeInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('resize_type'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.showResizeTypeInfo = false;
          },
          onDismiss: () => {
            this.showResizeTypeInfo = false;
          },
          content: () => {
            this.ResizeTypeInfo()
          }
        })
      }

      if (this.showCompare) {
        CompareSheet({
          before: this.current()?.pixelMap,
          after: this.previewPm,
          onDismiss: () => {
            this.showCompare = false;
          }
        })
      }

      if (this.showEditPresets) {
        EditPresetsSheet({
          onDismiss: () => {
            this.showEditPresets = false;
          }
        })
      }

      if (this.showProfiles) {
        ExportProfilesSheet({
          currentInfo: this.currentProfileInfo(),
          currentPreset: this.currentPreset(),
          selectedKey: this.selectedProfileKey(),
          onApply: (p: ExportProfile, key: string) => this.applyProfile(p, key),
          onSave: (name: string) => this.saveProfile(name),
          onDeleted: (name: string) => {
            if (this.preferredProfile === `c:${name}`) {
              this.preferredProfile = '';
            }
          },
          onDismiss: () => {
            this.showProfiles = false;
          }
        })
      }
      if (this.showExifSheet) {
        EditExifSheet({
          tags: this.exifEdit,
          onUpdate: (key: string, value: string) => {
            this.exifEdit = this.exifEdit.map((t: ExifTag) => {
              if (t.key !== key) {
                return t;
              }
              const n = new ExifTag();
              n.key = key;
              n.value = value;
              return n;
            });
          },
          onRemove: (key: string) => {
            this.exifEdit = this.exifEdit.filter((t: ExifTag) => t.key !== key);
          },
          onAdd: (key: string) => {
            const n = new ExifTag();
            n.key = key;
            this.exifEdit = this.exifEdit.concat([n]);
          },
          onClear: () => {
            this.exifEdit = [];
          },
          onDismiss: () => {
            this.showExifSheet = false;
          }
        })
      }

      if (this.showResetDialog) {
        // ResetDialog: reset_image / reset_image_sub, Close + Reset
        AlertOverlay({
          icon: 'Rounded.ImageReset',
          title: tr('reset_image'),
          text: tr('reset_image_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.showResetDialog = false;
          },
          onDismissButton: () => {
            this.showResetDialog = false;
            this.resetValues();
          },
          onDismiss: () => {
            this.showResetDialog = false;
          }
        })
      }

      if (this.showScaleInfo) {
        AlertOverlay({
          icon: 'Outlined.Info',
          title: tr('scale_mode'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.showScaleInfo = false;
          },
          onDismiss: () => {
            this.showScaleInfo = false;
          },
          content: () => {
            this.ScaleInfoContent()
          }
        })
      }

      if (this.editOption !== EDIT_NONE) {
        this.EditOverlay()
      }

      if (this.busy) {
        SavingOverlay({
          done: this.saveDone,
          total: this.saveTotal,
          onCancel: () => {
            this.progress.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
