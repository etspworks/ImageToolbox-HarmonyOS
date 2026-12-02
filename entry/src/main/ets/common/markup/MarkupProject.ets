// Port of feature/markup-layers data/project (MarkupProjectFile + MarkupMapper + AssetRegistry) and the project part
// of AndroidMarkupLayersApplier: an .itp file is a ZIP with project.json (the source's Gson field names) and the
// pictures / imported fonts it uses under assets/.
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { ArchiveSource, readZip, zipEntries } from '../ArchiveEngine';
import {
  ALIGNMENT_NAMES, BackgroundBehavior, BG_COLOR, BG_IMAGE, BG_NONE, DECORATION_NAMES, DropShadow, EditBoxState,
  layerCornerRadiusPercent, LayerType, LT_IMAGE, LT_SHAPE, LT_STICKER, LT_TEXT, MarkupLayer, Outline, ShapeMode,
  shapeKindFrom, SHAPE_KIND_NAMES, TextGeometry
} from './MarkupModel';
import { stickerAndroidUri, stickerRawPath } from '../../tools/markup/MarkupPictures';
import { BLEND_SRC_OVER } from '../Blending';
import { tr } from '../Strings';

export const MARKUP_PROJECT_EXT = 'itp';
const PROJECT_JSON = 'project.json';
const PROJECT_VERSION = 1;

// ------------------------------------------------------------------ JSON shapes (MarkupProjectFile.kt)

class BackgroundSnapshot {
  type: string = 'None';
  assetPath?: string | null = null;
  width?: number | null = null;
  height?: number | null = null;
  color?: number | null = null;
}

class PositionSnapshot {
  scale: number = 1;
  rotation: number = 0;
  isFlippedHorizontally: boolean = false;
  isFlippedVertically: boolean = false;
  offsetX: number = 0;
  offsetY: number = 0;
  alpha: number = 1;
  canvasWidth: number = 0;
  canvasHeight: number = 0;
  coerceToBounds: boolean = true;
  isVisible: boolean = true;
}

class DropShadowSnapshot {
  color: number = 0;
  offsetX: number = 0;
  offsetY: number = 0;
  blurRadius: number = 0;
}

class OutlineSnapshot {
  color: number = 0;
  width: number = 0;
}

class GeometrySnapshot {
  scaleX: number = 1;
  skewX: number = 0;
}

class FontSnapshot {
  type: string = 'Resource';
  resourceId?: number | null = null;
  path?: string | null = null;
  resourceName?: string | null = null;
  familyKey?: string | null = null;
  assetPath?: string | null = null;
  filename?: string | null = null;
}

class TextSnapshot {
  color: number = 0;
  size: number = 0.5;
  font: FontSnapshot | null = null;
  backgroundColor: number = 0;
  text: string = '';
  decorations: string[] = [];
  outline: OutlineSnapshot | null = null;
  alignment: string = 'Start';
  geometricTransform?: GeometrySnapshot | null = null;
  shadow?: DropShadowSnapshot | null = null;
}

class PictureSnapshot {
  assetPath?: string | null = null;
  value?: string | null = null;
  shadow?: DropShadowSnapshot | null = null;
}

class ShapeSnapshot {
  modeName?: string | null = null;
  modeOrdinal: number = 0;
  color: number = 0;
  strokeWidth: number = 16;
  widthRatio: number = 0.35;
  heightRatio: number = 0.35;
  fillColor?: number | null = null;
  rotationDegrees?: number | null = null;
  cornerRadius?: number | null = null;
  vertices?: number | null = null;
  isRegular?: boolean | null = null;
  innerRadiusRatio?: number | null = null;
  sizeScale?: number | null = null;
  angle?: number | null = null;
  shadow?: DropShadowSnapshot | null = null;
}

class LayerSnapshot {
  type: string = 'Text';
  position: PositionSnapshot = new PositionSnapshot();
  contentWidth?: number | null = null;
  contentHeight?: number | null = null;
  visibleLineCount?: number | null = null;
  cornerRadiusPercent: number = 0;
  isLocked: boolean = false;
  blendingMode: number = BLEND_SRC_OVER;
  text?: TextSnapshot | null = null;
  picture?: PictureSnapshot | null = null;
  shape?: ShapeSnapshot | null = null;
  groupedLayers: LayerSnapshot[] = [];
}

