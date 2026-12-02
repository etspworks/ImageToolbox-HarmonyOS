import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { openOneTimeSave } from '../common/OneTimeSave';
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
import { ColorRowSelector } from '../components/ColorRowSelector';
import { AppSwitch } from '../components/AppSwitch';
import { ZoomView } from '../components/ZoomView';
import { showConfetti } from '../common/Confetti';
import { cssColor } from '../common/ColorUtil';
import { GRADIENT_PALETTES, GradientPalette } from '../common/Gradients';
import {
  CODE_LANGUAGES, codeTheme, codeThemes, CodeLanguage, CodePreviewTheme, highlightedRuns, StyledRun, THEME_TOMORROW,
  THEME_TOMORROW_NIGHT
} from '../common/CodeHighlight';
import {
  CODE_BACKGROUNDS, CodeBackgroundPreset, CodePreviewParams, CUSTOM_BACKGROUND, PREVIEW_PIXELS, renderCodePreview
} from '../common/CodeRender';

// ImageFormatGroup.alphaContainedEntries available here
const ALPHA_EXT: string[] = ['png', 'webp', 'heic', 'heif', 'qoi', 'ico', 'gif'];
const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };

// Port of CodePreviewContent / CodePreviewControls / CodePreviewComponent: the code window picture (sticky preview),
// the code with live highlighting, language, syntax theme, canvas background (presets, palettes, custom colours),
// sizes, rotation, shadow, file name, window toggles, output format; share / copy / edit, save (system dialog).
@ComponentV2
export struct CodePreviewTool {
  colors: ColorScheme = appSettings.colors;
  @Local params: CodePreviewParams = new CodePreviewParams();
  @Local preview: image.PixelMap | undefined = undefined;
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local isSaving: boolean = false;
  @Local showZoom: boolean = false;
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  private themes: CodePreviewTheme[] = [];
  private scroller: Scroller = new Scroller();
  private previewTimer: number = -1;
  private renderId: number = 0;
  private savingId: number = 0;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.themes = codeThemes();
    this.updatePreview(false);
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // updateParams: a new params object, re-render unless only the output format changed, registerChanges
  update(f: (p: CodePreviewParams) => void): void {
    const p = this.params.copy();
    f(p);
    const formatChanged = p.outputFormat !== this.params.outputFormat;
    this.params = p;
    if (!formatChanged) {
      this.updatePreview(true);
    }
    this.registerChanges();
  }

  registerChanges(): void {
    this.haveChanges = true;
    if (!this.backPushed) {
      this.backPushed = true;
      pushBackHandler(this.backHandler);
    }
  }

