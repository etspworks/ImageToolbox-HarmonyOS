// Document Scanner (26): port of feature/document-scanner (DocumentScannerContent + DocumentScannerComponent)
// with the FOSS scanner (lib/documentscanner, components/DocumentScannerScreen): Start Scanning opens the camera,
// each photo gets its document corners found and adjusted, the pages are perspective-cropped. The scanned pages
// are listed (tap = pager, remove), shared / saved as one PDF, or shared / saved as images in the chosen format
// and quality; the middle FAB adds pictures from the gallery (long press = the one-time image source dialog).
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { buttonShadow } from '../common/Container';
import { AppIcon } from '../components/AppIcon';
import { imagesToPdf } from '../common/PdfCore';
import { encodeFormat, fileNameOf, FORMATS, ImageFormatInfo, loadImage, saveWithPicker, shareData,
  shareUris } from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { showFailureToast, toasts } from '../common/Toast';
import { showConfetti } from '../common/Confetti';
import { pickImages } from '../common/Picker';
import { FormatSelector } from '../components/FormatSelector';
import { QualitySelector } from '../components/PresetSelector';
import { ImagePager, PreviewItem, UrisPreview } from '../components/UrisPreview';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { SavingOverlay } from '../components/SavingOverlay';
import { DocumentScannerScreen } from '../components/DocumentScannerScreen';
import { PdfScaffold } from './pdf/PdfScaffold';
import { InfoContainer } from './pdf/PdfPageTools';
import { uriOfPath } from '../common/PdfOps';
import { taskpool } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'BuildProfile';
import { cornersTask } from '../common/DocumentTask';

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// generatePdfFilename: "PDF_<timestamp>_<4 chars of a random hash>.pdf"
function pdfFilename(): string {
  const d = new Date();
  const ts = `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}_${pad2(d.getHours())}-` +
    `${pad2(d.getMinutes())}-${pad2(d.getSeconds())}`;
  const rnd = `${Math.floor(Math.random() * 2147483647)}`.substring(0, 4);
  return `PDF_${ts}_${rnd}.pdf`;
}

@ComponentV2
export struct DocScannerTool {
  colors: ColorScheme = appSettings.colors;
  @Local uris: string[] = [];
  @Local scanning: boolean = false;
  @Local format: ImageFormatInfo = FORMATS[0];
  @Local quality: number = 100;
  @Local pagerAt: number = -1;
  @Local showPickDialog: boolean = false;
  @Local pdfBusy: boolean = false;
  @Local saved: boolean = false;
  @Local progressDone: number = 0;
  @Local progressTotal: number = 0;
  // the PDF made from the current pages (createPdfUri), reused until the pages change
  private pdfPath: string = '';
  private cancelled: boolean = false;

  aboutToAppear(): void {
    if (BuildProfile.DEBUG) {
      this.selfTest();
    }
  }

