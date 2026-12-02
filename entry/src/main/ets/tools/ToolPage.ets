import { appSettings } from '../common/Settings';
import { fabShadow, motion, navTransitions, springResponse } from '../common/Container';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { isRtlLayout, tr } from '../common/Strings';
import { enforceBrightness, releaseBrightness } from '../common/WindowUtil';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { findScreen, ScreenInfo, S_SINGLE_EDIT } from '../common/Screens';
import { AppIcon } from '../components/AppIcon';
import { corner, sBg, shaped, sRadius, sShadow } from '../components/Shapes';
import { AppNav, OCR_WRITE_FILE_ROUTE, PDF_ROUTE, ToolArgs } from '../common/Nav';
import { handleOverlayBack, popGuard, pushGuard, ToolGuard } from '../common/ToolGuard';
import { AlertOverlay } from '../components/AlertOverlay';
import { isDecodableUri, pickImages } from '../common/Picker';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { ResizeConvert } from './ResizeConvert';
import { CropTool } from './CropTool';
import { CipherTool } from './CipherTool';
import { LoadNetTool } from './LoadNetTool';
import { QrTool } from './QrTool';
import { PdfTools } from './PdfTools';
import { DocScannerTool } from './DocScannerTool';
import { OcrTool } from './OcrTool';
import { EditExifTool } from './EditExifTool';
import { StitchTool } from './StitchTool';
import { SplitTool } from './SplitTool';
import { StackTool } from './StackTool';
import { WatermarkTool } from './WatermarkTool';
import { CutTool } from './CutTool';
import { DrawTool } from './DrawTool';
import { FilterTool } from './FilterTool';
import { EraseBgTool } from './EraseBgTool';
import {
  MergePdfTool, ProtectPdfTool, RearrangePdfTool, RemovePagesPdfTool, RepairPdfTool, RotatePdfTool, SplitPdfTool,
  UnlockPdfTool
} from './pdf/PdfBasicTools';
import { PreviewPdfTool } from './pdf/PdfPreviewTool';
import { PdfContactSheetTool } from './pdf/PdfContactSheetTool';
import { PdfComicTool } from './pdf/PdfComicTool';
import { PaletteTool } from './PaletteTool';
import { PalettePdfTool } from './pdf/PalettePdfTool';
import { WallpapersExportTool } from './WallpapersExportTool';
import { ComparePdfTool } from './pdf/PdfCompareTool';
import { ImagesToPdfTool, PdfToImagesTool } from './pdf/PdfImageTools';
import {
  CropPdfTool, MODE_COMPRESS, MODE_EXTRACT, MODE_FLATTEN, MODE_GRAYSCALE, PrintPdfTool, RemoveAnnotationsTool, ResizePagesTool,
  OcrPdfTool, SimplePdfTool, ZipPdfTool
} from './pdf/PdfPageTools';
import { PdfDarkModeTool } from './pdf/PdfDarkModeTool';
import { PageNumbersTool, WatermarkPdfTool } from './pdf/PdfTextTools';
import { SignaturePdfTool } from './pdf/PdfSignatureTool';
import { MetadataPdfTool, SanitizePdfTool } from './pdf/PdfMetadataTool';
import { CollageTool } from './CollageTool';
import { SvgTool } from './SvgTool';
import { PhotomosaicTool } from './PhotomosaicTool';
import { MarkupTool } from './MarkupTool';
import { ChecksumTool } from './ChecksumTool';
import { Base64Tool } from './Base64Tool';
import { PickColorTool } from './PickColorTool';
import { CompareTool } from './CompareTool';
import { AsciiArtTool } from './AsciiArtTool';
import { ColorToolsTool } from './ColorToolsTool';
import { ImagePreviewTool } from './ImagePreviewTool';
import { AnimTool } from './AnimTool';
import { GradientMakerTool } from './GradientMakerTool';
import { MeshGradientsTool } from './MeshGradientsTool';
import { NoiseGenerationTool } from './NoiseGenerationTool';
import { TextureGenerationTool } from './TextureGenerationTool';
import { CodePreviewTool } from './CodePreviewTool';
import { ShaderStudioTool } from './ShaderStudioTool';
import { CompressionLabTool } from './CompressionLabTool';
import { WeightResizeTool } from './WeightResizeTool';
import { CurvesTool } from './CurvesTool';
import { BatchRenameTool } from './BatchRenameTool';
import { ArchiveTool } from './ArchiveTool';
import { AudioCoverTool } from './AudioCoverTool';
import { FractalTool } from './FractalTool';
import { FusionTool } from './FusionTool';
import { showFailureToast, showToast } from '../common/Toast';
import { showConfetti } from '../common/Confetti';
import { MAX_IMAGE_COUNT } from '../common/collage/CollageModel';
import { COLLAGE_NAMES } from '../common/collage/FrameDefs';
import { ColorLibraryTool } from './ColorLibraryTool';
import { DuplicateFinderTool } from './DuplicateFinderTool';
import { SettingsSheet } from '../settings/SettingsSheet';
import { sharedText } from '../common/Incoming';
import { curves } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';

