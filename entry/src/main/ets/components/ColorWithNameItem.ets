import { appSettings } from '../common/Settings';
import { motion } from '../common/Container';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { TransparencyChecker } from './Checker';
import { alphaOf, argb, blueOf, colorHex, cssColor, greenOf, luminance, redOf } from '../common/ColorUtil';
import { colorName } from '../common/ColorNames';

// ColorUtils.blendARGB: float32 maths, channels truncated with (int) (so 255 can become 254)
export function blendArgb(c1: number, c2: number, fraction: number): number {
  const f = Math.fround(fraction);
  const inv = Math.fround(1 - f);
  const ch = (a: number, b: number): number => Math.trunc(Math.fround(Math.fround(a * inv) + Math.fround(b * f)));
  return argb(
    ch(alphaOf(c1), alphaOf(c2)),
    ch(redOf(c1), redOf(c2)),
    ch(greenOf(c1), greenOf(c2)),
    ch(blueOf(c1), blueOf(c2))
  );
}

// Color.inverse(fraction = { if (it) 0.8f else 0.5f }, darkMode = luminance < 0.3)
export function inverseContent(c: number): number {
  return luminance(c) < 0.3 ? blendArgb(c, 0xFFFFFFFF, 0.8) : blendArgb(c, 0xFF000000, 0.5);
}

// Color.toHex(): #RRGGBB
export function rgbHex(c: number): string {
  return colorHex((c | 0xFF000000) >>> 0);
}

// Port of core/ui ColorWithNameItem: the colour with its hex (top start), copy (top end) and name (bottom end)
@ComponentV2
export struct ColorWithNameItem {
  @Param color: number = 0xFF000000;
  @Param radius: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 16 };
  @Param minHeight: number = 100;
  // name = null -> ColorNameParser.parseColorName(color)
  @Param name: string = '';
  @Param isFavorite: boolean = false;
  // onToggleFavorite != null: the bookmark button at the bottom start; only the copy icon copies
  @Param hasFavorite: boolean = false;
  @Event onToggleFavorite: () => void = () => {
  };
  @Event onCopy: (name: string) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  shownName(): string {
    return this.name.length > 0 ? this.name : colorName(this.color);
  }

  @Builder
  CheckerBg() {
    if (alphaOf(this.color) < 255) {
      TransparencyChecker({ cell: 8 }).width('100%').height('100%')
    }
  }

  build() {
    Stack() {
      Column() {
        Row() {
          Text(colorHex(this.color))
            .fontSize(12)
            .lineHeight(12.5)
            .maxLines(1)
            .fontColor(cssColor(inverseContent(this.color)))
            .padding(4)
            .borderRadius(4)
            .backgroundColor(cssColor((this.color | 0xFF000000) >>> 0))
            .margin({ left: 4, top: 4, bottom: 4 })
            .flexShrink(1)
          Blank()
          Stack() {
            AppIcon({ name: 'Rounded.ContentCopy', color: cssColor(inverseContent(this.color)), iconSize: 18 })
          }
          .width(26)
          .height(26)
          .borderRadius(4)
          .backgroundColor(cssColor((this.color | 0xFF000000) >>> 0))
          .margin({ right: 2, top: 4, bottom: 4 })
          .opacity(0.8)
          .accessibilityText(tr('copy'))
          .onClick(() => this.onCopy(this.shownName()))
        }
        .width('100%')

        Row() {
          if (this.hasFavorite) {
            Stack() {
              AppIcon({
                name: this.isFavorite ? 'Rounded.BookmarkRemove' : 'Outlined.Bookmark',
                color: cssColor(inverseContent(this.color)),
                iconSize: 18
              })
            }
            .width(26)
            .height(26)
            .borderRadius(4)
            .backgroundColor(cssColor((this.color | 0xFF000000) >>> 0))
            .margin({ left: 2, top: 4, bottom: 4 })
            .opacity(0.8)
            .accessibilityText(tr('favorite'))
            .onClick(() => this.onToggleFavorite())
          }
          Blank()
          Text(this.shownName())
            .fontSize(12)
            .lineHeight(12.5)
            .textAlign(TextAlign.End)
            .fontColor(cssColor(inverseContent(this.color)))
            .padding(4)
            .borderRadius(4)
            .backgroundColor(cssColor((this.color | 0xFF000000) >>> 0))
            .margin({ right: 4, top: 4, bottom: 4 })
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ minHeight: this.minHeight })
      .justifyContent(FlexAlign.SpaceBetween)
      .backgroundColor(cssColor(this.color))
      .animation({ duration: motion(300) })
    }
    .width('100%')
    .constraintSize({ minHeight: this.minHeight })
    // the transparency checker under the colour, sized by the content
    .background(this.CheckerBg)
    .borderRadius(this.radius)
    .clip(true)
    .onClick(() => {
      if (!this.hasFavorite) {
        this.onCopy(this.shownName());
      }
    })
  }
}
