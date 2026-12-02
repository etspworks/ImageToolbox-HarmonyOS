// LZMA / LZMA2 encoder and decoder (format of the LZMA SDK) with the .lzma, .lz and .xz containers.
#include "codecs.h"

#include <algorithm>
#include <cstring>

namespace itb {

// ---------------------------------------------------------------- checksums

namespace {
struct CrcTables {
    uint32_t crc32[256];
    uint64_t crc64[256];
    CrcTables() {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i;
            for (int k = 0; k < 8; k++) {
                c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
            }
            crc32[i] = c;
            uint64_t d = i;
            for (int k = 0; k < 8; k++) {
                d = (d & 1) ? (0xC96C5795D7870F42ull ^ (d >> 1)) : (d >> 1);
            }
            crc64[i] = d;
        }
    }
};
const CrcTables &Tables() {
    static CrcTables t;
    return t;
}
}  // namespace

uint32_t Crc32(const uint8_t *data, size_t len, uint32_t crc) {
    const CrcTables &t = Tables();
    crc = ~crc;
    for (size_t i = 0; i < len; i++) {
        crc = t.crc32[(crc ^ data[i]) & 0xFF] ^ (crc >> 8);
    }
    return ~crc;
}

uint64_t Crc64(const uint8_t *data, size_t len, uint64_t crc) {
    const CrcTables &t = Tables();
    crc = ~crc;
    for (size_t i = 0; i < len; i++) {
        crc = t.crc64[(crc ^ data[i]) & 0xFF] ^ (crc >> 8);
    }
    return ~crc;
}

namespace {

typedef uint16_t Prob;
const uint32_t kTop = 1u << 24;
const int kNumStates = 12;
const int kEndPosModelIndex = 14;
const int kNumFullDistances = 128;
const int kMatchMaxLen = 273;
const int kNumAlignBits = 4;

inline void InitProbs(Prob *p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        p[i] = 1024;
    }
}

struct LenModel {
    Prob choice;
    Prob choice2;
    Prob low[16][8];
    Prob mid[16][8];
    Prob high[256];
    void Init() {
        choice = 1024;
        choice2 = 1024;
        InitProbs(&low[0][0], 16 * 8);
        InitProbs(&mid[0][0], 16 * 8);
        InitProbs(high, 256);
    }
};

struct Model {
    Prob isMatch[kNumStates][16];
    Prob isRep[kNumStates];
    Prob isRepG0[kNumStates];
    Prob isRepG1[kNumStates];
    Prob isRepG2[kNumStates];
    Prob isRep0Long[kNumStates][16];
    Prob posSlot[4][64];
    Prob posSpecial[kNumFullDistances - kEndPosModelIndex + 1];
    Prob align[16];
    LenModel len;
    LenModel repLen;
    std::vector<Prob> literal;
    void Init(int lc, int lp) {
        InitProbs(&isMatch[0][0], kNumStates * 16);
        InitProbs(isRep, kNumStates);
        InitProbs(isRepG0, kNumStates);
        InitProbs(isRepG1, kNumStates);
        InitProbs(isRepG2, kNumStates);
        InitProbs(&isRep0Long[0][0], kNumStates * 16);
        InitProbs(&posSlot[0][0], 4 * 64);
        InitProbs(posSpecial, kNumFullDistances - kEndPosModelIndex + 1);
        InitProbs(align, 16);
        len.Init();
        repLen.Init();
        literal.assign(static_cast<size_t>(0x300) << (lc + lp), 1024);
    }
};

inline int StateAfterLiteral(int s) {
    return s < 4 ? 0 : (s < 10 ? s - 3 : s - 6);
}
inline int StateAfterMatch(int s) {
    return s < 7 ? 7 : 10;
}
inline int StateAfterRep(int s) {
    return s < 7 ? 8 : 11;
}
inline int StateAfterShortRep(int s) {
    return s < 7 ? 9 : 11;
}

// ---------------------------------------------------------------- range encoder

struct RangeEncoder {
    std::vector<uint8_t> out;
    uint64_t low = 0;
    uint32_t range = 0xFFFFFFFFu;
    uint8_t cache = 0;
    uint64_t cacheSize = 1;

    void ShiftLow() {
        if (static_cast<uint32_t>(low) < 0xFF000000u || (low >> 32) != 0) {
            uint8_t carry = static_cast<uint8_t>(low >> 32);
            uint8_t temp = cache;
            do {
                out.push_back(static_cast<uint8_t>(temp + carry));
                temp = 0xFF;
            } while (--cacheSize != 0);
            cache = static_cast<uint8_t>(low >> 24);
        }
        cacheSize++;
        low = (low & 0x00FFFFFFu) << 8;
    }
    void Bit(Prob &p, uint32_t bit) {
        uint32_t bound = (range >> 11) * p;
        if (bit == 0) {
            range = bound;
            p = static_cast<Prob>(p + ((2048 - p) >> 5));
        } else {
            low += bound;
            range -= bound;
            p = static_cast<Prob>(p - (p >> 5));
        }
        while (range < kTop) {
            range <<= 8;
            ShiftLow();
        }
    }
    void Direct(uint32_t value, int bits) {
        while (bits-- > 0) {
            range >>= 1;
            if ((value >> bits) & 1) {
                low += range;
            }
            while (range < kTop) {
                range <<= 8;
                ShiftLow();
            }
        }
    }
    void Flush() {
        for (int i = 0; i < 5; i++) {
            ShiftLow();
        }
    }
    size_t Pending() const {
        return out.size() + static_cast<size_t>(cacheSize) + 5;
    }
};

