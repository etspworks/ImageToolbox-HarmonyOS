// Runs a filter chain in a TaskPool worker. The chain is passed as parallel arrays (ids, flattened values, counts)
// because only plain data crosses the thread boundary. Filters that need an image (the LUT lookups) get it as an
// auxiliary BGRA buffer: auxIdx[i] = index into aux for step i, or -1.
import { taskpool } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { applyFilter, Img, imgFromBgra, imgToBgra } from './FilterKernels';
import { applyExtra } from './FilterExtra';
import { applyMore } from './FilterMore';
import { applyMore2 } from './FilterMore2';
import { applyMore3 } from './FilterMore3';
import { applyMore4 } from './FilterMore4';
import { applyMore5 } from './FilterMore5';
import { applyMore6 } from './FilterMore6';
import { cubeLutData, lensProfileData, modelImage, modelLut, presetLut } from './FilterLuts';
import { findSpec, parseToneCurves } from './FilterSpecs';
import { buildFilterData, CurvesState, filterIsIdentity } from '../Curves';
import { runCurves } from '../CurvesTask';
import { GRADIENT_PALETTES } from '../Gradients';
import { AsciiConverter, DEFAULT_ASCII_GRADIENT } from '../Ascii';
import { watermarkTypeface } from '../Watermark';
import { ShaderValidationError, validateShaderPreset } from '../Shader';
import { dataUrlOf, ShaderRendererController } from '../../components/ShaderRenderer';
import { presetOf, shaderUniforms } from '../../components/ShaderFilterParams';

// the lookup a step needs: a LUT preset's drawable, or LUT512x512's chosen image
async function stepLut(s: ChainStep, w: number, h: number): Promise<ArrayBuffer | undefined> {
  if (s.id === 'SeamCarving') {
    // the mask (FileModel) as [w, h] + w x h BGRA, or none
    const mask = await modelImage(s.strs[0] ?? '', w, h);
    if (mask === undefined) {
      return undefined;
    }
    const all = new Uint8Array(8 + mask.byteLength);
    const head = new DataView(all.buffer, 0, 8);
    head.setInt32(0, w, true);
    head.setInt32(4, h, true);
    all.set(new Uint8Array(mask), 8);
    return all.buffer;
  }
  if (s.id === 'Displacement') {
    // horizontal map (+ the vertical map when "use separate vertical map" is on), each w x h BGRA
    // [map width, map height as Int32] + the horizontal map (+ the vertical map), each w x h BGRA
    const hm = await modelImage(s.strs[0] ?? '', w, h);
    if (hm === undefined) {
      return undefined;
    }
    const separate = (s.values[1] ?? 0) > 0.5;
    const vm = separate ? await modelImage(s.strs[1] ?? '', w, h) : undefined;
    if (separate && vm === undefined) {
      return undefined;
    }
    const all = new Uint8Array(8 + hm.byteLength * (vm !== undefined ? 2 : 1));
    const head = new DataView(all.buffer, 0, 8);
    head.setInt32(0, w, true);
    head.setInt32(4, h, true);
    all.set(new Uint8Array(hm), 8);
    if (vm !== undefined) {
      all.set(new Uint8Array(vm), 8 + hm.byteLength);
    }
    return all.buffer;
  }
  if (s.id === 'PaletteTransfer' || s.id === 'PaletteTransferVariant') {
    // the reference image (loadBitmap(1000)): only its colour statistics are used, so 256 x 256 is enough
    const ref = await modelImage(s.strs[0] ?? '', 256, 256);
    if (ref === undefined) {
      return undefined;
    }
    const all = new Uint8Array(8 + ref.byteLength);
    const head = new DataView(all.buffer, 0, 8);
    head.setInt32(0, 256, true);
    head.setInt32(4, 256, true);
    all.set(new Uint8Array(ref), 8);
    return all.buffer;
  }
  if (s.id === 'LensCorrection') {
    return lensProfileData(s.strs[0] ?? '');
  }
  if (s.id === 'LUT512x512') {
    return s.strs.length > 0 ? await modelLut(s.strs[0]) : undefined;
  }
  if (s.id === 'CubeLut') {
    return s.strs.length > 0 ? cubeLutData(s.strs[0]) : undefined;
  }
  return await presetLut(s.id);
}

