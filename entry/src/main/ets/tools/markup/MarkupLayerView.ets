// Port of feature/markup-layers presentation/components: EditBox (transforms, selection background, animated
// border, tap / long press), Layer + GroupLayer, LayerContent (text via OutlinedText metrics, picture with drop
// shadow, shape via ShapeLayerRenderer). Sizes: the model is in px, ArkUI layout in vp.
import { image } from '@kit.ImageKit';
import { matrix4 } from '@kit.ArkUI';
import { LengthMetrics, LengthMetricsUnit } from '@kit.ArkUI';
import {
  DEC_BOLD, DEC_ITALIC, DEC_LINE_THROUGH, DEC_UNDERLINE, LayerType, LT_IMAGE, LT_SHAPE, LT_STICKER, LT_TEXT,
  MarkupLayer, shadowPadding, Size2
} from '../../common/markup/MarkupModel';
import { drawShapeLayer, resolveShapeRenderData, ShapeRenderData } from '../../common/markup/MarkupShapes';
import { BLEND_SRC_OVER } from '../../common/Blending';
import { motion } from '../../common/Container';
import { hexAlpha } from '../../common/Theme';
import { loadPicture } from './MarkupPictures';

export function argbHex(c: number): string {
  return '#' + (c >>> 0).toString(16).padStart(8, '0');
}

// BlendingMode (Skia ordinal) -> ArkUI BlendMode
export function arkBlend(v: number): BlendMode {
  const map: BlendMode[] = [BlendMode.CLEAR, BlendMode.SRC, BlendMode.DST, BlendMode.SRC_OVER, BlendMode.DST_OVER,
    BlendMode.SRC_IN, BlendMode.DST_IN, BlendMode.SRC_OUT, BlendMode.DST_OUT, BlendMode.SRC_ATOP, BlendMode.DST_ATOP,
    BlendMode.XOR, BlendMode.PLUS, BlendMode.MODULATE, BlendMode.SCREEN, BlendMode.OVERLAY, BlendMode.DARKEN,
    BlendMode.LIGHTEN, BlendMode.COLOR_DODGE, BlendMode.COLOR_BURN, BlendMode.HARD_LIGHT, BlendMode.SOFT_LIGHT,
    BlendMode.DIFFERENCE, BlendMode.EXCLUSION, BlendMode.MULTIPLY, BlendMode.HUE, BlendMode.SATURATION,
    BlendMode.COLOR, BlendMode.LUMINOSITY];
  return map[v] ?? BlendMode.SRC_OVER;
}

// the font family of a DomainFontFamily string ('' = the app's font)
export function layerFontFamily(font: string): string | undefined {
  if (font.length === 0) {
    return undefined;
  }
  return `itb_font_${font}`;
}

// TextLayerMetrics (calculateTextLayerMetrics): font size and padding, in px
export class TextMetrics {
  fontFp: number = 14;
  basePad: number[] = [0, 0, 0, 0];
  pad: number[] = [0, 0, 0, 0];
}

export function textMetrics(type: LayerType, textFullSize: number): TextMetrics {
  const m = new TextMetrics();
  const base = Math.max(1, textFullSize) * type.size;
  m.fontFp = Math.max(0.1, base / 12.5);
  const fontPx = vp2px(m.fontFp) * 1;
  const lineHeight = Math.max(fontPx, Math.ceil(fontPx * 1.172));
  const h = base / 10;
  const v = base / 12;
  const skew = lineHeight * Math.abs(type.geometry !== null ? type.geometry.skewX : 0);
  m.basePad = [h + skew, v, h + skew, v];
  const sp = shadowPadding(type.shadow);
  m.pad = [m.basePad[0] + sp[0], m.basePad[1] + sp[1], m.basePad[2] + sp[2], m.basePad[3] + sp[3]];
  return m;
}

// ------------------------------------------------------------------ text

@ComponentV2
struct OutlineText {
  @Param type: LayerType = new LayerType(LT_TEXT);
  @Param fontFp: number = 14;
  @Param maxLines: number = -1;
  controller: TextController = new TextController();

  aboutToAppear(): void {
    this.apply();
  }

  @Monitor('type', 'fontFp')
  onChange(): void {
    this.apply();
  }

