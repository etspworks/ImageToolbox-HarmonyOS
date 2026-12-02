// Preview PDF (feature/pdf-tools presentation/preview/PreviewPdfToolContent + root/components/PdfViewer).
// The source shows androidx.pdf's PdfViewerFragment (ModernPdfViewer): continuous pages, a page indicator
// "n / N" with a fast-scroll handle at the right edge, text search ("Find in file" bar with previous / next /
// close) toggled from the top bar, and an edit FAB. Here the PDF Kit PdfView does the rendering and search.
import { pdfService, PdfView, pdfViewManager } from '@kit.PDFKit';
import { common, Want, wantConstant } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { appSettings } from '../../common/Settings';
import { motion } from '../../common/Container';
import { tr } from '../../common/Strings';
import { ColorScheme, hexAlpha } from '../../common/Theme';
import { AppIcon } from '../../components/AppIcon';
import { displayName, outPath, pathOf, PdfSession, readBytes, writeBytes } from '../../common/PdfOps';
import { PdfScaffold } from './PdfScaffold';
import { PdfInput, pickPdfFiles } from './PdfBasicTools';

// texts of the androidx.pdf viewer itself (not in the app's strings.xml): the module's string resources
function viewerText(name: string): string {
  try {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ? ctx.resourceManager.getStringByNameSync(name) : name;
  } catch (e) {
    return name;
  }
}

@ComponentV2
export struct PdfViewer {
  @Param uri: string = '';
  // the document as picked (a content uri), handed to an editing app by the edit FAB
  @Param editUri: string = '';
  @Param isSearching: boolean = false;
  @Event onCloseSearch: () => void = () => {
  };
  @Event onFieldFocus: (focused: boolean) => void = () => {
  };
  @Local loading: boolean = true;
  @Local page: number = 0;
  @Local pageCount: number = 0;
  @Local offsetY: number = 0;
  @Local query: string = '';
  @Local matches: number = 0;
  @Local matchIndex: number = 0;
  @Local viewHeight: number = 0;
  @Local scrollerShown: boolean = false;
  colors: ColorScheme = appSettings.colors;
  private controller: pdfViewManager.PdfController = new pdfViewManager.PdfController();
  private loadedUri: string = '';
  private hideTimer: number = -1;
  private searchTimer: number = -1;

  // the fast scroller shows while the pages move and fades out a moment after
  showScroller(): void {
    this.scrollerShown = true;
    clearTimeout(this.hideTimer);
    this.hideTimer = setTimeout(() => {
      this.scrollerShown = false;
    }, 1500);
  }

