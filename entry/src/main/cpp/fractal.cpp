#include "fractal.h"

#include <algorithm>
#include <cmath>

namespace itb {
namespace {

// formula ids (FractalEngine.ets)
constexpr int T_MANDELBROT = 0;
constexpr int T_JULIA = 1;
constexpr int T_BURNING_SHIP = 2;
constexpr int T_TRICORN = 3;
constexpr int T_MULTIBROT = 4;
constexpr int T_MULTICORN = 5;
constexpr int T_CELTIC = 6;
constexpr int T_BUFFALO = 7;
constexpr int T_PERP_BS = 8;
constexpr int T_PHOENIX = 9;
constexpr int T_BS_JULIA = 17;
constexpr int T_CELTIC_JULIA = 18;

constexpr double PERIOD_EPS = 1e-13;
constexpr double PI = 3.141592653589793;

// JavaScript Math.round for the non-negative channel values here
inline double JsRound(double v) { return std::floor(v + 0.5); }

struct Job {
    int type = 0;
    int width = 1;
    int height = 1;
    int rowStart = 0;
    int rowEnd = 1;
    double cx = 0;
    double cy = 0;
    double span = 3;
    double aspect = 1;
    int maxIter = 320;
    double power = 2;
    double bailout = 4;
    int ss = 1;
    int coloring = 0;
    double cycles = 1;
    double offset = 0;
    uint32_t inside = 0xFF000000u;
    double juliaRe = 0;
    double juliaIm = 0;
    double phoenixRe = 0;
    double phoenixIm = 0;
    const std::vector<uint32_t> *stops = nullptr;
};

struct Result {
    bool esc = false;
    double mu = 0;
    double n = 0;
    double trap = 0;
    double ang = 0;
};

uint32_t PaletteAt(const std::vector<uint32_t> &stops, double position) {
    const size_t n = stops.size();
    if (n == 1) {
        return stops[0];
    }
    const double wrapped = std::isfinite(position) ? position - std::floor(position) : 0;
    const double scaled = wrapped * static_cast<double>(n - 1);
    double firstD = std::floor(scaled);
    if (firstD < 0) {
        firstD = 0;
    }
    if (firstD > static_cast<double>(n - 1)) {
        firstD = static_cast<double>(n - 1);
    }
    const size_t first = static_cast<size_t>(firstD);
    const size_t second = first + 1 < n ? first + 1 : n - 1;
    const double f = scaled - firstD;
    const uint32_t a = stops[first];
    const uint32_t b = stops[second];
    auto ch = [](uint32_t c, int s) { return static_cast<double>((c >> s) & 0xFFu); };
    const uint32_t r = static_cast<uint32_t>(JsRound(ch(a, 16) + (ch(b, 16) - ch(a, 16)) * f));
    const uint32_t g = static_cast<uint32_t>(JsRound(ch(a, 8) + (ch(b, 8) - ch(a, 8)) * f));
    const uint32_t bl = static_cast<uint32_t>(JsRound(ch(a, 0) + (ch(b, 0) - ch(a, 0)) * f));
    return 0xFF000000u | (r << 16) | (g << 8) | bl;
}

// z^p into (pr, pi): FractalEngine cpow
inline void Cpow(double x, double y, double p, double &pr, double &pi) {
    if (p == 2) {
        pr = x * x - y * y;
        pi = 2 * x * y;
        return;
    }
    if (p == std::floor(p) && p > 0 && p <= 12) {
        double a = x;
        double b = y;
        for (int k = 1; k < static_cast<int>(p); k++) {
            const double t = a * x - b * y;
            b = a * y + b * x;
            a = t;
        }
        pr = a;
        pi = b;
        return;
    }
    const double r = std::pow(x * x + y * y, p / 2);
    const double th = std::atan2(y, x) * p;
    pr = r * std::cos(th);
    pi = r * std::sin(th);
}

void FinishSmooth(Result &res, int n, double x, double y, double p) {
    res.esc = true;
    res.n = n;
    const double m2 = x * x + y * y;
    const double lz = std::log(m2) / 2;
    const double lp = std::log(std::max(1.0001, std::fabs(p)));
    const double nu = lz > 0 ? std::log(lz / std::log(2.0)) / lp : 0;
    res.mu = std::max(0.0, n + 1 - nu);
    res.ang = std::atan2(y, x);
}

void EscapeClassic(const Job &J, double x0, double y0, Result &res) {
    const int t = J.type;
    const int maxIter = J.maxIter;
    const double p = J.power;
    const double b2 = J.bailout * J.bailout;
    const bool julia = t == T_JULIA || t == T_BS_JULIA || t == T_CELTIC_JULIA;
    double x = julia ? x0 : 0;
    double y = julia ? y0 : 0;
    const double cr = julia ? J.juliaRe : x0;
    const double ci = julia ? J.juliaIm : y0;
    double px = 0;
    double py = 0;
    double trap = 1e30;
    res.esc = false;
    if (t == T_MANDELBROT && p == 2) {
        const double q = (x0 - 0.25) * (x0 - 0.25) + y0 * y0;
        if (q * (q + (x0 - 0.25)) <= 0.25 * y0 * y0 || (x0 + 1) * (x0 + 1) + y0 * y0 <= 0.0625) {
            res.n = maxIter;
            res.trap = 0;
            return;
        }
    }
    const bool periodic = t != T_PHOENIX;
    double sx = x;
    double sy = y;
    int checkLen = 8;
    int checkN = 0;
    double pr = 0;
    double pi = 0;
    for (int n = 0; n < maxIter; n++) {
        switch (t) {
            case T_BURNING_SHIP:
            case T_BS_JULIA:
                Cpow(std::fabs(x), std::fabs(y), p, pr, pi);
                break;
            case T_TRICORN:
            case T_MULTICORN:
                Cpow(x, -y, p, pr, pi);
                break;
            case T_CELTIC:
            case T_CELTIC_JULIA:
                Cpow(x, y, p, pr, pi);
                pr = std::fabs(pr);
                break;
            case T_BUFFALO:
                Cpow(std::fabs(x), std::fabs(y), p, pr, pi);
                pr -= std::fabs(x);
                pi -= std::fabs(y);
                break;
            case T_PERP_BS:
                Cpow(x, std::fabs(y), p, pr, pi);
                pi = -pi;
                break;
            default:
                Cpow(x, y, p, pr, pi);
        }
        double nx = pr + cr;
        double ny = pi + ci;
        if (t == T_PHOENIX) {
            nx += J.phoenixRe * px - J.phoenixIm * py;
            ny += J.phoenixRe * py + J.phoenixIm * px;
        }
        px = x;
        py = y;
        x = nx;
        y = ny;
        const double m2 = x * x + y * y;
        if (m2 < trap) {
            trap = m2;
        }
        if (m2 > b2) {
            FinishSmooth(res, n, x, y, p);
            res.trap = trap;
            return;
        }
        if (periodic) {
            if (std::fabs(x - sx) < PERIOD_EPS && std::fabs(y - sy) < PERIOD_EPS) {
                break;
            }
            if (++checkN == checkLen) {
                checkN = 0;
                checkLen *= 2;
                sx = x;
                sy = y;
            }
        }
    }
    res.n = maxIter;
    res.trap = trap;
    res.ang = std::atan2(y, x);
}

uint32_t ColorEscape(const Job &J, const Result &res) {
    if (!res.esc) {
        return J.inside;
    }
    double t = 0;
    switch (J.coloring) {
        case 1:
            t = res.n / J.maxIter * 8;
            break;
        case 2:
            t = std::sqrt(std::sqrt(res.trap)) * 0.5;
            break;
        case 3:
            t = (res.ang + PI) / (2 * PI);
            break;
        default:
            t = res.mu / J.maxIter;
    }
    return PaletteAt(*J.stops, t * J.cycles + J.offset);
}

bool IsClassic(int t) { return (t >= T_MANDELBROT && t <= T_PHOENIX) || t == T_BS_JULIA || t == T_CELTIC_JULIA; }

}  // namespace

bool FractalRows2D(const std::vector<double> &p, const std::vector<uint32_t> &stops, std::vector<uint8_t> &out) {
    if (p.size() < 21 || stops.empty()) {
        return false;
    }
    for (int i : {0, 1, 2, 3, 4, 9, 12, 13, 16}) {   // integer fields: reject NaN/inf/out-of-range before casting
        if (!std::isfinite(p[i]) || p[i] < -2147483648.0 || p[i] > 4294967295.0) {
            return false;
        }
    }
    if (p[1] <= 0 || p[2] <= 0 || p[1] * p[2] > 268435456.0) {   // width*height bound: 256 MP
        return false;
    }
    Job J;
    J.type = static_cast<int>(p[0]);
    J.width = static_cast<int>(p[1]);
    J.height = static_cast<int>(p[2]);
    J.rowStart = static_cast<int>(p[3]);
    J.rowEnd = static_cast<int>(p[4]);
    J.cx = p[5];
    J.cy = p[6];
    J.span = p[7];
    J.aspect = p[8];
    J.maxIter = static_cast<int>(p[9]);
    J.power = p[10];
    J.bailout = p[11];
    J.ss = std::max(1, static_cast<int>(p[12]));
    J.coloring = static_cast<int>(p[13]);
    J.cycles = p[14];
    J.offset = p[15];
    J.inside = static_cast<uint32_t>(p[16]);
    J.juliaRe = p[17];
    J.juliaIm = p[18];
    J.phoenixRe = p[19];
    J.phoenixIm = p[20];
    J.stops = &stops;
    if (!IsClassic(J.type) || J.width <= 0 || J.height <= 0 || J.rowStart < 0 || J.rowEnd > J.height ||
        J.rowEnd <= J.rowStart || J.ss > 16) {
        return false;
    }
    const int w = J.width;
    const int rows = J.rowEnd - J.rowStart;
    out.assign(static_cast<size_t>(w) * rows * 4, 0);
    const double hs = J.span * J.aspect;
    const int ss = J.ss;
    const double inv = 1.0 / ss;
    const double k = ss * ss;
    Result res;
    for (int py = J.rowStart; py < J.rowEnd; py++) {
        for (int px = 0; px < w; px++) {
            double r = 0;
            double g = 0;
            double b = 0;
            for (int sy = 0; sy < ss; sy++) {
                for (int sx = 0; sx < ss; sx++) {
                    const double nx = (px + (sx + 0.5) * inv) / w;
                    const double ny = (py + (sy + 0.5) * inv) / J.height;
                    EscapeClassic(J, J.cx + (nx - 0.5) * hs, J.cy + (0.5 - ny) * J.span, res);
                    const uint32_t c = ColorEscape(J, res);
                    r += (c >> 16) & 0xFFu;
                    g += (c >> 8) & 0xFFu;
                    b += c & 0xFFu;
                }
            }
            const size_t o = (static_cast<size_t>(py - J.rowStart) * w + px) * 4;
            // BGRA (the PixelMap's native order)
            out[o] = static_cast<uint8_t>(JsRound(b / k));
            out[o + 1] = static_cast<uint8_t>(JsRound(g / k));
            out[o + 2] = static_cast<uint8_t>(JsRound(r / k));
            out[o + 3] = 255;
        }
    }
    return true;
}

}  // namespace itb
