// Compare PDF (74): ComparePdfToolContent, PdfCompareSlot and ComparePdfToolComponent of feature/pdf-tools
// presentation/compare.
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme } from '../../common/Theme';
import { IconBox } from '../../components/IconBox';
import { ColorRowSelector } from '../../components/ColorRowSelector';
import { DataSelector } from '../../components/DataSelector';
import { COMPARISON_TYPES } from '../../common/ImageDiff';
import { comparePdfs } from '../../common/PdfOps';
import { PdfPreviewItem, PdfScaffold } from './PdfScaffold';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';
import { InfoContainer } from './PdfPageTools';

// PdfCompareSlot: a container (rounded by its index of 2, 8 vp inside) with TitleItem(title) and either the picked
// PDF or PreferenceItem(pick_file, FileOpen) on the surface colour
@ComponentV2
struct CompareSlot {
  @Param title: string = '';
  @Param uri: string = '';
  @Param index: number = 0;
  @Event onPick: () => void = () => {
  };
  @Event onRemove: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Column() {
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      Column().height(8)
      if (this.uri.length > 0) {
        PdfPreviewItem({ uri: this.uri, containerColor: this.colors.surface, onRemove: () => this.onRemove() })
      } else {
        Row() {
          IconBox({ name: 'Rounded.FileOpen' })
          Text(tr('pick_file'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .layoutWeight(1)
            .margin({ left: 16 })
        }
        .width('100%')
        .padding(16)
        .borderRadius(20)
        .backgroundColor(this.colors.surface)
        .onClick(() => this.onPick())
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(8)
    .borderRadius(this.index === 0 ? { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 } :
      { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 })
    .backgroundColor(this.colors.surfaceContainerLow)
  }
}

@ComponentV2
export struct ComparePdfTool {
  @Param initialUris: string[] = [];
  @Local first: PdfInput = new PdfInput();
  @Local second: PdfInput = new PdfInput();
  // PdfCompareParams: highlight 0xFFFF3030, ComparisonType.AE
  @Local highlightColor: number = 0xFFFF3030;
  @Local comparisonType: string = 'AE';
  @Local changed: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.first.set(this.initialUris[0], false);
      this.changed = true;
    }
    if (this.initialUris.length > 1) {
      this.second.set(this.initialUris[1], false);
    }
  }

  updateChanges(): void {
    this.changed = this.first.uri.length > 0 || this.second.uri.length > 0;
  }

  async pickFirst(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.first.set(r[0], false);
      this.updateChanges();
    }
  }

  async pickSecond(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.second.set(r[0], false);
      this.updateChanges();
    }
  }

  canProcess(): boolean {
    return this.first.uri.length > 0 && this.second.uri.length > 0;
  }

  @Builder
  Controls() {
    Column({ space: 4 }) {
      CompareSlot({
        title: tr('first_pdf'),
        uri: this.first.uri,
        index: 0,
        onPick: () => {
          this.pickFirst();
        },
        onRemove: () => {
          this.first.set('', false);
          this.updateChanges();
        }
      })
      CompareSlot({
        title: tr('second_pdf'),
        uri: this.second.uri,
        index: 1,
        onPick: () => {
          this.pickSecond();
        },
        onRemove: () => {
          this.second.set('', false);
          this.updateChanges();
        }
      })
    }
    .width('100%')
    Column().width('100%').height(4)
    InfoContainer(tr('compare_pdf_info'), this.colors)
    Column({ space: 4 }) {
      Column() {
        ColorRowSelector({
          value: this.highlightColor,
          title: tr('highlight_color'),
          allowAlpha: false,
          onChange: (c: number) => {
            this.highlightColor = c;
            this.changed = true;
          }
        })
      }
      .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 })
      .backgroundColor(this.colors.surfaceContainerLow)

      DataSelector({
        title: tr('pixel_comparison_type'),
        icon: 'Rounded.Pix',
        entries: COMPARISON_TYPES,
        selected: COMPARISON_TYPES.indexOf(this.comparisonType),
        spanCount: 1,
        behaveAsContainer: true,
        radius: { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 },
        onSelect: (i: number) => {
          this.comparisonType = COMPARISON_TYPES[i];
          this.changed = true;
        }
      })
    }
    .width('100%')
  }

  build() {
    PdfScaffold({
      title: tr('compare_pdf'),
      noDataIcon: 'TwoTone.Compare',
      canShowScreenData: this.first.uri.length > 0,
      canSave: this.canProcess(),
      canShare: this.canProcess(),
      haveChanges: this.changed,
      onSaved: () => {
        this.changed = false;
      },
      showPasswordRequest: this.first.askPassword || this.second.askPassword,
      onPick: () => {
        this.pickFirst();
      },
      onFilledPassword: () => {
        if (this.first.askPassword) {
          this.first.retry(false);
        }
        if (this.second.askPassword) {
          this.second.retry(false);
        }
      },
      produce: async () => [await comparePdfs(this.first.uri, this.second.uri, this.highlightColor,
        this.comparisonType)],
      controls: () => {
        this.Controls()
      }
    })
  }
}
