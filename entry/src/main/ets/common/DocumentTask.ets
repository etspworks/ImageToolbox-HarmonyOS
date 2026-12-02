// TaskPool entry points of the document scanner. The work is native (src/main/cpp/document_detector.cpp: the
// port of DocumentDetector.findDocumentCorners and ImageUtil.crop - in ArkTS bytecode the same steps took
// 10 - 18 s for one 500 px picture).
import native from 'libitbnative.so';

@Concurrent
export function cornersTask(rgba: ArrayBuffer, w: number, h: number, scale: number): number[] {
  return native.findDocumentCorners(rgba, w, h, scale);
}

@Concurrent
export function warpTask(rgba: ArrayBuffer, sw: number, sh: number, quad: number[]): ArrayBuffer {
  return native.warpDocument(rgba, sw, sh, quad);
}
