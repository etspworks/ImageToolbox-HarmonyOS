// Screen.LibrariesInfo (LibrariesInfoContent + LibrariesContainer) and Screen.LibraryDetails (LibraryDetailsContent).
// The source lists its Gradle dependencies (AboutLibraries metadata generated at build time); this HarmonyOS app lists
// the open source code it actually ships: the ported app itself and the ohpm packages in oh_modules, each with its
// license file from rawfile/licenses. A tap opens the license text (or the link when there is no text).
import { util } from '@kit.ArkTS';
import { appSettings } from '../common/Settings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppNav } from '../common/Nav';
import { tr } from '../common/Strings';
import { AppIcon } from '../components/AppIcon';
import { byIndex } from '../components/Shapes';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { containerBorder, motion, navTransitions } from '../common/Container';
import { APP_GITHUB_LINK, openUrl } from './SettingsActions';

export class LibraryInfo {
  name: string;
  version: string;
  description: string;
  author: string;
  licenseName: string;
  licenseFile: string;
  link: string;
  // the copyright notice (year and holder), shown above the license text when the file does not carry it
  copyright: string;

  constructor(name: string, version: string, description: string, author: string, licenseName: string,
    licenseFile: string, link: string, copyright: string) {
    this.name = name;
    this.version = version;
    this.description = description;
    this.author = author;
    this.licenseName = licenseName;
    this.licenseFile = licenseFile;
    this.link = link;
    this.copyright = copyright;
  }
}

// sorted as the source: T8RIN's own first, then by name. The entries and copyright notices match NOTICE.
const LIBRARIES: LibraryInfo[] = [
  // the upstream README's license header; ImageToolbox also covers the upstream assets (fonts, emoji, LUTs, icons)
  new LibraryInfo('ImageToolbox', '4.2.0',
    'Image Resizer, Converter and Editor. This HarmonyOS app is a port of it.',
    'T8RIN', 'Apache License 2.0', 'licenses/apache_2_0.txt', APP_GITHUB_LINK, 'Designed and developed by 2023 T8RIN'),
  // digest tables in cpp/digests.cpp (Tiger, DSTU 7564, GOST R 34.11, Haraka, GOST 28147-89 S-box)
  new LibraryInfo('Bouncy Castle Crypto APIs', '',
    'Tiger, Kupyna (DSTU 7564), Streebog (GOST R 34.11-2012), GOST R 34.11-94 and Haraka digest tables used by Checksum Tools.',
    'The Legion of the Bouncy Castle Inc.', 'MIT License', 'licenses/mit_bouncycastle.txt',
    'https://www.bouncycastle.org', 'Copyright (c) 2000-2026 The Legion of the Bouncy Castle Inc.'),
  // rawfile/code-preview/themes
  new LibraryInfo('highlight.js', '11.11.1',
    'Syntax highlighting for the Web. Its colour themes style the Code Preview tool.',
    'Ivan Sagalaev', 'BSD 3-Clause License', 'code-preview/themes/LICENSE', 'https://github.com/highlightjs/highlight.js',
    'Copyright (c) 2006, Ivan Sagalaev.'),
  // oh_modules/@ohos/lottie/LICENSE is lottie-web's
  new LibraryInfo('lottie', '2.0.38',
    'Lottie for OpenHarmony: renders Adobe After Effects animations exported as JSON with Bodymovin.',
    'ohos_tpc', 'MIT License', 'licenses/mit_lottie.txt', 'https://gitcode.com/CPF-ApplicationTPC/lottieArkTS',
    'Copyright (c) 2015 Bodymovin'),
  new LibraryInfo('lottie-web', '5.10.2',
    'Render After Effects animations natively on Web, Android and iOS, and React Native.',
    'Airbnb', 'MIT License', 'licenses/mit_lottie.txt', 'https://github.com/airbnb/lottie-web',
    'Copyright (c) 2015 Bodymovin'),
];

