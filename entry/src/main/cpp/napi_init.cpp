// libitbnative.so: native kernels for ArkTS (document scanner corner detection and perspective crop)
#include "napi/native_api.h"
#include "document_detector.h"
#include "image_tracer.h"
#include "seam_carver.h"
#include "digests.h"
#include "codecs.h"
#include "kdf.h"
#include "rar.h"
#include "filters_more.h"
#include "fractal.h"
#include "ssim.h"
#include "png_quant.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

bool GetBuffer(napi_env env, napi_value v, void **data, size_t *len) {
    bool isAb = false;
    napi_is_arraybuffer(env, v, &isAb);
    if (!isAb) {
        return false;
    }
    return napi_get_arraybuffer_info(env, v, data, len) == napi_ok;
}

double GetNumber(napi_env env, napi_value v) {
    double d = 0;
    napi_get_value_double(env, v, &d);
    return d;
}

// findDocumentCorners(rgba: ArrayBuffer, w: number, h: number, scale: number): number[]
napi_value FindDocumentCorners(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value result;
    napi_create_array(env, &result);
    if (argc < 4) {
        return result;
    }
    void *data = nullptr;
    size_t len = 0;
    if (!GetBuffer(env, args[0], &data, &len)) {
        return result;
    }
    int w = static_cast<int>(GetNumber(env, args[1]));
    int h = static_cast<int>(GetNumber(env, args[2]));
    double scale = GetNumber(env, args[3]);
    if (w <= 0 || h <= 0 || len < static_cast<size_t>(w) * h * 4) {
        return result;
    }
    std::vector<double> c = itb::FindDocumentCorners(static_cast<const uint8_t *>(data), w, h, scale);
    for (size_t i = 0; i < c.size(); i++) {
        napi_value v;
        napi_create_double(env, c[i], &v);
        napi_set_element(env, result, static_cast<uint32_t>(i), v);
    }
    return result;
}

// warpDocument(rgba: ArrayBuffer, w: number, h: number, quad: number[]): ArrayBuffer ([w, h] Int32 + RGBA)
napi_value WarpDocument(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    if (argc < 4) {
        return undefined;
    }
    void *data = nullptr;
    size_t len = 0;
    if (!GetBuffer(env, args[0], &data, &len)) {
        return undefined;
    }
    int w = static_cast<int>(GetNumber(env, args[1]));
    int h = static_cast<int>(GetNumber(env, args[2]));
    if (w <= 0 || h <= 0 || len < static_cast<size_t>(w) * h * 4) {
        return undefined;
    }
    double quad[8] = {0};
    for (uint32_t i = 0; i < 8; i++) {
        napi_value v;
        if (napi_get_element(env, args[3], i, &v) == napi_ok) {
            quad[i] = GetNumber(env, v);
        }
    }
    int ow = 0;
    int oh = 0;
    std::vector<uint8_t> out = itb::WarpDocument(static_cast<const uint8_t *>(data), w, h, quad, ow, oh);
    void *outData = nullptr;
    napi_value ab;
    if (napi_create_arraybuffer(env, 8 + out.size(), &outData, &ab) != napi_ok) {
        return undefined;
    }
    int32_t hdr[2] = {ow, oh};
    std::memcpy(outData, hdr, 8);
    std::memcpy(static_cast<uint8_t *>(outData) + 8, out.data(), out.size());
    return ab;
}

