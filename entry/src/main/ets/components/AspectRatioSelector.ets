import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { buttonShadow, containerBorder, noShadow } from '../common/Container';
import {
  AR_CUSTOM, AR_FREE, AR_NUMERIC, AR_ORIGINAL, AR_SAVED, ASPECT_RATIO_TOLERANCE, AspectRatioItem, aspectRatioList,
  ratioPart, savedAspectRatios, setSavedAspectRatios
} from '../common/AspectRatios';

// outlineVariant() of the theme helpers: onSecondaryContainer at 10 %
function outlineVariant(c: ColorScheme): string {
  return hexAlpha(c.onSecondaryContainer, 0.1);
}

// AspectRatioSelector (core/ui widget/image): title, a row of cards (Free / Original / Custom with icons,
// the numeric ones as AspectRatioSelectionCard), saved customs with a delete badge and the Custom editor
// (width / height fields + Save)
@ComponentV2
export struct AspectRatioSelector {
  @Param selected: AspectRatioItem = new AspectRatioItem(AR_FREE, -2, 1);
  @Param unselectedCardColor: string = '';
  @Param containerColor: string = '';
  @Event onChange: (item: AspectRatioItem) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local tempWidth: string = '1';
  @Local tempHeight: string = '1';

  // excludedAspectRatios: kinds left out of the list (e.g. Free and Original for the aspect ratio preset)
  @Param excludedKinds: number[] = [];
  @Param showTitle: boolean = true;
  // ShapeDefaults.top (the preset selector stacks the "fit to bounds" switch under it)
  @Param topShape: boolean = false;

  list(): AspectRatioItem[] {
    appSettings.str('CUSTOM_ASPECT_RATIOS', '');
    return aspectRatioList().filter((a: AspectRatioItem) => this.excludedKinds.indexOf(a.kind) < 0);
  }

  editing(): boolean {
    return this.selected.kind === AR_CUSTOM;
  }

  hasExact(list: AspectRatioItem[]): boolean {
    return list.some((a: AspectRatioItem) => a.kind === this.selected.kind && a.w === this.selected.w &&
      a.h === this.selected.h);
  }

  isSelected(item: AspectRatioItem, list: AspectRatioItem[]): boolean {
    const s = this.selected;
    if (item.kind === AR_CUSTOM) {
      return s.kind === AR_CUSTOM;
    }
    if (item.kind === s.kind && item.w === s.w && item.h === s.h) {
      return true;
    }
    if (this.hasExact(list)) {
      return false;
    }
    if (item.kind === AR_FREE || item.kind === AR_ORIGINAL || s.kind === AR_FREE || s.kind === AR_ORIGINAL) {
      return false;
    }
    return Math.abs(item.value() - s.value()) < ASPECT_RATIO_TOLERANCE;
  }

  editingSaved(): boolean {
    if (!this.editing()) {
      return false;
    }
    return savedAspectRatios().some((a: AspectRatioItem) => a.w === this.selected.w && a.h === this.selected.h);
  }

  cardColor(): string {
    return this.unselectedCardColor.length > 0 ? this.unselectedCardColor : this.colors.surfaceContainerLowest;
  }

  title(item: AspectRatioItem): string {
    if (item.kind === AR_FREE) {
      return tr('free');
    }
    if (item.kind === AR_ORIGINAL) {
      return tr('original');
    }
    if (item.kind === AR_CUSTOM) {
      return tr('custom');
    }
    return `${ratioPart(item.w)}:${ratioPart(item.h)}`;
  }

  canSave(list: AspectRatioItem[]): boolean {
    const w = Math.abs(parseFloat(this.tempWidth));
    const h = Math.abs(parseFloat(this.tempHeight));
    if (!isFinite(w) || !isFinite(h) || w < 1 || h < 1) {
      return false;
    }
    return !list.some((a: AspectRatioItem) => (a.kind === AR_NUMERIC || a.kind === AR_SAVED) &&
      Math.abs(a.value() - w / h) < ASPECT_RATIO_TOLERANCE);
  }

  @Builder
  RatioShape(item: AspectRatioItem, color: string) {
    // createRectShape(AspectRatio(value)): the rectangle fitted in the square box, 3 dp stroke
    Stack() {
      Rect()
        .width(item.value() >= 1 ? 58 : 58 * item.value())
        .height(item.value() >= 1 ? 58 / item.value() : 58)
        .fill(Color.Transparent)
        .stroke(color)
        .strokeWidth(3)
    }
    .width(66)
    .height(66)
  }

