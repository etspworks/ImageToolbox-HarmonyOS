import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { generateBarcode, scanCore } from '@kit.ScanKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { buttonShadow, containerBorder, fabShadow, motion, noShadow } from '../common/Container';
import { encode, saveWithPicker, shareUris, writeCache } from '../common/ImageCore';
import { pickImages } from '../common/Picker';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { showConfetti } from '../common/Confetti';
import { toasts } from '../common/Toast';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { FilterInstance } from '../common/filters/FilterModel';
import {
  addTemplateFilter, createTemplateFilename, duplicateTemplateFilter, encodeTemplateFilter, exportTemplateFilters,
  removeTemplateFilter, sortedTemplates, TemplateFilter, timestamp
} from '../common/filters/FilterTemplates';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { ModalSheet } from './ModalSheet';
import { AlertOverlay } from './AlertOverlay';
import { FilterItemView } from './FilterItemView';
import { AddFiltersSheet } from './AddFiltersSheet';
import { LargeTopBar } from './LargeTopBar';
import { byIndex } from './Shapes';
import { ImageHeaderState, ImageStickyHeader } from './ImageStickyHeader';
import { OneTimePickContent } from './OneTimePickDialog';
import { iconShapeEntries, scaledCommands } from '../common/IconShapes';
import {
  abilityCtx, bytesBuffer, importTemplateFiles, loadPreviewBase, renderTemplate, TemplatePreview
} from './TemplateParts';

function ctx(): common.UIAbilityContext {
  return abilityCtx();
}

function hexNum(hex: string): number {
  return Number.parseInt(hex.substring(1), 16);
}

// FilterTemplateCreationSheet: preview (sticky header), template image selector, name field, the filters (FilterItem
// on the surface colour) and Add filter; Save (enabled with filters and a name), back = exit dialog with changes
@ComponentV2
export struct TemplateCreationSheet {
  @Param initial: TemplateFilter | undefined = undefined;
  // edit: the stored template being replaced
  @Param replacing: TemplateFilter | undefined = undefined;
  @Event onDismiss: () => void = () => {
  };
  @Event onSaved: (t: TemplateFilter) => void = () => {
  };
  @Local name: string = '';
  @Local filters: FilterInstance[] = [];
  @Local revision: number = 0;
  @Local selectedUri: string = '';
  @Local thumb: image.PixelMap | undefined = undefined;
  @Local preview: image.PixelMap | undefined = undefined;
  @Local showAdd: boolean = false;
  @Local showExit: boolean = false;
  @Local showReorder: boolean = false;
  @Local nameFocused: boolean = false;
  @Local navBarHeight: number = 0;
  @Local statusBarHeight: number = 0;
  @Local showPickDialog: boolean = false;
  // imageStickyHeader starts at position 2 (ImageHeaderState(2))
  headerState: ImageHeaderState = TemplateCreationSheet.initialHeader();
  colors: ColorScheme = appSettings.colors;
  private base: image.PixelMap | undefined = undefined;
  private renderId: number = 0;

