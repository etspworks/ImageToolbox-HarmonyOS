// ZSTD frames (RFC 8878): an LZ77 compressor writing raw literals and sequences with the predefined FSE tables,
// and a decoder for raw / RLE / compressed blocks (raw / RLE literals, predefined / RLE / repeat sequence modes).
#include "codecs.h"

#include <algorithm>
#include <cstring>

namespace itb {
namespace {

// ---------------------------------------------------------------- XXH64

const uint64_t Q1 = 11400714785074694791ull;
const uint64_t Q2 = 14029467366897019727ull;
const uint64_t Q3 = 1609587929392839161ull;
const uint64_t Q4 = 9650029242287828579ull;
const uint64_t Q5 = 2870177450012600261ull;

inline uint64_t Rotl64(uint64_t x, int r) {
    return (x << r) | (x >> (64 - r));
}
inline uint64_t Rd64(const uint8_t *p) {
    uint64_t v = 0;
    for (int i = 7; i >= 0; i--) {
        v = (v << 8) | p[i];
    }
    return v;
}
inline uint32_t Rd32(const uint8_t *p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}
inline uint64_t Round(uint64_t acc, uint64_t in) {
    acc += in * Q2;
    acc = Rotl64(acc, 31);
    return acc * Q1;
}
inline uint64_t Merge(uint64_t acc, uint64_t v) {
    acc ^= Round(0, v);
    return acc * Q1 + Q4;
}

uint64_t Xxh64(const uint8_t *p, size_t len, uint64_t seed) {
    const uint8_t *end = p + len;
    uint64_t h;
    if (len >= 32) {
        uint64_t v1 = seed + Q1 + Q2;
        uint64_t v2 = seed + Q2;
        uint64_t v3 = seed;
        uint64_t v4 = seed - Q1;
        const uint8_t *limit = end - 32;
        do {
            v1 = Round(v1, Rd64(p));
            v2 = Round(v2, Rd64(p + 8));
            v3 = Round(v3, Rd64(p + 16));
            v4 = Round(v4, Rd64(p + 24));
            p += 32;
        } while (p <= limit);
        h = Rotl64(v1, 1) + Rotl64(v2, 7) + Rotl64(v3, 12) + Rotl64(v4, 18);
        h = Merge(h, v1);
        h = Merge(h, v2);
        h = Merge(h, v3);
        h = Merge(h, v4);
    } else {
        h = seed + Q5;
    }
    h += static_cast<uint64_t>(len);
    while (p + 8 <= end) {
        h ^= Round(0, Rd64(p));
        h = Rotl64(h, 27) * Q1 + Q4;
        p += 8;
    }
    if (p + 4 <= end) {
        h ^= static_cast<uint64_t>(Rd32(p)) * Q1;
        h = Rotl64(h, 23) * Q2 + Q3;
        p += 4;
    }
    while (p < end) {
        h ^= (*p) * Q5;
        h = Rotl64(h, 11) * Q1;
        p++;
    }
    h ^= h >> 33;
    h *= Q2;
    h ^= h >> 29;
    h *= Q3;
    h ^= h >> 32;
    return h;
}

// ---------------------------------------------------------------- code tables

const uint32_t LL_BASE[36] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 40,
                              48, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536};
const uint8_t LL_BITS[36] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3,
                             4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16};
const uint32_t ML_BASE[53] = {3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26,
                              27, 28, 29, 30, 31, 32, 33, 34, 35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259,
                              515, 1027, 2051, 4099, 8195, 16387, 32771, 65539};
const uint8_t ML_BITS[53] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                             0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16};
const int16_t LL_DEFAULT[36] = {4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2,
                                2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1};
const int16_t ML_DEFAULT[53] = {1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
                                1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1};
const int16_t OF_DEFAULT[29] = {1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1};

inline int HighBit(uint32_t v) {
    return 31 - __builtin_clz(v);
}