void BitTreeEncode(RangeEncoder &rc, Prob *probs, int bits, uint32_t value) {
    uint32_t m = 1;
    for (int i = bits - 1; i >= 0; i--) {
        uint32_t b = (value >> i) & 1;
        rc.Bit(probs[m], b);
        m = (m << 1) | b;
    }
}

void BitTreeReverseEncode(RangeEncoder &rc, Prob *probs, int bits, uint32_t value) {
    uint32_t m = 1;
    for (int i = 0; i < bits; i++) {
        uint32_t b = value & 1;
        value >>= 1;
        rc.Bit(probs[m], b);
        m = (m << 1) | b;
    }
}

void LenEncode(RangeEncoder &rc, LenModel &m, uint32_t len, uint32_t posState) {
    if (len < 8) {
        rc.Bit(m.choice, 0);
        BitTreeEncode(rc, m.low[posState], 3, len);
    } else if (len < 16) {
        rc.Bit(m.choice, 1);
        rc.Bit(m.choice2, 0);
        BitTreeEncode(rc, m.mid[posState], 3, len - 8);
    } else {
        rc.Bit(m.choice, 1);
        rc.Bit(m.choice2, 1);
        BitTreeEncode(rc, m.high, 8, len - 16);
    }
}

inline uint32_t PosSlotOf(uint32_t dist) {
    if (dist < 4) {
        return dist;
    }
    uint32_t n = 31 - static_cast<uint32_t>(__builtin_clz(dist));
    return (n << 1) | ((dist >> (n - 1)) & 1);
}

// ---------------------------------------------------------------- match finder (hash chains over the whole input)

struct MatchFinder {
    const uint8_t *data;
    size_t size;
    uint32_t dictSize;
    uint32_t depth;
    uint32_t nice;
    std::vector<int32_t> head;
    std::vector<int32_t> prev;
    uint32_t hashBits;
    size_t mask;
    size_t inserted = 0;

    MatchFinder(const uint8_t *d, size_t n, uint32_t dict, uint32_t searchDepth, uint32_t niceLen)
        : data(d), size(n), dictSize(dict), depth(searchDepth), nice(niceLen) {
        hashBits = 16;
        while (hashBits < 20 && (1u << hashBits) < n) {
            hashBits++;
        }
        head.assign(static_cast<size_t>(1) << hashBits, -1);
        size_t window = 1;
        size_t need = std::min<size_t>(static_cast<size_t>(dict), std::max<size_t>(n, 1));
        while (window < need) {
            window <<= 1;
        }
        prev.assign(window, -1);
        mask = window - 1;
    }

    inline uint32_t Hash(size_t pos) const {
        uint32_t v = static_cast<uint32_t>(data[pos]) | (static_cast<uint32_t>(data[pos + 1]) << 8) |
                     (static_cast<uint32_t>(data[pos + 2]) << 16);
        return (v * 2654435761u) >> (32 - hashBits);
    }

    void InsertUpTo(size_t pos) {
        while (inserted < pos) {
            if (inserted + 3 <= size) {
                uint32_t h = Hash(inserted);
                prev[inserted & mask] = head[h];
                head[h] = static_cast<int32_t>(inserted);
            }
            inserted++;
        }
    }

    // longest match at pos (positions before pos must be inserted); dist0 = distance - 1
    uint32_t Find(size_t pos, uint32_t *dist0) {
        InsertUpTo(pos);
        if (pos + 3 > size) {
            return 0;
        }
        uint32_t maxLen = static_cast<uint32_t>(std::min<size_t>(kMatchMaxLen, size - pos));
        uint32_t best = 0;
        int32_t cand = head[Hash(pos)];
        uint32_t chain = depth;
        while (cand >= 0 && chain-- > 0) {
            size_t c = static_cast<size_t>(cand);
            size_t d = pos - c;
            if (d == 0 || d > dictSize || d > mask) {
                break;
            }
            if (data[c + best] == data[pos + best] && data[c] == data[pos]) {
                uint32_t l = 0;
                while (l < maxLen && data[c + l] == data[pos + l]) {
                    l++;
                }
                if (l > best) {
                    best = l;
                    *dist0 = static_cast<uint32_t>(d - 1);
                    if (l >= nice || l == maxLen) {
                        break;
                    }
                }
            }
            int32_t nx = prev[c & mask];
            if (nx >= cand) {
                break;
            }
            cand = nx;
        }
        if (best == 3 && *dist0 >= (1u << 15)) {
            best = 0;
        }
        return best >= 3 ? best : 0;
    }
};

struct EncoderSettings {
    uint32_t depth;
    uint32_t nice;
};

EncoderSettings SettingsForLevel(int level) {
    if (level <= 3) {
        return {8, 32};
    }
    if (level <= 6) {
        return {48, 128};
    }
    return {160, 273};
}

