// Port of feature/pdf-tools presentation/signature: SignaturePdfToolContent, SignaturePreview, SignatureSelector,
// SignatureDialog and SignaturePdfToolComponent (saved signatures: PNGs in <files>/signatures).
import { image } from '@kit.ImageKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme, hexAlpha } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { cssColor } from '../../common/ColorUtil';
import { containerBorder, motion } from '../../common/Container';
import { AppIcon } from '../../components/AppIcon';
import { IconBox } from '../../components/IconBox';
import { AlertOverlay } from '../../components/AlertOverlay';
import { TransparencyChecker } from '../../components/Checker';
import { ColorRowSelector } from '../../components/ColorRowSelector';
import { EnhancedSliderItem } from '../../components/EnhancedSliderItem';
import { OneTimePickContent } from '../../components/OneTimePickDialog';
import { pickImages } from '../../common/Picker';
import { emojiUri } from '../../common/Emoji';
import { DEFAULT_DRAW_IMAGE } from '../../common/draw/DrawTypes';
import { loadBrushImage } from '../../common/draw/DrawEngine';
import {
  addSignature, openDocument, renderPage, saveSignature, savedSignatures, SignatureParams
} from '../../common/PdfOps';
import { PdfScaffold } from './PdfScaffold';
import { PageSelectionItem, PageSwitcher } from './PdfWidgets';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';

// CloverShape (200 x 200 path) scaled to size vp, in px
function cloverPath(size: number): string {
  const k = vp2px(size) / 200;
  const p = (x: number, y: number): string => `${(x * k).toFixed(2)} ${(y * k).toFixed(2)}`;
  return `M${p(100, 0)} C${p(130, 0)} ${p(150, 20)} ${p(150, 50)} C${p(180, 50)} ${p(200, 70)} ${p(200, 100)} ` +
    `C${p(200, 130)} ${p(180, 150)} ${p(150, 150)} C${p(150, 180)} ${p(130, 200)} ${p(100, 200)} ` +
    `C${p(70, 200)} ${p(50, 180)} ${p(50, 150)} C${p(20, 150)} ${p(0, 130)} ${p(0, 100)} ` +
    `C${p(0, 70)} ${p(20, 50)} ${p(50, 50)} C${p(50, 20)} ${p(70, 0)} ${p(100, 0)} Z`;
}

function srcOf(data: string): string {
  return data.indexOf('://') < 0 && !data.startsWith('/') ? emojiUri(data) :
    (data.startsWith('/') ? `file://${data}` : data);
}

// a drawn stroke: moveTo + cubicTo(lastMid, prev, mid) per move (the dialog's smoothing)
class StrokeCmd {
  kind: number = 0;
  v: number[] = [];
}

// SignatureDialog: draw on a square canvas (checker + white 60 %), tune (colour, line width in Pt of 500) and
// clear buttons in its bottom corners; Confirm draws the path into a 1024 x 1024 bitmap
@ComponentV2
export struct SignatureDialog {
  @Event onDismiss: () => void = () => {
  };
  @Event onDone: (pm: image.PixelMap) => void = () => {
  };
  @Local strokePt: number = 15;
  @Local drawColor: number = 0xFF000000;
  @Local showTune: boolean = false;
  @Local canvasSize: number = 0;
  private cmds: StrokeCmd[] = [];
  private lastX: number = -1;
  private lastY: number = -1;
  private midX: number = -1;
  private midY: number = -1;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  colors: ColorScheme = appSettings.colors;

  redraw(): void {
    const c = this.ctx;
    c.clearRect(0, 0, this.canvasSize, this.canvasSize);
    this.paint(c, 1, this.canvasSize);
  }

  paint(c: CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D, k: number, sizeForPt: number): void {
    if (this.cmds.length === 0) {
      return;
    }
    c.beginPath();
    for (const cmd of this.cmds) {
      if (cmd.kind === 0) {
        c.moveTo(cmd.v[0] * k, cmd.v[1] * k);
      } else {
        c.bezierCurveTo(cmd.v[0] * k, cmd.v[1] * k, cmd.v[2] * k, cmd.v[3] * k, cmd.v[4] * k, cmd.v[5] * k);
      }
    }
    c.strokeStyle = cssColor(this.drawColor);
    c.lineWidth = sizeForPt * this.strokePt / 500;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.stroke();
  }

