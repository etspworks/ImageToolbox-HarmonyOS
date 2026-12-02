import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { AppIcon } from '../components/AppIcon';
import { AppSwitch } from '../components/AppSwitch';
import { AppNav } from '../common/Nav';
import { containerBorder, fabShadow } from '../common/Container';
import { AlertOverlay } from '../components/AlertOverlay';
import { SavingOverlay } from '../components/SavingOverlay';
import { IconBox } from '../components/IconBox';
import { ModalSheet } from '../components/ModalSheet';
import { DataSelector } from '../components/DataSelector';
import { ButtonGroup } from '../components/ButtonGroup';
import { PreviewItem, UrisPreview } from '../components/UrisPreview';
import { byIndex } from '../components/Shapes';
import { collapseFor, LargeTopBar } from '../components/LargeTopBar';
import { markChanged, popBackHandler, pushBackHandler } from '../common/ToolGuard';
import { showFailureToast, showSavedToast } from '../common/Toast';
import { formatDate } from '../common/Filename';
import { showConfetti } from '../common/Confetti';
import { fileNameOf, humanSize, shareUris } from '../common/ImageCore';
import {
  ARCHIVE_FORMATS, archiveBaseName, archiveFormat, ArchiveEntryInfo, ArchiveFormatInfo, ArchiveSource,
  COMPRESSION_LEVELS, CompressionMethodInfo, createArchive, ENC_NONE, ENC_PASSWORD, ENC_UNSUPPORTED,
  encryptionStatus, extractArchive, ExtractOptions, hasSupportedArchiveExtension, listEntries, SEVEN_ZIP_METHODS,
  supportsCompressionLevel, verifyPassphrase, ZIP_METHODS
} from '../common/ArchiveEngine';

import BuildProfile from 'BuildProfile';
import { runArchiveSelfTest } from '../common/ArchiveSelfTest';

// ArchivePassphraseStatus
const PS_REQUIRED = 'Required';
const PS_CHECKING = 'Checking';
const PS_VERIFIED = 'Verified';
const PS_INVALID = 'Invalid';

function readBytes(uri: string): Uint8Array {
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

function sizeOf(uri: string): number {
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const s = fs.statSync(f.fd).size;
    fs.closeSync(f);
    return s;
  } catch (e) {
    return 0;
  }
}

function exists(p: string): boolean {
  try {
    return fs.accessSync(p);
  } catch (e) {
    return false;
  }
}

// createUniqueDirectory / createUniqueFile: "name (2)", "name (3)" ...
function uniquePath(dir: string, name: string, isDir: boolean): string {
  if (!exists(`${dir}/${name}`)) {
    return `${dir}/${name}`;
  }
  const dot = isDir ? -1 : name.lastIndexOf('.');
  const base = dot > 0 ? name.substring(0, dot) : name;
  const ext = dot > 0 ? name.substring(dot) : '';
  let i = 2;
  while (exists(`${dir}/${base} (${i})${ext}`)) {
    i++;
  }
  return `${dir}/${base} (${i})${ext}`;
}

// Port of ArchiveToolsContent / ArchiveToolsControls / ArchiveToolsNoDataControls / ArchiveFilesPreview /
// ArchiveEntriesSheet / ArchivePasswordDialog / ArchiveToolsComponent.
@ComponentV2
export struct ArchiveTool {
  @Param initialUris: string[] = [];
  colors: ColorScheme = appSettings.colors;
  @Local mode: string = 'Archive';
  @Local uris: string[] = [];
  @Local format: string = 'Zip';
  @Local zipMethod: string = 'Deflate';
  @Local sevenZipMethod: string = 'Lzma2';
  @Local level: number = 1;
  @Local passphrase: string = '';
  @Local protect: boolean = false;
  @Local encStatus: Map<string, string> = new Map();
  @Local passphrases: Map<string, string> = new Map();
  @Local passStatus: Map<string, string> = new Map();
  @Local passwordRequestUri: string = '';
  @Local hidePassword: boolean = true;
  @Local createSubfolder: boolean = true;
  @Local preserveFolders: boolean = true;
  @Local skipHidden: boolean = false;
  @Local selectedEntries: string[] | undefined = undefined;
  @Local entries: ArchiveEntryInfo[] | undefined = undefined;
  @Local loadingEntries: boolean = false;
  @Local showEntries: boolean = false;
  @Local isSaving: boolean = false;
  @Local done: number = 0;
  @Local left: number = -1;
  @Local haveChanges: boolean = false;
  @Local showExit: boolean = false;
  @Local collapse: number = 0;
  @Local navBarHeight: number = 0;
  private scroller: Scroller = new Scroller();
  private cancelled: boolean = false;
  private backPushed: boolean = false;
  private backHandler: () => void = () => {
    this.showExit = !this.showExit;
  };

