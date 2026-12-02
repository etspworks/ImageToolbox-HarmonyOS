import { appSettings, SettingsState } from '../common/Settings';
import { appBarShadow, borderWidthSetting, buttonShadow, fabShadow, flingFriction, motion } from '../common/Container';
import { stringsState, tr } from '../common/Strings';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { MarqueeRow } from '../components/Marquee';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { ColorScheme, hexAlpha, withAlpha } from '../common/Theme';
import { FEATURES_COUNT, findScreen, ALL_ENTRIES, ScreenInfo, TYPED_ENTRIES } from '../common/Screens';
import { AppIcon } from '../components/AppIcon';
import { CIRCLE, corner, plainCorners, sBg, shaped, sRadius, sShadow } from '../components/Shapes';
import { AppNav } from '../common/Nav';
import { ToolCard } from './ToolCard';
import { RecentToolsCard } from './RecentToolsCard';
import { LauncherGrid } from './LauncherGrid';
import { toasts } from '../common/Toast';
import { pasteboard } from '@kit.BasicServicesKit';
import BuildProfile from 'BuildProfile';
import { SettingsSheet } from '../settings/SettingsSheet';
import { TelegramGroupDialog } from '../settings/SettingsActions';
import { FirstLaunchDialog } from '../settings/FirstLaunchDialog';
import { tryGetUpdate, UpdateSheet, updateState, UpdateState } from '../common/Updates';
import { ProcessImagesSheet } from '../components/ProcessImagesSheet';
import { incoming, IncomingState } from '../common/Incoming';
import { encode, writeCache } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { common } from '@kit.AbilityKit';
import { showSnowfall, Snowfall } from '../components/Snowfall';
import { FeaturesFall } from '../components/FeaturesFall';

@ObservedV2
export class MainUiState {
  @Trace showSettings: boolean = false;
}

export const mainUi: MainUiState = new MainUiState();

const LARGE_BAR = 152;
const SMALL_BAR = 64;
const MEDIUM_BAR = 112;

@ComponentV2
export struct MainScreen {
  settings: SettingsState = appSettings;
  colors: ColorScheme = appSettings.colors;
  @Local selectedNav: number = 0;
  @Local showFeaturesFall: boolean = false;
  @Local badgePressed: boolean = false;
  private fallTimer: number = -1;
  @Local collapse: number = 0; // 0..(LARGE_BAR-SMALL_BAR)
  @Local statusBarHeight: number = 0;
  @Local clipUris: string[] = [];
  @Local showClipSheet: boolean = false;
  @Local clipKind: string = 'image';
  @Local showSearch: boolean = false;
  @Local searchKeyword: string = '';
  @Local searchFocused: boolean = false;
  // window width (vp): WindowWidthSizeClass != Compact (>= 600) -> navigation rail, docked settings
  @Local winW: number = 0;
  // MainDrawerContent sheetExpanded: docked settings 55 % wide instead of min(40 %, 360)
  @Local sheetExpanded: boolean = false;
  ui: MainUiState = mainUi;
  @Local incomingState: IncomingState = incoming;

  // handleDeeplinks onGetUris: the received images go to the ProcessImagesPreferenceSheet
  @Monitor('incomingState.version')
  onIncoming(): void {
    if (this.incomingState.uris.length > 0) {
      this.ui.showSettings = false;
      this.clipKind = this.incomingState.kind;
      this.clipUris = this.incomingState.uris;
      this.showClipSheet = true;
    }
  }

  private closeSearch: () => void = () => {
    this.searchKeyword = '';
    this.showSearch = false;
  };

  @Monitor('showSearch')
  onShowSearch(): void {
    if (this.showSearch) {
      pushBackHandler(this.closeSearch);
    } else {
      popBackHandler(this.closeSearch);
    }
  }
  private scroller: Scroller = new Scroller();

