import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from './AppIcon';
import { IconBox } from './IconBox';
import { AlertOverlay } from './AlertOverlay';
import { ProcessImagesSheet } from './ProcessImagesSheet';

// Port of ShareButton (Share / Copy / Edit choice) + ProcessImagesPreferenceSheet for Edit
@ComponentV2
export struct ShareActions {
  @Param canShare: boolean = true;
  @Param withCopy: boolean = true;
  @Param withEdit: boolean = true;
  // ProcessImagesPreferenceSheet extraDataType: 'image' (null), 'file', 'pdf'
  @Param editKind: string = 'image';
  @Event onShare: () => void = () => {
  };
  @Event onCopy: () => void = () => {
  };
  // writes the processed images somewhere readable and returns their uris
  @Event prepareEdit: () => Promise<string[]> = async () => [];
  @Local showChoice: boolean = false;
  @Local showEdit: boolean = false;
  @Local editUris: string[] = [];
  colors: ColorScheme = appSettings.colors;

  @Builder
  Item(icon: string, title: string, top: boolean, bottom: boolean, action: () => void) {
    // PreferenceItem(startIcon, TitleFontStyleCentered): the icon sits in the IconShapeContainer
    Row() {
      IconBox({ name: icon })
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        .layoutWeight(1).textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding(16)
    .borderRadius({
      topLeft: top ? 20 : 4, topRight: top ? 20 : 4,
      bottomLeft: bottom ? 20 : 4, bottomRight: bottom ? 20 : 4
    })
    .backgroundColor(this.colors.surfaceContainerLow)
    .onClick(action)
  }

  @Builder
  ChoiceItems() {
    Column({ space: 4 }) {
      this.Item('Rounded.Share', tr('share'), true, !this.withCopy && !this.withEdit, () => {
        this.showChoice = false;
        this.onShare();
      })
      if (this.withCopy) {
        this.Item('Rounded.ContentCopy', tr('copy'), false, !this.withEdit, () => {
          this.showChoice = false;
          this.onCopy();
        })
      }
      if (this.withEdit) {
        this.Item('Rounded.MiniEdit', tr('edit'), false, true, () => {
          this.showChoice = false;
          this.prepareEdit().then((uris: string[]) => {
            if (uris.length > 0) {
              this.editUris = uris;
              this.showEdit = true;
            }
          });
        })
      }
    }
    .width('100%')
  }

  @Builder
  ChoiceDialog() {
    AlertOverlay({
      icon: 'Outlined.Image',
      title: tr('image'),
      confirmText: tr('cancel'),
      confirmTonal: true,
      onConfirm: () => {
        this.showChoice = false;
      },
      onDismiss: () => {
        this.showChoice = false;
      },
      content: () => {
        this.ChoiceItems()
      }
    })
  }

  @Builder
  EditSheet() {
    ProcessImagesSheet({
      uris: this.editUris,
      kind: this.editKind,
      onDismiss: () => {
        this.showEdit = false;
      }
    })
  }

  build() {
    Stack() {
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.Share', color: this.colors.onSurface })
      }
      .width(48)
      .height(48)
      .enabled(this.canShare)
      .opacity(this.canShare ? 1 : 0.4)
      .backgroundColor(Color.Transparent)
      .accessibilityText(tr('share'))
      .onClick(() => {
        if (this.withCopy || this.withEdit) {
          this.showChoice = true;
        } else {
          this.onShare();
        }
      })
      .bindContentCover($$this.showChoice, this.ChoiceDialog(), {
        modalTransition: ModalTransition.NONE,
        backgroundColor: Color.Transparent
      })
    }
    .bindSheet($$this.showEdit, this.EditSheet(), {
      height: SheetSize.LARGE,
      dragBar: true,
      showClose: false,
      backgroundColor: this.colors.surfaceContainerLow
    })
  }
}
