import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { findScreen, PDF_OPTIONS, ScreenInfo } from '../common/Screens';
import { AppIcon } from './AppIcon';
import { ToolCard } from '../main/ToolCard';
import { RecentToolsCard } from '../main/RecentToolsCard';
import { extOf, fileNameOf } from '../common/ImageCore';
import { openDocument, renderPage } from '../common/PdfOps';
import { image } from '@kit.ImageKit';
import { buttonShadow, motion } from '../common/Container';
// AnimTool's "anim:<operation>" first arg (ANIM_OP_PREFIX there; not imported: AnimTool -> UrisPreview -> here)
const ANIM_OP_PREFIX = 'anim:';

// Screen.GifTools typed screens of gifAvailableScreens: [operation index in AnimTool's GIF list, title, sub, icon]
class GifTypedOp {
  index: number;
  title: string;
  sub: string;
  icon: string;

  constructor(index: number, title: string, sub: string, icon: string) {
    this.index = index;
    this.title = title;
    this.sub = sub;
    this.icon = icon;
  }
}

const GIF_TYPED_OPS: GifTypedOp[] = [
  new GifTypedOp(1, 'gif_type_to_image', 'gif_type_to_image_sub', 'Outlined.ArtTrack'),
  new GifTypedOp(2, 'gif_type_to_apng', 'gif_type_to_apng_sub', 'Rounded.Apng'),
  new GifTypedOp(3, 'gif_type_to_jxl', 'gif_type_to_jxl_sub', 'Filled.Jxl'),
  new GifTypedOp(4, 'gif_type_to_webp', 'gif_type_to_webp_sub', 'Rounded.Webp'),
];

// Port of core/ui/.../widget/utils/ScreenList.kt (image part): tools offered for the given images
const FILE_SCREENS_SINGLE: number[] = [70, 6, 36, 22];
const FILE_SCREENS_MULTI: number[] = [70, 22];
// ScreenList pdfAvailableScreens (one PDF): Preview, DarkMode, ExtractPages, Merge, Split, RemovePages, Rotate,
// Rearrange, Crop, PageNumbers, Watermark, Signature, Compress, RemoveAnnotations, Flatten, Print, Grayscale, Repair,
// Protect, Unlock, Metadata, ExtractImages, OCR, ZipConvert
const PDF_SCREENS_SINGLE: number[] = [64, 80, 66, 44, 45, 58, 46, 47, 59, 48, 50, 51, 54, 67, 60, 63, 55, 56, 52, 53,
  57, 61, 49, 62];
const SINGLE_IMAGE: number[] = [0, 1, 25, 78, 2, 3, 4, 5, 72, 17, 7, 42, 34, 19, 9, 28, 73, 77, 29, 38, 27, 18, 16,
  20, 35, 8, 71, 11, 12, 41, 21, 23, 24, 37, 13, 15];

function typeOf(uri: string, exts: string[]): boolean {
  const e = extOf(fileNameOf(uri));
  return exts.some((x: string) => e.indexOf(x) >= 0);
}

export function screensForImages(uris: string[]): number[] {
  let ids: number[] = [];
  if (uris.length === 1) {
    ids = SINGLE_IMAGE.concat(FILE_SCREENS_SINGLE);
    const u = uris[0];
    if (typeOf(u, ['png'])) {
      ids.push(21);
    } else if (typeOf(u, ['jpg', 'jpeg', 'jxl'])) {
      ids.push(23);
    } else if (typeOf(u, ['webp'])) {
      ids.push(31);
    }
  } else {
    ids = [1, 2, 25, 4, 9, 16, 72];
    if (uris.length === 2) {
      ids.push(14);
    }
    if (uris.length >= 1 && uris.length <= 20) {
      ids.push(33);
    }
    ids = ids.concat([42, 18, 17, 19, 20, 28, 77, 38, 8, 71, 15]).concat(FILE_SCREENS_MULTI)
      .concat([24, 23, 21, 31, 13]);
  }
  const seen = new Set<number>();
  const res: number[] = [];
  for (const id of ids) {
    if (!seen.has(id) && findScreen(id) !== undefined) {
      seen.add(id);
      res.push(id);
    }
  }
  // favourites first, then the user's tool order
  const fav = appSettings.favoriteScreenList;
  const order = appSettings.screenList;
  const rank = (id: number): number => {
    const i = order.indexOf(id);
    return i >= 0 ? i : 100000 + res.indexOf(id);
  };
  res.sort((a: number, b: number) => {
    const fa = fav.indexOf(a) >= 0 ? 0 : 1;
    const fb = fav.indexOf(b) >= 0 ? 0 : 1;
    return fa !== fb ? fa - fb : rank(a) - rank(b);
  });
  return res;
}

// a PDF's first page (Picture with a PdfImageRequest)
@ComponentV2
export struct PdfThumb {
  @Param uri: string = '';
  @Local pm?: image.PixelMap = undefined;

