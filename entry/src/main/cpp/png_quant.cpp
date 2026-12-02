// Port of PngEncoder.ets medianCut + refinePalette + mapPixels (+ nearest) for the PNG_QUANT path. The output (palette
// and indices) is the ArkTS one byte for byte: every JavaScript number is a double or an exact integer here, the
// Float32Array error rows of the dither are float rows (each += is a double sum stored as float), Math.round is
// JsRound (round half up) and CMakeLists sets -ffp-contract=off for this file (no fused multiply-add).
// Speed-ups that change nothing in the result:
//  - medianCut keeps each box's channel ranges (computed once when the box is made) instead of rescanning every key
//    of every box on every split, and sorts a box with a stable counting sort (the channel values are 0..31; the
//    ArkTS Array.prototype.sort is stable too, so equal keys keep their order)
//  - nearest compares integer distances (all exact in JavaScript as well)
#include "png_quant.h"

#include <algorithm>
#include <climits>
#include <cstring>
#include <cmath>
#include <utility>

namespace itb {
namespace {

constexpr int kKeyBits = 19;
constexpr int kKeys = 1 << kKeyBits;

inline int KeyOf(int r, int g, int b, int a) {
    return ((r >> 3) << 14) | ((g >> 3) << 9) | ((b >> 3) << 4) | (a >> 4);
}

// 5-bit channels; alpha (4 bits) doubled so every channel spans 0..31
inline int ChOf(int k, int c) {
    switch (c) {
        case 0:
            return (k >> 14) & 31;
        case 1:
            return (k >> 9) & 31;
        case 2:
            return (k >> 4) & 31;
        default:
            return (k & 15) * 2;
    }
}

// JavaScript Math.round for finite values: the nearest integer, halves rounded up
inline double JsRound(double v) {
    const double f = std::floor(v);
    return v - f >= 0.5 ? f + 1 : f;
}

struct Box {
    std::vector<int32_t> keys;
    // a sum of histogram counts (an exact integer in JavaScript too)
    int64_t count = 0;
    int mn[4] = {31, 31, 31, 31};
    int mx[4] = {0, 0, 0, 0};

