import { common } from '@kit.AbilityKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { shareUris } from '../common/ImageCore';
import { ModalSheet } from './ModalSheet';
import { AppIcon } from './AppIcon';
import { byIndex, sBg, shaped, sRadius } from './Shapes';
import { ImagePager, PreviewItem } from './UrisPreview';

import { SkippedImagesState, skippedImagesHost } from '../common/SkippedImages';

function fileNameOf(uri: string): string {
  const d = decodeURIComponent(uri);
  return d.substring(d.lastIndexOf('/') + 1);
}

// uri.path() without the file name (with or without its extension)
function folderOf(uri: string): string {
  let d = decodeURIComponent(uri);
  const scheme = d.indexOf('://');
  if (scheme >= 0) {
    d = d.substring(scheme + 3);
    const slash = d.indexOf('/');
    d = slash >= 0 ? d.substring(slash) : '';
  }
  const name = fileNameOf(uri);
  if (d.endsWith('/' + name)) {
    return d.substring(0, d.length - name.length - 1);
  }
  return d;
}

// SkippedImagesSheetHost / SkippedImagesSheet: title "Files skipped: N" (WarningAmber), Close; an info container,
// then one row per file (68 vp picture, file name, path at 50 %); a tap opens the ImagePager (share)
@ComponentV2
export struct SkippedImagesSheetHost {
  @Local state: SkippedImagesState = skippedImagesHost;
  @Local pagerAt: number = -1;
  colors: ColorScheme = appSettings.colors;

  items(): PreviewItem[] {
    return this.state.uris.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u)));
  }

  @Builder
  Content() {
    Column({ space: 4 }) {
      // InfoContainer: Info icon + centred text
      Row() {
        AppIcon({ name: 'Outlined.Info', color: hexAlpha(this.colors.onSecondaryContainer, 0.8) })
        Text(tr('skipped_images_warning'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .textAlign(TextAlign.Center)
          .fontColor(hexAlpha(this.colors.onSecondaryContainer, 0.8))
          .layoutWeight(1)
          .margin({ left: 12 })
      }
      .width('100%')
      .padding(12)
      .borderRadius(16)
      .backgroundColor(hexAlpha(this.colors.secondaryContainer, 0.8))
      .margin({ bottom: 4 })
      ForEach(this.state.uris, (u: string, i: number) => {
        Row() {
          Image(u).width(68).height(68).objectFit(ImageFit.Cover).borderRadius(4)
          Column() {
            Text(fileNameOf(u))
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.colors.onSurface)
            if (folderOf(u).length > 0) {
              Text(folderOf(u))
                .fontSize(12)
                .fontColor(hexAlpha(this.colors.onSurface, 0.5))
                .margin({ top: 4 })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 12 })
        }
        .width('100%')
        .constraintSize({ minHeight: 88 })
        .padding(10)
        .alignItems(VerticalAlign.Top)
        .borderRadius(sRadius(byIndex(i, this.state.uris.length)))
        .backgroundColor(sBg(this.colors.surfaceContainer))
        .drawModifier(shaped(byIndex(i, this.state.uris.length), this.colors.surfaceContainer))
        .onClick(() => {
          this.pagerAt = i;
        })
      }, (u: string) => u)
    }
    .padding(16)
  }

  build() {
    // nothing is laid out while idle (a full-size node would cover the PasteButtons below)
    if (this.state.uris.length > 0) {
    Stack() {
        ModalSheet({
          titleIcon: 'Outlined.WarningAmber',
          title: tr('skipped_saving_count', `${this.state.uris.length}`),
          confirmText: tr('close'),
          confirmPrimary: true,
          onConfirm: () => {
            this.state.dismiss();
          },
          onDismiss: () => {
            this.state.dismiss();
          },
          content: () => {
            this.Content()
          }
        })
      if (this.pagerAt >= 0) {
        ImagePager({
          items: this.items(),
          start: this.pagerAt,
          withEdit: true,
          onClose: () => {
            this.pagerAt = -1;
          },
          onShare: async (i: number) => {
            const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
            await shareUris(ctx, [this.state.uris[i]], 'image/*');
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    }
  }
}
