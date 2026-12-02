// Port of feature/markup-layers EditLayerSheet, DropShadowSection, ShapeLayerParamsSelector and the text part
// shared with the settings' MarkupLayerTextDefaultsSettingItem.
import { appSettings } from '../../common/Settings';
import { motion } from '../../common/Container';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import { AppIcon } from '../../components/AppIcon';
import { IconBox } from '../../components/IconBox';
import { AppSwitch } from '../../components/AppSwitch';
import { EnhancedSliderItem } from '../../components/EnhancedSliderItem';
import { ColorRowSelector } from '../../components/ColorRowSelector';
import { DataSelector } from '../../components/DataSelector';
import { ModalSheet } from '../../components/ModalSheet';
import { TransparencyChecker } from '../../components/Checker';
import { customFonts, defaultFonts, FontEntry } from '../../common/AppFont';
import { showConfetti } from '../../common/Confetti';
import { emojiUri } from '../../common/Emoji';
import { BLEND_NAMES, blendSelectorEntries } from '../../common/Blending';
import {
  DECORATION_ICONS, DropShadow, inverseByLuma, LayerType, LT_IMAGE, LT_SHAPE, LT_STICKER, LT_TEXT, MarkupLayer,
  Outline, SHAPE_KIND_ICONS, SHAPE_KIND_TITLES, ShapeMode, TextGeometry, withPreferredGeometry
} from '../../common/markup/MarkupModel';
import { stickerRawPath } from './MarkupPictures';

export const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
export const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
export const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };
export const R_LARGE: BorderRadiuses = { topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20 };

function round2(v: number): number {
  return Math.round(v * 100) / 100;
}

// PreferenceRowSwitch (with an optional additionalContent below)
@ComponentV2
export struct SwitchCard {
  @Param icon: string = '';
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param checked: boolean = false;
  @Param radius: BorderRadiuses = R_LARGE;
  @Param color: string = '';
  @Event onToggle: (v: boolean) => void = () => {
  };
  @BuilderParam extra: () => void = noExtra;
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Row() {
        if (this.icon.length > 0) {
          IconBox({ name: this.icon })
        }
        Column() {
          Text(this.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(12)
              .lineHeight(16)
              .fontColor(this.colors.onSurface)
              .opacity(0.5)
              .margin({ top: 2 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: this.icon.length > 0 ? 16 : 0, right: 8 })

        AppSwitch({ checked: this.checked, interactive: true, onChange: (v: boolean) => this.onToggle(v) })
      }
      .width('100%')
      .onClick(() => this.onToggle(!this.checked))

      this.extra()
    }
    .width('100%')
    .padding(16)
    .borderRadius(this.radius)
    .backgroundColor(this.color.length > 0 ? this.color : this.colors.surface)
  }
}

@Builder
function noExtra() {
}

// DropShadowSection
@ComponentV2
export struct DropShadowSection {
  @Param dropShadow: DropShadow | null = null;
  @Param radius: BorderRadiuses = R_LARGE;
  @Event onChange: (s: DropShadow | null) => void = () => {
  };
  @Event onChangeContinuously: (s: DropShadow) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  resolved(): DropShadow {
    return this.dropShadow !== null ? this.dropShadow : new DropShadow();
  }

  @Builder
  Extra() {
    if (this.dropShadow !== null) {
      Column({ space: 4 }) {
        Column() {
          ColorRowSelector({
            value: this.resolved().color,
            title: tr('shadow_color'),
            onChange: (c: number) => {
              const s = this.resolved().copy();
              s.color = c;
              this.onChange(s);
            }
          })
        }
        .borderRadius(R_TOP)
        .backgroundColor(this.colors.surfaceContainerLow)

        EnhancedSliderItem({
          value: this.resolved().blurRadius,
          title: tr('blur_radius'),
          min: 0,
          max: 100,
          decimals: 2,
          radius: R_CENTER,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            const s = this.resolved().copy();
            s.blurRadius = round2(v);
            this.onChangeContinuously(s);
          },
          onFinished: () => this.onFinished()
        })
        EnhancedSliderItem({
          value: this.resolved().offsetX,
          title: tr('offset_x'),
          min: -64,
          max: 64,
          decimals: 2,
          radius: R_CENTER,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            const s = this.resolved().copy();
            s.offsetX = round2(v);
            this.onChangeContinuously(s);
          },
          onFinished: () => this.onFinished()
        })
        EnhancedSliderItem({
          value: this.resolved().offsetY,
          title: tr('offset_y'),
          min: -64,
          max: 64,
          decimals: 2,
          radius: R_BOTTOM,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => {
            const s = this.resolved().copy();
            s.offsetY = round2(v);
            this.onChangeContinuously(s);
          },
          onFinished: () => this.onFinished()
        })
      }
      .margin({ top: 16 })
    }
  }

  build() {
    SwitchCard({
      icon: 'Outlined.Shadow',
      title: tr('add_shadow'),
      subtitle: tr('add_shadow_sub'),
      checked: this.dropShadow !== null,
      radius: this.radius,
      onToggle: (v: boolean) => this.onChange(v ? (this.dropShadow ?? new DropShadow()) : null),
      extra: () => {
        this.Extra()
      }
    })
  }
}

