#include "document_detector.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>

namespace itb {
namespace {

constexpr double kMinAreaFactor = 0.04;
constexpr double kMaxAreaFactor = 0.92;
constexpr double kExpectedMaxCosine = 0.4;
constexpr double kExpectedOptimalMaxCosine = 0.3;
constexpr double kExpectedAreaFactor = 0.2;
constexpr double kApproxEpsilonFactor = 0.02;
constexpr int kThresholdValue = 160;

struct Pt {
    double x;
    double y;
};

struct Candidate {
    std::vector<Pt> points;
    double area;
    double maxCosine;
    double weight;
    double score;
};

using Plane = std::vector<uint8_t>;

// medianBlur(9), BORDER_REPLICATE: a sliding histogram per row with a running median
Plane MedianBlur(const Plane &src, int w, int h, int k) {
    Plane out(static_cast<size_t>(w) * h);
    const int r = k / 2;
    const int half = k * k / 2;
    std::vector<int> cxs(w + 2 * r + 2);
    for (int x = -r - 1; x <= w + r; x++) {
        cxs[x + r + 1] = x < 0 ? 0 : (x >= w ? w - 1 : x);
    }
    std::vector<int> rows(k);
    int hist[256];
    for (int y = 0; y < h; y++) {
        for (int dy = -r; dy <= r; dy++) {
            int yy = std::min(std::max(y + dy, 0), h - 1);
            rows[dy + r] = yy * w;
        }
        std::memset(hist, 0, sizeof(hist));
        for (int q = 0; q < k; q++) {
            for (int dx = -r; dx <= r; dx++) {
                hist[src[rows[q] + cxs[dx + r + 1]]]++;
            }
        }
        int m = 0;
        int lt = 0;
        while (lt + hist[m] <= half) {
            lt += hist[m];
            m++;
        }
        out[static_cast<size_t>(y) * w] = static_cast<uint8_t>(m);
        for (int x = 1; x < w; x++) {
            const int xo = cxs[x];
            const int xi = cxs[x + 2 * r + 1];
            for (int q = 0; q < k; q++) {
                int vo = src[rows[q] + xo];
                hist[vo]--;
                if (vo < m) {
                    lt--;
                }
                int vi = src[rows[q] + xi];
                hist[vi]++;
                if (vi < m) {
                    lt++;
                }
            }
            while (lt > half) {
                m--;
                lt -= hist[m];
            }
            while (lt + hist[m] <= half) {
                lt += hist[m];
                m++;
            }
            out[static_cast<size_t>(y) * w + x] = static_cast<uint8_t>(m);
        }
    }
    return out;
}

uint8_t Sat(double v) {
    if (v < 0) {
        return 0;
    }
    if (v > 255) {
        return 255;
    }
    return static_cast<uint8_t>(std::lround(v));
}

// cvtColor(RGB2Luv), 8 bit: sRGB gamma, D65, L * 255 / 100, (u + 134) * 255 / 354, (v + 140) * 255 / 262
void RgbToLuv(const Plane &r, const Plane &g, const Plane &b, Plane &L, Plane &U, Plane &V) {
    double lin[256];
    for (int i = 0; i < 256; i++) {
        double c = i / 255.0;
        lin[i] = c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
    }
    const size_t n = r.size();
    L.resize(n);
    U.resize(n);
    V.resize(n);
    const double un = 0.19793943;
    const double vn = 0.46831096;
    for (size_t i = 0; i < n; i++) {
        double R = lin[r[i]];
        double G = lin[g[i]];
        double B = lin[b[i]];
        double X = 0.412453 * R + 0.357580 * G + 0.180423 * B;
        double Y = 0.212671 * R + 0.715160 * G + 0.072169 * B;
        double Z = 0.019334 * R + 0.119193 * G + 0.950227 * B;
        double l = Y > 0.008856 ? 116 * std::cbrt(Y) - 16 : 903.3 * Y;
        double d = X + 15 * Y + 3 * Z;
        double id = d > 1e-10 ? 1 / d : 0;
        double u = 13 * l * (4 * X * id - un);
        double v = 13 * l * (9 * Y * id - vn);
        L[i] = Sat(l * 255 / 100);
        U[i] = Sat((u + 134) * 255 / 354);
        V[i] = Sat((v + 140) * 255 / 262);
    }
}

Plane ThresholdBinary(const Plane &src, int t) {
    Plane out(src.size());
    for (size_t i = 0; i < src.size(); i++) {
        out[i] = src[i] > t ? 255 : 0;
    }
    return out;
}

// THRESH_OTSU
int OtsuThreshold(const Plane &src) {
    double hist[256] = {0};
    for (uint8_t v : src) {
        hist[v]++;
    }
    const double n = static_cast<double>(src.size());
    double mu = 0;
    for (int i = 0; i < 256; i++) {
        hist[i] /= n;
        mu += i * hist[i];
    }
    double q1 = 0;
    double mu1 = 0;
    double maxSigma = 0;
    int best = 0;
    for (int i = 0; i < 256; i++) {
        double p = hist[i];
        double q1n = q1 + p;
        if (std::min(q1n, 1 - q1n) < 1e-12) {
            q1 = q1n;
            mu1 += i * p;
            continue;
        }
        double mu1n = (mu1 + i * p) / q1n;
        double mu2 = (mu - q1n * mu1n) / (1 - q1n);
        double sigma = q1n * (1 - q1n) * (mu1n - mu2) * (mu1n - mu2);
        if (sigma > maxSigma) {
            maxSigma = sigma;
            best = i;
        }
        q1 = q1n;
        mu1 = mu1n * q1n;
    }
    return best;
}

// a k x k rectangle, anchor k / 2; dilate = max, erode = min, pixels outside the picture ignored (binary input)
Plane Morph(const Plane &src, int w, int h, int k, bool dilate) {
    const int lo = -(k / 2);
    const int hi = k - 1 - k / 2;
    Plane tmp(src.size());
    Plane out(src.size());
    std::vector<int> pre(std::max(w, h) + 1, 0);
    for (int y = 0; y < h; y++) {
        const size_t row = static_cast<size_t>(y) * w;
        for (int x = 0; x < w; x++) {
            pre[x + 1] = pre[x] + (src[row + x] != 0 ? 1 : 0);
        }
        for (int x = 0; x < w; x++) {
            int x0 = std::max(x + lo, 0);
            int x1 = std::min(x + hi, w - 1);
            int c = pre[x1 + 1] - pre[x0];
            tmp[row + x] = (dilate ? c > 0 : c == x1 - x0 + 1) ? 255 : 0;
        }
    }
    for (int x = 0; x < w; x++) {
        for (int y = 0; y < h; y++) {
            pre[y + 1] = pre[y] + (tmp[static_cast<size_t>(y) * w + x] != 0 ? 1 : 0);
        }
        for (int y = 0; y < h; y++) {
            int y0 = std::max(y + lo, 0);
            int y1 = std::min(y + hi, h - 1);
            int c = pre[y1 + 1] - pre[y0];
            out[static_cast<size_t>(y) * w + x] = (dilate ? c > 0 : c == y1 - y0 + 1) ? 255 : 0;
        }
    }
    return out;
}

Plane CloseThenDilate(const Plane &src, int w, int h) {
    Plane closed = Morph(Morph(src, w, h, 4, true), w, h, 4, false);
    return Morph(closed, w, h, 3, true);
}

// Canny (3 x 3 Sobel, L1): the non-maximum suppressed magnitudes (threshold independent)
std::vector<int> CannyNms(const Plane &src, int w, int h) {
    const int W = w + 2;
    std::vector<int> P(static_cast<size_t>(W) * (h + 2));
    for (int y = -1; y <= h; y++) {
        int sy = std::min(std::max(y, 0), h - 1);
        for (int x = -1; x <= w; x++) {
            int sx = std::min(std::max(x, 0), w - 1);
            P[static_cast<size_t>(y + 1) * W + x + 1] = src[static_cast<size_t>(sy) * w + sx];
        }
    }
    const size_t n = static_cast<size_t>(w) * h;
    std::vector<int> dxs(n), dys(n), mag(static_cast<size_t>(W) * (h + 2), 0), nms(n, 0);
    for (int y = 0; y < h; y++) {
        const size_t r0 = static_cast<size_t>(y) * W;
        const size_t r1 = r0 + W;
        const size_t r2 = r1 + W;
        for (int x = 0; x < w; x++) {
            int a = P[r0 + x], b = P[r0 + x + 1], c = P[r0 + x + 2];
            int d = P[r1 + x], f = P[r1 + x + 2];
            int g = P[r2 + x], hh = P[r2 + x + 1], ii = P[r2 + x + 2];
            int dx = (c + 2 * f + ii) - (a + 2 * d + g);
            int dy = (g + 2 * hh + ii) - (a + 2 * b + c);
            size_t i = static_cast<size_t>(y) * w + x;
            dxs[i] = dx;
            dys[i] = dy;
            mag[r1 + x + 1] = std::abs(dx) + std::abs(dy);
        }
    }
    const double tg22 = 0.4142135623730950488016887242097;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            size_t i = static_cast<size_t>(y) * w + x;
            size_t mi = static_cast<size_t>(y + 1) * W + x + 1;
            int m = mag[mi];
            if (m == 0) {
                continue;
            }
            int dx = dxs[i];
            int dy = dys[i];
            int ax = std::abs(dx);
            int ay = std::abs(dy);
            bool isMax;
            if (ay < ax * tg22) {
                isMax = m > mag[mi - 1] && m >= mag[mi + 1];
            } else if (ay > ax / tg22) {
                isMax = m > mag[mi - W] && m >= mag[mi + W];
            } else {
                int s = (dx ^ dy) < 0 ? -1 : 1;
                isMax = m > mag[mi - W - s] && m > mag[mi + W + s];
            }
            if (isMax) {
                nms[i] = m;
            }
        }
    }
    return nms;
}

