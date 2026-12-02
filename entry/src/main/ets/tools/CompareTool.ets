import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { openOneTimeSave } from '../common/OneTimeSave';
import { blendArgb, ColorScheme, mixColors, onPrimaryContainerFixed, primaryContainerFixed } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppNav } from '../common/Nav';
import { ModalSheet } from '../components/ModalSheet';
import { EnhancedSlider } from '../components/EnhancedSlider';
import { EnhancedSliderItem } from '../components/EnhancedSliderItem';
import { SavingOverlay } from '../components/SavingOverlay';
import { ColorRowSelector } from '../components/ColorRowSelector';
import { DataSelector } from '../components/DataSelector';
import { OneTimePickContent } from '../components/OneTimePickDialog';
import { TransparencyChecker } from '../components/Checker';
import { pickImages } from '../common/Picker';
import {
  copyImageToClipboard, encode, encodeFormat, fileNameOf, FORMATS, formatGroups, formatVariants, ImageFormatInfo,
  loadImage, LoadedImage, saveWithPicker, shareData, transform
} from '../common/ImageCore';
import { ChannelMap, COMPARISON_TYPES, DiffResult, pixelsForDiff } from '../common/ImageDiff';
import { channelTask, combineTask, diffTask } from '../common/DiffTask';
import { taskpool } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'BuildProfile';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { RectShape } from '@kit.ArkUI';
import { toasts } from '../common/Toast';

// CompareType entries
const SLIDE = 0;
const SIDE_BY_SIDE = 1;
const TAP = 2;
const TRANSPARENCY = 3;
const PIXEL_BY_PIXEL = 4;
const TYPE_ICONS: string[] = ['Outlined.Compare', 'Outlined.ZoomIn', 'Outlined.TouchApp', 'Outlined.Tonality',
  'Outlined.Cube'];
const TYPE_TITLES: string[] = ['slide', 'side_by_side', 'toggle_tap', 'transparency', 'pixel_by_pixel'];

class CompareEntry {
  uri: string = '';
  pm: image.PixelMap | undefined = undefined;
}

