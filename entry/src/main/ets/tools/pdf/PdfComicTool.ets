// Comic book to PDF (81, routed as PDF_ROUTE + 81): ComicToPdfToolContent + ComicToPdfToolComponent of
// feature/pdf-tools presentation/comic_to_pdf.
import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme, hexAlpha } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { containerBorder, motion } from '../../common/Container';
import { AppIcon } from '../../components/AppIcon';
import { AppSwitch } from '../../components/AppSwitch';
import { IconBox } from '../../components/IconBox';
import { ButtonGroup } from '../../components/ButtonGroup';
import { DataSelector } from '../../components/DataSelector';
import { QualitySelector } from '../../components/PresetSelector';
import { showToast } from '../../common/Toast';
import {
  COMIC_LTR, COMIC_RTL, ComicParams, convertComicBookToPdf, displayName, fileSizeOf, isSupportedComicArchive,
  PAGE_SIZES, PageSizeInfo
} from '../../common/PdfOps';
import { humanSize, PdfScaffold } from './PdfScaffold';

// CloverShape (200 x 200 path) scaled to size vp, in px
function cloverPath(size: number): string {
  const k = vp2px(size) / 200;
  const p = (x: number, y: number): string => `${(x * k).toFixed(2)} ${(y * k).toFixed(2)}`;
  return `M${p(12, 100)} C${p(12, 76)} ${p(0, 77.6142)} ${p(0, 50)} C${p(0, 22.3858)} ${p(22.3858, 0)} ${p(50, 0)} ` +
    `C${p(77.6142, 0)} ${p(76, 12)} ${p(100, 12)} C${p(124, 12)} ${p(122.3858, 0)} ${p(150, 0)} ` +
    `C${p(177.6142, 0)} ${p(200, 22.3858)} ${p(200, 50)} C${p(200, 77.6142)} ${p(188, 76)} ${p(188, 100)} ` +
    `C${p(188, 124)} ${p(200, 122.3858)} ${p(200, 150)} C${p(200, 177.6142)} ${p(177.6142, 200)} ${p(150, 200)} ` +
    `C${p(122.3858, 200)} ${p(124, 188)} ${p(100, 188)} C${p(76, 188)} ${p(77.6142, 200)} ${p(50, 200)} ` +
    `C${p(22.3858, 200)} ${p(0, 177.6142)} ${p(0, 150)} C${p(0, 122.3858)} ${p(12, 124)} ${p(12, 100)} Z`;
}

// rememberFilePicker(MimeType.All)
async function pickAnyFile(): Promise<string | undefined> {
  const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  const opts = new picker.DocumentSelectOptions();
  opts.maxSelectNumber = 1;
  try {
    const r = await new picker.DocumentViewPicker(ctx).select(opts);
    return r.length > 0 ? r[0] : undefined;
  } catch (e) {
    return undefined;
  }
}

@Builder
function Gap() {
  Column().width('100%').height(0)
}

const R_TOP: BorderRadiuses = { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 };
const R_CENTER: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
const R_BOTTOM: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 };