uint32_t LlCode(uint32_t ll) {
    if (ll < 16) {
        return ll;
    }
    for (int c = 35; c >= 16; c--) {
        if (ll >= LL_BASE[c]) {
            return static_cast<uint32_t>(c);
        }
    }
    return 16;
}

uint32_t MlCode(uint32_t ml) {
    for (int c = 52; c >= 0; c--) {
        if (ml >= ML_BASE[c]) {
            return static_cast<uint32_t>(c);
        }
    }
    return 0;
}

// FSE symbol spreading shared by both table builders
std::vector<uint8_t> Spread(const int16_t *norm, int maxSymbol, int tableLog) {
    int size = 1 << tableLog;
    std::vector<uint8_t> sym(size, 0);
    int high = size - 1;
    for (int s = 0; s <= maxSymbol; s++) {
        if (norm[s] == -1) {
            sym[high--] = static_cast<uint8_t>(s);
        }
    }
    int step = (size >> 1) + (size >> 3) + 3;
    int mask = size - 1;
    int pos = 0;
    for (int s = 0; s <= maxSymbol; s++) {
        for (int i = 0; i < norm[s]; i++) {
            sym[pos] = static_cast<uint8_t>(s);
            do {
                pos = (pos + step) & mask;
            } while (pos > high);
        }
    }
    return sym;
}

struct DecEntry {
    uint8_t symbol;
    uint8_t nbBits;
    uint16_t newState;
};

std::vector<DecEntry> BuildDecTable(const int16_t *norm, int maxSymbol, int tableLog) {
    int size = 1 << tableLog;
    std::vector<uint8_t> sym = Spread(norm, maxSymbol, tableLog);
    std::vector<uint32_t> next(maxSymbol + 1);
    for (int s = 0; s <= maxSymbol; s++) {
        next[s] = norm[s] == -1 ? 1 : static_cast<uint32_t>(norm[s]);
    }
    std::vector<DecEntry> t(size);
    for (int u = 0; u < size; u++) {
        uint8_t s = sym[u];
        uint32_t ns = next[s]++;
        int nb = tableLog - HighBit(ns);
        t[u].symbol = s;
        t[u].nbBits = static_cast<uint8_t>(nb);
        t[u].newState = static_cast<uint16_t>((ns << nb) - size);
    }
    return t;
}

struct EncTable {
    int tableLog;
    std::vector<uint16_t> stateTable;
    std::vector<int32_t> deltaFindState;
    std::vector<uint32_t> deltaNbBits;
};

EncTable BuildEncTable(const int16_t *norm, int maxSymbol, int tableLog) {
    EncTable e;
    e.tableLog = tableLog;
    int size = 1 << tableLog;
    std::vector<uint8_t> sym = Spread(norm, maxSymbol, tableLog);
    std::vector<uint32_t> cumul(maxSymbol + 2, 0);
    for (int s = 0; s <= maxSymbol; s++) {
        uint32_t c = norm[s] == -1 ? 1 : static_cast<uint32_t>(std::max<int16_t>(norm[s], 0));
        cumul[s + 1] = cumul[s] + c;
    }
    e.stateTable.assign(size, 0);
    std::vector<uint32_t> pos(cumul.begin(), cumul.end());
    for (int u = 0; u < size; u++) {
        uint8_t s = sym[u];
        e.stateTable[pos[s]++] = static_cast<uint16_t>(size + u);
    }
    e.deltaFindState.assign(maxSymbol + 1, 0);
    e.deltaNbBits.assign(maxSymbol + 1, 0);
    int32_t total = 0;
    for (int s = 0; s <= maxSymbol; s++) {
        int16_t c = norm[s];
        if (c == 0) {
            e.deltaNbBits[s] = (static_cast<uint32_t>(tableLog + 1) << 16) - size;
        } else if (c == -1 || c == 1) {
            e.deltaNbBits[s] = (static_cast<uint32_t>(tableLog) << 16) - size;
            e.deltaFindState[s] = total - 1;
            total++;
        } else {
            uint32_t maxBitsOut = static_cast<uint32_t>(tableLog - HighBit(static_cast<uint32_t>(c - 1)));
            uint32_t minStatePlus = static_cast<uint32_t>(c) << maxBitsOut;
            e.deltaNbBits[s] = (maxBitsOut << 16) - minStatePlus;
            e.deltaFindState[s] = total - c;
            total += c;
        }
    }
    return e;
}