    void Ranges() {
        for (int c = 0; c < 4; c++) {
            mn[c] = 31;
            mx[c] = 0;
        }
        for (const int32_t k : keys) {
            for (int c = 0; c < 4; c++) {
                const int v = ChOf(k, c);
                mn[c] = v < mn[c] ? v : mn[c];
                mx[c] = v > mx[c] ? v : mx[c];
            }
        }
    }
};

struct Quant {
    std::vector<uint8_t> palette;
    int size = 0;
    std::vector<int16_t> lookup;
};

inline uint32_t KeyAt(const uint8_t *px, int64_t i) {
    const uint8_t *p = px + i * 4;
    return static_cast<uint32_t>(KeyOf(p[0], p[1], p[2], p[3]));
}

void MedianCut(const uint8_t *px, int64_t n, int maxColors, Quant &q) {
    std::vector<uint32_t> hist(kKeys, 0);
    for (int64_t i = 0; i < n; i++) {
        hist[KeyAt(px, i)]++;
    }
    std::vector<Box> boxes(1);
    for (int k = 0; k < kKeys; k++) {
        if (hist[k] > 0) {
            boxes[0].keys.push_back(k);
            boxes[0].count += hist[k];
        }
    }
    boxes[0].Ranges();
    std::vector<int32_t> sorted;
    while (static_cast<int>(boxes.size()) < maxColors) {
        int best = -1;
        double bestScore = 0;
        int bestCh = 0;
        for (size_t bi = 0; bi < boxes.size(); bi++) {
            const Box &b = boxes[bi];
            if (b.keys.size() < 2) {
                continue;
            }
            const double root = std::sqrt(static_cast<double>(b.count));
            for (int c = 0; c < 4; c++) {
                // weight the range by the population so busy boxes split first
                const double score = static_cast<double>(b.mx[c] - b.mn[c]) * root;
                if (score > bestScore) {
                    bestScore = score;
                    best = static_cast<int>(bi);
                    bestCh = c;
                }
            }
        }
        if (best < 0) {
            break;
        }
        Box &b = boxes[static_cast<size_t>(best)];
        const int c = bestCh;
        // stable counting sort on the channel value (b.keys.sort((x, y) => chOf(x, c) - chOf(y, c)))
        size_t start[33] = {0};
        for (const int32_t k : b.keys) {
            start[ChOf(k, c) + 1]++;
        }
        for (int v = 0; v < 32; v++) {
            start[v + 1] += start[v];
        }
        sorted.resize(b.keys.size());
        for (const int32_t k : b.keys) {
            sorted[start[ChOf(k, c)]++] = k;
        }
        b.keys.swap(sorted);
        // weighted median
        int64_t acc = 0;
        size_t cut = 1;
        for (size_t i = 0; i + 1 < b.keys.size(); i++) {
            acc += hist[static_cast<size_t>(b.keys[i])];
            if (acc * 2 >= b.count) {
                cut = i + 1;
                break;
            }
            cut = i + 1;
        }
        Box left;
        Box right;
        left.keys.assign(b.keys.begin(), b.keys.begin() + static_cast<std::ptrdiff_t>(cut));
        right.keys.assign(b.keys.begin() + static_cast<std::ptrdiff_t>(cut), b.keys.end());
        for (const int32_t k : left.keys) {
            left.count += hist[static_cast<size_t>(k)];
        }
        right.count = b.count - left.count;
        left.Ranges();
        right.Ranges();
        // boxes.splice(best, 1, left, right)
        boxes[static_cast<size_t>(best)] = std::move(left);
        boxes.insert(boxes.begin() + best + 1, std::move(right));
    }
    q.size = static_cast<int>(boxes.size());
    q.lookup.assign(kKeys, 0);
    for (size_t bi = 0; bi < boxes.size(); bi++) {
        for (const int32_t k : boxes[bi].keys) {
            q.lookup[static_cast<size_t>(k)] = static_cast<int16_t>(bi);
        }
    }
    // exact colour averages per box (sums of bytes: exact in a double)
    std::vector<double> sums(static_cast<size_t>(q.size) * 5, 0.0);
    for (int64_t i = 0; i < n; i++) {
        const uint8_t *p = px + i * 4;
        double *s = sums.data() + static_cast<size_t>(q.lookup[KeyAt(px, i)]) * 5;
        s[0] += p[0];
        s[1] += p[1];
        s[2] += p[2];
        s[3] += p[3];
        s[4] += 1;
    }
    q.palette.assign(static_cast<size_t>(q.size) * 4, 0);
    for (int bi = 0; bi < q.size; bi++) {
        const double *s = sums.data() + static_cast<size_t>(bi) * 5;
        const double cnt = s[4] > 1 ? s[4] : 1;
        for (int c = 0; c < 4; c++) {
            q.palette[static_cast<size_t>(bi) * 4 + c] = static_cast<uint8_t>(JsRound(s[c] / cnt));
        }
    }
}

// the first palette entry with the smallest weighted distance
inline int Nearest(const uint8_t *pal, int size, int r, int g, int b, int a) {
    int best = 0;
    int bd = INT_MAX;
    for (int i = 0; i < size; i++) {
        const uint8_t *p = pal + i * 4;
        const int dr = p[0] - r;
        const int dg = p[1] - g;
        const int db = p[2] - b;
        const int da = p[3] - a;
        const int d = dr * dr * 2 + dg * dg * 4 + db * db + da * da * 3;
        if (d < bd) {
            bd = d;
            best = i;
        }
    }
    return best;
}

void RefinePalette(const uint8_t *px, int64_t n, Quant &q, int passes) {
    if (passes <= 0 || q.size <= 1) {
        return;
    }
    const int64_t stride = n / 65536 > 1 ? n / 65536 : 1;
    std::vector<double> sums(static_cast<size_t>(q.size) * 4);
    std::vector<uint32_t> counts(static_cast<size_t>(q.size));
    for (int pass = 0; pass < passes; pass++) {
        std::fill(sums.begin(), sums.end(), 0.0);
        std::fill(counts.begin(), counts.end(), 0u);
        for (int64_t i = 0; i < n; i += stride) {
            const uint8_t *p = px + i * 4;
            const int k = Nearest(q.palette.data(), q.size, p[0], p[1], p[2], p[3]);
            double *s = sums.data() + static_cast<size_t>(k) * 4;
            s[0] += p[0];
            s[1] += p[1];
            s[2] += p[2];
            s[3] += p[3];
            counts[static_cast<size_t>(k)]++;
        }
        for (int k = 0; k < q.size; k++) {
            if (counts[static_cast<size_t>(k)] > 0) {
                for (int c = 0; c < 4; c++) {
                    q.palette[static_cast<size_t>(k) * 4 + c] = static_cast<uint8_t>(
                        JsRound(sums[static_cast<size_t>(k) * 4 + c] / static_cast<double>(counts[static_cast<size_t>(k)])));
                }
            }
        }
    }
}

inline int Clamp8(double v) {
    return v < 0 ? 0 : (v > 255 ? 255 : static_cast<int>(JsRound(v)));
}

// a Float32Array element += a double: the sum in double, stored as float
inline void AddF(float &dst, double v) {
    dst = static_cast<float>(static_cast<double>(dst) + v);
}

void MapPixels(const uint8_t *px, int64_t w, int64_t h, const Quant &q, bool dither, std::vector<uint16_t> &out) {
    const int64_t n = w * h;
    out.assign(static_cast<size_t>(n), 0);
    if (!dither) {
        for (int64_t i = 0; i < n; i++) {
            out[static_cast<size_t>(i)] = static_cast<uint16_t>(q.lookup[KeyAt(px, i)]);
        }
        return;
    }
    std::vector<int16_t> cache(kKeys, -1);
    std::vector<float> curBuf(static_cast<size_t>((w + 2) * 4), 0.0f);
    std::vector<float> nextBuf(static_cast<size_t>((w + 2) * 4), 0.0f);
    float *cur = curBuf.data();
    float *next = nextBuf.data();
    const uint8_t *pal = q.palette.data();
    for (int64_t y = 0; y < h; y++) {
        for (int64_t x = 0; x < w; x++) {
            const uint8_t *p = px + (y * w + x) * 4;
            const int64_t e = (x + 1) * 4;
            int v4[4];
            for (int c = 0; c < 4; c++) {
                v4[c] = Clamp8(static_cast<double>(p[c]) + static_cast<double>(cur[e + c]));
            }
            const int k = KeyOf(v4[0], v4[1], v4[2], v4[3]);
            int idx = cache[static_cast<size_t>(k)];
            if (idx < 0) {
                idx = Nearest(pal, q.size, v4[0], v4[1], v4[2], v4[3]);
                cache[static_cast<size_t>(k)] = static_cast<int16_t>(idx);
            }
            out[static_cast<size_t>(y * w + x)] = static_cast<uint16_t>(idx);
            for (int c = 0; c < 4; c++) {
                const double v = static_cast<double>(v4[c] - pal[idx * 4 + c]);
                AddF(cur[e + 4 + c], v * 7 / 16);
                AddF(next[e - 4 + c], v * 3 / 16);
                AddF(next[e + c], v * 5 / 16);
                AddF(next[e + 4 + c], v / 16);
            }
        }
        std::swap(cur, next);
        std::fill(next, next + (w + 2) * 4, 0.0f);
    }
}

// PngEncoder.ets bitsFor
int BitsFor(int colors) {
    if (colors <= 2) {
        return 1;
    }
    if (colors <= 4) {
        return 2;
    }
    return colors <= 16 ? 4 : 8;
}

inline void PutInt32Be(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 24);
    p[1] = static_cast<uint8_t>(v >> 16);
    p[2] = static_cast<uint8_t>(v >> 8);
    p[3] = static_cast<uint8_t>(v);
}

}  // namespace

