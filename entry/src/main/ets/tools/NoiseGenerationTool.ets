import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { openOneTimeSave } from '../common/OneTimeSave';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import {
  copyImageToClipboard, encodeFormat, FORMATS, ImageFormatInfo, saveWithPicker, shareUris, writeCache
} from '../common/ImageCore';
import { FormatSelector } from '../components/FormatSelector';
import { toasts } from '../common/Toast';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { containerBorder, fabShadow } from '../common/Container';
import { ShareActions } from '../components/ShareActions';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { DataSelector } from '../components/DataSelector';
import { IconBox } from '../components/IconBox';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import {
  CELLULAR_DISTANCE, CELLULAR_RETURN, DOMAIN_WARP_TYPES, FRACTAL_TYPES, NOISE_TYPES, NoiseParams
} from '../common/FastNoise';
import { generateNoise } from '../common/NoiseTask';

const PREVIEW = 512;
const HISTORY_DEBOUNCE = 500;

class NoiseSnapshot {
  params: NoiseParams;
  w: number;
  h: number;
  format: ImageFormatInfo;
  quality: number;

  constructor(params: NoiseParams, w: number, h: number, format: ImageFormatInfo, quality: number) {
    this.params = params.copy();
    this.w = w;
    this.h = h;
    this.format = format;
    this.quality = quality;
  }
}

// Port of NoiseGenerationContent / NoiseParamsSelection / NoiseGenerationComponent: a 1000 x 1000 noise image
// (preview scaled into 512 px), its FastNoise parameters, format + quality; save, share / copy / edit, history.
// Back always asks (ExitWithoutSavingDialog on every onGoBack, like the source).
@ComponentV2
export struct NoiseGenerationTool {
  colors: ColorScheme = appSettings.colors;
  @Local params: NoiseParams = new NoiseParams();
  @Local nw: number = 1000;
  @Local nh: number = 1000;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local loading: boolean = false;
  @Local undoStack: NoiseSnapshot[] = [];
  @Local redoStack: NoiseSnapshot[] = [];
  @Local showExit: boolean = false;
  @Local busy: boolean = false;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  @Local wText: string = '1000';
  @Local hText: string = '1000';
  private scroller: Scroller = new Scroller();
  private pendingTimer: number = -1;
  private renderTimer: number = -1;
  private renderId: number = 0;
  private cancelled: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.headerState.position = appSettings.bool('GENERATE_PREVIEWS', true) ? 1 : 0;
    pushBackHandler(this.backHandler);
    this.updatePreview();
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  snapshot(): NoiseSnapshot {
    return new NoiseSnapshot(this.params, this.nw, this.nh, this.format, this.quality);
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

  apply(s: NoiseSnapshot): void {
    this.params = s.params.copy();
    this.nw = s.w;
    this.nh = s.h;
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

  update(f: (p: NoiseParams) => void): void {
    const p = this.params.copy();
    f(p);
    if (p.key() === this.params.key()) {
      return;
    }
    this.beginChange();
    this.params = p;
    this.updatePreview();
  }

  // updatePreview: debounced; the noise of the full size scaled into 512 px (Flexible)
  updatePreview(): void {
    // the source clears the preview (Picture keeps its box); here the old one stays under the indicator so the
    // header keeps its size
    this.loading = true;
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      const w = Math.max(1, this.nw);
      const h = Math.max(1, this.nh);
      const k = Math.min(1, PREVIEW / Math.max(w, h));
      try {
        const pm = await generateNoise(this.params, w, h, w * k, h * k);
        if (id === this.renderId) {
          this.preview = pm;
          this.loading = false;
        }
      } catch (e) {
        if (id === this.renderId) {
          this.loading = false;
        }
      }
    }, 300);
  }

  async full(): Promise<image.PixelMap> {
    return generateNoise(this.params, Math.max(1, this.nw), Math.max(1, this.nh));
  }

  fileName(pm: image.PixelMap): string {
    const s = pm.getImageInfoSync().size;
    return constructImageFilename(SaveTarget.of('', s.width, s.height, this.format.ext, -1));
  }

