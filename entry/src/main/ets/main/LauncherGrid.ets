import { appSettings, SettingsState } from '../common/Settings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { ScreenInfo } from '../common/Screens';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import { iconShapeEntries, scaledCommands, IconShapeDef } from '../common/IconShapes';
import { RecentToolsCard } from './RecentToolsCard';

// Port of LauncherScreenSelector (IS_LAUNCHER_MODE): GridCells.Adaptive(80 dp) of 64 dp launcher icons in the
// icon shape (circle without one; light: primaryContainer, dark: secondaryContainer blended 30 % to black; outline
// border), icon 60 % in primary (light: blended 50 % to black), 12 sp one-line title below, a 34 dp favorite
// badge (Bookmark / BookmarkRemove) at the top end; the last used tools card spans the first row.
@ComponentV2
export struct LauncherGrid {
  @Param screens: ScreenInfo[] = [];
  @Param showFavorite: boolean = true;
  @Param bottomPadding: number = 0;
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;
  // GridCells.Adaptive(80 dp) with 16 dp spacing: as many columns as fit, stretched to the width
  @Local columns: number = 3;

  template(): string {
    const parts: string[] = [];
    for (let i = 0; i < this.columns; i++) {
      parts.push('1fr');
    }
    return parts.join(' ');
  }

  containerColor(): string {
    return this.colors.isDark ? mixColors('#FF000000', this.colors.secondaryContainer, 0.3) :
    this.colors.primaryContainer;
  }

  iconColor(): string {
    return this.colors.isDark ? this.colors.primary : mixColors('#FF000000', this.colors.primary, 0.5);
  }

  shape(): IconShapeDef | undefined {
    const i = this.settings.iconShape;
    const list = iconShapeEntries();
    return i >= 0 && i < list.length ? list[i] : undefined;
  }

  @Builder
  Tile(screen: ScreenInfo) {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack() {
          if (this.shape() !== undefined) {
            Path()
              .commands(scaledCommands(this.shape()!, vp2px(64), vp2px(64)))
              .fill(this.containerColor())
              .stroke(this.colors.outlineVariant)
              .strokeWidth(1)
              .width(64)
              .height(64)
          } else {
            Column()
              .width(64)
              .height(64)
              .borderRadius(32)
              .backgroundColor(this.containerColor())
              .border({ width: 1, color: this.colors.outlineVariant })
          }
          AppIcon({ name: screen.icon, color: this.iconColor(), iconSize: 38 })
        }
        .width(64)
        .height(64)
        .onClick(() => {
          AppNav.openTool(screen);
        })

        if (this.showFavorite) {
          Stack() {
            AppIcon({
              name: this.settings.favoriteScreenList.indexOf(screen.id) >= 0 ? 'Rounded.BookmarkRemove' :
                'Outlined.Bookmark',
              color: this.colors.onSurface,
              iconSize: 20
            })
          }
          .width(30)
          .height(30)
          .borderRadius(15)
          .backgroundColor(hexAlpha(this.containerColor(), 0.5))
          .border({ width: 2, color: this.colors.surface })
          .offset({ x: 8, y: -8 })
          .onClick(() => this.settings.toggleFavorite(screen.id))
        }
      }
      .width(64)
      .height(64)

      Text(screen.title)
        .fontSize(12)
        .lineHeight(12)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurface)
        .width('100%')
        .padding({ left: 8, right: 8 })
        .margin({ top: 8 })
    }
    .width('100%')
  }

  build() {
    Grid() {
      if (this.settings.showToolsHistory && this.settings.recentToolIds(10).length > 0) {
        GridItem() {
          RecentToolsCard()
        }
        .columnStart(0)
        .columnEnd(this.columns - 1)
      }
      ForEach(this.screens, (s: ScreenInfo) => {
        GridItem() {
          this.Tile(s)
        }
      }, (s: ScreenInfo) => `${s.id}`)
    }
    .columnsTemplate(this.template())
    .onAreaChange((_o: Area, n: Area) => {
      const w = Number(n.width) - 24;
      this.columns = Math.max(1, Math.floor((w + 16) / (80 + 16)));
    })
    .columnsGap(16)
    .rowsGap(16)
    .width('100%')
    .height('100%')
    .padding({ left: 12, right: 12, top: 24, bottom: 24 + this.bottomPadding })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
