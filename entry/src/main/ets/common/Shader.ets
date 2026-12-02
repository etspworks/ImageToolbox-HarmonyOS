// Port of core/filters/domain/model/shader (ShaderPreset, ShaderParser, ShaderPresetCodec, ShaderValidator,
// ShaderSourceSafety), presentation/utils/ShaderValidationErrorUtils (localized messages), the Shader Studio mapper
// (ShaderStudioMapper: draft <-> preset) and AndroidShaderPresetRepository (presets kept as a set of .itshader JSON
// strings in the settings, listed distinct by name and sorted by lower-cased name).
import { appSettings } from './Settings';
import { tr } from './Strings';

export const SHADER_EXT = 'itshader';
export const SUPPORTED_SHADER_VERSION = 1;

// ShaderParamType (serialName, uniformType)
export const P_FLOAT = 0;
export const P_INT = 1;
export const P_BOOL = 2;
export const P_COLOR = 3;
export const P_VEC2 = 4;
export const PARAM_SERIAL: string[] = ['float', 'int', 'bool', 'color', 'vec2'];
export const PARAM_UNIFORM: string[] = ['float', 'int', 'bool', 'vec4', 'vec2'];

// ShaderValue: float / int -> x, bool -> x (0 / 1), color -> r g b a (0..255), vec2 -> x y
export class ShaderValue {
  type: number = P_FLOAT;
  x: number = 0;
  y: number = 0;
  r: number = 255;
  g: number = 255;
  b: number = 255;
  a: number = 255;

  static float(v: number): ShaderValue {
    const s = new ShaderValue();
    s.type = P_FLOAT;
    s.x = v;
    return s;
  }

  static int(v: number): ShaderValue {
    const s = new ShaderValue();
    s.type = P_INT;
    s.x = v;
    return s;
  }

  static bool(v: boolean): ShaderValue {
    const s = new ShaderValue();
    s.type = P_BOOL;
    s.x = v ? 1 : 0;
    return s;
  }

  static color(r: number, g: number, b: number, a: number): ShaderValue {
    const s = new ShaderValue();
    s.type = P_COLOR;
    s.r = r;
    s.g = g;
    s.b = b;
    s.a = a;
    return s;
  }

  static vec2(x: number, y: number): ShaderValue {
    const s = new ShaderValue();
    s.type = P_VEC2;
    s.x = x;
    s.y = y;
    return s;
  }

  // the ARGB int of a colour value
  argb(): number {
    return ((this.a << 24) | (this.r << 16) | (this.g << 8) | this.b) >>> 0;
  }

  static fromArgb(c: number): ShaderValue {
    return ShaderValue.color((c >>> 16) & 255, (c >>> 8) & 255, c & 255, (c >>> 24) & 255);
  }
}

// ShaderParamType.defaultValue (studio)
export function defaultValueOf(type: number): ShaderValue {
  switch (type) {
    case P_INT:
      return ShaderValue.int(0);
    case P_BOOL:
      return ShaderValue.bool(false);
    case P_COLOR:
      return ShaderValue.color(255, 255, 255, 255);
    case P_VEC2:
      return ShaderValue.vec2(0, 0);
    default:
      return ShaderValue.float(0);
  }
}

let paramIds = 0;

// observed so the studio's param rows follow in-place edits (id = a stable list key)
@ObservedV2
export class ShaderParam {
  id: number = 0;
  @Trace name: string = '';
  @Trace type: number = P_FLOAT;
  @Trace defaultValue: ShaderValue = ShaderValue.float(0);
  @Trace minValue: ShaderValue | undefined = undefined;
  @Trace maxValue: ShaderValue | undefined = undefined;

  constructor(name: string, type: number, defaultValue: ShaderValue, minValue?: ShaderValue, maxValue?: ShaderValue) {
    this.id = ++paramIds;
    this.name = name;
    this.type = type;
    this.defaultValue = defaultValue;
    this.minValue = minValue;
    this.maxValue = maxValue;
  }

  copy(): ShaderParam {
    return new ShaderParam(this.name, this.type, this.defaultValue, this.minValue, this.maxValue);
  }
}

export class ShaderPreset {
  version: number = SUPPORTED_SHADER_VERSION;
  name: string = '';
  params: ShaderParam[] = [];
  shader: string = '';

  constructor(version: number, name: string, params: ShaderParam[], shader: string) {
    this.version = version;
    this.name = name;
    this.params = params;
    this.shader = shader;
  }
}

// Kotlin Float.toString: whole numbers keep ".0"
export function floatText(v: number): string {
  if (!isFinite(v)) {
    return `${v}`;
  }
  if (Number.isInteger(v) && Math.abs(v) < 1e7) {
    return v.toFixed(1);
  }
  return `${v}`.replace('e+', 'E').replace('e-', 'E-');
}

// ------------------------------------------------------------------------------------------- codec (toItShaderJson)