  aboutToAppear(): void {
    if (BuildProfile.DEBUG) {
      runArchiveSelfTest();
    }
    this.navBarHeight = AppStorage.get<number>('navBarHeight') ?? 0;
    if (this.initialUris.length > 0) {
      if (this.initialUris.every((u: string) => hasSupportedArchiveExtension(fileNameOf(u)))) {
        this.setMode('Extract');
      }
      this.setUris(this.initialUris);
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

  // registerChanges / registerChangesCleared
  setChanges(v: boolean): void {
    this.haveChanges = v;
    markChanged(v);
    if (v && !this.backPushed) {
      pushBackHandler(this.backHandler);
      this.backPushed = true;
    } else if (!v && this.backPushed) {
      popBackHandler(this.backHandler);
      this.backPushed = false;
    }
  }

  fmt(): ArchiveFormatInfo {
    return archiveFormat(this.format);
  }

  canProtect(): boolean {
    if (this.format === 'Zip') {
      return ZIP_METHODS.find((m: CompressionMethodInfo) => m.key === this.zipMethod)?.supportsEncryption ?? false;
    }
    if (this.format === 'SevenZip') {
      return SEVEN_ZIP_METHODS.find((m: CompressionMethodInfo) => m.key === this.sevenZipMethod)
        ?.supportsEncryption ?? false;
    }
    return false;
  }

  canSetLevel(): boolean {
    return supportsCompressionLevel(this.format, this.zipMethod, this.sevenZipMethod);
  }

  status(uri: string): string {
    return this.encStatus.get(uri) ?? '';
  }

  archivePass(uri: string): string {
    return this.passphrases.get(uri) ?? '';
  }

  passStat(uri: string): string {
    return this.passStatus.get(uri) ?? '';
  }

  canExtract(): boolean {
    if (this.selectedEntries !== undefined && this.selectedEntries.length === 0) {
      return false;
    }
    return this.uris.every((u: string) => {
      const s = this.status(u);
      if (s === ENC_UNSUPPORTED) {
        return false;
      }
      if (s === ENC_PASSWORD) {
        return this.uris.length === 1 ? this.archivePass(u).length > 0 : this.passStat(u) === PS_VERIFIED;
      }
      if (s === ENC_NONE) {
        return true;
      }
      return this.uris.length === 1;
    });
  }

  isActionEnabled(): boolean {
    return this.mode === 'Archive' ? (!this.protect || this.passphrase.length > 0) : this.canExtract();
  }

  clearEntries(): void {
    this.entries = undefined;
    this.loadingEntries = false;
    this.showEntries = false;
    this.selectedEntries = undefined;
  }

  setUris(newUris: string[]): void {
    const distinct = newUris.filter((u: string, i: number) => newUris.indexOf(u) === i);
    const selected = distinct.filter((u: string) => this.mode !== 'Extract' ||
    hasSupportedArchiveExtension(fileNameOf(u)));
    if (this.mode === 'Extract' && newUris.length > 0 && selected.length === 0) {
      showFailureToast(tr('select_archive_to_start'));
      return;
    }
    if (selected.length > 1 && !this.fmt().supportsMultipleFiles) {
      this.setFormat('Zip');
    }
    if (selected.join('|') !== this.uris.join('|')) {
      this.clearEntries();
    }
    this.uris = selected;
    this.setChanges(selected.length > 0);
    if (this.mode === 'Extract') {
      const pp = new Map<string, string>();
      const ps = new Map<string, string>();
      const es = new Map<string, string>();
      selected.forEach((u: string) => {
        pp.set(u, this.passphrases.get(u) ?? '');
        if (this.passStatus.has(u)) {
          ps.set(u, this.passStatus.get(u)!);
        }
        es.set(u, '');
      });
      this.passphrases = pp;
      this.passStatus = ps;
      this.encStatus = es;
      if (selected.indexOf(this.passwordRequestUri) < 0) {
        this.passwordRequestUri = '';
      }
      this.detectEncryption(selected);
    }
  }

  setMode(mode: string): void {
    if (mode === this.mode) {
      return;
    }
    this.mode = mode;
    this.uris = [];
    this.encStatus = new Map();
    this.passphrases = new Map();
    this.passStatus = new Map();
    this.passwordRequestUri = '';
    this.clearEntries();
    this.passphrase = '';
    this.protect = false;
    this.createSubfolder = true;
    this.preserveFolders = true;
    this.skipHidden = false;
    this.setChanges(false);
  }

  setFormat(key: string): void {
    if (key === this.format) {
      return;
    }
    if (!archiveFormat(key).supportsMultipleFiles && this.uris.length > 1) {
      return;
    }
    this.format = key;
    if (!this.canProtect()) {
      this.protect = false;
      this.passphrase = '';
    }
    this.setChanges(true);
  }

  async detectEncryption(list: string[]): Promise<void> {
    for (const u of list) {
      let st = '';
      try {
        st = await encryptionStatus(readBytes(u), fileNameOf(u));
      } catch (e) {
        st = '';
      }
      if (this.mode === 'Extract' && this.uris.indexOf(u) >= 0) {
        const es = new Map<string, string>(this.encStatus);
        es.set(u, st.length > 0 ? st : '?');
        this.encStatus = es;
        const ps = new Map<string, string>(this.passStatus);
        if (st === ENC_PASSWORD) {
          ps.set(u, ps.get(u) ?? PS_REQUIRED);
        } else {
          ps.delete(u);
        }
        this.passStatus = ps;
      }
    }
  }

  setArchivePassphrase(uri: string, p: string): void {
    if (this.uris.indexOf(uri) < 0 || this.archivePass(uri) === p) {
      return;
    }
    if (this.uris.length === 1) {
      this.clearEntries();
    }
    const pp = new Map<string, string>(this.passphrases);
    pp.set(uri, p);
    this.passphrases = pp;
    if (this.status(uri) === ENC_PASSWORD) {
      const ps = new Map<string, string>(this.passStatus);
      ps.set(uri, PS_REQUIRED);
      this.passStatus = ps;
    }
    this.setChanges(true);
  }

  async verifyArchivePassphrase(uri: string, p: string): Promise<void> {
    if (this.uris.indexOf(uri) < 0 || p.length === 0 || this.status(uri) !== ENC_PASSWORD) {
      return;
    }
    const pp = new Map<string, string>(this.passphrases);
    pp.set(uri, p);
    this.passphrases = pp;
    const ps = new Map<string, string>(this.passStatus);
    ps.set(uri, PS_CHECKING);
    this.passStatus = ps;
    this.setChanges(true);
    let ok = false;
    try {
      ok = await verifyPassphrase(readBytes(uri), fileNameOf(uri), p);
    } catch (e) {
      ok = false;
    }
    if (this.uris.indexOf(uri) >= 0 && this.archivePass(uri) === p) {
      const ps2 = new Map<string, string>(this.passStatus);
      ps2.set(uri, ok ? PS_VERIFIED : PS_INVALID);
      this.passStatus = ps2;
      if (ok && this.passwordRequestUri === uri) {
        this.passwordRequestUri = '';
      }
    }
  }

  openEntries(): void {
    if (this.uris.length !== 1) {
      return;
    }
    const a = this.uris[0];
    if (this.status(a) === ENC_PASSWORD && this.archivePass(a).length === 0) {
      showFailureToast(tr('archive_password_required_sub'));
      return;
    }
    this.showEntries = true;
    if (this.entries === undefined) {
      this.loadEntries(a);
    }
  }

  async loadEntries(a: string): Promise<void> {
    const pass = this.archivePass(a);
    this.loadingEntries = true;
    try {
      const list = (await listEntries(readBytes(a), fileNameOf(a), pass))
        .filter((e: ArchiveEntryInfo) => !e.isDirectory);
      if (this.uris.length === 1 && this.uris[0] === a && this.archivePass(a) === pass) {
        this.entries = list;
        this.selectedEntries = list.map((e: ArchiveEntryInfo) => e.path);
      }
    } catch (e) {
      showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
    }
    this.loadingEntries = false;
  }

  setEntrySelected(path: string, sel: boolean): void {
    if (this.entries === undefined || this.selectedEntries === undefined) {
      return;
    }
    const cur = this.selectedEntries.filter((p: string) => p !== path);
    this.selectedEntries = sel ? cur.concat([path]) : cur;
    this.setChanges(true);
  }

  setAllSelected(sel: boolean): void {
    if (this.entries === undefined) {
      return;
    }
    this.selectedEntries = sel ? this.entries.map((e: ArchiveEntryInfo) => e.path) : [];
    this.setChanges(true);
  }

  removeUri(uri: string): void {
    if (this.uris.indexOf(uri) < 0) {
      return;
    }
    this.clearEntries();
    const es = new Map<string, string>(this.encStatus);
    es.delete(uri);
    this.encStatus = es;
    const pp = new Map<string, string>(this.passphrases);
    pp.delete(uri);
    this.passphrases = pp;
    const ps = new Map<string, string>(this.passStatus);
    ps.delete(uri);
    this.passStatus = ps;
    if (this.passwordRequestUri === uri) {
      this.passwordRequestUri = '';
    }
    this.uris = this.uris.filter((u: string) => u !== uri);
    this.setChanges(this.uris.length > 0);
  }

  // rememberFilePicker: the system document picker, any file
  async pickFiles(onPicked: (list: string[]) => void, max: number = 500): Promise<void> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = max;
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (res.length > 0) {
        onPicked(res);
      }
    } catch (e) {
    }
  }

