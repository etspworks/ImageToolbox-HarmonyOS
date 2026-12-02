// Port of feature/filters SeamCarvingMaskSheet + FiltersComponent.updateSeamCarvingMask: draw the area to protect
// (or remove) on the picture with the BitmapDrawer (pen, red 55 %), pan / undo / redo / eraser, path mode, line width
// and brush softness; Save renders the paths white on black at the picture size (renderSeamCarvingMask) into a cached
// PNG whose uri becomes the filter's mask file.
import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { common } from '@kit.AbilityKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { buttonShadow, containerBorder, motion, noShadow } from '../common/Container';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { writeCache } from '../common/ImageCore';
import {
  DM_PEN, DrawLineStyle, DrawMode, DrawPathMode, LS_NONE, PathPaint, pathModeIcon, PM_FLOOD_FILL, PM_FREE, PM_LASSO,
  PM_OVAL, PM_POLYGON, PM_RECT, PM_SPRAY, PM_STAR, PM_TRIANGLE
} from '../common/draw/DrawTypes';
import { drawPathPaint, DrawResources, newPixelMap } from '../common/draw/DrawEngine';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { AlertOverlay } from './AlertOverlay';
import { BitmapDrawer } from './BitmapDrawer';
import { IconButtonGroup } from './IconButtonGroup';
import { EnhancedSliderItem } from './EnhancedSliderItem';
import { ImageHeaderState, ImageStickyHeader } from './ImageStickyHeader';

const SEAM_PATH_MODES: number[] = [PM_FREE, PM_FLOOD_FILL, PM_SPRAY, PM_LASSO, PM_RECT, PM_OVAL, PM_TRIANGLE,
  PM_POLYGON, PM_STAR];
// Color.Red.copy(alpha = 0.55f)
const SEAM_MASK_DRAW_COLOR = 0x8CFF0000;

const res: DrawResources = new DrawResources();

// renderSeamCarvingMask: black, the paths in white (erasing paths clear), PNG in the cache
export async function renderSeamMask(paths: PathPaint[], w: number, h: number): Promise<string> {
  const pm = await newPixelMap(w, h);
  const canvas = new drawing.Canvas(pm);
  canvas.clear(0xFF000000);
  for (const p of paths) {
    drawPathPaint(canvas, new PathPaint(p.path, p.strokeWidth, p.brushSoftness, 0xFFFFFFFF, p.isErasing, p.drawMode,
      p.canvasW, p.canvasH, p.pathMode, p.lineStyle), w, h, res);
  }
  const packer = image.createImagePacker();
  const data = await packer.packToData(pm, { format: 'image/png', quality: 100 });
  packer.release();
  pm.release();
  const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext') as common.UIAbilityContext;
  return writeCache(ctx, `seam_carving_mask_${Date.now()}.png`, data);
}

function seamHeaderState(): ImageHeaderState {
  const s = new ImageHeaderState();
  s.position = 2;
  return s;
}

@ComponentV2
export struct SeamCarvingMaskSheet {
  headerState: ImageHeaderState = seamHeaderState();
  @Param picture: image.PixelMap | undefined = undefined;
  @Event onDismiss: () => void = () => {
  };
  @Event onSave: (paths: PathPaint[], w: number, h: number) => void = () => {
  };
  @Local paths: PathPaint[] = [];
  @Local undonePaths: PathPaint[] = [];
  @Local pathMode: DrawPathMode = new DrawPathMode(PM_FREE);
  @Local strokeWidth: number = 20;
  @Local brushSoftness: number = 20;
  @Local isEraserOn: boolean = false;
  @Local panEnabled: boolean = false;
  @Local showExit: boolean = false;
  @Local navBarHeight: number = 0;
  @Local imageW: number = 1;
  @Local imageH: number = 1;
  colors: ColorScheme = appSettings.colors;
  private backHandler: () => void = () => this.back();

