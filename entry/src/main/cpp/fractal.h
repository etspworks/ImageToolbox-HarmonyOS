// Escape-time fractal rows (the classic z -> f(z) + c family) for FractalEngine.ets: the same maths as its
// escapeClassic / finishSmooth / colorEscape / paletteAt / renderRows2D, in C++ (the source renders with its native
// fractal_engine library; the ArkTS loop was many times slower on Save).
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace itb {

// params: type, width, height, rowStart, rowEnd, cx, cy, span, aspect, maxIter, power, bailout, ss, coloring,
// cycles, offset, inside (ARGB), juliaRe, juliaIm, phoenixRe, phoenixIm. stops: ARGB palette stops.
// out: BGRA rows rowStart..rowEnd. false = unsupported type or bad params.
bool FractalRows2D(const std::vector<double> &params, const std::vector<uint32_t> &stops, std::vector<uint8_t> &out);

}  // namespace itb
