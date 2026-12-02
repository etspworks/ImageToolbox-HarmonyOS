// SSIM score of one RGBA channel for ImageDiff.ets (Compression Lab's quality search): the same maths as its
// gaussianKernel / blur / ssimMap / mean, in C++ (the ArkTS version takes tens of seconds on a 12 MP photo).
#pragma once

#include <cstddef>
#include <cstdint>

namespace itb {

// first / second: w * h RGBA (or BGRA) pixels, c: channel 0..3. Returns the mean of the SSIM map (0..1), or -1 for
// bad arguments (sizes not positive, a buffer shorter than w * h * 4, c out of range).
double SsimChannel(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w,
                   int64_t h, int c);

// SsimChannel of the four channels, each in its own thread, summed in channel order (Compression Lab's
// metric total, without copying the buffers per channel); -1 for bad arguments.
double SsimTotal(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w,
                 int64_t h);

// ImageDiff.ets highlightDifferences('PSNR')'s sum (per pixel the mean of the four squared channel differences,
// summed over all pixels), exact; the caller takes 10 * log10(255^2 / (sum / (w * h))). -1 for bad arguments.
double PsnrSum(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w, int64_t h);

}  // namespace itb
