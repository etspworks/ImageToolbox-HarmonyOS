// Port of feature/code-preview CodePreviewParams, CodeBackgroundPreset and CodePreviewBitmapRenderer
// (renderCodePreviewBitmap): a code window card (header with window controls / file name / language, divider,
// line numbers, highlighted monospace code with 1.55 line spacing) over an optional gradient canvas, rotated,
// with an optional shadow; rendered at 3x.
import { image } from '@kit.ImageKit';
import { common2D, drawing, text } from '@kit.ArkGraphics2D';
import { CodeLanguage, CODE_LANGUAGES, codeTheme, HighlightTheme, highlightedRuns, StyledRun, THEME_DRACULA } from
  './CodeHighlight';
import { FORMATS, ImageFormatInfo } from './ImageCore';

export class CodeBackgroundPreset {
  name: string;
  titleKey: string;
  startColor: number;
  endColor: number;

  constructor(name: string, titleKey: string, startColor: number, endColor: number) {
    this.name = name;
    this.titleKey = titleKey;
    this.startColor = startColor >>> 0;
    this.endColor = endColor >>> 0;
  }
}

export const CODE_BACKGROUNDS: CodeBackgroundPreset[] = [
  new CodeBackgroundPreset('Aurora', 'code_background_aurora', 0xFF6D5DFB, 0xFF24C6DC),
  new CodeBackgroundPreset('Sunset', 'code_background_sunset', 0xFFFF6B6B, 0xFFFFC371),
  new CodeBackgroundPreset('Candy', 'code_background_candy', 0xFFB24592, 0xFFF15F79),
  new CodeBackgroundPreset('Ocean', 'code_background_ocean', 0xFF005AA7, 0xFFFFFDE4),
  new CodeBackgroundPreset('Lime', 'code_background_lime', 0xFF11998E, 0xFF38EF7D),
  new CodeBackgroundPreset('Ember', 'code_background_ember', 0xFF8E2DE2, 0xFF4A00E0),
  new CodeBackgroundPreset('Graphite', 'code_background_graphite', 0xFF232526, 0xFF414345),
  new CodeBackgroundPreset('Paper', 'code_background_paper', 0xFFF8FAFC, 0xFFE2E8F0),
  new CodeBackgroundPreset('Electric', 'code_background_electric', 0xFF7F00FF, 0xFFE100FF),
  new CodeBackgroundPreset('Midnight', 'code_background_midnight', 0xFF0F2027, 0xFF2C5364),
  new CodeBackgroundPreset('Synthwave', 'code_background_synthwave', 0xFFFF00CC, 0xFF333399),
  new CodeBackgroundPreset('Peach', 'code_background_peach', 0xFFED4264, 0xFFFFB88C),
  new CodeBackgroundPreset('Mango', 'code_background_mango', 0xFFF09819, 0xFFEDDE5D),
  new CodeBackgroundPreset('Forest', 'code_background_forest', 0xFF134E5E, 0xFF71B280),
  new CodeBackgroundPreset('Arctic', 'code_background_arctic', 0xFF74EBD5, 0xFFACB6E5),
  new CodeBackgroundPreset('Rose', 'code_background_rose', 0xFFF4C4F3, 0xFFFC67FA),
  new CodeBackgroundPreset('NeonSky', 'code_background_neon_sky', 0xFF00C6FF, 0xFF0072FF),
  new CodeBackgroundPreset('PurpleBliss', 'code_background_purple_bliss', 0xFF360033, 0xFF0B8793),
  new CodeBackgroundPreset('DeepSpace', 'code_background_deep_space', 0xFF000428, 0xFF004E92),
  new CodeBackgroundPreset('Firewatch', 'code_background_firewatch', 0xFFCB2D3E, 0xFFEF473A),
  new CodeBackgroundPreset('Mojito', 'code_background_mojito', 0xFF1D976C, 0xFF93F9B9),
  new CodeBackgroundPreset('CottonCandy', 'code_background_cotton_candy', 0xFFD9A7C7, 0xFFFFFCDC),
  new CodeBackgroundPreset('RoyalNight', 'code_background_royal_night', 0xFF141E30, 0xFF243B55),
  new CodeBackgroundPreset('BlackRose', 'code_background_black_rose', 0xFF2B0A3D, 0xFF8B1E3F),
  new CodeBackgroundPreset('DesertSun', 'code_background_desert_sun', 0xFFC79081, 0xFFDFA579),
  new CodeBackgroundPreset('Mint', 'code_background_mint', 0xFF00B09B, 0xFF96C93D),
  new CodeBackgroundPreset('Ice', 'code_background_ice', 0xFF83A4D4, 0xFFB6FBFF),
  new CodeBackgroundPreset('Lavender', 'code_background_lavender', 0xFFDA22FF, 0xFF9733EE),
  new CodeBackgroundPreset('SolarFlare', 'code_background_solar_flare', 0xFFF12711, 0xFFF5AF19),
  new CodeBackgroundPreset('NorthernLights', 'code_background_northern_lights', 0xFF43C6AC, 0xFF191654),
  new CodeBackgroundPreset('Custom', 'code_background_custom', 0xFF6D5DFB, 0xFF24C6DC)
];