Plane CannyEdges(const std::vector<int> &nms, int w, int h, int low, int high) {
    const size_t n = nms.size();
    Plane map(n, 0);
    std::vector<int> stack;
    for (size_t i = 0; i < n; i++) {
        int m = nms[i];
        if (m > low) {
            if (m > high) {
                map[i] = 2;
                stack.push_back(static_cast<int>(i));
            } else {
                map[i] = 1;
            }
        }
    }
    while (!stack.empty()) {
        int i = stack.back();
        stack.pop_back();
        int x = i % w;
        int y = i / w;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                int xx = x + dx;
                int yy = y + dy;
                if (xx < 0 || yy < 0 || xx >= w || yy >= h) {
                    continue;
                }
                int j = yy * w + xx;
                if (map[j] == 1) {
                    map[j] = 2;
                    stack.push_back(j);
                }
            }
        }
    }
    Plane out(n);
    for (size_t i = 0; i < n; i++) {
        out[i] = map[i] == 2 ? 255 : 0;
    }
    return out;
}

// the 8 neighbours clockwise from east (y down)
const int NX[8] = {1, 1, 0, -1, -1, -1, 0, 1};
const int NY[8] = {0, 1, 1, 1, 0, -1, -1, -1};

int DirOf(int dx, int dy) {
    for (int d = 0; d < 8; d++) {
        if (NX[d] == dx && NY[d] == dy) {
            return d;
        }
    }
    return 0;
}

