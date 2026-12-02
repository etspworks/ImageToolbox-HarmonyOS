// Reads lib/collages frames/*.kt (copied to rawfile/collage/frames) and builds the CollageLayouts they define.
// The frame files only use a small, regular part of Kotlin: PhotoItem fields set one by one, PointF / RectF /
// Path values, the CollageLayoutFactory.collage(name) { param(); addBoxedItem(...) } builder with boxParams
// lambdas over vs[...], ExtendedFrameImage's grid helpers, collageLinear / collageParametricGrid and calls of
// other frame functions with different arguments. Those statements are interpreted here.
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import {
  collageLinear, collageParametricGrid, CollageLayout, collageWith, CORNER_METHOD_3_13, CORNER_METHOD_3_6,
  CORNER_METHOD_DEFAULT, createHeartItem, ParamsBuilder, PathDef, PathOp, PhotoItem, Pt, Rect,
  SHRINK_METHOD_3_3, SHRINK_METHOD_3_6, SHRINK_METHOD_3_8, SHRINK_METHOD_COMMON, SHRINK_METHOD_DEFAULT,
  SHRINK_METHOD_USING_MAP
} from './CollageModel';

const FILES: string[] = ['TwoFrameImage', 'ThreeFrameImage', 'FourFrameImage', 'FiveFrameImage', 'SixFrameImage',
  'SevenFrameImage', 'EightFrameImage', 'NineFrameImage', 'TenFrameImage', 'ExtendedFrameImage'];

class FunParam {
  name: string = '';
  def: string = '';
}

class FunDef {
  name: string = '';
  params: FunParam[] = [];
  body: string = '';
}

const funs: Map<string, FunDef> = new Map();
let loaded: boolean = false;