// imageToSvg(rgba: ArrayBuffer, w: number, h: number, options: number[16], appVersion: string): string
// ('' when the tracer failed)
napi_value ImageToSvg(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string svg;
    void *data = nullptr;
    size_t len = 0;
    if (argc >= 5 && GetBuffer(env, args[0], &data, &len)) {
        int w = static_cast<int>(GetNumber(env, args[1]));
        int h = static_cast<int>(GetNumber(env, args[2]));
        float o[16] = {0};
        for (uint32_t i = 0; i < 16; i++) {
            napi_value v;
            if (napi_get_element(env, args[3], i, &v) == napi_ok) {
                o[i] = static_cast<float>(GetNumber(env, v));
            }
        }
        size_t vlen = 0;
        napi_get_value_string_utf8(env, args[4], nullptr, 0, &vlen);
        std::string version(vlen, '\0');
        napi_get_value_string_utf8(env, args[4], &version[0], vlen + 1, &vlen);
        itb::TracerOptions opt;
        opt.lineThreshold = o[0];
        opt.quadraticThreshold = o[1];
        opt.pathOmit = o[2];
        opt.colorSampling = o[3];
        opt.numberOfColors = o[4];
        opt.minColorRatio = o[5];
        opt.colorQuantCycles = o[6];
        opt.scale = o[7];
        opt.roundCoords = o[8];
        opt.lineControlPointRadius = o[9];
        opt.quadraticControlPointRadius = o[10];
        opt.description = o[11];
        opt.viewBox = o[12];
        opt.blurRadius = o[13];
        opt.blurDelta = o[14];
        opt.seed = o[15];
        if (w > 0 && h > 0 && len >= static_cast<size_t>(w) * h * 4) {
            try {
                svg = itb::ImageToSvg(static_cast<const uint8_t *>(data), w, h, opt, version);
            } catch (...) {
                svg.clear();
            }
        }
    }
    napi_value result;
    napi_create_string_utf8(env, svg.c_str(), svg.size(), &result);
    return result;
}

// seamCarve(rgba: ArrayBuffer (Float32 RGBA 0..1), w, h, targetW, targetH, mask: ArrayBuffer | undefined (w * h
// bytes 0 / 1), backward: boolean, removal: boolean): ArrayBuffer ([w, h] Int32 + Float32 RGBA)
napi_value SeamCarveNative(napi_env env, napi_callback_info info) {
    size_t argc = 8;
    napi_value args[8] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    if (argc < 8 || !GetBuffer(env, args[0], &data, &len)) {
        return undefined;
    }
    int w = static_cast<int>(GetNumber(env, args[1]));
    int h = static_cast<int>(GetNumber(env, args[2]));
    int tw = static_cast<int>(GetNumber(env, args[3]));
    int th = static_cast<int>(GetNumber(env, args[4]));
    if (w <= 0 || h <= 0 || len < static_cast<size_t>(w) * h * 4 * sizeof(float)) {
        return undefined;
    }
    std::vector<uint8_t> mask;
    void *maskData = nullptr;
    size_t maskLen = 0;
    if (GetBuffer(env, args[5], &maskData, &maskLen) && maskLen >= static_cast<size_t>(w) * h) {
        mask.assign(static_cast<uint8_t *>(maskData), static_cast<uint8_t *>(maskData) + static_cast<size_t>(w) * h);
    }
    bool backward = false;
    bool removal = false;
    napi_get_value_bool(env, args[6], &backward);
    napi_get_value_bool(env, args[7], &removal);
    int ow = 0;
    int oh = 0;
    std::vector<float> out;
    try {
        out = itb::SeamCarve(static_cast<const float *>(data), w, h, tw, th, mask, backward, removal, ow, oh);
    } catch (...) {
        return undefined;
    }
    void *outData = nullptr;
    napi_value ab;
    size_t bytes = out.size() * sizeof(float);
    if (napi_create_arraybuffer(env, 8 + bytes, &outData, &ab) != napi_ok) {
        return undefined;
    }
    int32_t hdr[2] = {ow, oh};
    std::memcpy(outData, hdr, 8);
    std::memcpy(static_cast<uint8_t *>(outData) + 8, out.data(), bytes);
    return ab;
}

std::mutex g_digestLock;
std::map<int, std::unique_ptr<itb::Digest>> g_digests;
int g_nextDigest = 1;

std::string GetString(napi_env env, napi_value v) {
    size_t len = 0;
    napi_get_value_string_utf8(env, v, nullptr, 0, &len);
    std::string s(len, '\0');
    napi_get_value_string_utf8(env, v, &s[0], len + 1, &len);
    return s;
}