function escapeJson(s: string): string {
  let out = '';
  for (let i = 0; i < s.length; i++) {
    const ch = s.charAt(i);
    const code = s.charCodeAt(i);
    if (ch === '\\') {
      out += '\\\\';
    } else if (ch === '"') {
      out += '\\"';
    } else if (code === 8) {
      out += '\\b';
    } else if (code === 12) {
      out += '\\f';
    } else if (ch === '\n') {
      out += '\\n';
    } else if (ch === '\r') {
      out += '\\r';
    } else if (ch === '\t') {
      out += '\\t';
    } else if (code < 0x20) {
      out += '\\u' + code.toString(16).padStart(4, '0');
    } else {
      out += ch;
    }
  }
  return out;
}

function hex2(v: number): string {
  return Math.max(0, Math.min(255, v)).toString(16).padStart(2, '0');
}

function valueJson(v: ShaderValue): string {
  switch (v.type) {
    case P_INT:
      return `${v.x}`;
    case P_BOOL:
      return v.x !== 0 ? 'true' : 'false';
    case P_COLOR:
      return `"#${hex2(v.r)}${hex2(v.g)}${hex2(v.b)}${hex2(v.a)}"`;
    case P_VEC2:
      return `[${floatText(v.x)}, ${floatText(v.y)}]`;
    default:
      return floatText(v.x);
  }
}

export function toItShaderJson(p: ShaderPreset): string {
  let s = '{\n';
  s += `  "version": ${p.version},\n`;
  s += `  "name": "${escapeJson(p.name)}",\n`;
  s += '  "params": [\n';
  p.params.forEach((param: ShaderParam, index: number) => {
    s += '    {\n';
    s += `      "name": "${escapeJson(param.name)}",\n`;
    s += `      "type": "${PARAM_SERIAL[param.type]}",\n`;
    s += `      "default": ${valueJson(param.defaultValue)}${param.minValue !== undefined ||
      param.maxValue !== undefined ? ',' : ''}\n`;
    if (param.minValue !== undefined) {
      s += `      "min": ${valueJson(param.minValue)}${param.maxValue !== undefined ? ',' : ''}\n`;
    }
    if (param.maxValue !== undefined) {
      s += `      "max": ${valueJson(param.maxValue)}\n`;
    }
    s += '    }';
    if (index !== p.params.length - 1) {
      s += ',';
    }
    s += '\n';
  });
  s += '  ],\n';
  s += `  "shader": "${escapeJson(p.shader)}"\n`;
  s += '}';
  return s;
}

// ------------------------------------------------------------------------------------------------- parser

export class ShaderParseError {
  kind: string;
  a: string;
  b: string;
  c: string;

  constructor(kind: string, a: string = '', b: string = '', c: string = '') {
    this.kind = kind;
    this.a = a;
    this.b = b;
    this.c = c;
  }

  // ShaderParseError.localizedMessage
  message(): string {
    switch (this.kind) {
      case 'empty':
        return tr('shader_parse_error_empty_file');
      case 'not_itshader':
        return tr('shader_parse_error_not_itshader_json');
      case 'invalid_json':
        return tr('shader_parse_error_invalid_json');
      case 'missing_field':
        return tr('shader_parse_error_missing_field', this.a);
      case 'missing_param_field':
        return tr('shader_parse_error_missing_param_field', this.a);
      case 'unsupported_type':
        return tr('shader_parse_error_unsupported_param_type', this.a, this.b, this.c);
      case 'missing_value':
        return tr('shader_parse_error_missing_value', this.a, this.b);
      case 'finite':
        return tr('shader_parse_error_finite_number_expected', this.a);
      case 'integer':
        return tr('shader_parse_error_integer_expected', this.a);
      case 'bool':
        return tr('shader_parse_error_bool_expected', this.a);
      case 'color':
        return tr('shader_parse_error_color_expected', this.a);
      case 'color_format':
        return tr('shader_parse_error_color_format_expected', this.a);
      case 'hex_color':
        return tr('shader_parse_error_hex_color_expected', this.a);
      case 'color_count':
        return tr('shader_parse_error_color_channel_count_expected', this.a);
      case 'color_range':
        return tr('shader_parse_error_color_channel_range_expected', this.a);
      case 'vec2':
        return tr('shader_parse_error_vec2_expected', this.a);
      default:
        return tr('shader_parse_error_vec2_component_count_expected', this.a);
    }
  }
}

export class ShaderParseException extends Error {
  errors: ShaderParseError[];

  constructor(errors: ShaderParseError[]) {
    super(errors.map((e: ShaderParseError) => e.message()).join('\n'));
    this.errors = errors;
  }

  localizedMessage(): string {
    return this.errors.map((e: ShaderParseError) => e.message()).join('\n');
  }
}

function isNum(v: Object | null | undefined): boolean {
  return typeof v === 'number';
}

function parseFloatValue(v: Object | null | undefined, path: string, errors: ShaderParseError[]): number | undefined {
  if (isNum(v) && isFinite(v as number)) {
    return v as number;
  }
  errors.push(new ShaderParseError('finite', path));
  return undefined;
}

function parseIntValue(v: Object | null | undefined, path: string, errors: ShaderParseError[]): number | undefined {
  if (isNum(v)) {
    const d = v as number;
    if (isFinite(d) && d % 1 === 0 && d >= -2147483648 && d <= 2147483647) {
      return d;
    }
  }
  errors.push(new ShaderParseError('integer', path));
  return undefined;
}

