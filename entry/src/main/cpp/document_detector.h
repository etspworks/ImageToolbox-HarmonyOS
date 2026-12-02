// Port of lib/opencv-tools DocumentDetector.findDocumentCorners and lib/documentscanner ImageUtil.crop
// (the OpenCV steps they use, written out: medianBlur, RGB2Luv, threshold / Otsu, morphology, Canny,
// findContours, contourArea, arcLength, approxPolyDP, isContourConvex, warpPerspective).
#pragma once
#include <cstdint>
#include <vector>

namespace itb {

// rgba: w x h RGBA pixels (the photo shrunk to a max side of 500). Returns 8 values - top left, top right,
// bottom left, bottom right (x, y) multiplied by scale - or nothing when no document was found.
std::vector<double> FindDocumentCorners(const uint8_t *rgba, int w, int h, double scale);

// The quad (tl, tr, br, bl as x, y) of the sw x sh RGBA photo warped to a rectangle of
// min(top, bottom) x min(left, right) edge lengths, bilinear, black outside. Sets ow / oh.
std::vector<uint8_t> WarpDocument(const uint8_t *rgba, int sw, int sh, const double *quad, int &ow, int &oh);

}