  pickForMode(): void {
    if (this.mode === 'Archive') {
      this.pickFiles((l: string[]) => {
        this.setMode('Archive');
        this.setUris(l);
      });
    } else {
      this.pickFiles((l: string[]) => {
        this.setMode('Extract');
        this.setUris(l);
      });
    }
  }

  // createTargetFilename
  targetFilename(): string {
    const f = this.fmt();
    if (f.isRaw && this.uris.length === 1) {
      return `${fileNameOf(this.uris[0])}.${f.extension}`;
    }
    const count = this.uris.length > 1 ? `(${this.uris.length})` : '';
    return `${f.title}${count}_${formatDate('yyyy-MM-dd_HH-mm-ss')}.${f.extension}`;
  }

  async buildArchive(): Promise<Uint8Array> {
    this.done = 0;
    this.left = this.uris.length;
    const used = new Set<string>();
    const sources: ArchiveSource[] = this.uris.map((u: string) => {
      let name = fileNameOf(u);
      if (used.has(name.toLowerCase())) {
        const dot = name.lastIndexOf('.');
        const base = dot > 0 ? name.substring(0, dot) : name;
        const ext = dot > 0 ? name.substring(dot) : '';
        let i = 2;
        while (used.has(`${base} (${i})${ext}`.toLowerCase())) {
          i++;
        }
        name = `${base} (${i})${ext}`;
      }
      used.add(name.toLowerCase());
      return new ArchiveSource(name, readBytes(u));
    });
    return createArchive(sources, this.format, this.zipMethod, this.sevenZipMethod, COMPRESSION_LEVELS[this.level],
      this.protect ? this.passphrase : '', () => {
        this.done++;
      }, () => this.cancelled);
  }

