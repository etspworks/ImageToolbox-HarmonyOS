import { image } from '@kit.ImageKit';
import { appSettings } from '../common/Settings';
import { motion } from '../common/Container';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { fileIo as fs } from '@kit.CoreFileKit';
import { fileNameOf, humanSize } from '../common/ImageCore';
import { computeHistogram, HistogramChart, HistogramData } from './Histogram';
import { ProcessImagesSheet } from './ProcessImagesSheet';
import { ModalSheet } from './ModalSheet';
import { IconBox } from './IconBox';
import { TransparencyChecker } from './Checker';
import { byIndex } from './Shapes';
import { ExifTag, readExif } from '../common/Exif';
import { pasteboard } from '@kit.BasicServicesKit';
import { toasts } from '../common/Toast';

// Clipboard.copy (text) + the "copied" toast
function copyText(s: string): void {
  try {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, s));
    toasts.showToast({ message: tr('copied_to_clipboard') });
  } catch (e) {
  }
}

export class PreviewItem {
  pm: image.PixelMap | undefined = undefined;
  uri: string = '';
  name: string = '';

  constructor(pm: image.PixelMap | undefined, uri: string, name: string) {
    this.pm = pm;
    this.uri = uri;
    this.name = name;
  }
}

// UrisPreview (portrait): FlowRow of square tiles, count = clamp(size + 1, 2, 3) per row, each tile with a 50 %
// scrim, its 1-based index (24 sp) and the file name (11 sp, end-aligned, bottom). The extra last tile is the
// "add" slot (a loading indicator while the tool computes). A tap opens the ImagePager.
@ComponentV2
export struct UrisPreview {
  @Param items: PreviewItem[] = [];
  @Param loading: boolean = false;
  // onAddUris != null: the extra last tile adds files (AddPhotoAlt at a third of the tile)
  @Param addable: boolean = false;
  // onRemoveUri != null: a RemoveCircle at the top end of every tile, active with more than one file
  @Param removable: boolean = false;
  @Event onOpen: (index: number) => void = () => {
  };
  @Event onAdd: () => void = () => {
  };
  @Event onRemove: (index: number) => void = () => {
  };
  // addUrisContent icon
  @Param addIcon: string = 'Outlined.AddPhotoAlt';
  // errorContent overrides per tile: an icon drawn on a colour instead of the picture ('' = the picture)
  @Param tileIcons: string[] = [];
  @Param tileColors: string[] = [];
  @Param tileContentColors: string[] = [];
  @Param showChecker: boolean = true;
  // showScrimForNonSuccess = false: the error tiles (tileIcons) have no 50 % scrim
  @Param scrimForErrors: boolean = true;
  // a progress indicator over the error tile (AudioCoverExtractor: the cover is being read)
  @Param tileLoading: boolean[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local w: number = 0;
  // pictures that failed to load: the default errorContent (Outlined.File in primary)
  @Local failed: string[] = [];

  overrideIcon(i: number): string {
    return this.tileIcons[i] ?? '';
  }

  count(): number {
    return Math.max(2, Math.min(3, this.items.length + 1));
  }

  tile(): number {
    const c = this.count();
    return Math.max(10, (this.w - 4 * (c - 1)) / c);
  }

  build() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.items, (it: PreviewItem, i: number) => {
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.overrideIcon(i).length > 0) {
            Stack() {
              AppIcon({
                name: this.overrideIcon(i),
                color: this.tileContentColors[i] ?? this.colors.onSurface,
                iconSize: this.tile() / 3
              })
              if (this.tileLoading[i] === true) {
                LoadingProgress()
                  .width(this.tile() / 3 + 16)
                  .height(this.tile() / 3 + 16)
                  .color(this.colors.primary)
                  .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
              }
            }
            .width('100%')
            .height('100%')
            .backgroundColor(this.tileColors[i] ?? this.colors.surfaceContainerHighest)
          } else if (this.failed.indexOf(it.uri) >= 0 && !it.pm) {
            Column() {
              AppIcon({ name: 'Outlined.File', color: this.colors.primary, iconSize: this.tile() / 3 })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else {
          if (this.showChecker) {
            TransparencyChecker()
          }
          if (it.pm) {
            Image(it.pm).width('100%').height('100%').objectFit(ImageFit.Cover)
          } else {
            Image(it.uri).width('100%').height('100%').objectFit(ImageFit.Cover)
              .onError(() => {
                this.failed = this.failed.concat([it.uri]);
              })
          }
          }
          Column().width('100%').height('100%')
            .backgroundColor(this.overrideIcon(i).length > 0 && !this.scrimForErrors ? Color.Transparent : '#80000000')
          Text(`${i + 1}`)
            .fontSize(24)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .margin(8)
          Text(it.name)
            .fontSize(11)
            .lineHeight(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .textAlign(TextAlign.End)
            .maxLines(3)
            .width('100%')
            .padding(8)
            .position({ x: 0, y: '100%' })
            .translate({ y: '-100%' })
          if (this.removable) {
            Row() {
              AppIcon({ name: 'Outlined.RemoveCircle', color: '#B3FFFFFF', iconSize: 24 })
            }
            .padding(4)
            .borderRadius(16)
            .backgroundColor('#33000000')
            .opacity(this.items.length > 1 ? 1 : 0)
            .enabled(this.items.length > 1)
            .position({ x: '100%', y: 0 })
            .translate({ x: -36 })
            .margin({ top: 4 })
            .accessibilityText(tr('remove'))
            .onClick(() => this.onRemove(i))
          }
        }
        .width(this.tile())
        .height(this.tile())
        .borderRadius(4)
        .clip(true)
        .backgroundColor(this.colors.surfaceContainerHighest)
        .margin({ right: (i + 1) % this.count() === 0 ? 0 : 4, bottom: 4 })
        .onClick(() => this.onOpen(i))
      }, (it: PreviewItem, i: number) =>
      `${i}-${it.name}-${it.uri}-${this.overrideIcon(i)}-${this.tileColors[i] ?? ''}-${this.failed.indexOf(it.uri) >= 0}-${this.tileLoading[i] === true}`)
      if (this.loading) {
        Stack() {
          LoadingProgress().width(this.tile() / 2).height(this.tile() / 2).color(this.colors.primary)
        }
        .width(this.tile())
        .height(this.tile())
        .borderRadius(4)
        .backgroundColor(this.colors.surfaceContainerHigh)
      } else if (this.addable) {
        Stack() {
          AppIcon({ name: this.addIcon, color: this.colors.onSurface, iconSize: this.tile() / 3 })
        }
        .width(this.tile())
        .height(this.tile())
        .borderRadius(4)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .accessibilityText(tr('add'))
        .onClick(() => this.onAdd())
      }
    }
    .width('100%')
    .onAreaChange((_o: Area, n: Area) => {
      this.w = Number(n.width);
    })
  }
}

