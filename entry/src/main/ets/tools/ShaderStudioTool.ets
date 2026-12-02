import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { encode, loadImage, shareUris, writeCache } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { showConfetti } from '../common/Confetti';
import { showFailureToast, toasts } from '../common/Toast';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { cssColor } from '../common/ColorUtil';
import { codeTheme, highlightedRuns, StyledRun, THEME_TOMORROW, THEME_TOMORROW_NIGHT } from '../common/CodeHighlight';
import {
  defaultValueOf, deleteShaderPreset, draftToPreset, floatText, nextParamName, P_BOOL, P_COLOR, P_FLOAT, P_INT,
  P_VEC2, PARAM_SERIAL, presetToDraft, sanitizedFileName, saveShaderPreset, SHADER_EXT, ShaderDraft, ShaderParam,
  ShaderParseException, ShaderPreset, shaderPresets, ShaderValidationError, ShaderValue, toItShaderJson, uniformsOf,
  validateDraft, importShaderPreset
} from '../common/Shader';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppSwitch } from '../components/AppSwitch';
import { ButtonGroup } from '../components/ButtonGroup';
import { COLOR_LIST, ColorRowSelector } from '../components/ColorRowSelector';
import { TransparencyChecker } from '../components/Checker';
import { ModalSheet } from '../components/ModalSheet';
import { AlertOverlay } from '../components/AlertOverlay';
import { LargeTopBar, collapseFor } from '../components/LargeTopBar';
import { ImageHeaderState, ImageStickyHeader } from '../components/ImageStickyHeader';
import { byIndex } from '../components/Shapes';
import { savePickedPreview } from '../components/AddFiltersSheet';
import { dataUrlOf, ShaderRendererController, ShaderWebHost } from '../components/ShaderRenderer';

const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };
const PREVIEW_MAX = 1500;

// Kotlin String.toFloatOrNull / toIntOrNull for the typed values (finite numbers only)
function parseFloatText(s: string): number | undefined {
  const t = s.trim();
  if (!/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?[fFdD]?$/.test(t)) {
    return undefined;
  }
  const v = Number(t.replace(/[fFdD]$/, ''));
  return isFinite(v) ? v : undefined;
}

function parseIntText(s: string): number | undefined {
  if (!/^[+-]?\d+$/.test(s)) {
    return undefined;
  }
  const v = Number(s);
  return v >= -2147483648 && v <= 2147483647 ? v : undefined;
}

function bytesBuffer(b: Uint8Array): ArrayBuffer {
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
}

// RoundedTextField: outlined, 20 vp corners, the label floats above the value (placeholder while empty and
// unfocused); `hint` is a plain placeholder; `code` = monospace with GLSL highlighting (tomorrow / tomorrow night)
@ComponentV2
struct RoundedField {
  @Param value: string = '';
  @Param label: string = '';
  @Param hint: string = '';
  @Param code: boolean = false;
  @Param singleLine: boolean = true;
  @Param isError: boolean = false;
  @Event onText: (v: string) => void = () => {
  };
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  runs(): StyledRun[] {
    const theme = codeTheme(appSettings.isDark() ? THEME_TOMORROW_NIGHT : THEME_TOMORROW).highlightTheme();
    return highlightedRuns(this.value, 'glsl', theme);
  }

