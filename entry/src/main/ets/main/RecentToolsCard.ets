import { appSettings, SettingsState } from '../common/Settings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { findScreen, ScreenInfo } from '../common/Screens';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { containerBorder, motion } from '../common/Container';
import { LengthMetrics } from '@kit.ArkUI';
import { corner, sBg, sBorder, shaped, sRadius } from '../components/Shapes';

// RecentToolsCard: a large-shaped container with the usage-statistics button (IconShapeContainer in
// tertiaryContainer, FinanceMode icon) and a row of chips for the last used tools (at least 5 slots: missing
// ones are dashed placeholders)
@ComponentV2
export struct RecentToolsCard {
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;
  // ProcessImagesPreferenceSheet: only tools that accept the uris, at most 5, opened with them
  @Param uris: string[] = [];
  @Param allowedIds: number[] = [];
  @Event onOpened: () => void = () => {
  };
  @Local historyPressed: boolean = false;

  tools(): ScreenInfo[] {
    const ids = this.allowedIds.length > 0 ?
      this.settings.recentToolIds(200).filter((id: number) => this.allowedIds.indexOf(id) >= 0).slice(0, 5) :
      this.settings.recentToolIds(10);
    return ids.map((id: number) => findScreen(id))
      .filter((s?: ScreenInfo) => s !== undefined) as ScreenInfo[];
  }

  placeholders(): number[] {
    const n = Math.max(0, 5 - this.tools().length);
    const list: number[] = [];
    for (let i = 0; i < n; i++) {
      list.push(i);
    }
    return list;
  }

  open(s: ScreenInfo): void {
    this.onOpened();
    if (this.uris.length > 0) {
      AppNav.openToolWith(s.id, this.uris);
    } else {
      AppNav.openTool(s);
    }
  }

  chipColor(): string {
    return hexAlpha(this.colors.secondaryContainer, this.colors.isDark ? 0.4 : 0.6);
  }

  chipContent(): string {
    return hexAlpha(mixColors(this.colors.onSecondaryContainer, this.colors.onTertiaryContainer, 0.5), 0.9);
  }

  emptyColor(): string {
    return this.colors.isDark ?
      mixColors(hexAlpha(this.colors.surfaceContainerLowest, 0.5), hexAlpha(this.chipContent(), 0.2), 0.5) :
      this.colors.surfaceContainerLowest;
  }

  build() {
    Row() {
      IconBox({
        name: 'Outlined.FinanceMode',
        containerColor: this.colors.tertiaryContainer,
        contentColor: this.colors.onTertiaryContainer
      })
        .margin({ left: 11, right: 4 })
        .scale({ x: this.historyPressed ? 0.85 : 1, y: this.historyPressed ? 0.85 : 1 })
        .animation({ duration: motion(150) })
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            this.historyPressed = true;
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.historyPressed = false;
          }
        })
        .onClick(() => {
          setTimeout(() => AppNav.open('UsageStatistics'), 200);
        })

      Scroll() {
        Row({ space: 4 }) {
          ForEach(this.tools(), (s: ScreenInfo) => {
            Row() {
              AppIcon({ name: s.icon, color: this.chipContent(), iconSize: 20 })
              Text(s.title)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.chipContent())
                .margin({ left: 4 })
                .maxLines(1)
            }
            .height(36)
            .padding({ left: 6, right: 8 })
            .borderRadius(sRadius(corner(12)))
            .backgroundColor(sBg(this.chipColor()))
            .drawModifier(shaped(corner(12), this.chipColor()))
            .onClick(() => {
              this.open(s);
            })
          }, (s: ScreenInfo) => `${s.id}`)
          ForEach(this.placeholders(), (i: number) => {
            Column()
              .width(127)
              .height(35)
              .margin(0.5)
              .backgroundColor(this.emptyColor())
              .border({ width: 2, color: this.colors.surfaceVariant, style: BorderStyle.Dashed, radius: 12 })
          }, (i: number) => `p${i}`)
        }
        .padding({ left: 6, right: 6, top: 8, bottom: 8 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(32) })
      .layoutWeight(1)
      .margin({ right: 2 })
    }
    .width('100%')
    .border(sBorder(containerBorder(this.colors)))
    .borderRadius(sRadius(corner(20)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }
}