// FontSelector (title + count badge + expand; chips written in their font)
@ComponentV2
export struct MarkupFontSelector {
  @Param value: string = '';
  @Param radius: BorderRadiuses = R_TOP;
  @Event onSelect: (key: string) => void = () => {
  };
  @Local expanded: boolean = false;
  colors: ColorScheme = appSettings.colors;

  fonts(): FontEntry[] {
    return defaultFonts().concat(customFonts());
  }

  // null font = System
  isSelected(f: FontEntry): boolean {
    return this.value === f.key || (this.value.length === 0 && f.key === '0');
  }

  build() {
    Column() {
      Row() {
        IconBox({ name: 'Rounded.TextFields' })
        Text(tr('font'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 16 })
        Text(`${this.fonts().length}`)
          .fontSize(11)
          .fontColor(this.colors.onTertiary)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(8)
          .backgroundColor(this.colors.tertiary)
          .margin({ left: 2, bottom: 12 })
          .onClick(() => showConfetti())
        Blank()
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .rotate({ angle: this.expanded ? 180 : 0 })
        .animation({ duration: motion(200) })
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.expanded = !this.expanded;
        })
      }
      .width('100%')
      .padding({ left: 12, top: 12, right: 4 })

      Scroll() {
        Flex({ direction: FlexDirection.Column, wrap: FlexWrap.Wrap }) {
          ForEach(this.fonts(), (f: FontEntry) => {
            Text(f.name.length > 0 ? f.name : tr('system'))
              .fontFamily(f.family())
              .fontSize(14)
              .maxLines(1)
              .height(36)
              .padding({ left: 12, right: 12 })
              .margin(4)
              .borderRadius(10)
              .fontColor(this.isSelected(f) ? this.colors.onSecondary : this.colors.onSurface)
              .backgroundColor(this.isSelected(f) ? this.colors.secondary : this.colors.surfaceContainerHigh)
              .onClick(() => this.onSelect(f.key === '0' ? '' : f.key))
          }, (f: FontEntry) => `${f.key}-${this.isSelected(f)}`)
        }
        .height(this.expanded ? 132 : 44)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .height(this.expanded ? 140 : 52)
      .animation({ duration: motion(200) })
      .padding({ left: 4, right: 4 })
    }
    .borderRadius(this.radius)
    .backgroundColor(this.colors.surface)
  }
}

// alignment button group with icons
@ComponentV2
struct AlignmentGroup {
  @Param value: number = 0;
  @Param radius: BorderRadiuses = R_BOTTOM;
  @Event onSelect: (i: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Text(tr('alignment'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ top: 12, bottom: 8 })
      Row({ space: 2 }) {
        ForEach([0, 1, 2], (i: number) => {
          Row() {
            AppIcon({
              name: i === 0 ? 'Rounded.FormatAlignLeft' : (i === 1 ? 'Rounded.FormatAlignCenter' :
                'Rounded.FormatAlignRight'),
              color: i === this.value ? this.colors.onSecondaryContainer : this.colors.onSurface
            })
          }
          .layoutWeight(1)
          .height(48)
          .justifyContent(FlexAlign.Center)
          .borderRadius(i === this.value ? 24 : {
            topLeft: i === 0 ? 24 : 8, bottomLeft: i === 0 ? 24 : 8,
            topRight: i === 2 ? 24 : 8, bottomRight: i === 2 ? 24 : 8
          })
          .backgroundColor(i === this.value ? this.colors.secondaryContainer : this.colors.surfaceContainerHigh)
          .animation({ duration: motion(200) })
          .onClick(() => this.onSelect(i))
        }, (i: number) => `${i}-${i === this.value}`)
      }
      .width('100%')
      .padding({ left: 8, right: 8, bottom: 8 })
    }
    .width('100%')
    .borderRadius(this.radius)
    .backgroundColor(this.colors.surface)
  }
}

