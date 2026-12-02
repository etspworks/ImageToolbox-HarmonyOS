// PDF Contact Sheet (73, routed as PDF_ROUTE + 73): PdfContactSheetToolContent, PdfContactSheetCaptionSelector and
// PdfContactSheetToolComponent (caption lines) of feature/pdf-tools presentation/contact_sheet.
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { AppSwitch } from '../../components/AppSwitch';
import { IconBox } from '../../components/IconBox';
import { containerBorder } from '../../common/Container';
import { ImageReorderCarousel } from '../../components/ImageReorderCarousel';
import { QualitySelector } from '../../components/PresetSelector';
import { EnhancedSliderItem } from '../../components/EnhancedSliderItem';
import { DataSelector } from '../../components/DataSelector';
import { pickImages } from '../../common/Picker';
import { fileNameOf, humanSize } from '../../common/ImageCore';
import { ContactSheetParams, createContactSheet } from '../../common/PdfOps';
import { PdfScaffold } from './PdfScaffold';

// PdfContactSheetCaptionField.entries
const F_FILE_NAME = 0;
const F_FILE_NAME_NO_EXT = 1;
const F_SEQUENCE = 2;
const F_DIMENSIONS = 3;
const F_FILE_SIZE = 4;
const F_DATE_TAKEN = 5;
const F_CAMERA = 6;
const F_LENS = 7;
const F_EXPOSURE = 8;
const F_PARENT_FOLDER = 9;
const F_CUSTOM_TEXT = 10;
const FIELD_TITLES: string[] = ['filename', 'caption_file_name_without_extension', 'caption_sequence_number',
  'caption_image_dimensions', 'file_size', 'caption_date_taken', 'caption_camera_model', 'caption_lens',
  'caption_exposure_settings', 'caption_parent_folder', 'caption_custom_text'];
const DEFAULT_FIELDS: number[] = [F_SEQUENCE, F_FILE_NAME, F_DIMENSIONS, F_FILE_SIZE];

class ImageFacts {
  width: number = 0;
  height: number = 0;
  size: number = -1;
  props: Map<string, string> = new Map();
}

const META_KEYS: image.PropertyKey[] = [image.PropertyKey.MAKE, image.PropertyKey.MODEL, image.PropertyKey.LENS_MODEL,
  image.PropertyKey.PHOTOGRAPHIC_SENSITIVITY, image.PropertyKey.ISO_SPEED,
  image.PropertyKey.RECOMMENDED_EXPOSURE_INDEX, image.PropertyKey.EXPOSURE_TIME, image.PropertyKey.F_NUMBER,
  image.PropertyKey.DATE_TIME_ORIGINAL, image.PropertyKey.DATE_TIME];

async function readFacts(uri: string, withMeta: boolean): Promise<ImageFacts> {
  const f = new ImageFacts();
  let file: fs.File | undefined = undefined;
  try {
    file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    f.size = fs.statSync(file.fd).size;
    const src = image.createImageSource(file.fd);
    try {
      const info = await src.getImageInfo();
      f.width = info.size.width;
      f.height = info.size.height;
      if (withMeta) {
        for (const k of META_KEYS) {
          try {
            const v = await src.getImageProperty(k);
            if (v !== undefined && v !== null && `${v}`.trim().length > 0) {
              f.props.set(k as string, `${v}`.trim());
            }
          } catch (e) {
            // the tag is missing
          }
        }
      }
    } finally {
      await src.release();
    }
  } catch (e) {
    // unreadable: no facts
  } finally {
    if (file !== undefined) {
      fs.closeSync(file);
    }
  }
  return f;
}

function cameraName(make: string | undefined, model: string | undefined): string | undefined {
  const makeClean = (make ?? '').trim();
  const modelClean = (model ?? '').trim();
  if (modelClean.length === 0) {
    return makeClean.length > 0 ? makeClean : undefined;
  }
  if (makeClean.length === 0 || modelClean.toLowerCase().indexOf(makeClean.toLowerCase()) >= 0) {
    return modelClean;
  }
  return `${makeClean} ${modelClean}`;
}

