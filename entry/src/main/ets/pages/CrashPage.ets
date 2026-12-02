// CrashActivity / CrashRootContent: the attention card (siren, or the OOM / service timeout cards), Contact me /
// Create issue / Send logs, the expandable exception card, and Restart app + Copy at the bottom.
import { common, Want } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { appSettings } from '../common/Settings';
import { blendArgb, ColorScheme } from '../common/Theme';
import { tr } from '../common/Strings';
import { CrashInfo, crashInfoOf, currentCrash } from '../common/Crash';
import { AppIcon } from '../components/AppIcon';
import { EmojiItem } from '../components/EmojiItem';
import { ToastHost } from '../components/ToastHost';
import { ConfettiHost } from '../components/ConfettiHost';
import { buttonShadow, containerBorder, containerShadow, motion } from '../common/Container';
import { openUrl, shareLogsExport, TELEGRAM_GROUP_LINK } from '../settings/SettingsActions';
import { ANDROID_PROJECT_LINKS_VISIBLE } from '../settings/SettingsModel';
import { showCopiedToast, showFailureToast } from '../common/Toast';

const BLUE = '#FF0088CC';
const BLACK = '#FF142329';
const WHITE = '#FFFFFFFF';

@Entry
@ComponentV2
struct CrashPage {
  colors: ColorScheme = appSettings.colors;
  info: CrashInfo = currentCrash ?? crashInfoOf('Error', '', '');
  @Local expanded: boolean = false;
  @Local sendingLogs: boolean = false;

