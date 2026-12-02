// Port of core/filters widget/FilterSelectionCubeLutBottomContent + CubeLutDownloadDialog: the "Lut Library" row
// under the 3D LUT filter (download / update / view), the download dialog + progress, and the library sheet (search,
// each LUT with a preview on the filter preview picture; tap = add the 3D LUT filter with that file).
import { image } from '@kit.ImageKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { buttonShadow, containerBorder, motion } from '../common/Container';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { RemoteResource } from '../common/RemoteResources';
import { applyChain, ChainStep } from '../common/filters/FilterTask';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { byIndex } from './Shapes';

// the LUT's display name: name.removeSuffix(".cube").removeSuffix("_LUT").replace("_", " ")
export function lutTitle(name: string): string {
  let n = name;
  if (n.endsWith('.cube')) {
    n = n.substring(0, n.length - 5);
  }
  if (n.endsWith('_LUT')) {
    n = n.substring(0, n.length - 4);
  }
  return n.replace(/_/g, ' ');
}

@ComponentV2
export struct CubeLutRow {
  @Param count: number = 0;
  @Param radius: number = 16;
  @Event onDownload: (forceUpdate: boolean, onlyNew: boolean) => void = () => {
  };
  @Event onView: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      Text(tr('lut_library'))
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 8 })
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: 'Rounded.Download',
          color: this.count === 0 ? this.colors.onSecondary : this.colors.onSurface
        })
      }
      .width(40)
      .height(40)
      .margin({ left: 8 })
      .backgroundColor(this.count === 0 ? this.colors.secondary : Color.Transparent)
      .onClick(() => this.onDownload(true, false))
      if (this.count > 0) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Update', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .onClick(() => this.onDownload(true, true))
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Visibility', color: this.colors.onSecondary })
        }
        .width(40)
        .height(40)
        .backgroundColor(this.colors.secondary)
        .accessibilityText('View')
        .onClick(() => this.onView())
      }
    }
    .width('100%')
    .padding(8)
    .margin({ top: 8 })
    .borderRadius(this.radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surface)
    .onClick(() => {
      if (this.count === 0) {
        this.onDownload(false, false);
      } else {
        this.onView();
      }
    })
  }
}

// one library entry's preview (UiCubeLutFilter(1f to file) on the preview picture, 160 px)
@ComponentV2
struct LutThumb {
  @Param uri: string = '';
  @Param base: image.PixelMap | undefined = undefined;
  @Local pm: image.PixelMap | undefined = undefined;

  aboutToAppear(): void {
    this.render();
  }

  async render(): Promise<void> {
    if (this.base === undefined) {
      return;
    }
    try {
      const w = this.base.getImageInfoSync().size.width;
      this.pm = await applyChain(this.base, [new ChainStep('CubeLut', [1, 0], [this.uri])], w / 1000);
    } catch (e) {
    }
  }

  build() {
    Stack() {
      if (this.pm !== undefined) {
        Image(this.pm).width('100%').height('100%').objectFit(ImageFit.Cover)
      }
    }
    .width(48)
    .height(48)
    .scale({ x: 1.2, y: 1.2 })
    .borderRadius(12)
    .clip(true)
  }
}