  // the viewer's edit action: ACTION_EDIT on the document, for an app that can annotate PDFs
  edit(): void {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    const want: Want = {
      action: 'ohos.want.action.editData',
      uri: this.editUri.length > 0 ? this.editUri : fileUri.getUriFromPath(pathOf(this.uri)),
      type: 'application/pdf',
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION | wantConstant.Flags.FLAG_AUTH_WRITE_URI_PERMISSION
    };
    ctx?.startAbility(want).catch(() => {
    });
  }

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    try {
      this.controller.releaseDocument();
    } catch (e) {
    }
  }

  @Monitor('uri')
  onUri(): void {
    this.load();
  }

  @Monitor('isSearching')
  onSearching(): void {
    if (!this.isSearching) {
      this.query = '';
      this.matches = 0;
      this.matchIndex = 0;
      try {
        this.controller.clearSearch();
      } catch (e) {
      }
    }
  }

  async load(): Promise<void> {
    if (this.uri.length === 0 || this.uri === this.loadedUri) {
      return;
    }
    this.loadedUri = this.uri;
    this.loading = true;
    try {
      const r = await this.controller.loadDocument(pathOf(this.uri), PdfSession.masterPassword);
      if (r === pdfService.ParseResult.PARSE_SUCCESS) {
        // pages fill the width, a thin gap between them (as in the androidx viewer)
        this.controller.setPageFit(pdfService.PageFit.FIT_WIDTH);
        this.controller.setPageSpacing(0, 4);
        this.pageCount = this.controller.getPageCount();
        this.page = this.controller.getPageIndex();
        this.controller.registerPageChangedListener((i: number) => {
          this.page = i;
        });
        this.controller.registerScrollListener((p: pdfViewManager.ScrollParam) => {
          this.offsetY = p.offsetY;
          this.showScroller();
        });
        this.showScroller();
        // the fit applies once the view has laid the pages out
        setTimeout(() => {
          this.controller.setPageFit(pdfService.PageFit.FIT_WIDTH);
        }, 150);
      }
    } catch (e) {
    }
    this.loading = false;
  }

  // one search at a time, after typing pauses (overlapping PdfController searches crash the PDF engine)
  search(text: string): void {
    this.query = text;
    clearTimeout(this.searchTimer);
    this.searchTimer = setTimeout(() => this.runSearch(text), 300);
  }

  runSearch(text: string): void {
    if (text !== this.query) {
      return;
    }
    try {
      this.controller.clearSearch();
    } catch (e) {
    }
    this.matches = 0;
    this.matchIndex = 0;
    if (text.length === 0) {
      return;
    }
    this.controller.searchKey(text, (count: number) => {
      if (text === this.query) {
        this.matches = count;
        this.matchIndex = 0;
      }
    });
  }

  step(delta: number): void {
    if (this.matches === 0) {
      return;
    }
    const next = (this.matchIndex + delta + this.matches) % this.matches;
    this.controller.setSearchIndex(next);
    this.matchIndex = next;
  }

  // the app's icon set has no KeyboardArrowUp: KeyboardArrowDown turned over
  @Builder
  ArrowUp(size: number, color: string) {
    Row() {
      AppIcon({ name: 'Rounded.KeyboardArrowDown', color: color, iconSize: size })
    }
    .rotate({ angle: 180 })
  }

  @Builder
  SearchButton(icon: string, label: string, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  // the viewer's find bar: a rounded field (hint "Find in file", "i / n" at its end), previous, next, close
  @Builder
  FindBar() {
    Row() {
      Row() {
        TextInput({ text: this.query, placeholder: viewerText('find_in_file') })
          .layoutWeight(1)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(Color.Transparent)
          .placeholderColor(this.colors.onSurfaceVariant)
          .placeholderFont({ size: 16, weight: FontWeight.Medium })
          .enterKeyType(EnterKeyType.Search)
          .id('pdfFindField')
          .onFocus(() => this.onFieldFocus(true))
          .onBlur(() => this.onFieldFocus(false))
          .onAppear(() => {
            setTimeout(() => {
              focusControl.requestFocus('pdfFindField');
            }, 50);
          })
          .onChange((v: string) => this.search(v))
          .onSubmit(() => this.step(1))
        if (this.query.length > 0) {
          Text(`${this.matches > 0 ? this.matchIndex + 1 : 0} / ${this.matches}`)
            .fontSize(14)
            .fontColor(this.colors.onSurfaceVariant)
            .margin({ right: 16 })
        }
      }
      .layoutWeight(1)
      .height(48)
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainerLowest)
      Button({ type: ButtonType.Circle }) {
        this.ArrowUp(24, this.colors.onSurface)
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(viewerText('previous'))
      .onClick(() => this.step(-1))
      this.SearchButton('Rounded.KeyboardArrowDown', viewerText('next'), () => this.step(1))
      this.SearchButton('Rounded.Close', tr('close'), () => this.onCloseSearch())
    }
    .width('100%')
    .padding({ left: 12, right: 4, top: 12, bottom: 12 })
    .borderRadius({ topLeft: 32, topRight: 32 })
    .backgroundColor(this.colors.surfaceContainerHigh)
  }

  // fast scroller: a half pill on the right edge following the scroll position, the page indicator beside it
  @Builder
  Scroller() {
    Row() {
      Text(`${this.page + 1} / ${this.pageCount}`)
        .fontSize(14)
        .fontColor(this.colors.onSurface)
        .padding({ left: 12, right: 12, top: 4, bottom: 4 })
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .margin({ right: 4 })
      Column() {
        this.ArrowUp(18, this.colors.onSurfaceVariant)
        AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurfaceVariant, iconSize: 18 })
      }
      .width(40)
      .height(48)
      .padding({ right: 4 })
      .justifyContent(FlexAlign.Center)
      .borderRadius({ topLeft: 24, bottomLeft: 24 })
      .backgroundColor(this.colors.surfaceContainerHigh)
      .gesture(
        PanGesture({ direction: PanDirection.Vertical })
          .onActionUpdate((e: GestureEvent) => {
            this.showScroller();
            const h = Math.max(1, this.viewHeight - 48);
            const y = Math.max(0, Math.min(1, this.offsetY + e.offsetY / h / 8));
            this.controller.setViewOffset(0, y, false);
          })
          .onActionEnd(() => {
            this.controller.setViewOffset(0, this.offsetY, true);
          })
      )
    }
    .alignItems(VerticalAlign.Center)
    .position({ right: 0, top: Math.max(0, Math.min(1, this.offsetY)) * Math.max(0, this.viewHeight - 48) })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      PdfView({
        controller: this.controller,
        pageFit: pdfService.PageFit.FIT_WIDTH,
        showScroll: false,
        isContinuous: true,
        pageLayout: pdfService.PageLayout.LAYOUT_SINGLE
      })
        .width('100%')
        .height('100%')
      if (!this.loading && this.pageCount > 0) {
        Column() {
          this.Scroller()
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
        .opacity(this.scrollerShown ? 1 : 0)
        .animation({ duration: motion(250) })
      }
      // shown at the top of the document, gone once the pages scroll (as the androidx viewer's FAB)
      if (!this.loading && !this.isSearching && this.offsetY < 0.01) {
        // the edit FAB (tertiary container, pencil) at the bottom end
        Row() {
          AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onTertiaryContainer })
        }
        .width(56)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(this.colors.tertiaryContainer)
        .shadow({ radius: 6, color: '#33000000', offsetY: 2 })
        .position({ right: 16, bottom: 16 })
        .accessibilityText(tr('edit'))
        .onClick(() => this.edit())
      }
      if (this.loading) {
        LoadingProgress().width(48).height(48).color(this.colors.primary).position({ x: '50%', y: '50%' })
          .translate({ x: -24, y: -24 })
      }
      if (this.isSearching) {
        this.FindBar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
    .onAreaChange((_o: Area, n: Area) => {
      this.viewHeight = n.height as number;
    })
  }
}

