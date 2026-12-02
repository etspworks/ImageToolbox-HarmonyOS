// Screen.UsageStatistics: UsageStatisticsContent + UsageStatisticsContentImpl. Eight wavy summary cards (app opens,
// tool opens, tools used, successful saves, activity streak, data saved, top format, last tool) and the tools by
// open count with a wavy progress bar; the info FAB opens the info dialog with the reset button.
import { appSettings, K_ACTIVITY_STREAK, K_SAVED_BYTES, K_SUCCESSFUL_SAVES, LastUsedEntry, parseLastUsed }
  from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { currentLanguageTag, tr } from '../common/Strings';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { byIndex, corner, sBg, shaped, sRadius, sShadow } from '../components/Shapes';
import { AlertOverlay } from '../components/AlertOverlay';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { fabShadow, motion, navTransitions } from '../common/Container';
import { findScreen, ScreenInfo } from '../common/Screens';
import { humanSize } from '../common/ImageCore';
import { handleOverlayBack } from '../common/ToolGuard';

@Builder
export function UsageStatisticsPageBuilder(name: string, param: Object) {
  UsageStatisticsPage()
}

// ImageFormat.entries (title, extension) in the source's order, for asSavedFormatLabel
const FORMAT_TITLES: string[][] = [
  ['JPG', 'jpg'], ['JPEG', 'jpeg'], ['MozJPEG', 'jpg'], ['Jpegli', 'jpg'], ['PNG Lossless', 'png'],
  ['PNG Lossy', 'png'], ['OxiPNG', 'png'], ['ImageQuant', 'png'], ['BMP', 'bmp'], ['WEBP Lossless', 'webp'],
  ['WEBP Lossy', 'webp'], ['AV1 Lossless', 'avif'], ['AV1 Lossy', 'avif'], ['AV2 Lossless', 'avif'],
  ['AV2 Lossy', 'avif'], ['HEIC Lossless', 'heic'], ['HEIC Lossy', 'heic'], ['HEIF Lossless', 'heif'],
  ['HEIF Lossy', 'heif'], ['VVC Lossless', 'heif'], ['VVC Lossy', 'heif'], ['JXL Lossless', 'jxl'],
  ['JXL Lossy', 'jxl'], ['Jixel Lossless', 'jxl'], ['Jixel Lossy', 'jxl'], ['TIF', 'tif'], ['TIFF', 'tiff'],
  ['JP2', 'jp2'], ['J2K', 'j2k'], ['QOI', 'qoi'], ['ICO', 'ico'], ['GIF', 'gif']
];

// the first format whose title or extension matches the stored (lower-case) key, else the key in upper case
function savedFormatLabel(key: string): string {
  const k = key.toLowerCase();
  const hit = FORMAT_TITLES.find((f: string[]) => f[0].toLowerCase() === k || f[1] === k);
  return hit !== undefined ? hit[0] : key.toUpperCase();
}

class ToolStat {
  screen: ScreenInfo;
  count: number;
  time: number;

  constructor(screen: ScreenInfo, count: number, time: number) {
    this.screen = screen;
    this.count = count;
    this.time = time;
  }
}

class Summary {
  icon: string;
  titleKey: string;
  value: string;

  constructor(icon: string, titleKey: string, value: string) {
    this.icon = icon;
    this.titleKey = titleKey;
    this.value = value;
  }
}

function sameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}

// asReadableDate: Today HH:mm / Yesterday HH:mm / d MMMM, HH:mm / d MMMM yyyy, HH:mm (No Data when unknown)
export function readableDate(millis: number | undefined): string {
  if (millis === undefined || millis <= 0) {
    return tr('no_data');
  }
  const d = new Date(millis);
  const now = new Date();
  const yesterday = new Date(now.getTime() - 86400000);
  const p = (n: number): string => n < 10 ? `0${n}` : `${n}`;
  const time = `${p(d.getHours())}:${p(d.getMinutes())}`;
  if (sameDay(d, now)) {
    return `${tr('header_today')} ${time}`;
  }
  if (sameDay(d, yesterday)) {
    return `${tr('header_yesterday')} ${time}`;
  }
  let month = '';
  try {
    month = new Intl.DateTimeFormat(currentLanguageTag() || 'en', { month: 'long' }).format(d);
  } catch (e) {
    month = `${d.getMonth() + 1}`;
  }
  return d.getFullYear() === now.getFullYear() ? `${d.getDate()} ${month}, ${time}` :
    `${d.getDate()} ${month} ${d.getFullYear()}, ${time}`;
}

