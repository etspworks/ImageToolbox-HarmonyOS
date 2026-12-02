// Emoji.animatedIconFor: an emoji SVG (rawfile emoji_svg/<category>/<name>.svg) has an animation when
// rawfile emoji_lottie/<category>/<name>.lottie exists. A .lottie file is a zip (dotLottie) with the Lottie JSON
// under animations/; it is unpacked once into the cache dir with zlib and its JSON text is kept in memory.
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';

let ctx: common.Context | undefined = undefined;
const available: Map<string, Set<string>> = new Map();
const jsonCache: Map<string, string> = new Map();
const pending: Map<string, Promise<string | undefined>> = new Map();

export function initLottieEmoji(context: common.Context): void {
  ctx = context;
}

function lottiePathFor(svgPath: string): string | undefined {
  // emoji_svg/<category>/<name>.svg -> emoji_lottie/<category>/<name>.lottie
  const parts = svgPath.split('/');
  if (parts.length < 3 || !ctx) {
    return undefined;
  }
  const category = parts[1];
  const name = parts[2].replace(/\.[^.]*$/, '.lottie');
  let files = available.get(category);
  if (files === undefined) {
    try {
      files = new Set(ctx.resourceManager.getRawFileListSync('emoji_lottie/' + category));
    } catch (e) {
      files = new Set<string>();
    }
    available.set(category, files);
  }
  return files.has(name) ? `emoji_lottie/${category}/${name}` : undefined;
}

export function hasAnimation(svgPath: string): boolean {
  return lottiePathFor(svgPath) !== undefined;
}

function findJson(dir: string): string | undefined {
  const anim = dir + '/animations';
  try {
    if (fs.accessSync(anim)) {
      const list = fs.listFileSync(anim).filter((f: string) => f.endsWith('.json'));
      if (list.length > 0) {
        return anim + '/' + list[0];
      }
    }
    const list = fs.listFileSync(dir).filter((f: string) => f.endsWith('.json') && f !== 'manifest.json');
    return list.length > 0 ? dir + '/' + list[0] : undefined;
  } catch (e) {
    return undefined;
  }
}

async function extract(lottiePath: string): Promise<string | undefined> {
  if (!ctx) {
    return undefined;
  }
  const key = lottiePath.replace(/[\/.]/g, '_');
  const base = ctx.cacheDir + '/emoji_lottie';
  const zipFile = `${base}/${key}.zip`;
  const outDir = `${base}/${key}`;
  if (!fs.accessSync(base)) {
    fs.mkdirSync(base, true);
  }
  let jsonFile = fs.accessSync(outDir) ? findJson(outDir) : undefined;
  if (jsonFile === undefined) {
    const bytes = ctx.resourceManager.getRawFileContentSync(lottiePath);
    const f = fs.openSync(zipFile, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    fs.writeSync(f.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    fs.closeSync(f);
    if (!fs.accessSync(outDir)) {
      fs.mkdirSync(outDir, true);
    }
    await zlib.decompressFile(zipFile, outDir, {});
    fs.unlinkSync(zipFile);
    jsonFile = findJson(outDir);
  }
  if (jsonFile === undefined) {
    return undefined;
  }
  return fs.readTextSync(jsonFile);
}

// the animation's JSON text (parse a fresh copy per player: lottie changes the data it is given)
export async function lottieJson(svgPath: string): Promise<string | undefined> {
  const lp = lottiePathFor(svgPath);
  if (lp === undefined) {
    return undefined;
  }
  const cached = jsonCache.get(lp);
  if (cached !== undefined) {
    return cached;
  }
  let p = pending.get(lp);
  if (p === undefined) {
    p = extract(lp).then((t: string | undefined) => {
      if (t !== undefined) {
        jsonCache.set(lp, t);
      }
      pending.delete(lp);
      return t;
    }).catch(() => {
      pending.delete(lp);
      return undefined;
    });
    pending.set(lp, p);
  }
  return p;
}