// CHAIN_APPROX_SIMPLE
std::vector<Pt> Compress(const std::vector<Pt> &pts) {
    const size_t n = pts.size();
    if (n <= 2) {
        return pts;
    }
    std::vector<Pt> out;
    for (size_t i = 0; i < n; i++) {
        const Pt &p = pts[(i + n - 1) % n];
        const Pt &c = pts[i];
        const Pt &q = pts[(i + 1) % n];
        if ((c.x - p.x) != (q.x - c.x) || (c.y - p.y) != (q.y - c.y)) {
            out.push_back(c);
        }
    }
    if (out.empty()) {
        out.push_back(pts[0]);
    }
    return out;
}

// findContours(RETR_TREE): every outer and hole border (Suzuki & Abe) on the picture with a zero frame
std::vector<std::vector<Pt>> FindContours(const Plane &bin, int w, int h) {
    const int W = w + 2;
    const int H = h + 2;
    std::vector<int> f(static_cast<size_t>(W) * H, 0);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            if (bin[static_cast<size_t>(y) * w + x] != 0) {
                f[static_cast<size_t>(y + 1) * W + x + 1] = 1;
            }
        }
    }
    std::vector<std::vector<Pt>> contours;
    int nbd = 1;
    for (int i = 1; i < H - 1; i++) {
        for (int j = 1; j < W - 1; j++) {
            int v = f[static_cast<size_t>(i) * W + j];
            if (v == 0) {
                continue;
            }
            int fromX;
            if (v == 1 && f[static_cast<size_t>(i) * W + j - 1] == 0) {
                fromX = j - 1;
            } else if (v >= 1 && f[static_cast<size_t>(i) * W + j + 1] == 0) {
                fromX = j + 1;
            } else {
                continue;
            }
            nbd++;
            std::vector<Pt> pts;
            int d0 = DirOf(fromX - j, 0);
            int found = -1;
            for (int k = 0; k < 8; k++) {
                int d = (d0 + k) % 8;
                if (f[static_cast<size_t>(i + NY[d]) * W + j + NX[d]] != 0) {
                    found = d;
                    break;
                }
            }
            if (found < 0) {
                f[static_cast<size_t>(i) * W + j] = -nbd;
                pts.push_back({static_cast<double>(j - 1), static_cast<double>(i - 1)});
                contours.push_back(pts);
                continue;
            }
            const int i1x = j + NX[found];
            const int i1y = i + NY[found];
            int p2x = i1x, p2y = i1y, p3x = j, p3y = i;
            for (long guard = 0; guard < static_cast<long>(W) * H * 4; guard++) {
                pts.push_back({static_cast<double>(p3x - 1), static_cast<double>(p3y - 1)});
                int ds = DirOf(p2x - p3x, p2y - p3y);
                bool eastExamined = false;
                int p4d = -1;
                for (int k = 1; k <= 8; k++) {
                    int d = (ds - k + 16) % 8;
                    if (f[static_cast<size_t>(p3y + NY[d]) * W + p3x + NX[d]] != 0) {
                        p4d = d;
                        break;
                    }
                    if (d == 0) {
                        eastExamined = true;
                    }
                }
                int p4x = p3x + NX[p4d];
                int p4y = p3y + NY[p4d];
                int &cell = f[static_cast<size_t>(p3y) * W + p3x];
                if (eastExamined) {
                    cell = -nbd;
                } else if (cell == 1) {
                    cell = nbd;
                }
                if (p4x == j && p4y == i && p3x == i1x && p3y == i1y) {
                    break;
                }
                p2x = p3x;
                p2y = p3y;
                p3x = p4x;
                p3y = p4y;
            }
            contours.push_back(Compress(pts));
        }
    }
    return contours;
}