  apply(): void {
    const t = this.type;
    if (t.outline === null) {
      return;
    }
    const fam = layerFontFamily(t.font);
    const style = new TextStyle({
      fontColor: argbHex(t.outline.color),
      fontFamily: fam,
      fontSize: LengthMetrics.fp(this.fontFp),
      fontWeight: t.has(DEC_BOLD) ? FontWeight.Bold : FontWeight.Normal,
      fontStyle: t.has(DEC_ITALIC) ? FontStyle.Italic : FontStyle.Normal,
      strokeWidth: LengthMetrics.px(Math.max(0.01, t.outline.width)),
      strokeColor: argbHex(t.outline.color)
    });
    const s = new MutableStyledString(t.text.length > 0 ? t.text : ' ', [
      { start: 0, length: Math.max(1, t.text.length), styledKey: StyledStringKey.FONT, styledValue: style },
      {
        start: 0, length: Math.max(1, t.text.length), styledKey: StyledStringKey.LETTER_SPACING,
        styledValue: new LetterSpacingStyle(LengthMetrics.fp(0.5))
      },
      {
        start: 0, length: Math.max(1, t.text.length), styledKey: StyledStringKey.PARAGRAPH_STYLE,
        styledValue: new ParagraphStyle({
          textAlign: t.alignment === 1 ? TextAlign.Center : (t.alignment === 2 ? TextAlign.End : TextAlign.Start)
        })
      }
    ]);
    this.controller.setStyledString(s);
  }

  build() {
    Text(undefined, { controller: this.controller })
      .maxLines(this.maxLines > 0 ? this.maxLines : Infinity)
  }
}

@ComponentV2
export struct TextLayerContent {
  @Param type: LayerType = new LayerType(LT_TEXT);
  @Param textFullSize: number = 1;
  @Param maxWidthVp: number = Infinity;
  @Param maxLines: number = -1;