  async startArchiving(): Promise<void> {
    let target = '';
    try {
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [this.targetFilename()];
      const res = await new picker.DocumentViewPicker(this.ctx()).save(opts);
      if (res.length === 0) {
        return;
      }
      target = res[0];
    } catch (e) {
      return;
    }
    this.cancelled = false;
    this.isSaving = true;
    try {
      const data = await this.buildArchive();
      if (this.cancelled) {
        return;
      }
      const f = fs.openSync(target, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
      } finally {
        fs.closeSync(f);
      }
      appSettings.registerSuccessfulSave(data.byteLength, this.fmt().extension);
      this.setChanges(false);
      showSavedToast(tr('saved_to_without_filename', ''));
    } catch (e) {
      if (!this.cancelled) {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
      }
    } finally {
      this.isSaving = false;
    }
  }

  async shareArchive(): Promise<void> {
    this.cancelled = false;
    this.isSaving = true;
    try {
      const data = await this.buildArchive();
      if (this.cancelled) {
        return;
      }
      const dir = `${this.ctx().cacheDir}/out`;
      if (!exists(dir)) {
        fs.mkdirSync(dir);
      }
      const path = `${dir}/${this.targetFilename()}`;
      const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
      fs.closeSync(f);
      this.isSaving = false;
      await shareUris(this.ctx(), [fileUri.getUriFromPath(path)], this.fmt().mimeType);
      showConfetti();
    } catch (e) {
      if (!this.cancelled) {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
      }
    } finally {
      this.isSaving = false;
    }
  }

  options(): ExtractOptions {
    const o = new ExtractOptions();
    o.createSubfolder = this.createSubfolder;
    o.preserveDirectoryStructure = this.preserveFolders;
    o.skipHiddenFiles = this.skipHidden;
    o.selectedEntries = this.selectedEntries;
    return o;
  }