  aboutToAppear(): void {
    try {
      const doc = openDocument(this.uri);
      this.pm = doc.getPageCount() > 0 ? renderPage(doc, 0, 360) : undefined;
      doc.releaseDocument();
    } catch (e) {
      this.pm = undefined;
    }
  }

  build() {
    Image(this.pm)
      .height(120)
      .constraintSize({ minWidth: 80 })
      .objectFit(ImageFit.Contain)
      .borderRadius(12)
      .backgroundColor(appSettings.colors.surfaceContainerHighest)
  }
}

@ComponentV2
export struct ProcessImagesSheet {
  @Param uris: string[] = [];
  // ExtraDataType: 'image' (null) or 'file' (ExtraDataType.File: filesAvailableScreens)
  @Param kind: string = 'image';
  @Event onDismiss: () => void = () => {
  };
  @Local searching: boolean = false;
  @Local keyword: string = '';
  @Local showHidden: boolean = false;
  @Local hiddenPressed: boolean = false;
  colors: ColorScheme = appSettings.colors;

  ids(): number[] {
    if (this.kind === 'pdf') {
      // pdfAvailableScreens + filesAvailableScreens
      const pdf = this.uris.length === 1 ? PDF_SCREENS_SINGLE : [44];
      return pdf.concat(this.uris.length > 1 ? FILE_SCREENS_MULTI : FILE_SCREENS_SINGLE)
        .filter((id: number) => findScreen(id) !== undefined);
    }
    const files = this.uris.length > 1 ? FILE_SCREENS_MULTI : FILE_SCREENS_SINGLE;
    if (this.kind === 'file') {
      return files.filter((id: number) => findScreen(id) !== undefined);
    }
    // textAvailableScreens: ScanQrCode(text), LoadNetImage(text)
    if (this.kind === 'text') {
      return [27, 10];
    }
    // audioAvailableScreens: AudioCoverExtractor + filesAvailableScreens
    if (this.kind === 'audio') {
      return [39].concat(files).filter((id: number) => findScreen(id) !== undefined);
    }
    // gifAvailableScreens: GifTools (to images / APNG / JXL / WEBP) + filesAvailableScreens
    if (this.kind === 'gif') {
      return [20].concat(files).filter((id: number) => findScreen(id) !== undefined);
    }
    return screensForImages(this.uris);
  }

  // ProcessImagesSheetTitle.of(extraDataType)
  titleIcon(): string {
    switch (this.kind) {
      case 'pdf':
        return 'Rounded.Pdf';
      case 'file':
        return 'Rounded.File';
      case 'audio':
        return 'Rounded.Album';
      case 'gif':
        return 'Rounded.GifBox';
      case 'text':
        return 'Rounded.TextFields';
      default:
        return 'Rounded.Image';
    }
  }

  titleText(): string {
    switch (this.kind) {
      case 'pdf':
        return 'PDF';
      case 'file':
        return tr('file');
      case 'audio':
        return tr('audio');
      case 'gif':
        return 'GIF';
      case 'text':
        return tr('text');
      default:
        return this.uris.length > 1 ? tr('images', this.uris.length) : tr('image');
    }
  }

  // HIDDEN_FOR_SHARE_SCREENS ("/"-joined ids): rememberScreenList partitions them into a collapsed section
  hiddenIds(): number[] {
    appSettings.ver;
    return appSettings.getStr('HIDDEN_FOR_SHARE_SCREENS', '').split('/')
      .map((s: string) => parseInt(s, 10)).filter((n: number) => !isNaN(n));
  }

  allScreens(): ScreenInfo[] {
    const res: ScreenInfo[] = [];
    this.ids().forEach((id: number) => {
      // gifAvailableScreens: GifTools(Type.GifToImage / GifToApng / GifToJxl / GifToWebp), one card each
      if (this.kind === 'gif' && id === 20) {
        GIF_TYPED_OPS.forEach((o: GifTypedOp) => {
          res.push(new ScreenInfo(20, `GIF_Tools_${o.index}`, o.title, o.sub, o.icon, o.icon));
        });
        return;
      }
      // PDF options first: DarkMode shares its id with Code Preview
      res.push((this.kind === 'pdf' ? PDF_OPTIONS.find((p: ScreenInfo) => p.id === id) : undefined) ??
        findScreen(id)!);
    });
    return res;
  }

  // the args a card opens its tool with (typed GIF tools: "anim:<operation>" first)
  urisFor(s: ScreenInfo): string[] {
    if (s.key.startsWith('GIF_Tools_')) {
      return [ANIM_OP_PREFIX + s.key.substring('GIF_Tools_'.length)].concat(this.uris);
    }
    return this.uris;
  }

  hiddenScreens(): ScreenInfo[] {
    const hidden = this.hiddenIds();
    return this.allScreens().filter((s: ScreenInfo) => hidden.indexOf(s.id) >= 0);
  }