  geometryMatrix(): matrix4.Matrix4Transit {
    const g = this.type.geometry;
    if (g === null) {
      return matrix4.identity();
    }
    return matrix4.init([g.scaleX, 0, 0, 0, -g.skewX, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
  }

  decoration(): TextDecorationType {
    const u = this.type.has(DEC_UNDERLINE);
    const l = this.type.has(DEC_LINE_THROUGH);
    if (u) {
      return TextDecorationType.Underline;
    }
    return l ? TextDecorationType.LineThrough : TextDecorationType.None;
  }

  build() {
    Stack() {
      if (this.type.outline !== null && this.type.outline.width > 0) {
        OutlineText({ type: this.type, fontFp: textMetrics(this.type, this.textFullSize).fontFp, maxLines: this.maxLines })
          .transform(this.geometryMatrix())
      }
      Text(this.type.text)
        .fontSize(textMetrics(this.type, this.textFullSize).fontFp)
        .fontColor(argbHex(this.type.color))
        .fontFamily(layerFontFamily(this.type.font))
        .fontWeight(this.type.has(DEC_BOLD) ? FontWeight.Bold : FontWeight.Normal)
        .fontStyle(this.type.has(DEC_ITALIC) ? FontStyle.Italic : FontStyle.Normal)
        .decoration({ type: this.decoration(), color: argbHex(this.type.color) })
        .letterSpacing(0.5)
        .textAlign(this.type.alignment === 1 ? TextAlign.Center : (this.type.alignment === 2 ? TextAlign.End :
        TextAlign.Start))
        .maxLines(this.maxLines > 0 ? this.maxLines : Infinity)
        .textShadow(this.type.shadow !== null ? {
          radius: this.type.shadow.blurRadius,
          color: argbHex(this.type.shadow.color),
          offsetX: this.type.shadow.offsetX,
          offsetY: this.type.shadow.offsetY
        } : { radius: 0, color: Color.Transparent })
        .transform(this.geometryMatrix())
    }
    .padding({
      left: px2vp(textMetrics(this.type, this.textFullSize).pad[0]),
      top: px2vp(textMetrics(this.type, this.textFullSize).pad[1]),
      right: px2vp(textMetrics(this.type, this.textFullSize).pad[2]),
      bottom: px2vp(textMetrics(this.type, this.textFullSize).pad[3])
    })
    .constraintSize({ maxWidth: this.maxWidthVp })
    .backgroundColor(argbHex(this.type.backgroundColor))
  }
}

// ------------------------------------------------------------------ shape

@ComponentV2
export struct ShapeLayerContent {
  @Param type: LayerType = new LayerType(LT_SHAPE);
  @Param referenceSize: number = 1;
  @Param maxW: number = Infinity;
  @Param maxH: number = Infinity;
  // fixed content size (non-editable copies: group leaves, previews); 0 = measure itself
  @Param fixedW: number = 0;
  @Param fixedH: number = 0;
  settings: RenderingContextSettings = new RenderingContextSettings(true);
  ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  ready: boolean = false;

  data(): ShapeRenderData {
    return resolveShapeRenderData(this.type, this.referenceSize, this.fixedW, this.fixedH, this.maxW, this.maxH,
      vp2px(4));
  }

  @Monitor('type', 'referenceSize', 'fixedW', 'fixedH', 'maxW', 'maxH')
  onChange(): void {
    this.draw();
  }

  draw(): void {
    if (this.ready) {
      drawShapeLayer(this.ctx, this.type, this.data());
    }
  }

  build() {
    Canvas(this.ctx)
      .width(px2vp(this.data().width))
      .height(px2vp(this.data().height))
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
      .onSizeChange(() => this.draw())
  }
}

// ------------------------------------------------------------------ picture

@ComponentV2
export struct PictureLayerContent {
  @Param type: LayerType = new LayerType(LT_IMAGE);
  @Param maxW: number = 1;
  @Param maxH: number = 1;
  @Param cornerPercent: number = 0;
  @Param fixedW: number = 0;
  @Param fixedH: number = 0;
  @Local pm?: image.PixelMap = undefined;
  @Local imgW: number = 0;
  @Local imgH: number = 0;
  settings: RenderingContextSettings = new RenderingContextSettings(true);
  ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings, LengthMetricsUnit.PX);
  ready: boolean = false;
  loadedFor: string = '';

  aboutToAppear(): void {
    this.load();
  }

  @Monitor('type')
  onType(): void {
    if (this.type.imageData !== this.loadedFor) {
      this.load();
    } else {
      this.draw();
    }
  }

  @Monitor('maxW', 'maxH', 'cornerPercent', 'fixedW', 'fixedH', 'imgW')
  onSize(): void {
    this.draw();
  }

  async load(): Promise<void> {
    const src = this.type.imageData;
    this.loadedFor = src;
    const p = await loadPicture(src, this.type.kind === LT_STICKER);
    if (this.loadedFor !== src || p === undefined) {
      return;
    }
    this.pm = p.pixelMap;
    this.imgW = p.width;
    this.imgH = p.height;
    this.draw();
  }

  // resolvePictureRenderData: [width, height, contentLeft, contentTop, contentWidth, contentHeight]
  dims(): number[] {
    const sp = shadowPadding(this.type.shadow);
    const hp = sp[0] + sp[2];
    const vp = sp[1] + sp[3];
    if (this.fixedW > 0 && this.fixedH > 0) {
      const w = Math.max(hp + 1, this.fixedW);
      const h = Math.max(vp + 1, this.fixedH);
      return [w, h, sp[0], sp[1], Math.max(1, w - hp), Math.max(1, h - vp)];
    }
    if (this.imgW <= 0 || this.imgH <= 0) {
      return [1, 1, 0, 0, 1, 1];
    }
    const aw = Math.max(1, this.maxW - hp);
    const ah = Math.max(1, this.maxH - vp);
    const fit = Math.min(1, Math.min(aw / this.imgW, ah / this.imgH));
    const cw = Math.max(1, Math.round(this.imgW * fit));
    const ch = Math.max(1, Math.round(this.imgH * fit));
    return [cw + hp, ch + vp, sp[0], sp[1], cw, ch];
  }

  roundRectPath(c: CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D, x: number, y: number, w: number,
    h: number, r: number): void {
    c.beginPath();
    c.moveTo(x + r, y);
    c.lineTo(x + w - r, y);
    c.arcTo(x + w, y, x + w, y + r, r);
    c.lineTo(x + w, y + h - r);
    c.arcTo(x + w, y + h, x + w - r, y + h, r);
    c.lineTo(x + r, y + h);
    c.arcTo(x, y + h, x, y + h - r, r);
    c.lineTo(x, y + r);
    c.arcTo(x, y, x + r, y, r);
    c.closePath();
  }

  draw(): void {
    if (!this.ready || this.pm === undefined) {
      return;
    }
    const d = this.dims();
    const c = this.ctx;
    c.clearRect(0, 0, d[0] + 2, d[1] + 2);
    const r = this.cornerPercent > 0 ? Math.min(d[4], d[5]) * Math.min(50, this.cornerPercent) / 100 : 0;
    const s = this.type.shadow;
    if (s !== null) {
      // buildPictureShadowRenderData: the shadow is the blurred silhouette (alpha) of the (rounded) picture,
      // tinted with the shadow colour. The canvas' own shadowBlur treats a drawn bitmap as an opaque
      // rectangle, so the silhouette is built by hand and blurred with a filter.
      const w = Math.max(1, Math.ceil(d[4]));
      const h = Math.max(1, Math.ceil(d[5]));
      const off = new OffscreenCanvas(w, h, LengthMetricsUnit.PX);
      const oc = off.getContext('2d');
      if (r > 0) {
        this.roundRectPath(oc, 0, 0, d[4], d[5], r);
        oc.clip();
      }
      oc.drawImage(this.pm, 0, 0, d[4], d[5]);
      const data = oc.getImageData(0, 0, w, h);
      const px = data.data;
      const sr = (s.color >>> 16) & 0xff;
      const sg = (s.color >>> 8) & 0xff;
      const sb = s.color & 0xff;
      const sa = ((s.color >>> 24) & 0xff) / 255;
      for (let i = 0; i < px.length; i += 4) {
        px[i] = sr;
        px[i + 1] = sg;
        px[i + 2] = sb;
        px[i + 3] = Math.round(px[i + 3] * sa);
      }
      oc.clearRect(0, 0, w, h);
      oc.putImageData(data, 0, 0);
      const silhouette = off.transferToImageBitmap();
      c.save();
      if (s.blurRadius > 0) {
        // BlurMaskFilter radius -> gaussian sigma
        c.filter = `blur(${(s.blurRadius * 0.57735 + 0.5).toFixed(2)}px)`;
      }
      c.drawImage(silhouette, d[2] + s.offsetX, d[3] + s.offsetY, d[4], d[5]);
      c.restore();
    }
    c.save();
    if (r > 0) {
      this.roundRectPath(c, d[2], d[3], d[4], d[5], r);
      c.clip();
    }
    c.drawImage(this.pm, d[2], d[3], d[4], d[5]);
    c.restore();
  }

  build() {
    Canvas(this.ctx)
      .width(px2vp(this.dims()[0]))
      .height(px2vp(this.dims()[1]))
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
      .onSizeChange(() => this.draw())
  }
}

// ------------------------------------------------------------------ edit box + layer

@ComponentV2
export struct MarkupLayerView {
  @Param layer: MarkupLayer = new MarkupLayer(new LayerType(LT_TEXT));
  @Param canvasW: number = 1;
  @Param canvasH: number = 1;
  // textFullSize (referenceSizeOverride)
  @Param referenceSize: number = 0;
  @Param interactive: boolean = true;
  // false for render copies (group leaves, previews): sized by the stored content size, nothing written back
  @Param editable: boolean = true;
  @Param showSelectionBackground: boolean = true;
  @Param primary: string = '#000000';
  // ShapeLayer preserveBoundsOnCanvasResize
  @Event onTap: () => void = () => {
  };
  @Event onLongTap: () => void = () => {
  };
  @Local tapScale: number = 1;
  private lastGeometry: string = '';
  private skipNextContentRecalc: boolean = false;