// digestNew(name): handle, -1 when the digest isn't available
napi_value DigestNew(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int id = -1;
    if (argc >= 1) {
        std::unique_ptr<itb::Digest> d = itb::CreateDigest(GetString(env, args[0]));
        if (d) {
            std::lock_guard<std::mutex> lock(g_digestLock);
            id = g_nextDigest++;
            g_digests[id] = std::move(d);
        }
    }
    napi_value r;
    napi_create_int32(env, id, &r);
    return r;
}

// digestUpdate(handle, data: ArrayBuffer, length: number)
napi_value DigestUpdate(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    if (argc < 3 || !GetBuffer(env, args[1], &data, &len)) {
        return undefined;
    }
    int id = static_cast<int>(GetNumber(env, args[0]));
    size_t n = std::min(len, static_cast<size_t>(GetNumber(env, args[2])));
    itb::Digest *d = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_digestLock);
        auto it = g_digests.find(id);
        if (it != g_digests.end()) {
            d = it->second.get();
        }
    }
    if (d != nullptr) {
        d->Update(static_cast<const uint8_t *>(data), n);
    }
    return undefined;
}

// digestFinal(handle): lower-case hex ('' for an unknown handle); the handle is released
napi_value DigestFinal(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string hex;
    if (argc >= 1) {
        int id = static_cast<int>(GetNumber(env, args[0]));
        std::unique_ptr<itb::Digest> d;
        {
            std::lock_guard<std::mutex> lock(g_digestLock);
            auto it = g_digests.find(id);
            if (it != g_digests.end()) {
                d = std::move(it->second);
                g_digests.erase(it);
            }
        }
        if (d) {
            static const char *digits = "0123456789abcdef";
            for (uint8_t b : d->Final()) {
                hex.push_back(digits[b >> 4]);
                hex.push_back(digits[b & 15]);
            }
        }
    }
    napi_value r;
    napi_create_string_utf8(env, hex.c_str(), hex.size(), &r);
    return r;
}

napi_value MakeBuffer(napi_env env, const std::vector<uint8_t> &bytes) {
    void *outData = nullptr;
    napi_value ab;
    if (napi_create_arraybuffer(env, bytes.size(), &outData, &ab) != napi_ok) {
        napi_value u;
        napi_get_undefined(env, &u);
        return u;
    }
    if (!bytes.empty()) {
        std::memcpy(outData, bytes.data(), bytes.size());
    }
    return ab;
}

// archiveCodec(op, data: ArrayBuffer, level): ArrayBuffer | undefined (undefined = malformed input / unknown op)
napi_value ArchiveCodec(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    if (argc < 3 || !GetBuffer(env, args[1], &data, &len)) {
        return undefined;
    }
    std::vector<uint8_t> out;
    if (!itb::RunCodec(GetString(env, args[0]), static_cast<const uint8_t *>(data), len,
                       static_cast<int>(GetNumber(env, args[2])), out)) {
        return undefined;
    }
    return MakeBuffer(env, out);
}

// coderDecode(method, props: ArrayBuffer, data: ArrayBuffer, outSize): ArrayBuffer | undefined
napi_value CoderDecode(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *props = nullptr;
    size_t propsLen = 0;
    void *data = nullptr;
    size_t len = 0;
    if (argc < 4 || !GetBuffer(env, args[1], &props, &propsLen) || !GetBuffer(env, args[2], &data, &len)) {
        return undefined;
    }
    std::vector<uint8_t> out;
    if (!itb::RunCoderDecode(GetString(env, args[0]), static_cast<const uint8_t *>(props), propsLen,
                             static_cast<const uint8_t *>(data), len,
                             static_cast<size_t>(GetNumber(env, args[3])), out)) {
        return undefined;
    }
    return MakeBuffer(env, out);
}