// AutoCornersShape(20.dp, ShapeType.Wavy): a rounded rectangle whose outline undulates
function wavyRect(w: number, h: number, r: number, amp: number, wave: number): string {
  if (w <= 0 || h <= 0) {
    return '';
  }
  const pts: number[][] = [];
  const straightW = w - 2 * r;
  const straightH = h - 2 * r;
  const arc = Math.PI * r / 2;
  const total = 2 * straightW + 2 * straightH + 4 * arc;
  const n = Math.max(8, Math.round(total / wave));
  const k = n / total * 2 * Math.PI;
  const step = 2;
  for (let s = 0; s < total; s += step) {
    let x = 0;
    let y = 0;
    let nx = 0;
    let ny = 0;
    let t = s;
    const seg = (len: number): boolean => {
      if (t <= len) {
        return true;
      }
      t -= len;
      return false;
    };
    if (seg(straightW)) {
      x = r + t; y = 0; nx = 0; ny = -1;
    } else if (seg(arc)) {
      const a = -Math.PI / 2 + t / r;
      x = w - r + r * Math.cos(a); y = r + r * Math.sin(a); nx = Math.cos(a); ny = Math.sin(a);
    } else if (seg(straightH)) {
      x = w; y = r + t; nx = 1; ny = 0;
    } else if (seg(arc)) {
      const a = t / r;
      x = w - r + r * Math.cos(a); y = h - r + r * Math.sin(a); nx = Math.cos(a); ny = Math.sin(a);
    } else if (seg(straightW)) {
      x = w - r - t; y = h; nx = 0; ny = 1;
    } else if (seg(arc)) {
      const a = Math.PI / 2 + t / r;
      x = r + r * Math.cos(a); y = h - r + r * Math.sin(a); nx = Math.cos(a); ny = Math.sin(a);
    } else if (seg(straightH)) {
      x = 0; y = h - r - t; nx = -1; ny = 0;
    } else {
      const a = Math.PI + Math.min(t, arc) / r;
      x = r + r * Math.cos(a); y = r + r * Math.sin(a); nx = Math.cos(a); ny = Math.sin(a);
    }
    const off = amp * (Math.cos(k * s) - 1) / 2;
    pts.push([x + nx * off, y + ny * off]);
  }
  let d = '';
  pts.forEach((p: number[], i: number) => {
    d += `${i === 0 ? 'M' : 'L'}${p[0].toFixed(1)} ${p[1].toFixed(1)} `;
  });
  return d + 'Z';
}

// LinearWavyProgressIndicator: a sine wave of the given length (px). The bar draws it one wavelength longer than the
// progress, clips it at the progress and slides it by one wavelength per second (waveSpeed = wavelength)
function wavePath(len: number, h: number, amp: number, wave: number): string {
  const mid = h / 2;
  let d = `M0 ${mid.toFixed(1)} `;
  for (let x = 2; x <= len; x += 2) {
    d += `L${x.toFixed(1)} ${(mid - amp * Math.sin(2 * Math.PI * x / wave)).toFixed(1)} `;
  }
  return d;
}

const WAVELENGTH = 40; // vp, WavyProgressIndicatorDefaults.LinearDeterminateWavelength

function toolStats(): ToolStat[] {
  const list = parseLastUsed(appSettings.lastUsedTools)
    .map((e: LastUsedEntry) => {
      const s = findScreen(e.id);
      return s ? new ToolStat(s, e.count, e.time) : undefined;
    })
    .filter((t?: ToolStat) => t !== undefined)
    .map((t?: ToolStat) => t!);
  list.sort((a: ToolStat, b: ToolStat) => b.count !== a.count ? b.count - a.count : b.time - a.time);
  return list;
}

function topFormat(): string {
  const counts = appSettings.savedFormatCounts();
  let best = '';
  let max = 0;
  Object.keys(counts).forEach((k: string) => {
    if (counts[k] > max || (counts[k] === max && max > 0 && k > best)) {
      max = counts[k];
      best = k;
    }
  });
  return savedFormatLabel(best);
}

function summariesOf(tools: ToolStat[]): Summary[] {
  const opens = tools.reduce((s: number, t: ToolStat) => s + t.count, 0);
  const last = tools.length > 0 ? tools.reduce((m: number, t: ToolStat) => Math.max(m, t.time), 0) : undefined;
  const bytes = appSettings.getNum(K_SAVED_BYTES, 0);
  return [
    new Summary('Rounded.TouchApp', 'app_opens', `${appSettings.appOpenCount}`),
    new Summary('Rounded.Interests', 'tool_opens', `${opens}`),
    new Summary('Rounded.ServiceToolbox', 'tools_used', `${tools.length}`),
    new Summary('Rounded.Save', 'successful_saves', `${appSettings.getNum(K_SUCCESSFUL_SAVES, 0)}`),
    new Summary('Rounded.LocalFireDepartment', 'activity_streak', `${appSettings.getNum(K_ACTIVITY_STREAK, 0)}`),
    new Summary('Rounded.Database', 'data_saved', humanSize(Math.max(0, bytes))),
    new Summary('Rounded.Crown', 'top_format', topFormat()),
    new Summary('Rounded.DateRange', 'last_tool_opened', readableDate(last))
  ];
}

