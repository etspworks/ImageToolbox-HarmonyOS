// ImagePickerEventEmitter folder processing: while the images of a picked folder are collected, a loading dialog
// (FolderImagePickerLoadingDialog, hosted by FolderLoadingHost in Index) shows the count so far and can cancel it
@ObservedV2
export class FolderLoadingState {
  @Trace active: boolean = false;
  @Trace count: number = 0;
  cancelled: boolean = false;

  start(): void {
    this.cancelled = false;
    this.count = 0;
    this.active = true;
  }

  finish(): void {
    this.active = false;
  }

  cancel(): void {
    this.cancelled = true;
    this.active = false;
  }
}

export const folderLoading: FolderLoadingState = new FolderLoadingState();
