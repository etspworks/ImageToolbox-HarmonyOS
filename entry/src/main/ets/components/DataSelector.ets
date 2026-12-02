import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { iconContainerColor, iconContentColor } from './IconBox';
import { showConfetti } from '../common/Confetti';
import { cssColor } from '../common/ColorUtil';
import { motion } from '../common/Container';
import { LengthMetrics } from '@kit.ArkUI';
import { corner, sBg, shaped, sRadius } from './Shapes';
import { image } from '@kit.ImageKit';

@Builder
function noBeforeExpand() {
}

// DataSelector: TitleItem (icon + title), expand arrow when spanCount > 1, chips (36 vp) in a horizontal
// staggered grid of spanCount lanes (1 lane while collapsed); each entry goes to the shorter lane
@ComponentV2
export struct DataSelector {
  @Param title: string = '';
  @Param icon: string = '';
  @Param entries: string[] = [];
  @Param selected: number = 0;
  @Param spanCount: number = 1;
  @Param initialExpanded: boolean = false;
  @Param selectedColor: string = '';
  @Param selectedContentColor: string = '';
  @Param isEnabled: boolean = true;
  @Event onSelect: (index: number) => void = () => {
  };
  // behaveAsContainer: Modifier.container(shape = large) around the selector (settings items bring their own)
  @Param behaveAsContainer: boolean = false;
  @Param badge: string = '';
  // the container's corners (ShapeDefaults.top / center / bottom ...)
  @Param radius: BorderRadiuses | number = 20;
  // container colour while behaveAsContainer ('' = surfaceContainerLow)
  @Param containerColor: string = '';
  // a 20 vp gradient square before each chip's text ([start, end] ARGB per entry; empty = none)
  @Param chipSwatches: number[][] = [];
  // itemEqualityDelegate for several selected entries (Compression Lab formats); empty = `selected` only
  @Param selectedIndices: number[] = [];
  // canExpand = false with several lanes' worth of chips: all chips in a wrapping flow (FlowRow)
  @Param wrap: boolean = false;
  // a 28 vp picture before each chip's text (Fractal Type previews; undefined = none yet)
  @Param chipImages: (image.PixelMap | undefined)[] = [];
  @Param chipHeight: number = 36;
  // minSpanCount: the lanes while collapsed
  @Param minSpanCount: number = 1;
  // beforeExpandAction: buttons between the title and the expand arrow
  @BuilderParam beforeExpand: () => void = noBeforeExpand;
  @Param hasBeforeExpand: boolean = false;
  // a favourite (bookmark) button after each chip's text (Texture Type): favorites[i] = bookmarked
  @Param showBookmarks: boolean = false;
  @Param favorites: boolean[] = [];
  @Event onBookmark: (index: number) => void = () => {
  };
  // itemContentIcon: an 18 vp icon before each chip's text (chipIcons[i], '' = none); selectedChipIcon is shown
  // only on the selected chip(s)
  @Param chipIcons: string[] = [];
  @Param selectedChipIcon: string = '';
  @Local expanded: boolean = false;
  colors: ColorScheme = appSettings.colors;
  private scroller: Scroller = new Scroller();
  private chipX: Map<number, number[]> = new Map();
  private viewWidth: number = 0;

  aboutToAppear(): void {
    this.expanded = this.initialExpanded && this.spanCount > 1;
    setTimeout(() => this.scrollToSelected(), 300);
  }

  // LaunchedEffect(value): 300 ms later, scroll to the selected chip when it is not visible
  @Monitor('selected')
  onSelected(): void {
    setTimeout(() => this.scrollToSelected(), 300);
  }

  scrollToSelected(): void {
    const pos = this.chipX.get(this.selected);
    if (pos === undefined || this.viewWidth <= 0) {
      return;
    }
    // the scroller is unbound once the selector is gone (or shown as the expanded grid): nothing to scroll
    let off = 0;
    try {
      const cur = this.scroller.currentOffset();
      if (cur === undefined || cur === null) {
        return;
      }
      off = cur.xOffset;
    } catch (e) {
      return;
    }
    if (pos[0] < off || pos[0] + pos[1] > off + this.viewWidth) {
      this.scroller.scrollTo({ xOffset: Math.max(0, pos[0] - 8), yOffset: 0, animation: true });
    }
  }