function stripComments(s: string): string {
  let out = '';
  let i = 0;
  let inStr = false;
  while (i < s.length) {
    const c = s[i];
    if (inStr) {
      out += c;
      if (c === '\\') {
        out += s[i + 1] ?? '';
        i += 2;
        continue;
      }
      if (c === '"') {
        inStr = false;
      }
      i++;
      continue;
    }
    if (c === '"') {
      inStr = true;
      out += c;
      i++;
      continue;
    }
    if (c === '/' && s[i + 1] === '/') {
      while (i < s.length && s[i] !== '\n') {
        i++;
      }
      continue;
    }
    if (c === '/' && s[i + 1] === '*') {
      i += 2;
      while (i < s.length && !(s[i] === '*' && s[i + 1] === '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    out += c;
    i++;
  }
  return out;
}

// index of the bracket closing the one at `open`
function matching(s: string, open: number): number {
  const o = s[open];
  const c = o === '(' ? ')' : (o === '{' ? '}' : ']');
  let depth = 0;
  let inStr = false;
  for (let i = open; i < s.length; i++) {
    const ch = s[i];
    if (inStr) {
      if (ch === '\\') {
        i++;
      } else if (ch === '"') {
        inStr = false;
      }
      continue;
    }
    if (ch === '"') {
      inStr = true;
    } else if (ch === o) {
      depth++;
    } else if (ch === c) {
      depth--;
      if (depth === 0) {
        return i;
      }
    }
  }
  return s.length - 1;
}

// split on `sep` at depth 0
function splitTop(s: string, sep: string): string[] {
  const res: string[] = [];
  let depth = 0;
  let inStr = false;
  let cur = '';
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (inStr) {
      cur += ch;
      if (ch === '\\') {
        cur += s[i + 1] ?? '';
        i++;
      } else if (ch === '"') {
        inStr = false;
      }
      continue;
    }
    if (ch === '"') {
      inStr = true;
    } else if (ch === '(' || ch === '{' || ch === '[') {
      depth++;
    } else if (ch === ')' || ch === '}' || ch === ']') {
      depth--;
    }
    if (depth === 0 && ch === sep) {
      res.push(cur);
      cur = '';
      continue;
    }
    cur += ch;
  }
  if (cur.trim().length > 0) {
    res.push(cur);
  }
  return res;
}

// the statements of a block: lines joined while brackets are open
function statements(body: string): string[] {
  const res: string[] = [];
  let cur = '';
  let depth = 0;
  for (const line of body.split('\n')) {
    const t = line.trim();
    if (t.length === 0 && depth === 0) {
      continue;
    }
    // nested blocks keep their line breaks (their statements are split again later)
    cur += (cur.length > 0 ? '\n' : '') + t;
    for (const ch of t) {
      if (ch === '(' || ch === '{' || ch === '[') {
        depth++;
      } else if (ch === ')' || ch === '}' || ch === ']') {
        depth--;
      }
    }
    if (depth <= 0) {
      if (cur.trim().length > 0) {
        res.push(cur.trim());
      }
      cur = '';
      depth = 0;
    }
  }
  if (cur.trim().length > 0) {
    res.push(cur.trim());
  }
  return res;
}

function parseFile(text: string): void {
  const s = stripComments(text);
  const re = /fun\s+(\w+)\s*\(/g;
  let m: RegExpExecArray | null = re.exec(s);
  while (m !== null) {
    const name = m[1];
    const pOpen = m.index + m[0].length - 1;
    const pClose = matching(s, pOpen);
    const before = s.substring(Math.max(0, m.index - 40), m.index);
    // extension helpers of ExtendedFrameImage are implemented natively (ParamsBuilder)
    const isExt = /ParamsManagerBuilder\.\s*$/.test(s.substring(m.index, pOpen)) || before.indexOf('private') >= 0 &&
      s.substring(m.index, pOpen).indexOf('.') >= 0;
    const bOpen = s.indexOf('{', pClose);
    const bClose = matching(s, bOpen);
    if (!isExt && name.startsWith('collage_')) {
      const f = new FunDef();
      f.name = name;
      f.body = s.substring(bOpen + 1, bClose);
      splitTop(s.substring(pOpen + 1, pClose), ',').forEach((p: string) => {
        const t = p.trim();
        if (t.length === 0) {
          return;
        }
        const fp = new FunParam();
        const eq = t.indexOf('=');
        const colon = t.indexOf(':');
        fp.name = t.substring(0, colon > 0 ? colon : (eq > 0 ? eq : t.length)).trim();
        fp.def = eq > 0 ? t.substring(eq + 1).trim() : '';
        f.params.push(fp);
      });
      funs.set(name, f);
    }
    re.lastIndex = bClose + 1;
    m = re.exec(s);
  }
}

export function loadFrameDefs(ctx: common.Context): void {
  if (loaded) {
    return;
  }
  const dec = util.TextDecoder.create('utf-8');
  FILES.forEach((f: string) => {
    try {
      const data = ctx.resourceManager.getRawFileContentSync(`collage/frames/${f}.kt`);
      parseFile(dec.decodeToString(data));
    } catch (e) {
    }
  });
  loaded = true;
}

// ------------------------------------------------------------------------------ values and expressions

class Env {
  vars: Map<string, string | number | boolean> = new Map();
  // DSL param handles (name -> param index)
  params: Map<string, number> = new Map();
  items: Map<string, PhotoItem> = new Map();
}

// numeric expression (+ - * / parentheses, literals with f, names, vs[name]) compiled to a function of vs
type NumFn = (vs: number[]) => number;

class ExprParser {
  s: string;
  i: number = 0;
  env: Env;

  constructor(s: string, env: Env) {
    this.s = s;
    this.env = env;
  }

  ws(): void {
    while (this.i < this.s.length && /\s/.test(this.s[this.i])) {
      this.i++;
    }
  }

  parse(): NumFn {
    const f = this.sum();
    return f;
  }

  sum(): NumFn {
    let left = this.prod();
    this.ws();
    while (this.s[this.i] === '+' || this.s[this.i] === '-') {
      const op = this.s[this.i++];
      const right = this.prod();
      const l = left;
      left = op === '+' ? (vs: number[]) => l(vs) + right(vs) : (vs: number[]) => l(vs) - right(vs);
      this.ws();
    }
    return left;
  }

  prod(): NumFn {
    let left = this.unary();
    this.ws();
    while (this.s[this.i] === '*' || this.s[this.i] === '/') {
      const op = this.s[this.i++];
      const right = this.unary();
      const l = left;
      left = op === '*' ? (vs: number[]) => l(vs) * right(vs) : (vs: number[]) => l(vs) / right(vs);
      this.ws();
    }
    return left;
  }

  unary(): NumFn {
    this.ws();
    if (this.s[this.i] === '-') {
      this.i++;
      const f = this.unary();
      return (vs: number[]) => -f(vs);
    }
    if (this.s[this.i] === '+') {
      this.i++;
      return this.unary();
    }
    return this.atom();
  }

  atom(): NumFn {
    this.ws();
    const c = this.s[this.i];
    if (c === '(') {
      this.i++;
      const f = this.sum();
      this.ws();
      this.i++;
      return f;
    }
    const num = /^(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?[fFL]?/.exec(this.s.substring(this.i));
    if (num !== null) {
      this.i += num[0].length;
      const v = parseFloat(num[0].replace(/[fFL]$/, ''));
      return () => v;
    }
    const id = /^[A-Za-z_]\w*/.exec(this.s.substring(this.i));
    if (id !== null) {
      this.i += id[0].length;
      const name = id[0];
      this.ws();
      if (name === 'vs' && this.s[this.i] === '[') {
        const close = matching(this.s, this.i);
        const inner = this.s.substring(this.i + 1, close).trim();
        this.i = close + 1;
        const p = this.env.params.get(inner);
        if (p === undefined) {
          throw new Error(`unknown param ${inner}`);
        }
        return (vs: number[]) => vs[p];
      }
      // .toFloat() and the like
      while (this.s[this.i] === '.') {
        const m = /^\.\w+\(\)/.exec(this.s.substring(this.i));
        if (m === null) {
          break;
        }
        this.i += m[0].length;
      }
      const v = this.env.vars.get(name);
      if (typeof v === 'number') {
        return () => v;
      }
      throw new Error(`unknown name ${name}`);
    }
    throw new Error(`bad expression ${this.s.substring(this.i, this.i + 20)}`);
  }
}

function numFn(e: string, env: Env): NumFn {
  return new ExprParser(e, env).parse();
}

function num(e: string, env: Env): number {
  return numFn(e, env)([]);
}

function strArg(e: string, env: Env): string {
  const t = e.trim();
  if (t.startsWith('"')) {
    return t.substring(1, t.length - 1);
  }
  const v = env.vars.get(t);
  return typeof v === 'string' ? v : t;
}

function boolArg(e: string, env: Env): boolean {
  const t = e.trim();
  if (t === 'true' || t === 'false') {
    return t === 'true';
  }
  const v = env.vars.get(t);
  return v === true;
}

// "a, b = c" -> positional and named arguments
class Args {
  pos: string[] = [];
  named: Map<string, string> = new Map();

  static of(inner: string): Args {
    const a = new Args();
    splitTop(inner, ',').forEach((p: string) => {
      const t = p.trim();
      if (t.length === 0) {
        return;
      }
      const m = /^(\w+)\s*=(?!=)\s*([\s\S]*)$/.exec(t);
      if (m !== null && !t.startsWith('"')) {
        a.named.set(m[1], m[2].trim());
      } else {
        a.pos.push(t);
      }
    });
    return a;
  }

  get(name: string, index: number): string | undefined {
    return this.named.get(name) ?? this.pos[index];
  }
}

function constOf(name: string): number {
  switch (name) {
    case 'SHRINK_METHOD_DEFAULT':
      return SHRINK_METHOD_DEFAULT;
    case 'SHRINK_METHOD_3_3':
      return SHRINK_METHOD_3_3;
    case 'SHRINK_METHOD_USING_MAP':
      return SHRINK_METHOD_USING_MAP;
    case 'SHRINK_METHOD_3_6':
      return SHRINK_METHOD_3_6;
    case 'SHRINK_METHOD_3_8':
      return SHRINK_METHOD_3_8;
    case 'SHRINK_METHOD_COMMON':
      return SHRINK_METHOD_COMMON;
    case 'CORNER_METHOD_3_6':
      return CORNER_METHOD_3_6;
    case 'CORNER_METHOD_3_13':
      return CORNER_METHOD_3_13;
    default:
      return CORNER_METHOD_DEFAULT;
  }
}

function pointArg(e: string, env: Env): Pt {
  const m = /^PointF\(([\s\S]*)\)$/.exec(e.trim());
  if (m === null) {
    throw new Error(`not a point ${e}`);
  }
  const a = splitTop(m[1], ',');
  return new Pt(num(a[0], env), num(a[1], env));
}

function rectArg(e: string, env: Env): Rect {
  const m = /^RectF\(([\s\S]*)\)$/.exec(e.trim());
  if (m === null) {
    throw new Error(`not a rect ${e}`);
  }
  const a = splitTop(m[1], ',');
  return Rect.of(num(a[0], env), num(a[1], env), num(a[2], env), num(a[3], env));
}

function pathValue(e: string, env: Env): PathDef {
  const t = e.trim();
  if (t === 'Path()') {
    return new PathDef();
  }
  const m = /createHeartItem\(([\s\S]*)\)$/.exec(t);
  if (m !== null) {
    const a = splitTop(m[1], ',');
    return createHeartItem(num(a[0], env), num(a[1], env));
  }
  throw new Error(`bad path ${e}`);
}

// ------------------------------------------------------------------------------ statements

function fieldOf(target: string, env: Env, receiver?: PhotoItem): [PhotoItem, string] {
  const parts = target.split('.');
  if (receiver !== undefined && parts.length === 1) {
    return [receiver, parts[0]];
  }
  const item = env.items.get(parts[0]);
  if (item === undefined) {
    throw new Error(`unknown item ${parts[0]}`);
  }
  return [item, parts.slice(1).join('.')];
}

// an item statement: receiver-qualified (photoItem.x ...) or, inside apply { }, unqualified
function itemStatement(st: string, env: Env, receiver?: PhotoItem): boolean {
  let m = /^([\w.]+?)\.bound\.set\(([\s\S]*)\)$/.exec(st) ?? (receiver !== undefined ?
    /^()bound\.set\(([\s\S]*)\)$/.exec(st) : null);
  if (m !== null) {
    const item = m[1].length > 0 ? fieldOf(m[1] + '.x', env)[0] : receiver!;
    const a = splitTop(m[2], ',');
    item.bound.set(num(a[0], env), num(a[1], env), num(a[2], env), num(a[3], env));
    return true;
  }
  m = /^(?:([\w]+)\.)?(pointList|clearAreaPoints)(?:!!)?\.add\(([\s\S]*)\)$/.exec(st);
  if (m !== null) {
    const item = m[1] !== undefined ? fieldOf(m[1] + '.x', env)[0] : receiver!;
    const p = pointArg(m[3], env);
    if (m[2] === 'pointList') {
      item.pointList.push(p);
    } else {
      if (item.clearAreaPoints === undefined) {
        item.clearAreaPoints = [];
      }
      item.clearAreaPoints.push(p);
    }
    return true;
  }
  m = /^(?:(\w+)\.)?shrinkMap!!\[\s*\w+\.pointList\[(\d+)\]\s*\]\s*=\s*([\s\S]*)$/.exec(st);
  if (m !== null) {
    const item = m[1] !== undefined ? fieldOf(m[1] + '.x', env)[0] : receiver!;
    if (item.shrinkMap === undefined) {
      item.shrinkMap = new Map();
    }
    item.shrinkMap.set(item.pointList[parseInt(m[2])], pointArg(m[3], env));
    return true;
  }
  m = /^(?:(\w+)\.)?(path|clearPath)!!\.(\w+)\(([\s\S]*)\)$/.exec(st);
  if (m !== null) {
    const item = m[1] !== undefined ? fieldOf(m[1] + '.x', env)[0] : receiver!;
    const path = m[2] === 'path' ? item.path : item.clearPath;
    if (path === undefined) {
      throw new Error('path not set');
    }
    const args = splitTop(m[4], ',').filter((x: string) => x.indexOf('Direction') < 0).map((x: string) => num(x, env));
    const op = m[3] === 'addCircle' ? 'circle' : (m[3] === 'addRect' ? 'rect' : m[3]);
    path.ops.push(PathOp.of(op, args));
    return true;
  }
  m = /^(?:(\w+)\.)?(\w+)\s*=\s*([\s\S]+)$/.exec(st);
  if (m !== null && (m[1] !== undefined ? env.items.has(m[1]) : receiver !== undefined)) {
    const item = m[1] !== undefined ? env.items.get(m[1])! : receiver!;
    const field = m[2];
    const v = m[3].trim();
    switch (field) {
      case 'index':
        item.index = num(v, env);
        return true;
      case 'shrinkMethod':
        item.shrinkMethod = constOf(v.replace('PhotoItem.', ''));
        return true;
      case 'cornerMethod':
        item.cornerMethod = constOf(v.replace('PhotoItem.', ''));
        return true;
      case 'shrinkMap':
        item.shrinkMap = new Map();
        return true;
      case 'clearAreaPoints':
        item.clearAreaPoints = [];
        return true;
      case 'path':
        item.path = pathValue(v, env);
        return true;
      case 'clearPath':
        item.clearPath = pathValue(v, env);
        return true;
      case 'pathRatioBound':
        item.pathRatioBound = rectArg(v, env);
        return true;
      case 'clearPathRatioBound':
        item.clearPathRatioBound = rectArg(v, env);
        return true;
      case 'pathScaleRatio':
        item.pathScaleRatio = num(v, env);
        return true;
      case 'clearPathScaleRatio':
        item.clearPathScaleRatio = num(v, env);
        return true;
      case 'pathInCenterHorizontal':
        item.pathInCenterHorizontal = boolArg(v, env);
        return true;
      case 'pathInCenterVertical':
        item.pathInCenterVertical = boolArg(v, env);
        return true;
      case 'pathAlignParentRight':
        item.pathAlignParentRight = boolArg(v, env);
        return true;
      case 'fitBound':
        item.fitBound = boolArg(v, env);
        return true;
      case 'hasBackground':
        item.hasBackground = boolArg(v, env);
        return true;
      case 'disableShrink':
        item.disableShrink = boolArg(v, env);
        return true;
      case 'clearPathInCenterHorizontal':
        item.clearPathInCenterHorizontal = boolArg(v, env);
        return true;
      case 'clearPathInCenterVertical':
        item.clearPathInCenterVertical = boolArg(v, env);
        return true;
      case 'centerInClearBound':
        item.centerInClearBound = boolArg(v, env);
        return true;
      default:
        throw new Error(`unknown field ${field}`);
    }
  }
  return false;
}

// PhotoItem().apply { ... }
function applyItem(e: string, env: Env): PhotoItem {
  const t = e.trim();
  const p = new PhotoItem();
  const open = t.indexOf('{');
  if (open >= 0) {
    const body = t.substring(open + 1, matching(t, open));
    statements(body.replace(/;/g, '\n')).forEach((st: string) => {
      if (!itemStatement(st, env, p)) {
        throw new Error(`bad apply statement ${st}`);
      }
    });
  }
  return p;
}

// the builder block of collage(name) { ... }
function runBuilder(body: string, env: Env, b: ParamsBuilder): void {
  statements(body).forEach((st: string) => {
    let m = /^val\s+(\w+)\s*=\s*param\(([\s\S]*)\)$/.exec(st);
    if (m !== null) {
      env.params.set(m[1], b.param(num(m[2], env)));
      return;
    }
    m = /^val\s+(\w+)\s*=\s*([\s\S]*)$/.exec(st);
    if (m !== null) {
      env.vars.set(m[1], num(m[2], env));
      return;
    }
    m = /^(\w+)\(([\s\S]*)\)$/.exec(st);
    if (m === null) {
      throw new Error(`bad builder statement ${st}`);
    }
    const a = Args.of(m[2]);
    switch (m[1]) {
      case 'addBoxedItem': {
        const listOf = (e: string | undefined): number[] => {
          if (e === undefined) {
            return [];
          }
          const lm = /^listOf\(([\s\S]*)\)$/.exec(e.trim());
          if (lm === null) {
            return [];
          }
          return splitTop(lm[1], ',').map((x: string) => {
            const p = env.params.get(x.trim());
            if (p === undefined) {
              throw new Error(`unknown param ${x}`);
            }
            return p;
          });
        };
        const box = a.named.get('boxParams') ?? '';
        const lm = /^\{\s*(?:(\w+)\s*->)?\s*([\s\S]*)\}$/.exec(box.trim());
        if (lm === null) {
          throw new Error('bad boxParams');
        }
        const rm = /RectF\(([\s\S]*)\)\s*$/.exec(lm[2].trim());
        if (rm === null) {
          throw new Error('bad box rect');
        }
        const fs = splitTop(rm[1], ',').map((x: string) => numFn(x, env));
        let item: PhotoItem | undefined = undefined;
        const pe = a.named.get('photoItem');
        if (pe !== undefined) {
          item = env.items.get(pe.trim()) ?? applyItem(pe, env);
        }
        b.addBoxedItem(listOf(a.named.get('xParams')), listOf(a.named.get('yParams')),
          (vs: number[]) => Rect.of(fs[0](vs), fs[1](vs), fs[2](vs), fs[3](vs)), item);
        return;
      }
      case 'fixedRect':
        b.fixedRect(num(a.pos[0], env), num(a.pos[1], env), num(a.pos[2], env), num(a.pos[3], env));
        return;
      case 'uniformGridInRegion':
        b.uniformGridInRegion(num(a.pos[0], env), num(a.pos[1], env), a.pos[2] !== undefined ? num(a.pos[2], env) : 0,
          a.pos[3] !== undefined ? num(a.pos[3], env) : 0, a.pos[4] !== undefined ? num(a.pos[4], env) : 1,
          a.pos[5] !== undefined ? num(a.pos[5], env) : 1);
        return;
      case 'rowStrip':
        b.rowStrip(num(a.pos[0], env), num(a.pos[1], env), num(a.pos[2], env),
          a.pos[3] !== undefined ? num(a.pos[3], env) : 0, a.pos[4] !== undefined ? num(a.pos[4], env) : 1);
        return;
      case 'parametricStackedRowStrips': {
        const lm = /^listOf\(([\s\S]*)\)$/.exec((a.pos[0] ?? '').trim());
        b.parametricStackedRowStrips(lm !== null ? splitTop(lm[1], ',').map((x: string) => num(x, env)) : []);
        return;
      }
      default:
        throw new Error(`unknown builder call ${m[1]}`);
    }
  });
}

// collage(...) { block } / CollageLayoutFactory.collage(...) { block } / alias calls / helpers
function evalLayoutExpr(e: string, env: Env): CollageLayout {
  let t = e.trim().replace(/^CollageLayoutFactory\./, '').replace(/^\w+FrameImage\./, '');
  // collage("x").copy(photoItemList = listOf(PhotoItem().apply { ... }))
  let m = /^collage\(([^)]*)\)\.copy\(([\s\S]*)\)$/.exec(t);
  if (m !== null) {
    const name = strArg(m[1], env);
    const a = Args.of(m[2]);
    const lm = /^listOf\(([\s\S]*)\)$/.exec((a.named.get('photoItemList') ?? '').trim());
    const items = lm !== null ? splitTop(lm[1], ',').map((x: string) => applyItem(x, env)) : [];
    return CollageLayout.named(name).copyWith(items);
  }
  m = /^collage\(([^)]*)\)\s*\{([\s\S]*)\}$/.exec(t);
  if (m !== null) {
    const name = strArg(m[1], env);
    const body = m[2];
    return collageWith(name, (b: ParamsBuilder) => runBuilder(body, env, b));
  }
  m = /^collage\(([^)]*)\)$/.exec(t);
  if (m !== null) {
    return CollageLayout.named(strArg(m[1], env));
  }
  m = /^collageLinear\(([\s\S]*)\)$/.exec(t);
  if (m !== null) {
    const a = Args.of(m[1]);
    return collageLinear(strArg(a.get('name', 0) ?? '', env), num(a.get('count', 1) ?? '0', env),
      boolArg(a.get('isHorizontal', 2) ?? 'false', env));
  }
  m = /^collageParametricGrid\(([\s\S]*)\)$/.exec(t);
  if (m !== null) {
    const a = Args.of(m[1]);
    return collageParametricGrid(strArg(a.get('name', 0) ?? '', env), num(a.get('rows', 1) ?? '0', env),
      num(a.get('cols', 2) ?? '0', env));
  }
  m = /^(collage_\w+)\(([\s\S]*)\)$/.exec(t);
  if (m !== null) {
    const a = Args.of(m[2]);
    const f = funs.get(m[1]);
    if (f === undefined) {
      throw new Error(`unknown frame ${m[1]}`);
    }
    const args = new Map<string, string | number | boolean>();
    f.params.forEach((p: FunParam, i: number) => {
      const given = a.get(p.name, i);
      const src = given ?? p.def;
      if (src.trim().startsWith('"')) {
        args.set(p.name, strArg(src, env));
      } else if (src.trim() === 'true' || src.trim() === 'false') {
        args.set(p.name, src.trim() === 'true');
      } else {
        args.set(p.name, num(src, env));
      }
    });
    return runFun(f, args);
  }
  t = '';
  throw new Error(`bad layout expression ${e.substring(0, 60)}`);
}

function runFun(f: FunDef, args: Map<string, string | number | boolean>): CollageLayout {
  const env = new Env();
  args.forEach((v: string | number | boolean, k: string) => env.vars.set(k, v));
  f.params.forEach((p: FunParam) => {
    if (!env.vars.has(p.name) && p.def.length > 0) {
      const d = p.def.trim();
      env.vars.set(p.name, d.startsWith('"') ? d.substring(1, d.length - 1) : num(d, env));
    }
  });
  let layout: CollageLayout | undefined = undefined;
  let list: PhotoItem[] = [];
  for (const st of statements(f.body)) {
    let m = /^return\s+([\w]+)\.copy\(([\s\S]*)\)$/.exec(st);
    if (m !== null && layout !== undefined && m[1] !== 'collage') {
      return layout.copyWith(list);
    }
    m = /^return\s+([\s\S]*)$/.exec(st);
    if (m !== null) {
      return evalLayoutExpr(m[1], env);
    }
    m = /^(?:val|var)\s+(\w+)\s*=\s*(?:CollageLayoutFactory\.)?collage\(([^)]*)\)$/.exec(st);
    if (m !== null) {
      layout = CollageLayout.named(strArg(m[2], env));
      continue;
    }
    m = /^(?:val|var)\s+\w+\s*=\s*(mutableListOf|ArrayList|arrayListOf)/.exec(st);
    if (m !== null) {
      list = [];
      continue;
    }
    m = /^(?:(?:val|var)\s+)?(\w+)\s*=\s*PhotoItem\(\)$/.exec(st);
    if (m !== null) {
      env.items.set(m[1], new PhotoItem());
      continue;
    }
    m = /^\w+\.add\((\w+)\)$/.exec(st);
    if (m !== null && env.items.has(m[1])) {
      list.push(env.items.get(m[1])!);
      continue;
    }
    if (!itemStatement(st, env)) {
      throw new Error(`bad statement ${st.substring(0, 80)}`);
    }
  }
  throw new Error(`no return in ${f.name}`);
}

