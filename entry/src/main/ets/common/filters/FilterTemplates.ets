// Filter templates: core/filters domain TemplateFilter + AndroidFilterParamsInteractor template part +
// feature/filters data/utils/serialization (FilterSerializationUtils, Mappings). The datastore string and the
// .imtbx_template / QR content are byte-compatible with Android:
//   LINK_HEADER + name + "+" + filters joined by ","   each filter = "^^.core.filters.presentation.model.Ui<Id>Filter"
//   + ":" + valueType + ":" + value   (Float -> Float:0.5, Unit -> Unit:Unit, colour -> FilterValueWrapper{ColorModel}
//   :<signed int>, Pair{Float$Boolean}:2.0$true, Triple{..}, Quad{..}; Kotlin Float.toString numbers).
// Several templates in the datastore are joined with "\".
import { util } from '@kit.ArkTS';
import { appSettings } from '../Settings';
import { tr } from '../Strings';
import {
  findSpec, FilterSpec, P_ARRAY, P_BOOL, P_COLOR, P_ENUM, P_FLOAT, P_PALETTE, P_POINT, P_SECTION, P_SKIP, ParamSpec,
  TRANSFER_FUNC_NAMES, MIRROR_SIDE_NAMES, POP_ART_MODE_NAMES, PALETTE_SPACE_NAMES, FADE_SIDE_NAMES, parseToneCurves,
  toneCurvesText
} from './FilterSpecs';
import { FilterInstance } from './FilterModel';
import { GRADIENT_PALETTES, GradientPalette } from '../Gradients';
import { ArchiveSource, readZip, zipEntries } from '../ArchiveEngine';

export const TEMPLATE_EXT = 'imtbx_template';
export const LINK_HEADER = 'https://github.com/T8RIN/ImageToolbox?';
const KEY = 'TEMPLATE_FILTERS';
const REAL_PACKAGE = 'com.t8rin.imagetoolbox';
const PACKAGE_ALIAS = '^^';
const CLASS_PREFIX = '^^.core.filters.presentation.model.Ui';
const FILTERS_SEPARATOR = ',';
const TEMPLATES_SEPARATOR = '\\';
const TEMPLATE_CONTENT_SEPARATOR = '+';
const VALUE_SEPARATOR = ':';
const PROPERTIES_SEPARATOR = '$';
// BlurEdgeMode entries (the only enum of the catalogue so far: Gaussian blur edge mode)
const BLUR_EDGE_MODES: string[] = ['Clamp', 'Wrap', 'Reflect', 'Reflect101'];

export class TemplateFilter {
  name: string;
  filters: FilterInstance[];

  constructor(name: string, filters: FilterInstance[]) {
    this.name = name;
    this.filters = filters;
  }

  // a stable identity for lists / selection (the encoded content, as the source compares templates)
  key(): string {
    return encodeTemplateFilter(this);
  }
}

// Kotlin Float.toString: the shortest decimal that reads back to the same float, "x.0" for whole numbers and
// scientific notation ("1.0E-4") below 1e-3 or from 1e7
export function ktFloat(v: number): string {
  const f = Math.fround(v);
  if (!isFinite(f)) {
    return isNaN(f) ? 'NaN' : (f > 0 ? 'Infinity' : '-Infinity');
  }
  if (f === 0) {
    return 1 / f < 0 ? '-0.0' : '0.0';
  }
  let s = '';
  for (let p = 1; p <= 9; p++) {
    s = f.toPrecision(p);
    if (Math.fround(Number(s)) === f) {
      break;
    }
  }
  const n = Number(s);
  const a = Math.abs(n);
  if (a >= 1e-3 && a < 1e7) {
    let plain = `${n}`;
    if (plain.indexOf('e') >= 0) {
      plain = n.toFixed(10).replace(/0+$/, '');
    }
    return plain.indexOf('.') >= 0 ? plain : plain + '.0';
  }
  const exp = n.toExponential();
  const parts = exp.split('e');
  let mant = parts[0];
  if (mant.indexOf('.') < 0) {
    mant += '.0';
  }
  return mant + 'E' + Number(parts[1]);
}

function signedColor(c: number): string {
  return `${c | 0}`;
}

