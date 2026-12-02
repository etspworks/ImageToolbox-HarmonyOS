import { appSettings, K_ANIMATED_EMOJIS_KEY, K_EMOJI_INDEX, SettingsState } from '../common/Settings';
import { hasAnimation } from '../common/LottieEmoji';
import { motion } from '../common/Container';
import { AppSwitch } from '../components/AppSwitch';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { tr } from '../common/Strings';
import { ModalSheet } from '../components/ModalSheet';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { EmojiItem } from '../components/EmojiItem';
import { allEmojis, EmojiCategory, emojiCategories } from '../common/Emoji';
import { CloverContainer } from './IconShapeSheet';
import { refreshEmojiColor } from '../common/ContentColors';

// EmojiSelectionSheet: "Enable emoji" switch, collapsible categories (TitleItem cards) with the emojis on clovers
// (adaptive 55 dp grid); bottom bar: shuffle (tertiaryContainer) + Close. The selected emoji's category opens.
@ComponentV2
export struct EmojiSheet {
  @Event onDismiss: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;
  settings: SettingsState = appSettings;
  @Local expanded: string[] = [];
  @Local gridWidth: number = 0;

  aboutToAppear(): void {
    const sel = this.selected();
    setTimeout(() => {
      const c = emojiCategories().find((c: EmojiCategory) => sel >= c.start && sel < c.start + c.files.length);
      this.expanded = c ? [c.folder] : [];
    }, 300);
  }

  selected(): number {
    return this.settings.num(K_EMOJI_INDEX, 0);
  }

  emojiOn(): boolean {
    return this.selected() !== -1;
  }

  pick(i: number): void {
    this.settings.put(K_EMOJI_INDEX, i);
    refreshEmojiColor();
  }

  randomIndex(): number {
    return Math.floor(Math.random() * Math.max(1, allEmojis().length - 1));
  }

  columns(): number {
    return Math.max(1, Math.floor((this.gridWidth + 6) / (55 + 6)));
  }

  cell(): number {
    const n = this.columns();
    return (this.gridWidth - 6 * (n - 1)) / n;
  }

  indicesOf(c: EmojiCategory): number[] {
    return c.files.map((_f: string, i: number) => c.start + i);
  }

  toggleCategory(c: EmojiCategory): void {
    if (!this.emojiOn()) {
      return;
    }
    this.expanded = this.expanded.indexOf(c.folder) >= 0 ?
      this.expanded.filter((f: string) => f !== c.folder) : this.expanded.concat([c.folder]);
  }

  @Builder
  EnableRow() {
    Row() {
      IconBox({ name: 'Outlined.Face6' })
      Text(tr('enable_emoji'))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 16, right: 8 })
      AppSwitch({
        checked: this.emojiOn(),
        interactive: true,
        onChange: () => this.pick(this.emojiOn() ? -1 : this.randomIndex())
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(28)
    .backgroundColor(this.emojiOn() ? this.colors.primaryContainer : this.colors.surfaceContainer)
    .animation({ duration: motion(250) })
    .margin({ top: 4, bottom: 16 })
    .onClick(() => {
      this.pick(this.emojiOn() ? -1 : this.randomIndex());
    })
  }

  @Builder
  CategoryHeader(c: EmojiCategory) {
    Row() {
      IconBox({ name: c.icon })
      Text(tr(c.titleKey))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.colors.onSurface)
        .layoutWeight(1)
        .margin({ left: 16 })
      AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
        .rotate({ angle: this.expanded.indexOf(c.folder) >= 0 ? 180 : 0 })
        .animation({ duration: motion(250) })
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainerHigh)
    .margin({ bottom: this.expanded.indexOf(c.folder) >= 0 ? 8 : 0 })
    .onClick(() => this.toggleCategory(c))
  }

