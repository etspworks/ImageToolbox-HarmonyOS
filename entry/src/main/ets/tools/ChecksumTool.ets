import { appSettings } from '../common/Settings';
import * as Sh from '../components/Shapes';
import { motion } from '../common/Container';
import { TopAppBarEmoji } from '../components/EmojiItem';
import { tr } from '../common/Strings';
import { ColorScheme } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { IconBox } from '../components/IconBox';
import { AppNav } from '../common/Nav';
import { fileNameOf } from '../common/ImageCore';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { humanSize } from '../common/ImageCore';
import { util } from '@kit.ArkTS';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { toasts } from '../common/Toast';
import native from 'libitbnative.so';
import BuildProfile from 'BuildProfile';
import { Algo, DIGEST_ALGOS as ALGOS, nativeHashBytes } from '../common/Digests';

function toHex(u8: Uint8Array): string {
  let s = '';
  for (const b of u8) {
    s += b.toString(16).padStart(2, '0');
  }
  return s;
}

async function hashBytes(md: string, data: Uint8Array, title: string = ''): Promise<string> {
  if (md.length === 0) {
    return nativeHashBytes(title, data);
  }
  const m = cryptoFramework.createMd(md);
  const copy = new Uint8Array(data.length);
  copy.set(data);
  await m.update({ data: copy });
  return toHex((await m.digest()).data);
}

async function hashFile(md: string, uri: string, title: string = ''): Promise<string> {
  if (md.length === 0) {
    const h = native.digestNew(title);
    const nf = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const nbuf = new ArrayBuffer(1024 * 1024);
    let nn = fs.readSync(nf.fd, nbuf);
    while (nn > 0) {
      native.digestUpdate(h, nbuf, nn);
      nn = fs.readSync(nf.fd, nbuf);
    }
    fs.closeSync(nf);
    return native.digestFinal(h);
  }
  const m = cryptoFramework.createMd(md);
  const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
  const buf = new ArrayBuffer(1024 * 1024);
  let n = fs.readSync(f.fd, buf);
  while (n > 0) {
    await m.update({ data: new Uint8Array(buf.slice(0, n)) });
    n = fs.readSync(f.fd, buf);
  }
  fs.closeSync(f);
  return toHex((await m.digest()).data);
}

@ComponentV2
export struct ChecksumTool {
  colors: ColorScheme = appSettings.colors;
  @Local tab: number = 0;
  @Local algo: number = 0;
  @Local fileUri: string = '';
  @Local fileHash: string = '';
  @Local text: string = '';
  @Local textHash: string = '';
  @Local compareTo: string = '';
  @Local statusBarHeight: number = 0;

  @Local algoExpanded: boolean = false;
  @Local batchUris: string[] = [];
  @Local batchHashes: string[] = [];
  @Local batchIndex: number = 0;
  @Local batchTarget: string = '';
  @Local batchProgress: number = -1;
  private batchGen: number = 0;

  aboutToAppear(): void {
    if (BuildProfile.DEBUG) {
      // self-test of the native digests: "abc" for each (compared with the published vectors / the Android app)
      const abc = new util.TextEncoder().encodeInto('abc');
      ALGOS.filter((a: Algo) => a.md.length === 0).forEach((a: Algo) => {
        console.warn(`DigestTest ${a.title} ${nativeHashBytes(a.title, abc)}`);
      });
    }
    this.statusBarHeight = AppStorage.get<number>('statusBarHeight') ?? 0;
    // the source keeps the chosen algorithm (ObjectSaver key "HashingType")
    const saved = appSettings.getStr('HashingType', 'MD5');
    const i = ALGOS.findIndex((a: Algo) => a.title === saved);
    this.algo = i >= 0 ? i : 0;
  }

  async pickBatchFiles(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 500;
    const res = await new picker.DocumentViewPicker(ctx).select(opts);
    if (res.length > 0) {
      this.batchUris = res;
      this.recalcBatch();
    }
  }

