import { folderLoading, FolderLoadingState } from '../common/FolderLoading';
import { SavingOverlay } from './SavingOverlay';

// FolderImagePickerLoadingDialog: LoadingDialog(isForSaving = false) with the number of images found so far
@ComponentV2
export struct FolderLoadingHost {
  @Local state: FolderLoadingState = folderLoading;

  build() {
    if (this.state.active) {
      SavingOverlay({
        isForSaving: false,
        progress: this.state.count > 0 ? 0 : -1,
        caption: this.state.count > 0 ? `${this.state.count}` : '',
        onCancel: () => this.state.cancel()
      })
    }
  }
}