function parseChannel(v: Object | null | undefined, path: string, errors: ShaderParseError[]): number | undefined {
  const p = parseIntValue(v, path, errors);
  if (p !== undefined && p >= 0 && p <= 255) {
    return p;
  }
  if (p !== undefined) {
    errors.push(new ShaderParseError('color_range', path));
  }
  return undefined;
}

function parseColor(v: Object, path: string, errors: ShaderParseError[]): ShaderValue | undefined {
  if (typeof v === 'string') {
    let hex = v as string;
    if (hex.startsWith('#')) {
      hex = hex.substring(1);
    }
    if (hex.length !== 6 && hex.length !== 8) {
      errors.push(new ShaderParseError('color_format', path));
      return undefined;
    }
    if (!/^[0-9a-fA-F+-]*$/.test(hex)) {
      errors.push(new ShaderParseError('hex_color', path));
      return undefined;
    }
    const ch = (i: number): number => parseInt(hex.substring(i, i + 2), 16);
    const vals = [ch(0), ch(2), ch(4), hex.length === 8 ? ch(6) : 255];
    if (vals.some((n: number) => isNaN(n) || n < 0 || n > 255)) {
      errors.push(new ShaderParseError('hex_color', path));
      return undefined;
    }
    return ShaderValue.color(vals[0], vals[1], vals[2], vals[3]);
  }
  if (Array.isArray(v)) {
    const list = v as Object[];
    if (list.length < 3 || list.length > 4) {
      errors.push(new ShaderParseError('color_count', path));
      return undefined;
    }
    const channels: number[] = [];
    list.forEach((c: Object, i: number) => {
      const p = parseChannel(c, `${path}[${i}]`, errors);
      if (p !== undefined) {
        channels.push(p);
      }
    });
    if (channels.length === list.length) {
      return ShaderValue.color(channels[0], channels[1], channels[2], channels.length > 3 ? channels[3] : 255);
    }
    return undefined;
  }
  if (typeof v === 'object' && v !== null) {
    const m = v as Record<string, Object>;
    const red = parseChannel(m['r'] ?? m['red'], `${path}.r`, errors);
    const green = parseChannel(m['g'] ?? m['green'], `${path}.g`, errors);
    const blue = parseChannel(m['b'] ?? m['blue'], `${path}.b`, errors);
    const av = m['a'] ?? m['alpha'];
    let alpha: number | undefined = 255;
    if (av !== undefined && av !== null) {
      alpha = parseChannel(av, `${path}.a`, errors) ?? 255;
    }
    if (red !== undefined && green !== undefined && blue !== undefined) {
      return ShaderValue.color(red, green, blue, alpha);
    }
    return undefined;
  }
  errors.push(new ShaderParseError('color', path));
  return undefined;
}

function parseVec2(v: Object, path: string, errors: ShaderParseError[]): ShaderValue | undefined {
  if (Array.isArray(v)) {
    const list = v as Object[];
    if (list.length !== 2) {
      errors.push(new ShaderParseError('vec2_count', path));
      return undefined;
    }
    const x = parseFloatValue(list[0], `${path}[0]`, errors);
    const y = parseFloatValue(list[1], `${path}[1]`, errors);
    return x !== undefined && y !== undefined ? ShaderValue.vec2(x, y) : undefined;
  }
  if (typeof v === 'object' && v !== null) {
    const m = v as Record<string, Object>;
    const x = parseFloatValue(m['x'], `${path}.x`, errors);
    const y = parseFloatValue(m['y'], `${path}.y`, errors);
    return x !== undefined && y !== undefined ? ShaderValue.vec2(x, y) : undefined;
  }
  errors.push(new ShaderParseError('vec2', path));
  return undefined;
}

function parseValue(v: Object | null | undefined, type: number, path: string, required: boolean,
  errors: ShaderParseError[]): ShaderValue | undefined {
  if (v === undefined || v === null) {
    if (required) {
      errors.push(new ShaderParseError('missing_value', path, PARAM_SERIAL[type]));
    }
    return undefined;
  }
  switch (type) {
    case P_FLOAT: {
      const f = parseFloatValue(v, path, errors);
      return f !== undefined ? ShaderValue.float(f) : undefined;
    }
    case P_INT: {
      const n = parseIntValue(v, path, errors);
      return n !== undefined ? ShaderValue.int(n) : undefined;
    }
    case P_BOOL: {
      if (typeof v === 'boolean') {
        return ShaderValue.bool(v as boolean);
      }
      errors.push(new ShaderParseError('bool', path));
      return undefined;
    }
    case P_COLOR:
      return parseColor(v, path, errors);
    default:
      return parseVec2(v, path, errors);
  }
}

function typeFromSerial(s: string): number {
  return PARAM_SERIAL.indexOf(s.toLowerCase());
}

// a Gson String field: strings as they are, numbers / booleans as text, anything else is not the .itshader format
function jsonString(v: Object | null | undefined): string | undefined {
  if (v === undefined || v === null) {
    return undefined;
  }
  if (typeof v === 'string') {
    return v as string;
  }
  if (typeof v === 'number' || typeof v === 'boolean') {
    return `${v}`;
  }
  throw new ShaderParseException([new ShaderParseError('invalid_json')]);
}

