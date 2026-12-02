// FOSS update check (RootComponent.tryGetUpdate / checkForUpdates, core/utils Update.kt, DefaultUpdateSheet): the
// GitHub releases feed is read, its newest entry's title is the tag and its content the changelog; a newer tag
// shows the update sheet whose button opens the release page.
import { http } from '@kit.NetworkKit';
import { appSettings } from './Settings';
import { tr } from './Strings';
import { Logger } from './Logger';
import { showFailureToast, showToast } from './Toast';
import { ColorScheme } from './Theme';
import { ModalSheet } from '../components/ModalSheet';
import { APP_VERSION, openUrl } from '../settings/SettingsActions';

// Constants.kt (kept here: SettingsActions imports this file)
const APP_RELEASES = 'https://github.com/T8RIN/ImageToolbox/releases';
const APP_CHANGELOG = `${APP_RELEASES}.atom`;
// SettingKeys: SHOW_UPDATE_DIALOG = "showDialog", ALLOW_BETAS = "allow_betas" (SettingsModel uses the same)
const K_SHOW_UPDATE_DIALOG = 'showDialog';
const K_ALLOW_BETAS = 'allow_betas';

// HarmonyOS port: update checks are switched off. The feed above is the Android app's GitHub releases (APKs), which
// a HarmonyOS user cannot install, and the port has no release channel of its own yet. The update code below is
// kept on purpose: set this to true and point APP_RELEASES at the port's own
// releases once it has a public channel. While false, tryGetUpdate() returns at once (no launch-time check, no
// "Check for updates", no Allow betas re-check) and Settings > Updates is shown greyed out.
export const UPDATES_AVAILABLE: boolean = false;

@ObservedV2
export class UpdateState {
  @Trace tag: string = '';
  @Trace changelog: string = '';
  @Trace available: boolean = false;
  @Trace show: boolean = false;
  cancelled: boolean = false;
}

export const updateState: UpdateState = new UpdateState();

const BETAS = ['alpha', 'beta', 'rc'];

function versionCodeString(v: string): string {
  let s = v.replace(/0\d/g, (m: string) => m.replace('0', '')).split('-').join('').split('.').join('')
    .split('_').join('');
  s = BETAS.some((b: string) => s.indexOf(b) >= 0) ? s : s + '4';
  return s.split('alpha').join('1').split('beta').join('2').split('rc').join('3').split('foss').join('')
    .split('jxl').join('');
}

// isNeedUpdate(updateName, allowBetas)
export function isNeedUpdate(updateName: string, allowBetas: boolean, currentName: string = APP_VERSION): boolean {
  const cur = versionCodeString(currentName);
  const upd = versionCodeString(updateName);
  const len = Math.max(cur.length, upd.length);
  const c = parseInt(cur.padEnd(len, '0'), 10);
  const u = parseInt(upd.padEnd(len, '0'), 10);
  const currentCode = Number.isNaN(c) ? -1 : c;
  const updateCode = Number.isNaN(u) ? -1 : u;
  if (updateName.startsWith(currentName)) {
    return false;
  }
  if (BETAS.every((b: string) => updateName.indexOf(b) < 0)) {
    return updateCode > currentCode;
  }
  return (allowBetas || BETAS.some((b: string) => currentName.indexOf(b) >= 0)) && updateCode > currentCode;
}

function unescapeXml(s: string): string {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, '\'')
    .replace(/&apos;/g, '\'').replace(/&amp;/g, '&');
}

// parseChangelog: the first <entry> of the feed
function parseChangelog(xml: string): string[] {
  const entry = /<entry>([\s\S]*?)<\/entry>/.exec(xml);
  if (!entry) {
    throw new Error('No releases');
  }
  const title = /<title[^>]*>([\s\S]*?)<\/title>/.exec(entry[1]);
  const content = /<content[^>]*>([\s\S]*?)<\/content>/.exec(entry[1]);
  return [unescapeXml(title ? title[1] : '').trim(), unescapeXml(content ? content[1] : '')];
}

// HtmlText blocks: headings, paragraphs and (nested) list items, each a run of plain / link pieces
export class HtmlPiece {
  text: string;
  link: string;

  constructor(text: string, link: string) {
    this.text = text;
    this.link = link;
  }
}

export class HtmlBlock {
  kind: string; // 'h' heading, 'p' paragraph, 'li' list item
  level: number; // list nesting (1 = top level)
  pieces: HtmlPiece[] = [];

  constructor(kind: string, level: number) {
    this.kind = kind;
    this.level = level;
  }
}

function decodeEntities(s: string): string {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, '\'')
    .replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&');
}

