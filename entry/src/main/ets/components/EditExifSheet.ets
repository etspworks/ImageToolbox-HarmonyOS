import { appSettings } from '../common/Settings';
import { ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { AlertOverlay } from './AlertOverlay';
import { ModalSheet } from './ModalSheet';
import { byIndex, sBg, shaped, sRadius } from './Shapes';
import { ExifTag } from '../common/Exif';
import { isReadOnlyTag, tagLabel, writableTags } from '../common/MetadataTags';

// EditExifSheet: one card per tag (name, remove button, value field), "no EXIF" state; bottom bar: clear
// all (DeleteSweep, error container) when there are tags, add (AddCircle) while writable tags are missing,
// Close. Clearing asks first (clear_exif / clear_exif_sub, Cancel + Clear).
@ComponentV2
export struct EditExifSheet {
  @Param tags: ExifTag[] = [];
  @Event onUpdate: (key: string, value: string) => void = () => {
  };
  @Event onRemove: (key: string) => void = () => {
  };
  @Event onAdd: (key: string) => void = () => {
  };
  @Event onClear: () => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Local showClear: boolean = false;
  @Local showAdd: boolean = false;
  colors: ColorScheme = appSettings.colors;

  // commonWritableEntries not in the image yet
  missing(): string[] {
    return writableTags().filter((k: string) => !this.tags.find((t: ExifTag) => t.key === k));
  }

  @Builder
  Actions() {
    Row({ space: 4 }) {
      if (this.tags.length > 0) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.DeleteSweep', color: this.colors.onErrorContainer })
        }
        .width(40)
        .height(40)
        .backgroundColor(this.colors.errorContainer)
        .onClick(() => {
          this.showClear = true;
        })
      }
      if (this.missing().length > 0) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.AddCircle', color: this.colors.onSecondaryContainer })
        }
        .width(40)
        .height(40)
        .backgroundColor(this.colors.secondaryContainer)
        .onClick(() => {
          this.showAdd = true;
        })
      }
    }
    .margin({ right: 4 })
  }

  @Builder
  AddContent() {
    Column({ space: 4 }) {
      ForEach(this.missing(), (k: string, i: number) => {
        Text(tagLabel(k))
          .fontSize(16)
          .fontColor(this.colors.onSurface)
          .width('100%')
          .padding(16)
          .borderRadius(sRadius(byIndex(i, this.missing().length)))
          .backgroundColor(sBg(this.colors.surfaceContainer))
          .drawModifier(shaped(byIndex(i, this.missing().length), this.colors.surfaceContainer))
          .onClick(() => {
            this.onAdd(k);
            this.showAdd = false;
          })
      }, (k: string) => k)
    }
    .padding({ top: 8, bottom: 8 })
  }

  @Builder
  Content() {
    if (this.tags.length > 0) {
      Column({ space: 4 }) {
        ForEach(this.tags, (t: ExifTag, i: number) => {
          Column() {
            Row() {
              Column() {
                Text(tagLabel(t.key))
                  .fontSize(16)
                  .fontColor(this.colors.onSurface)
                if (isReadOnlyTag(t.key)) {
                  Text(tr('read_only'))
                    .fontSize(12)
                    .lineHeight(13)
                    .fontColor(this.colors.onSurface)
                    .opacity(0.5)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .padding({ top: 8 })

              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.onSurface })
              }
              .width(40)
              .height(40)
              .backgroundColor(Color.Transparent)
              .accessibilityText(tr('remove'))
              .enabled(!isReadOnlyTag(t.key))
              .opacity(isReadOnlyTag(t.key) ? 0.38 : 1)
              .onClick(() => this.onRemove(t.key))
            }
            .width('100%')
            .padding({ left: 12, top: 4 })

            TextInput({ text: t.value })
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.colors.onSurface)
              .backgroundColor(isReadOnlyTag(t.key) ? this.colors.surfaceContainerHigh : Color.Transparent)
              .border({ width: 1, color: this.colors.outline, radius: 8 })
              .focusable(!isReadOnlyTag(t.key))
              .margin(8)
              .onChange((v: string) => this.onUpdate(t.key, v))
          }
          .width('100%')
          .borderRadius(sRadius(byIndex(i, this.tags.length)))
          .backgroundColor(sBg(this.colors.surfaceContainer))
          .drawModifier(shaped(byIndex(i, this.tags.length), this.colors.surfaceContainer))
        }, (t: ExifTag) => t.key)
      }
      .padding({ top: 8, bottom: 8 })
    } else {
      Column({ space: 16 }) {
        Text(tr('no_exif'))
          .fontSize(18)
          .textAlign(TextAlign.Center)
          .fontColor(this.colors.onSurface)
        AppIcon({ name: 'Outlined.Exif', color: this.colors.onSurface, iconSize: 140 })
      }
      .width('100%')
      .padding({ top: 48, bottom: 48 })
    }
  }

  build() {
    Stack() {
      ModalSheet({
        titleIcon: 'Rounded.Exif',
        title: tr('edit_exif'),
        maxContentHeight: 520,
        confirmPrimary: true,
        onDismiss: () => this.onDismiss(),
        onConfirm: () => this.onDismiss(),
        content: () => {
          this.Content()
        },
        actions: () => {
          this.Actions()
        }
      })

      if (this.showAdd) {
        // AddExifSheet: the writable tags that are not set yet
        ModalSheet({
          titleIcon: 'Outlined.AddCircle',
          title: tr('add_tag'),
          onDismiss: () => {
            this.showAdd = false;
          },
          onConfirm: () => {
            this.showAdd = false;
          },
          content: () => {
            this.AddContent()
          }
        })
      }

      if (this.showClear) {
        AlertOverlay({
          icon: 'Outlined.DeleteSweep',
          title: tr('clear_exif'),
          text: tr('clear_exif_sub'),
          confirmText: tr('cancel'),
          dismissText: tr('clear'),
          onConfirm: () => {
            this.showClear = false;
          },
          onDismissButton: () => {
            this.showClear = false;
            this.onClear();
          },
          onDismiss: () => {
            this.showClear = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