class EditorSnapshot {
  background: BackgroundSnapshot = new BackgroundSnapshot();
  layers: LayerSnapshot[] = [];
}

class ProjectFile {
  version: number = PROJECT_VERSION;
  background: BackgroundSnapshot = new BackgroundSnapshot();
  layers: LayerSnapshot[] = [];
  lastLayers: LayerSnapshot[] = [];
  undoneLayers: LayerSnapshot[] = [];
  history: EditorSnapshot[] = [];
  redoHistory: EditorSnapshot[] = [];
}

// ------------------------------------------------------------------ domain-side project

export class ProjectHistoryEntry {
  background: BackgroundBehavior = new BackgroundBehavior();
  backgroundUri: string = '';
  layers: MarkupLayer[] = [];
}

export class MarkupProjectData {
  background: BackgroundBehavior = new BackgroundBehavior();
  backgroundUri: string = '';
  layers: MarkupLayer[] = [];
  lastLayers: MarkupLayer[] = [];
  undoneLayers: MarkupLayer[] = [];
  history: ProjectHistoryEntry[] = [];
  redoHistory: ProjectHistoryEntry[] = [];
}

export class ProjectLoadResult {
  project?: MarkupProjectData;
  error: string = '';
}

class AssetEntry {
  entryName: string;
  source: string;

  constructor(entryName: string, source: string) {
    this.entryName = entryName;
    this.source = source;
  }
}

class AssetRegistry {
  entries: AssetEntry[] = [];

  register(source: string, proposed: string): string {
    const found = this.entries.find((e: AssetEntry) => e.source === source);
    if (found !== undefined) {
      return found.entryName;
    }
    this.entries.push(new AssetEntry(proposed, source));
    return proposed;
  }
}

function signed(v: number): number {
  return v | 0;
}

function argb(v: number | null | undefined): number {
  return ((v ?? 0) >>> 0);
}

function extOfSource(src: string): string {
  const name = decodeURIComponent(src.split('?')[0]).split('/').pop() ?? '';
  const i = name.lastIndexOf('.');
  const e = i >= 0 ? name.substring(i + 1) : '';
  return e.length > 0 ? e : 'png';
}

function shadowSnap(s: DropShadow | null): DropShadowSnapshot | null {
  if (s === null) {
    return null;
  }
  const d = new DropShadowSnapshot();
  d.color = signed(s.color);
  d.offsetX = s.offsetX;
  d.offsetY = s.offsetY;
  d.blurRadius = s.blurRadius;
  return d;
}

function shadowFrom(s: DropShadowSnapshot | null | undefined): DropShadow | null {
  if (s === null || s === undefined) {
    return null;
  }
  const d = new DropShadow();
  d.color = argb(s.color);
  d.offsetX = s.offsetX ?? 0;
  d.offsetY = s.offsetY ?? 0;
  d.blurRadius = s.blurRadius ?? 0;
  return d;
}

function bgSnap(b: BackgroundBehavior, uri: string, reg: AssetRegistry): BackgroundSnapshot {
  const s = new BackgroundSnapshot();
  if (b.kind === BG_COLOR) {
    s.type = 'Color';
    s.width = b.width;
    s.height = b.height;
    s.color = signed(b.color);
  } else if (b.kind === BG_IMAGE) {
    s.type = 'Image';
    s.assetPath = reg.register(uri, `assets/background.${extOfSource(uri)}`);
  } else {
    s.type = 'None';
  }
  return s;
}

