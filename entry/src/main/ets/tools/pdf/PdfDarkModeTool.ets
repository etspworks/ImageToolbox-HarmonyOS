// Port of feature/pdf-tools presentation/dark_mode: PdfDarkModeToolContent (+ PdfDarkModePreview,
// PdfDarkModeThemeSelector, PdfDarkModeCustomControls) and PdfDarkModeToolComponent.
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { cssColor } from '../../common/ColorUtil';
import { containerBorder, motion } from '../../common/Container';
import { BLEND_NAMES } from '../../common/Blending';
import { ButtonGroup } from '../../components/ButtonGroup';
import { ColorRowSelector } from '../../components/ColorRowSelector';
import { DataSelector } from '../../components/DataSelector';
import {
  convertToDarkMode, DARK_BLENDS, DARK_CUSTOM, DARK_NEGATIVE, DARK_THEME_COLORS, DARK_THEME_KEYS, DarkModeParams,
  openDocument, renderPage
} from '../../common/PdfOps';
import { PdfScaffold } from './PdfScaffold';
import { PageSwitcher } from './PdfWidgets';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';
import { InfoContainer } from './PdfPageTools';

// previewColorMatrix: Negative = 255 - c; otherwise 255 - (1 - background_c) * luma(0.299 / 0.587 / 0.114)
async function darkPreview(src: image.PixelMap, theme: number, background: number): Promise<image.PixelMap> {
  const info = src.getImageInfoSync();
  const buf = new ArrayBuffer(src.getPixelBytesNumber());
  await src.readPixelsToBuffer(buf);
  const px = new Uint8Array(buf);
  const bgra = info.pixelFormat === image.PixelMapFormat.BGRA_8888;
  const ri = bgra ? 2 : 0;
  const bi = bgra ? 0 : 2;
  if (theme === DARK_NEGATIVE) {
    for (let i = 0; i + 3 < px.length; i += 4) {
      px[i] = 255 - px[i];
      px[i + 1] = 255 - px[i + 1];
      px[i + 2] = 255 - px[i + 2];
    }
  } else {
    const sr = 1 - ((background >>> 16) & 0xFF) / 255;
    const sg = 1 - ((background >>> 8) & 0xFF) / 255;
    const sb = 1 - (background & 0xFF) / 255;
    for (let i = 0; i + 3 < px.length; i += 4) {
      const l = 0.299 * px[i + ri] + 0.587 * px[i + 1] + 0.114 * px[i + bi];
      px[i + ri] = Math.max(0, Math.min(255, Math.round(255 - sr * l)));
      px[i + 1] = Math.max(0, Math.min(255, Math.round(255 - sg * l)));
      px[i + bi] = Math.max(0, Math.min(255, Math.round(255 - sb * l)));
    }
  }
  const out = await image.createPixelMap(buf, {
    size: info.size, pixelFormat: info.pixelFormat, alphaType: info.alphaType, editable: true
  });
  return out;
}

function arkBlend(b: number): BlendMode {
  switch (b) {
    case 24:
      return BlendMode.MULTIPLY;
    case 15:
      return BlendMode.OVERLAY;
    case 16:
      return BlendMode.DARKEN;
    case 17:
      return BlendMode.LIGHTEN;
    case 21:
      return BlendMode.SOFT_LIGHT;
    case 22:
      return BlendMode.DIFFERENCE;
    case 23:
      return BlendMode.EXCLUSION;
    case 25:
      return BlendMode.HUE;
    case 26:
      return BlendMode.SATURATION;
    case 27:
      return BlendMode.COLOR;
    case 28:
      return BlendMode.LUMINOSITY;
    default:
      return BlendMode.SCREEN;
  }
}

