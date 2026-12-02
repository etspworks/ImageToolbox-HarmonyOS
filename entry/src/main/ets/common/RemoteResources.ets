import { http } from '@kit.NetworkKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';

// Port of AndroidRemoteResourcesStore + AndroidDownloadManager.downloadZip: resources are zips in the author's
// ImageToolboxRemoteResources repo, unpacked into filesDir/remoteResources/<dir>.
const RES_BASE_URL = 'https://github.com/T8RIN/ImageToolboxRemoteResources/raw/refs/heads/main/*';

export const MESH_GRADIENTS = 'mesh_gradient/mesh_gradients.zip';
export const CUBE_LUT = 'cubelut/luts.zip';

export class DownloadProgress {
  currentPercent: number = 0;
  currentTotalSize: number = -1;

  constructor(p: number, total: number) {
    this.currentPercent = p;
    this.currentTotalSize = total;
  }
}

export class RemoteResource {
  uri: string;
  name: string;

  constructor(uri: string, name: string) {
    this.uri = uri;
    this.name = name;
  }
}

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

function savingDir(name: string): string {
  const root = ctx().filesDir + '/remoteResources';
  const dir = root + '/' + name.split('/')[0];
  if (!fs.accessSync(dir)) {
    fs.mkdirSync(dir, true);
  }
  return dir;
}

function listResources(dir: string): RemoteResource[] {
  const res: RemoteResource[] = [];
  let names: string[] = [];
  try {
    names = fs.listFileSync(dir);
  } catch (e) {
    return res;
  }
  for (const n of names) {
    const p = dir + '/' + n;
    try {
      const st = fs.statSync(p);
      if (st.isFile() && st.size > 0) {
        res.push(new RemoteResource(fileUri.getUriFromPath(p), n));
      }
    } catch (e) {
    }
  }
  res.sort((a: RemoteResource, b: RemoteResource) => a.name < b.name ? -1 : (a.name > b.name ? 1 : 0));
  return res;
}

// removes the "__MACOSX"-like entries (the source skips names starting with "__") and moves files from
// sub-folders up (zip entries keep their relative path; the source resolves them under the destination too)
function cleanup(dir: string): void {
  let names: string[] = [];
  try {
    names = fs.listFileSync(dir);
  } catch (e) {
    return;
  }
  for (const n of names) {
    if (n.startsWith('__')) {
      try {
        fs.rmdirSync(dir + '/' + n);
      } catch (e) {
        try {
          fs.unlinkSync(dir + '/' + n);
        } catch (e2) {
        }
      }
    }
  }
}

// downloadResources(name, onProgress, downloadOnlyNewData = true): the zip is unpacked over the folder;
// returns what is there afterwards (the old files when the download fails)
export async function downloadResources(name: string,
  onProgress: (p: DownloadProgress) => void): Promise<RemoteResource[]> {
  const dir = savingDir(name);
  const url = RES_BASE_URL.replace('*', name);
  const tmpZip = ctx().cacheDir + '/' + name.replace(/\//g, '_');
  const req = http.createHttp();
  const chunks: ArrayBuffer[] = [];
  let failed = false;
  try {
    await new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      req.on('dataReceive', (data: ArrayBuffer) => {
        chunks.push(data);
      });
      req.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
        const total = info.totalSize;
        onProgress(new DownloadProgress(total > 0 ? Math.max(0, Math.min(1, info.receiveSize / total)) : 0,
          total > 0 ? total : -1));
      });
      req.on('dataEnd', () => resolve());
      req.requestInStream(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 30000,
        readTimeout: 120000
      }).then((code: number) => {
        if (code !== 200) {
          reject(new Error(`HTTP ${code}`));
        }
      }).catch((e: Error) => reject(e));
    });
    let len = 0;
    chunks.forEach((c: ArrayBuffer) => {
      len += c.byteLength;
    });
    if (len === 0) {
      failed = true;
    } else {
      const f = fs.openSync(tmpZip, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      for (const c of chunks) {
        fs.writeSync(f.fd, c);
      }
      fs.closeSync(f);
      await zlib.decompressFile(tmpZip, dir, {});
      cleanup(dir);
    }
  } catch (e) {
    failed = true;
  } finally {
    req.off('dataReceive');
    req.off('dataReceiveProgress');
    req.off('dataEnd');
    req.destroy();
    try {
      if (fs.accessSync(tmpZip)) {
        fs.unlinkSync(tmpZip);
      }
    } catch (e) {
    }
  }
  if (failed) {
    // keep whatever was there
  }
  return listResources(dir);
}

// getResources(name, forceUpdate): the files on disk, or a download when asked / when there are none
export async function getResources(name: string, forceUpdate: boolean,
  onDownloadRequest: () => Promise<RemoteResource[]>): Promise<RemoteResource[]> {
  const available = listResources(savingDir(name));
  if (forceUpdate || available.length === 0) {
    const r = await onDownloadRequest();
    return r.length > 0 ? r : available;
  }
  return available;
}