function layerSnap(l: MarkupLayer, index: number, reg: AssetRegistry, prefix: string): LayerSnapshot {
  const t = l.isGroup() ? groupPlaceholder() : l.type;
  const s = new LayerSnapshot();
  s.type = t.kind === LT_TEXT ? 'Text' : (t.kind === LT_IMAGE ? 'Image' : (t.kind === LT_STICKER ? 'Sticker' :
    'Shape'));
  const p = new PositionSnapshot();
  p.scale = l.state.scale;
  p.rotation = l.state.rotation;
  p.isFlippedHorizontally = l.state.flipH;
  p.isFlippedVertically = l.state.flipV;
  p.offsetX = l.state.offsetX;
  p.offsetY = l.state.offsetY;
  p.alpha = l.state.alpha;
  p.canvasWidth = l.state.canvasW;
  p.canvasHeight = l.state.canvasH;
  p.coerceToBounds = l.state.coerceToBounds;
  p.isVisible = l.state.isVisible;
  s.position = p;
  s.contentWidth = l.state.contentW;
  s.contentHeight = l.state.contentH;
  s.visibleLineCount = l.visibleLineCount;
  s.cornerRadiusPercent = layerCornerRadiusPercent(t, l.cornerRadiusPercent);
  s.isLocked = l.isLocked;
  s.blendingMode = l.blendingMode;
  if (t.kind === LT_TEXT) {
    const ts = new TextSnapshot();
    ts.color = signed(t.color);
    ts.size = t.size;
    if (t.font.length > 0) {
      const f = new FontSnapshot();
      const at = t.font.indexOf(':');
      if (at > 0) {
        // DomainFontFamily.Custom: "name:path" -> FontType.File
        const path = t.font.substring(at + 1);
        const fileName = path.split('/').pop() ?? `${prefix}-${index}-font.ttf`;
        f.type = 'File';
        f.path = path;
        f.assetPath = reg.register(path, `assets/fonts/${prefix}-${index}-font/${fileName}`);
        f.filename = fileName;
      } else {
        f.type = 'Resource';
        f.familyKey = t.font;
      }
      ts.font = f;
    }
    ts.backgroundColor = signed(t.backgroundColor);
    ts.text = t.text;
    ts.decorations = t.decorations.map((d: number) => DECORATION_NAMES[d]);
    if (t.outline !== null) {
      const o = new OutlineSnapshot();
      o.color = signed(t.outline.color);
      o.width = t.outline.width;
      ts.outline = o;
    }
    ts.alignment = ALIGNMENT_NAMES[t.alignment] ?? 'Start';
    if (t.geometry !== null) {
      const g = new GeometrySnapshot();
      g.scaleX = t.geometry.scaleX;
      g.skewX = t.geometry.skewX;
      ts.geometricTransform = g;
    }
    ts.shadow = shadowSnap(t.shadow);
    s.text = ts;
  } else if (t.kind === LT_IMAGE) {
    const ps = new PictureSnapshot();
    ps.assetPath = reg.register(t.imageData, `assets/${prefix}-${index}.${extOfSource(t.imageData)}`);
    ps.shadow = shadowSnap(t.shadow);
    s.picture = ps;
  } else if (t.kind === LT_STICKER) {
    const ps = new PictureSnapshot();
    ps.value = stickerAndroidUri(t.imageData);
    ps.shadow = shadowSnap(t.shadow);
    s.picture = ps;
  } else {
    const m = t.shapeMode;
    const sh = new ShapeSnapshot();
    sh.modeName = SHAPE_KIND_NAMES[m.kind];
    sh.modeOrdinal = m.kind;
    sh.color = signed(t.color);
    sh.strokeWidth = t.strokeWidth;
    sh.widthRatio = t.widthRatio;
    sh.heightRatio = t.heightRatio;
    const fill = m.fillColorValue();
    sh.fillColor = fill !== null ? signed(fill) : null;
    sh.rotationDegrees = m.rotationValue();
    sh.cornerRadius = m.cornerRadiusValue();
    sh.vertices = m.verticesValue();
    sh.isRegular = m.isRegularValue();
    sh.innerRadiusRatio = m.innerRadiusValue();
    sh.sizeScale = m.arrowSizeScale();
    sh.angle = m.arrowAngle();
    sh.shadow = shadowSnap(t.shadow);
    s.shape = sh;
  }
  s.groupedLayers = l.groupedLayers.map((c: MarkupLayer, i: number) => layerSnap(c, i, reg, `${prefix}-${index}-group`));
  return s;
}