class InfoRow {
  title: string = '';
  value: string = '';
  icon: string = '';

  constructor(title: string, value: string, icon: string) {
    this.title = title;
    this.value = value;
    this.icon = icon;
  }
}

// One ImagePager page: Picture + zoomable (max 20x, double tap toggles 5x at the finger, tap toggles the bars)
// + anchoredDraggable (vertical drag at 1x moves the picture; past a third of the screen or a fast fling it leaves
// and the pager closes, else it springs back). Reports zoom (the pager stops paging) and drag progress (scrim alpha).
@ComponentV2
struct ZoomablePage {
  @Param item: PreviewItem = new PreviewItem(undefined, '', '');
  @Param topPad: number = 0;
  @Param bottomPad: number = 0;
  @Event onTap: () => void = () => {
  };
  @Event onZoomed: (zoomed: boolean) => void = () => {
  };
  @Event onDrag: (progress: number) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Local zoom: number = 1;
  @Local offX: number = 0;
  @Local offY: number = 0;
  @Local dragY: number = 0;
  private baseZoom: number = 1;
  private baseX: number = 0;
  private baseY: number = 0;
  private w: number = 0;
  private h: number = 0;

  private clampOffsets(): void {
    const mx = this.w * (this.zoom - 1) / 2;
    const my = this.h * (this.zoom - 1) / 2;
    this.offX = Math.max(-mx, Math.min(mx, this.offX));
    this.offY = Math.max(-my, Math.min(my, this.offY));
  }

  private setZoom(z: number): void {
    const was = this.zoom > 1.01;
    this.zoom = z;
    const now = this.zoom > 1.01;
    if (was !== now) {
      this.onZoomed(now);
    }
  }

