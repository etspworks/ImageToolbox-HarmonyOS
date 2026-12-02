// Code Preview highlighting: port of the source's CodePreviewTheme (highlight.js CSS themes from
// rawfile/code-preview/themes, the same files as the source's assets, with resolveCssValues) and a highlighter that
// emits highlight.js scopes. The source runs highlight.js (dev.hossain.highlight HighlightEngine); HarmonyOS has
// no bundled highlight.js, so the grammar below is a hand-made tokenizer producing the same scope names
// (keyword, string, number, comment, title.function_, title.class_, meta, ...) for the bundled languages.
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';

const THEMES_PATH = 'code-preview/themes';
const THEME_SUFFIX = '.min.css';

function ctx(): common.UIAbilityContext | undefined {
  return AppStorage.get<common.UIAbilityContext>('abilityContext');
}

function readRaw(path: string): string {
  const c = ctx();
  if (!c) {
    return '';
  }
  try {
    return util.TextDecoder.create('utf-8').decodeToString(c.resourceManager.getRawFileContentSync(path));
  } catch (e) {
    return '';
  }
}

function rawList(path: string): string[] {
  const c = ctx();
  if (!c) {
    return [];
  }
  try {
    return c.resourceManager.getRawFileListSync(path);
  } catch (e) {
    return [];
  }
}

// ------------------------------------------------------------------ CSS

const NAMED_COLORS: Map<string, number> = new Map<string, number>([
  ['black', 0xFF000000], ['white', 0xFFFFFFFF], ['red', 0xFFFF0000], ['green', 0xFF008000], ['blue', 0xFF0000FF],
  ['navy', 0xFF000080], ['maroon', 0xFF800000], ['purple', 0xFF800080], ['teal', 0xFF008080], ['olive', 0xFF808000],
  ['gray', 0xFF808080], ['grey', 0xFF808080], ['silver', 0xFFC0C0C0], ['yellow', 0xFFFFFF00], ['lime', 0xFF00FF00],
  ['aqua', 0xFF00FFFF], ['cyan', 0xFF00FFFF], ['fuchsia', 0xFFFF00FF], ['magenta', 0xFFFF00FF],
  ['orange', 0xFFFFA500], ['brown', 0xFFA52A2A], ['pink', 0xFFFFC0CB], ['gold', 0xFFFFD700],
  ['darkgreen', 0xFF006400], ['darkblue', 0xFF00008B], ['darkred', 0xFF8B0000], ['darkgray', 0xFFA9A9A9],
  ['darkgrey', 0xFFA9A9A9], ['lightgray', 0xFFD3D3D3], ['lightgrey', 0xFFD3D3D3], ['dimgray', 0xFF696969],
  ['darkorange', 0xFFFF8C00], ['darkviolet', 0xFF9400D3], ['darkcyan', 0xFF008B8B], ['darkmagenta', 0xFF8B008B],
  ['darkslategray', 0xFF2F4F4F], ['darkslategrey', 0xFF2F4F4F], ['slategray', 0xFF708090],
  ['steelblue', 0xFF4682B4], ['royalblue', 0xFF4169E1], ['crimson', 0xFFDC143C], ['firebrick', 0xFFB22222],
  ['forestgreen', 0xFF228B22], ['seagreen', 0xFF2E8B57], ['indigo', 0xFF4B0082], ['violet', 0xFFEE82EE],
  ['orchid', 0xFFDA70D6], ['salmon', 0xFFFA8072], ['coral', 0xFFFF7F50], ['tomato', 0xFFFF6347],
  ['khaki', 0xFFF0E68C], ['wheat', 0xFFF5DEB3], ['tan', 0xFFD2B48C], ['chocolate', 0xFFD2691E],
  ['sienna', 0xFFA0522D], ['peru', 0xFFCD853F], ['beige', 0xFFF5F5DC], ['ivory', 0xFFFFFFF0],
  ['lavender', 0xFFE6E6FA], ['plum', 0xFFDDA0DD], ['thistle', 0xFFD8BFD8], ['turquoise', 0xFF40E0D0],
  ['skyblue', 0xFF87CEEB], ['lightblue', 0xFFADD8E6], ['deepskyblue', 0xFF00BFFF], ['dodgerblue', 0xFF1E90FF],
  ['cornflowerblue', 0xFF6495ED], ['midnightblue', 0xFF191970], ['limegreen', 0xFF32CD32],
  ['yellowgreen', 0xFF9ACD32], ['olivedrab', 0xFF6B8E23], ['darkolivegreen', 0xFF556B2F],
  ['goldenrod', 0xFFDAA520], ['darkgoldenrod', 0xFFB8860B], ['rosybrown', 0xFFBC8F8F],
  ['indianred', 0xFFCD5C5C], ['hotpink', 0xFFFF69B4], ['deeppink', 0xFFFF1493], ['mediumvioletred', 0xFFC71585],
  ['palevioletred', 0xFFDB7093], ['lightgreen', 0xFF90EE90], ['palegreen', 0xFF98FB98],
  ['springgreen', 0xFF00FF7F], ['aquamarine', 0xFF7FFFD4], ['cadetblue', 0xFF5F9EA0],
  ['lightslategray', 0xFF778899], ['gainsboro', 0xFFDCDCDC], ['whitesmoke', 0xFFF5F5F5],
  ['snow', 0xFFFFFAFA], ['linen', 0xFFFAF0E6], ['mintcream', 0xFFF5FFFA], ['azure', 0xFFF0FFFF],
  ['aliceblue', 0xFFF0F8FF], ['ghostwhite', 0xFFF8F8FF], ['honeydew', 0xFFF0FFF0], ['seashell', 0xFFFFF5EE],
  ['oldlace', 0xFFFDF5E6], ['floralwhite', 0xFFFFFAF0], ['cornsilk', 0xFFFFF8DC], ['lemonchiffon', 0xFFFFFACD],
  ['lightyellow', 0xFFFFFFE0], ['moccasin', 0xFFFFE4B5], ['navajowhite', 0xFFFFDEAD], ['peachpuff', 0xFFFFDAB9],
  ['mistyrose', 0xFFFFE4E1], ['lavenderblush', 0xFFFFF0F5], ['antiquewhite', 0xFFFAEBD7], ['bisque', 0xFFFFE4C4],
  ['blanchedalmond', 0xFFFFEBCD], ['papayawhip', 0xFFFFEFD5], ['burlywood', 0xFFDEB887],
  ['sandybrown', 0xFFF4A460], ['lightsalmon', 0xFFFFA07A], ['darksalmon', 0xFFE9967A],
  ['lightcoral', 0xFFF08080], ['orangered', 0xFFFF4500], ['mediumseagreen', 0xFF3CB371],
  ['darkseagreen', 0xFF8FBC8F], ['lightseagreen', 0xFF20B2AA], ['mediumaquamarine', 0xFF66CDAA],
  ['mediumturquoise', 0xFF48D1CC], ['darkturquoise', 0xFF00CED1], ['powderblue', 0xFFB0E0E6],
  ['lightsteelblue', 0xFFB0C4DE], ['mediumblue', 0xFF0000CD], ['slateblue', 0xFF6A5ACD],
  ['mediumslateblue', 0xFF7B68EE], ['darkslateblue', 0xFF483D8B], ['mediumpurple', 0xFF9370DB],
  ['blueviolet', 0xFF8A2BE2], ['darkorchid', 0xFF9932CC], ['mediumorchid', 0xFFBA55D3],
  ['lawngreen', 0xFF7CFC00], ['chartreuse', 0xFF7FFF00], ['greenyellow', 0xFFADFF2F],
  ['darkkhaki', 0xFFBDB76B], ['palegoldenrod', 0xFFEEE8AA], ['lightgoldenrodyellow', 0xFFFAFAD2],
  ['saddlebrown', 0xFF8B4513], ['lightcyan', 0xFFE0FFFF], ['paleturquoise', 0xFFAFEEEE],
  ['lightpink', 0xFFFFB6C1], ['transparent', 0x00000000]
]);

function clamp255(v: number): number {
  return Math.max(0, Math.min(255, Math.round(v)));
}

export function parseCssColor(raw: string): number | undefined {
  const v = raw.trim().toLowerCase().replace(/\s*!important$/, '');
  if (v.startsWith('#')) {
    let h = v.substring(1);
    if (!/^[0-9a-f]+$/.test(h)) {
      return undefined;
    }
    if (h.length === 3 || h.length === 4) {
      h = h.split('').map((c: string) => c + c).join('');
    }
    if (h.length === 6) {
      return (0xFF000000 | parseInt(h, 16)) >>> 0;
    }
    if (h.length === 8) {
      // CSS #RRGGBBAA
      const rgb = parseInt(h.substring(0, 6), 16);
      const a = parseInt(h.substring(6), 16);
      return ((a << 24) | rgb) >>> 0;
    }
    return undefined;
  }
  const m = /^rgba?\(([^)]*)\)$/.exec(v);
  if (m) {
    const parts = m[1].split(/[\s,\/]+/).filter((s: string) => s.length > 0);
    if (parts.length < 3) {
      return undefined;
    }
    const ch = (s: string): number => s.endsWith('%') ? parseFloat(s) * 2.55 : parseFloat(s);
    let a = 255;
    if (parts.length > 3) {
      a = parts[3].endsWith('%') ? parseFloat(parts[3]) * 2.55 : parseFloat(parts[3]) * 255;
    }
    return ((clamp255(a) << 24) | (clamp255(ch(parts[0])) << 16) | (clamp255(ch(parts[1])) << 8) |
      clamp255(ch(parts[2]))) >>> 0;
  }
  return NAMED_COLORS.get(v);
}