struct BitOut {
    std::vector<uint8_t> out;
    uint64_t acc = 0;
    int n = 0;
    void Add(uint64_t v, int bits) {
        if (bits == 0) {
            return;
        }
        acc |= (v & ((1ull << bits) - 1)) << n;
        n += bits;
        while (n >= 8) {
            out.push_back(static_cast<uint8_t>(acc));
            acc >>= 8;
            n -= 8;
        }
    }
    void Close() {
        Add(1, 1);
        if (n > 0) {
            out.push_back(static_cast<uint8_t>(acc));
            acc = 0;
            n = 0;
        }
    }
};

struct EncState {
    uint32_t value;
    const EncTable *t;
    void Init(const EncTable &table, uint32_t symbol) {
        t = &table;
        uint32_t nbBitsOut = (table.deltaNbBits[symbol] + (1u << 15)) >> 16;
        uint32_t v = (nbBitsOut << 16) - table.deltaNbBits[symbol];
        value = table.stateTable[(v >> nbBitsOut) + table.deltaFindState[symbol]];
    }
    void Encode(BitOut &bo, uint32_t symbol) {
        uint32_t nbBitsOut = (value + t->deltaNbBits[symbol]) >> 16;
        bo.Add(value, static_cast<int>(nbBitsOut));
        value = t->stateTable[(value >> nbBitsOut) + t->deltaFindState[symbol]];
    }
    void Flush(BitOut &bo) {
        bo.Add(value, t->tableLog);
    }
};

struct Tables {
    EncTable ll;
    EncTable ml;
    EncTable of;
    std::vector<DecEntry> dll;
    std::vector<DecEntry> dml;
    std::vector<DecEntry> dof;
    Tables() {
        ll = BuildEncTable(LL_DEFAULT, 35, 6);
        ml = BuildEncTable(ML_DEFAULT, 52, 6);
        of = BuildEncTable(OF_DEFAULT, 28, 5);
        dll = BuildDecTable(LL_DEFAULT, 35, 6);
        dml = BuildDecTable(ML_DEFAULT, 52, 6);
        dof = BuildDecTable(OF_DEFAULT, 28, 5);
    }
};
const Tables &Tbl() {
    static Tables t;
    return t;
}

struct Seq {
    uint32_t litLen;
    uint32_t matchLen;
    uint32_t offset;
};

void PutLE(std::vector<uint8_t> &o, uint64_t v, int bytes) {
    for (int i = 0; i < bytes; i++) {
        o.push_back(static_cast<uint8_t>(v >> (8 * i)));
    }
}