// a port-only text from resources/base/element/string.json (tr() reads only the upstream strings.xml)
function resText(name: string): string {
  try {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ? ctx.resourceManager.getStringByNameSync(name) : name;
  } catch (e) {
    return name;
  }
}

@Builder
export function ToolPageBuilder(name: string, param: Object) {
  if (typeof param === 'number') {
    ToolPage({ screenId: param as number })
  } else {
    ToolPage({ screenId: (param as ToolArgs).id, initialUris: (param as ToolArgs).uris })
  }
}

@ComponentV2
export struct ToolPage {
  @Param screenId: number = 0;
  @Param initialUris: string[] = [];
  @Local uris: string[] = [];
  @Local statusBarHeight: number = 0;
  @Local showPickDialog: boolean = false;
  @Local guard: ToolGuard = new ToolGuard();
  @Local wantOpenSettings: boolean = false;
  @Local settingsRevealed: boolean = false;
  @Local pageHeight: number = 800;
  // horizontal offset (percent) of the scaled screen transition (navTransitions)
  @Local navX: number = 0;
  colors: ColorScheme = appSettings.colors;
  private maxBrightness: boolean = false;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.guard = pushGuard();
    this.maxBrightness = enforceBrightness(this.screenId);
    if (this.screenId === 33 && this.initialUris.length > MAX_IMAGE_COUNT) {
      showToast(tr('pick_up_to_n_collage_images', MAX_IMAGE_COUNT), 'Outlined.Collage');
    } else if (this.initialUris.length > 0) {
      this.uris =this.screenId === 3 || this.screenId === 29 || this.screenId === 5 || this.screenId === 7 ||
        this.screenId === 34 ? this.initialUris.slice(0, 1) : this.initialUris;
    }
  }

  aboutToDisappear(): void {
    popGuard(this.guard);
    if (this.maxBrightness) {
      releaseBrightness();
    }
  }

  screen(): ScreenInfo {
    return findScreen(this.screenId) ?? S_SINGLE_EDIT;
  }

  private autoPicked: boolean = false;

  async pick(mode?: number): Promise<void> {
    // single-image tools: Crop (3)
    const single = this.screenId === 3 || this.screenId === 29 || this.screenId === 5 || this.screenId === 7 ||
      this.screenId === 34 || this.screenId === 0;
    let res = await pickImages(single ? 1 : (this.screenId === 81 ? 500 : 50), mode);
    // unreadable picks are dropped (Image Preview keeps them and shows its error tile)
    if (this.screenId !== 8 && this.screenId !== 81) {
      res = res.filter((u: string) => isDecodableUri(u));
    }
    // Multi-frame fusion: the picked set needs two frames
    if (this.screenId === 77 && res.length > 0 && res.length < 2) {
      showFailureToast(tr('pick_at_least_two_images'));
      return;
    }
    // Collage Maker: 1..MAX_IMAGE_COUNT pictures
    if (this.screenId === 33 && res.length > MAX_IMAGE_COUNT) {
      showToast(tr('pick_up_to_n_collage_images', MAX_IMAGE_COUNT), 'Outlined.Collage');
      return;
    }
    if (res.length > 0) {
      this.uris = res;
    }
  }

  @Builder
  PickDialog() {
    Column() {
      OneTimePickContent({
        onPick: (mode: number) => {
          this.showPickDialog = false;
          this.pick(mode);
        },
        onClose: () => {
          this.showPickDialog = false;
        }
      })
    }
    .padding(24)
    .justifyContent(FlexAlign.Center)
  }

  // SettingsBackdropWrapper: FAST_SETTINGS_SIDE 0 None, 1 CenterEnd (default), 2 CenterStart;
  // Screen.canExpandSettings: every tool but the Color Library
  fastSide(): number {
    return this.screenId === 43 ? 0 : appSettings.num('FAST_SETTINGS_SIDE', 1);
  }

  // the screen edge the button sits on (position / markAnchor / corner radii are physical, not mirrored)
  fastAtLeft(): boolean {
    return (this.fastSide() === 2) !== isRtlLayout();
  }

  conceal(): void {
    this.settingsRevealed = false;
  }

  // SettingsOpenButton: a 4x64 bar on the screen edge (24x104 touch area); a tap widens it to 48x64 with the
  // settings icon, a second tap reveals the settings backdrop; any touch on the screen folds it back
  @Builder
  FastSettingsButton() {
    // CenterStart / CenterEnd are layout-relative: in a right-to-left language End is the left screen edge
    Stack({ alignContent: this.fastSide() === 2 ? Alignment.Start : Alignment.End }) {
      Stack() {
        if (this.wantOpenSettings) {
          AppIcon({ name: 'Rounded.Settings', color: mixColors(this.colors.onPrimary, this.colors.onTertiary, 0.8) })
            .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0, y: 0 }))
              .animation({ curve: curves.springMotion(springResponse(0.5), 0.35) }))
        }
      }
      .width(this.wantOpenSettings ? 48 : 4)
      .height(64)
      .borderRadius(this.fastAtLeft() ?
        { topRight: this.wantOpenSettings ? 12 : 42, bottomRight: this.wantOpenSettings ? 12 : 42 } :
        { topLeft: this.wantOpenSettings ? 12 : 42, bottomLeft: this.wantOpenSettings ? 12 : 42 })
      .backgroundColor(mixColors(this.colors.primary, this.colors.tertiary, 0.65))
      .animation({ curve: curves.springMotion(springResponse(0.5), 0.35) })
    }
    .width(this.wantOpenSettings ? 48 : 24)
    .height(this.wantOpenSettings ? 64 : 104)
    .animation({ curve: curves.springMotion(springResponse(0.5), 0.5) })
    .position({ x: this.fastAtLeft() ? 0 : '100%', y: '50%' })
    .markAnchor({ x: this.fastAtLeft() ? 0 : (this.wantOpenSettings ? 48 : 24), y: this.wantOpenSettings ? 32 : 52 })
    .accessibilityText(tr('settings'))
    .onClick(() => {
      if (this.wantOpenSettings) {
        this.settingsRevealed = true;
        this.wantOpenSettings = false;
      } else {
        this.wantOpenSettings = true;
      }
    })
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Top }) {
        if (this.settingsRevealed) {
          // backLayerContent: the settings, above the front layer's 48 dp header
          Column() {
            SettingsSheet({
              standalone: true,
              onClose: () => this.conceal(),
              onNavigate: (route: string) => {
                if (AppNav.openRoute(route)) {
                  this.conceal();
                }
              }
            })
          }
          .width('100%')
          .height(this.pageHeight - 48 - (AppStorage.get<number>('navBarHeight') ?? 0))
          .backgroundColor(this.colors.surface)
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(400) }))
        }
        Stack() {
        Column() {
          this.Content()
        }
        .width('100%')
        .height('100%')
        .onTouch((e: TouchEvent) => {
          if (e.type === TouchType.Down && this.wantOpenSettings) {
            this.wantOpenSettings = false;
          }
        })

        if (this.showPickDialog) {
          Stack() {
            Column().width('100%').height('100%').backgroundColor('#99000000')
              .onClick(() => {
                this.showPickDialog = false;
              })
            this.PickDialog()
          }
          .width('100%')
          .height('100%')
        }

        if (this.guard.showExit) {
          AlertOverlay({
            icon: 'Outlined.Save',
            title: tr('image_not_saved'),
            text: tr('image_not_saved_sub'),
            confirmText: tr('stay'),
            dismissText: tr('exit'),
            onConfirm: () => {
              this.guard.showExit = false;
            },
            onDismiss: () => {
              this.guard.showExit = false;
            },
            onDismissButton: () => {
              AppNav.forceBack();
            }
          })
        }

        if (this.fastSide() !== 0 && !this.settingsRevealed) {
          this.FastSettingsButton()
        }

        if (this.settingsRevealed) {
          // the revealed front layer: surfaceContainerHigh at 50 % over it, a tap conceals the settings
          Column() {
            // EnhancedModalSheetDragHandle bent by -15 degrees (an upward chevron)
            Polyline({ width: 64, height: 12 })
              .points([[2, 10], [32, 2], [62, 10]])
              .stroke(hexAlpha(this.colors.onSurfaceVariant, 0.4))
              .strokeWidth(4)
              .strokeLineCap(LineCapStyle.Round)
              .strokeLineJoin(LineJoinStyle.Round)
              .fillOpacity(0)
              .margin({ top: 14 })
          }
            .width('100%')
            .height('100%')
            .backgroundColor(hexAlpha(this.colors.surfaceContainerHigh, 0.5))
            .onClick(() => this.conceal())
        }
        }
        .width('100%')
        .height('100%')
        .clip(true)
        .translate({
          y: this.settingsRevealed ? this.pageHeight - 48 - (AppStorage.get<number>('navBarHeight') ?? 0) : 0
        })
        .animation({ duration: motion(400), curve: Curve.FastOutSlowIn })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
      .onAreaChange((_o: Area, n: Area) => {
        this.pageHeight = Number(n.height);
      })
    }
    .hideTitleBar(true)
    .translate({ x: `${this.navX}%` })
    .customTransition((op: NavigationOperation, isEnter: boolean) =>
      navTransitions(op, isEnter, (x: number) => {
        this.navX = x;
      }))
    .onBackPressed(() => {
      if (this.settingsRevealed) {
        if (!handleOverlayBack()) {
          this.conceal();
        }
        return true;
      }
      if (this.guard.showExit) {
        this.guard.showExit = false;
        return true;
      }
      if (handleOverlayBack()) {
        return true;
      }
      if (AppNav.guardExit()) {
        return true;
      }
      AppNav.popped();
      return false;
    })
  }

  @Builder
  Content() {
      if (this.screenId === 20 || this.screenId === 21 || this.screenId === 31 || this.screenId === 23) {
        AnimTool({
          kind: this.screenId === 20 ? 'gif' : (this.screenId === 21 ? 'apng' :
            (this.screenId === 23 ? 'jxl' : 'webp')),
          initialUris: this.initialUris
        })
      } else if (this.screenId === 8 || this.screenId === 81) {
        // Gallery (81) is upstream's MediaPicker in isGalleryMode: the Image Preview grid and pager, Pick -> tool chooser
        ImagePreviewTool({
          galleryMode: this.screenId === 81,
          uris: this.uris,
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          },
          onPickLong: () => {
            this.showPickDialog = true;
          }
        })
      } else if (this.screenId === 40) {
        WallpapersExportTool()
      } else if (this.screenId === 42) {
        // Screen.AiTools runs ONNX models (ai.onnxruntime); HarmonyOS has no ONNX runtime: FeatureNotAvailableContent
        WallpapersExportTool({
          titleKey: 'ai_tools',
          message: resText('ai_tools_not_available'),
          showGithub: false
        })
      } else if (this.screenId === 79) {
        PalettePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 12) {
        PaletteTool({ initialUris: this.initialUris })
      } else if (this.screenId === 39) {
        AudioCoverTool({ initialUris: this.initialUris })
      } else if (this.screenId === 24) {
        SvgTool({ initialUris: this.initialUris })
      } else if (this.screenId === 73) {
        PhotomosaicTool({ initialUris: this.initialUris })
      } else if (this.screenId === 82) {
        FractalTool()
      } else if (this.screenId === 18) {
        GradientMakerTool({ initialUris: this.initialUris })
      } else if (this.screenId === 84) {
        MeshGradientsTool()
      } else if (this.screenId === 32) {
        NoiseGenerationTool()
      } else if (this.screenId === 69) {
        TextureGenerationTool()
      } else if (this.screenId === 80) {
        CodePreviewTool()
      } else if (this.screenId === 68) {
        ShaderStudioTool()
      } else if (this.screenId === 70) {
        BatchRenameTool({ initialUris: this.initialUris })
      } else if (this.screenId === 22) {
        ArchiveTool({ initialUris: this.initialUris })
      } else if (this.screenId === 71) {
        DuplicateFinderTool({ initialUris: this.initialUris })
      } else if (this.screenId === 43) {
        ColorLibraryTool()
      } else if (this.screenId === 6) {
        CipherTool({ initialUri: this.initialUris.length > 0 ? this.initialUris[0] : '' })
      } else if (this.screenId === 10) {
        // ExtraDataType.Text: Screen.LoadNetImage(text)
        LoadNetTool({ initialUrl: sharedText(this.initialUris) })
      } else if (this.screenId === 27) {
        // ExtraDataType.Text: Screen.ScanQrCode(text)
        QrTool({ initialText: sharedText(this.initialUris) })
      } else if (this.screenId === 36) {
        ChecksumTool()
      } else if (this.screenId === 11) {
        PickColorTool({ initialUri: this.initialUris.length > 0 ? this.initialUris[0] : '' })
      } else if (this.screenId === 14) {
        CompareTool({ initialUris: this.initialUris.length === 2 ? this.initialUris : [] })
      } else if (this.screenId === 30) {
        ColorToolsTool()
      } else if (this.screenId === 41) {
        AsciiArtTool({ initialUri: this.initialUris.length > 0 ? this.initialUris[0] : '' })
      } else if (this.screenId === 35) {
        Base64Tool({ initialUri: this.initialUris.length > 0 ? this.initialUris[0] : '' })
      } else if (this.screenId === 26) {
        DocScannerTool()
      } else if (this.screenId === 17) {
        OcrTool()
      } else if (this.screenId === OCR_WRITE_FILE_ROUTE) {
        OcrTool({ initialUris: this.initialUris, initialType: 'file' })
      } else if (this.screenId === 49) {
        OcrPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 37) {
        EditExifTool()
      } else if (this.screenId === 44) {
        MergePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 45) {
        SplitPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 58) {
        RemovePagesPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 46) {
        RotatePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 47) {
        RearrangePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 52) {
        ProtectPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 53) {
        UnlockPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 56) {
        RepairPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 64) {
        PreviewPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 65) {
        ImagesToPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 66) {
        PdfToImagesTool({ initialUris: this.initialUris })
      } else if (this.screenId === 59) {
        CropPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 63) {
        PrintPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 75) {
        ResizePagesTool({ initialUris: this.initialUris })
      } else if (this.screenId === 62) {
        ZipPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 61) {
        SimplePdfTool({ initialUris: this.initialUris, mode: MODE_EXTRACT })
      } else if (this.screenId === 76) {
        SanitizePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 57) {
        MetadataPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 67) {
        RemoveAnnotationsTool({ initialUris: this.initialUris })
      } else if (this.screenId === 51) {
        SignaturePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 50) {
        WatermarkPdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === 48) {
        PageNumbersTool({ initialUris: this.initialUris })
      } else if (this.screenId === 74) {
        ComparePdfTool({ initialUris: this.initialUris })
      } else if (this.screenId === PDF_ROUTE + 73) {
        PdfContactSheetTool({ initialUris: this.initialUris })
      } else if (this.screenId === PDF_ROUTE + 81) {
        PdfComicTool({ initialUris: this.initialUris })
      } else if (this.screenId === PDF_ROUTE + 80) {
        PdfDarkModeTool({ initialUris: this.initialUris })
      } else if (this.screenId === 54) {
        SimplePdfTool({ initialUris: this.initialUris, mode: MODE_COMPRESS })
      } else if (this.screenId === 55) {
        SimplePdfTool({ initialUris: this.initialUris, mode: MODE_GRAYSCALE })
      } else if (this.screenId === 60) {
        SimplePdfTool({ initialUris: this.initialUris, mode: MODE_FLATTEN })
      } else if (this.screenId === 16) {
        PdfTools({ screenId: this.screenId })
      } else if (this.uris.length > 0 && this.screenId === 72) {
        CurvesTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 78) {
        CompressionLabTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 2) {
        WeightResizeTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && (this.screenId === 1 || this.screenId === 25 ||
        this.screenId === 15 || this.screenId === 13 || this.screenId === 0)) {
        ResizeConvert({
          uris: this.uris.slice(0, this.screenId === 0 ? 1 : this.uris.length),
          singleEdit: this.screenId === 0,
          showWidthHeight: this.screenId === 1 || this.screenId === 15 || this.screenId === 0,
          limitsMode: this.screenId === 15,
          deleteExifMode: this.screenId === 13,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.screenId === 34) {
        MarkupTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 33) {
        CollageTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 7) {
        EraseBgTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          }
        })
      } else if (this.screenId === 4) {
        FilterTool({ initialUris: this.initialUris })
      } else if (this.screenId === 5) {
        DrawTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 38) {
        CutTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 19) {
        WatermarkTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 28) {
        StackTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 77) {
        FusionTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 29) {
        SplitTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 9) {
        StitchTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          },
          onPickMoreLong: () => {
            this.showPickDialog = true;
          },
          onUrisChanged: (list: string[]) => {
            this.uris = list;
          }
        })
      } else if (this.uris.length > 0 && this.screenId === 3) {
        CropTool({
          uris: this.uris,
          onPickMore: () => {
            this.pick();
          }
        })
      } else {
      // settingsState.fabAlignment: 0 BottomStart, 1 BottomCenter (default), 2 BottomEnd
      Stack({
        alignContent: appSettings.num('alignment', 1) === 0 ? Alignment.BottomStart :
          (appSettings.num('alignment', 1) === 2 ? Alignment.BottomEnd : Alignment.Bottom)
      }) {
        Column() {
          // Large top app bar
          Column() {
            Row() {
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
              }
              .width(48)
              .height(48)
              .backgroundColor(Color.Transparent)
              .accessibilityText(tr('exit'))
              .onClick(() => AppNav.back())

              Blank()
              TopAppBarEmoji()
            }
            .width('100%')
            .height(64)
            .padding({ left: 4, right: 4 })

            Row() {
              Text(this.screen().title)
                .fontSize(28)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .maxLines(1)
              if (this.screenId === 33) {
                // EnhancedBadge with CollageConstants.layoutCount
                Text(`${COLLAGE_NAMES.length}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onTertiary)
                  .padding({ left: 4, right: 4 })
                  .height(16)
                  .borderRadius(8)
                  .backgroundColor(this.colors.tertiary)
                  .margin({ left: 2, right: 2, bottom: 12 })
                  .onClick(() => showConfetti())
              }
            }
            .padding({ left: 16, right: 16 })
            .margin({ top: 20 })
            .alignSelf(ItemAlign.Start)
          }
          .width('100%')
          .height(152 + this.statusBarHeight)
          .padding({ top: this.statusBarHeight })
          .backgroundColor(this.colors.surfaceContainer)

          if (this.uris.length === 0) {
            Column() {
              // ClickableActionIcon: Cookie4Sided (morphing 20 % to a square) in mixedContainer at 80 %
              Stack() {
                Path()
                  .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
                  .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
                  .stroke(Color.Transparent)
                  .width(100)
                  .height(100)
                AppIcon({
                  name: this.screen().twoToneIcon,
                  color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
                  iconSize: 76
                })
              }
              .width(100)
              .height(100)

              Text(this.screenId === 77 ? tr('pick_at_least_two_images') : tr('pick_image'))
                .fontSize(16)
                .fontColor(this.colors.onSurfaceVariant)
                .padding(16)
            }
            .padding({ left: 4, right: 4, top: 20, bottom: 0 })
            .borderRadius(sRadius(corner(20)))
            .backgroundColor(sBg(this.colors.surfaceContainerLow))
            .drawModifier(shaped(corner(20), this.colors.surfaceContainerLow))
            .margin({ top: 20 })
            .onClick(() => this.pick())
            // AutoFilePicker: with "Skip file picking" the picker opens right away (once) when the tool appears
            .onAppear(() => {
              if (!this.autoPicked && this.initialUris.length === 0 && appSettings.getBool('SKIP_IMAGE_PICKER', false)) {
                this.autoPicked = true;
                setTimeout(() => this.pick(), 200);
              }
            })
          } else {
            Text(`${this.uris.length}`)
              .fontColor(this.colors.onSurface)
              .margin({ top: 20 })
          }
        }
        .width('100%')
        .height('100%')

        if (this.uris.length === 0) {
          Row() {
            AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
            Text(this.screenId === 77 ? tr('pick_images') : tr('pick_image_alt'))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onPrimaryContainer)
              .margin({ left: 16 })
          }
          .padding({ left: 16, right: 20 })
          .height(56)
          .borderRadius(sRadius(corner(16)))
          .backgroundColor(sBg(this.colors.primaryContainer))
          .drawModifier(shaped(corner(16), this.colors.primaryContainer, undefined, fabShadow()))
          .shadow(sShadow(fabShadow()))
          .margin({
            bottom: 16 + (AppStorage.get<number>('navBarHeight') ?? 0),
            left: appSettings.num('alignment', 1) === 1 ? 0 : 16,
            right: appSettings.num('alignment', 1) === 1 ? 0 : 16
          })
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture({ duration: 400 }).onAction(() => {
              this.showPickDialog = true;
            }),
            TapGesture().onAction(() => {
              this.pick();
            })))
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)
      }
  }
}
