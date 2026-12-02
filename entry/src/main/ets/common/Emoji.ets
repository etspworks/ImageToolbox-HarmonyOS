// Emoji (core/resources emoji): the bundled SVG emojis (assets svg/<category>, copied to rawfile emoji_svg/),
// in category order, each category sorted case-insensitively; the settings store the index into that list
// ("emoji", -1 = none). Images are handed to Image() as data URIs.
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';

export class EmojiCategory {
  titleKey: string;
  icon: string;
  folder: string;
  files: string[] = [];
  start: number = 0;

  constructor(titleKey: string, icon: string, folder: string) {
    this.titleKey = titleKey;
    this.icon = icon;
    this.folder = folder;
  }
}

let ctx: common.Context | undefined = undefined;
let categories: EmojiCategory[] = [];
let all: string[] = [];
const uriCache: Map<string, string> = new Map();

export function initEmoji(context: common.Context): void {
  ctx = context;
  if (all.length > 0) {
    return;
  }
  const list: EmojiCategory[] = [
    new EmojiCategory('emotions', 'Outlined.EmojiEmotions', 'emotions'),
    new EmojiCategory('food_and_drink', 'Outlined.EmojiFoodBeverage', 'food'),
    new EmojiCategory('nature_and_animals', 'Outlined.EmojiNature', 'nature'),
    new EmojiCategory('objects', 'Outlined.EmojiObjects', 'objects'),
    new EmojiCategory('activities', 'Outlined.EmojiEvents', 'events'),
    new EmojiCategory('travels_and_places', 'Outlined.EmojiTransportation', 'transportation'),
    new EmojiCategory('symbols', 'Rounded.EmojiSymbols', 'symbols')
  ];
  const paths: string[] = [];
  list.forEach((c: EmojiCategory) => {
    let files: string[] = [];
    try {
      files = context.resourceManager.getRawFileListSync('emoji_svg/' + c.folder);
    } catch (e) {
      files = [];
    }
    files = files.filter((f: string) => f.endsWith('.svg'));
    files.sort((a: string, b: string) => {
      const x = a.toLowerCase();
      const y = b.toLowerCase();
      return x < y ? -1 : (x > y ? 1 : 0);
    });
    c.start = paths.length;
    c.files = files.map((f: string) => `emoji_svg/${c.folder}/${f}`);
    c.files.forEach((p: string) => paths.push(p));
  });
  categories = list;
  all = paths;
}

export function allEmojis(): string[] {
  return all;
}

export function emojiCategories(): EmojiCategory[] {
  return categories;
}

export function emojiPath(index: number): string | undefined {
  return index >= 0 && index < all.length ? all[index] : undefined;
}

export function emojiBytes(path: string): Uint8Array | undefined {
  if (!ctx) {
    return undefined;
  }
  try {
    return ctx.resourceManager.getRawFileContentSync(path);
  } catch (e) {
    return undefined;
  }
}

// the emoji as an Image() source
export function emojiUri(path: string): string {
  const cached = uriCache.get(path);
  if (cached !== undefined) {
    return cached;
  }
  const bytes = emojiBytes(path);
  if (bytes === undefined) {
    return '';
  }
  const uri = 'data:image/svg+xml;base64,' + new util.Base64Helper().encodeToStringSync(bytes);
  uriCache.set(path, uri);
  return uri;
}