export const CUSTOM_BACKGROUND: number = CODE_BACKGROUNDS.length - 1;

export const DEFAULT_CODE = 'fun main() {\n' +
  '    val toolbox = ImageToolbox(\n' +
  '        fast = true,\n' +
  '        private = true\n' +
  '    )\n' +
  '\n' +
  '    println(toolbox.create())\n' +
  '}';

function pngLossless(): ImageFormatInfo {
  for (const f of FORMATS) {
    if (f.title === 'PNG') {
      return f;
    }
  }
  return FORMATS[0];
}

export class CodePreviewParams {
  code: string = DEFAULT_CODE;
  language: CodeLanguage = CODE_LANGUAGES[0];
  themeName: string = THEME_DRACULA;
  backgroundPreset: number = 0;
  backgroundColors: number[] = [0xFF6D5DFB, 0xFF24C6DC];
  title: string = 'Main.kt';
  fontSize: number = 15;
  outerPadding: number = 28;
  innerPadding: number = 20;
  cornerRadius: number = 18;
  canvasCornerRadius: number = 24;
  rotation: number = 0;
  showCardShadow: boolean = true;
  cardShadowColor: number = 0x66000000;
  cardShadowBlurRadius: number = 14;
  cardShadowOffsetX: number = 0;
  cardShadowOffsetY: number = 5;
  showCanvasBackground: boolean = true;
  showWindowControls: boolean = true;
  showLineNumbers: boolean = true;
  showTitle: boolean = true;
  wrapLongLines: boolean = true;
  outputFormat: ImageFormatInfo = pngLossless();

  copy(): CodePreviewParams {
    const p = new CodePreviewParams();
    p.code = this.code;
    p.language = this.language;
    p.themeName = this.themeName;
    p.backgroundPreset = this.backgroundPreset;
    p.backgroundColors = this.backgroundColors.slice();
    p.title = this.title;
    p.fontSize = this.fontSize;
    p.outerPadding = this.outerPadding;
    p.innerPadding = this.innerPadding;
    p.cornerRadius = this.cornerRadius;
    p.canvasCornerRadius = this.canvasCornerRadius;
    p.rotation = this.rotation;
    p.showCardShadow = this.showCardShadow;
    p.cardShadowColor = this.cardShadowColor;
    p.cardShadowBlurRadius = this.cardShadowBlurRadius;
    p.cardShadowOffsetX = this.cardShadowOffsetX;
    p.cardShadowOffsetY = this.cardShadowOffsetY;
    p.showCanvasBackground = this.showCanvasBackground;
    p.showWindowControls = this.showWindowControls;
    p.showLineNumbers = this.showLineNumbers;
    p.showTitle = this.showTitle;
    p.wrapLongLines = this.wrapLongLines;
    p.outputFormat = this.outputFormat;
    return p;
  }

  // everything the picture depends on (the output format is not part of it)
  renderKey(): string {
    return [this.code, this.language.highlightKey, this.themeName, this.backgroundColors.join(','), this.title,
      this.fontSize, this.outerPadding, this.innerPadding, this.cornerRadius, this.canvasCornerRadius, this.rotation,
      this.showCardShadow, this.cardShadowColor, this.cardShadowBlurRadius, this.cardShadowOffsetX,
      this.cardShadowOffsetY, this.showCanvasBackground, this.showWindowControls, this.showLineNumbers,
      this.showTitle, this.wrapLongLines].join('\u0001');
  }
}

const RENDER_SCALE = 3;
const BASE_CARD_WIDTH = 560;
export const MAX_BITMAP_PIXELS = 65545216;
export const PREVIEW_PIXELS = 2000000;
// what PixelMaps of this size may take here (the source uses 45 % of the free heap)
const MEMORY_PIXELS = 40000000;
const MONO: string[] = ['monospace', 'HarmonyOS Sans Mono', 'Noto Sans Mono', 'Droid Sans Mono'];
// Android's monospace (Droid Sans Mono) line height is 1.164 em; StaticLayout multiplies it by 1.55
const LINE_EM = 1.164;
const LINE_MULT = 1.55;