double ContourArea(const std::vector<Pt> &p) {
    double a = 0;
    const size_t n = p.size();
    for (size_t i = 0; i < n; i++) {
        const Pt &q = p[(i + 1) % n];
        a += p[i].x * q.y - q.x * p[i].y;
    }
    return std::fabs(a / 2);
}

double ArcLength(const std::vector<Pt> &p) {
    double l = 0;
    const size_t n = p.size();
    for (size_t i = 0; i < n; i++) {
        const Pt &q = p[(i + 1) % n];
        l += std::hypot(q.x - p[i].x, q.y - p[i].y);
    }
    return l;
}

// Douglas-Peucker on p[a..b] (indices modulo n), appending the kept points except b
void DpChain(const std::vector<Pt> &p, size_t a, size_t b, double eps, std::vector<Pt> &out) {
    const size_t n = p.size();
    const size_t len = (b + n - a) % n;
    const Pt &s = p[a];
    const Pt &e = p[b % n];
    double maxD = -1;
    long maxI = -1;
    double dx = e.x - s.x;
    double dy = e.y - s.y;
    double norm = std::sqrt(dx * dx + dy * dy);
    for (size_t k = 1; k < len; k++) {
        const Pt &q = p[(a + k) % n];
        double d = norm > 0 ? std::fabs((q.x - s.x) * dy - (q.y - s.y) * dx) / norm :
            std::hypot(q.x - s.x, q.y - s.y);
        if (d > maxD) {
            maxD = d;
            maxI = static_cast<long>((a + k) % n);
        }
    }
    if (maxI >= 0 && maxD > eps) {
        DpChain(p, a, static_cast<size_t>(maxI), eps, out);
        DpChain(p, static_cast<size_t>(maxI), b, eps, out);
    } else {
        out.push_back(s);
    }
}