function isLikelyShaderPresetJson(s: string): boolean {
  return s.startsWith('{') && s.endsWith('}') &&
  ['version', 'name', 'shader'].every((f: string) => s.indexOf(`"${f}"`) >= 0);
}

// ShaderParser.parse; throws ShaderParseException
export function parseShaderPreset(json: string): ShaderPreset {
  const trimmed = json.trim();
  if (trimmed.length === 0) {
    throw new ShaderParseException([new ShaderParseError('empty')]);
  }
  if (!isLikelyShaderPresetJson(trimmed)) {
    throw new ShaderParseException([new ShaderParseError('not_itshader')]);
  }
  let raw: Record<string, Object>;
  try {
    const parsed = JSON.parse(trimmed) as Object;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      throw new Error();
    }
    raw = parsed as Record<string, Object>;
  } catch (e) {
    throw new ShaderParseException([new ShaderParseError('invalid_json')]);
  }
  const vRaw = raw['version'];
  let version: number | undefined = undefined;
  if (vRaw !== undefined && vRaw !== null) {
    if (typeof vRaw !== 'number' || (vRaw as number) % 1 !== 0) {
      throw new ShaderParseException([new ShaderParseError('invalid_json')]);
    }
    version = vRaw as number;
  }
  const name = jsonString(raw['name']);
  const shader = jsonString(raw['shader']);
  const pRaw = raw['params'];
  if (pRaw !== undefined && pRaw !== null && !Array.isArray(pRaw)) {
    throw new ShaderParseException([new ShaderParseError('invalid_json')]);
  }
  const errors: ShaderParseError[] = [];
  const params: ShaderParam[] = [];
  ((pRaw ?? []) as Object[]).forEach((item: Object, index: number) => {
    if (item === null || typeof item !== 'object' || Array.isArray(item)) {
      throw new ShaderParseException([new ShaderParseError('invalid_json')]);
    }
    const p = item as Record<string, Object>;
    const start = errors.length;
    const path = `params[${index}]`;
    const pName = jsonString(p['name']);
    const pType = jsonString(p['type']);
    const parsedType = pType !== undefined ? typeFromSerial(pType.trim()) : -1;
    if (pName === undefined) {
      errors.push(new ShaderParseError('missing_param_field', `${path}.name`));
    }
    if (pType === undefined) {
      errors.push(new ShaderParseError('missing_param_field', `${path}.type`));
    } else if (parsedType < 0) {
      errors.push(new ShaderParseError('unsupported_type', `${path}.type`, pType, PARAM_SERIAL.join(', ')));
    }
    let def: ShaderValue | undefined = undefined;
    let min: ShaderValue | undefined = undefined;
    let max: ShaderValue | undefined = undefined;
    if (parsedType >= 0) {
      def = parseValue(p['default'], parsedType, `${path}.default`, true, errors);
      min = parseValue(p['min'], parsedType, `${path}.min`, false, errors);
      max = parseValue(p['max'], parsedType, `${path}.max`, false, errors);
    }
    if (errors.length === start && parsedType >= 0 && def !== undefined) {
      params.push(new ShaderParam((pName ?? '').trim(), parsedType, def, min, max));
    }
  });
  if (version === undefined) {
    errors.push(new ShaderParseError('missing_field', 'version'));
  }
  if (name === undefined) {
    errors.push(new ShaderParseError('missing_field', 'name'));
  }
  if (shader === undefined) {
    errors.push(new ShaderParseError('missing_field', 'shader'));
  }
  if (errors.length > 0) {
    throw new ShaderParseException(errors);
  }
  return new ShaderPreset(version ?? 0, (name ?? '').trim(), params, shader ?? '');
}

// ---------------------------------------------------------------------------------------------- validator

export class ShaderValidationError {
  kind: string;
  args: string[];

  constructor(kind: string, args: string[] = []) {
    this.kind = kind;
    this.args = args;
  }

  key(): string {
    return `${this.kind}|${this.args.join('|')}`;
  }

  // ShaderValidationError.localizedMessage
  message(): string {
    const a = this.args;
    switch (this.kind) {
      case 'version':
        return tr('shader_error_unsupported_version', a[0], a[1]);
      case 'blank_name':
        return tr('shader_error_blank_name');
      case 'blank_source':
        return tr('shader_error_blank_source');
      case 'characters':
        return tr('shader_error_unsupported_characters', a[0]);
      case 'duplicate':
        return tr('shader_error_duplicate_parameter', a[0]);
      case 'blank_param':
        return tr('shader_error_blank_parameter_name');
      case 'reserved':
        return tr('shader_error_reserved_parameter_name', a[0]);
      case 'invalid_name':
        return tr('shader_error_invalid_parameter_name', a[0]);
      case 'value_type':
        return tr('shader_error_invalid_value_type', a[0], a[1], a[2], a[3]);
      case 'bool_bounds':
        return tr('shader_error_bool_bounds', a[0]);
      case 'min_max':
        return tr('shader_error_min_greater_than_max', a[0]);
      case 'below_min':
        return tr('shader_error_default_lower_than_min', a[0]);
      case 'above_max':
        return tr('shader_error_default_greater_than_max', a[0]);
      case 'input_texture':
        return tr('shader_error_missing_input_texture', a[0]);
      case 'texture_coordinate':
        return tr('shader_error_missing_texture_coordinate', a[0]);
      case 'main':
        return tr('shader_error_missing_main_function');
      case 'frag_color':
        return tr('shader_error_missing_fragment_color');
      case 'main_image':
        return tr('shader_error_shadertoy_main_image');
      case 'i_time':
        return tr('shader_error_shadertoy_i_time');
      case 'i_frame':
        return tr('shader_error_shadertoy_i_frame');
      case 'i_resolution':
        return tr('shader_error_shadertoy_i_resolution');
      case 'i_channel':
        return tr('shader_error_shadertoy_i_channel');
      case 'external':
        return tr('shader_error_external_textures');
      case 'external_ext':
        return tr('shader_error_external_texture_extensions');
      case 'libretro':
        return tr('shader_error_libretro_parameters');
      case 'extra_texture':
        return tr('shader_error_extra_input_texture', a[0], a[1]);
      case 'missing_uniform':
        return tr('shader_error_missing_uniform', a[0], a[1]);
      default:
        return tr('shader_error_wrong_uniform_type', a[0], a[1], a[2]);
    }
  }
}