  isSel(i: number): boolean {
    return this.selectedIndices.length > 0 ? this.selectedIndices.indexOf(i) >= 0 : i === this.selected;
  }

  lanes(): number[][] {
    const n = this.expanded ? Math.max(1, this.spanCount) : Math.max(1, Math.min(this.minSpanCount, this.spanCount));
    const res: number[][] = [];
    const lens: number[] = [];
    for (let i = 0; i < n; i++) {
      res.push([]);
      lens.push(0);
    }
    this.entries.forEach((e: string, i: number) => {
      let lane = 0;
      for (let k = 1; k < n; k++) {
        if (lens[k] < lens[lane]) {
          lane = k;
        }
      }
      res[lane].push(i);
      lens[lane] += e.length * 8 + 32;
    });
    return res;
  }

  chipBg(i: number): string {
    return this.isSel(i) ? (this.selectedColor.length > 0 ? this.selectedColor : this.colors.tertiary) :
    this.colors.surfaceContainerHigh;
  }

  boxBg(): ResourceColor {
    return this.behaveAsContainer ? (this.containerColor.length > 0 ? this.containerColor :
    this.colors.surfaceContainerLow) : Color.Transparent;
  }

  chipIcon(i: number): string {
    if (this.isSel(i) && this.selectedChipIcon.length > 0) {
      return this.selectedChipIcon;
    }
    return i < this.chipIcons.length ? this.chipIcons[i] : '';
  }

  chipContent(i: number): string {
    return this.isSel(i) ? (this.selectedContentColor.length > 0 ? this.selectedContentColor : this.colors.onTertiary) :
    this.colors.onSurface;
  }

  @Builder
  ChipIcon(i: number) {
    if (this.chipIcon(i).length > 0) {
      AppIcon({ name: this.chipIcon(i), iconSize: 18, color: this.chipContent(i) })
        .margin({ right: 8 })
    }
  }

  @Builder
  Chip(i: number) {
    Row() {
      this.ChipIcon(i)
      Text(this.entries[i])
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .maxLines(1)
        .fontColor(this.isSel(i) ?
          (this.selectedContentColor.length > 0 ? this.selectedContentColor : this.colors.onTertiary) :
        this.colors.onSurface)
    }
    .height(36)
    .padding({ left: 12, right: 12 })
    .borderRadius(sRadius(corner(10)))
    .backgroundColor(sBg(this.chipBg(i)))
    .drawModifier(shaped(corner(10), this.chipBg(i)))
    .onClick(() => {
      if (this.isEnabled) {
        this.onSelect(i);
      }
    })
  }