// resolveCssValues: CSS variables replaced, `background: <anything>` reduced to its last hex colour
function resolveCssValues(css: string): string {
  const vars = new Map<string, string>();
  const decl = /(--[\w-]+)\s*:\s*([^;}]+)/g;
  let m: RegExpExecArray | null = decl.exec(css);
  while (m !== null) {
    vars.set(m[1], m[2].trim());
    m = decl.exec(css);
  }
  const withVars = css.replace(/var\((--[\w-]+)\)/g, (all: string, name: string) => vars.get(name) ?? all);
  return withVars.replace(/background\s*:\s*([^;}]+)/g, (all: string, value: string) => {
    const hexes = value.match(/#[\da-fA-F]{3,8}\b/g);
    return hexes && hexes.length > 0 ? `background:${hexes[hexes.length - 1]}` : all;
  });
}

class CssRule {
  // descendant chain: each compound is a list of classes
  chain: string[][] = [];
  specificity: number = 0;
  order: number = 0;
  color: number | undefined = undefined;
  bold: boolean | undefined = undefined;
  italic: boolean | undefined = undefined;
}

export class HlStyle {
  color: number;
  bold: boolean;
  italic: boolean;

  constructor(color: number, bold: boolean, italic: boolean) {
    this.color = color;
    this.bold = bold;
    this.italic = italic;
  }
}

// HighlightTheme.fromCss: the .hljs colours and the token rules
export class HighlightTheme {
  name: string;
  defaultTextColor: number = 0xFF000000;
  backgroundColor: number = 0xFFFFFFFF;
  private rules: CssRule[] = [];
  private cache: Map<string, HlStyle> = new Map<string, HlStyle>();

  constructor(name: string, cssText: string) {
    this.name = name;
    this.parse(resolveCssValues(cssText));
  }

  private parse(css: string): void {
    const text = css.replace(/\/\*[\s\S]*?\*\//g, '');
    // drop @media / @supports blocks' wrappers but keep plain rules
    const ruleRe = /([^{}@]+)\{([^{}]*)\}/g;
    let m: RegExpExecArray | null = ruleRe.exec(text);
    let order = 0;
    while (m !== null) {
      const selectors = m[1].split(',').map((s: string) => s.trim()).filter((s: string) => s.length > 0);
      const body = m[2];
      let color: number | undefined = undefined;
      let bg: number | undefined = undefined;
      let bold: boolean | undefined = undefined;
      let italic: boolean | undefined = undefined;
      body.split(';').forEach((d: string) => {
        const idx = d.indexOf(':');
        if (idx < 0) {
          return;
        }
        const prop = d.substring(0, idx).trim().toLowerCase();
        const value = d.substring(idx + 1).trim();
        if (prop === 'color') {
          color = parseCssColor(value) ?? color;
        } else if (prop === 'background' || prop === 'background-color') {
          bg = parseCssColor(value) ?? bg;
        } else if (prop === 'font-weight') {
          bold = value === 'bold' || value === 'bolder' || parseInt(value) >= 600;
        } else if (prop === 'font-style') {
          italic = value === 'italic' || value === 'oblique';
        }
      });
      for (const sel of selectors) {
        if (sel.indexOf(':') >= 0) {
          continue;
        }
        if (sel === '.hljs') {
          if (color !== undefined) {
            this.defaultTextColor = color;
          }
          if (bg !== undefined) {
            this.backgroundColor = bg;
          }
          continue;
        }
        const parts = sel.split(/\s+/);
        // HighlightTheme.fromCss reads plain class selectors only (`.hljs-function .hljs-title` is ignored: the
        // original shows Kotlin function names in the `.hljs-title` colour)
        if (parts.length !== 1) {
          continue;
        }
        const chain: string[][] = [];
        let ok = true;
        let spec = 0;
        for (const p of parts) {
          if (!p.startsWith('.')) {
            ok = false;
            break;
          }
          const classes = p.substring(1).split('.');
          spec += classes.length;
          chain.push(classes);
        }
        if (!ok || chain.length === 0) {
          continue;
        }
        const r = new CssRule();
        r.chain = chain;
        r.specificity = spec;
        r.order = order++;
        r.color = color;
        r.bold = bold;
        r.italic = italic;
        this.rules.push(r);
      }
      m = ruleRe.exec(text);
    }
  }

  // elements: the token's ancestors (outermost first), each a scope such as 'function' or 'title.function_'
  style(elements: string[]): HlStyle {
    const key = elements.join('>');
    const hit = this.cache.get(key);
    if (hit) {
      return hit;
    }
    const classes: string[][] = [['hljs']].concat(elements.map((e: string) => {
      const p = e.split('.');
      return ['hljs-' + p[0]].concat(p.slice(1));
    }));
    let color: number = this.defaultTextColor;
    let colorSpec = -1;
    let colorOrder = -1;
    let bold = false;
    let boldSpec = -1;
    let boldOrder = -1;
    let italic = false;
    let italicSpec = -1;
    let italicOrder = -1;
    // rules can match the leaf or any ancestor (inheritance): the deepest matching element wins first
    for (let depth = classes.length - 1; depth >= 1; depth--) {
      let found = false;
      for (const r of this.rules) {
        if (!matches(r.chain, classes, depth)) {
          continue;
        }
        const better = (spec: number, ord: number): boolean => r.specificity > spec ||
          (r.specificity === spec && r.order > ord);
        if (r.color !== undefined && (colorSpec < 0 || better(colorSpec, colorOrder))) {
          color = r.color;
          colorSpec = r.specificity;
          colorOrder = r.order;
          found = true;
        }
        if (r.bold !== undefined && (boldSpec < 0 || better(boldSpec, boldOrder))) {
          bold = r.bold;
          boldSpec = r.specificity;
          boldOrder = r.order;
        }
        if (r.italic !== undefined && (italicSpec < 0 || better(italicSpec, italicOrder))) {
          italic = r.italic;
          italicSpec = r.specificity;
          italicOrder = r.order;
        }
      }
      if (found || colorSpec >= 0) {
        break;
      }
    }
    const s = new HlStyle(color, bold, italic);
    this.cache.set(key, s);
    return s;
  }
}

function hasAll(element: string[], needed: string[]): boolean {
  for (const c of needed) {
    if (element.indexOf(c) < 0) {
      return false;
    }
  }
  return true;
}

// descendant selector match with the last compound on element `depth`
function matches(chain: string[][], elements: string[][], depth: number): boolean {
  if (!hasAll(elements[depth], chain[chain.length - 1])) {
    return false;
  }
  let ci = chain.length - 2;
  let ei = depth - 1;
  while (ci >= 0 && ei >= 0) {
    if (hasAll(elements[ei], chain[ci])) {
      ci--;
    }
    ei--;
  }
  return ci < 0;
}

// ------------------------------------------------------------------ themes

const THEME_WORDS: Map<string, string> = new Map<string, string>([
  ['1c', '1C'], ['a11y', 'A11y'], ['androidstudio', 'Android Studio'], ['codepen', 'CodePen'], ['github', 'GitHub'],
  ['gml', 'GML'], ['googlecode', 'Google Code'], ['ia', 'iA'], ['ir', 'IR'], ['isbl', 'ISBL'], ['nnfx', 'NNFX'],
  ['oceanicnext', 'Oceanic Next'], ['papercolor', 'PaperColor'], ['phd', 'PhD'], ['qtcreator', 'Qt Creator'],
  ['ros', 'Rosé'], ['rose', 'Rosé'], ['stackoverflow', 'Stack Overflow'], ['ui', 'UI'], ['vs', 'VS'],
  ['vs2015', 'VS 2015'], ['xcode', 'Xcode'], ['xt256', 'XT 256']
]);

function themeTitle(assetName: string): string {
  const i = assetName.indexOf('/');
  const name = i >= 0 ? assetName.substring(i + 1) : assetName;
  return name.split('-').map((w: string) => THEME_WORDS.get(w) ?? (w.length > 0 ?
    w.charAt(0).toUpperCase() + w.substring(1) : w)).join(' ');
}

export class CodePreviewTheme {
  assetName: string;
  title: string;
  private resolved: HighlightTheme | undefined = undefined;

  constructor(assetName: string) {
    this.assetName = assetName;
    this.title = themeTitle(assetName);
  }