const RESERVED_NAMES: string[] = ['inputImageTexture', 'textureCoordinate', 'inputImageSize', 'outputImageSize'];
const INPUT_TEXTURE_NAME = 'inputImageTexture';
const TEXTURE_COORDINATE_NAME = 'textureCoordinate';
const PRECISION_QUALIFIERS: string[] = ['lowp', 'mediump', 'highp'];
const SAMPLER_TYPES: string[] = ['sampler2D', 'samplerCube', 'samplerExternalOES'];

function isSafeChar(code: number): boolean {
  return code === 10 || code === 13 || code === 9 || (code >= 32 && code <= 126);
}

// Char.readableName: ISO control characters as U+XXXX, the rest quoted
function readableName(ch: string): string {
  const code = ch.charCodeAt(0);
  if (code <= 0x1F || (code >= 0x7F && code <= 0x9F)) {
    return 'U+' + code.toString(16).toUpperCase().padStart(4, '0');
  }
  return `'${ch}'`;
}

export function glslUnsafeCharacters(s: string): string[] {
  const out: string[] = [];
  for (const ch of s) {
    if (ch.length > 1 || !isSafeChar(ch.charCodeAt(0))) {
      // Kotlin iterates UTF-16 chars: a surrogate pair gives its two halves
      for (let k = 0; k < ch.length; k++) {
        const c = ch.charAt(k);
        if (out.indexOf(c) < 0) {
          out.push(c);
        }
      }
    }
  }
  return out;
}

function isIdentPart(ch: string | undefined): boolean {
  return ch !== undefined && ch.length > 0 && /[\p{L}\p{Nd}_]/u.test(ch);
}

function charAtOrUndef(s: string, i: number): string | undefined {
  return i >= 0 && i < s.length ? s.charAt(i) : undefined;
}

function hasIdentifier(s: string, id: string): boolean {
  let index = s.indexOf(id);
  while (index >= 0) {
    if (!isIdentPart(charAtOrUndef(s, index - 1)) && !isIdentPart(charAtOrUndef(s, index + id.length))) {
      return true;
    }
    index = s.indexOf(id, index + id.length);
  }
  return false;
}

function hasIdentifierWithPrefix(s: string, prefix: string): boolean {
  let index = s.indexOf(prefix);
  while (index >= 0) {
    if (!isIdentPart(charAtOrUndef(s, index - 1))) {
      return true;
    }
    index = s.indexOf(prefix, index + prefix.length);
  }
  return false;
}

function withoutComments(s: string): string {
  let out = '';
  let i = 0;
  while (i < s.length) {
    const cur = s.charAt(i);
    const next = charAtOrUndef(s, i + 1);
    if (cur === '/' && next === '/') {
      i += 2;
      while (i < s.length && s.charAt(i) !== '\n') {
        i++;
      }
    } else if (cur === '/' && next === '*') {
      i += 2;
      while (i + 1 < s.length && !(s.charAt(i) === '*' && s.charAt(i + 1) === '/')) {
        i++;
      }
      i = Math.min(i + 2, s.length);
    } else {
      out += cur;
      i++;
    }
  }
  return out;
}

class Declaration {
  type: string = '';
  names: string[] = [];
}

function readDeclaration(statement: string, keyword: string): Declaration | undefined {
  const tokens = statement.trim().split(/\s+/).filter((t: string) => t.trim().length > 0);
  if (tokens.length === 0 || tokens[0] !== keyword) {
    return undefined;
  }
  let index = 1;
  if (index < tokens.length && PRECISION_QUALIFIERS.indexOf(tokens[index]) >= 0) {
    index++;
  }
  if (index >= tokens.length) {
    return undefined;
  }
  const d = new Declaration();
  d.type = tokens[index];
  const rest = tokens.slice(index + 1).join(' ').split(',');
  for (const part of rest) {
    const m = /^[A-Za-z_][A-Za-z0-9_]*/.exec(part.trim());
    if (m !== null) {
      d.names.push(m[0]);
    }
  }
  return d;
}

class SamplerUniform {
  type: string;
  name: string;

  constructor(type: string, name: string) {
    this.type = type;
    this.name = name;
  }
}