// the copyright notice as the first paragraph unless the license file already carries it; the Apache appendix
// template "Copyright [yyyy] [name of copyright owner]" is filled in with it
function withCopyright(text: string, copyright: string): string[] {
  if (copyright.length === 0 || text.indexOf(copyright) >= 0) {
    return licenseParagraphs(text);
  }
  return [copyright].concat(licenseParagraphs(text.replace('Copyright [yyyy] [name of copyright owner]', copyright)));
}

function readLicense(file: string): string {
  try {
    const ctx = AppStorage.get<Context>('abilityContext');
    if (!ctx) {
      return '';
    }
    const bytes = ctx.resourceManager.getRawFileContentSync(file);
    return new util.TextDecoder('utf-8').decodeToString(bytes);
  } catch (e) {
    return '';
  }
}

// trimIndent of the license file: the common leading indentation is removed
function trimIndent(text: string): string {
  const lines = text.replace(/\r/g, '').split('\n');
  let min = 1000;
  lines.forEach((l: string) => {
    if (l.trim().length > 0) {
      const m = l.match(/^ */);
      min = Math.min(min, m ? m[0].length : 0);
    }
  });
  return lines.map((l: string) => l.substring(Math.min(min, l.length))).join('\n').trim();
}

// HtmlText of htmlReadyLicenseContent: a paragraph's lines flow together (the header block keeps its lines),
// indentation is dropped, paragraphs stay apart by an empty line
function licenseParagraphs(text: string): string[] {
  return text.split(/\n[ \t]*\n/).map((p: string, i: number) => {
    const lines = p.split('\n').map((l: string) => l.trim()).filter((l: string) => l.length > 0);
    return i === 0 ? lines.join('\n') : lines.join(' ');
  }).filter((p: string) => p.length > 0);
}

class TextPart {
  text: string;
  url: boolean;

  constructor(text: string, url: boolean) {
    this.text = text;
    this.url = url;
  }
}

// links in the text are underlined in the primary colour and open on tap
function linkParts(p: string): TextPart[] {
  const out: TextPart[] = [];
  const re = /https?:\/\/[^\s<>"]+[^\s<>".,;:)]/g;
  let last = 0;
  let m: RegExpExecArray | null = re.exec(p);
  while (m !== null) {
    if (m.index > last) {
      out.push(new TextPart(p.substring(last, m.index), false));
    }
    out.push(new TextPart(m[0], true));
    last = m.index + m[0].length;
    m = re.exec(p);
  }
  if (last < p.length) {
    out.push(new TextPart(p.substring(last), false));
  }
  return out;
}

@Builder
export function LibrariesPageBuilder(name: string, param: Object) {
  LibrariesPage()
}

@ComponentV2
export struct LibrariesPage {
  @Local collapse: number = 0;
  @Local navX: number = 0;
  private scroller: Scroller = new Scroller();
  colors: ColorScheme = appSettings.colors;
  navBarHeight: number = AppStorage.get<number>('navBarHeight') ?? 0;

  open(lib: LibraryInfo): void {
    if (lib.licenseFile.length > 0) {
      AppNav.open('LibraryDetails', lib);
    } else if (lib.link.length > 0) {
      openUrl(lib.link);
    }
  }

  @Builder
  Chip(text: string, bg: string, fg: string, fontSize: number) {
    Text(text)
      .fontSize(fontSize)
      .fontWeight(FontWeight.Medium)
      .fontColor(fg)
      .maxLines(1)
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .constraintSize({ minHeight: 24 })
      .borderRadius(8)
      .backgroundColor(bg)
  }

