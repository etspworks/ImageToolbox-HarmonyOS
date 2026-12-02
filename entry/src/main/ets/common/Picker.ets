// Image picking with the source's picker modes (PicturePickerMode ordinals, key "picker_mode")
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { folderLoading } from './FolderLoading';
import { cameraPicker, camera } from '@kit.CameraKit';
import { common } from '@kit.AbilityKit';
import { appSettings } from './Settings';
import { tr } from './Strings';

export const K_PICKER_MODE = 'picker_mode';

export class PickerModeInfo {
  ordinal: number;
  titleKey: string;
  icon: string;

  constructor(ordinal: number, title: string, icon: string) {
    this.ordinal = ordinal;
    this.titleKey = title;
    this.icon = icon;
  }

  get title(): string {
    return tr(this.titleKey);
  }

  // PicturePickerMode.subtitle: <title key>_sub (camera_sub for the camera). The upstream texts of Embedded picker,
  // Photo picker, Gallery and File explorer describe Android pickers (Android 12+, GetContent); on HarmonyOS the
  // first three open the system photo picker and File explorer the system file picker, so those modes read a
  // port-only <title key>_harmonyos_sub from resources/base/element/string.json instead
  get subtitle(): string {
    if (HARMONYOS_SUB_MODES.indexOf(this.titleKey) >= 0) {
      try {
        return ctx().resourceManager.getStringByNameSync(`${this.titleKey}_harmonyos_sub`);
      } catch (e) {
      }
    }
    return tr(`${this.titleKey}_sub`);
  }
}

// the modes whose subtitle is a port-only string (tr() reads only the upstream strings.xml)
const HARMONYOS_SUB_MODES = ['embedded_picker', 'photo_picker', 'gallery_picker', 'file_explorer_picker'];

export const PICKER_MODES: PickerModeInfo[] = [
  new PickerModeInfo(0, ('embedded_picker'), 'Outlined.ImageEmbedded'),
  new PickerModeInfo(1, ('photo_picker'), 'Outlined.PhotoPickerMobile'),
  new PickerModeInfo(2, ('gallery_picker'), 'Outlined.ImagesMode'),
  new PickerModeInfo(3, ('file_explorer_picker'), 'Outlined.FolderImage'),
  new PickerModeInfo(4, ('camera'), 'Outlined.PhotoCameraBack'),
  new PickerModeInfo(5, ('folder_picker'), 'Outlined.FolderOpen'),
];

const IMAGE_SUFFIXES = ['Images|.jpg,.jpeg,.png,.webp,.heic,.heif,.gif,.bmp,.svg,.avif,.ico,.jxl,.tif,.tiff,.dng'];

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

// FolderImagePicker: Uri.loadableImagesFromFolder - every file below the folder that decodes as an image (the
// EXCLUDED extensions skipped), up to `limit`, with the running count in the folder loading dialog; Cancel stops
// it and returns nothing
const EXCLUDED = ['xml', 'mov', 'zip', 'apk', 'mp4', 'mp3', 'pdf', 'ldb', 'ttf', 'gz', 'rar'];

function isLoadableImage(path: string): boolean {
  const dot = path.lastIndexOf('.');
  const ext = dot >= 0 ? path.substring(dot + 1).toLowerCase() : '';
  if (EXCLUDED.indexOf(ext) >= 0) {
    return false;
  }
  try {
    const src = image.createImageSource(path);
    const ok = src !== undefined && src.getImageInfoSync() !== undefined;
    src?.release();
    return ok;
  } catch (e) {
    return false;
  }
}

// a picked uri that the image decoder can read (the source's tools drop picks whose bitmap fails to load and stay
// on the "pick image" screen when none is left)
export function isDecodableUri(uri: string): boolean {
  let file: fs.File | undefined = undefined;
  try {
    file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const src = image.createImageSource(file.fd);
    const ok = src !== undefined && src.getImageInfoSync() !== undefined;
    src?.release();
    return ok;
  } catch (e) {
    return false;
  } finally {
    if (file) {
      try {
        fs.closeSync(file);
      } catch (e) {
      }
    }
  }
}

export async function loadableImagesFromFolder(folderUri: string, limit: number): Promise<string[]> {
  folderLoading.start();
  const found: string[] = [];
  try {
    const root = new fileUri.FileUri(folderUri).path;
    const files = fs.listFileSync(root, { recursion: true });
    for (const rel of files) {
      if (folderLoading.cancelled || found.length >= limit) {
        break;
      }
      const p = root + (rel.startsWith('/') ? rel : '/' + rel);
      if (isLoadableImage(p)) {
        found.push(fileUri.getUriFromPath(p));
        folderLoading.count = found.length;
      }
      // let the dialog draw and take the Cancel tap
      await new Promise<void>((resolve: () => void) => setTimeout(resolve, 1));
    }
  } catch (e) {
  }
  const cancelled = folderLoading.cancelled;
  folderLoading.finish();
  return cancelled ? [] : found;
}

export function currentPickerMode(): number {
  return appSettings.getNum(K_PICKER_MODE, 0);
}

// Embedded (0), PhotoPicker (1) and Gallery (2) use the system photo picker on HarmonyOS
export async function pickImages(max: number, mode?: number): Promise<string[]> {
  if (mode !== undefined) {
    // called from the "Image source" dialog: let its content cover close first, otherwise the picker's
    // modal stays attached to it and the app window is left blank
    await new Promise<void>((resolve: () => void) => setTimeout(resolve, 400));
  }
  const m = mode ?? currentPickerMode();
  if (m === 5) {
    const opts = new picker.DocumentSelectOptions();
    opts.selectMode = picker.DocumentSelectMode.FOLDER;
    const folders = await new picker.DocumentViewPicker(ctx()).select(opts);
    return folders.length > 0 ? await loadableImagesFromFolder(folders[0], max) : [];
  }
  if (m === 3) {
    const opts = new picker.DocumentSelectOptions();
    opts.maxSelectNumber = max;
    opts.fileSuffixFilters = IMAGE_SUFFIXES;
    return await new picker.DocumentViewPicker(ctx()).select(opts);
  }
  if (m === 4) {
    const profile: cameraPicker.PickerProfile = { cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK };
    const res = await cameraPicker.pick(ctx(), [cameraPicker.PickerMediaType.PHOTO], profile);
    return res.resultUri ? [res.resultUri] : [];
  }
  const opts = new photoAccessHelper.PhotoSelectOptions();
  opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  opts.maxSelectNumber = max;
  const res = await new photoAccessHelper.PhotoViewPicker().select(opts);
  return res.photoUris;
}