// approxPolyDP(closed)
std::vector<Pt> ApproxPolyDP(const std::vector<Pt> &p, double eps) {
    const size_t n = p.size();
    if (n <= 2) {
        return p;
    }
    size_t a = 0;
    size_t b = 0;
    for (int it = 0; it < 3; it++) {
        double maxD = -1;
        size_t bi = a;
        for (size_t k = 0; k < n; k++) {
            double d = (p[k].x - p[a].x) * (p[k].x - p[a].x) + (p[k].y - p[a].y) * (p[k].y - p[a].y);
            if (d > maxD) {
                maxD = d;
                bi = k;
            }
        }
        if (maxD <= eps * eps) {
            return {p[a]};
        }
        b = a;
        a = bi;
    }
    std::vector<Pt> res;
    DpChain(p, b, a, eps, res);
    DpChain(p, a, b, eps, res);
    bool changed = true;
    while (changed && res.size() > 3) {
        changed = false;
        for (size_t i = 0; i < res.size() && res.size() > 3; i++) {
            const Pt &s = res[(i + res.size() - 1) % res.size()];
            const Pt &m = res[i];
            const Pt &e = res[(i + 1) % res.size()];
            double dx = e.x - s.x;
            double dy = e.y - s.y;
            double d = std::fabs((m.x - s.x) * dy - (m.y - s.y) * dx);
            if (d * d <= eps * eps * (dx * dx + dy * dy)) {
                res.erase(res.begin() + static_cast<long>(i));
                changed = true;
                break;
            }
        }
    }
    return res;
}

bool IsConvex(const std::vector<Pt> &p) {
    const size_t n = p.size();
    int orientation = 0;
    for (size_t i = 0; i < n; i++) {
        const Pt &a = p[i];
        const Pt &b = p[(i + 1) % n];
        const Pt &c = p[(i + 2) % n];
        double cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
        orientation |= cross > 0 ? 1 : (cross < 0 ? 2 : 3);
        if (orientation == 3) {
            return false;
        }
    }
    return true;
}

double AngleCosine(const Pt &p1, const Pt &p2, const Pt &o) {
    double dx1 = p1.x - o.x;
    double dy1 = p1.y - o.y;
    double dx2 = p2.x - o.x;
    double dy2 = p2.y - o.y;
    return (dx1 * dx2 + dy1 * dy2) / std::sqrt((dx1 * dx1 + dy1 * dy1) * (dx2 * dx2 + dy2 * dy2) + 1e-10);
}