  @Builder
  Item(lib: LibraryInfo, index: number, size: number) {
    Column() {
      Row() {
        Text(lib.name)
          .fontSize(22)
          .fontWeight(600)
          .fontColor(this.colors.onSurface)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (lib.version.length > 0) {
          Row() {
            this.Chip(lib.version, hexAlpha(this.colors.secondaryContainer, 0.5), this.colors.onSecondaryContainer, 12)
          }
          .margin({ left: 16 })
        }
      }
      .width('100%')

      if (lib.description.length > 0) {
        Text(lib.description)
          .fontSize(12)
          .fontColor(this.colors.onSurface)
          .width('100%')
          .margin({ top: 12 })
      }
      Row() {
        // the chip keeps its full text; the author takes the rest (narrower screen than the source's)
        this.Chip(lib.licenseName, this.colors.primary, this.colors.onPrimary, 14)
        Text(lib.author)
          .fontSize(14)
          .fontColor(this.colors.onSurface)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.End)
          .layoutWeight(1)
          .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .margin({ top: 4 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(byIndex(index, LIBRARIES.length))
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .stateStyles({
      pressed: {
        .borderRadius(16)
      }
    })
    .animation({ duration: motion(150) })
    .onClick(() => this.open(lib))
  }

  build() {
    NavDestination() {
      Column() {
        LargeTopBar({ title: tr('open_source_licenses'), collapse: this.collapse })
        Scroll(this.scroller) {
          Column({ space: 4 }) {
            ForEach(LIBRARIES, (lib: LibraryInfo, i: number) => {
              this.Item(lib, i, LIBRARIES.length)
            }, (lib: LibraryInfo) => lib.name)
          }
          .padding({ left: 12, right: 12, top: 12, bottom: 12 + this.navBarHeight })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
    }
    .hideTitleBar(true)
    .translate({ x: `${this.navX}%` })
    .customTransition((op: NavigationOperation, isEnter: boolean) =>
      navTransitions(op, isEnter, (x: number) => {
        this.navX = x;
      }))
    .onBackPressed(() => {
      AppNav.popped();
      return false;
    })
  }
}

@Builder
export function LibraryDetailsPageBuilder(name: string, param: Object) {
  LibraryDetailsPage({ lib: param as LibraryInfo })
}

@ComponentV2
export struct LibraryDetailsPage {
  @Param lib: LibraryInfo = LIBRARIES[0];
  @Local collapse: number = 0;
  @Local navX: number = 0;
  @Local text: string = '';
  private scroller: Scroller = new Scroller();
  colors: ColorScheme = appSettings.colors;
  navBarHeight: number = AppStorage.get<number>('navBarHeight') ?? 0;

  aboutToAppear(): void {
    this.text = trimIndent(readLicense(this.lib.licenseFile));
  }

  @Builder
  OpenLink() {
    if (this.lib.link.length > 0) {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.OpenInNew', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.lib.link)
      .onClick(() => openUrl(this.lib.link))
    }
  }

  build() {
    NavDestination() {
      Column() {
        LargeTopBar({
          title: this.lib.name,
          collapse: this.collapse,
          emoji: this.lib.link.length > 0 ? '' : 'show',
          actions: () => {
            this.OpenLink()
          }
        })
        Scroll(this.scroller) {
          Column({ space: 24 }) {
            // SelectionContainer { HtmlText(...) } in a container
            ForEach(withCopyright(this.text, this.lib.copyright), (p: string) => {
              Text() {
                ForEach(linkParts(p), (part: TextPart) => {
                  if (part.url) {
                    Span(part.text)
                      .fontColor(this.colors.primary)
                      .decoration({ type: TextDecorationType.Underline, color: this.colors.primary })
                      .onClick(() => openUrl(part.text))
                  } else {
                    Span(part.text)
                  }
                }, (part: TextPart, i: number) => `${i}-${part.text}`)
              }
              .fontSize(16)
              .lineHeight(24)
              .fontColor(this.colors.onSurface)
              .copyOption(CopyOptions.LocalDevice)
              .width('100%')
            }, (p: string, i: number) => `${i}`)
          }
          .padding(12)
          .borderRadius(20)
          .border(containerBorder(this.colors))
          .backgroundColor(this.colors.surfaceContainerLow)
          .margin({ left: 12, right: 12, top: 12, bottom: 12 + this.navBarHeight })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
    }
    .hideTitleBar(true)
    .translate({ x: `${this.navX}%` })
    .customTransition((op: NavigationOperation, isEnter: boolean) =>
      navTransitions(op, isEnter, (x: number) => {
        this.navX = x;
      }))
    .onBackPressed(() => {
      AppNav.popped();
      return false;
    })
  }
}
