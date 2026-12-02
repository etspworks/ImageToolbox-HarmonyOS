import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { containerBorder, motion } from '../common/Container';
import { FilterInstance } from '../common/filters/FilterModel';
import {
  P_ARRAY, P_BOOL, P_COLOR, P_CURVES, P_ENUM, P_FILE, P_FLOAT, P_FONT, P_IMAGE, P_PALETTE, P_POINT, P_SECTION, P_SHADER,
  P_SKIP, P_TEXT, ParamSpec
} from '../common/filters/FilterSpecs';
import { ToneCurvesParams } from './ToneCurvesParams';
import { GRADIENT_PALETTES, GradientPalette } from '../common/Gradients';
import { cssColor } from '../common/ColorUtil';
import { ShaderFilterParams } from './ShaderFilterParams';
import { MarkupFontSelector } from '../tools/markup/MarkupEditSheet';
import { ImageSelector } from './ImageSelector';
import { AppIcon } from './AppIcon';
import { AppSwitch } from './AppSwitch';
import { AlertOverlay } from './AlertOverlay';
import { ButtonGroup } from './ButtonGroup';
import { ColorRowSelector } from './ColorRowSelector';
import { EnhancedSlider } from './EnhancedSlider';
import { EnhancedSliderItem, filterDecimal, trimTrailingZero } from './EnhancedSliderItem';
import { openUrl } from '../settings/SettingsActions';

// LENS_PROFILES_LINK (core/domain Constants: RES_HOST/tree/main/lens_profile)
const LENS_PROFILES_LINK = 'https://github.com/T8RIN/ImageToolboxRemoteResources/tree/main/lens_profile';

function roundTo(v: number, digits: number): number {
  const k = Math.pow(10, Math.max(0, digits));
  return Math.round(v * k) / k;
}