function partType(p: ParamSpec): string {
  if (p.isInt && p.kind === P_ENUM) {
    return 'Int';
  }
  switch (p.kind) {
    case P_BOOL:
      return 'Boolean';
    case P_COLOR:
      return 'ColorModel';
    case P_ENUM:
      return p.enumType;
    case P_PALETTE:
      return 'GradientPalette';
    default:
      return 'Float';
  }
}

// an enum class's entry names (Mappings fromPart): BlurEdgeMode, TransferFunc
function enumNamesOf(type: string): string[] | undefined {
  if (type === 'BlurEdgeMode') {
    return BLUR_EDGE_MODES;
  }
  if (type === 'TransferFunc') {
    return TRANSFER_FUNC_NAMES;
  }
  if (type === 'MirrorSide') {
    return MIRROR_SIDE_NAMES;
  }
  if (type === 'PopArtBlendingMode') {
    return POP_ART_MODE_NAMES;
  }
  if (type === 'PaletteTransferSpace') {
    return PALETTE_SPACE_NAMES;
  }
  if (type === 'FadeSide') {
    return FADE_SIDE_NAMES;
  }
  if (type === 'PolarCoordinatesType') {
    return ['RECT_TO_POLAR', 'POLAR_TO_RECT', 'INVERT_IN_CIRCLE'];
  }
  if (type === 'GradientPalette') {
    return GRADIENT_PALETTES.map((p: GradientPalette) => p.name);
  }
  return undefined;
}

function partValue(p: ParamSpec, v: number): string {
  if (p.isInt && p.kind === P_ENUM) {
    // an enum kept as its Int index (NtscParams)
    return `${Math.round(v)}`;
  }
  switch (p.kind) {
    case P_BOOL:
      return v !== 0 ? 'true' : 'false';
    case P_COLOR:
      return signedColor(v);
    case P_ENUM: {
      const names = p.enumNames.length > 0 ? p.enumNames : BLUR_EDGE_MODES;
      return names[Math.max(0, Math.min(names.length - 1, Math.round(v)))];
    }
    case P_PALETTE:
      return GRADIENT_PALETTES[Math.max(0, Math.min(GRADIENT_PALETTES.length - 1, Math.round(v)))].name;
    default:
      return p.isInt ? `${Math.round(v)}` : ktFloat(v);
  }
}

function tupleName(n: number): string {
  return n === 2 ? 'Pair' : (n === 3 ? 'Triple' : 'Quad');
}

function b64(s: string): string {
  return new util.Base64Helper().encodeToStringSync(new util.TextEncoder().encodeInto(s));
}

function unb64(s: string): string {
  try {
    return util.TextDecoder.create('utf-8').decodeToString(new util.Base64Helper().decodeSync(s.trim()));
  } catch (e) {
    return '';
  }
}

// a params data class (ArcParams ...): `<Class>` + the properties in declaration order
function classPair(f: FilterInstance): string[] {
  const spec = f.spec;
  if (spec.id === 'Ascii') {
    // AsciiParams: Base64(gradient), fontSize, backgroundColor, isGrayscale, font (System unless chosen)
    return [spec.paramsClass, [b64(f.strs[0] ?? ''), ktFloat(f.values[1] ?? 10), signedColor(f.values[3] ?? 0),
      (f.values[4] ?? 0) > 0.5 ? 'true' : 'false', (f.strs[1] ?? '').length > 0 ? f.strs[1] : 'System']
      .join(PROPERTIES_SEPARATOR)];
  }
  if (spec.id === 'ToneCurves') {
    // ToneCurvesParams: controlPoints.joinToString("$") { it.joinToString("*") }
    const cp = parseToneCurves(f.strs[0] ?? '') ?? parseToneCurves(spec.defaultStrs[0] ?? '') ?? [];
    return [spec.paramsClass, cp.map((l: number[]) => l.map((v: number) => ktFloat(v)).join('*'))
      .join(PROPERTIES_SEPARATOR)];
  }
  const parts: string[] = [];
  spec.params.forEach((p: ParamSpec, i: number) => {
    const v = f.values[i] ?? spec.defaults[i];
    if (p.kind === P_POINT) {
      // FloatPair.join(): "x*y"
      parts.push(`${ktFloat(v)}*${ktFloat(f.values[i + 1] ?? spec.defaults[i + 1])}`);
    } else if (p.kind === P_ARRAY) {
      // FloatArray: every number
      for (let k = 0; k < p.min * p.min; k++) {
        parts.push(ktFloat(f.values[i + k] ?? spec.defaults[i + k]));
      }
    } else if (p.kind !== P_SKIP && p.kind !== P_SECTION) {
      parts.push(partValue(p, v));
    }
  });
  return [spec.paramsClass, parts.join(PROPERTIES_SEPARATOR)];
}

