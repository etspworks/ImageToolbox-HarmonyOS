// Port of feature/pdf-tools presentation/metadata: MetadataPdfToolContent + MetadataEditor +
// MetadataPdfToolComponent.
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { containerBorder, motion } from '../../common/Container';
import { AppIcon } from '../../components/AppIcon';
import { AppSwitch } from '../../components/AppSwitch';
import { IconBox } from '../../components/IconBox';
import {
  changePdfMetadata, getPdfMetadata, METADATA_LABELS, PdfMetadataValues, sanitizePdf, SanitizeParams
} from '../../common/PdfOps';
import { byIndex } from '../../components/Shapes';
import { PdfPreviewItem, PdfScaffold } from './PdfScaffold';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';

@Builder
function Gap() {
  Column().width('100%').height(0)
}

// MetadataField: RoundedTextField(label, multi-line) with a clear button while not empty, in a surface container
@ComponentV2
struct MetadataField {
  @Param label: string = '';
  @Param value: string = '';
  @Param radius: BorderRadiuses = { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 };
  @Event onChange: (v: string) => void = () => {
  };
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Row() {
        Column() {
          // OutlinedTextField label: inside the field as its placeholder while empty and unfocused
          if (this.focused || this.value.length > 0) {
            Text(this.label)
              .fontSize(12)
              .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
              .margin({ left: 16, top: 8 })
          }
          TextArea({ text: this.value, placeholder: this.focused || this.value.length > 0 ? '' : this.label })
            .fontSize(16)
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .placeholderFont({ size: 16 })
            .backgroundColor(Color.Transparent)
            .enterKeyType(EnterKeyType.Done)
            .constraintSize({ minHeight: this.focused || this.value.length > 0 ? 0 : 54 })
            .padding({ left: 16, right: 8, top: this.focused || this.value.length > 0 ? 2 : 16, bottom: 10 })
            .onFocus(() => {
              this.focused = true;
            })
            .onBlur(() => {
              this.focused = false;
            })
            .onChange((v: string) => this.onChange(v))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.value.length > 0) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Outlined.Cancel', color: this.colors.onSecondaryContainer })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .margin({ right: 4 })
          .accessibilityText(tr('cancel'))
          .onClick(() => this.onChange(''))
        }
      }
      .width('100%')
      .borderRadius(16)
      .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .width('100%')
    .padding(8)
    .borderRadius(this.radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surface)
  }
}

