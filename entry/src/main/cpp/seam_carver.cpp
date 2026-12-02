// Native port of lib/opencv-tools seam_carving/SeamCarver.kt (carve): seams are removed to shrink a side and inserted
// (in batches of 15 % of the side) to grow it; width first, then the height on the transposed picture. Energy:
// forward energy (default) or Sobel gradient magnitude (backward). An optional mask protects pixels, or with
// useMaskAsRemoval is carved away first.
#include "seam_carver.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace itb {
namespace {

const double PROTECTED_MASK_ENERGY = 1000000000.0;
const double REMOVAL_MASK_ENERGY = -1000000000.0;
const double INSERTION_BATCH_RATIO = 0.15;
const double INF = std::numeric_limits<double>::infinity();

struct Img {
    int w = 0;
    int h = 0;
    std::vector<float> d;
};

struct Plane {
    int w = 0;
    int h = 0;
    std::vector<uint8_t> m;
    bool present = false;
};

std::vector<double> Gray(const Img &img) {
    std::vector<double> g(static_cast<size_t>(img.w) * img.h);
    for (size_t i = 0; i < g.size(); i++) {
        g[i] = (0.299 * img.d[i * 4] + 0.587 * img.d[i * 4 + 1] + 0.114 * img.d[i * 4 + 2]) * 255.0;
    }
    return g;
}

Img TransposeImg(const Img &img) {
    Img out;
    out.w = img.h;
    out.h = img.w;
    out.d.resize(img.d.size());
    for (int y = 0; y < img.h; y++) {
        for (int x = 0; x < img.w; x++) {
            size_t s = (static_cast<size_t>(y) * img.w + x) * 4;
            size_t t = (static_cast<size_t>(x) * img.h + y) * 4;
            out.d[t] = img.d[s];
            out.d[t + 1] = img.d[s + 1];
            out.d[t + 2] = img.d[s + 2];
            out.d[t + 3] = img.d[s + 3];
        }
    }
    return out;
}

Plane TransposePlane(const Plane &p) {
    Plane out;
    out.present = p.present;
    if (!p.present) {
        return out;
    }
    out.w = p.h;
    out.h = p.w;
    out.m.resize(p.m.size());
    for (int y = 0; y < p.h; y++) {
        for (int x = 0; x < p.w; x++) {
            out.m[static_cast<size_t>(x) * p.h + y] = p.m[static_cast<size_t>(y) * p.w + x];
        }
    }
    return out;
}

void RemoveSeamImg(Img &img, const std::vector<int> &seam) {
    int nw = img.w - 1;
    std::vector<float> out(static_cast<size_t>(nw) * img.h * 4);
    for (int y = 0; y < img.h; y++) {
        size_t o = static_cast<size_t>(y) * nw * 4;
        size_t row = static_cast<size_t>(y) * img.w * 4;
        int s = seam[y];
        std::copy(img.d.begin() + row, img.d.begin() + row + static_cast<size_t>(s) * 4, out.begin() + o);
        std::copy(img.d.begin() + row + static_cast<size_t>(s + 1) * 4, img.d.begin() + row + static_cast<size_t>(img.w) * 4,
                  out.begin() + o + static_cast<size_t>(s) * 4);
    }
    img.w = nw;
    img.d.swap(out);
}

void RemoveSeamPlane(Plane &p, const std::vector<int> &seam) {
    if (!p.present) {
        return;
    }
    int nw = p.w - 1;
    std::vector<uint8_t> out(static_cast<size_t>(nw) * p.h);
    for (int y = 0; y < p.h; y++) {
        size_t o = static_cast<size_t>(y) * nw;
        for (int x = 0; x < p.w; x++) {
            if (x != seam[y]) {
                out[o++] = p.m[static_cast<size_t>(y) * p.w + x];
            }
        }
    }
    p.w = nw;
    p.m.swap(out);
}

void RemoveSeamGray(std::vector<double> &g, int w, int h, const std::vector<int> &seam) {
    int nw = w - 1;
    std::vector<double> out(static_cast<size_t>(nw) * h);
    for (int y = 0; y < h; y++) {
        int s = seam[y];
        const double *src = g.data() + static_cast<size_t>(y) * w;
        double *dst = out.data() + static_cast<size_t>(y) * nw;
        std::copy(src, src + s, dst);
        std::copy(src + s + 1, src + w, dst + s);
    }
    g.swap(out);
}

void InsertSeamsImg(Img &img, const std::vector<std::vector<int>> &seams) {
    int nw = img.w + static_cast<int>(seams.size());
    std::vector<float> out(static_cast<size_t>(nw) * img.h * 4);
    std::vector<int> rowSeams(seams.size());
    for (int y = 0; y < img.h; y++) {
        for (size_t k = 0; k < seams.size(); k++) {
            rowSeams[k] = std::min(img.w - 1, std::max(0, seams[k][y]));
        }
        std::sort(rowSeams.begin(), rowSeams.end());
        size_t o = static_cast<size_t>(y) * nw * 4;
        size_t k = 0;
        for (int x = 0; x < img.w; x++) {
            size_t s = (static_cast<size_t>(y) * img.w + x) * 4;
            for (int c = 0; c < 4; c++) {
                out[o++] = img.d[s + c];
            }
            while (k < rowSeams.size() && rowSeams[k] == x) {
                int nx = x < img.w - 1 ? x + 1 : std::max(0, x - 1);
                size_t n = (static_cast<size_t>(y) * img.w + nx) * 4;
                for (int c = 0; c < 4; c++) {
                    out[o++] = std::floor((std::round(img.d[s + c] * 255.0) + std::round(img.d[n + c] * 255.0)) / 2.0) /
                               255.0f;
                }
                k++;
            }
        }
    }
    img.w = nw;
    img.d.swap(out);
}

void InsertSeamsPlane(Plane &p, const std::vector<std::vector<int>> &seams) {
    if (!p.present) {
        return;
    }
    int nw = p.w + static_cast<int>(seams.size());
    std::vector<uint8_t> out(static_cast<size_t>(nw) * p.h);
    std::vector<int> rowSeams(seams.size());
    for (int y = 0; y < p.h; y++) {
        for (size_t k = 0; k < seams.size(); k++) {
            rowSeams[k] = std::min(p.w - 1, std::max(0, seams[k][y]));
        }
        std::sort(rowSeams.begin(), rowSeams.end());
        size_t o = static_cast<size_t>(y) * nw;
        size_t k = 0;
        for (int x = 0; x < p.w; x++) {
            out[o++] = p.m[static_cast<size_t>(y) * p.w + x];
            while (k < rowSeams.size() && rowSeams[k] == x) {
                int nx = x < p.w - 1 ? x + 1 : std::max(0, x - 1);
                out[o++] = (p.m[static_cast<size_t>(y) * p.w + x] + p.m[static_cast<size_t>(y) * p.w + nx]) >= 1 ? 1 : 0;
                k++;
            }
        }
    }
    p.w = nw;
    p.m.swap(out);
}

bool HasMaskPixels(const Plane &p) {
    if (!p.present) {
        return false;
    }
    for (uint8_t v : p.m) {
        if (v > 0) {
            return true;
        }
    }
    return false;
}

std::vector<double> BackwardEnergy(const std::vector<double> &g, int w, int h) {
    auto at = [&](int x, int y) -> double {
        int xx = w == 1 ? 0 : (x < 0 ? -x : (x >= w ? 2 * w - 2 - x : x));
        int yy = h == 1 ? 0 : (y < 0 ? -y : (y >= h ? 2 * h - 2 - y : y));
        return g[static_cast<size_t>(yy) * w + xx];
    };
    std::vector<double> e(static_cast<size_t>(w) * h);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            double gx = (at(x + 1, y - 1) + 2 * at(x + 1, y) + at(x + 1, y + 1)) -
                        (at(x - 1, y - 1) + 2 * at(x - 1, y) + at(x - 1, y + 1));
            double gy = (at(x - 1, y + 1) + 2 * at(x, y + 1) + at(x + 1, y + 1)) -
                        (at(x - 1, y - 1) + 2 * at(x, y - 1) + at(x + 1, y - 1));
            e[static_cast<size_t>(y) * w + x] = std::sqrt(gx * gx + gy * gy);
        }
    }
    return e;
}

