// Screen.AppLogs: AppLogsContent + AppLogsComponent + LogLineItem. The log lines newest first, a share FAB (the
// logs export) and a search FAB that turns the bottom bar into a search field; refreshed every 2 s and by pulling.
import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { tr } from '../common/Strings';
import { AppIcon } from '../components/AppIcon';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { MarqueeRow } from '../components/Marquee';
import { fabShadow, navTransitions } from '../common/Container';
import { LogLine, Logger } from '../common/Logger';
import { handleOverlayBack } from '../common/ToolGuard';
import { shareLogsExport } from './SettingsActions';

@Builder
export function AppLogsPageBuilder(name: string, param: Object) {
  AppLogsPage()
}

class Piece {
  text: string;
  hit: boolean;

  constructor(text: string, hit: boolean) {
    this.text = text;
    this.hit = hit;
  }
}

// highlightedLogLine: every match of the query (ignoring case) on tertiary / onTertiary, semi bold
function pieces(text: string, query: string): Piece[] {
  if (query.trim().length === 0) {
    return [new Piece(text, false)];
  }
  const res: Piece[] = [];
  const lower = text.toLowerCase();
  const q = query.toLowerCase();
  let start = 0;
  while (start < text.length) {
    const at = lower.indexOf(q, start);
    if (at < 0) {
      res.push(new Piece(text.substring(start), false));
      break;
    }
    if (at > start) {
      res.push(new Piece(text.substring(start, at), false));
    }
    res.push(new Piece(text.substring(at, at + q.length), true));
    start = at + q.length;
  }
  return res;
}

const LOG_REFRESH_INTERVAL = 2000;

