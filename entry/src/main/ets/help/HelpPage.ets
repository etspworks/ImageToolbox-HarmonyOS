// Screen.Help(categoryName, tipId): HelpContent / HelpComponent. Without arguments the category list
// (HelpListContent), with a category its tips (TutorialCategoryContent), with a tip its pages and steps
// (TutorialDetailContent) plus "Open tool" for the tip's deep link. The list screens have a search FAB that turns into
// a search field at the bottom (HelpScaffold); the search runs 350 ms after typing over the titles, subtitles,
// category texts and page texts, in the app language and in English.
import { appSettings, K_FAB_ALIGNMENT } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { tr, trEnglish } from '../common/Strings';
import { findScreen } from '../common/Screens';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { byIndex, corner, sBg, shaped, sRadius, sShadow } from '../components/Shapes';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { containerBorder, fabShadow, navTransitions } from '../common/Container';
import { handleOverlayBack, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { HELP_CATEGORIES, HELP_TIPS, HelpCategoryData, HelpPageData, HelpTipData } from './HelpData';

export class HelpArgs {
  category: string = '';
  tipId: string = '';

  constructor(category: string, tipId: string) {
    this.category = category;
    this.tipId = tipId;
  }
}

export class SettingsArgs {
  target: string = '';

  constructor(target: string) {
    this.target = target;
  }
}

@Builder
export function HelpPageBuilder(name: string, param: Object) {
  HelpPage({ args: (param as HelpArgs | null) ?? new HelpArgs('', '') })
}

const STATE_CATEGORIES = 0;
const STATE_CATEGORY = 1;
const STATE_DETAILS = 2;

function matches(key: string, keyword: string): boolean {
  const k = keyword.toLowerCase();
  return tr(key).toLowerCase().indexOf(k) >= 0 || trEnglish(key).toLowerCase().indexOf(k) >= 0;
}

function categoryOf(key: string): HelpCategoryData | undefined {
  return HELP_CATEGORIES.find((c: HelpCategoryData) => c.key === key);
}

function tipMatches(tip: HelpTipData, keyword: string): boolean {
  const cat = categoryOf(tip.category);
  return matches(tip.title, keyword) || matches(tip.subtitle, keyword) ||
    (cat !== undefined && (matches(cat.title, keyword) || matches(cat.subtitle, keyword))) ||
  tip.pages.some((p: HelpPageData) => matches(p.title, keyword) || matches(p.description, keyword) ||
  p.steps.some((s: string) => matches(s, keyword)));
}

// the tip's deepLink
export function openHelpLink(link: string): void {
  if (link === 'main') {
    AppNav.popped();
    AppNav.stack.clear();
  } else if (link.startsWith('tool:')) {
    const id = parseInt(link.substring(5), 10);
    const screen = findScreen(id);
    if (screen) {
      AppNav.openTool(screen);
    } else {
      AppNav.open('Tool', id);
    }
  } else if (link.startsWith('settings:')) {
    AppNav.open('Settings', new SettingsArgs(link.substring(9)));
  } else if (link.startsWith('route:')) {
    AppNav.open(link.substring(6));
  }
}

@ComponentV2
struct HelpPage {
  @Param args: HelpArgs = new HelpArgs('', '');
  colors: ColorScheme = appSettings.colors;
  @Local collapse: number = 0;
  @Local navX: number = 0;
  @Local navBarHeight: number = 0;
  @Local searching: boolean = false;
  @Local keyword: string = '';
  @Local searchFocused: boolean = false;
  @Local filtered: HelpTipData[] = [];
  private scroller: Scroller = new Scroller();
  private searchTimer: number = -1;
  private searchBack: () => void = () => this.setSearching(false);

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.filtered = this.baseTips();
  }

  aboutToDisappear(): void {
    if (this.searching) {
      popBackHandler(this.searchBack);
    }
    clearTimeout(this.searchTimer);
  }

  state(): number {
    if (this.args.tipId.length > 0 && this.tip() !== undefined) {
      return STATE_DETAILS;
    }
    if (this.args.category.length > 0 && categoryOf(this.args.category) !== undefined) {
      return STATE_CATEGORY;
    }
    return STATE_CATEGORIES;
  }

  tip(): HelpTipData | undefined {
    return HELP_TIPS.find((t: HelpTipData) => t.id === this.args.tipId);
  }

  baseTips(): HelpTipData[] {
    const cat = categoryOf(this.args.category);
    return cat !== undefined ? HELP_TIPS.filter((t: HelpTipData) => t.category === cat.key) : HELP_TIPS;
  }

  title(): string {
    const s = this.state();
    if (s === STATE_DETAILS) {
      return tr(this.tip()!.title);
    }
    if (s === STATE_CATEGORY) {
      return tr(categoryOf(this.args.category)!.title);
    }
    return tr('help_tips');
  }

  setSearching(v: boolean): void {
    if (v === this.searching) {
      return;
    }
    this.searching = v;
    if (v) {
      pushBackHandler(this.searchBack);
    } else {
      popBackHandler(this.searchBack);
      this.updateSearch('');
    }
  }

  updateSearch(k: string): void {
    this.keyword = k;
    clearTimeout(this.searchTimer);
    if (k.trim().length === 0) {
      this.filtered = this.baseTips();
      return;
    }
    // debouncedImageCalculation(delay = 350)
    this.searchTimer = setTimeout(() => {
      const kw = this.keyword;
      this.filtered = kw.trim().length === 0 ? this.baseTips() :
      this.baseTips().filter((t: HelpTipData) => tipMatches(t, kw));
    }, 350);
  }

  openCategory(c: HelpCategoryData): void {
    AppNav.open('Help', new HelpArgs(c.key, ''));
  }

  openTip(t: HelpTipData): void {
    AppNav.open('Help', new HelpArgs(t.category, t.id));
  }

  // PreferenceItem(title, subtitle, startIcon, shape = byIndex)
  @Builder
  Item(icon: string, title: string, subtitle: string, index: number, size: number, onClick: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(subtitle).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })
    }
    .width('100%')
    .padding(12)
    .border(containerBorder(this.colors))
    .borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .drawModifier(shaped(byIndex(index, size), this.colors.surfaceContainerLow))
    .onClick(onClick)
  }

  @Builder
  Empty() {
    // HelpSearchEmptyContent
    Column() {
      Blank().layoutWeight(1)
      Text(tr('nothing_found_by_search'))
        .fontSize(18)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurface)
        .padding({ left: 24, right: 24, top: 8, bottom: 8 })
      AppIcon({ name: 'Outlined.SearchOff', color: this.colors.onSurface, iconSize: 140 })
      Blank().layoutWeight(2)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  StepItem(n: number, text: string, index: number, size: number) {
    Row({ space: 12 }) {
      Text(`${n}`)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.colors.onPrimaryContainer)
        .textAlign(TextAlign.Center)
        .width(28)
        .height(28)
        .borderRadius(14)
        .backgroundColor(this.colors.primaryContainer)
      Text(text)
        .fontSize(14)
        .fontColor(this.colors.onSurfaceVariant)
        .layoutWeight(1)
        .margin({ top: 4 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding(8)
    .border(containerBorder(this.colors))
    .borderRadius(sRadius(byIndex(index, size)))
    .backgroundColor(sBg(this.colors.surfaceContainerLowest))
    .drawModifier(shaped(byIndex(index, size), this.colors.surfaceContainerLowest))
  }

  @Builder
  PageItem(p: HelpPageData) {
    // TutorialPageItem
    Column({ space: 12 }) {
      Text(tr(p.title)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
      Text(tr(p.description)).fontSize(16).fontColor(this.colors.onSurfaceVariant)
      Column({ space: 4 }) {
        ForEach(p.steps, (s: string, i: number) => {
          this.StepItem(i + 1, tr(s), i, p.steps.length)
        }, (s: string) => s)
      }
      .margin({ top: 12 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  Details() {
    Column({ space: 12 }) {
      ForEach(this.tip()!.pages, (p: HelpPageData) => {
        this.PageItem(p)
      }, (p: HelpPageData) => p.title)
      if (this.tip()!.link.length > 0) {
        // EnhancedButton: Open tool
        Row() {
          AppIcon({ name: 'Rounded.OpenInNew', color: this.colors.onPrimary })
          Text(tr('open_tool'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onPrimary)
            .margin({ left: 8 })
        }
        .width('100%')
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(24)
        .backgroundColor(this.colors.primary)
        .margin({ top: 12 })
        .onClick(() => openHelpLink(this.tip()!.link))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
  }

  @Builder
  Lists() {
    if (this.state() === STATE_CATEGORIES && this.keyword.trim().length === 0) {
      Column({ space: 4 }) {
        ForEach(HELP_CATEGORIES, (c: HelpCategoryData, i: number) => {
          this.Item(c.icon, tr(c.title), tr(c.subtitle), i, HELP_CATEGORIES.length, () => this.openCategory(c))
        }, (c: HelpCategoryData) => c.key)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 104 + this.navBarHeight })
    } else if (this.filtered.length > 0) {
      Column({ space: 4 }) {
        ForEach(this.filtered, (t: HelpTipData, i: number) => {
          this.Item(t.icon, tr(t.title), tr(t.subtitle), i, this.filtered.length, () => this.openTip(t))
        }, (t: HelpTipData, i: number) => `${t.id}_${i}_${this.filtered.length}`)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 104 + this.navBarHeight })
    }
  }

  fabAlign(): Alignment {
    // fabAlignment, BottomCenter -> BottomEnd
    return appSettings.num(K_FAB_ALIGNMENT, 1) === 0 ? Alignment.BottomStart : Alignment.BottomEnd;
  }

  @Builder
  SearchBar() {
    // the search field at the bottom (RoundedTextField, circle shape, close / clear end icon)
    Row() {
      TextInput({ text: this.keyword, placeholder: tr('search_here') })
        .layoutWeight(1)
        .height(52)
        .fontSize(16)
        .backgroundColor(Color.Transparent)
        .enterKeyType(EnterKeyType.Search)
        .defaultFocus(true)
        .onFocus(() => {
          this.searchFocused = true;
        })
        .onBlur(() => {
          this.searchFocused = false;
        })
        .onChange((v: string) => this.updateSearch(v))
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
      }
      .width(40)
      .height(40)
      .margin({ right: 4 })
      .opacity(this.keyword.length > 0 ? 1 : 0.5)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('close'))
      .onClick(() => {
        if (this.keyword.trim().length > 0) {
          this.updateSearch('');
        } else {
          this.setSearching(false);
        }
      })
    }
    .width('100%')
    .borderRadius(26)
    .border(this.searchFocused ? { width: 2, color: this.colors.primary } :
      { width: 1, color: this.colors.outlineVariant })
    .backgroundColor(this.colors.surfaceContainerHighest)
  }

  build() {
    NavDestination() {
      Stack({ alignContent: this.fabAlign() }) {
        Column() {
          LargeTopBar({ title: this.title(), collapse: this.collapse })
          if (this.state() !== STATE_DETAILS && this.keyword.trim().length > 0 && this.filtered.length === 0) {
            Column() {
              this.Empty()
            }
            .layoutWeight(1)
          } else {
            Scroll(this.scroller) {
              if (this.state() === STATE_DETAILS) {
                this.Details()
              } else {
                this.Lists()
              }
            }
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .align(Alignment.Top)
            .edgeEffect(EdgeEffect.Spring)
            .onDidScroll(() => {
              this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
            })
          }
          if (this.searching) {
            Column() {
              this.SearchBar()
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
            .backgroundColor(this.colors.surfaceContainer)
            .border({ width: { top: 1 }, color: this.colors.outlineVariant })
          }
        }
        .width('100%')
        .height('100%')

        if (this.state() !== STATE_DETAILS && !this.searching) {
          // EnhancedFloatingActionButton(Search)
          Stack() {
            AppIcon({ name: 'Outlined.Search', color: this.colors.onPrimaryContainer })
          }
          .width(56)
          .height(56)
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.primaryContainer))
          .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
          .shadow(sShadow(fabShadow()))
          .margin({ left: 16, right: 16, bottom: 16 + this.navBarHeight })
          .accessibilityText(tr('search_here'))
          .onClick(() => this.setSearching(true))
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
    }
    .hideTitleBar(true)
    .translate({ x: `${this.navX}%` })
    .customTransition((op: NavigationOperation, isEnter: boolean) =>
      navTransitions(op, isEnter, (x: number) => {
        this.navX = x;
      }))
    .onBackPressed(() => {
      if (handleOverlayBack()) {
        return true;
      }
      AppNav.popped();
      return false;
    })
  }
}