// One summary card: its wavy outline is recomputed only when the card's own size changes
@ComponentV2
struct SummaryCard {
  @Param @Require s: Summary;
  @Local w: number = 0;
  @Local h: number = 0;
  @Local wavyOutline: string = '';
  colors: ColorScheme = appSettings.colors;

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Path()
        .commands(this.wavyOutline)
        .fill(hexAlpha(this.colors.tertiaryContainer, 0.75))
        .stroke(Color.Transparent)
        .width(this.w)
        .height(this.h)
        .position({ x: 0, y: 0 })
      Row() {
        AppIcon({ name: this.s.icon, color: this.colors.onTertiaryContainer })
        Column() {
          Text(this.s.value.length === 0 || this.s.value === '0' || this.s.value === '0.0' ? tr('not_specified') :
            this.s.value)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(this.colors.onTertiaryContainer)
          Text(tr(this.s.titleKey))
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(hexAlpha(this.colors.onTertiaryContainer, 0.65))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 10 })
      }
      .padding(12)
      .width('100%')
    }
    .width('100%')
    .onAreaChange((_o: Area, n: Area) => {
      const w = n.width as number;
      const h = n.height as number;
      if (w !== this.w || h !== this.h) {
        this.w = w;
        this.h = h;
        this.wavyOutline = wavyRect(vp2px(w), vp2px(h), vp2px(20), vp2px(1.6), vp2px(14));
      }
    })
  }
}

// LinearWavyProgressIndicator(progress, amplitude = if (it >= 0.05f) 0.8f else 0f): the wave keeps moving
@ComponentV2
struct WavyBar {
  @Param progress: number = 0;
  @Local barWidth: number = 0;
  @Local wave: string = '';
  @Local shift: number = -WAVELENGTH;
  colors: ColorScheme = appSettings.colors;

  @Monitor('progress')
  onProgress(): void {
    this.updateWave();
  }

  updateWave(): void {
    const end = this.barWidth * Math.max(0, Math.min(1, this.progress));
    this.wave = this.progress >= 0.05 ? wavePath(vp2px(end + WAVELENGTH), vp2px(16), vp2px(3) * 0.8,
      vp2px(WAVELENGTH)) : `M0 ${vp2px(8)} L${vp2px(end)} ${vp2px(8)}`;
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.progress < 1) {
        Row() {
          Blank()
          Column().width(4).height(4).borderRadius(2).backgroundColor(this.colors.primary)
        }
        .width((this.barWidth * (1 - this.progress) - 12) > 0 ? this.barWidth * (1 - this.progress) - 12 : 0)
        .height(4)
        .borderRadius(2)
        .backgroundColor(this.colors.secondaryContainer)
        .position({ x: this.barWidth * this.progress + 12, y: 6 })
      }
      Stack({ alignContent: Alignment.Start }) {
        Path()
          .commands(this.wave)
          .stroke(this.colors.primary)
          .strokeWidth(4)
          .strokeLineCap(LineCapStyle.Round)
          .fillOpacity(0)
          .width(this.barWidth * Math.min(1, this.progress) + WAVELENGTH)
          .height(16)
          .translate({ x: this.progress >= 0.05 ? this.shift : 0 })
          .onAppear(() => {
            const d = motion(1000);
            if (d <= 0) {
              return;
            }
            this.getUIContext().animateTo({ duration: d, curve: Curve.Linear, iterations: -1 }, () => {
              this.shift = 0;
            });
          })
      }
      .width(this.barWidth * Math.min(1, this.progress))
      .height(16)
      .clip(true)
    }
    .width('100%')
    .height(16)
    .margin({ top: this.progress >= 1 ? 8 : 12 })
    .onAreaChange((_o: Area, n: Area) => {
      const w = n.width as number;
      if (w !== this.barWidth) {
        this.barWidth = w;
        this.updateWave();
      }
    })
  }
}

// ToolUsageStatisticItem
@ComponentV2
struct ToolStatItem {
  @Param @Require t: ToolStat;
  @Param index: number = 0;
  @Param count: number = 1;
  @Param max: number = 1;
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      IconBox({ name: this.t.screen.icon })
      Column() {
        Row() {
          Text(this.t.screen.title)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .flexShrink(1)
            .maxLines(2)
          Text(`${Math.floor(this.t.count / Math.max(1, this.max) * 100)}%`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSecondary)
            .backgroundColor(this.colors.secondary)
            .borderRadius(10)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .margin({ left: 8 })
        }
        Text(tr('tool_usage_subtitle', `${this.t.count}`, readableDate(this.t.time)))
          .fontSize(14)
          .fontColor(this.colors.onSurfaceVariant)
          .opacity(0.75)
          .margin({ top: 2 })
        WavyBar({ progress: this.t.count / Math.max(1, this.max) })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(sRadius(byIndex(this.index, this.count, 24, 4)))
    .backgroundColor(sBg(this.colors.surfaceContainer))
    .drawModifier(shaped(byIndex(this.index, this.count, 24, 4), this.colors.surfaceContainer))
    .onClick(() => AppNav.openTool(this.t.screen))
  }
}

