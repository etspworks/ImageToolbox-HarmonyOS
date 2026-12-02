// TaskPool entry of Images to SVG: the source's ImageTracer, ported to C++ (src/main/cpp/image_tracer.cpp)
import native from 'libitbnative.so';

@Concurrent
export function svgTraceTask(rgba: ArrayBuffer, w: number, h: number, options: number[], version: string): string {
  return native.imageToSvg(rgba, w, h, options, version);
}
