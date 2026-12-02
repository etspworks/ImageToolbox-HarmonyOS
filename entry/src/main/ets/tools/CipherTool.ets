import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha, mixColors } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { containerBorder, fabShadow, motion } from '../common/Container';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { ModalSheet } from '../components/ModalSheet';
import { DataSelector } from '../components/DataSelector';
import { ButtonGroup } from '../components/ButtonGroup';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { iconShapeEntries, notPickedShape, scaledCommands } from '../common/IconShapes';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { showFailureToast, showSavedToFolderToast } from '../common/Toast';
import { showConfetti } from '../common/Confetti';
import { CipherDef, CIPHERS, decrypt, encrypt, generateRandomString, hasMagic } from '../common/Crypto';
import { runCipherSelfTest } from '../common/CipherSelfTest';
import BuildProfile from 'BuildProfile';
import { fileNameOf, humanSize, saveWithPicker, shareData } from '../common/ImageCore';

class TipItem {
  title: string;
  text: string;
  icon: string;

  constructor(title: string, text: string, icon: string) {
    this.title = title;
    this.text = text;
    this.icon = icon;
  }
}

// Port of feature/cipher: CipherContent + CipherControls + CipherTipSheet + CipherComponent
@ComponentV2
export struct CipherTool {
  @Param initialUri: string = '';
  colors: ColorScheme = appSettings.colors;
  @Local uri: string = '';
  @Local name: string = '';
  @Local fileSize: number = 0;
  @Local isEncrypt: boolean = true;
  // null until the file was checked (isEncryptedFile: Boolean?)
  @Local isEncryptedFile: boolean | undefined = undefined;
  @Local cipherKey: string = '';
  @Local cipher: CipherDef = CIPHERS[0];
  @Local result: Uint8Array | undefined = undefined;
  @Local outName: string = '';
  @Local isSaving: boolean = false;
  @Local showTip: boolean = false;
  @Local showExit: boolean = false;
  @Local collapse: number = 0;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private data: Uint8Array | undefined = undefined;
  private job: number = 0;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    if (BuildProfile.DEBUG) {
      runCipherSelfTest();
    }
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    if (this.initialUri.length > 0) {
      this.setUri(this.initialUri);
    }
  }

  aboutToDisappear(): void {
    if (this.backPushed) {
      popBackHandler(this.backHandler);
    }
  }

  ctx(): common.UIAbilityContext {
    return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
  }

  // canGoBack = uri == null || (key.isEmpty() && byteArray == null)
  canGoBack(): boolean {
    return this.uri.length === 0 || (this.cipherKey.length === 0 && this.result === undefined);
  }

  updateGuard(): void {
    const changed = !this.canGoBack();
    markChanged(changed);
    if (changed && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!changed && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  resetCalculatedData(): void {
    this.result = undefined;
    this.updateGuard();
  }

  updateKey(k: string): void {
    this.cipherKey = k;
    this.resetCalculatedData();
  }

  setIsEncrypt(v: boolean): void {
    this.isEncrypt = v;
    this.resetCalculatedData();
  }

  updateCipher(c: CipherDef): void {
    this.cipher = c;
    this.resetCalculatedData();
  }

  async pickFile(): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (res.length > 0) {
        this.setUri(res[0]);
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  readFile(uri: string): Uint8Array {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const size = fs.statSync(f.fd).size;
      const buf = new ArrayBuffer(size);
      let off = 0;
      while (off < size) {
        const n = fs.readSync(f.fd, buf, { offset: off, length: size - off });
        if (n <= 0) {
          break;
        }
        off += n;
      }
      return new Uint8Array(buf, 0, off);
    } finally {
      fs.closeSync(f);
    }
  }

  setUri(uri: string): void {
    this.uri = uri;
    this.name = fileNameOf(uri);
    this.isEncryptedFile = undefined;
    this.data = undefined;
    this.resetCalculatedData();
    try {
      const d = this.readFile(uri);
      this.data = d;
      this.fileSize = d.length;
      this.isEncryptedFile = hasMagic(d);
    } catch (e) {
      this.fileSize = 0;
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  // startCryptography: LoadingDialog while running, its cancel drops the result
  async startCryptography(): Promise<void> {
    if (this.cipherKey.length === 0 || this.uri.length === 0) {
      return;
    }
    const job = ++this.job;
    this.isSaving = true;
    try {
      const d = this.data ?? this.readFile(this.uri);
      const out = this.isEncrypt ? await encrypt(d, this.cipherKey, this.cipher) :
        await decrypt(d, this.cipherKey, this.cipher);
      if (job !== this.job) {
        return;
      }
      this.result = out;
      this.outName = (this.isEncrypt ? 'enc-' : 'dec-') + this.name;
      this.updateGuard();
    } catch (e) {
      if (job !== this.job) {
        return;
      }
      if ((e as Error).name === 'WrongKeyError') {
        showFailureToast(tr('invalid_password_or_not_encrypted'), 'Rounded.KeyVertical');
      } else {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
      }
    }
    if (job === this.job) {
      this.isSaving = false;
    }
  }

  cancelSaving(): void {
    this.job++;
    this.isSaving = false;
  }

  resultBuffer(): ArrayBuffer {
    const r = this.result!;
    return r.buffer.slice(r.byteOffset, r.byteOffset + r.byteLength);
  }

  // saveCryptographyTo (rememberFileCreator with the typed name)
  async save(): Promise<void> {
    if (this.result === undefined) {
      return;
    }
    try {
      const u = await saveWithPicker(this.ctx(), this.outName, this.resultBuffer());
      if (u.length > 0) {
        appSettings.registerSuccessfulSave(this.result.byteLength, '');
        showSavedToFolderToast();
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
  }

  // shareFile: shareByteArray, then the confetti
  async share(): Promise<void> {
    if (this.result === undefined) {
      return;
    }
    const job = ++this.job;
    this.isSaving = true;
    try {
      await shareData(this.ctx(), this.outName, this.resultBuffer(), 'application/octet-stream');
      if (job === this.job) {
        showConfetti();
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
    if (job === this.job) {
      this.isSaving = false;
    }
  }

  // FileNotPickedWidget (SourceNotPickedWidget with the screen's TwoTone icon)
  @Builder
  NotPicked() {
    Column() {
      Stack() {
        Path()
          .commands(scaledCommands(notPickedShape(), vp2px(100), vp2px(100)))
          .fill(hexAlpha(mixColors(this.colors.primaryContainer, this.colors.tertiaryContainer, 0.4), 0.8))
          .stroke(Color.Transparent)
          .width(100)
          .height(100)
        AppIcon({
          name: 'TwoTone.Encrypted',
          color: mixColors(this.colors.onPrimaryContainer, this.colors.onTertiaryContainer, 0.4),
          iconSize: 76
        })
      }
      .width(100)
      .height(100)

      Text(tr('pick_file_to_start'))
        .fontSize(16)
        .textAlign(TextAlign.Center)
        .fontColor(this.colors.onSurfaceVariant)
        .maxLines(3)
        .padding(16)
    }
    .padding({ left: 4, right: 4, top: 16, bottom: 0 })
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
    .margin({ top: 20 })
    .onClick(() => {
      this.pickFile();
    })
  }

  // PreferenceItem
  @Builder
  Pref(icon: string, title: () => string, subtitle: () => string, color: () => string) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title()).fontSize(15).lineHeight(16 * 1.25).fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
        if (subtitle().length > 0) {
          Text(subtitle()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .border(containerBorder(this.colors))
    .backgroundColor(color())
  }

  // RoundedTextField with a label and start / end icons, inside container(shapes.large, resultPadding 8)
  @Builder
  Field(label: string, value: () => string, onChange: (v: string) => void, withIcons: boolean) {
    Column() {
      Row() {
        if (withIcons) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Shuffle', color: this.colors.onSecondaryContainer })
          }
          .width(40)
          .height(40)
          .margin({ left: 4 })
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('shuffle'))
          .onClick(() => this.updateKey(generateRandomString(18)))
        }
        Column() {
          if (value().length > 0) {
            Text(label).fontSize(12).fontColor(this.colors.onSurfaceVariant)
          }
          TextArea({ text: value(), placeholder: label })
            .fontColor(this.colors.onSurface)
            .placeholderColor(this.colors.onSurfaceVariant)
            .backgroundColor(Color.Transparent)
            .padding(0)
            .enterKeyType(EnterKeyType.Done)
            .onChange((v: string) => {
              if (v !== value()) {
                onChange(v);
              }
            })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 12, right: 8 })

        if (withIcons) {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Outlined.Cancel', color: this.colors.onSecondaryContainer })
          }
          .width(40)
          .height(40)
          .margin({ right: 4 })
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('cancel'))
          .onClick(() => this.updateKey(''))
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 64 })
      .padding({ top: 8, bottom: 8 })
      .borderRadius(16)
      .border({ width: 1, color: this.colors.outline })
      .backgroundColor(this.colors.surfaceContainerHighest)
    }
    .width('100%')
    .padding(8)
    .borderRadius(Sh.sRadius(Sh.corner(20)))
    .border(Sh.sBorder(containerBorder(this.colors)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
  }

  @Builder
  ResultCard() {
    Column() {
      Row() {
        Stack() {
          AppIcon({ name: 'Rounded.CheckCircle', color: '#FF4CAF50', iconSize: 28 })
        }
        .width(36)
        .height(36)
        .borderRadius(18)
        .backgroundColor(this.colors.surface)
        .border({ width: 1, color: this.colors.outlineVariant })

        Text(tr('file_proceed'))
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.colors.onSurface)
          .margin({ left: 16 })
      }

      Text(tr('store_file_desc'))
        .fontSize(13)
        .lineHeight(14 * 1.25)
        .fontColor(this.colors.onSurface)
        .opacity(0.7)
        .margin({ top: 16, bottom: 16 })

      Column() {
        this.Field(tr('filename'), () => this.outName, (v: string) => {
          this.outName = v;
        }, false)
      }
      .margin({ top: 8 })

      Row() {
        Row() {
          AppIcon({ name: 'Rounded.Download', color: this.colors.onSecondaryContainer })
          Text(tr('save')).fontSize(14).fontWeight(FontWeight.Medium).maxLines(1)
            .fontColor(this.colors.onSecondaryContainer).margin({ left: 8 })
        }
        .layoutWeight(1)
        .height(50)
        .justifyContent(FlexAlign.Center)
        .borderRadius(25)
        .backgroundColor(this.colors.secondaryContainer)
        .margin({ right: 8 })
        .onClick(() => this.save())

        Row() {
          AppIcon({ name: 'Rounded.Share', color: this.colors.onSecondaryContainer })
          Text(tr('share')).fontSize(14).fontWeight(FontWeight.Medium).maxLines(1)
            .fontColor(this.colors.onSecondaryContainer).margin({ left: 8 })
        }
        .layoutWeight(1)
        .height(50)
        .justifyContent(FlexAlign.Center)
        .borderRadius(25)
        .backgroundColor(this.colors.secondaryContainer)
        .margin({ left: 8 })
        .onClick(() => this.share())
      }
      .width('100%')
      .margin({ top: 24 })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .borderRadius(28)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerHighest)
    .margin({ top: 24 })
  }

  @Builder
  Controls() {
    Column() {
      Column().height(20)
      // EnhancedButtonGroup + Help in a circle container
      Row() {
        Column() {
          ButtonGroup({
            entries: [tr('encryption'), tr('decryption')],
            selected: this.isEncrypt ? 0 : 1,
            scrollable: false,
            onSelect: (i: number) => this.setIsEncrypt(i === 0)
          })
        }
        .layoutWeight(1)

        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.Help', color: this.colors.onSecondaryContainer })
        }
        .width(48)
        .height(48)
        .backgroundColor(this.colors.secondaryContainer)
        .accessibilityText('Info')
        .onClick(() => {
          this.showTip = true;
        })
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .borderRadius(40)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainerLow)

      Column().height(16)
      this.Pref('Rounded.File', () => this.name.length > 0 ? this.name : tr('something_went_wrong'),
        () => tr('size', humanSize(this.fileSize)), () => this.colors.surfaceContainerLow)

      if (this.isEncrypt && this.isEncryptedFile === true) {
        Column() {
          this.Pref('Rounded.WarningAmber', () => tr('file_already_encrypted'),
            () => tr('file_already_encrypted_sub'), () => this.colors.tertiaryContainer)
        }
        .margin({ top: 16 })
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(250) }))
      }

      Column().height(16)
      this.Field(tr('key'), () => this.cipherKey, (v: string) => this.updateKey(v), true)

      if (this.result !== undefined) {
        this.ResultCard()
      }

      Column().height(24)
      if (this.isEncrypt || this.isEncryptedFile === false) {
        DataSelector({
          title: tr('algorithms'),
          icon: 'Rounded.HashTag',
          entries: CIPHERS.map((c: CipherDef) => c.name),
          selected: CIPHERS.indexOf(this.cipher),
          spanCount: 5,
          selectedColor: this.colors.secondary,
          selectedContentColor: this.colors.onSecondary,
          initialExpanded: true,
          behaveAsContainer: true,
          onSelect: (i: number) => this.updateCipher(CIPHERS[i])
        })
      } else if (this.isEncryptedFile === true) {
        this.Pref('Rounded.Lock', () => tr('encrypted_file_detected'), () => tr('encrypted_file_detected_sub'),
          () => this.colors.surfaceContainerLow)
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.uri.length === 0) {
        Row() {
          AppIcon({ name: 'Rounded.FileOpen', color: this.colors.onSecondaryContainer })
          Text(tr('pick_file'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSecondaryContainer)
            .margin({ left: 16 })
        }
        .height(56)
        .padding({ left: 20, right: 24 })
        .borderRadius(16)
        .backgroundColor(this.colors.secondaryContainer)
        .shadow(fabShadow())
        .onClick(() => this.pickFile())
      } else {
        Blank()
        Row() {
          AppIcon({ name: 'Rounded.FileOpen', color: this.colors.onTertiaryContainer })
        }
        .width(42)
        .height(56)
        .justifyContent(FlexAlign.Center)
        .borderRadius(21)
        .backgroundColor(this.colors.tertiaryContainer)
        .shadow(fabShadow())
        .margin({ right: 8 })
        .accessibilityText(tr('pick_file'))
        .onClick(() => this.pickFile())

        Row() {
          AppIcon({
            name: this.isEncrypt ? 'Rounded.Lock' : 'Rounded.KeyVertical',
            color: this.cipherKey.length > 0 ? this.colors.onPrimaryContainer : this.colors.outline
          })
          Text(this.isEncrypt ? tr('encrypt') : tr('decrypt'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.cipherKey.length > 0 ? this.colors.onPrimaryContainer : this.colors.outline)
            .margin({ left: 16 })
        }
        .height(56)
        .padding({ left: 20, right: 24 })
        .borderRadius(16)
        .backgroundColor(this.cipherKey.length > 0 ? this.colors.primaryContainer : this.colors.surfaceContainerHighest)
        .shadow(fabShadow())
        .onClick(() => {
          if (this.cipherKey.length > 0) {
            this.startCryptography();
          }
        })
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .justifyContent(this.uri.length === 0 ? FlexAlign.Center : FlexAlign.Start)
    .backgroundColor(this.colors.surfaceContainer)
  }

  // CipherTipSheet: four containers (top / center / center / bottom shapes)
  @Builder
  TipContent() {
    Column({ space: 4 }) {
      ForEach([
        new TipItem(tr('features'), tr('features_sub'), 'Rounded.Functions'),
        new TipItem(tr('implementation'), tr('implementation_sub_v2'), 'Filled.Interface'),
        new TipItem(tr('file_size'), tr('file_size_sub'), 'Outlined.File'),
        new TipItem(tr('compatibility'), tr('compatibility_sub'), 'Outlined.Extension')
      ], (t: TipItem, i: number) => {
        Column() {
          Row() {
            IconBox({ name: t.icon })
            Text(t.title)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ left: 16 })
              .layoutWeight(1)
          }
          .width('100%')
          .padding(16)

          Text(t.text)
            .fontSize(14)
            .lineHeight(18)
            .fontColor(this.colors.onSurface)
            .padding({ left: 16, right: 16, bottom: 16 })
            .width('100%')
        }
        .width('100%')
        .borderRadius(i === 0 ? { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 } :
          i === 3 ? { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 } : 4)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainer)
      }, (t: TipItem) => t.title)
    }
    .width('100%')
    .padding(12)
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: this.uri.length === 0 ? tr('cipher') : (this.isEncrypt ? tr('encryption') : tr('decryption')),
          badge: `${CIPHERS.length}`,
          onBadgeClick: () => showConfetti(),
          collapse: this.collapse,
          onBack: () => {
            if (!this.canGoBack()) {
              this.showExit = true;
            } else {
              AppNav.forceBack();
            }
          }
        })

        Scroll(this.scroller) {
          Column() {
            if (this.uri.length === 0) {
              this.NotPicked()
            } else {
              this.Controls()
            }
          }
          .width('100%')
          .padding({ bottom: 120 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring)
        .onDidScroll(() => {
          this.collapse = collapseFor(this.scroller.currentOffset().yOffset);
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.colors.surface)

      Column() {
        this.BottomBar()
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .hitTestBehavior(HitTestMode.Transparent)

      if (this.showTip) {
        ModalSheet({
          titleIcon: 'Rounded.Security',
          title: tr('cipher'),
          confirmText: tr('close'),
          onConfirm: () => {
            this.showTip = false;
          },
          onDismiss: () => {
            this.showTip = false;
          },
          content: () => {
            this.TipContent()
          }
        })
      }
      if (this.showExit) {
        AlertOverlay({
          icon: 'Outlined.Save',
          title: tr('image_not_saved'),
          text: tr('image_not_saved_sub'),
          confirmText: tr('stay'),
          dismissText: tr('exit'),
          onConfirm: () => {
            this.showExit = false;
          },
          onDismiss: () => {
            this.showExit = false;
          },
          onDismissButton: () => {
            this.showExit = false;
            AppNav.forceBack();
          }
        })
      }
      if (this.isSaving) {
        SavingOverlay({
          onCancel: () => this.cancelSaving()
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