@ComponentV2
export struct AppLogsPage {
  colors: ColorScheme = appSettings.colors;
  @Local lines: LogLine[] = [];
  @Local navX: number = 0;
  @Local query: string = '';
  @Local showSearch: boolean = false;
  @Local refreshing: boolean = true;
  @Local searchLoading: boolean = false;
  @Local sending: boolean = false;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  private timer: number = -1;
  private searchTimer: number = -1;
  private lastSize: number = -1;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.refresh(true);
    this.timer = setInterval(() => this.refresh(false), LOG_REFRESH_INTERVAL);
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
    clearTimeout(this.searchTimer);
  }

  refresh(showLoading: boolean): void {
    const size = Logger.size();
    if (!showLoading && size === this.lastSize) {
      return;
    }
    if (showLoading) {
      this.refreshing = true;
    }
    this.lastSize = size;
    this.lines = Logger.readLines(this.query).reverse();
    this.refreshing = false;
  }

  // updateSearchQuery: the search runs 400 ms after the last change
  updateQuery(q: string): void {
    this.query = q;
    this.searchLoading = true;
    clearTimeout(this.searchTimer);
    this.searchTimer = setTimeout(() => {
      this.lines = Logger.readLines(this.query).reverse();
      this.searchLoading = false;
    }, 400);
  }

  closeSearch(): void {
    this.updateQuery('');
    this.showSearch = false;
  }

  async share(): Promise<void> {
    this.sending = true;
    try {
      await shareLogsExport();
    } catch (e) {
      Logger.error('AppLogs', e as Error);
    }
    this.sending = false;
  }

  @Builder
  TopBar() {
    Row() {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('close'))
      .onClick(() => {
        if (this.showSearch) {
          this.closeSearch();
        } else {
          AppNav.back();
        }
      })
      Column() {
        MarqueeRow() {
          Text(tr('app_logs'))
            .fontSize(22)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .maxLines(1)
        }
      }
      .layoutWeight(1)
      .margin({ left: 4 })
      TopAppBarEmoji()
    }
    .width('100%')
    .height(64 + this.statusBarHeight)
    .padding({ top: this.statusBarHeight, left: 4, right: 4 })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  LineItem(line: LogLine) {
    Row({ space: 10 }) {
      Text(`${line.number}`)
        .constraintSize({ minWidth: 44 })
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontFamily('monospace')
        .fontColor(this.colors.primary)
      Text() {
        ForEach(pieces(line.text, this.query), (p: Piece) => {
          if (p.hit) {
            Span(p.text)
              .fontColor(this.colors.onTertiary)
              .fontWeight(FontWeight.Medium)
              .textBackgroundStyle({ color: this.colors.tertiary, radius: 0 })
          } else {
            Span(p.text).fontColor(this.colors.onSurface)
          }
        }, (p: Piece, i: number) => `${i}_${p.hit}_${p.text}`)
      }
      .layoutWeight(1)
      .fontSize(12)
      .lineHeight(16)
      .fontFamily('monospace')
      .copyOption(CopyOptions.LocalDevice)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(4)
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  @Builder
  NothingFound() {
    Column() {
      Blank()
      Text(tr('nothing_found_by_search'))
        .fontSize(18)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurface)
        .padding({ left: 24, right: 24, top: 8, bottom: 8 })
      AppIcon({ name: 'Outlined.SearchOff', color: this.colors.onSurface, iconSize: 140 })
      Blank()
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  Fab(icon: string, container: string, content: string, width: number, label: string, busy: boolean,
    action: () => void) {
    Stack() {
      if (busy) {
        LoadingProgress().width(24).height(24).color(this.colors.primary)
      } else {
        AppIcon({ name: icon, color: content })
      }
    }
    .width(width)
    .height(56)
    .borderRadius(16)
    .backgroundColor(container)
    .shadow(fabShadow())
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  BottomBar() {
    if (this.showSearch) {
      // RoundedTextField (circle shape) on surfaceContainer with the horizontal stroke on top
      Column() {
        Row() {
          TextInput({ text: this.query, placeholder: tr('search_here') })
            .layoutWeight(1)
            .height(56)
            .fontSize(16)
            .backgroundColor(Color.Transparent)
            .placeholderColor(this.colors.onSurfaceVariant)
            .enterKeyType(EnterKeyType.Search)
            .defaultFocus(true)
            .onChange((v: string) => this.updateQuery(v))
          if (this.searchLoading) {
            LoadingProgress().width(24).height(24).color(this.colors.primary).margin({ right: 12 })
          } else {
            Button({ type: ButtonType.Circle }) {
              AppIcon({
                name: 'Rounded.Close',
                color: this.colors.onSurface
              }).opacity(this.query.length > 0 ? 1 : 0.5)
            }
            .width(40)
            .height(40)
            .margin({ right: 8 })
            .backgroundColor(Color.Transparent)
            .accessibilityText(tr('close'))
            .onClick(() => {
              if (this.query.trim().length > 0) {
                this.updateQuery('');
              } else {
                this.showSearch = false;
              }
            })
          }
        }
        .width('100%')
        .padding({ left: 8 })
        .borderRadius(28)
        .border({ width: 1, color: this.colors.outline })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
      .backgroundColor(this.colors.surfaceContainer)
      .border({ width: { top: 1 }, color: this.colors.outlineVariant })
    } else {
      Row({ space: 8 }) {
        this.Fab('Outlined.Share', this.colors.secondaryContainer, this.colors.onSecondaryContainer, 42,
          tr('share'), this.sending, () => {
            this.share();
          })
        this.Fab('Outlined.Search', this.colors.primaryContainer, this.colors.onPrimaryContainer, 56,
          tr('search_here'), false, () => {
            this.showSearch = true;
          })
      }
      .padding({ right: 16, bottom: 16 + this.navBarHeight })
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          this.TopBar()
          Refresh({ refreshing: $$this.refreshing }) {
            if (this.lines.length === 0 && !this.refreshing && !this.searchLoading) {
              this.NothingFound()
            } else {
              List({ space: 6 }) {
                ForEach(this.lines, (line: LogLine) => {
                  ListItem() {
                    this.LineItem(line)
                  }
                }, (line: LogLine) => `${line.number}_${this.query}`)
              }
              .width('100%')
              .height('100%')
              .padding({ left: 12, right: 12 })
              .contentStartOffset(12)
              .contentEndOffset(96 + this.navBarHeight)
              .scrollBar(BarState.Auto)
            }
          }
          .onRefreshing(() => this.refresh(true))
          .layoutWeight(1)
        }
        .width('100%')
        .height('100%')

        this.BottomBar()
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
      if (this.showSearch) {
        this.closeSearch();
        return true;
      }
      AppNav.popped();
      return false;
    })
  }
}