// the encoder keeps model, state and reps between LZMA2 chunks
struct LzmaEncoder {
    LzmaProps props;
    Model model;
    int state = 0;
    uint32_t reps[4] = {0, 0, 0, 0};
    const uint8_t *data;
    size_t size;
    MatchFinder mf;
    uint32_t pbMask;
    uint32_t lpMask;

    LzmaEncoder(const uint8_t *d, size_t n, const LzmaProps &p, int level)
        : props(p), data(d), size(n),
          mf(d, n, p.dictSize, SettingsForLevel(level).depth, SettingsForLevel(level).nice) {
        pbMask = (1u << p.pb) - 1;
        lpMask = (1u << p.lp) - 1;
        ResetState();
    }

    void ResetState() {
        model.Init(props.lc, props.lp);
        state = 0;
        reps[0] = reps[1] = reps[2] = reps[3] = 0;
    }

    void EncodeLiteral(RangeEncoder &rc, size_t pos) {
        uint32_t posState = static_cast<uint32_t>(pos) & pbMask;
        rc.Bit(model.isMatch[state][posState], 0);
        uint8_t prevByte = pos > 0 ? data[pos - 1] : 0;
        size_t ctx = ((static_cast<uint32_t>(pos) & lpMask) << props.lc) + (prevByte >> (8 - props.lc));
        Prob *probs = &model.literal[0x300 * ctx];
        uint32_t symbol = data[pos];
        if (state < 7) {
            symbol |= 0x100;
            do {
                rc.Bit(probs[symbol >> 8], (symbol >> 7) & 1);
                symbol <<= 1;
            } while (symbol < 0x10000);
        } else {
            uint32_t matchByte = pos > reps[0] ? data[pos - reps[0] - 1] : 0;
            uint32_t offs = 0x100;
            symbol |= 0x100;
            do {
                matchByte <<= 1;
                rc.Bit(probs[offs + (matchByte & offs) + (symbol >> 8)], (symbol >> 7) & 1);
                symbol <<= 1;
                offs &= ~(matchByte ^ symbol);
            } while (symbol < 0x10000);
        }
        state = StateAfterLiteral(state);
    }

    void EncodeDistance(RangeEncoder &rc, uint32_t dist, uint32_t len) {
        uint32_t lenState = std::min<uint32_t>(len - 2, 3);
        uint32_t slot = PosSlotOf(dist);
        BitTreeEncode(rc, model.posSlot[lenState], 6, slot);
        if (slot >= 4) {
            int footerBits = static_cast<int>((slot >> 1) - 1);
            uint32_t base = (2 | (slot & 1)) << footerBits;
            uint32_t reduced = dist - base;
            if (slot < kEndPosModelIndex) {
                BitTreeReverseEncode(rc, model.posSpecial + base - slot - 1, footerBits, reduced);
            } else {
                rc.Direct(reduced >> kNumAlignBits, footerBits - kNumAlignBits);
                BitTreeReverseEncode(rc, model.align, kNumAlignBits, reduced & 15);
            }
        }
    }

    void EncodeMatch(RangeEncoder &rc, size_t pos, uint32_t dist, uint32_t len) {
        uint32_t posState = static_cast<uint32_t>(pos) & pbMask;
        rc.Bit(model.isMatch[state][posState], 1);
        rc.Bit(model.isRep[state], 0);
        LenEncode(rc, model.len, len - 2, posState);
        EncodeDistance(rc, dist, len);
        reps[3] = reps[2];
        reps[2] = reps[1];
        reps[1] = reps[0];
        reps[0] = dist;
        state = StateAfterMatch(state);
    }

    void EncodeRep0(RangeEncoder &rc, size_t pos, uint32_t len) {
        uint32_t posState = static_cast<uint32_t>(pos) & pbMask;
        rc.Bit(model.isMatch[state][posState], 1);
        rc.Bit(model.isRep[state], 1);
        rc.Bit(model.isRepG0[state], 0);
        if (len == 1) {
            rc.Bit(model.isRep0Long[state][posState], 0);
            state = StateAfterShortRep(state);
            return;
        }
        rc.Bit(model.isRep0Long[state][posState], 1);
        LenEncode(rc, model.repLen, len - 2, posState);
        state = StateAfterRep(state);
    }

    void EncodeEndMarker(RangeEncoder &rc, size_t pos) {
        uint32_t posState = static_cast<uint32_t>(pos) & pbMask;
        rc.Bit(model.isMatch[state][posState], 1);
        rc.Bit(model.isRep[state], 0);
        LenEncode(rc, model.len, 0, posState);
        EncodeDistance(rc, 0xFFFFFFFFu, 2);
        state = StateAfterMatch(state);
    }

    uint32_t Rep0Len(size_t pos) const {
        size_t d = static_cast<size_t>(reps[0]) + 1;
        if (pos < d) {
            return 0;
        }
        uint32_t maxLen = static_cast<uint32_t>(std::min<size_t>(kMatchMaxLen, size - pos));
        uint32_t l = 0;
        while (l < maxLen && data[pos + l] == data[pos - d + l]) {
            l++;
        }
        return l;
    }