bool LowestSeam(const std::vector<double> &energy, int w, int h, const uint8_t *protectedPx, std::vector<int> &seam) {
    std::vector<double> prev(w);
    std::vector<double> cur(w);
    std::vector<int> back(static_cast<size_t>(w) * h);
    for (int x = 0; x < w; x++) {
        prev[x] = protectedPx != nullptr && protectedPx[x] > 0 ? INF : energy[x];
    }
    for (int y = 1; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t i = static_cast<size_t>(y) * w + x;
            if (protectedPx != nullptr && protectedPx[i] > 0) {
                cur[x] = INF;
                back[i] = x;
                continue;
            }
            double mp = prev[x];
            int bi = x;
            if (x > 0 && prev[x - 1] < mp) {
                mp = prev[x - 1];
                bi = x - 1;
            }
            if (x < w - 1 && prev[x + 1] < mp) {
                mp = prev[x + 1];
                bi = x + 1;
            }
            cur[x] = mp == INF ? INF : energy[i] + mp;
            back[i] = bi;
        }
        prev.swap(cur);
    }
    int minCol = -1;
    double minVal = INF;
    for (int x = 0; x < w; x++) {
        if (prev[x] < minVal) {
            minVal = prev[x];
            minCol = x;
        }
    }
    if (minCol < 0) {
        if (protectedPx != nullptr) {
            return false;
        }
        minCol = 0;
    }
    seam.assign(h, 0);
    int c = minCol;
    for (int y = h - 1; y >= 0; y--) {
        seam[y] = c;
        if (y > 0) {
            c = back[static_cast<size_t>(y) * w + c];
        }
    }
    return true;
}