  onTouchEvent(e: TouchEvent): void {
    const t = e.touches[0];
    if (t === undefined) {
      return;
    }
    if (e.type === TouchType.Down) {
      const m = new StrokeCmd();
      m.kind = 0;
      m.v = [t.x, t.y];
      this.cmds.push(m);
      this.lastX = t.x;
      this.lastY = t.y;
      this.midX = t.x;
      this.midY = t.y;
      this.redraw();
    } else if (e.type === TouchType.Move) {
      if (Math.abs(t.x - this.lastX) < 1 && Math.abs(t.y - this.lastY) < 1) {
        return;
      }
      const mx = (this.lastX + t.x) / 2;
      const my = (this.lastY + t.y) / 2;
      const m = new StrokeCmd();
      m.kind = 1;
      m.v = [this.midX, this.midY, this.lastX, this.lastY, mx, my];
      this.cmds.push(m);
      this.lastX = t.x;
      this.lastY = t.y;
      this.midX = mx;
      this.midY = my;
      this.redraw();
    }
  }

  confirm(): void {
    const size = 1024;
    const off = new OffscreenCanvas(size, size);
    const c = off.getContext('2d');
    this.paint(c, size / Math.max(1, this.canvasSize), size);
    const pm = c.getPixelMap(0, 0, size, size);
    this.cmds = [];
    this.onDone(pm);
    this.onDismiss();
  }

  @Builder
  CornerButton(icon: string, onTap: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(40)
    .height(40)
    .backgroundColor(hexAlpha(this.colors.surfaceContainerHigh, 0.8))
    .onClick(() => onTap())
  }

  @Builder
  Board() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Stack() {
        TransparencyChecker().width('100%').height('100%')
        Column().width('100%').height('100%').backgroundColor('#99FFFFFF')
        Canvas(this.ctx)
          .width('100%')
          .height('100%')
          .onReady(() => this.redraw())
          .onTouch((e: TouchEvent) => this.onTouchEvent(e))
      }
      .width('100%')
      .height('100%')
      .borderRadius(8)
      .border({ width: 1, color: this.colors.outlineVariant })
      .clip(true)