  async pickBatchFolder(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const opts = new picker.DocumentSelectOptions();
    opts.selectMode = picker.DocumentSelectMode.FOLDER;
    const res = await new picker.DocumentViewPicker(ctx).select(opts);
    if (res.length === 0) {
      return;
    }
    const dir = new fileUri.FileUri(res[0]).path;
    const out: string[] = [];
    try {
      const names = fs.listFileSync(dir, { recursion: true });
      for (const n of names) {
        const p = dir + (n.startsWith('/') ? n : '/' + n);
        if (!fs.statSync(p).isDirectory()) {
          out.push(fileUri.getUriFromPath(p));
        }
      }
    } catch (e) {
      out.length = 0;
    }
    this.batchUris = out;
    this.recalcBatch();
  }

  async recalcBatch(): Promise<void> {
    const id = ++this.batchGen;
    const md = ALGOS[this.algo].md;
    const uris = this.batchUris.slice();
    this.batchIndex = 0;
    if (uris.length === 0) {
      this.batchHashes = [];
      return;
    }
    this.batchProgress = 0;
    const hashes: string[] = [];
    for (let i = 0; i < uris.length; i++) {
      let h = '';
      try {
        h = await hashFile(md, uris[i], ALGOS[this.algo].title);
      } catch (e) {
        h = '';
      }
      hashes.push(h);
      if (id !== this.batchGen) {
        return;
      }
      this.batchProgress = (i + 1) / uris.length;
    }
    this.batchHashes = hashes;
    this.batchProgress = -1;
  }

  async pickFile(): Promise<void> {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext')!;
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = 1;
    const res = await new picker.DocumentViewPicker(ctx).select(opts);
    if (res.length > 0) {
      this.fileUri = res[0];
      this.recalc();
    }
  }

  private gen: number = 0;

  async recalc(): Promise<void> {
    const id = ++this.gen;
    const md = ALGOS[this.algo].md;
    const title = ALGOS[this.algo].title;
    const text = this.text;
    const fh = this.fileUri.length > 0 ? await hashFile(md, this.fileUri, title) : '';
    const th = text.length > 0 ? await hashBytes(md, new util.TextEncoder().encodeInto(text), title) : '';
    if (id === this.gen) {
      this.fileHash = fh;
      this.textHash = th;
    }
  }