  build() {
    // clipToBounds() before systemBarsPadding(): clipped at the screen, so a zoomed picture may go under the bars
    Stack() {
      if (this.item.pm) {
        Image(this.item.pm).width('100%').height('100%').objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom })
          .translate({ x: this.offX, y: this.offY + this.dragY })
      } else {
        Image(this.item.uri).width('100%').height('100%').objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom })
          .translate({ x: this.offX, y: this.offY + this.dragY })
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .padding({ top: this.topPad, bottom: this.bottomPad })
    .onAreaChange((_o: Area, n: Area) => {
      this.w = n.width as number;
      this.h = n.height as number;
    })
    .gesture(GestureGroup(GestureMode.Parallel,
      GestureGroup(GestureMode.Exclusive,
        TapGesture({ count: 2 }).onAction((e: GestureEvent) => {
          if (this.zoom > 1.01) {
            this.setZoom(1);
            this.offX = 0;
            this.offY = 0;
          } else {
            // toggleScale(5f, position): the tapped point stays under the finger
            const fx = (e.fingerList.length > 0 ? e.fingerList[0].localX : this.w / 2) - this.w / 2;
            const fy = (e.fingerList.length > 0 ? e.fingerList[0].localY : this.h / 2) - this.h / 2;
            this.setZoom(5);
            this.offX = -fx * 4;
            this.offY = -fy * 4;
            this.clampOffsets();
          }
        }),
        TapGesture({ count: 1 }).onAction(() => this.onTap())),
      PinchGesture()
        .onActionStart(() => {
          this.baseZoom = this.zoom;
        })
        .onActionUpdate((e: GestureEvent) => {
          this.setZoom(Math.max(1, Math.min(20, this.baseZoom * e.scale)));
          this.clampOffsets();
        }),
      PanGesture({ direction: this.zoom > 1.01 ? PanDirection.All : PanDirection.Vertical })
        .onActionStart(() => {
          this.baseX = this.offX;
          this.baseY = this.offY;
        })
        .onActionUpdate((e: GestureEvent) => {
          if (this.zoom > 1.01) {
            this.offX = this.baseX + e.offsetX;
            this.offY = this.baseY + e.offsetY;
            this.clampOffsets();
          } else {
            this.dragY = e.offsetY;
            this.onDrag(1 - Math.min(1, Math.abs(this.dragY) / Math.max(1, this.h)));
          }
        })
        .onActionEnd((e: GestureEvent) => {
          if (this.zoom > 1.01) {
            return;
          }
          const far = Math.abs(this.dragY) > this.h / 3 || Math.abs(e.velocityY) > 1500;
          if (far) {
            const target = this.dragY >= 0 ? this.h : -this.h;
            animateTo({ duration: motion(250), curve: Curve.EaseIn, onFinish: () => this.onDismiss() }, () => {
              this.dragY = target;
            });
            this.onDrag(0);
          } else {
            animateTo({ duration: motion(300), curve: Curve.EaseOut }, () => {
              this.dragY = 0;
            });
            this.onDrag(1);
          }
        })))
  }
}

// ImagePager (core/ui widget/image/ImagePager): full-screen pager on a 60 % scrim; a tap toggles the bars.
// Top bar (scrim 50 %): back, centred "i/n" (when more than one), share and edit (ProcessImagesPreferenceSheet).
// Bottom bar (with uris): file name, size chip (primaryContainer), info button (MetadataPreviewButton sheet:
// file name, size, resolution, dates, path, mime type + EXIF tags) and a 90 x 50 histogram.
@ComponentV2
export struct ImagePager {
  @Param items: PreviewItem[] = [];
  @Param start: number = 0;
  @Param withEdit: boolean = false;
  @Event onClose: () => void = () => {
  };
  @Event onShare: (index: number) => void = () => {
  };
  @Local index: number = 0;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  @Local hideControls: boolean = false;
  @Local zoomed: boolean = false;
  @Local dragProgress: number = 1;
  @Local fileSize: number = 0;
  @Local hist: HistogramData | undefined = undefined;
  @Local showEdit: boolean = false;
  @Local showInfo: boolean = false;
  @Local infoRows: InfoRow[] = [];
  @Local exifRows: ExifTag[] = [];
  colors: ColorScheme = appSettings.colors;
  private backHandler: () => void = () => this.onClose();
  private loadId: number = 0;