    // encodes [pos, end) until end or until the packed size reaches packedLimit; returns the position reached
    size_t Encode(RangeEncoder &rc, size_t pos, size_t end, size_t packedLimit) {
        uint32_t pendingDist = 0;
        uint32_t pendingLen = 0;
        bool havePending = false;
        while (pos < end) {
            if (rc.Pending() + 32 > packedLimit) {
                break;
            }
            uint32_t dist = 0;
            uint32_t len;
            if (havePending) {
                len = pendingLen;
                dist = pendingDist;
                havePending = false;
            } else {
                len = mf.Find(pos, &dist);
            }
            if (static_cast<size_t>(len) > end - pos) {
                len = static_cast<uint32_t>(end - pos);
                if (len < 3) {
                    len = 0;
                }
            }
            uint32_t repLen = Rep0Len(pos);
            if (static_cast<size_t>(repLen) > end - pos) {
                repLen = static_cast<uint32_t>(end - pos);
            }
            if (repLen >= 2 && repLen + 1 >= len) {
                EncodeRep0(rc, pos, repLen);
                pos += repLen;
                continue;
            }
            if (len >= 3 && len < mf.nice && pos + 1 < end) {
                // lazy evaluation: a longer match one byte later wins over this one
                uint32_t dist2 = 0;
                uint32_t len2 = mf.Find(pos + 1, &dist2);
                if (len2 > len + 1 || (len2 > len && dist2 < dist)) {
                    if (static_cast<size_t>(pos) > 0 && repLen == 1 && state >= 7) {
                        EncodeRep0(rc, pos, 1);
                    } else {
                        EncodeLiteral(rc, pos);
                    }
                    pos++;
                    pendingLen = len2;
                    pendingDist = dist2;
                    havePending = true;
                    continue;
                }
            }
            if (len >= 3) {
                if (dist == reps[0]) {
                    EncodeRep0(rc, pos, len);
                } else {
                    EncodeMatch(rc, pos, dist, len);
                }
                pos += len;
            } else {
                EncodeLiteral(rc, pos);
                pos++;
            }
        }
        return pos;
    }
};

// ---------------------------------------------------------------- decoder

struct RangeDecoder {
    const uint8_t *in;
    size_t len;
    size_t pos = 0;
    uint32_t range = 0xFFFFFFFFu;
    uint32_t code = 0;
    bool bad = false;

    bool Init(const uint8_t *data, size_t n) {
        in = data;
        len = n;
        pos = 0;
        range = 0xFFFFFFFFu;
        code = 0;
        if (n < 5 || data[0] != 0) {
            bad = true;
            return false;
        }
        for (int i = 1; i < 5; i++) {
            code = (code << 8) | data[i];
        }
        pos = 5;
        return true;
    }
    inline uint8_t Next() {
        if (pos < len) {
            return in[pos++];
        }
        bad = true;
        return 0;
    }
    inline uint32_t Bit(Prob &p) {
        uint32_t bound = (range >> 11) * p;
        uint32_t b;
        if (code < bound) {
            range = bound;
            p = static_cast<Prob>(p + ((2048 - p) >> 5));
            b = 0;
        } else {
            code -= bound;
            range -= bound;
            p = static_cast<Prob>(p - (p >> 5));
            b = 1;
        }
        if (range < kTop) {
            range <<= 8;
            code = (code << 8) | Next();
        }
        return b;
    }
    uint32_t Direct(int bits) {
        uint32_t res = 0;
        while (bits-- > 0) {
            range >>= 1;
            uint32_t t = (code - range) >> 31;
            code -= range & (t - 1);
            res = (res << 1) | (1 - t);
            if (range < kTop) {
                range <<= 8;
                code = (code << 8) | Next();
            }
        }
        return res;
    }
};

uint32_t BitTreeDecode(RangeDecoder &rc, Prob *probs, int bits) {
    uint32_t m = 1;
    for (int i = 0; i < bits; i++) {
        m = (m << 1) | rc.Bit(probs[m]);
    }
    return m - (1u << bits);
}

uint32_t BitTreeReverseDecode(RangeDecoder &rc, Prob *probs, int bits) {
    uint32_t m = 1;
    uint32_t res = 0;
    for (int i = 0; i < bits; i++) {
        uint32_t b = rc.Bit(probs[m]);
        m = (m << 1) | b;
        res |= b << i;
    }
    return res;
}

uint32_t LenDecode(RangeDecoder &rc, LenModel &m, uint32_t posState) {
    if (rc.Bit(m.choice) == 0) {
        return BitTreeDecode(rc, m.low[posState], 3);
    }
    if (rc.Bit(m.choice2) == 0) {
        return 8 + BitTreeDecode(rc, m.mid[posState], 3);
    }
    return 16 + BitTreeDecode(rc, m.high, 8);
}

struct LzmaDecoder {
    LzmaProps props;
    Model model;
    int state = 0;
    uint32_t reps[4] = {0, 0, 0, 0};
    std::vector<uint8_t> *out;
    size_t dictStart = 0;  // the dictionary begins here in `out` (LZMA2 dictionary resets)
    uint32_t dictSize = 0;

    void SetProps(const LzmaProps &p) {
        props = p;
    }
    void ResetState() {
        model.Init(props.lc, props.lp);
        state = 0;
        reps[0] = reps[1] = reps[2] = reps[3] = 0;
    }

