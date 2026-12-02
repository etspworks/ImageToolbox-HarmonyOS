// Icons of the source app are Compose ImageVector builders (core/resources/icons/*.kt).
// The original files are shipped in rawfile/icons and turned into SVG at runtime.
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'BuildProfile';

let ctx: common.Context | undefined = undefined;
const svgCache: Map<string, string> = new Map();
const fileCache: Map<string, string> = new Map();
let fileList: string[] | undefined = undefined;

export function initIcons(context: common.Context): void {
  ctx = context;
}

function readRaw(file: string): string {
  const cached = fileCache.get(file);
  if (cached !== undefined) {
    return cached;
  }
  if (!ctx) {
    return '';
  }
  try {
    const bytes = ctx.resourceManager.getRawFileContentSync('icons/' + file);
    const text = util.TextDecoder.create('utf-8').decodeToString(bytes);
    fileCache.set(file, text);
    return text;
  } catch (e) {
    fileCache.set(file, '');
    return '';
  }
}

function findBlock(styleName: string): string {
  const parts = styleName.split('.');
  const name = parts[parts.length - 1];
  const marker = 'val Icons.' + styleName + ':';
  let text = readRaw(name + '.kt');
  if (text.indexOf(marker) < 0) {
    // search all files
    if (fileList === undefined && ctx) {
      try {
        fileList = ctx.resourceManager.getRawFileListSync('icons');
      } catch (e) {
        fileList = [];
      }
    }
    text = '';
    for (const f of (fileList ?? [])) {
      const t = readRaw(f);
      if (t.indexOf(marker) >= 0) {
        text = t;
        break;
      }
    }
    if (text.length === 0) {
      return '';
    }
  }
  const start = text.indexOf(marker);
  const next = text.indexOf('\nval Icons.', start + marker.length);
  return next < 0 ? text.substring(start) : text.substring(start, next);
}

const CMD_MAP: Record<string, string> = {
  'moveTo': 'M', 'moveToRelative': 'm', 'lineTo': 'L', 'lineToRelative': 'l',
  'horizontalLineTo': 'H', 'horizontalLineToRelative': 'h', 'verticalLineTo': 'V', 'verticalLineToRelative': 'v',
  'curveTo': 'C', 'curveToRelative': 'c', 'reflectiveCurveTo': 'S', 'reflectiveCurveToRelative': 's',
  'quadTo': 'Q', 'quadToRelative': 'q', 'reflectiveQuadTo': 'T', 'reflectiveQuadToRelative': 't',
  'arcTo': 'A', 'arcToRelative': 'a', 'close': 'Z'
};

function num(s: string): string {
  let t = s.trim();
  const eq = t.indexOf('=');
  if (eq >= 0) {
    t = t.substring(eq + 1).trim();
  }
  if (t === 'true') {
    return '1';
  }
  if (t === 'false') {
    return '0';
  }
  if (t.endsWith('f') || t.endsWith('F')) {
    t = t.substring(0, t.length - 1);
  }
  const v = Number.parseFloat(t);
  return Number.isNaN(v) ? '0' : v.toString();
}

function matchParen(text: string, openIdx: number): number {
  let depth = 0;
  for (let i = openIdx; i < text.length; i++) {
    const c = text.charAt(i);
    if (c === '(' || c === '{') {
      depth++;
    } else if (c === ')' || c === '}') {
      depth--;
      if (depth === 0) {
        return i;
      }
    }
  }
  return text.length - 1;
}

function argValue(args: string, name: string): string | undefined {
  const re = new RegExp(name + '\\s*=\\s*([^,\\n]+)');
  const m = args.match(re);
  return m ? m[1].trim() : undefined;
}

function parseAlpha(v: string | undefined): number {
  if (v === undefined) {
    return 1;
  }
  return Number.parseFloat(num(v));
}

