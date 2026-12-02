// LZ4 frame format (lz4 1.9 frame spec) with an LZ4 block compressor (hash chains) and decoder.
#include "codecs.h"

#include <algorithm>
#include <cstring>

namespace itb {
namespace {

const uint32_t P1 = 2654435761u;
const uint32_t P2 = 2246822519u;
const uint32_t P3 = 3266489917u;
const uint32_t P4 = 668265263u;
const uint32_t P5 = 374761393u;

inline uint32_t Rotl(uint32_t x, int r) {
    return (x << r) | (x >> (32 - r));
}
inline uint32_t Read32(const uint8_t *p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

uint32_t Xxh32(const uint8_t *p, size_t len, uint32_t seed) {
    const uint8_t *end = p + len;
    uint32_t h;
    if (len >= 16) {
        uint32_t v1 = seed + P1 + P2;
        uint32_t v2 = seed + P2;
        uint32_t v3 = seed;
        uint32_t v4 = seed - P1;
        const uint8_t *limit = end - 16;
        do {
            v1 = Rotl(v1 + Read32(p) * P2, 13) * P1;
            v2 = Rotl(v2 + Read32(p + 4) * P2, 13) * P1;
            v3 = Rotl(v3 + Read32(p + 8) * P2, 13) * P1;
            v4 = Rotl(v4 + Read32(p + 12) * P2, 13) * P1;
            p += 16;
        } while (p <= limit);
        h = Rotl(v1, 1) + Rotl(v2, 7) + Rotl(v3, 12) + Rotl(v4, 18);
    } else {
        h = seed + P5;
    }
    h += static_cast<uint32_t>(len);
    while (p + 4 <= end) {
        h = Rotl(h + Read32(p) * P3, 17) * P4;
        p += 4;
    }
    while (p < end) {
        h = Rotl(h + (*p) * P5, 11) * P1;
        p++;
    }
    h ^= h >> 15;
    h *= P2;
    h ^= h >> 13;
    h *= P3;
    h ^= h >> 16;
    return h;
}

void PutLE32(std::vector<uint8_t> &o, uint32_t v) {
    for (int i = 0; i < 4; i++) {
        o.push_back(static_cast<uint8_t>(v >> (8 * i)));
    }
}

void PutLength(std::vector<uint8_t> &o, size_t extra) {
    while (extra >= 255) {
        o.push_back(255);
        extra -= 255;
    }
    o.push_back(static_cast<uint8_t>(extra));
}

void EmitSequence(std::vector<uint8_t> &o, const uint8_t *lit, size_t litLen, size_t offset, size_t matchLen) {
    size_t ml = matchLen >= 4 ? matchLen - 4 : 0;
    uint8_t token = static_cast<uint8_t>((std::min<size_t>(litLen, 15) << 4) | (matchLen > 0 ? std::min<size_t>(ml, 15) : 0));
    o.push_back(token);
    if (litLen >= 15) {
        PutLength(o, litLen - 15);
    }
    o.insert(o.end(), lit, lit + litLen);
    if (matchLen == 0) {
        return;
    }
    o.push_back(static_cast<uint8_t>(offset));
    o.push_back(static_cast<uint8_t>(offset >> 8));
    if (ml >= 15) {
        PutLength(o, ml - 15);
    }
}

// one independent LZ4 block
std::vector<uint8_t> CompressBlock(const uint8_t *src, size_t n, int level) {
    std::vector<uint8_t> o;
    const int hashBits = 16;
    std::vector<int32_t> head(static_cast<size_t>(1) << hashBits, -1);
    std::vector<int32_t> prev(n > 0 ? n : 1, -1);
    uint32_t depth = level <= 3 ? 1 : (level <= 6 ? 16 : 128);
    size_t anchor = 0;
    size_t pos = 0;
    // the last match must start 12 bytes before the end; the last 5 bytes are literals
    size_t matchLimit = n >= 12 ? n - 12 : 0;
    size_t lenLimit = n >= 5 ? n - 5 : 0;
    auto hashAt = [&](size_t i) -> uint32_t { return (Read32(src + i) * 2654435761u) >> (32 - hashBits); };
    auto insert = [&](size_t i) {
        uint32_t h = hashAt(i);
        prev[i] = head[h];
        head[h] = static_cast<int32_t>(i);
    };
    while (pos < matchLimit) {
        uint32_t h = hashAt(pos);
        int32_t cand = head[h];
        size_t bestLen = 0;
        size_t bestOff = 0;
        uint32_t chain = depth;
        while (cand >= 0 && chain-- > 0) {
            size_t c = static_cast<size_t>(cand);
            size_t off = pos - c;
            if (off > 65535) {
                break;
            }
            if (Read32(src + c) == Read32(src + pos)) {
                size_t l = 4;
                while (pos + l < lenLimit && src[c + l] == src[pos + l]) {
                    l++;
                }
                if (l > bestLen) {
                    bestLen = l;
                    bestOff = off;
                }
            }
            cand = prev[c];
        }
        insert(pos);
        if (bestLen >= 4) {
            EmitSequence(o, src + anchor, pos - anchor, bestOff, bestLen);
            size_t endPos = pos + bestLen;
            for (size_t i = pos + 1; i < endPos && i < matchLimit; i++) {
                insert(i);
            }
            pos = endPos;
            anchor = pos;
        } else {
            pos++;
        }
    }
    EmitSequence(o, src + anchor, n - anchor, 0, 0);
    return o;
}

// base = where back references may reach (the frame start: linked blocks refer to earlier blocks)
bool DecompressBlock(const uint8_t *src, size_t n, std::vector<uint8_t> &out, size_t maxOut, size_t base) {
    size_t p = 0;
    size_t start = out.size();
    while (p < n) {
        uint8_t token = src[p++];
        size_t lit = token >> 4;
        if (lit == 15) {
            uint8_t b;
            do {
                if (p >= n) {
                    return false;
                }
                b = src[p++];
                lit += b;
            } while (b == 255);
        }
        if (p + lit > n || out.size() - start + lit > maxOut) {
            return false;
        }
        out.insert(out.end(), src + p, src + p + lit);
        p += lit;
        if (p >= n) {
            break;  // the last sequence has no match
        }
        if (p + 2 > n) {
            return false;
        }
        size_t off = static_cast<size_t>(src[p]) | (static_cast<size_t>(src[p + 1]) << 8);
        p += 2;
        size_t ml = token & 15;
        if (ml == 15) {
            uint8_t b;
            do {
                if (p >= n) {
                    return false;
                }
                b = src[p++];
                ml += b;
            } while (b == 255);
        }
        ml += 4;
        if (off == 0 || off > out.size() - base || out.size() - start + ml > maxOut) {
            return false;
        }
        size_t from = out.size() - off;
        for (size_t i = 0; i < ml; i++) {
            out.push_back(out[from + i]);
        }
    }
    return true;
}

}  // namespace

std::vector<uint8_t> Lz4FrameCompress(const uint8_t *data, size_t len, int level) {
    std::vector<uint8_t> out;
    PutLE32(out, 0x184D2204u);
    size_t descStart = out.size();
    // FLG: version 01, independent blocks, content size, content checksum; BD: 4 MiB blocks
    out.push_back(0x40 | 0x20 | 0x08 | 0x04);
    out.push_back(0x70);
    for (int i = 0; i < 8; i++) {
        out.push_back(static_cast<uint8_t>(static_cast<uint64_t>(len) >> (8 * i)));
    }
    out.push_back(static_cast<uint8_t>((Xxh32(out.data() + descStart, out.size() - descStart, 0) >> 8) & 0xFF));
    const size_t blockMax = 4u << 20;
    for (size_t pos = 0; pos < len; pos += blockMax) {
        size_t n = std::min(blockMax, len - pos);
        std::vector<uint8_t> b = CompressBlock(data + pos, n, level);
        if (b.size() >= n) {
            PutLE32(out, static_cast<uint32_t>(n) | 0x80000000u);
            out.insert(out.end(), data + pos, data + pos + n);
        } else {
            PutLE32(out, static_cast<uint32_t>(b.size()));
            out.insert(out.end(), b.begin(), b.end());
        }
    }
    PutLE32(out, 0);
    PutLE32(out, Xxh32(data, len, 0));
    return out;
}

bool Lz4FrameDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    out.clear();
    size_t p = 0;
    bool any = false;
    while (p + 4 <= len) {
        uint32_t magic = Read32(data + p);
        if ((magic & 0xFFFFFFF0u) == 0x184D2A50u) {
            // skippable frame
            if (p + 8 > len) {
                return false;
            }
            p += 8 + Read32(data + p + 4);
            continue;
        }
        if (magic != 0x184D2204u) {
            return any;
        }
        p += 4;
        if (p + 3 > len) {
            return false;
        }
        size_t descStart = p;
        uint8_t flg = data[p++];
        uint8_t bd = data[p++];
        if ((flg >> 6) != 1) {
            return false;
        }
        bool blockChecksum = (flg & 0x10) != 0;
        bool contentSize = (flg & 0x08) != 0;
        bool contentChecksum = (flg & 0x04) != 0;
        bool dictId = (flg & 0x01) != 0;
        if (contentSize) {
            p += 8;
        }
        if (dictId) {
            p += 4;
        }
        if (p >= len) {
            return false;
        }
        if (data[p] != ((Xxh32(data + descStart, p - descStart, 0) >> 8) & 0xFF)) {
            return false;
        }
        p++;
        size_t blockMax = static_cast<size_t>(1) << (8 + 2 * ((bd >> 4) & 7));
        size_t frameStart = out.size();
        while (true) {
            if (p + 4 > len) {
                return false;
            }
            uint32_t bs = Read32(data + p);
            p += 4;
            if (bs == 0) {
                break;
            }
            size_t n = bs & 0x7FFFFFFFu;
            if (p + n > len) {
                return false;
            }
            if (bs & 0x80000000u) {
                out.insert(out.end(), data + p, data + p + n);
            } else if (!DecompressBlock(data + p, n, out, blockMax, frameStart)) {
                return false;
            }
            p += n;
            if (blockChecksum) {
                p += 4;
            }
        }
        if (contentChecksum) {
            if (p + 4 > len) {
                return false;
            }
            if (Read32(data + p) != Xxh32(out.data() + frameStart, out.size() - frameStart, 0)) {
                return false;
            }
            p += 4;
        }
        any = true;
    }
    return any;
}

}  // namespace itb