// Port of feature/compare (CompareContent, CompareScreenContent(Impl), CompareScreenTopAppBar,
// CompareSelectionButtons, CompareShareSheet, CompareComponent)
@ComponentV2
export struct CompareTool {
  @Param initialUris: string[] = [];
  @Local first: CompareEntry | undefined = undefined;
  @Local second: CompareEntry | undefined = undefined;
  @Local compareType: number = SLIDE;
  @Local progress: number = 50;
  @Local rotation: number = 0;
  @Local labels: boolean = true;
  @Local showSecond: boolean = false;
  @Local busy: boolean = false;
  @Local showShare: boolean = false;
  @Local showTune: boolean = false;
  @Local showPickDialog: boolean = false;
  @Local shareFormat: ImageFormatInfo = FORMATS[1];
  // PixelByPixelCompareState: highlight colour (red), comparison type (AE), score
  @Local highlightColor: number = 0xFFFF0000;
  @Local comparisonType: string = 'AE';
  @Local score: number | undefined = undefined;
  @Local diffPm: image.PixelMap | undefined = undefined;
  @Local diffBusy: boolean = false;
  @Local boxW: number = 1;
  @Local boxH: number = 1;
  @Local thumbY: number = -1;
  @Local zoom: number = 1;
  @Local zoomCx: number = 0;
  @Local zoomCy: number = 0;
  private pinchBase: number = 1;
  private jobGen: number = 0;
  private panCx: number = 0;
  private panCy: number = 0;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  private diffTimer: number = -1;
  private diffGen: number = 0;
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    if (this.initialUris.length === 2) {
      this.updateUris(this.initialUris[0], this.initialUris[1]);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  hasData(): boolean {
    return this.first?.pm !== undefined && this.second?.pm !== undefined;
  }

  async pick(mode?: number): Promise<void> {
    const res = await pickImages(2, mode);
    if (res.length === 0) {
      return;
    }
    if (res.length !== 2) {
      toasts.showToast({ message: tr('pick_two_images') });
      return;
    }
    await this.updateUris(res[0], res[1]);
  }

  async updateUris(a: string, b: string): Promise<void> {
    this.busy = true;
    try {
      const fa: LoadedImage = await loadImage(a);
      const fb: LoadedImage = await loadImage(b);
      const ea = new CompareEntry();
      ea.uri = a;
      ea.pm = fa.pixelMap;
      const eb = new CompareEntry();
      eb.uri = b;
      eb.pm = fb.pixelMap;
      this.first = ea;
      this.second = eb;
      this.rotation = 0;
      this.progress = this.compareType === PIXEL_BY_PIXEL ? 4 : 50;
      this.scheduleDiff();
    } catch (e) {
      toasts.showToast({ message: tr('something_went_wrong') });
    }
    this.busy = false;
  }

  swap(): void {
    const f = this.first;
    this.first = this.second;
    this.second = f;
    this.scheduleDiff();
  }

  async rotateImages(): Promise<void> {
    if (!this.first?.pm || !this.second?.pm) {
      return;
    }
    const old = this.rotation;
    this.rotation = old === 90 ? 0 : 90;
    this.busy = true;
    const rot = async (pm: image.PixelMap): Promise<image.PixelMap> => {
      const a = await transform(pm, 0, 0, (180 - old + 360) % 360, false);
      const b = await transform(a, 0, 0, this.rotation, false);
      a.release();
      return b;
    };
    const ea = new CompareEntry();
    ea.uri = this.first.uri;
    ea.pm = await rot(this.first.pm);
    const eb = new CompareEntry();
    eb.uri = this.second.uri;
    eb.pm = await rot(this.second.pm);
    this.first = ea;
    this.second = eb;
    this.busy = false;
    this.scheduleDiff();
  }

  setType(t: number): void {
    this.compareType = t;
    this.zoom = 1;
    if (t === PIXEL_BY_PIXEL) {
      this.progress = 4;
      this.scheduleDiff();
    }
  }

  // createPixelByPixelTransformation, recomputed 300 ms after the last change
  scheduleDiff(): void {
    if (this.compareType !== PIXEL_BY_PIXEL || !this.hasData()) {
      return;
    }
    clearTimeout(this.diffTimer);
    const gen = ++this.diffGen;
    this.diffTimer = setTimeout(async () => {
      this.diffBusy = true;
      try {
        const pm = await this.makeDiff();
        if (gen === this.diffGen) {
          const old = this.diffPm;
          this.diffPm = pm;
          old?.release();
        } else {
          pm?.release();
        }
      } catch (e) {
        hilog.warn(0, 'Compare', 'diff failed %{public}s', JSON.stringify(e));
      }
      if (gen === this.diffGen) {
        this.diffBusy = false;
      }
    }, 300);
  }

  async makeDiff(): Promise<image.PixelMap | undefined> {
    if (!this.first?.pm || !this.second?.pm) {
      return undefined;
    }
    const px = await pixelsForDiff(this.first.pm, this.second.pm);
    const s = this.first.pm.getImageInfoSync().size;
    const t0 = Date.now();
    let res: DiffResult;
    if (this.comparisonType === 'SSIM' || this.comparisonType === 'NCC') {
      const tasks: Promise<Object>[] = [];
      for (let c = 0; c < 4; c++) {
        tasks.push(taskpool.execute(new taskpool.Task(channelTask, px[0].buffer.slice(0), px[1].buffer.slice(0),
          s.width, s.height, c, this.comparisonType)));
      }
      const maps = (await Promise.all(tasks)) as ChannelMap[];
      const mapBufs: ArrayBuffer[] = maps.map((m: ChannelMap): ArrayBuffer => m.map);
      const scores: number[] = maps.map((m: ChannelMap): number => m.score);
      res = (await taskpool.execute(new taskpool.Task(combineTask, px[0].buffer,
        mapBufs, scores, s.width, s.height,
        this.comparisonType, this.highlightColor, this.progress))) as DiffResult;
    } else {
      const task = new taskpool.Task(diffTask, px[0].buffer, px[1].buffer, s.width, s.height, this.comparisonType,
        this.highlightColor, this.progress);
      res = (await taskpool.execute(task)) as DiffResult;
    }
    if (BuildProfile.DEBUG) {
      hilog.warn(0, 'Compare', 'diff %{public}s %{public}d ms', this.comparisonType, Date.now() - t0);
    }
    this.score = Math.round(res.score * 100) / 100;
    return image.createPixelMap(res.pixels, {
      size: { width: s.width, height: s.height }, srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.BGRA_8888, editable: true
    });
  }

  // getOverlappedImage: the second image with the left `progress` % replaced by the first one
  async overlapped(): Promise<image.PixelMap | undefined> {
    if (!this.first?.pm || !this.second?.pm) {
      return undefined;
    }
    const after = await transform(this.second.pm, 0, 0, 0, false);
    const s = after.getImageInfoSync().size;
    const before = await transform(this.first.pm, s.width, s.height, 0, false);
    const cw = Math.round(s.width * this.progress / 100);
    if (cw > 0) {
      await before.crop({ x: 0, y: 0, size: { width: cw, height: s.height } });
      const canvas = new drawing.Canvas(after);
      canvas.drawImage(before, 0, 0);
    }
    before.release();
    return after;
  }

  async resultImage(): Promise<image.PixelMap | undefined> {
    if (this.compareType === PIXEL_BY_PIXEL) {
      // the shown diff is up to date unless a recomputation is pending
      if (this.diffPm && !this.diffBusy) {
        return transform(this.diffPm, 0, 0, 0, false);
      }
      return this.makeDiff();
    }
    if (this.compareType === SLIDE) {
      return this.overlapped();
    }
    return undefined;
  }

  outName(): string {
    const t = SaveTarget.of('', 0, 0, this.shareFormat.ext, 0);
    return constructImageFilename(t);
  }

  async save(): Promise<void> {
    this.showShare = false;
    this.busy = true;
    const gen = ++this.jobGen;
    try {
      const pm = await this.resultImage();
      if (gen !== this.jobGen) {
        pm?.release();
        return;
      }
      if (pm) {
        const s = pm.getImageInfoSync().size;
        const t = SaveTarget.of('', s.width, s.height, this.shareFormat.ext, 0);
        const data = await encodeFormat(pm, this.shareFormat, 100);
        const uri = await saveWithPicker(this.ctx(), constructImageFilename(t), data);
        if (uri.length > 0) {
          toasts.showToast({ message: tr('saved_to_custom') });
        }
        pm.release();
      }
    } catch (e) {
    }
    this.busy = false;
  }

  async share(): Promise<void> {
    this.showShare = false;
    this.busy = true;
    const gen = ++this.jobGen;
    try {
      const pm = await this.resultImage();
      if (gen !== this.jobGen) {
        pm?.release();
        return;
      }
      if (pm) {
        const data = await encodeFormat(pm, this.shareFormat, 100);
        await shareData(this.ctx(), this.outName(), data, this.shareFormat.mime);
        pm.release();
      }
    } catch (e) {
    }
    this.busy = false;
  }

  async copy(): Promise<void> {
    this.busy = true;
    const gen = ++this.jobGen;
    try {
      const pm = await this.resultImage();
      if (gen !== this.jobGen) {
        pm?.release();
        return;
      }
      if (pm) {
        await copyImageToClipboard(pm);
        toasts.showToast({ message: tr('copied') });
      }
    } catch (e) {
    }
    this.busy = false;
  }

  fillsBox(): boolean {
    return this.compareType !== SLIDE;
  }

  aspect(): number {
    const pm = this.first?.pm;
    if (!pm) {
      return 1;
    }
    const s = pm.getImageInfoSync().size;
    return s.height > 0 ? s.width / s.height : 1;
  }

  // ---------- UI ----------
  @Builder
  TopIcon(icon: string, action: () => void, selected: () => boolean = () => false) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: selected() ? this.colors.onSecondary : this.colors.onSurface })
    }
    .width(44)
    .height(44)
    .backgroundColor(selected() ? this.colors.secondary : Color.Transparent)
    .onClick(action)
  }

  @Builder
  TopBar() {
    Column() {
      Row() {
        this.TopIcon('Rounded.ArrowBack', () => AppNav.back())
        if (this.hasData()) {
          Text(tr(TYPE_TITLES[this.compareType]))
            .fontSize(22)
            .fontColor(this.colors.onSurface)
            .maxLines(1)
            .layoutWeight(1)
            .margin({ left: 8 })
          if (this.compareType === SLIDE || this.compareType === PIXEL_BY_PIXEL) {
            this.TopIcon('Rounded.Share', () => {
              this.showShare = true;
            })
          }
          this.TopIcon('Rounded.SwapHoriz', () => this.swap())
          this.TopIcon(this.rotation === 90 ? 'Rounded.RotateLeft' : 'Rounded.RotateRight', () => this.rotateImages())
          if (this.compareType !== PIXEL_BY_PIXEL) {
            this.TopIcon('Rounded.Label', () => {
              this.labels = !this.labels;
            }, () => this.labels)
          }
        } else {
          Blank()
          TopAppBarEmoji()
        }
      }
      .width('100%')
      .height(64)
      .padding({ left: 4, right: 4 })

      if (!this.hasData()) {
        Text(tr('compare'))
          .fontSize(28)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .padding({ left: 16, right: 16 })
          .margin({ top: 20 })
          .alignSelf(ItemAlign.Start)
      }
    }
    .width('100%')
    .height((this.hasData() ? 64 : 152) + this.statusBarHeight)
    .padding({ top: this.statusBarHeight })
    .backgroundColor(this.colors.surfaceContainer)
  }

  @Builder
  Images() {
    Stack({ alignContent: alignOf(this.compareType) }) {
      TransparencyChecker({ cell: 10 }).width('100%').height('100%')
      if (this.compareType === SLIDE) {
        // images zoom (double tap / pinch); the divider stays in view coordinates
        Stack() {
          Image(this.second?.pm).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image(this.first?.pm)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .clipShape(new RectShape({
              width: Math.max(0, this.zoomCx + (this.boxW * this.progress / 100 - this.zoomCx) / this.zoom),
              height: this.boxH
            }))
        }
        .width('100%')
        .height('100%')
        .scale({ x: this.zoom, y: this.zoom, centerX: this.zoomCx, centerY: this.zoomCy })
        // DefaultOverlay: primary line + dashed primaryContainer line (24/24), pill thumb with DragHandle
        Line()
          .startPoint([0, 0])
          .endPoint([0, this.boxH])
          .stroke(this.colors.primary)
          .strokeWidth(2)
          .width(2)
          .height(this.boxH)
          .position({ x: this.boxW * this.progress / 100 - 1, y: 0 })
        Line()
          .startPoint([1, 0])
          .endPoint([1, this.boxH])
          .stroke(this.colors.primaryContainer)
          .strokeWidth(2)
          .strokeDashArray([24, 24])
          .width(2)
          .height(this.boxH)
          .position({ x: this.boxW * this.progress / 100 - 1, y: 0 })
        Stack() {
          AppIcon({ name: 'Rounded.DragHandle', color: this.colors.primaryContainer, iconSize: 18 })
            .rotate({ angle: 90 })
            .scale({ x: 1.2, y: 1.2 })
        }
        .width(18)
        .height(36)
        .borderRadius(9)
        .clip(true)
        .backgroundColor(this.colors.primary)
        .shadow({ radius: 4, color: '#33000000', offsetY: 1 })
        .position({
          x: this.boxW * this.progress / 100 - 9,
          y: Math.max(0, Math.min(this.boxH - 36, (this.thumbY < 0 ? this.boxH / 2 : this.thumbY) - 18))
        })
      } else if (this.compareType === SIDE_BY_SIDE) {
        Column() {
          Image(this.first?.pm).width('100%').layoutWeight(1).objectFit(ImageFit.Contain)
          Divider().color(this.colors.outlineVariant)
          Image(this.second?.pm).width('100%').layoutWeight(1).objectFit(ImageFit.Contain)
        }
        .width('100%')
        .height('100%')
        .scale({ x: this.zoom, y: this.zoom, centerX: this.zoomCx, centerY: this.zoomCy })
      } else if (this.compareType === TAP) {
        Image(this.showSecond ? this.second?.pm : this.first?.pm)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom, centerX: this.zoomCx, centerY: this.zoomCy })
      } else if (this.compareType === TRANSPARENCY) {
        Stack() {
          Image(this.first?.pm).width('100%').height('100%').objectFit(ImageFit.Contain)
          Image(this.second?.pm)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Contain)
            .opacity(this.progress / 100)
        }
        .width('100%')
        .height('100%')
        .scale({ x: this.zoom, y: this.zoom, centerX: this.zoomCx, centerY: this.zoomCy })
      } else {
        Image(this.diffPm ?? this.first?.pm).width('100%').height('100%').objectFit(ImageFit.Contain)
          .scale({ x: this.zoom, y: this.zoom, centerX: this.zoomCx, centerY: this.zoomCy })
        if (this.diffBusy) {
          LoadingProgress().width(48).height(48).color(this.colors.primary)
        }
      }
      // CompareLabel: first at the top start, second at the bottom end (side by side: bottom start)
      if (this.compareType !== PIXEL_BY_PIXEL && this.labels) {
        if (this.compareType !== TAP || !this.showSecond) {
          Text(fileNameOf(this.first?.uri ?? ''))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(onPrimaryContainerFixed(this.colors))
            .backgroundColor(blendArgb(primaryContainerFixed(this.colors), '#FF000000', 0.2))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius({ bottomRight: 8 })
            .maxLines(1)
            .position({ x: 0, y: 0 })
        }
        if (this.compareType !== TAP || this.showSecond) {
          Text(fileNameOf(this.second?.uri ?? ''))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(onPrimaryContainerFixed(this.colors))
            .backgroundColor(blendArgb(primaryContainerFixed(this.colors), '#FF000000', 0.2))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(this.compareType === SIDE_BY_SIDE ? { topRight: 8 } : { topLeft: 8 })
            .maxLines(1)
            .opacity(this.compareType === TRANSPARENCY ? this.progress / 100 : 1)
            .position(this.compareType === SIDE_BY_SIDE ? { left: 0, bottom: 0 } : { right: 0, bottom: 0 })
        }
      }
    }
    .width('100%')
    .aspectRatio(this.fillsBox() ? undefined : this.aspect())
    .layoutWeight(this.fillsBox() ? 1 : undefined)
    .constraintSize({ maxHeight: '100%' })
    .borderRadius(12)
    .clip(true)
    .onAreaChange((o: Area, n: Area) => {
      this.boxW = Math.max(1, Number(n.width));
      this.boxH = Math.max(1, Number(n.height));
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      // zoomable: double tap zooms in at the tap point / back out
      TapGesture({ count: 2 }).onAction((e: GestureEvent) => {
        if (this.zoom > 1) {
          this.zoom = 1;
        } else if (e.fingerList.length > 0) {
          this.zoomCx = e.fingerList[0].localX;
          this.zoomCy = e.fingerList[0].localY;
          this.zoom = 2;
        }
      }),
      TapGesture().onAction(() => {
        if (this.compareType === TAP) {
          this.showSecond = !this.showSecond;
        }
      }),
      PinchGesture({ fingers: 2 })
        .onActionStart((e: GestureEvent) => {
          this.pinchBase = this.zoom;
          if (this.zoom <= 1) {
            this.zoomCx = e.pinchCenterX;
            this.zoomCy = e.pinchCenterY;
          }
        })
        .onActionUpdate((e: GestureEvent) => {
          this.zoom = Math.max(1, Math.min(8, this.pinchBase * e.scale));
        }),
      PanGesture({ distance: 1 })
        .onActionStart((e: GestureEvent) => {
          this.panCx = this.zoomCx;
          this.panCy = this.zoomCy;
        })
        .onActionUpdate((e: GestureEvent) => {
          if (this.compareType === SLIDE) {
            if (e.fingerList.length > 0) {
              this.progress = Math.max(0, Math.min(100, e.fingerList[0].localX / this.boxW * 100));
              this.thumbY = e.fingerList[0].localY;
            }
          } else if (this.zoom > 1) {
            // move the zoomed image with the finger
            const k = this.zoom / (this.zoom - 1);
            this.zoomCx = Math.max(0, Math.min(this.boxW, this.panCx - e.offsetX * k / this.zoom));
            this.zoomCy = Math.max(0, Math.min(this.boxH, this.panCy - e.offsetY * k / this.zoom));
          }
        })
    ))
  }

  @Builder
  TypeButtons() {
    Row() {
      ForEach([SLIDE, SIDE_BY_SIDE, TAP, TRANSPARENCY, PIXEL_BY_PIXEL], (t: number) => {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: TYPE_ICONS[t], color: this.colors.onSurface })
        }
        .width(44)
        .height(44)
        .backgroundColor(this.compareType === t ? this.colors.secondaryContainer : Color.Transparent)
        .accessibilityText(tr(TYPE_TITLES[t]))
        .onClick(() => this.setType(t))
      }, (t: number) => `${t}`)
    }
    .borderRadius(22)
    .backgroundColor(this.colors.surfaceContainerLowest)
  }

  @Builder
  PickFab() {
    Row() {
      AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
    }
    .width(56)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .borderRadius(16)
    .backgroundColor(this.colors.primaryContainer)
    .accessibilityText(tr('pick_image_alt'))
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        this.showPickDialog = true;
      }),
      TapGesture().onAction(() => {
        this.pick();
      })))
  }

  @Builder
  Content() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Column() {
          this.Images()
        }
        .padding(4)
        .borderRadius(Sh.sRadius(Sh.corner(20)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
        .margin(16)
        .justifyContent(FlexAlign.Center)
        .height(this.fillsBox() ? '94%' : undefined)

        if (this.compareType === PIXEL_BY_PIXEL) {
          // score badge (top start) and tune button (bottom end)
          Row({ space: 4 }) {
            Text(`${this.comparisonType} ${tr('score')}${this.score !== undefined ? ': ' + this.score : ''}`)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(onPrimaryContainerFixed(this.colors))
            if (this.score === undefined) {
              LoadingProgress().width(16).height(16).color(onPrimaryContainerFixed(this.colors))
            }
          }
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(4)
          .backgroundColor(blendArgb(primaryContainerFixed(this.colors), '#FF000000', 0.2))
          .position({ x: 8, y: 8 })

          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Tune', color: this.colors.onPrimary })
          }
          .width(44)
          .height(44)
          .backgroundColor(this.colors.primary)
          .opacity(0.9)
          .position({ right: 8, bottom: 8 })
          .onClick(() => {
            this.showTune = true;
          })
        }
      }
      .width('100%')
      .layoutWeight(1)

      if (this.compareType !== TAP && this.compareType !== SIDE_BY_SIDE) {
        Row() {
          this.TypeButtons()
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 4 })
        .backgroundColor(this.colors.surfaceContainer)
      }
      // BottomAppBar: slider (or the type buttons) + pick FAB
      Row() {
        if (this.compareType === TAP || this.compareType === SIDE_BY_SIDE) {
          this.TypeButtons()
        } else {
          Column() {
            EnhancedSlider({
              value: this.progress,
              min: 0,
              max: 100,
              containerColor: this.colors.surfaceContainer,
              onValue: (v: number) => {
                this.progress = v;
              },
              onFinished: () => this.scheduleDiff()
            })
          }
          .layoutWeight(1)
          .margin({ right: 16 })
        }
        Blank()
        this.PickFab()
      }
      .width('100%')
      .height(80 + this.navBarHeight)
      .padding({ left: 16, right: 16, bottom: this.navBarHeight })
      .backgroundColor(this.colors.surfaceContainer)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  Empty() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        Column() {
          Column() {
            Stack() {
              AppIcon({ name: 'TwoTone.Compare', color: this.colors.onSurfaceVariant, iconSize: 56 })
            }
            .width(100)
            .height(100)
            .borderRadius(36)
            .backgroundColor(this.colors.primaryContainer)

            Text(tr('pick_two_images'))
              .fontSize(16)
              .fontColor(this.colors.onSurface)
              .margin({ top: 16 })
          }
          .padding({ left: 20, right: 20, top: 20, bottom: 24 })
          .borderRadius(Sh.sRadius(Sh.corner(20)))
          .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
          .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))
          .onClick(() => this.pick())
        }
        .width('100%')
        .padding(20)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)

      Row() {
        AppIcon({ name: 'Rounded.AddPhotoAlt', color: this.colors.onPrimaryContainer })
        Text(tr('pick_image_alt'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onPrimaryContainer)
          .margin({ left: 16 })
      }
      .padding({ left: 20, right: 24 })
      .height(64)
      .borderRadius(18)
      .backgroundColor(this.colors.primaryContainer)
      .margin({ bottom: 16 + this.navBarHeight })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ duration: 400 }).onAction(() => {
          this.showPickDialog = true;
        }),
        TapGesture().onAction(() => {
          this.pick();
        })))
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  ShareContent() {
    Column({ space: 4 }) {
      Image(this.compareType === PIXEL_BY_PIXEL ? (this.diffPm ?? this.first?.pm) : this.second?.pm)
        .width(120)
        .height(100)
        .objectFit(ImageFit.Cover)
        .borderRadius(28)
        .margin({ top: 16, bottom: 8 })
      // ImageFormatSelector: title over an inner container
      Column() {
      Text(tr('image_format'))
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .margin({ top: 12, bottom: 12 })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
        ForEach(formatGroups(FORMATS), (f: ImageFormatInfo) => {
          Text(f.title)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .height(40)
            .padding({ left: 14, right: 14 })
            .margin(4)
            .borderRadius(12)
            .fontColor(this.shareFormat.title === f.title ? this.colors.onTertiary : this.colors.onSurface)
            .backgroundColor(this.shareFormat.title === f.title ? this.colors.tertiary : this.colors.surfaceContainerHigh)
            .onClick(() => {
              if (this.shareFormat.title !== f.title) {
                this.shareFormat = f;
              }
            })
        }, (f: ImageFormatInfo) => f.title)
      }
      .width('100%')
      .padding(12)
      .borderRadius(16)
      .backgroundColor(this.colors.surfaceContainerLow)

      // compression types of the group (PNG)
      if (formatVariants(FORMATS, this.shareFormat.title).length > 1) {
        Column() {
          Text(tr('compression_type'))
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ top: 4, bottom: 8 })
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
            ForEach(formatVariants(FORMATS, this.shareFormat.title), (f: ImageFormatInfo) => {
              Text(f.variantTitle)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .height(40)
                .padding({ left: 14, right: 14 })
                .margin(4)
                .borderRadius(12)
                .fontColor(this.shareFormat === f ? this.colors.onTertiary : this.colors.onSurface)
                .backgroundColor(this.shareFormat === f ? this.colors.tertiary : this.colors.surfaceContainerHigh)
                .onClick(() => {
                  this.shareFormat = f;
                })
            }, (f: ImageFormatInfo) => f.variantTitle)
          }
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .margin({ top: 4 })
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainerLow)
      }
      }
      .width('100%')
      .padding({ left: 8, right: 8, bottom: 8 })
      .borderRadius(24)
      .backgroundColor(this.colors.surfaceContainerHigh)
      .margin({ bottom: 8 })

      // long press = OneTimeSaveLocationSelectionDialog (hasOriginalUri = false)
      this.ShareItem(tr('save'), 'Rounded.Save', this.colors.primaryContainer, 0, () => this.save(),
        () => openOneTimeSave(() => this.save(), false))
      this.ShareItem(tr('copy'), 'Rounded.ContentCopy', this.colors.secondaryContainer, 1, () => this.copy())
      this.ShareItem(tr('share'), 'Rounded.Share', this.colors.tertiaryContainer, 2, () => this.share())
    }
    .padding({ bottom: 16 })
  }

  @Builder
  ShareItem(title: string, icon: string, color: string, index: number, action: () => void,
    longAction?: () => void) {
    Row() {
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).layoutWeight(1)
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(index === 0 ? { topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 } :
      (index === 2 ? { topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 } : 4))
    .backgroundColor(color)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture({ duration: 400 }).onAction(() => {
        if (longAction !== undefined) {
          longAction();
        }
      }),
      TapGesture().onAction(() => action())))
  }

  @Builder
  TuneContent() {
    Column({ space: 4 }) {
      Column() {
        ColorRowSelector({
          value: this.highlightColor,
          title: tr('highlight_color'),
          icon: 'Rounded.Highlight',
          allowAlpha: false,
          onChange: (c: number) => {
            this.highlightColor = c;
            this.scheduleDiff();
          }
        })
      }
      .borderRadius({ topLeft: 16, topRight: 16, bottomLeft: 4, bottomRight: 4 })
      .backgroundColor(this.colors.surfaceContainer)

      EnhancedSliderItem({
        value: this.progress,
        title: tr('threshold'),
        icon: 'Rounded.Percent',
        min: 0,
        max: 100,
        radius: { topLeft: 4, topRight: 4, bottomLeft: 4, bottomRight: 4 },
        onValue: (v: number) => {
          this.progress = v;
        },
        onFinished: () => this.scheduleDiff()
      })

      Column() {
        DataSelector({
          title: tr('pixel_comparison_type'),
          icon: 'Rounded.Pix',
          entries: COMPARISON_TYPES,
          selected: COMPARISON_TYPES.indexOf(this.comparisonType),
          spanCount: 1,
          onSelect: (i: number) => {
            if (this.comparisonType !== COMPARISON_TYPES[i]) {
              this.score = undefined;
            }
            this.comparisonType = COMPARISON_TYPES[i];
            this.scheduleDiff();
          }
        })
      }
      .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 16, bottomRight: 16 })
      .backgroundColor(this.colors.surfaceContainer)
    }
    .padding({ top: 8, bottom: 8 })
  }

  build() {
    Stack() {
      Column() {
        this.TopBar()
        if (this.hasData()) {
          this.Content()
        } else {
          this.Empty()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      if (this.showShare) {
        ModalSheet({
          titleIcon: 'Rounded.IosShare',
          title: tr('share'),
          onDismiss: () => {
            this.showShare = false;
          },
          onConfirm: () => {
            this.showShare = false;
          },
          content: () => {
            this.ShareContent()
          }
        })
      }

      if (this.showTune) {
        ModalSheet({
          titleIcon: 'Rounded.Tune',
          title: tr(TYPE_TITLES[this.compareType]),
          confirmPrimary: true,
          onDismiss: () => {
            this.showTune = false;
          },
          onConfirm: () => {
            this.showTune = false;
          },
          content: () => {
            this.TuneContent()
          }
        })
      }

      if (this.showPickDialog) {
        Stack() {
          Column().width('100%').height('100%').backgroundColor('#99000000')
            .onClick(() => {
              this.showPickDialog = false;
            })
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
        }
        .width('100%')
        .height('100%')
      }

      if (this.busy) {
        // LoadingDialog(onCancelLoading = cancelSaving)
        SavingOverlay({
          onCancel: () => {
            this.jobGen++;
            this.busy = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

function alignOf(t: number): Alignment {
  return t === PIXEL_BY_PIXEL ? Alignment.Center : Alignment.TopStart;
}
