// Native port of lib/opencv-tools seam_carving/SeamCarver.kt (carve), same algorithm as common/filters/SeamCarver.ets
#pragma once
#include <cstdint>
#include <vector>

namespace itb {

// rgba: straight RGBA floats 0..1 (w x h x 4); mask: w x h 0/1 or empty. Returns the carved pixels, ow / oh set.
std::vector<float> SeamCarve(const float *rgba, int w, int h, int targetW, int targetH,
                             const std::vector<uint8_t> &mask, bool backward, bool maskAsRemoval, int &ow, int &oh);

}  // namespace itb
