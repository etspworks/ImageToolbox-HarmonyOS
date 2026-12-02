// Screen.WallpapersExport (id 40). The source reads the home, lock and built-in wallpapers through WallpaperManager
// and, where that is impossible (isExternalStorageManagerUnavailable), shows FeatureNotAvailableContent instead.
// HarmonyOS gives third-party apps no way to read the wallpaper image (@ohos.wallpaper getImage is a system API and
// getFile needs the system permission GET_WALLPAPER), so this is that FeatureNotAvailableContent: large top bar with
// the emoji, the SourceNotPickedWidget card with wallpapers_export_not_avaialbe (opens the releases page) and the
// black "Open Github page" FAB placed by the FAB alignment setting.
import { appSettings, K_FAB_ALIGNMENT } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import { fabShadow } from '../common/Container';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { APP_RELEASES, openUrl } from '../settings/SettingsActions';

@ComponentV2
export struct WallpapersExportTool {
  // FeatureNotAvailableContent is shared: other tools that cannot run on HarmonyOS (AI Tools, id 42) pass their own
  // title and text, and leave out the GitHub FAB (the GitHub builds are Android builds)
  @Param titleKey: string = 'wallpapers_export';
  @Param message: string = '';
  @Param showGithub: boolean = true;
  colors: ColorScheme = appSettings.colors;
  @Local collapse: number = 0;
  private scroller: Scroller = new Scroller();

  // FabPosition: Start / Center / End from the FAB alignment setting
  fabAlign(): Alignment {
    const a = appSettings.num(K_FAB_ALIGNMENT, 1);
    return a === 0 ? Alignment.BottomStart : (a === 1 ? Alignment.Bottom : Alignment.BottomEnd);
  }

  @Builder
  NotAvailableCard() {
    Column() {
      Stack() {
        Path()
          .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
          .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
          .stroke(Color.Transparent)
          .width(100)
          .height(100)
        AppIcon({
          name: 'TwoTone.Block',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(this.message.length > 0 ? this.message : tr('wallpapers_export_not_avaialbe'))
        .fontSize(16)
        .fontColor(this.colors.onSurfaceVariant)
        .textAlign(TextAlign.Center)
        .padding(16)
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 20, bottom: 0 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
    .onClick(() => {
      if (this.showGithub) {
        openUrl(APP_RELEASES);
      }
    })
  }

  @Builder
  GithubFab() {
    Row() {
      AppIcon({ name: 'Rounded.Github', color: Color.White })
      Text(tr('open_github_page'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .maxLines(1)
        .margin({ left: 16 })
    }
    .height(56)
    .padding({ left: 16, right: 16 })
    .borderRadius(16)
    .backgroundColor(Color.Black)
    .shadow(fabShadow())
    .accessibilityText(tr('open_github_page'))
    .onClick(() => openUrl(APP_RELEASES))
  }

  build() {
    Stack({ alignContent: this.fabAlign() }) {
      Column() {
        LargeTopBar({
          title: tr(this.titleKey),
          collapse: this.collapse,
          onBack: () => AppNav.forceBack()
        })
        Scroll(this.scroller) {
          Column() {
            this.NotAvailableCard()
          }
          .width('100%')
          .padding(20)
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showGithub) {
        Column() {
          this.GithubFab()
        }
        .padding(16)
      }
    }
    .width('100%')
    .height('100%')
  }
}
