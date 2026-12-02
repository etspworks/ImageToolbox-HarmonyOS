// Pieces of the filter templates UI shared by the add-filter sheet and the template sheets (kept apart from
// AddFiltersSheet so the two don't import each other): template preview, the Templates tab, QR / file import.
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { buttonShadow, containerBorder } from '../common/Container';
import { loadImage } from '../common/ImageCore';
import { showToast } from '../common/Toast';
import { FilterInstance, toSteps } from '../common/filters/FilterModel';
import { applyChain } from '../common/filters/FilterTask';
import {
  addTemplateFilterFromString, addTemplateFiltersFromData, encodeTemplateFilter, sortedTemplates, TemplateFilter
} from '../common/filters/FilterTemplates';
import { AppIcon } from './AppIcon';
import { TransparencyChecker } from './Checker';
import { byIndex } from './Shapes';

export function abilityCtx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

export function bytesBuffer(b: Uint8Array): ArrayBuffer {
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
}

function currentModel(): string {
  return appSettings.str('FILTER_PREVIEW_MODEL', '0');
}

// the filter preview model ("0" / "1" = the bundled pictures, else a file) at most maxSide px
export async function loadModel(model: string, maxSide: number): Promise<image.PixelMap | undefined> {
  try {
    let src: image.ImageSource;
    if (model === '0' || model === '1') {
      const bytes = await abilityCtx().resourceManager.getMediaContent(model === '0' ?
        $r('app.media.filter_preview_source').id : $r('app.media.filter_preview_source_3').id);
      src = image.createImageSource(bytesBuffer(bytes));
    } else {
      src = image.createImageSource(model);
    }
    const info = src.getImageInfoSync();
    const k = Math.min(1, maxSide / Math.max(1, Math.max(info.size.width, info.size.height)));
    const pm = await src.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(info.size.width * k)),
        height: Math.max(1, Math.round(info.size.height * k))
      },
      editable: true
    });
    src.release();
    return pm;
  } catch (e) {
    return model !== '0' ? loadModel('0', maxSide) : undefined;
  }
}

export async function loadPreviewBase(selectedUri: string, maxSide: number): Promise<image.PixelMap | undefined> {
  if (selectedUri.length === 0) {
    return loadModel(currentModel(), maxSide);
  }
  try {
    const li = await loadImage(selectedUri);
    const pm = li.pixelMap!;
    const k = maxSide / Math.max(1, Math.max(li.width, li.height));
    if (k < 1) {
      await pm.scale(k, k);
    }
    return pm;
  } catch (e) {
    return undefined;
  }
}

export async function renderTemplate(base: image.PixelMap, filters: FilterInstance[]): Promise<image.PixelMap> {
  const w = base.getImageInfoSync().size.width;
  return applyChain(base, toSteps(filters), w / 1000);
}

// TemplateFilterPreviewItem: the preview model through the template at 300 px (cached per template + model)
const previewCache: Map<string, image.PixelMap> = new Map();
let previewBase: image.PixelMap | undefined = undefined;
let previewBaseModel: string = '';

async function templatePreview(t: TemplateFilter): Promise<image.PixelMap | undefined> {
  const model = currentModel();
  const key = model + '|' + encodeTemplateFilter(t);
  const c = previewCache.get(key);
  if (c !== undefined) {
    return c;
  }
  if (previewBase === undefined || previewBaseModel !== model) {
    previewBase = await loadModel(model, 300);
    previewBaseModel = model;
  }
  if (previewBase === undefined) {
    return undefined;
  }
  const pm = await renderTemplate(previewBase, t.filters);
  previewCache.set(key, pm);
  return pm;
}

@ComponentV2
export struct TemplatePreview {
  @Param template: TemplateFilter = new TemplateFilter('', []);
  @Param side: number = 64;
  @Param radius: number = 12;
  @Local pm: image.PixelMap | undefined = undefined;

  aboutToAppear(): void {
    this.load();
  }

  @Monitor('template')
  load(): void {
    templatePreview(this.template).then((pm: image.PixelMap | undefined) => {
      this.pm = pm;
    });
  }

  build() {
    Stack() {
      TransparencyChecker().width('100%').height('100%')
      if (this.pm !== undefined) {
        Image(this.pm).width('100%').height('100%').objectFit(ImageFit.Cover)
      }
    }
    .width(this.side)
    .height(this.side)
    .borderRadius(this.radius)
    .clip(true)
  }
}

// FilterTemplateAddingGroup: scan a QR
export async function scanTemplateQr(): Promise<void> {
  try {
    const r = await scanBarcode.startScanForResult(abilityCtx(), {
      scanTypes: [scanCore.ScanType.ALL],
      enableMultiMode: false,
      enableAlbum: true
    });
    const t = addTemplateFilterFromString(r.originalValue);
    if (t !== undefined) {
      showToast(tr('added_filter_template', t.name, `${t.filters.length}`), 'Outlined.AutoFixHigh');
    } else {
      showToast(tr('scanned_qr_code_isnt_filter_template'), 'Rounded.QrCodeScanner');
    }
  } catch (e) {
  }
}

