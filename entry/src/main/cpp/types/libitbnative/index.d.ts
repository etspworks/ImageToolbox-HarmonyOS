// findDocumentCorners: tl, tr, bl, br (x, y) scaled by `scale`, [] = no document found
export const findDocumentCorners: (rgba: ArrayBuffer, w: number, h: number, scale: number) => number[];
// warpDocument: Int32 [w, h] followed by the RGBA pixels of the cropped document
export const warpDocument: (rgba: ArrayBuffer, w: number, h: number, quad: number[]) => ArrayBuffer;
// imageToSvg: ImageTracer (svg-maker) of straight RGBA pixels; options = [lineThreshold, quadraticThreshold,
// pathOmit, colorSampling, numberOfColors, minColorRatio, colorQuantCycles, scale, roundCoords,
// lineControlPointRadius, quadraticControlPointRadius, description, viewBox, blurRadius, blurDelta, seed];
// '' when tracing failed
// seamCarve: SeamCarver.carve of straight Float32 RGBA pixels (mask = w * h bytes 0 / 1 or undefined); returns Int32
// [w, h] followed by the Float32 RGBA result, undefined on failure
export const seamCarve: (rgba: ArrayBuffer, w: number, h: number, targetW: number, targetH: number,
  mask: ArrayBuffer | undefined, backward: boolean, removal: boolean) => ArrayBuffer | undefined;
// streaming message digests the cryptoFramework lacks (BouncyCastle names): -1 = unknown name
export const digestNew: (name: string) => number;
export const digestUpdate: (handle: number, data: ArrayBuffer, length: number) => void;
// lower-case hex; releases the handle
export const digestFinal: (handle: number) => string;
// archive codecs: op = xz / lzma / lzip / lz4 / bzip2 / zstd / brotli (compress, level 1..9), the same with an
// "un" prefix (decompress), lzma1raw / lzma2raw (7z coder data with its property bytes first); undefined = bad input
export const archiveCodec: (op: string, data: ArrayBuffer, level: number) => ArrayBuffer | undefined;
// 7z coder decode: method lzma1 / lzma2 / bzip2 / ppmd with the coder's property bytes and the unpacked size
export const coderDecode: (method: string, props: ArrayBuffer, data: ArrayBuffer, outSize: number) =>
  ArrayBuffer | undefined;
// archive keys: kind "7z" (param = numCyclesPower) -> 32-byte AES key; "rar3" -> AES-128 key + IV
export const archiveKey: (kind: string, passwordUtf16: ArrayBuffer, salt: ArrayBuffer, param: number) =>
  ArrayBuffer | undefined;
// RAR reader: mode 0 = list, 1 = extract, 2 = verify the password; result layout: u32 status (0 ok, 1 password
// needed, 2 wrong password, 3 corrupt, 4 unsupported), u32 flags (1 protected, 2 encrypted headers), u32 count, then
// per entry u8 isDir, u8 encrypted, u8 hasData, u8 0, u32 sizeLo, u32 sizeHi, u32 nameLen, name, u32 dataLen, data
export const rarRead: (data: ArrayBuffer, password: string, mode: number) => ArrayBuffer | undefined;
// DEBUG self-test: a hand-encoded RAR 4 archive (kind 0 stored, 1 RAR 2.9 LZ, 2 RAR 2.0 LZ, 3 RAR 2.9 PPMd)
export const rarTestArchive: (kind: number, data: ArrayBuffer) => ArrayBuffer | undefined;
// native filter kernels on straight Float32 RGBA: "morph" [op, size, circle], "canny" [t1, t2]
export const imageOp: (name: string, rgba: ArrayBuffer, w: number, h: number, params: number[]) =>
  ArrayBuffer | undefined;
export const imageToSvg: (rgba: ArrayBuffer, w: number, h: number, options: number[], appVersion: string) => string;
// fractalRows: FractalEngine's escape-time rows (Mandelbrot family, formula ids 0-9, 17, 18) in BGRA; params =
// [type, width, height, rowStart, rowEnd, cx, cy, span, aspect, maxIter, power, bailout, ss, coloring, cycles,
// offset, inside, juliaRe, juliaIm, phoenixRe, phoenixIm], stops = ARGB palette; undefined = not supported
export const fractalRows: (params: number[], stops: number[]) => ArrayBuffer | undefined;
// ssimTotal: ImageDiff.ets channelMap(..., 'SSIM').score of the four channels (c 0..3, in parallel threads) of two
// w x h 4-byte-per-pixel buffers, summed in channel order; -1 = bad arguments
export const ssimTotal: (first: ArrayBuffer, second: ArrayBuffer, w: number, h: number) => number;
// psnrSum: highlightDifferences(..., 'PSNR')'s sum of the per-pixel mean squared channel differences, exact;
// -1 = bad arguments
export const psnrSum: (first: ArrayBuffer, second: ArrayBuffer, w: number, h: number) => number;
// pngQuant: PngEncoder.ets preparePng's PNG_QUANT branch (medianCut to `colors` 2..256, `passes` refinePalette passes,
// Floyd-Steinberg dither, paletteResult) on w x h RGBA pixels, in its packResult layout; undefined = bad arguments
export const pngQuant: (rgba: ArrayBuffer, w: number, h: number, colors: number, passes: number, dither: boolean) =>
  ArrayBuffer | undefined;