// one compressed block: raw literals + predefined-mode sequences
std::vector<uint8_t> EncodeBlock(const std::vector<uint8_t> &lits, const std::vector<Seq> &seqs) {
    std::vector<uint8_t> o;
    size_t ls = lits.size();
    if (ls < 32) {
        o.push_back(static_cast<uint8_t>(ls << 3));
    } else if (ls < 4096) {
        uint32_t v = static_cast<uint32_t>((ls << 4) | (1 << 2));
        PutLE(o, v, 2);
    } else {
        uint32_t v = static_cast<uint32_t>((ls << 4) | (3 << 2));
        PutLE(o, v, 3);
    }
    o.insert(o.end(), lits.begin(), lits.end());
    size_t ns = seqs.size();
    if (ns < 128) {
        o.push_back(static_cast<uint8_t>(ns));
    } else if (ns < 0x7F00) {
        o.push_back(static_cast<uint8_t>((ns >> 8) + 128));
        o.push_back(static_cast<uint8_t>(ns));
    } else {
        o.push_back(255);
        PutLE(o, ns - 0x7F00, 2);
    }
    if (ns == 0) {
        return o;
    }
    o.push_back(0);  // predefined modes for literal lengths, offsets and match lengths
    const Tables &t = Tbl();
    std::vector<uint32_t> llc(ns), mlc(ns), ofc(ns), ofb(ns);
    for (size_t i = 0; i < ns; i++) {
        llc[i] = LlCode(seqs[i].litLen);
        mlc[i] = MlCode(seqs[i].matchLen);
        ofb[i] = seqs[i].offset + 3;
        ofc[i] = static_cast<uint32_t>(HighBit(ofb[i]));
    }
    BitOut bo;
    EncState sll;
    EncState sml;
    EncState sof;
    size_t last = ns - 1;
    sml.Init(t.ml, mlc[last]);
    sof.Init(t.of, ofc[last]);
    sll.Init(t.ll, llc[last]);
    bo.Add(seqs[last].litLen - LL_BASE[llc[last]], LL_BITS[llc[last]]);
    bo.Add(seqs[last].matchLen - ML_BASE[mlc[last]], ML_BITS[mlc[last]]);
    bo.Add(ofb[last], static_cast<int>(ofc[last]));
    for (size_t k = last; k-- > 0;) {
        sof.Encode(bo, ofc[k]);
        sml.Encode(bo, mlc[k]);
        sll.Encode(bo, llc[k]);
        bo.Add(seqs[k].litLen - LL_BASE[llc[k]], LL_BITS[llc[k]]);
        bo.Add(seqs[k].matchLen - ML_BASE[mlc[k]], ML_BITS[mlc[k]]);
        bo.Add(ofb[k], static_cast<int>(ofc[k]));
    }
    sml.Flush(bo);
    sof.Flush(bo);
    sll.Flush(bo);
    bo.Close();
    o.insert(o.end(), bo.out.begin(), bo.out.end());
    return o;
}

// ---------------------------------------------------------------- decoding helpers

struct BackBits {
    const uint8_t *d;
    int64_t bitPos;  // bits left above position 0
    bool bad = false;
    bool Init(const uint8_t *data, size_t len) {
        d = data;
        if (len == 0 || data[len - 1] == 0) {
            return false;
        }
        bitPos = static_cast<int64_t>(len) * 8 - (8 - HighBit(data[len - 1]));
        return true;
    }
    uint64_t Read(int n) {
        if (n == 0) {
            return 0;
        }
        bitPos -= n;
        uint64_t v = 0;
        for (int i = 0; i < n; i++) {
            int64_t b = bitPos + i;
            if (b < 0) {
                bad = true;  // reading past the start yields zeros
                continue;
            }
            v |= static_cast<uint64_t>((d[b >> 3] >> (b & 7)) & 1) << i;
        }
        return v;
    }
};

}  // namespace