@ComponentV2
export struct PreviewPdfTool {
  @Param initialUris: string[] = [];
  @Local input: PdfInput = new PdfInput();
  @Local isSearching: boolean = false;
  @Local picked: string = '';
  @Local fieldFocused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      this.setUri(this.initialUris[0]);
    }
  }

  setUri(u: string): void {
    this.isSearching = false;
    this.picked = u;
    this.input.set(u, false);
    // only viewing: nothing to lose on exit
    this.input.changed = false;
  }

  async pick(): Promise<void> {
    const r = await pickPdfFiles(1);
    if (r.length > 0) {
      this.setUri(r[0]);
    }
  }

  @Builder
  SearchAction() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: 'Outlined.Search', color: this.colors.onSurface })
    }
    .width(40)
    .height(40)
    .backgroundColor(Color.Transparent)
    .accessibilityText(tr('search_here'))
    .onClick(() => {
      this.isSearching = !this.isSearching;
    })
  }

  @Builder
  Viewer() {
    if (this.input.pageCount > 0) {
      PdfViewer({
        uri: this.input.uri,
        // a decrypted copy has no password: hand that one over, else the picked document
        editUri: this.input.uri === this.picked ? this.picked : '',
        isSearching: this.isSearching,
        onCloseSearch: () => {
          this.isSearching = false;
          this.fieldFocused = false;
        },
        onFieldFocus: (f: boolean) => {
          this.fieldFocused = f;
        }
      })
    }
  }

  build() {
    PdfScaffold({
      title: this.input.uri.length > 0 ? displayName(this.input.uri) : tr('preview_pdf'),
      noDataIcon: 'TwoTone.Preview',
      canShowScreenData: this.input.uri.length > 0,
      canSave: false,
      canShare: true,
      fillControls: true,
      hideButtons: this.isSearching && this.fieldFocused,
      haveChanges: false,
      showPasswordRequest: this.input.askPassword,
      onPick: () => {
        this.pick();
      },
      onFilledPassword: () => {
        this.input.retry(false);
        this.input.changed = false;
      },
      // shareUris(listOf(uri)): the file itself, under its own name
      produce: async () => {
        const p = outPath(displayName(this.input.uri));
        writeBytes(p, readBytes(pathOf(this.input.uri)));
        return [p];
      },
      topActions: () => {
        this.SearchAction()
      },
      controls: () => {
        this.Viewer()
      }
    })
  }
}