  updatePreview(debounce: boolean): void {
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
    }
    const id = ++this.renderId;
    const p = this.params;
    this.previewTimer = setTimeout(async () => {
      this.previewTimer = -1;
      try {
        const pm = await renderCodePreview(p, PREVIEW_PIXELS);
        if (id === this.renderId) {
          this.preview = pm;
        }
      } catch (e) {
      }
    }, debounce ? 100 : 0);
  }

  goBack(): void {
    if (this.haveChanges) {
      this.showExit = true;
    } else {
      AppNav.forceBack();
    }
  }

  fileName(pm: image.PixelMap): string {
    const s = pm.getImageInfoSync().size;
    return constructImageFilename(SaveTarget.of('', s.width, s.height, this.params.outputFormat.ext, -1));
  }

  async rendered(): Promise<image.PixelMap> {
    return renderCodePreview(this.params);
  }

  async save(): Promise<void> {
    const id = ++this.savingId;
    this.isSaving = true;
    try {
      const pm = await this.rendered();
      const data = await encodeFormat(pm, this.params.outputFormat, 100);
      if (id !== this.savingId || !this.isSaving) {
        return;
      }
      this.isSaving = false;
      const u = await saveWithPicker(this.ctx(), this.fileName(pm), data);
      if (u.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
    } finally {
      if (id === this.savingId) {
        this.isSaving = false;
      }
    }
  }

  async cacheCurrent(): Promise<string[]> {
    const id = ++this.savingId;
    this.isSaving = true;
    try {
      const pm = await this.rendered();
      const data = await encodeFormat(pm, this.params.outputFormat, 100);
      if (id !== this.savingId || !this.isSaving) {
        return [];
      }
      return [writeCache(this.ctx(), this.fileName(pm), data)];
    } catch (e) {
      toasts.showToast({ message: tr('smth_went_wrong', (e as BusinessError).message ?? '') });
      return [];
    } finally {
      if (id === this.savingId) {
        this.isSaving = false;
      }
    }
  }

  async share(): Promise<void> {
    const uris = await this.cacheCurrent();
    if (uris.length > 0) {
      try {
        await shareUris(this.ctx(), uris, this.params.outputFormat.mime);
        showConfetti();
      } catch (e) {
      }
    }
  }

  async copy(): Promise<void> {
    const id = ++this.savingId;
    this.isSaving = true;
    try {
      const pm = await this.rendered();
      if (id !== this.savingId || !this.isSaving) {
        return;
      }
      await copyImageToClipboard(pm);
      toasts.showToast({ message: tr('copied') });
    } catch (e) {
    } finally {
      if (id === this.savingId) {
        this.isSaving = false;
      }
    }
  }

  cancelSaving(): void {
    this.savingId++;
    this.isSaving = false;
  }

  canExport(): boolean {
    return this.params.code.trim().length > 0 && !this.isSaving;
  }

  // ------------------------------------------------------------------ pieces

  @Builder
  TitleItem(icon: string, title: string) {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .margin({ left: icon.length > 0 ? 12 : 0 })
    }
    .width('100%')
  }

  codeRuns(): StyledRun[] {
    const theme = codeTheme(appSettings.isDark() ? THEME_TOMORROW_NIGHT : THEME_TOMORROW).highlightTheme();
    return highlightedRuns(this.params.code, this.params.language.highlightKey, theme);
  }

  // RoundedTextField (monospace, highlighted by CodeHighlightVisualTransformation): the coloured spans are drawn by
  // a Text under a TextArea with a transparent text
  @Builder
  CodeField() {
    Stack({ alignContent: Alignment.TopStart }) {
      Text() {
        ForEach(this.codeRuns(), (r: StyledRun) => {
          Span(r.text)
            .fontColor(cssColor(r.color))
            .fontWeight(r.bold ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(r.italic ? FontStyle.Italic : FontStyle.Normal)
        }, (r: StyledRun, i: number) => `${i}:${r.color}:${r.text}`)
      }
      .width('100%')
      .fontSize(16)
      .lineHeight(24)
      .fontFamily('monospace')
      .fontColor(this.colors.onSurface)
      .padding(16)

      TextArea({ text: this.params.code, placeholder: tr('code_preview_code_hint') })
        .width('100%')
        .fontSize(16)
        .lineHeight(24)
        .fontFamily('monospace')
        .fontColor(Color.Transparent)
        .caretColor(this.colors.primary)
        .placeholderColor(this.colors.onSurfaceVariant)
        .placeholderFont({ size: 16 })
        .padding(16)
        .backgroundColor(Color.Transparent)
        .onChange((v: string) => {
          if (v !== this.params.code) {
            this.update((p: CodePreviewParams) => {
              p.code = v;
            });
          }
        })
    }
    .width('100%')
    .borderRadius(20)
    .border({ width: 1, color: this.colors.outline })
    .backgroundColor(this.colors.surfaceContainerHighest)
  }

  @Builder
  SwitchRow(title: string, sub: string, on: () => boolean, toggle: (v: boolean) => void, radius: BorderRadiuses) {
    Row() {
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle(!on()) })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .backgroundColor(this.colors.surface)
    .onClick(() => toggle(!on()))
  }

  @Builder
  Slider(title: string, value: () => number, min: number, max: number, steps: number, suffix: string,
    set: (p: CodePreviewParams, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      min: min,
      max: max,
      steps: steps,
      decimals: 0,
      valueSuffix: suffix,
      containerColor: this.colors.surface,
      radius: R_CENTER,
      onValue: (v: number) => {
        const n = Math.round(v);
        if (n !== Math.round(value())) {
          this.update((p: CodePreviewParams) => set(p, n));
        }
      }
    })
  }

  @Builder
  ColorRow(title: string, value: () => number, allowAlpha: boolean, set: (p: CodePreviewParams, c: number) => void) {
    Column() {
      ColorRowSelector({
        value: value(),
        title: title,
        allowAlpha: allowAlpha,
        onChange: (c: number) => this.update((p: CodePreviewParams) => set(p, c))
      })
    }
    .width('100%')
    .borderRadius(4)
    .backgroundColor(this.colors.surface)
  }

  currentPalette(): number {
    const cols = this.params.backgroundColors;
    return GRADIENT_PALETTES.findIndex((g: GradientPalette) => g.stops.length === cols.length &&
      g.stops.every((c: number, i: number) => c === cols[i]));
  }

  // GradientPaletteSelector
  @Builder
  PaletteSelector() {
    Column() {
      Text(tr('palette'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .margin({ top: 8, left: 8, right: 8 })
      Scroll() {
        Row({ space: 2 }) {
          ForEach(GRADIENT_PALETTES, (g: GradientPalette, i: number) => {
            Column({ space: 4 }) {
              Stack()
                .width(64)
                .height(18)
                .borderRadius(4)
                .linearGradient({
                  direction: GradientDirection.Right,
                  colors: g.stops.map((c: number, k: number): [ResourceColor, number] =>
                  [cssColor(c), g.stops.length > 1 ? k / (g.stops.length - 1) : 0])
                })
              Text(g.label)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(i === this.currentPalette() ? this.colors.onTertiaryContainer : this.colors.onSurface)
            }
            .padding(8)
            .borderRadius({
              topLeft: i === 0 ? 12 : 4, bottomLeft: i === 0 ? 12 : 4,
              topRight: i === GRADIENT_PALETTES.length - 1 ? 12 : 4,
              bottomRight: i === GRADIENT_PALETTES.length - 1 ? 12 : 4
            })
            .backgroundColor(i === this.currentPalette() ? this.colors.tertiaryContainer :
            this.colors.surfaceContainerHigh)
            .onClick(() => this.update((p: CodePreviewParams) => {
              p.backgroundPreset = CUSTOM_BACKGROUND;
              p.backgroundColors = g.stops.slice();
            }))
          }, (g: GradientPalette) => g.name)
        }
        .padding(8)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(8)
    .borderRadius(4)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  BackgroundControls() {
    Column({ space: 4 }) {
      DataSelector({
        title: tr('gradient'),
        icon: 'Outlined.Gradient',
        entries: CODE_BACKGROUNDS.slice(0, CUSTOM_BACKGROUND).map((b: CodeBackgroundPreset) => tr(b.titleKey)),
        chipSwatches: CODE_BACKGROUNDS.slice(0, CUSTOM_BACKGROUND)
          .map((b: CodeBackgroundPreset) => [b.startColor, b.endColor]),
        selected: this.params.backgroundPreset,
        spanCount: 3,
        badge: `${CUSTOM_BACKGROUND}`,
        behaveAsContainer: true,
        containerColor: this.colors.surface,
        radius: R_CENTER,
        onSelect: (i: number) => this.update((p: CodePreviewParams) => {
          p.backgroundPreset = i;
          p.backgroundColors = [CODE_BACKGROUNDS[i].startColor, CODE_BACKGROUNDS[i].endColor];
        })
      })
      this.PaletteSelector()
      if (this.currentPalette() < 0) {
        this.ColorRow(tr('code_preview_gradient_start'), () => this.params.backgroundColors[0], false,
          (p: CodePreviewParams, c: number) => {
            p.backgroundPreset = CUSTOM_BACKGROUND;
            p.backgroundColors[0] = c;
          })
        this.ColorRow(tr('code_preview_gradient_end'),
          () => this.params.backgroundColors[this.params.backgroundColors.length - 1], false,
          (p: CodePreviewParams, c: number) => {
            p.backgroundPreset = CUSTOM_BACKGROUND;
            p.backgroundColors[p.backgroundColors.length - 1] = c;
          })
      }
    }
    .width('100%')
  }

  @Builder
  ShadowControls() {
    Column({ space: 4 }) {
      this.ColorRow(tr('shadow_color'), () => this.params.cardShadowColor, true, (p: CodePreviewParams, c: number) => {
        p.cardShadowColor = c;
      })
      this.Slider(tr('blur_radius'), () => this.params.cardShadowBlurRadius, 0, 40, 0, ' dp',
        (p: CodePreviewParams, v: number) => {
          p.cardShadowBlurRadius = Math.max(0, Math.min(40, v));
        })
      this.Slider(tr('offset_x'), () => this.params.cardShadowOffsetX, -30, 30, 0, ' dp',
        (p: CodePreviewParams, v: number) => {
          p.cardShadowOffsetX = Math.max(-30, Math.min(30, v));
        })
      this.Slider(tr('offset_y'), () => this.params.cardShadowOffsetY, -30, 30, 0, ' dp',
        (p: CodePreviewParams, v: number) => {
          p.cardShadowOffsetY = Math.max(-30, Math.min(30, v));
        })
    }
    .width('100%')
  }

  @Builder
  FileNameField() {
    Column() {
      Column() {
        if (this.params.title.length > 0) {
          Text(tr('code_preview_filename')).fontSize(12).fontColor(this.colors.onSurfaceVariant)
        }
        TextInput({ text: this.params.title, placeholder: tr('code_preview_filename') })
          .fontColor(this.colors.onSurface)
          .placeholderColor(this.colors.onSurfaceVariant)
          .backgroundColor(Color.Transparent)
          .padding(0)
          .enabled(this.params.showTitle)
          .onChange((v: string) => {
            if (v !== this.params.title) {
              this.update((p: CodePreviewParams) => {
                p.title = v;
              });
            }
          })
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .justifyContent(FlexAlign.Center)
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .borderRadius(16)
      .border({ width: 1, color: this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
      .opacity(this.params.showTitle ? 1 : 0.38)
    }
    .width('100%')
    .padding(8)
    .borderRadius(4)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      // Source code
      Column({ space: 8 }) {
        this.TitleItem('Rounded.Code', tr('code_preview_code'))
        Column() {
          this.CodeField()
        }
        .margin({ top: 4 })
        DataSelector({
          title: tr('language'),
          icon: 'Outlined.Regex',
          entries: CODE_LANGUAGES.map((l: CodeLanguage) => l.title),
          selected: CODE_LANGUAGES.indexOf(this.params.language),
          spanCount: 3,
          badge: `${CODE_LANGUAGES.length}`,
          behaveAsContainer: true,
          containerColor: this.colors.surface,
          radius: 20,
          onSelect: (i: number) => this.update((p: CodePreviewParams) => {
            const lang = CODE_LANGUAGES[i];
            p.language = lang;
            if (p.title.trim().length > 0) {
              const dot = p.title.lastIndexOf('.');
              p.title = (dot >= 0 ? p.title.substring(0, dot) : p.title) + '.' + lang.fileExtension;
            } else {
              p.title = '';
            }
          })
        })
      }
      .width('100%')
      .padding(12)
      .borderRadius(Sh.sRadius(Sh.corner(20)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

      // Appearance
      Column({ space: 4 }) {
        Column() {
          this.TitleItem('Rounded.Palette', tr('code_preview_style'))
        }
        .margin({ bottom: 8 })
        DataSelector({
          title: tr('code_preview_syntax_theme'),
          icon: 'Outlined.Highlight',
          entries: this.themes.map((t: CodePreviewTheme) => t.title),
          selected: this.themes.findIndex((t: CodePreviewTheme) => t.assetName === this.params.themeName),
          spanCount: 3,
          badge: `${this.themes.length}`,
          behaveAsContainer: true,
          containerColor: this.colors.surface,
          radius: R_TOP,
          onSelect: (i: number) => this.update((p: CodePreviewParams) => {
            p.themeName = this.themes[i].assetName;
          })
        })
        this.SwitchRow(tr('code_preview_background'), tr('code_preview_background_sub'),
          () => this.params.showCanvasBackground, (v: boolean) => this.update((p: CodePreviewParams) => {
            p.showCanvasBackground = v;
            if (!v && ALPHA_EXT.indexOf(p.outputFormat.ext) < 0) {
              // ImageFormatSelector with alphaContainedEntries keeps a valid entry
              p.outputFormat = FORMATS[1];
            }
          }), R_CENTER)
        if (this.params.showCanvasBackground) {
          this.BackgroundControls()
        }
        this.Slider(tr('font_size'), () => this.params.fontSize, 10, 30, 19, ' sp', (p: CodePreviewParams, v: number) => {
          p.fontSize = Math.max(10, Math.min(30, v));
        })
        this.Slider(tr('code_preview_outer_padding'), () => this.params.outerPadding, 0, 80, 0, ' dp',
          (p: CodePreviewParams, v: number) => {
            p.outerPadding = Math.max(0, Math.min(80, v));
          })
        this.Slider(tr('code_preview_canvas_corners'), () => this.params.canvasCornerRadius, 0, 64, 0, ' dp',
          (p: CodePreviewParams, v: number) => {
            p.canvasCornerRadius = Math.max(0, Math.min(64, v));
          })
        this.Slider(tr('rotation'), () => this.params.rotation, -15, 15, 0, '°', (p: CodePreviewParams, v: number) => {
          p.rotation = Math.max(-15, Math.min(15, v));
        })
        this.Slider(tr('code_preview_inner_padding'), () => this.params.innerPadding, 8, 48, 0, ' dp',
          (p: CodePreviewParams, v: number) => {
            p.innerPadding = Math.max(8, Math.min(48, v));
          })
        this.Slider(tr('code_preview_code_corners'), () => this.params.cornerRadius, 0, 36, 0, ' dp',
          (p: CodePreviewParams, v: number) => {
            p.cornerRadius = Math.max(0, Math.min(36, v));
          })
        this.SwitchRow(tr('code_preview_card_shadow'), tr('code_preview_card_shadow_sub'),
          () => this.params.showCardShadow, (v: boolean) => this.update((p: CodePreviewParams) => {
            p.showCardShadow = v;
          }), R_CENTER)
        if (this.params.showCardShadow) {
          this.ShadowControls()
        }
        this.FileNameField()
        this.SwitchRow(tr('code_preview_window_controls'), tr('code_preview_window_controls_sub'),
          () => this.params.showWindowControls, (v: boolean) => this.update((p: CodePreviewParams) => {
            p.showWindowControls = v;
          }), R_CENTER)
        this.SwitchRow(tr('code_preview_show_filename'), tr('code_preview_show_filename_sub'),
          () => this.params.showTitle, (v: boolean) => this.update((p: CodePreviewParams) => {
            p.showTitle = v;
          }), R_CENTER)
        this.SwitchRow(tr('code_preview_line_numbers'), tr('code_preview_line_numbers_sub'),
          () => this.params.showLineNumbers, (v: boolean) => this.update((p: CodePreviewParams) => {
            p.showLineNumbers = v;
          }), R_CENTER)
        this.SwitchRow(tr('code_preview_wrap_lines'), tr('code_preview_wrap_lines_sub'),
          () => this.params.wrapLongLines, (v: boolean) => this.update((p: CodePreviewParams) => {
            p.wrapLongLines = v;
          }), R_BOTTOM)
      }
      .width('100%')
      .padding(12)
      .borderRadius(Sh.sRadius(Sh.corner(20)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

      FormatSelector({
        forceEnabled: true,
        formats: this.params.showCanvasBackground ? FORMATS :
        FORMATS.filter((f: ImageFormatInfo) => ALPHA_EXT.indexOf(f.ext) >= 0),
        selected: this.params.outputFormat,
        bordered: true,
        onSelect: (f: ImageFormatInfo) => {
          if (f !== this.params.outputFormat) {
            this.update((p: CodePreviewParams) => {
              p.outputFormat = f;
            });
          }
        }
      })
      Blank().height(4)
    }
    .width('100%')
  }

  @Builder
  Preview() {
    Stack() {
      if (this.preview) {
        Image(this.preview)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .borderRadius(this.params.canvasCornerRadius)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ZoomCover() {
    ZoomView({
      pixelMap: this.preview, onClose: () => {
        this.showZoom = false;
      }
    })
  }

  @Builder
  TopActions() {
    if (this.preview) {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Outlined.ZoomIn', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('zoom'))
      .onClick(() => {
        this.showZoom = true;
      })
      .bindContentCover($$this.showZoom, this.ZoomCover(), { modalTransition: ModalTransition.DEFAULT })
    }
  }

  @Builder
  BottomBar() {
    Row() {
      ShareActions({
        canShare: this.canExport(),
        onShare: () => {
          this.share();
        },
        onCopy: () => {
          this.copy();
        },
        prepareEdit: () => this.cacheCurrent()
      })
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
      .opacity(this.canExport() ? 1 : 0.38)
      .accessibilityText(tr('save'))
      .gesture(GestureGroup(GestureMode.Exclusive,
        // long press = OneTimeSaveLocationSelectionDialog
        LongPressGesture({ duration: 400 }).onAction(() => {
          if (this.canExport()) {
            openOneTimeSave(() => this.save(), false);
          }
        }),
        TapGesture().onAction(() => {
          if (this.canExport()) {
            this.save();
          }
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
          title: tr('code_preview_generator'),
          collapse: this.collapse,
          emoji: this.preview ? '' : 'show',
          onBack: () => this.goBack()
        }) {
          this.TopActions()
        }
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
      if (this.isSaving) {
        SavingOverlay({
          done: 0,
          total: 0,
          onCancel: () => this.cancelSaving()
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