bool ForwardSeam(const std::vector<double> &px, int w, int h, const Plane &mask, bool removal, bool forbid,
                 std::vector<int> &seam) {
    auto at = [&](int y, int x) -> double {
        return px[static_cast<size_t>(std::min(h - 1, std::max(0, y))) * w + std::min(w - 1, std::max(0, x))];
    };
    auto maskE = [&](size_t i) -> double {
        return mask.present && mask.m[i] > 0 ? (removal ? REMOVAL_MASK_ENERGY : PROTECTED_MASK_ENERGY) : 0.0;
    };
    auto isProt = [&](size_t i) -> bool { return forbid && mask.present && mask.m[i] > 0; };
    std::vector<double> prev(w);
    std::vector<double> cur(w);
    std::vector<int> back(static_cast<size_t>(w) * h);
    for (int x = 0; x < w; x++) {
        prev[x] = isProt(x) ? INF : maskE(x);
    }
    for (int y = 1; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t i = static_cast<size_t>(y) * w + x;
            if (isProt(i)) {
                cur[x] = INF;
                back[i] = x;
                continue;
            }
            double up = at(y - 1, x);
            double left = at(y, x - 1);
            double right = at(y, x + 1);
            double costUp = std::fabs(right - left);
            double costLeft = std::fabs(up - left) + costUp;
            double costRight = std::fabs(up - right) + costUp;
            double best = prev[x] + costUp;
            int bi = x;
            if (x > 0 && prev[x - 1] + costLeft < best) {
                best = prev[x - 1] + costLeft;
                bi = x - 1;
            }
            if (x < w - 1 && prev[x + 1] + costRight < best) {
                best = prev[x + 1] + costRight;
                bi = x + 1;
            }
            cur[x] = best == INF ? INF : best + maskE(i);
            back[i] = bi;
        }
        prev.swap(cur);
    }
    int minCol = -1;
    double minVal = INF;
    for (int x = 0; x < w; x++) {
        if (prev[x] < minVal) {
            minVal = prev[x];
            minCol = x;
        }
    }
    if (minCol < 0) {
        return false;
    }
    seam.assign(h, 0);
    int c = minCol;
    for (int y = h - 1; y >= 0; y--) {
        seam[y] = c;
        if (y > 0) {
            c = back[static_cast<size_t>(y) * w + c];
        }
    }
    return true;
}

std::vector<int> FindSeam(const Img &img, const Plane &mask, bool backward, bool removal, const std::vector<double> &g) {
    std::vector<int> seam;
    if (img.w <= 1) {
        return std::vector<int>(img.h, 0);
    }
    if (backward) {
        std::vector<double> e = BackwardEnergy(g, img.w, img.h);
        if (removal) {
            if (mask.present) {
                for (size_t i = 0; i < e.size(); i++) {
                    if (mask.m[i] > 0) {
                        e[i] = REMOVAL_MASK_ENERGY;
                    }
                }
            }
            LowestSeam(e, img.w, img.h, nullptr, seam);
            return seam;
        }
        if (mask.present) {
            if (LowestSeam(e, img.w, img.h, mask.m.data(), seam)) {
                return seam;
            }
            for (size_t i = 0; i < e.size(); i++) {
                if (mask.m[i] > 0) {
                    e[i] += PROTECTED_MASK_ENERGY;
                }
            }
        }
        LowestSeam(e, img.w, img.h, nullptr, seam);
        return seam;
    }
    if (!removal && mask.present && ForwardSeam(g, img.w, img.h, mask, false, true, seam)) {
        return seam;
    }
    if (ForwardSeam(g, img.w, img.h, mask, removal, false, seam)) {
        return seam;
    }
    return std::vector<int>(img.h, 0);
}