function lines(s: string): string[] {
  return s.split(/\r\n|\n|\r/);
}

export function validateShaderPreset(p: ShaderPreset): ShaderValidationError[] {
  const errors: ShaderValidationError[] = [];
  const add = (kind: string, args: string[] = []): void => {
    errors.push(new ShaderValidationError(kind, args));
  };
  if (p.version !== SUPPORTED_SHADER_VERSION) {
    add('version', [`${p.version}`, `${SUPPORTED_SHADER_VERSION}`]);
  }
  if (p.name.trim().length === 0) {
    add('blank_name');
  }
  if (p.shader.trim().length === 0) {
    add('blank_source');
  }
  const unsafe = glslUnsafeCharacters(p.shader);
  if (unsafe.length > 0) {
    add('characters', [unsafe.map((c: string) => readableName(c)).join(', ')]);
  }
  // validateParams
  const counts = new Map<string, number>();
  const order: string[] = [];
  p.params.forEach((param: ShaderParam) => {
    if (!counts.has(param.name)) {
      order.push(param.name);
    }
    counts.set(param.name, (counts.get(param.name) ?? 0) + 1);
  });
  order.forEach((n: string) => {
    if ((counts.get(n) ?? 0) > 1) {
      add('duplicate', [n]);
    }
  });
  p.params.forEach((param: ShaderParam) => {
    if (param.name.trim().length === 0) {
      add('blank_param');
    }
    if (RESERVED_NAMES.indexOf(param.name) >= 0) {
      add('reserved', [param.name]);
    }
    if (param.name.trim().length > 0 && !/^[A-Za-z_][A-Za-z0-9_]*$/.test(param.name)) {
      add('invalid_name', [param.name]);
    }
    const checkType = (v: ShaderValue, field: string): void => {
      if (v.type !== param.type) {
        add('value_type', [param.name, field, PARAM_SERIAL[v.type], PARAM_SERIAL[param.type]]);
      }
    };
    checkType(param.defaultValue, 'default');
    if (param.minValue !== undefined) {
      checkType(param.minValue, 'min');
    }
    if (param.maxValue !== undefined) {
      checkType(param.maxValue, 'max');
    }
    validateBounds(param, add);
  });
  const source = withoutComments(p.shader);
  if (p.shader.trim().length > 0) {
    // shaderSignature
    const uniformTypes = new Map<string, string>();
    const samplers: SamplerUniform[] = [];
    let hasTexCoord = false;
    for (const statement of source.split(';')) {
      const t = statement.trim();
      const u = readDeclaration(t, 'uniform');
      if (u !== undefined) {
        for (const n of u.names) {
          uniformTypes.set(n, u.type);
          if (SAMPLER_TYPES.indexOf(u.type) >= 0) {
            samplers.push(new SamplerUniform(u.type, n));
          }
        }
      }
      const v = readDeclaration(t, 'varying');
      if (v !== undefined && v.type === 'vec2' && v.names.indexOf(TEXTURE_COORDINATE_NAME) >= 0) {
        hasTexCoord = true;
      }
    }
    // validateShaderContract
    if (uniformTypes.get(INPUT_TEXTURE_NAME) !== 'sampler2D') {
      add('input_texture', [INPUT_TEXTURE_NAME]);
    }
    if (!hasTexCoord) {
      add('texture_coordinate', [TEXTURE_COORDINATE_NAME]);
    }
    if (!/\bvoid\s+main\s*\(\s*\)/m.test(source)) {
      add('main');
    }
    if (!hasIdentifier(source, 'gl_FragColor')) {
      add('frag_color');
    }
    // validateSingleInputTexture
    samplers.filter((s: SamplerUniform) => s.name !== INPUT_TEXTURE_NAME).forEach((s: SamplerUniform) => {
      add('extra_texture', [s.type, s.name]);
    });
    // validateUnsupportedShaderFeatures
    if (hasIdentifier(source, 'mainImage')) {
      add('main_image');
    }
    if (hasIdentifier(source, 'iTime')) {
      add('i_time');
    }
    if (hasIdentifier(source, 'iFrame')) {
      add('i_frame');
    }
    if (hasIdentifier(source, 'iResolution')) {
      add('i_resolution');
    }
    if (hasIdentifierWithPrefix(source, 'iChannel')) {
      add('i_channel');
    }
    if (hasIdentifier(source, 'samplerExternalOES')) {
      add('external');
    }
    if (hasIdentifier(source, 'GL_OES_EGL_image_external')) {
      add('external_ext');
    }
    if (lines(source).some((l: string) => l.trimStart().startsWith('#pragma parameter'))) {
      add('libretro');
    }
    // validateUniforms
    p.params.forEach((param: ShaderParam) => {
      const ut = uniformTypes.get(param.name);
      if (ut === undefined) {
        add('missing_uniform', [param.name, PARAM_UNIFORM[param.type]]);
      } else if (ut !== PARAM_UNIFORM[param.type]) {
        add('wrong_uniform', [param.name, ut, PARAM_UNIFORM[param.type]]);
      }
    });
  }
  return errors;
}