  @Builder
  EmojiCell(i: number, path: string) {
    Stack() {
      CloverContainer(this.cell(),
        i === this.selected() ? this.colors.primaryContainer : this.colors.surfaceContainer,
        i === this.selected() ? hexAlpha(this.colors.onPrimaryContainer, 0.7) :
        hexAlpha(this.colors.onSecondaryContainer, 0.1))
      EmojiItem({ path: path, animated: this.emojiOn() })
      // MotionMode badge on emojis that have an animation
      if (this.settings.bool(K_ANIMATED_EMOJIS_KEY, true) && hasAnimation(path)) {
        AppIcon({ name: 'Outlined.MotionMode', color: hexAlpha(this.colors.primary, 0.6), iconSize: 12 })
          .position({ x: this.cell() - 18, y: 6 })
      }
    }
    .width(this.cell())
    .height(this.cell())
    .onClick(() => {
      if (this.emojiOn()) {
        this.pick(i);
      }
    })
  }

  @Builder
  CategoryGrid(c: EmojiCategory) {
    Grid() {
      ForEach(this.indicesOf(c), (i: number) => {
        GridItem() {
          this.EmojiCell(i, c.files[i - c.start])
        }
      }, (i: number) => `${i}_${i === this.selected()}_${this.cell()}`)
    }
    .columnsTemplate(new Array<string>(this.columns()).fill('1fr').join(' '))
    .columnsGap(6)
    .rowsGap(6)
    .width('100%')
    .height(Math.ceil(c.files.length / this.columns()) * (this.cell() + 6) - 6)
    .edgeEffect(EdgeEffect.None)
    .margin({ bottom: 8 })
  }

  @Builder
  Content() {
    Column({ space: 6 }) {
      this.EnableRow()
      Column({ space: 6 }) {
        ForEach(emojiCategories(), (c: EmojiCategory) => {
          Column() {
            this.CategoryHeader(c)
            if (this.expanded.indexOf(c.folder) >= 0 && this.gridWidth > 0) {
              this.CategoryGrid(c)
            }
          }
          .width('100%')
        }, (c: EmojiCategory) => `${c.folder}_${this.expanded.indexOf(c.folder) >= 0}`)
      }
      .width('100%')
      .opacity(this.emojiOn() ? 1 : 0.4)
      .animation({ duration: motion(250) })
    }
    .width('100%')
    .padding({ bottom: 16 })
    .onAreaChange((_o: Area, n: Area) => {
      this.gridWidth = n.width as number;
    })
  }

  @Builder
  Shuffle() {
    Button({ type: ButtonType.Circle }) {
      AppIcon({ name: 'Rounded.Shuffle', color: this.colors.onTertiaryContainer })
    }
    .width(40)
    .height(40)
    .backgroundColor(this.colors.tertiaryContainer)
    .enabled(this.emojiOn())
    .opacity(this.emojiOn() ? 1 : 0.38)
    .margin({ right: 8 })
    .onClick(() => this.pick(this.randomIndex()))
  }

  build() {
    ModalSheet({
      titleIcon: this.emojiOn() ? '' : 'Rounded.Face5',
      title: this.emojiOn() ? '' : tr('emoji'),
      confirmText: tr('close'),
      maxContentHeight: 640,
      onConfirm: () => this.onDismiss(),
      onDismiss: () => this.onDismiss(),
      content: () => {
        this.Content()
      },
      actions: () => {
        this.Shuffle()
      },
      leading: () => {
        this.Leading()
      }
    })
  }

  // the title: the selected emoji on a squircle (surface, 4 dp padding) + "Emoji"
  @Builder
  Leading() {
    if (this.emojiOn()) {
      Row() {
        EmojiItem({
          path: allEmojis()[this.settings.selectedEmojiIndex()] ?? '',
          containerColor: this.colors.surface,
          contentPadding: 4,
          squircle: true
        })
          .margin({ right: 4 })
        Text(tr('emoji'))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
      }
    }
  }
}