  fieldStroke(): string {
    if (this.isError) {
      return this.colors.error;
    }
    return this.focused ? this.colors.primary : this.colors.outline;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.code) {
        Text() {
          ForEach(this.runs(), (r: StyledRun) => {
            Span(r.text)
              .fontColor(cssColor(r.color))
              .fontWeight(r.bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(r.italic ? FontStyle.Italic : FontStyle.Normal)
          }, (r: StyledRun, i: number) => `${i}:${r.color}:${r.text}`)
        }
        .width('100%')
        .fontSize(14)
        .lineHeight(17)
        .fontFamily('monospace')
        .fontColor(this.colors.onSurface)
        .padding({ left: 16, right: 16, top: 18, bottom: 18 })
        .hitTestBehavior(HitTestMode.None)

        TextArea({ text: this.value, placeholder: this.hint })
          .width('100%')
          .fontSize(14)
          .lineHeight(this.value.length === 0 ? 24 : 17)
          .fontFamily('monospace')
          .fontColor(Color.Transparent)
          .caretColor(this.colors.primary)
          .placeholderColor(this.colors.onSurfaceVariant)
          .placeholderFont({ size: 16 })
          .padding({ left: 16, right: 16, top: 18, bottom: 18 })
          .backgroundColor(Color.Transparent)
          .constraintSize({ minHeight: 64 })
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onChange((v: string) => {
            if (v !== this.value) {
              this.onText(v);
            }
          })
      } else {
        TextInput({ text: this.value, placeholder: this.label.length === 0 ? this.hint : '' })
          .width('100%')
          .height(56)
          .fontSize(16)
          .fontColor(this.colors.onSurface)
          .caretColor(this.colors.primary)
          .placeholderColor(this.colors.onSurfaceVariant)
          .backgroundColor(Color.Transparent)
          .padding({ left: 16, right: 16, top: this.label.length > 0 ? 18 : 0, bottom: 0 })
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onChange((v: string) => {
            if (v !== this.value) {
              this.onText(v);
            }
          })
        if (this.label.length > 0) {
          Text(this.label)
            .fontSize(this.value.length === 0 && !this.focused ? 16 : 12)
            .fontColor(this.isError ? this.colors.error :
              (this.focused ? this.colors.primary : this.colors.onSurfaceVariant))
            .margin({ left: 16, top: this.value.length === 0 && !this.focused ? 17 : 6 })
            .hitTestBehavior(HitTestMode.None)
            .animation({ duration: motion(150) })
        }
      }
    }
    .width('100%')
    .borderRadius(20)
    .border({ width: this.focused ? 2 : 1, color: this.fieldStroke() })
    .backgroundColor(this.colors.surfaceContainerHighest)
  }
}

// FloatValueField / IntValueField: the text follows the value whenever the value changes
// (remember(value) { value.toString() })
// the shown number is read from the observed param: which = 0 default, 1 min, 2 max; axis 'y' = a vec2's y
@ComponentV2
struct NumberField {
  @Param param: ShaderParam = new ShaderParam('', P_FLOAT, ShaderValue.float(0));
  @Param which: number = 0;
  @Param axis: string = 'x';
  @Param label: string = '';
  @Event onValue: (v: number) => void = () => {
  };
  @Local text: string = '';
  private last: number = NaN;

  aboutToAppear(): void {
    this.last = this.value();
    this.text = this.format(this.last);
  }

  isInt(): boolean {
    return this.param.type === P_INT;
  }

  value(): number {
    const v = this.which === 0 ? this.param.defaultValue : (this.which === 1 ? this.param.minValue :
      this.param.maxValue);
    if (v === undefined) {
      return 0;
    }
    return this.axis === 'y' ? v.y : v.x;
  }

  format(v: number): string {
    return this.isInt() ? `${v}` : floatText(v);
  }

  @Monitor('param.defaultValue', 'param.minValue', 'param.maxValue')
  onValueChanged(): void {
    const v = this.value();
    if (v !== this.last) {
      this.last = v;
      this.text = this.format(v);
    }
  }

  build() {
    RoundedField({
      value: this.text,
      label: this.label,
      onText: (v: string) => {
        this.text = v;
        const p = this.isInt() ? parseIntText(v) : parseFloatText(v);
        if (p !== undefined && p !== this.value()) {
          this.onValue(p);
        }
      }
    })
  }
}

