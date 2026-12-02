// Audio Cover Extractor (39): port of feature/audio-cover-extractor - AudioCoverExtractorContent,
// AudioCoverExtractorComponent and AndroidAudioCoverRetriever.
// The cover is read with the media AVMetadataExtractor (embedded picture = fetchAlbumCover), else a frame of the
// file (frameAtTime = AVImageGenerator, for files with video), and cached as "<audio name>.png" (PNG lossless) like
// the source. The tiles show the cover, or the Album icon on the error colour (50 %) while it loads / when there
// is none. Save / share / edit encode every found cover in the chosen format and quality.
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { media } from '@kit.MediaKit';
import { appSettings } from '../common/Settings';
import { tr } from '../common/Strings';
import { ColorScheme, hexAlpha } from '../common/Theme';
import { encode, encodeFormat, fileNameOf, FORMATS, ImageFormatInfo, shareUris } from '../common/ImageCore';
import { constructImageFilename, SaveTarget } from '../common/Filename';
import { showFailureToast } from '../common/Toast';
import { FormatSelector } from '../components/FormatSelector';
import { QualitySelector } from '../components/PresetSelector';
import { ImagePager, PreviewItem, UrisPreview } from '../components/UrisPreview';
import { PdfScaffold } from './pdf/PdfScaffold';
import { uriOfPath } from '../common/PdfOps';

const AUDIO_FILTER = 'Audio|.mp3,.m4a,.aac,.flac,.ogg,.oga,.opus,.wav,.wma,.amr,.ape,.mka,.mp4,.3gp,.mid,.midi';

@ObservedV2
class AudioWithCover {
  audioUri: string = '';
  @Trace imageCoverUri: string = '';
  @Trace isLoading: boolean = true;

  constructor(audioUri: string, imageCoverUri: string, isLoading: boolean) {
    this.audioUri = audioUri;
    this.imageCoverUri = imageCoverUri;
    this.isLoading = isLoading;
  }
}

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function baseName(uri: string): string {
  const n = fileNameOf(uri);
  const dot = n.lastIndexOf('.');
  return dot > 0 ? n.substring(0, dot) : n;
}

// embeddedPicture ?: frameAtTime
async function readCoverPicture(fd: number, size: number): Promise<image.PixelMap | undefined> {
  try {
    const ex = await media.createAVMetadataExtractor();
    try {
      ex.fdSrc = { fd: fd, offset: 0, length: size };
      return await ex.fetchAlbumCover();
    } finally {
      await ex.release();
    }
  } catch (e) {
  }
  try {
    const gen = await media.createAVImageGenerator();
    try {
      gen.fdSrc = { fd: fd, offset: 0, length: size };
      return await gen.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC, {});
    } finally {
      gen.release();
    }
  } catch (e) {
  }
  return undefined;
}

// AndroidAudioCoverRetriever.loadCover: the cached "<name>.png" path, '' = no cover
async function loadCover(audioUri: string): Promise<string> {
  let pm: image.PixelMap | undefined = undefined;
  try {
    const f = fs.openSync(audioUri, fs.OpenMode.READ_ONLY);
    try {
      pm = await readCoverPicture(f.fd, fs.statSync(f.fd).size);
    } finally {
      fs.closeSync(f);
    }
  } catch (e) {
  }
  if (!pm) {
    return '';
  }
  try {
    const data = await encode(pm, 'image/png', 100);
    pm.release();
    const dir = `${ctx().cacheDir}/covers`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
    const name = baseName(audioUri);
    const path = `${dir}/${name.length > 0 ? name : `AUDIO_${Date.now()}`}.png`;
    const out = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(out.fd, data);
    fs.closeSync(out);
    return path;
  } catch (e) {
    return '';
  }
}

@ComponentV2
export struct AudioCoverTool {
  @Param initialUris: string[] = [];
  @Local covers: AudioWithCover[] = [];
  @Local format: ImageFormatInfo = FORMATS[1];
  @Local quality: number = 100;
  @Local progressDone: number = 0;
  @Local progressTotal: number = 0;
  @Local pagerAt: number = -1;
  colors: ColorScheme = appSettings.colors;
  private cancelled: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void {
    if (this.initialUris.length > 0) {
      setTimeout(() => this.updateCovers(this.initialUris), 50);
      setTimeout(() => {
        if (this.covers.length === 0) {
          showFailureToast(tr('no_covers_found'));
        }
      }, 550);
    }
  }