// the text part of EditLayerSheet (also MarkupLayerTextDefaultsSettingItem, without the text field)
@ComponentV2
export struct TextTypeSection {
  @Param type: LayerType = new LayerType(LT_TEXT);
  @Param withTextField: boolean = true;
  @Event onChange: (t: LayerType, commit: boolean) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  edit(fn: (t: LayerType) => void, commit: boolean = true): void {
    const t = this.type.copy();
    fn(t);
    this.onChange(t, commit);
  }

  @Builder
  GeometryExtra() {
    if (this.type.geometry !== null) {
      Column({ space: 4 }) {
        EnhancedSliderItem({
          value: this.type.geometry.scaleX,
          title: tr('scale_x'),
          min: 0.25,
          max: 3,
          decimals: 2,
          radius: R_TOP,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => this.edit((t: LayerType) => {
            t.geometry!.scaleX = round2(v);
          }, false),
          onFinished: () => this.onFinished()
        })
        EnhancedSliderItem({
          value: this.type.geometry.skewX,
          title: tr('skew_x'),
          min: -1.5,
          max: 1.5,
          decimals: 2,
          radius: R_BOTTOM,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => this.edit((t: LayerType) => {
            t.geometry!.skewX = round2(v);
          }, false),
          onFinished: () => this.onFinished()
        })
      }
      .margin({ top: 16 })
    }
  }

  @Builder
  OutlineExtra() {
    if (this.type.outline !== null) {
      Column({ space: 4 }) {
        Column() {
          ColorRowSelector({
            value: this.type.outline.color,
            title: tr('outline_color'),
            icon: 'Outlined.BorderColor',
            onChange: (c: number) => this.edit((t: LayerType) => {
              t.outline!.color = c;
            })
          })
        }
        .borderRadius(R_TOP)
        .backgroundColor(this.colors.surfaceContainerLow)

        EnhancedSliderItem({
          value: this.type.outline.width,
          title: tr('outline_size'),
          min: 0.01,
          max: 10,
          decimals: 2,
          radius: R_BOTTOM,
          containerColor: this.colors.surfaceContainerLow,
          onValue: (v: number) => this.edit((t: LayerType) => {
            t.outline!.width = round2(v);
          }, false),
          onFinished: () => this.onFinished()
        })
      }
      .margin({ top: 16 })
    }
  }