  aboutToAppear(): void {
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    this.strokeWidth = appSettings.num('DEFAULT_DRAW_LINE_WIDTH', 20);
    if (this.picture !== undefined) {
      const s = this.picture.getImageInfoSync().size;
      this.imageW = s.width;
      this.imageH = s.height;
    }
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  back(): void {
    if (this.showExit) {
      this.showExit = false;
    } else if (this.paths.length > 0) {
      this.showExit = true;
    } else {
      this.onDismiss();
    }
  }

  @Builder
  IconBtn(icon: string, label: string, enabled: () => boolean, action: () => void) {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: icon, color: this.colors.onSurface })
    }
    .width(48)
    .height(48)
    .enabled(enabled())
    .opacity(enabled() ? 1 : 0.38)
    .backgroundColor(Color.Transparent)
    .accessibilityText(label)
    .onClick(action)
  }

  @Builder
  ModeButtons() {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: this.panEnabled ? 'Rounded.FrontHand' : 'Outlined.FrontHand',
          color: this.panEnabled ? this.colors.onPrimary : this.colors.onSurface
        })
      }
      .width(48)
      .height(48)
      .backgroundColor(this.panEnabled ? this.colors.primary : Color.Transparent)
      .animation({ duration: motion(200) })
      .onClick(() => {
        this.panEnabled = !this.panEnabled;
      })
      this.IconBtn('Rounded.Undo', 'Undo', () => this.paths.length > 0, () => {
        const last = this.paths[this.paths.length - 1];
        this.paths = this.paths.slice(0, this.paths.length - 1);
        this.undonePaths = this.undonePaths.concat([last]);
      })
      this.IconBtn('Rounded.Redo', 'Redo', () => this.undonePaths.length > 0, () => {
        const last = this.undonePaths[this.undonePaths.length - 1];
        this.undonePaths = this.undonePaths.slice(0, this.undonePaths.length - 1);
        this.paths = this.paths.concat([last]);
      })
      Button({ type: ButtonType.Circle }) {
        AppIcon({
          name: 'Rounded.Eraser',
          color: this.isEraserOn ? mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4) :
          this.colors.onSurface
        })
      }
      .width(48)
      .height(48)
      .enabled(!this.panEnabled)
      .opacity(this.panEnabled ? 0.38 : 1)
      .backgroundColor(this.isEraserOn ? mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4) :
      Color.Transparent)
      .animation({ duration: motion(200) })
      .accessibilityText(tr('erase_mode'))
      .onClick(() => {
        this.isEraserOn = !this.isEraserOn;
      })
    }
    .padding(8)
    .borderRadius(32)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainer)
    .margin({ top: 16, bottom: 8 })
  }

  @Builder
  Controls() {
    Column({ space: 8 }) {
      this.ModeButtons()
      Column() {
        IconButtonGroup({
          title: tr('draw_path_mode'),
          icons: SEAM_PATH_MODES.map((o: number) => pathModeIcon(o)),
          selected: SEAM_PATH_MODES.indexOf(this.pathMode.ordinal),
          active: this.colors.surfaceContainerHighest,
          activeContent: this.colors.onSurface,
          onSelect: (i: number) => {
            this.pathMode = new DrawPathMode(SEAM_PATH_MODES[i]).saveState(this.pathMode);
          }
        })
      }
      .width('100%')
      .borderRadius(24)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)

      if (this.pathMode.canChangeStrokeWidth()) {
        EnhancedSliderItem({
          value: this.strokeWidth,
          title: tr('line_width'),
          icon: 'Rounded.LineWeight',
          min: 1,
          max: 100,
          decimals: 2,
          valueSuffix: ' Pt',
          radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
          containerColor: this.colors.surfaceContainer,
          onValue: (v: number) => {
            this.strokeWidth = Math.round(v * 100) / 100;
          }
        })
      }
      EnhancedSliderItem({
        value: this.brushSoftness,
        title: tr('brush_softness'),
        icon: 'Rounded.Dots',
        min: 0,
        max: 100,
        decimals: 2,
        valueSuffix: ' Pt',
        radius: { topLeft: 24, topRight: 24, bottomLeft: 24, bottomRight: 24 },
        containerColor: this.colors.surfaceContainer,
        onValue: (v: number) => {
          this.brushSoftness = Math.round(v * 100) / 100;
        }
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 16, right: 16, bottom: 16 })
  }

  @Builder
  Header() {
    ImageStickyHeader({
      state: this.headerState,
      expanded: false,
      pad: 0,
      bg: this.colors.surfaceContainerLow,
      controlsAlways: true
    }) {
      this.Drawer()
    }
  }

  @Builder
  Drawer() {
    Stack() {
      if (this.picture === undefined) {
        LoadingProgress().width(48).height(48).color(this.colors.primary)
      } else {
        BitmapDrawer({
          picture: this.picture,
          imageW: this.imageW,
          imageH: this.imageH,
          fullW: this.imageW,
          paths: this.paths,
          strokeWidth: this.strokeWidth,
          brushSoftness: this.brushSoftness,
          drawColor: SEAM_MASK_DRAW_COLOR,
          isEraserOn: this.isEraserOn,
          drawMode: new DrawMode(DM_PEN),
          pathMode: this.pathMode,
          lineStyle: new DrawLineStyle(LS_NONE),
          panEnabled: this.panEnabled,
          onAddPath: (pp: PathPaint) => {
            this.paths = this.paths.concat([pp]);
            this.undonePaths = [];
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .borderRadius({ bottomLeft: 28, bottomRight: 28 })
    .clip(true)
    .backgroundColor(mixColors(this.colors.surfaceContainer, this.colors.surfaceContainerLow, 0.8))
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#52000000')

      Column() {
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

        if (this.headerState.isBlocked) {
          this.Header()
        }
        Scroll() {
          Column() {
            if (!this.headerState.isBlocked) {
              this.Header()
            }
            this.Controls()
          }
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)

        Row() {
          IconBox({ name: 'Outlined.Texture' })
          Text(tr('add_mask'))
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface)
            .margin({ left: 12 })
            .layoutWeight(1)
          Button(tr('save'))
            .height(48)
            .shadow(this.paths.length > 0 ? buttonShadow(0.5) : noShadow())
            .padding({ left: 24, right: 24 })
            .enabled(this.paths.length > 0)
            .fontColor(this.paths.length > 0 ? this.colors.onSecondaryContainer :
            mixColors(this.colors.onSurface, this.colors.surfaceContainerHigh, 0.38))
            .backgroundColor(this.paths.length > 0 ? this.colors.secondaryContainer :
            mixColors(this.colors.onSurface, this.colors.surfaceContainerHigh, 0.12))
            .onClick(() => {
              this.onSave(this.paths.slice(), this.imageW, this.imageH);
              this.onDismiss();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 + this.navBarHeight })
        .backgroundColor(this.colors.surfaceContainerHigh)
      }
      .width('100%')
      .height('96%')
      .borderRadius({ topLeft: 28, topRight: 28 })
      .clip(true)
      .backgroundColor(this.colors.surfaceContainerLow)
      .transition(TransitionEffect.translate({ y: 800 }).animation({ duration: motion(250), curve: Curve.EaseOut }))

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
