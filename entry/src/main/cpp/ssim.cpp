// Port of ImageDiff.ets ssimMap + mean for one channel. Every Float32Array of the ArkTS code is a float here and
// every JavaScript expression is evaluated in double, in the same order, so the score matches the ArkTS one (no
// fused multiply-add: CMakeLists sets -ffp-contract=off for this file). The blurred maps are streamed row by row
// (a ring of horizontally blurred rows) instead of being kept whole, which changes nothing in the arithmetic.
#include "ssim.h"

#include <algorithm>
#include <cmath>
#include <system_error>
#include <thread>
#include <vector>

namespace itb {
namespace {

constexpr double kC1 = 6.5025;
constexpr double kC2 = 58.5225;
constexpr double kEpsilon = 1e-6;
constexpr double kSigma = 1.5;

// gaussianKernel: Float32Array k, sum over the stored floats, k[i] /= sum stored as float again
std::vector<float> GaussianKernel(int size) {
    std::vector<float> k(size);
    const double c = (size - 1) / 2.0;
    double sum = 0;
    for (int i = 0; i < size; i++) {
        const double x = i - c;
        k[i] = static_cast<float>(std::exp(-(x * x) / (2 * kSigma * kSigma)));
        sum += static_cast<double>(k[i]);
    }
    for (int i = 0; i < size; i++) {
        k[i] = static_cast<float>(static_cast<double>(k[i]) / sum);
    }
    return k;
}

int64_t Reflect101(int64_t i, int64_t n) {
    if (n == 1) {
        return 0;
    }
    int64_t p = i;
    while (p < 0 || p >= n) {
        p = p < 0 ? -p : 2 * n - 2 - p;
    }
    return p;
}

int OddAtMost(int64_t v) {
    const int64_t c = std::min<int64_t>(11, std::max<int64_t>(1, v));
    return static_cast<int>(c % 2 == 0 ? std::max<int64_t>(1, c - 1) : c);
}

// the five maps blurred by ssimMap: a, b, a*a, b*b, a*b (all exact in float: products of bytes)
constexpr int kMaps = 5;

class SsimRunner {
public:
    SsimRunner(const uint8_t *first, const uint8_t *second, int64_t w, int64_t h, int c)
        : first_(first), second_(second), w_(w), h_(h), c_(c), kx_(GaussianKernel(OddAtMost(w))),
          ky_(GaussianKernel(OddAtMost(h))) {
        rx_ = (static_cast<int64_t>(kx_.size()) - 1) / 2;
        ry_ = (static_cast<int64_t>(ky_.size()) - 1) / 2;
        slots_ = static_cast<int64_t>(ky_.size());
        ring_.assign(static_cast<size_t>(slots_ * kMaps * w_), 0.0f);
        tags_.assign(static_cast<size_t>(slots_), -1);
        bx_.resize(static_cast<size_t>(w_ * static_cast<int64_t>(kx_.size())));
        const int64_t kxl = static_cast<int64_t>(kx_.size());
        for (int64_t x = 0; x < w_; x++) {
            for (int64_t t = 0; t < kxl; t++) {
                bx_[static_cast<size_t>(x * kxl + t)] = Reflect101(x + t - rx_, w_);
            }
        }
        srcRow_.assign(static_cast<size_t>(kMaps * w_), 0.0f);
        acc_.assign(static_cast<size_t>(w_), 0.0);
    }