  refSize(): number {
    return this.referenceSize > 0 ? this.referenceSize : Math.max(1, Math.min(this.canvasW, this.canvasH));
  }

  animateTap(): void {
    this.getUIContext().animateTo({ duration: motion(90) }, () => {
      this.tapScale = 0.98;
    });
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: motion(120) }, () => {
        this.tapScale = 1.02;
      });
    }, 90);
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: motion(90) }, () => {
        this.tapScale = 1;
      });
    }, 210);
  }

  // EditBox SideEffect + the bounds recalculation LaunchedEffect
  onMeasured(wVp: number, hVp: number): void {
    if (!this.editable) {
      return;
    }
    const st = this.layer.state;
    const content = new Size2(Math.round(vp2px(wVp)), Math.round(vp2px(hVp)));
    const canvas = new Size2(Math.round(this.canvasW), Math.round(this.canvasH));
    if (!content.specified() || !canvas.specified()) {
      return;
    }
    const corner = this.layer.uiCornerRadiusPercent();
    const prev = this.lastGeometry;
    const geometry = `${canvas.w}x${canvas.h}|${content.w}x${content.h}`;
    const prevCanvas = prev.split('|')[0];
    const prevContent = prev.split('|')[1];
    st.syncCanvasGeometry(canvas, content, false, corner, true, this.layer.type.kind === LT_SHAPE);
    if (st.coerceToBounds) {
      const isCanvasResize = prev.length > 0 && prevCanvas !== `${canvas.w}x${canvas.h}`;
      const isContentResize = prev.length > 0 && prevContent !== `${content.w}x${content.h}`;
      let recalc = false;
      if (prev.length === 0) {
        recalc = true;
      } else if (isCanvasResize) {
        recalc = false;
      } else if (isContentResize && this.skipNextContentRecalc) {
        recalc = false;
      } else if (isContentResize) {
        recalc = true;
      }
      if (recalc) {
        st.applyChanges(canvas.w, canvas.h, content, corner, 1, 0, 0, 0);
      }
      this.skipNextContentRecalc = isCanvasResize;
    }
    this.lastGeometry = geometry;
  }

  @Builder
  Content() {
    if (this.layer.type.kind === LT_TEXT) {
      if (!this.editable && this.layer.state.contentW > 0) {
        TextLayerContent({
          type: this.layer.type,
          textFullSize: this.refSize(),
          maxWidthVp: px2vp(this.layer.state.contentW),
          maxLines: this.layer.visibleLineCount ?? -1
        })
          .width(px2vp(this.layer.state.contentW))
          .height(px2vp(this.layer.state.contentH))
      } else {
        TextLayerContent({
          type: this.layer.type,
          textFullSize: this.refSize(),
          maxWidthVp: px2vp(this.canvasW)
        })
      }
    } else if (this.layer.type.kind === LT_SHAPE) {
      ShapeLayerContent({
        type: this.layer.type,
        referenceSize: this.refSize(),
        maxW: this.canvasW,
        maxH: this.canvasH,
        fixedW: this.editable ? 0 : this.layer.state.contentW,
        fixedH: this.editable ? 0 : this.layer.state.contentH
      })
    } else {
      PictureLayerContent({
        type: this.layer.type,
        maxW: this.canvasW / 2,
        maxH: this.canvasH / 2,
        cornerPercent: this.layer.uiCornerRadiusPercent(),
        fixedW: this.editable ? 0 : this.layer.state.contentW,
        fixedH: this.editable ? 0 : this.layer.state.contentH
      })
    }
  }

  cornerVp(): number {
    const p = this.layer.uiCornerRadiusPercent();
    if (p <= 0) {
      return 0;
    }
    return px2vp(Math.min(this.layer.state.contentW, this.layer.state.contentH) * p / 100);
  }

  build() {
    Stack() {
      Stack() {
        this.Content()
      }
      .opacity(Math.max(0, Math.min(1, this.layer.state.alpha)))
      .blendMode(this.layer.blendingMode === BLEND_SRC_OVER ? BlendMode.NONE : arkBlend(this.layer.blendingMode),
        BlendApplyType.OFFSCREEN)
    }
    // AnimatedBorder: a dashed primary outline while active (stroke kept at ~1.5 vp on screen)
    .border({
      width: 1.5 / Math.max(0.1, this.layer.state.scale * this.tapScale),
      color: this.layer.state.isActive ? this.primary : Color.Transparent,
      style: BorderStyle.Dashed
    })
    .backgroundColor(this.showSelectionBackground && this.layer.state.isActive &&
      this.layer.blendingMode === BLEND_SRC_OVER ? hexAlpha(this.primary, 0.2) : Color.Transparent)
    .borderRadius(this.cornerVp())
    .clip(true)
    .onSizeChange((_o: SizeOptions, n: SizeOptions) => {
      this.onMeasured(n.width as number, n.height as number);
    })
    .translate({ x: px2vp(this.layer.state.offsetX), y: px2vp(this.layer.state.offsetY) })
    .rotate({ angle: this.layer.state.rotation })
    .scale({
      x: this.layer.state.scale * this.tapScale * (this.layer.state.flipH ? -1 : 1),
      y: this.layer.state.scale * this.tapScale * (this.layer.state.flipV ? -1 : 1)
    })
    .visibility(this.layer.state.isVisible ? Visibility.Visible : Visibility.None)
    .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 500 }).onAction(() => {
        if (this.interactive) {
          this.onLongTap();
          this.animateTap();
        }
      }),
      TapGesture().onAction(() => {
        if (this.interactive) {
          const wasActive = this.layer.state.isActive;
          this.onTap();
          if (wasActive) {
            this.animateTap();
          }
        }
      })))
  }
}

