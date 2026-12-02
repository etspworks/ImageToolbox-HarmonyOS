import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { extOf, fileNameOf, humanSize, shareUris } from '../common/ImageCore';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { ImagePager, PreviewItem } from '../components/UrisPreview';
import { DownloadProgress, downloadResources, getResources, MESH_GRADIENTS, RemoteResource } from '../common/RemoteResources';

const CELL = 120;
const SPACING = 8;

// Port of MeshGradientsContent / MeshGradientsComponent: after 200 ms the collection is (re)downloaded
// (forceUpdate = true, only new files), a loading indicator with the progress and the size shows meanwhile;
// then an ImagePreviewGrid (not selectable, no add / remove) whose tap opens the pager with share.
@ComponentV2
export struct MeshGradientsTool {
  colors: ColorScheme = appSettings.colors;
  @Local uris: string[] = [];
  @Local progress: DownloadProgress | undefined = undefined;
  @Local pagerAt: number = -1;
  @Local w: number = 360;
  @Local sizes: Map<string, number> = new Map<string, number>();
  @Local collapse: number = 0;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    setTimeout(() => {
      this.load();
    }, 200);
  }

  async load(): Promise<void> {
    const list = await getResources(MESH_GRADIENTS, true, async () => {
      try {
        return await downloadResources(MESH_GRADIENTS, (p: DownloadProgress) => {
          this.progress = p;
        });
      } finally {
        this.progress = undefined;
      }
    });
    const m = new Map<string, number>();
    list.forEach((r: RemoteResource) => {
      try {
        const f = fs.openSync(r.uri, fs.OpenMode.READ_ONLY);
        m.set(r.uri, fs.statSync(f.fd).size);
        fs.closeSync(f);
      } catch (e) {
        m.set(r.uri, 0);
      }
    });
    this.sizes = m;
    this.uris = list.map((r: RemoteResource) => r.uri);
  }

  columns(): number {
    return Math.max(1, Math.floor((this.w - 24 + SPACING) / (CELL + SPACING)));
  }

  cell(): number {
    const c = this.columns();
    return (this.w - 24 - SPACING * (c - 1)) / c;
  }

  share(list: string[]): void {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    shareUris(ctx, list, 'image/*').catch(() => {
    });
  }

  @Builder
  Tile(u: string, i: number) {
    Stack() {
      Image(u)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Cover)
        .backgroundColor(this.colors.surface)
      Text(extOf(fileNameOf(u)).toUpperCase())
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .textShadow({ radius: 6, color: '#66000000' })
        .position({ x: '100%', y: 0 })
        .translate({ x: '-100%' })
        .padding({ top: 10, right: 10 })
        .zIndex(2)
      Text(humanSize(this.sizes.get(u) ?? 0))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .textShadow({ radius: 6, color: '#66000000' })
        .position({ x: 0, y: '100%' })
        .translate({ y: '-100%' })
        .padding({ left: 10, bottom: 10 })
        .zIndex(2)
    }
    .width(this.cell())
    .height(this.cell())
    .borderRadius(4)
    .clip(true)
    .backgroundColor(this.colors.secondaryContainer)
    .onClick(() => {
      this.pagerAt = i;
    })
  }

  @Builder
  Grid() {
    Scroll(this.scroller) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.uris, (u: string, i: number) => {
          Column() {
            this.Tile(u, i)
          }
          .margin({ right: (i + 1) % this.columns() === 0 ? 0 : SPACING, bottom: SPACING })
        }, (u: string, i: number) => `${i}-${u}-${this.sizes.get(u) ?? -1}`)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 12, bottom: 12 + this.navBarHeight })
    }
    .width('100%')
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .onDidScroll(() => {
      this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
    })
  }

  @Builder
  Loading() {
    Column() {
      Stack() {
        if (this.progress && this.progress.currentPercent > 0) {
          Progress({ value: this.progress.currentPercent * 100, total: 100, type: ProgressType.Ring })
            .width(72)
            .height(72)
            .color(this.colors.primary)
            .style({ strokeWidth: 6 })
          Text(humanSize(Math.max(0, this.progress.currentTotalSize)))
            .fontSize(10)
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .fontColor(this.colors.onSurface)
            .padding(8)
        } else {
          LoadingProgress().width(72).height(72).color(this.colors.primary)
        }
      }
      .width(108)
      .height(108)
      .borderRadius(32)
      .backgroundColor(this.colors.surfaceContainerHigh)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  Overlays() {
    if (this.pagerAt >= 0) {
      ImagePager({
        items: this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u))),
        start: this.pagerAt,
        withEdit: true,
        onClose: () => {
          this.pagerAt = -1;
        },
        onShare: (i: number) => {
          this.share([this.uris[i]]);
        }
      })
    }
  }

  build() {
    Column() {
      LargeTopBar({
        title: tr('collection_mesh_gradients'),
        collapse: this.collapse,
        emoji: 'show'
      })
      if (this.uris.length > 0) {
        this.Grid()
      } else {
        this.Loading()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
    .onAreaChange((_o: Area, n: Area) => {
      this.w = Number(n.width);
    })
    .bindContentCover(this.pagerAt >= 0, this.Overlays(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
