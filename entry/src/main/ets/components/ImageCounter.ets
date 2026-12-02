import { appSettings } from '../common/Settings';
import { corner, sBg, sBorder, shaped, sRadius } from './Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { buttonShadow, containerBorder, containerShadow } from '../common/Container';

// Port of ImageCounter ("Images: N" + change preview) and PickImageFromUrisSheet
@ComponentV2
export struct ImageCounter {
  @Param uris: string[] = [];
  @Param selected: number = 0;
  @Event onSelect: (index: number) => void = () => {
  };
  @Event onRemove: (index: number) => void = () => {
  };
  @Local showSheet: boolean = false;
  colors: ColorScheme = appSettings.colors;

  @Builder
  Sheet() {
    Column() {
      Row() {
        AppIcon({ name: 'Rounded.PhotoLibrary', color: this.colors.onSurface })
        Text(tr('change_preview')).fontSize(18).fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface).margin({ left: 12 })
        Blank()
        Button(tr('close'))
          .shadow(buttonShadow(0.5))
          .fontColor(this.colors.onSecondaryContainer)
          .backgroundColor(this.colors.secondaryContainer)
          .height(40)
          .onClick(() => {
            this.showSheet = false;
          })
      }
      .width('100%')
      .height(56)

      Grid() {
        ForEach(this.uris, (u: string, i: number) => {
          GridItem() {
            Stack({ alignContent: Alignment.TopEnd }) {
              Image(u)
                .width('100%')
                .aspectRatio(1)
                .objectFit(ImageFit.Cover)
                .borderRadius(16)
                .border({ width: i === this.selected ? 3 : 0, color: this.colors.primary })
                .onClick(() => {
                  this.onSelect(i);
                  this.showSheet = false;
                })
              Text(`${i + 1}`)
                .fontSize(13)
                .fontColor(this.colors.onSurface)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(10)
                .backgroundColor(hexAlpha(this.colors.surfaceContainer, 0.8))
                .position({ x: 8, y: 8 })
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onErrorContainer })
              }
              .width(36)
              .height(36)
              .margin(6)
              .backgroundColor(hexAlpha(this.colors.errorContainer, 0.8))
              .accessibilityText(tr('remove'))
              .onClick(() => {
                this.onRemove(i);
                if (this.uris.length <= 2) {
                  this.showSheet = false;
                }
              })
            }
          }
        }, (u: string) => u)
      }
      .columnsTemplate('1fr 1fr')
      .columnsGap(8)
      .rowsGap(8)
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 8 })
  }

  build() {
    // Row(Modifier.container(ShapeDefaults.circle).padding(start = 3.dp), spacedBy(-1.dp))
    Row({ space: -1 }) {
      Text(tr('images', this.uris.length))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onTertiaryContainer)
        .height(40)
        .padding({ left: 16, right: 12 })
        .borderRadius({ topLeft: 20, bottomLeft: 20, topRight: 4, bottomRight: 4 })
        .backgroundColor(hexAlpha(this.colors.tertiaryContainer, 0.3))
        .border({ width: 1, color: hexAlpha(this.colors.onSecondaryContainer, 0.1),
          radius: { topLeft: 20, bottomLeft: 20, topRight: 4, bottomRight: 4 } })
        .onClick(() => {
          this.showSheet = this.uris.length > 1;
        })
      Button({ type: ButtonType.Normal }) {
        AppIcon({ name: 'Rounded.ChangeCircle', color: this.colors.onTertiaryContainer })
      }
      .width(44)
      .height(40)
      .borderRadius({ topLeft: 4, bottomLeft: 4, topRight: 20, bottomRight: 20 })
      .backgroundColor(hexAlpha(this.colors.tertiaryContainer, 0.3))
      .border({ width: 1, color: hexAlpha(this.colors.onSecondaryContainer, 0.1),
        radius: { topLeft: 4, bottomLeft: 4, topRight: 20, bottomRight: 20 } })
      .accessibilityText(tr('change_preview'))
      .onClick(() => {
        this.showSheet = this.uris.length > 1;
      })
    }
    .padding({ left: 7, right: 4, top: 4, bottom: 4 })
    .borderRadius(sRadius(corner(28)))
    .backgroundColor(sBg(this.colors.surfaceContainerLow))
    .border(sBorder(containerBorder(this.colors)))
    .drawModifier(shaped(corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .shadow(containerShadow())
    .bindSheet($$this.showSheet, this.Sheet(), {
      height: SheetSize.LARGE,
      dragBar: true,
      showClose: false,
      backgroundColor: this.colors.surfaceContainerLow
    })
  }
}