  // extract(): into the picked folder (a unique sub folder named after the archive when createSubfolder)
  async extractTo(dir: string): Promise<string[]> {
    const written: string[] = [];
    this.done = 0;
    this.left = this.uris.length;
    for (const a of this.uris) {
      const name = fileNameOf(a);
      const out = this.createSubfolder ? uniquePath(dir, archiveBaseName(name), true) : dir;
      if (this.createSubfolder) {
        fs.mkdirSync(out);
      }
      const created: string[] = [];
      try {
        await extractArchive(readBytes(a), name, this.archivePass(a), this.options(),
          (segments: string[], isDir: boolean, data: Uint8Array) => {
            let parent = out;
            const dirs = isDir ? segments : segments.slice(0, segments.length - 1);
            if (isDir && !this.preserveFolders) {
              return;
            }
            for (const s of dirs) {
              parent = `${parent}/${s}`;
              if (!exists(parent)) {
                fs.mkdirSync(parent);
                created.push(parent);
              }
            }
            if (!isDir) {
              const p = uniquePath(parent, segments[segments.length - 1], false);
              const f = fs.openSync(p, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
              fs.writeSync(f.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
              fs.closeSync(f);
              created.push(p);
              written.push(p);
            }
          }, () => this.cancelled);
      } catch (e) {
        // the source deletes what it made
        if (this.createSubfolder) {
          try {
            fs.rmdirSync(out);
          } catch (e2) {
          }
        } else {
          for (let i = created.length - 1; i >= 0; i--) {
            try {
              if (fs.statSync(created[i]).isDirectory()) {
                fs.rmdirSync(created[i]);
              } else {
                fs.unlinkSync(created[i]);
              }
            } catch (e2) {
            }
          }
        }
        throw e as Error;
      }
      this.done++;
    }
    return written;
  }

  async startExtraction(): Promise<void> {
    let folder = '';
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.selectMode = picker.DocumentSelectMode.FOLDER;
      const res = await new picker.DocumentViewPicker(this.ctx()).select(opts);
      if (res.length === 0) {
        return;
      }
      folder = res[0];
    } catch (e) {
      return;
    }
    this.cancelled = false;
    this.isSaving = true;
    try {
      await this.extractTo(new fileUri.FileUri(folder).path);
      if (!this.cancelled) {
        this.setChanges(false);
        showSavedToast(tr('saved_to_without_filename', ''));
      }
    } catch (e) {
      if (!this.cancelled) {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
      }
    } finally {
      this.isSaving = false;
    }
  }

  async shareExtracted(): Promise<void> {
    this.cancelled = false;
    this.isSaving = true;
    try {
      const dir = `${this.ctx().cacheDir}/cache`;
      if (!exists(dir)) {
        fs.mkdirSync(dir);
      }
      const tmp = `${dir}/${Math.floor(Math.random() * 1e9)}`;
      fs.mkdirSync(tmp);
      const files = await this.extractTo(tmp);
      if (files.length === 0) {
        throw new Error('Archive contains no shareable files');
      }
      this.isSaving = false;
      await shareUris(this.ctx(), files.map((p: string) => fileUri.getUriFromPath(p)), '*/*');
      showConfetti();
    } catch (e) {
      if (!this.cancelled) {
        showFailureToast(tr('smth_went_wrong', (e as Error).message ?? ''));
      }
    } finally {
      this.isSaving = false;
    }
  }

  // ---------------------------------------------------------------- UI

  @Builder
  Pref(icon: string, title: () => string, subtitle: () => string, endIcon: string,
    radius: BorderRadiuses | number, enabled: () => boolean, action: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title()).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        if (subtitle().length > 0) {
          Text(subtitle()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      if (endIcon.length > 0) {
        AppIcon({ name: endIcon, color: this.colors.onSurface })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .opacity(enabled() ? 1 : 0.5)
    .onClick(() => {
      if (enabled()) {
        action();
      }
    })
  }

  // PreferenceRowSwitch
  @Builder
  SwitchRow(icon: string, title: string, subtitle: () => string, on: () => boolean, enabled: () => boolean,
    radius: BorderRadiuses | number, toggle: () => void) {
    Row() {
      IconBox({ name: icon })
      Column() {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.colors.onSurface)
        Text(subtitle()).fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 16, right: 8 })

      AppSwitch({
        checked: on(), isEnabled: enabled(), interactive: enabled(), onChange: () => toggle()
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(radius)
    .border(containerBorder(this.colors))
    .backgroundColor(this.colors.surfaceContainerLow)
    .opacity(enabled() ? 1 : 0.5)
    .onClick(() => {
      if (enabled()) {
        toggle();
      }
    })
  }

  // RoundedTextField (password) in a surface container
  @Builder
  PasswordField(value: () => string, onChange: (v: string) => void) {
    Column() {
      Row() {
        AppIcon({ name: 'Rounded.Password', color: this.colors.onSurfaceVariant })
        Column() {
          if (value().length > 0) {
            Text(tr('password')).fontSize(12).fontColor(this.colors.primary)
          }
          TextInput({ text: value(), placeholder: tr('password') })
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
        .margin({ left: 12 })
      }
      .width('100%')
      .height(56)
      .padding({ left: 12, right: 12 })
      .borderRadius(16)
      .border({ width: 1, color: this.colors.outline })
    }
    .width('100%')
    .padding(8)
    .borderRadius(16)
    .backgroundColor(this.colors.surface)
  }

  @Builder
  NoData() {
    Column({ space: 12 }) {
      this.Pref('Outlined.FolderZip', () => tr('archive'), () => tr('archive_sub'), '', 20, () => true, () => {
        this.setMode('Archive');
        this.pickForMode();
      })
      this.Pref('Outlined.Unarchive', () => tr('extract'), () => tr('extract_sub'), '', 20, () => true, () => {
        this.setMode('Extract');
        this.pickForMode();
      })
    }
    .width('100%')
    .padding(12)
  }

  formatsShown(): ArchiveFormatInfo[] {
    return ARCHIVE_FORMATS.filter((f: ArchiveFormatInfo) => f.supportsMultipleFiles || this.uris.length <= 1);
  }

  previewItems(list: string[]): PreviewItem[] {
    return list.map((u: string) => new PreviewItem(undefined, u, fileNameOf(u)));
  }

  @Builder
  ArchiveControls() {
    Column({ space: 4 }) {
      DataSelector({
        title: tr('archive_format'),
        icon: 'Outlined.FolderZip',
        entries: this.formatsShown().map((f: ArchiveFormatInfo) => f.title),
        selected: this.formatsShown().findIndex((f: ArchiveFormatInfo) => f.key === this.format),
        spanCount: 2,
        initialExpanded: true,
        behaveAsContainer: true,
        badge: `${this.formatsShown().length}`,
        radius: { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 },
        onSelect: (i: number) => this.setFormat(this.formatsShown()[i].key)
      })
      if (this.format === 'Zip') {
        DataSelector({
          title: tr('compression_type'),
          icon: 'TwoTone.FolderZip',
          entries: ZIP_METHODS.map((m: CompressionMethodInfo) => m.title),
          selected: ZIP_METHODS.findIndex((m: CompressionMethodInfo) => m.key === this.zipMethod),
          behaveAsContainer: true,
          radius: 4,
          onSelect: (i: number) => {
            if (ZIP_METHODS[i].key !== this.zipMethod) {
              this.zipMethod = ZIP_METHODS[i].key;
              if (!this.canProtect()) {
                this.protect = false;
                this.passphrase = '';
              }
              this.setChanges(true);
            }
          }
        })
      } else if (this.format === 'SevenZip') {
        DataSelector({
          title: tr('compression_type'),
          icon: 'TwoTone.FolderZip',
          entries: SEVEN_ZIP_METHODS.map((m: CompressionMethodInfo) => m.title),
          selected: SEVEN_ZIP_METHODS.findIndex((m: CompressionMethodInfo) => m.key === this.sevenZipMethod),
          behaveAsContainer: true,
          radius: 4,
          onSelect: (i: number) => {
            if (SEVEN_ZIP_METHODS[i].key !== this.sevenZipMethod) {
              this.sevenZipMethod = SEVEN_ZIP_METHODS[i].key;
              if (!this.canProtect()) {
                this.protect = false;
                this.passphrase = '';
              }
              this.setChanges(true);
            }
          }
        })
      }
      if (this.canSetLevel()) {
        Column() {
          ButtonGroup({
            title: tr('compression_level'),
            entries: [tr('fast'), tr('normal'), tr('best')],
            selected: this.level,
            scrollable: false,
            onSelect: (i: number) => {
              this.level = i;
              this.setChanges(true);
            }
          })
        }
        .width('100%')
        .padding(4)
        .borderRadius(4)
        .border(containerBorder(this.colors))
        .backgroundColor(this.colors.surfaceContainerLow)
      }
      Column() {
        this.SwitchRow('Outlined.KeyVariant', tr('protect_archive_with_password'), () =>
        this.canProtect() ? tr('protect_archive_with_password_sub') :
          (this.fmt().supportsEncryption ? tr('archive_password_method_not_supported') :
          tr('archive_password_supported_formats')), () => this.protect, () => this.canProtect(), 0, () => {
            this.protect = !this.protect && this.canProtect();
            if (!this.protect) {
              this.passphrase = '';
            }
            this.setChanges(true);
          })
        if (this.protect) {
          Column() {
            this.PasswordField(() => this.passphrase, (v: string) => {
              this.passphrase = v;
              this.setChanges(true);
            })
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 0, bottom: 16 })
        }
      }
      .width('100%')
      .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 })
      .backgroundColor(this.colors.surfaceContainerLow)
      .clip(true)

      Column() {
        UrisPreview({
          items: this.previewItems(this.uris),
          addable: true,
          removable: true,
          addIcon: 'Rounded.NoteAdd',
          onAdd: () => {
            this.pickFiles((l: string[]) => this.setUris(this.uris.concat(l)));
          },
          onRemove: (i: number) => this.removeUri(this.uris[i])
        })
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
  }

  // ArchiveFilesPreview: password-protected archives first
  previewUris(): string[] {
    return this.uris.slice().sort((a: string, b: string) =>
    (this.status(a) === ENC_PASSWORD ? 0 : 1) - (this.status(b) === ENC_PASSWORD ? 0 : 1));
  }

  tileIcon(u: string): string {
    const s = this.status(u);
    const p = this.passStat(u);
    if (s === ENC_UNSUPPORTED) {
      return 'Outlined.WarningAmber';
    }
    if (p === PS_VERIFIED) {
      return 'Rounded.LockOpen';
    }
    if (p === PS_INVALID) {
      return 'Outlined.WarningAmber';
    }
    if (s === ENC_PASSWORD) {
      return 'Rounded.Lock';
    }
    return 'Outlined.Archive';
  }

  tileColor(u: string): string {
    const s = this.status(u);
    const p = this.passStat(u);
    if (s === ENC_UNSUPPORTED) {
      return this.colors.errorContainer;
    }
    if (p === PS_VERIFIED) {
      return this.colors.primaryContainer;
    }
    if (p === PS_CHECKING) {
      return this.colors.tertiaryContainer;
    }
    if (s === ENC_PASSWORD) {
      return this.colors.errorContainer;
    }
    return this.colors.surfaceContainerHighest;
  }

  tileContent(u: string): string {
    const s = this.status(u);
    const p = this.passStat(u);
    if (s === ENC_UNSUPPORTED) {
      return this.colors.onErrorContainer;
    }
    if (p === PS_VERIFIED) {
      return this.colors.onPrimaryContainer;
    }
    if (p === PS_CHECKING) {
      return this.colors.onTertiaryContainer;
    }
    if (s === ENC_PASSWORD) {
      return this.colors.onErrorContainer;
    }
    return this.colors.onSurface;
  }

  @Builder
  FilesPreview() {
    UrisPreview({
      items: this.previewItems(this.previewUris()),
      addable: true,
      removable: true,
      addIcon: 'Rounded.NoteAdd',
      showChecker: false,
      tileIcons: this.previewUris().map((u: string) => this.tileIcon(u)),
      tileColors: this.previewUris().map((u: string) => this.tileColor(u)),
      tileContentColors: this.previewUris().map((u: string) => this.tileContent(u)),
      onAdd: () => {
        this.pickFiles((l: string[]) => this.setUris(this.uris.concat(l)));
      },
      onRemove: (i: number) => this.removeUri(this.previewUris()[i]),
      onOpen: (i: number) => {
        const u = this.previewUris()[i];
        const s = this.status(u);
        if (s === ENC_PASSWORD) {
          if (this.passStat(u) !== PS_CHECKING) {
            this.hidePassword = true;
            this.passwordRequestUri = u;
          }
        } else if (s === ENC_UNSUPPORTED) {
          showFailureToast(tr('unsupported_archive_encryption'));
        }
      }
    })
  }

  @Builder
  ExtractControls() {
    Column() {
      if (this.uris.length === 1) {
        this.Pref('Rounded.FileOpen', () => fileNameOf(this.uris[0]), () => humanSize(sizeOf(this.uris[0])),
          'Rounded.MiniEdit', (this.status(this.uris[0]) === ENC_PASSWORD ||
            this.status(this.uris[0]) === ENC_UNSUPPORTED) ? { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 } :
            20, () => true, () => {
            this.pickFiles((l: string[]) => this.setUris([l[0]]), 1);
          })
        if (this.status(this.uris[0]) === ENC_PASSWORD) {
          Column() {
            Row() {
              IconBox({ name: 'Outlined.KeyVariant' })
              Column() {
                Text(tr('encrypted_file_detected')).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface)
                Text(tr('archive_password_required_sub')).fontSize(12).fontColor(this.colors.onSurface)
                  .opacity(0.5).margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 16 })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 16, bottom: 8 })

            Column() {
              this.PasswordField(() => this.archivePass(this.uris[0]), (v: string) => {
                this.setArchivePassphrase(this.uris[0], v);
              })
            }
            .width('100%')
            .padding({ left: 8, right: 8, bottom: 8 })
          }
          .width('100%')
          .margin({ top: 4 })
          .borderRadius({ topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 })
          .border(containerBorder(this.colors))
          .backgroundColor(this.colors.surfaceContainerLow)
        }
        if (this.status(this.uris[0]) === ENC_UNSUPPORTED) {
          Column() {
            this.Pref('Outlined.KeyVariant', () => tr('unsupported_archive_encryption'),
              () => tr('unsupported_archive_encryption_sub'), '',
              { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 }, () => true, () => {
              })
          }
          .margin({ top: 4 })
        }
        Column() {
          this.Pref('Outlined.FolderZip', () => tr('archive_contents'), () => this.loadingEntries ? tr('loading') :
            (this.entries !== undefined ? tr('archive_files_selected',
              `${this.entries.filter((e: ArchiveEntryInfo) => (this.selectedEntries ?? []).indexOf(e.path) >= 0)
                .length}`, `${this.entries.length}`) : tr('archive_contents_sub')), 'Rounded.MiniEdit', 20,
            () => this.status(this.uris[0]).length > 0 && this.status(this.uris[0]) !== ENC_UNSUPPORTED,
            () => this.openEntries())
        }
        .margin({ top: 16 })
      }
      Column({ space: 4 }) {
        this.SwitchRow('Outlined.CreateNewFolder', tr('extract_to_subfolder'), () => tr('extract_to_subfolder_sub'),
          () => this.createSubfolder, () => true, { topLeft: 20, topRight: 20, bottomLeft: 4, bottomRight: 4 },
          () => {
            this.createSubfolder = !this.createSubfolder;
            this.setChanges(true);
          })
        this.SwitchRow('Outlined.FolderOpen', tr('preserve_archive_folders'),
          () => tr('preserve_archive_folders_sub'), () => this.preserveFolders, () => true, 4, () => {
          this.preserveFolders = !this.preserveFolders;
          this.setChanges(true);
        })
        this.SwitchRow('Outlined.VisibilityOff', tr('skip_hidden_archive_files'),
          () => tr('skip_hidden_archive_files_sub'), () => this.skipHidden, () => true,
          { topLeft: 4, topRight: 4, bottomLeft: 20, bottomRight: 20 }, () => {
          this.skipHidden = !this.skipHidden;
          this.setChanges(true);
        })
      }
      .margin({ top: 16 })
    }
    .width('100%')
  }

  @Builder
  BottomBar() {
    Row() {
      if (this.uris.length === 0) {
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
        .onClick(() => this.pickForMode())
      } else {
        // ShareButton (no copy / edit: shares directly)
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Rounded.Share', color: this.colors.onSurface })
        }
        .width(48)
        .height(48)
        .enabled(this.isActionEnabled())
        .opacity(this.isActionEnabled() ? 1 : 0.38)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('share'))
        .onClick(() => {
          if (this.mode === 'Archive') {
            this.shareArchive();
          } else {
            this.shareExtracted();
          }
        })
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
        .onClick(() => this.pickForMode())

        Row() {
          AppIcon({
            name: this.mode === 'Archive' ? 'Rounded.FolderZip' : 'Rounded.Unarchive',
            color: this.isActionEnabled() ? this.colors.onPrimaryContainer : this.colors.outline
          })
          Text(this.mode === 'Archive' ? tr('archive') : tr('extract'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.isActionEnabled() ? this.colors.onPrimaryContainer : this.colors.outline)
            .margin({ left: 16 })
        }
        .height(56)
        .padding({ left: 20, right: 24 })
        .borderRadius(16)
        .backgroundColor(this.isActionEnabled() ? this.colors.primaryContainer : this.colors.surfaceContainerHighest)
        .shadow(fabShadow())
        .onClick(() => {
          if (!this.isActionEnabled()) {
            return;
          }
          if (this.mode === 'Archive') {
            this.startArchiving();
          } else {
            this.startExtraction();
          }
        })
      }
    }
    .width('100%')
    .height(80 + this.navBarHeight)
    .padding({ left: 8, right: 16, bottom: this.navBarHeight })
    .justifyContent(this.uris.length === 0 ? FlexAlign.Center : FlexAlign.Start)
    .backgroundColor(this.colors.surfaceContainer)
  }