  static initialHeader(): ImageHeaderState {
    const s = new ImageHeaderState();
    s.position = 2;
    return s;
  }
  private renderTimer: number = -1;
  private backHandler: () => void = () => this.back();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    if (this.initial !== undefined) {
      this.name = this.initial.name;
      this.filters = this.initial.filters.map((f: FilterInstance) => f.copy());
    }
    pushBackHandler(this.backHandler);
    this.loadBase();
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
    clearTimeout(this.renderTimer);
  }

  canSave(): boolean {
    return this.filters.length > 0;
  }

  back(): void {
    if (this.showPickDialog) {
      this.showPickDialog = false;
    } else if (this.showAdd) {
      this.showAdd = false;
    } else if (this.showReorder) {
      this.showReorder = false;
    } else if (this.showExit) {
      this.showExit = false;
    } else if (this.canSave()) {
      this.showExit = true;
    } else {
      this.onDismiss();
    }
  }

  async loadBase(): Promise<void> {
    const pm = await loadPreviewBase(this.selectedUri, 1000);
    this.base = pm;
    this.thumb = pm;
    this.render();
  }

  render(): void {
    clearTimeout(this.renderTimer);
    const id = ++this.renderId;
    this.renderTimer = setTimeout(async () => {
      const base = this.base;
      if (base === undefined) {
        return;
      }
      try {
        const pm = await renderTemplate(base, this.filters);
        if (id === this.renderId) {
          this.preview = pm;
        }
      } catch (e) {
      }
    }, 200);
  }

  save(): void {
    const t = new TemplateFilter(this.name.trim(), this.filters.map((f: FilterInstance) => f.copy()));
    addTemplateFilter(t, this.replacing);
    this.onSaved(t);
    this.onDismiss();
  }

  // FilterReorderSheet: preview-only items with a drag handle, long press drags
  @Builder
  ReorderContent() {
    List({ space: 8 }) {
      ForEach(this.filters, (f: FilterInstance, i: number) => {
        ListItem() {
          FilterItemView({
            item: f,
            revision: this.revision,
            previewOnly: true,
            showDragHandle: true,
            bg: this.colors.surface,
            radius: 20
          })
            .borderRadius(byIndex(i, this.filters.length))
        }
      }, (f: FilterInstance, i: number) => `${f.uid}_${i}_${this.filters.length}`)
    }
    .width('100%')
    .height(Math.min(560, this.filters.length * 82 + 32))
    .padding({ top: 16, bottom: 16 })
    .scrollBar(BarState.Off)
    .onItemDragStart((_e: ItemDragInfo, index: number) => {
      return this.ReorderDragPreview(index);
    })
    .onItemDrop((_e: ItemDragInfo, from: number, to: number, ok: boolean) => {
      if (ok && to >= 0 && from !== to) {
        const list = this.filters.slice();
        const it = list.splice(from, 1)[0];
        list.splice(Math.min(to, list.length), 0, it);
        this.filters = list;
        this.revision++;
        this.render();
      }
    })
  }

  @Builder
  ReorderDragPreview(index: number) {
    Column() {
      if (index >= 0 && index < this.filters.length) {
        FilterItemView({
          item: this.filters[index],
          previewOnly: true,
          showDragHandle: true,
          bg: this.colors.surfaceContainerHigh,
          radius: 20
        })
      }
    }
    .width('92%')
  }

  @Builder
  AddFilterButton() {
    Row() {
      AppIcon({
        name: 'Rounded.AutoFixHigh',
        color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4)
      })
      Text(tr('add_filter'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4))
        .margin({ left: 8 })
    }
    .height(44)
    .padding({ left: 16, right: 24 })
    .borderRadius(22)
    .backgroundColor(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4))
    .onClick(() => {
      this.showAdd = true;
    })
  }

  @Builder
  ImageSelector() {
    // ImageSelector: Picture in CloverShape (48 dp), MiniEdit end icon; tap picks, long press = one-time picking dialog
    Row() {
      Stack() {
        if (this.thumb !== undefined) {
          Image(this.thumb).width('100%').height('100%').objectFit(ImageFit.Cover)
        } else {
          AppIcon({ name: 'TwoTone.AddPhotoAlt', color: this.colors.onSurface })
        }
      }
      .width(48)
      .height(48)
      .clipShape(new Path().commands(scaledCommands(iconShapeEntries()[8], vp2px(48), vp2px(48))))
      .backgroundColor(this.thumb !== undefined ? Color.Transparent :
      mixColors(this.colors.secondaryContainer, this.colors.surfaceContainer, 0.5))

      Column() {
        Text(tr('image')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(tr('select_template_preview'))
          .fontSize(12)
          .lineHeight(16)
          .fontColor(this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
        .accessibilityText(tr('edit'))
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture().onAction(() => {
        this.showPickDialog = true;
      }),
      TapGesture().onAction(() => {
        this.pickTemplateImage();
      })))
  }

  async pickTemplateImage(mode?: number): Promise<void> {
    const res = mode === undefined ? await pickImages(1) : await pickImages(1, mode);
    if (res.length > 0) {
      this.selectedUri = res[0];
      this.loadBase();
    }
  }

  // imageStickyHeader (position 2, size slider + lock) with the picture on surfaceContainer 80 %, bottom corners
  // rounded
  @Builder
  Header() {
    ImageStickyHeader({
      state: this.headerState,
      expanded: false,
      pad: 0,
      bg: this.colors.surfaceContainerLow
    }) {
      this.HeaderPicture()
    }
  }

  @Builder
  HeaderPicture() {
    Column() {
      if (this.preview !== undefined || this.thumb !== undefined) {
        Image(this.preview ?? this.thumb)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .borderRadius(16)
      }
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .borderRadius({ bottomLeft: 28, bottomRight: 28 })
    .backgroundColor(mixColors(this.colors.surfaceContainer, this.colors.surfaceContainerLow, 0.8))
  }

  @Builder
  NameField() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        TextInput({ text: this.name })
          .fontSize(16)
          .fontColor(this.colors.onSurface)
          .backgroundColor(Color.Transparent)
          .padding({ left: 16, right: 16, top: 22, bottom: 6 })
          .height(56)
          .onFocus(() => {
            this.nameFocused = true;
          })
          .onBlur(() => {
            this.nameFocused = false;
          })
          .onChange((v: string) => {
            // updateTemplateName: control characters are dropped
            const clean = v.replace(/[\u0000-\u001F\u007F-\u009F]/g, '');
            if (clean !== this.name) {
              this.name = clean;
            }
          })
        Text(tr('template_name'))
          .fontSize(this.name.length === 0 && !this.nameFocused ? 16 : 12)
          .fontColor(this.nameFocused ? this.colors.primary : this.colors.onSurfaceVariant)
          .margin({ left: 16, top: this.name.length === 0 && !this.nameFocused ? 17 : 6 })
          .hitTestBehavior(HitTestMode.None)
          .animation({ duration: motion(150) })
      }
      .width('100%')
      .borderRadius(16)
      .border({ width: this.nameFocused ? 2 : 1, color: this.nameFocused ? this.colors.primary : this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .width('100%')
    .padding(8)
    .borderRadius(24)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Filters() {
    if (this.filters.length > 0) {
      Column() {
        Text(tr('filters'))
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding(16)
          .alignSelf(ItemAlign.Start)
        Column({ space: 8 }) {
          ForEach(this.filters, (f: FilterInstance, i: number) => {
            FilterItemView({
              item: f,
              revision: this.revision,
              bg: this.colors.surface,
              onChange: (v: number[]) => {
                f.values = v;
                this.render();
              },
              onVisibility: (v: boolean) => {
                f.visible = v;
                this.render();
              },
              onRemove: () => {
                this.filters = this.filters.filter((_x: FilterInstance, k: number) => k !== i);
                this.revision++;
                this.render();
              },
              onLongPress: () => {
                this.showReorder = true;
              }
            })
          }, (f: FilterInstance, i: number) => `${f.uid}_${this.revision}`)
          this.AddFilterButton()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(8)
      }
      .width('100%')
      .borderRadius(28)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)
    } else {
      this.AddFilterButton()
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')

      Column() {
        // drag handle row: the back arrow over the bar colour
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('exit'))
          .onClick(() => this.back())
        }
        .width('100%')
        .padding(8)
        .backgroundColor(this.colors.surfaceContainerHigh)

        // imageStickyHeader: sticks above the list while locked, scrolls with it when unlocked
        if (this.headerState.isBlocked) {
          this.Header()
        }
        Scroll() {
          Column() {
            if (!this.headerState.isBlocked) {
              this.Header()
            }

            Column({ space: 8 }) {
              this.ImageSelector()
              this.NameField()
              this.Filters()
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ left: 16, right: 16, top: 16, bottom: 16 })
          }
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .backgroundColor(this.colors.surfaceContainerLow)

        Row() {
          IconBox({ name: 'Outlined.Extension' })
          Text(tr('create_template'))
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 12 })
            .layoutWeight(1)
          Button(tr('save'))
            .height(48)
            .shadow(this.canSave() && this.name.trim().length > 0 ? buttonShadow(0.5) : noShadow())
            .padding({ left: 24, right: 24 })
            .enabled(this.canSave() && this.name.trim().length > 0)
            .fontColor(this.canSave() && this.name.trim().length > 0 ? this.colors.onSecondaryContainer :
            mixColors(this.colors.onSurface, this.colors.surfaceContainerHigh, 0.38))
            .backgroundColor(this.canSave() && this.name.trim().length > 0 ? this.colors.secondaryContainer :
            mixColors(this.colors.onSurface, this.colors.surfaceContainerHigh, 0.12))
            .onClick(() => this.save())
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 + this.navBarHeight })
        .backgroundColor(this.colors.surfaceContainerHigh)
      }
      .width('100%')
      // the sheet expands up to the status bar (its content is taller than the screen)
      .height(`calc(100% - ${this.statusBarHeight}vp)`)
      .borderRadius({ topLeft: 28, topRight: 28 })
      .clip(true)
      .transition(TransitionEffect.translate({ y: 800 }).animation({ duration: motion(250), curve: Curve.EaseOut }))

      if (this.showPickDialog) {
        Column() {
          OneTimePickContent({
            onPick: (mode: number) => {
              this.showPickDialog = false;
              this.pickTemplateImage(mode);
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
        .onClick(() => {
          this.showPickDialog = false;
        })
      }

      if (this.showReorder) {
        ModalSheet({
          titleIcon: 'Rounded.Reorder',
          title: tr('reorder'),
          onDismiss: () => {
            this.showReorder = false;
          },
          onConfirm: () => {
            this.showReorder = false;
          },
          content: () => {
            this.ReorderContent()
          }
        })
      }
      if (this.showAdd) {
        AddFiltersSheet({
          previewImage: this.base,
          canAddTemplates: false,
          onDismiss: () => {
            this.showAdd = false;
          },
          onPick: (f: FilterInstance) => {
            const list = this.filters.slice();
            list.push(f);
            this.filters = list;
            this.revision++;
            this.render();
          }
        })
      }
      if (this.showExit) {
        AlertOverlay({
          icon: 'Outlined.Save',
          title: tr('image_not_saved'),
          text: tr('image_not_saved_sub'),
          confirmText: tr('stay'),
          dismissText: tr('exit'),
          onConfirm: () => {
            this.showExit = false;
          },
          onDismiss: () => {
            this.showExit = false;
          },
          onDismissButton: () => {
            this.showExit = false;
            this.onDismiss();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

// FilterTemplateInfoSheet: the QR card (preview above it, name below), delete / share / edit; the share dialog
// offers QR image share, file share, save QR image, save file
@ComponentV2
export struct TemplateInfoSheet {
  @Param template: TemplateFilter = new TemplateFilter('', []);
  @Event onDismiss: () => void = () => {
  };
  @Event onUpdated: (t: TemplateFilter) => void = () => {
  };
  @Local qr: image.PixelMap | undefined = undefined;
  @Local showShare: boolean = false;
  @Local showDelete: boolean = false;
  @Local showEdit: boolean = false;
  colors: ColorScheme = appSettings.colors;
  private cardId: string = `template_card_${Math.round(Math.random() * 1e9)}`;

  aboutToAppear(): void {
    this.makeQr();
  }

  @Monitor('template')
  async makeQr(): Promise<void> {
    try {
      this.qr = await generateBarcode.createBarcode(encodeTemplateFilter(this.template), {
        scanType: scanCore.ScanType.QR_CODE,
        width: 800,
        height: 800,
        margin: 1,
        pixelMapColor: hexNum(this.colors.onSurface),
        backgroundColor: hexNum(this.colors.surfaceContainerHigh)
      });
    } catch (e) {
      this.qr = undefined;
    }
  }

  async captureCard(): Promise<ArrayBuffer | undefined> {
    try {
      const pm = await this.getUIContext().getComponentSnapshot().get(this.cardId,
        { scale: 2, waitUntilRenderFinished: true });
      return await encode(pm, 'image/png', 100);
    } catch (e) {
      return undefined;
    }
  }

  async shareQrImage(): Promise<void> {
    const data = await this.captureCard();
    if (data !== undefined) {
      const uri = writeCache(ctx(), `QR_${timestamp()}.png`, data);
      await shareUris(ctx(), [uri], 'image/png');
      showConfetti();
    }
  }

  // saveImage: the regular image save (ImageSaveTarget with no original) -> the app's filename pattern
  async saveQrImage(): Promise<void> {
    const data = await this.captureCard();
    if (data !== undefined) {
      let w = 0;
      let h = 0;
      try {
        const src = image.createImageSource(data);
        const info = src.getImageInfoSync();
        w = info.size.width;
        h = info.size.height;
        src.release();
      } catch (e) {
      }
      const u = await saveWithPicker(ctx(), constructImageFilename(SaveTarget.of('', w, h, 'png', -1)), data);
      if (u.length > 0) {
        toasts.showToast({ message: tr('saved_to_custom') });
      }
    }
  }

  async shareFile(): Promise<void> {
    const data = new util.TextEncoder().encodeInto(encodeTemplateFilter(this.template));
    const uri = writeCache(ctx(), createTemplateFilename(this.template), bytesBuffer(data));
    await shareUris(ctx(), [uri], 'application/octet-stream');
    showConfetti();
  }

  async saveFile(): Promise<void> {
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = [createTemplateFilename(this.template)];
    let uris: string[] = [];
    try {
      uris = await new picker.DocumentViewPicker(ctx()).save(opts);
    } catch (e) {
      return;
    }
    if (uris.length === 0) {
      return;
    }
    const data = new util.TextEncoder().encodeInto(encodeTemplateFilter(this.template));
    const f = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, bytesBuffer(data));
    fs.closeSync(f);
    toasts.showToast({ message: tr('saved_to_without_filename', '') });
  }

  @Builder
  Card() {
    Column() {
      Column() {
        Column() {
          if (this.qr !== undefined) {
            Image(this.qr).width('100%').height('100%').objectFit(ImageFit.Contain)
          }
        }
        .width(260)
        .height(260)
        .padding(14)
        .backgroundColor(this.colors.surfaceContainerHigh)
        .margin({ top: 52, bottom: 16 })

        Text(this.template.name)
          .fontSize(24)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .width(260)
      }
      .padding(16)
      .borderRadius(16)
      .backgroundColor(this.colors.surfaceContainerLowest)
      .overlay(this.PreviewOverlay(), { align: Alignment.Top, offset: { x: 0, y: -32 } })
    }
    .padding({ top: 32 })
    .id(this.cardId)
  }

  @Builder
  PreviewOverlay() {
    TemplatePreview({ template: this.template, side: 64 })
  }

  @Builder
  Content() {
    Column({ space: 8 }) {
      this.Card()
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Delete', color: this.colors.onError })
        }
        .width(48)
        .height(48)
        .backgroundColor(this.colors.error)
        .accessibilityText(tr('delete'))
        .onClick(() => {
          this.showDelete = true;
        })

        Button(tr('share'))
          .height(48)
          .shadow(buttonShadow(0.5))
          .width('65%')
          .fontColor(this.colors.onPrimary)
          .backgroundColor(this.colors.primary)
          .onClick(() => {
            this.showShare = true;
          })
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.EditAlt', color: this.colors.onSecondary })
        }
        .width(48)
        .height(48)
        .backgroundColor(this.colors.secondary)
        .accessibilityText(tr('edit'))
        .onClick(() => {
          this.showEdit = true;
        })
      }
      .margin({ top: 8 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding(16)
  }

  @Builder
  ShareItem(icon: string, title: string, radius: BorderRadiuses, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .backgroundColor(this.colors.surfaceContainer)
    .onClick(action)
  }

  @Builder
  ShareContent() {
    Column({ space: 4 }) {
      this.ShareItem('Outlined.QrCode', tr('as_qr_code'), byIndex(0, 4), () => {
        this.showShare = false;
        this.shareQrImage();
      })
      this.ShareItem('Rounded.FilePresent', tr('as_file'), byIndex(1, 4), () => {
        this.showShare = false;
        this.shareFile();
      })
      this.ShareItem('Rounded.QrCode2', tr('save_as_qr_code_image'), byIndex(2, 4), () => {
        this.showShare = false;
        this.saveQrImage();
      })
      this.ShareItem('Rounded.Save', tr('save_as_file'), byIndex(3, 4), () => {
        this.showShare = false;
        this.saveFile();
      })
    }
    .width('100%')
  }

  @Builder
  DeleteContent() {
    Column({ space: 16 }) {
      TemplatePreview({ template: this.template, side: 80 })
      Text(tr('delete_template_warn')).fontSize(14).fontColor(this.colors.onSurfaceVariant)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
  }

  build() {
    Stack() {
      ModalSheet({
        titleIcon: 'Outlined.Extension',
        title: tr('template_filter'),
        confirmText: tr('close'),
        onConfirm: () => this.onDismiss(),
        onDismiss: () => this.onDismiss(),
        maxContentHeight: 720,
        content: () => {
          this.Content()
        }
      })
      if (this.showShare) {
        AlertOverlay({
          icon: 'Outlined.AutoFixHigh',
          title: tr('share'),
          confirmText: tr('cancel'),
          confirmTonal: true,
          onConfirm: () => {
            this.showShare = false;
          },
          onDismiss: () => {
            this.showShare = false;
          },
          content: () => {
            this.ShareContent()
          }
        })
      }
      if (this.showDelete) {
        AlertOverlay({
          icon: 'Outlined.Delete',
          title: tr('delete_template'),
          confirmText: tr('cancel'),
          dismissText: tr('delete'),
          onConfirm: () => {
            this.showDelete = false;
          },
          onDismiss: () => {
            this.showDelete = false;
          },
          onDismissButton: () => {
            this.showDelete = false;
            removeTemplateFilter(this.template);
            this.onDismiss();
          },
          content: () => {
            this.DeleteContent()
          }
        })
      }
      if (this.showEdit) {
        TemplateCreationSheet({
          initial: this.template,
          replacing: this.template,
          onDismiss: () => {
            this.showEdit = false;
          },
          onSaved: (t: TemplateFilter) => {
            this.onUpdated(t);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

// FilterTemplateManager (Filters > Manage Templates): select templates (tap / checkbox / select all), duplicate,
// export (ZIP), share (ZIP), delete with confirmation, info sheet, create, import
@ComponentV2
export struct TemplateManagerPage {
  @Event onBack: () => void = () => {
  };
  @Local templates: TemplateFilter[] = [];
  @Local selected: string[] = [];
  @Local info: TemplateFilter | undefined = undefined;
  @Local showCreate: boolean = false;
  @Local showDelete: boolean = false;
  @Local navBarHeight: number = 0;
  colors: ColorScheme = appSettings.colors;
  private backHandler: () => void = () => {
    if (this.selected.length > 0) {
      this.selected = [];
    } else {
      this.onBack();
    }
  };

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.reload();
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  reload(): void {
    this.templates = sortedTemplates();
    const keys = this.templates.map((t: TemplateFilter) => t.key());
    this.selected = this.selected.filter((k: string) => keys.indexOf(k) >= 0);
  }

  selectedTemplates(): TemplateFilter[] {
    return this.templates.filter((t: TemplateFilter) => this.selected.indexOf(t.key()) >= 0);
  }

  toggle(t: TemplateFilter): void {
    const k = t.key();
    this.selected = this.selected.indexOf(k) >= 0 ? this.selected.filter((x: string) => x !== k) :
    this.selected.concat([k]);
  }

  async exportSelected(): Promise<void> {
    const list = this.selectedTemplates();
    const opts = new picker.DocumentSaveOptions();
    opts.newFileNames = [`filter_templates_${timestamp()}.zip`];
    let uris: string[] = [];
    try {
      uris = await new picker.DocumentViewPicker(ctx()).save(opts);
    } catch (e) {
      return;
    }
    if (uris.length === 0) {
      return;
    }
    const data = await exportTemplateFilters(list);
    const f = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, bytesBuffer(data));
    fs.closeSync(f);
    toasts.showToast({ message: tr('saved_to_without_filename', '') });
    this.selected = [];
  }

  async shareSelected(): Promise<void> {
    const data = await exportTemplateFilters(this.selectedTemplates());
    const uri = writeCache(ctx(), `filter_templates_${timestamp()}.zip`, bytesBuffer(data));
    await shareUris(ctx(), [uri], 'application/zip');
    showConfetti();
  }

  @Builder
  ActionBtn(icon: string, label: string, enabled: boolean, container: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      AppIcon({
        name: icon,
        color: container.length > 0 ? this.colors.onErrorContainer :
          (enabled ? this.colors.onSurface : mixColors(this.colors.onSurface, this.colors.surfaceContainer, 0.38))
      })
    }
    .width(container.length > 0 ? 52 : 44)
    .height(container.length > 0 ? 52 : 44)
    .margin({ left: 2, right: 2 })
    .borderRadius(container.length > 0 ? 16 : 22)
    .enabled(enabled)
    .backgroundColor(container.length > 0 ? container : Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  TopActions() {
    if (this.templates.length > 0) {
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: this.selected.length === this.templates.length ? 'Outlined.Deselect' : 'Outlined.SelectAll',
          color: this.colors.onSurface
        })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.selected.length === this.templates.length ? tr('deselect_all') : tr('select_all'))
      .onClick(() => {
        this.selected = this.selected.length === this.templates.length ? [] :
        this.templates.map((t: TemplateFilter) => t.key());
      })
    }
    if (this.selected.length > 0) {
      Row() {
        Text(`${this.selected.length}`)
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 20 })
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
        }
        .width(44)
        .height(44)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('clear_selection'))
        .onClick(() => {
          this.selected = [];
        })
      }
      .margin(8)
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
  }

  @Builder
  Item(t: TemplateFilter, i: number) {
    Row() {
      TemplatePreview({ template: t, side: 64, radius: 12 })
      Column() {
        Text(t.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.selected.indexOf(t.key()) >= 0 ? this.colors.onPrimaryContainer : this.colors.onSurface)
        Text(tr('template_filters_count', `${t.filters.length}`))
          .fontSize(12)
          .fontColor(this.selected.indexOf(t.key()) >= 0 ? this.colors.onPrimaryContainer : this.colors.onSurface)
          .opacity(0.5)
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: 'Outlined.Info',
          color: this.selected.indexOf(t.key()) >= 0 ? this.colors.onPrimaryContainer : this.colors.onSurface
        })
      }
      .width(44)
      .height(44)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('template_filter'))
      .onClick(() => {
        this.info = t;
      })
      Checkbox()
        .shape(CheckBoxShape.ROUNDED_SQUARE)
        .select(this.selected.indexOf(t.key()) >= 0)
        .selectedColor(this.colors.primary)
        .unselectedColor(this.colors.onSurfaceVariant)
        .width(22)
        .height(22)
        .margin({ left: 8, right: 8 })
        .onChange(() => this.toggle(t))
    }
    .width('100%')
    .padding(16)
    .borderRadius(byIndex(i, this.templates.length))
    .backgroundColor(this.selected.indexOf(t.key()) >= 0 ? this.colors.primaryContainer :
    this.colors.surfaceContainer)
    .onClick(() => this.toggle(t))
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.templates.length === 0) {
        Blank()
        Row() {
          AppIcon({ name: 'Outlined.UploadFile', color: this.colors.onPrimaryContainer })
        }
        .width(56)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .backgroundColor(this.colors.primaryContainer)
        .shadow(fabShadow())
        .accessibilityText(tr('import_templates'))
        .onClick(async () => {
          await importTemplateFiles();
          this.reload();
        })
        this.CreateFab()
        Blank()
      } else {
        if (this.selected.length > 0) {
          this.ActionBtn('Rounded.ContentCopy', tr('duplicate'), this.selected.length === 1, '', () => {
            const s = this.selectedTemplates();
            if (s.length === 1) {
              duplicateTemplateFilter(s[0]);
              showConfetti();
            }
            this.selected = [];
            this.reload();
          })
          this.ActionBtn('Outlined.DownloadFile', tr('export'), true, '', () => {
            this.exportSelected();
          })
          this.ActionBtn('Outlined.Share', tr('share'), true, '', () => {
            this.shareSelected();
          })
          this.ActionBtn('Outlined.Delete', tr('delete'), true, this.colors.errorContainer, () => {
            this.showDelete = true;
          })
        }
        Blank()
        if (this.selected.length === 0) {
          Row() {
            AppIcon({ name: 'Outlined.UploadFile', color: this.colors.onTertiaryContainer })
          }
          .width(42)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(21)
          .backgroundColor(this.colors.tertiaryContainer)
          .shadow(fabShadow())
          .accessibilityText(tr('import_templates'))
          .onClick(async () => {
            await importTemplateFiles();
            this.reload();
          })
          this.CreateFab()
        }
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  CreateFab() {
    Row() {
      AppIcon({ name: 'Rounded.Add', color: this.colors.onPrimaryContainer })
      Text(tr('create_template'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onPrimaryContainer)
        .margin({ left: 16 })
    }
    .height(56)
    .margin({ left: 8 })
    .padding({ left: 20, right: 24 })
    .borderRadius(16)
    .backgroundColor(this.colors.primaryContainer)
    .shadow(fabShadow())
    .onClick(() => {
      this.showCreate = true;
    })
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('manage_filter_templates'),
          emoji: this.templates.length === 0 ? 'show' : '',
          onBack: () => this.onBack()
        }) {
          this.TopActions()
        }
        if (this.templates.length === 0) {
          Column() {
            Blank()
            Text(tr('no_template_filters'))
              .fontSize(18)
              .fontColor(this.colors.onSurface)
              .textAlign(TextAlign.Center)
            AppIcon({ name: 'Outlined.ExtensionOff', color: this.colors.onSurface, iconSize: 128 })
              .margin({ top: 16 })
            Blank()
          }
          .layoutWeight(1)
          .width('100%')
          .padding(16)
        } else {
          List({ space: 4 }) {
            ForEach(this.templates, (t: TemplateFilter, i: number) => {
              ListItem() {
                this.Item(t, i)
              }
            }, (t: TemplateFilter, i: number) => `${i}-${t.key()}-${this.selected.indexOf(t.key()) >= 0}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 16, right: 16 })
          .contentStartOffset(16)
          .contentEndOffset(16)
          .scrollBar(BarState.Off)
        }
        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.info !== undefined) {
        TemplateInfoSheet({
          template: this.info,
          onDismiss: () => {
            this.info = undefined;
            this.reload();
          },
          onUpdated: (t: TemplateFilter) => {
            this.info = t;
            this.reload();
          }
        })
      }
      if (this.showCreate) {
        TemplateCreationSheet({
          onDismiss: () => {
            this.showCreate = false;
            this.reload();
          }
        })
      }
      if (this.showDelete) {
        AlertOverlay({
          icon: 'Outlined.Delete',
          title: tr('delete_templates'),
          text: tr('delete_templates_warning', `${this.selected.length}`),
          confirmText: tr('delete'),
          dismissText: tr('cancel'),
          confirmColor: this.colors.errorContainer,
          confirmContentColor: this.colors.onErrorContainer,
          dismissColor: this.colors.primary,
          dismissContentColor: this.colors.onPrimary,
          onConfirm: () => {
            this.selectedTemplates().forEach((t: TemplateFilter) => removeTemplateFilter(t));
            this.selected = [];
            this.showDelete = false;
            this.reload();
          },
          onDismiss: () => {
            this.showDelete = false;
          },
          onDismissButton: () => {
            this.showDelete = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