function c2d(c: number): common2D.Color {
  return { alpha: (c >>> 24) & 0xFF, red: (c >>> 16) & 0xFF, green: (c >>> 8) & 0xFF, blue: c & 0xFF };
}

function withAlpha(c: number, a: number): number {
  return ((Math.round(a * 255) << 24) | (c & 0xFFFFFF)) >>> 0;
}

function style(color: number, size: number, bold: boolean, italic: boolean, lineScale: number): text.TextStyle {
  const s: text.TextStyle = {
    color: c2d(color),
    fontSize: size,
    fontFamilies: MONO,
    fontWeight: bold ? text.FontWeight.W700 : text.FontWeight.W400,
    fontStyle: italic ? text.FontStyle.ITALIC : text.FontStyle.NORMAL
  };
  if (lineScale > 0) {
    s.heightScale = lineScale;
    s.heightOnly = true;
  }
  return s;
}

function paragraph(runs: StyledRun[], base: text.TextStyle, size: number, lineScale: number,
  align: text.TextAlign, maxLines: number = 0): text.Paragraph {
  const ps: text.ParagraphStyle = {
    textStyle: base,
    align: align,
    wordBreak: text.WordBreak.BREAK_WORD
  };
  if (maxLines > 0) {
    ps.maxLines = maxLines;
    base.ellipsis = '…';
    base.ellipsisMode = text.EllipsisMode.END;
  }
  const b = new text.ParagraphBuilder(ps, text.FontCollection.getGlobalInstance());
  for (const r of runs) {
    const st = style(r.color, size, r.bold, r.italic, lineScale);
    if (maxLines > 0) {
      st.ellipsis = '…';
      st.ellipsisMode = text.EllipsisMode.END;
    }
    b.pushStyle(st);
    b.addText(r.text);
    b.popStyle();
  }
  return b.build();
}

class Geometry {
  scale: number = RENDER_SCALE;
  cardWidth: number = 0;
  cardHeight: number = 0;
  headerHeight: number = 0;
  dividerHeight: number = 0;
  innerPadding: number = 0;
  lineNumberWidth: number = 0;
  lineNumberGap: number = 0;
  code: text.Paragraph | undefined = undefined;
  lineNumbers: text.Paragraph | undefined = undefined;
  shadowPadding: number = 0;
  canvasWidth: number = 0;
  canvasHeight: number = 0;
}

