import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { containerBorder, motion } from '../common/Container';
import { cssColor } from '../common/ColorUtil';
import { sBg, sBorder, shaped, sRadius } from './Shapes';

// EnhancedButtonGroup (entries + title, container() of the caller): a centred title, then a row of connected
// toggle buttons (2 dp apart): the first / last with full outer corners and 8 dp inner ones, the middle ones
// 8 dp; the selected one a full pill in `secondary`, the others in `surface`. Scrollable rows scroll
// horizontally; non-scrollable ones share the width.
@ComponentV2
export struct ButtonGroup {
  @Param title: string = '';
  @Param entries: string[] = [];
  @Param selected: number = 0;
  @Param scrollable: boolean = true;
  @Param isEnabled: boolean = true;
  // optional ARGB colour per entry: drawn as a dot before the text
  @Param dotColors: number[] = [];
  // inactiveButtonColor ('' = surface) and contentPadding = PaddingValues() (noPadding)
  @Param inactiveColor: string = '';
  @Param noPadding: boolean = false;
  @Event onSelect: (i: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  itemBg(i: number): string {
    return i === this.selected ? (this.isEnabled ? this.colors.secondary : this.colors.surfaceContainer) :
    this.inactive();
  }

  radius(i: number): BorderRadiuses | number {
    if (i === this.selected) {
      return 20;
    }
    const n = this.entries.length;
    return {
      topLeft: i === 0 ? 20 : 8, bottomLeft: i === 0 ? 20 : 8,
      topRight: i === n - 1 ? 20 : 8, bottomRight: i === n - 1 ? 20 : 8
    };
  }

  @Builder
  Item(t: string, i: number, fill: boolean = false) {
    if (this.dotColors.length > i) {
      // itemContent with a 16 vp colour dot (1 vp outlineVariant ring) 6 vp before the text (PdfDarkModeThemeSelector)
      Row() {
        Circle()
          .width(16)
          .height(16)
          .fill(cssColor(this.dotColors[i]))
          .stroke(this.colors.outlineVariant)
          .strokeWidth(1)
        Text(t)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .fontColor(i === this.selected ? this.colors.onSecondary : this.colors.onSurface)
          .margin({ left: 6 })
      }
      .layoutWeight(fill ? 1 : 0)
      .justifyContent(FlexAlign.Center)
      .height(40)
      .padding({ left: 16, right: 16 })
      .borderRadius(sRadius(this.radius(i)))
      .border(sBorder(containerBorder(this.colors)))
      .backgroundColor(sBg(this.itemBg(i)))
      .drawModifier(shaped(this.radius(i), this.itemBg(i), containerBorder(this.colors)))
      .zIndex(i === this.selected ? 1 : 0)
      .animation({ duration: motion(200) })
      .onClick(() => {
        if (this.isEnabled && i !== this.selected) {
          this.onSelect(i);
        }
      })
    } else {
      this.TextItem(t, i, fill)
    }
  }

  @Builder
  TextItem(t: string, i: number, fill: boolean) {
    Text(t)
      .layoutWeight(fill ? 1 : 0)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .maxLines(1)
      .textAlign(TextAlign.Center)
      .fontColor(i === this.selected ? this.colors.onSecondary : this.colors.onSurface)
      .height(40)
      .padding({ left: this.noPadding ? 2 : 16, right: this.noPadding ? 2 : 16 })
      .borderRadius(sRadius(this.radius(i)))
      .border(sBorder(containerBorder(this.colors)))
      .backgroundColor(sBg(this.itemBg(i)))
      .drawModifier(shaped(this.radius(i), this.itemBg(i), containerBorder(this.colors)))
      .zIndex(i === this.selected ? 1 : 0)
      .animation({ duration: motion(200) })
      .onClick(() => {
        if (this.isEnabled && i !== this.selected) {
          this.onSelect(i);
        }
      })
  }

  inactive(): string {
    return this.inactiveColor.length > 0 ? this.inactiveColor : this.colors.surface;
  }

  build() {
    Column() {
      if (this.title.length > 0) {
        Text(this.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .padding(8)
      }
      if (this.scrollable) {
        Scroll() {
          Row({ space: 2 }) {
            ForEach(this.entries, (t: string, i: number) => {
              this.Item(t, i)
            }, (t: string, i: number) => `${i}-${t}-${i === this.selected}`)
          }
          .padding({ left: 6, right: 6, top: 8, bottom: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      } else {
        Row({ space: 2 }) {
          ForEach(this.entries, (t: string, i: number) => {
            this.Item(t, i, true)
          }, (t: string, i: number) => `${i}-${t}-${i === this.selected}`)
        }
        .width('100%')
        .padding(this.noPadding ? 0 : { left: 6, right: 6, top: 8, bottom: 6 })
      }
    }
    .width(this.scrollable ? undefined : '100%')
    .opacity(this.isEnabled ? 1 : 0.5)
  }
}