function parseClass(spec: FilterSpec, text: string): FilterInstance | undefined {
  const parts = text.split(PROPERTIES_SEPARATOR);
  if (spec.id === 'Ascii') {
    const fs = Number(parts[1]);
    const bg = parseInt(parts[2] ?? '', 10);
    const font = (parts[4] ?? '').trim();
    return new FilterInstance(spec, [0, isNaN(fs) ? 10 : fs, 0, isNaN(bg) ? 0xFF000000 : bg >>> 0,
      (parts[3] ?? '').trim() === 'true' ? 1 : 0], [unb64(parts[0] ?? '') || spec.defaultStrs[0],
      font === 'System' ? '' : font]);
  }
  if (spec.id === 'ToneCurves') {
    const cp = parseToneCurves(text);
    return cp === undefined ? undefined : new FilterInstance(spec, [0], [toneCurvesText(cp)]);
  }
  const vs: number[] = [];
  let k = 0;
  spec.params.forEach((p: ParamSpec) => {
    if (p.kind === P_SKIP) {
      return;
    }
    if (p.kind === P_SECTION) {
      vs.push(0);
      return;
    }
    if (p.kind === P_ARRAY) {
      for (let j = 0; j < p.min * p.min; j++) {
        vs.push(Number(parts[k++] ?? 'x'));
      }
      return;
    }
    const text = parts[k++] ?? '';
    if (p.kind === P_POINT) {
      const xy = text.split('*');
      vs.push(Number(xy[0]), Number(xy[1]));
    } else {
      vs.push(parsePart(partType(p), text) ?? Number.NaN);
    }
  });
  return vs.some((n: number) => isNaN(n)) || vs.length !== spec.defaults.length ? undefined :
    new FilterInstance(spec, vs);
}

// Filter.value.toPair(): (value type, value text)
function valuePair(spec: FilterSpec, values: number[], f?: FilterInstance): string[] {
  if (spec.paramsClass.length > 0 && f !== undefined) {
    return classPair(f);
  }
  const ps = spec.params;
  if (ps.length === 0) {
    return ['Unit', 'Unit'];
  }
  if (ps.length === 1) {
    if (ps[0].kind === P_COLOR) {
      return ['FilterValueWrapper{ColorModel}', signedColor(values[0])];
    }
    return ['Float', ktFloat(values[0])];
  }
  const types = ps.map((p: ParamSpec) => partType(p)).join(PROPERTIES_SEPARATOR);
  const vals = ps.map((p: ParamSpec, i: number) => partValue(p, values[i] ?? spec.defaults[i])).join(PROPERTIES_SEPARATOR);
  return [`${tupleName(ps.length)}{${types}}`, vals];
}

function filterClassName(spec: FilterSpec): string {
  return `${CLASS_PREFIX}${spec.id}Filter`;
}

// List<Filter>.toDatastoreString(includeValue = true)
function filtersToString(filters: FilterInstance[]): string {
  return filters.map((f: FilterInstance) => {
    const p = valuePair(f.spec, f.values, f);
    return filterClassName(f.spec) + VALUE_SEPARATOR + p[0] + VALUE_SEPARATOR + p[1];
  }).join(FILTERS_SEPARATOR).trim();
}

function parsePart(type: string, text: string): number | undefined {
  switch (type) {
    case 'Boolean':
      return text.trim() === 'true' ? 1 : 0;
    case 'ColorModel':
    case 'Int': {
      const n = parseInt(text.trim(), 10);
      return isNaN(n) ? undefined : (type === 'ColorModel' ? n >>> 0 : n);
    }
    default: {
      const names = enumNamesOf(type);
      if (names !== undefined) {
        const i = names.indexOf(text.trim());
        return i >= 0 ? i : undefined;
      }
      const n = Number(text.trim());
      return isNaN(n) ? undefined : n;
    }
  }
}

function typeFromBraces(s: string): string {
  const i = s.indexOf('{');
  return i >= 0 ? s.substring(i + 1).replace(/}$/, '') : '';
}