  // ArchiveEntriesSheet
  @Builder
  EntriesContent() {
    Column() {
      if (this.loadingEntries) {
        LoadingProgress().width(48).height(48).color(this.colors.primary)
      } else if (this.entries === undefined) {
        Column({ space: 12 }) {
          Text(tr('archive_contents_load_failed')).fontColor(this.colors.onSurface)
          Row() {
            AppIcon({ name: 'Rounded.Refresh', color: this.colors.onPrimary })
            Text(tr('refresh')).fontColor(this.colors.onPrimary).margin({ left: 8 })
          }
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .borderRadius(20)
          .backgroundColor(this.colors.primary)
          .onClick(() => {
            if (this.uris.length === 1) {
              this.loadEntries(this.uris[0]);
            }
          })
        }
      } else if (this.entries.length === 0) {
        Text(tr('archive_contains_no_files')).fontColor(this.colors.onSurface)
      } else {
        Column({ space: 4 }) {
          ForEach(this.entries, (e: ArchiveEntryInfo, i: number) => {
            Row() {
              Column() {
                Text(e.path.substring(e.path.lastIndexOf('/') + 1)).fontSize(16).fontWeight(FontWeight.Medium)
                  .fontColor(this.colors.onSurface)
                Text((e.path.lastIndexOf('/') > 0 ? [e.path.substring(0, e.path.lastIndexOf('/')), humanSize(e.size)] :
                  [humanSize(e.size)]).join(' • '))
                  .fontSize(12).fontColor(this.colors.onSurface).opacity(0.5).margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Checkbox()
                .select((this.selectedEntries ?? []).indexOf(e.path) >= 0)
                .selectedColor(this.colors.primary)
                .hitTestBehavior(HitTestMode.None)
            }
            .width('100%')
            .padding(16)
            .borderRadius(byIndex(i, this.entries!.length))
            .backgroundColor(this.colors.surfaceContainer)
            .onClick(() => this.setEntrySelected(e.path, (this.selectedEntries ?? []).indexOf(e.path) < 0))
          }, (e: ArchiveEntryInfo) => `${e.path}_${(this.selectedEntries ?? []).indexOf(e.path) >= 0}`)
        }
        .width('100%')
        .padding(16)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 160 })
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  EntriesHeader() {
    Row() {
      if (this.entries !== undefined && this.entries.length > 0 &&
        (this.selectedEntries ?? []).length !== this.entries.length) {
        Button({ type: ButtonType.Circle }) {
          AppIcon({ name: 'Outlined.SelectAll', color: this.colors.onSurface })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tr('select_all'))
        .onClick(() => this.setAllSelected(true))
      }
      if ((this.selectedEntries ?? []).length > 0) {
        Row() {
          Text(`${(this.selectedEntries ?? []).length}`).fontSize(20).fontWeight(FontWeight.Medium)
            .fontColor(this.colors.onSurface).margin({ left: 20 })
          Button({ type: ButtonType.Circle }) {
            AppIcon({ name: 'Rounded.Close', color: this.colors.onSurface })
          }
          .width(40)
          .height(40)
          .backgroundColor(Color.Transparent)
          .accessibilityText(tr('deselect_all'))
          .onClick(() => this.setAllSelected(false))
        }
        .margin(8)
        .borderRadius(24)
        .backgroundColor(this.colors.surfaceContainerHighest)
      }
    }
    .constraintSize({ minHeight: 64 })
  }

  // ArchivePasswordDialog
  @Builder
  PasswordDialogContent() {
    Column() {
      Row() {
        AppIcon({ name: 'Rounded.Password', color: this.colors.onSurfaceVariant })
        TextInput({ text: this.archivePass(this.passwordRequestUri), placeholder: tr('password') })
          .type(this.hidePassword ? InputType.Password : InputType.Normal)
          .showPasswordIcon(false)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .enabled(this.passStat(this.passwordRequestUri) !== PS_CHECKING)
          .backgroundColor(Color.Transparent)
          .fontColor(this.colors.onSurface)
          .onChange((v: string) => this.setArchivePassphrase(this.passwordRequestUri, v))
        if (this.passStat(this.passwordRequestUri) === PS_CHECKING) {
          LoadingProgress().width(24).height(24).color(this.colors.primary)
        }
        Button({ type: ButtonType.Circle }) {
          AppIcon({
            name: this.hidePassword ? 'Outlined.VisibilityOff' : 'Outlined.Visibility',
            color: this.colors.onSurfaceVariant
          })
        }
        .width(40)
        .height(40)
        .backgroundColor(Color.Transparent)
        .onClick(() => {
          this.hidePassword = !this.hidePassword;
        })
      }
      .width('100%')
      .height(56)
      .padding({ left: 12, right: 4 })
      .borderRadius(16)
      .border({
        width: 1,
        color: this.passStat(this.passwordRequestUri) === PS_INVALID ? this.colors.error : this.colors.outline
      })

      if (this.passStat(this.passwordRequestUri) === PS_INVALID) {
        Text(tr('invalid_password_or_not_encrypted'))
          .fontSize(12)
          .fontColor(this.colors.error)
          .width('100%')
          .padding({ left: 16, top: 4 })
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(16)
    .backgroundColor(this.colors.surfaceContainer)
  }

  build() {
    Stack() {
      Column() {
        LargeTopBar({
          title: tr('archive_tools'),
          collapse: this.collapse,
          onBack: () => {
            if (this.haveChanges) {
              this.showExit = true;
            } else {
              AppNav.forceBack();
            }
          }
        })

        Scroll(this.scroller) {
          Column() {
            if (this.uris.length === 0) {
              this.NoData()
            } else {
              Column() {
                if (this.mode === 'Extract' && this.uris.length > 1) {
                  this.FilesPreview()
                  Column().height(16)
                }
                if (this.mode === 'Archive') {
                  this.ArchiveControls()
                } else {
                  this.ExtractControls()
                }
              }
              .width('100%')
              .padding({ left: 20, right: 20, top: 20 })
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

      if (this.showEntries) {
        ModalSheet({
          confirmText: tr('close'),
          confirmPrimary: true,
          onConfirm: () => {
            this.showEntries = false;
          },
          onDismiss: () => {
            this.showEntries = false;
          },
          content: () => {
            this.EntriesContent()
          },
          leading: () => {
            this.EntriesHeader()
          }
        })
      }
      if (this.passwordRequestUri.length > 0) {
        AlertOverlay({
          icon: 'Rounded.Lock',
          title: fileNameOf(this.passwordRequestUri),
          confirmText: tr('unlock'),
          dismissText: tr('close'),
          onConfirm: () => {
            const p = this.archivePass(this.passwordRequestUri);
            if (p.length > 0 && this.passStat(this.passwordRequestUri) !== PS_CHECKING) {
              this.verifyArchivePassphrase(this.passwordRequestUri, p);
            }
          },
          onDismiss: () => {
            this.passwordRequestUri = '';
          },
          onDismissButton: () => {
            this.passwordRequestUri = '';
          },
          content: () => {
            this.PasswordDialogContent()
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
          done: this.done,
          total: this.left > 0 ? this.left : 0,
          onCancel: () => {
            this.cancelled = true;
            this.isSaving = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
