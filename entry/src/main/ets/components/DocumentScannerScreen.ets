// Port of lib/documentscanner: DocumentScannerActivity (camera -> corners -> adjust -> crop, up to 24 pages),
// ImageCropView (the photo with the draggable cropper: corners, edges, magnifier while a corner is held),
// CircleButton / DoneButton, ImageUtil.crop and FileUtil.createImageFile. Colours as the app passes them
// (core/ui foss DocumentScannerImpl): handles / frame / button icons onPrimaryContainerFixed, button containers
// and handle outlines primaryContainerFixed, the done button primaryFixed with an onPrimaryFixed check.
// The photo is taken with the system camera picker (ActivityResultContracts.TakePicture on Android).
import { cameraPicker, camera } from '@kit.CameraKit';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { taskpool } from '@kit.ArkTS';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, onPrimaryContainerFixed, primaryContainerFixed } from '../common/Theme';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { showFailureToast, showToast } from '../common/Toast';
import { applyStatusBarContent, lightStatusBarContent } from '../common/WindowUtil';
import { detectionScale } from '../common/DocumentDetector';
import { cornersTask, warpTask } from '../common/DocumentTask';
import { AppIcon } from './AppIcon';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'BuildProfile';

const MAX_NUM_DOCUMENTS = 24;
const CROPPED_IMAGE_QUALITY = 100;
const CROPPER_OFFSET_WHEN_CORNERS_NOT_FOUND = 100.0;
// dimens.xml
const VERTICAL_PADDING = 15.4;
const BUTTONS_MIN_HEIGHT = 200;
const STROKE = 1.2;
const PREVIEW_MAX_SIDE = 2048;

// Material baseline icons of the buttons (ic_baseline_arrow_back_24 / check / add)
const IC_BACK = 'M20,11H7.83l5.59,-5.59L12,4l-8,8 8,8 1.41,-1.41L7.83,13H20v-2z';
const IC_CHECK = 'M9,16.17L4.83,12l-1.42,1.41L9,19 21,7l-1.41,-1.41z';
const IC_ADD = 'M19,13h-6v6h-2v-6H5v-2h6V5h2v6h6v2z';

class ScanDocument {
  path: string = '';
  width: number = 0;
  height: number = 0;
  // corners in photo pixels: tl, tr, br, bl (x, y)
  corners: number[] = [];

  constructor(path: string, width: number, height: number, corners: number[]) {
    this.path = path;
    this.width = width;
    this.height = height;
    this.corners = corners;
  }
}

class PreviewBounds {
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;

  constructor(left: number, top: number, right: number, bottom: number) {
    this.left = left;
    this.top = top;
    this.right = right;
    this.bottom = bottom;
  }

  height(): number {
    return this.bottom - this.top;
  }
}

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

// FileUtil.createImageFile: File.createTempFile("DOCUMENT_SCAN_<page>_<yyyyMMdd_HHmmss>", ".jpg", cacheDir)
function createImageFile(pageNumber: number): string {
  const d = new Date();
  const stamp = `${d.getFullYear()}${pad2(d.getMonth() + 1)}${pad2(d.getDate())}_${pad2(d.getHours())}` +
    `${pad2(d.getMinutes())}${pad2(d.getSeconds())}`;
  const rnd = `${Math.floor(Math.random() * 1e9)}${Math.floor(Math.random() * 1e9)}`;
  const path = `${ctx().cacheDir}/DOCUMENT_SCAN_${pageNumber}_${stamp}${rnd}.jpg`;
  const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  fs.closeSync(f);
  return path;
}

function deleteFile(path: string): void {
  try {
    fs.unlinkSync(path);
  } catch (e) {
  }
}

@ComponentV2
struct ScannerIcon {
  @Param commands: string = '';
  @Param color: ResourceColor = Color.White;

  build() {
    AppIcon({
      name: this.commands === IC_BACK ? 'Rounded.ArrowBack' : (this.commands === IC_ADD ? 'Rounded.Add' :
        'Rounded.Check'),
      color: this.color
    })
  }
}

