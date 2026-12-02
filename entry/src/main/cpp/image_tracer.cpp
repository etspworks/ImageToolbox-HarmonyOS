// Port of feature/svg-maker ImageTracer.kt (see image_tracer.h). The pixel data is kept as the source keeps it:
// signed bytes (value - 128) in R, G, B, A order; kotlin.random.Random (XorWow) is reproduced for the palette.
#include "image_tracer.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <stdexcept>
#include <utility>
#include <vector>

namespace itb {
namespace {

// ------------------------------------------------------------------ kotlin.random.Random(seed: Long) = XorWowRandom
class KotlinRandom {
public:
    explicit KotlinRandom(int64_t seed) {
        int32_t seed1 = static_cast<int32_t>(seed);
        int32_t seed2 = static_cast<int32_t>(seed >> 32);
        x_ = static_cast<uint32_t>(seed1);
        y_ = static_cast<uint32_t>(seed2);
        z_ = 0;
        w_ = 0;
        v_ = ~static_cast<uint32_t>(seed1);
        addend_ = (static_cast<uint32_t>(seed1) << 10) ^ (static_cast<uint32_t>(seed2) >> 4);
        for (int i = 0; i < 64; i++) {
            NextInt();
        }
    }

    int32_t NextInt() {
        uint32_t t = x_;
        t = t ^ (t >> 2);
        x_ = y_;
        y_ = z_;
        z_ = w_;
        uint32_t v0 = v_;
        w_ = v0;
        t = (t ^ (t << 1)) ^ v0 ^ (v0 << 4);
        v_ = t;
        addend_ += 362437u;
        return static_cast<int32_t>(t + addend_);
    }

    int32_t NextBits(int bitCount) {
        uint32_t r = static_cast<uint32_t>(NextInt()) >> (32 - bitCount);
        int32_t mask = -bitCount >> 31;
        return static_cast<int32_t>(r) & mask;
    }

