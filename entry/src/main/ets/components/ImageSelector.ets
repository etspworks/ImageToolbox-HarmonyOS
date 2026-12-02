import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, mixColors } from '../common/Theme';
import { containerBorder } from '../common/Container';
import { pickImages } from '../common/Picker';
import { iconShapeEntries, scaledCommands } from '../common/IconShapes';
import { AppIcon } from './AppIcon';
import { OneTimePickContent } from './OneTimePickDialog';

// an image reference: 'raw:<rawfile path>' for bundled images (the source's R.drawable models), else a uri
export function imageModelSrc(value: string): ResourceStr {
  return value.startsWith('raw:') ? $rawfile(value.substring(4)) : value;
}

// Port of core/ui ImageSelector: PreferenceItemOverload with the picture in CloverShape (48 dp, error = TwoTone
// AddPhotoAlt on secondaryContainer 50 %), MiniEdit end icon; tap picks one image, long press opens the one-time
// image picking dialog.
@ComponentV2
export struct ImageSelector {
  @Param value: string = '';
  @Param title: string = '';
  @Param subtitle: string = '';
  // '' = surfaceContainerLow
  @Param color: string = '';
  @Param radius: number = 16;
  @Param isEnabled: boolean = true;
  // FileSelector: any file (system file picker), TwoTone.File placeholder, subtitle = the file name
  @Param isFile: boolean = false;
  @Event onValueChange: (uri: string) => void = () => {
  };
  @Local showPickDialog: boolean = false;
  @Local failed: boolean = false;
  colors: ColorScheme = appSettings.colors;

  async pick(mode?: number): Promise<void> {
    if (this.isFile) {
      try {
        const opts = new picker.DocumentSelectOptions();
        opts.maxSelectNumber = 1;
        const c = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
        const res = await new picker.DocumentViewPicker(c).select(opts);
        if (res.length > 0) {
          this.onValueChange(res[0]);
        }
      } catch (e) {
      }
      return;
    }
    const res = mode === undefined ? await pickImages(1) : await pickImages(1, mode);
    if (res.length > 0) {
      this.failed = false;
      this.onValueChange(res[0]);
    }
  }

  // rememberFilename(uri)
  fileName(): string {
    const v = decodeURIComponent(this.value);
    const i = v.lastIndexOf('/');
    return i >= 0 ? v.substring(i + 1) : v;
  }

  sub(): string {
    if (this.subtitle.length > 0) {
      return this.subtitle;
    }
    return this.isFile && this.value.length > 0 ? this.fileName() : '';
  }

  bg(): string {
    return this.color.length > 0 ? this.color : this.colors.surfaceContainerLow;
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
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#66000000')
    .onClick(() => {
      this.showPickDialog = false;
    })
  }

  build() {
    Row() {
      Stack() {
        if (this.isFile) {
          AppIcon({ name: 'TwoTone.File', color: this.colors.onSurface })
        } else if (this.value.length > 0 && !this.failed) {
          Image(imageModelSrc(this.value))
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .onError(() => {
              this.failed = true;
            })
        } else {
          AppIcon({ name: 'TwoTone.AddPhotoAlt', color: this.colors.onSurface })
        }
      }
      .width(48)
      .height(48)
      .clipShape(new Path().commands(scaledCommands(iconShapeEntries()[8], vp2px(48), vp2px(48))))
      .backgroundColor(this.value.length > 0 && !this.failed && !this.isFile ? Color.Transparent :
      mixColors(this.colors.secondaryContainer, this.bg(), 0.5))

      Column() {
        Text(this.title.length > 0 ? this.title : tr(this.isFile ? 'pick_file' : 'image'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        if (this.sub().length > 0) {
          Text(this.sub())
            .fontSize(12)
            .lineHeight(16)
            .fontColor(this.colors.onSurface)
            .opacity(0.5)
            .margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
        .accessibilityText(tr('edit'))
    }
    .width('100%')
    .padding(16)
    .borderRadius(this.radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.bg())
    .opacity(this.isEnabled ? 1 : 0.5)
    .enabled(this.isEnabled)
    .gesture(GestureGroup(GestureMode.Exclusive,
      LongPressGesture().onAction(() => {
        // FileSelector has no long press
        this.showPickDialog = !this.isFile;
      }),
      TapGesture().onAction(() => {
        this.pick();
      })))
    .bindContentCover(this.showPickDialog, this.PickDialog(), {
      modalTransition: ModalTransition.NONE,
      backgroundColor: Color.Transparent,
      onDisappear: () => {
        this.showPickDialog = false;
      }
    })
  }
}