  screens(): ScreenInfo[] {
    const hidden = this.hiddenIds();
    const all = this.allScreens().filter((s: ScreenInfo) => hidden.indexOf(s.id) < 0);
    if (this.keyword.trim().length === 0) {
      return all;
    }
    const k = this.keyword.trim().toLowerCase();
    return all.filter((s: ScreenInfo) => s.title.toLowerCase().indexOf(k) >= 0 ||
      s.subtitle.toLowerCase().indexOf(k) >= 0);
  }

  build() {
    Column() {
      // title row
      if (this.searching) {
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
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
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.keyword = '';
            })
          }
        }
        .width('100%')
        .height(56)
        .padding({ left: 4, right: 4 })
        .borderRadius(28)
        .backgroundColor(this.colors.surfaceContainerHigh)
      } else {
        Row() {
          AppIcon({ name: this.titleIcon(), color: this.colors.onSurface })
          Text(this.titleText())
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 12 })
          Blank()
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Outlined.LayersSearchOutline', color: this.colors.onTertiaryContainer })
          }
          .width(40)
          .height(40)
          .backgroundColor(this.colors.tertiaryContainer)
          .onClick(() => {
            this.searching = true;
          })

          Button(tr('close'))
            .shadow(buttonShadow(0.5))
            .fontColor(this.colors.onSecondaryContainer)
            .backgroundColor(this.colors.secondaryContainer)
            .height(40)
            .margin({ left: 8 })
            .onClick(() => this.onDismiss())
        }
        .width('100%')
        .height(56)
        .padding({ left: 8 })
      }

      List({ space: 8 }) {
        // UrisCarousel (shared text has no uris)
        if (this.kind !== 'text') {
        ListItem() {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.uris, (u: string) => {
                if (this.kind === 'pdf') {
                  // UrisCarousel with a PDF: its first page
                  PdfThumb({ uri: u })
                } else if (this.kind === 'file' || this.kind === 'audio') {
                  // Picture error content: the File icon in primary
                  Stack() {
                    AppIcon({ name: 'Outlined.File', color: this.colors.primary, iconSize: 40 })
                  }
                  .width(120)
                  .height(120)
                  .borderRadius(12)
                  .backgroundColor(this.colors.surfaceContainerHighest)
                } else {
                  Image(u)
                    .height(120)
                    .constraintSize({ maxWidth: 200, minWidth: 60 })
                    .objectFit(ImageFit.Cover)
                    .borderRadius(12)
                }
              }, (u: string) => u)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
        }

        if (this.keyword.trim().length === 0 && appSettings.recentToolIds(200)
          .some((id: number) => this.ids().indexOf(id) >= 0)) {
          ListItem() {
            RecentToolsCard({
              uris: this.uris, allowedIds: this.ids(), onOpened: () => this.onDismiss()
            })
          }
        }

        if (this.screens().length === 0) {
          ListItem() {
            Column({ space: 16 }) {
              Text(tr('nothing_found_by_search')).fontSize(18).fontColor(this.colors.onSurface)
                .textAlign(TextAlign.Center)
              AppIcon({ name: 'Outlined.SearchOff', color: this.colors.onSurface, iconSize: 120 })
            }
            .width('100%')
            .padding(24)
          }
        }

        ForEach(this.screens(), (s: ScreenInfo) => {
          ListItem() {
            ToolCard({ screen: s, uris: this.urisFor(s), onOpened: () => this.onDismiss() })
          }
        }, (s: ScreenInfo) => `${s.key}`)

        if (this.hiddenScreens().length > 0 && this.keyword.trim().length === 0) {
          ListItem() {
            Row() {
              AppIcon({
                name: this.showHidden ? 'Rounded.Visibility' : 'Rounded.VisibilityOff',
                color: this.colors.onSurface
              })
              Text(tr('hidden_tools'))
                .fontSize(18)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .layoutWeight(1)
                .margin({ left: 12 })
              AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
                .rotate({ angle: this.showHidden ? 180 : 0 })
                .animation({ duration: motion(250) })
            }
            .width('100%')
            .padding(16)
            .borderRadius(this.hiddenPressed ? 6 : 16)
            .animation({ duration: motion(200) })
            .backgroundColor(this.colors.surfaceContainerHigh)
            .margin({ top: this.showHidden ? 8 : 0, bottom: this.showHidden ? 8 : 0 })
            .onTouch((e: TouchEvent) => {
              if (e.type === TouchType.Down) {
                this.hiddenPressed = true;
              } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
                this.hiddenPressed = false;
              }
            })
            .onClick(() => {
              this.showHidden = !this.showHidden;
            })
          }

          if (this.showHidden) {
            ForEach(this.hiddenScreens(), (s: ScreenInfo) => {
              ListItem() {
                ToolCard({ screen: s, uris: this.urisFor(s), onOpened: () => this.onDismiss() })
              }
            }, (s: ScreenInfo) => `h${s.key}`)
          }
        }
      }
      .layoutWeight(1)
      .padding({ top: 8 })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 8 })
  }
}
