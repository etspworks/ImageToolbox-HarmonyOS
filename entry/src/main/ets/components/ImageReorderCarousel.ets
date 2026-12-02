import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { TransparencyChecker } from './Checker';
import { buttonShadow, containerBorder } from '../common/Container';
import { SORT_TYPES, sortUris } from '../common/UriSort';
import { ModalSheet } from './ModalSheet';
import { ReorderMoveMenu } from './ReorderMoveMenu';
import { byIndex, sBg, shaped, sRadius } from './Shapes';
import { ImagePager, PreviewItem } from './UrisPreview';
import { common } from '@kit.AbilityKit';
import { shareUris } from '../common/ImageCore';

// ImageReorderCarousel: title + add + sort buttons, a horizontal list of 120 dp tiles (index over a 60 % scrim),
// long press drags to reorder, Remove + move-to-start/end menu under each tile when more than `minimum` images,
// tap opens the ImagePager.
@ComponentV2
export struct ImageReorderCarousel {
  @Param uris: string[] = [];
  @Param title: string = '';
  @Param minimum: number = 2;
  @Event onReorder: (list: string[]) => void = () => {
  };
  @Event onAdd: () => void = () => {
  };
  @Event onRemoveAt: (index: number) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  @Local showSort: boolean = false;
  @Local pagerAt: number = -1;

  move(from: number, to: number): void {
    const list = this.uris.slice();
    const moved = list.splice(from, 1)[0];
    list.splice(Math.max(0, Math.min(to, list.length)), 0, moved);
    this.onReorder(list);
  }

  @Builder
  SmallButton(icon: string, label: string, action: () => void) {
    Row() {
      AppIcon({ name: icon, color: this.colors.onSurfaceVariant, iconSize: 20 })
    }
    .width(30)
    .height(30)
    .borderRadius(15)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.colors.surfaceContainerHigh)
    .shadow(buttonShadow(0.5))
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  Tile(u: string, i: number, dragging: boolean) {
    Stack() {
      // Picture(showTransparencyChecker = true) under a Fit image: the letterbox shows the checker
      TransparencyChecker()
      Image(u).width(120).height(120).objectFit(ImageFit.Contain)
      Column()
        .width(120)
        .height(120)
        .backgroundColor(hexAlpha(this.colors.surfaceContainer, dragging ? 0.3 : 0.6))
        .zIndex(1)
      Text(`${i + 1}`)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.colors.onSurface)
        .zIndex(2)
    }
    .width(120)
    .height(120)
    .borderRadius(this.uris.length > this.minimum ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
      16)
    .clip(true)
    .border(containerBorder(this.colors))
    .scale({ x: dragging ? 1.05 : 1, y: dragging ? 1.05 : 1 })
  }

  @Builder
  SortSheet() {
    Column({ space: 4 }) {
      ForEach(SORT_TYPES, (k: string, i: number) => {
        Text(tr(k))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .width('100%')
          .padding(16)
          .borderRadius(sRadius(byIndex(i, SORT_TYPES.length)))
          .backgroundColor(sBg(this.colors.surfaceContainer))
          .drawModifier(shaped(byIndex(i, SORT_TYPES.length), this.colors.surfaceContainer))
          .onClick(() => {
            this.showSort = false;
            this.onReorder(sortUris(this.uris, i));
          })
      }, (k: string) => k)
    }
    .padding(8)
  }

  // the source card wraps its content (LazyRow of 120 dp tiles) and is centred, up to the screen width
  listWidth(): number {
    const n = Math.max(1, this.uris.length);
    const content = n * 120 + (n - 1) * 8 + 24;
    const screen = AppStorage.get<number>('screenWidthVp') ?? 360;
    return Math.min(content, screen - 32 - 16);
  }

  build() {
    Column() {
    Column() {
      Row() {
        Text(this.title.length > 0 ? this.title : tr('images_order'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 8 })
        Column() {
          this.SmallButton('Rounded.Add', tr('add'), () => this.onAdd())
        }
        .margin({ left: 8, right: 8 })

        this.SmallButton('Rounded.FilterAlt', tr('sorting'), () => {
          this.showSort = true;
        })
      }
      .padding({ top: 16, bottom: 8 })

      List({ space: 8 }) {
        ForEach(this.uris, (u: string, i: number) => {
          ListItem() {
            Column() {
              this.Tile(u, i, false)
              if (this.uris.length > this.minimum) {
                Row({ space: 4 }) {
                  Text(tr('remove'))
                    .fontSize(11)
                    .fontColor(this.colors.onErrorContainer)
                    .textAlign(TextAlign.Center)
                    .width(86)
                    .height(30)
                    .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 4 })
                    .backgroundColor(hexAlpha(this.colors.errorContainer, 0.5))
                    .onClick(() => this.onRemoveAt(i))
                  ReorderMoveMenu({
                    compact: true,
                    canMoveToStart: i > 0,
                    canMoveToEnd: i < this.uris.length - 1,
                    onMoveToStart: () => this.move(i, 0),
                    onMoveToEnd: () => this.move(i, this.uris.length - 1)
                  })
                }
                .width(120)
                .margin({ top: 4 })
              }
            }
            .onClick(() => {
              this.pagerAt = i;
            })
          }
        }, (u: string, i: number) => `${i}-${u}-${this.uris.length}`)
      }
      .listDirection(Axis.Horizontal)
      .height(this.uris.length > this.minimum ? 120 + 34 + 24 : 120 + 24)
      .width(this.listWidth())
      .padding(12)
      .scrollBar(BarState.Off)
      .onItemDragStart((_e: ItemDragInfo, index: number) => {
        return this.DragPreview(index);
      })
      .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
        if (ok && to >= 0 && from !== to) {
          this.move(from, to);
        }
      })
    }
    .padding({ left: 8, right: 8 })
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .bindContentCover(this.showSort || this.pagerAt >= 0, this.Overlays(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  @Builder
  DragPreview(index: number) {
    Column() {
      if (index >= 0 && index < this.uris.length) {
        this.Tile(this.uris[index], index, true)
      }
    }
  }

  @Builder
  Overlays() {
    if (this.showSort) {
      ModalSheet({
        titleIcon: 'Rounded.FilterAlt',
        title: tr('sorting'),
        confirmText: tr('close'),
        onConfirm: () => {
          this.showSort = false;
        },
        onDismiss: () => {
          this.showSort = false;
        },
        content: () => {
          this.SortSheet()
        }
      })
    } else if (this.pagerAt >= 0) {
      ImagePager({
        items: this.uris.map((u: string) => new PreviewItem(undefined, u, '')),
        start: this.pagerAt,
        onClose: () => {
          this.pagerAt = -1;
        },
        onShare: (i: number) => {
          shareUris(AppStorage.get<common.UIAbilityContext>('abilityContext')!, [this.uris[i]], 'image/png');
        }
      })
    }
  }
}