// GroupLayer: the leaves drawn as render copies, a hit box per leaf
@ComponentV2
export struct GroupLayerView {
  @Param layer: MarkupLayer = new MarkupLayer(new LayerType(LT_TEXT));
  @Param canvasW: number = 1;
  @Param canvasH: number = 1;
  @Param interactive: boolean = true;
  @Param primary: string = '#000000';
  @Event onTap: () => void = () => {
  };
  @Event onLongTap: () => void = () => {
  };
  @Local tapScale: number = 1;

  aboutToAppear(): void {
    this.sync();
  }

  @Monitor('canvasW', 'canvasH', 'layer')
  onCanvas(): void {
    this.sync();
  }

  sync(): void {
    const size = this.layer.groupContentSize();
    const content = size !== null && size.specified() ? size :
      (this.layer.state.content().specified() ? this.layer.state.content() : new Size2(1, 1));
    this.layer.state.syncCanvasGeometry(new Size2(Math.round(this.canvasW), Math.round(this.canvasH)), content, true);
  }

  leaves(): MarkupLayer[] {
    const leaves = this.layer.canvasLeafLayers(new Size2(Math.round(this.canvasW), Math.round(this.canvasH)));
    if (this.tapScale !== 1) {
      let cx = 0;
      let cy = 0;
      leaves.forEach((l: MarkupLayer) => {
        cx += l.state.offsetX;
        cy += l.state.offsetY;
      });
      cx /= Math.max(1, leaves.length);
      cy /= Math.max(1, leaves.length);
      leaves.forEach((l: MarkupLayer) => {
        l.state.scale *= this.tapScale;
        l.state.offsetX = cx + (l.state.offsetX - cx) * this.tapScale;
        l.state.offsetY = cy + (l.state.offsetY - cy) * this.tapScale;
      });
    }
    if (this.layer.state.isActive) {
      leaves.forEach((l: MarkupLayer) => {
        l.state.isActive = true;
      });
    }
    return leaves;
  }

