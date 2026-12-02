import { webview } from '@kit.ArkWeb';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { UniformSpec } from '../common/Shader';

// The GPUImage fragment-shader pass of ShaderGpuImageFilter, run by WebGL (GLSL ES 1.00, the same contract) in a
// hidden ArkWeb page (rawfile shader/renderer.html). The page pulls the picture and the job through the `shaderHost`
// proxy and hands the result back as a PNG data URL.
class ShaderJob {
  imageKey: string = '';
  shader: string = '';
  uniforms: UniformSpec[] = [];
}

class PendingResult {
  resolve: (url: string) => void;
  reject: (err: Error) => void;

  constructor(resolve: (url: string) => void, reject: (err: Error) => void) {
    this.resolve = resolve;
    this.reject = reject;
  }
}

export class ShaderHost {
  imageUrl: string = '';
  imageKey: string = '';
  jobs: Map<number, string> = new Map();
  pending: Map<number, PendingResult> = new Map();
  readyResolvers: (() => void)[] = [];
  isReady: boolean = false;
  hasWebgl: boolean = true;

  getImage(): string {
    return this.imageUrl;
  }

  getJob(id: number): string {
    const j = this.jobs.get(id) ?? '{}';
    this.jobs.delete(id);
    return j;
  }

  onResult(id: number, url: string, error: string): void {
    const p = this.pending.get(id);
    this.pending.delete(id);
    if (p === undefined) {
      return;
    }
    if (url.length > 0) {
      p.resolve(url);
    } else {
      console.warn(`ShaderRenderer: ${error}`);
      p.reject(new Error(error));
    }
  }

  onReady(gl: string): void {
    this.hasWebgl = gl.length > 0;
    this.isReady = true;
    const rs = this.readyResolvers;
    this.readyResolvers = [];
    rs.forEach((r: () => void) => r());
  }
}

export function dataUrlOf(bytes: Uint8Array, mime: string): string {
  return `data:${mime};base64,` + new util.Base64Helper().encodeToStringSync(bytes);
}

async function pixelMapFromDataUrl(url: string): Promise<image.PixelMap> {
  const comma = url.indexOf(',');
  const bytes = new util.Base64Helper().decodeSync(url.substring(comma + 1));
  const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
  const src = image.createImageSource(buf);
  try {
    return await src.createPixelMap({ editable: true });
  } finally {
    src.release();
  }
}

export class ShaderRendererController {
  web: webview.WebviewController = new webview.WebviewController();
  host: ShaderHost = new ShaderHost();
  private nextId: number = 1;

  setImage(key: string, dataUrl: string): void {
    this.host.imageKey = key;
    this.host.imageUrl = dataUrl;
  }

  private waitReady(): Promise<void> {
    if (this.host.isReady) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve: () => void) => {
      this.host.readyResolvers.push(resolve);
    });
  }

  // the picture set by setImage through `shader`; rejects with the compile / link log
  async render(shader: string, uniforms: UniformSpec[]): Promise<image.PixelMap> {
    await this.waitReady();
    if (!this.host.hasWebgl) {
      throw new Error('WebGL unavailable');
    }
    const id = this.nextId++;
    const job = new ShaderJob();
    job.imageKey = this.host.imageKey;
    job.shader = shader;
    job.uniforms = uniforms;
    this.host.jobs.set(id, JSON.stringify(job));
    const url = await new Promise<string>((resolve: (u: string) => void, reject: (e: Error) => void) => {
      this.host.pending.set(id, new PendingResult(resolve, reject));
      this.web.runJavaScript(`run(${id})`).catch((e: Error) => {
        this.host.pending.delete(id);
        reject(e);
      });
    });
    return pixelMapFromDataUrl(url);
  }
}

// the hidden page: 1 x 1, transparent, not touchable
@ComponentV2
export struct ShaderWebHost {
  @Param ctrl: ShaderRendererController = new ShaderRendererController();

  build() {
    Web({ src: $rawfile('shader/renderer.html'), controller: this.ctrl.web })
      .width(1)
      .height(1)
      .opacity(0)
      .hitTestBehavior(HitTestMode.None)
      .focusable(false)
      .javaScriptAccess(true)
      .fileAccess(false)
      .backgroundColor(Color.Transparent)
      .javaScriptProxy({
        object: this.ctrl.host,
        name: 'shaderHost',
        methodList: ['getImage', 'getJob', 'onResult', 'onReady'],
        controller: this.ctrl.web
      })
      .onPageEnd(() => {
        this.ctrl.web.runJavaScript('ready()').catch(() => {
        });
      })
  }
}