function bodyToD(body: string): string {
  const re = /([a-zA-Z]+)\s*\(([^()]*)\)/g;
  let out = '';
  let m: RegExpExecArray | null = re.exec(body);
  while (m !== null) {
    const cmd = CMD_MAP[m[1]];
    if (cmd !== undefined) {
      out += cmd;
      if (m[2].trim().length > 0) {
        const args = m[2].split(',').map((a: string) => num(a));
        out += args.join(' ');
      }
    }
    m = re.exec(body);
  }
  return out;
}

const mirrorCache: Map<string, boolean> = new Map();

// ImageVector(autoMirror = true): the icon is flipped in right-to-left layouts (back arrows, undo/redo, ...)
export function iconAutoMirror(styleName: string): boolean {
  const cached = mirrorCache.get(styleName);
  if (cached !== undefined) {
    return cached;
  }
  const block = styleName.length > 0 ? findBlock(styleName) : '';
  const v = /autoMirror\s*=\s*true/.test(block);
  mirrorCache.set(styleName, v);
  return v;
}

export function iconSvg(styleName: string): string {
  const cached = svgCache.get(styleName);
  if (cached !== undefined) {
    return cached;
  }
  const block = findBlock(styleName);
  if (block.length === 0) {
    if (BuildProfile.DEBUG && styleName.length > 0) {
      hilog.warn(0, 'Icons', 'missing icon %{public}s', styleName);
    }
    svgCache.set(styleName, '');
    return '';
  }
  const vwm = block.match(/viewportWidth\s*=\s*([0-9.]+)/);
  const vhm = block.match(/viewportHeight\s*=\s*([0-9.]+)/);
  const vw = vwm ? Number.parseFloat(vwm[1]) : 24;
  const vh = vhm ? Number.parseFloat(vhm[1]) : 24;
  let paths = '';
  let idx = 0;
  while (true) {
    const p = block.indexOf('path(', idx);
    if (p < 0) {
      break;
    }
    const argsOpen = p + 4;
    const argsClose = matchParen(block, argsOpen);
    const args = block.substring(argsOpen + 1, argsClose);
    const braceOpen = block.indexOf('{', argsClose);
    if (braceOpen < 0) {
      break;
    }
    const braceClose = matchParen(block, braceOpen);
    const body = block.substring(braceOpen + 1, braceClose);
    idx = braceClose + 1;
    const d = bodyToD(body);
    if (d.length === 0) {
      continue;
    }
    const fill = argValue(args, 'fill');
    const stroke = argValue(args, 'stroke');
    const hasFill = fill !== undefined && fill !== 'null';
    const hasStroke = stroke !== undefined && stroke !== 'null';
    const fillAlpha = parseAlpha(argValue(args, 'fillAlpha'));
    const strokeAlpha = parseAlpha(argValue(args, 'strokeAlpha'));
    const sw = argValue(args, 'strokeLineWidth');
    const evenOdd = args.indexOf('EvenOdd') >= 0;
    let attrs = hasFill ? `fill="#000000" fill-opacity="${fillAlpha}"` : 'fill="none"';
    if (hasStroke) {
      const cap = args.indexOf('StrokeCap.Round') >= 0 || args.indexOf('Round,') >= 0 ? 'round' : 'butt';
      const join = args.indexOf('StrokeJoin.Round') >= 0 ? 'round' : 'miter';
      attrs += ` stroke="#000000" stroke-opacity="${strokeAlpha}" stroke-width="${sw ? num(sw) : '1'}"` +
        ` stroke-linecap="${cap}" stroke-linejoin="${join}"`;
    }
    if (evenOdd) {
      attrs += ' fill-rule="evenodd"';
    }
    paths += `<path ${attrs} d="${d}"/>`;
  }
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${vw}" height="${vh}" viewBox="0 0 ${vw} ${vh}">${paths}</svg>`;
  const b64 = new util.Base64Helper().encodeToStringSync(new util.TextEncoder().encodeInto(svg));
  const uri = 'data:image/svg+xml;base64,' + b64;
  svgCache.set(styleName, uri);
  return uri;
}