void ResizeWidth(Img &cur, int target, Plane &m, bool backward) {
    std::vector<double> g = Gray(cur);
    while (cur.w > target) {
        std::vector<int> seam = FindSeam(cur, m, backward, false, g);
        RemoveSeamGray(g, cur.w, cur.h, seam);
        RemoveSeamImg(cur, seam);
        RemoveSeamPlane(m, seam);
    }
    while (cur.w < target) {
        int remaining = target - cur.w;
        int batch = cur.w <= 1 ? 1 :
                    std::min(std::max(1, static_cast<int>(std::lround(cur.w * INSERTION_BATCH_RATIO))), cur.w - 1);
        int count = std::min(batch, remaining);
        std::vector<std::vector<int>> seams;
        if (cur.w <= 1) {
            for (int k = 0; k < count; k++) {
                seams.emplace_back(cur.h, 0);
            }
        } else {
            Img work = cur;
            Plane wm = m;
            std::vector<double> wg = Gray(cur);
            std::vector<std::vector<int>> cols(cur.h, std::vector<int>(cur.w));
            for (int y = 0; y < cur.h; y++) {
                for (int x = 0; x < cur.w; x++) {
                    cols[y][x] = x;
                }
            }
            int n = std::min(count, cur.w - 1);
            for (int k = 0; k < n; k++) {
                std::vector<int> seam = FindSeam(work, wm, backward, false, wg);
                std::vector<int> mapped(cur.h);
                for (int y = 0; y < cur.h; y++) {
                    mapped[y] = cols[y][seam[y]];
                    cols[y].erase(cols[y].begin() + seam[y]);
                }
                seams.push_back(mapped);
                RemoveSeamGray(wg, work.w, work.h, seam);
                RemoveSeamImg(work, seam);
                RemoveSeamPlane(wm, seam);
            }
        }
        InsertSeamsImg(cur, seams);
        InsertSeamsPlane(m, seams);
        g = Gray(cur);
    }
}

void RemoveMaskVertical(Img &cur, Plane &m, bool backward) {
    while (cur.w > 1 && HasMaskPixels(m)) {
        std::vector<int> seam = FindSeam(cur, m, backward, true, Gray(cur));
        bool hits = false;
        for (int y = 0; y < m.h; y++) {
            if (m.m[static_cast<size_t>(y) * m.w + seam[y]] > 0) {
                hits = true;
                break;
            }
        }
        if (!hits) {
            break;
        }
        RemoveSeamImg(cur, seam);
        RemoveSeamPlane(m, seam);
    }
}

void RemoveMaskedArea(Img &img, Plane &mask, bool backward) {
    int left = mask.w;
    int right = -1;
    int top = mask.h;
    int bottom = -1;
    for (int y = 0; y < mask.h; y++) {
        for (int x = 0; x < mask.w; x++) {
            if (mask.m[static_cast<size_t>(y) * mask.w + x] > 0) {
                left = std::min(left, x);
                right = std::max(right, x);
                top = std::min(top, y);
                bottom = std::max(bottom, y);
            }
        }
    }
    if (right < left || bottom < top) {
        return;
    }
    bool vertical = (right - left + 1) <= (bottom - top + 1) || img.h <= 1;
    if (vertical || img.w <= 1) {
        RemoveMaskVertical(img, mask, backward);
        return;
    }
    Img t = TransposeImg(img);
    Plane tm = TransposePlane(mask);
    RemoveMaskVertical(t, tm, backward);
    img = TransposeImg(t);
    mask = TransposePlane(tm);
}

}  // namespace

std::vector<float> SeamCarve(const float *rgba, int w, int h, int targetW, int targetH,
                             const std::vector<uint8_t> &mask, bool backward, bool maskAsRemoval, int &ow, int &oh) {
    Img cur;
    cur.w = w;
    cur.h = h;
    cur.d.assign(rgba, rgba + static_cast<size_t>(w) * h * 4);
    Plane m;
    if (mask.size() == static_cast<size_t>(w) * h) {
        m.present = true;
        m.w = w;
        m.h = h;
        m.m = mask;
    }
    int tw = std::max(1, targetW);
    int th = std::max(1, targetH);
    if (maskAsRemoval && HasMaskPixels(m)) {
        RemoveMaskedArea(cur, m, backward);
        m = Plane();
    }
    ResizeWidth(cur, tw, m, backward);
    Img t = TransposeImg(cur);
    Plane tm = TransposePlane(m);
    ResizeWidth(t, th, tm, backward);
    Img out = TransposeImg(t);
    ow = out.w;
    oh = out.h;
    return out.d;
}

}  // namespace itb