  // debug only: the corner detector on a synthetic photo (a light quadrilateral on a dark, noisy background)
  async selfTest(): Promise<void> {
    const w = 375;
    const h = 500;
    const buf = new ArrayBuffer(w * h * 4);
    const px = new Uint8Array(buf);
    const q = [60, 70, 320, 50, 340, 430, 40, 460];
    const inside = (x: number, y: number): boolean => {
      for (let i = 0; i < 4; i++) {
        const ax = q[i * 2];
        const ay = q[i * 2 + 1];
        const bx = q[((i + 1) % 4) * 2];
        const by = q[((i + 1) % 4) * 2 + 1];
        if ((bx - ax) * (y - ay) - (by - ay) * (x - ax) < 0) {
          return false;
        }
      }
      return true;
    };
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        const v = inside(x, y) ? 235 : 60 + ((x * 7 + y * 13) % 20);
        const i = (y * w + x) * 4;
        px[i] = v;
        px[i + 1] = v;
        px[i + 2] = v;
        px[i + 3] = 255;
      }
    }
    const t0 = Date.now();
    const c = await taskpool.execute(cornersTask, buf, w, h, 2) as number[];
    hilog.warn(0, 'DocScan', 'self test: expected tl 120,140 tr 640,100 bl 80,920 br 680,860; got %{public}s ' +
      'in %{public}d ms', JSON.stringify(c), Date.now() - t0);
  }

  // addScanResult: (uris + new).distinct()
  addUris(l: string[]): void {
    if (l.length === 0) {
      return;
    }
    const all = this.uris.concat(l);
    this.uris = all.filter((u: string, i: number) => all.indexOf(u) === i);
    this.pdfPath = '';
    this.saved = false;
  }

  removeUri(i: number): void {
    this.uris = this.uris.filter((_u: string, k: number) => k !== i);
    this.pdfPath = '';
  }

  async pickMore(mode?: number): Promise<void> {
    try {
      this.addUris(await pickImages(100, mode));
    } catch (e) {
    }
  }

  async pdfFile(): Promise<string> {
    if (this.pdfPath.length > 0 && fs.accessSync(this.pdfPath)) {
      return this.pdfPath;
    }
    const data = await imagesToPdf(ctx(), this.uris);
    const path = `${ctx().cacheDir}/${pdfFilename()}`;
    const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, data);
    fs.closeSync(f);
    this.pdfPath = path;
    return path;
  }

  readBytes(path: string): ArrayBuffer {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const buf = new ArrayBuffer(fs.statSync(f.fd).size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    return buf;
  }

  async sharePdf(): Promise<void> {
    this.pdfBusy = true;
    try {
      const p = await this.pdfFile();
      this.pdfBusy = false;
      await shareUris(ctx(), [uriOfPath(p)], 'application/pdf').catch(async () => {
        await shareData(ctx(), pdfFilename(), this.readBytes(p), 'application/pdf');
      });
      showConfetti();
    } catch (e) {
      this.pdfBusy = false;
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  async savePdf(): Promise<void> {
    try {
      this.pdfBusy = true;
      const p = await this.pdfFile();
      this.pdfBusy = false;
      const u = await saveWithPicker(ctx(), pdfFilename(), this.readBytes(p));
      if (u.length > 0) {
        this.saved = true;
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    } catch (e) {
      this.pdfBusy = false;
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? `${e}`));
    }
  }

  // saveBitmaps / shareBitmaps: every page in the chosen format and quality (names from the filename settings)
  async produce(): Promise<string[]> {
    this.cancelled = false;
    this.progressDone = 0;
    this.progressTotal = this.uris.length;
    const dir = `${ctx().cacheDir}/out`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
    const out: string[] = [];
    for (let i = 0; i < this.uris.length; i++) {
      if (this.cancelled) {
        return [];
      }
      try {
        const img = await loadImage(this.uris[i]);
        const pm = img.pixelMap as image.PixelMap;
        const info = await pm.getImageInfo();
        const data = await encodeFormat(pm, this.format, this.quality);
        pm.release();
        const t = SaveTarget.of(this.uris[i], info.size.width, info.size.height, this.format.ext, i + 1);
        t.data = new Uint8Array(data);
        const path = `${dir}/${constructImageFilename(t)}`;
        const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, data);
        fs.closeSync(f);
        out.push(path);
      } catch (e) {
      }
      this.progressDone = i + 1;
    }
    return out;
  }

  items(): PreviewItem[] {
    return this.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u)));
  }

  @Builder
  PdfButton(icon: string, text: string, bg: string, fg: string, top: boolean, action: () => void) {
    Row() {
      AppIcon({ name: icon, color: fg })
      Text(text)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(fg)
        .maxLines(2)
        .minFontSize(10)
        .maxFontSize(16)
        .margin({ left: 8 })
    }
    .width('100%')
    .constraintSize({ minHeight: 40 })
    .justifyContent(FlexAlign.Center)
    .padding({ top: 8, bottom: 8, left: top ? 12 : 16, right: 20 })
    .borderRadius(top ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
      { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
    .backgroundColor(bg)
    .shadow(buttonShadow(0.5))
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(action)
  }

  @Builder
  Controls() {
    Column() {
      Column().height(24)
      UrisPreview({
        items: this.items(),
        addable: false,
        removable: true,
        onRemove: (i: number) => this.removeUri(i),
        onOpen: (i: number) => {
          this.pagerAt = i;
        }
      })
      Column().height(12)
      Column({ space: 4 }) {
        this.PdfButton('Outlined.Share', tr('share_as_pdf'), this.colors.secondary, this.colors.onSecondary, true,
          () => {
            this.sharePdf();
          })
        this.PdfButton('Outlined.Pdf', tr('save_as_pdf'), this.colors.primary, this.colors.onPrimary, false,
          () => {
            this.savePdf();
          })
      }
      .width('100%')
      .padding(8)
      .borderRadius(Sh.sRadius(Sh.corner(24)))
      .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
      .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
      Column().height(24)
      Column() {
        InfoContainer(tr('options_below_is_for_images'), this.colors)
      }
      .padding(8)
      if (this.format.canChangeQuality) {
        Column().height(8)
        QualitySelector({
          value: this.quality,
          onValueChange: (v: number) => {
            this.quality = Math.round(v);
          }
        })
      }
      Column().height(8)
      FormatSelector({
        formats: FORMATS,
        selected: this.format,
        onSelect: (f: ImageFormatInfo) => {
          this.format = f;
        }
      })
    }
    .width('100%')
  }

  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showPickDialog = false;
          this.pickMore(mode);
        },
        onClose: () => {
          this.showPickDialog = false;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
  }

  build() {
    Stack() {
      PdfScaffold({
        title: tr('document_scanner'),
        noDataIcon: 'TwoTone.DocumentScanner',
        noDataText: tr('click_to_start_scanning'),
        canShowScreenData: this.uris.length > 0,
        canSave: this.uris.length > 0,
        canShare: this.uris.length > 0,
        haveChanges: this.uris.length > 0 && !this.saved,
        alwaysEmoji: true,
        secondaryIcon: 'Rounded.DocumentScanner',
        secondaryText: tr('start_scanning'),
        middleIcon: 'Rounded.AddPhotoAlt',
        shareWithEdit: false,
        outputKind: 'image',
        outputMime: this.format.mime,
        progressDone: this.progressDone,
        progressTotal: this.progressTotal,
        onCancelRun: () => {
          this.cancelled = true;
        },
        onPick: () => {
          this.scanning = true;
        },
        onMiddle: () => {
          this.pickMore();
        },
        onMiddleLong: () => {
          this.showPickDialog = true;
        },
        onSaved: () => {
          this.saved = true;
        },
        produce: () => this.produce(),
        controls: () => {
          this.Controls()
        }
      })
      if (this.pagerAt >= 0) {
        ImagePager({
          items: this.items(),
          start: this.pagerAt,
          onClose: () => {
            this.pagerAt = -1;
          },
          onShare: (i: number) => {
            shareUris(ctx(), [this.uris[i]], 'image/*');
          }
        })
      }
      if (this.pdfBusy) {
        SavingOverlay({
          onCancel: () => {
            this.pdfBusy = false;
          }
        })
      }
      if (this.scanning) {
        DocumentScannerScreen({
          onResult: (l: string[]) => {
            this.scanning = false;
            this.addUris(l);
          },
          onCancel: () => {
            this.scanning = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .bindContentCover($$this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent
    })
  }
}
