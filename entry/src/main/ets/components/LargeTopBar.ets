import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { appBarShadow, borderWidthSetting } from '../common/Container';
import { AppIcon } from './AppIcon';
import { TopAppBarEmoji } from './EmojiItem';
import { AppNav } from '../common/Nav';
import { MarqueeRow } from './Marquee';
import { tr } from '../common/Strings';

export const LARGE_TOP_BAR = 152;
export const SMALL_TOP_BAR = 64;
export const TOP_BAR_RANGE = LARGE_TOP_BAR - SMALL_TOP_BAR;

// collapse value for a scroll offset (exitUntilCollapsed)
export function collapseFor(yOffset: number): number {
  return Math.max(0, Math.min(TOP_BAR_RANGE, yOffset));
}

@Builder
function noActions() {
}

// EnhancedTopAppBar(type = Large) with exitUntilCollapsed: the large title moves into the small bar while the
// content scrolls up.
@ComponentV2
export struct LargeTopBar {
  @Param title: string = '';
  @Param collapse: number = 0;
  // '' hides TopAppBarEmoji
  @Param emoji: string = 'show';
  // TopAppBarEmoji inside the title, 8 vp after the text
  @Param titleEmoji: boolean = false;
  @Event onBack: () => void = () => AppNav.back();
  // a tertiary count badge after the title ('' = none)
  @Param badge: string = '';
  @Event onBadgeClick: () => void = () => {
  };
  @BuilderParam actions: () => void = noActions;
  colors: ColorScheme = appSettings.colors;
  @Local statusBarHeight: number = 0;
  @Local actionsW: number = 0;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row() {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('exit'))
        .onClick(() => this.onBack())

        Blank()
        Row() {
          this.actions()
          if (this.emoji.length > 0) {
            TopAppBarEmoji()
          }
        }
        .onAreaChange((_o: Area, n: Area) => {
          this.actionsW = Number(n.width);
        })
      }
      .width('100%')
      .height(SMALL_TOP_BAR)
      .padding({ left: 4, right: 4 })

      Row() {
        // TopAppBarTitle: Modifier.marquee() - a long title scrolls instead of being cut
        if (this.badge.length === 0) {
          Column() {
            MarqueeRow() {
              Row() {
                Text(this.title)
                  .fontSize(28 - 6 * (this.collapse / TOP_BAR_RANGE))
                  .fontWeight(600)
                  .fontColor(this.colors.onSurface)
                  .maxLines(1)
                // title = { Text; Spacer(8.dp); TopAppBarEmoji() } (standalone Settings)
                if (this.titleEmoji) {
                  TopAppBarEmoji({ endPadding: 0 })
                    .margin({ left: 8 })
                }
              }
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        } else {
          Text(this.title)
            .fontSize(28 - 6 * (this.collapse / TOP_BAR_RANGE))
            .fontWeight(600)
            .fontColor(this.colors.onSurface)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
        }
        // EnhancedBadge (tertiary) next to the title
        if (this.badge.length > 0) {
          Text(this.badge)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onTertiary)
            .textAlign(TextAlign.Center)
            .constraintSize({ minWidth: 16 })
            .height(16)
            .padding({ left: 4, right: 4 })
            .borderRadius(8)
            .backgroundColor(this.colors.tertiary)
            .margin({ left: 2, right: 2, bottom: 16 })
            .onClick(() => this.onBadgeClick())
        }
      }
      // expanded: the bar's width less 16 vp each side; collapsed: between the back button and the actions
      .width(`calc(100% - ${32 + (40 + Math.max(48, this.actionsW) + 8) * (this.collapse / TOP_BAR_RANGE)}vp)`)
      .alignItems(VerticalAlign.Center)
      .position({
          x: 16 + 40 * (this.collapse / TOP_BAR_RANGE),
          y: (SMALL_TOP_BAR + 20) - (SMALL_TOP_BAR + 20 - 16) * (this.collapse / TOP_BAR_RANGE)
        })
    }
    .width('100%')
    .height(LARGE_TOP_BAR - this.collapse + this.statusBarHeight)
    .padding({ top: this.statusBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
    .clip(true)
    // drawHorizontalStroke(): border line while borders are on, else the app bar shadow
    .border({ width: { bottom: Math.max(0, borderWidthSetting()) }, color: hexAlpha(this.colors.onSecondaryContainer, 0.1) })
    .shadow(appBarShadow())
    .zIndex(1)
  }
}