    // decodes until outLimit bytes in `out` (or the end marker when outLimit == SIZE_MAX); false on errors
    bool Decode(RangeDecoder &rc, size_t outLimit, bool allowEnd, bool *sawEnd) {
        std::vector<uint8_t> &o = *out;
        uint32_t pbMask = (1u << props.pb) - 1;
        uint32_t lpMask = (1u << props.lp) - 1;
        while (o.size() < outLimit) {
            if (rc.bad) {
                return false;
            }
            size_t pos = o.size() - dictStart;
            uint32_t posState = static_cast<uint32_t>(pos) & pbMask;
            if (rc.Bit(model.isMatch[state][posState]) == 0) {
                uint8_t prevByte = pos > 0 ? o[o.size() - 1] : 0;
                size_t ctx = ((static_cast<uint32_t>(pos) & lpMask) << props.lc) + (prevByte >> (8 - props.lc));
                Prob *probs = &model.literal[0x300 * ctx];
                uint32_t symbol = 1;
                if (state < 7) {
                    do {
                        symbol = (symbol << 1) | rc.Bit(probs[symbol]);
                    } while (symbol < 0x100);
                } else {
                    if (pos <= reps[0]) {
                        return false;
                    }
                    uint32_t matchByte = o[o.size() - reps[0] - 1];
                    uint32_t offs = 0x100;
                    do {
                        // LzmaDec: offs keeps 0x100 while the decoded bits equal the match byte's bits
                        matchByte <<= 1;
                        uint32_t bit = offs;
                        offs &= matchByte;
                        uint32_t b = rc.Bit(probs[offs + bit + symbol]);
                        symbol = (symbol << 1) | b;
                        if (b == 0) {
                            offs ^= bit;
                        }
                    } while (symbol < 0x100);
                }
                o.push_back(static_cast<uint8_t>(symbol));
                state = StateAfterLiteral(state);
                continue;
            }
            uint32_t len;
            if (rc.Bit(model.isRep[state]) != 0) {
                if (pos == 0) {
                    return false;
                }
                if (rc.Bit(model.isRepG0[state]) == 0) {
                    if (rc.Bit(model.isRep0Long[state][posState]) == 0) {
                        state = StateAfterShortRep(state);
                        if (pos <= reps[0]) {
                            return false;
                        }
                        o.push_back(o[o.size() - reps[0] - 1]);
                        continue;
                    }
                } else {
                    uint32_t dist;
                    if (rc.Bit(model.isRepG1[state]) == 0) {
                        dist = reps[1];
                    } else {
                        if (rc.Bit(model.isRepG2[state]) == 0) {
                            dist = reps[2];
                        } else {
                            dist = reps[3];
                            reps[3] = reps[2];
                        }
                        reps[2] = reps[1];
                    }
                    reps[1] = reps[0];
                    reps[0] = dist;
                }
                len = LenDecode(rc, model.repLen, posState);
                state = StateAfterRep(state);
            } else {
                reps[3] = reps[2];
                reps[2] = reps[1];
                reps[1] = reps[0];
                len = LenDecode(rc, model.len, posState);
                state = StateAfterMatch(state);
                uint32_t lenState = std::min<uint32_t>(len, 3);
                uint32_t slot = BitTreeDecode(rc, model.posSlot[lenState], 6);
                uint32_t dist;
                if (slot < 4) {
                    dist = slot;
                } else {
                    int footerBits = static_cast<int>((slot >> 1) - 1);
                    dist = (2 | (slot & 1)) << footerBits;
                    if (slot < kEndPosModelIndex) {
                        dist += BitTreeReverseDecode(rc, model.posSpecial + dist - slot - 1, footerBits);
                    } else {
                        dist += rc.Direct(footerBits - kNumAlignBits) << kNumAlignBits;
                        dist += BitTreeReverseDecode(rc, model.align, kNumAlignBits);
                    }
                }
                if (dist == 0xFFFFFFFFu) {
                    if (sawEnd != nullptr) {
                        *sawEnd = true;
                    }
                    return allowEnd;
                }
                reps[0] = dist;
            }
            len += 2;
            size_t d = static_cast<size_t>(reps[0]) + 1;
            if (d > pos) {
                return false;
            }
            for (uint32_t i = 0; i < len && o.size() < outLimit; i++) {
                o.push_back(o[o.size() - d]);
            }
        }
        return true;
    }
};

}  // namespace

LzmaProps LzmaPropsForLevel(int level) {
    LzmaProps p;
    if (level <= 3) {
        p.dictSize = 1u << 20;
    } else if (level <= 6) {
        p.dictSize = 1u << 23;
    } else {
        p.dictSize = 1u << 24;
    }
    return p;
}

std::vector<uint8_t> LzmaEncodeRaw(const uint8_t *data, size_t len, const LzmaProps &props, int level,
                                   bool endMarker) {
    LzmaEncoder enc(data, len, props, level);
    RangeEncoder rc;
    enc.Encode(rc, 0, len, SIZE_MAX);
    if (endMarker) {
        enc.EncodeEndMarker(rc, len);
    }
    rc.Flush();
    return std::move(rc.out);
}

uint8_t Lzma2DictProp(uint32_t dictSize) {
    for (uint8_t p = 0; p < 40; p++) {
        uint32_t d = (2u | (p & 1)) << (p / 2 + 11);
        if (d >= dictSize) {
            return p;
        }
    }
    return 40;
}