  aboutToAppear(): void {
    this.index = this.start;
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    pushBackHandler(this.backHandler);
    this.loadCurrent();
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  current(): PreviewItem | undefined {
    return this.index >= 0 && this.index < this.items.length ? this.items[this.index] : undefined;
  }

  async loadCurrent(): Promise<void> {
    const id = ++this.loadId;
    const it = this.current();
    this.fileSize = 0;
    this.hist = undefined;
    if (!it || it.uri.length === 0) {
      if (it?.pm) {
        this.hist = await computeHistogram(it.pm);
      }
      return;
    }
    try {
      const f = fs.openSync(it.uri, fs.OpenMode.READ_ONLY);
      try {
        const size = fs.statSync(f.fd).size;
        const src = image.createImageSource(f.fd);
        const pm = await src.createPixelMap({ desiredSize: { width: 256, height: 256 } });
        const h = await computeHistogram(pm);
        await src.release();
        if (id === this.loadId) {
          this.fileSize = size;
          this.hist = h;
        }
      } finally {
        fs.closeSync(f);
      }
    } catch (e) {
    }
  }

  async openInfo(): Promise<void> {
    const it = this.current();
    if (!it || it.uri.length === 0) {
      return;
    }
    const rows: InfoRow[] = [];
    const name = it.name.length > 0 ? it.name : fileNameOf(it.uri);
    rows.push(new InfoRow(tr('filename'), name, 'Outlined.TextSearch'));
    let mtime = 0;
    let mime = '';
    try {
      const f = fs.openSync(it.uri, fs.OpenMode.READ_ONLY);
      try {
        const st = fs.statSync(f.fd);
        mtime = st.mtime;
        rows.push(new InfoRow(tr('file_size'), humanSize(st.size), 'Outlined.Straighten'));
        const src = image.createImageSource(f.fd);
        const info = await src.getImageInfo();
        mime = info.mimeType ?? '';
        const w = info.size.width;
        const h = info.size.height;
        const mp = Math.round(w * h / 100000) / 10;
        rows.push(new InfoRow(tr('resolution'), mp > 0 ? `${w} × ${h} • ${mp.toFixed(1)} MP` : `${w} × ${h}`,
          'Outlined.ImageResize'));
        await src.release();
      } finally {
        fs.closeSync(f);
      }
    } catch (e) {
    }
    if (mtime > 0) {
      const d = new Date(mtime * 1000);
      const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September',
        'October', 'November', 'December'];
      const two = (n: number) => n < 10 ? `0${n}` : `${n}`;
      rows.push(new InfoRow(tr('sort_by_date_modified'),
        `${d.getDate()} ${months[d.getMonth()]}, ${d.getFullYear()} • ${two(d.getHours())}:${two(d.getMinutes())}`,
        'Outlined.EditCalendar'));
    }
    const slash = it.uri.lastIndexOf('/');
    if (slash > 0) {
      rows.push(new InfoRow(tr('path'), decodeURIComponent(it.uri.substring(0, slash)), 'Outlined.FolderOpen'));
    }
    if (mime.length > 0) {
      rows.push(new InfoRow(tr('mime_type'), mime, 'Outlined.DataObject'));
    }
    this.infoRows = rows;
    try {
      this.exifRows = (await readExif(it.uri)).filter((t: ExifTag) => t.value.trim().length > 0);
    } catch (e) {
      this.exifRows = [];
    }
    this.showInfo = true;
  }