export function readUriBytes(uri: string): Uint8Array {
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  try {
    const st = fs.statSync(f.fd);
    const buf = new ArrayBuffer(st.size);
    fs.readSync(f.fd, buf);
    return new Uint8Array(buf);
  } finally {
    fs.closeSync(f);
  }
}

async function selectFiles(max: number): Promise<string[]> {
  const opts = new picker.DocumentSelectOptions();
  opts.maxSelectNumber = max;
  try {
    return await new picker.DocumentViewPicker(abilityCtx()).select(opts);
  } catch (e) {
    return [];
  }
}

// addTemplateFilterFromUri: one template file
export async function importTemplateFile(): Promise<void> {
  const uris = await selectFiles(1);
  if (uris.length === 0) {
    return;
  }
  let t: TemplateFilter | undefined = undefined;
  try {
    t = addTemplateFilterFromString(util.TextDecoder.create('utf-8').decodeToString(readUriBytes(uris[0])));
  } catch (e) {
    t = undefined;
  }
  if (t !== undefined) {
    showToast(tr('added_filter_template', t.name, `${t.filters.length}`), 'Outlined.AutoFixHigh');
  } else {
    showToast(tr('opened_file_have_no_filter_template'), 'Outlined.AutoFixHigh');
  }
}

// importTemplateFilters: several files (templates or ZIPs of them)
export async function importTemplateFiles(): Promise<void> {
  const uris = await selectFiles(50);
  if (uris.length === 0) {
    return;
  }
  let count = 0;
  for (const u of uris) {
    try {
      const name = decodeURIComponent(u.split('/').pop() ?? '');
      count += (await addTemplateFiltersFromData(name, readUriBytes(u))).length;
    } catch (e) {
    }
  }
  if (count > 0) {
    showToast(tr('imported_filter_templates', `${count}`), 'Outlined.AutoFixHigh');
  } else {
    showToast(tr('opened_file_have_no_filter_template'), 'Outlined.AutoFixHigh');
  }
}

// TemplatesContent of the add-filter sheet: the template items (preview | name | info) + the adding group
@ComponentV2
export struct TemplatesTabContent {
  @Event onPick: (filters: FilterInstance[]) => void = () => {
  };
  @Event onOpenInfo: (t: TemplateFilter) => void = () => {
  };
  @Event onCreate: () => void = () => {
  };
  @Param version: number = 0;
  @Local templates: TemplateFilter[] = [];
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.reload();
  }

  @Monitor('version')
  reload(): void {
    this.templates = sortedTemplates();
  }

  @Builder
  AddingGroup() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.QrCodeScanner', color: this.colors.onTertiary })
      }
      .width(40)
      .height(40)
      .backgroundColor(this.colors.tertiary)
      .accessibilityText('Scan QR')
      .onClick(async () => {
        await scanTemplateQr();
        this.reload();
      })
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Outlined.FileOpen', color: this.colors.onSecondary })
      }
      .width(40)
      .height(40)
      .backgroundColor(this.colors.secondary)
      .accessibilityText('Import From File')
      .onClick(async () => {
        await importTemplateFile();
        this.reload();
      })
      Button(tr('create_new'))
        .height(40)
        .shadow(buttonShadow(0.5))
        .margin({ left: 8 })
        .fontColor(this.colors.onPrimary)
        .backgroundColor(this.colors.primary)
        .onClick(() => this.onCreate())
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .padding({ top: 16 })
  }

  build() {
    if (this.templates.length === 0) {
      Column() {
        Text(tr('no_template_filters'))
          .fontSize(18)
          .fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .padding({ left: 24, right: 24, top: 8, bottom: 8 })
        AppIcon({ name: 'Rounded.Extension', color: this.colors.onSurface, iconSize: 140 })
        this.AddingGroup()
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      // LazyColumn(verticalArrangement = Center): the items sit in the middle of the page
      Scroll() {
        Column({ space: 4 }) {
        ForEach(this.templates, (t: TemplateFilter, i: number) => {
            Row() {
              TemplatePreview({ template: t, side: 48, radius: 16 })
              Column().width(1).height(36).backgroundColor(this.colors.outlineVariant).margin({ left: 16 })
              Text(t.name)
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .layoutWeight(1)
                .margin({ left: 16, right: 8 })
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Outlined.Info', color: this.colors.onSecondaryContainer })
              }
              .width(40)
              .height(40)
              .backgroundColor(this.colors.secondaryContainer)
              .accessibilityText(tr('template_filter'))
              .onClick(() => this.onOpenInfo(t))
            }
            .width('100%')
            .padding({ left: 12, right: 8, top: 12, bottom: 12 })
            .borderRadius(byIndex(i, this.templates.length))
            .border(containerBorder(this.colors))
            .backgroundColor(this.colors.surfaceContainer)
            .onClick(() => this.onPick(t.filters.map((f: FilterInstance) => f.copy())))
        }, (t: TemplateFilter, i: number) => `${i}-${t.key()}`)
          this.AddingGroup()
        }
        .width('100%')
        .constraintSize({ minHeight: '100%' })
        .justifyContent(FlexAlign.Center)
        .padding(16)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
    }
  }
}