export function htmlBlocks(html: string): HtmlBlock[] {
  const blocks: HtmlBlock[] = [];
  let level = 0;
  let cur: HtmlBlock | null = null;
  let link = '';
  const re = /<\s*(\/?)\s*([a-zA-Z0-9]+)([^>]*)>|([^<]+)/g;
  let m = re.exec(html);
  while (m !== null) {
    if (m[4] !== undefined) {
      const text = decodeEntities(m[4]).replace(/\s+/g, ' ');
      if (text.trim().length > 0) {
        let target: HtmlBlock;
        if (cur === null) {
          target = new HtmlBlock('p', level);
          blocks.push(target);
        } else {
          target = cur;
        }
        target.pieces.push(new HtmlPiece(text, link));
        cur = target;
      }
    } else {
      const closing = m[1] === '/';
      const tag = m[2].toLowerCase();
      if (tag === 'ul' || tag === 'ol') {
        level += closing ? -1 : 1;
        cur = null;
      } else if (tag === 'li' || /^h\d$/.test(tag) || tag === 'p' || tag === 'div') {
        if (closing) {
          cur = null;
        } else if ((tag === 'p' || tag === 'div') && cur !== null && cur.pieces.length === 0) {
          // <li><p>text</p></li>: the paragraph is the list item's text
        } else {
          const b = new HtmlBlock(tag === 'li' ? 'li' : (tag.startsWith('h') ? 'h' : 'p'), level);
          blocks.push(b);
          cur = b;
        }
      } else if (tag === 'br') {
        cur = null;
      } else if (tag === 'a') {
        if (closing) {
          link = '';
        } else {
          const href = /href\s*=\s*"([^"]*)"/.exec(m[3]);
          link = href ? decodeEntities(href[1]) : '';
        }
      }
    }
    m = re.exec(html);
  }
  blocks.forEach((b: HtmlBlock) => {
    if (b.pieces.length > 0) {
      b.pieces[0].text = b.pieces[0].text.replace(/^\s+/, '');
      const last = b.pieces[b.pieces.length - 1];
      last.text = last.text.replace(/\s+$/, '');
    }
  });
  return blocks.filter((b: HtmlBlock) => b.pieces.some((p: HtmlPiece) => p.text.length > 0));
}

// the changelog HTML as plain text
export function htmlToText(html: string): string {
  return html.replace(/<li[^>]*>/gi, '• ').replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(p|li|h\d|div|ul|ol)>/gi, '\n').replace(/<[^>]+>/g, '')
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, '\'')
    .replace(/&amp;/g, '&').replace(/\n{3,}/g, '\n\n').trim();
}

async function fetchText(url: string): Promise<string> {
  const req = http.createHttp();
  try {
    const res = await req.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 30000,
      readTimeout: 30000
    });
    if (res.responseCode >= 400) {
      throw new Error(`HTTP ${res.responseCode}`);
    }
    return res.result as string;
  } finally {
    req.destroy();
  }
}

// tryGetUpdate(isNewRequest, onNoUpdates): a startup check needs 2+ app opens; "No updates found" only when asked
export async function tryGetUpdate(isNewRequest: boolean = false, toastWhenNone: boolean = true): Promise<void> {
  // disabled on HarmonyOS until the port has its own release channel (see UPDATES_AVAILABLE)
  if (!UPDATES_AVAILABLE) {
    return;
  }
  if (appSettings.appOpenCount < 2 && !isNewRequest) {
    return;
  }
  if (updateState.cancelled && !isNewRequest) {
    return;
  }
  const showDialog = appSettings.getBool(K_SHOW_UPDATE_DIALOG, false);
  Logger.log('checkForUpdates', 'start updates check');
  try {
    const parsed = parseChangelog(await fetchText(APP_CHANGELOG));
    updateState.tag = parsed[0];
    updateState.changelog = parsed[1];
    const need = isNeedUpdate(parsed[0], appSettings.getBool(K_ALLOW_BETAS, false));
    Logger.log('checkForUpdates', `isNeedUpdate = ${need}`);
    if (need) {
      updateState.available = true;
      // _showUpdateDialog = showDialog (the "Check for updates" switch), as in the source
      updateState.show = showDialog;
    } else if (toastWhenNone) {
      showToast(tr('no_updates'), 'Rounded.DownloadOff');
    }
  } catch (e) {
    Logger.error('checkForUpdates', e as Error);
    if (isNewRequest) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }
}

// DefaultUpdateSheet
@ComponentV2
export struct UpdateSheet {
  colors: ColorScheme = appSettings.colors;

  @Builder
  BlockText(b: HtmlBlock) {
    Text() {
      ForEach(b.pieces, (p: HtmlPiece) => {
        if (p.link.length > 0) {
          Span(p.text)
            .fontColor(this.colors.primary)
            .decoration({ type: TextDecorationType.Underline, color: this.colors.primary })
            .onClick(() => openUrl(p.link))
        } else {
          Span(p.text).fontColor(this.colors.onSurface)
        }
      }, (p: HtmlPiece, i: number) => `${i}_${p.text}`)
    }
    .fontSize(b.kind === 'h' ? 22 : 14)
    .fontWeight(b.kind === 'h' ? FontWeight.Bold : FontWeight.Normal)
    .lineHeight(b.kind === 'h' ? 30 : 20)
    .layoutWeight(1)
  }

  @Builder
  Changelog() {
    Scroll() {
      Column({ space: 2 }) {
        ForEach(htmlBlocks(updateState.changelog.trim()), (b: HtmlBlock, i: number) => {
          if (b.kind === 'li') {
            Row() {
              Text('•').fontSize(14).fontColor(this.colors.onSurface).margin({ right: 6 })
              this.BlockText(b)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .padding({ left: 8 + (Math.max(1, b.level) - 1) * 14 })
          } else {
            Row() {
              this.BlockText(b)
            }
            .width('100%')
            .margin({ top: i > 0 ? 10 : 0, bottom: b.kind === 'h' ? 10 : 0 })
          }
        }, (b: HtmlBlock, i: number) => `${i}_${b.kind}`)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 16, bottom: 10 })
      .borderRadius(16)
      .backgroundColor(this.colors.surfaceContainer)
    }
    .padding(12)
    .scrollBar(BarState.Off)
  }

  build() {
    ModalSheet({
      titleIcon: 'Rounded.ReleaseAlert',
      title: tr('new_version', updateState.tag),
      confirmText: tr('update'),
      confirmPrimary: true,
      onDismiss: () => {
        updateState.cancelled = true;
        updateState.show = false;
      },
      onConfirm: () => {
        openUrl(`${APP_RELEASES}/tag/${updateState.tag}`);
      },
      content: () => {
        this.Changelog()
      }
    })
  }
}
