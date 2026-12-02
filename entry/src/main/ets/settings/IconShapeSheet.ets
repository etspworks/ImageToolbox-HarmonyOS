import { appSettings, SettingsState } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { tr } from '../common/Strings';
import { ModalSheet } from '../components/ModalSheet';
import { AppIcon } from '../components/AppIcon';
import { ICON_SHAPE_RANDOM, iconShapeEntries, scaledCommands } from '../common/IconShapes';

const CLOVER_INDEX = 8;

// IconShapePreview: the shape outlined (2 dp, onSurfaceVariant) at 30 dp; none = Block icon, Random = Shuffle icon
@Builder
export function IconShapePreview(index: number, colors: ColorScheme) {
  if (index < 0 || index >= iconShapeEntries().length) {
    AppIcon({ name: 'Rounded.Block', color: colors.onSurfaceVariant, iconSize: 30 })
  } else if (index === ICON_SHAPE_RANDOM) {
    AppIcon({ name: 'Rounded.Shuffle', color: colors.onSurfaceVariant, iconSize: 30 })
  } else {
    Path()
      .commands(scaledCommands(iconShapeEntries()[index], vp2px(28), vp2px(28)))
      .fillOpacity(0)
      .stroke(colors.onSurfaceVariant)
      .strokeWidth(2)
      .width(28)
      .height(28)
      .margin(1)
  }
}

// IconShapePreview as a component: the branch reads the @Param index, so it re-renders when the chosen shape
// changes (a @Builder called with a primitive by value keeps the first shape)
@ComponentV2
export struct IconShapePreviewView {
  @Param index: number = -1;
  @Param colors: ColorScheme = appSettings.colors;

  build() {
    Stack() {
      if (this.index < 0 || this.index >= iconShapeEntries().length) {
        AppIcon({ name: 'Rounded.Block', color: this.colors.onSurfaceVariant, iconSize: 30 })
      } else if (this.index === ICON_SHAPE_RANDOM) {
        AppIcon({ name: 'Rounded.Shuffle', color: this.colors.onSurfaceVariant, iconSize: 30 })
      } else {
        Path()
          .commands(scaledCommands(iconShapeEntries()[this.index], vp2px(28), vp2px(28)))
          .fillOpacity(0)
          .stroke(this.colors.onSurfaceVariant)
          .strokeWidth(2)
          .width(28)
          .height(28)
          .margin(1)
      }
    }
  }
}

// a clover-shaped container (Modifier.container(shape = CloverShape, color, borderColor))
@Builder
export function CloverContainer(sizeVp: number, fill: ResourceColor, border: ResourceColor) {
  Path()
    .commands(scaledCommands(iconShapeEntries()[CLOVER_INDEX], vp2px(sizeVp), vp2px(sizeVp)))
    .fill(fill)
    // the border uses the "border thickness" setting, 0 by default
    .stroke(appSettings.num('borderWidth', 0) > 0 ? border : Color.Transparent)
    .strokeWidth(Math.max(0, appSettings.num('borderWidth', 0)))
    .width(sizeVp)
    .height(sizeVp)
}

// IconShapeSettingItem's picker sheet: every shape on a clover, then "none"; tapping one applies it
@ComponentV2
export struct IconShapeSheet {
  @Event onDismiss: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  settings: SettingsState = appSettings;
  @Local gridWidth: number = 0;

  // GridCells.Adaptive(55.dp) with 6 dp spacing
  columns(): number {
    return Math.max(1, Math.floor((this.gridWidth + 6) / (55 + 6)));
  }

  cell(): number {
    const n = this.columns();
    return (this.gridWidth - 6 * (n - 1)) / n;
  }

  indices(): number[] {
    const list: number[] = [];
    for (let i = 0; i < iconShapeEntries().length; i++) {
      list.push(i);
    }
    list.push(-1);
    return list;
  }

  @Builder
  Item(index: number) {
    Stack() {
      CloverContainer(this.cell(),
        this.isSelected(index) ? this.colors.primaryContainer : this.colors.surfaceContainer,
        this.isSelected(index) ? hexAlpha(this.colors.onPrimaryContainer, 0.7) :
        hexAlpha(this.colors.onSecondaryContainer, 0.1))
      IconShapePreview(index, this.colors)
    }
    .width(this.cell())
    .height(this.cell())
    .onClick(() => this.settings.setIconShape(index))
  }

  isSelected(index: number): boolean {
    const v = this.settings.iconShape;
    if (index < 0) {
      return v < 0 || v >= iconShapeEntries().length;
    }
    return v === index;
  }

  @Builder
  ShapesGrid() {
    Column() {
      if (this.gridWidth > 0) {
        Grid() {
          ForEach(this.indices(), (i: number) => {
            GridItem() {
              this.Item(i)
            }
          }, (i: number) => `${i}_${this.isSelected(i)}_${this.cell()}`)
        }
        .columnsTemplate(new Array<string>(this.columns()).fill('1fr').join(' '))
        .columnsGap(6)
        .rowsGap(6)
        .width('100%')
        .height(Math.ceil(this.indices().length / this.columns()) * (this.cell() + 6))
        .edgeEffect(EdgeEffect.None)
      }
    }
    .width('100%')
    .padding({ top: 16, bottom: 16 })
    .onAreaChange((_o: Area, n: Area) => {
      this.gridWidth = n.width as number;
    })
  }

  build() {
    ModalSheet({
      titleIcon: 'Outlined.FormatShapes',
      title: tr('icon_shape'),
      confirmText: tr('close'),
      onConfirm: () => this.onDismiss(),
      onDismiss: () => this.onDismiss(),
      content: () => {
        this.ShapesGrid()
      }
    })
  }
}