// PngEncoder.ets paletteResult(idx, w, h, palette, size, adaptive = false) + packIndices + filterRows (filter type
// 0 on every row) + packResult (DataView setInt32: big-endian)
static void PngPaletteResult(std::vector<uint16_t> &idx, int64_t w, int64_t h, const std::vector<uint8_t> &palette,
                             std::vector<uint8_t> &out) {
    const int size = static_cast<int>(palette.size() / 4);
    // transparent entries first keeps tRNS short (Array.prototype.sort is stable)
    std::vector<int> order(static_cast<size_t>(size));
    for (int i = 0; i < size; i++) {
        order[static_cast<size_t>(i)] = i;
    }
    std::stable_sort(order.begin(), order.end(),
                     [&palette](int x, int y) { return palette[x * 4 + 3] < palette[y * 4 + 3]; });
    std::vector<uint16_t> remap(static_cast<size_t>(size));
    std::vector<uint8_t> pal(static_cast<size_t>(size) * 4);
    for (int ni = 0; ni < size; ni++) {
        const int old = order[static_cast<size_t>(ni)];
        remap[static_cast<size_t>(old)] = static_cast<uint16_t>(ni);
        std::memcpy(pal.data() + ni * 4, palette.data() + old * 4, 4);
    }
    for (uint16_t &v : idx) {
        v = remap[v];
    }
    const int bits = BitsFor(size);
    const int64_t rowBytes = (w * bits + 7) / 8;
    const int64_t filteredLen = (rowBytes + 1) * h;
    out.assign(static_cast<size_t>(16 + size * 4 + filteredLen), 0);
    PutInt32Be(out.data(), 3);
    PutInt32Be(out.data() + 4, static_cast<uint32_t>(bits));
    PutInt32Be(out.data() + 8, static_cast<uint32_t>(size));
    PutInt32Be(out.data() + 12, static_cast<uint32_t>(filteredLen));
    std::memcpy(out.data() + 16, pal.data(), pal.size());
    uint8_t *rows = out.data() + 16 + pal.size();
    const int perByte = 8 / bits;
    for (int64_t y = 0; y < h; y++) {
        // filter type byte 0, then the packed row
        uint8_t *row = rows + y * (rowBytes + 1) + 1;
        const uint16_t *src = idx.data() + y * w;
        if (bits == 8) {
            for (int64_t x = 0; x < w; x++) {
                row[x] = static_cast<uint8_t>(src[x]);
            }
        } else {
            for (int64_t x = 0; x < w; x++) {
                const int shift = 8 - bits * (static_cast<int>(x % perByte) + 1);
                row[x / perByte] = static_cast<uint8_t>(row[x / perByte] | (src[x] << shift));
            }
        }
    }
}