function createGeometry(p: CodePreviewParams, theme: HighlightTheme): Geometry {
  const g = new Geometry();
  const scale = g.scale;
  const fontSize = p.fontSize * scale;
  g.innerPadding = p.innerPadding * scale;
  const lineScale = LINE_EM * LINE_MULT;
  const base = style(theme.defaultTextColor, fontSize, false, false, lineScale);
  const runs = highlightedRuns(p.code, p.language.highlightKey, theme);
  const lineCount = Math.max(1, p.code.split('\n').length);
  g.lineNumberGap = p.showLineNumbers ? 14 * scale : 0;
  if (p.showLineNumbers) {
    const probe = paragraph([new StyledRun(`${lineCount}`, theme.defaultTextColor, false, false)], base, fontSize,
      lineScale, text.TextAlign.START);
    probe.layoutSync(100000);
    g.lineNumberWidth = probe.getMaxIntrinsicWidth();
  }
  const minimumCardWidth = BASE_CARD_WIDTH * scale;
  let desiredCodeWidth = 0;
  const codePara = paragraph(runs, base, fontSize, lineScale, text.TextAlign.START);
  if (!p.wrapLongLines) {
    codePara.layoutSync(10000000);
    desiredCodeWidth = codePara.getMaxIntrinsicWidth() + scale;
  }
  g.cardWidth = Math.ceil(Math.max(minimumCardWidth,
    desiredCodeWidth + g.lineNumberWidth + g.lineNumberGap + g.innerPadding * 2));
  const codeWidth = Math.max(1, Math.floor(g.cardWidth - g.innerPadding * 2 - g.lineNumberWidth - g.lineNumberGap));
  codePara.layoutSync(codeWidth);
  g.code = codePara;
  // the last line gets no extra spacing on Android (StaticLayout without addLastLineLineSpacing)
  const lastLineExtra = fontSize * LINE_EM * (LINE_MULT - 1);
  let contentHeight = Math.max(0, codePara.getHeight() - lastLineExtra);
  if (p.showLineNumbers) {
    // logical line numbers on the first visual line of each logical line
    const starts = new Map<number, number>();
    starts.set(0, 1);
    let line = 2;
    for (let i = 0; i < p.code.length; i++) {
      if (p.code.charAt(i) === '\n') {
        starts.set(i + 1, line++);
      }
    }
    const metrics = codePara.getLineMetrics();
    const labels: string[] = metrics.map((m: text.LineMetrics) => {
      const n = starts.get(m.startIndex);
      return n === undefined ? '' : `${n}`;
    });
    // an empty paragraph line still needs a character to keep its height
    const numText = labels.map((l: string) => l.length > 0 ? l : ' ').join('\n');
    const nums = paragraph([new StyledRun(numText, withAlpha(theme.defaultTextColor, 0.32), false, false)],
      style(withAlpha(theme.defaultTextColor, 0.32), fontSize, false, false, lineScale), fontSize, lineScale,
      text.TextAlign.END);
    nums.layoutSync(Math.max(1, Math.ceil(g.lineNumberWidth)));
    g.lineNumbers = nums;
    contentHeight = Math.max(contentHeight, nums.getHeight() - lastLineExtra);
  }
  g.headerHeight = p.showWindowControls || p.showTitle ? 42 * scale : 0;
  g.dividerHeight = g.headerHeight > 0 ? Math.max(1, scale) : 0;
  g.cardHeight = Math.ceil(g.headerHeight + g.dividerHeight + g.innerPadding * 2 + contentHeight);
  g.shadowPadding = p.showCardShadow && p.cardShadowBlurRadius > 0 ?
    Math.ceil((p.cardShadowBlurRadius + Math.max(Math.abs(p.cardShadowOffsetX), Math.abs(p.cardShadowOffsetY))) *
      scale) : 0;
  const layerWidth = g.cardWidth + g.shadowPadding * 2;
  const layerHeight = g.cardHeight + g.shadowPadding * 2;
  const rad = Math.abs(p.rotation) / 180 * Math.PI;
  const rotatedWidth = Math.ceil(layerWidth * Math.cos(rad) + layerHeight * Math.sin(rad));
  const rotatedHeight = Math.ceil(layerWidth * Math.sin(rad) + layerHeight * Math.cos(rad));
  const outerPadding = Math.ceil(p.outerPadding * scale);
  g.canvasWidth = rotatedWidth + outerPadding * 2;
  g.canvasHeight = rotatedHeight + outerPadding * 2;
  return g;
}

function drawHeader(canvas: drawing.Canvas, p: CodePreviewParams, g: Geometry, theme: HighlightTheme): void {
  if (g.headerHeight === 0) {
    return;
  }
  const scale = g.scale;
  const horizontalPadding = 14 * scale;
  let titleStart = horizontalPadding;
  if (p.showWindowControls) {
    const radius = 5 * scale;
    const centerY = g.headerHeight / 2;
    [0xFFFF5F57, 0xFFFEBC2E, 0xFF28C840].forEach((c: number, i: number) => {
      const brush = new drawing.Brush();
      brush.setAntiAlias(true);
      brush.setColor(c2d(c >>> 0));
      canvas.attachBrush(brush);
      canvas.drawCircle(horizontalPadding + radius + i * 17 * scale, centerY, radius);
      canvas.detachBrush();
    });
    titleStart += 63 * scale;
  }
  if (p.showTitle) {
    const langSize = 10 * scale;
    const langColor = withAlpha(theme.defaultTextColor, 0.52);
    const lang = paragraph([new StyledRun(p.language.title, langColor, false, false)],
      style(langColor, langSize, false, false, 0), langSize, 0, text.TextAlign.START, 1);
    lang.layoutSync(100000);
    const languageWidth = lang.getMaxIntrinsicWidth();
    const languageX = g.cardWidth - horizontalPadding - languageWidth;
    const titleSize = 12 * scale;
    const available = Math.max(0, languageX - titleStart - 8 * scale);
    if (p.title.length > 0 && available > 0) {
      const title = paragraph([new StyledRun(p.title, theme.defaultTextColor, true, false)],
        style(theme.defaultTextColor, titleSize, true, false, 0), titleSize, 0, text.TextAlign.START, 1);
      title.layoutSync(available);
      title.paint(canvas, titleStart, g.headerHeight / 2 - title.getHeight() / 2);
    }
    lang.paint(canvas, languageX, g.headerHeight / 2 - lang.getHeight() / 2);
  }
  const brush = new drawing.Brush();
  brush.setColor(c2d(withAlpha(theme.defaultTextColor, 0.1)));
  canvas.attachBrush(brush);
  canvas.drawRect({ left: 0, top: g.headerHeight, right: g.cardWidth, bottom: g.headerHeight + g.dividerHeight });
  canvas.detachBrush();
}

