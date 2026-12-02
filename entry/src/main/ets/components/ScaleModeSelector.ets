import { appSettings } from '../common/Settings';
import { corner, sBg, shaped, sRadius } from './Shapes';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { iconContainerColor, iconContentColor } from './IconBox';
import { COLOR_SPACES, SCALE_MODES, ScaleModeInfo } from '../common/Resample';

// ScaleModeSelector: "Scale mode" + entries count badge + info, chips (3 rows, horizontal scroll), Color Space
@ComponentV2
export struct ScaleModeSelector {
  @Param value: number = 0;
  @Param colorSpace: number = 0;
  @Param inSettings: boolean = false;
  @Event onChange: (value: number, colorSpace: number) => void = () => {
  };
  @Event onInfo: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local showSpaces: boolean = true;

  // ImageScaleMode.defaultEntries(): Base + simpleEntries sorted by title + complexEntries sorted by title, laid
  // out like LazyHorizontalStaggeredGrid (3 lanes, each item goes to the currently shortest lane)
  rows(): ScaleModeInfo[][] {
    const split = SCALE_MODES.findIndex((m: ScaleModeInfo) => m.value === 48) + 1;
    const byTitle = (a: ScaleModeInfo, b: ScaleModeInfo): number => tr(a.titleKey).localeCompare(tr(b.titleKey));
    const ordered: ScaleModeInfo[] = [SCALE_MODES[0]]
      .concat(SCALE_MODES.slice(1, split).sort(byTitle))
      .concat(SCALE_MODES.slice(split).sort(byTitle));
    const r: ScaleModeInfo[][] = [[], [], []];
    const lens: number[] = [0, 0, 0];
    ordered.forEach((m: ScaleModeInfo) => {
      let lane = 0;
      for (let i = 1; i < 3; i++) {
        if (lens[i] < lens[lane]) {
          lane = i;
        }
      }
      r[lane].push(m);
      lens[lane] += tr(m.titleKey).length * 8.5 + 32 + 8;
    });
    return r;
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        if (this.inSettings) {
          Stack() {
            AppIcon({ name: 'Outlined.FitScreen', color: iconContentColor(this.colors) })
          }
          .padding(8)
          .borderRadius(12)
          .backgroundColor(iconContainerColor(this.colors))
          .margin({ right: 8 })
        }
        Text(tr('scale_mode'))
          .fontSize(this.inSettings ? 16 : 18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Text(`${SCALE_MODES.length}`)
          .fontSize(11)
          .fontColor(this.colors.onTertiary)
          .backgroundColor(this.colors.tertiary)
          .borderRadius(8)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .margin({ left: 2, bottom: 12 })
        Stack() {
          AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface, iconSize: 18 })
        }
        .width(28)
        .height(28)
        .borderRadius(14)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .margin({ left: 8 })
        .onClick(() => this.onInfo())
      }
      .width('100%')
      .justifyContent(this.inSettings ? FlexAlign.Start : FlexAlign.Center)
      .padding(this.inSettings ? { left: 4, top: 4 } : 0)

      Scroll() {
        Column({ space: 8 }) {
          ForEach(this.rows(), (row: ScaleModeInfo[]) => {
            Row({ space: 8 }) {
              ForEach(row, (m: ScaleModeInfo) => {
                // the chip reads this.value in its attributes (a @Builder argument is a copy taken when the keyed
                // item was created, so the highlight never followed the selection)
                Text(tr(m.titleKey))
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .maxLines(1)
                  .fontColor(m.value === this.value ? this.colors.onTertiary : this.colors.onSurface)
                  .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                  .borderRadius(sRadius(corner(12)))
                  .backgroundColor(sBg(m.value === this.value ? this.colors.tertiary :
                  this.colors.surfaceContainerHigh))
                  .drawModifier(shaped(corner(12), m.value === this.value ? this.colors.tertiary :
                  this.colors.surfaceContainerHigh))
                  .onClick(() => this.onChange(m.value, this.colorSpace))
              }, (m: ScaleModeInfo) => `${m.value}`)
            }
          }, (row: ScaleModeInfo[], i: number) => `${i}`)
        }
        .alignItems(HorizontalAlign.Start)
        .padding(8)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .borderRadius(sRadius(corner(16)))
      .backgroundColor(sBg(this.inSettings ? Color.Transparent : this.colors.surfaceContainerLowest))
      .drawModifier(this.inSettings ? undefined : shaped(corner(16), this.colors.surfaceContainerLowest))

      // isColorSpaceSelectionVisible = enableItemsCardBackground && value !is WithoutColorSpace
      if (!this.inSettings && this.value !== -3 && this.value !== 1 && this.value < 49) {
        Column({ space: 8 }) {
          Row() {
            Stack() {
              AppIcon({ name: 'Outlined.Palette', color: iconContentColor(this.colors) })
            }
            .padding(6)
            .borderRadius(10)
            .backgroundColor(iconContainerColor(this.colors))
            Text(tr('tag_color_space'))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .layoutWeight(1)
              .margin({ left: 12 })
            AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
              .rotate({ angle: this.showSpaces ? 0 : 180 })
          }
          .width('100%')
          .onClick(() => {
            this.showSpaces = !this.showSpaces;
          })

          if (this.showSpaces) {
            Scroll() {
              Row({ space: 8 }) {
                ForEach(COLOR_SPACES, (c: string, i: number) => {
                  Text(c)
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .maxLines(1)
                    .fontColor(i === this.colorSpace ? this.colors.onSecondary : this.colors.onSurface)
                    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                    .borderRadius(sRadius(corner(12)))
                    .backgroundColor(sBg(i === this.colorSpace ? this.colors.secondary : this.colors.surfaceContainerHigh))
                    .drawModifier(shaped(corner(12), i === this.colorSpace ? this.colors.secondary :
                    this.colors.surfaceContainerHigh))
                    .onClick(() => this.onChange(this.value, i))
                }, (c: string) => c)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
          }
        }
        .width('100%')
        .padding(12)
        .borderRadius(sRadius(corner(16)))
        .backgroundColor(sBg(this.colors.surfaceContainerLowest))
        .drawModifier(shaped(corner(16), this.colors.surfaceContainerLowest))
      }
    }
    .width('100%')
    .padding(this.inSettings ? 8 : 12)
    .borderRadius(sRadius(corner(24)))
    .backgroundColor(sBg(this.inSettings ? Color.Transparent : this.colors.surfaceContainerLow))
    .drawModifier(this.inSettings ? undefined : shaped(corner(24), this.colors.surfaceContainerLow))
  }
}

// ScaleModeSelector info sheet content: every mode with its *_sub description
@Builder
export function ScaleModesInfo(colors: ColorScheme) {
  Scroll() {
    Column({ space: 4 }) {
      ForEach(SCALE_MODES, (m: ScaleModeInfo) => {
        Column() {
          Text(tr(m.titleKey)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(colors.onSurface)
          Text(tr(`${m.titleKey}_sub`)).fontSize(12).fontColor(colors.onSurface).opacity(0.6).margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(colors.surfaceContainerLow)
      }, (m: ScaleModeInfo) => `${m.value}`)
    }
  }
  .constraintSize({ maxHeight: 460 })
  .scrollBar(BarState.Off)
}