  async pickAudio(): Promise<string[]> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 100;
      opts.fileSuffixFilters = [AUDIO_FILTER];
      return await new picker.DocumentViewPicker(ctx()).select(opts);
    } catch (e) {
      return [];
    }
  }

  async pick(): Promise<void> {
    const l = await this.pickAudio();
    if (l.length > 0) {
      this.updateCovers(l);
    }
  }

  async pickMore(): Promise<void> {
    const l = await this.pickAudio();
    if (l.length > 0) {
      this.addCovers(l);
    }
  }

  distinct(l: string[]): string[] {
    return l.filter((u: string, i: number) => l.indexOf(u) === i);
  }

  load(list: AudioWithCover[], gen: number): void {
    list.forEach((c: AudioWithCover) => {
      loadCover(c.audioUri).then((path: string) => {
        if (gen !== this.generation) {
          return;
        }
        // the cached cover's path ('' = none)
        c.imageCoverUri = path;
        c.isLoading = false;
      });
    });
  }

  updateCovers(uris: string[]): void {
    const gen = ++this.generation;
    this.covers = this.distinct(uris).map((u: string) => new AudioWithCover(u, '', true));
    this.load(this.covers, gen);
  }

  addCovers(uris: string[]): void {
    const added = this.distinct(uris).filter((u: string) =>
    this.covers.findIndex((c: AudioWithCover) => c.audioUri === u) < 0)
      .map((u: string) => new AudioWithCover(u, '', true));
    this.covers = this.covers.concat(added);
    this.load(added, this.generation);
  }

  removeCover(i: number): void {
    this.covers = this.covers.filter((_c: AudioWithCover, k: number) => k !== i);
  }

  canSave(): boolean {
    return this.covers.length > 0 && this.covers.every((c: AudioWithCover) => !c.isLoading);
  }

  // save / cacheImages: every found cover in the chosen format (the names follow the filename settings, from the
  // cached "<audio name>.png")
  async produce(): Promise<string[]> {
    this.cancelled = false;
    const targets = this.covers.filter((c: AudioWithCover) => c.imageCoverUri.length > 0)
      .map((c: AudioWithCover) => c.imageCoverUri);
    this.progressDone = 0;
    this.progressTotal = targets.length;
    const dir = `${ctx().cacheDir}/out`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
    const out: string[] = [];
    for (let i = 0; i < targets.length; i++) {
      if (this.cancelled) {
        return [];
      }
      try {
        const src = image.createImageSource(targets[i]);
        const pm = await src.createPixelMap();
        await src.release();
        const info = await pm.getImageInfo();
        const data = await encodeFormat(pm, this.format, this.quality);
        pm.release();
        const t = SaveTarget.of(uriOfPath(targets[i]),info.size.width, info.size.height, this.format.ext, i + 1);
        t.data = new Uint8Array(data);
        const path = `${dir}/${constructImageFilename(t)}`;
        const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(f.fd, data);
        fs.closeSync(f);
        out.push(path);
      } catch (e) {
      }
      this.progressDone = i + 1;
    }
    return out;
  }

  items(): PreviewItem[] {
    return this.covers.map((c: AudioWithCover) =>
    new PreviewItem(undefined, c.imageCoverUri.length > 0 ? uriOfPath(c.imageCoverUri) : c.audioUri,
      fileNameOf(c.audioUri)));
  }

  @Builder
  Preview() {
    Column() {
      UrisPreview({
        items: this.items(),
        addable: true,
        removable: true,
        addIcon: 'Rounded.NoteAdd',
        showChecker: false,
        scrimForErrors: false,
        tileIcons: this.covers.map((c: AudioWithCover) => c.imageCoverUri.length > 0 ? '' : 'Rounded.Album'),
        tileColors: this.covers.map(() =>
        hexAlpha(appSettings.isDark() ? this.colors.errorContainer : this.colors.error, 0.5)),
        tileContentColors: this.covers.map(() =>
        hexAlpha(appSettings.isDark() ? this.colors.onErrorContainer : this.colors.onError, 0.5)),
        tileLoading: this.covers.map((c: AudioWithCover) => c.isLoading),
        onAdd: () => {
          this.pickMore();
        },
        onRemove: (i: number) => this.removeCover(i),
        onOpen: (i: number) => {
          this.pagerAt = i;
        }
      })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 20 })
  }

  @Builder
  Controls() {
    FormatSelector({
      formats: FORMATS,
      selected: this.format,
      onSelect: (f: ImageFormatInfo) => {
        this.format = f;
      }
    })
    if (this.format.canChangeQuality) {
      QualitySelector({
        value: this.quality,
        onValueChange: (v: number) => {
          this.quality = Math.round(v);
        }
      })
    }
  }

  build() {
    Stack() {
      PdfScaffold({
        title: tr('audio_cover_extractor'),
        noDataIcon: 'TwoTone.Album',
        noDataText: tr('pick_audio_to_start'),
        canShowScreenData: this.covers.length > 0,
        canSave: this.canSave(),
        canShare: this.covers.length > 0,
        alwaysEmoji: true,
        secondaryIcon: 'Rounded.MusicAdd',
        secondaryText: tr('pick_audio'),
        outputKind: 'image',
        outputMime: this.format.mime,
        progressDone: this.progressDone,
        progressTotal: this.progressTotal,
        onCancelRun: () => {
          this.cancelled = true;
        },
        onPick: () => {
          this.pick();
        },
        produce: () => this.produce(),
        preview: () => {
          this.Preview()
        },
        controls: () => {
          this.Controls()
        }
      })
      if (this.pagerAt >= 0) {
        ImagePager({
          items: this.items(),
          start: this.pagerAt,
          onClose: () => {
            this.pagerAt = -1;
          },
          onShare: (i: number) => {
            shareUris(ctx(), [this.items()[i].uri], 'image/*');
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