export async function renderCodePreview(p: CodePreviewParams,
  maxBitmapPixels: number = MAX_BITMAP_PIXELS): Promise<image.PixelMap> {
  const theme = codeTheme(p.themeName).highlightTheme();
  const g = createGeometry(p, theme);
  const pixelLimit = Math.max(1, Math.min(maxBitmapPixels, MEMORY_PIXELS));
  const pixelScale = Math.sqrt(pixelLimit / (g.canvasWidth * g.canvasHeight));
  let outputScale = Math.min(1, pixelScale);
  if (outputScale < 1) {
    outputScale *= 0.99;
  }
  const w = Math.max(1, Math.ceil(g.canvasWidth * outputScale));
  const h = Math.max(1, Math.ceil(g.canvasHeight * outputScale));
  const pm = await image.createPixelMap(new ArrayBuffer(w * h * 4), {
    size: { width: w, height: h },
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    alphaType: image.AlphaType.PREMUL,
    editable: true
  });
  const canvas = new drawing.Canvas(pm);
  if (p.showCanvasBackground) {
    const r = p.canvasCornerRadius * g.scale * outputScale;
    const brush = new drawing.Brush();
    brush.setAntiAlias(true);
    const colors = p.backgroundColors.length > 1 ? p.backgroundColors :
      [p.backgroundColors[0], p.backgroundColors[0]];
    brush.setShaderEffect(drawing.ShaderEffect.createLinearGradient({ x: 0, y: 0 }, { x: w, y: h },
      colors.map((c: number) => c >>> 0), drawing.TileMode.CLAMP));
    canvas.attachBrush(brush);
    canvas.drawRoundRect(new drawing.RoundRect({ left: 0, top: 0, right: w, bottom: h }, r, r));
    canvas.detachBrush();
  }
  canvas.save();
  canvas.translate(w / 2, h / 2);
  canvas.rotate(p.rotation, 0, 0);
  canvas.scale(outputScale, outputScale);
  canvas.translate(-(g.cardWidth + g.shadowPadding * 2) / 2, -(g.cardHeight + g.shadowPadding * 2) / 2);
  const cardBrush = new drawing.Brush();
  cardBrush.setAntiAlias(true);
  cardBrush.setColor(c2d(theme.backgroundColor));
  const cr = p.cornerRadius * g.scale;
  if (p.showCardShadow && p.cardShadowBlurRadius > 0) {
    // Paint.setShadowLayer(radius, dx, dy, color), drawn as its own pass: a Brush ShadowLayer on HarmonyOS ignores
    // the colour and the offset. The blur sigma follows Android's radius-to-sigma (0.57735 * r + 0.5).
    const shadowBrush = new drawing.Brush();
    shadowBrush.setAntiAlias(true);
    shadowBrush.setColor(c2d(p.cardShadowColor));
    shadowBrush.setMaskFilter(drawing.MaskFilter.createBlurMaskFilter(drawing.BlurType.NORMAL,
      p.cardShadowBlurRadius * g.scale * 0.57735 + 0.5));
    const dx = p.cardShadowOffsetX * g.scale;
    const dy = p.cardShadowOffsetY * g.scale;
    canvas.attachBrush(shadowBrush);
    canvas.drawRoundRect(new drawing.RoundRect({
      left: g.shadowPadding + dx, top: g.shadowPadding + dy, right: g.shadowPadding + g.cardWidth + dx,
      bottom: g.shadowPadding + g.cardHeight + dy
    }, cr, cr));
    canvas.detachBrush();
  }
  canvas.attachBrush(cardBrush);
  canvas.drawRoundRect(new drawing.RoundRect({
    left: g.shadowPadding, top: g.shadowPadding, right: g.shadowPadding + g.cardWidth,
    bottom: g.shadowPadding + g.cardHeight
  }, cr, cr));
  canvas.detachBrush();
  canvas.save();
  canvas.translate(g.shadowPadding, g.shadowPadding);
  drawHeader(canvas, p, g, theme);
  const contentTop = g.headerHeight + g.dividerHeight + g.innerPadding;
  if (g.lineNumbers) {
    g.lineNumbers.paint(canvas, g.innerPadding, contentTop);
  }
  if (g.code) {
    g.code.paint(canvas, g.innerPadding + g.lineNumberWidth + g.lineNumberGap, contentTop);
  }
  canvas.restore();
  canvas.restore();
  return pm;
}
