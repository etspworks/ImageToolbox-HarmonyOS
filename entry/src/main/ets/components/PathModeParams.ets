// Parts of DrawPathModeSelector shared by Draw and the filter mask sheet: the parameter cards of the selected path
// mode (vertices, angle, inner radius, regular, corner radius, fill colour, arrow head, tolerance, spray) and the
// info sheet list (icon, name and description per entry) shown by the (i) button.
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { containerBorder } from '../common/Container';
import { DrawPathMode, PM_FLOOD_FILL, PM_OUTLINED_OVAL, PM_OUTLINED_TRIANGLE, PM_SPRAY } from '../common/draw/DrawTypes';
import { AppSwitch } from './AppSwitch';
import { IconBox } from './IconBox';
import { EnhancedSliderItem } from './EnhancedSliderItem';
import { ColorRowSelector } from './ColorRowSelector';
import { byIndex, sBg, sBorder, shaped, sRadius } from './Shapes';
import { sheetContentColor } from './BottomScaffold';

const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_MID: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };
const R_ONLY: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 16 };

// the parameter cards under the path mode buttons; every change hands a new DrawPathMode to onChange
@ComponentV2
export struct PathModeParams {
  @Param pathMode: DrawPathMode = new DrawPathMode(0);
  // DrawPathModeSelector canChangeFillColor: outlined shapes with Pen / Highlighter / Neon (never in masks)
  @Param canChangeFillColor: boolean = false;
  @Event onChange: (p: DrawPathMode) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  set(f: (p: DrawPathMode) => void): void {
    const p = this.pathMode.copy();
    f(p);
    this.onChange(p);
  }

