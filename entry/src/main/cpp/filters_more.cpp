// Heavy filter kernels run natively (called from the filter TaskPool worker through napi imageOp): morphology
// (Aire.morphology: box / circle kernels, REFLECT_101 borders) and Canny (OpenCV's Sobel + non-maximum suppression +
// hysteresis on the grey image). Pixels are straight RGBA floats 0..1.
#include "filters_more.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>

namespace itb {
namespace {

inline int Reflect101(int i, int n) {
    if (n == 1) {
        return 0;
    }
    while (i < 0 || i >= n) {
        if (i < 0) {
            i = -i;
        }
        if (i >= n) {
            i = 2 * n - 2 - i;
        }
    }
    return i;
}

// van Herk / Gil-Werman sliding extreme over windows [x - anchor, x - anchor + k - 1]
class Slider {
public:
    void Run(const float *in, int n, int stride, int k, bool isMax, float *out, int ostride) {
        if (k <= 1) {
            for (int x = 0; x < n; x++) {
                out[x * ostride] = in[x * stride];
            }
            return;
        }
        int anchor = k / 2;
        int m = n + k - 1;
        p_.resize(m);
        g_.resize(m);
        h_.resize(m);
        for (int j = 0; j < m; j++) {
            p_[j] = in[Reflect101(j - anchor, n) * stride];
        }
        for (int j = 0; j < m; j++) {
            g_[j] = (j % k == 0) ? p_[j] : Ext(g_[j - 1], p_[j], isMax);
        }
        for (int j = m - 1; j >= 0; j--) {
            h_[j] = (j == m - 1 || (j + 1) % k == 0) ? p_[j] : Ext(h_[j + 1], p_[j], isMax);
        }
        for (int x = 0; x < n; x++) {
            out[x * ostride] = Ext(h_[x], g_[x + k - 1], isMax);
        }
    }

private:
    static inline float Ext(float a, float b, bool isMax) {
        return isMax ? (a > b ? a : b) : (a < b ? a : b);
    }
    std::vector<float> p_, g_, h_;
};

// one dilation (isMax) or erosion of channel c (stride 4)
void Morph1(const std::vector<float> &src, std::vector<float> &dst, int w, int h, int c, int size, bool circle,
            bool isMax) {
    Slider s;
    if (!circle) {
        std::vector<float> tmp(static_cast<size_t>(w) * h);
        std::vector<float> line(w);
        for (int y = 0; y < h; y++) {
            s.Run(&src[static_cast<size_t>(y) * w * 4 + c], w, 4, size, isMax, &tmp[static_cast<size_t>(y) * w], 1);
        }
        for (int x = 0; x < w; x++) {
            s.Run(&tmp[x], h, w, size, isMax, &dst[static_cast<size_t>(x) * 4 + c], w * 4);
        }
        return;
    }
    // a disc of diameter `size`: per row offset dy, a horizontal run of half width hw(dy)
    double r = (size - 1) / 2.0;
    int ir = static_cast<int>(std::floor(r));
    std::vector<int> half(2 * ir + 1);
    for (int dy = -ir; dy <= ir; dy++) {
        half[dy + ir] = static_cast<int>(std::floor(std::sqrt(std::max(0.0, r * r - dy * dy)) + 1e-6));
    }
    std::vector<float> row(w);
    std::vector<float> acc(w);
    std::vector<float> line(w);
    for (int y = 0; y < h; y++) {
        std::fill(acc.begin(), acc.end(), isMax ? -1e30f : 1e30f);
        for (int dy = -ir; dy <= ir; dy++) {
            int sy = Reflect101(y + dy, h);
            int k = 2 * half[dy + ir] + 1;
            s.Run(&src[static_cast<size_t>(sy) * w * 4 + c], w, 4, k, isMax, row.data(), 1);
            for (int x = 0; x < w; x++) {
                acc[x] = isMax ? std::max(acc[x], row[x]) : std::min(acc[x], row[x]);
            }
        }
        for (int x = 0; x < w; x++) {
            dst[(static_cast<size_t>(y) * w + x) * 4 + c] = acc[x];
        }
    }
}

void Morph(const std::vector<float> &src, std::vector<float> &dst, int w, int h, int channels, int size, bool circle,
           bool isMax) {
    dst = src;
    for (int c = 0; c < channels; c++) {
        Morph1(src, dst, w, h, c, size, circle, isMax);
    }
}

// op: 0 dilate, 1 erode, 2 opening, 3 closing, 4 top hat, 5 black hat, 6 gradient
void Morphology(std::vector<float> &px, int w, int h, int op, int size, bool circle) {
    size = std::max(1, size);
    bool alpha = false;
    for (size_t i = 3; i < px.size(); i += 4) {
        if (px[i] < 0.999f) {
            alpha = true;
            break;
        }
    }
    int ch = alpha ? 4 : 3;
    std::vector<float> a;
    std::vector<float> b;
    switch (op) {
        case 0:
            Morph(px, a, w, h, ch, size, circle, true);
            px.swap(a);
            break;
        case 1:
            Morph(px, a, w, h, ch, size, circle, false);
            px.swap(a);
            break;
        case 2:
        case 4:
            Morph(px, a, w, h, ch, size, circle, false);
            Morph(a, b, w, h, ch, size, circle, true);
            if (op == 2) {
                px.swap(b);
            } else {
                for (size_t i = 0; i < px.size(); i++) {
                    if ((i & 3) < static_cast<size_t>(ch)) {
                        px[i] = std::max(0.0f, px[i] - b[i]);
                    }
                }
            }
            break;
        case 3:
        case 5:
            Morph(px, a, w, h, ch, size, circle, true);
            Morph(a, b, w, h, ch, size, circle, false);
            if (op == 3) {
                px.swap(b);
            } else {
                for (size_t i = 0; i < px.size(); i++) {
                    if ((i & 3) < static_cast<size_t>(ch)) {
                        px[i] = std::max(0.0f, b[i] - px[i]);
                    }
                }
            }
            break;
        default:
            Morph(px, a, w, h, ch, size, circle, true);
            Morph(px, b, w, h, ch, size, circle, false);
            for (size_t i = 0; i < px.size(); i++) {
                if ((i & 3) < static_cast<size_t>(ch)) {
                    px[i] = std::max(0.0f, a[i] - b[i]);
                }
            }
            break;
    }
}

// cv::Canny(gray, edges, t1, t2) with the default 3x3 aperture and the L1 gradient
void Canny(std::vector<float> &px, int w, int h, float t1, float t2) {
    size_t n = static_cast<size_t>(w) * h;
    std::vector<int> gray(n);
    for (size_t i = 0; i < n; i++) {
        int r = static_cast<int>(std::lround(std::min(1.0f, std::max(0.0f, px[i * 4])) * 255));
        int g = static_cast<int>(std::lround(std::min(1.0f, std::max(0.0f, px[i * 4 + 1])) * 255));
        int b = static_cast<int>(std::lround(std::min(1.0f, std::max(0.0f, px[i * 4 + 2])) * 255));
        gray[i] = (r * 4899 + g * 9617 + b * 1868 + 8192) >> 14;
    }
    std::vector<int> dx(n), dy(n), mag(n);
    for (int y = 0; y < h; y++) {
        int y0 = Reflect101(y - 1, h);
        int y2 = Reflect101(y + 1, h);
        for (int x = 0; x < w; x++) {
            int x0 = Reflect101(x - 1, w);
            int x2 = Reflect101(x + 1, w);
            auto G = [&](int yy, int xx) { return gray[static_cast<size_t>(yy) * w + xx]; };
            int gx = (G(y0, x2) + 2 * G(y, x2) + G(y2, x2)) - (G(y0, x0) + 2 * G(y, x0) + G(y2, x0));
            int gy = (G(y2, x0) + 2 * G(y2, x) + G(y2, x2)) - (G(y0, x0) + 2 * G(y0, x) + G(y0, x2));
            size_t i = static_cast<size_t>(y) * w + x;
            dx[i] = gx;
            dy[i] = gy;
            mag[i] = std::abs(gx) + std::abs(gy);
        }
    }
    float lowF = std::min(t1, t2);
    float highF = std::max(t1, t2);
    int low = static_cast<int>(std::floor(lowF));
    int high = static_cast<int>(std::floor(highF));
    // 0 = not an edge, 1 = weak candidate, 2 = strong edge
    std::vector<uint8_t> map(n, 0);
    std::vector<size_t> stack;
    const int kShift = 15;
    const int64_t kTg22 = static_cast<int64_t>(0.4142135623730950488016887242097 * (1 << kShift) + 0.5);
    auto M = [&](int yy, int xx) -> int {
        if (yy < 0 || yy >= h || xx < 0 || xx >= w) {
            return 0;
        }
        return mag[static_cast<size_t>(yy) * w + xx];
    };
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t i = static_cast<size_t>(y) * w + x;
            int m = mag[i];
            if (m <= low) {
                continue;
            }
            int xs = dx[i];
            int ys = dy[i];
            int64_t ax = std::abs(xs);
            int64_t ay = static_cast<int64_t>(std::abs(ys)) << kShift;
            int64_t tg22x = ax * kTg22;
            bool isMax = false;
            if (ay < tg22x) {
                isMax = m > M(y, x - 1) && m >= M(y, x + 1);
            } else {
                int64_t tg67x = tg22x + (ax << (kShift + 1));
                if (ay > tg67x) {
                    isMax = m > M(y - 1, x) && m >= M(y + 1, x);
                } else {
                    int s = (xs ^ ys) < 0 ? -1 : 1;
                    isMax = m > M(y - 1, x - s) && m > M(y + 1, x + s);
                }
            }
            if (!isMax) {
                continue;
            }
            if (m > high) {
                map[i] = 2;
                stack.push_back(i);
            } else {
                map[i] = 1;
            }
        }
    }
    while (!stack.empty()) {
        size_t i = stack.back();
        stack.pop_back();
        int y = static_cast<int>(i / w);
        int x = static_cast<int>(i % w);
        for (int ny = y - 1; ny <= y + 1; ny++) {
            for (int nx = x - 1; nx <= x + 1; nx++) {
                if (ny < 0 || ny >= h || nx < 0 || nx >= w) {
                    continue;
                }
                size_t j = static_cast<size_t>(ny) * w + nx;
                if (map[j] == 1) {
                    map[j] = 2;
                    stack.push_back(j);
                }
            }
        }
    }
    for (size_t i = 0; i < n; i++) {
        float v = map[i] == 2 ? 1.0f : 0.0f;
        px[i * 4] = v;
        px[i * 4 + 1] = v;
        px[i * 4 + 2] = v;
        px[i * 4 + 3] = 1.0f;
    }
}