std::vector<uint8_t> ZstdCompress(const uint8_t *data, size_t len, int level) {
    std::vector<uint8_t> out;
    PutLE(out, 0xFD2FB528u, 4);
    // single segment frame with the content size and a content checksum
    int fcsFlag;
    int fcsBytes;
    if (len < 256) {
        fcsFlag = 0;
        fcsBytes = 1;
    } else if (len < 65536 + 256) {
        fcsFlag = 1;
        fcsBytes = 2;
    } else if (len <= 0xFFFFFFFFu) {
        fcsFlag = 2;
        fcsBytes = 4;
    } else {
        fcsFlag = 3;
        fcsBytes = 8;
    }
    out.push_back(static_cast<uint8_t>((fcsFlag << 6) | 0x20 | 0x04));
    PutLE(out, fcsFlag == 1 ? len - 256 : len, fcsBytes);
    const size_t kBlock = 128 * 1024;
    const int hashBits = 17;
    std::vector<int32_t> head(static_cast<size_t>(1) << hashBits, -1);
    std::vector<int32_t> prev(len > 0 ? len : 1, -1);
    uint32_t depth = level <= 3 ? 4 : (level <= 6 ? 32 : 128);
    size_t maxDist = level <= 3 ? (1u << 20) : (level <= 6 ? (1u << 23) : (1u << 24));
    size_t inserted = 0;
    auto hashAt = [&](size_t i) -> uint32_t {
        uint32_t v = static_cast<uint32_t>(data[i]) | (static_cast<uint32_t>(data[i + 1]) << 8) |
                     (static_cast<uint32_t>(data[i + 2]) << 16) | (static_cast<uint32_t>(data[i + 3]) << 24);
        return (v * 2654435761u) >> (32 - hashBits);
    };
    auto insertUpTo = [&](size_t p) {
        while (inserted < p) {
            if (inserted + 4 <= len) {
                uint32_t h = hashAt(inserted);
                prev[inserted] = head[h];
                head[h] = static_cast<int32_t>(inserted);
            }
            inserted++;
        }
    };
    if (len == 0) {
        // one empty raw block
        PutLE(out, 1, 3);
    }
    for (size_t bstart = 0; bstart < len; bstart += kBlock) {
        size_t bend = std::min(len, bstart + kBlock);
        bool lastBlock = bend == len;
        std::vector<uint8_t> lits;
        std::vector<Seq> seqs;
        size_t anchor = bstart;
        size_t pos = bstart;
        while (pos + 4 <= bend) {
            insertUpTo(pos);
            int32_t cand = head[hashAt(pos)];
            size_t bestLen = 0;
            size_t bestOff = 0;
            uint32_t chain = depth;
            while (cand >= 0 && chain-- > 0) {
                size_t c = static_cast<size_t>(cand);
                size_t off = pos - c;
                if (off > maxDist) {
                    break;
                }
                size_t l = 0;
                size_t maxL = std::min<size_t>(bend - pos, 131074);
                while (l < maxL && data[c + l] == data[pos + l]) {
                    l++;
                }
                if (l > bestLen) {
                    bestLen = l;
                    bestOff = off;
                }
                cand = prev[c];
            }
            if (bestLen >= 4) {
                Seq s;
                s.litLen = static_cast<uint32_t>(pos - anchor);
                s.matchLen = static_cast<uint32_t>(bestLen);
                s.offset = static_cast<uint32_t>(bestOff);
                lits.insert(lits.end(), data + anchor, data + pos);
                seqs.push_back(s);
                pos += bestLen;
                anchor = pos;
            } else {
                pos++;
            }
        }
        lits.insert(lits.end(), data + anchor, data + bend);
        std::vector<uint8_t> body = EncodeBlock(lits, seqs);
        size_t raw = bend - bstart;
        if (body.size() < raw) {
            uint32_t hdr = (lastBlock ? 1u : 0u) | (2u << 1) | (static_cast<uint32_t>(body.size()) << 3);
            PutLE(out, hdr, 3);
            out.insert(out.end(), body.begin(), body.end());
        } else {
            uint32_t hdr = (lastBlock ? 1u : 0u) | (0u << 1) | (static_cast<uint32_t>(raw) << 3);
            PutLE(out, hdr, 3);
            out.insert(out.end(), data + bstart, data + bend);
        }
    }
    PutLE(out, static_cast<uint32_t>(Xxh64(data, len, 0)), 4);
    return out;
}