double MaxCornerCosine(const std::vector<Pt> &p) {
    double m = 0;
    for (int i = 2; i < 6; i++) {
        m = std::max(m, std::fabs(AngleCosine(p[i % 4], p[i - 2], p[(i - 1) % 4])));
    }
    return m;
}

void Collect(const Plane &bin, int w, int h, std::vector<Candidate> &cands, double weight) {
    const double minArea = w * h * kMinAreaFactor;
    const double maxArea = w * h * kMaxAreaFactor;
    for (const auto &c : FindContours(bin, w, h)) {
        double area = ContourArea(c);
        if (area < minArea || area >= maxArea) {
            continue;
        }
        double len = ArcLength(c);
        if (len < 100) {
            continue;
        }
        std::vector<Pt> approx = ApproxPolyDP(c, kApproxEpsilonFactor * len);
        if (approx.size() != 4 || !IsConvex(approx)) {
            continue;
        }
        double cosv = MaxCornerCosine(approx);
        if (cosv >= kExpectedMaxCosine) {
            continue;
        }
        cands.push_back({approx, area, cosv, weight, area + weight * (1 - cosv)});
    }
}

const Candidate *Best(const std::vector<Candidate> &cands) {
    const Candidate *b = nullptr;
    for (const auto &c : cands) {
        if (b == nullptr || c.score > b->score) {
            b = &c;
        }
    }
    return b;
}

void FindCandidates(const Plane &ch, int w, int h, std::vector<Candidate> &cands, double weight) {
    Collect(CloseThenDilate(ThresholdBinary(ch, kThresholdValue), w, h), w, h, cands, weight);
    Collect(CloseThenDilate(ThresholdBinary(ch, OtsuThreshold(ch)), w, h), w, h, cands, weight - 0.25);
    std::vector<int> nms = CannyNms(ch, w, h);
    for (int t = 60; t >= 10; t -= 10) {
        Collect(Morph(CannyEdges(nms, w, h, t * 2, t * 4), w, h, 3, true), w, h, cands, weight - (60 - t + 1));
        const Candidate *b = Best(cands);
        if (b != nullptr && b->maxCosine < kExpectedOptimalMaxCosine &&
            b->area > w * h * kExpectedAreaFactor) {
            break;
        }
    }
}

// solves getPerspectiveTransform(src -> dst)
void Perspective(const double *src, const double *dst, double *m) {
    double A[8][9];
    for (int i = 0; i < 4; i++) {
        double x = src[i * 2], y = src[i * 2 + 1], u = dst[i * 2], v = dst[i * 2 + 1];
        double r1[9] = {x, y, 1, 0, 0, 0, -x * u, -y * u, u};
        double r2[9] = {0, 0, 0, x, y, 1, -x * v, -y * v, v};
        std::memcpy(A[i * 2], r1, sizeof(r1));
        std::memcpy(A[i * 2 + 1], r2, sizeof(r2));
    }
    for (int c = 0; c < 8; c++) {
        int piv = c;
        for (int r = c + 1; r < 8; r++) {
            if (std::fabs(A[r][c]) > std::fabs(A[piv][c])) {
                piv = r;
            }
        }
        for (int k = 0; k < 9; k++) {
            std::swap(A[c][k], A[piv][k]);
        }
        double d = A[c][c];
        if (std::fabs(d) < 1e-12) {
            continue;
        }
        for (int k = c; k < 9; k++) {
            A[c][k] /= d;
        }
        for (int r = 0; r < 8; r++) {
            if (r != c) {
                double f = A[r][c];
                for (int k = c; k < 9; k++) {
                    A[r][k] -= f * A[c][k];
                }
            }
        }
    }
    for (int i = 0; i < 8; i++) {
        m[i] = A[i][8];
    }
    m[8] = 1;
}

}  // namespace