// a convolution with a flat shaped kernel, done with per-row prefix sums over the kernel's horizontal runs
// shape: 0 disc, 1 cross, 2 ring, 3 star, 4 regular polygon (sides); bloom > 1 boosts channels above threshold first
void ShapeBlur(std::vector<float> &px, int w, int h, int shape, int size, int sides, float bloom, float threshold) {
    size = std::max(1, size);
    double r = size / 2.0;
    int ir = static_cast<int>(std::ceil(r));
    struct Run {
        int dy;
        int x0;
        int x1;
    };
    std::vector<Run> runs;
    long count = 0;
    double ringIn = std::max(0.0, r - std::max(1.0, r / 4.0));
    for (int dy = -ir; dy <= ir; dy++) {
        int start = INT32_MIN;
        for (int dx = -ir; dx <= ir + 1; dx++) {
            bool in = false;
            if (dx <= ir) {
                double fx = dx;
                double fy = dy;
                double d = std::sqrt(fx * fx + fy * fy);
                switch (shape) {
                    case 1:
                        in = (dx == 0 || dy == 0) && d <= r;
                        break;
                    case 2:
                        in = d <= r && d >= ringIn;
                        break;
                    case 3:
                        in = (dx == 0 || dy == 0 || dx == dy || dx == -dy) && d <= r;
                        break;
                    case 4: {
                        int n = std::max(3, sides);
                        double ang = std::atan2(fy, fx);
                        double seg = 2 * M_PI / n;
                        double a = std::fmod(ang + 2 * M_PI, seg) - seg / 2;
                        double lim = r * std::cos(M_PI / n) / std::cos(a);
                        in = d <= lim;
                        break;
                    }
                    default:
                        in = d <= r;
                        break;
                }
            }
            if (in && start == INT32_MIN) {
                start = dx;
            } else if (!in && start != INT32_MIN) {
                runs.push_back({dy, start, dx - 1});
                count += dx - start;
                start = INT32_MIN;
            }
        }
    }
    if (count <= 1) {
        return;
    }
    size_t n = static_cast<size_t>(w) * h;
    std::vector<float> src(px);
    if (bloom > 1.0f) {
        for (size_t i = 0; i < n; i++) {
            for (int c = 0; c < 3; c++) {
                float &v = src[i * 4 + c];
                if (v * 255.0f > threshold) {
                    v *= bloom;
                }
            }
        }
    }
    // prefix sums per row and channel: P[y][x + 1] = sum of row y, columns 0..x (columns clamped at the edges)
    std::vector<double> pre(static_cast<size_t>(h) * (w + 1) * 4);
    for (int y = 0; y < h; y++) {
        double acc[4] = {0, 0, 0, 0};
        size_t base = static_cast<size_t>(y) * (w + 1) * 4;
        for (int c = 0; c < 4; c++) {
            pre[base + c] = 0;
        }
        for (int x = 0; x < w; x++) {
            for (int c = 0; c < 4; c++) {
                acc[c] += src[(static_cast<size_t>(y) * w + x) * 4 + c];
                pre[base + (x + 1) * 4 + c] = acc[c];
            }
        }
    }
    auto rowSum = [&](int y, int x0, int x1, int c) -> double {
        // clamped columns: the parts left of 0 / right of w - 1 repeat the edge pixel
        y = std::min(h - 1, std::max(0, y));
        size_t base = static_cast<size_t>(y) * (w + 1) * 4;
        double s = 0;
        if (x0 < 0) {
            int k = std::min(x1, -1) - x0 + 1;
            s += k * src[(static_cast<size_t>(y) * w) * 4 + c];
            x0 = 0;
        }
        if (x1 > w - 1) {
            int k = x1 - std::max(x0, w) + 1;
            if (k > 0) {
                s += k * src[(static_cast<size_t>(y) * w + w - 1) * 4 + c];
            }
            x1 = w - 1;
        }
        if (x1 >= x0) {
            s += pre[base + (x1 + 1) * 4 + c] - pre[base + x0 * 4 + c];
        }
        return s;
    };
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t o = (static_cast<size_t>(y) * w + x) * 4;
            for (int c = 0; c < 4; c++) {
                double s = 0;
                for (const Run &run : runs) {
                    s += rowSum(y + run.dy, x + run.x0, x + run.x1, c);
                }
                px[o + c] = static_cast<float>(std::min(1.0, std::max(0.0, s / count)));
            }
        }
    }
}

}  // namespace

bool ImageOp(const std::string &name, std::vector<float> &px, int w, int h, const std::vector<double> &p) {
    if (w <= 0 || h <= 0 || px.size() != static_cast<size_t>(w) * h * 4) {
        return false;
    }
    auto P = [&](size_t i, double def) { return i < p.size() ? p[i] : def; };
    if (name == "morph") {
        Morphology(px, w, h, static_cast<int>(P(0, 0)), static_cast<int>(std::lround(P(1, 25))), P(2, 1) != 0);
        return true;
    }
    if (name == "shapeblur") {
        ShapeBlur(px, w, h, static_cast<int>(P(0, 0)), static_cast<int>(std::lround(P(1, 25))),
                  static_cast<int>(P(2, 6)), static_cast<float>(P(3, 1)), static_cast<float>(P(4, 255)));
        return true;
    }
    if (name == "canny") {
        Canny(px, w, h, static_cast<float>(P(0, 100)), static_cast<float>(P(1, 200)));
        return true;
    }
    return false;
}

}  // namespace itb