@ComponentV2
export struct PdfComicTool {
  @Param initialUris: string[] = [];
  @Local uri: string = '';
  @Local passphrase: string = '';
  @Local reverse: boolean = false;
  @Local readingDir: number = COMIC_LTR;
  @Local split: boolean = false;
  @Local skipCover: boolean = false;
  @Local quality: number = 100;
  // 0 = Auto, else PAGE_SIZES[i - 1]
  @Local sizeIndex: number = 0;
  @Local changed: boolean = false;
  @Local pwFocused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    const first = this.initialUris.length > 0 ? this.initialUris[0] : '';
    if (first.length > 0 && isSupportedComicArchive(first)) {
      this.uri = first;
      this.changed = true;
    }
  }

  setUri(u: string): void {
    if (!isSupportedComicArchive(u)) {
      showToast(tr('select_comic_archive_to_start'), 'Outlined.Manga');
      return;
    }
    this.changed = true;
    this.uri = u;
  }

  async pick(): Promise<void> {
    const u = await pickAnyFile();
    if (u !== undefined) {
      this.setUri(u);
    }
  }

  async produce(): Promise<string[]> {
    const p = new ComicParams();
    p.reversePageOrder = this.reverse;
    p.readingDirection = this.readingDir;
    p.splitWidePages = this.split;
    p.skipCover = this.skipCover;
    p.quality = this.quality;
    p.pageSize = this.sizeIndex === 0 ? undefined : PAGE_SIZES[this.sizeIndex - 1];
    return [await convertComicBookToPdf(this.uri, this.passphrase.trim().length > 0 ? this.passphrase : undefined, p)];
  }

  // createTargetFilename: "<name without extension>.pdf"
  targetName(): string {
    const n = displayName(this.uri);
    return `${n.lastIndexOf('.') > 0 ? n.substring(0, n.lastIndexOf('.')) : n}.pdf`;
  }

  // FileSelector: PreferenceItemOverload with the file's picture (CloverShape, 48 vp; a TwoTone.File on
  // secondaryContainer 50 % when it is not an image) and MiniEdit at the end; a tap picks another file
  @Builder
  FileSelector() {
    Row() {
      Stack() {
        AppIcon({ name: 'TwoTone.File', color: this.colors.onSurface, iconSize: 32 })
      }
      .width(48)
      .height(48)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.5))
      .clipShape(new Path().commands(cloverPath(48)))
      .margin({ right: 16 })

      Column() {
        Text(this.uri.length > 0 ? displayName(this.uri) : tr('comic_to_pdf'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        Text(this.uri.length > 0 ? humanSize(fileSizeOf(this.uri)) : tr('comic_to_pdf_sub'))
          .fontSize(12)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface, iconSize: 24 })
        .margin({ left: 8 })
        .accessibilityText(tr('edit'))
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .onClick(() => {
      this.pick();
    })
  }

  // PreferenceRowSwitch with a start icon
  @Builder
  SwitchRow(icon: string, title: string, sub: string, checked: () => boolean, radius: BorderRadiuses,
    toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(sub).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({ checked: checked(), interactive: true, onChange: () => toggle() })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .onClick(() => toggle())
  }

  @Builder
  Controls() {
    this.FileSelector()
    Gap()
    Column({ space: 4 }) {
      this.SwitchRow('Outlined.SwapVerticalCircle', tr('reverse_page_order'), tr('reverse_page_order_sub'),
        () => this.reverse, R_TOP, () => {
          this.reverse = !this.reverse;
          this.changed = true;
        })
      this.SwitchRow('Outlined.ScissorsSmall', tr('split_wide_comic_pages'), tr('split_wide_comic_pages_sub'),
        () => this.split, R_CENTER, () => {
          this.split = !this.split;
          this.changed = true;
        })
      Column() {
        ButtonGroup({
          title: tr('reading_direction'),
          entries: [tr('left_to_right'), tr('right_to_left')],
          selected: this.readingDir,
          onSelect: (i: number) => {
            this.readingDir = i === 0 ? COMIC_LTR : COMIC_RTL;
            this.changed = true;
          }
        })
      }
      .width('100%')
      .borderRadius(R_CENTER)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)

      this.SwitchRow('Outlined.Book2', tr('skip_comic_cover'), tr('skip_comic_cover_sub'),
        () => this.skipCover, R_BOTTOM, () => {
          this.skipCover = !this.skipCover;
          this.changed = true;
        })
    }
    .width('100%')

    Gap()
    QualitySelector({
      value: this.quality,
      onValueChange: (v: number) => {
        this.quality = Math.round(v);
        this.changed = true;
      }
    })
    Column() {
      DataSelector({
        title: tr('page_size'),
        icon: 'Outlined.Receipt',
        entries: [tr('auto')].concat(PAGE_SIZES.map((p: PageSizeInfo) => p.name)),
        selected: this.sizeIndex,
        spanCount: 3,
        onSelect: (i: number) => {
          this.sizeIndex = i;
          this.changed = true;
        }
      })
    }
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))

    Gap()
    // RoundedTextField(password_optional, Rounded.Password start icon, hidden characters) in a container
    Column() {
      Row() {
        AppIcon({ name: 'Rounded.Password', color: this.colors.onSurfaceVariant })
          .margin({ left: 12 })
        Stack({ alignContent: Alignment.TopStart }) {
          TextInput({ text: this.passphrase })
            .type(InputType.Password)
            .showPasswordIcon(false)
            .enterKeyType(EnterKeyType.Done)
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding({ left: 12, right: 12, top: 22, bottom: 6 })
            .height(56)
            .onFocus(() => {
              this.pwFocused = true;
            })
            .onBlur(() => {
              this.pwFocused = false;
            })
            .onChange((v: string) => {
              if (v !== this.passphrase) {
                this.passphrase = v;
                this.changed = true;
              }
            })
          Text(tr('password_optional'))
            .fontSize(this.passphrase.length === 0 && !this.pwFocused ? 16 : 12)
            .fontColor(this.pwFocused ? this.colors.primary : this.colors.onSurfaceVariant)
            .margin({ left: 12, top: this.passphrase.length === 0 && !this.pwFocused ? 17 : 6 })
            .hitTestBehavior(HitTestMode.None)
            .animation({ duration: motion(150) })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .borderRadius(16)
      .border({ width: this.pwFocused ? 2 : 1, color: this.pwFocused ? this.colors.primary : this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .padding(8)
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  build() {
    PdfScaffold({
      title: tr('comic_to_pdf'),
      noDataIcon: 'TwoTone.Manga',
      canShowScreenData: this.uri.length > 0,
      haveChanges: this.changed,
      onSaved: () => {
        this.changed = false;
      },
      onPick: () => {
        this.pick();
      },
      targetName: () => this.targetName(),
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}