std::vector<uint8_t> Lzma2EncodeRaw(const uint8_t *data, size_t len, const LzmaProps &props, int level) {
    std::vector<uint8_t> out;
    LzmaEncoder enc(data, len, props, level);
    uint8_t propsByte = static_cast<uint8_t>((props.pb * 5 + props.lp) * 9 + props.lc);
    bool needDictReset = true;
    bool needProps = true;
    bool needStateReset = true;
    size_t pos = 0;
    const size_t kMaxUnpacked = 1u << 21;
    const size_t kMaxPacked = 1u << 16;
    while (pos < len) {
        size_t end = std::min(len, pos + kMaxUnpacked);
        if (needStateReset) {
            enc.ResetState();
        }
        // the model is copied so that an incompressible chunk can be stored and the model rolled back
        Model saved = enc.model;
        int savedState = enc.state;
        uint32_t savedReps[4] = {enc.reps[0], enc.reps[1], enc.reps[2], enc.reps[3]};
        RangeEncoder rc;
        size_t reached = enc.Encode(rc, pos, end, kMaxPacked);
        rc.Flush();
        size_t unpacked = reached - pos;
        if (unpacked == 0) {
            break;
        }
        if (rc.out.size() < unpacked && rc.out.size() <= kMaxPacked) {
            int reset = needDictReset ? 3 : (needProps ? 2 : (needStateReset ? 1 : 0));
            size_t u = unpacked - 1;
            size_t p = rc.out.size() - 1;
            out.push_back(static_cast<uint8_t>(0x80 | (reset << 5) | ((u >> 16) & 0x1F)));
            out.push_back(static_cast<uint8_t>(u >> 8));
            out.push_back(static_cast<uint8_t>(u));
            out.push_back(static_cast<uint8_t>(p >> 8));
            out.push_back(static_cast<uint8_t>(p));
            if (reset >= 2) {
                out.push_back(propsByte);
            }
            out.insert(out.end(), rc.out.begin(), rc.out.end());
            needDictReset = false;
            needProps = false;
            needStateReset = false;
        } else {
            enc.model = saved;
            enc.state = savedState;
            for (int i = 0; i < 4; i++) {
                enc.reps[i] = savedReps[i];
            }
            size_t q = pos;
            while (q < reached) {
                size_t n = std::min<size_t>(reached - q, 1u << 16);
                out.push_back(needDictReset ? 1 : 2);
                out.push_back(static_cast<uint8_t>((n - 1) >> 8));
                out.push_back(static_cast<uint8_t>(n - 1));
                out.insert(out.end(), data + q, data + q + n);
                needDictReset = false;
                q += n;
            }
            needStateReset = true;
        }
        pos = reached;
    }
    out.push_back(0);
    return out;
}

bool LzmaDecodeRaw(const uint8_t *in, size_t inLen, const LzmaProps &props, size_t outSize,
                   std::vector<uint8_t> &out, size_t *consumed) {
    LzmaDecoder dec;
    dec.SetProps(props);
    dec.ResetState();
    dec.out = &out;
    dec.dictStart = out.size();
    RangeDecoder rc;
    if (!rc.Init(in, inLen)) {
        return false;
    }
    bool sawEnd = false;
    size_t limit = outSize == SIZE_MAX ? SIZE_MAX : out.size() + outSize;
    bool ok = dec.Decode(rc, limit, true, &sawEnd);
    if (consumed != nullptr) {
        *consumed = rc.pos;
    }
    if (!ok || rc.bad) {
        return false;
    }
    return outSize != SIZE_MAX || sawEnd;
}

bool Lzma2DecodeRaw(const uint8_t *in, size_t inLen, uint32_t dictSize, std::vector<uint8_t> &out,
                    size_t *consumed) {
    LzmaDecoder dec;
    dec.out = &out;
    dec.dictStart = out.size();
    size_t p = 0;
    bool haveProps = false;
    bool needState = true;
    while (true) {
        if (p >= inLen) {
            return false;
        }
        uint8_t control = in[p++];
        if (control == 0) {
            break;
        }
        if (control == 1 || control == 2) {
            if (p + 2 > inLen) {
                return false;
            }
            size_t n = ((static_cast<size_t>(in[p]) << 8) | in[p + 1]) + 1;
            p += 2;
            if (p + n > inLen) {
                return false;
            }
            if (control == 1) {
                dec.dictStart = out.size();
            }
            out.insert(out.end(), in + p, in + p + n);
            p += n;
            needState = true;
            continue;
        }
        if (control < 0x80) {
            return false;
        }
        if (p + 4 > inLen) {
            return false;
        }
        size_t unpacked = ((static_cast<size_t>(control & 0x1F) << 16) | (static_cast<size_t>(in[p]) << 8) |
                           in[p + 1]) + 1;
        size_t packed = ((static_cast<size_t>(in[p + 2]) << 8) | in[p + 3]) + 1;
        p += 4;
        int reset = (control >> 5) & 3;
        if (reset == 3) {
            dec.dictStart = out.size();
        }
        if (reset >= 2) {
            if (p >= inLen) {
                return false;
            }
            uint8_t pb = in[p++];
            if (pb >= 9 * 5 * 5) {
                return false;
            }
            LzmaProps pr;
            pr.lc = pb % 9;
            pb /= 9;
            pr.lp = pb % 5;
            pr.pb = pb / 5;
            pr.dictSize = dictSize;
            dec.SetProps(pr);
            haveProps = true;
        }
        if (!haveProps) {
            return false;
        }
        if (reset >= 1) {
            dec.ResetState();
            needState = false;
        } else if (needState) {
            return false;
        }
        if (p + packed > inLen) {
            return false;
        }
        RangeDecoder rc;
        if (!rc.Init(in + p, packed)) {
            return false;
        }
        if (!dec.Decode(rc, out.size() + unpacked, false, nullptr) || rc.bad) {
            return false;
        }
        p += packed;
    }
    if (consumed != nullptr) {
        *consumed = p;
    }
    return true;
}