  @Builder
  Card(item: AspectRatioItem, list: AspectRatioItem[]) {
    if (item.kind === AR_NUMERIC || item.kind === AR_SAVED) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Column() {
          this.RatioShape(item, this.colors.onSurface)
          Text(this.title(item))
            .fontSize(14)
            .fontColor(this.colors.onSurface)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width(90)
        .padding({ left: 12, top: 12, right: 12, bottom: 2 })
        .borderRadius(16)
        .backgroundColor(this.isSelected(item, list) ? this.colors.primaryContainer : this.cardColor())
        .border({
          width: 1,
          color: this.isSelected(item, list) ? hexAlpha(this.colors.onPrimaryContainer, 0.7) :
          outlineVariant(this.colors)
        })
        .onClick(() => {
          this.onChange(item);
        })

        if (item.kind === AR_SAVED) {
          Row() {
            AppIcon({ name: 'Outlined.Delete', color: this.colors.onErrorContainer, iconSize: 16 })
          }
          .width(22)
          .height(22)
          .borderRadius(11)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.colors.errorContainer)
          .offset({ x: 2, y: -4 })
          .accessibilityText(tr('delete'))
          .onClick(() => {
            setSavedAspectRatios(savedAspectRatios().filter((a: AspectRatioItem) =>
            !(a.w === item.w && a.h === item.h)));
          })
        }
      }
    } else {
      Column() {
        AppIcon({
          name: item.kind === AR_ORIGINAL ? 'Outlined.Image' :
            (item.kind === AR_FREE ? 'Rounded.CropFree' : 'Outlined.DashboardCustomize'),
          color: this.colors.onSurface
        })
        Text(this.title(item))
          .fontSize(14)
          .lineHeight(14)
          .fontColor(this.colors.onSurface)
          .margin({ top: 4 })
      }
      .height(104)
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .justifyContent(FlexAlign.Center)
      .borderRadius(16)
      .backgroundColor(item.kind === AR_CUSTOM && this.editingSaved() ? this.colors.secondaryContainer :
        (this.isSelected(item, list) ? this.colors.primaryContainer : this.cardColor()))
      .border({
        width: 1,
        color: this.isSelected(item, list) ? hexAlpha(this.colors.onPrimaryContainer, 0.7) :
        outlineVariant(this.colors)
      })
      .onClick(() => {
        if (!this.isSelected(item, list)) {
          if (item.kind === AR_CUSTOM) {
            this.tempWidth = '1';
            this.tempHeight = '1';
          }
          this.onChange(item);
        }
      })
    }
  }

  @Builder
  Field(label: string, value: string, isWidth: boolean) {
    Column() {
      TextInput({ text: value, placeholder: label })
        .type(InputType.NUMBER_DECIMAL)
        .fontColor(this.colors.onSurface)
        .placeholderColor(this.colors.onSurfaceVariant)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .borderRadius(isWidth ? { topLeft: 16, bottomLeft: 16, topRight: 4, bottomRight: 4 } :
          { topLeft: 4, bottomLeft: 4, topRight: 16, bottomRight: 16 })
        .onChange((v: string) => {
          const n = Math.max(1, Math.abs(parseFloat(v) || (isWidth ? 0 : 1)));
          if (isWidth) {
            this.tempWidth = v;
            this.onChange(new AspectRatioItem(AR_CUSTOM, n, this.selected.h));
          } else {
            this.tempHeight = v;
            this.onChange(new AspectRatioItem(AR_CUSTOM, this.selected.w, n));
          }
        })
      if (Math.abs(parseFloat(value) || 0) < 1) {
        Text(tr('minimum_value_is', 1))
          .fontSize(12)
          .fontColor(this.colors.error)
          .margin({ top: 2, left: 12 })
          .alignSelf(ItemAlign.Start)
      }
    }
    .layoutWeight(1)
  }

  build() {
    Column() {
      if (this.showTitle) {
        Text(tr('aspect_ratio'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding({ left: 8, right: 8, top: 16, bottom: 8 })
      }
      Scroll() {
        Row({ space: 4 }) {
          ForEach(this.list(), (item: AspectRatioItem) => {
            this.Card(item, this.list())
          }, (item: AspectRatioItem) => item.key() + (this.isSelected(item, this.list()) ? 's' : '') +
          appSettings.str('CUSTOM_ASPECT_RATIOS', ''))
        }
        .padding({ left: 16, right: 16, top: 4, bottom: 16 })
        .alignItems(VerticalAlign.Center)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)

      if (this.editing()) {
        Column({ space: 4 }) {
          Row({ space: 4 }) {
            this.Field(tr('width', ' '), this.tempWidth, true)
            this.Field(tr('height', ' '), this.tempHeight, false)
          }
          .width('100%')
          .padding(8)
          .borderRadius({ topLeft: 24, topRight: 24, bottomLeft: 4, bottomRight: 4 })
          .backgroundColor(this.cardColor())

          Button(tr('save'))
            .width('100%')
            .shadow(this.canSave(this.list()) ? buttonShadow(0.5) : noShadow())
            .height(44)
            .enabled(this.canSave(this.list()))
            .opacity(this.canSave(this.list()) ? 1 : 0.38)
            .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 24, bottomRight: 24 })
            .fontColor(this.colors.onPrimary)
            .backgroundColor(this.colors.primary)
            .onClick(() => {
              const w = Math.abs(parseFloat(this.tempWidth));
              const h = Math.abs(parseFloat(this.tempHeight));
              setSavedAspectRatios([new AspectRatioItem(AR_SAVED, w, h)].concat(savedAspectRatios()));
            })
        }
        .padding(8)
      }
    }
    .width('100%')
    .borderRadius(this.topShape ? { topLeft: 24, topRight: 24, bottomLeft: 4, bottomRight: 4 } : 24)
    .border(containerBorder(this.colors))
    .backgroundColor(this.containerColor.length > 0 ? this.containerColor : this.colors.surfaceContainerLow)
  }
}
