import { appSettings } from '../common/Settings';
import { blendArgb, ColorScheme, hexAlpha } from '../common/Theme';
import { tr } from '../common/Strings';
import { AppIcon } from './AppIcon';
import { byIndex, sBg, shaped, sRadius } from './Shapes';
import {
  JAVA_FORMAT_SPECIFICATION, openUrl, PATTERN_ENTRIES, PatternEntry, PatternSegment, patternSegments
} from '../settings/SettingsActions';

// Content of FilenamePatternEditSheet (core/ui/widget/text/FilenamePatternEditSheet.kt) for a caller-owned value:
// optional example "Filename" item, the RoundedTextField with PatternHighlightTransformation.forPatterns(allowed)
// and the pattern items (tap inserts at the caret, long press inserts the upper variant).
@ComponentV2
export struct FilenamePatternContent {
  @Param value: string = '';
  @Param entries: PatternEntry[] = PATTERN_ENTRIES;
  @Param example: string = '';
  @Param showExample: boolean = true;
  @Event onValueChange: (v: string) => void = () => {
  };
  @Local caret: number = -1;
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  lowerLetters(): string {
    return this.entries.map((p: PatternEntry) => p.value.charAt(1)).join('');
  }

  // FilenamePattern.upperEntries among the allowed ones
  upperLetters(): string {
    return this.entries.filter((p: PatternEntry) => p.upper).map((p: PatternEntry) => p.value.charAt(1).toUpperCase())
      .join('');
  }

  insertPattern(insertion: string): void {
    const v = this.value;
    const at = this.caret < 0 ? v.length : Math.max(0, Math.min(v.length, this.caret));
    this.caret = at + insertion.length;
    this.onValueChange(v.substring(0, at) + insertion + v.substring(at));
  }

  tokenColor(): string {
    return blendArgb(this.colors.primary, this.colors.primaryContainer, 0.1);
  }

  tokenUpperColor(): string {
    return blendArgb(this.colors.tertiary, this.colors.tertiaryContainer, 0.1);
  }

  patternUsed(p: PatternEntry): boolean {
    return this.value.toLowerCase().indexOf(p.value.toLowerCase()) >= 0;
  }

  build() {
    Column({ space: 4 }) {
      if (this.showExample && this.example.length > 0) {
        Column() {
          Text(tr('filename')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(this.example)
            .fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor(this.colors.surfaceContainer)
      }

      Column() {
        Stack({ alignContent: Alignment.TopStart }) {
          Text() {
            ForEach(patternSegments(this.value, this.lowerLetters(), this.upperLetters()), (s: PatternSegment) => {
              if (s.kind === 0) {
                Span(s.text).fontColor(this.colors.onSurface)
              } else {
                Span(s.text)
                  .fontColor(s.kind === 1 ? this.tokenColor() : this.tokenUpperColor())
                  .textBackgroundStyle({
                    color: hexAlpha(s.kind === 1 ? this.tokenColor() : this.tokenUpperColor(), 0.15),
                    radius: 0
                  })
              }
            }, (s: PatternSegment, i: number) => `${i}_${s.kind}_${s.text}`)
          }
          .width('100%')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .lineHeight(24)
          .padding({ left: 16, right: 16, top: 16, bottom: 16 })

          TextArea({ text: this.value, placeholder: tr('format_pattern') })
            .width('100%')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .lineHeight(24)
            .fontColor(Color.Transparent)
            .caretColor(this.colors.primary)
            .placeholderColor(this.colors.onSurfaceVariant)
            .placeholderFont({ size: 16, weight: FontWeight.Medium })
            .padding({ left: 16, right: 16, top: 16, bottom: 16 })
            .borderRadius(0)
            .backgroundColor(Color.Transparent)
            .onChange((v: string) => {
              if (v !== this.value) {
                this.onValueChange(v);
              }
            })
            .onTextSelectionChange((start: number, end: number) => {
              this.caret = Math.max(start, end);
            })
            .onFocus(() => {
              this.focused = true;
            })
            .onBlur(() => {
              this.focused = false;
            })
        }
        .width('100%')
        .borderRadius(24)
        // OutlinedTextField: focused = 2 dp primary border
        .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
        .clip(true)
      }
      .width('100%')
      .padding(8)
      .borderRadius(20)
      .backgroundColor(this.colors.surfaceContainer)

      Column({ space: 4 }) {
        ForEach(this.entries, (p: PatternEntry, i: number) => {
          Row() {
            Column() {
              Row() {
                Text(p.title).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.patternUsed(p) ? this.colors.onSecondaryContainer : this.colors.onSurface)
                if (p.upper) {
                  Text('A/a')
                    .fontSize(11)
                    .fontColor(this.colors.onSecondary)
                    .backgroundColor(this.colors.secondary)
                    .borderRadius(8)
                    .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                    .margin({ left: 6 })
                }
              }

              Text(tr(p.descKey))
                .fontSize(12)
                .fontColor(this.patternUsed(p) ? this.colors.onSecondaryContainer : this.colors.onSurface)
                .opacity(0.5)
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (p.value === '\\d') {
              AppIcon({ name: 'Outlined.Info', color: this.colors.onSurface })
                .onClick(() => openUrl(JAVA_FORMAT_SPECIFICATION))
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(sRadius(byIndex(i, this.entries.length)))
          .backgroundColor(sBg(this.patternUsed(p) ? this.colors.secondaryContainer : this.colors.surfaceContainer))
          .drawModifier(shaped(byIndex(i, this.entries.length), this.patternUsed(p) ? this.colors.secondaryContainer :
          this.colors.surfaceContainer))
          .gesture(GestureGroup(GestureMode.Exclusive,
            LongPressGesture().onAction(() => {
              if (p.upper) {
                this.insertPattern(p.value.toUpperCase());
              }
            }),
            TapGesture().onAction(() => this.insertPattern(p.value))))
        }, (p: PatternEntry) => p.value)
      }
      .margin({ top: 4 })
    }
    .padding({ top: 8, bottom: 8 })
  }
}
