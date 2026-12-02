// Port of Intent.handleDeeplinks (core/ui/.../helper/HandleDeeplinks.kt) for HarmonyOS wants:
//  - ohos.want.action.viewData (Open with):  Image Preview, or the tool sheet with "open edit instead of preview"
//  - ohos.want.action.editData (Edit with):  the tool sheet (ACTION_EDIT / INSERT / INSERT_OR_EDIT)
//  - ohos.want.action.sendData (Share to):   systemShare.getSharedData -> the tool sheet (ACTION_SEND[_MULTIPLE])
// The tool sheet is the main screen's ProcessImagesPreferenceSheet (mainUi.incoming). Shared files that are not
// images get the source's "unsupported type" toast (its file / audio / PDF / archive routes are not built yet).
import { Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { appSettings } from './Settings';
import { tr } from './Strings';
import { showFailureToast, showToast, toasts } from './Toast';
import { fileIo as fs } from '@kit.CoreFileKit';
import { addTemplateFiltersFromData, TEMPLATE_EXT, TemplateFilter } from './filters/FilterTemplates';
import { AppNav } from './Nav';
import { extOf, fileNameOf } from './ImageCore';
import { BACKUP_FILE_EXT, restoreBackupUri } from '../settings/SettingsActions';
import { isMarkupProjectName } from './markup/MarkupProject';

const ACTION_VIEW = 'ohos.want.action.viewData';
const ACTION_EDIT = 'ohos.want.action.editData';
const ACTION_SEND = 'ohos.want.action.sendData';
const IMAGE_EXTS: string[] = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif', 'avif', 'jxl', 'qoi',
  'tif', 'tiff', 'ico', 'dng', 'svg', 'jp2'];

@ObservedV2
export class IncomingState {
  @Trace uris: string[] = [];
  // 'image' or 'file' (ExtraDataType.File)
  @Trace kind: string = 'image';
  // bumped on every delivery so the same uris can be offered again
  @Trace version: number = 0;
}

export const incoming: IncomingState = new IncomingState();

// ExtraDataType.Text travels through the tool args as one "text:" item
export const TEXT_PREFIX = 'text:';

export function sharedText(items: string[]): string {
  return items.length > 0 && items[0].startsWith(TEXT_PREFIX) ? items[0].substring(TEXT_PREFIX.length) : '';
}

const AUDIO_EXTS: string[] = ['mp3', 'm4a', 'aac', 'wav', 'flac', 'ogg', 'oga', 'opus', 'amr', 'wma', 'mid', 'midi'];

function isAudio(uri: string, type?: string): boolean {
  if (type && (type.startsWith('audio/') || type.indexOf('audio') >= 0)) {
    return true;
  }
  return AUDIO_EXTS.indexOf(extOf(fileNameOf(uri))) >= 0;
}

function isPdf(uri: string, type?: string): boolean {
  return (type !== undefined && type.indexOf('pdf') >= 0) || extOf(fileNameOf(uri)) === 'pdf';
}

function isGif(uri: string, type?: string): boolean {
  return (type !== undefined && type.indexOf('gif') >= 0) || extOf(fileNameOf(uri)) === 'gif';
}

function isImage(uri: string, type?: string): boolean {
  if (type && (type.startsWith('image/') || type.startsWith('general.') && type.indexOf('image') >= 0)) {
    return true;
  }
  return IMAGE_EXTS.indexOf(extOf(fileNameOf(uri))) >= 0;
}

function offer(uris: string[], kind: string = 'image'): void {
  // the sheet belongs to the main screen: leave any open tool first
  AppNav.stack.clear();
  incoming.uris = uris;
  incoming.kind = kind;
  incoming.version++;
}

