// Document scanner helpers (the detection itself is native: src/main/cpp/document_detector.cpp, a port of
// lib/opencv-tools DocumentDetector and lib/documentscanner ImageUtil.crop).

const RESIZE_THRESHOLD = 500.0;

// DocumentDetector: the photo is shrunk to a max side of 500 before the search
export function detectionScale(width: number, height: number): number {
  const maxSide = Math.max(width, height);
  return maxSide > RESIZE_THRESHOLD ? maxSide / RESIZE_THRESHOLD : 1.0;
}