  highlightTheme(): HighlightTheme {
    if (!this.resolved) {
      this.resolved = new HighlightTheme(this.assetName, readRaw(`${THEMES_PATH}/${this.assetName}${THEME_SUFFIX}`));
    }
    return this.resolved;
  }
}

const THEME_CACHE: Map<string, CodePreviewTheme> = new Map<string, CodePreviewTheme>();

export function codeTheme(assetName: string): CodePreviewTheme {
  let t = THEME_CACHE.get(assetName);
  if (!t) {
    t = new CodePreviewTheme(assetName);
    THEME_CACHE.set(assetName, t);
  }
  return t;
}

export const THEME_DRACULA = 'base16/dracula';
export const THEME_TOMORROW = 'base16/tomorrow';
export const THEME_TOMORROW_NIGHT = 'base16/tomorrow-night';

let themeEntries: CodePreviewTheme[] = [];

// CodePreviewTheme.entries: root themes + base16 themes, distinct, sorted by asset name
export function codeThemes(): CodePreviewTheme[] {
  if (themeEntries.length > 0) {
    return themeEntries;
  }
  const names: string[] = [];
  rawList(THEMES_PATH).filter((f: string) => f.endsWith(THEME_SUFFIX))
    .forEach((f: string) => names.push(f.substring(0, f.length - THEME_SUFFIX.length)));
  rawList(`${THEMES_PATH}/base16`).filter((f: string) => f.endsWith(THEME_SUFFIX))
    .forEach((f: string) => names.push('base16/' + f.substring(0, f.length - THEME_SUFFIX.length)));
  const distinct = Array.from(new Set<string>(names));
  distinct.sort((a: string, b: string) => a < b ? -1 : (a > b ? 1 : 0));
  themeEntries = distinct.map((n: string) => codeTheme(n));
  return themeEntries;
}

// ------------------------------------------------------------------ languages

const POPULAR_KEYS: string[] = ['kotlin', 'java', 'javascript', 'typescript', 'python', 'rust', 'go', 'swift', 'dart',
  'c', 'cpp', 'csharp', 'json', 'xml', 'css', 'bash', 'sql', 'yaml', 'markdown'];

const BUNDLED_KEYS: string[] = ['1c', 'abnf', 'accesslog', 'actionscript', 'ada', 'angelscript', 'apache',
  'applescript', 'arcade', 'arduino', 'armasm', 'xml', 'asciidoc', 'aspectj', 'autohotkey', 'autoit', 'avrasm', 'awk',
  'axapta', 'bash', 'basic', 'bnf', 'brainfuck', 'c', 'cal', 'capnproto', 'ceylon', 'clean', 'clojure',
  'clojure-repl', 'cmake', 'coffeescript', 'coq', 'cos', 'cpp', 'crmsh', 'crystal', 'csharp', 'csp', 'css', 'd',
  'markdown', 'dart', 'delphi', 'diff', 'django', 'dns', 'dockerfile', 'dos', 'dsconfig', 'dts', 'dust', 'ebnf',
  'elixir', 'elm', 'ruby', 'erb', 'erlang-repl', 'erlang', 'excel', 'fix', 'flix', 'fortran', 'fsharp', 'gams',
  'gauss', 'gcode', 'gherkin', 'glsl', 'gml', 'go', 'golo', 'gradle', 'graphql', 'groovy', 'haml', 'handlebars',
  'haskell', 'haxe', 'hsp', 'http', 'hy', 'inform7', 'ini', 'irpf90', 'isbl', 'java', 'javascript', 'jboss-cli',
  'json', 'julia', 'julia-repl', 'kotlin', 'lasso', 'latex', 'ldif', 'leaf', 'less', 'lisp', 'livecodeserver',
  'livescript', 'llvm', 'lsl', 'lua', 'makefile', 'mathematica', 'matlab', 'maxima', 'mel', 'mercury', 'mipsasm',
  'mizar', 'perl', 'mojolicious', 'monkey', 'moonscript', 'n1ql', 'nestedtext', 'nginx', 'nim', 'nix', 'node-repl',
  'nsis', 'objectivec', 'ocaml', 'openscad', 'oxygene', 'parser3', 'pf', 'pgsql', 'php', 'php-template', 'plaintext',
  'pony', 'powershell', 'processing', 'profile', 'prolog', 'properties', 'protobuf', 'puppet', 'purebasic', 'python',
  'python-repl', 'q', 'qml', 'r', 'reasonml', 'rib', 'roboconf', 'routeros', 'rsl', 'ruleslanguage', 'rust', 'sas',
  'scala', 'scheme', 'scilab', 'scss', 'shell', 'smali', 'smalltalk', 'sml', 'sqf', 'sql', 'stan', 'stata', 'step21',
  'stylus', 'subunit', 'swift', 'taggerscript', 'yaml', 'tap', 'tcl', 'thrift', 'tp', 'twig', 'typescript', 'vala',
  'vbnet', 'vbscript', 'vbscript-html', 'verilog', 'vhdl', 'vim', 'wasm', 'wren', 'x86asm', 'xl', 'xquery', 'zephir'];

const DISPLAY_NAMES: Map<string, string> = new Map<string, string>([
  ['1c', '1C'], ['abnf', 'ABNF'], ['accesslog', 'Access Log'], ['actionscript', 'ActionScript'],
  ['angelscript', 'AngelScript'], ['applescript', 'AppleScript'], ['armasm', 'ARM Assembly'], ['xml', 'HTML / XML'],
  ['asciidoc', 'AsciiDoc'], ['aspectj', 'AspectJ'], ['autohotkey', 'AutoHotkey'], ['autoit', 'AutoIt'],
  ['avrasm', 'AVR Assembly'], ['awk', 'AWK'], ['bnf', 'BNF'], ['capnproto', 'Cap’n Proto'],
  ['clojure-repl', 'Clojure REPL'], ['cmake', 'CMake'], ['coffeescript', 'CoffeeScript'], ['cpp', 'C++'],
  ['csharp', 'C#'], ['csp', 'CSP'], ['css', 'CSS'], ['d', 'D'], ['dns', 'DNS'], ['dos', 'DOS'], ['ebnf', 'EBNF'],
  ['erb', 'ERB'], ['erlang-repl', 'Erlang REPL'], ['fix', 'FIX'], ['fsharp', 'F#'], ['gams', 'GAMS'],
  ['gcode', 'G-code'], ['glsl', 'GLSL'], ['gml', 'GML'], ['graphql', 'GraphQL'], ['haml', 'HAML'], ['hsp', 'HSP'],
  ['http', 'HTTP'], ['ini', 'INI'], ['irpf90', 'IRPF90'], ['isbl', 'ISBL'], ['javascript', 'JavaScript'],
  ['jboss-cli', 'JBoss CLI'], ['json', 'JSON'], ['julia-repl', 'Julia REPL'], ['latex', 'LaTeX'], ['ldif', 'LDIF'],
  ['less', 'LESS'], ['livecodeserver', 'LiveCode Server'], ['livescript', 'LiveScript'], ['llvm', 'LLVM'],
  ['lsl', 'LSL'], ['matlab', 'MATLAB'], ['mel', 'MEL'], ['mipsasm', 'MIPS Assembly'], ['n1ql', 'N1QL'],
  ['node-repl', 'Node.js REPL'], ['nsis', 'NSIS'], ['objectivec', 'Objective-C'], ['openscad', 'OpenSCAD'],
  ['pgsql', 'PostgreSQL'], ['php', 'PHP'], ['php-template', 'PHP Template'], ['plaintext', 'Plain Text'],
  ['python-repl', 'Python REPL'], ['qml', 'QML'], ['reasonml', 'ReasonML'], ['r', 'R'], ['routeros', 'RouterOS'],
  ['sas', 'SAS'], ['scss', 'SCSS'], ['sml', 'SML'], ['sql', 'SQL'], ['step21', 'STEP Part 21'],
  ['taggerscript', 'TaggerScript'], ['typescript', 'TypeScript'], ['vbnet', 'VB.NET'], ['vbscript', 'VBScript'],
  ['vbscript-html', 'VBScript in HTML'], ['vhdl', 'VHDL'], ['wasm', 'WebAssembly'], ['x86asm', 'x86 Assembly'],
  ['yaml', 'YAML']
]);

const FILE_EXTENSIONS: Map<string, string> = new Map<string, string>([
  ['1c', 'bsl'], ['accesslog', 'log'], ['actionscript', 'as'], ['angelscript', 'as'], ['apache', 'conf'],
  ['arduino', 'ino'], ['armasm', 's'], ['xml', 'html'], ['asciidoc', 'adoc'], ['autohotkey', 'ahk'],
  ['autoit', 'au3'], ['avrasm', 'asm'], ['axapta', 'x++'], ['bash', 'sh'], ['basic', 'bas'], ['brainfuck', 'bf'],
  ['capnproto', 'capnp'], ['clean', 'dcl'], ['clojure', 'clj'], ['clojure-repl', 'clj'], ['coffeescript', 'coffee'],
  ['coq', 'v'], ['crystal', 'cr'], ['csharp', 'cs'], ['markdown', 'md'], ['delphi', 'pas'], ['django', 'html'],
  ['dns', 'zone'], ['dockerfile', 'Dockerfile'], ['dos', 'bat'], ['dsconfig', 'conf'], ['elixir', 'ex'],
  ['ruby', 'rb'], ['erlang', 'erl'], ['erlang-repl', 'erl'], ['fortran', 'f90'], ['fsharp', 'fs'], ['gams', 'gms'],
  ['gherkin', 'feature'], ['handlebars', 'hbs'], ['haskell', 'hs'], ['haxe', 'hx'], ['inform7', 'ni'],
  ['javascript', 'js'], ['julia', 'jl'], ['julia-repl', 'jl'], ['kotlin', 'kt'], ['latex', 'tex'],
  ['livecodeserver', 'lc'], ['livescript', 'ls'], ['llvm', 'll'], ['makefile', 'Makefile'], ['mathematica', 'wl'],
  ['matlab', 'm'], ['maxima', 'mac'], ['mercury', 'm'], ['mipsasm', 'asm'], ['objectivec', 'm'], ['ocaml', 'ml'],
  ['openscad', 'scad'], ['parser3', 'p'], ['pf', 'conf'], ['pgsql', 'sql'], ['plaintext', 'txt'],
  ['powershell', 'ps1'], ['processing', 'pde'], ['prolog', 'pl'], ['protobuf', 'proto'], ['puppet', 'pp'],
  ['purebasic', 'pb'], ['python', 'py'], ['python-repl', 'py'], ['reasonml', 're'], ['roboconf', 'graph'],
  ['routeros', 'rsc'], ['rust', 'rs'], ['scheme', 'scm'], ['scilab', 'sci'], ['shell', 'sh'], ['smalltalk', 'st'],
  ['stata', 'do'], ['step21', 'stp'], ['stylus', 'styl'], ['taggerscript', 'tagscript'], ['typescript', 'ts'],
  ['vbnet', 'vb'], ['vbscript', 'vbs'], ['vbscript-html', 'html'], ['verilog', 'v'], ['vhdl', 'vhd'],
  ['wasm', 'wat'], ['x86asm', 'asm'], ['xquery', 'xq'], ['zephir', 'zep']
]);

export class CodeLanguage {
  title: string;
  highlightKey: string;
  fileExtension: string;

  constructor(key: string) {
    this.highlightKey = key;
    this.title = DISPLAY_NAMES.get(key) ?? key.split('-').map((p: string) => p.length > 0 ?
      p.charAt(0).toUpperCase() + p.substring(1) : p).join(' ');
    this.fileExtension = FILE_EXTENSIONS.get(key) ?? key;
  }
}

function buildLanguages(): CodeLanguage[] {
  const res: CodeLanguage[] = [new CodeLanguage('kotlin')];
  const seen = new Set<string>(['kotlin']);
  POPULAR_KEYS.slice(1).concat(BUNDLED_KEYS).forEach((k: string) => {
    if (!seen.has(k)) {
      seen.add(k);
      res.push(new CodeLanguage(k));
    }
  });
  return res;
}

export const CODE_LANGUAGES: CodeLanguage[] = buildLanguages();

// ------------------------------------------------------------------ tokenizer

export class HlToken {
  start: number;
  end: number;
  // scopes from the outermost: e.g. ['function', 'title'] or ['string', 'subst']
  scopes: string[];