// COLLAGE_MAP order (CollageLayoutFactory)
export const COLLAGE_NAMES: string[] = ['collage_1_0', 'collage_2_0', 'collage_2_1', 'collage_2_2', 'collage_2_3',
  'collage_2_4', 'collage_2_5', 'collage_2_6', 'collage_2_7', 'collage_2_8', 'collage_2_9', 'collage_2_10',
  'collage_2_11', 'collage_3_0', 'collage_3_1', 'collage_3_3', 'collage_3_4', 'collage_3_5', 'collage_3_6',
  'collage_3_7', 'collage_3_8', 'collage_3_9', 'collage_3_10', 'collage_3_11', 'collage_3_12', 'collage_3_13',
  'collage_3_14', 'collage_3_15', 'collage_3_16', 'collage_3_17', 'collage_3_18', 'collage_3_19', 'collage_3_20',
  'collage_3_21', 'collage_3_22', 'collage_3_23', 'collage_3_24', 'collage_3_25', 'collage_3_26', 'collage_3_27',
  'collage_3_28', 'collage_3_29', 'collage_3_30', 'collage_3_31', 'collage_3_32', 'collage_3_33', 'collage_3_34',
  'collage_3_35', 'collage_3_36', 'collage_3_37', 'collage_3_38', 'collage_3_39', 'collage_3_40', 'collage_3_41',
  'collage_3_42', 'collage_3_43', 'collage_3_44', 'collage_3_45', 'collage_3_46', 'collage_3_47', 'collage_4_0',
  'collage_4_1', 'collage_4_1_1', 'collage_4_2', 'collage_4_4', 'collage_4_5', 'collage_4_6', 'collage_4_7',
  'collage_4_8', 'collage_4_9', 'collage_4_10', 'collage_4_11', 'collage_4_12', 'collage_4_13', 'collage_4_14',
  'collage_4_15', 'collage_4_16', 'collage_4_17', 'collage_4_18', 'collage_4_19', 'collage_4_20', 'collage_4_21',
  'collage_4_22', 'collage_4_23', 'collage_4_24', 'collage_4_25', 'collage_5_1_1', 'collage_5_1_2', 'collage_5_0',
  'collage_5_1', 'collage_5_2', 'collage_5_3', 'collage_5_4', 'collage_5_5', 'collage_5_6', 'collage_5_7',
  'collage_5_8', 'collage_5_9', 'collage_5_10', 'collage_5_11', 'collage_5_12', 'collage_5_13', 'collage_5_14',
  'collage_5_15', 'collage_5_16', 'collage_5_17', 'collage_5_18', 'collage_5_19', 'collage_5_20', 'collage_5_21',
  'collage_5_22', 'collage_5_23', 'collage_5_24', 'collage_5_25', 'collage_5_26', 'collage_5_27', 'collage_5_28',
  'collage_5_29', 'collage_5_30', 'collage_5_31', 'collage_6_1_1', 'collage_6_1_2', 'collage_6_0', 'collage_6_1',
  'collage_6_2', 'collage_6_3', 'collage_6_4', 'collage_6_5', 'collage_6_6', 'collage_6_7', 'collage_6_8',
  'collage_6_9', 'collage_6_10', 'collage_6_11', 'collage_6_12', 'collage_6_13', 'collage_6_14', 'collage_7_1_1',
  'collage_7_1_2', 'collage_7_0', 'collage_7_1', 'collage_7_2', 'collage_7_3', 'collage_7_4', 'collage_7_5',
  'collage_7_6', 'collage_7_7', 'collage_7_8', 'collage_7_9', 'collage_7_10', 'collage_8_0', 'collage_8_1',
  'collage_8_2', 'collage_8_3', 'collage_8_4', 'collage_8_5', 'collage_8_6', 'collage_8_7', 'collage_8_8',
  'collage_8_9', 'collage_8_10', 'collage_8_11', 'collage_8_12', 'collage_8_13', 'collage_8_14', 'collage_8_15',
  'collage_8_16', 'collage_9_0', 'collage_9_1', 'collage_9_2', 'collage_9_3', 'collage_9_4', 'collage_9_5',
  'collage_9_6', 'collage_9_7', 'collage_9_8', 'collage_9_9', 'collage_9_10', 'collage_9_11', 'collage_10_0',
  'collage_10_1', 'collage_10_2', 'collage_10_3', 'collage_10_4', 'collage_10_5', 'collage_10_6', 'collage_10_7',
  'collage_10_8', 'collage_10_9', 'collage_10_10', 'collage_2_12', 'collage_2_13', 'collage_3_48', 'collage_4_26',
  'collage_4_27', 'collage_5_32', 'collage_5_33', 'collage_6_15', 'collage_6_16', 'collage_6_17', 'collage_7_11',
  'collage_7_12', 'collage_8_17', 'collage_8_18', 'collage_9_12', 'collage_9_13', 'collage_11_0', 'collage_11_1',
  'collage_11_2', 'collage_11_3', 'collage_11_4', 'collage_11_5', 'collage_11_6', 'collage_11_7', 'collage_11_8',
  'collage_11_9', 'collage_11_10', 'collage_12_0', 'collage_12_1', 'collage_12_2', 'collage_12_3', 'collage_12_4',
  'collage_12_5', 'collage_12_6', 'collage_12_7', 'collage_12_8', 'collage_12_9', 'collage_12_10', 'collage_13_0',
  'collage_13_1', 'collage_13_2', 'collage_13_3', 'collage_13_4', 'collage_13_5', 'collage_13_6', 'collage_13_7',
  'collage_13_8', 'collage_13_9', 'collage_13_10', 'collage_14_0', 'collage_14_1', 'collage_14_2', 'collage_14_3',
  'collage_14_4', 'collage_14_5', 'collage_14_6', 'collage_14_7', 'collage_14_8', 'collage_14_9', 'collage_14_10',
  'collage_15_0', 'collage_15_1', 'collage_15_2', 'collage_15_3', 'collage_15_4', 'collage_15_5', 'collage_15_6',
  'collage_15_7', 'collage_15_8', 'collage_15_9', 'collage_15_10', 'collage_16_0', 'collage_16_1', 'collage_16_2',
  'collage_16_3', 'collage_16_4', 'collage_16_5', 'collage_16_6', 'collage_16_7', 'collage_16_8', 'collage_16_9',
  'collage_16_10', 'collage_17_0', 'collage_17_1', 'collage_17_2', 'collage_17_3', 'collage_17_4', 'collage_17_5',
  'collage_17_6', 'collage_17_7', 'collage_17_8', 'collage_17_9', 'collage_17_10', 'collage_18_0', 'collage_18_1',
  'collage_18_2', 'collage_18_3', 'collage_18_4', 'collage_18_5', 'collage_18_6', 'collage_18_7', 'collage_18_8',
  'collage_18_9', 'collage_18_10', 'collage_19_0', 'collage_19_1', 'collage_19_2', 'collage_19_3', 'collage_19_4',
  'collage_19_5', 'collage_19_6', 'collage_19_7', 'collage_19_8', 'collage_19_9', 'collage_19_10', 'collage_20_0',
  'collage_20_1', 'collage_20_2', 'collage_20_3', 'collage_20_4', 'collage_20_5', 'collage_20_6', 'collage_20_7',
  'collage_20_8', 'collage_20_9', 'collage_20_10'];

