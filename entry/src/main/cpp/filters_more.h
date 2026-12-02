// Native filter kernels for the filter worker (napi imageOp).
#ifndef ITB_FILTERS_MORE_H
#define ITB_FILTERS_MORE_H

#include <string>
#include <vector>

namespace itb {

// px: straight RGBA floats, w * h * 4; returns false for an unknown op / bad size
// "morph": p = [op (0 dilate, 1 erode, 2 opening, 3 closing, 4 top hat, 5 black hat, 6 gradient), size, circle]
// "canny": p = [threshold one, threshold two]
bool ImageOp(const std::string &name, std::vector<float> &px, int w, int h, const std::vector<double> &p);

}  // namespace itb

#endif