bool ZstdDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    out.clear();
    size_t p = 0;
    bool any = false;
    const Tables &t = Tbl();
    while (p + 4 <= len) {
        uint32_t magic = Rd32(data + p);
        if ((magic & 0xFFFFFFF0u) == 0x184D2A50u) {
            if (p + 8 > len) {
                return false;
            }
            p += 8 + Rd32(data + p + 4);
            continue;
        }
        if (magic != 0xFD2FB528u) {
            return any;
        }
        p += 4;
        if (p >= len) {
            return false;
        }
        uint8_t fhd = data[p++];
        int fcsFlag = fhd >> 6;
        bool single = (fhd & 0x20) != 0;
        bool checksum = (fhd & 0x04) != 0;
        int dictFlag = fhd & 3;
        if (!single) {
            p++;  // window descriptor
        }
        static const int dictBytes[4] = {0, 1, 2, 4};
        p += dictBytes[dictFlag];
        static const int fcsSizes[4] = {0, 2, 4, 8};
        int fcsBytes = fcsSizes[fcsFlag];
        if (fcsFlag == 0 && single) {
            fcsBytes = 1;
        }
        p += fcsBytes;
        if (p > len) {
            return false;
        }
        size_t frameStart = out.size();
        uint32_t rep[3] = {1, 4, 8};
        // repeat-mode tables carried between blocks
        std::vector<DecEntry> prevLL = t.dll;
        std::vector<DecEntry> prevML = t.dml;
        std::vector<DecEntry> prevOF = t.dof;
        int logLL = 6;
        int logML = 6;
        int logOF = 5;
        while (true) {
            if (p + 3 > len) {
                return false;
            }
            uint32_t bh = static_cast<uint32_t>(data[p]) | (static_cast<uint32_t>(data[p + 1]) << 8) |
                          (static_cast<uint32_t>(data[p + 2]) << 16);
            p += 3;
            bool last = (bh & 1) != 0;
            uint32_t type = (bh >> 1) & 3;
            size_t size = bh >> 3;
            if (type == 0) {
                if (p + size > len) {
                    return false;
                }
                out.insert(out.end(), data + p, data + p + size);
                p += size;
            } else if (type == 1) {
                if (p >= len) {
                    return false;
                }
                out.insert(out.end(), size, data[p]);
                p += 1;
            } else if (type == 2) {
                if (p + size > len) {
                    return false;
                }
                const uint8_t *b = data + p;
                size_t q = 0;
                uint8_t lh = b[0];
                int ltype = lh & 3;
                int sf = (lh >> 2) & 3;
                size_t litSize;
                if (ltype >= 2) {
                    return false;  // Huffman-coded literals are not supported
                }
                if (sf == 0 || sf == 2) {
                    litSize = lh >> 3;
                    q = 1;
                } else if (sf == 1) {
                    litSize = (lh >> 4) | (static_cast<size_t>(b[1]) << 4);
                    q = 2;
                } else {
                    litSize = (lh >> 4) | (static_cast<size_t>(b[1]) << 4) | (static_cast<size_t>(b[2]) << 12);
                    q = 3;
                }
                std::vector<uint8_t> lits;
                if (ltype == 0) {
                    if (q + litSize > size) {
                        return false;
                    }
                    lits.assign(b + q, b + q + litSize);
                    q += litSize;
                } else {
                    if (q >= size) {
                        return false;
                    }
                    lits.assign(litSize, b[q]);
                    q += 1;
                }
                if (q >= size) {
                    return false;
                }
                size_t ns = b[q++];
                if (ns >= 128) {
                    if (ns == 255) {
                        ns = 0x7F00 + (static_cast<size_t>(b[q]) | (static_cast<size_t>(b[q + 1]) << 8));
                        q += 2;
                    } else {
                        ns = ((ns - 128) << 8) + b[q];
                        q += 1;
                    }
                }
                size_t litPos = 0;
                if (ns > 0) {
                    uint8_t modes = b[q++];
                    int mLL = modes >> 6;
                    int mOF = (modes >> 4) & 3;
                    int mML = (modes >> 2) & 3;
                    auto setup = [&](int mode, std::vector<DecEntry> &table, int &log,
                                     const std::vector<DecEntry> &def, int defLog) -> bool {
                        if (mode == 0) {
                            table = def;
                            log = defLog;
                        } else if (mode == 1) {
                            if (q >= size) {
                                return false;
                            }
                            table.assign(1, DecEntry{b[q++], 0, 0});
                            log = 0;
                        } else if (mode == 2) {
                            return false;  // FSE-compressed tables are not supported
                        }
                        return true;
                    };
                    if (!setup(mLL, prevLL, logLL, t.dll, 6) || !setup(mOF, prevOF, logOF, t.dof, 5) ||
                        !setup(mML, prevML, logML, t.dml, 6)) {
                        return false;
                    }
                    BackBits bb;
                    if (!bb.Init(b + q, size - q)) {
                        return false;
                    }
                    uint32_t stLL = static_cast<uint32_t>(bb.Read(logLL));
                    uint32_t stOF = static_cast<uint32_t>(bb.Read(logOF));
                    uint32_t stML = static_cast<uint32_t>(bb.Read(logML));
                    for (size_t i = 0; i < ns; i++) {
                        uint8_t ofCode = prevOF[stOF].symbol;
                        uint8_t mlCode = prevML[stML].symbol;
                        uint8_t llCode = prevLL[stLL].symbol;
                        if (ofCode > 31 || mlCode > 52 || llCode > 35) {
                            return false;
                        }
                        uint64_t offVal = (1ull << ofCode) + bb.Read(ofCode);
                        uint32_t ml = ML_BASE[mlCode] + static_cast<uint32_t>(bb.Read(ML_BITS[mlCode]));
                        uint32_t ll = LL_BASE[llCode] + static_cast<uint32_t>(bb.Read(LL_BITS[llCode]));
                        uint32_t offset;
                        if (offVal > 3) {
                            offset = static_cast<uint32_t>(offVal - 3);
                            rep[2] = rep[1];
                            rep[1] = rep[0];
                            rep[0] = offset;
                        } else {
                            uint32_t idx = static_cast<uint32_t>(offVal) - 1 + (ll == 0 ? 1 : 0);
                            if (idx == 0) {
                                offset = rep[0];
                            } else {
                                offset = idx == 3 ? rep[0] - 1 : rep[idx];
                                if (idx > 1) {
                                    rep[2] = rep[1];
                                }
                                rep[1] = rep[0];
                                rep[0] = offset;
                            }
                        }
                        if (litPos + ll > lits.size()) {
                            return false;
                        }
                        out.insert(out.end(), lits.begin() + litPos, lits.begin() + litPos + ll);
                        litPos += ll;
                        if (offset == 0 || offset > out.size() - frameStart) {
                            return false;
                        }
                        size_t from = out.size() - offset;
                        for (uint32_t k = 0; k < ml; k++) {
                            out.push_back(out[from + k]);
                        }
                        if (i + 1 < ns) {
                            const DecEntry &a = prevLL[stLL];
                            stLL = a.newState + static_cast<uint32_t>(bb.Read(a.nbBits));
                            const DecEntry &m = prevML[stML];
                            stML = m.newState + static_cast<uint32_t>(bb.Read(m.nbBits));
                            const DecEntry &f = prevOF[stOF];
                            stOF = f.newState + static_cast<uint32_t>(bb.Read(f.nbBits));
                        }
                    }
                    if (bb.bad) {
                        return false;
                    }
                }
                out.insert(out.end(), lits.begin() + litPos, lits.end());
                p += size;
            } else {
                return false;
            }
            if (last) {
                break;
            }
        }
        if (checksum) {
            if (p + 4 > len) {
                return false;
            }
            if (Rd32(data + p) != static_cast<uint32_t>(Xxh64(out.data() + frameStart, out.size() - frameStart, 0))) {
                return false;
            }
            p += 4;
        }
        any = true;
    }
    return any;
}

}  // namespace itb