// defaultGroupPlaceholderType: Shape.Default with transparent colour
function groupPlaceholder(): LayerType {
  const t = new LayerType(LT_SHAPE);
  t.shapeMode = new ShapeMode(13);
  t.color = 0;
  return t;
}

function fileUriOf(dir: string, rel: string): string {
  return fileUri.getUriFromPath(`${dir}/${rel}`);
}

function layerFrom(s: LayerSnapshot, dir: string): MarkupLayer {
  let t: LayerType;
  if (s.type === 'Text') {
    const v = s.text ?? new TextSnapshot();
    t = new LayerType(LT_TEXT);
    t.color = argb(v.color);
    t.size = v.size ?? 0.5;
    t.font = '';
    if (v.font) {
      if (v.font.type === 'File') {
        const p = v.font.path ?? '';
        if (p.length > 0 && fs.accessSync(p)) {
          t.font = `${(v.font.filename ?? p.split('/').pop() ?? '').replace(/\.[^.]*$/, '')}:${p}`;
        } else if (v.font.assetPath) {
          const ap = `${dir}/${v.font.assetPath}`;
          t.font = `${(v.font.filename ?? 'font').replace(/\.[^.]*$/, '')}:${ap}`;
        }
      } else if (v.font.familyKey) {
        t.font = v.font.familyKey;
      }
    }
    t.backgroundColor = argb(v.backgroundColor);
    t.text = v.text ?? '';
    t.decorations = (v.decorations ?? []).map((n: string) => DECORATION_NAMES.indexOf(n)).filter((i: number) => i >= 0);
    t.outline = v.outline ? new Outline(argb(v.outline.color), v.outline.width) : null;
    t.alignment = Math.max(0, ALIGNMENT_NAMES.indexOf(v.alignment ?? 'Start'));
    if (v.geometricTransform) {
      const g = new TextGeometry();
      g.scaleX = v.geometricTransform.scaleX ?? 1;
      g.skewX = v.geometricTransform.skewX ?? 0;
      t.geometry = g;
    }
    t.shadow = shadowFrom(v.shadow);
  } else if (s.type === 'Image') {
    t = new LayerType(LT_IMAGE);
    t.imageData = fileUriOf(dir, s.picture?.assetPath ?? '');
    t.shadow = shadowFrom(s.picture?.shadow);
  } else if (s.type === 'Sticker') {
    t = new LayerType(LT_STICKER);
    t.imageData = stickerRawPath(s.picture?.value ?? '');
    t.shadow = shadowFrom(s.picture?.shadow);
  } else {
    const v = s.shape ?? new ShapeSnapshot();
    t = new LayerType(LT_SHAPE);
    const m = new ShapeMode(shapeKindFrom(v.modeName, v.modeOrdinal));
    if (m.isArrow()) {
      m.sizeScale = v.sizeScale ?? m.sizeScale;
      m.angle = v.angle ?? m.angle;
    }
    if (m.isRect()) {
      m.rotationDegrees = v.rotationDegrees ?? 0;
      m.cornerRadius = v.cornerRadius ?? 0;
    }
    if (m.isPolygon() || m.isStar()) {
      m.vertices = v.vertices ?? m.vertices;
      m.rotationDegrees = v.rotationDegrees ?? 0;
      m.isRegular = v.isRegular ?? false;
    }
    if (m.isStar()) {
      m.innerRadiusRatio = v.innerRadiusRatio ?? m.innerRadiusRatio;
    }
    if (m.isOutlined()) {
      m.fillColor = v.fillColor !== null && v.fillColor !== undefined ? argb(v.fillColor) : null;
    }
    t.shapeMode = m;
    t.color = argb(v.color);
    t.strokeWidth = v.strokeWidth ?? 16;
    t.widthRatio = v.widthRatio ?? 0.35;
    t.heightRatio = v.heightRatio ?? 0.35;
    t.shadow = shadowFrom(v.shadow);
  }
  const p = s.position ?? new PositionSnapshot();
  const st = new EditBoxState();
  st.scale = p.scale ?? 1;
  st.rotation = p.rotation ?? 0;
  st.flipH = p.isFlippedHorizontally ?? false;
  st.flipV = p.isFlippedVertically ?? false;
  st.offsetX = p.offsetX ?? 0;
  st.offsetY = p.offsetY ?? 0;
  st.alpha = p.alpha ?? 1;
  st.isActive = false;
  st.canvasW = p.canvasWidth ?? 0;
  st.canvasH = p.canvasHeight ?? 0;
  st.contentW = Math.max(0, s.contentWidth ?? 0);
  st.contentH = Math.max(0, s.contentHeight ?? 0);
  st.isVisible = p.isVisible ?? true;
  st.coerceToBounds = p.coerceToBounds ?? true;
  const l = new MarkupLayer(t, st);
  l.visibleLineCount = s.visibleLineCount ?? null;
  l.cornerRadiusPercent = layerCornerRadiusPercent(t, s.cornerRadiusPercent ?? 0);
  l.isLocked = s.isLocked ?? false;
  l.blendingMode = s.blendingMode ?? BLEND_SRC_OVER;
  l.groupedLayers = (s.groupedLayers ?? []).map((c: LayerSnapshot) => layerFrom(c, dir));
  return l;
}