// ---------------------------------------------------------------- .lzma (LZMA_Alone)

static void PutLE(std::vector<uint8_t> &o, uint64_t v, int bytes) {
    for (int i = 0; i < bytes; i++) {
        o.push_back(static_cast<uint8_t>(v >> (8 * i)));
    }
}

static uint64_t GetLE(const uint8_t *p, int bytes) {
    uint64_t v = 0;
    for (int i = bytes - 1; i >= 0; i--) {
        v = (v << 8) | p[i];
    }
    return v;
}

std::vector<uint8_t> LzmaAloneCompress(const uint8_t *data, size_t len, int level) {
    LzmaProps props = LzmaPropsForLevel(level);
    std::vector<uint8_t> out;
    out.push_back(static_cast<uint8_t>((props.pb * 5 + props.lp) * 9 + props.lc));
    PutLE(out, props.dictSize, 4);
    PutLE(out, len, 8);
    std::vector<uint8_t> body = LzmaEncodeRaw(data, len, props, level, false);
    out.insert(out.end(), body.begin(), body.end());
    return out;
}

bool LzmaAloneDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    if (len < 13) {
        return false;
    }
    uint8_t pb = data[0];
    if (pb >= 225) {
        return false;
    }
    LzmaProps props;
    props.lc = pb % 9;
    pb /= 9;
    props.lp = pb % 5;
    props.pb = pb / 5;
    props.dictSize = static_cast<uint32_t>(GetLE(data + 1, 4));
    uint64_t size = GetLE(data + 5, 8);
    out.clear();
    return LzmaDecodeRaw(data + 13, len - 13, props, size == UINT64_MAX ? SIZE_MAX : static_cast<size_t>(size), out);
}

// ---------------------------------------------------------------- .lz (lzip)

std::vector<uint8_t> LzipCompress(const uint8_t *data, size_t len, int level) {
    LzmaProps props = LzmaPropsForLevel(level);
    // lzip codes the dictionary size as 2^n minus up to 7/16ths of it; a power of two is exact
    uint32_t n = 12;
    while (n < 29 && (1u << n) < props.dictSize) {
        n++;
    }
    props.dictSize = 1u << n;
    props.lc = 3;
    props.lp = 0;
    props.pb = 2;
    std::vector<uint8_t> out = {'L', 'Z', 'I', 'P', 1, static_cast<uint8_t>(n)};
    std::vector<uint8_t> body = LzmaEncodeRaw(data, len, props, level, true);
    out.insert(out.end(), body.begin(), body.end());
    PutLE(out, Crc32(data, len), 4);
    PutLE(out, len, 8);
    PutLE(out, out.size() + 8, 8);
    return out;
}

bool LzipDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    out.clear();
    size_t p = 0;
    bool any = false;
    while (p + 26 <= len && std::memcmp(data + p, "LZIP", 4) == 0) {
        if (data[p + 4] != 1) {
            return false;
        }
        uint8_t ds = data[p + 5];
        uint32_t dict = 1u << (ds & 0x1F);
        dict -= (dict / 16) * ((ds >> 5) & 7);
        LzmaProps props;
        props.dictSize = dict;
        size_t start = out.size();
        size_t used = 0;
        if (!LzmaDecodeRaw(data + p + 6, len - p - 6, props, SIZE_MAX, out, &used)) {
            return false;
        }
        size_t t = p + 6 + used;
        if (t + 20 > len) {
            return false;
        }
        uint32_t crc = static_cast<uint32_t>(GetLE(data + t, 4));
        if (crc != Crc32(out.data() + start, out.size() - start)) {
            return false;
        }
        p = t + 20;
        any = true;
    }
    return any;
}

// ---------------------------------------------------------------- .xz

static void PutVarint(std::vector<uint8_t> &o, uint64_t v) {
    while (v >= 0x80) {
        o.push_back(static_cast<uint8_t>(v | 0x80));
        v >>= 7;
    }
    o.push_back(static_cast<uint8_t>(v));
}

static bool GetVarint(const uint8_t *d, size_t len, size_t &p, uint64_t &v) {
    v = 0;
    for (int i = 0; i < 9; i++) {
        if (p >= len) {
            return false;
        }
        uint8_t b = d[p++];
        v |= static_cast<uint64_t>(b & 0x7F) << (7 * i);
        if ((b & 0x80) == 0) {
            return true;
        }
    }
    return false;
}