function boundsCheck(name: string, def: number | undefined, min: number | undefined, max: number | undefined,
  add: (kind: string, args: string[]) => void): void {
  if (min !== undefined && max !== undefined && min > max) {
    add('min_max', [name]);
  }
  if (def !== undefined && min !== undefined && def < min) {
    add('below_min', [name]);
  }
  if (def !== undefined && max !== undefined && def > max) {
    add('above_max', [name]);
  }
}

function validateBounds(param: ShaderParam, add: (kind: string, args: string[]) => void): void {
  const min = param.minValue;
  const max = param.maxValue;
  if (min === undefined && max === undefined) {
    return;
  }
  if (min !== undefined && min.type !== param.type) {
    return;
  }
  if (max !== undefined && max.type !== param.type) {
    return;
  }
  const d = param.defaultValue.type === param.type ? param.defaultValue : undefined;
  switch (param.type) {
    case P_FLOAT:
    case P_INT:
      boundsCheck(param.name, d?.x, min?.x, max?.x, add);
      break;
    case P_VEC2:
      boundsCheck(`${param.name}.x`, d?.x, min?.x, max?.x, add);
      boundsCheck(`${param.name}.y`, d?.y, min?.y, max?.y, add);
      break;
    case P_COLOR:
      boundsCheck(`${param.name}.red`, d?.r, min?.r, max?.r, add);
      boundsCheck(`${param.name}.green`, d?.g, min?.g, max?.g, add);
      boundsCheck(`${param.name}.blue`, d?.b, min?.b, max?.b, add);
      boundsCheck(`${param.name}.alpha`, d?.a, min?.a, max?.a, add);
      break;
    default:
      add('bool_bounds', [param.name]);
  }
}

// ------------------------------------------------------------------------------- studio mapper (draft <-> preset)

export class ShaderDraft {
  name: string = '';
  shaderSource: string = '';
  helperSource: string = '';
  params: ShaderParam[] = [];

  constructor(name: string, shaderSource: string, helperSource: string, params: ShaderParam[]) {
    this.name = name;
    this.shaderSource = shaderSource;
    this.helperSource = helperSource;
    this.params = params;
  }
}

export function nextParamName(params: ShaderParam[]): string {
  const names = params.map((p: ShaderParam) => p.name);
  let index = params.length + 1;
  let candidate = `uParam${index}`;
  while (names.indexOf(candidate) >= 0) {
    index++;
    candidate = `uParam${index}`;
  }
  return candidate;
}

function sanitizeParams(params: ShaderParam[]): ShaderParam[] {
  return params.map((p: ShaderParam) => p.type === P_BOOL || p.type === P_COLOR ?
    new ShaderParam(p.name, p.type, p.defaultValue, undefined, undefined) : p);
}

function trimEnd(s: string): string {
  return s.replace(/\s+$/, '');
}

function toFragmentShader(d: ShaderDraft, params: ShaderParam[]): string {
  let s = 'precision mediump float;\n';
  s += 'varying highp vec2 textureCoordinate;\n';
  s += 'uniform sampler2D inputImageTexture;\n';
  params.forEach((p: ShaderParam) => {
    s += `uniform ${PARAM_UNIFORM[p.type]} ${p.name};\n`;
  });
  s += '\n';
  const helpers = d.helperSource.trim();
  if (helpers.length > 0) {
    s += helpers + '\n\n';
  }
  s += 'void main() {\n';
  lines(d.shaderSource).forEach((line: string) => {
    s += '    ' + trimEnd(line) + '\n';
  });
  s += '}';
  return s;
}

export function draftToPreset(d: ShaderDraft): ShaderPreset {
  const params = sanitizeParams(d.params);
  return new ShaderPreset(SUPPORTED_SHADER_VERSION, d.name.trim(), params, toFragmentShader(d, params));
}

function trimNewlines(s: string): string {
  return s.replace(/^[\n\r]+/, '').replace(/[\n\r]+$/, '');
}

function isStudioWrapperDeclaration(line: string, uniforms: Map<string, string>): boolean {
  const t = line.trim();
  if (t.length === 0) {
    return false;
  }
  if (/^precision\s+\w+\s+\w+\s*;$/.test(t)) {
    return true;
  }
  if (/^varying\s+(?:lowp|mediump|highp)?\s*vec2\s+textureCoordinate\s*;$/.test(t)) {
    return true;
  }
  if (/^uniform\s+(?:lowp|mediump|highp)?\s*sampler2D\s+inputImageTexture\s*;$/.test(t)) {
    return true;
  }
  const m = /^uniform\s+(?:lowp|mediump|highp)?\s*(\w+)\s+([A-Za-z_][A-Za-z0-9_]*)\s*;$/.exec(t);
  if (m === null) {
    return false;
  }
  return uniforms.get(m[2]) === m[1];
}