  async save(): Promise<void> {
    this.cancelled = false;
    this.busy = true;
    try {
      const pm = await this.full();
      const data = await encodeFormat(pm, this.format, this.quality);
      if (this.cancelled) {
        return;
      }
      this.busy = false;
      const u = await saveWithPicker(this.ctx(), this.fileName(pm), data);
      if (u.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    } finally {
      this.busy = false;
    }
  }

  async cacheCurrent(): Promise<string[]> {
    this.cancelled = false;
    this.busy = true;
    try {
      const pm = await this.full();
      const data = await encodeFormat(pm, this.format, this.quality);
      if (this.cancelled) {
        return [];
      }
      return [writeCache(this.ctx(), this.fileName(pm), data)];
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
      await copyImageToClipboard(pm);
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
    } finally {
      this.busy = false;
    }
  }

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
          .objectFit(ImageFit.Fill)
          .borderRadius(12)
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).zIndex(1)
      }
    }
    .aspectRatio(Math.max(0.01, Math.min(100, Math.max(1, this.nw) / Math.max(1, this.nh))))
    .padding(4)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerLow)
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
                if (n !== this.nw) {
                  this.beginChange();
                  this.nw = n;
                  this.updatePreview();
                }
              } else {
                this.hText = digits.length > 0 ? `${n}` : '';
                if (n !== this.nh) {
                  this.beginChange();
                  this.nh = n;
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
  Slider(title: string, icon: string, value: () => number, min: number, max: number, steps: number, decimals: number,
    top: boolean, bottom: boolean, set: (p: NoiseParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      icon: icon,
      min: min,
      max: max,
      steps: steps,
      decimals: decimals,
      containerColor: this.colors.surface,
      radius: {
        topLeft: top ? 16 : 4, topRight: top ? 16 : 4, bottomLeft: bottom ? 16 : 4, bottomRight: bottom ? 16 : 4
      },
      onValue: (v: number) => this.update((p: NoiseParams) => set(p, v))
    })
  }

  @Builder
  Selector(title: string, entries: string[], selected: () => number, span: number,
    set: (p: NoiseParams, i: number) => void) {
    Column() {
      DataSelector({
        title: title,
        entries: entries,
        selected: selected(),
        spanCount: span,
        onSelect: (i: number) => this.update((p: NoiseParams) => set(p, i))
      })
    }
    .width('100%')
    .borderRadius(4)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  ParamsSelection() {
    Column({ space: 4 }) {
      Row() {
        IconBox({ name: 'Rounded.Build' })
        Text(tr('params'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 12 })
      }
      .width('100%')
      .margin({ bottom: 12 })

      this.Slider(tr('seed'), 'Rounded.SettingsEthernet', () => this.params.seed, -10000, 10000, 0, 0, true, false,
        (p: NoiseParams, v: number) => {
          p.seed = Math.round(v);
        })
      this.Slider(tr('frequency'), 'Rounded.Waves', () => this.params.frequency, -0.5, 0.5, 0, 3, false, false,
        (p: NoiseParams, v: number) => {
          p.frequency = Math.round(v * 1000) / 1000;
        })
      this.Selector(tr('noise_type'), NOISE_TYPES, () => this.params.noiseType, 2, (p: NoiseParams, i: number) => {
        p.noiseType = i;
      })
      this.Selector(tr('fractal_type'), FRACTAL_TYPES, () => this.params.fractalType, 2,
        (p: NoiseParams, i: number) => {
          p.fractalType = i;
        })
      if (this.params.fractalType !== 0) {
        this.Slider(tr('octaves'), '', () => this.params.fractalOctaves, 1, 5, 3, 0, false, false,
          (p: NoiseParams, v: number) => {
            p.fractalOctaves = Math.round(v);
          })
        this.Slider(tr('lacunarity'), '', () => this.params.fractalLacunarity, -50, 50, 0, 2, false, false,
          (p: NoiseParams, v: number) => {
            p.fractalLacunarity = Math.round(v * 100) / 100;
          })
        this.Slider(tr('gain'), '', () => this.params.fractalGain, -10, 10, 0, 2, false, false,
          (p: NoiseParams, v: number) => {
            p.fractalGain = Math.round(v * 100) / 100;
          })
        this.Slider(tr('weighted_strength'), '', () => this.params.fractalWeightedStrength, -3, 3, 0, 2, false, false,
          (p: NoiseParams, v: number) => {
            p.fractalWeightedStrength = Math.round(v * 100) / 100;
          })
        if (this.params.fractalType === 3) {
          this.Slider(tr('ping_pong_strength'), '', () => this.params.fractalPingPongStrength, 0, 20, 0, 2, false,
            false, (p: NoiseParams, v: number) => {
              p.fractalPingPongStrength = Math.round(v * 100) / 100;
            })
        }
        if (this.params.noiseType === 2) {
          this.Selector(tr('distance_function'), CELLULAR_DISTANCE, () => this.params.cellularDistanceFunction, 1,
            (p: NoiseParams, i: number) => {
              p.cellularDistanceFunction = i;
            })
          this.Selector(tr('return_type'), CELLULAR_RETURN, () => this.params.cellularReturnType, 2,
            (p: NoiseParams, i: number) => {
              p.cellularReturnType = i;
            })
          this.Slider(tr('jitter'), '', () => this.params.cellularJitter, -10, 10, 0, 2, false, false,
            (p: NoiseParams, v: number) => {
              p.cellularJitter = Math.round(v * 100) / 100;
            })
        }
      }
      this.Selector(tr('domain_warp'), DOMAIN_WARP_TYPES, () => this.params.domainWarpType, 1,
        (p: NoiseParams, i: number) => {
          p.domainWarpType = i;
        })
      this.Slider(tr('amplitude'), 'Rounded.RampLeft', () => this.params.domainWarpAmp, -2000, 2000, 0, 2, false, true,
        (p: NoiseParams, v: number) => {
          p.domainWarpAmp = Math.round(v * 100) / 100;
        })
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

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('noise_generation'),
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
            this.cancelled = true;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