  @Local updates: UpdateState = updateState;
  // horizontal drag offset of the settings drawer (drag to close)
  @Local drawerDrag: number = 0;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    // HandleLookForUpdates: 500 ms after start when the app was opened twice and the switch is on (no toast)
    if (this.settings.appOpenCount >= 2 && this.settings.getBool('showDialog', false)) {
      setTimeout(() => tryGetUpdate(false, false), 500);
    }
  }

  isGrid(): boolean {
    return this.winW >= 600;
  }

  // isSheetSlideable = !isGrid || !showSettingsInLandscape; fullscreen settings never dock
  settingsDocked(): boolean {
    return this.isGrid() && this.settings.bool('SHOW_SETTINGS_IN_LANDSCAPE', true) &&
      !this.settings.bool('USE_FULLSCREEN_SETTINGS', false);
  }

  dockedWidth(): number {
    return this.sheetExpanded ? this.winW * 0.55 : Math.min(this.winW * 0.4, 360);
  }

  canSearch(): boolean {
    return this.settings.screensSearchEnabled;
  }

  searching(): boolean {
    return this.showSearch && this.canSearch();
  }

  reversed(): boolean {
    return this.searching() && this.searchKeyword.length > 0;
  }

  // filteredScreenListFor: while searching, all screens filtered by the keyword
  currentList(): ScreenInfo[] {
    const all = this.baseList();
    if (this.searchKeyword.length > 0 && this.canSearch()) {
      return all.filter((x: ScreenInfo) => x.matches(this.searchKeyword));
    }
    return all;
  }

  baseList(): ScreenInfo[] {
    const s = this.settings;
    const screenList: ScreenInfo[] = s.screenList.length > 0
      ? s.screenList.map((id: number) => findScreen(id)).filter((x?: ScreenInfo) => x !== undefined) as ScreenInfo[]
      : ALL_ENTRIES;
    if (this.searching() || this.searchKeyword.length > 0) {
      return screenList;
    }
    if (s.groupOptionsByTypes) {
      const favoriteIndex = s.showFavoriteAsLast ? TYPED_ENTRIES.length : 0;
      const groupIndex = (s.showFavoriteToolsInGroupedMode && !s.showFavoriteAsLast) ? this.selectedNav - 1 :
      this.selectedNav;
      if (s.showFavoriteToolsInGroupedMode && this.selectedNav === favoriteIndex) {
        return screenList.filter((x: ScreenInfo) => s.favoriteScreenList.indexOf(x.id) >= 0);
      }
      const g = TYPED_ENTRIES[groupIndex];
      return g ? g.entries : [];
    } else {
      const favoriteIndex = s.showFavoriteAsLast ? 1 : 0;
      if (this.selectedNav === favoriteIndex) {
        return screenList.filter((x: ScreenInfo) => s.favoriteScreenList.indexOf(x.id) >= 0);
      }
      return screenList;
    }
  }

  showFavoriteControls(): boolean {
    return !this.settings.groupOptionsByTypes || this.settings.showFavoriteToolsInGroupedMode;
  }

  @Builder
  TopBar() {
    Column() {
      Row() {
        Blank()
        // PinShortcutButton: HarmonyOS apps can't pin launcher shortcuts at runtime (see JOURNAL)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.PhotoPrints', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        // Icon(contentDescription = "Embedded Picker Button")
        .accessibilityText('Embedded Picker Button')
        // the source opens its own media picker (MediaPickerActivity) and hands the picks to the tool chooser
        // (ProcessImagesPreferenceSheet); browsing the whole gallery needs READ_IMAGEVIDEO, which third-party
        // HarmonyOS apps aren't granted -> the system photo picker, then the same chooser
        .onClick(async () => {
          const uris = await pickImages(500, 0);
          if (uris.length > 0) {
            this.clipKind = 'image';
            this.clipUris = uris;
            this.showClipSheet = true;
          }
        })

        // docked settings (landscape side panel): no settings button
        if (!this.settingsDocked()) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Settings', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .margin({ right: 4 })
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('settings'))
          .onClick(() => {
            if (this.settings.bool('USE_FULLSCREEN_SETTINGS', false)) {
              AppNav.open('Settings');
            } else {
              this.ui.showSettings = true;
            }
          })
        }
      }
      .width('100%')
      .height(SMALL_BAR)
      .padding({ left: 4, right: 4 })

      this.Title()
    }
    .width('100%')
    .height(this.barHeight() + this.statusBarHeight)
    .padding({ top: this.statusBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
    .clip(true)
    // drawHorizontalStroke(): border-width line under the bar while borders are on, else the app bar shadow
    .border({ width: { bottom: Math.max(0, borderWidthSetting()) }, color: hexAlpha(this.colors.onSecondaryContainer, 0.1) })
    .shadow(appBarShadow())
  }

  startFeaturesFall(): void {
    this.showFeaturesFall = true;
    clearTimeout(this.fallTimer);
    this.fallTimer = setTimeout(() => {
      this.showFeaturesFall = false;
    }, 5000);
  }

  // with snowfall the source uses a pinned EnhancedTopAppBarType.Medium bar instead of the collapsing Large one
  barHeight(): number {
    return showSnowfall() ? MEDIUM_BAR : LARGE_BAR - this.collapse;
  }

  // MainTopAppBar(modifier = Modifier.realisticSnowfall(primary, enabled = showSnowfall))
  @Builder
  TopBarWithSnow() {
    Stack({ alignContent: Alignment.Top }) {
      this.TopBar()
      if (showSnowfall()) {
        Snowfall({ color: this.colors.primary })
          .width('100%')
          .height(this.barHeight() + this.statusBarHeight)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .zIndex(1)
  }

  @Builder
  Title() {
    // the title row is a marquee (scrolls when it does not fit)
    Row() {
      MarqueeRow({
        content: () => {
          this.TitleContent()
        }
      })
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
    .hitTestBehavior(HitTestMode.Transparent)
    .position({
      x: 0,
      y: showSnowfall() ? SMALL_BAR - 4 :
        (this.collapse >= (LARGE_BAR - SMALL_BAR) ? 8 :
          SMALL_BAR + 16 - this.collapse * (SMALL_BAR + 8) / (LARGE_BAR - SMALL_BAR))
    })
  }

  // ScreenPreferenceSelection without screens: the favorites tab is empty -> message, BookmarkOff, "Add
  // Favorites" (switches to the tools tab); otherwise nothing found by the search
  @Builder
  EmptyState() {
    Column() {
      Blank().layoutWeight(1)
      Text(this.settings.favoriteScreenList.length === 0 ? tr('no_favorite_options_selected') :
        tr('nothing_found_by_search'))
        .fontSize(18)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurface)
        .padding({ left: 24, right: 24, top: 8, bottom: 8 })
      Column() {
        AppIcon({
          name: this.settings.favoriteScreenList.length === 0 ? 'Outlined.BookmarkOff' : 'Outlined.SearchOff',
          color: this.colors.onSurface,
          iconSize: 140
        })
      }
      .layoutWeight(2)
      .justifyContent(FlexAlign.Center)
      if (this.settings.favoriteScreenList.length === 0) {
        Button(tr('add_favorites'))
          .height(40)
          .shadow(buttonShadow(0.5))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onPrimary)
          .backgroundColor(this.colors.primary)
          .margin({ top: 16 })
          .onClick(() => {
            const s = this.settings;
            this.selectedNav = s.groupOptionsByTypes && !s.showFavoriteAsLast ? 1 :
              (s.groupOptionsByTypes ? 0 : (s.showFavoriteAsLast ? 0 : 1));
          })
      }
      Blank().layoutWeight(1)
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  TitleContent() {
    Row() {
      Text(this.settings.mainScreenTitle.length > 0 ? this.settings.mainScreenTitle : tr('app_name'))
        .fontSize(showSnowfall() ? 24 : 28 - 6 * (this.collapse / (LARGE_BAR - SMALL_BAR)))
        .fontColor(this.colors.onSurface)
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
      if (BuildProfile.DEBUG) {
        AppIcon({ name: 'TwoTone.BugReport', color: this.colors.onSurface, iconSize: 28 })
          .margin({ left: 2 })
      }
      Text(`${FEATURES_COUNT} FOSS`)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onTertiary)
        .backgroundColor(this.colors.tertiary)
        .borderRadius(8)
        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
        .margin({ left: 2, right: 2, bottom: 12 })
        // EnhancedBadge.scaleOnTap { onShowSnowfall() }: the features fall for 5 s
        .scale({ x: this.badgePressed ? 0.85 : 1, y: this.badgePressed ? 0.85 : 1 })
        .animation({ duration: motion(150) })
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down) {
            this.badgePressed = true;
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.badgePressed = false;
          }
        })
        .onClick(() => this.startFeaturesFall())
      TopAppBarEmoji({ endPadding: 0 })
        .margin({ left: 12 })
    }
    .alignItems(VerticalAlign.Center)
    // MainTitle: LocalLayoutDirection.Ltr -- title, badge and emoji keep their order in right-to-left languages
    .direction(Direction.Ltr)
  }

  // SearchableBottomBar (searching): a pill text field with back and clear buttons, focused right away
  @Builder
  SearchBar() {
    Row() {
      Row() {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .margin({ left: 4 })
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('exit'))
        .onClick(() => this.closeSearch())
        TextInput({ text: this.searchKeyword, placeholder: tr('search_here') })
          .layoutWeight(1)
          .height(48)
          .fontSize(16)
          .fontColor(this.colors.onSurface)
          .placeholderColor(hexAlpha(this.colors.onSurface, 0.5))
          .caretColor(this.colors.primary)
          .backgroundColor(Color.Transparent)
          .enterKeyType(EnterKeyType.Search)
          .defaultFocus(true)
          .onAppear(() => {
            setTimeout(() => this.getUIContext().getFocusController().requestFocus('mainScreenSearch'), 100);
          })
          .id('mainScreenSearch')
          .onFocus(() => {
            this.searchFocused = true;
          })
          .onBlur(() => {
            this.searchFocused = false;
          })
          .onChange((v: string) => {
            this.searchKeyword = v;
          })
        if (this.searchKeyword.length > 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .margin({ right: 4 })
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('close'))
          .onClick(() => {
            this.searchKeyword = '';
          })
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.5, y: 0.5 })))
        }
      }
      .layoutWeight(1)
      .height(56)
      .borderRadius(28)
      .backgroundColor(this.colors.surfaceContainerHighest)
      .border({ width: this.searchFocused ? 2 : 1,
        color: this.searchFocused ? this.colors.primary : hexAlpha(this.colors.outlineVariant, 0.6) })
      .margin({ left: 12, right: 12 })
    }
    .width('100%')
    .height(80)
    .backgroundColor(this.colors.surfaceContainer)
    .border({ width: { top: 1 }, color: hexAlpha(this.colors.outlineVariant, 0.5) })
  }

  @Builder
  BottomBar() {
    Row() {
      ForEach(this.navItems(), (item: NavItem, index: number) => {
        Column() {
          Stack() {
            AppIcon({
              name: index === this.selectedNav ? item.selectedIcon : item.baseIcon,
              color: index === this.selectedNav ? this.colors.onSecondaryContainer : this.colors.onSurfaceVariant
            })
          }
          .width(64)
          .height(32)
          .borderRadius(sRadius(CIRCLE))
          .backgroundColor(sBg(index === this.selectedNav ? this.colors.secondaryContainer : Color.Transparent))
          .drawModifier(shaped(CIRCLE, index === this.selectedNav ? this.colors.secondaryContainer : Color.Transparent))

          Text(item.title)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(index === this.selectedNav ? this.colors.onSurface : this.colors.onSurfaceVariant)
            .margin({ top: 4 })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .height('100%')
        .onClick(() => {
          this.selectedNav = index;
          this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
        })
      }, (item: NavItem, index: number) => `${index}_${item.key}_${item.title}`)
    }
    .width('100%')
    .height(80)
    .backgroundColor(this.colors.surfaceContainer)
  }

  // MainNavigationRail (isGrid): 100 vp items centred vertically in an 80+ vp container with a shadow
  @Builder
  NavRail() {
    Scroll() {
      Column({ space: 4 }) {
        ForEach(this.navItems(), (item: NavItem, index: number) => {
          Column() {
            Stack() {
              AppIcon({
                name: index === this.selectedNav ? item.selectedIcon : item.baseIcon,
                color: index === this.selectedNav ? this.colors.onSecondaryContainer : this.colors.onSurfaceVariant
              })
            }
            .width(56)
            .height(32)
            .borderRadius(sRadius(CIRCLE))
            .backgroundColor(sBg(index === this.selectedNav ? this.colors.secondaryContainer : Color.Transparent))
            .drawModifier(shaped(CIRCLE, index === this.selectedNav ? this.colors.secondaryContainer :
              Color.Transparent))

            Text(item.title)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .maxLines(1)
              .fontColor(index === this.selectedNav ? this.colors.onSurface : this.colors.onSurfaceVariant)
              .margin({ top: 4 })
          }
          .width(100)
          .height(64)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.selectedNav = index;
            this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
          })
        }, (item: NavItem, index: number) => `${index}_${item.key}_${item.title}`)
      }
      .constraintSize({ minHeight: '100%' })
      .justifyContent(FlexAlign.Center)
      .padding({ left: 8, right: 8, top: 8, bottom: 8 + (AppStorage.get<number>('navBarHeight') ?? 0) })
    }
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor(this.colors.surfaceContainerLow)
    .shadow(fabShadow())
    .zIndex(1)
  }

  navItems(): NavItem[] {
    // the labels follow an in-app language change (the source's activity is recreated)
    stringsState.version;
    const s = this.settings;
    const res: NavItem[] = [];
    const fav = new NavItem('fav', tr('favorite'), 'Rounded.Bookmark', 'Outlined.Bookmark');
    if (s.groupOptionsByTypes) {
      for (const g of TYPED_ENTRIES) {
        res.push(new NavItem(g.selectedIcon, g.title, g.selectedIcon, g.baseIcon));
      }
      if (s.showFavoriteToolsInGroupedMode) {
        if (s.showFavoriteAsLast) {
          res.push(fav);
        } else {
          res.unshift(fav);
        }
      }
    } else {
      const all = new NavItem('all', tr('tools'), 'Rounded.ServiceToolbox', 'Outlined.ServiceToolbox');
      if (s.showFavoriteAsLast) {
        res.push(all);
        res.push(fav);
      } else {
        res.push(fav);
        res.push(all);
      }
    }
    return res;
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
    Row() {
    Column() {
      this.TopBarWithSnow()
      if (this.isGrid()) {
        Row() {
          this.NavRail()
          Column() {
            this.ListArea()
          }
          .layoutWeight(1)
          .height('100%')
        }
        .layoutWeight(1)
        .width('100%')
      } else {
        this.ListArea()
      }

      if (this.searching()) {
        this.SearchBar()
      } else if (!this.isGrid()) {
        this.BottomBar()
      }
    }
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(this.colors.background)

      // MainContent (!isSheetSlideable): the settings drawer docked at the end, min(40 %, 360 vp) or 55 %
      if (this.settingsDocked()) {
        Column() {
          SettingsSheet({
            docked: true,
            dockedExpanded: this.sheetExpanded,
            onToggleExpanded: () => {
              this.sheetExpanded = !this.sheetExpanded;
            },
            onNavigate: (route: string) => {
              AppNav.openRoute(route);
            }
          })
        }
        .width(this.dockedWidth())
        .height('100%')
        .animation({ duration: motion(300) })
        .border({ width: { left: Math.max(0, borderWidthSetting()) },
          color: hexAlpha(this.colors.outlineVariant, 0.3) })
        .shadow(fabShadow())
      }
    }
    .width('100%')
    .height('100%')

      // MainContent: AnimatedVisibility(showFeaturesFall) with fadeIn + slideInVertically(-1/4) over 1 s
      if (this.showFeaturesFall) {
        // onSecondaryContainer at 0.5, drawn by the snowfall library at its own reduced alpha (matched by eye)
        FeaturesFall({ color: hexAlpha(this.colors.onSecondaryContainer, 0.35) })
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.None)
          .transition(TransitionEffect.asymmetric(
            TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -200 }))
              .animation({ duration: motion(1000) }),
            TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 200 }))
              .animation({ duration: motion(1000) })))
      }

      if (this.ui.showSettings && !this.settingsDocked()) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#52000000')
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(250) }))
          .onClick(() => {
            this.ui.showSettings = false;
          })
        // full-size: the drawer panel takes 85 % at the end, its dialogs cover the whole screen
        Column() {
          SettingsSheet({
            onClose: () => {
              this.ui.showSettings = false;
            },
            onNavigate: (route: string) => {
              if (AppNav.openRoute(route)) {
                this.ui.showSettings = false;
              }
            }
          })
        }
        .width('100%')
        .height('100%')
        // ModalNavigationDrawer: the drawer follows a drag towards its edge and closes past a threshold
        .translate({ x: this.drawerDrag })
        .parallelGesture(PanGesture({ direction: PanDirection.Horizontal, distance: 16 })
          .onActionUpdate((e: GestureEvent) => {
            this.drawerDrag = Math.max(0, e.offsetX);
          })
          .onActionEnd((e: GestureEvent) => {
            if (e.offsetX > 100 || e.velocityX > 1000) {
              this.ui.showSettings = false;
            }
            this.getUIContext().animateTo({ duration: motion(200) }, () => {
              this.drawerDrag = 0;
            });
          })
          .onActionCancel(() => {
            this.drawerDrag = 0;
          }))
        .transition(TransitionEffect.translate({ x: 600 }).animation({ duration: motion(300), curve: Curve.EaseOut }))
      }
      // RootDialogs (the DonateDialog is not part of the HarmonyOS build)
      if (this.settings.loaded) {
        TelegramGroupDialog()
        FirstLaunchDialog()
      }
      if (this.updates.show) {
        UpdateSheet()
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_o: Area, n: Area) => {
      this.winW = Number(n.width);
    })
  }

  @Builder
  ListArea() {
      if (this.currentList().length === 0) {
        this.EmptyState()
      } else {
      Stack({ alignContent: Alignment.BottomEnd }) {
        // IS_LAUNCHER_MODE: LauncherScreenSelector grid instead of the cards
        if (this.settings.isScreenSelectionLauncherMode) {
          LauncherGrid({
            screens: this.currentList(),
            showFavorite: this.showFavoriteControls(),
            bottomPadding: this.canSearch() && !this.showSearch ? 64 + 48 : 64
          })
        } else {
        // reverseLayout while a search keyword is typed: the first result sits at the bottom, next to the field
        List({ scroller: this.scroller, space: 12 }) {
          if (!this.reversed() && this.settings.showToolsHistory && this.settings.recentToolIds(10).length > 0) {
            ListItem() {
              RecentToolsCard()
            }
          }
          ForEach(this.reversed() ? this.currentList().slice().reverse() : this.currentList(), (screen: ScreenInfo) => {
            ListItem() {
              ToolCard({
                screen: screen,
                showFavorite: this.showFavoriteControls(),
                isFavorite: this.settings.favoriteScreenList.indexOf(screen.id) >= 0
              })
            }
          }, (screen: ScreenInfo) => `${screen.id}`)
          if (this.reversed() && this.settings.showToolsHistory && this.settings.recentToolIds(10).length > 0) {
            ListItem() {
              RecentToolsCard()
            }
          }
        }
        .width('100%')
        .height('100%')
        .padding({ left: 12, right: 12 })
        .contentStartOffset(12)
        .contentEndOffset(12 + (this.canSearch() && !this.showSearch ? 76 + 48 : 76))
        .stackFromEnd(this.reversed())
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .friction(flingFriction())
        .onDidScroll(() => {
          const y = this.scroller.currentOffset().yOffset;
          this.collapse = Math.max(0, Math.min(LARGE_BAR - SMALL_BAR, y + 12));
        })
        }

        // screen search FAB (SCREEN_SEARCH_ENABLED): small, secondaryContainer, above the clipboard FAB
        if (this.canSearch() && !this.showSearch) {
          Stack() {
            AppIcon({ name: 'Outlined.LayersSearchOutline', color: this.colors.onSecondaryContainer })
          }
          .width(40)
          .height(40)
          .borderRadius(sRadius(corner(12)))
          .backgroundColor(sBg(this.colors.secondaryContainer))
          .drawModifier(shaped(corner(12), this.colors.secondaryContainer, undefined, fabShadow()))
          .shadow(sShadow(fabShadow()))
          .margin({ right: 16, bottom: 16 + 56 + 8 })
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.5, y: 0.5 })))
          .onClick(() => {
            this.showSearch = true;
          })
        }

        // clipboard FAB (allowAutoClipboardPaste == false -> always visible). HarmonyOS lets apps read the
        // clipboard only from the PasteButton security component.
        Column() {
          // the security component can't be clipped: with a drawn shape type it shrinks to a same-coloured
          // circle inside the shaped FAB background (the shape's inscribed circle covers 40 vp)
          PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Normal })
            .width(plainCorners() ? 56 : 40)
            .height(plainCorners() ? 56 : 40)
            .borderRadius(plainCorners() ? corner(16) : 20)
            .iconSize(24)
            .iconColor(this.colors.onTertiaryContainer)
            .backgroundColor(this.colors.tertiaryContainer)
            .onClick((_e: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.pasteFromClipboard();
              }
            })
        }
        .margin(16)
        .padding(plainCorners() ? 0 : 8)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.tertiaryContainer))
        .drawModifier(shaped(corner(16), this.colors.tertiaryContainer, undefined, fabShadow()))
        .shadow(sShadow(fabShadow()))
        .bindSheet($$this.showClipSheet, this.ClipSheet(), {
          height: SheetSize.LARGE,
          dragBar: true,
          showClose: false,
          backgroundColor: this.colors.surfaceContainerLow
        })
      }
      .layoutWeight(1)
      .width('100%')
      }
  }

  @Builder
  ClipSheet() {
    ProcessImagesSheet({
      uris: this.clipUris,
      kind: this.clipKind,
      onDismiss: () => {
        this.showClipSheet = false;
      }
    })
  }

  // Clipboard image(s) -> ProcessImagesPreferenceSheet (uri records, or a copied pixel map saved to cache)
  pasteFromClipboard(): void {
    const board = pasteboard.getSystemPasteboard();
    board.getData().then(async (data: pasteboard.PasteData) => {
      const uris: string[] = [];
      for (let i = 0; i < data.getRecordCount(); i++) {
        const r = data.getRecord(i);
        if (r.uri && r.uri.length > 0) {
          uris.push(r.uri);
        } else if (r.pixelMap) {
          const png = await encode(r.pixelMap, 'image/png', 100);
          const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
          uris.push(writeCache(ctx, `clipboard_${Date.now()}_${i}.png`, png));
        }
      }
      if (uris.length === 0) {
        toasts.showToast({ message: tr('clipboard_paste_invalid_empty') });
      } else {
        this.clipKind = 'image';
        this.clipUris = uris;
        this.showClipSheet = true;
      }
    }).catch(() => {
      toasts.showToast({ message: tr('clipboard_paste_invalid_empty') });
    });
  }
}

class NavItem {
  key: string;
  title: string;
  selectedIcon: string;
  baseIcon: string;

  constructor(key: string, title: string, selectedIcon: string, baseIcon: string) {
    this.key = key;
    this.title = title;
    this.selectedIcon = selectedIcon;
    this.baseIcon = baseIcon;
  }
}