function addIncomingTemplate(uri: string): void {
  try {
    const f = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const st = fs.statSync(f.fd);
    const buf = new ArrayBuffer(st.size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    addTemplateFiltersFromData(fileNameOf(uri), new Uint8Array(buf)).then((list: TemplateFilter[]) => {
      if (list.length > 0) {
        showToast(tr('added_filter_template', list[0].name, `${list[0].filters.length}`), 'Outlined.AutoFixHigh');
      }
    });
  } catch (e) {
    showFailureToast((e as Error).message ?? `${e}`);
  }
}

function isBackup(uri: string): boolean {
  return decodeURIComponent(uri).toLowerCase().indexOf(BACKUP_FILE_EXT) >= 0;
}

// a non-image file: a settings backup is restored at once (RootComponent ExtraDataType.Backup), anything else gets
// the file tools (ExtraDataType.File: batch rename, cipher, checksum, archive)
function offerFiles(uris: string[], view: boolean = false, types: string[] = []): void {
  if (uris.length === 1 && isBackup(uris[0])) {
    restoreBackupUri(uris[0]);
    return;
  }
  // ExtraDataType.Template: a .imtbx_template is added to the templates at once with the "added" toast
  if (uris.length === 1 && decodeURIComponent(uris[0]).toLowerCase().endsWith(`.${TEMPLATE_EXT}`)) {
    addIncomingTemplate(uris[0]);
    return;
  }
  // isMarkupProject(): an .itp (or .itp.zip) opens Markup Layers with the project
  if (uris.length === 1 && isMarkupProjectName(fileNameOf(uris[0]))) {
    AppNav.stack.clear();
    AppNav.openToolWith(34, [uris[0]]);
    return;
  }
  const allPdf = uris.every((u: string, i: number) => isPdf(u, types[i]));
  const allAudio = uris.every((u: string, i: number) => isAudio(u, types[i]));
  // ACTION_VIEW of one PDF: Screen.PdfTools.Preview
  if (view && uris.length === 1 && allPdf) {
    AppNav.stack.clear();
    AppNav.openToolWith(64, [uris[0]]);
    return;
  }
  if (allAudio) {
    offer(uris, 'audio');
  } else if (allPdf) {
    offer(uris, 'pdf');
  } else if (view && uris.length > 1) {
    // ACTION_VIEW of several other files: Screen.ArchiveTools
    AppNav.stack.clear();
    AppNav.openToolWith(22, uris);
  } else {
    offer(uris, 'file');
  }
}

export function handleWant(want: Want): void {
  const action = want.action ?? '';
  if (action === ACTION_SEND || action === ACTION_VIEW || action === ACTION_EDIT) {
    appSettings.externalLaunch = true;
  }
  if (action === ACTION_SEND) {
    systemShare.getSharedData(want).then((data: systemShare.SharedData) => {
      const uris: string[] = [];
      const files: string[] = [];
      const fileTypes: string[] = [];
      let gif = false;
      let text = '';
      data.getRecords().forEach((r: systemShare.SharedRecord) => {
        const u = r.uri ?? '';
        if (u.length > 0 && isImage(u, r.utd)) {
          uris.push(u);
          gif = gif || isGif(u, r.utd);
        } else if (u.length > 0) {
          files.push(u);
          fileTypes.push(r.utd ?? '');
        } else if (r.content) {
          text = r.content;
        }
      });
      if (uris.length > 0) {
        // a shared GIF: ExtraDataType.Gif (GIF tools), only the first of several
        if (gif) {
          offer(uris.length > 1 ? [uris[0]] : uris, 'gif');
        } else {
          offer(uris);
        }
      } else if (files.length > 0) {
        offerFiles(files, false, fileTypes);
      } else if (text.length > 0) {
        // ExtraDataType.Text: QR code / web image loading with the text
        offer([TEXT_PREFIX + text], 'text');
      }
    }).catch((e: BusinessError) => {
      toasts.showToast({ message: tr('something_went_wrong') });
    });
    return;
  }
  if (action === ACTION_VIEW || action === ACTION_EDIT) {
    const uri = want.uri ?? '';
    if (uri.length === 0) {
      return;
    }
    if (!isImage(uri, want.type)) {
      offerFiles([uri], action === ACTION_VIEW, [want.type ?? '']);
      return;
    }
    // ACTION_EDIT of a GIF: ExtraDataType.Gif
    if (action === ACTION_EDIT && isGif(uri, want.type)) {
      offer([uri], 'gif');
      return;
    }
    if (action === ACTION_VIEW && !appSettings.getBool('OPEN_EDIT_INSTEAD_OF_PREVIEW', false)) {
      AppNav.stack.clear();
      AppNav.openToolWith(8, [uri]);
    } else {
      offer([uri]);
    }
  }
}