  build() {
    Column({ space: 4 }) {
      if (this.title.length > 0 || this.spanCount > 1) {
        Row() {
          if (this.icon.length > 0) {
            Stack() {
              AppIcon({ name: this.icon, color: iconContentColor(this.colors) })
            }
            .padding(8)
            .borderRadius(12)
            .backgroundColor(iconContainerColor(this.colors))
            .margin({ right: 12 })
          }
          Row() {
            Text(this.title)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .flexShrink(1)
            // badgeContent: EnhancedBadge (tertiary) with scaleOnTap { showConfetti() }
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
                .margin({ left: 2, right: 2, bottom: 12 })
                .onClick(() => showConfetti())
            }
          }
          .layoutWeight(1)
          if (this.hasBeforeExpand) {
            this.beforeExpand()
          }
          if (this.spanCount > 1) {
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
                .rotate({ angle: this.expanded ? 180 : 0 })
                .animation({ duration: motion(200) })
            }
            .width(40)
            .height(40)
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.expanded = !this.expanded;
            })
          }
        }
        .width('100%')
        .padding({ left: 12, top: 12, right: 4 })
      }
      if (this.wrap) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.entries, (_e: string, i: number) => {
            this.Chip(i)
          }, (e: string, i: number) => `${i}:${e}`)
        }
        .width('100%')
        .padding(8)
      } else {
      Scroll(this.scroller) {
        Column({ space: 8 }) {
          ForEach(this.lanes(), (lane: number[]) => {
            Row({ space: 8 }) {
              ForEach(lane, (i: number) => {
                Row() {
                  if (i < this.chipSwatches.length && this.chipSwatches[i].length > 1) {
                    Stack()
                      .width(20)
                      .height(20)
                      .borderRadius(4)
                      .linearGradient({
                        direction: GradientDirection.RightBottom,
                        colors: [[cssColor(this.chipSwatches[i][0]), 0], [cssColor(this.chipSwatches[i][1]), 1]]
                      })
                      .border({ width: 0.5, color: this.colors.outlineVariant, radius: 4 })
                      .margin({ right: 6 })
                  }
                  if (this.chipImages.length > 0) {
                    Stack() {
                      if (i < this.chipImages.length && this.chipImages[i] !== undefined) {
                        Image(this.chipImages[i]).width(28).height(28).objectFit(ImageFit.Cover)
                      }
                    }
                    .width(28)
                    .height(28)
                    .borderRadius(4)
                    .clip(true)
                    .backgroundColor(this.colors.surfaceContainerHighest)
                    .margin({ left: -2, right: 4 })
                  }
                  this.ChipIcon(i)
                  Text(this.entries[i])
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .maxLines(1)
                    .fontColor(this.isSel(i) ?
                      (this.selectedContentColor.length > 0 ? this.selectedContentColor : this.colors.onTertiary) :
                    this.colors.onSurface)
                  if (this.showBookmarks) {
                    // EnhancedIconButton 30 dp, offset 8 dp, icon 18 dp
                    Stack() {
                      AppIcon({
                        name: this.favorites[i] ? 'Rounded.BookmarkRemove' : 'Outlined.Bookmark',
                        iconSize: 18,
                        color: this.favorites[i] ? (this.isSel(i) ? this.colors.onPrimary : this.colors.primary) :
                          (this.isSel(i) ? this.colors.onTertiary : this.colors.onSurface)
                      })
                        .opacity(this.favorites[i] ? 1 : (this.isSel(i) ? 0.65 : 0.35))
                    }
                    .width(30)
                    .height(30)
                    .borderRadius(15)
                    .margin({ left: 8 })
                    .offset({ x: 8 })
                    .onClick(() => this.onBookmark(i))
                  }
                }
                .height(this.chipHeight)
                .padding({ left: 12, right: 12 })
                .borderRadius(sRadius(corner(10)))
                // EnhancedChip: unselected = surfaceContainerHigh / onSurface
                .backgroundColor(sBg(this.chipBg(i)))
                .drawModifier(shaped(corner(10), this.chipBg(i)))
                .onClick(() => {
                  if (this.isEnabled) {
                    this.onSelect(i);
                  }
                })
                .onAreaChange((_o: Area, n: Area) => {
                  this.chipX.set(i, [Number(n.position.x) + 8, Number(n.width)]);
                })
              }, (i: number) => `${i}`)
            }
          }, (lane: number[], k: number) => `${k}:${lane.join(',')}`)
        }
        .alignItems(HorizontalAlign.Start)
        .padding(8)
      }
      .scrollable(ScrollDirection.Horizontal)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .width('100%')
      .onAreaChange((_o: Area, n: Area) => {
        this.viewWidth = Number(n.width);
      })
      }
    }
    .width('100%')
    .borderRadius(this.behaveAsContainer ? sRadius(this.radius) : 0)
    .backgroundColor(sBg(this.boxBg()))
    .drawModifier(this.behaveAsContainer ? shaped(this.radius, this.boxBg()) : undefined)
    .opacity(this.isEnabled ? 1 : 0.5)
  }
}
