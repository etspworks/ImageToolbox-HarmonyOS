import { http } from '@kit.NetworkKit';
import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { byIndex } from './Shapes';
import { containerBorder, motion } from '../common/Container';
import { showToast } from '../common/Toast';
import { openUrl } from '../settings/SettingsActions';

// LinkUtils.parseLinks: \b(?:https?://|www\.|http?://)\S+\b
export function parseLinks(text: string): string[] {
  const re = /\b(?:https?:\/\/|www\.|http?:\/\/)\S+\b/g;
  const out: string[] = [];
  let m: RegExpExecArray | null = re.exec(text);
  while (m !== null) {
    if (out.indexOf(m[0]) < 0) {
      out.push(m[0]);
    }
    m = re.exec(text);
  }
  return out;
}

@ObservedV2
export class LinkPreview {
  link: string = '';
  @Trace title: string = '';
  @Trace description: string = '';
  @Trace image: string = '';
  @Trace url: string = '';
}

class CacheEntry {
  time: number = 0;
  value: LinkPreview = new LinkPreview();
}

// linksCache: Cache(1 minute)
const linksCache: Map<string, CacheEntry> = new Map();

function metaContent(html: string, property: string): string {
  const re = new RegExp(`<meta[^>]+property=["']${property.replace('.', '\\.')}["'][^>]*>`, 'i');
  const tag = re.exec(html);
  if (tag === null) {
    return '';
  }
  const c = /content=["']([^"']*)["']/i.exec(tag[0]);
  return c === null ? '' : decodeEntities(c[1]);
}

function decodeEntities(s: string): string {
  return s.replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#39;/g, '\'').replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>');
}

// fetchLinkPreview: GET the page (30 s timeout), og:image / og:title / og:description / og:url meta tags
export async function fetchLinkPreview(link: string): Promise<LinkPreview> {
  const cached = linksCache.get(link);
  if (cached !== undefined && Date.now() - cached.time < 60000) {
    return cached.value;
  }
  const p = new LinkPreview();
  p.link = link;
  const req = http.createHttp();
  try {
    const res = await req.request(link.startsWith('www.') ? `https://${link}` : link, {
      method: http.RequestMethod.GET,
      header: { 'User-Agent': 'Mozilla/5.0 (Linux; HarmonyOS) ImageToolbox' },
      connectTimeout: 30000,
      readTimeout: 30000,
      expectDataType: http.HttpDataType.STRING
    });
    const html = typeof res.result === 'string' ? res.result as string : '';
    p.image = metaContent(html, 'og:image');
    p.title = metaContent(html, 'og:title');
    p.description = metaContent(html, 'og:description');
    p.url = metaContent(html, 'og:url');
  } catch (e) {
  } finally {
    req.destroy();
  }
  const entry = new CacheEntry();
  entry.time = Date.now();
  entry.value = p;
  linksCache.set(link, entry);
  return p;
}

// Port of LinkPreviewList (+ LinkPreviewCard): hidden when IS_LINK_PREVIEW_ENABLED is off; container (large) with
// "Links" title, expand arrow above 3 links, one card per link (80 vp image or Language icon on a star,
// title 18 sp semibold, description, url); tap opens the link, long press copies it
@ComponentV2
export struct LinkPreviewList {
  @Param text: string = '';
  @Param externalLinks: string[] = [];
  @Local previews: LinkPreview[] = [];
  @Local loading: boolean = false;
  @Local expanded: boolean = true;
  colors: ColorScheme = appSettings.colors;
  private gen: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  @Monitor('text', 'externalLinks')
  onText(): void {
    setTimeout(() => this.load(), this.previews.length > 0 && this.text.length > 0 ? 500 : 0);
  }

  async load(): Promise<void> {
    const g = ++this.gen;
    const links = parseLinks(this.text);
    for (const l of this.externalLinks) {
      if (links.indexOf(l) < 0) {
        links.push(l);
      }
    }
    this.loading = true;
    this.previews = links.map((l: string) => {
      const p = new LinkPreview();
      p.link = l;
      return p;
    });
    this.loading = false;
    const res = await Promise.all(links.map((l: string) => fetchLinkPreview(l)));
    if (g === this.gen) {
      this.previews = res;
    }
  }

  shown(): LinkPreview[] {
    return this.previews.length > 3 && this.expanded ? this.previews : this.previews.slice(0, 3);
  }

  open(link: string): void {
    // rememberSafeUriHandler().openUri
    openUrl(link);
  }

  @Builder
  Card(p: LinkPreview, i: number, n: number) {
    Row() {
      Stack() {
        if (p.image.length > 0) {
          Image(p.image)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
        } else {
          Stack() {
            AppIcon({ name: 'Rounded.Language', color: this.colors.onSurface })
          }
          .width(56)
          .height(56)
          .borderRadius(28)
          .backgroundColor(hexAlpha(this.colors.tertiaryContainer, 0.5))
        }
      }
      .width(80)
      .constraintSize({ minHeight: 80 })
      .alignSelf(ItemAlign.Stretch)

      Column() {
        if (p.title.length > 0) {
          Text(p.title)
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(this.colors.onSurface)
            .margin({ bottom: 6 })
        }
        if (p.description.length > 0) {
          Text(p.description)
            .fontSize(14)
            .lineHeight(16)
            .maxLines(p.title.length === 0 ? 3 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(this.colors.onSurface)
        }
        if (p.description.length === 0 || p.title.length === 0) {
          Text(p.url.length > 0 ? p.url : p.link)
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(this.colors.onSurface)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .justifyContent(FlexAlign.Center)
      .padding(12)
    }
    .width('100%')
    .constraintSize({ minHeight: 80 })
    .borderRadius(byIndex(i, n))
    .clip(true)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surface)
    .alignItems(VerticalAlign.Center)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture().onAction(() => {
        pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, p.link));
        showToast(tr('copied'), 'Rounded.Link');
      }),
      TapGesture().onAction(() => this.open(p.link))))
  }

  build() {
    if (appSettings.bool('IS_LINK_PREVIEW_ENABLED', true) && !this.loading && this.previews.length > 0) {
      Column() {
        Row() {
          AppIcon({ name: 'Rounded.Link', color: this.colors.onSurface })
          Text(tr('links'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
            .margin({ left: 12 })
          if (this.previews.length > 3) {
            Button({ type: ButtonType.Circle }) {
              AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
                .rotate({ angle: this.expanded ? 180 : 0 })
                .animation({ duration: motion(200) })
            }
            .width(32)
            .height(32)
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.expanded = !this.expanded;
            })
          }
        }
        .width('100%')
        .padding(8)

        Column({ space: 4 }) {
          ForEach(this.shown(), (p: LinkPreview, i: number) => {
            this.Card(p, i, this.shown().length)
          }, (p: LinkPreview, i: number) => `${i}_${p.link}`)
        }
        .width('100%')
        .margin({ top: 4 })
      }
      .width('100%')
      .padding(8)
      .borderRadius(20)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)
      .transition(TransitionEffect.OPACITY.animation({ duration: motion(250) }))
    }
  }
}
