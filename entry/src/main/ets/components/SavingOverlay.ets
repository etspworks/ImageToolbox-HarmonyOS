import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AlertOverlay } from './AlertOverlay';
import { EnhancedLoadingIndicator } from './LoadingIndicator';
import { popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { buttonShadow } from '../common/Container';
import { CIRCLE, sBg, shaped, sShadow } from './Shapes';

// Port of LoadingDialog(done, left) + WantCancelLoadingDialog
@ComponentV2
export struct SavingOverlay {
  @Param done: number = 0;
  @Param total: number = 0;
  // LoadingDialog(canCancel = false): taps and back do nothing
  @Param canCancel: boolean = true;
  // WantCancelLoadingDialog(isForSaving): saving_almost_complete / operation_almost_complete
  @Param isForSaving: boolean = true;
  // additionalContent (FolderImagePickerLoadingDialog: the number of images found so far)
  @Param caption: string = '';
  @Param progress: number = -1;
  // optional status under the indicator (e.g. Compression Lab: the format being encoded and its step), '' = none
  @Param status: string = '';
  @Param detail: string = '';
  // a visible cancel button under the indicator that calls onCancel directly, '' = none (tap / back only)
  @Param cancelText: ResourceStr = '';
  @Event onCancel: () => void = () => {
  };
  @Local wantCancel: boolean = false;
  colors: ColorScheme = appSettings.colors;
  // back press = a tap outside (onDismissRequest -> want-cancel dialog)
  private backHandler: () => void = () => {
    this.wantCancel = this.canCancel;
  };

  aboutToAppear(): void {
    pushBackHandler(this.backHandler);
  }

  aboutToDisappear(): void {
    popBackHandler(this.backHandler);
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#99000000')
        .onClick(() => {
          this.wantCancel = this.canCancel;
        })

      Column({ space: 16 }) {
        // EnhancedLoadingIndicator(done, left): the progress ring only when more than one item is processed
        Stack() {
          EnhancedLoadingIndicator({
            boxSize: 108, done: this.done, left: this.total > 0 ? this.total : -1, caption: this.caption,
            progress: this.progress
          })
        }
        .onClick(() => {
          this.wantCancel = this.canCancel;
        })

        if (this.status !== '' || this.detail !== '') {
          Column({ space: 2 }) {
            if (this.status !== '') {
              Text(this.status)
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            if (this.detail !== '') {
              Text(this.detail)
                .fontSize(14)
                .fontColor(this.colors.onSurfaceVariant)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.colors.surfaceContainerHigh)
          .constraintSize({ maxWidth: '80%' })
        }

        if (this.canCancel && this.cancelText !== '') {
          // the AlertOverlay dismiss button look (EnhancedButton, secondaryContainer)
          Button(this.cancelText)
            .fontColor(this.colors.onSecondaryContainer)
            .backgroundColor(sBg(this.colors.secondaryContainer))
            .drawModifier(shaped(CIRCLE, this.colors.secondaryContainer, undefined, buttonShadow(0.5)))
            .height(40)
            .shadow(sShadow(buttonShadow(0.5)))
            .onClick(() => {
              this.wantCancel = false;
              this.onCancel();
            })
        }
      }
      .alignItems(HorizontalAlign.Center)

      if (this.wantCancel) {
        AlertOverlay({
          title: tr('loading'),
          text: tr(this.isForSaving ? 'saving_almost_complete' : 'operation_almost_complete'),
          confirmText: tr('wait'),
          dismissText: tr('cancel'),
          onConfirm: () => {
            this.wantCancel = false;
          },
          onDismiss: () => {
            this.wantCancel = false;
          },
          onDismissButton: () => {
            this.wantCancel = false;
            this.onCancel();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
