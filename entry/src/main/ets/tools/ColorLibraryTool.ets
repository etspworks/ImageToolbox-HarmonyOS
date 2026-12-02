import { common } from '@kit.AbilityKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { fabShadow, motion } from '../common/Container';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { ColorWithNameItem, rgbHex } from '../components/ColorWithNameItem';
import { CopyColorDialog } from '../components/CopyColorDialog';
import { allColorNames, ColorWithName, initColorNames } from '../common/ColorNames';

const FAVORITES_KEY = 'FavoriteColors';

// Port of feature/color-library: ColorLibraryContent + ColorLibraryComponent (+ FavoriteColors savable)
@ComponentV2
export struct ColorLibraryTool {
  colors: ColorScheme = appSettings.colors;
  @Local shown: ColorWithName[] = [];
  @Local loaded: boolean = false;
  @Local searchKeyword: string = '';
  @Local isSearching: boolean = false;
  @Local favorites: string[] = [];
  @Local copyTarget: number = -1;
  @Local copyName: string = '';
  @Local collapse: number = 0;
  @Local columns: number = 2;
  @Local navBarHeight: number = 0;
  @Local firstIndex: number = 0;
  @Local dragging: boolean = false;
  @Local thumbY: number = 0;
  private baseColors: ColorWithName[] = [];
  private scroller: Scroller = new Scroller();
  private searchTimer: number = -1;

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    try {
      const saved = JSON.parse(appSettings.getStr(FAVORITES_KEY, '[]')) as string[];
      this.favorites = Array.isArray(saved) ? saved : [];
    } catch (e) {
      this.favorites = [];
    }
    // loaded off the first frame, as the source's componentScope.launch
    setTimeout(() => {
      const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
      if (ctx) {
        initColorNames(ctx);
      }
      this.setColors(allColorNames());
      this.applyFavoritesOrder();
      this.loaded = true;
    }, 16);
  }

  aboutToDisappear(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
    }
  }

  setColors(list: ColorWithName[]): void {
    this.baseColors = list;
    this.shown = list;
  }

  // baseColors.sortedBy { it.name !in favorite } (stable)
  applyFavoritesOrder(): void {
    const fav = new Set<string>(this.favorites);
    const first = this.baseColors.filter((c: ColorWithName) => fav.has(c.name));
    const rest = this.baseColors.filter((c: ColorWithName) => !fav.has(c.name));
    this.setColors(first.concat(rest));
    if (this.searchKeyword.trim().length > 0) {
      this.runSearch();
    }
  }

  toggleFavorite(c: ColorWithName): void {
    const i = this.favorites.indexOf(c.name);
    const next = this.favorites.slice();
    if (i >= 0) {
      next.splice(i, 1);
    } else {
      next.push(c.name);
    }
    this.favorites = next;
    appSettings.put(FAVORITES_KEY, JSON.stringify(next));
    this.applyFavoritesOrder();
  }

  updateSearch(keyword: string): void {
    this.searchKeyword = keyword;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    if (keyword.trim().length === 0) {
      this.runSearch();
      return;
    }
    this.searchTimer = setTimeout(() => {
      this.searchTimer = -1;
      this.runSearch();
    }, 350);
  }

  runSearch(): void {
    const k = this.searchKeyword;
    if (k.trim().length === 0) {
      this.shown = this.baseColors;
      return;
    }
    const kl = k.toLowerCase();
    this.shown = this.baseColors.filter((c: ColorWithName) => {
      const n = c.name.toLowerCase();
      return n.includes(kl) || kl.includes(n) || rgbHex(c.color).toLowerCase().includes(kl);
    });
  }

  // label: first visible item's first letter (uppercase), "..." for digits
  fastLabel(): string {
    const c = this.shown[this.firstIndex];
    if (c === undefined || c.name.length === 0) {
      return '';
    }
    const ch = c.name.charAt(0).toUpperCase();
    return /^[0-9]+$/.test(ch) ? '...' : ch;
  }

  @Builder
  BottomBar() {
    if (this.isSearching) {
      Row() {
        Row() {
          TextInput({ text: this.searchKeyword, placeholder: tr('search_here') })
            .layoutWeight(1)
            .maxLines(1)
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .backgroundColor(Color.Transparent)
            .enterKeyType(EnterKeyType.Search)
            .defaultFocus(true)
            .onChange((v: string) => {
              if (v !== this.searchKeyword) {
                this.updateSearch(v);
              }
            })
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .margin({ right: 4 })
          .opacity(this.searchKeyword.length > 0 ? 1 : 0.5)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('close'))
          .onClick(() => {
            if (this.searchKeyword.trim().length > 0) {
              this.updateSearch('');
            } else {
              this.isSearching = false;
              this.getUIContext().getFocusController().clearFocus();
            }
          })
        }
        .width('100%')
        .height(56)
        .padding({ left: 8 })
        .borderRadius(28)
        .border({ width: 1, color: this.colors.outline })
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
      .backgroundColor(this.colors.surfaceContainer)
      .border({ width: { top: 1 }, color: this.colors.outlineVariant })
      .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
    } else {
      Row() {
        Stack() {
          AppIcon({ name: 'Outlined.Search', color: this.colors.onPrimaryContainer })
        }
        .width(56)
        .height(56)
        .borderRadius(Sh.sRadius(Sh.corner(16)))
        .backgroundColor(Sh.sBg(this.colors.primaryContainer))
        .drawModifier(Sh.shaped(Sh.corner(16), this.colors.primaryContainer, undefined, fabShadow()))
        .shadow(Sh.sShadow(fabShadow()))
        .accessibilityText(tr('search_here'))
        .onClick(() => {
          this.isSearching = true;
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
      // fabAlignment, BottomCenter -> BottomEnd
      .justifyContent(appSettings.num('alignment', 1) === 0 ? FlexAlign.Start : FlexAlign.End)
      .hitTestBehavior(HitTestMode.Transparent)
      .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
    }
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('color_library'),
          collapse: this.collapse
        })

        Stack() {
          if (this.shown.length > 0) {
            Grid(this.scroller) {
              Repeat<ColorWithName>(this.shown)
                .each((ri: RepeatItem<ColorWithName>) => {
                  GridItem() {
                    ColorWithNameItem({
                      color: ri.item.color,
                      name: ri.item.name,
                      hasFavorite: true,
                      isFavorite: this.favorites.indexOf(ri.item.name) >= 0,
                      onToggleFavorite: () => this.toggleFavorite(ri.item),
                      onCopy: (name: string) => {
                        this.copyName = name;
                        this.copyTarget = ri.item.color;
                      }
                    })
                  }
                })
                .virtualScroll({ totalCount: this.shown.length })
                .key((c: ColorWithName) => `${c.color}_${c.name}`)
            }
            // GridCells.Adaptive(180.dp)
            .columnsTemplate(new Array<string>(this.columns).fill('1fr').join(' '))
            .columnsGap(4)
            .rowsGap(4)
            .padding({ left: 12, right: 12, top: 12, bottom: 100 + this.navBarHeight })
            .cachedCount(4)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .width('100%')
            .height('100%')
            .onAreaChange((_o: Area, n: Area) => {
              const w = Number(n.width) - 24;
              this.columns = Math.max(1, Math.floor((w + 4) / (180 + 4)));
            })
            .onDidScroll(() => {
              this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
            })
            .onScrollIndex((first: number) => {
              this.firstIndex = first;
            })

            // VerticalFastScroller (primary thumb on a tonal track) + Material3FastScrollIndicator
            ScrollBar({ scroller: this.scroller, direction: ScrollBarDirection.Vertical, state: BarState.On }) {
              Column()
                .width(6)
                .height(56)
                .borderRadius(3)
                .backgroundColor(this.colors.primary)
            }
            .width(16)
            .height('100%')
            .padding({ top: 12, bottom: 100 + this.navBarHeight })
            .position({ right: 0, top: 0 })
            .onTouch((e: TouchEvent) => {
              if (e.type === TouchType.Down) {
                this.dragging = true;
              } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
                this.dragging = false;
              }
              if (e.touches.length > 0) {
                this.thumbY = e.touches[0].y;
              }
            })

            if (this.dragging && this.fastLabel().length > 0) {
              Text(this.fastLabel())
                .fontSize(28)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onPrimary)
                .textAlign(TextAlign.Center)
                .width(64)
                .height(64)
                .borderRadius({ topLeft: 32, topRight: 32, bottomLeft: 32, bottomRight: 4 })
                .backgroundColor(this.colors.primary)
                .position({ right: 30, top: Math.max(0, this.thumbY - 64) })
            }
          } else if (this.isSearching && this.loaded) {
            Column() {
              Blank().layoutWeight(1)
              Text(tr('nothing_found_by_search'))
                .fontSize(18)
                .textAlign(TextAlign.Center)
                .fontColor(this.colors.onSurface)
                .padding({ left: 24, right: 24, top: 8, bottom: 8 })
              AppIcon({ name: 'Outlined.SearchOff', color: this.colors.onSurface, iconSize: 140 })
              Blank().layoutWeight(1)
            }
            .width('100%')
            .height('100%')
          } else {
            LoadingProgress().width(48).height(48).color(this.colors.primary)
          }
        }
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      Column() {
        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .hitTestBehavior(HitTestMode.Transparent)

      if (this.copyTarget !== -1) {
        CopyColorDialog({
          color: this.copyTarget,
          name: this.copyName,
          onClose: () => {
            this.copyTarget = -1;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