function bgFrom(s: BackgroundSnapshot | undefined, dir: string): ProjectHistoryEntry {
  const e = new ProjectHistoryEntry();
  const b = new BackgroundBehavior();
  if (s !== undefined && s.type === 'Image') {
    b.kind = BG_IMAGE;
    e.backgroundUri = fileUriOf(dir, s.assetPath ?? '');
  } else if (s !== undefined && s.type === 'Color') {
    b.kind = BG_COLOR;
    b.width = s.width ?? 1;
    b.height = s.height ?? 1;
    b.color = argb(s.color ?? 0);
  } else {
    b.kind = BG_NONE;
  }
  e.background = b;
  return e;
}

function readSource(src: string): Uint8Array | undefined {
  try {
    const path = src.startsWith('/') ? src : '';
    const f = path.length > 0 ? fs.openSync(path, fs.OpenMode.READ_ONLY) : fs.openSync(src, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(f.fd).size;
      const buf = new ArrayBuffer(size);
      fs.readSync(f.fd, buf);
      return new Uint8Array(buf);
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
    return undefined;
  }
}

// saveProject: the archive bytes
export async function buildProjectArchive(p: MarkupProjectData): Promise<Uint8Array> {
  const reg = new AssetRegistry();
  const file = new ProjectFile();
  file.background = bgSnap(p.background, p.backgroundUri, reg);
  file.layers = p.layers.map((l: MarkupLayer, i: number) => layerSnap(l, i, reg, 'layer'));
  file.lastLayers = p.lastLayers.map((l: MarkupLayer, i: number) => layerSnap(l, i, reg, 'last'));
  file.undoneLayers = p.undoneLayers.map((l: MarkupLayer, i: number) => layerSnap(l, i, reg, 'undone'));
  file.history = p.history.map((h: ProjectHistoryEntry, hi: number) => {
    const e = new EditorSnapshot();
    e.background = bgSnap(h.background, h.backgroundUri, reg);
    e.layers = h.layers.map((l: MarkupLayer, i: number) => layerSnap(l, i, reg, `history-${hi}`));
    return e;
  });
  file.redoHistory = p.redoHistory.map((h: ProjectHistoryEntry, hi: number) => {
    const e = new EditorSnapshot();
    e.background = bgSnap(h.background, h.backgroundUri, reg);
    e.layers = h.layers.map((l: MarkupLayer, i: number) => layerSnap(l, i, reg, `redo-${hi}`));
    return e;
  });
  const json = JSON.stringify(file);
  const sources: ArchiveSource[] = [new ArchiveSource(PROJECT_JSON,
    new util.TextEncoder().encodeInto(json))];
  reg.entries.forEach((a: AssetEntry) => {
    const data = readSource(a.source);
    sources.push(new ArchiveSource(a.entryName, data ?? new Uint8Array(0)));
  });
  return await zipEntries(sources);
}

function projectCacheRoot(ctx: common.Context): string {
  const dir = `${ctx.filesDir}/markup-projects`;
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir, true);
  }
  return dir;
}