  constructor(start: number, end: number, scopes: string[]) {
    this.start = start;
    this.end = end;
    this.scopes = scopes;
  }
}

class Grammar {
  lineComments: string[] = [];
  blockComments: string[][] = [];
  quotes: string[] = ['"', '\''];
  triple: boolean = false;
  backtick: boolean = false;
  keywords: Set<string> = new Set<string>();
  literals: Set<string> = new Set<string>();
  builtIns: Set<string> = new Set<string>();
  types: Set<string> = new Set<string>();
  caseInsensitive: boolean = false;
  // the identifier after one of these is a function title (inside a `function` scope when funcScope)
  funcWords: Set<string> = new Set<string>();
  funcScope: boolean = false;
  classWords: Set<string> = new Set<string>();
  annotations: boolean = false;
  preprocessor: boolean = false;
  dollarVars: boolean = false;
  // `name(` -> title.function_ (hljs FUNCTION_CALL in js / ts / python ...)
  calls: boolean = false;
  // kotlin / dart / swift style string templates
  templates: boolean = false;
  charLiteralQuote: boolean = false;
  mode: string = 'code';
}

function words(s: string): Set<string> {
  return new Set<string>(s.split(/\s+/).filter((w: string) => w.length > 0));
}

const C_LITERALS = 'true false null';
const GENERIC_KEYWORDS = 'if else for while do return break continue switch case default function class def var let ' +
  'const new import export from module package public private protected static void int float double char bool ' +
  'boolean string struct enum try catch finally throw throws end begin then elif fi in is and or not lambda yield ' +
  'with as goto sub proc procedure program type interface extends implements this self super';

function grammarFor(lang: string): Grammar {
  const g = new Grammar();
  const cLike = (): void => {
    g.lineComments = ['//'];
    g.blockComments = [['/*', '*/']];
  };
  switch (lang) {
    case 'kotlin':
      cLike();
      g.keywords = words('abstract as val var vararg get set class object open private protected public noinline ' +
        'crossinline dynamic final enum if else do while for when throw try catch finally import package is in fun ' +
        'override companion reified inline lateinit init interface annotation data sealed internal infix operator ' +
        'out by constructor super tailrec where const inner suspend typealias external expect actual break ' +
        'continue return this');
      g.builtIns = words('Byte Short Char Int Long Boolean Float Double Void Unit Nothing');
      g.literals = words(C_LITERALS);
      g.funcWords = words('fun');
      g.funcScope = true;
      g.classWords = words('class interface trait object');
      g.annotations = true;
      g.triple = true;
      g.templates = true;
      g.charLiteralQuote = true;
      break;
    case 'java':
    case 'aspectj':
    case 'processing':
    case 'groovy':
    case 'gradle':
    case 'ceylon':
    case 'golo':
      cLike();
      g.keywords = words('synchronized abstract private var static if const for while strictfp finally protected ' +
        'import native final void enum else break transient catch instanceof volatile case assert package default ' +
        'public try switch continue throws protected public private module requires exports do sealed yield ' +
        'permits goto when record extends implements new throw return class interface this super def');
      g.types = words('char boolean long float int byte short double');
      g.literals = words('false true null');
      g.classWords = words('class interface enum record');
      g.annotations = true;
      g.triple = lang === 'groovy' || lang === 'gradle';
      g.charLiteralQuote = lang === 'java';
      break;
    case 'javascript':
    case 'typescript':
    case 'node-repl':
    case 'coffeescript':
    case 'livescript':
    case 'actionscript':
    case 'qml':
    case 'arcade':
      cLike();
      g.keywords = words('as in of if for while finally var new function do return void else break catch ' +
        'instanceof with throw case default try switch continue typeof delete let yield const class debugger ' +
        'async await static import from export extends get set super this' +
        (lang === 'typescript' ? ' type namespace interface public private protected implements declare abstract ' +
          'readonly enum override satisfies keyof infer is asserts unique' : ''));
      g.literals = words('true false null undefined NaN Infinity');
      g.builtIns = words('setInterval setTimeout clearInterval clearTimeout require exports eval isFinite isNaN ' +
        'parseFloat parseInt decodeURI decodeURIComponent encodeURI encodeURIComponent escape unescape Object ' +
        'Function Boolean Symbol Math Date Number BigInt String RegExp Array Float32Array Float64Array Int8Array ' +
        'Uint8Array Uint8ClampedArray Int16Array Int32Array Uint16Array Uint32Array BigInt64Array BigUint64Array ' +
        'Set Map WeakSet WeakMap ArrayBuffer SharedArrayBuffer Atomics DataView JSON Promise Generator ' +
        'GeneratorFunction AsyncFunction Reflect Proxy Intl WebAssembly Error EvalError InternalError RangeError ' +
        'ReferenceError SyntaxError TypeError URIError console window document localStorage sessionStorage module ' +
        'global' + (lang === 'typescript' ? ' any void number boolean string object never symbol bigint unknown' : ''));
      g.funcWords = words('function');
      g.classWords = words('class interface enum');
      g.calls = true;
      g.backtick = true;
      g.annotations = lang === 'typescript';
      if (lang === 'coffeescript' || lang === 'livescript') {
        g.lineComments = ['#'];
        g.blockComments = [['###', '###']];
      }
      break;
    case 'python':
    case 'python-repl':
    case 'hy':
      g.lineComments = ['#'];
      g.keywords = words('and as assert async await break case class continue def del elif else except finally ' +
        'for from global if import in is lambda match nonlocal not or pass raise return try while with yield');
      g.builtIns = words('__import__ abs all any ascii bin bool breakpoint bytearray bytes callable chr classmethod ' +
        'compile complex delattr dict dir divmod enumerate eval exec filter float format frozenset getattr globals ' +
        'hasattr hash help hex id input int isinstance issubclass iter len list locals map max memoryview min next ' +
        'object oct open ord pow print property range repr reversed round set setattr slice sorted staticmethod str ' +
        'sum super tuple type vars zip');
      g.literals = words('__debug__ Ellipsis False None NotImplemented True');
      g.types = words('Any Callable Coroutine Dict List Literal Generic Optional Sequence Set Tuple Type Union');
      g.funcWords = words('def');
      g.classWords = words('class');
      g.triple = true;
      g.annotations = true;
      g.calls = false;
      break;
    case 'rust':
      cLike();
      g.keywords = words('abstract as async await become box break const continue crate do dyn else enum extern ' +
        'false final fn for if impl in let loop macro match mod move mut override priv pub ref return self Self ' +
        'static struct super trait true try type typeof unsafe unsized use virtual where while yield');
      g.literals = words('true false Some None Ok Err');
      g.types = words('i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 str char bool Box Option ' +
        'Result String Vec');
      g.builtIns = words('drop Copy Send Sized Sync Drop Fn FnMut FnOnce ToOwned Clone Debug PartialEq PartialOrd ' +
        'Eq Ord AsRef AsMut Into From Default Iterator Extend IntoIterator DoubleEndedIterator ExactSizeIterator ' +
        'SliceConcatExt ToString assert! assert_eq! bitflags! bytes! cfg! col! concat! concat_idents! debug_assert! ' +
        'debug_assert_eq! env! eprintln! panic! file! format! format_args! include_bytes! include_str! line! ' +
        'local_data_key! module_path! option_env! print! println! select! stringify! try! unimplemented! ' +
        'unreachable! vec! write! writeln! macro_rules! assert_ne! debug_assert_ne!');
      g.funcWords = words('fn');
      g.classWords = words('struct enum trait impl union type');
      g.calls = true;
      break;
    case 'go':
      cLike();
      g.keywords = words('break case chan const continue default defer else fallthrough for func go goto if ' +
        'import interface map package range return select struct switch type var');
      g.types = words('bool byte complex64 complex128 error float32 float64 int8 int16 int32 int64 string uint8 ' +
        'uint16 uint32 uint64 int uint uintptr rune');
      g.literals = words('true false iota nil');
      g.builtIns = words('append cap close complex copy imag len make new panic print println real recover delete');
      g.funcWords = words('func');
      g.backtick = true;
      break;
    case 'swift':
      cLike();
      g.keywords = words('actor any associatedtype async await as break case catch class continue convenience ' +
        'default defer deinit didSet distributed do dynamic else enum extension fallthrough fileprivate final for ' +
        'func get guard if import indirect infix init inout internal in is isolated lazy let mutating nonisolated ' +
        'open operator optional override postfix precedencegroup prefix private protocol public repeat required ' +
        'rethrows return set some static struct subscript super switch throws throw try typealias unowned var weak ' +
        'where while willSet self Self');
      g.literals = words('false nil true');
      g.builtIns = words('abs all any assert assertionFailure debugPrint dump fatalError getVaList ' +
        'isKnownUniquelyReferenced max min numericCast pointwiseMax pointwiseMin precondition preconditionFailure ' +
        'print readLine repeatElement sequence stride swap swift_unboxFromSwiftValueWithType transcode type ' +
        'unsafeBitCast unsafeDowncast withExtendedLifetime withUnsafeMutablePointer withUnsafePointer ' +
        'withVaList withoutActuallyEscaping zip');
      g.funcWords = words('func');
      g.classWords = words('class struct protocol enum extension actor');
      g.annotations = true;
      g.triple = true;
      break;
    case 'dart':
      cLike();
      g.keywords = words('abstract as assert async await base break case catch class const continue covariant ' +
        'default deferred do dynamic else enum export extends extension external factory false final finally for ' +
        'Function get hide if implements import in interface is late library mixin new null on operator part ' +
        'required rethrow return sealed set show static super switch sync this throw true try typedef var void ' +
        'when while with yield');
      g.builtIns = words('Comparable DateTime Duration Function Iterable Iterator List Map Match Object Pattern ' +
        'RegExp Set Stopwatch String StringBuffer StringSink Symbol Type Uri bool double int num Element ' +
        'ElementList print');
      g.literals = words('true false null');
      g.classWords = words('class mixin enum extension');
      g.annotations = true;
      g.triple = true;
      g.templates = true;
      break;
    case 'c':
    case 'cpp':
    case 'arduino':
    case 'objectivec':
    case 'glsl':
    case 'hsp':
    case 'lsl':
    case 'stan':
    case 'rsl':
    case 'cos':
    case 'axapta':
    case 'vala':
    case 'zephir':
    case 'pony':
    case 'wren':
    case 'd':
    case 'haxe':
    case 'protobuf':
    case 'thrift':
    case 'capnproto':
    case 'angelscript':
    case 'sqf':
    case 'gml':
    case 'monkey':
    case 'openscad':
    case 'flix':
    case 'leaf':
    case 'mel':
    case 'dts':
    case 'csp':
    case 'n1ql':
    case 'graphql':
    case 'scala':
    case 'reasonml':
      cLike();
      g.keywords = words('asm auto break case const continue default do else enum extern for fortran goto if ' +
        'inline register restrict return sizeof static struct switch typedef union volatile while _Alignas ' +
        '_Alignof _Atomic _Generic _Noreturn _Static_assert _Thread_local alignas alignof noreturn static_assert ' +
        'thread_local class namespace template typename public private protected virtual override final new ' +
        'delete this using try catch throw operator friend explicit mutable constexpr decltype noexcept nullptr ' +
        'concept requires co_await co_return co_yield import export module interface implementation def val var ' +
        'object trait extends with match case sealed lazy implicit package fn let mut in uniform varying ' +
        'attribute layout precision highp mediump lowp message service rpc returns option required optional ' +
        'repeated');
      g.types = words('float double signed unsigned int short long char void _Bool _Complex _Imaginary ' +
        '_Decimal32 _Decimal64 _Decimal128 const static complex bool imaginary auto wchar_t char8_t char16_t ' +
        'char32_t size_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t string vec2 vec3 vec4 ' +
        'mat2 mat3 mat4 sampler2D id BOOL NSString NSInteger String Int Unit Boolean');
      g.literals = words('true false NULL nullptr null YES NO nil EOF');
      g.builtIns = words('std string wstring cin cout cerr clog stdin stdout stderr stringstream istringstream ' +
        'ostringstream vector map set unordered_map unordered_set list deque array printf scanf malloc free ' +
        'memcpy memset strlen strcmp abort exit abs sqrt pow sin cos tan fopen fclose fprintf sprintf puts ' +
        'NSLog main');
      g.preprocessor = lang !== 'scala' && lang !== 'graphql' && lang !== 'reasonml';
      g.classWords = words('class struct union enum interface protocol trait object message service namespace');
      g.charLiteralQuote = true;
      g.annotations = lang === 'objectivec' || lang === 'scala';
      g.triple = lang === 'scala';
      break;
    case 'csharp':
    case 'fsharp':
    case 'vbnet':
    case 'oxygene':
    case 'delphi':
      cLike();
      g.keywords = words('abstract as base break case catch checked const continue default delegate do else ' +
        'event explicit extern finally fixed for foreach goto if implicit in interface internal is lock namespace ' +
        'new operator out override params private protected public readonly record ref return scoped sealed ' +
        'sizeof stackalloc static struct switch this throw try typeof unchecked unsafe using virtual void ' +
        'volatile while add alias and ascending async await by descending dynamic equals file from get global ' +
        'group init into join let nameof not notnull on or orderby partial remove required select set unmanaged ' +
        'value var when where with yield class enum');
      g.types = words('bool byte char decimal delegate double dynamic enum float int long nint nuint object sbyte ' +
        'short string ulong uint ushort');
      g.literals = words('default false null true');
      g.classWords = words('class interface struct enum record namespace');
      g.preprocessor = lang === 'csharp';
      g.annotations = false;
      g.charLiteralQuote = true;
      if (lang === 'fsharp') {
        g.blockComments = [['(*', '*)']];
      }
      if (lang === 'vbnet') {
        g.lineComments = ['\''];
        g.blockComments = [];
        g.quotes = ['"'];
        g.caseInsensitive = true;
      }
      if (lang === 'delphi' || lang === 'oxygene') {
        g.blockComments = [['{', '}'], ['(*', '*)']];
        g.quotes = ['\''];
        g.caseInsensitive = true;
      }
      break;
    case 'php':
    case 'php-template':
      cLike();
      g.lineComments = ['//', '#'];
      g.keywords = words('__CLASS__ __DIR__ __FILE__ __FUNCTION__ __COMPILER_HALT_OFFSET__ __LINE__ __METHOD__ ' +
        '__NAMESPACE__ __TRAIT__ die echo exit include include_once print require require_once array abstract ' +
        'and as binary break case catch class clone const continue declare default do double else elseif empty ' +
        'enddeclare endfor endforeach endif endswitch endwhile enum eval extends final finally fn for foreach from ' +
        'global goto if implements instanceof insteadof isset list match new or parent private protected public ' +
        'readonly return switch throw trait try unset use var void while xor yield static self function ' +
        'namespace interface');
      g.literals = words('false FALSE null NULL true TRUE');
      g.builtIns = words('Error|0 Exception ArrayAccess Closure Generator Iterator IteratorAggregate Serializable ' +
        'Stringable Throwable Traversable stdClass');
      g.funcWords = words('function fn');
      g.funcScope = true;
      g.classWords = words('class interface trait enum');
      g.dollarVars = true;
      break;
    case 'ruby':
    case 'erb':
    case 'crystal':
      g.lineComments = ['#'];
      g.blockComments = [['=begin', '=end']];
      g.keywords = words('and then defined module in return redo if BEGIN retry end for self when next until do ' +
        'begin unless END rescue else break undef not super class case require yield alias while ensure elsif or ' +
        'include attr_reader attr_writer attr_accessor __FILE__ def private protected public raise loop lambda');
      g.literals = words('true false nil');
      g.builtIns = words('proc lambda attr_accessor attr_reader attr_writer define_method private_constant ' +
        'module_function puts print p require require_relative');
      g.funcWords = words('def');
      g.funcScope = true;
      g.classWords = words('class module');
      g.dollarVars = false;
      break;
    case 'bash':
    case 'shell':
    case 'zsh':
    case 'dockerfile':
    case 'makefile':
    case 'cmake':
    case 'nginx':
    case 'apache':
    case 'powershell':
    case 'perl':
    case 'mojolicious':
    case 'tcl':
    case 'r':
    case 'julia':
    case 'julia-repl':
    case 'elixir':
    case 'nim':
    case 'nix':
    case 'puppet':
    case 'awk':
    case 'crmsh':
    case 'dsconfig':
    case 'routeros':
    case 'pf':
    case 'profile':
    case 'roboconf':
    case 'stylus':
    case 'moonscript':
    case 'gams':
    case 'q':
    case 'stata':
    case 'sas':
    case 'gherkin':
    case 'nestedtext':
    case 'subunit':
    case 'tap':
    case 'jboss-cli':
    case 'autohotkey':
    case 'autoit':
    case 'nsis':
    case 'irpf90':
    case 'fortran':
    case 'livecodeserver':
    case 'parser3':
    case 'smali':
    case 'vim':
    case 'rib':
    case 'mizar':
    case 'inform7':
    case 'mercury':
    case 'gauss':
    case 'scilab':
    case 'maxima':
    case 'mathematica':
    case 'coq':
    case 'wasm':
    case 'llvm':
      g.lineComments = lang === 'vim' ? ['"'] : (lang === 'autohotkey' || lang === 'autoit' || lang === 'nsis' ||
        lang === 'routeros' || lang === 'smali' || lang === 'llvm' || lang === 'wasm' ? [';'] :
        (lang === 'fortran' || lang === 'irpf90' ? ['!'] : (lang === 'stata' ? ['//', '*'] : ['#'])));
      g.keywords = words('if then else elif fi case esac for select while until do done in function time ' +
        'coproc return break continue local export readonly declare typeset unset shift exit eval exec source set ' +
        'trap alias unalias read echo printf cd pwd test let def end defmodule defp do when cond unless proc ' +
        'foreach param begin process my our sub use package require library module import from FROM RUN CMD ' +
        'LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL server ' +
        'location listen root include try catch finally throw fn func let var const type proc iterator macro ' +
        'template method subroutine program call integer real logical character');
      g.literals = words('true false TRUE FALSE NULL NA Inf NaN nil yes no on off null $true $false $null');
      g.builtIns = words('cat cp ls mkdir rm mv grep sed awk curl wget chmod chown sudo apt brew git docker npm ' +
        'pip python node print println paste c list vector length message');
      g.dollarVars = true;
      g.funcWords = words('function def defp sub proc func fn');
      break;
    case 'sql':
    case 'pgsql':
    case 'lua':
    case 'haskell':
    case 'elm':
    case 'ada':
    case 'vhdl':
    case 'applescript':
    case 'sml':
    case 'ocaml':
    case 'mipsasm':
    case 'excel':
    case 'isbl':
    case 'cal':
    case '1c':
    case 'purebasic':
    case 'basic':
    case 'vbscript':
    case 'vbscript-html':
    case 'dos':
    case 'xquery':
    case 'xl':
    case 'sqf2':
    case 'verilog':
    case 'tp':
    case 'step21':
    case 'clean':
    case 'erlang':
    case 'erlang-repl':
    case 'prolog':
    case 'matlab':
    case 'ruleslanguage':
    case 'lasso':
    case 'taggerscript':
    case 'gcode':
    case 'fix':
    case 'ldif':
    case 'abnf':
    case 'ebnf':
    case 'bnf':
    case 'brainfuck':
    case 'smalltalk':
    case 'dust':
    case 'handlebars':
    case 'twig':
    case 'django':
    case 'haml':
    case 'latex':
    case 'x86asm':
    case 'armasm':
    case 'avrasm':
    case 'lisp':
    case 'clojure':
    case 'clojure-repl':
    case 'scheme':
    case 'dns':
    case 'ini':
    case 'properties':
      if (lang === 'sql' || lang === 'pgsql' || lang === 'lua' || lang === 'haskell' || lang === 'elm' ||
        lang === 'ada' || lang === 'vhdl' || lang === 'applescript') {
        g.lineComments = ['--'];
      } else if (lang === 'erlang' || lang === 'erlang-repl' || lang === 'prolog' || lang === 'matlab' ||
        lang === 'latex' || lang === 'tp') {
        g.lineComments = ['%'];
      } else if (lang === 'lisp' || lang === 'clojure' || lang === 'clojure-repl' || lang === 'scheme' ||
        lang === 'x86asm' || lang === 'armasm' || lang === 'avrasm' || lang === 'dns' || lang === 'ini' ||
        lang === 'abnf' || lang === 'gcode') {
        g.lineComments = [';'];
      } else if (lang === 'vbscript' || lang === 'vbscript-html' || lang === 'basic' || lang === 'purebasic') {
        g.lineComments = ['\''];
      } else if (lang === 'dos') {
        g.lineComments = ['REM ', 'rem ', '::'];
      } else if (lang === 'properties') {
        g.lineComments = ['#', '!'];
      } else {
        g.lineComments = ['//', '#'];
      }
      if (lang === 'sql' || lang === 'pgsql' || lang === 'lua') {
        g.blockComments = lang === 'lua' ? [['--[[', ']]']] : [['/*', '*/']];
      } else if (lang === 'haskell' || lang === 'elm') {
        g.blockComments = [['{-', '-}']];
      } else if (lang === 'ocaml' || lang === 'sml' || lang === 'applescript') {
        g.blockComments = [['(*', '*)']];
      }
      g.caseInsensitive = lang === 'sql' || lang === 'pgsql' || lang === 'vhdl' || lang === 'ada' ||
        lang === 'basic' || lang === 'vbscript' || lang === 'dos' || lang === '1c';
      g.keywords = words('select from where insert into values update set delete create table drop alter add ' +
        'column index view as and or not null is in like between join inner outer left right full on group by ' +
        'order having limit offset union all distinct case when then else end exists primary key foreign ' +
        'references default unique check constraint begin commit rollback transaction declare return returns ' +
        'function procedure if elseif while do for loop repeat until local break goto nil module where let in ' +
        'import data type class instance deriving newtype of case qualified hiding entity architecture signal ' +
        'process port is then end tell to on dim sub call exit next wend fn defn defmacro define lambda let ' +
        'cond quote format');
      g.types = words('int integer smallint bigint decimal numeric real float double precision char varchar text ' +
        'date time timestamp boolean bool serial blob String Int Integer Float Double Bool Maybe Either IO');
      g.literals = words('true false null nil TRUE FALSE NULL True False Nothing Just');
      g.quotes = lang === 'sql' || lang === 'pgsql' ? ['\'', '"', '`'] : ['"', '\''];
      break;
    case 'json':
      g.mode = 'json';
      g.lineComments = ['//'];
      g.blockComments = [['/*', '*/']];
      g.literals = words('true false null');
      break;
    case 'xml':
    case 'svg':
    case 'html':
      g.mode = 'xml';
      break;
    case 'css':
    case 'scss':
    case 'less':
      g.mode = 'css';
      g.blockComments = [['/*', '*/']];
      g.lineComments = lang === 'css' ? [] : ['//'];
      break;
    case 'yaml':
      g.mode = 'yaml';
      g.lineComments = ['#'];
      g.literals = words('true false yes no null True False TRUE FALSE Yes No YES NO Null NULL on off');
      break;
    case 'markdown':
    case 'asciidoc':
      g.mode = 'markdown';
      break;
    case 'diff':
      g.mode = 'diff';
      break;
    case 'http':
    case 'accesslog':
    case 'plaintext':
      g.mode = lang === 'plaintext' ? 'plain' : 'code';
      g.quotes = ['"'];
      break;
    default:
      cLike();
      g.lineComments = ['//', '#'];
      g.keywords = words(GENERIC_KEYWORDS);
      g.literals = words('true false null nil None True False');
      break;
  }
  return g;
}

const IDENT_START = /[A-Za-z_\u00C0-\uFFFF]/;
const IDENT_CHAR = /[A-Za-z0-9_\u00C0-\uFFFF]/;
const NUMBER_RE = /(0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|(\d[\d_]*)?\.?\d[\d_]*([eE][+-]?\d+)?)[fFdDlLuU]*/y;

function startsAt(s: string, i: number, p: string): boolean {
  return s.startsWith(p, i);
}

// highlight(code, language): the tokens with their scopes; text between tokens is plain
export function highlightCode(code: string, lang: string): HlToken[] {
  const g = grammarFor(lang);
  switch (g.mode) {
    case 'plain':
      return [];
    case 'xml':
      return highlightXml(code);
    case 'json':
      return highlightJson(code, g);
    case 'css':
      return highlightCss(code, g);
    case 'yaml':
      return highlightYaml(code, g);
    case 'markdown':
      return highlightMarkdown(code);
    case 'diff':
      return highlightDiff(code);
    default:
      return highlightGeneric(code, g);
  }
}

function lineCommentAt(code: string, i: number, g: Grammar): string {
  for (const c of g.lineComments) {
    if (startsAt(code, i, c)) {
      // '*' / 'REM ' only at the line start
      if (c === '*' || c === 'REM ' || c === 'rem ' || c === '!') {
        let k = i - 1;
        while (k >= 0 && (code.charAt(k) === ' ' || code.charAt(k) === '\t')) {
          k--;
        }
        if (k >= 0 && code.charAt(k) !== '\n') {
          continue;
        }
      }
      return c;
    }
  }
  return '';
}

function readString(code: string, i: number, quote: string, g: Grammar, scopes: string[], out: HlToken[]): number {
  const n = code.length;
  const triple = g.triple && (quote === '"' || quote === '\'') && startsAt(code, i, quote + quote + quote);
  const close = triple ? quote + quote + quote : quote;
  let j = i + close.length;
  let segStart = i;
  while (j < n) {
    const ch = code.charAt(j);
    if (!triple && ch === '\n' && quote !== '`') {
      break;
    }
    if (ch === '\\' && !(triple && g.templates)) {
      j += 2;
      continue;
    }
    if (startsAt(code, j, close)) {
      j += close.length;
      out.push(new HlToken(segStart, j, scopes));
      return j;
    }
    if ((g.templates || quote === '`') && ch === '$') {
      if (code.charAt(j + 1) === '{') {
        // ${ ... } substitution
        out.push(new HlToken(segStart, j, scopes));
        let depth = 0;
        let k = j + 1;
        while (k < n) {
          const c2 = code.charAt(k);
          if (c2 === '{') {
            depth++;
          } else if (c2 === '}') {
            depth--;
            if (depth === 0) {
              k++;
              break;
            }
          } else if (c2 === '\n' && !triple && quote !== '`') {
            break;
          }
          k++;
        }
        out.push(new HlToken(j, k, scopes.concat(['subst'])));
        segStart = k;
        j = k;
        continue;
      }
      if (g.templates && IDENT_START.test(code.charAt(j + 1))) {
        out.push(new HlToken(segStart, j, scopes));
        let k = j + 1;
        while (k < n && IDENT_CHAR.test(code.charAt(k))) {
          k++;
        }
        out.push(new HlToken(j, k, scopes.concat(['subst'])));
        segStart = k;
        j = k;
        continue;
      }
    }
    j++;
  }
  const end = Math.min(j, n);
  out.push(new HlToken(segStart, end, scopes));
  return end;
}

function readNumber(code: string, i: number): number {
  NUMBER_RE.lastIndex = i;
  const m = NUMBER_RE.exec(code);
  if (m && m[0].length > 0) {
    return i + m[0].length;
  }
  return i;
}

function nextIdentAfterSpaces(code: string, i: number): number[] {
  let k = i;
  while (k < code.length && (code.charAt(k) === ' ' || code.charAt(k) === '\t')) {
    k++;
  }
  if (k >= code.length || !IDENT_START.test(code.charAt(k))) {
    return [];
  }
  let e = k;
  while (e < code.length && IDENT_CHAR.test(code.charAt(e))) {
    e++;
  }
  return [k, e];
}

function highlightGeneric(code: string, g: Grammar): HlToken[] {
  const out: HlToken[] = [];
  const n = code.length;
  let i = 0;
  // pending: the next identifier is a function / class title
  let pendingFunc = false;
  let pendingClass = false;
  let inFunctionHead = false;
  const kwOf = (w: string): string => {
    const key = g.caseInsensitive ? w.toLowerCase() : w;
    const has = (s: Set<string>): boolean => s.has(w) || (g.caseInsensitive && (s.has(key) || s.has(w.toUpperCase())));
    if (has(g.literals)) {
      return 'literal';
    }
    if (has(g.keywords)) {
      return 'keyword';
    }
    if (has(g.types)) {
      return 'type';
    }
    if (has(g.builtIns)) {
      return 'built_in';
    }
    return '';
  };
  let lineStart = true;
  while (i < n) {
    const ch = code.charAt(i);
    if (ch === '\n') {
      lineStart = true;
      inFunctionHead = false;
      i++;
      continue;
    }
    if (ch === ' ' || ch === '\t' || ch === '\r') {
      i++;
      continue;
    }
    // block comments
    let matched = false;
    for (const bc of g.blockComments) {
      if (startsAt(code, i, bc[0])) {
        const e = code.indexOf(bc[1], i + bc[0].length);
        const end = e < 0 ? n : e + bc[1].length;
        out.push(new HlToken(i, end, ['comment']));
        i = end;
        matched = true;
        break;
      }
    }
    if (matched) {
      lineStart = false;
      continue;
    }
    const lc = lineCommentAt(code, i, g);
    if (lc.length > 0 && !(g.preprocessor && lc === '#')) {
      let e = code.indexOf('\n', i);
      if (e < 0) {
        e = n;
      }
      out.push(new HlToken(i, e, ['comment']));
      i = e;
      continue;
    }
    if (g.preprocessor && ch === '#' && lineStart) {
      let e = code.indexOf('\n', i);
      if (e < 0) {
        e = n;
      }
      // #include <...> / "..." : the file is a string inside meta
      const lineText = code.substring(i, e);
      const inc = /^(#\s*\w+)(\s+)([<"][^>"]*[>"])?/.exec(lineText);
      if (inc && inc[3]) {
        const ks = i + inc[1].length + inc[2].length;
        out.push(new HlToken(i, ks, ['meta']));
        out.push(new HlToken(ks, ks + inc[3].length, ['meta', 'string']));
        if (ks + inc[3].length < e) {
          out.push(new HlToken(ks + inc[3].length, e, ['meta']));
        }
      } else {
        out.push(new HlToken(i, e, ['meta']));
      }
      i = e;
      continue;
    }
    lineStart = false;
    if (g.quotes.indexOf(ch) >= 0 || (g.backtick && ch === '`')) {
      if (ch === '\'' && g.charLiteralQuote) {
        // char literal 'a' / '\n'
        const m = /'(\\.[^']*|[^'\\])'/y;
        m.lastIndex = i;
        const r = m.exec(code);
        if (r) {
          out.push(new HlToken(i, i + r[0].length, ['string']));
          i += r[0].length;
          continue;
        }
      }
      i = readString(code, i, ch, g, ['string'], out);
      continue;
    }
    if (g.annotations && ch === '@' && IDENT_START.test(code.charAt(i + 1))) {
      let e = i + 1;
      while (e < n && (IDENT_CHAR.test(code.charAt(e)) || code.charAt(e) === '.')) {
        e++;
      }
      out.push(new HlToken(i, e, ['meta']));
      i = e;
      continue;
    }
    if (g.dollarVars && ch === '$' && (IDENT_START.test(code.charAt(i + 1)) || code.charAt(i + 1) === '{')) {
      let e = i + 1;
      if (code.charAt(e) === '{') {
        const c = code.indexOf('}', e);
        e = c < 0 ? n : c + 1;
      } else {
        while (e < n && IDENT_CHAR.test(code.charAt(e))) {
          e++;
        }
      }
      out.push(new HlToken(i, e, ['variable']));
      i = e;
      continue;
    }
    if (/[0-9]/.test(ch) || (ch === '.' && /[0-9]/.test(code.charAt(i + 1)))) {
      const prev = i > 0 ? code.charAt(i - 1) : '';
      if (!IDENT_CHAR.test(prev)) {
        const e = readNumber(code, i);
        if (e > i) {
          out.push(new HlToken(i, e, ['number']));
          i = e;
          continue;
        }
      }
    }
    if (IDENT_START.test(ch)) {
      let e = i;
      while (e < n && IDENT_CHAR.test(code.charAt(e))) {
        e++;
      }
      // rust macros: name!
      if (code.charAt(e) === '!' && g.builtIns.has(code.substring(i, e + 1))) {
        out.push(new HlToken(i, e + 1, ['built_in']));
        i = e + 1;
        continue;
      }
      const w = code.substring(i, e);
      if (pendingFunc) {
        pendingFunc = false;
        out.push(new HlToken(i, e, g.funcScope ? ['function', 'title'] : ['title.function_']));
        i = e;
        continue;
      }
      if (pendingClass) {
        pendingClass = false;
        out.push(new HlToken(i, e, ['title.class_']));
        i = e;
        continue;
      }
      const kind = kwOf(w);
      if (g.funcWords.has(w)) {
        // kotlin `fun <T> Type.name(` : the title is the identifier right before '('
        out.push(new HlToken(i, e, g.funcScope ? ['function', 'keyword'] : ['keyword']));
        inFunctionHead = g.funcScope;
        const nx = nextIdentAfterSpaces(code, e);
        if (nx.length > 0) {
          const after = code.charAt(nx[1]);
          if (after === '(' || after === ' ' || after === '<' || after === '\n' || after === '[' || !g.funcScope) {
            pendingFunc = true;
          }
        }
        i = e;
        continue;
      }
      if (g.classWords.has(w) && kind.length > 0) {
        out.push(new HlToken(i, e, ['keyword']));
        const nx = nextIdentAfterSpaces(code, e);
        if (nx.length > 0 && kwOf(code.substring(nx[0], nx[1])) === '') {
          pendingClass = true;
        }
        i = e;
        continue;
      }
      if (kind.length > 0) {
        out.push(new HlToken(i, e, inFunctionHead ? ['function', kind] : [kind]));
        i = e;
        continue;
      }
      if (g.calls && code.charAt(e) === '(') {
        out.push(new HlToken(i, e, ['title.function_']));
        i = e;
        continue;
      }
      i = e;
      continue;
    }
    if (ch === '(' || ch === '{' || ch === '=') {
      inFunctionHead = false;
    }
    i++;
  }
  return out;
}

function highlightXml(code: string): HlToken[] {
  const out: HlToken[] = [];
  const n = code.length;
  let i = 0;
  while (i < n) {
    if (startsAt(code, i, '<!--')) {
      const e = code.indexOf('-->', i + 4);
      const end = e < 0 ? n : e + 3;
      out.push(new HlToken(i, end, ['comment']));
      i = end;
      continue;
    }
    if (startsAt(code, i, '<?') || startsAt(code, i, '<!')) {
      const e = code.indexOf('>', i);
      const end = e < 0 ? n : e + 1;
      out.push(new HlToken(i, end, ['meta']));
      i = end;
      continue;
    }
    if (code.charAt(i) === '<' && /[A-Za-z\/]/.test(code.charAt(i + 1))) {
      // <tag attr="v"> : tag > name / attr / string
      let j = i + 1;
      if (code.charAt(j) === '/') {
        j++;
      }
      out.push(new HlToken(i, j, ['tag']));
      let e = j;
      while (e < n && /[A-Za-z0-9_:\-.]/.test(code.charAt(e))) {
        e++;
      }
      out.push(new HlToken(j, e, ['tag', 'name']));
      j = e;
      while (j < n && code.charAt(j) !== '>') {
        const c = code.charAt(j);
        if (/[A-Za-z_:]/.test(c)) {
          let k = j;
          while (k < n && /[A-Za-z0-9_:\-.]/.test(code.charAt(k))) {
            k++;
          }
          out.push(new HlToken(j, k, ['tag', 'attr']));
          j = k;
          continue;
        }
        if (c === '"' || c === '\'') {
          const k = code.indexOf(c, j + 1);
          const end = k < 0 ? n : k + 1;
          out.push(new HlToken(j, end, ['tag', 'string']));
          j = end;
          continue;
        }
        out.push(new HlToken(j, j + 1, ['tag']));
        j++;
      }
      if (j < n) {
        out.push(new HlToken(j, j + 1, ['tag']));
        j++;
      }
      i = j;
      continue;
    }
    if (code.charAt(i) === '&') {
      const m = /&[#A-Za-z0-9]+;/y;
      m.lastIndex = i;
      const r = m.exec(code);
      if (r) {
        out.push(new HlToken(i, i + r[0].length, ['symbol']));
        i += r[0].length;
        continue;
      }
    }
    i++;
  }
  return out;
}

function highlightJson(code: string, g: Grammar): HlToken[] {
  const out: HlToken[] = [];
  const n = code.length;
  let i = 0;
  while (i < n) {
    const ch = code.charAt(i);
    if (startsAt(code, i, '//')) {
      let e = code.indexOf('\n', i);
      e = e < 0 ? n : e;
      out.push(new HlToken(i, e, ['comment']));
      i = e;
      continue;
    }
    if (startsAt(code, i, '/*')) {
      const e = code.indexOf('*/', i + 2);
      const end = e < 0 ? n : e + 2;
      out.push(new HlToken(i, end, ['comment']));
      i = end;
      continue;
    }
    if (ch === '"') {
      let j = i + 1;
      while (j < n && code.charAt(j) !== '"' && code.charAt(j) !== '\n') {
        j += code.charAt(j) === '\\' ? 2 : 1;
      }
      const end = Math.min(n, j + 1);
      let k = end;
      while (k < n && (code.charAt(k) === ' ' || code.charAt(k) === '\t')) {
        k++;
      }
      out.push(new HlToken(i, end, [code.charAt(k) === ':' ? 'attr' : 'string']));
      i = end;
      continue;
    }
    if (/[-0-9]/.test(ch)) {
      const e = readNumber(code, ch === '-' ? i + 1 : i);
      if (e > i + (ch === '-' ? 1 : 0)) {
        out.push(new HlToken(i, e, ['number']));
        i = e;
        continue;
      }
    }
    if (/[a-z]/.test(ch)) {
      let e = i;
      while (e < n && /[a-z]/.test(code.charAt(e))) {
        e++;
      }
      if (g.literals.has(code.substring(i, e))) {
        out.push(new HlToken(i, e, ['literal']));
      }
      i = e;
      continue;
    }
    if (ch === '{' || ch === '}' || ch === '[' || ch === ']' || ch === ',' || ch === ':') {
      out.push(new HlToken(i, i + 1, ['punctuation']));
    }
    i++;
  }
  return out;
}

function highlightCss(code: string, g: Grammar): HlToken[] {
  const out: HlToken[] = [];
  const n = code.length;
  let i = 0;
  let depth = 0;
  let inValue = false;
  while (i < n) {
    const ch = code.charAt(i);
    if (startsAt(code, i, '/*')) {
      const e = code.indexOf('*/', i + 2);
      const end = e < 0 ? n : e + 2;
      out.push(new HlToken(i, end, ['comment']));
      i = end;
      continue;
    }
    if (g.lineComments.length > 0 && startsAt(code, i, '//')) {
      let e = code.indexOf('\n', i);
      e = e < 0 ? n : e;
      out.push(new HlToken(i, e, ['comment']));
      i = e;
      continue;
    }
    if (ch === '{') {
      depth++;
      inValue = false;
      i++;
      continue;
    }
    if (ch === '}') {
      depth = Math.max(0, depth - 1);
      inValue = false;
      i++;
      continue;
    }
    if (ch === ';') {
      inValue = false;
      i++;
      continue;
    }
    if (ch === '"' || ch === '\'') {
      const e = code.indexOf(ch, i + 1);
      const end = e < 0 ? n : e + 1;
      out.push(new HlToken(i, end, ['string']));
      i = end;
      continue;
    }
    if (ch === '@') {
      let e = i + 1;
      while (e < n && /[\w-]/.test(code.charAt(e))) {
        e++;
      }
      out.push(new HlToken(i, e, ['keyword']));
      i = e;
      continue;
    }
    if (ch === '$' && /[\w-]/.test(code.charAt(i + 1))) {
      let e = i + 1;
      while (e < n && /[\w-]/.test(code.charAt(e))) {
        e++;
      }
      out.push(new HlToken(i, e, ['variable']));
      i = e;
      continue;
    }
    if (depth === 0 || (!inValue && /[.#&:]/.test(ch))) {
      // selectors
      if (ch === '.' || ch === '#') {
        let e = i + 1;
        while (e < n && /[\w-]/.test(code.charAt(e))) {
          e++;
        }
        out.push(new HlToken(i, e, [ch === '.' ? 'selector-class' : 'selector-id']));
        i = e;
        continue;
      }
      if (ch === ':') {
        let e = i + 1;
        while (e < n && /[:\w-]/.test(code.charAt(e))) {
          e++;
        }
        out.push(new HlToken(i, e, ['selector-pseudo']));
        i = e;
        continue;
      }
      if (/[A-Za-z*]/.test(ch) && depth === 0) {
        let e = i;
        while (e < n && /[\w-*]/.test(code.charAt(e))) {
          e++;
        }
        out.push(new HlToken(i, e, ['selector-tag']));
        i = e;
        continue;
      }
    }
    if (depth > 0 && !inValue && /[A-Za-z-]/.test(ch)) {
      let e = i;
      while (e < n && /[\w-]/.test(code.charAt(e))) {
        e++;
      }
      let k = e;
      while (k < n && (code.charAt(k) === ' ' || code.charAt(k) === '\t')) {
        k++;
      }
      if (code.charAt(k) === ':') {
        out.push(new HlToken(i, e, ['attribute']));
        inValue = true;
        i = k + 1;
        continue;
      }
      out.push(new HlToken(i, e, ['selector-tag']));
      i = e;
      continue;
    }
    if (inValue) {
      if (ch === '#') {
        let e = i + 1;
        while (e < n && /[0-9a-fA-F]/.test(code.charAt(e))) {
          e++;
        }
        out.push(new HlToken(i, e, ['number']));
        i = e;
        continue;
      }
      if (/[0-9.-]/.test(ch) && /[0-9.]/.test(code.charAt(ch === '-' ? i + 1 : i))) {
        let e = i + 1;
        while (e < n && /[0-9.%a-z]/.test(code.charAt(e))) {
          e++;
        }
        out.push(new HlToken(i, e, ['number']));
        i = e;
        continue;
      }
      if (startsAt(code, i, '!important')) {
        out.push(new HlToken(i, i + 10, ['meta']));
        i += 10;
        continue;
      }
      if (/[A-Za-z]/.test(ch)) {
        let e = i;
        while (e < n && /[\w-]/.test(code.charAt(e))) {
          e++;
        }
        if (code.charAt(e) === '(') {
          out.push(new HlToken(i, e, ['built_in']));
        }
        i = e;
        continue;
      }
    }
    i++;
  }
  return out;
}

function highlightYaml(code: string, g: Grammar): HlToken[] {
  const out: HlToken[] = [];
  let pos = 0;
  code.split('\n').forEach((line: string) => {
    const base = pos;
    pos += line.length + 1;
    const c = line.indexOf('#');
    let body = line;
    if (c >= 0 && (c === 0 || line.charAt(c - 1) === ' ') && line.substring(0, c).split('"').length % 2 === 1) {
      out.push(new HlToken(base + c, base + line.length, ['comment']));
      body = line.substring(0, c);
    }
    if (/^\s*---\s*$/.test(body)) {
      out.push(new HlToken(base, base + body.length, ['meta']));
      return;
    }
    const km = /^(\s*-?\s*)([\w.\-"' ]+?)(\s*:)(\s|$)/.exec(body);
    let vStart = 0;
    if (km) {
      const ks = km[1].length;
      out.push(new HlToken(base + ks, base + ks + km[2].length, ['attr']));
      vStart = km[0].length;
    } else {
      const dm = /^(\s*)(-)(\s)/.exec(body);
      if (dm) {
        out.push(new HlToken(base + dm[1].length, base + dm[1].length + 1, ['bullet']));
        vStart = dm[0].length;
      }
    }
    const value = body.substring(vStart).trim();
    if (value.length === 0) {
      return;
    }
    const vs = base + vStart + body.substring(vStart).indexOf(value);
    if (/^["']/.test(value)) {
      out.push(new HlToken(vs, vs + value.length, ['string']));
    } else if (/^-?\d+(\.\d+)?([eE][+-]?\d+)?$/.test(value)) {
      out.push(new HlToken(vs, vs + value.length, ['number']));
    } else if (g.literals.has(value)) {
      out.push(new HlToken(vs, vs + value.length, ['literal']));
    } else if (/^[&*][\w-]+/.test(value)) {
      out.push(new HlToken(vs, vs + value.length, ['type']));
    } else if (vStart > 0) {
      out.push(new HlToken(vs, vs + value.length, ['string']));
    }
  });
  return out;
}

function highlightMarkdown(code: string): HlToken[] {
  const out: HlToken[] = [];
  let pos = 0;
  let inFence = false;
  code.split('\n').forEach((line: string) => {
    const base = pos;
    pos += line.length + 1;
    if (/^\s*(```|~~~)/.test(line)) {
      inFence = !inFence;
      out.push(new HlToken(base, base + line.length, ['code']));
      return;
    }
    if (inFence) {
      out.push(new HlToken(base, base + line.length, ['code']));
      return;
    }
    if (/^#{1,6}\s/.test(line) || /^(=+|-+)\s*$/.test(line) && line.length > 2) {
      out.push(new HlToken(base, base + line.length, ['section']));
      return;
    }
    if (/^\s*>/.test(line)) {
      out.push(new HlToken(base, base + line.length, ['quote']));
      return;
    }
    const bm = /^(\s*)([*+-]|\d+\.)(\s)/.exec(line);
    if (bm) {
      out.push(new HlToken(base + bm[1].length, base + bm[1].length + bm[2].length, ['bullet']));
    }
    const inline = /(`[^`]+`)|(\*\*[^*]+\*\*|__[^_]+__)|(\*[^*\s][^*]*\*|_[^_\s][^_]*_)|(!?\[[^\]]*\]\([^)]*\))/g;
    let m: RegExpExecArray | null = inline.exec(line);
    while (m !== null) {
      const s = base + m.index;
      if (m[1]) {
        out.push(new HlToken(s, s + m[0].length, ['code']));
      } else if (m[2]) {
        out.push(new HlToken(s, s + m[0].length, ['strong']));
      } else if (m[3]) {
        out.push(new HlToken(s, s + m[0].length, ['emphasis']));
      } else {
        const close = m[0].indexOf('](');
        out.push(new HlToken(s, s + close + 1, ['string']));
        out.push(new HlToken(s + close + 2, s + m[0].length - 1, ['link']));
      }
      m = inline.exec(line);
    }
  });
  return out;
}

function highlightDiff(code: string): HlToken[] {
  const out: HlToken[] = [];
  let pos = 0;
  code.split('\n').forEach((line: string) => {
    const base = pos;
    pos += line.length + 1;
    let scope = '';
    if (/^(\+\+\+|---|diff |index )/.test(line)) {
      scope = 'meta';
    } else if (line.startsWith('@@')) {
      scope = 'meta';
    } else if (line.startsWith('+') || line.startsWith('>')) {
      scope = 'addition';
    } else if (line.startsWith('-') || line.startsWith('<')) {
      scope = 'deletion';
    } else if (line.startsWith('*') || line.startsWith('!')) {
      scope = 'comment';
    }
    if (scope.length > 0) {
      out.push(new HlToken(base, base + line.length, [scope]));
    }
  });
  return out;
}

export class StyledRun {
  text: string;
  color: number;
  bold: boolean;
  italic: boolean;

  constructor(text: string, color: number, bold: boolean, italic: boolean) {
    this.text = text;
    this.color = color;
    this.bold = bold;
    this.italic = italic;
  }
}

// the code split into runs with the theme's colours (an AnnotatedString)
export function highlightedRuns(code: string, lang: string, theme: HighlightTheme): StyledRun[] {
  const tokens = highlightCode(code, lang).filter((t: HlToken) => t.end > t.start);
  tokens.sort((a: HlToken, b: HlToken) => a.start - b.start);
  const runs: StyledRun[] = [];
  let pos = 0;
  const plain = (s: number, e: number): void => {
    if (e > s) {
      runs.push(new StyledRun(code.substring(s, e), theme.defaultTextColor, false, false));
    }
  };
  for (const t of tokens) {
    if (t.start < pos) {
      continue;
    }
    plain(pos, t.start);
    const st = theme.style(t.scopes);
    runs.push(new StyledRun(code.substring(t.start, t.end), st.color, st.bold, st.italic));
    pos = t.end;
  }
  plain(pos, code.length);
  return runs;
}