function parseExifNumber(s: string): number | undefined {
  const t = s.replace(/\s*sec\.?$/i, '').replace(/^f\//i, '').trim();
  const parts = t.split('/');
  if (parts.length === 1) {
    const v = Number(parts[0]);
    return isNaN(v) || parts[0].length === 0 ? undefined : v;
  }
  if (parts.length === 2) {
    const a = Number(parts[0]);
    const b = Number(parts[1]);
    return isNaN(a) || isNaN(b) || b === 0 ? undefined : a / b;
  }
  return undefined;
}

function compact(v: number): string {
  if (v % 1 === 0) {
    return `${Math.trunc(v)}`;
  }
  return v.toFixed(2).replace(/0+$/, '').replace(/\.$/, '');
}

function formatExposureTime(s: string): string {
  const v = parseExifNumber(s);
  if (v === undefined) {
    return s.endsWith('s') ? s : `${s}s`;
  }
  if (v <= 0.5 && v > 0) {
    return `1/${Math.max(1, Math.round(1 / v))}s`;
  }
  return `${compact(v)}s`;
}

function formatFNumber(s: string): string {
  const v = parseExifNumber(s);
  if (v === undefined) {
    return s.toLowerCase().startsWith('f/') ? s : `f/${s}`;
  }
  return `f/${compact(v)}`;
}

// Uri.parentFolderName: a document's folder; photo library items have no folder path to show
function parentFolderName(uri: string): string | undefined {
  if (uri.startsWith('file://media/')) {
    return undefined;
  }
  const segs = decodeURIComponent(uri.replace(/^file:\/\/[^/]*/, '')).split('/').filter((s: string) => s.length > 0);
  if (segs.length < 2) {
    return undefined;
  }
  const p = segs[segs.length - 2];
  return ['document', 'image', 'images', 'media'].indexOf(p) >= 0 ? undefined : p;
}

function joinNonBlank(parts: (string | undefined)[], sep: string): string | undefined {
  const s = parts.filter((p: string | undefined) => p !== undefined).join(sep);
  return s.trim().length > 0 ? s : undefined;
}

// createCaptionLines
async function captionLines(uri: string, index: number, total: number, fields: number[],
  customText: string): Promise<string[]> {
  if (fields.length === 0) {
    return [];
  }
  const has = (f: number): boolean => fields.indexOf(f) >= 0;
  const filename = fileNameOf(uri);
  const meta = has(F_DATE_TAKEN) || has(F_CAMERA) || has(F_LENS) || has(F_EXPOSURE);
  const facts = await readFacts(uri, meta);
  const prop = (k: image.PropertyKey): string | undefined => facts.props.get(k as string);
  const lines: string[] = [];
  const push = (s: string | undefined): void => {
    if (s !== undefined) {
      lines.push(s);
    }
  };
  push(joinNonBlank([
    has(F_SEQUENCE) ? `${index + 1}`.padStart(Math.max(3, `${total}`.length), '0') : undefined,
    has(F_FILE_NAME) ? filename : undefined,
    has(F_FILE_NAME_NO_EXT) ? (filename.lastIndexOf('.') >= 0 ? filename.substring(0, filename.lastIndexOf('.')) :
      filename) : undefined
  ], ' — '));
  push(joinNonBlank([
    has(F_DIMENSIONS) && facts.width > 0 ? `${facts.width} × ${facts.height}` : undefined,
    has(F_FILE_SIZE) && facts.size >= 0 ? humanSize(facts.size) : undefined
  ], ' • '));
  push(joinNonBlank([
    has(F_CAMERA) ? cameraName(prop(image.PropertyKey.MAKE), prop(image.PropertyKey.MODEL)) : undefined,
    has(F_LENS) ? prop(image.PropertyKey.LENS_MODEL) : undefined
  ], ' • '));
  if (has(F_EXPOSURE)) {
    const iso = prop(image.PropertyKey.PHOTOGRAPHIC_SENSITIVITY) ?? prop(image.PropertyKey.ISO_SPEED) ??
    prop(image.PropertyKey.RECOMMENDED_EXPOSURE_INDEX);
    const exp = prop(image.PropertyKey.EXPOSURE_TIME);
    const fn = prop(image.PropertyKey.F_NUMBER);
    push(joinNonBlank([
      exp !== undefined ? formatExposureTime(exp) : undefined,
      fn !== undefined ? formatFNumber(fn) : undefined,
      iso !== undefined ? (iso.toUpperCase().startsWith('ISO') ? iso : `ISO ${iso}`) : undefined
    ], ' • '));
  }
  if (has(F_DATE_TAKEN)) {
    push(prop(image.PropertyKey.DATE_TIME_ORIGINAL) ?? prop(image.PropertyKey.DATE_TIME));
  }
  if (has(F_PARENT_FOLDER)) {
    push(parentFolderName(uri));
  }
  if (has(F_CUSTOM_TEXT)) {
    customText.split('\n').map((l: string) => l.trim()).filter((l: string) => l.length > 0)
      .forEach((l: string) => lines.push(l));
  }
  return lines;
}

// PdfContactSheetCaptionSelector: PreferenceRowSwitch(image_captions, Title) whose additional content (while any
// field is on) is a surface container with the field chips (several selected, secondaryContainer) and, with
// Custom text on, a multi-line RoundedTextField
@ComponentV2
struct CaptionSelector {
  @Param fields: number[] = [];
  @Param customText: string = '';
  @Event onFieldsChange: (f: number[]) => void = () => {
  };
  @Event onCustomTextChange: (t: string) => void = () => {
  };
  @Local lastSelected: number[] = DEFAULT_FIELDS;
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  @Monitor('fields')
  onFields(): void {
    if (this.fields.length > 0) {
      this.lastSelected = this.fields;
    }
  }

  toggleSwitch(): void {
    this.onFieldsChange(this.fields.length > 0 ? [] :
      (this.lastSelected.length > 0 ? this.lastSelected : DEFAULT_FIELDS));
  }

  build() {
    Column() {
      Row() {
        IconBox({ name: 'Rounded.Title' })
        Column() {
          Text(tr('image_captions')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('image_captions_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        AppSwitch({ checked: this.fields.length > 0, interactive: true, onChange: () => this.toggleSwitch() })
      }
      .width('100%')
      .onClick(() => this.toggleSwitch())

      if (this.fields.length > 0) {
        Column() {
          DataSelector({
            entries: FIELD_TITLES.map((k: string) => tr(k)),
            selectedIndices: this.fields,
            selected: -1,
            wrap: true,
            selectedColor: this.colors.secondaryContainer,
            selectedContentColor: this.colors.onSecondaryContainer,
            onSelect: (i: number) => {
              const next = this.fields.indexOf(i) >= 0 ? this.fields.filter((f: number) => f !== i) :
                this.fields.concat([i]);
              this.onFieldsChange(next);
            }
          })
          if (this.fields.indexOf(F_CUSTOM_TEXT) >= 0) {
            Column() {
              Text(tr('caption_custom_text'))
                .fontSize(12)
                .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
                .margin({ left: 16, top: 8 })
              TextArea({ text: this.customText, placeholder: tr('caption_custom_text_hint') })
                .fontSize(16)
                .fontColor(this.colors.onSurface)
                .placeholderColor(this.colors.onSurfaceVariant)
                .backgroundColor(Color.Transparent)
                .padding({ left: 16, right: 16, top: 2, bottom: 10 })
                .onFocus(() => {
                  this.focused = true;
                })
                .onBlur(() => {
                  this.focused = false;
                })
                .onChange((v: string) => this.onCustomTextChange(v))
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .margin(8)
            .borderRadius(16)
            .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
            .backgroundColor(this.colors.surfaceContainerHighest)
          }
        }
        .width('100%')
        .margin({ top: 16 })
        .borderRadius(20)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surface)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }
}

@Builder
function Gap() {
  Column().width('100%').height(0)
}

@ComponentV2
export struct PdfContactSheetTool {
  @Param initialUris: string[] = [];
  @Local uris: string[] = [];
  @Local columns: number = 3;
  @Local rows: number = 4;
  @Local marginPt: number = 24;
  @Local spacing: number = 8;
  @Local fields: number[] = DEFAULT_FIELDS;
  @Local customText: string = '';
  @Local quality: number = 85;
  @Local changed: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.uris = this.initialUris.slice();
      this.changed = true;
    }
  }

  setUris(list: string[]): void {
    this.uris = list;
    this.changed = list.length > 0;
  }

  async pick(): Promise<void> {
    const r = await pickImages(500);
    if (r.length > 0) {
      this.setUris(r);
    }
  }

  async add(): Promise<void> {
    const r = await pickImages(500);
    if (r.length > 0) {
      const all = this.uris.concat(r);
      this.setUris(all.filter((u: string, i: number) => all.indexOf(u) === i));
    }
  }

  async produce(): Promise<string[]> {
    const captions: string[][] = [];
    // the fields in their entry order (a Set in the source: membership only)
    const fields = this.fields.slice();
    for (let i = 0; i < this.uris.length; i++) {
      captions.push(await captionLines(this.uris[i], i, this.uris.length, fields, this.customText));
    }
    const p = new ContactSheetParams();
    p.columns = this.columns;
    p.rows = this.rows;
    p.margin = this.marginPt;
    p.spacing = this.spacing;
    p.quality = this.quality / 100;
    return [await createContactSheet(this.uris, captions, p)];
  }

  @Builder
  Controls() {
    ImageReorderCarousel({
      uris: this.uris,
      onReorder: (list: string[]) => this.setUris(list),
      onAdd: () => {
        this.add();
      },
      onRemoveAt: (i: number) => {
        const list = this.uris.slice();
        list.splice(i, 1);
        this.uris = list;
        this.changed = true;
      }
    })
    Gap()
    Column({ space: 4 }) {
      EnhancedSliderItem({
        value: this.columns,
        title: tr('columns_count'),
        icon: 'Rounded.ViewColumn',
        min: 1,
        max: 8,
        steps: 6,
        decimals: 0,
        radius: { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 },
        onValue: (v: number) => {
          this.columns = Math.round(v);
          this.changed = true;
        }
      })
      EnhancedSliderItem({
        value: this.rows,
        title: tr('rows_count'),
        icon: 'Rounded.TableRows',
        min: 1,
        max: 10,
        steps: 8,
        decimals: 0,
        radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
        onValue: (v: number) => {
          this.rows = Math.round(v);
          this.changed = true;
        }
      })
      EnhancedSliderItem({
        value: this.marginPt,
        title: tr('margin'),
        min: 0,
        max: 72,
        decimals: 0,
        valueSuffix: ' pt',
        radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
        onValue: (v: number) => {
          this.marginPt = Math.round(v);
          this.changed = true;
        }
      })
      EnhancedSliderItem({
        value: this.spacing,
        title: tr('spacing'),
        min: 0,
        max: 36,
        decimals: 0,
        valueSuffix: ' pt',
        radius: { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 },
        onValue: (v: number) => {
          this.spacing = Math.round(v);
          this.changed = true;
        }
      })
    }
    .width('100%')
    CaptionSelector({
      fields: this.fields,
      customText: this.customText,
      onFieldsChange: (f: number[]) => {
        this.fields = f;
        this.changed = true;
      },
      onCustomTextChange: (t: string) => {
        this.customText = t;
        this.changed = true;
      }
    })
    QualitySelector({
      value: this.quality,
      onValueChange: (v: number) => {
        this.quality = Math.round(v);
        this.changed = true;
      }
    })
  }

  build() {
    PdfScaffold({
      title: tr('pdf_contact_sheet'),
      noDataIcon: 'TwoTone.GridOn',
      noDataText: tr('pick_image'),
      secondaryIcon: 'Rounded.AddPhotoAlt',
      secondaryText: tr('pick_image_alt'),
      canShowScreenData: this.uris.length > 0,
      haveChanges: this.changed,
      onSaved: () => {
        this.changed = false;
      },
      onPick: () => {
        this.pick();
      },
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}