  build() {
    Column({ space: 4 }) {
      if (this.withTextField) {
        Column() {
          TextArea({ text: this.type.text, placeholder: tr('text') })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .backgroundColor(this.colors.surfaceContainerHighest)
            .borderRadius(16)
            .border({ width: 1, color: this.colors.outline })
            .onChange((v: string) => {
              if (v !== this.type.text) {
                this.edit((t: LayerType) => {
                  t.text = v;
                });
              }
            })
        }
        .padding(8)
        .borderRadius(R_TOP)
        .backgroundColor(this.colors.surface)
      }
      AlignmentGroup({
        value: this.type.alignment,
        radius: this.withTextField ? R_BOTTOM : R_LARGE,
        onSelect: (i: number) => this.edit((t: LayerType) => {
          t.alignment = i;
        })
      })
      MarkupFontSelector({
        value: this.type.font,
        onSelect: (k: string) => this.edit((t: LayerType) => {
          t.font = k;
        })
      })
        .margin({ top: 4 })
      EnhancedSliderItem({
        value: this.type.size,
        title: tr('font_scale'),
        min: 0.01,
        max: 1,
        decimals: 2,
        radius: R_CENTER,
        containerColor: this.colors.surface,
        onValue: (v: number) => this.edit((t: LayerType) => {
          t.size = round2(v);
        }, false),
        onFinished: () => this.onFinished()
      })
      Column() {
        ColorRowSelector({
          value: this.type.backgroundColor,
          title: tr('background_color'),
          icon: 'Outlined.BackgroundColor',
          onChange: (c: number) => this.edit((t: LayerType) => {
            t.backgroundColor = c;
          })
        })
      }
      .borderRadius(R_CENTER)
      .backgroundColor(this.colors.surface)

      Column() {
        ColorRowSelector({
          value: this.type.color,
          title: tr('text_color'),
          onChange: (c: number) => this.edit((t: LayerType) => {
            t.color = c;
          })
        })
      }
      .borderRadius(R_CENTER)
      .backgroundColor(this.colors.surface)

      SwitchCard({
        icon: 'Outlined.SkewMore',
        title: tr('text_geometry'),
        subtitle: tr('text_geometry_sub'),
        checked: this.type.geometry !== null,
        radius: R_CENTER,
        onToggle: (v: boolean) => this.edit((t: LayerType) => {
          t.geometry = v ? (t.geometry ?? new TextGeometry()) : null;
        }),
        extra: () => {
          this.GeometryExtra()
        }
      })
      DropShadowSection({
        dropShadow: this.type.shadow,
        radius: R_CENTER,
        onChange: (s: DropShadow | null) => this.edit((t: LayerType) => {
          t.shadow = s;
        }),
        onChangeContinuously: (s: DropShadow) => this.edit((t: LayerType) => {
          t.shadow = s;
        }, false),
        onFinished: () => this.onFinished()
      })
      SwitchCard({
        icon: 'Rounded.BorderStyle',
        title: tr('add_outline'),
        subtitle: tr('add_outline_sub'),
        checked: this.type.outline !== null,
        radius: R_BOTTOM,
        onToggle: (v: boolean) => this.edit((t: LayerType) => {
          t.outline = v ? (t.outline ?? new Outline(inverseByLuma(t.color), 4)) : null;
        }),
        extra: () => {
          this.OutlineExtra()
        }
      })
    }
    .width('100%')
  }
}

// ShapeLayerParamsSelector
@ComponentV2
struct ShapeSection {
  @Param type: LayerType = new LayerType(LT_SHAPE);
  @Event onChange: (t: LayerType, commit: boolean) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  edit(fn: (t: LayerType) => void, commit: boolean = true): void {
    const t = this.type.copy();
    fn(t);
    this.onChange(t, commit);
  }

  selectKind(kind: number): void {
    let mode = new ShapeMode(kind).withSavedStateFrom(this.type.shapeMode);
    if (mode.isOutlined() && mode.fillColor === null) {
      mode.fillColor = this.type.shapeMode.fillColorValue();
    }
    this.onChange(withPreferredGeometry(this.type, mode), true);
  }

  // value is a getter: a @Builder's plain arguments are copied once, so the slider would never see later edits
  @Builder
  Slider(value: () => number, title: string, min: number, max: number, steps: number, decimals: number,
    radius: BorderRadiuses, apply: (t: LayerType, v: number) => void) {
    EnhancedSliderItem({
      value: value(),
      title: title,
      min: min,
      max: max,
      steps: steps,
      decimals: decimals,
      radius: radius,
      containerColor: this.colors.surface,
      onValue: (v: number) => this.edit((t: LayerType) => apply(t, v), false),
      onFinished: () => this.onFinished()
    })
  }