    double Run() {
        const int64_t kyl = static_cast<int64_t>(ky_.size());
        std::vector<float> out(static_cast<size_t>(kMaps * w_));
        std::vector<const float *> rows(static_cast<size_t>(kyl));
        double total = 0;
        for (int64_t y = 0; y < h_; y++) {
            for (int64_t t = 0; t < kyl; t++) {
                rows[static_cast<size_t>(t)] = Row(Reflect101(y + t - ry_, h_));
            }
            // blur vertical pass: out[y] starts at 0 and adds ky[t] * tmp[reflect(y + t - ry)] (stored as float)
            std::fill(out.begin(), out.end(), 0.0f);
            for (int64_t t = 0; t < kyl; t++) {
                const double kt = static_cast<double>(ky_[static_cast<size_t>(t)]);
                const float *r = rows[static_cast<size_t>(t)];
                for (int64_t i = 0; i < kMaps * w_; i++) {
                    out[static_cast<size_t>(i)] = static_cast<float>(
                        static_cast<double>(out[static_cast<size_t>(i)]) + static_cast<double>(r[i]) * kt);
                }
            }
            const float *ma = out.data();
            const float *mb = ma + w_;
            const float *va = mb + w_;
            const float *vb = va + w_;
            const float *cov = vb + w_;
            for (int64_t x = 0; x < w_; x++) {
                const double a = ma[x];
                const double b = mb[x];
                const double ma2 = a * a;
                const double mb2 = b * b;
                const double mab = a * b;
                const double sa = std::max(0.0, static_cast<double>(va[x]) - ma2);
                const double sb = std::max(0.0, static_cast<double>(vb[x]) - mb2);
                const double sab = static_cast<double>(cov[x]) - mab;
                const double num = (2 * mab + kC1) * (2 * sab + kC2);
                const double den = (ma2 + mb2 + kC1) * (sa + sb + kC2) + kEpsilon;
                const float res = static_cast<float>(std::min(1.0, std::max(0.0, num / den)));
                // mean(): the float map summed in index order
                total += static_cast<double>(res);
            }
        }
        return total / static_cast<double>(w_ * h_);
    }

private:
    // the horizontally blurred row y of the five maps (blur's first pass: a double sum stored as float)
    const float *Row(int64_t y) {
        const int64_t slot = y % slots_;
        float *dst = ring_.data() + slot * kMaps * w_;
        if (tags_[static_cast<size_t>(slot)] == y) {
            return dst;
        }
        tags_[static_cast<size_t>(slot)] = y;
        float *sa = srcRow_.data();
        float *sb = sa + w_;
        float *saa = sb + w_;
        float *sbb = saa + w_;
        float *sab = sbb + w_;
        const size_t base = static_cast<size_t>(y * w_) * 4 + static_cast<size_t>(c_);
        for (int64_t x = 0; x < w_; x++) {
            const float a = first_[base + static_cast<size_t>(x) * 4];
            const float b = second_[base + static_cast<size_t>(x) * 4];
            sa[x] = a;
            sb[x] = b;
            saa[x] = static_cast<float>(static_cast<double>(a) * a);
            sbb[x] = static_cast<float>(static_cast<double>(b) * b);
            sab[x] = static_cast<float>(static_cast<double>(a) * b);
        }
        const int64_t kxl = static_cast<int64_t>(kx_.size());
        // interior columns: the taps run in the outer loop so the compiler vectorises across x; every pixel still
        // adds its terms in the same order t = 0..kxl-1 starting from 0, so the sums are unchanged
        const int64_t lo = std::min(rx_, w_);
        const int64_t hi = std::max(lo, w_ - rx_);
        double *acc = acc_.data();
        for (int m = 0; m < kMaps; m++) {
            const float *src = srcRow_.data() + m * w_;
            float *o = dst + m * w_;
            // border columns through the reflect-101 table
            for (int64_t x = 0; x < w_; x = x + 1 == lo ? hi : x + 1) {
                double s = 0;
                const int64_t off = x * kxl;
                for (int64_t t = 0; t < kxl; t++) {
                    s += static_cast<double>(src[bx_[static_cast<size_t>(off + t)]]) *
                         static_cast<double>(kx_[static_cast<size_t>(t)]);
                }
                o[x] = static_cast<float>(s);
            }
            std::fill(acc + lo, acc + hi, 0.0);
            for (int64_t t = 0; t < kxl; t++) {
                const double k = static_cast<double>(kx_[static_cast<size_t>(t)]);
                const float *s = src + t - rx_;
                for (int64_t x = lo; x < hi; x++) {
                    acc[x] += static_cast<double>(s[x]) * k;
                }
            }
            for (int64_t x = lo; x < hi; x++) {
                o[x] = static_cast<float>(acc[x]);
            }
        }
        return dst;
    }

    const uint8_t *first_;
    const uint8_t *second_;
    int64_t w_;
    int64_t h_;
    int c_;
    std::vector<float> kx_;
    std::vector<float> ky_;
    int64_t rx_ = 0;
    int64_t ry_ = 0;
    int64_t slots_ = 1;
    std::vector<float> ring_;
    std::vector<int64_t> tags_;
    std::vector<int64_t> bx_;
    std::vector<float> srcRow_;
    std::vector<double> acc_;
};

}  // namespace

// two buffers of at least w * h * 4 bytes (w * h * 4 without overflow: 1 << 30 pixels per side is far beyond a few GB)
static bool Fits(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w, int64_t h) {
    if (first == nullptr || second == nullptr || w <= 0 || h <= 0 || w > (int64_t(1) << 30) ||
        h > (int64_t(1) << 30)) {
        return false;
    }
    const uint64_t need = static_cast<uint64_t>(w) * static_cast<uint64_t>(h) * 4u;
    return need / 4u / static_cast<uint64_t>(w) == static_cast<uint64_t>(h) && firstLen >= need && secondLen >= need;
}

double SsimChannel(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w,
                   int64_t h, int c) {
    if (c < 0 || c > 3 || !Fits(first, firstLen, second, secondLen, w, h)) {
        return -1;
    }
    SsimRunner runner(first, second, w, h, c);
    return runner.Run();
}

double SsimTotal(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w,
                 int64_t h) {
    if (!Fits(first, firstLen, second, secondLen, w, h)) {
        return -1;
    }
    double scores[4] = {0, 0, 0, 0};
    std::vector<std::thread> threads;
    for (int c = 0; c < 4; c++) {
        auto run = [&scores, first, second, w, h, c]() { scores[c] = SsimRunner(first, second, w, h, c).Run(); };
        try {
            threads.emplace_back(run);
        } catch (const std::system_error &) {
            run();  // no thread available: this channel on the calling thread
        }
    }
    for (std::thread &t : threads) {
        t.join();
    }
    // the ArkTS total: 0 + s0 + s1 + s2 + s3, in channel order
    double total = 0;
    for (double v : scores) {
        total += v;
    }
    return total;
}

double PsnrSum(const uint8_t *first, size_t firstLen, const uint8_t *second, size_t secondLen, int64_t w, int64_t h) {
    if (!Fits(first, firstLen, second, secondLen, w, h)) {
        return -1;
    }
    // each perPixel value (sum of 4 squared differences) / 4 is exact in float and every partial sum of quarters
    // stays below 2^51, so the integer total / 4 is the ArkTS double sum bit for bit
    const size_t n = static_cast<size_t>(w) * static_cast<size_t>(h) * 4u;
    uint64_t total = 0;
    for (size_t i = 0; i < n; i++) {
        const int d = static_cast<int>(first[i]) - static_cast<int>(second[i]);
        total += static_cast<uint32_t>(d * d);
    }
    return static_cast<double>(total) / 4.0;
}

}  // namespace itb