// createCollageLayouts(name): a fresh layout (its own items and params), undefined when it can't be built
export function createCollageLayout(name: string): CollageLayout | undefined {
  const f = funs.get(name);
  if (f === undefined) {
    return undefined;
  }
  try {
    return runFun(f, new Map());
  } catch (e) {
    console.warn(`collage ${name}: ${(e as Error).message}`);
    return undefined;
  }
}

// CollageLayoutFactory.loadFrameImages: the preview files in asset (file name) order, the ones that build
let frameOrderCache: string[] | undefined = undefined;

export function frameOrder(ctx: common.Context): string[] {
  if (frameOrderCache !== undefined) {
    return frameOrderCache;
  }
  let files: string[] = [];
  try {
    files = ctx.resourceManager.getRawFileListSync('collage/frame');
  } catch (e) {
    files = COLLAGE_NAMES.map((n: string) => `${n}.webp`);
  }
  files.sort((a: string, b: string) => a < b ? -1 : (a > b ? 1 : 0));
  frameOrderCache = files.map((f: string) => f.lastIndexOf('.') > 0 ? f.substring(0, f.lastIndexOf('.')) : f)
    .filter((n: string) => funs.has(n));
  return frameOrderCache;
}

// the item count of each layout (built once) for the type selection
const countCache: Map<string, number> = new Map();

export function layoutItemCount(name: string): number {
  const c = countCache.get(name);
  if (c !== undefined) {
    return c;
  }
  const l = createCollageLayout(name);
  const n = l !== undefined ? l.photoItemList.length : -1;
  countCache.set(name, n);
  return n;
}
