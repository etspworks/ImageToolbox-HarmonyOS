// Port of feature/load-net-image/data/AndroidHtmlImageParser.kt
import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { sizedSvg } from './draw/DrawEngine';

// core/domain Constants.USER_AGENT
const USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

export class NetImage {
  url: string = '';
  data?: ArrayBuffer;
  pixelMap?: image.PixelMap;
}

async function get(url: string): Promise<http.HttpResponse | undefined> {
  const req = http.createHttp();
  try {
    return await req.request(url, {
      method: http.RequestMethod.GET,
      header: { 'User-Agent': USER_AGENT },
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 15000,
      readTimeout: 30000
    });
  } catch (e) {
    return undefined;
  } finally {
    req.destroy();
  }
}

async function loadImage(url: string): Promise<NetImage | undefined> {
  if (url.length === 0) {
    return undefined;
  }
  const res = await get(url);
  if (!res || res.responseCode !== 200) {
    hilog.warn(0x0000, 'NetImages', 'http %{public}s %{public}s', `${res?.responseCode}`, url);
    return undefined;
  }
  const data = res.result as ArrayBuffer;
  let pm = await decode(data);
  if (!pm) {
    // an SVG without width / height: the system decoder needs a size (taken from its viewBox)
    try {
      const sized = sizedSvg(new Uint8Array(data), 512);
      pm = await decode(sized.buffer.slice(sized.byteOffset, sized.byteOffset + sized.byteLength) as ArrayBuffer);
    } catch (e) {
      pm = undefined;
    }
  }
  if (!pm) {
    return undefined;
  }
  const n = new NetImage();
  n.url = url;
  n.data = data;
  n.pixelMap = pm;
  return n;
}

async function decode(data: ArrayBuffer): Promise<image.PixelMap | undefined> {
  try {
    const src = image.createImageSource(data);
    const pm = await src.createPixelMap();
    await src.release();
    return pm;
  } catch (e) {
    return undefined;
  }
}

function absUrl(base: string, src: string): string {
  if (src.startsWith('http://') || src.startsWith('https://')) {
    return src;
  }
  if (src.startsWith('//')) {
    return (base.startsWith('https') ? 'https:' : 'http:') + src;
  }
  const m = base.match(/^(https?:\/\/[^/]+)(\/.*)?$/);
  if (!m) {
    return src;
  }
  if (src.startsWith('/')) {
    return m[1] + src;
  }
  const path = m[2] ?? '/';
  const dir = path.substring(0, path.lastIndexOf('/') + 1);
  return m[1] + dir + src;
}

// Returns the url itself (when it's an image) followed by images found in the page
export async function parseImages(url: string, onUnknownHost: () => void): Promise<NetImage[]> {
  const trimmed = url.trim();
  const realUrl = (trimmed.startsWith('https://') || trimmed.startsWith('http://')) ? trimmed : 'https://' + trimmed;
  const result: NetImage[] = [];
  const base = await loadImage(realUrl);
  if (base) {
    result.push(base);
    return result;
  }
  const res = await get(realUrl);
  if (!res) {
    onUnknownHost();
    return result;
  }
  let html = '';
  try {
    html = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(res.result as ArrayBuffer));
  } catch (e) {
    return result;
  }
  const urls: string[] = [];
  const meta = /<meta[^>]+property=["']og:image["'][^>]*content=["']([^"']+)["']/gi;
  let m = meta.exec(html);
  while (m) {
    urls.push(m[1]);
    m = meta.exec(html);
  }
  const img = /<img[^>]+src=["']([^"']+)["']/gi;
  m = img.exec(html);
  while (m) {
    const u = absUrl(realUrl, m[1]);
    urls.push(u.split('?')[0]);
    m = img.exec(html);
  }
  // content (og:image) + img srcs, loaded 4 at a time, in page order
  const loaded: (NetImage | undefined)[] = new Array<NetImage | undefined>(urls.length).fill(undefined);
  let next = 0;
  const worker = async (): Promise<void> => {
    while (next < urls.length) {
      const k = next++;
      loaded[k] = await loadImage(urls[k]);
      if (!loaded[k]) {
        hilog.warn(0x0000, 'NetImages', 'failed %{public}s', urls[k]);
      }
    }
  };
  await Promise.all([worker(), worker(), worker(), worker()]);
  loaded.forEach((n: NetImage | undefined) => {
    if (n) {
      result.push(n);
    }
  });
  // favicon: the head's .ico link, or <site>/favicon.ico when that gives nothing
  const ico = /<link[^>]+href=["']([^"']*\.ico)["']/i.exec(html);
  let fav = ico ? await loadImage(absUrl(realUrl, ico[1])) : undefined;
  if (!fav) {
    fav = await loadImage(realUrl.replace(/\/$/, '') + '/favicon.ico');
  }
  if (fav) {
    result.push(fav);
  }
  return result;
}