export function clearProjectCache(ctx: common.Context): void {
  try {
    const root = projectCacheRoot(ctx);
    fs.listFileSync(root).forEach((n: string) => {
      try {
        fs.rmdirSync(`${root}/${n}`);
      } catch (e) {
        try {
          fs.unlinkSync(`${root}/${n}`);
        } catch (e2) {
        }
      }
    });
  } catch (e) {
  }
}

// openProject
export async function openProjectArchive(ctx: common.Context, uri: string): Promise<ProjectLoadResult> {
  const res = new ProjectLoadResult();
  clearProjectCache(ctx);
  let entries: ArchiveSource[] = [];
  try {
    const bytes = readSource(uri);
    if (bytes === undefined) {
      res.error = tr('markup_project_open_failed');
      return res;
    }
    entries = await readZip(bytes);
  } catch (e) {
    res.error = tr('markup_project_open_failed');
    return res;
  }
  if (entries.length === 0) {
    res.error = tr('markup_project_open_failed');
    return res;
  }
  const dir = `${projectCacheRoot(ctx)}/${util.generateRandomUUID(false)}`;
  fs.mkdirSync(dir, true);
  let json = '';
  for (const e of entries) {
    if (e.name === PROJECT_JSON) {
      json = new util.TextDecoder('utf-8').decodeToString(e.data);
      continue;
    }
    const parts = e.name.split('/').filter((s: string) => s.length > 0);
    if (parts.some((s: string) => s === '..')) {
      res.error = tr('markup_project_open_failed');
      return res;
    }
    let cur = dir;
    for (let i = 0; i < parts.length - 1; i++) {
      cur = `${cur}/${parts[i]}`;
      if (!fs.accessSync(cur)) {
        fs.mkdirSync(cur);
      }
    }
    const f = fs.openSync(`${dir}/${parts.join('/')}`, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, e.data.buffer.slice(e.data.byteOffset, e.data.byteOffset + e.data.byteLength) as ArrayBuffer);
    fs.closeSync(f);
  }
  if (json.trim().length === 0) {
    res.error = tr('markup_project_missing_data');
    return res;
  }
  let file: ProjectFile;
  try {
    file = JSON.parse(json) as ProjectFile;
  } catch (e) {
    res.error = tr('markup_project_corrupted');
    return res;
  }
  if (file === null || file === undefined) {
    res.error = tr('markup_project_corrupted');
    return res;
  }
  if (file.version !== PROJECT_VERSION) {
    res.error = tr('unsupported_markup_project_version', `${file.version}`);
    return res;
  }
  try {
    const p = new MarkupProjectData();
    const bg = bgFrom(file.background, dir);
    p.background = bg.background;
    p.backgroundUri = bg.backgroundUri;
    p.layers = (file.layers ?? []).map((s: LayerSnapshot) => layerFrom(s, dir));
    p.lastLayers = (file.lastLayers ?? []).map((s: LayerSnapshot) => layerFrom(s, dir));
    p.undoneLayers = (file.undoneLayers ?? []).map((s: LayerSnapshot) => layerFrom(s, dir));
    p.history = (file.history ?? []).map((h: EditorSnapshot) => {
      const e = bgFrom(h.background, dir);
      e.layers = (h.layers ?? []).map((s: LayerSnapshot) => layerFrom(s, dir));
      return e;
    });
    p.redoHistory = (file.redoHistory ?? []).map((h: EditorSnapshot) => {
      const e = bgFrom(h.background, dir);
      e.layers = (h.layers ?? []).map((s: LayerSnapshot) => layerFrom(s, dir));
      return e;
    });
    res.project = p;
  } catch (e) {
    res.error = (e as Error).message ?? tr('smth_went_wrong', '');
  }
  return res;
}

export function isMarkupProjectName(name: string): boolean {
  const v = name.toLowerCase();
  return v.endsWith(`.${MARKUP_PROJECT_EXT}`) || v.endsWith(`.${MARKUP_PROJECT_EXT}.zip`);
}