std::vector<double> FindDocumentCorners(const uint8_t *rgba, int w, int h, double scale) {
    const size_t n = static_cast<size_t>(w) * h;
    Plane r(n), g(n), b(n);
    for (size_t i = 0; i < n; i++) {
        r[i] = rgba[i * 4];
        g[i] = rgba[i * 4 + 1];
        b[i] = rgba[i * 4 + 2];
    }
    Plane br = MedianBlur(r, w, h, 9);
    Plane bg = MedianBlur(g, w, h, 9);
    Plane bb = MedianBlur(b, w, h, 9);
    Plane L, U, V;
    RgbToLuv(br, bg, bb, L, U, V);
    const Plane *channels[6] = {&br, &bg, &bb, &L, &U, &V};
    std::vector<Candidate> cands;
    double weight = 3000000.0;
    for (const Plane *ch : channels) {
        FindCandidates(*ch, w, h, cands, weight);
        weight -= 1.0;
    }
    const Candidate *c = Best(cands);
    if (c == nullptr) {
        return {};
    }
    std::vector<Pt> pts;
    for (const Pt &p : c->points) {
        pts.push_back({p.x * scale, p.y * scale});
    }
    // sortForCropper: by y, then the top 2 and the bottom 2 by x
    std::stable_sort(pts.begin(), pts.end(), [](const Pt &a, const Pt &b2) { return a.y < b2.y; });
    std::stable_sort(pts.begin(), pts.begin() + 2, [](const Pt &a, const Pt &b2) { return a.x < b2.x; });
    std::stable_sort(pts.begin() + 2, pts.end(), [](const Pt &a, const Pt &b2) { return a.x < b2.x; });
    return {pts[0].x, pts[0].y, pts[1].x, pts[1].y, pts[2].x, pts[2].y, pts[3].x, pts[3].y};
}

std::vector<uint8_t> WarpDocument(const uint8_t *rgba, int sw, int sh, const double *quad, int &ow, int &oh) {
    auto dist = [quad](int a, int b) {
        return std::hypot(quad[a * 2] - quad[b * 2], quad[a * 2 + 1] - quad[b * 2 + 1]);
    };
    const double width = std::min(dist(0, 1), dist(3, 2));
    const double height = std::min(dist(0, 3), dist(1, 2));
    ow = std::max(1, static_cast<int>(width));
    oh = std::max(1, static_cast<int>(height));
    const double dst[8] = {0, 0, width, 0, width, height, 0, height};
    double m[9];
    // the inverse map: the output rectangle -> the photo
    Perspective(dst, quad, m);
    std::vector<uint8_t> out(static_cast<size_t>(ow) * oh * 4, 0);
    for (int y = 0; y < oh; y++) {
        for (int x = 0; x < ow; x++) {
            double wz = m[6] * x + m[7] * y + m[8];
            double fx = (m[0] * x + m[1] * y + m[2]) / wz;
            double fy = (m[3] * x + m[4] * y + m[5]) / wz;
            int x0 = static_cast<int>(std::floor(fx));
            int y0 = static_cast<int>(std::floor(fy));
            double ax = fx - x0;
            double ay = fy - y0;
            uint8_t *o = &out[(static_cast<size_t>(y) * ow + x) * 4];
            double acc[4] = {0, 0, 0, 0};
            for (int k = 0; k < 4; k++) {
                int xx = x0 + (k & 1);
                int yy = y0 + (k >> 1);
                if (xx < 0 || yy < 0 || xx >= sw || yy >= sh) {
                    continue;
                }
                double wgt = ((k & 1) ? ax : 1 - ax) * ((k >> 1) ? ay : 1 - ay);
                const uint8_t *s = &rgba[(static_cast<size_t>(yy) * sw + xx) * 4];
                for (int c = 0; c < 4; c++) {
                    acc[c] += s[c] * wgt;
                }
            }
            for (int c = 0; c < 4; c++) {
                o[c] = Sat(acc[c]);
            }
        }
    }
    return out;
}

}  // namespace itb