// Port of ShaderStudioContent / ShaderStudioComponent (feature/shader-studio): the preview (the picked preview image
// through the draft shader with the parameter defaults), the preview source selector, the shader editor (name, main
// body, helper functions) with the validation errors, the params editor, the saved shaders library (edit / export /
// share / delete), import and save, the reset and exit dialogs.
@ComponentV2
export struct ShaderStudioTool {
  colors: ColorScheme = appSettings.colors;
  @Local name: string = '';
  @Local shaderSource: string = '';
  @Local helperSource: string = '';
  @Local params: ShaderParam[] = [];
  @Local validationErrors: ShaderValidationError[] = [new ShaderValidationError('blank_source')];
  @Local presets: ShaderPreset[] = [];
  @Local haveChanges: boolean = false;
  @Local previewModel: string = '0';
  @Local original: image.PixelMap | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local renderFailed: boolean = false;
  @Local aspect: number = 1;
  @Local helperExpanded: boolean = false;
  @Local showLibrary: boolean = false;
  @Local showReset: boolean = false;
  @Local showExit: boolean = false;
  @Local menuFor: string = '';
  @Local collapse: number = 0;
  @Local headerState: ImageHeaderState = new ImageHeaderState();
  @Local navBarHeight: number = 0;
  private renderer: ShaderRendererController = new ShaderRendererController();
  private scroller: Scroller = new Scroller();
  private renderTimer: number = -1;
  private renderId: number = 0;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.presets = shaderPresets();
    this.setPreviewModel('0', false);
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // ------------------------------------------------------------------------------------------- component logic

  draft(): ShaderDraft {
    return new ShaderDraft(this.name, this.shaderSource, this.helperSource, this.params);
  }

  registerChanges(): void {
    this.haveChanges = true;
    if (!this.backPushed) {
      this.backPushed = true;
      pushBackHandler(this.backHandler);
    }
  }

  registerChangesCleared(): void {
    this.haveChanges = false;
    if (this.backPushed) {
      this.backPushed = false;
      popBackHandler(this.backHandler);
    }
  }

  changed(): void {
    this.registerChanges();
    this.validationErrors = validateDraft(this.draft());
    this.scheduleRender();
  }

  createPreset(): void {
    this.name = '';
    this.shaderSource = '';
    this.helperSource = '';
    this.params = [];
    this.registerChanges();
    this.validationErrors = validateDraft(this.draft());
    this.scheduleRender();
  }

  editPreset(p: ShaderPreset): void {
    const d = presetToDraft(p);
    this.name = p.name;
    this.shaderSource = d.shaderSource;
    this.helperSource = d.helperSource;
    this.params = p.params.map((it: ShaderParam) => it.copy());
    this.registerChangesCleared();
    this.validationErrors = validateDraft(this.draft());
    this.scheduleRender();
  }

  addParam(): void {
    const list = this.params.slice();
    list.push(new ShaderParam(nextParamName(this.params), P_FLOAT, defaultValueOf(P_FLOAT)));
    this.params = list;
    this.changed();
  }

  removeParam(index: number): void {
    this.params = this.params.filter((_p: ShaderParam, i: number) => i !== index);
    this.changed();
  }

  updateParam(index: number, f: (p: ShaderParam) => void): void {
    if (index < 0 || index >= this.params.length) {
      return;
    }
    f(this.params[index]);
    this.changed();
  }

  canSave(): boolean {
    return this.validationErrors.length === 0;
  }

  // ShaderPreset.withUniqueName
  withUniqueName(p: ShaderPreset): ShaderPreset {
    const names = this.presets.map((it: ShaderPreset) => it.name);
    if (names.indexOf(p.name) < 0) {
      return p;
    }
    let index = 1;
    let candidate = `${p.name} Copy`;
    while (names.indexOf(candidate) >= 0) {
      index++;
      candidate = `${p.name} Copy ${index}`;
    }
    return new ShaderPreset(p.version, candidate, p.params, p.shader);
  }

