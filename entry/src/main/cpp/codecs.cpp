// RunCodec: the single entry point the N-API layer calls for the archive codecs.
#include "codecs.h"

namespace itb {

bool RunCodec(const std::string &op, const uint8_t *data, size_t len, int level, std::vector<uint8_t> &out) {
    if (op == "xz") {
        out = XzCompress(data, len, level);
        return true;
    }
    if (op == "unxz") {
        return XzDecompress(data, len, out);
    }
    if (op == "lzma") {
        out = LzmaAloneCompress(data, len, level);
        return true;
    }
    if (op == "unlzma") {
        return LzmaAloneDecompress(data, len, out);
    }
    if (op == "lzip") {
        out = LzipCompress(data, len, level);
        return true;
    }
    if (op == "unlzip") {
        return LzipDecompress(data, len, out);
    }
    if (op == "lz4") {
        out = Lz4FrameCompress(data, len, level);
        return true;
    }
    if (op == "unlz4") {
        return Lz4FrameDecompress(data, len, out);
    }
    if (op == "bzip2") {
        out = Bzip2Compress(data, len, level);
        return true;
    }
    if (op == "unbzip2") {
        return Bzip2Decompress(data, len, out);
    }
    if (op == "zstd") {
        out = ZstdCompress(data, len, level);
        return true;
    }
    if (op == "unzstd") {
        return ZstdDecompress(data, len, out);
    }
    if (op == "brotli") {
        out = BrotliCompress(data, len, level);
        return true;
    }
    if (op == "unbrotli") {
        return BrotliDecompress(data, len, out);
    }
    // 7z coders: "lzma1raw" = 5 property bytes + raw LZMA, "lzma2raw" = 1 property byte + LZMA2 chunks
    if (op == "lzma1raw" || op == "lzma1rawEos") {
        LzmaProps p = LzmaPropsForLevel(level);
        if (p.dictSize > len && len >= 4096) {
            uint32_t d = 4096;
            while (d < len) {
                d <<= 1;
            }
            p.dictSize = d;
        }
        out.clear();
        out.push_back(static_cast<uint8_t>((p.pb * 5 + p.lp) * 9 + p.lc));
        for (int i = 0; i < 4; i++) {
            out.push_back(static_cast<uint8_t>(p.dictSize >> (8 * i)));
        }
        std::vector<uint8_t> body = LzmaEncodeRaw(data, len, p, level, op == "lzma1rawEos");
        out.insert(out.end(), body.begin(), body.end());
        return true;
    }
    if (op == "ppmd7") {
        // libarchive's 7zip writer: PPMd order 6 with a 16 MiB model
        const int order = 6;
        const uint32_t mem = 1u << 24;
        out.clear();
        out.push_back(static_cast<uint8_t>(order));
        for (int i = 0; i < 4; i++) {
            out.push_back(static_cast<uint8_t>(mem >> (8 * i)));
        }
        std::vector<uint8_t> body = Ppmd7Compress(data, len, order, mem);
        out.insert(out.end(), body.begin(), body.end());
        return true;
    }
    if (op == "lzma2raw") {
        LzmaProps p = LzmaPropsForLevel(level);
        if (p.dictSize > len && len >= 4096) {
            uint32_t d = 4096;
            while (d < len) {
                d <<= 1;
            }
            p.dictSize = d;
        }
        out.clear();
        out.push_back(Lzma2DictProp(p.dictSize));
        std::vector<uint8_t> body = Lzma2EncodeRaw(data, len, p, level);
        out.insert(out.end(), body.begin(), body.end());
        return true;
    }
    return false;
}

bool RunCoderDecode(const std::string &method, const uint8_t *props, size_t propsLen, const uint8_t *data,
                    size_t len, size_t outSize, std::vector<uint8_t> &out) {
    out.clear();
    if (method == "lzma1") {
        if (propsLen < 5 || props[0] >= 225) {
            return false;
        }
        uint8_t b = props[0];
        LzmaProps p;
        p.lc = b % 9;
        b /= 9;
        p.lp = b % 5;
        p.pb = b / 5;
        p.dictSize = static_cast<uint32_t>(props[1]) | (static_cast<uint32_t>(props[2]) << 8) |
                     (static_cast<uint32_t>(props[3]) << 16) | (static_cast<uint32_t>(props[4]) << 24);
        return LzmaDecodeRaw(data, len, p, outSize, out) && out.size() == outSize;
    }
    if (method == "lzma2") {
        if (propsLen < 1 || props[0] > 40) {
            return false;
        }
        uint32_t dict = props[0] == 40 ? 0xFFFFFFFFu : ((2u | (props[0] & 1)) << (props[0] / 2 + 11));
        return Lzma2DecodeRaw(data, len, dict, out) && out.size() == outSize;
    }
    if (method == "bzip2") {
        return Bzip2Decompress(data, len, out) && out.size() == outSize;
    }
    if (method == "ppmd") {
        if (propsLen < 5) {
            return false;
        }
        uint32_t mem = static_cast<uint32_t>(props[1]) | (static_cast<uint32_t>(props[2]) << 8) |
                       (static_cast<uint32_t>(props[3]) << 16) | (static_cast<uint32_t>(props[4]) << 24);
        return Ppmd7Decompress(data, len, props[0], mem, outSize, out);
    }
    return false;
}

}  // namespace itb