    // nextInt(until)
    int32_t NextInt(int32_t until) {
        if (until <= 0) {
            throw std::runtime_error("random bound must be positive");
        }
        int32_t n = until;
        if ((n & -n) == n) {
            int bitCount = 31 - __builtin_clz(static_cast<uint32_t>(n));
            return NextBits(bitCount);
        }
        int32_t bits = 0;
        int32_t v = 0;
        do {
            bits = static_cast<int32_t>(static_cast<uint32_t>(NextInt()) >> 1);
            v = bits % n;
        } while (static_cast<int32_t>(static_cast<uint32_t>(bits) - static_cast<uint32_t>(v) +
                                      static_cast<uint32_t>(n - 1)) < 0);
        return v;
    }

private:
    uint32_t x_, y_, z_, w_, v_, addend_;
};

// ------------------------------------------------------------------ Java Double.toString
std::string JavaDouble(double d) {
    if (std::isnan(d)) {
        return "NaN";
    }
    if (std::isinf(d)) {
        return d > 0 ? "Infinity" : "-Infinity";
    }
    if (d == 0) {
        return std::signbit(d) ? "-0.0" : "0.0";
    }
    char buf[64];
    int p = 1;
    for (; p <= 17; p++) {
        std::snprintf(buf, sizeof(buf), "%.*e", p - 1, d);
        if (std::strtod(buf, nullptr) == d) {
            break;
        }
    }
    std::string s(buf);
    bool neg = false;
    if (s[0] == '-') {
        neg = true;
        s = s.substr(1);
    }
    size_t ePos = s.find('e');
    std::string mant = s.substr(0, ePos);
    int exp = std::atoi(s.c_str() + ePos + 1);
    std::string digits;
    for (char c : mant) {
        if (c != '.') {
            digits.push_back(c);
        }
    }
    while (digits.size() > 1 && digits.back() == '0') {
        digits.pop_back();
    }
    double a = std::fabs(d);
    std::string out;
    if (a >= 1e-3 && a < 1e7) {
        if (exp >= 0) {
            std::string ip;
            std::string fp;
            for (int i = 0; i <= exp; i++) {
                ip.push_back(i < static_cast<int>(digits.size()) ? digits[i] : '0');
            }
            if (static_cast<int>(digits.size()) > exp + 1) {
                fp = digits.substr(exp + 1);
            } else {
                fp = "0";
            }
            out = ip + "." + fp;
        } else {
            out = "0." + std::string(-exp - 1, '0') + digits;
        }
    } else {
        out = std::string(1, digits[0]) + "." + (digits.size() > 1 ? digits.substr(1) : "0") + "E" +
              std::to_string(exp);
    }
    return neg ? "-" + out : out;
}

// Kotlin Double.roundToInt() (Math.round)
int RoundToInt(double x) {
    if (std::isnan(x)) {
        return 0;
    }
    return static_cast<int>(std::floor(x + 0.5));
}

// ------------------------------------------------------------------ tracer data
const int8_t kPathsDirLookup[16] = {0, 0, 3, 0, 1, 0, 3, 0, 0, 3, 3, 1, 0, 3, 0, 0};
const bool kPathsHolepathLookup[16] = {false, false, false, false, false, false, false, true,
                                        false, false, false, true, false, true, true, false};
const int8_t kPathsCombinedLookup[16][4][4] = {
    {{-1, -1, -1, -1}, {-1, -1, -1, -1}, {-1, -1, -1, -1}, {-1, -1, -1, -1}},
    {{0, 1, 0, -1}, {-1, -1, -1, -1}, {-1, -1, -1, -1}, {0, 2, -1, 0}},
    {{-1, -1, -1, -1}, {-1, -1, -1, -1}, {0, 1, 0, -1}, {0, 0, 1, 0}},
    {{0, 0, 1, 0}, {-1, -1, -1, -1}, {0, 2, -1, 0}, {-1, -1, -1, -1}},
    {{-1, -1, -1, -1}, {0, 0, 1, 0}, {0, 3, 0, 1}, {-1, -1, -1, -1}},
    {{13, 3, 0, 1}, {13, 2, -1, 0}, {7, 1, 0, -1}, {7, 0, 1, 0}},
    {{-1, -1, -1, -1}, {0, 1, 0, -1}, {-1, -1, -1, -1}, {0, 3, 0, 1}},
    {{0, 3, 0, 1}, {0, 2, -1, 0}, {-1, -1, -1, -1}, {-1, -1, -1, -1}},
    {{0, 3, 0, 1}, {0, 2, -1, 0}, {-1, -1, -1, -1}, {-1, -1, -1, -1}},
    {{-1, -1, -1, -1}, {0, 1, 0, -1}, {-1, -1, -1, -1}, {0, 3, 0, 1}},
    {{11, 1, 0, -1}, {14, 0, 1, 0}, {14, 3, 0, 1}, {11, 2, -1, 0}},
    {{-1, -1, -1, -1}, {0, 0, 1, 0}, {0, 3, 0, 1}, {-1, -1, -1, -1}},
    {{0, 0, 1, 0}, {-1, -1, -1, -1}, {0, 2, -1, 0}, {-1, -1, -1, -1}},
    {{-1, -1, -1, -1}, {-1, -1, -1, -1}, {0, 1, 0, -1}, {0, 0, 1, 0}},
    {{0, 1, 0, -1}, {-1, -1, -1, -1}, {-1, -1, -1, -1}, {0, 2, -1, 0}},
    {{-1, -1, -1, -1}, {-1, -1, -1, -1}, {-1, -1, -1, -1}, {-1, -1, -1, -1}}};

const std::vector<std::vector<double>> kGaussianKernels = {
    {0.27901, 0.44198, 0.27901},
    {0.135336, 0.228569, 0.272192, 0.228569, 0.135336},
    {0.086776, 0.136394, 0.178908, 0.195843, 0.178908, 0.136394, 0.086776},
    {0.063327, 0.093095, 0.122589, 0.144599, 0.152781, 0.144599, 0.122589, 0.093095, 0.063327},
    {0.049692, 0.069304, 0.089767, 0.107988, 0.120651, 0.125194, 0.120651, 0.107988, 0.089767, 0.069304,
     0.049692}};

struct ImageData {
    int width;
    int height;
    std::vector<int8_t> data;
};

using Palette = std::vector<std::vector<int8_t>>;
using Grid = std::vector<std::vector<int>>;
using Path = std::vector<std::vector<int>>;            // [x, y, type]
using Internode = std::vector<std::vector<double>>;    // [x, y, direction]
using Segments = std::vector<std::vector<double>>;     // [type, x1, y1, x2, y2, x3, y3]

int8_t RandomPaletteByte(KotlinRandom &r) {
    return static_cast<int8_t>(-128 + r.NextInt(255));
}

int8_t ToByte(double v) {
    if (std::isnan(v)) {
        return 0;
    }
    return static_cast<int8_t>(static_cast<int32_t>(std::floor(v)));
}

ImageData Blur(const ImageData &imgd, float rad, float del) {
    int radius = static_cast<int>(std::floor(static_cast<double>(rad)));
    if (radius < 1) {
        return imgd;
    }
    if (radius > 5) {
        radius = 5;
    }
    int delta = std::abs(static_cast<int>(del));
    if (delta > 1024) {
        delta = 1024;
    }
    ImageData out{imgd.width, imgd.height, std::vector<int8_t>(imgd.data.size())};
    const std::vector<double> &kernel = kGaussianKernels[radius - 1];
    for (int j = 0; j < imgd.height; j++) {
        for (int i = 0; i < imgd.width; i++) {
            double ra = 0, ga = 0, ba = 0, aa = 0, wa = 0;
            for (int k = -radius; k < radius + 1; k++) {
                if (i + k > 0 && i + k < imgd.width) {
                    size_t idx = (static_cast<size_t>(j) * imgd.width + i + k) * 4;
                    double wgt = kernel[k + radius];
                    ra += imgd.data[idx] * wgt;
                    ga += imgd.data[idx + 1] * wgt;
                    ba += imgd.data[idx + 2] * wgt;
                    aa += imgd.data[idx + 3] * wgt;
                    wa += wgt;
                }
            }
            size_t idx = (static_cast<size_t>(j) * imgd.width + i) * 4;
            out.data[idx] = ToByte(ra / wa);
            out.data[idx + 1] = ToByte(ga / wa);
            out.data[idx + 2] = ToByte(ba / wa);
            out.data[idx + 3] = ToByte(aa / wa);
        }
    }
    std::vector<int8_t> hor = out.data;
    for (int j = 0; j < imgd.height; j++) {
        for (int i = 0; i < imgd.width; i++) {
            double ra = 0, ga = 0, ba = 0, aa = 0, wa = 0;
            for (int k = -radius; k < radius + 1; k++) {
                if (j + k > 0 && j + k < imgd.height) {
                    size_t idx = (static_cast<size_t>(j + k) * imgd.width + i) * 4;
                    double wgt = kernel[k + radius];
                    ra += hor[idx] * wgt;
                    ga += hor[idx + 1] * wgt;
                    ba += hor[idx + 2] * wgt;
                    aa += hor[idx + 3] * wgt;
                    wa += wgt;
                }
            }
            size_t idx = (static_cast<size_t>(j) * imgd.width + i) * 4;
            out.data[idx] = ToByte(ra / wa);
            out.data[idx + 1] = ToByte(ga / wa);
            out.data[idx + 2] = ToByte(ba / wa);
            out.data[idx + 3] = ToByte(aa / wa);
        }
    }
    for (size_t idx = 0; idx < out.data.size(); idx += 4) {
        int diff = std::abs(out.data[idx] - imgd.data[idx]) + std::abs(out.data[idx + 1] - imgd.data[idx + 1]) +
                   std::abs(out.data[idx + 2] - imgd.data[idx + 2]) + std::abs(out.data[idx + 3] - imgd.data[idx + 3]);
        if (diff > delta) {
            for (int c = 0; c < 4; c++) {
                out.data[idx + c] = imgd.data[idx + c];
            }
        }
    }
    return out;
}

Palette CreatePalette(int colorNumber, KotlinRandom &random) {
    Palette palette(colorNumber, std::vector<int8_t>(4, 0));
    if (colorNumber < 8) {
        double grayStep = 255.0 / (colorNumber - 1);
        for (int c = 0; c < colorNumber; c++) {
            int gray = RoundToInt(c * grayStep);
            palette[c][0] = static_cast<int8_t>(-128 + gray);
            palette[c][1] = static_cast<int8_t>(-128 + gray);
            palette[c][2] = static_cast<int8_t>(-128 + gray);
            palette[c][3] = 127;
        }
    } else {
        int q = static_cast<int>(std::floor(std::pow(static_cast<double>(colorNumber), 1.0 / 3.0)));
        int step = static_cast<int>(std::floor(255.0 / (q - 1)));
        int count = 0;
        for (int r = 0; r < q; r++) {
            for (int g = 0; g < q; g++) {
                for (int b = 0; b < q; b++) {
                    palette[count][0] = static_cast<int8_t>(-128 + r * step);
                    palette[count][1] = static_cast<int8_t>(-128 + g * step);
                    palette[count][2] = static_cast<int8_t>(-128 + b * step);
                    palette[count][3] = 127;
                    count++;
                }
            }
        }
        for (int k = count; k < colorNumber; k++) {
            palette[k][0] = RandomPaletteByte(random);
            palette[k][1] = RandomPaletteByte(random);
            palette[k][2] = RandomPaletteByte(random);
            palette[k][3] = RandomPaletteByte(random);
        }
    }
    return palette;
}

Palette SamplePalette(int n, const ImageData &imgd, KotlinRandom &random) {
    Palette palette(n, std::vector<int8_t>(4, 0));
    int pixels = static_cast<int>(imgd.data.size() / 4);
    for (int i = 0; i < n; i++) {
        size_t idx = static_cast<size_t>(random.NextInt(pixels)) * 4;
        for (int c = 0; c < 4; c++) {
            palette[i][c] = imgd.data[idx + c];
        }
    }
    return palette;
}

struct IndexedImage {
    Grid array;
    Palette palette;
    std::vector<std::vector<Segments>> layers;
    int Width() const { return static_cast<int>(array[0].size()) - 2; }
    int Height() const { return static_cast<int>(array.size()) - 2; }
};

IndexedImage ColorQuantization(const ImageData &imgd, const TracerOptions &o) {
    int numberOfColors = static_cast<int>(std::floor(static_cast<double>(o.numberOfColors)));
    float minRatio = o.minColorRatio;
    int cycles = static_cast<int>(std::floor(static_cast<double>(o.colorQuantCycles)));
    KotlinRandom random(static_cast<int64_t>(o.seed));
    Grid arr(imgd.height + 2, std::vector<int>(imgd.width + 2, 0));
    for (int j = 0; j < imgd.height + 2; j++) {
        arr[j][0] = -1;
        arr[j][imgd.width + 1] = -1;
    }
    for (int i = 0; i < imgd.width + 2; i++) {
        arr[0][i] = -1;
        arr[imgd.height + 1][i] = -1;
    }
    Palette pal = o.colorSampling != 0.f ? SamplePalette(numberOfColors, imgd, random)
                                         : CreatePalette(numberOfColors, random);
    ImageData work = imgd;
    if (o.blurRadius > 0.f) {
        work = Blur(work, o.blurRadius, o.blurDelta);
    }
    std::vector<std::vector<int64_t>> acc(pal.size(), std::vector<int64_t>(5, 0));
    double total = static_cast<double>(work.width) * work.height;
    for (int cnt = 0; cnt < cycles; cnt++) {
        if (cnt > 0) {
            for (size_t k = 0; k < pal.size(); k++) {
                if (acc[k][3] > 0) {
                    for (int c = 0; c < 4; c++) {
                        pal[k][c] = static_cast<int8_t>(-128 + acc[k][c] / acc[k][4]);
                    }
                }
                double ratio = static_cast<double>(acc[k][4]) / total;
                if (ratio < minRatio && cnt < cycles - 1) {
                    for (int c = 0; c < 4; c++) {
                        pal[k][c] = RandomPaletteByte(random);
                    }
                }
            }
        }
        for (auto &a : acc) {
            std::fill(a.begin(), a.end(), 0);
        }
        for (int j = 0; j < work.height; j++) {
            for (int i = 0; i < work.width; i++) {
                size_t idx = (static_cast<size_t>(j) * work.width + i) * 4;
                int closestDistance = 256 + 256 + 256 + 256;
                int closest = 0;
                for (size_t k = 0; k < pal.size(); k++) {
                    int d = std::abs(pal[k][0] - work.data[idx]) + std::abs(pal[k][1] - work.data[idx + 1]) +
                            std::abs(pal[k][2] - work.data[idx + 2]) + std::abs(pal[k][3] - work.data[idx + 3]) * 4;
                    if (d < closestDistance) {
                        closestDistance = d;
                        closest = static_cast<int>(k);
                    }
                }
                for (int c = 0; c < 4; c++) {
                    acc[closest][c] += 128 + work.data[idx + c];
                }
                acc[closest][4]++;
                arr[j + 1][i + 1] = closest;
            }
        }
    }
    IndexedImage ii;
    ii.array = std::move(arr);
    ii.palette = std::move(pal);
    return ii;
}

std::vector<Grid> Layering(const IndexedImage &ii) {
    int aw = static_cast<int>(ii.array[0].size());
    int ah = static_cast<int>(ii.array.size());
    std::vector<Grid> layers(ii.palette.size(), Grid(ah, std::vector<int>(aw, 0)));
    for (int j = 1; j < ah - 1; j++) {
        for (int i = 1; i < aw - 1; i++) {
            int v = ii.array[j][i];
            int n1 = ii.array[j - 1][i - 1] == v ? 1 : 0;
            int n2 = ii.array[j - 1][i] == v ? 1 : 0;
            int n3 = ii.array[j - 1][i + 1] == v ? 1 : 0;
            int n4 = ii.array[j][i - 1] == v ? 1 : 0;
            int n5 = ii.array[j][i + 1] == v ? 1 : 0;
            int n6 = ii.array[j + 1][i - 1] == v ? 1 : 0;
            int n7 = ii.array[j + 1][i] == v ? 1 : 0;
            int n8 = ii.array[j + 1][i + 1] == v ? 1 : 0;
            Grid &l = layers[v];
            // the bottom / right neighbours of the last row / column fall on the frame row (index ah / aw - 1 + 1):
            // the source writes them too (its arrays are as large as the indexed image's)
            if (j + 1 < ah && i + 1 < aw) {
                l[j + 1][i + 1] = 1 + n5 * 2 + n8 * 4 + n7 * 8;
            }
            if (n4 == 0 && j + 1 < ah) {
                l[j + 1][i] = 2 + n7 * 4 + n6 * 8;
            }
            if (n2 == 0 && i + 1 < aw) {
                l[j][i + 1] = n3 * 2 + n5 * 4 + 8;
            }
            if (n1 == 0) {
                l[j][i] = n2 * 2 + 4 + n4 * 8;
            }
        }
    }
    return layers;
}

std::vector<Path> PathScan(Grid &arr, float pathomit) {
    std::vector<Path> paths;
    for (size_t j = 0; j < arr.size(); j++) {
        for (size_t i = 0; i < arr[j].size(); i++) {
            int cell = arr[j][i];
            if (cell != 0 && cell != 15) {
                if (cell < 0 || cell > 15) {
                    throw std::runtime_error("bad path cell");
                }
                int px = static_cast<int>(i);
                int py = static_cast<int>(j);
                Path path;
                int dir = kPathsDirLookup[cell];
                bool hole = kPathsHolepathLookup[cell];
                bool finished = false;
                size_t guard = 0;
                while (!finished) {
                    int c = arr[py][px];
                    if (c < 0 || c > 15 || ++guard > 50000000) {
                        throw std::runtime_error("bad path walk");
                    }
                    path.push_back({px - 1, py - 1, c});
                    const int8_t *row = kPathsCombinedLookup[c][dir];
                    arr[py][px] = row[0];
                    dir = row[1];
                    px += row[2];
                    py += row[3];
                    if (py < 0 || py >= static_cast<int>(arr.size()) || px < 0 ||
                        px >= static_cast<int>(arr[py].size())) {
                        throw std::runtime_error("path left the image");
                    }
                    if (px - 1 == path[0][0] && py - 1 == path[0][1]) {
                        finished = true;
                        if (!(hole || static_cast<float>(path.size()) < pathomit)) {
                            paths.push_back(std::move(path));
                        }
                    }
                }
            }
        }
    }
    return paths;
}

std::vector<Internode> Internodes(const std::vector<Path> &paths) {
    std::vector<Internode> res;
    for (const Path &path : paths) {
        Internode in;
        size_t len = path.size();
        for (size_t p = 0; p < len; p++) {
            const std::vector<int> &a = path[p];
            const std::vector<int> &b = path[(p + 1) % len];
            const std::vector<int> &c = path[(p + 2) % len];
            double x = (a[0] + b[0]) / 2.0;
            double y = (a[1] + b[1]) / 2.0;
            double nx = (b[0] + c[0]) / 2.0;
            double ny = (b[1] + c[1]) / 2.0;
            double dirn;
            if (x < nx && y < ny) {
                dirn = 1.0;
            } else if (x < nx && y > ny) {
                dirn = 7.0;
            } else if (x < nx) {
                dirn = 0.0;
            } else if (x > nx && y < ny) {
                dirn = 3.0;
            } else if (x > nx && y > ny) {
                dirn = 5.0;
            } else if (x > nx) {
                dirn = 4.0;
            } else if (y < ny) {
                dirn = 2.0;
            } else if (y > ny) {
                dirn = 6.0;
            } else {
                dirn = 8.0;
            }
            in.push_back({x, y, dirn});
        }
        res.push_back(std::move(in));
    }
    return res;
}

double SquaredDistance(double x1, double y1, double x2, double y2) {
    return (x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2);
}

Segments FitSequence(const Internode &path, float lt, float qt, int seqstart, int seqend, int depth) {
    Segments segment;
    int len = static_cast<int>(path.size());
    if (seqend < 0 || seqend > len || depth > 10000) {
        return segment;
    }
    if (seqend == len || seqstart >= len) {
        throw std::runtime_error("sequence out of range");
    }
    int errorPoint = seqstart;
    bool curvePass = true;
    double errorValue = 0.0;
    double totalLength = static_cast<double>(seqend - seqstart);
    if (totalLength < 0) {
        totalLength += len;
    }
    double vx = (path[seqend][0] - path[seqstart][0]) / totalLength;
    double vy = (path[seqend][1] - path[seqstart][1]) / totalLength;
    int p = (seqstart + 1) % len;
    while (p != seqend) {
        double pl = static_cast<double>(p - seqstart);
        if (pl < 0) {
            pl += len;
        }
        double px = path[seqstart][0] + vx * pl;
        double py = path[seqstart][1] + vy * pl;
        double d = SquaredDistance(path[p][0], path[p][1], px, py);
        if (d > lt) {
            curvePass = false;
        }
        if (d > errorValue) {
            errorPoint = p;
            errorValue = d;
        }
        p = (p + 1) % len;
    }
    if (curvePass) {
        segment.push_back({1.0, path[seqstart][0], path[seqstart][1], path[seqend][0], path[seqend][1], 0.0, 0.0});
        return segment;
    }
    int fitPoint = errorPoint;
    curvePass = true;
    errorValue = 0.0;
    double fitLength = static_cast<double>(fitPoint - seqstart);
    if (fitLength < 0) {
        fitLength += len;
    }
    double t = fitLength / totalLength;
    double t1 = (1.0 - t) * (1.0 - t);
    double t2 = 2.0 * (1.0 - t) * t;
    double t3 = t * t;
    double cpx = ((t1 * path[seqstart][0] + t3 * path[seqend][0]) - path[fitPoint][0]) / -t2;
    double cpy = ((t1 * path[seqstart][1] + t3 * path[seqend][1]) - path[fitPoint][1]) / -t2;
    p = (seqstart + 1) % len;
    while (p != seqend) {
        double pl = static_cast<double>(p - seqstart);
        if (pl < 0) {
            pl += len;
        }
        t = pl / totalLength;
        t1 = (1.0 - t) * (1.0 - t);
        t2 = 2.0 * (1.0 - t) * t;
        t3 = t * t;
        double px = t1 * path[seqstart][0] + t2 * cpx + t3 * path[seqend][0];
        double py = t1 * path[seqstart][1] + t2 * cpy + t3 * path[seqend][1];
        double d = SquaredDistance(path[p][0], path[p][1], px, py);
        if (d > qt) {
            curvePass = false;
        }
        if (d > errorValue) {
            errorPoint = p;
            errorValue = d;
        }
        p = (p + 1) % len;
    }
    if (curvePass) {
        segment.push_back({2.0, path[seqstart][0], path[seqstart][1], cpx, cpy, path[seqend][0], path[seqend][1]});
        return segment;
    }
    int splitPoint = (fitPoint + errorPoint) / 2;
    segment = FitSequence(path, lt, qt, seqstart, splitPoint, depth + 1);
    Segments rest = FitSequence(path, lt, qt, splitPoint, seqend, depth + 1);
    segment.insert(segment.end(), rest.begin(), rest.end());
    return segment;
}

Segments TracePath(const Internode &path, float lt, float qt) {
    int p = 0;
    Segments smp;
    int len = static_cast<int>(path.size());
    while (p < len) {
        double s1 = path[p][2];
        double s2 = -1.0;
        int seqEnd = p + 1;
        while (seqEnd < len - 1 && (path[seqEnd][2] == s1 || path[seqEnd][2] == s2 || s2 == -1.0)) {
            if (path[seqEnd][2] != s1 && s2 == -1.0) {
                s2 = path[seqEnd][2];
            }
            seqEnd++;
        }
        if (seqEnd == len - 1) {
            seqEnd = 0;
        }
        Segments part = FitSequence(path, lt, qt, p, seqEnd, 0);
        smp.insert(smp.end(), part.begin(), part.end());
        p = seqEnd > 0 ? seqEnd : len;
    }
    return smp;
}

// roundToDecimal(value: Float, places: Float): Float, written as Double (onProgress(Double))
std::string Coordinate(double coordinate, double scale, float roundcoords) {
    if (roundcoords == -1.f) {
        return JavaDouble(coordinate * scale);
    }
    float value = static_cast<float>(coordinate * scale);
    double multiplier = std::pow(10.0, static_cast<double>(roundcoords));
    float r = static_cast<float>(RoundToInt(static_cast<double>(value) * multiplier) / multiplier);
    return JavaDouble(static_cast<double>(r));
}

std::string ColorString(const std::vector<int8_t> &c) {
    int r = c[0] + 128;
    int g = c[1] + 128;
    int b = c[2] + 128;
    std::string rgb = std::to_string(r) + "," + std::to_string(g) + "," + std::to_string(b);
    return "fill=\"rgb(" + rgb + ")\" stroke=\"rgb(" + rgb + ")\" stroke-width=\"1\" opacity=\"" +
           JavaDouble((c[3] + 128) / 255.0) + "\" ";
}

void Trace(std::string &sb, const std::string &desc, const Segments &segments, const std::string &color,
           const TracerOptions &o) {
    double scale = static_cast<double>(o.scale);
    double lcpr = static_cast<double>(o.lineControlPointRadius);
    double qcpr = static_cast<double>(o.quadraticControlPointRadius);
    float roundcoords = static_cast<float>(std::floor(static_cast<double>(o.roundCoords)));
    sb += "<path ";
    sb += desc;
    sb += color;
    sb += "d=\"M ";
    sb += JavaDouble(segments[0][1] * scale);
    sb += " ";
    sb += JavaDouble(segments[0][2] * scale);
    sb += " ";
    for (const std::vector<double> &s : segments) {
        if (s[0] == 1.0) {
            sb += "L " + Coordinate(s[3], scale, roundcoords) + " " + Coordinate(s[4], scale, roundcoords) + " ";
        } else {
            sb += "Q " + Coordinate(s[3], scale, roundcoords) + " " + Coordinate(s[4], scale, roundcoords) + " " +
                  Coordinate(s[5], scale, roundcoords) + " " + Coordinate(s[6], scale, roundcoords) + " ";
        }
    }
    sb += "Z\" />";
    for (const std::vector<double> &s : segments) {
        if (lcpr > 0 && s[0] == 1.0) {
            sb += "<circle cx=\"" + JavaDouble(s[3] * scale) + "\" cy=\"" + JavaDouble(s[4] * scale) + "\" r=\"" +
                  JavaDouble(lcpr) + "\" fill=\"white\" stroke-width=\"" + JavaDouble(lcpr * 0.2) +
                  "\" stroke=\"black\" />";
        }
        if (qcpr > 0 && s[0] == 2.0) {
            sb += "<circle cx=\"" + JavaDouble(s[3] * scale) + "\" cy=\"" + JavaDouble(s[4] * scale) + "\" r=\"" +
                  JavaDouble(qcpr) + "\" fill=\"cyan\" stroke-width=\"" + JavaDouble(qcpr * 0.2) +
                  "\" stroke=\"black\" />";
            sb += "<circle cx=\"" + JavaDouble(s[5] * scale) + "\" cy=\"" + JavaDouble(s[6] * scale) + "\" r=\"" +
                  JavaDouble(qcpr) + "\" fill=\"white\" stroke-width=\"" + JavaDouble(qcpr * 0.2) +
                  "\" stroke=\"black\" />";
            sb += "<line x1=\"" + JavaDouble(s[1] * scale) + "\" y1=\"" + JavaDouble(s[2] * scale) + "\" x2=\"" +
                  JavaDouble(s[3] * scale) + "\" y2=\"" + JavaDouble(s[4] * scale) + "\" stroke-width=\"" +
                  JavaDouble(qcpr * 0.2) + "\" stroke=\"cyan\" />";
            sb += "<line x1=\"" + JavaDouble(s[3] * scale) + "\" y1=\"" + JavaDouble(s[4] * scale) + "\" x2=\"" +
                  JavaDouble(s[5] * scale) + "\" y2=\"" + JavaDouble(s[6] * scale) + "\" stroke-width=\"" +
                  JavaDouble(qcpr * 0.2) + "\" stroke=\"cyan\" />";
        }
    }
}

}  // namespace

std::string ImageToSvg(const uint8_t *rgba, int w, int h, const TracerOptions &o, const std::string &appVersion) {
    ImageData imgd{w, h, std::vector<int8_t>(static_cast<size_t>(w) * h * 4)};
    for (size_t i = 0; i < imgd.data.size(); i++) {
        imgd.data[i] = static_cast<int8_t>(static_cast<int>(rgba[i]) - 128);
    }
    IndexedImage ii = ColorQuantization(imgd, o);
    std::vector<Grid> rawLayers = Layering(ii);
    float pathomit = static_cast<float>(std::floor(static_cast<double>(o.pathOmit)));
    for (Grid &layer : rawLayers) {
        std::vector<Path> paths = PathScan(layer, pathomit);
        std::vector<Internode> nodes = Internodes(paths);
        std::vector<Segments> traced;
        for (const Internode &n : nodes) {
            traced.push_back(TracePath(n, o.lineThreshold, o.quadraticThreshold));
        }
        ii.layers.push_back(std::move(traced));
    }

    int sw = static_cast<int>(static_cast<float>(ii.Width()) * o.scale);
    int sh = static_cast<int>(static_cast<float>(ii.Height()) * o.scale);
    std::string svg = "<svg ";
    if (o.viewBox != 0.f) {
        svg += "viewBox=\"0 0 " + std::to_string(sw) + " " + std::to_string(sh) + "\" ";
    } else {
        svg += "width=\"" + std::to_string(sw) + "\" height=\"" + std::to_string(sh) + "\" ";
    }
    svg += "version=\"1.1\" xmlns=\"http://www.w3.org/2000/svg\" ";
    if (o.description != 0.f) {
        svg += "desc=\"Created with ImageToolbox version " + appVersion + "\" ";
    }
    svg += ">";

    std::map<double, std::pair<int, int>> zindex;
    for (size_t l = 0; l < ii.layers.size(); l++) {
        for (size_t p = 0; p < ii.layers[l].size(); p++) {
            const Segments &s = ii.layers[l][p];
            if (s.empty()) {
                continue;
            }
            double label = s[0][2] * sw + s[0][1];
            zindex[label] = std::make_pair(static_cast<int>(l), static_cast<int>(p));
        }
    }
    for (const auto &e : zindex) {
        int l = e.second.first;
        int p = e.second.second;
        std::string desc = o.description != 0.f
                               ? "desc=\"l " + std::to_string(l) + " p " + std::to_string(p) + "\" "
                               : std::string();
        Trace(svg, desc, ii.layers[l][p], ColorString(ii.palette[l]), o);
    }
    svg += "</svg>";
    return svg;
}

}  // namespace itb