  copy(s: string): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, s)).then(() => {
      toasts.showToast({ message: tr('copied') });
    });
  }

  @Builder
  Tab(i: number, icon: string, title: string) {
    Column() {
      AppIcon({ name: icon, color: this.tab === i ? this.colors.primary : this.colors.onSurface })
      Text(title).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor(this.tab === i ? this.colors.primary : this.colors.onSurface).margin({ top: 4 })
      Divider().strokeWidth(3).color(this.tab === i ? this.colors.primary : Color.Transparent).width(48).margin({ top: 6 })
    }
    .layoutWeight(1)
    .onClick(() => {
      this.tab = i;
    })
  }

  @Builder
  HashField(label: string, isText: boolean) {
    Row() {
      Column() {
        Text(label).fontSize(12).fontColor(this.colors.onSurfaceVariant)
        Text(isText ? this.textHash : this.fileHash).fontSize(15).fontColor(this.colors.onSurface)
          .wordBreak(WordBreak.BREAK_ALL)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurfaceVariant })
      }
      .width(40)
      .height(40)
      .backgroundColor(Color.Transparent)
      .onClick(() => this.copy(isText ? this.textHash : this.fileHash))
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .border({ width: 1, color: this.colors.outline })
    .backgroundColor(this.colors.surfaceContainerHighest)
  }

  @Builder
  Info(text: string) {
    Row() {
      AppIcon({ name: 'Outlined.Info', color: this.colors.onSurfaceVariant })
      Text(text).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).opacity(0.5)
        .textAlign(TextAlign.Center).layoutWeight(1).margin({ left: 12 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.colors.surfaceContainerLowest)
  }

  @Builder
  AlgoChip(i: number) {
    Text(ALGOS[i].title)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.algo === i ? this.colors.surface : this.colors.onSurface)
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .borderRadius(12)
      .backgroundColor(this.algo === i ? this.colors.onSurfaceVariant : this.colors.surfaceContainerHigh)
      .onClick(() => {
        this.algo = i;
        appSettings.put('HashingType', ALGOS[i].title);
        this.recalc();
        this.recalcBatch();
      })
  }

  @Builder
  FileCard() {
    Row() {
      IconBox({ name: 'Rounded.FileCopy' })
      Text(this.fileUri.length > 0 ? fileNameOf(this.fileUri) : '')
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface).layoutWeight(1).margin({ left: 16 })
      if (this.fileUri.length === 0) {
        Text(tr('pick_file')).fontSize(16).fontColor(this.colors.onSurface).layoutWeight(1)
      }
      AppIcon({ name: 'Rounded.MiniEdit', color: this.colors.onSurface })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Sh.sRadius(Sh.corner(24)))
    .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
    .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))
    .onClick(() => this.pickFile())
  }

  fileSizeOf(uri: string): string {
    try {
      const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const s = fs.statSync(f.fd).size;
      fs.closeSync(f);
      return humanSize(s);
    } catch (e) {
      return '';
    }
  }

  @Builder
  BatchResultCard() {
    // computed here: @Builder parameters are passed by value and would not refresh
    Column() {
      Text(this.batchOk() ? tr('match') : tr('difference')).fontSize(18)
        .fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
      Text(this.batchOk() ? tr('match_sub') : tr('difference_sub')).fontSize(13)
        .fontColor(this.colors.onSurface).opacity(0.7)
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.batchOk() ? '#FF4CAF50' : this.colors.errorContainer)
  }

  batchOk(): boolean {
    return this.batchTarget.trim().toLowerCase() === (this.batchHashes[this.batchIndex] ?? '');
  }

  @Builder
  BatchButton(icon: string, title: string, start: boolean) {
    Row() {
      AppIcon({ name: icon, color: this.colors.onSecondaryContainer })
      Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.colors.onSecondaryContainer)
        .margin({ left: 8 })
    }
    .layoutWeight(1)
    .height(64)
    .justifyContent(FlexAlign.Center)
    .borderRadius(start ? { topLeft: 20, bottomLeft: 20, topRight: 6, bottomRight: 6 } :
      { topLeft: 6, bottomLeft: 6, topRight: 20, bottomRight: 20 })
    .backgroundColor(this.colors.secondaryContainer)
    .opacity(0.9)
    .onClick(() => {
      if (start) {
        this.pickBatchFiles();
      } else {
        this.pickBatchFolder();
      }
    })
  }

  @Builder
  BatchPage() {
    Row({ space: 4 }) {
      this.BatchButton('Rounded.FileCopy', tr('pick_files'), true)
      this.BatchButton('Outlined.FolderOpen', tr('pick_directory'), false)
    }
    .width('100%')

    if (this.batchProgress >= 0) {
      Progress({ value: this.batchProgress * 100, total: 100, type: ProgressType.Ring })
        .width(56).height(56).color(this.colors.primary).margin(8)
    } else if (this.batchHashes.length > 0) {
      Column({ space: 8 }) {
        Row() {
          AppIcon({ name: 'Outlined.FilePresent', color: this.colors.onSurface, iconSize: 32 })
            .padding(8)
            .borderRadius(16)
            .backgroundColor(this.colors.secondaryContainer)
          Column() {
            Text(fileNameOf(this.batchUris[this.batchIndex] ?? '')).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface).maxLines(2)
            Text(this.fileSizeOf(this.batchUris[this.batchIndex] ?? '')).fontSize(13)
              .fontColor(this.colors.onSurfaceVariant)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 16 })
        }
        .width('100%')
        .padding(16)
        .borderRadius(Sh.sRadius(Sh.corner(20)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow))

        Row() {
          Column() {
            Text(tr('checksum')).fontSize(12).fontColor(this.colors.onSurfaceVariant)
            Text(this.batchHashes[this.batchIndex] ?? '').fontSize(15).fontColor(this.colors.onSurface)
              .wordBreak(WordBreak.BREAK_ALL)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurfaceVariant })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .onClick(() => this.copy(this.batchHashes[this.batchIndex] ?? ''))
        }
        .width('100%')
        .padding(12)
        .borderRadius(12)
        .border({ width: 1, color: this.colors.outline })
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
      .gesture(PanGesture({ direction: PanDirection.Horizontal }).onActionEnd((e: GestureEvent) => {
        if (e.offsetX < -40 && this.batchIndex < this.batchHashes.length - 1) {
          this.batchIndex++;
        } else if (e.offsetX > 40 && this.batchIndex > 0) {
          this.batchIndex--;
        }
      }))

      if (this.batchHashes.length > 1) {
        // PagerScrollPanel: previous / position / next
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBackIos', color: this.colors.onSecondaryContainer })
          }
          .width(44)
          .height(44)
          .enabled(this.batchIndex > 0)
          .opacity(this.batchIndex > 0 ? 1 : 0.4)
          .backgroundColor(this.colors.secondaryContainer)
          .onClick(() => {
            this.batchIndex = Math.max(0, this.batchIndex - 1);
          })

          Text(`${this.batchIndex + 1} / ${this.batchHashes.length}`).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface).margin({ left: 16, right: 16 })

          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowForwardIos', color: this.colors.onSecondaryContainer })
          }
          .width(44)
          .height(44)
          .enabled(this.batchIndex < this.batchHashes.length - 1)
          .opacity(this.batchIndex < this.batchHashes.length - 1 ? 1 : 0.4)
          .backgroundColor(this.colors.secondaryContainer)
          .onClick(() => {
            this.batchIndex = Math.min(this.batchHashes.length - 1, this.batchIndex + 1);
          })
        }
        .padding(4)
        .borderRadius(28)
        .backgroundColor(this.colors.surfaceContainerHigh)
      }

      TextInput({ text: this.batchTarget, placeholder: tr('checksum_to_compare') })
        .fontColor(this.colors.onSurface)
        .backgroundColor(this.colors.surfaceContainerHighest)
        .onChange((v: string) => {
          this.batchTarget = v;
        })
      if (this.batchTarget.length > 0) {
        this.BatchResultCard()
      }
    } else {
      this.Info(tr('pick_files_to_checksum'))
    }
  }

  build() {
    Column() {
      Column() {
        Row() {
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.ArrowBack', color: this.colors.onSurface })
          }
          .width(48)
          .height(48)
          .backgroundColor(Color.Transparent)
          .onClick(() => AppNav.back())

          Blank()
          TopAppBarEmoji()
        }
        .width('100%')
        .height(64)
        .padding({ left: 4, right: 4 })

        Row() {
          Text(tr('checksum_tools')).fontSize(28).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
          Text(`${ALGOS.length}`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onTertiary)
            .backgroundColor(this.colors.tertiary)
            .borderRadius(8)
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .margin({ left: 2, bottom: 12 })
        }
        .padding({ left: 16, right: 16 })
        .margin({ top: 20 })
        .alignSelf(ItemAlign.Start)

        Row() {
          this.Tab(0, 'Rounded.Calculate', tr('calculate'))
          this.Tab(1, 'Rounded.TextFields', tr('text_hash'))
          this.Tab(2, 'Rounded.CompareArrows', tr('compare'))
          this.Tab(3, 'Rounded.FolderMatch', tr('batch_compare'))
        }
        .width('100%')
        .margin({ top: 16 })
      }
      .width('100%')
      .padding({ top: this.statusBarHeight })
      .backgroundColor(this.colors.surfaceContainer)

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 8 }) {
            Row() {
              IconBox({ name: 'Rounded.HashTag' })
              Text(tr('algorithms')).fontSize(18).fontWeight(FontWeight.Medium)
                .fontColor(this.colors.onSurface).margin({ left: 16 })
                .layoutWeight(1)
              // DataSelector's expand arrow: one row, or three rows (column-major, like the staggered grid)
              AppIcon({ name: 'Rounded.KeyboardArrowDown', color: this.colors.onSurface })
                .rotate({ angle: this.algoExpanded ? 180 : 0 })
                .animation({ duration: motion(200) })
                .onClick(() => {
                  this.algoExpanded = !this.algoExpanded;
                })
            }
            .width('100%')

            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.algoExpanded ? [0, 1, 2] : [-1], (lane: number) => {
                  Row({ space: 8 }) {
                    ForEach(ALGOS.map((a: Algo, i: number) => i).filter((i: number) => lane < 0 || i % 3 === lane),
                      (i: number) => {
                        this.AlgoChip(i)
                      }, (i: number) => `${lane}_${ALGOS[i].title}`)
                  }
                }, (lane: number) => `lane${lane}`)
              }
              .alignItems(HorizontalAlign.Start)
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
          }
          .width('100%')
          .padding(16)
          .borderRadius(Sh.sRadius(Sh.corner(24)))
          .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
          .drawModifier(Sh.shaped(Sh.corner(24), this.colors.surfaceContainerLow))

          if (this.tab === 0) {
            this.FileCard()
            if (this.fileHash.length > 0) {
              this.HashField(tr('checksum'), false)
            } else {
              this.Info(tr('pick_file_to_checksum'))
            }
          } else if (this.tab === 1) {
            TextArea({ text: this.text, placeholder: tr('text') })
              .fontColor(this.colors.onSurface)
              .backgroundColor(this.colors.surfaceContainerHighest)
              .onChange((v: string) => {
                this.text = v;
                this.recalc();
              })
            if (this.textHash.length > 0) {
              this.HashField(tr('checksum'), true)
            } else {
              this.Info(tr('enter_text_to_checksum'))
            }
          } else if (this.tab === 3) {
            this.BatchPage()
          } else {
            this.FileCard()
            if (this.fileHash.length > 0) {
              this.HashField(tr('source_checksum'), false)
              TextInput({ text: this.compareTo, placeholder: tr('checksum_to_compare') })
                .fontColor(this.colors.onSurface)
                .backgroundColor(this.colors.surfaceContainerHighest)
                .onChange((v: string) => {
                  this.compareTo = v;
                })
              if (this.compareTo.length > 0) {
                Column() {
                  Text(this.compareTo.trim().toLowerCase() === this.fileHash ? tr('match') :
                  tr('difference')).fontSize(18).fontWeight(FontWeight.Medium)
                    .fontColor(this.colors.onSurface)
                  Text(this.compareTo.trim().toLowerCase() === this.fileHash ? tr('match_sub') :
                  tr('difference_sub')).fontSize(13).fontColor(this.colors.onSurface).opacity(0.7)
                }
                .width('100%')
                .padding(16)
                .borderRadius(20)
                .backgroundColor(this.compareTo.trim().toLowerCase() === this.fileHash ? '#FF4CAF50' :
                this.colors.errorContainer)
              }
            } else {
              this.Info(tr('pick_file_to_checksum'))
            }
          }
        }
        .padding({ left: 16, right: 16, top: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .parallelGesture(PanGesture({ direction: PanDirection.Horizontal, distance: 40 }).onActionEnd((e: GestureEvent) => {
        // HorizontalPager in the source: swipe between the four pages
        if (e.offsetX < -120) {
          this.tab = Math.min(3, this.tab + 1);
        } else if (e.offsetX > 120) {
          this.tab = Math.max(0, this.tab - 1);
        }
      }))
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.colors.surface)
  }
}