export class ChainStep {
  id: string = '';
  values: number[] = [];
  strs: string[] = [];

  constructor(id: string, values: number[], strs?: string[]) {
    this.id = id;
    this.values = values;
    this.strs = strs ?? [];
  }
}

@Concurrent
function runChainTask(buf: ArrayBuffer, w: number, h: number, premul: boolean, ids: string[], flat: number[],
  counts: number[], scale: number, aux: ArrayBuffer[], auxIdx: number[]): ArrayBuffer {
  let img: Img = imgFromBgra(buf, w, h, premul);
  let off = 0;
  for (let i = 0; i < ids.length; i++) {
    const v = flat.slice(off, off + counts[i]);
    off += counts[i];
    const a = auxIdx[i] >= 0 ? aux[auxIdx[i]] : undefined;
    img = applyExtra(img, ids[i], v, scale, a) ?? applyMore(img, ids[i], v, scale) ??
      applyMore2(img, ids[i], v, scale) ?? applyMore3(img, ids[i], v, scale) ?? applyMore4(img, ids[i], v, scale) ??
      applyMore5(img, ids[i], v, scale) ?? applyMore6(img, ids[i], v, scale) ?? applyFilter(img, ids[i], v, scale, a);
  }
  // the pixels + the result's width and height (filters like Crop or perspective change the size)
  const px = imgToBgra(img, premul);
  const out = new Uint8Array(px.byteLength + 8);
  out.set(new Uint8Array(px), 0);
  const dims = new DataView(out.buffer, px.byteLength, 8);
  dims.setInt32(0, img.w, true);
  dims.setInt32(4, img.h, true);
  return out.buffer;
}

// the WebGL renderer of the screen that runs Shader filters (FilterTool hosts a ShaderWebHost and registers it)
let shaderRenderer: ShaderRendererController | undefined = undefined;
let shaderImageGen = 0;

export function setShaderRenderer(r: ShaderRendererController | undefined): void {
  shaderRenderer = r;
}

// ShaderFilter: no preset / an invalid one / a failing compile leaves the picture as it is (runCatching { } ?: input)
async function applyShader(pm: image.PixelMap, s: ChainStep): Promise<image.PixelMap> {
  const r = shaderRenderer;
  const preset = presetOf(s.strs[0] ?? '');
  if (r === undefined || preset === undefined || validateShaderPreset(preset).some((e: ShaderValidationError) =>
  e.kind !== 'blank_name')) {
    return pm;
  }
  try {
    const packer = image.createImagePacker();
    const png = await packer.packToData(pm, { format: 'image/png', quality: 100 });
    packer.release();
    r.setImage(`filter:${++shaderImageGen}`, dataUrlOf(new Uint8Array(png), 'image/png'));
    return await r.render(preset.shader, shaderUniforms(preset, s.strs[1] ?? ''));
  } catch (e) {
    return pm;
  }
}

// GlitchTool.jpegGlitch: the image as a quality 100 JPEG, `iterations` bytes after the (fixed 417 byte, as the
// source's signed-byte header scan never matches) header overwritten with amount / 100 * 256, decoded again
async function jpegGlitch(pm: image.PixelMap, amount: number, seed: number, iterations: number):
  Promise<image.PixelMap> {
  if (iterations <= 0) {
    return pm;
  }
  try {
    const packer = image.createImagePacker();
    const data = await packer.packToData(pm, { format: 'image/jpeg', quality: 100 });
    packer.release();
    const bytes = new Uint8Array(data);
    const header = 417;
    const maxIndex = bytes.length - header - 4;
    if (maxIndex <= 0) {
      return pm;
    }
    for (let pos = 0; pos < iterations; pos++) {
      const pxMin = maxIndex / iterations * pos;
      const pxMax = maxIndex / iterations * (pos + 1);
      let pxIndex = pxMin + (pxMax - pxMin) * seed / 100;
      if (pxIndex > maxIndex) {
        pxIndex = maxIndex;
      }
      bytes[Math.floor(header + pxIndex)] = Math.floor(amount / 100 * 256) & 0xFF;
    }
    const src = image.createImageSource(bytes.buffer as ArrayBuffer);
    const out = await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    src.release();
    return out;
  } catch (e) {
    // a stream the decoder rejects: the image is left as it is
    return pm;
  }
}