  savePreset(): void {
    const d = this.draft();
    const errors = validateDraft(d);
    this.validationErrors = errors;
    if (errors.length > 0) {
      return;
    }
    const preset = this.withUniqueName(draftToPreset(d));
    try {
      saveShaderPreset(preset);
      this.presets = shaderPresets();
      this.name = preset.name;
      this.registerChangesCleared();
      showConfetti();
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  readText(uri: string): string {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const st = fs.statSync(f.fd);
      const buf = new ArrayBuffer(st.size);
      fs.readSync(f.fd, buf);
      return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
    } finally {
      fs.closeSync(f);
    }
  }

  async importPreset(): Promise<void> {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    let uris: string[] = [];
    try {
      uris = await new picker.DocumentViewPicker(this.ctx()).select(opts);
    } catch (e) {
      return;
    }
    if (uris.length === 0) {
      return;
    }
    try {
      const preset = importShaderPreset(this.readText(uris[0]));
      this.presets = shaderPresets();
      this.editPreset(preset);
      showConfetti();
    } catch (e) {
      if (e instanceof ShaderParseException) {
        showFailureToast((e as ShaderParseException).localizedMessage());
      } else {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
      }
    }
  }

  async exportPreset(p: ShaderPreset): Promise<void> {
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = [`${p.name}.${SHADER_EXT}`];
    let uris: string[] = [];
    try {
      uris = await new picker.DocumentViewPicker(this.ctx()).save(opts);
    } catch (e) {
      return;
    }
    if (uris.length === 0) {
      return;
    }
    try {
      const data = new util.TextEncoder().encodeInto(toItShaderJson(p));
      const f = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, bytesBuffer(data));
      fs.closeSync(f);
      // parseFileSaveResult: the document picker gives no folder name -> "Saved to  folder"
      toasts.showToast({ message: tr('saved_to_without_filename', '') });
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  async sharePreset(p: ShaderPreset): Promise<void> {
    try {
      const data = new util.TextEncoder().encodeInto(toItShaderJson(p));
      const uri = writeCache(this.ctx(), `${sanitizedFileName(p.name)}.${SHADER_EXT}`, bytesBuffer(data));
      await shareUris(this.ctx(), [uri], 'application/octet-stream');
      showConfetti();
    } catch (e) {
    }
  }

  deletePreset(p: ShaderPreset): void {
    deleteShaderPreset(p);
    this.presets = shaderPresets();
    if (this.presets.length === 0) {
      this.showLibrary = false;
    }
  }

  // ------------------------------------------------------------------------------------------------ preview

  // setFilterPreviewModel: "0" / "1" = the bundled pictures, else the picked image (also the filters' preview)
  async setPreviewModel(model: string, store: boolean): Promise<void> {
    try {
      let url: string;
      let pm: image.PixelMap;
      let key = model;
      if (model === '0' || model === '1') {
        const bytes = await this.ctx().resourceManager.getMediaContent(model === '0' ?
          $r('app.media.filter_preview_source').id : $r('app.media.filter_preview_source_3').id);
        const src = image.createImageSource(bytesBuffer(bytes));
        pm = await src.createPixelMap({ editable: true });
        src.release();
        url = dataUrlOf(bytes, 'image/webp');
      } else {
        const li = await loadImage(model);
        pm = li.pixelMap!;
        const k = PREVIEW_MAX / Math.max(1, Math.max(li.width, li.height));
        if (k < 1) {
          await pm.scale(k, k);
        }
        const data = await encode(pm, 'image/png', 100);
        url = dataUrlOf(new Uint8Array(data), 'image/png');
        key = `${model}:${Date.now()}`;
      }
      const size = pm.getImageInfoSync().size;
      this.renderer.setImage(key, url);
      this.original = pm;
      this.aspect = size.width / Math.max(1, size.height);
      this.previewModel = model;
      this.preview = undefined;
      this.scheduleRender(true);
      if (store) {
        const stored = model === '0' || model === '1' ? model : await savePickedPreview(model);
        appSettings.put('FILTER_PREVIEW_MODEL', stored);
        appSettings.put('CAN_SET_DYNAMIC_FILTER_PREVIEW', false);
      }
    } catch (e) {
    }
  }

  async pickPreviewImage(): Promise<void> {
    const res = await pickImages(1);
    if (res.length > 0) {
      await this.setPreviewModel(res[0], true);
    }
  }

  // getPreviewTransformations: nothing while there are errors besides a blank name or the body is blank
  previewShader(): string {
    const haveErrors = this.validationErrors.some((e: ShaderValidationError) => e.kind !== 'blank_name');
    if (haveErrors || this.shaderSource.trim().length === 0) {
      return '';
    }
    return draftToPreset(this.draft()).shader;
  }

  scheduleRender(now: boolean = false): void {
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
    }
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      this.renderTimer = -1;
      const shader = this.previewShader();
      if (shader.length === 0) {
        this.preview = undefined;
        this.renderFailed = false;
        return;
      }
      try {
        const pm = await this.renderer.render(shader, uniformsOf(this.params));
        if (id === this.renderId) {
          this.preview = pm;
        }
      } catch (e) {
        // a shader GPUImage cannot compile renders nothing: the transformation gives a black picture
        if (id === this.renderId) {
          this.preview = undefined;
          this.renderFailed = true;
        }
        return;
      }
      if (id === this.renderId) {
        this.renderFailed = false;
      }
    }, now ? 0 : 150);
  }

  goBack(): void {
    if (this.haveChanges) {
      this.showExit = true;
    } else {
      AppNav.forceBack();
    }
  }

  // --------------------------------------------------------------------------------------------------- pieces

  @Builder
  Preview() {
    if (this.original !== undefined) {
      Column() {
        if (this.renderFailed) {
          Column().width('100%').height('100%').borderRadius(8).backgroundColor(Color.Black)
        } else {
          // Picture: the transparency checker under the (possibly transparent) result
          Stack() {
            TransparencyChecker({ cell: 10 }).width('100%').height('100%')
            Image(this.preview ?? this.original)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Fill)
          }
          .width('100%')
          .height('100%')
          .borderRadius(8)
          .clip(true)
        }
      }
      .height('100%')
      .aspectRatio(this.aspect)
      .padding(4)
      .borderRadius(12)
      .backgroundColor(this.colors.surfaceContainerLow)
    }
  }

  // ShaderPreviewSourceSelector: ImageSelector (Preview Image) | 1 / 2
  @Builder
  PreviewSourceSelector() {
    Row({ space: 4 }) {
      Row() {
        Stack() {
          if (this.original !== undefined) {
            Image(this.original).width('100%').height('100%').objectFit(ImageFit.Cover)
          }
        }
        .width(48)
        .height(48)
        .borderRadius(16)
        .clip(true)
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
          .margin({ right: 8 })
      }
      .layoutWeight(1)
      .height('100%')
      .padding(16)
      .borderRadius({ topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 })
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
      .onClick(() => {
        this.pickPreviewImage();
      })

      Column({ space: 4 }) {
        ForEach([0, 1], (i: number) => {
          Stack() {
            Text(`${i + 1}`)
              .fontSize(16)
              .fontColor(this.previewModel === `${i}` ? this.colors.onSecondary : this.colors.onSecondaryContainer)
          }
          .layoutWeight(1)
          .padding({ left: 12, right: 12 })
          .borderRadius(i === 0 ? { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 4 } :
            { topLeft: 4, bottomLeft: 4, topRight: 4, bottomRight: 16 })
          .backgroundColor(this.previewModel === `${i}` ? this.colors.secondary : this.colors.secondaryContainer)
          .onClick(() => {
            this.setPreviewModel(`${i}`, true);
          })
        }, (i: number) => `${i}`)
      }
      .height('100%')
    }
    .width('100%')
    .height(80)
  }

  // ShaderPresetEditor
  @Builder
  PresetEditor() {
    Column({ space: 8 }) {
      Row() {
        IconBox({ name: 'Rounded.EvShadow' })
        Text(tr('shader'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 12 })
      }
      .width('100%')
      .margin({ bottom: 8 })

      RoundedField({
        value: this.name,
        label: tr('name'),
        onText: (v: string) => {
          this.name = v;
          this.changed();
        }
      })
      Column() {
        RoundedField({
          value: this.shaderSource,
          hint: tr('shader_main_body_info'),
          code: true,
          singleLine: false,
          onText: (v: string) => {
            this.shaderSource = v;
            this.changed();
          }
        })
        if (this.validationErrors.length > 0) {
          Text(this.validationErrors.map((e: ShaderValidationError) => e.message()).join('\n'))
            .fontSize(12)
            .fontColor(this.colors.error)
            .width('100%')
            .padding({ left: 16, right: 16, top: 4 })
        }
      }
      .width('100%')

      // ExpandableItem(shader_helper_code) on the surface colour
      Column() {
        Row() {
          Text(tr('shader_helper_code'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
          AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
            .rotate({ angle: this.helperExpanded ? 180 : 0 })
            .animation({ duration: motion(300) })
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 20, bottom: 20 })
        .onClick(() => {
          this.helperExpanded = !this.helperExpanded;
        })

        if (this.helperExpanded) {
          Column() {
            RoundedField({
              value: this.helperSource,
              hint: tr('shader_helper_code_info'),
              code: true,
              singleLine: false,
              onText: (v: string) => {
                this.helperSource = v;
                this.changed();
              }
            })
          }
          .padding({ left: 8, right: 8, bottom: 8 })
        }
      }
      .width('100%')
      .borderRadius(20)
      .backgroundColor(this.colors.surface)
    }
    .width('100%')
    .padding(20)
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  // ShaderParamsEditor
  @Builder
  ParamsEditor() {
    Column({ space: 4 }) {
      Row() {
        IconBox({ name: 'Rounded.HashTag' })
        Column() {
          Text(tr('params')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(this.params.length === 0 ? tr('shader_no_parameters') : tr('shader_params_count', this.params.length))
            .fontSize(12)
            .fontColor(this.colors.onSurface)
            .opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSecondaryContainer })
        }
        .width(40)
        .height(40)
        .backgroundColor(this.colors.secondaryContainer)
        .accessibilityText(tr('add'))
        .onClick(() => this.addParam())
      }
      .width('100%')
      .padding(16)
      .borderRadius(this.params.length === 0 ? 20 : R_TOP)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
      .onClick(() => this.addParam())

      ForEach(this.params, (p: ShaderParam, i: number) => {
        this.ParamEditor(p, i)
      }, (p: ShaderParam, i: number) => `${p.id}:${i}:${this.params.length}`)
    }
    .width('100%')
  }

  @Builder
  ParamEditor(p: ShaderParam, index: number) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column() {
          RoundedField({
            value: p.name,
            label: tr('name'),
            onText: (v: string) => this.updateParam(index, (q: ShaderParam) => {
              q.name = v;
            })
          })
        }
        .layoutWeight(1)

        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Delete', color: this.colors.onErrorContainer })
        }
        .width(40)
        .height(40)
        .backgroundColor(this.colors.errorContainer)
        .accessibilityText(tr('delete'))
        .onClick(() => this.removeParam(index))
      }
      .width('100%')

      ButtonGroup({
        entries: PARAM_SERIAL,
        selected: p.type,
        scrollable: false,
        inactiveColor: this.colors.surfaceContainerHigh,
        noPadding: true,
        onSelect: (t: number) => this.updateParam(index, (q: ShaderParam) => {
          q.type = t;
          q.defaultValue = defaultValueOf(t);
          q.minValue = undefined;
          q.maxValue = undefined;
        })
      })

      Column({ space: 4 }) {
        this.ValueEditor(tr('default_value'), p, 0, index)
        if (p.type !== P_BOOL && p.type !== P_COLOR) {
          this.ValueEditor(tr('min'), p, 1, index)
          this.ValueEditor(tr('max'), p, 2, index)
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(byIndex(index + 1, this.params.length + 1))
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  // ShaderValueEditor: which = 0 default, 1 min, 2 max (the bounds can be switched off)
  @Builder
  ValueEditor(title: string, p: ShaderParam, which: number, index: number) {
    if (which > 0) {
      Column() {
        Row() {
          Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).layoutWeight(1)
          AppSwitch({
            checked: (which === 1 ? p.minValue : p.maxValue) !== undefined,
            interactive: true,
            onChange: () => this.toggleBound(index, which)
          })
        }
        .width('100%')
        .onClick(() => this.toggleBound(index, which))

        if ((which === 1 ? p.minValue : p.maxValue) !== undefined) {
          Column() {
            this.ValueContent(p, index, which)
          }
          .width('100%')
          .padding({ top: 12 })
        }
      }
      .width('100%')
      .padding(16)
      .borderRadius(which === 2 ? R_BOTTOM : R_CENTER)
      .backgroundColor(this.colors.surface)
    } else if (p.defaultValue.type === P_BOOL) {
      Row() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).layoutWeight(1)
        AppSwitch({
          checked: p.defaultValue.x !== 0,
          interactive: true,
          onChange: () => this.updateParam(index, (q: ShaderParam) => {
            q.defaultValue = ShaderValue.bool(q.defaultValue.x === 0);
          })
        })
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor(this.colors.surface)
      .onClick(() => this.updateParam(index, (q: ShaderParam) => {
        q.defaultValue = ShaderValue.bool(q.defaultValue.x === 0);
      }))
    } else {
      Column({ space: 12 }) {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        this.ValueContent(p, index, 0)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(p.defaultValue.type === P_COLOR ? { top: 12, left: 12, right: 12, bottom: 8 } : 12)
      .borderRadius(p.type !== P_BOOL && p.type !== P_COLOR ? R_TOP : 16)
      .backgroundColor(this.colors.surface)
    }
  }

  toggleBound(index: number, which: number): void {
    this.updateParam(index, (q: ShaderParam) => {
      if (which === 1) {
        q.minValue = q.minValue === undefined ? defaultValueOf(q.type) : undefined;
      } else {
        q.maxValue = q.maxValue === undefined ? defaultValueOf(q.type) : undefined;
      }
    });
  }

  setValue(index: number, which: number, v: ShaderValue): void {
    this.updateParam(index, (q: ShaderParam) => {
      if (which === 0) {
        q.defaultValue = v;
      } else if (which === 1) {
        q.minValue = v;
      } else {
        q.maxValue = v;
      }
    });
  }

  paramValue(p: ShaderParam, which: number): ShaderValue {
    const v = which === 0 ? p.defaultValue : (which === 1 ? p.minValue : p.maxValue);
    return v ?? defaultValueOf(p.type);
  }

  // ShaderValueContent
  @Builder
  ValueContent(p: ShaderParam, index: number, which: number) {
    if (p.type === P_FLOAT || p.type === P_INT) {
      NumberField({
        param: p,
        which: which,
        onValue: (n: number) => this.setValue(index, which,
          p.type === P_INT ? ShaderValue.int(n) : ShaderValue.float(n))
      })
    } else if (p.type === P_COLOR) {
      ColorRowSelector({
        value: this.paramValue(p, which).argb(),
        allowAlpha: true,
        defaultColors: COLOR_LIST,
        onChange: (c: number) => this.setValue(index, which, ShaderValue.fromArgb(c))
      })
    } else if (p.type === P_VEC2) {
      Row({ space: 8 }) {
        Column() {
          NumberField({
            param: p,
            which: which,
            axis: 'x',
            label: 'X',
            onValue: (n: number) => this.setValue(index, which, ShaderValue.vec2(n, this.paramValue(p, which).y))
          })
        }
        .layoutWeight(1)

        Column() {
          NumberField({
            param: p,
            which: which,
            axis: 'y',
            label: 'Y',
            onValue: (n: number) => this.setValue(index, which, ShaderValue.vec2(this.paramValue(p, which).x, n))
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
  }

  // SavedShadersItem
  @Builder
  SavedShadersItem() {
    if (this.presets.length > 0) {
      Row() {
        IconBox({ name: 'Rounded.Code' })
        Column() {
          Text(tr('saved_shaders')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('shader_library_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
      }
      .width('100%')
      .padding(16)
      .borderRadius(Sh.sRadius(Sh.corner(20)))
      .border(Sh.sBorder(containerBorder(this.colors)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      .onClick(() => {
        this.showLibrary = true;
      })
    }
  }

  @Builder
  MenuAction(icon: string, title: string, radius: BorderRadiuses, container: string, content: string,
    action: () => void) {
    Button() {
      Row() {
        AppIcon({ name: icon, color: content })
        Text(title).fontColor(content).fontSize(14).fontWeight(FontWeight.Medium).margin({ left: 8 })
      }
    }
    .width('100%')
    .height(44)
    .borderRadius(radius)
    .backgroundColor(container)
    .onClick(action)
  }

  @Builder
  LibraryMenu(p: ShaderPreset) {
    Column({ space: 4 }) {
      this.MenuAction('Rounded.MiniEdit', tr('edit'), R_TOP, this.colors.primary, this.colors.onPrimary, () => {
        this.menuFor = '';
        this.editPreset(p);
        this.showLibrary = false;
      })
      this.MenuAction('Outlined.DownloadFile', tr('export'), R_CENTER,
        mixColors(this.colors.secondary, this.colors.primary, 0.8),
        mixColors(this.colors.onSecondary, this.colors.onPrimary, 0.8), () => {
          this.menuFor = '';
          this.exportPreset(p);
        })
      this.MenuAction('Outlined.Share', tr('share'), R_CENTER, this.colors.tertiary, this.colors.onTertiary, () => {
        this.menuFor = '';
        this.sharePreset(p);
      })
      this.MenuAction('Rounded.Delete', tr('delete'), R_BOTTOM, this.colors.error, this.colors.onError, () => {
        this.menuFor = '';
        this.deletePreset(p);
      })
    }
    .padding(8)
    .width(140)
  }

  // ShaderLibrary
  @Builder
  LibraryContent() {
    Column({ space: 4 }) {
      ForEach(this.presets, (p: ShaderPreset, i: number) => {
        Row() {
          Column() {
            Text(p.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
            Text(tr('shader_params_count', p.params.length)).fontSize(12).fontColor(this.colors.onSurface)
              .opacity(0.5).margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ right: 8 })

          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.MoreVert', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .bindMenu(this.menuFor === p.name, this.LibraryMenu(p), {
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
        .padding({ left: 16, right: 8, top: 12, bottom: 12 })
        .borderRadius(byIndex(i, this.presets.length))
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerHigh)
        .onClick(() => {
          this.editPreset(p);
          this.showLibrary = false;
        })
      }, (p: ShaderPreset) => p.name)
    }
    .width('100%')
    .padding(16)
  }

  @Builder
  BottomBar() {
    Row() {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.ImageReset', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('reset'))
      .onClick(() => {
        this.showReset = true;
      })

      Blank()
      Row() {
        AppIcon({
          name: 'Rounded.FileOpen',
          color: this.canSave() ? this.colors.onTertiaryContainer : this.colors.onPrimaryContainer
        })
      }
      // BottomButtonsBlock: next to the primary button the secondary one is a narrower tertiary pill
      .width(this.canSave() ? 42 : 56)
      .height(56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(this.canSave() ? 21 : 16)
      .backgroundColor(this.canSave() ? this.colors.tertiaryContainer : this.colors.primaryContainer)
      .shadow(fabShadow())
      .accessibilityText(tr('import_word'))
      .onClick(() => {
        this.importPreset();
      })

      if (this.canSave()) {
        Row() {
          AppIcon({ name: 'Rounded.Save', color: this.colors.onPrimaryContainer })
        }
        .width(56)
        .height(56)
        .margin({ left: 8 })
        .justifyContent(FlexAlign.Center)
        .borderRadius(Sh.sRadius(Sh.corner(16)))
        .backgroundColor(Sh.sBg(this.colors.primaryContainer))
        .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
        .shadow(Sh.sShadow(fabShadow()))
        .accessibilityText(tr('save'))
        .onClick(() => {
          this.savePreset();
        })
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  build() {
    Stack() {
      ShaderWebHost({ ctrl: this.renderer })
        .position({ x: 0, y: 0 })

      Column() {
        LargeTopBar({
          title: tr('shader_studio'),
          collapse: this.collapse,
          onBack: () => this.goBack()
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
            Column({ space: 12 }) {
              this.PreviewSourceSelector()
              this.PresetEditor()
              this.ParamsEditor()
              this.SavedShadersItem()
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

      if (this.showLibrary) {
        ModalSheet({
          titleIcon: 'Rounded.Code',
          title: tr('saved_shaders'),
          confirmText: tr('close'),
          onConfirm: () => {
            this.showLibrary = false;
          },
          onDismiss: () => {
            this.showLibrary = false;
          },
          content: () => {
            this.LibraryContent()
          }
        })
      }
      if (this.showReset) {
        AlertOverlay({
          icon: 'Rounded.ImageReset',
          title: tr('reset_shader'),
          text: tr('reset_shader_sub'),
          confirmText: tr('close'),
          dismissText: tr('reset'),
          onConfirm: () => {
            this.showReset = false;
          },
          onDismiss: () => {
            this.showReset = false;
          },
          onDismissButton: () => {
            this.showReset = false;
            this.createPreset();
            toasts.showToast({ message: tr('values_reset') });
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
    }
    .width('100%')
    .height('100%')
  }
}