// String.toFiltersList(includeValue = true): unknown filters are dropped; a value that doesn't fit falls back to
// the filter's defaults (the source's callBy(emptyMap()))
function stringToFilters(s: string): FilterInstance[] {
  const out: FilterInstance[] = [];
  for (const raw of s.split(FILTERS_SEPARATOR)) {
    const line = raw.trim();
    if (line.length === 0) {
      continue;
    }
    const parts = line.split(VALUE_SEPARATOR);
    let cls = parts[0].trim().replace(REAL_PACKAGE, PACKAGE_ALIAS);
    const m = /\.Ui(\w+)Filter$/.exec(cls);
    if (m === null) {
      continue;
    }
    const spec = findSpec(m[1]);
    if (spec === undefined) {
      continue;
    }
    let values: number[] | undefined = undefined;
    if (parts.length >= 3 && spec.paramsClass.length > 0 && parts[1].trim() === spec.paramsClass) {
      const inst = parseClass(spec, parts.slice(2).join(VALUE_SEPARATOR));
      out.push(inst ?? new FilterInstance(spec, spec.defaults.slice()));
      continue;
    }
    if (parts.length >= 3) {
      const type = parts[1].trim();
      const text = parts.slice(2).join(VALUE_SEPARATOR).trim();
      try {
        if (type === 'Unit') {
          values = [];
        } else if (type === 'Float' || type === 'Int') {
          const n = parsePart(type, text);
          values = n !== undefined ? [n] : undefined;
        } else if (type.startsWith('FilterValueWrapper{')) {
          const n = parsePart('ColorModel', text);
          values = n !== undefined ? [n] : undefined;
        } else if (type.startsWith('Pair{') || type.startsWith('Triple{') || type.startsWith('Quad{')) {
          const types = typeFromBraces(type).split(PROPERTIES_SEPARATOR);
          const texts = text.split(PROPERTIES_SEPARATOR);
          const vs: number[] = [];
          types.forEach((t: string, i: number) => {
            const n = parsePart(t, texts[i] ?? '');
            vs.push(n ?? Number.NaN);
          });
          values = vs.some((n: number) => isNaN(n)) ? undefined : vs;
        }
      } catch (e) {
        values = undefined;
      }
    }
    if (values === undefined || values.length !== spec.defaults.length) {
      values = spec.defaults.slice();
    }
    out.push(new FilterInstance(spec, values));
  }
  return out;
}

function templatesToString(list: TemplateFilter[]): string {
  return list.map((t: TemplateFilter) => t.name + TEMPLATE_CONTENT_SEPARATOR + filtersToString(t.filters))
    .join(TEMPLATES_SEPARATOR);
}

function stringToTemplates(s: string): TemplateFilter[] {
  return s.split(TEMPLATES_SEPARATOR).map((part: string) => {
    const i = part.indexOf(TEMPLATE_CONTENT_SEPARATOR);
    const name = i >= 0 ? part.substring(0, i) : part;
    const filters = i >= 0 ? stringToFilters(part.substring(i + 1)) : [];
    return new TemplateFilter(name, filters);
  });
}

export function encodeTemplateFilter(t: TemplateFilter): string {
  return LINK_HEADER + templatesToString([t]);
}

// isValidTemplateFilter
export function isValidTemplateFilter(s: string): boolean {
  return (s.indexOf(REAL_PACKAGE) >= 0 || s.indexOf(PACKAGE_ALIAS) >= 0) && s.indexOf('Filter') >= 0 &&
    s.indexOf(LINK_HEADER) >= 0;
}

export function decodeTemplateFilter(content: string): TemplateFilter | undefined {
  if (!isValidTemplateFilter(content)) {
    return undefined;
  }
  const body = content.startsWith(LINK_HEADER) ? content.substring(LINK_HEADER.length) : content;
  const list = stringToTemplates(body);
  return list.length > 0 ? list[0] : undefined;
}

// getTemplateFilters (the manager / templates tab list them sorted by name)
export function templateFilters(): TemplateFilter[] {
  const s = appSettings.str(KEY, '');
  if (s.length === 0) {
    return [];
  }
  try {
    return stringToTemplates(s);
  } catch (e) {
    return [];
  }
}

export function sortedTemplates(): TemplateFilter[] {
  return templateFilters().sort((a: TemplateFilter, b: TemplateFilter) => a.name < b.name ? -1 :
    (a.name > b.name ? 1 : 0));
}