std::vector<uint8_t> XzCompress(const uint8_t *data, size_t len, int level) {
    LzmaProps props = LzmaPropsForLevel(level);
    if (props.dictSize > len && len > 4096) {
        uint32_t d = 4096;
        while (d < len) {
            d <<= 1;
        }
        props.dictSize = d;
    }
    std::vector<uint8_t> out = {0xFD, '7', 'z', 'X', 'Z', 0, 0, 0x04};  // CRC64 check, as xz does by default
    PutLE(out, Crc32(out.data() + 6, 2), 4);
    // block header: size, flags (1 filter, no sizes), LZMA2 filter (id 0x21, 1 property byte)
    std::vector<uint8_t> bh = {0, 0x00, 0x21, 0x01, Lzma2DictProp(props.dictSize)};
    while ((bh.size() + 4) % 4 != 0) {
        bh.push_back(0);
    }
    bh[0] = static_cast<uint8_t>((bh.size() + 4) / 4 - 1);
    PutLE(bh, Crc32(bh.data(), bh.size()), 4);
    size_t blockStart = out.size();
    out.insert(out.end(), bh.begin(), bh.end());
    std::vector<uint8_t> body = Lzma2EncodeRaw(data, len, props, level);
    out.insert(out.end(), body.begin(), body.end());
    uint64_t unpaddedSize = out.size() - blockStart + 8;
    while ((out.size() - blockStart) % 4 != 0) {
        out.push_back(0);
    }
    PutLE(out, Crc64(data, len), 8);
    // index
    std::vector<uint8_t> idx = {0x00};
    PutVarint(idx, 1);
    PutVarint(idx, unpaddedSize);
    PutVarint(idx, len);
    while (idx.size() % 4 != 0) {
        idx.push_back(0);
    }
    PutLE(idx, Crc32(idx.data(), idx.size()), 4);
    out.insert(out.end(), idx.begin(), idx.end());
    // footer
    std::vector<uint8_t> ft;
    PutLE(ft, idx.size() / 4 - 1, 4);
    ft.push_back(0);
    ft.push_back(0x04);
    uint32_t fcrc = Crc32(ft.data(), ft.size());
    PutLE(out, fcrc, 4);
    out.insert(out.end(), ft.begin(), ft.end());
    out.push_back('Y');
    out.push_back('Z');
    return out;
}

bool XzDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    out.clear();
    size_t p = 0;
    bool any = false;
    static const uint8_t magic[6] = {0xFD, '7', 'z', 'X', 'Z', 0};
    while (p + 12 <= len) {
        if (std::memcmp(data + p, magic, 6) != 0) {
            // stream padding (zero bytes in groups of four) may follow a stream
            if (any && data[p] == 0) {
                p++;
                continue;
            }
            return any && p == len;
        }
        uint8_t check = data[p + 7] & 0x0F;
        p += 12;
        while (true) {
            if (p >= len) {
                return false;
            }
            if (data[p] == 0) {
                break;  // the index
            }
            size_t hsize = (static_cast<size_t>(data[p]) + 1) * 4;
            if (p + hsize > len) {
                return false;
            }
            const uint8_t *h = data + p;
            uint8_t flags = h[1];
            size_t q = 2;
            uint64_t compSize = 0;
            uint64_t uncompSize = 0;
            if (flags & 0x40) {
                if (!GetVarint(h, hsize, q, compSize)) {
                    return false;
                }
            }
            if (flags & 0x80) {
                if (!GetVarint(h, hsize, q, uncompSize)) {
                    return false;
                }
            }
            int filters = (flags & 3) + 1;
            uint32_t dict = 1u << 23;
            for (int f = 0; f < filters; f++) {
                uint64_t id = 0;
                uint64_t psize = 0;
                if (!GetVarint(h, hsize, q, id) || !GetVarint(h, hsize, q, psize)) {
                    return false;
                }
                if (id != 0x21 || f != filters - 1 || psize != 1) {
                    return false;  // only a single LZMA2 filter is supported
                }
                uint8_t dp = h[q];
                dict = (2u | (dp & 1)) << (dp / 2 + 11);
                q += psize;
            }
            p += hsize;
            size_t start = out.size();
            size_t used = 0;
            if (!Lzma2DecodeRaw(data + p, len - p, dict, out, &used)) {
                return false;
            }
            p += used;
            while ((p % 4) != 0) {
                p++;
            }
            size_t checkSize = check == 0 ? 0 : (check == 1 ? 4 : (check == 4 ? 8 : (check == 10 ? 32 : 0)));
            if (p + checkSize > len) {
                return false;
            }
            if (check == 1 && static_cast<uint32_t>(GetLE(data + p, 4)) !=
                                  Crc32(out.data() + start, out.size() - start)) {
                return false;
            }
            if (check == 4 && GetLE(data + p, 8) != Crc64(out.data() + start, out.size() - start)) {
                return false;
            }
            p += checkSize;
        }
        // skip the index and the footer
        p++;
        uint64_t records = 0;
        if (!GetVarint(data, len, p, records)) {
            return false;
        }
        for (uint64_t r = 0; r < records; r++) {
            uint64_t a = 0;
            uint64_t b = 0;
            if (!GetVarint(data, len, p, a) || !GetVarint(data, len, p, b)) {
                return false;
            }
        }
        while (p % 4 != 0) {
            p++;
        }
        p += 4 + 12;
        any = true;
    }
    return any;
}

}  // namespace itb