  copyCrashInfo(): void {
    try {
      pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
        this.info.textToSend()));
      showCopiedToast(tr('copied'));
    } catch (e) {
      showFailureToast(tr('data_is_too_large_to_copy'));
    }
  }

  shareLogs(): void {
    this.sendingLogs = true;
    shareLogsExport().catch(() => {
    }).finally(() => {
      this.sendingLogs = false;
    });
  }

  restartApp(): void {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    if (!ctx) {
      return;
    }
    const want: Want = { bundleName: ctx.abilityInfo.bundleName, abilityName: ctx.abilityInfo.name };
    try {
      ctx.getApplicationContext().restartApp(want);
    } catch (e) {
      // restartApp refuses a second restart within a few seconds: start the ability, then end this process
      ctx.startAbility(want).catch(() => {
      });
      ctx.getApplicationContext().killAllProcesses().catch(() => {
      });
    }
  }

  contentColor(): string {
    return this.colors.isDark ? blendArgb(this.colors.onError, this.colors.onSurface, 0.75) :
    blendArgb(this.colors.error, this.colors.onSurface, 0.6);
  }

  @Builder
  AttentionCard(title: string, description: string) {
    Column() {
      EmojiItem({ path: this.info.emoji(), fontSize: 76 })
        .borderRadius(16)
        .clip(true)
      Text(title)
        .fontSize(22)
        .lineHeight(26)
        .fontWeight(FontWeight.Bold)
        .textAlign(TextAlign.Center)
        .fontColor(this.contentColor())
        .margin({ top: 16 })
      Text(description)
        .fontSize(16)
        .lineHeight(20)
        .textAlign(TextAlign.Center)
        .fontColor(this.contentColor())
        .margin({ top: 8 })
    }
    .width('100%')
    .padding(16)
    .margin({ top: 16 + (AppStorage.get<number>('statusBarHeight') ?? 0) })
    .borderRadius(20)
    .backgroundColor(blendArgb(this.colors.errorContainer, this.colors.surfaceContainerLow,
      this.colors.isDark ? 0.75 : 0.65))
    .border(containerBorder(this.colors))
    .shadow(containerShadow())
  }

  @Builder
  LargeButton(icon: string, text: string, container: string, content: string, loading: boolean,
    action: () => void) {
    Button({ type: ButtonType.Capsule }) {
      if (loading) {
        LoadingProgress().width(24).height(24).color(this.colors.onPrimary)
      } else {
        Row() {
          AppIcon({ name: icon, color: content })
          Text(text)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(content)
            .maxLines(1)
            .minFontSize(8)
            .maxFontSize(14)
            .margin({ left: 8 })
        }
        .justifyContent(FlexAlign.Center)
        .padding({ left: 16, right: 24 })
      }
    }
    .height(48)
    .width('100%')
    .backgroundColor(container)
    .border({ width: 1, color: blendArgb(container, this.colors.outlineVariant, 0.5) })
    .shadow(buttonShadow(0.5))
    .onClick(() => action())
  }

  @Builder
  ActionButtons() {
    Column() {
      // "Contact me" (Telegram group) and "Create issue" (GitHub issue tracker) lead to the Android project: hidden
      // on HarmonyOS (ANDROID_PROJECT_LINKS_VISIBLE in SettingsModel); Send logs below stays
      if (ANDROID_PROJECT_LINKS_VISIBLE) {
        Row() {
          Column() {
            this.LargeButton('Rounded.Telegram', tr('contact_me'), BLUE, WHITE, false, () => {
              this.copyCrashInfo();
              openUrl(TELEGRAM_GROUP_LINK);
            })
          }
          .layoutWeight(1)
          .padding({ right: 8 })

          Column() {
            this.LargeButton('Rounded.Github', tr('create_issue'), BLACK, WHITE, false, () => {
              this.copyCrashInfo();
              openUrl(this.info.githubLink());
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      }

      Column() {
        this.LargeButton('Rounded.MobileShare', tr('send_logs'), this.colors.primary, this.colors.onPrimary,
          this.sendingLogs, () => {
            this.copyCrashInfo();
            this.shareLogs();
          })
      }
      .width('100%')
      .margin({ top: ANDROID_PROJECT_LINKS_VISIBLE ? 12 : 0 })
    }
    .width('100%')
    .margin({ top: 24 })
  }

  @Builder
  InfoCard() {
    Column() {
      Row() {
        AppIcon({ name: 'Rounded.BugReport', color: this.colors.onSurface })
          .margin({ left: 16, top: 16, bottom: 16 })
        Text(this.info.exceptionName)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.colors.onSurface)
          .maxLines(1)
          .minFontSize(8)
          .maxFontSize(16)
          .padding(16)
          .layoutWeight(1)
        AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
          .rotate({ angle: this.expanded ? 180 : 0 })
          .animation({ duration: motion(300) })
          .margin({ right: 16 })
      }
      .width('100%')
      .onClick(() => {
        this.expanded = !this.expanded;
      })

      if (this.expanded) {
        Text(this.info.stackTrace)
          .fontSize(14)
          .fontColor(this.colors.onSurface)
          .textAlign(TextAlign.Center)
          .copyOption(CopyOptions.LocalDevice)
          .padding(16)
          .width('100%')
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
    }
    .width('100%')
    .margin({ top: 24 })
    .borderRadius(24)
    .backgroundColor(this.colors.surfaceContainerLow)
    .border(containerBorder(this.colors))
    .shadow(containerShadow())
  }

  @Builder
  BottomButtons() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row() {
          AppIcon({ name: 'Rounded.RestartAlt', color: this.colors.onPrimaryContainer })
          Text(tr('restart_app'))
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onPrimaryContainer)
            .maxLines(1)
            .margin({ left: 16 })
        }
        .padding({ left: 16, right: 16 })
      }
      .height(56)
      .borderRadius(16)
      .backgroundColor(this.colors.primaryContainer)
      .shadow({ radius: 6, color: '#33000000', offsetY: 2 })
      .accessibilityText(tr('restart_app'))
      .onClick(() => this.restartApp())

      if (!this.info.isNonReportable()) {
        Button({ type: ButtonType.Capsule }) {
          AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onTertiaryContainer })
        }
        .width(42)
        .height(56)
        .margin({ left: 8 })
        .backgroundColor(this.colors.tertiaryContainer)
        .shadow({ radius: 6, color: '#33000000', offsetY: 2 })
        .accessibilityText(tr('copy'))
        .onClick(() => this.copyCrashInfo())
      }
    }
    .padding({ left: 8, right: 8, top: 8, bottom: 8 + (AppStorage.get<number>('navBarHeight') ?? 0) })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        Column() {
          if (this.info.isOutOfMemory()) {
            this.AttentionCard(tr('crash_oom_title'), tr('crash_oom_description'))
          } else if (this.info.isForegroundServiceDidNotStartInTime()) {
            this.AttentionCard(tr('crash_foreground_service_timeout_title'),
              tr('crash_foreground_service_timeout_description'))
          } else {
            this.AttentionCard(tr('crash_title'), tr('crash_subtitle'))
            this.ActionButtons()
          }
          this.InfoCard()
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 80 + (AppStorage.get<number>('navBarHeight') ?? 0) })
        .justifyContent(FlexAlign.Center)
        .constraintSize({ minHeight: '100%' })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      this.BottomButtons()

      ConfettiHost()
      ToastHost()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.background)
  }
}