export function presetToDraft(p: ShaderPreset): ShaderDraft {
  const src = p.shader;
  const whole = new ShaderDraft(p.name, src, '', p.params);
  const mainMatch = /void\s+main\s*\(\s*\)/.exec(src);
  if (mainMatch === null) {
    return whole;
  }
  const bodyStart = src.indexOf('{', mainMatch.index + mainMatch[0].length);
  if (bodyStart < 0) {
    return whole;
  }
  let depth = 0;
  for (let i = bodyStart; i < src.length; i++) {
    const ch = src.charAt(i);
    if (ch === '{') {
      depth++;
    } else if (ch === '}') {
      depth--;
      if (depth === 0) {
        const prefix = src.substring(0, mainMatch.index);
        const body = src.substring(bodyStart + 1, i);
        const suffix = src.substring(i + 1);
        const mainBody = lines(trimNewlines(body)).map((l: string) => l.startsWith('    ') ? l.substring(4) : l)
          .join('\n');
        const uniforms = new Map<string, string>();
        p.params.forEach((param: ShaderParam) => uniforms.set(param.name, PARAM_UNIFORM[param.type]));
        const helper = lines(prefix + '\n' + suffix).filter((l: string) => !isStudioWrapperDeclaration(l, uniforms))
          .join('\n').trim();
        return new ShaderDraft(p.name, mainBody, helper, p.params);
      }
    }
  }
  return whole;
}

// ShaderStudioComponent.validateSnapshot: BlankSource first when the body is blank, then the validator, distinct
export function validateDraft(d: ShaderDraft): ShaderValidationError[] {
  const all: ShaderValidationError[] = [];
  if (d.shaderSource.trim().length === 0) {
    all.push(new ShaderValidationError('blank_source'));
  }
  validateShaderPreset(draftToPreset(d)).forEach((e: ShaderValidationError) => all.push(e));
  const seen: string[] = [];
  return all.filter((e: ShaderValidationError) => {
    const k = e.key();
    if (seen.indexOf(k) >= 0) {
      return false;
    }
    seen.push(k);
    return true;
  });
}

export function sanitizedFileName(s: string): string {
  const r = s.replace(/[\\/:*?"<>|]/g, '_');
  return r.trim().length === 0 ? 'shader' : r;
}

// ------------------------------------------------------------------------------------ repository (settings)

const SHADER_PRESETS_KEY = 'SHADER_PRESETS';

function rawPresets(): string[] {
  try {
    const arr = JSON.parse(appSettings.str(SHADER_PRESETS_KEY, '[]')) as string[];
    return Array.isArray(arr) ? arr : [];
  } catch (e) {
    return [];
  }
}

function writeRaw(list: string[]): void {
  appSettings.put(SHADER_PRESETS_KEY, JSON.stringify(list));
}

// getPresets: the parseable ones (the others are dropped from the store), distinct by name, sorted by name
export function shaderPresets(): ShaderPreset[] {
  const raw = rawPresets();
  const valid: string[] = [];
  const presets: ShaderPreset[] = [];
  raw.forEach((json: string) => {
    if (!isLikelyShaderPresetJson(json.trim())) {
      return;
    }
    try {
      presets.push(parseShaderPreset(json));
      valid.push(json);
    } catch (e) {
    }
  });
  if (valid.length !== raw.length) {
    writeRaw(valid);
  }
  const names: string[] = [];
  const distinct = presets.filter((p: ShaderPreset) => {
    if (names.indexOf(p.name) >= 0) {
      return false;
    }
    names.push(p.name);
    return true;
  });
  return distinct.sort((a: ShaderPreset, b: ShaderPreset) => {
    const x = a.name.toLowerCase();
    const y = b.name.toLowerCase();
    return x < y ? -1 : (x > y ? 1 : 0);
  });
}

export function saveShaderPreset(p: ShaderPreset, replacingName?: string): void {
  const next = shaderPresets().filter((it: ShaderPreset) => it.name !== (replacingName ?? p.name) &&
    it.name !== p.name);
  next.push(p);
  const jsons: string[] = [];
  next.forEach((it: ShaderPreset) => {
    const j = toItShaderJson(it);
    if (jsons.indexOf(j) < 0) {
      jsons.push(j);
    }
  });
  writeRaw(jsons);
}

export function importShaderPreset(json: string): ShaderPreset {
  const p = parseShaderPreset(json);
  saveShaderPreset(p);
  return p;
}

export function deleteShaderPreset(p: ShaderPreset): void {
  writeRaw(shaderPresets().filter((it: ShaderPreset) => it.name !== p.name).map((it: ShaderPreset) =>
  toItShaderJson(it)));
}

// ------------------------------------------------------------------------------------ uniforms for the renderer

export class UniformSpec {
  name: string = '';
  kind: string = '1f';
  values: number[] = [];
}

// ShaderGpuImageFilter: float -> 1f, int -> 1i, bool -> 1i (0 / 1), color -> 4f (/ 255), vec2 -> 2f
export function uniformsOf(params: ShaderParam[]): UniformSpec[] {
  return params.map((p: ShaderParam) => {
    const u = new UniformSpec();
    u.name = p.name;
    const v = p.defaultValue;
    switch (v.type) {
      case P_INT:
        u.kind = '1i';
        u.values = [v.x];
        break;
      case P_BOOL:
        u.kind = '1i';
        u.values = [v.x !== 0 ? 1 : 0];
        break;
      case P_COLOR:
        u.kind = '4f';
        u.values = [v.r / 255, v.g / 255, v.b / 255, v.a / 255];
        break;
      case P_VEC2:
        u.kind = '2f';
        u.values = [v.x, v.y];
        break;
      default:
        u.kind = '1f';
        u.values = [v.x];
    }
    return u;
  });
}
