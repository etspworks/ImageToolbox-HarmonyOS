import { appSettings, SettingsState } from '../common/Settings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { borderWidthSetting } from '../common/Container';
import { shapedAs, shapePreviewCorner } from './Shapes';
import { ICON_SHAPE_RANDOM, iconShapeEntries, IconShapeDef, scaledCommands } from '../common/IconShapes';

// IconShapeContainer colours (IconShapeDefaults): container = primaryContainer.blend(primary, 0.2) at 35 %
// (dark: primary.blend(primaryContainer, 0.2) at 20 %); content = Black.blend(onPrimaryContainer, 0.35)
// (dark: White.blend(primary, 0.35))
export function iconContainerColor(c: ColorScheme): string {
  return c.isDark ? hexAlpha(mixColors(c.primaryContainer, c.primary, 0.2), 0.2) :
    hexAlpha(mixColors(c.primary, c.primaryContainer, 0.2), 0.35);
}

export function iconContentColor(c: ColorScheme): string {
  return c.isDark ? mixColors(c.primary, '#FFFFFFFF', 0.35) : mixColors(c.onPrimaryContainer, '#FF000000', 0.35);
}

// IconShapeContainer with the selected icon shape (setting ICON_SHAPE): the container is the shape at
// iconSize + 2 * padding; "none" (-1) shows the bare icon in the surrounding content colour
@ComponentV2
export struct IconBox {
  @Param name: string = '';
  // LocalIconShapeContainerColor / LocalIconShapeContentColor overrides
  @Param containerColor: string = '';
  @Param contentColor: string = '';
  // explicit shape index (the icon shape picker's previews); -2 = the setting
  @Param shapeIndex: number = -2;
  colors: ColorScheme = appSettings.colors;
  settings: SettingsState = appSettings;
  randomPick: number = Math.floor(Math.random() * ICON_SHAPE_RANDOM);

  shape(): IconShapeDef | undefined {
    const i = this.shapeIndex === -2 ? this.settings.iconShape : this.shapeIndex;
    const list = iconShapeEntries();
    if (i < 0 || i >= list.length) {
      return undefined;
    }
    return i === ICON_SHAPE_RANDOM ? list[this.randomPick] : list[i];
  }

  build() {
    if (this.shape() === undefined) {
      AppIcon({
        name: this.name,
        color: this.contentColor.length > 0 ? this.contentColor : this.colors.onSurface
      })
    } else {
      Stack() {
        Path()
          .commands(scaledCommands(this.shape()!, vp2px(this.shape()!.icon + 2 * this.shape()!.pad),
            vp2px(this.shape()!.icon + 2 * this.shape()!.pad)))
          .fill(this.containerColor.length > 0 ? this.containerColor : iconContainerColor(this.colors))
          .strokeWidth(Math.max(0, borderWidthSetting()))
          .stroke(borderWidthSetting() > 0 ? hexAlpha(this.colors.onSecondaryContainer, 0.1) : Color.Transparent)
          .width(this.shape()!.icon + 2 * this.shape()!.pad)
          .height(this.shape()!.icon + 2 * this.shape()!.pad)
        if (this.name.startsWith('shape:')) {
          // ShapeTypeSettingItem's start icon: a 24 dp spacer (2 dp padding) outlined 2 dp in that ShapeType
          Column()
            .width(this.shape()!.icon - 4)
            .height(this.shape()!.icon - 4)
            .drawModifier(shapedAs(parseInt(this.name.substring(6)), shapePreviewCorner(parseInt(this.name.substring(6))),
              undefined, {
                width: 2,
                color: this.contentColor.length > 0 ? this.contentColor : iconContentColor(this.colors)
              }))
        } else {
          AppIcon({
            name: this.name,
            color: this.contentColor.length > 0 ? this.contentColor : iconContentColor(this.colors),
            iconSize: this.shape()!.icon
          })
            .offset({ y: this.shape()!.dy })
        }
      }
      .width(this.shape()!.icon + 2 * this.shape()!.pad)
      .height(this.shape()!.icon + 2 * this.shape()!.pad)
    }
  }
}