@ComponentV2
export struct LutLibrarySheet {
  @Param list: RemoteResource[] = [];
  @Param base: image.PixelMap | undefined = undefined;
  @Event onDismiss: () => void = () => {
  };
  @Event onPick: (uri: string) => void = () => {
  };
  @Local searching: boolean = false;
  @Local keyword: string = '';
  @Local navBarHeight: number = 0;
  colors: ColorScheme = appSettings.colors;
  private backHandler: () => void = () => {
    if (this.searching) {
      this.searching = false;
      this.keyword = '';
    } else {
      this.onDismiss();
    }
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  data(): RemoteResource[] {
    const q = this.keyword.trim().toLowerCase();
    return q.length === 0 ? this.list : this.list.filter((r: RemoteResource) =>
    r.name.trim().toLowerCase().indexOf(q) >= 0);
  }

  @Builder
  Item(r: RemoteResource, i: number, n: number) {
    Row() {
      LutThumb({ uri: r.uri, base: this.base })
      Column().width(1).height(36).backgroundColor(this.colors.outlineVariant).margin({ left: 16 })
      Text(lutTitle(r.name))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(byIndex(i, n))
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
    .onClick(() => {
      this.onPick(r.uri);
    })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')
        .onClick(() => this.onDismiss())
      Column() {
        Row() {
          Column().width(36).height(4).borderRadius(2).backgroundColor(this.colors.onSurfaceVariant).opacity(0.4)
        }
        .width('100%')
        .height(22)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.colors.surfaceContainerHigh)

        if (this.data().length > 0) {
          List({ space: 4 }) {
            ForEach(this.data(), (r: RemoteResource, i: number) => {
              ListItem() {
                this.Item(r, i, this.data().length)
              }
            }, (r: RemoteResource) => r.name + r.uri)
          }
          .layoutWeight(1)
          .padding({ left: 8, right: 8 })
          .contentStartOffset(8)
          .contentEndOffset(8)
          .scrollBar(BarState.Off)
        } else {
          Column() {
            Text(tr('nothing_found_by_search'))
              .fontSize(18)
              .textAlign(TextAlign.Center)
              .fontColor(this.colors.onSurface)
              .padding({ left: 24, right: 24, top: 8, bottom: 8 })
            AppIcon({ name: 'Outlined.SearchOff', color: this.colors.onSurface, iconSize: 140 })
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }

        // title bar: TitleItem(lut_library, TableChart) + search + Close; searching = a rounded text field
        Row() {
          if (this.searching) {
            Row() {
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
              }
              .width(40)
              .height(40)
              .margin({ left: 4 })
              .backgroundColor(Color.Transparent)
              .accessibilityText(tr('exit'))
              .onClick(() => {
                this.keyword = '';
                this.searching = false;
              })
              TextInput({ text: this.keyword, placeholder: tr('search_here') })
                .layoutWeight(1)
                .backgroundColor(Color.Transparent)
                .fontColor(this.colors.onSurface)
                .defaultFocus(true)
                .onChange((v: string) => {
                  this.keyword = v;
                })
              if (this.keyword.length > 0) {
                Button({ type: ButtonType.Circle }) {
                  AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
                }
                .width(40)
                .height(40)
                .margin({ right: 4 })
                .backgroundColor(Color.Transparent)
                .accessibilityText(tr('close'))
                .onClick(() => {
                  this.keyword = '';
                })
              }
            }
            .width('100%')
            .height(52)
            .borderRadius(26)
            .backgroundColor(mixColors(this.colors.surfaceContainerHighest, this.colors.surfaceContainerHigh, 0.6))
          } else {
            IconBox({ name: 'Rounded.TableChart' })
            Text(tr('lut_library'))
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ left: 12 })
              .layoutWeight(1)
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Outlined.Search', color: this.colors.onTertiaryContainer })
            }
            .width(48)
            .height(48)
            .backgroundColor(this.colors.tertiaryContainer)
            .accessibilityText(tr('search_here'))
            .onClick(() => {
              this.searching = true;
            })
            Button(tr('close'))
              .height(48)
              .shadow(buttonShadow(0.5))
              .margin({ left: 8, right: 8 })
              .padding({ left: 24, right: 24 })
              .fontColor(this.colors.onSecondaryContainer)
              .backgroundColor(this.colors.secondaryContainer)
              .onClick(() => this.onDismiss())
          }
        }
        .width('100%')
        .padding({ left: 16, right: 8, top: 12, bottom: 12 + this.navBarHeight })
        .backgroundColor(this.colors.surfaceContainerHigh)
      }
      .width('100%')
      .height(`calc(100% - ${(AppStorage.get<number>('statusBarHeight') ?? 0)}vp)`)
      .borderRadius({ topLeft: 28, topRight: 28 })
      .clip(true)
      .backgroundColor(this.colors.surfaceContainerLow)
      .transition(TransitionEffect.translate({ y: 800 }).animation({ duration: motion(250), curve: Curve.EaseOut }))
    }
    .width('100%')
    .height('100%')
  }
}