@ComponentV2
export struct UsageStatisticsPage {
  colors: ColorScheme = appSettings.colors;
  @Local collapse: number = 0;
  @Local showInfo: boolean = false;
  @Local navX: number = 0;
  @Local showReset: boolean = false;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
  }

  // parsed and sorted once per change of the statistics (not on every build / item)
  @Computed
  get tools(): ToolStat[] {
    appSettings.ver;
    return toolStats();
  }

  @Computed
  get summaries(): Summary[] {
    return summariesOf(this.tools);
  }

  @Builder
  StatsCard() {
    Column({ space: 3 }) {
      ForEach([0, 2, 4, 6], (row: number) => {
        Row({ space: 3 }) {
          SummaryCard({ s: this.summaries[row] }).layoutWeight(1)
          SummaryCard({ s: this.summaries[row + 1] }).layoutWeight(1)
        }
        .width('100%')
      }, (row: number) => `${row}_${this.summaries[row].value}_${this.summaries[row + 1].value}`)
    }
    .width('100%')
    .margin({ bottom: 4 })
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        Column() {
          LargeTopBar({ title: tr('usage_statistics'), collapse: this.collapse })
          // LazyColumn: only the visible tool rows (plus a few cached) are built
          List({ scroller: this.scroller, space: 4 }) {
            ListItem() {
              this.StatsCard()
            }

            if (this.tools.length === 0) {
              ListItem() {
                Row() {
                  IconBox({ name: 'Outlined.FinanceMode' })
                  Column() {
                    Text(tr('no_usage_statistics')).fontSize(16).fontWeight(FontWeight.Medium)
                      .fontColor(this.colors.onSurface)
                    Text(tr('no_usage_statistics_sub')).fontSize(14).fontColor(this.colors.onSurfaceVariant)
                      .opacity(0.75)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  .margin({ left: 16 })
                }
                .width('100%')
                .padding(16)
                .borderRadius(24)
                .backgroundColor(this.colors.surfaceContainer)
              }
            } else {
              Repeat<ToolStat>(this.tools)
                .each((ri: RepeatItem<ToolStat>) => {
                  ListItem() {
                    ToolStatItem({ t: ri.item, index: ri.index, count: this.tools.length, max: this.tools[0].count })
                  }
                })
                .virtualScroll({ totalCount: this.tools.length })
                .key((t: ToolStat) => `${t.screen.id}_${t.count}_${t.time}`)
            }
          }
          .cachedCount(4)
          .padding({ left: 12, right: 12 })
          .contentStartOffset(12)
          .contentEndOffset(92 + this.navBarHeight)
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onDidScroll(() => {
            this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
          })
        }
        .width('100%')
        .height('100%')

        Stack() {
          AppIcon({ name: 'Outlined.Info', color: this.colors.onPrimaryContainer })
        }
        .width(56)
        .height(56)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.primaryContainer))
        .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
        .shadow(sShadow(fabShadow()))
        .margin({ right: 16, bottom: 16 + this.navBarHeight })
        .accessibilityText(tr('usage_statistics'))
        .onClick(() => {
          this.showInfo = true;
        })

        if (this.showInfo) {
          AlertOverlay({
            icon: 'Outlined.FinanceMode',
            title: tr('usage_statistics'),
            text: tr('usage_statistics_info'),
            confirmText: tr('close'),
            dismissText: tr('reset_usage_statistics'),
            dismissIcon: 'Outlined.DeleteSweep',
            dismissColor: this.colors.errorContainer,
            dismissContentColor: this.colors.onErrorContainer,
            onConfirm: () => {
              this.showInfo = false;
            },
            onDismiss: () => {
              this.showInfo = false;
            },
            onDismissButton: () => {
              this.showReset = true;
            }
          })
        }
        if (this.showReset) {
          // ResetDialog
          AlertOverlay({
            icon: 'Outlined.DeleteSweep',
            title: tr('reset_usage_statistics'),
            text: tr('reset_usage_statistics_sub'),
            confirmText: tr('close'),
            dismissText: tr('reset'),
            onConfirm: () => {
              this.showReset = false;
            },
            onDismiss: () => {
              this.showReset = false;
            },
            onDismissButton: () => {
              this.showInfo = false;
              this.showReset = false;
              appSettings.resetUsageStatistics();
            }
          })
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