@ComponentV2
export struct DocumentScannerScreen {
  // the cropped pages (file uris); onCancel when the scan ends without pages
  @Event onResult: (uris: string[]) => void = () => {
  };
  @Event onCancel: () => void = () => {
  };
  @Local preview: image.PixelMap | undefined = undefined;
  @Local previewW: number = 0;
  @Local previewH: number = 0;
  @Local newPhotoVisible: boolean = true;
  @Local busy: boolean = false;
  @Local statusBarHeight: number = 0;
  @Local navBarHeight: number = 0;
  colors: ColorScheme = appSettings.colors;
  private documents: ScanDocument[] = [];
  private document: ScanDocument | undefined = undefined;
  private photoPath: string = '';
  // the cropper in preview coordinates (vp): tl, tr, br, bl
  private quad: number[] = [];
  private selected: number[] = [0, 0, 0, 0];
  private animTimer: number = -1;
  private dragCorners: number[] = [];
  private prevX: number = 0;
  private prevY: number = 0;
  private photoW: number = 1;
  private photoH: number = 1;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private finished: boolean = false;
  private backHandler: () => void = () => this.onClickCancel();

  aboutToAppear(): void {
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    pushBackHandler(this.backHandler);
    // isAppearanceLightStatusBars = false on the black screen
    lightStatusBarContent();
    setTimeout(() => this.openCamera(), 50);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
    clearInterval(this.animTimer);
    applyStatusBarContent();
    this.preview?.release();
  }

  private rootW: number = 360;
  private rootH: number = 780;

  contentWidth(): number {
    return this.rootW;
  }

  // ---- the activity ----

  async openCamera(): Promise<void> {
    const pageNumber = this.documents.length;
    let path = '';
    try {
      path = createImageFile(pageNumber);
      this.photoPath = path;
      const profile: cameraPicker.PickerProfile = {
        cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK,
        saveUri: fileUri.getUriFromPath(path)
      };
      const res = await cameraPicker.pick(ctx(), [cameraPicker.PickerMediaType.PHOTO], profile);
      if (res.resultCode === 0 && res.resultUri !== undefined && res.resultUri.length > 0 &&
        fs.statSync(path).size > 0) {
        await this.onPhoto(path);
      } else {
        // delete the photo since the user didn't finish taking the photo
        deleteFile(path);
        if (this.documents.length === 0 && this.document === undefined) {
          this.onClickCancel();
        }
      }
    } catch (e) {
      if (path.length > 0) {
        deleteFile(path);
      }
      // errorHandler: the camera intent failed -> camera_failed_to_open
      this.finishWithError(tr('camera_failed_to_open'), 'Outlined.CameraAlt');
    }
  }