  build() {
    Column({ space: 4 }) {
      // EnhancedButtonGroup of the 15 shapes
      Column() {
        Text(tr('shape'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding({ top: 12, bottom: 8 })
        Scroll() {
          Row({ space: 2 }) {
            ForEach(SHAPE_KIND_ICONS, (icon: string, i: number) => {
              Row() {
                AppIcon({ name: icon, color: this.colors.onSurface })
              }
              .width(56)
              .height(48)
              .justifyContent(FlexAlign.Center)
              .borderRadius(i === this.type.shapeMode.kind ? 24 : {
                topLeft: i === 0 ? 24 : 8, bottomLeft: i === 0 ? 24 : 8,
                topRight: i === SHAPE_KIND_ICONS.length - 1 ? 24 : 8,
                bottomRight: i === SHAPE_KIND_ICONS.length - 1 ? 24 : 8
              })
              .backgroundColor(i === this.type.shapeMode.kind ? this.colors.surfaceContainerHighest :
              this.colors.surfaceContainer)
              .onClick(() => this.selectKind(i))
            }, (icon: string, i: number) => `${i}-${i === this.type.shapeMode.kind}`)
          }
          .padding({ left: 8, right: 8, bottom: 8 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .borderRadius(R_LARGE)
      .backgroundColor(this.colors.surface)
      .margin({ bottom: 4 })

      // ShapeAppearanceSection
      Column() {
        ColorRowSelector({
          value: this.type.color,
          title: tr('color'),
          onChange: (c: number) => this.edit((t: LayerType) => {
            t.color = c;
          })
        })
      }
      .borderRadius(this.type.shapeMode.isOutlined() || this.type.shapeMode.usesStrokeWidth() ? R_TOP : R_LARGE)
      .backgroundColor(this.colors.surface)

      if (this.type.shapeMode.isOutlined()) {
        Column() {
          ColorRowSelector({
            value: this.type.shapeMode.fillColor ?? 0,
            nullable: true,
            isNull: this.type.shapeMode.fillColor === null,
            title: tr('fill_color'),
            icon: 'Rounded.FormatColorFill',
            allowAlpha: true,
            onChange: (c: number) => this.edit((t: LayerType) => {
              t.shapeMode.fillColor = c;
            }),
            onNullClick: () => this.edit((t: LayerType) => {
              t.shapeMode.fillColor = null;
            })
          })
        }
        .borderRadius(this.type.shapeMode.usesStrokeWidth() ? R_CENTER : R_BOTTOM)
        .backgroundColor(this.colors.surface)
      }
      if (this.type.shapeMode.usesStrokeWidth()) {
        this.Slider(() => this.type.strokeWidth, tr('line_width'), 1, 64, 0, 2, R_BOTTOM, (t: LayerType, v: number) => {
          t.strokeWidth = round2(v);
        })
      }
      // ShapeSizeSection
      Column({ space: 4 }) {
        this.Slider(() => this.type.widthRatio,tr('width', '').trim(), 0.05, 0.5, 0, 2, R_TOP,
          (t: LayerType, v: number) => {
            t.widthRatio = round2(v);
          })
        this.Slider(() => this.type.heightRatio,tr('height', '').trim(), 0.05, 0.5, 0, 2, R_BOTTOM,
          (t: LayerType, v: number) => {
            t.heightRatio = round2(v);
          })
      }
      .margin({ top: 4 })

      // ShapeSpecificControls
      if (this.type.shapeMode.isArrow()) {
        Column({ space: 4 }) {
          this.Slider(() => this.type.shapeMode.sizeScale,tr('head_length_scale'), 0.5, 8, 0, 2, R_TOP,
            (t: LayerType, v: number) => {
              t.shapeMode.sizeScale = round2(v);
            })
          this.Slider(() => Math.max(0, this.type.shapeMode.angle - 90),tr('angle'), 0, 90, 0, 2, R_BOTTOM,
            (t: LayerType, v: number) => {
              t.shapeMode.angle = round2(v) + 90;
            })
        }
        .margin({ top: 4 })
      } else if (this.type.shapeMode.isRect()) {
        Column({ space: 4 }) {
          this.Slider(() => this.type.shapeMode.rotationDegrees, tr('angle'), 0, 360, 0, 0, R_TOP,
            (t: LayerType, v: number) => {
              t.shapeMode.rotationDegrees = Math.round(v);
            })
          this.Slider(() => this.type.shapeMode.cornerRadius,tr('radius'), 0, 0.5, 0, 2, R_BOTTOM,
            (t: LayerType, v: number) => {
              t.shapeMode.cornerRadius = round2(v);
            })
        }
        .margin({ top: 4 })
      } else if (this.type.shapeMode.isPolygon() || this.type.shapeMode.isStar()) {
        Column({ space: 4 }) {
          this.Slider(() => this.type.shapeMode.vertices,tr('vertices'), 3, 24, 20, 0, R_TOP, (t: LayerType, v: number) => {
            t.shapeMode.vertices = Math.round(v);
          })
          this.Slider(() => this.type.shapeMode.rotationDegrees, tr('angle'), 0, 360, 0, 0, R_CENTER,
            (t: LayerType, v: number) => {
              t.shapeMode.rotationDegrees = Math.round(v);
            })
          if (this.type.shapeMode.isStar()) {
            this.Slider(() => this.type.shapeMode.innerRadiusRatio,tr('inner_radius_ratio'), 0, 1, 0, 2, R_CENTER,
              (t: LayerType, v: number) => {
                t.shapeMode.innerRadiusRatio = round2(v);
              })
          }
          SwitchCard({
            icon: 'Rounded.SquareFoot',
            title: tr(this.type.shapeMode.isStar() ? 'draw_regular_star' : 'draw_regular_polygon'),
            subtitle: tr(this.type.shapeMode.isStar() ? 'draw_regular_star_sub' : 'draw_regular_polygon_sub'),
            checked: this.type.shapeMode.isRegular,
            radius: R_BOTTOM,
            onToggle: (v: boolean) => this.edit((t: LayerType) => {
              t.shapeMode.isRegular = v;
            })
          })
        }
        .margin({ top: 4 })
      }
      DropShadowSection({
        dropShadow: this.type.shadow,
        onChange: (s: DropShadow | null) => this.edit((t: LayerType) => {
          t.shadow = s;
        }),
        onChangeContinuously: (s: DropShadow) => this.edit((t: LayerType) => {
          t.shadow = s;
        }, false),
        onFinished: () => this.onFinished()
      })
        .margin({ top: 4 })
    }
    .width('100%')
  }
}

@ComponentV2
export struct MarkupEditSheet {
  @Param layer: MarkupLayer = new MarkupLayer(new LayerType(LT_TEXT));
  // replace the layer (updateLayerAt); commit = with a history step
  @Event onReplace: (l: MarkupLayer, commit: boolean) => void = () => {
  };
  @Event onAlpha: (v: number) => void = () => {
  };
  @Event onFinished: () => void = () => {
  };
  @Event onPickImage: () => void = () => {
  };
  @Event onPickImageLong: () => void = () => {
  };
  @Event onChangeSticker: () => void = () => {
  };
  @Event onClose: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  withType(t: LayerType, commit: boolean): void {
    const l = this.layer.copy();
    l.type = t;
    this.onReplace(l, commit);
  }

  @Builder
  Leading() {
    if (!this.layer.isGroup() && this.layer.type.kind === LT_TEXT) {
      Row({ space: 4 }) {
        ForEach(DECORATION_ICONS, (icon: string, i: number) => {
          Button({ type: ButtonType.Circle }) {
            AppIcon({
              name: icon,
              color: this.layer.type.has(i) ? this.colors.onSecondaryContainer : this.colors.onSurface
            })
          }
          .width(48)
          .height(48)
          .backgroundColor(this.layer.type.has(i) ? this.colors.secondaryContainer : this.colors.surface)
          .onClick(() => {
            const t = this.layer.type.copy();
            t.decorations = t.has(i) ? t.decorations.filter((d: number) => d !== i) : t.decorations.concat([i]);
            this.withType(t, true);
          })
        }, (icon: string, i: number) => `${i}-${this.layer.type.has(i)}`)
      }
    }
  }

  title(): string {
    if (!this.layer.isGroup() && this.layer.type.kind === LT_TEXT) {
      return '';
    }
    if (!this.layer.isGroup() && this.layer.type.kind === LT_SHAPE) {
      return tr(SHAPE_KIND_TITLES[this.layer.type.shapeMode.kind]);
    }
    return tr('edit_layer');
  }

  titleIcon(): string {
    if (this.layer.isGroup()) {
      return 'Outlined.StackSticky';
    }
    if (this.layer.type.kind === LT_TEXT) {
      return '';
    }
    if (this.layer.type.kind === LT_SHAPE) {
      return SHAPE_KIND_ICONS[this.layer.type.shapeMode.kind];
    }
    return 'Rounded.MiniEditLarge';
  }

  @Builder
  PictureSelector() {
    // ImageSelector: the picture as the start icon, MiniEdit at the end; tap picks, long press = image source dialog
    Row() {
      Stack() {
        TransparencyChecker()
        Image(this.layer.type.imageData)
          .width(48)
          .height(48)
          .objectFit(ImageFit.Cover)
      }
      .width(48)
      .height(48)
      .borderRadius(12)
      .clip(true)

      Text(tr('image'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 16 })
      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(R_LARGE)
    .backgroundColor(this.colors.surface)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => this.onPickImageLong()),
      TapGesture().onAction(() => this.onPickImage())))
  }

  @Builder
  StickerSelector() {
    Row() {
      Image(emojiUri(stickerRawPath(this.layer.type.imageData)))
        .width(48)
        .height(48)
        .padding(8)
        .objectFit(ImageFit.Contain)
      Text(tr('change_sticker'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 16 })
      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(R_LARGE)
    .backgroundColor(this.colors.surface)
    .onClick(() => this.onChangeSticker())
  }

  @Builder
  Content() {
    Column({ space: 4 }) {
      if (!this.layer.isGroup()) {
        if (this.layer.type.kind === LT_TEXT) {
          TextTypeSection({
            type: this.layer.type,
            onChange: (t: LayerType, commit: boolean) => this.withType(t, commit),
            onFinished: () => this.onFinished()
          })
        } else if (this.layer.type.kind === LT_SHAPE) {
          ShapeSection({
            type: this.layer.type,
            onChange: (t: LayerType, commit: boolean) => this.withType(t, commit),
            onFinished: () => this.onFinished()
          })
        } else if (this.layer.type.kind === LT_IMAGE) {
          this.PictureSelector()
          DropShadowSection({
            dropShadow: this.layer.type.shadow,
            onChange: (s: DropShadow | null) => {
              const t = this.layer.type.copy();
              t.shadow = s;
              this.withType(t, true);
            },
            onChangeContinuously: (s: DropShadow) => {
              const t = this.layer.type.copy();
              t.shadow = s;
              this.withType(t, false);
            },
            onFinished: () => this.onFinished()
          })
        } else if (this.layer.type.kind === LT_STICKER) {
          this.StickerSelector()
          DropShadowSection({
            dropShadow: this.layer.type.shadow,
            onChange: (s: DropShadow | null) => {
              const t = this.layer.type.copy();
              t.shadow = s;
              this.withType(t, true);
            },
            onChangeContinuously: (s: DropShadow) => {
              const t = this.layer.type.copy();
              t.shadow = s;
              this.withType(t, false);
            },
            onFinished: () => this.onFinished()
          })
        }
        Blank().height(4)
      }
      SwitchCard({
        icon: 'Outlined.Rectangle',
        title: tr('coerce_points_to_image_bounds'),
        subtitle: tr('coerce_points_to_image_bounds_sub'),
        checked: this.layer.state.coerceToBounds,
        radius: R_TOP,
        onToggle: (v: boolean) => this.onReplace(this.layer.withCoerceToBoundsRecursively(v), true)
      })
      EnhancedSliderItem({
        value: this.layer.state.alpha,
        title: tr('layer_alpha'),
        icon: 'Rounded.Opacity',
        min: 0,
        max: 1,
        decimals: 2,
        radius: this.layer.isGroup() ? R_BOTTOM : R_CENTER,
        containerColor: this.colors.surface,
        onValue: (v: number) => this.onAlpha(v),
        onFinished: () => this.onFinished()
      })
      if (!this.layer.isGroup()) {
        Column() {
          DataSelector({
            title: tr('overlay_mode'),
            icon: 'Outlined.Layers',
            entries: blendSelectorEntries().map((b: number) => BLEND_NAMES[b]),
            selected: blendSelectorEntries().indexOf(this.layer.blendingMode),
            spanCount: 2,
            onSelect: (k: number) => {
              const l = this.layer.copy();
              l.blendingMode = blendSelectorEntries()[k];
              this.onReplace(l, true);
            }
          })
        }
        .padding(8)
        .borderRadius(this.layer.type.kind === LT_SHAPE ? R_BOTTOM : R_CENTER)
        .backgroundColor(this.colors.surface)

        if (this.layer.type.kind !== LT_SHAPE) {
          EnhancedSliderItem({
            value: this.layer.cornerRadiusPercent,
            title: tr('corners_size'),
            icon: 'Rounded.Percent',
            min: 0,
            max: 50,
            steps: 49,
            decimals: 0,
            radius: R_BOTTOM,
            containerColor: this.colors.surface,
            onValue: (v: number) => {
              const l = this.layer.copy();
              l.cornerRadiusPercent = Math.max(0, Math.min(50, Math.round(v)));
              this.onReplace(l, false);
            },
            onFinished: () => this.onFinished()
          })
        }
      }
    }
    .width('100%')
    .padding(16)
  }

  build() {
    ModalSheet({
      titleIcon: this.titleIcon(),
      title: this.title(),
      confirmText: tr('close'),
      maxContentHeight: 680,
      onConfirm: () => this.onClose(),
      onDismiss: () => this.onClose(),
      content: () => {
        this.Content()
      },
      leading: () => {
        this.Leading()
      }
    })
  }
}
