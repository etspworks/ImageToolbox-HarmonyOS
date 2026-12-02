// PDF tools on the page structure: Merge, Split, Remove pages, Rotate, Rearrange, Protect, Unlock, Repair
// (feature/pdf-tools presentation/<tool>/<Tool>Content + screenLogic/<Tool>Component).
import { picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { blendArgb, ColorScheme, hexAlpha } from '../../common/Theme';
import { AppIcon } from '../../components/AppIcon';
import { IconBox } from '../../components/IconBox';
import { containerBorder, motion } from '../../common/Container';
import {
  CHECK_NEEDS_PASSWORD, CHECK_UNLOCKED, checkPdf, mergePdfs, openDocument, PdfSession, protectPdf,
  rearrangePdf, removePdfPages, repairPdf, rotatePdf, splitPdf, tempName, unlockPdf
} from '../../common/PdfOps';
import { PdfPreviewItem, PdfScaffold } from './PdfScaffold';
import {
  GRID_REMOVE, GRID_ROTATE, loadPageThumbs, PageSelectionItem, PdfFileReorderList, PdfPagesGrid,
  PdfPagesRearrangeGrid, PdfPagesSelection, toggleIn
} from './PdfWidgets';

// rememberFilePicker(MimeType.Pdf)
export async function pickPdfFiles(max: number): Promise<string[]> {
  const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  const opts = new picker.DocumentSelectOptions();
  opts.maxSelectNumber = max;
  opts.fileSuffixFilters = ['PDF|.pdf'];
  try {
    return await new picker.DocumentViewPicker(ctx).select(opts);
  } catch (e) {
    return [];
  }
}

// BasePdfToolComponent.checkPdf for a single-file tool: the uri to use (a decrypted copy after a password),
// or '' with the password dialog requested
export class CheckedUri {
  uri: string = '';
  needsPassword: boolean = false;
}

export function checkedUri(uri: string): CheckedUri {
  const r = new CheckedUri();
  const c = checkPdf(uri);
  if (c.result === CHECK_NEEDS_PASSWORD) {
    r.needsPassword = true;
    r.uri = uri;
  } else if (c.result === CHECK_UNLOCKED) {
    PdfSession.masterPassword = undefined;
    r.uri = c.decryptedPath;
  } else {
    r.uri = uri;
  }
  return r;
}

// Spacer(8.dp) in the controls column (whose items are already 8 apart). Not a Blank: a Blank grows to fill
// its Column, which pinned the scroll content to the viewport height so long content could not scroll.
@Builder
function Gap() {
  Column().width('100%').height(0)
}

// InfoContainer
@Builder
export function InfoBox(text: string, colors: ColorScheme) {
  Row() {
    AppIcon({ name: 'Outlined.Info', color: hexAlpha(colors.onSecondaryContainer, 0.5) }).margin({ right: 8 })
    Text(text)
      .fontSize(12)
      .lineHeight(14)
      .fontWeight(FontWeight.Medium)
      .textAlign(TextAlign.Center)
      .fontColor(hexAlpha(colors.onSecondaryContainer, 0.5))
      .layoutWeight(1)
  }
  .width('100%')
  .padding(12)
  .borderRadius(16)
  .backgroundColor(colors.surfaceContainerLow)
}

// ------------------------------------------------------------------------------------------- Merge

@ComponentV2
export struct MergePdfTool {
  @Param initialUris: string[] = [];
  @Local uris: string[] = [];
  @Local changed: boolean = false;

  aboutToAppear(): void {
    this.uris = this.initialUris;
    this.changed = this.initialUris.length > 0;
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(50);
    if (r.length > 0) {
      this.uris = r;
      this.changed = true;
    }
  }

  async add(): Promise<void> {
    const r = await pickPdfFiles(50);
    this.uris = Array.from(new Set(this.uris.concat(r)));
  }

  @Builder
  Controls() {
    PdfFileReorderList({
      files: this.uris,
      onReorder: (l: string[]) => {
        this.uris = l;
        this.changed = true;
      },
      onAdd: () => {
        this.add();
      },
      onRemoveAt: (i: number) => {
        this.uris = this.uris.filter((_u: string, k: number) => k !== i);
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('merge_pdf'),
      noDataIcon: 'TwoTone.ImageCombine',
      // no getKey(): createTempName("") -> PDF_<timestamp>_<rand>.pdf, while the shared file is "..._merged_..."
      targetName: () => tempName(''),
      canShowScreenData: this.uris.length > 0,
      haveChanges: this.changed,
      onSaved: () => {
        this.changed = false;
      },
      onPick: () => {
        this.pick();
      },
      produce: async () => [mergePdfs(this.uris)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- single-file base

@ObservedV2
export class PdfInput {
  @Trace uri: string = '';
  @Trace pageCount: number = 0;
  @Trace thumbs: image.PixelMap[] = [];
  @Trace askPassword: boolean = false;
  @Trace changed: boolean = false;
  private original: string = '';

  // setUri: check the PDF (password / decrypted copy), then its pages
  set(u: string, withThumbs: boolean): void {
    this.askPassword = false;
    if (u.length === 0) {
      this.uri = '';
      this.pageCount = 0;
      this.thumbs = [];
      this.changed = false;
      return;
    }
    this.original = u;
    const c = checkedUri(u);
    this.uri = c.uri;
    this.changed = true;
    if (c.needsPassword) {
      this.pageCount = 0;
      this.thumbs = [];
      this.askPassword = true;
      return;
    }
    try {
      const doc = openDocument(this.uri);
      this.pageCount = doc.getPageCount();
      doc.releaseDocument();
    } catch (e) {
      this.pageCount = 0;
    }
    this.thumbs = withThumbs ? loadPageThumbs(this.uri, 360) : [];
  }

  // onFilledPassword: setUri(uri) again with the master password
  retry(withThumbs: boolean): void {
    this.set(this.original, withThumbs);
  }
}

// ------------------------------------------------------------------------------------------- Split

@ComponentV2
export struct SplitPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local pages: number[] | undefined = undefined;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, true);
    this.pages = undefined;
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  @Builder
  TopActions() {
    Row() {
      if ((this.pages?.length ?? 0) !== this.input.pageCount) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.SelectAll', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .backgroundColor(Color.Transparent)
        .accessibilityText('Select All')
        .onClick(() => {
          this.pages = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
        })
      }
      if ((this.pages?.length ?? 0) !== 0) {
        Row() {
          Text(`${this.pages?.length ?? 0}`)
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 8 })
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('close'))
          .onClick(() => {
            this.pages = [];
          })
        }
        .padding({ left: 12 })
        .margin(8)
        .borderRadius(24)
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
    }
  }

  @Builder
  Preview() {
    PdfPagesSelection({
      thumbs: this.input.thumbs,
      selected: this.pages ?? [],
      onToggle: (i: number) => {
        this.pages = toggleIn(this.pages ?? [], i).sort((a: number, b: number) => a - b);
      }
    })
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.setUri('')
    })
    Gap()
    PageSelectionItem({
      value: this.pages,
      pageCount: this.input.pageCount,
      onValueChange: (p: number[]) => {
        this.pages = p;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('split_pdf'),
      noDataIcon: 'TwoTone.SplitAlt',
      canShowScreenData: this.input.uri.length > 0,
      canSave: (this.pages?.length ?? 0) > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(true),
      produce: async () => [splitPdf(this.input.uri, this.pages)],
      topActions: () => {
        this.TopActions()
      },
      preview: () => {
        this.Preview()
      },
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Remove pages

@ComponentV2
export struct RemovePagesPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local toDelete: number[] = [];

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, true);
    this.toDelete = [];
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.setUri('')
    })
    Gap()
    PdfPagesGrid({
      mode: GRID_REMOVE,
      thumbs: this.input.thumbs,
      marked: this.toDelete,
      onClickPage: (i: number) => {
        this.toDelete = toggleIn(this.toDelete, i);
      },
      onClearAll: () => {
        this.toDelete = [];
      },
      onUpdatePages: (p: number[]) => {
        this.toDelete = p;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('remove_pages_pdf'),
      noDataIcon: 'TwoTone.DeleteSweep',
      canShowScreenData: this.input.uri.length > 0,
      canSave: this.toDelete.length < this.input.pageCount,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(true),
      produce: async () => [removePdfPages(this.input.uri, this.toDelete)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Rotate

@ComponentV2
export struct RotatePdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local rotations: number[] = [];

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, true);
    this.rotations = Array.from<number>({ length: this.input.pageCount }).map(() => 0);
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  // detectPdfAutoRotations: every page turned to the rotation most pages have
  autoRotate(): void {
    try {
      const doc = openDocument(this.input.uri);
      const rots: number[] = [];
      for (let i = 0; i < doc.getPageCount(); i++) {
        rots.push(((doc.getPage(i).getRotation() % 360) + 360) % 360);
      }
      doc.releaseDocument();
      const counts = new Map<number, number>();
      rots.forEach((r: number) => counts.set(r, (counts.get(r) ?? 0) + 1));
      let majority = 0;
      let best = -1;
      counts.forEach((c: number, r: number) => {
        if (c > best) {
          best = c;
          majority = r;
        }
      });
      this.rotations = rots.map((r: number) => ((majority - r) + 360) % 360);
    } catch (e) {
    }
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.setUri('')
    })
    Gap()
    PdfPagesGrid({
      mode: GRID_ROTATE,
      thumbs: this.input.thumbs,
      rotations: this.rotations,
      onClickPage: (i: number) => {
        this.rotations = this.rotations.map((r: number, k: number) => k === i ? (r + 90) % 360 : r);
      },
      onRotateAll: () => {
        this.rotations = this.rotations.map((r: number) => (r + 90) % 360);
      },
      onClearAll: () => {
        this.rotations = this.rotations.map(() => 0);
      },
      onAuto: () => this.autoRotate()
    })
  }

  build() {
    PdfScaffold({
      title: tr('rotate_pdf'),
      noDataIcon: 'TwoTone.Rotate90Cw',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => {
        this.input.retry(true);
        this.rotations = Array.from<number>({ length: this.input.pageCount }).map(() => 0);
      },
      produce: async () => [rotatePdf(this.input.uri, this.rotations)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Rearrange

@ComponentV2
export struct RearrangePdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local order: number[] = [];

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.input.set(u, true);
    this.order = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.setUri('')
    })
    Gap()
    PdfPagesRearrangeGrid({
      thumbs: this.input.thumbs,
      order: this.order,
      onReorder: (o: number[]) => {
        this.order = o;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('rearrange_pdf'),
      noDataIcon: 'TwoTone.SwapVerticalCircle',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => {
        this.input.retry(true);
        this.order = Array.from<number>({ length: this.input.pageCount }).map((_v: number, i: number) => i);
      },
      produce: async () => [rearrangePdf(this.input.uri, this.order)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Protect

// RandomStringGenerator.generate(18)
function randomPassword(n: number): string {
  const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  let s = '';
  for (let i = 0; i < n; i++) {
    s += chars.charAt(Math.floor(Math.random() * chars.length));
  }
  return s;
}

@ComponentV2
export struct ProtectPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local password: string = '';
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  // RoundedTextField(label = password) with shuffle (start) and cancel (end) in a container
  @Builder
  PasswordField() {
    Column() {
      Row() {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Shuffle', color: this.colors.onSecondaryContainer })
        }
        .width(48)
        .height(48)
        .margin({ left: 4 })
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('shuffle'))
        .onClick(() => {
          this.password = randomPassword(18);
        })
        // OutlinedTextField label: the placeholder while empty and unfocused, floated above the text otherwise
        Stack({ alignContent: Alignment.TopStart }) {
          TextArea({ text: this.password })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .backgroundColor(Color.Transparent)
            .padding({ left: 4, right: 4, top: 26, bottom: 10 })
            .constraintSize({ minHeight: 56 })
            .onFocus(() => {
              this.focused = true;
            })
            .onBlur(() => {
              this.focused = false;
            })
            .onChange((v: string) => {
              this.password = v;
            })
          Text(tr('password'))
            .fontSize(this.password.length === 0 && !this.focused ? 16 : 12)
            .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
            .margin({ left: 4, top: this.password.length === 0 && !this.focused ? 17 : 8 })
            .hitTestBehavior(HitTestMode.None)
            .animation({ duration: motion(150) })
        }
        .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Cancel', color: this.colors.onSecondaryContainer })
        }
        .width(48)
        .height(48)
        .margin({ right: 4 })
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('cancel'))
        .onClick(() => {
          this.password = '';
        })
      }
      .width('100%')
      .borderRadius(16)
      .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .padding(8)
    .borderRadius(16)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Gap()
    this.PasswordField()
  }

  build() {
    PdfScaffold({
      title: tr('protect_pdf'),
      noDataIcon: 'TwoTone.ShieldLock',
      canShowScreenData: this.input.uri.length > 0,
      canSave: this.password.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: async () => [protectPdf(this.input.uri, this.password)],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Unlock

@ComponentV2
export struct UnlockPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  // Green.blend(Black, 0.4) with its inverse as the content colour
  // Green = 0xFFBADB94.harmonizeWithPrimary(0.2); icon container = container.blend(Black, 0.15)
  successContainer(): string {
    const green = blendArgb('#FFBADB94', this.colors.primary, 0.2);
    return blendArgb(green, '#FF000000', 0.4);
  }

  @Builder
  Success() {
    Row() {
      IconBox({
        name: 'Outlined.CheckCircle', contentColor: '#FFFFFFFF',
        containerColor: blendArgb(this.successContainer(), '#FF000000', 0.15)
      })
      Column() {
        Text(tr('success')).fontSize(16).fontWeight(FontWeight.Medium).fontColor('#FFFFFFFF')
        Text(tr('pdf_unlocked')).fontSize(12).fontColor('#FFFFFFFF').opacity(0.5).margin({ top: 2 })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 16 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.successContainer())
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    if (this.input.pageCount !== 0) {
      Gap()
      this.Success()
    }
  }

  build() {
    PdfScaffold({
      title: tr('unlock_pdf'),
      noDataIcon: 'TwoTone.KeyVariant',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: async () => [unlockPdf(this.input.uri, '')],
      controls: () => {
        this.Controls()
      }
    })
  }
}

// ------------------------------------------------------------------------------------------- Repair

@ComponentV2
export struct RepairPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.input.set(this.initialUris[0], false);
    }
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.input.set(r[0], false);
    }
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Gap()
    InfoBox(tr('repair_info'), this.colors)
  }

  build() {
    PdfScaffold({
      title: tr('repair_pdf'),
      noDataIcon: 'TwoTone.Build',
      canShowScreenData: this.input.uri.length > 0,
      haveChanges: this.input.changed,
      onSaved: () => {
        this.input.changed = false;
      },
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => this.input.retry(false),
      produce: async () => [repairPdf(this.input.uri)],
      controls: () => {
        this.Controls()
      }
    })
  }
}