@ComponentV2
export struct PdfDarkModeTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local theme: number = 0;
  @Local customColor: number = DARK_THEME_COLORS[2];
  @Local customBlend: number = 14;
  @Local page: number = 0;
  @Local pageImage: image.PixelMap | undefined = undefined;
  @Local shown: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  private renderSeq: number = 0;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, false);
    this.page = 0;
    this.loadPage();
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  params(): DarkModeParams {
    const p = new DarkModeParams();
    p.theme = this.theme;
    p.customColor = this.customColor;
    p.customBlend = this.customBlend;
    return p;
  }

  loadPage(): void {
    this.pageImage = undefined;
    this.shown = undefined;
    if (this.input.uri.length === 0 || this.input.pageCount === 0) {
      return;
    }
    try {
      const doc = openDocument(this.input.uri);
      const pm = renderPage(doc, Math.min(this.page, this.input.pageCount - 1), 1000);
      doc.releaseDocument();
      const s = pm.getImageInfoSync().size;
      this.aspect = s.height > 0 ? s.width / s.height : 1;
      this.pageImage = pm;
      this.refilter();
    } catch (e) {
    }
  }

  // the colour filter depends on the theme only (Custom filters against black)
  async refilter(): Promise<void> {
    const src = this.pageImage;
    if (src === undefined) {
      return;
    }
    const seq = ++this.renderSeq;
    const bg = this.theme === DARK_CUSTOM || this.theme === DARK_NEGATIVE ? 0xFF000000 : DARK_THEME_COLORS[this.theme];
    const res = await darkPreview(src, this.theme, bg);
    if (seq === this.renderSeq) {
      this.shown = res;
    }
  }

  setTheme(t: number): void {
    this.input.changed = true;
    this.theme = t;
    this.refilter();
  }

  async produce(): Promise<string[]> {
    return [convertToDarkMode(this.input.uri, this.params())];
  }

  pictureW(): number {
    const w = Math.max(1, this.boxW - 8);
    const h = Math.max(1, this.boxH - 8 - (this.input.pageCount > 1 ? 22 : 0));
    return Math.min(w, h * this.aspect);
  }

  @Builder
  Picture() {
    Column() {
      Stack() {
        if (this.shown !== undefined) {
          Image(this.shown)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
        }
        if (this.theme === DARK_CUSTOM) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(cssColor(this.customColor))
            .blendMode(arkBlend(this.customBlend))
        }
      }
      .width(this.pictureW())
      .height(this.pictureW() / this.aspect)
      .backgroundColor(cssColor(this.params().overlayColor() === -1 ? 0xFF000000 : this.params().overlayColor()))
      .borderRadius(8)
      .clip(true)
      // CompositingStrategy.Offscreen: the custom overlay blends with this box only
      .blendMode(BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN)
    }
    .padding(4)
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .animation({ duration: motion(250), curve: Curve.EaseOut })
  }

  @Builder
  Preview() {
    Column() {
      PageSwitcher({
        page: this.page,
        pageCount: this.input.pageCount,
        activePages: undefined,
        onPage: (p: number) => {
          this.page = p;
          this.loadPage();
        }
      }) {
        this.Picture()
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onAreaChange((_o: Area, n: Area) => {
      this.boxW = Number(n.width);
      this.boxH = Number(n.height);
    })
  }

  @Builder
  Controls() {
    Column() {
      ButtonGroup({
        title: tr('color_scheme'),
        entries: DARK_THEME_KEYS.map((k: string) => tr(k)),
        dotColors: DARK_THEME_COLORS.map((c: number, i: number) => i === DARK_CUSTOM ? this.customColor :
          (c === -1 ? 0xFFFFFFFF : c)),
        selected: this.theme,
        onSelect: (i: number) => this.setTheme(i)
      })
    }
    .width('100%')
    .padding(4)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    if (this.theme === DARK_CUSTOM) {
      Column({ space: 8 }) {
        ColorRowSelector({
          value: this.customColor,
          title: tr('pdf_dark_mode_blend_color'),
          allowAlpha: false,
          defaultColors: DARK_THEME_COLORS.filter((c: number, i: number) => c !== -1 &&
          DARK_THEME_COLORS.indexOf(c) === i),
          onChange: (c: number) => {
            this.input.changed = true;
            this.customColor = c;
          }
        })
          .padding(4)
          .borderRadius(Sh.sRadius(Sh.corner(20)))
          .border(Sh.sBorder(containerBorder(this.colors)))
          .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
          .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
        Column() {
          DataSelector({
            title: tr('overlay_mode'),
            icon: 'Outlined.Layers',
            entries: DARK_BLENDS.map((b: number) => BLEND_NAMES[b]),
            selected: DARK_BLENDS.indexOf(this.customBlend),
            spanCount: 2,
            onSelect: (k: number) => {
              this.input.changed = true;
              this.customBlend = DARK_BLENDS[k];
            }
          })
        }
        .padding(8)
        .borderRadius(Sh.sRadius(Sh.corner(20)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
      }
      .width('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: motion(250) }))
    }
    InfoContainer(tr('pdf_dark_mode_info'), this.colors)
  }

  build() {
    PdfScaffold({
      title: tr('pdf_dark_mode'),
      noDataIcon: 'TwoTone.DarkMode',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      stickyPreview: true,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => {
        this.input.retry(false);
        this.loadPage();
      },
      produce: () => this.produce(),
      preview: () => {
        this.Preview()
      },
      controls: () => {
        this.Controls()
      }
    })
  }
}
