// ImageQuant palette quantisation for PngEncoder.ets (PNG_QUANT): the same maths as its medianCut / refinePalette /
// nearest / mapPixels, in C++ (the ArkTS version takes about 10 s per encode on a 2.5 MP image).
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace itb {

// px: w * h RGBA pixels (len bytes). colors: medianCut's maxColors (2..1024), passes: refinePalette's passes
// (0..64), dither: mapPixels' Floyd-Steinberg flag. palette: size * 4 RGBA bytes; indices: w * h palette indices.
// false = bad arguments (sizes not positive, a buffer shorter than w * h * 4, colors / passes out of range).
bool PngQuantize(const uint8_t *px, size_t len, int64_t w, int64_t h, int colors, int passes, bool dither,
                 std::vector<uint8_t> &palette, std::vector<uint16_t> &indices);

// The whole PNG_QUANT branch of PngEncoder.ets preparePng: PngQuantize, then paletteResult (palette sorted by alpha,
// indices packed to 1 / 2 / 4 / 8 bits, filter type 0 rows) in packResult's layout: Int32 big-endian [colorType 3,
// bitDepth, paletteSize, filteredLength] + palette RGBA + filtered scanlines. colors 2..256; false = bad arguments.
bool PngQuantPrepared(const uint8_t *px, size_t len, int64_t w, int64_t h, int colors, int passes, bool dither,
                      std::vector<uint8_t> &out);

}  // namespace itb