// ImageForensics.errorLevelAnalysis: the image saved as a JPEG of the given quality, the absolute difference to it
// amplified (areas edited after the last save stand out)
async function errorLevel(pm: image.PixelMap, quality: number): Promise<image.PixelMap> {
  try {
    const info = pm.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    const packer = image.createImagePacker();
    const data = await packer.packToData(pm, { format: 'image/jpeg', quality: Math.max(1, Math.min(100, quality)) });
    packer.release();
    const src = image.createImageSource(data);
    const re = await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    src.release();
    const a = new Uint8Array(w * h * 4);
    const b = new Uint8Array(w * h * 4);
    pm.readPixelsSync({ pixels: a.buffer, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
    re.readPixelsSync({ pixels: b.buffer, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
    re.release();
    const out = new Uint8Array(w * h * 4);
    for (let i = 0; i < out.length; i += 4) {
      for (let c = 0; c < 3; c++) {
        out[i + c] = Math.min(255, Math.abs(a[i + c] - b[i + c]) * 15);
      }
      out[i + 3] = 255;
    }
    return await image.createPixelMap(out.buffer, { size: { width: w, height: h },
      srcPixelFormat: info.pixelFormat === image.PixelMapFormat.BGRA_8888 ? image.PixelMapFormat.BGRA_8888 :
        image.PixelMapFormat.RGBA_8888, pixelFormat: image.PixelMapFormat.RGBA_8888, editable: true });
  } catch (e) {
    return pm;
  }
}

// ToneCurvesFilter: GPUImageToneCurveFilter(controlPoints) = the curves library's passes (Curves.ets)
async function toneCurves(pm: image.PixelMap, text: string): Promise<image.PixelMap> {
  const cp = parseToneCurves(text);
  if (cp === undefined) {
    return pm;
  }
  const filter = buildFilterData(CurvesState.fromControlPoints(cp));
  if (filterIsIdentity(filter)) {
    return pm;
  }
  try {
    const info = pm.getImageInfoSync();
    const w = info.size.width;
    const h = info.size.height;
    const buf = new ArrayBuffer(w * h * 4);
    pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
    const res = await runCurves(buf, filter);
    return await image.createPixelMap(res, {
      size: { width: w, height: h },
      srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      alphaType: info.alphaType,
      editable: true
    });
  } catch (e) {
    return pm;
  }
}

// a filter that draws (AsciiFilter: ASCIIConverter.convertToAsciiBitmap with the font)
async function applyPixelMapStep(pm: image.PixelMap, s: ChainStep, scale: number): Promise<image.PixelMap> {
  if (s.id === 'Shader') {
    return applyShader(pm, s);
  }
  if (s.id === 'ErrorLevelAnalysis') {
    return errorLevel(pm, Math.round(s.values[0] ?? 90));
  }
  if (s.id === 'ToneCurves') {
    return toneCurves(pm, s.strs[0] ?? '');
  }
  if (s.id === 'Glitch') {
    return jpegGlitch(pm, Math.trunc(s.values[0] ?? 20), Math.trunc(s.values[1] ?? 15), Math.trunc(s.values[2] ?? 9));
  }
  if (s.id === 'Ascii') {
    const fontSize = Math.max(1, (s.values[1] ?? 10) * scale);
    const gradient = (s.strs[0] ?? '').length > 0 ? s.strs[0] : DEFAULT_ASCII_GRADIENT;
    try {
      return await new AsciiConverter(fontSize, gradient).toBitmap(pm, (s.values[3] ?? 0xFF000000) >>> 0,
        (s.values[4] ?? 0) > 0.5, watermarkTypeface(s.strs[1] ?? ''));
    } catch (e) {
      // too few columns for this font size: the image is left as it is
      return pm;
    }
  }
  return pm;
}

// the preview's running worker task (cancelled when a newer preview is asked for, like the source's cancellable
// filter jobs; kernels such as seam carving check taskpool.Task.isCanceled)
let previewTask: taskpool.Task | undefined = undefined;

export function cancelPreviewChain(): void {
  if (previewTask !== undefined) {
    try {
      taskpool.cancel(previewTask);
    } catch (e) {
      // already finished
    }
  }
}

// Returns a new PixelMap with the chain applied; `scale` = pm width / original image width. Steps that draw
// (pixelMapStage) run between the worker runs of the others. `preview`: the task may be cancelled.
export async function applyChain(pm: image.PixelMap, steps: ChainStep[], scale: number,
  preview: boolean = false): Promise<image.PixelMap> {
  let current = pm;
  let run: ChainStep[] = [];
  let changed = false;
  for (const s of steps) {
    if (findSpec(s.id)?.pixelMapStage === true) {
      if (run.length > 0) {
        current = await applyWorkerChain(current, run, scale, preview);
        run = [];
      }
      current = await applyPixelMapStep(current, s, scale);
      changed = true;
    } else {
      run.push(s);
    }
  }
  if (run.length > 0 || !changed) {
    current = await applyWorkerChain(current, run, scale, preview);
  }
  return current;
}

async function applyWorkerChain(pm: image.PixelMap, steps: ChainStep[], scale: number,
  preview: boolean = false): Promise<image.PixelMap> {
  const info = pm.getImageInfoSync();
  const w = info.size.width;
  const h = info.size.height;
  const buf = new ArrayBuffer(w * h * 4);
  pm.readPixelsSync({ pixels: buf, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
  const premul = info.alphaType === image.AlphaType.PREMUL;
  const ids: string[] = [];
  const flat: number[] = [];
  const counts: number[] = [];
  const aux: ArrayBuffer[] = [];
  const auxIdx: number[] = [];
  for (const s of steps) {
    ids.push(s.id);
    // GradientMap: the palette is resolved here (GradientPalette.sampleColors(256)) and sent as its 256 colours
    const values = s.id === 'GradientMap' ?
      GRADIENT_PALETTES[Math.max(0, Math.min(GRADIENT_PALETTES.length - 1, Math.round(s.values[0] ?? 14)))]
        .sampleColors(256) : s.values;
    counts.push(values.length);
    for (const v of values) {
      flat.push(v);
    }
    const lut = await stepLut(s, w, h);
    if (lut !== undefined) {
      auxIdx.push(aux.length);
      aux.push(lut.slice(0));
    } else {
      auxIdx.push(-1);
    }
  }
  const task = new taskpool.Task(runChainTask, buf, w, h, premul, ids, flat, counts, scale, aux, auxIdx);
  if (preview) {
    previewTask = task;
  }
  let res: ArrayBuffer;
  try {
    res = await taskpool.execute(task) as ArrayBuffer;
  } finally {
    if (preview && previewTask === task) {
      previewTask = undefined;
    }
  }
  const dims = new DataView(res, res.byteLength - 8, 8);
  const ow = dims.getInt32(0, true);
  const oh = dims.getInt32(4, true);
  const out = res.slice(0, ow * oh * 4);
  return await image.createPixelMap(out, {
    size: { width: ow, height: oh },
    srcPixelFormat: image.PixelMapFormat.BGRA_8888,
    pixelFormat: image.PixelMapFormat.BGRA_8888,
    editable: true,
    alphaType: premul ? image.AlphaType.PREMUL : image.AlphaType.UNPREMUL
  });
}