// Port of core/filters widget/FilterItem + FilterItemContent: MoreVert menu (remove, duplicate, hide/show,
// create template), the title (struck through and 50 % when hidden), the expand arrow for multi-value filters, the
// value text + value dialog for a single number; under it the value's controls (slider / titled sliders /
// switches / colour rows / button groups). Long press = onLongPress (reorder sheet).
@ComponentV2
export struct FilterItemView {
  @Param item: FilterInstance | undefined = undefined;
  @Param revision: number = 0;
  @Param previewOnly: boolean = false;
  @Param canHide: boolean = true;
  @Param showDragHandle: boolean = false;
  @Param bg: string = '';
  @Param radius: number = 28;
  @Event onChange: (values: number[]) => void = () => {
  };
  @Event onCommit: () => void = () => {
  };
  @Event onVisibility: (visible: boolean) => void = () => {
  };
  @Event onRemove: () => void = () => {
  };
  @Param hasDuplicate: boolean = false;
  @Param hasTemplate: boolean = false;
  @Event onDuplicate: () => void = () => {
  };
  @Event onCreateTemplate: () => void = () => {
  };
  @Event onLongPress: () => void = () => {
  };
  // SeamCarvingMaskItem (FiltersContentControls' additionalContent): only where the host can draw a mask
  @Param hasSeamMask: boolean = false;
  @Event onAddSeamMask: () => void = () => {
  };
  @Local showSeamMaskDelete: boolean = false;
  @Local expanded: boolean = true;
  @Local showMenu: boolean = false;
  @Local showDialog: boolean = false;
  @Local input: string = '';
  // FloatArrayItem's text (kept while typing; applied with Done or when the field loses focus)
  @Local arrayDraft: string = '';
  // a P_SECTION (ExpandableItem) open
  @Local sectionOpen: boolean = false;
  private initialValue: number = 0;
  private intTimer: number = -1;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.item !== undefined && this.item.values.length > 0) {
      this.initialValue = this.item.values[0];
    }
    const arr = this.item?.spec.params[0];
    if (arr !== undefined && arr.kind === P_ARRAY) {
      this.arrayDraft = this.arrayText(arr.min);
    }
  }

  // value.forEachIndexed { string += "$float, "; a new line after each row }.dropLast(3)
  arrayText(rows: number): string {
    let s = '';
    this.vals().forEach((v: number, i: number) => {
      s += `${Number.isInteger(v) ? v.toFixed(1) : String(v)}, `;
      if (i % rows === rows - 1) {
        s += '\n';
      }
    });
    return s.substring(0, Math.max(0, s.length - 3));
  }

  applyArray(): void {
    const spec = this.item?.spec;
    if (spec === undefined) {
      return;
    }
    // filter.newInstance().value, then each parsable number in order
    const m = spec.defaults.slice();
    this.arrayDraft.trim().split(',').forEach((t: string, i: number) => {
      const n = Number(t.trim());
      if (t.trim().length > 0 && !isNaN(n) && i < m.length) {
        m[i] = n;
      }
    });
    this.onChange(m);
    this.onCommit();
  }

  vals(): number[] {
    return this.item?.values ?? [];
  }

  setAt(i: number, v: number): void {
    const next = this.vals().slice();
    next[i] = v;
    this.onChange(next);
  }

  // a String / font value: onChange first (the undo snapshot), then the new text; the preview renders after this tick
  setStr(index: number, value: string): void {
    this.onChange(this.vals().slice());
    if (this.item !== undefined) {
      const s = this.item.strs.slice();
      s[index] = value;
      this.item.strs = s;
    }
    this.onCommit();
  }

  paramOrder(): number[] {
    const spec = this.item?.spec;
    if (spec === undefined) {
      return [];
    }
    return spec.displayOrder.length > 0 ? spec.displayOrder : spec.params.map((_: ParamSpec, i: number) => i);
  }

  // SeamCarvingMaskItem: "Add mask" button, or the removal switch + the mask row (preview, "Mask", remove with dialog)
  @Builder
  SeamMaskItem() {
    if ((this.item?.strs[0] ?? '').length === 0) {
      Row({ space: 8 }) {
        AppIcon({ name: 'Outlined.Texture', color: this.colors.onErrorContainer })
        Text(tr('add_mask'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onErrorContainer)
      }
      .width('calc(100% - 16vp)')
      .height(48)
      .justifyContent(FlexAlign.Center)
      .margin({ left: 8, right: 8, bottom: 8 })
      .borderRadius(24)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.5))
      .onClick(() => this.onAddSeamMask())
    } else {
      Row() {
        Column({ space: 2 }) {
          Text(tr('seam_carving_mask_as_removal'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(tr('seam_carving_mask_as_removal_sub'))
            .fontSize(12)
            .fontColor(this.colors.onSurfaceVariant)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 8 })
        AppSwitch({
          checked: (this.vals()[3] ?? 0) > 0.5,
          interactive: true,
          onChange: () => {
            this.setAt(3, (this.vals()[3] ?? 0) > 0.5 ? 0 : 1);
            this.onCommit();
          }
        })
      }
      .width('calc(100% - 16vp)')
      .padding(16)
      .margin({ left: 8, right: 8, bottom: 8 })
      .borderRadius(28)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)

      Row() {
        Image(this.item?.strs[0] ?? '')
          .width(42)
          .height(42)
          .objectFit(ImageFit.Contain)
          .borderRadius(4)
          .border({ width: 1, color: this.colors.outlineVariant, radius: 4 })
          .margin({ left: 4 })
        Text(tr('mask'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 16 })
          .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('remove'))
        .onClick(() => {
          this.showSeamMaskDelete = true;
        })
      }
      .width('calc(100% - 16vp)')
      .padding(8)
      .margin({ left: 8, right: 8, bottom: 8 })
      .borderRadius(28)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.5))
      .bindContentCover($$this.showSeamMaskDelete, this.SeamMaskDeleteDialog(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
    }
  }

  @Builder
  SeamMaskDeleteDialog() {
    AlertOverlay({
      icon: 'Outlined.Delete',
      title: tr('delete_mask'),
      text: tr('delete_mask_warn'),
      confirmText: tr('cancel'),
      dismissText: tr('delete'),
      onConfirm: () => {
        this.showSeamMaskDelete = false;
      },
      onDismiss: () => {
        this.showSeamMaskDelete = false;
      },
      onDismissButton: () => {
        this.showSeamMaskDelete = false;
        // removeSeamCarvingMask: no mask, useMaskAsRemoval off
        const next = this.vals().slice();
        next[3] = 0;
        this.onChange(next);
        if (this.item !== undefined) {
          this.item.strs = [''];
        }
        this.onCommit();
      }
    })
  }

  // a shown slider of a switch group inside a section (NTSC)
  groupChild(i: number): boolean {
    const spec = this.item?.spec;
    const p = spec?.params[i];
    if (spec === undefined || p === undefined || !p.inSection || p.visibleIf < 0 || !this.sectionOpen) {
      return false;
    }
    return spec.params[p.visibleIf]?.kind === P_BOOL && (this.vals()[p.visibleIf] ?? 0) >= 0.5;
  }

  single(): boolean {
    return this.item !== undefined && (this.item.spec.isSingleFloat() || this.item.spec.isSimple());
  }

  canTemplate(): boolean {
    return this.hasTemplate && this.item !== undefined && this.item.spec.canUseTemplate;
  }

  submitDialog(): void {
    const p = parseFloat(this.input);
    if (this.item === undefined || isNaN(p) || !isFinite(p)) {
      return;
    }
    const ps = this.item.spec.params[0];
    this.showDialog = false;
    this.setAt(0, roundTo(Math.max(ps.min, Math.min(ps.max, p)), ps.roundTo));
    this.onCommit();
  }

  @Builder
  MenuButton(icon: string, text: string, bg: string, fg: string, radius: BorderRadiuses, action: () => void) {
    Row() {
      AppIcon({ name: icon, color: fg })
      Text(text).fontSize(14).fontWeight(FontWeight.Medium).fontColor(fg).margin({ left: 8 })
    }
    .width('100%')
    .height(40)
    .padding({ left: 16, right: 20 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(radius)
    .backgroundColor(bg)
    .onClick(() => {
      this.showMenu = false;
      action();
    })
  }

  @Builder
  Menu() {
    Column({ space: 4 }) {
      this.MenuButton('Outlined.RemoveCircle', tr('remove'), this.colors.secondary, this.colors.onSecondary,
        { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 }, () => this.onRemove())
      if (this.hasDuplicate) {
        this.MenuButton('Rounded.ContentCopy', tr('duplicate'),
          // secondary.blend(primary) / onSecondary.blend(onPrimary), fraction 0.2
          mixColors(this.colors.secondary, this.colors.primary, 0.8),
          mixColors(this.colors.onSecondary, this.colors.onPrimary, 0.8),
          { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 }, () => this.onDuplicate())
      }
      this.MenuButton((this.item?.visible ?? true) ? 'Rounded.VisibilityOff' : 'Rounded.Visibility',
        (this.item?.visible ?? true) ? tr('hide') : tr('show'), this.colors.primary, this.colors.onPrimary,
        this.canTemplate() ? { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 } :
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 },
        () => this.onVisibility(!(this.item?.visible ?? true)))
      if (this.canTemplate()) {
        this.MenuButton('Rounded.Extension', tr('create_template'), this.colors.tertiary, this.colors.onTertiary,
          { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 }, () => this.onCreateTemplate())
      }
    }
    // width(IntrinsicSize.Max) + 8 dp sides: as wide as the widest button (~182 dp in English)
    .width(198)
    .padding(8)
  }

  @Builder
  ValueChip() {
    Text(trimTrailingZero(roundTo(this.vals()[0] ?? 0, this.item?.spec.params[0]?.roundTo ?? 2)))
      .fontSize(14)
      .lineHeight(18)
      .fontColor(hexAlpha(this.colors.onSurface, 0.5))
      .maxLines(1)
      .padding({ left: 16, right: 16, top: 6, bottom: 6 })
      .border(containerBorder(this.colors))
      .borderRadius(16)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.25))
      .margin({ right: 12 })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 500 }).onAction(() => {
          if (!this.previewOnly) {
            this.setAt(0, this.initialValue);
            this.onCommit();
          }
        }),
        TapGesture().onAction(() => {
          if (!this.previewOnly) {
            this.input = trimTrailingZero(Math.round((this.vals()[0] ?? 0) * 1000) / 1000);
            this.showDialog = true;
          }
        })))
  }

  @Builder
  ValueDialog() {
    AlertOverlay({
      icon: 'Outlined.Counter',
      title: tr('value_in_range', trimTrailingZero(this.item?.spec.params[0]?.min ?? 0),
        trimTrailingZero(this.item?.spec.params[0]?.max ?? 1)),
      confirmText: tr('ok'),
      confirmTonal: true,
      onConfirm: () => this.submitDialog(),
      onDismiss: () => {
        this.showDialog = false;
      },
      content: () => {
        this.DialogInput()
      }
    })
  }

  @Builder
  DialogInput() {
    TextInput({ text: this.input })
      .type(InputType.NUMBER_DECIMAL)
      .textAlign(TextAlign.Center)
      .fontSize(16)
      .height(56)
      .borderRadius(20)
      .backgroundColor(Color.Transparent)
      .border({ width: 1, color: this.colors.outline })
      .defaultFocus(true)
      .selectAll(true)
      .onChange((t: string) => {
        this.input = filterDecimal(t);
      })
      .onSubmit(() => this.submitDialog())
  }

  @Builder
  PointField(label: string, index: number, radius: BorderRadiuses, min: number, max: number, isInt: boolean = false) {
    // RoundedTextField: the label stays above the value (ResizeImageField: whole numbers, empty for 0)
    Column() {
      Text(label)
        .fontSize(12)
        .fontColor(this.colors.onSurfaceVariant)
        .padding({ left: 16, top: 8 })
      TextInput({
        text: isInt ? ((this.vals()[index] ?? 0) > 0 ? `${Math.round(this.vals()[index])}` : '') :
        trimTrailingZero(this.vals()[index] ?? 0)
      })
        .type(isInt ? InputType.Number : InputType.NUMBER_DECIMAL)
        .height(40)
        .borderRadius(0)
        .enabled(!this.previewOnly)
        .backgroundColor(Color.Transparent)
        .onChange((t: string) => {
          if (isInt) {
            // IntegerSizeParamsItem: the size is applied 500 ms after the last change
            const n = t.trim().length === 0 ? 0 : parseInt(t, 10);
            clearTimeout(this.intTimer);
            this.intTimer = setTimeout(() => {
              if (!isNaN(n) && n >= min && n <= max && n !== (this.vals()[index] ?? 0)) {
                this.setAt(index, n);
                this.onCommit();
              }
            }, 500);
            return;
          }
          const n = parseFloat(t);
          // isValidCoordinate: a value outside the param's range is not taken
          if (!isNaN(n) && n >= min && n <= max && n !== (this.vals()[index] ?? 0)) {
            this.setAt(index, n);
            this.onCommit();
          }
        })
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    .height(64)
    .borderRadius(radius)
    .backgroundColor(this.colors.surfaceContainerHigh)
  }

  @Builder
  Param(p: ParamSpec, i: number) {
    if (p.kind === P_SKIP || (p.visibleIf >= 0 && (this.vals()[p.visibleIf] ?? 0) < 0.5) ||
      (p.inSection && !this.sectionOpen)) {
      // a point's second slot / a hidden dependent control / a closed section's content
    } else if (p.kind === P_SECTION) {
      // ExpandableItem { TitleItem(text, subtitle, icon) } + the expand arrow
      Row({ space: 16 }) {
        AppIcon({ name: p.options[1] ?? 'Rounded.Tune', color: this.colors.onSurface })
        Column({ space: 2 }) {
          Text(p.title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          Text(tr(p.options[0] ?? ''))
            .fontSize(12)
            .fontColor(this.colors.onSurfaceVariant)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
          .rotate({ angle: this.sectionOpen ? 180 : 0 })
          .animation({ duration: motion(200) })
      }
      .width('calc(100% - 16vp)')
      .padding(16)
      .margin({ left: 8, right: 8, top: 4, bottom: 4 })
      .borderRadius(20)
      .backgroundColor(this.colors.surfaceContainer)
      .onClick(() => {
        this.sectionOpen = !this.sectionOpen;
      })
    } else if (p.kind === P_ARRAY) {
      // FloatArrayItem: RoundedTextField (label "Float array of", multi-line, Done end icon), padding 16
      Row() {
        Column() {
          Text(tr('float_array_of'))
            .fontSize(12)
            .fontColor(this.colors.onSurfaceVariant)
            .padding({ left: 16, top: 8 })
          TextArea({ text: this.arrayDraft })
            .enabled(!this.previewOnly)
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .fontSize(16)
            .onChange((t: string) => {
              this.arrayDraft = t;
            })
            .onBlur(() => {
              this.applyArray();
            })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Done', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .enabled(!this.previewOnly)
        .margin({ right: 8 })
        .onClick(() => {
          this.applyArray();
        })
      }
      .width('calc(100% - 32vp)')
      .borderRadius(12)
      .backgroundColor(this.colors.surfaceContainerHigh)
      .margin(16)
    } else if (p.kind === P_POINT) {
      // CropOrPerspectiveParamsItem: TitleItem + X / Y RoundedTextFields (DistortPerspectiveParamsItem: "title (0–1)")
      Column() {
        // IntegerSize (ResizeImageField): no title, Width / Height labels (options)
        if (p.titleKey.length > 0) {
          Text(p.min === 0 && p.max === 1 ? `${p.title} (0–1)` : p.title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .padding({ left: 8, right: 8 })
        }
        Row({ space: 4 }) {
          this.PointField(p.options.length > 1 ? tr(p.options[0], '') : 'X', i,
            { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 }, p.min, p.max, p.isInt)
          this.PointField(p.options.length > 1 ? tr(p.options[1], '') : 'Y', i + 1,
            { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 }, p.min, p.max, p.isInt)
        }
        .padding(8)
      }
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 8, right: 8, top: 4 })
    } else if (p.kind === P_FLOAT && p.titleKey.length === 0) {
      // FloatItem: a bare slider
      EnhancedSlider({
        value: this.vals()[i] ?? 0,
        min: p.min,
        max: p.max,
        isEnabled: !this.previewOnly,
        containerColor: this.colors.surfaceContainer,
        onValue: (v: number) => this.setAt(i, roundTo(v, p.roundTo)),
        onFinished: () => this.onCommit()
      })
        .padding({ top: 12, left: 12, right: 12, bottom: 8 })
    } else if (p.kind === P_FLOAT) {
      EnhancedSliderItem({
        value: this.vals()[i] ?? 0,
        title: p.title,
        min: p.min,
        max: p.max,
        decimals: p.roundTo,
        isEnabled: !this.previewOnly,
        behaveAsContainer: false,
        containerColor: this.colors.surfaceContainer,
        onValue: (v: number) => this.setAt(i, roundTo(v, p.roundTo)),
        onFinished: () => this.onCommit()
      })
        .padding({ left: 8, right: 8 })
    } else if (p.kind === P_BOOL) {
      // PreferenceRowSwitch
      Row() {
        Column({ space: 2 }) {
          Text(p.title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
          // a subtitle (options[0])
          if (p.options.length > 0) {
            Text(tr(p.options[0]))
              .fontSize(12)
              .fontColor(this.colors.onSurfaceVariant)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 8 })
        AppSwitch({
          checked: (this.vals()[i] ?? 0) > 0.5,
          isEnabled: !this.previewOnly,
          interactive: true,
          onChange: () => {
            this.setAt(i, (this.vals()[i] ?? 0) > 0.5 ? 0 : 1);
            this.onCommit();
          }
        })
      }
      .width('100%')
      .padding(16)
      .margin({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(20)
      .backgroundColor(this.colors.surfaceContainer)
      .onClick(() => {
        if (!this.previewOnly) {
          this.setAt(i, (this.vals()[i] ?? 0) > 0.5 ? 0 : 1);
          this.onCommit();
        }
      })
    } else if (p.kind === P_COLOR) {
      ColorRowSelector({
        value: this.vals()[i] ?? 0,
        title: p.titleKey.length > 0 ? p.title : tr('color'),
        icon: '',
        onChange: (c: number) => {
          this.setAt(i, c);
          this.onCommit();
        }
      })
        .padding({ left: 16, right: 16, top: 8 })
        .enabled(!this.previewOnly)
    } else if (p.kind === P_IMAGE || p.kind === P_FILE) {
      // FloatImageModelPairItem's ImageSelector / FloatFileModelPairItem's FileSelector (padding 16, title = the
      // param's title, no subtitle)
      ImageSelector({
        value: this.item?.strs[p.strIndex] ?? '',
        title: p.titleKey.length > 0 ? p.title : tr(p.kind === P_FILE ? 'pick_file' : 'image'),
        isFile: p.kind === P_FILE,
        isEnabled: !this.previewOnly,
        onValueChange: (uri: string) => {
          // onChange first (the undo snapshot), then the new image; the preview renders after this tick
          this.onChange(this.vals().slice());
          if (this.item !== undefined) {
            const s = this.item.strs.slice();
            s[p.strIndex] = uri;
            this.item.strs = s;
          }
          this.onCommit();
        }
      })
        .padding(16)
    } else if (p.kind === P_TEXT) {
      // AsciiParamsItem gradient: RoundedTextField (distinct, no whitespace) + EnhancedButtonGroup of the presets
      Column({ space: 8 }) {
        TextInput({ text: this.item?.strs[p.strIndex] ?? '', placeholder: p.title })
          .fontSize(16)
          .height(56)
          .borderRadius(16)
          .enabled(!this.previewOnly)
          .backgroundColor(this.colors.surfaceContainerHigh)
          .onChange((t: string) => {
            const chars = Array.from(t).filter((c: string) => c.trim().length > 0);
            const v = chars.filter((c: string, k: number) => chars.indexOf(c) === k).join('');
            if (v !== (this.item?.strs[p.strIndex] ?? '')) {
              this.setStr(p.strIndex, v);
            }
          })
        ButtonGroup({
          title: '',
          entries: p.options,
          selected: p.options.indexOf(this.item?.strs[p.strIndex] ?? ''),
          isEnabled: !this.previewOnly,
          onSelect: (k: number) => this.setStr(p.strIndex, p.options[k])
        })
      }
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    } else if (p.kind === P_FONT) {
      MarkupFontSelector({
        value: this.item?.strs[p.strIndex] ?? '',
        onSelect: (key: string) => this.setStr(p.strIndex, key)
      })
        .padding({ left: 8, right: 8 })
        .enabled(!this.previewOnly)
    } else if (p.kind === P_SHADER) {
      ShaderFilterParams({
        presetJson: this.item?.strs[0] ?? '',
        valuesJson: this.item?.strs[1] ?? '',
        isEnabled: !this.previewOnly,
        onValue: (presetJson: string, valuesJson: string) => {
          this.onChange(this.vals().slice());
          if (this.item !== undefined) {
            this.item.strs = [presetJson, valuesJson];
          }
          this.onCommit();
        }
      })
    } else if (p.kind === P_CURVES) {
      ToneCurvesParams({
        text: this.item?.strs[p.strIndex] ?? '',
        isEnabled: !this.previewOnly,
        onValue: (text: string) => {
          this.onChange(this.vals().slice());
          if (this.item !== undefined) {
            const s = this.item.strs.slice();
            s[p.strIndex] = text;
            this.item.strs = s;
          }
          this.onCommit();
        }
      })
    } else if (p.kind === P_PALETTE) {
      // GradientPaletteSelector: the palettes as gradient swatches in a horizontal list
      List({ space: 2 }) {
        ForEach(GRADIENT_PALETTES, (pal: GradientPalette, k: number) => {
          ListItem() {
            Column({ space: 4 }) {
              Column()
                .width(64)
                .height(18)
                .borderRadius(4)
                .linearGradient({
                  angle: 90,
                  colors: pal.stops.map((c: number, n: number): [ResourceColor, number] =>
                  [cssColor(c), n / Math.max(1, pal.stops.length - 1)])
                })
              Text(pal.label)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor(Math.round(this.vals()[i] ?? 0) === k ? this.colors.onTertiaryContainer :
                this.colors.onSurface)
                .maxLines(1)
            }
            .padding(8)
            .borderRadius(k === 0 ? { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 } :
              (k === GRADIENT_PALETTES.length - 1 ? { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 } : 4))
            .backgroundColor(Math.round(this.vals()[i] ?? 0) === k ? this.colors.tertiaryContainer :
            this.colors.surfaceContainerHigh)
            .onClick(() => {
              if (!this.previewOnly) {
                this.setAt(i, k);
                this.onCommit();
              }
            })
          }
        }, (pal: GradientPalette) => pal.name)
      }
      .listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .height(64)
      .contentStartOffset(8)
      .contentEndOffset(8)
      .margin({ top: 8, bottom: 8 })
      .fadingEdge(true)
    } else if (p.kind === P_ENUM) {
      ButtonGroup({
        title: p.title,
        // '=text' is shown as is, 'key| suffix' = tr(key) + suffix (TransferFunc.translatedName)
        entries: p.options.map((k: string) => k.startsWith('=') ? k.substring(1) :
          (k.includes('|') ? tr(k.split('|')[0]) + k.split('|')[1] : tr(k))),
        selected: Math.round(this.vals()[i] ?? 0),
        isEnabled: !this.previewOnly,
        onSelect: (k: number) => {
          this.setAt(i, k);
          this.onCommit();
        }
      })
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    }
  }

  build() {
    Row() {
      Column() {
        Row() {
          if (!this.previewOnly) {
            if (this.canHide) {
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Rounded.MoreVert', color: this.colors.onSurface })
              }
              .width(40)
              .height(40)
              .margin({ left: 4 })
              .backgroundColor(Color.Transparent)
              .bindMenu(this.showMenu, this.Menu(), {
                // EnhancedDropdownMenu(shape = ShapeDefaults.large): surfaceContainerHigh, no blur
                backgroundColor: this.colors.surfaceContainerHigh,
                backgroundBlurStyle: BlurStyle.NONE,
                placement: Placement.BottomLeft,
                onDisappear: () => {
                  this.showMenu = false;
                }
              })
              .onClick(() => {
                this.showMenu = true;
              })
            } else {
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onSurface })
              }
              .width(40)
              .height(40)
              .margin({ left: 4 })
              .backgroundColor(Color.Transparent)
              .onClick(() => this.onRemove())
            }
          }
          Text(this.item?.spec.title ?? '')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.colors.onSurface)
            .opacity((this.item?.visible ?? true) ? 1 : 0.5)
            .decoration({ type: (this.item?.visible ?? true) ? TextDecorationType.None : TextDecorationType.LineThrough })
            .padding({ top: 8, bottom: 8, left: 16, right: 8 })
            .layoutWeight(1)
          if (!this.single() && !this.previewOnly) {
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
                .rotate({ angle: this.expanded ? 180 : 0 })
                .animation({ duration: motion(200) })
            }
            .width(40)
            .height(40)
            .margin({ right: 4 })
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.expanded = !this.expanded;
            })
          }
          if (this.item !== undefined && this.item.spec.isSingleFloat()) {
            this.ValueChip()
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 48 })

        if (this.item !== undefined && (this.expanded || this.single() || this.previewOnly)) {
          Column() {
            ForEach(this.paramOrder(), (i: number) => {
              if (this.groupChild(i)) {
                // NtscToggleGroup: the switch's sliders sit in surfaceContainerLow tiles under it
                Column() {
                  this.Param(this.item!.spec.params[i], i)
                }
                .margin({ left: 12, right: 12, bottom: 4 })
                .borderRadius(16)
                .backgroundColor(this.colors.surfaceContainerLow)
              } else {
                this.Param(this.item!.spec.params[i], i)
              }
            }, (i: number) => `${this.item?.uid}_${i}_${this.revision}`)
          }
          .width('100%')
          .padding({ bottom: this.item.spec.isSimple() ? 0 : 4 })
          if (this.item.spec.id === 'SeamCarving' && !this.previewOnly && this.hasSeamMask) {
            this.SeamMaskItem()
          }
          if (this.item.spec.id === 'LensCorrection') {
            // FloatFileModelPairItem: "Download ready lens profiles" (secondary EnhancedButton, Github icon, 44 vp)
            Button() {
              Row({ space: 8 }) {
                AppIcon({ name: 'Rounded.Github', color: this.colors.onSecondary })
                Text(tr('download_ready_lens_profiles'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSecondary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .padding({ left: 16, right: 16 })
            }
            .width('calc(100% - 32vp)')
            .height(44)
            .margin({ left: 16, right: 16, bottom: 16 })
            .backgroundColor(this.colors.secondary)
            .onClick(() => {
              openUrl(LENS_PROFILES_LINK);
            })
          }
        }
      }
      .layoutWeight(1)
      .opacity(this.previewOnly ? 0.5 : 1)
      .hitTestBehavior(this.previewOnly ? HitTestMode.None : HitTestMode.Default)

      if (this.showDragHandle) {
        Column().width(1).height(this.item?.spec.isSimple() ? 32 : 64).backgroundColor(this.colors.outlineVariant)
        AppIcon({ name: 'Rounded.DragHandle', color: this.colors.onSurface }).margin({ left: 20, right: 20 })
      }
    }
    .width('100%')
    .borderRadius(this.radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.bg.length > 0 ? this.bg : this.colors.surface)
    .gesture(LongPressGesture({ duration: 500 }).onAction(() => this.onLongPress()))
    // preview-only items (reorder sheet) leave the long press to the List's item drag
    .onGestureJudgeBegin((_g: GestureInfo, _e: BaseGestureEvent) => this.previewOnly ? GestureJudgeResult.REJECT :
      GestureJudgeResult.CONTINUE)
    .bindContentCover($$this.showDialog, this.ValueDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