// archiveKey(kind, password UTF-16LE: ArrayBuffer, salt: ArrayBuffer, param): kind "7z" (param = numCyclesPower)
// returns the 32-byte AES key; kind "rar3" returns the AES-128 key + IV
napi_value ArchiveKey(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *pw = nullptr;
    size_t pwLen = 0;
    void *salt = nullptr;
    size_t saltLen = 0;
    if (argc < 4 || !GetBuffer(env, args[1], &pw, &pwLen) || !GetBuffer(env, args[2], &salt, &saltLen)) {
        return undefined;
    }
    std::string kind = GetString(env, args[0]);
    std::vector<uint8_t> out;
    if (kind == "7z") {
        out = itb::SevenZipAesKey(static_cast<const uint8_t *>(pw), pwLen, static_cast<const uint8_t *>(salt), saltLen,
                                  static_cast<int>(GetNumber(env, args[3])));
    } else if (kind == "rar3" && saltLen >= 8) {
        out = itb::Rar3AesKeyIv(static_cast<const uint8_t *>(pw), pwLen, static_cast<const uint8_t *>(salt));
    } else {
        return undefined;
    }
    return MakeBuffer(env, out);
}

// rarRead(data: ArrayBuffer, password: string, mode 0 list / 1 extract / 2 verify): ArrayBuffer (see RarSerialize)
napi_value RarReadNative(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    if (argc < 3 || !GetBuffer(env, args[0], &data, &len)) {
        return undefined;
    }
    itb::RarResult r = itb::RarRead(static_cast<const uint8_t *>(data), len, GetString(env, args[1]),
                                    static_cast<int>(GetNumber(env, args[2])));
    return MakeBuffer(env, itb::RarSerialize(r));
}

// imageOp(name, rgba Float32 ArrayBuffer, w, h, params: number[]): the filtered Float32 RGBA (same size) | undefined
napi_value ImageOpNative(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    if (argc < 5 || !GetBuffer(env, args[1], &data, &len)) {
        return undefined;
    }
    int w = static_cast<int>(GetNumber(env, args[2]));
    int h = static_cast<int>(GetNumber(env, args[3]));
    std::vector<double> params;
    uint32_t count = 0;
    if (napi_get_array_length(env, args[4], &count) == napi_ok) {
        for (uint32_t i = 0; i < count; i++) {
            napi_value e;
            napi_get_element(env, args[4], i, &e);
            params.push_back(GetNumber(env, e));
        }
    }
    std::vector<float> px(len / sizeof(float));
    std::memcpy(px.data(), data, px.size() * sizeof(float));
    if (!itb::ImageOp(GetString(env, args[0]), px, w, h, params)) {
        return undefined;
    }
    void *outData = nullptr;
    napi_value ab;
    if (napi_create_arraybuffer(env, px.size() * sizeof(float), &outData, &ab) != napi_ok) {
        return undefined;
    }
    std::memcpy(outData, px.data(), px.size() * sizeof(float));
    return ab;
}

// rarTestArchive(kind, data): a hand-encoded RAR 4 archive for the DEBUG self-test
napi_value RarTestArchiveNative(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    if (argc < 2 || !GetBuffer(env, args[1], &data, &len)) {
        return undefined;
    }
    return MakeBuffer(env, itb::RarTestArchive(static_cast<int>(GetNumber(env, args[0])),
                                               static_cast<const uint8_t *>(data), len));
}

// fractalRows(params: number[], stops: number[]): ArrayBuffer | undefined (FractalEngine escape-time rows, BGRA)
napi_value FractalRowsNative(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    if (argc < 2) {
        return undefined;
    }
    auto readArray = [env](napi_value arr, std::vector<double> &dst) -> bool {
        bool isArr = false;
        napi_is_array(env, arr, &isArr);
        if (!isArr) {
            return false;
        }
        uint32_t n = 0;
        napi_get_array_length(env, arr, &n);
        dst.resize(n);
        for (uint32_t i = 0; i < n; i++) {
            napi_value v;
            napi_get_element(env, arr, i, &v);
            dst[i] = GetNumber(env, v);
        }
        return true;
    };
    std::vector<double> params;
    std::vector<double> stopsD;
    if (!readArray(args[0], params) || !readArray(args[1], stopsD)) {
        return undefined;
    }
    std::vector<uint32_t> stops(stopsD.size());
    for (size_t i = 0; i < stopsD.size(); i++) {
        stops[i] = static_cast<uint32_t>(static_cast<int64_t>(stopsD[i]));
    }
    std::vector<uint8_t> out;
    if (!itb::FractalRows2D(params, stops, out)) {
        return undefined;
    }
    return MakeBuffer(env, out);
}

