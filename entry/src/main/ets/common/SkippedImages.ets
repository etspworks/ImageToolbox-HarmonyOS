// AppSkippedImagesHost (core/ui SkippedImagesHostState): the images a save skipped, shown by SkippedImagesSheetHost
// (components/SkippedImagesHost) above every screen
@ObservedV2
export class SkippedImagesState {
  @Trace uris: string[] = [];

  show(uris: string[]): void {
    const list = uris.filter((u: string) => u.length > 0);
    if (list.length > 0) {
      this.uris = list;
    }
  }

  dismiss(): void {
    this.uris = [];
  }
}

export const skippedImagesHost: SkippedImagesState = new SkippedImagesState();