  animateTap(): void {
    this.getUIContext().animateTo({ duration: motion(90) }, () => {
      this.tapScale = 0.98;
    });
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: motion(120) }, () => {
        this.tapScale = 1.02;
      });
    }, 90);
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: motion(90) }, () => {
        this.tapScale = 1;
      });
    }, 210);
  }

  build() {
    Stack() {
      ForEach(this.leaves(), (l: MarkupLayer) => {
        MarkupLayerView({
          layer: l,
          canvasW: this.canvasW,
          canvasH: this.canvasH,
          referenceSize: Math.max(1, Math.min(this.canvasW, this.canvasH)),
          interactive: false,
          editable: false,
          primary: this.primary
        })
      }, (l: MarkupLayer, i: number) => `${l.id}-${i}-${l.state.offsetX}-${l.state.offsetY}-${l.state.scale}-` +
        `${l.state.rotation}-${l.state.isActive}-${l.state.alpha}-${l.state.isVisible}-${l.type.key()}`)
      if (this.interactive && !this.layer.isLocked) {
        ForEach(this.leaves(), (l: MarkupLayer) => {
          Column()
            .width(px2vp(Math.max(1, l.state.contentW)))
            .height(px2vp(Math.max(1, l.state.contentH)))
            .translate({ x: px2vp(l.state.offsetX), y: px2vp(l.state.offsetY) })
            .rotate({ angle: l.state.rotation })
            .scale({ x: l.state.scale, y: l.state.scale })
            .gesture(GestureGroup(GestureMode.Exclusive,
              LongPressGesture({ duration: 500 }).onAction(() => {
                this.animateTap();
                this.onLongTap();
              }),
              TapGesture().onAction(() => {
                this.animateTap();
                this.onTap();
              })))
        }, (l: MarkupLayer, i: number) => `hit-${l.id}-${i}-${l.state.offsetX}-${l.state.offsetY}-${l.state.scale}`)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