  async onPhoto(path: string): Promise<void> {
    if (this.documents.length === MAX_NUM_DOCUMENTS - 1) {
      this.newPhotoVisible = false;
    }
    this.busy = true;
    try {
      const src = image.createImageSource(path);
      const info = await src.getImageInfo();
      let pw = info.size.width;
      let ph = info.size.height;
      const scale = detectionScale(pw, ph);
      const small = await src.createPixelMap({
        desiredSize: { width: Math.max(1, Math.round(pw / scale)), height: Math.max(1, Math.round(ph / scale)) },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      const sInfo = small.getImageInfoSync();
      const prevScale = Math.min(1, PREVIEW_MAX_SIDE / Math.max(pw, ph));
      const prev = await src.createPixelMap({
        desiredSize: { width: Math.max(1, Math.round(pw * prevScale)), height: Math.max(1, Math.round(ph * prevScale)) }
      });
      await src.release();
      // the decoder may turn the picture upright (EXIF orientation): follow the decoded aspect
      const pInfo = prev.getImageInfoSync();
      if ((pInfo.size.width > pInfo.size.height) !== (pw > ph) && pw !== ph) {
        const t = pw;
        pw = ph;
        ph = t;
      }
      const buf = new ArrayBuffer(small.getPixelBytesNumber());
      await small.readPixelsToBuffer(buf);
      const sw = sInfo.size.width;
      const sh = sInfo.size.height;
      small.release();
      let c: number[] = [];
      const t0 = Date.now();
      try {
        c = await taskpool.execute(cornersTask, buf, sw, sh, pw / sw) as number[];
      } catch (e) {
        c = [];
      }
      if (BuildProfile.DEBUG) {
        hilog.warn(0, 'DocScan', 'corners %{public}s in %{public}d ms (%{public}dx%{public}d)', JSON.stringify(c),
          Date.now() - t0, sw, sh);
      }
      const o = CROPPER_OFFSET_WHEN_CORNERS_NOT_FOUND;
      // (top left, top right, bottom left, bottom right) -> Quad(tl, tr, br, bl)
      const p = c.length === 8 ? c : [o, o, pw - o, o, o, ph - o, pw - o, ph - o];
      const corners = [p[0], p[1], p[2], p[3], p[6], p[7], p[4], p[5]];
      this.document = new ScanDocument(path, pw, ph, corners);
      this.photoW = pw;
      this.photoH = ph;
      this.setImagePreviewBounds(pw, ph);
      this.preview?.release();
      this.preview = prev;
      const b = this.imagePreviewBounds();
      const ratio = b.height() / ph;
      this.quad = corners.map((v: number, i: number) => v * ratio + (i % 2 === 0 ? b.left : b.top));
      this.selected = [0, 0, 0, 0];
      this.busy = false;
      setTimeout(() => this.draw(), 30);
    } catch (e) {
      this.busy = false;
      this.finishWithError(`unable get image preview ready: ${(e as Error).message ?? e}`, '');
    }
  }

  // ImageCropView.setImagePreviewBounds
  setImagePreviewBounds(pw: number, ph: number): void {
    const cw = this.contentWidth();
    const ch = this.rootH - this.statusBarHeight - this.navBarHeight - VERTICAL_PADDING * 2;
    const ratio = pw / ph;
    let h = ph > pw ? cw / ratio : cw * ratio;
    h = Math.min(h, ch - BUTTONS_MIN_HEIGHT);
    this.previewW = cw;
    this.previewH = Math.max(1, h);
  }

  imagePreviewBounds(): PreviewBounds {
    const viewRatio = this.previewW / this.previewH;
    const imageRatio = this.photoW / this.photoH;
    let left = 0;
    let top = 0;
    let right = this.previewW;
    let bottom = this.previewH;
    if (imageRatio > viewRatio) {
      const off = (this.previewH - this.previewW / imageRatio) / 2;
      top += off;
      bottom -= off;
    } else {
      const off = (this.previewW - this.previewH * imageRatio) / 2;
      left += off;
      right -= off;
    }
    return new PreviewBounds(left, top, right, bottom);
  }

  addSelectedCorners(): void {
    const d = this.document;
    if (d === undefined) {
      return;
    }
    const b = this.imagePreviewBounds();
    const ratio = b.height() / d.height;
    d.corners = this.quad.map((v: number, i: number) => (v - (i % 2 === 0 ? b.left : b.top)) / ratio);
    this.documents.push(d);
    this.document = undefined;
  }

  onClickNew(): void {
    this.addSelectedCorners();
    this.openCamera();
  }

  onClickDone(): void {
    this.addSelectedCorners();
    this.cropDocumentsAndFinish();
  }

  onClickRetake(): void {
    if (this.document !== undefined) {
      deleteFile(this.document.path);
      this.document = undefined;
    }
    this.openCamera();
  }

  onClickCancel(): void {
    if (this.finished) {
      return;
    }
    this.finished = true;
    this.onCancel();
  }

  finishWithError(message: string, icon: string): void {
    if (this.finished) {
      return;
    }
    this.finished = true;
    if (icon.length > 0) {
      showToast(message, icon);
    } else {
      showFailureToast(message);
    }
    this.onCancel();
  }

  async cropDocumentsAndFinish(): Promise<void> {
    this.busy = true;
    const results: string[] = [];
    for (let page = 0; page < this.documents.length; page++) {
      const d = this.documents[page];
      try {
        const src = image.createImageSource(d.path);
        const pm = await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
        await src.release();
        const info = pm.getImageInfoSync();
        const buf = new ArrayBuffer(pm.getPixelBytesNumber());
        await pm.readPixelsToBuffer(buf);
        pm.release();
        // the corners were taken on the upright picture of the same size
        const sx = info.size.width / d.width;
        const sy = info.size.height / d.height;
        const q = d.corners.map((v: number, i: number) => v * (i % 2 === 0 ? sx : sy));
        const out = await taskpool.execute(warpTask, buf, info.size.width, info.size.height, q) as ArrayBuffer;
        const hdr = new Int32Array(out, 0, 2);
        const ow = hdr[0];
        const oh = hdr[1];
        const pixels = out.slice(8);
        const cropped = await image.createPixelMap(pixels, {
          size: { width: ow, height: oh },
          srcPixelFormat: image.PixelMapFormat.RGBA_8888,
          pixelFormat: image.PixelMapFormat.RGBA_8888
        });
        // delete original document photo
        deleteFile(d.path);
        const packer = image.createImagePacker();
        const data = await packer.packToData(cropped, { format: 'image/jpeg', quality: CROPPED_IMAGE_QUALITY });
        await packer.release();
        cropped.release();
        const path = createImageFile(page);
        const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, data);
        fs.closeSync(f);
        results.push(fileUri.getUriFromPath(path));
      } catch (e) {
        this.busy = false;
        this.finishWithError(`error - unable to crop image: ${(e as Error).message ?? e}`, '');
        return;
      }
    }
    this.busy = false;
    if (!this.finished) {
      this.finished = true;
      this.onResult(results);
    }
  }

  // ---- the cropper ----

  cornerRadius(): number {
    // cropper_corner_radius = 25px
    return px2vp(25);
  }

  progressOf(i: number): number {
    return Math.max(0, Math.min(1, this.selected[i]));
  }

  draw(): void {
    const c = this.canvas;
    const w = this.previewW;
    const h = this.previewH;
    c.clearRect(0, 0, w, h);
    if (this.quad.length !== 8) {
      return;
    }
    const r = this.cornerRadius();
    const handle = onPrimaryContainerFixed(this.colors);
    const outline = primaryContainerFixed(this.colors);
    const edges = () => {
      c.strokeStyle = handle;
      c.lineWidth = STROKE;
      c.beginPath();
      for (let i = 0; i <= 4; i++) {
        const k = i % 4;
        if (i === 0) {
          c.moveTo(this.quad[k * 2], this.quad[k * 2 + 1]);
        } else {
          c.lineTo(this.quad[k * 2], this.quad[k * 2 + 1]);
        }
      }
      c.stroke();
    };
    edges();
    const b = this.imagePreviewBounds();
    let anySelected = false;
    for (let i = 0; i < 4; i++) {
      const p = this.progressOf(i);
      if (p <= 0 || this.preview === undefined) {
        continue;
      }
      anySelected = true;
      const x = this.quad[i * 2];
      const y = this.quad[i * 2 + 1];
      const radius = r + (4 * r - r) * p;
      const mag = 1 + (5 - 1) * p;
      // the selected corner acts like a magnifying glass
      c.save();
      c.beginPath();
      c.arc(x, y, radius, 0, Math.PI * 2);
      c.clip();
      c.translate(x, y);
      c.scale(mag, mag);
      c.translate(-x, -y);
      c.drawImage(this.preview, b.left, b.top, b.right - b.left, b.bottom - b.top);
      c.restore();
    }
    if (anySelected) {
      edges();
    }
    for (let i = 0; i < 4; i++) {
      const p = this.progressOf(i);
      const x = this.quad[i * 2];
      const y = this.quad[i * 2 + 1];
      const radius = r + (4 * r - r) * p;
      c.lineWidth = STROKE;
      c.strokeStyle = outline;
      c.beginPath();
      c.arc(x, y, radius + STROKE, 0, Math.PI * 2);
      c.stroke();
      c.strokeStyle = handle;
      c.beginPath();
      c.arc(x, y, radius, 0, Math.PI * 2);
      c.stroke();
    }
  }

  // animateSelectedCorners: 140 ms, decelerate
  animateSelected(corners: number[]): void {
    clearInterval(this.animTimer);
    const from = this.selected.slice();
    const to = [0, 1, 2, 3].map((i: number) => corners.indexOf(i) >= 0 ? 1 : 0);
    const start = Date.now();
    this.animTimer = setInterval(() => {
      const t = Math.min(1, (Date.now() - start) / 140);
      const e = 1 - (1 - t) * (1 - t);
      this.selected = from.map((v: number, i: number) => v + (to[i] - v) * e);
      this.draw();
      if (t >= 1) {
        clearInterval(this.animTimer);
      }
    }, 16);
  }

  distToSegmentSq(px: number, py: number, a: number, b: number): number {
    const sx = this.quad[a * 2];
    const sy = this.quad[a * 2 + 1];
    const ex = this.quad[b * 2];
    const ey = this.quad[b * 2 + 1];
    const segX = ex - sx;
    const segY = ey - sy;
    const len = segX * segX + segY * segY;
    if (len === 0) {
      return (px - sx) * (px - sx) + (py - sy) * (py - sy);
    }
    const t = Math.max(0, Math.min(1, ((px - sx) * segX + (py - sy) * segY) / len));
    const cx = sx + t * segX;
    const cy = sy + t * segY;
    return (px - cx) * (px - cx) + (py - cy) * (py - cy);
  }

  // findDragTarget: a corner within 2 radii, else an edge within 2 radii, else the closest corner
  findDragTarget(x: number, y: number): number[] {
    const touch = this.cornerRadius() * 2;
    let best = -1;
    let bestD = Number.MAX_VALUE;
    let closest = 0;
    let closestD = Number.MAX_VALUE;
    for (let i = 0; i < 4; i++) {
      const d = Math.sqrt((this.quad[i * 2] - x) * (this.quad[i * 2] - x) +
        (this.quad[i * 2 + 1] - y) * (this.quad[i * 2 + 1] - y));
      if (d <= touch && d < bestD) {
        best = i;
        bestD = d;
      }
      if (d < closestD) {
        closest = i;
        closestD = d;
      }
    }
    if (best >= 0) {
      return [best];
    }
    let edge: number[] = [];
    let edgeD = Number.MAX_VALUE;
    for (let i = 0; i < 4; i++) {
      const j = (i + 1) % 4;
      const d = this.distToSegmentSq(x, y, i, j);
      if (d <= touch * touch && d < edgeD) {
        edge = [i, j];
        edgeD = d;
      }
    }
    return edge.length > 0 ? edge : [closest];
  }

  onCropperTouch(e: TouchEvent): void {
    if (e.touches.length === 0 || this.quad.length !== 8) {
      return;
    }
    const x = e.touches[0].x;
    const y = e.touches[0].y;
    if (e.type === TouchType.Down) {
      this.prevX = x;
      this.prevY = y;
      this.dragCorners = this.findDragTarget(x, y);
      this.animateSelected(this.dragCorners);
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.dragCorners = [];
      this.animateSelected([]);
    } else if (e.type === TouchType.Move && this.dragCorners.length > 0) {
      // coerceDragAmountFor: the moved corners stay inside the picture
      const b = this.imagePreviewBounds();
      let minX = -Number.MAX_VALUE;
      let maxX = Number.MAX_VALUE;
      let minY = -Number.MAX_VALUE;
      let maxY = Number.MAX_VALUE;
      for (const k of this.dragCorners) {
        minX = Math.max(minX, b.left - this.quad[k * 2]);
        maxX = Math.min(maxX, b.right - this.quad[k * 2]);
        minY = Math.max(minY, b.top - this.quad[k * 2 + 1]);
        maxY = Math.min(maxY, b.bottom - this.quad[k * 2 + 1]);
      }
      const dx = Math.max(minX, Math.min(maxX, x - this.prevX));
      const dy = Math.max(minY, Math.min(maxY, y - this.prevY));
      for (const k of this.dragCorners) {
        this.quad[k * 2] += dx;
        this.quad[k * 2 + 1] += dy;
      }
      this.prevX = x;
      this.prevY = y;
      this.draw();
    }
  }

  // ---- buttons ----

  @Builder
  CircleButton(icon: string, label: string, action: () => void) {
    Stack() {
      ScannerIcon({ commands: icon, color: onPrimaryContainerFixed(this.colors) })
    }
    .width(52)
    .height(52)
    .borderRadius(16)
    .backgroundColor(primaryContainerFixed(this.colors))
    .accessibilityText(label)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 1.07 })
    .onClick(action)
  }

  @Builder
  DoneButton() {
    Stack() {
      // outer ring (4 dp) and the inner circle 8 dp inside it
      Circle()
        .width(80)
        .height(80)
        .fill(Color.Transparent)
        .stroke(primaryContainerFixed(this.colors))
        .strokeWidth(4)
      Circle()
        .width(64)
        .height(64)
        .fill(this.colors.primaryFixed)
      ScannerIcon({ commands: IC_CHECK, color: this.colors.onPrimaryFixed })
    }
    .width(84)
    .height(84)
    .accessibilityText(tr('done'))
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 1.07 })
    .onClick(() => this.onClickDone())
  }

  build() {
    Stack() {
      Column() {
        Stack() {
          if (this.preview !== undefined) {
            Image(this.preview)
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
              .draggable(false)
          }
          Canvas(this.canvas)
            .width('100%')
            .height('100%')
            .onReady(() => this.draw())
            .onTouch((e: TouchEvent) => this.onCropperTouch(e))
        }
        .width(this.previewW)
        .height(this.previewH)
        .accessibilityText('Image with cropper')

        Row() {
          Stack() {
            this.CircleButton(IC_BACK, tr('retake'), () => this.onClickRetake())
          }
          .layoutWeight(1)
          Stack() {
            this.DoneButton()
          }
          .layoutWeight(1)
          Stack() {
            if (this.newPhotoVisible) {
              this.CircleButton(IC_ADD, tr('add'), () => this.onClickNew())
            }
          }
          .layoutWeight(1)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 5, right: 5, bottom: 0.1 })
        .visibility(this.preview !== undefined ? Visibility.Visible : Visibility.Hidden)
      }
      .width('100%')
      .height('100%')
      .padding({
        top: this.statusBarHeight + VERTICAL_PADDING,
        bottom: this.navBarHeight + VERTICAL_PADDING
      })

      if (this.busy) {
        LoadingProgress().width(48).height(48).color(Color.White)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .onAreaChange((_o: Area, n: Area) => {
      this.rootW = n.width as number;
      this.rootH = n.height as number;
    })
  }
}