  @Builder
  TopIcon(icon: string, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: Color.White })
    }
    .width(48)
    .height(48)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  InfoItem(title: string, value: string, icon: string, radius: BorderRadiuses) {
    Row() {
      if (icon.length > 0) {
        IconBox({ name: icon })
      }
      Column({ space: 2 }) {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(value).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).opacity(0.6)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: icon.length > 0 ? 16 : 0 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .backgroundColor(this.colors.surfaceContainer)
    .onClick(() => {
      copyText(value);
    })
  }

  @Builder
  InfoContent() {
    Column({ space: 4 }) {
      ForEach(this.infoRows, (r: InfoRow, i: number) => {
        this.InfoItem(r.title, r.value, r.icon, byIndex(i, this.infoRows.length + (this.exifRows.length > 0 ? 1 : 0)))
      }, (r: InfoRow) => r.title)
      if (this.exifRows.length > 0) {
        Column({ space: 4 }) {
          Row() {
            IconBox({ name: 'Outlined.Exif' })
            Text(tr('metadata')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
              .margin({ left: 14 })
          }
          .width('100%')
          .padding(10)

          ForEach(this.exifRows, (t: ExifTag, i: number) => {
            this.InfoItem(t.key, t.value, '', byIndex(i, this.exifRows.length))
          }, (t: ExifTag) => t.key)
        }
        .padding({ left: 8, right: 8, bottom: 8 })
        .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 })
        .backgroundColor(this.colors.surfaceContainer)
      }
    }
    .padding(12)
  }

  @Builder
  Sheets() {
    if (this.showEdit) {
      ProcessImagesSheet({
        uris: this.current() ? [this.current()!.uri] : [],
        onDismiss: () => {
          this.showEdit = false;
        }
      })
    }
  }

  @Builder
  InfoSheet() {
    ModalSheet({
      titleIcon: 'Rounded.Info',
      title: tr('image_info'),
      confirmText: tr('close'),
      onConfirm: () => {
        this.showInfo = false;
      },
      onDismiss: () => {
        this.showInfo = false;
      },
      content: () => {
        this.InfoContent()
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Swiper() {
        ForEach(this.items, (it: PreviewItem) => {
          ZoomablePage({
            item: it,
            topPad: this.statusBarHeight,
            bottomPad: this.navBarHeight,
            onTap: () => {
              this.hideControls = !this.hideControls;
            },
            onZoomed: (z: boolean) => {
              this.zoomed = z;
            },
            onDrag: (p: number) => {
              this.dragProgress = p;
            },
            onDismiss: () => this.onClose()
          })
        }, (it: PreviewItem, i: number) => `${i}-${it.name}-${it.uri}`)
      }
      .index(this.start)
      .indicator(false)
      .loop(false)
      .disableSwipe(this.zoomed || this.dragProgress < 1)
      .itemSpace(16)
      .width('100%')
      .height('100%')
      .onChange((i: number) => {
        this.index = i;
        this.loadCurrent();
      })
      .bindSheet($$this.showEdit, this.Sheets(), {
        height: SheetSize.LARGE,
        dragBar: true,
        showClose: false,
        backgroundColor: this.colors.surfaceContainerLow
      })

      if (!this.hideControls && this.dragProgress >= 1) {
        Row() {
          this.TopIcon('Rounded.ArrowBack', tr('exit'), () => this.onClose())
          Text(this.items.length > 1 ? `${this.index + 1}/${this.items.length}` : '')
            .fontSize(22)
            .fontColor(Color.White)
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
          this.TopIcon('Rounded.Share', tr('share'), () => this.onShare(this.index))
          if (this.withEdit) {
            this.TopIcon('Rounded.EditAlt', tr('edit'), () => {
              this.showEdit = true;
            })
          }
        }
        .width('100%')
        .height(64 + this.statusBarHeight)
        .padding({ top: this.statusBarHeight, left: 4, right: 4 })
        .backgroundColor('#80000000')
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))

        if (this.current() && this.current()!.uri.length > 0 && this.hist) {
          Row() {
            Row() {
              Text(this.current()!.name.length > 0 ? this.current()!.name : fileNameOf(this.current()!.uri))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .flexShrink(1)
              if (this.fileSize > 0) {
                Text(humanSize(this.fileSize))
                  .fontSize(12.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onPrimaryContainer)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(20)
                  .backgroundColor(this.colors.primaryContainer)
                  .margin({ left: 8 })
              }
              Row() {
                AppIcon({ name: 'Rounded.Info', color: this.colors.onSecondaryContainer, iconSize: 18 })
              }
              .width(24)
              .height(24)
              .justifyContent(FlexAlign.Center)
              .borderRadius(12)
              .backgroundColor(this.colors.secondaryContainer)
              .margin({ left: 4 })
              .accessibilityText(tr('image_info'))
              .onClick(() => {
                this.openInfo();
              })
            }
            .layoutWeight(1)

            Column() {
              HistogramChart({ data: this.hist })
            }
            .width(90)
            .height(50)
            .margin({ left: 16 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 16, bottom: 16 + this.navBarHeight })
          .backgroundColor('#80000000')
          .position({ x: 0, y: '100%' })
          .translate({ y: '-100%' })
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
        }
      }
    }
    .width('100%')
    .height('100%')
    // scrim at 60 % x drag progress
    .backgroundColor(hexAlpha(this.colors.scrim, 0.6 * this.dragProgress))
    .bindContentCover($$this.showInfo, this.InfoSheet(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