      this.CornerButton('Rounded.Tune', () => {
        this.showTune = true;
      })
      Row() {
        Blank()
        this.CornerButton('Outlined.Delete', () => {
          this.cmds = [];
          this.redraw();
        })
      }
      .width('100%')
    }
    .width('100%')
    .aspectRatio(1)
    .onAreaChange((_o: Area, n: Area) => {
      this.canvasSize = Number(n.width);
      this.redraw();
    })
  }

  @Builder
  Tune() {
    Column() {
      if (this.showTune) {
        AlertOverlay({
          icon: 'Rounded.Tune',
          title: tr('pen_params'),
          confirmText: tr('close'),
          confirmTonal: true,
          onConfirm: () => {
            this.showTune = false;
          },
          onDismiss: () => {
            this.showTune = false;
          },
          content: () => {
            this.TuneContent()
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  TuneContent() {
    Column({ space: 4 }) {
      Column() {
        ColorRowSelector({
          value: this.drawColor,
          title: tr('paint_color'),
          icon: 'Outlined.BrushColor',
          allowAlpha: false,
          onChange: (c: number) => {
            this.drawColor = c;
            this.redraw();
          }
        })
      }
      .padding(4)
      .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 })
      .backgroundColor(this.colors.surfaceContainerLow)

      EnhancedSliderItem({
        value: this.strokePt,
        title: tr('line_width'),
        icon: 'Rounded.LineWeight',
        min: 1,
        max: 50,
        decimals: 2,
        valueSuffix: ' Pt',
        radius: { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 },
        onValue: (v: number) => {
          this.strokePt = Math.round(v * 100) / 100;
          this.redraw();
        }
      })
    }
  }

  build() {
    AlertOverlay({
      icon: 'Outlined.Signature',
      title: tr('draw_signature'),
      confirmText: tr('confirm'),
      dismissText: tr('close'),
      onConfirm: () => this.confirm(),
      onDismissButton: () => this.onDismiss(),
      onDismiss: () => this.onDismiss(),
      content: () => {
        this.Board()
      }
    })
      .bindContentCover($$this.showTune, this.Tune(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
  }
}

@ComponentV2
export struct SignaturePdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local pages: number[] = [];
  @Local x: number = 0.1;
  @Local y: number = 0.1;
  @Local sizeK: number = 0.25;
  @Local alphaValue: number = 0.3;
  // a rawfile emoji path, a picked uri or a saved signature file
  @Local signature: string = DEFAULT_DRAW_IMAGE;
  @Local signatureAspect: number = 1;
  @Local saved: string[] = [];
  @Local page: number = 0;
  @Local pageImage: image.PixelMap | undefined = undefined;
  @Local aspect: number = 1;
  @Local boxW: number = 0;
  @Local boxH: number = 0;
  @Local showDraw: boolean = false;
  @Local showPickDialog: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.saved = savedSignatures();
    this.measureSignature();
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  // snapshotFlow { uri } -> pages = empty; then all pages once the count is known
  setUri(u: string): void {
    this.input.set(u, false);
    this.page = 0;
    this.pages = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
    this.loadPage();
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  loadPage(): void {
    this.pageImage = undefined;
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
    } catch (e) {
    }
  }

  async measureSignature(): Promise<void> {
    const pm = await this.signaturePicture(256);
    if (pm !== undefined) {
      const s = pm.getImageInfoSync().size;
      this.signatureAspect = s.width / Math.max(1, s.height);
      pm.release();
    }
  }

  async signaturePicture(size: number): Promise<image.PixelMap | undefined> {
    const d = this.signature;
    return await loadBrushImage(d.startsWith('/') ? `file://${d}` : d, size);
  }

  setSignature(data: string): void {
    this.input.changed = true;
    this.signature = data;
    this.measureSignature();
  }

  async pickSignature(mode?: number): Promise<void> {
    const r = await pickImages(1, mode);
    if (r.length > 0) {
      this.setSignature(r[0]);
    }
  }

  async produce(): Promise<string[]> {
    const pm = await this.signaturePicture(this.signature.indexOf('://') < 0 && !this.signature.startsWith('/') ?
      512 : 4096);
    if (pm === undefined) {
      throw new Error(tr('smth_went_wrong', 'signature'));
    }
    const p = new SignatureParams();
    p.x = this.x;
    p.y = this.y;
    p.size = this.sizeK;
    p.pages = this.pages;
    p.opacity = this.alphaValue;
    return [await addSignature(this.input.uri, pm, p)];
  }

  pictureW(): number {
    const w = Math.max(1, this.boxW - 8);
    const h = Math.max(1, this.boxH - 8 - (this.input.pageCount > 1 ? 22 : 0));
    return Math.min(w, h * this.aspect);
  }

  // the signature box in the picture: SignaturePreview's offset maths (y from the bottom)
  sigW(): number {
    const bw = this.pictureW();
    const bh = bw / this.aspect;
    return Math.min(bw * this.sizeK, bh * this.signatureAspect);
  }

  sigLeft(): number {
    const bw = this.pictureW();
    const tw = this.sigW();
    return Math.max(0, Math.min(Math.max(0, bw - tw), bw * this.x - tw / 2));
  }

  sigTop(): number {
    const bh = this.pictureW() / this.aspect;
    const th = this.sigW() / this.signatureAspect;
    const off = Math.max(0, Math.min(Math.max(0, bh - th), bh * this.y - th / 2));
    return bh - off - th;
  }

  @Builder
  Picture() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.pageImage !== undefined) {
          Image(this.pageImage)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Fill)
        }
        if (this.pages.indexOf(this.page) >= 0) {
          Image(srcOf(this.signature))
            .width(this.sigW())
            .height(this.sigW() / this.signatureAspect)
            .objectFit(ImageFit.Contain)
            .opacity(this.alphaValue)
            .position({ x: this.sigLeft(), y: this.sigTop() })
        }
      }
      .width(this.pictureW())
      .height(this.pictureW() / this.aspect)
      .borderRadius(12)
      .clip(true)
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
        activePages: this.pages,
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

  // ImageSelector (title image, will_be_for_signature): the picture in a clover, MiniEdit; tap picks, long press
  // opens the one-time picking dialog
  @Builder
  ImageSelectorRow() {
    Row() {
      Stack() {
        TransparencyChecker()
        Image(srcOf(this.signature))
          .width(48)
          .height(48)
          .objectFit(ImageFit.Cover)
      }
      .width(48)
      .height(48)
      .clipShape(new Path().commands(cloverPath(48)))
      .margin({ right: 16 })

      Column() {
        Text(tr('image')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr('will_be_for_signature')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface, iconSize: 24 })
        .margin({ left: 8 })
        .accessibilityText(tr('edit'))
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture().onAction(() => {
        this.showPickDialog = true;
      }),
      TapGesture().onAction(() => {
        this.pickSignature();
      })))
    .bindContentCover($$this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showPickDialog = false;
          this.pickSignature(mode);
        },
        onClose: () => {
          this.showPickDialog = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }

  @Builder
  DrawDialog() {
    Column() {
      if (this.showDraw) {
        SignatureDialog({
          onDismiss: () => {
            this.showDraw = false;
          },
          onDone: (pm: image.PixelMap) => {
            // updateSignature(data, save = true): opacity 1, the drawing saved and used
            this.alphaValue = 1;
            saveSignature(pm).then((path: string) => {
              this.saved = savedSignatures();
              this.setSignature(path);
            });
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  // SignatureSelector: PreferenceItem(draw_signature, Signature, AddCircle) + the saved signatures below
  @Builder
  SignatureSelectorRow() {
    Column() {
      Row() {
        IconBox({ name: 'Outlined.Signature' })
        Column() {
          Text(tr('draw_signature')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('draw_signature_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 16, right: 8 })

        AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSurface })
      }
      .width('100%')
      .padding(16)

      if (this.saved.length > 0) {
        Scroll() {
          Row({ space: 4 }) {
            ForEach(this.saved, (s: string) => {
              Stack() {
                TransparencyChecker({ cell: 6 }).width('100%').height('100%')
                Column().width('100%').height('100%').backgroundColor('#66FFFFFF')
                Image(`file://${s}`).width('100%').height('100%').objectFit(ImageFit.Contain)
              }
              .width(40)
              .height(40)
              .borderRadius(8)
              .border({ width: 1, color: this.colors.outlineVariant })
              .clip(true)
              .onClick(() => {
                this.alphaValue = 1;
                this.setSignature(s);
              })
            }, (s: string) => s)
          }
          .padding({ left: 16, right: 16, bottom: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .align(Alignment.Start)
      }
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(() => {
      this.showDraw = true;
    })
    .bindContentCover($$this.showDraw, this.DrawDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }

  @Builder
  Controls() {
    this.ImageSelectorRow()
    Column().width('100%').height(0)
    PageSelectionItem({
      value: this.pages,
      pageCount: this.input.pageCount,
      onValueChange: (p: number[]) => {
        this.input.changed = true;
        this.pages = p;
      }
    })
    this.SignatureSelectorRow()
    EnhancedSliderItem({
      value: this.alphaValue,
      title: tr('paint_alpha'),
      icon: 'Rounded.Opacity',
      min: 0,
      max: 1,
      decimals: 2,
      onValue: (v: number) => {
        this.input.changed = true;
        this.alphaValue = Math.round(v * 100) / 100;
      }
    })
    EnhancedSliderItem({
      value: this.x,
      title: tr('offset_x'),
      min: 0,
      max: 1,
      decimals: 2,
      onValue: (v: number) => {
        this.input.changed = true;
        this.x = Math.round(v * 100) / 100;
      }
    })
    EnhancedSliderItem({
      value: this.y,
      title: tr('offset_y'),
      min: 0,
      max: 1,
      decimals: 2,
      onValue: (v: number) => {
        this.input.changed = true;
        this.y = Math.round(v * 100) / 100;
      }
    })
    EnhancedSliderItem({
      value: this.sizeK,
      title: tr('just_size'),
      min: 0.01,
      max: 1,
      decimals: 2,
      onValue: (v: number) => {
        this.input.changed = true;
        this.sizeK = Math.round(v * 100) / 100;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('signature'),
      noDataIcon: 'TwoTone.Stylus',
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
        this.pages = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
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