  @Builder
  SwitchRow(icon: string, title: string, sub: string, on: () => boolean, toggle: () => void, radius: BorderRadiuses) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: on(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(radius))
    .border(sBorder(containerBorder(this.colors)))
    .backgroundColor(sBg(this.colors.surface))
    .drawModifier(shaped(radius, this.colors.surface, containerBorder(this.colors)))
    .onClick(toggle)
  }

  @Builder
  SliderIn(value: () => number, title: string, min: number, max: number, steps: number, decimals: number,
    radius: BorderRadiuses, onValue: (v: number) => void) {
    Column() {
      EnhancedSliderItem({
        value: value(),
        title: title,
        min: min,
        max: max,
        steps: steps,
        decimals: decimals,
        radius: radius,
        containerColor: this.colors.surface,
        onValue: onValue
      })
    }
    .padding({ left: 8, right: 8 })
  }

  @Builder
  FillColorSelector(radius: BorderRadiuses) {
    Column() {
      ColorRowSelector({
        value: this.pathMode.hasFill ? this.pathMode.fillColor : 0,
        nullable: true,
        isNull: !this.pathMode.hasFill,
        title: tr('fill_color'),
        icon: 'Rounded.FormatColorFill',
        allowAlpha: true,
        onChange: (c: number) => this.set((p: DrawPathMode) => {
          p.hasFill = true;
          p.fillColor = c;
        }),
        onNullClick: () => this.set((p: DrawPathMode) => {
          p.hasFill = false;
        })
      })
    }
    .width('100%')
    .borderRadius(sRadius(radius))
    .backgroundColor(sBg(this.colors.surface))
    .drawModifier(shaped(radius, this.colors.surface))
    .margin({ left: 8, right: 8 })
    .width('auto')
  }

  build() {
    if (this.pathMode.isPolygon() || this.pathMode.isStar() || this.pathMode.isRect()) {
      Column({ space: 4 }) {
        if (this.canChangeFillColor) {
          this.FillColorSelector(R_TOP)
        }
        if (!this.pathMode.isRect()) {
          this.SliderIn(() => this.pathMode.vertices, tr('vertices'), 3, 24, 20, 0,
            this.canChangeFillColor ? R_MID : R_TOP, (v: number) => this.set((p: DrawPathMode) => {
              p.vertices = Math.round(v);
            }))
        }
        this.SliderIn(() => this.pathMode.rotationDegrees, tr('angle'), 0, 360, 0, 0,
          this.canChangeFillColor || !this.pathMode.isRect() ? R_MID : R_TOP,
          (v: number) => this.set((p: DrawPathMode) => {
            p.rotationDegrees = Math.round(v);
          }))
        if (this.pathMode.isStar()) {
          this.SliderIn(() => this.pathMode.innerRadiusRatio, tr('inner_radius_ratio'), 0, 1, 0, 2, R_MID,
            (v: number) => this.set((p: DrawPathMode) => {
              p.innerRadiusRatio = v;
            }))
        }
        if (this.pathMode.isRect()) {
          this.SliderIn(() => this.pathMode.cornerRadius, tr('radius'), 0, 0.5, 0, 2, R_BOTTOM,
            (v: number) => this.set((p: DrawPathMode) => {
              p.cornerRadius = Math.round(v * 100) / 100;
            }))
        } else {
          Column() {
            this.SwitchRow('Rounded.SquareFoot',
              tr(this.pathMode.isStar() ? 'draw_regular_star' : 'draw_regular_polygon'),
              tr(this.pathMode.isStar() ? 'draw_regular_star_sub' : 'draw_regular_polygon_sub'),
              () => this.pathMode.isRegular, () => this.set((p: DrawPathMode) => {
                p.isRegular = !p.isRegular;
              }), R_BOTTOM)
          }
          .padding({ left: 8, right: 8 })
        }
      }
      .padding({ bottom: 8 })
    } else if ((this.pathMode.ordinal === PM_OUTLINED_OVAL || this.pathMode.ordinal === PM_OUTLINED_TRIANGLE) &&
      this.canChangeFillColor) {
      Column() {
        this.FillColorSelector(R_ONLY)
      }
      .padding({ bottom: 8 })
    } else if (this.pathMode.isArrow()) {
      Column({ space: 4 }) {
        this.SliderIn(() => this.pathMode.sizeScale, tr('head_length_scale'), 0.5, 8, 0, 1, R_TOP,
          (v: number) => this.set((p: DrawPathMode) => {
            p.sizeScale = v;
          }))
        this.SliderIn(() => this.pathMode.angle - 90, tr('angle'), 0, 90, 0, 1, R_BOTTOM,
          (v: number) => this.set((p: DrawPathMode) => {
            p.angle = v + 90;
          }))
      }
      .padding({ bottom: 8 })
    } else if (this.pathMode.ordinal === PM_FLOOD_FILL) {
      Column() {
        this.SliderIn(() => this.pathMode.tolerance, tr('tolerance'), 0, 1, 0, 2, R_ONLY,
          (v: number) => this.set((p: DrawPathMode) => {
            p.tolerance = Math.round(v * 100) / 100;
          }))
      }
      .padding({ bottom: 8 })
    } else if (this.pathMode.ordinal === PM_SPRAY) {
      Column({ space: 4 }) {
        this.SliderIn(() => this.pathMode.density, tr('density'), 1, 500, 0, 0, R_TOP,
          (v: number) => this.set((p: DrawPathMode) => {
            p.density = Math.round(v);
          }))
        this.SliderIn(() => this.pathMode.pixelSize, tr('pixel_size'), 0.5, 20, 0, 2, R_MID,
          (v: number) => this.set((p: DrawPathMode) => {
            p.pixelSize = Math.round(v * 100) / 100;
          }))
        Column() {
          this.SwitchRow('Rounded.Square', tr('square_particles'), tr('square_particles_sub'),
            () => this.pathMode.isSquareShaped, () => this.set((p: DrawPathMode) => {
              p.isSquareShaped = !p.isSquareShaped;
            }), R_BOTTOM)
        }
        .padding({ left: 8, right: 8 })
      }
      .padding({ bottom: 8 })
    }
  }
}

// the content of an info sheet (Draw mode, Draw path mode, line style): one card per entry with its icon, name and
// description; titles and subs are string keys
@ComponentV2
export struct InfoSheetList {
  @Param titles: string[] = [];
  @Param subs: string[] = [];
  @Param icons: string[] = [];
  colors: ColorScheme = appSettings.colors;

  build() {
    Column({ space: 4 }) {
      ForEach(this.titles, (t: string, i: number) => {
        Column() {
          Row() {
            IconBox({ name: this.icons[i] })
            Text(tr(t))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ left: 16 })
          }
          .padding(16)

          Text(tr(this.subs[i]))
            .fontSize(14)
            .lineHeight(18)
            .fontColor(this.colors.onSurface)
            .padding({ left: 16, right: 16, bottom: 16 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .borderRadius(sRadius(byIndex(i, this.titles.length)))
        // container() inside EnhancedModalBottomSheet: EnhancedBottomSheetDefaults.contentContainerColor
        .backgroundColor(sBg(sheetContentColor(this.colors)))
        .border(sBorder(containerBorder(this.colors)))
        .drawModifier(shaped(byIndex(i, this.titles.length), sheetContentColor(this.colors),
          containerBorder(this.colors)))
      }, (t: string) => t)
    }
    .padding(8)
  }
}