// SanitizePdfToolContent: the picked PDF, then five PreferenceRowSwitch (no icon) in one group
@ComponentV2
export struct SanitizePdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local opts: boolean[] = [true, true, true, true, true];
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

  async produce(): Promise<string[]> {
    const p = new SanitizeParams();
    p.metadata = this.opts[0];
    p.annotations = this.opts[1];
    p.forms = this.opts[2];
    p.attachments = this.opts[3];
    p.scripts = this.opts[4];
    return [sanitizePdf(this.input.uri, p)];
  }

  toggle(i: number): void {
    this.input.changed = true;
    const n = this.opts.slice();
    n[i] = !n[i];
    this.opts = n;
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => this.input.set('', false)
    })
    Column({ space: 4 }) {
      ForEach(['metadata', 'annotations', 'pdf_forms', 'pdf_attachments', 'pdf_scripts'], (k: string, i: number) => {
        Row() {
          Text(tr(k))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
          AppSwitch({ checked: this.opts[i], interactive: true, onChange: () => this.toggle(i) })
        }
        .width('100%')
        .padding(16)
        .borderRadius(byIndex(i, 5))
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerLow)
        .onClick(() => this.toggle(i))
      }, (k: string, i: number) => `${k}-${this.opts[i]}`)
    }
    .width('100%')
    .margin({ top: 4 })
  }

  build() {
    PdfScaffold({
      title: tr('sanitize_pdf'),
      noDataIcon: 'TwoTone.HouseholdSupplies',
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
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}

@ComponentV2
export struct MetadataPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local values: (string | undefined)[] = [undefined, undefined, undefined, undefined, undefined, undefined];
  @Local deepClean: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  // checkSelectedPdf: the metadata read again, deep clean off
  setUri(u: string): void {
    this.input.set(u, false);
    this.load();
  }

  load(): void {
    try {
      this.values = this.input.uri.length > 0 ? getPdfMetadata(this.input.uri).values :
        [undefined, undefined, undefined, undefined, undefined, undefined];
    } catch (e) {
      this.values = [undefined, undefined, undefined, undefined, undefined, undefined];
    }
    this.deepClean = false;
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  // metadata.takeIf { !deepClean }?.copy(producer = producer.orEmpty().ifEmpty { "ImageToolbox" })
  async produce(): Promise<string[]> {
    if (this.deepClean) {
      return [changePdfMetadata(this.input.uri, undefined)];
    }
    const m = new PdfMetadataValues();
    m.values = this.values.slice();
    const producer = m.values[5] ?? '';
    m.values[5] = producer.length > 0 ? producer : 'ImageToolbox';
    return [changePdfMetadata(this.input.uri, m)];
  }

  setValue(i: number, v: string): void {
    this.input.changed = true;
    const n = this.values.slice();
    n[i] = v;
    this.values = n;
  }

  fieldRadius(i: number): BorderRadiuses {
    const top = i === 0 ? 20 : 4;
    const bottom = i === METADATA_LABELS.length - 1 ? 20 : 4;
    return { topLeft: top, topRight: top, bottomLeft: bottom, bottomRight: bottom };
  }

  @Builder
  Editor() {
    Column() {
      Row() {
        Text(tr('tags'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .layoutWeight(1)
        Row() {
          AppIcon({ name: 'Rounded.Restore', color: this.colors.onSurface, iconSize: 20 })
          Text(tr('reset'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 4 })
        }
        .height(30)
        .padding({ left: 8, right: 12 })
        .borderRadius(15)
        .backgroundColor(this.colors.surface)
        .margin({ left: 16, right: 8 })
        .onClick(() => {
          // resetMetadata = setUri(uri)
          this.input.changed = true;
          this.load();
        })
      }
      .width('100%')
      .padding({ top: 16, bottom: 8, left: 16, right: 8 })

      // PreferenceRowSwitch(privacy_deep_clean, Mop)
      Row() {
        IconBox({ name: 'Rounded.Mop' })
        Column() {
          Text(tr('privacy_deep_clean')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(tr('privacy_deep_clean_sub')).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5)
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })

        AppSwitch({
          checked: this.deepClean, interactive: true, onChange: () => {
            this.input.changed = true;
            this.deepClean = !this.deepClean;
          }
        })
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surface)
      .margin(8)
      .width('auto')
      .onClick(() => {
        this.input.changed = true;
        this.deepClean = !this.deepClean;
      })

      Stack() {
        Column({ space: 4 }) {
          ForEach(METADATA_LABELS, (k: string, i: number) => {
            MetadataField({
              label: tr(k),
              value: this.deepClean ? '' : (this.values[i] ?? ''),
              radius: this.fieldRadius(i),
              // MetadataEditor only hides the values while deep clean is on (value.takeIf { !deepClean }): the
              // emptied TextArea reports '' through onChange, which must not overwrite the kept values
              onChange: (v: string) => {
                if (!this.deepClean) {
                  this.setValue(i, v);
                }
              }
            })
          }, (k: string) => k)
        }
        .padding(8)
        .opacity(this.deepClean ? 0.5 : 1)
        .animation({ duration: motion(300) })
        // the fields cannot be touched while deep clean is on (a transparent Surface over them)
        .enabled(!this.deepClean)
      }
      .width('100%')
    }
    .width('100%')
    .borderRadius(Sh.sRadius(Sh.corner(28)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(28), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  Controls() {
    PdfPreviewItem({
      uri: this.input.uri,
      onRemove: () => {
        this.input.set('', false);
        this.load();
      }
    })
    Gap()
    this.Editor()
  }

  build() {
    PdfScaffold({
      title: tr('metadata'),
      noDataIcon: 'TwoTone.TagText',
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
        this.input.retry(false);
        this.load();
      },
      produce: () => this.produce(),
      controls: () => {
        this.Controls()
      }
    })
  }
}