// ssimTotal / psnrSum(first: ArrayBuffer, second: ArrayBuffer, w: number, h: number): number (Compression Lab's
// metrics: the four SSIM channel scores summed, or highlightDifferences' PSNR sum; -1 = bad arguments)
napi_value PairMetric(napi_env env, napi_callback_info info,
                      double (*metric)(const uint8_t *, size_t, const uint8_t *, size_t, int64_t, int64_t)) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    double score = -1;
    void *first = nullptr;
    size_t firstLen = 0;
    void *second = nullptr;
    size_t secondLen = 0;
    if (argc >= 4 && GetBuffer(env, args[0], &first, &firstLen) && GetBuffer(env, args[1], &second, &secondLen)) {
        const double w = GetNumber(env, args[2]);
        const double h = GetNumber(env, args[3]);
        // whole positive sizes only (NaN fails every comparison)
        if (w >= 1 && h >= 1 && w <= 1073741824.0 && h <= 1073741824.0 && w == std::floor(w) &&
            h == std::floor(h)) {
            score = metric(static_cast<const uint8_t *>(first), firstLen, static_cast<const uint8_t *>(second),
                           secondLen, static_cast<int64_t>(w), static_cast<int64_t>(h));
        }
    }
    napi_value result;
    napi_create_double(env, score, &result);
    return result;
}

napi_value SsimTotalNative(napi_env env, napi_callback_info info) {
    return PairMetric(env, info, itb::SsimTotal);
}

napi_value PsnrSumNative(napi_env env, napi_callback_info info) {
    return PairMetric(env, info, itb::PsnrSum);
}

// pngQuant(rgba: ArrayBuffer, w: number, h: number, colors: number, passes: number, dither: boolean):
// ArrayBuffer | undefined (PngEncoder preparePng's PNG_QUANT result; undefined = bad arguments)
napi_value PngQuantNative(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value args[6] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    napi_value undefined;
    napi_get_undefined(env, &undefined);
    void *data = nullptr;
    size_t len = 0;
    bool dither = false;
    if (argc < 6 || !GetBuffer(env, args[0], &data, &len) || napi_get_value_bool(env, args[5], &dither) != napi_ok) {
        return undefined;
    }
    const double w = GetNumber(env, args[1]);
    const double h = GetNumber(env, args[2]);
    const double colors = GetNumber(env, args[3]);
    const double passes = GetNumber(env, args[4]);
    // whole numbers in range only (NaN fails every comparison)
    if (!(w >= 1 && h >= 1 && w <= 1073741824.0 && h <= 1073741824.0 && w == std::floor(w) && h == std::floor(h) &&
          colors >= 2 && colors <= 256 && colors == std::floor(colors) && passes >= 0 && passes <= 64 &&
          passes == std::floor(passes))) {
        return undefined;
    }
    std::vector<uint8_t> out;
    if (!itb::PngQuantPrepared(static_cast<const uint8_t *>(data), len, static_cast<int64_t>(w),
                               static_cast<int64_t>(h), static_cast<int>(colors), static_cast<int>(passes), dither,
                               out)) {
        return undefined;
    }
    return MakeBuffer(env, out);
}

}  // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"findDocumentCorners", nullptr, FindDocumentCorners, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"warpDocument", nullptr, WarpDocument, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"imageToSvg", nullptr, ImageToSvg, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"seamCarve", nullptr, SeamCarveNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"digestNew", nullptr, DigestNew, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"digestUpdate", nullptr, DigestUpdate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"digestFinal", nullptr, DigestFinal, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"archiveCodec", nullptr, ArchiveCodec, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"coderDecode", nullptr, CoderDecode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"archiveKey", nullptr, ArchiveKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rarRead", nullptr, RarReadNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rarTestArchive", nullptr, RarTestArchiveNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"imageOp", nullptr, ImageOpNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"fractalRows", nullptr, FractalRowsNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"ssimTotal", nullptr, SsimTotalNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"psnrSum", nullptr, PsnrSumNative, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pngQuant", nullptr, PngQuantNative, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module itbModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "itbnative",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterItbNativeModule(void) {
    napi_module_register(&itbModule);
}