function writeTemplates(list: TemplateFilter[]): void {
  appSettings.put(KEY, templatesToString(list));
}

// addTemplateFilter(templateFilter, replacing)
export function addTemplateFilter(t: TemplateFilter, replacing?: TemplateFilter): void {
  const current = templateFilters();
  const replacingContent = replacing !== undefined ? encodeTemplateFilter(replacing) : undefined;
  const newContent = encodeTemplateFilter(t);
  if (replacing === undefined && current.some((it: TemplateFilter) => encodeTemplateFilter(it) === newContent)) {
    return;
  }
  const next = current.filter((it: TemplateFilter) => {
    const c = encodeTemplateFilter(it);
    return c !== replacingContent && c !== newContent;
  });
  next.push(t);
  writeTemplates(next);
}

export function removeTemplateFilter(t: TemplateFilter): void {
  const content = encodeTemplateFilter(t);
  writeTemplates(templateFilters().filter((it: TemplateFilter) => encodeTemplateFilter(it) !== content));
}

// duplicateTemplateFilter: "<name> (copy)" until the name is free
export function duplicateTemplateFilter(t: TemplateFilter): void {
  const names = templateFilters().map((it: TemplateFilter) => it.name);
  let name = tr('template_copy_name', t.name);
  while (names.indexOf(name) >= 0) {
    name = tr('template_copy_name', name);
  }
  addTemplateFilter(new TemplateFilter(name, t.filters.map((f: FilterInstance) => f.copy())));
}

// addTemplateFilterFromString: the added template or undefined
export function addTemplateFilterFromString(s: string): TemplateFilter | undefined {
  try {
    const t = decodeTemplateFilter(s);
    if (t === undefined) {
      return undefined;
    }
    addTemplateFilter(t);
    return t;
  } catch (e) {
    return undefined;
  }
}

function isZipName(name: string): boolean {
  const n = name.toLowerCase();
  return n.endsWith('.zip') || n.endsWith('.zipx') || n.endsWith('.cbz');
}

const decoder = util.TextDecoder.create('utf-8');

// addTemplateFiltersFromUris: plain template files or ZIP archives of them (the zip bytes / file bytes given)
export async function addTemplateFiltersFromData(name: string, bytes: Uint8Array): Promise<TemplateFilter[]> {
  const texts: string[] = [];
  if (isZipName(name)) {
    try {
      const entries = await readZip(bytes);
      entries.forEach((e: ArchiveSource) => {
        if (!e.name.split('/').pop()!.startsWith('.')) {
          texts.push(decoder.decodeToString(e.data));
        }
      });
    } catch (e) {
    }
  } else {
    texts.push(decoder.decodeToString(bytes));
  }
  const added: TemplateFilter[] = [];
  texts.forEach((t: string) => {
    const tf = decodeTemplateFilter(t);
    if (tf !== undefined) {
      addTemplateFilter(tf);
      added.push(tf);
    }
  });
  return added;
}

function archiveEntryName(t: TemplateFilter, index: number): string {
  const safe = t.name.trim().replace(/[^\p{L}\p{N}._-]+/gu, '_');
  return `${index + 1}_${safe.length > 0 ? safe : 'template'}.${TEMPLATE_EXT}`;
}

// exportTemplateFilters: a deflated ZIP with one .imtbx_template per template
export async function exportTemplateFilters(list: TemplateFilter[]): Promise<Uint8Array> {
  const enc = new util.TextEncoder();
  return zipEntries(list.map((t: TemplateFilter, i: number) =>
  new ArchiveSource(archiveEntryName(t, i), enc.encodeInto(encodeTemplateFilter(t)))));
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// timestamp() = yyyy-MM-dd_HH-mm-ss
export function timestamp(): string {
  const d = new Date();
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}_${pad2(d.getHours())}-` +
    `${pad2(d.getMinutes())}-${pad2(d.getSeconds())}`;
}

// createTemplateFilename
export function createTemplateFilename(t: TemplateFilter | undefined): string {
  let name = t !== undefined ? t.name.trim().replace(/[\\/:*?"<>|]/g, '_') : 'filter';
  if (name.trim().length === 0) {
    name = 'filter';
  }
  return `template(${name})${timestamp()}.${TEMPLATE_EXT}`;
}