bool PngQuantPrepared(const uint8_t *px, size_t len, int64_t w, int64_t h, int colors, int passes, bool dither,
                      std::vector<uint8_t> &out) {
    std::vector<uint8_t> palette;
    std::vector<uint16_t> idx;
    if (colors > 256 || !PngQuantize(px, len, w, h, colors, passes, dither, palette, idx)) {
        return false;
    }
    // the filtered rows' length is an Int32 in the header
    const int64_t rowBytes = (w * BitsFor(static_cast<int>(palette.size() / 4)) + 7) / 8;
    if ((rowBytes + 1) * h > INT32_MAX) {
        return false;
    }
    PngPaletteResult(idx, w, h, palette, out);
    return true;
}

bool PngQuantize(const uint8_t *px, size_t len, int64_t w, int64_t h, int colors, int passes, bool dither,
                 std::vector<uint8_t> &palette, std::vector<uint16_t> &indices) {
    if (px == nullptr || w <= 0 || h <= 0 || w > (int64_t(1) << 30) || h > (int64_t(1) << 30) || colors < 2 ||
        colors > 1024 || passes < 0 || passes > 64) {
        return false;
    }
    const uint64_t need = static_cast<uint64_t>(w) * static_cast<uint64_t>(h) * 4u;
    if (need / 4u / static_cast<uint64_t>(w) != static_cast<uint64_t>(h) || len < need) {
        return false;
    }
    const int64_t n = w * h;
    Quant q;
    MedianCut(px, n, colors, q);
    RefinePalette(px, n, q, passes);
    MapPixels(px, w, h, q, dither, indices);
    palette.swap(q.palette);
    return true;
}

}  // namespace itb
