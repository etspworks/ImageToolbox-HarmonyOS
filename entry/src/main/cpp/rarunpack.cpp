// RAR decompressors, following the structure of the reference unpacker (unpack15 / unpack20 / unpack30 /
// unpack50): a circular window, Huffman tables decoded from 16-bit left-aligned limits, and for 2.9 the PPMd var.H
// model (ppmd7.h) driven by RAR's own range coder plus the six RarVM standard filters (E8, E8E9, Itanium, Delta,
// RGB, Audio); RAR 5 has its own Delta / E8 / E8E9 / ARM filters.
#include "rarunpack.h"

#include <cstdlib>
#include <cstring>

#include "codecs.h"
#include "ppmd7.h"

namespace itb {
namespace {

constexpr uint32_t kNC30 = 299;
constexpr uint32_t kDC30 = 60;
constexpr uint32_t kLDC30 = 17;
constexpr uint32_t kRC30 = 28;
constexpr uint32_t kBC = 20;
constexpr uint32_t kHuff30 = kNC30 + kDC30 + kLDC30 + kRC30;
constexpr uint32_t kNC50 = 306;
constexpr uint32_t kDCB = 64;
constexpr uint32_t kDCX = 80;
constexpr uint32_t kLDC50 = 16;
constexpr uint32_t kRC50 = 44;
constexpr uint32_t kHuff50X = kNC50 + kDCX + kLDC50 + kRC50;
constexpr uint32_t kNC20 = 298;
constexpr uint32_t kDC20 = 48;
constexpr uint32_t kRC20 = 28;
constexpr uint32_t kBC20 = 19;
constexpr uint32_t kMC20 = 257;
constexpr uint32_t kVmMemSize = 0x40000;
constexpr uint32_t kVmMemMask = kVmMemSize - 1;
constexpr uint32_t kMaxFilters = 8192;
constexpr uint32_t kMaxIncLzMatch = 0x1001 + 3;

const uint8_t kLDecode[] = {0,  1,  2,  3,  4,  5,  6,   7,   8,   10,  12,  14,  16,  20,
                            24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224};
const uint8_t kLBits[] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5};
const uint8_t kSDDecode[] = {0, 4, 8, 16, 32, 64, 128, 192};
const uint8_t kSDBits[] = {2, 2, 3, 4, 5, 6, 6, 6};

struct DistTables {
    uint32_t dec[kDC30];
    uint8_t bits[kDC30];
    DistTables() {
        static const uint8_t counts[] = {4, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 14, 0, 12};
        uint32_t dist = 0;
        uint32_t slot = 0;
        for (uint32_t i = 0; i < sizeof(counts); i++) {
            for (uint32_t j = 0; j < counts[i]; j++, slot++, dist += (1u << i)) {
                dec[slot] = dist;
                bits[slot] = static_cast<uint8_t>(i);
            }
        }
    }
};

const DistTables &Dist() {
    static const DistTables t;
    return t;
}

struct BitIn {
    const uint8_t *buf = nullptr;
    size_t len = 0;
    size_t addr = 0;
    unsigned bit = 0;

    void Reset(const uint8_t *b, size_t l) {
        buf = b;
        len = l;
        addr = 0;
        bit = 0;
    }
    inline uint32_t At(size_t i) const {
        return i < len ? buf[i] : 0;
    }
    inline uint32_t GetBits() const {
        uint32_t v = (At(addr) << 16) | (At(addr + 1) << 8) | At(addr + 2);
        return (v >> (8 - bit)) & 0xFFFF;
    }
    inline uint32_t GetBits32() const {
        uint32_t v = (At(addr) << 24) | (At(addr + 1) << 16) | (At(addr + 2) << 8) | At(addr + 3);
        v <<= bit;
        v |= At(addr + 4) >> (8 - bit);
        return v;
    }
    inline void AddBits(unsigned n) {
        n += bit;
        addr += n >> 3;
        bit = n & 7;
    }
    inline uint32_t GetChar() {
        return At(addr++);
    }
};

struct Huff {
    uint32_t maxNum = 0;
    uint32_t decodeLen[16] = {0};
    uint32_t decodePos[16] = {0};
    uint8_t quickLen[1 << 10] = {0};
    uint16_t quickNum[1 << 10] = {0};
    uint16_t decodeNum[512] = {0};
};

constexpr uint32_t kQuickBits = 10;

void MakeDecodeTables(const uint8_t *lengths, Huff &d, uint32_t size) {
    uint32_t lengthCount[16] = {0};
    for (uint32_t i = 0; i < size; i++) {
        lengthCount[lengths[i] & 0xF]++;
    }
    lengthCount[0] = 0;
    std::memset(d.decodeNum, 0, sizeof(d.decodeNum));
    d.decodePos[0] = 0;
    d.decodeLen[0] = 0;
    uint32_t upper = 0;
    for (uint32_t i = 1; i < 16; i++) {
        upper += lengthCount[i];
        d.decodeLen[i] = upper << (16 - i);
        upper *= 2;
        d.decodePos[i] = d.decodePos[i - 1] + lengthCount[i - 1];
    }
    uint32_t copyPos[16];
    std::memcpy(copyPos, d.decodePos, sizeof(copyPos));
    for (uint32_t i = 0; i < size; i++) {
        uint32_t len = lengths[i] & 0xF;
        if (len != 0 && copyPos[len] < 512) {
            d.decodeNum[copyPos[len]++] = static_cast<uint16_t>(i);
        }
    }
    d.maxNum = size;
    uint32_t curBitLength = 1;
    for (uint32_t code = 0; code < (1u << kQuickBits); code++) {
        uint32_t bitField = code << (16 - kQuickBits);
        while (curBitLength < 16 && bitField >= d.decodeLen[curBitLength]) {
            curBitLength++;
        }
        d.quickLen[code] = static_cast<uint8_t>(curBitLength);
        uint32_t dist = bitField - d.decodeLen[curBitLength - 1];
        dist >>= (16 - curBitLength);
        uint32_t pos;
        if (curBitLength < 16 && (pos = d.decodePos[curBitLength] + dist) < size) {
            d.quickNum[code] = d.decodeNum[pos];
        } else {
            d.quickNum[code] = 0;
        }
    }
}

uint32_t DecodeNumber(BitIn &inp, const Huff &d) {
    uint32_t bitField = inp.GetBits() & 0xFFFE;
    if (bitField < d.decodeLen[kQuickBits]) {
        uint32_t code = bitField >> (16 - kQuickBits);
        inp.AddBits(d.quickLen[code]);
        return d.quickNum[code];
    }
    uint32_t bits = 15;
    for (uint32_t i = kQuickBits + 1; i < 15; i++) {
        if (bitField < d.decodeLen[i]) {
            bits = i;
            break;
        }
    }
    inp.AddBits(bits);
    uint32_t dist = bitField - d.decodeLen[bits - 1];
    dist >>= (16 - bits);
    uint32_t pos = d.decodePos[bits] + dist;
    if (pos >= d.maxNum || pos >= 512) {
        pos = 0;
    }
    return d.decodeNum[pos];
}

// RAR's PPMd range coder (carry-less, with Low)
class RarRange : public PpmdRangeDecoder {
public:
    void Init(BitIn *in) {
        in_ = in;
        low_ = 0;
        code_ = 0;
        range_ = 0xFFFFFFFFu;
        for (int i = 0; i < 4; i++) {
            code_ = (code_ << 8) | in_->GetChar();
        }
    }
    uint32_t GetThreshold(uint32_t total) override {
        range_ /= total;
        return (code_ - low_) / range_;
    }
    void Decode(uint32_t start, uint32_t size) override {
        low_ += start * range_;
        range_ *= size;
        Normalize();
    }
    uint32_t DecodeBit(uint32_t size0, uint32_t total) override {
        range_ /= total;
        if ((code_ - low_) / range_ < size0) {
            range_ *= size0;
            Normalize();
            return 0;
        }
        low_ += size0 * range_;
        range_ *= (total - size0);
        Normalize();
        return 1;
    }

private:
    void Normalize() {
        const uint32_t kTop = 1u << 24;
        const uint32_t kBot = 1u << 15;
        for (;;) {
            if ((low_ ^ (low_ + range_)) >= kTop) {
                if (range_ >= kBot) {
                    break;
                }
                range_ = (0u - low_) & (kBot - 1);
            }
            code_ = (code_ << 8) | in_->GetChar();
            range_ <<= 8;
            low_ <<= 8;
        }
    }
    BitIn *in_ = nullptr;
    uint32_t low_ = 0;
    uint32_t code_ = 0;
    uint32_t range_ = 0;
};

enum Vmsf { kVmsfNone = 0, kVmsfE8, kVmsfE8E9, kVmsfItanium, kVmsfDelta, kVmsfRgb, kVmsfAudio };

struct Filter30 {
    uint32_t blockStart = 0;
    uint32_t blockLength = 0;
    bool nextWindow = false;
    uint32_t parentFilter = 0;
    int type = kVmsfNone;
    uint32_t initR[7] = {0};
};

enum Filter5Type { kF5Delta = 0, kF5E8 = 1, kF5E8E9 = 2, kF5Arm = 3, kF5None = 255 };

struct Filter5 {
    uint32_t blockStart = 0;
    uint32_t blockLength = 0;
    uint32_t channels = 0;
    int type = kF5None;
    bool nextWindow = false;
};

struct AudioVars {
    int k1 = 0, k2 = 0, k3 = 0, k4 = 0, k5 = 0;
    int d1 = 0, d2 = 0, d3 = 0, d4 = 0;
    int lastDelta = 0;
    uint32_t dif[11] = {0};
    uint32_t byteCount = 0;
    int lastChar = 0;
};

inline uint32_t Get4(const uint8_t *p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}
inline void Put4(uint32_t v, uint8_t *p) {
    p[0] = static_cast<uint8_t>(v);
    p[1] = static_cast<uint8_t>(v >> 8);
    p[2] = static_cast<uint8_t>(v >> 16);
    p[3] = static_cast<uint8_t>(v >> 24);
}

}  // namespace

struct RarUnpacker::State {
    std::vector<uint8_t> win;
    size_t winSize = 0;
    size_t winMask = 0;
    size_t unpPtr = 0;
    size_t wrPtr = 0;
    bool winDirty = false;
    BitIn inp;
    uint32_t oldDist[4] = {0};
    uint32_t oldDistPtr = 0;
    uint32_t lastDist = 0;
    uint32_t lastLength = 0;
    uint64_t destSize = 0;
    int64_t destLeft = 0;  // RAR 1.5 / 2.0 count down to the end of the file
    uint64_t written = 0;
    std::vector<uint8_t> *out = nullptr;
    bool unsupported = false;

    // 2.9
    Huff ld, dd, ldd, rd, bd;
    uint8_t oldTable[kHuff50X] = {0};
    bool tablesRead3 = false;
    bool ppmBlock = false;
    int ppmEsc = 2;
    uint32_t prevLowDist = 0;
    uint32_t lowDistRepCount = 0;
    std::unique_ptr<Ppmd7> ppm;
    RarRange rc;
    std::vector<int> filterTypes30;
    std::vector<uint32_t> oldFilterLengths;
    uint32_t lastFilter = 0;
    std::vector<std::unique_ptr<Filter30>> prgStack;
    std::vector<uint8_t> vmMem;

    // 2.0
    bool tablesRead2 = false;
    bool audioBlock = false;
    uint32_t channels = 1;
    uint32_t curChannel = 0;
    int channelDelta = 0;
    AudioVars aud[4];
    Huff md[4];
    uint8_t oldTable20[kMC20 * 4] = {0};

    // 1.5
    uint32_t avrPlc = 0, avrPlcB = 0, avrLn1 = 0, avrLn2 = 0, avrLn3 = 0;
    uint32_t numHuf = 0, buf60 = 0, maxDist3 = 0, nhfb = 0, nlzb = 0;
    int flagsCnt = 0;
    uint32_t flagBuf = 0;
    uint32_t stMode = 0;
    uint32_t lCount = 0;
    uint16_t chSet[256], chSetA[256], chSetB[256], chSetC[256];
    uint8_t nToPl[256], nToPlB[256], nToPlC[256];

    // 5.0
    bool tablesRead5 = false;
    bool extraDist = false;
    std::vector<Filter5> filters5;
    std::vector<uint8_t> filterSrc;
    std::vector<uint8_t> filterDst;
    size_t writeBorder = 0;
    size_t readBorder = 0;
    struct {
        size_t blockStart = 0;
        size_t blockSize = 0;
        uint32_t bitSize = 0;
        bool last = false;
        bool tablePresent = false;
    } bh;

    // ---------------------------------------------------------------- shared
    void WriteData(const uint8_t *p, size_t n) {
        if (written < destSize) {
            uint64_t left = destSize - written;
            size_t take = n > left ? static_cast<size_t>(left) : n;
            out->insert(out->end(), p, p + take);
        }
        written += n;
    }
    void WriteArea(size_t start, size_t end) {
        if (end < start) {
            WriteData(&win[start], winSize - start);
            WriteData(&win[0], end);
        } else if (end > start) {
            WriteData(&win[start], end - start);
        }
    }
    inline void CopyString(uint32_t length, size_t distance) {
        size_t src = unpPtr - distance;
        while (length-- > 0) {
            win[unpPtr] = win[src & winMask];
            src++;
            unpPtr = (unpPtr + 1) & winMask;
        }
    }
    inline void InsertOldDist(uint32_t d) {
        oldDist[3] = oldDist[2];
        oldDist[2] = oldDist[1];
        oldDist[1] = oldDist[0];
        oldDist[0] = d;
    }
    void InitFilters30(bool solid) {
        if (!solid) {
            oldFilterLengths.clear();
            lastFilter = 0;
            filterTypes30.clear();
        }
        prgStack.clear();
    }
    void InitData(bool solid) {
        if (!solid) {
            tablesRead2 = tablesRead3 = tablesRead5 = false;
            std::memset(oldTable, 0, sizeof(oldTable));
            ppmEsc = 2;
            ppmBlock = false;
            std::memset(oldDist, 0, sizeof(oldDist));
            oldDistPtr = 0;
            lastDist = lastLength = 0;
            unpPtr = wrPtr = 0;
            // the old formats start from a zeroed window (big RAR 5 dictionaries are left as they are)
            if (winDirty && win.size() <= (16u << 20)) {
                std::memset(win.data(), 0, win.size());
            }
            writeBorder = (winSize < 0x400000 ? winSize : 0x400000) & winMask;
            // 2.0
            audioBlock = false;
            channelDelta = 0;
            curChannel = 0;
            channels = 1;
            for (auto &a : aud) {
                a = AudioVars();
            }
            std::memset(oldTable20, 0, sizeof(oldTable20));
            for (auto &m : md) {
                m = Huff();
            }
        }
        winDirty = true;
        written = 0;
        prevLowDist = 0;
        lowDistRepCount = 0;
        InitFilters30(solid);
        filters5.clear();
    }

    // ---------------------------------------------------------------- 2.9
    bool ReadTables30() {
        uint8_t bitLength[kBC];
        uint8_t table[kHuff30];
        inp.AddBits((8 - inp.bit) & 7);
        uint32_t bitField = inp.GetBits();
        if (bitField & 0x8000) {
            ppmBlock = true;
            return PpmInit();
        }
        ppmBlock = false;
        prevLowDist = 0;
        lowDistRepCount = 0;
        if (!(bitField & 0x4000)) {
            std::memset(oldTable, 0, sizeof(oldTable));
        }
        inp.AddBits(2);
        for (uint32_t i = 0; i < kBC; i++) {
            uint32_t length = inp.GetBits() >> 12;
            inp.AddBits(4);
            if (length == 15) {
                uint32_t zeroCount = inp.GetBits() >> 12;
                inp.AddBits(4);
                if (zeroCount == 0) {
                    bitLength[i] = 15;
                } else {
                    zeroCount += 2;
                    while (zeroCount-- > 0 && i < kBC) {
                        bitLength[i++] = 0;
                    }
                    i--;
                }
            } else {
                bitLength[i] = static_cast<uint8_t>(length);
            }
        }
        MakeDecodeTables(bitLength, bd, kBC);
        for (uint32_t i = 0; i < kHuff30;) {
            if (inp.addr > inp.len + 8) {
                return false;
            }
            uint32_t number = DecodeNumber(inp, bd);
            if (number < 16) {
                table[i] = static_cast<uint8_t>((number + oldTable[i]) & 0xF);
                i++;
            } else if (number < 18) {
                uint32_t n;
                if (number == 16) {
                    n = (inp.GetBits() >> 13) + 3;
                    inp.AddBits(3);
                } else {
                    n = (inp.GetBits() >> 9) + 11;
                    inp.AddBits(7);
                }
                if (i == 0) {
                    return false;
                }
                while (n-- > 0 && i < kHuff30) {
                    table[i] = table[i - 1];
                    i++;
                }
            } else {
                uint32_t n;
                if (number == 18) {
                    n = (inp.GetBits() >> 13) + 3;
                    inp.AddBits(3);
                } else {
                    n = (inp.GetBits() >> 9) + 11;
                    inp.AddBits(7);
                }
                while (n-- > 0 && i < kHuff30) {
                    table[i++] = 0;
                }
            }
        }
        tablesRead3 = true;
        if (inp.addr > inp.len) {
            return false;
        }
        MakeDecodeTables(&table[0], ld, kNC30);
        MakeDecodeTables(&table[kNC30], dd, kDC30);
        MakeDecodeTables(&table[kNC30 + kDC30], ldd, kLDC30);
        MakeDecodeTables(&table[kNC30 + kDC30 + kLDC30], rd, kRC30);
        std::memcpy(oldTable, table, kHuff30);
        return true;
    }

    bool PpmInit() {
        uint32_t maxOrder = inp.GetChar();
        bool reset = (maxOrder & 0x20) != 0;
        uint32_t maxMB = 0;
        if (reset) {
            maxMB = inp.GetChar();
        } else if (!ppm) {
            return false;
        }
        if (maxOrder & 0x40) {
            ppmEsc = static_cast<int>(inp.GetChar());
        }
        rc.Init(&inp);
        if (reset) {
            maxOrder = (maxOrder & 0x1F) + 1;
            if (maxOrder > 16) {
                maxOrder = 16 + (maxOrder - 16) * 3;
            }
            if (maxOrder == 1) {
                ppm.reset();
                return false;
            }
            ppm.reset();
            try {
                ppm.reset(new Ppmd7((maxMB + 1) << 20));
            } catch (...) {
                unsupported = true;
                return false;
            }
            ppm->Init(maxOrder);
        }
        return ppm != nullptr;
    }

    int PpmChar() {
        int c = ppm->DecodeSymbol(rc);
        if (c < 0) {
            ppmBlock = false;
            return -1;
        }
        return c;
    }

    static uint32_t VmReadData(BitIn &in) {
        uint32_t data = in.GetBits();
        switch (data & 0xC000) {
            case 0:
                in.AddBits(6);
                return (data >> 10) & 0xF;
            case 0x4000:
                if ((data & 0x3C00) == 0) {
                    data = 0xFFFFFF00u | ((data >> 2) & 0xFF);
                    in.AddBits(14);
                } else {
                    data = (data >> 6) & 0xFF;
                    in.AddBits(10);
                }
                return data;
            case 0x8000:
                in.AddBits(2);
                data = in.GetBits();
                in.AddBits(16);
                return data;
            default:
                in.AddBits(2);
                data = in.GetBits() << 16;
                in.AddBits(16);
                data |= in.GetBits();
                in.AddBits(16);
                return data;
        }
    }

    static int StandardFilter(const uint8_t *code, uint32_t size) {
        uint8_t x = 0;
        for (uint32_t i = 1; i < size; i++) {
            x ^= code[i];
        }
        if (size == 0 || x != code[0]) {
            return kVmsfNone;
        }
        struct Sig {
            uint32_t length;
            uint32_t crc;
            int type;
        };
        static const Sig kList[] = {{53, 0xad576887u, kVmsfE8},      {57, 0x3cd7e57eu, kVmsfE8E9},
                                    {120, 0x3769893fu, kVmsfItanium}, {29, 0x0e06077du, kVmsfDelta},
                                    {149, 0x1c2c5dc8u, kVmsfRgb},     {216, 0xbc85e701u, kVmsfAudio}};
        uint32_t crc = Crc32(code, size);
        for (const Sig &s : kList) {
            if (s.crc == crc && s.length == size) {
                return s.type;
            }
        }
        return kVmsfNone;
    }

    bool AddVMCode(uint32_t firstByte, const uint8_t *code, uint32_t codeSize) {
        BitIn vin;
        vin.Reset(code, codeSize);
        uint32_t filtPos;
        if (firstByte & 0x80) {
            filtPos = VmReadData(vin);
            if (filtPos == 0) {
                InitFilters30(false);
            } else {
                filtPos--;
            }
        } else {
            filtPos = lastFilter;
        }
        if (filtPos > filterTypes30.size() || filtPos > oldFilterLengths.size()) {
            return false;
        }
        lastFilter = filtPos;
        bool newFilter = filtPos == filterTypes30.size();
        std::unique_ptr<Filter30> sf(new Filter30());
        if (newFilter) {
            if (filtPos > kMaxFilters) {
                return false;
            }
            filterTypes30.push_back(kVmsfNone);
            sf->parentFilter = static_cast<uint32_t>(filterTypes30.size() - 1);
            oldFilterLengths.push_back(0);
        } else {
            sf->parentFilter = filtPos;
        }
        // compact: drop the executed (empty) slots keeping the order, then append the new filter
        std::vector<std::unique_ptr<Filter30>> compact;
        for (auto &p : prgStack) {
            if (p) {
                compact.push_back(std::move(p));
            }
        }
        prgStack.swap(compact);
        if (prgStack.size() > kMaxFilters) {
            return false;
        }
        uint32_t blockStart = VmReadData(vin);
        if (firstByte & 0x40) {
            blockStart += 258;
        }
        sf->blockStart = static_cast<uint32_t>((blockStart + unpPtr) & winMask);
        if (firstByte & 0x20) {
            sf->blockLength = VmReadData(vin);
            oldFilterLengths[filtPos] = sf->blockLength;
        } else {
            sf->blockLength = filtPos < oldFilterLengths.size() ? oldFilterLengths[filtPos] : 0;
        }
        sf->nextWindow = wrPtr != unpPtr && ((wrPtr - unpPtr) & winMask) <= blockStart;
        std::memset(sf->initR, 0, sizeof(sf->initR));
        sf->initR[4] = sf->blockLength;
        if (firstByte & 0x10) {
            uint32_t initMask = vin.GetBits() >> 9;
            vin.AddBits(7);
            for (uint32_t i = 0; i < 7; i++) {
                if (initMask & (1u << i)) {
                    sf->initR[i] = VmReadData(vin);
                }
            }
        }
        if (newFilter) {
            uint32_t vmCodeSize = VmReadData(vin);
            if (vmCodeSize >= 0x10000 || vmCodeSize == 0 || vin.addr + vmCodeSize > codeSize) {
                return false;
            }
            std::vector<uint8_t> vmCode(vmCodeSize);
            for (uint32_t i = 0; i < vmCodeSize; i++) {
                vmCode[i] = static_cast<uint8_t>(vin.GetBits() >> 8);
                vin.AddBits(8);
            }
            filterTypes30[filtPos] = StandardFilter(vmCode.data(), vmCodeSize);
        }
        sf->type = filterTypes30[sf->parentFilter];
        prgStack.push_back(std::move(sf));
        return true;
    }

    bool ReadVMCode() {
        uint32_t firstByte = inp.GetBits() >> 8;
        inp.AddBits(8);
        uint32_t length = (firstByte & 7) + 1;
        if (length == 7) {
            length = (inp.GetBits() >> 8) + 7;
            inp.AddBits(8);
        } else if (length == 8) {
            length = inp.GetBits();
            inp.AddBits(16);
        }
        if (length == 0) {
            return false;
        }
        std::vector<uint8_t> code(length);
        for (uint32_t i = 0; i < length; i++) {
            if (inp.addr > inp.len + 8) {
                return false;
            }
            code[i] = static_cast<uint8_t>(inp.GetBits() >> 8);
            inp.AddBits(8);
        }
        return AddVMCode(firstByte, code.data(), length);
    }

    bool ReadVMCodePPM() {
        int firstByte = PpmChar();
        if (firstByte < 0) {
            return false;
        }
        uint32_t length = (static_cast<uint32_t>(firstByte) & 7) + 1;
        if (length == 7) {
            int b1 = PpmChar();
            if (b1 < 0) {
                return false;
            }
            length = static_cast<uint32_t>(b1) + 7;
        } else if (length == 8) {
            int b1 = PpmChar();
            if (b1 < 0) {
                return false;
            }
            int b2 = PpmChar();
            if (b2 < 0) {
                return false;
            }
            length = static_cast<uint32_t>(b1) * 256 + static_cast<uint32_t>(b2);
        }
        if (length == 0) {
            return false;
        }
        std::vector<uint8_t> code(length);
        for (uint32_t i = 0; i < length; i++) {
            int ch = PpmChar();
            if (ch < 0) {
                return false;
            }
            code[i] = static_cast<uint8_t>(ch);
        }
        return AddVMCode(static_cast<uint32_t>(firstByte), code.data(), length);
    }

    void VmSetMemory(uint32_t pos, const uint8_t *data, uint32_t size) {
        if (pos < kVmMemSize && data != &vmMem[pos]) {
            uint32_t n = kVmMemSize - pos;
            if (size < n) {
                n = size;
            }
            std::memmove(&vmMem[pos], data, n);
        }
    }

    static uint32_t ItaniumGetBits(const uint8_t *data, uint32_t bitPos, uint32_t bitCount) {
        uint32_t inAddr = bitPos / 8;
        uint32_t inBit = bitPos & 7;
        uint32_t bitField = Get4(data + inAddr);
        bitField >>= inBit;
        return bitField & (0xFFFFFFFFu >> (32 - bitCount));
    }
    static void ItaniumSetBits(uint8_t *data, uint32_t bitField, uint32_t bitPos, uint32_t bitCount) {
        uint32_t inAddr = bitPos / 8;
        uint32_t inBit = bitPos & 7;
        uint32_t andMask = 0xFFFFFFFFu >> (32 - bitCount);
        andMask = ~(andMask << inBit);
        bitField <<= inBit;
        for (uint32_t i = 0; i < 4; i++) {
            data[inAddr + i] &= static_cast<uint8_t>(andMask);
            data[inAddr + i] |= static_cast<uint8_t>(bitField);
            andMask = (andMask >> 8) | 0xFF000000u;
            bitField >>= 8;
        }
    }

    bool RunStandardFilter(int type, const uint32_t r[7]) {
        uint8_t *mem = vmMem.data();
        switch (type) {
            case kVmsfE8:
            case kVmsfE8E9: {
                uint32_t dataSize = r[4];
                uint32_t fileOffset = r[6];
                if (dataSize > kVmMemSize || dataSize < 4) {
                    return false;
                }
                const uint32_t fileSize = 0x1000000;
                uint8_t cmp2 = type == kVmsfE8E9 ? 0xE9 : 0xE8;
                uint8_t *data = mem;
                for (uint32_t curPos = 0; curPos < dataSize - 4;) {
                    uint8_t curByte = *(data++);
                    curPos++;
                    if (curByte == 0xE8 || curByte == cmp2) {
                        uint32_t offset = curPos + fileOffset;
                        uint32_t addr = Get4(data);
                        if (addr & 0x80000000u) {
                            if (((addr + offset) & 0x80000000u) == 0) {
                                Put4(addr + fileSize, data);
                            }
                        } else if ((addr - fileSize) & 0x80000000u) {
                            Put4(addr - offset, data);
                        }
                        data += 4;
                        curPos += 4;
                    }
                }
                return true;
            }
            case kVmsfItanium: {
                uint32_t dataSize = r[4];
                uint32_t fileOffset = r[6];
                if (dataSize > kVmMemSize || dataSize < 21) {
                    return false;
                }
                uint8_t *data = mem;
                uint32_t curPos = 0;
                fileOffset >>= 4;
                static const uint8_t masks[16] = {4, 4, 6, 6, 0, 0, 7, 7, 4, 4, 0, 0, 4, 4, 0, 0};
                while (curPos < dataSize - 21) {
                    int b = (data[0] & 0x1F) - 0x10;
                    if (b >= 0) {
                        uint8_t cmdMask = masks[b];
                        if (cmdMask != 0) {
                            for (uint32_t i = 0; i <= 2; i++) {
                                if (cmdMask & (1u << i)) {
                                    uint32_t startPos = i * 41 + 5;
                                    uint32_t opType = ItaniumGetBits(data, startPos + 37, 4);
                                    if (opType == 5) {
                                        uint32_t offset = ItaniumGetBits(data, startPos + 13, 20);
                                        ItaniumSetBits(data, (offset - fileOffset) & 0xFFFFF, startPos + 13, 20);
                                    }
                                }
                            }
                        }
                    }
                    data += 16;
                    curPos += 16;
                    fileOffset++;
                }
                return true;
            }
            case kVmsfDelta: {
                uint32_t dataSize = r[4];
                uint32_t chans = r[0];
                uint32_t srcPos = 0;
                uint32_t border = dataSize * 2;
                if (dataSize > kVmMemSize / 2 || chans > 1024 || chans == 0) {
                    return false;
                }
                for (uint32_t c = 0; c < chans; c++) {
                    uint8_t prev = 0;
                    for (uint32_t dst = dataSize + c; dst < border; dst += chans) {
                        mem[dst] = (prev = static_cast<uint8_t>(prev - mem[srcPos++]));
                    }
                }
                return true;
            }
            case kVmsfRgb: {
                uint32_t dataSize = r[4];
                uint32_t width = r[0] - 3;
                uint32_t posR = r[1];
                if (dataSize > kVmMemSize / 2 || dataSize < 3 || width > dataSize || posR > 2) {
                    return false;
                }
                uint8_t *src = mem;
                uint8_t *dst = mem + dataSize;
                const uint32_t chans = 3;
                for (uint32_t c = 0; c < chans; c++) {
                    uint32_t prev = 0;
                    for (uint32_t i = c; i < dataSize; i += chans) {
                        uint32_t predicted;
                        if (i >= width + 3) {
                            uint8_t *upper = dst + i - width;
                            uint32_t upperByte = *upper;
                            uint32_t upperLeft = *(upper - 3);
                            predicted = prev + upperByte - upperLeft;
                            int pa = std::abs(static_cast<int>(predicted - prev));
                            int pb = std::abs(static_cast<int>(predicted - upperByte));
                            int pc = std::abs(static_cast<int>(predicted - upperLeft));
                            if (pa <= pb && pa <= pc) {
                                predicted = prev;
                            } else if (pb <= pc) {
                                predicted = upperByte;
                            } else {
                                predicted = upperLeft;
                            }
                        } else {
                            predicted = prev;
                        }
                        dst[i] = static_cast<uint8_t>(predicted - *(src++));
                        prev = dst[i];
                    }
                }
                for (uint32_t i = posR, border = dataSize - 2; i < border; i += 3) {
                    uint8_t g = dst[i + 1];
                    dst[i] = static_cast<uint8_t>(dst[i] + g);
                    dst[i + 2] = static_cast<uint8_t>(dst[i + 2] + g);
                }
                return true;
            }
            case kVmsfAudio: {
                uint32_t dataSize = r[4];
                uint32_t chans = r[0];
                uint8_t *src = mem;
                uint8_t *dst = mem + dataSize;
                if (dataSize > kVmMemSize / 2 || chans > 128 || chans == 0) {
                    return false;
                }
                for (uint32_t c = 0; c < chans; c++) {
                    uint32_t prevByte = 0;
                    uint32_t prevDelta = 0;
                    uint32_t dif[7] = {0};
                    int d1 = 0, d2 = 0, d3;
                    int k1 = 0, k2 = 0, k3 = 0;
                    for (uint32_t i = c, byteCount = 0; i < dataSize; i += chans, byteCount++) {
                        d3 = d2;
                        d2 = static_cast<int>(prevDelta) - d1;
                        d1 = static_cast<int>(prevDelta);
                        uint32_t predicted = 8 * prevByte + k1 * d1 + k2 * d2 + k3 * d3;
                        predicted = (predicted >> 3) & 0xFF;
                        uint32_t curByte = *(src++);
                        predicted -= curByte;
                        dst[i] = static_cast<uint8_t>(predicted);
                        prevDelta = static_cast<uint32_t>(static_cast<int>(static_cast<int8_t>(predicted - prevByte)));
                        prevByte = predicted & 0xFF;
                        int d = static_cast<int8_t>(curByte);
                        d = static_cast<int>(static_cast<uint32_t>(d) << 3);
                        dif[0] += std::abs(d);
                        dif[1] += std::abs(d - d1);
                        dif[2] += std::abs(d + d1);
                        dif[3] += std::abs(d - d2);
                        dif[4] += std::abs(d + d2);
                        dif[5] += std::abs(d - d3);
                        dif[6] += std::abs(d + d3);
                        if ((byteCount & 0x1F) == 0) {
                            uint32_t minDif = dif[0];
                            uint32_t numMinDif = 0;
                            dif[0] = 0;
                            for (uint32_t j = 1; j < 7; j++) {
                                if (dif[j] < minDif) {
                                    minDif = dif[j];
                                    numMinDif = j;
                                }
                                dif[j] = 0;
                            }
                            switch (numMinDif) {
                                case 1: if (k1 >= -16) k1--; break;
                                case 2: if (k1 < 16) k1++; break;
                                case 3: if (k2 >= -16) k2--; break;
                                case 4: if (k2 < 16) k2++; break;
                                case 5: if (k3 >= -16) k3--; break;
                                case 6: if (k3 < 16) k3++; break;
                                default: break;
                            }
                        }
                    }
                }
                return true;
            }
            default:
                return false;
        }
    }

    // RarVM::Execute for a standard filter: returns the filtered bytes inside vmMem
    bool ExecuteFilter30(Filter30 &f, uint8_t *&data, uint32_t &size) {
        f.initR[6] = static_cast<uint32_t>(written);
        if (f.type == kVmsfNone) {
            unsupported = true;
            return false;
        }
        bool ok = RunStandardFilter(f.type, f.initR);
        uint32_t blockSize = f.initR[4] & kVmMemMask;
        size = blockSize;
        if (f.type == kVmsfDelta || f.type == kVmsfRgb || f.type == kVmsfAudio) {
            data = (2 * blockSize > kVmMemSize || !ok) ? vmMem.data() : vmMem.data() + blockSize;
        } else {
            data = vmMem.data();
        }
        return true;
    }

    void WriteBuf30() {
        uint32_t writtenBorder = static_cast<uint32_t>(wrPtr);
        uint32_t writeSize = static_cast<uint32_t>((unpPtr - writtenBorder) & winMask);
        for (size_t i = 0; i < prgStack.size(); i++) {
            Filter30 *flt = prgStack[i].get();
            if (flt == nullptr) {
                continue;
            }
            if (flt->nextWindow) {
                flt->nextWindow = false;
                continue;
            }
            uint32_t blockStart = flt->blockStart;
            uint32_t blockLength = flt->blockLength;
            if (((blockStart - writtenBorder) & winMask) < writeSize) {
                if (writtenBorder != blockStart) {
                    WriteArea(writtenBorder, blockStart);
                    writtenBorder = blockStart;
                    writeSize = static_cast<uint32_t>((unpPtr - writtenBorder) & winMask);
                }
                if (blockLength <= writeSize) {
                    uint32_t blockEnd = static_cast<uint32_t>((blockStart + blockLength) & winMask);
                    if (blockStart < blockEnd || blockEnd == 0) {
                        VmSetMemory(0, &win[blockStart], blockLength);
                    } else {
                        uint32_t first = static_cast<uint32_t>(winSize - blockStart);
                        VmSetMemory(0, &win[blockStart], first);
                        VmSetMemory(first, &win[0], blockEnd);
                    }
                    uint8_t *fd = nullptr;
                    uint32_t fs = 0;
                    if (!ExecuteFilter30(*flt, fd, fs)) {
                        prgStack[i].reset();
                        return;
                    }
                    prgStack[i].reset();
                    while (i + 1 < prgStack.size()) {
                        Filter30 *next = prgStack[i + 1].get();
                        if (next == nullptr || next->blockStart != blockStart || next->blockLength != fs ||
                            next->nextWindow) {
                            break;
                        }
                        VmSetMemory(0, fd, fs);
                        if (!ExecuteFilter30(*next, fd, fs)) {
                            return;
                        }
                        i++;
                        prgStack[i].reset();
                    }
                    WriteData(fd, fs);
                    writtenBorder = blockEnd;
                    writeSize = static_cast<uint32_t>((unpPtr - writtenBorder) & winMask);
                } else {
                    for (size_t j = i; j < prgStack.size(); j++) {
                        Filter30 *f2 = prgStack[j].get();
                        if (f2 != nullptr && f2->nextWindow) {
                            f2->nextWindow = false;
                        }
                    }
                    wrPtr = writtenBorder;
                    return;
                }
            }
        }
        WriteArea(writtenBorder, unpPtr);
        wrPtr = unpPtr;
    }

    bool ReadEndOfBlock() {
        uint32_t bitField = inp.GetBits();
        bool newTable;
        bool newFile = false;
        if (bitField & 0x8000) {
            newTable = true;
            inp.AddBits(1);
        } else {
            newFile = true;
            newTable = (bitField & 0x4000) != 0;
            inp.AddBits(2);
        }
        tablesRead3 = !newTable;
        if (newFile) {
            return false;
        }
        return !newTable || ReadTables30();
    }

    bool Unpack29(bool solid) {
        if (vmMem.empty()) {
            vmMem.assign(kVmMemSize + 4, 0);
        }
        if ((!solid || !tablesRead3) && !ReadTables30()) {
            return !unsupported;
        }
        const DistTables &dt = Dist();
        while (true) {
            unpPtr &= winMask;
            if (inp.addr > inp.len || unsupported) {
                break;
            }
            if (((wrPtr - unpPtr) & winMask) < 260 && wrPtr != unpPtr) {
                WriteBuf30();
                if (unsupported) {
                    break;
                }
            }
            if (ppmBlock) {
                int ch = PpmChar();
                if (ch == -1) {
                    break;
                }
                if (ch == ppmEsc) {
                    int nextCh = PpmChar();
                    if (nextCh == 0) {
                        if (!ReadTables30()) {
                            break;
                        }
                        continue;
                    }
                    if (nextCh == -1 || nextCh == 2) {
                        break;
                    }
                    if (nextCh == 3) {
                        if (!ReadVMCodePPM()) {
                            break;
                        }
                        continue;
                    }
                    if (nextCh == 4) {
                        uint32_t distance = 0;
                        uint32_t length = 0;
                        bool failed = false;
                        for (int i = 0; i < 4 && !failed; i++) {
                            int c = PpmChar();
                            if (c == -1) {
                                failed = true;
                            } else if (i == 3) {
                                length = static_cast<uint32_t>(c);
                            } else {
                                distance = (distance << 8) + static_cast<uint32_t>(c);
                            }
                        }
                        if (failed) {
                            break;
                        }
                        CopyString(length + 32, distance + 2);
                        continue;
                    }
                    if (nextCh == 5) {
                        int length = PpmChar();
                        if (length == -1) {
                            break;
                        }
                        CopyString(static_cast<uint32_t>(length) + 4, 1);
                        continue;
                    }
                }
                win[unpPtr++] = static_cast<uint8_t>(ch);
                continue;
            }
            uint32_t number = DecodeNumber(inp, ld);
            if (number < 256) {
                win[unpPtr++] = static_cast<uint8_t>(number);
                continue;
            }
            uint32_t bits;
            if (number >= 271) {
                number -= 271;
                if (number >= 28) {
                    break;
                }
                uint32_t length = kLDecode[number] + 3u;
                if ((bits = kLBits[number]) > 0) {
                    length += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                uint32_t distNumber = DecodeNumber(inp, dd);
                if (distNumber >= kDC30) {
                    break;
                }
                uint32_t distance = dt.dec[distNumber] + 1;
                if ((bits = dt.bits[distNumber]) > 0) {
                    if (distNumber > 9) {
                        if (bits > 4) {
                            distance += ((inp.GetBits() >> (20 - bits)) << 4);
                            inp.AddBits(bits - 4);
                        }
                        if (lowDistRepCount > 0) {
                            lowDistRepCount--;
                            distance += prevLowDist;
                        } else {
                            uint32_t lowDist = DecodeNumber(inp, ldd);
                            if (lowDist == 16) {
                                lowDistRepCount = 16 - 1;
                                distance += prevLowDist;
                            } else {
                                distance += lowDist;
                                prevLowDist = lowDist;
                            }
                        }
                    } else {
                        distance += inp.GetBits() >> (16 - bits);
                        inp.AddBits(bits);
                    }
                }
                if (distance >= 0x2000) {
                    length++;
                    if (distance >= 0x40000) {
                        length++;
                    }
                }
                InsertOldDist(distance);
                lastLength = length;
                CopyString(length, distance);
                continue;
            }
            if (number == 256) {
                if (!ReadEndOfBlock()) {
                    break;
                }
                continue;
            }
            if (number == 257) {
                if (!ReadVMCode()) {
                    break;
                }
                continue;
            }
            if (number == 258) {
                if (lastLength != 0) {
                    CopyString(lastLength, oldDist[0]);
                }
                continue;
            }
            if (number < 263) {
                uint32_t distNum = number - 259;
                uint32_t distance = oldDist[distNum];
                for (uint32_t i = distNum; i > 0; i--) {
                    oldDist[i] = oldDist[i - 1];
                }
                oldDist[0] = distance;
                uint32_t lengthNumber = DecodeNumber(inp, rd);
                if (lengthNumber >= 28) {
                    break;
                }
                uint32_t length = kLDecode[lengthNumber] + 2u;
                if ((bits = kLBits[lengthNumber]) > 0) {
                    length += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                lastLength = length;
                CopyString(length, distance);
                continue;
            }
            if (number < 272) {
                number -= 263;
                uint32_t distance = kSDDecode[number] + 1u;
                if ((bits = kSDBits[number]) > 0) {
                    distance += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                InsertOldDist(distance);
                lastLength = 2;
                CopyString(2, distance);
                continue;
            }
        }
        if (!unsupported) {
            WriteBuf30();
        }
        return !unsupported;
    }

    // ---------------------------------------------------------------- 2.0
    void WriteBuf20() {
        if (unpPtr < wrPtr) {
            WriteData(&win[wrPtr], (0 - wrPtr) & winMask);
            WriteData(&win[0], unpPtr);
        } else {
            WriteData(&win[wrPtr], unpPtr - wrPtr);
        }
        wrPtr = unpPtr;
    }

    void CopyString20(uint32_t length, uint32_t distance) {
        lastDist = oldDist[oldDistPtr++ & 3] = distance;
        lastLength = length;
        destLeft -= length;
        CopyString(length, distance);
    }

    bool ReadTables20() {
        uint8_t bitLength[kBC20];
        uint8_t table[kMC20 * 4];
        uint32_t bitField = inp.GetBits();
        audioBlock = (bitField & 0x8000) != 0;
        if (!(bitField & 0x4000)) {
            std::memset(oldTable20, 0, sizeof(oldTable20));
        }
        inp.AddBits(2);
        uint32_t tableSize;
        if (audioBlock) {
            channels = ((bitField >> 12) & 3) + 1;
            if (curChannel >= channels) {
                curChannel = 0;
            }
            inp.AddBits(2);
            tableSize = kMC20 * channels;
        } else {
            tableSize = kNC20 + kDC20 + kRC20;
        }
        for (uint32_t i = 0; i < kBC20; i++) {
            bitLength[i] = static_cast<uint8_t>(inp.GetBits() >> 12);
            inp.AddBits(4);
        }
        MakeDecodeTables(bitLength, bd, kBC20);
        for (uint32_t i = 0; i < tableSize;) {
            if (inp.addr > inp.len + 8) {
                return false;
            }
            uint32_t number = DecodeNumber(inp, bd);
            if (number < 16) {
                table[i] = static_cast<uint8_t>((number + oldTable20[i]) & 0xF);
                i++;
            } else if (number == 16) {
                uint32_t n = (inp.GetBits() >> 14) + 3;
                inp.AddBits(2);
                if (i == 0) {
                    return false;
                }
                while (n-- > 0 && i < tableSize) {
                    table[i] = table[i - 1];
                    i++;
                }
            } else {
                uint32_t n;
                if (number == 17) {
                    n = (inp.GetBits() >> 13) + 3;
                    inp.AddBits(3);
                } else {
                    n = (inp.GetBits() >> 9) + 11;
                    inp.AddBits(7);
                }
                while (n-- > 0 && i < tableSize) {
                    table[i++] = 0;
                }
            }
        }
        tablesRead2 = true;
        if (inp.addr > inp.len) {
            return true;
        }
        if (audioBlock) {
            for (uint32_t i = 0; i < channels; i++) {
                MakeDecodeTables(&table[i * kMC20], md[i], kMC20);
            }
        } else {
            MakeDecodeTables(&table[0], ld, kNC20);
            MakeDecodeTables(&table[kNC20], dd, kDC20);
            MakeDecodeTables(&table[kNC20 + kDC20], rd, kRC20);
        }
        std::memcpy(oldTable20, table, sizeof(oldTable20));
        return true;
    }

    uint8_t DecodeAudio(int delta) {
        AudioVars *v = &aud[curChannel];
        v->byteCount++;
        v->d4 = v->d3;
        v->d3 = v->d2;
        v->d2 = v->lastDelta - v->d1;
        v->d1 = v->lastDelta;
        int pch = 8 * v->lastChar + v->k1 * v->d1 + v->k2 * v->d2 + v->k3 * v->d3 + v->k4 * v->d4 +
                  v->k5 * channelDelta;
        pch = (pch >> 3) & 0xFF;
        uint32_t ch = static_cast<uint32_t>(pch - delta);
        int d = static_cast<int8_t>(delta);
        d = static_cast<int>(static_cast<uint32_t>(d) << 3);
        v->dif[0] += std::abs(d);
        v->dif[1] += std::abs(d - v->d1);
        v->dif[2] += std::abs(d + v->d1);
        v->dif[3] += std::abs(d - v->d2);
        v->dif[4] += std::abs(d + v->d2);
        v->dif[5] += std::abs(d - v->d3);
        v->dif[6] += std::abs(d + v->d3);
        v->dif[7] += std::abs(d - v->d4);
        v->dif[8] += std::abs(d + v->d4);
        v->dif[9] += std::abs(d - channelDelta);
        v->dif[10] += std::abs(d + channelDelta);
        channelDelta = v->lastDelta = static_cast<int8_t>(ch - static_cast<uint32_t>(v->lastChar));
        v->lastChar = static_cast<int>(ch & 0xFF);
        if ((v->byteCount & 0x1F) == 0) {
            uint32_t minDif = v->dif[0];
            uint32_t numMinDif = 0;
            v->dif[0] = 0;
            for (uint32_t i = 1; i < 11; i++) {
                if (v->dif[i] < minDif) {
                    minDif = v->dif[i];
                    numMinDif = i;
                }
                v->dif[i] = 0;
            }
            switch (numMinDif) {
                case 1: if (v->k1 >= -16) v->k1--; break;
                case 2: if (v->k1 < 16) v->k1++; break;
                case 3: if (v->k2 >= -16) v->k2--; break;
                case 4: if (v->k2 < 16) v->k2++; break;
                case 5: if (v->k3 >= -16) v->k3--; break;
                case 6: if (v->k3 < 16) v->k3++; break;
                case 7: if (v->k4 >= -16) v->k4--; break;
                case 8: if (v->k4 < 16) v->k4++; break;
                case 9: if (v->k5 >= -16) v->k5--; break;
                case 10: if (v->k5 < 16) v->k5++; break;
                default: break;
            }
        }
        return static_cast<uint8_t>(ch);
    }

    bool Unpack20(bool solid) {
        // RAR 2.0's 48 distance slots are the first 48 of the 2.9 table
        const DistTables &dt = Dist();
        if ((!solid || !tablesRead2) && !ReadTables20()) {
            return true;
        }
        --destLeft;
        uint32_t bits;
        while (destLeft >= 0) {
            unpPtr &= winMask;
            if (inp.addr > inp.len + 30) {
                break;
            }
            if (((wrPtr - unpPtr) & winMask) < 270 && wrPtr != unpPtr) {
                WriteBuf20();
            }
            if (audioBlock) {
                uint32_t audioNumber = DecodeNumber(inp, md[curChannel]);
                if (audioNumber == 256) {
                    if (!ReadTables20()) {
                        break;
                    }
                    continue;
                }
                win[unpPtr++] = DecodeAudio(static_cast<int>(audioNumber));
                if (++curChannel == channels) {
                    curChannel = 0;
                }
                --destLeft;
                continue;
            }
            uint32_t number = DecodeNumber(inp, ld);
            if (number < 256) {
                win[unpPtr++] = static_cast<uint8_t>(number);
                --destLeft;
                continue;
            }
            if (number > 269) {
                number -= 270;
                if (number >= 28) {
                    break;
                }
                uint32_t length = kLDecode[number] + 3u;
                if ((bits = kLBits[number]) > 0) {
                    length += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                uint32_t distNumber = DecodeNumber(inp, dd);
                if (distNumber >= kDC20) {
                    break;
                }
                uint32_t distance = dt.dec[distNumber] + 1;
                if ((bits = dt.bits[distNumber]) > 0) {
                    distance += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                if (distance >= 0x2000) {
                    length++;
                    if (distance >= 0x40000) {
                        length++;
                    }
                }
                CopyString20(length, distance);
                continue;
            }
            if (number == 269) {
                if (!ReadTables20()) {
                    break;
                }
                continue;
            }
            if (number == 256) {
                CopyString20(lastLength, lastDist);
                continue;
            }
            if (number < 261) {
                uint32_t distance = oldDist[(oldDistPtr - (number - 256)) & 3];
                uint32_t lengthNumber = DecodeNumber(inp, rd);
                if (lengthNumber >= 28) {
                    break;
                }
                uint32_t length = kLDecode[lengthNumber] + 2u;
                if ((bits = kLBits[lengthNumber]) > 0) {
                    length += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                if (distance >= 0x101) {
                    length++;
                    if (distance >= 0x2000) {
                        length++;
                        if (distance >= 0x40000) {
                            length++;
                        }
                    }
                }
                CopyString20(length, distance);
                continue;
            }
            if (number < 270) {
                number -= 261;
                uint32_t distance = kSDDecode[number] + 1u;
                if ((bits = kSDBits[number]) > 0) {
                    distance += inp.GetBits() >> (16 - bits);
                    inp.AddBits(bits);
                }
                CopyString20(2, distance);
                continue;
            }
        }
        // ReadLastTables: a table switch right at the end belongs to the next solid file
        if (inp.len >= inp.addr + 5) {
            if (audioBlock) {
                if (DecodeNumber(inp, md[curChannel]) == 256) {
                    ReadTables20();
                }
            } else if (DecodeNumber(inp, ld) == 269) {
                ReadTables20();
            }
        }
        WriteBuf20();
        return true;
    }

    // ---------------------------------------------------------------- 1.5
    uint32_t DecodeNum(uint32_t num, uint32_t startPos, const uint32_t *decTab, const uint32_t *posTab) {
        int i;
        for (num &= 0xFFF0, i = 0; decTab[i] <= num; i++) {
            startPos++;
        }
        inp.AddBits(startPos);
        return ((num - (i ? decTab[i - 1] : 0)) >> (16 - startPos)) + posTab[startPos];
    }

    void CorrHuff(uint16_t *charSet, uint8_t *numToPlace) {
        for (int i = 7; i >= 0; i--) {
            for (int j = 0; j < 32; j++, charSet++) {
                *charSet = static_cast<uint16_t>((*charSet & ~0xFF) | i);
            }
        }
        std::memset(numToPlace, 0, 256);
        for (int i = 6; i >= 0; i--) {
            numToPlace[i] = static_cast<uint8_t>((7 - i) * 32);
        }
    }

    void InitHuff() {
        for (uint32_t i = 0; i < 256; i++) {
            chSet[i] = chSetB[i] = static_cast<uint16_t>(i << 8);
            chSetA[i] = static_cast<uint16_t>(i);
            chSetC[i] = static_cast<uint16_t>(((~i + 1) & 0xFF) << 8);
        }
        std::memset(nToPl, 0, sizeof(nToPl));
        std::memset(nToPlB, 0, sizeof(nToPlB));
        std::memset(nToPlC, 0, sizeof(nToPlC));
        CorrHuff(chSetB, nToPlB);
    }

    void CopyString15(uint32_t distance, uint32_t length) {
        destLeft -= length;
        while (length--) {
            win[unpPtr] = win[(unpPtr - distance) & winMask];
            unpPtr = (unpPtr + 1) & winMask;
        }
    }

    static const uint32_t *Tab(int which, bool pos) {
        static const uint32_t decL1[] = {0x8000, 0xa000, 0xc000, 0xd000, 0xe000, 0xea00,
                                         0xee00, 0xf000, 0xf200, 0xf200, 0xffff};
        static const uint32_t posL1[] = {0, 0, 0, 2, 3, 5, 7, 11, 16, 20, 24, 32, 32};
        static const uint32_t decL2[] = {0xa000, 0xc000, 0xd000, 0xe000, 0xea00, 0xee00, 0xf000, 0xf200, 0xf240, 0xffff};
        static const uint32_t posL2[] = {0, 0, 0, 0, 5, 7, 9, 13, 18, 22, 26, 34, 36};
        static const uint32_t decHf0[] = {0x8000, 0xc000, 0xe000, 0xf200, 0xf200, 0xf200, 0xf200, 0xf200, 0xffff};
        static const uint32_t posHf0[] = {0, 0, 0, 0, 0, 8, 16, 24, 33, 33, 33, 33, 33};
        static const uint32_t decHf1[] = {0x2000, 0xc000, 0xe000, 0xf000, 0xf200, 0xf200, 0xf7e0, 0xffff};
        static const uint32_t posHf1[] = {0, 0, 0, 0, 0, 0, 4, 44, 60, 76, 80, 80, 127};
        static const uint32_t decHf2[] = {0x1000, 0x2400, 0x8000, 0xc000, 0xfa00, 0xffff, 0xffff, 0xffff};
        static const uint32_t posHf2[] = {0, 0, 0, 0, 0, 0, 2, 7, 53, 117, 233, 0, 0};
        static const uint32_t decHf3[] = {0x800, 0x2400, 0xee00, 0xfe80, 0xffff, 0xffff, 0xffff};
        static const uint32_t posHf3[] = {0, 0, 0, 0, 0, 0, 0, 2, 16, 218, 251, 0, 0};
        static const uint32_t decHf4[] = {0xff00, 0xffff, 0xffff, 0xffff, 0xffff, 0xffff};
        static const uint32_t posHf4[] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0};
        static const uint32_t *dec[] = {decL1, decL2, decHf0, decHf1, decHf2, decHf3, decHf4};
        static const uint32_t *posT[] = {posL1, posL2, posHf0, posHf1, posHf2, posHf3, posHf4};
        return pos ? posT[which] : dec[which];
    }
    enum { kL1 = 0, kL2, kHf0, kHf1, kHf2, kHf3, kHf4 };
    uint32_t Num15(int which) {
        static const uint32_t start[] = {2, 3, 4, 5, 5, 6, 8};
        return DecodeNum(inp.GetBits(), start[which], Tab(which, false), Tab(which, true));
    }
    uint32_t Num15(uint32_t bitField, int which) {
        static const uint32_t start[] = {2, 3, 4, 5, 5, 6, 8};
        return DecodeNum(bitField, start[which], Tab(which, false), Tab(which, true));
    }

    void GetFlagsBuf() {
        uint32_t flags;
        uint32_t newFlagsPlace;
        uint32_t flagsPlace = Num15(kHf2);
        if (flagsPlace >= 256) {
            return;
        }
        while (true) {
            flags = chSetC[flagsPlace];
            flagBuf = flags >> 8;
            newFlagsPlace = nToPlC[flags++ & 0xFF]++;
            if ((flags & 0xFF) != 0) {
                break;
            }
            CorrHuff(chSetC, nToPlC);
        }
        chSetC[flagsPlace] = chSetC[newFlagsPlace];
        chSetC[newFlagsPlace] = static_cast<uint16_t>(flags);
    }

    void ShortLZ() {
        static const uint32_t shortLen1[] = {1, 3, 4, 4, 5, 6, 7, 8, 8, 4, 4, 5, 6, 6, 4, 0};
        static const uint32_t shortXor1[] = {0,    0xa0, 0xd0, 0xe0, 0xf0, 0xf8, 0xfc, 0xfe,
                                             0xff, 0xc0, 0x80, 0x90, 0x98, 0x9c, 0xb0};
        static const uint32_t shortLen2[] = {2, 3, 3, 3, 4, 4, 5, 6, 6, 4, 4, 5, 6, 6, 4, 0};
        static const uint32_t shortXor2[] = {0,    0x40, 0x60, 0xa0, 0xd0, 0xe0, 0xf0, 0xf8,
                                             0xfc, 0xc0, 0x80, 0x90, 0x98, 0x9c, 0xb0};
        auto len1 = [&](uint32_t pos) { return pos == 1 ? buf60 + 3 : shortLen1[pos]; };
        auto len2 = [&](uint32_t pos) { return pos == 3 ? buf60 + 3 : shortLen2[pos]; };
        uint32_t length;
        uint32_t distance;
        numHuf = 0;
        uint32_t bitField = inp.GetBits();
        if (lCount == 2) {
            inp.AddBits(1);
            if (bitField >= 0x8000) {
                CopyString15(lastDist, lastLength);
                return;
            }
            bitField <<= 1;
            lCount = 0;
        }
        bitField >>= 8;
        if (avrLn1 < 37) {
            for (length = 0; length < 15; length++) {
                if (((bitField ^ shortXor1[length]) & (~(0xFFu >> len1(length)))) == 0) {
                    break;
                }
            }
            inp.AddBits(len1(length));
        } else {
            for (length = 0; length < 15; length++) {
                if (((bitField ^ shortXor2[length]) & (~(0xFFu >> len2(length)))) == 0) {
                    break;
                }
            }
            inp.AddBits(len2(length));
        }
        if (length >= 9) {
            if (length == 9) {
                lCount++;
                CopyString15(lastDist, lastLength);
                return;
            }
            if (length == 14) {
                lCount = 0;
                length = Num15(kL2) + 5;
                distance = (inp.GetBits() >> 1) | 0x8000;
                inp.AddBits(15);
                lastLength = length;
                lastDist = distance;
                CopyString15(distance, length);
                return;
            }
            lCount = 0;
            uint32_t saveLength = length;
            distance = oldDist[(oldDistPtr - (length - 9)) & 3];
            length = Num15(kL1) + 2;
            if (length == 0x101 && saveLength == 10) {
                buf60 ^= 1;
                return;
            }
            if (distance > 256) {
                length++;
            }
            if (distance >= maxDist3) {
                length++;
            }
            oldDist[oldDistPtr++] = distance;
            oldDistPtr &= 3;
            lastLength = length;
            lastDist = distance;
            CopyString15(distance, length);
            return;
        }
        lCount = 0;
        avrLn1 += length;
        avrLn1 -= avrLn1 >> 4;
        int distancePlace = static_cast<int>(Num15(kHf2) & 0xFF);
        distance = chSetA[distancePlace];
        if (--distancePlace != -1) {
            uint32_t lastDistance = chSetA[distancePlace];
            chSetA[distancePlace + 1] = static_cast<uint16_t>(lastDistance);
            chSetA[distancePlace] = static_cast<uint16_t>(distance);
        }
        length += 2;
        oldDist[oldDistPtr++] = ++distance;
        oldDistPtr &= 3;
        lastLength = length;
        lastDist = distance;
        CopyString15(distance, length);
    }

    void LongLZ() {
        uint32_t length;
        uint32_t distance;
        uint32_t distancePlace;
        uint32_t newDistancePlace;
        numHuf = 0;
        nlzb += 16;
        if (nlzb > 0xFF) {
            nlzb = 0x90;
            nhfb >>= 1;
        }
        uint32_t oldAvr2 = avrLn2;
        uint32_t bitField = inp.GetBits();
        if (avrLn2 >= 122) {
            length = Num15(bitField, kL2);
        } else if (avrLn2 >= 64) {
            length = Num15(bitField, kL1);
        } else if (bitField < 0x100) {
            length = bitField;
            inp.AddBits(16);
        } else {
            for (length = 0; ((bitField << length) & 0x8000) == 0; length++) {
            }
            inp.AddBits(length + 1);
        }
        avrLn2 += length;
        avrLn2 -= avrLn2 >> 5;
        bitField = inp.GetBits();
        if (avrPlcB > 0x28FF) {
            distancePlace = Num15(bitField, kHf2);
        } else if (avrPlcB > 0x6FF) {
            distancePlace = Num15(bitField, kHf1);
        } else {
            distancePlace = Num15(bitField, kHf0);
        }
        avrPlcB += distancePlace;
        avrPlcB -= avrPlcB >> 8;
        while (true) {
            distance = chSetB[distancePlace & 0xFF];
            newDistancePlace = nToPlB[distance++ & 0xFF]++;
            if (!(distance & 0xFF)) {
                CorrHuff(chSetB, nToPlB);
            } else {
                break;
            }
        }
        chSetB[distancePlace & 0xFF] = chSetB[newDistancePlace];
        chSetB[newDistancePlace] = static_cast<uint16_t>(distance);
        distance = ((distance & 0xFF00) | (inp.GetBits() >> 8)) >> 1;
        inp.AddBits(7);
        uint32_t oldAvr3 = avrLn3;
        if (length != 1 && length != 4) {
            if (length == 0 && distance <= maxDist3) {
                avrLn3++;
                avrLn3 -= avrLn3 >> 8;
            } else if (avrLn3 > 0) {
                avrLn3--;
            }
        }
        length += 3;
        if (distance >= maxDist3) {
            length++;
        }
        if (distance <= 256) {
            length += 8;
        }
        if (oldAvr3 > 0xB0 || (avrPlc >= 0x2A00 && oldAvr2 < 0x40)) {
            maxDist3 = 0x7F00;
        } else {
            maxDist3 = 0x2001;
        }
        oldDist[oldDistPtr++] = distance;
        oldDistPtr &= 3;
        lastLength = length;
        lastDist = distance;
        CopyString15(distance, length);
    }

    void HuffDecode() {
        uint32_t curByte;
        uint32_t newBytePlace;
        uint32_t bitField = inp.GetBits();
        int bytePlace;
        if (avrPlc > 0x75FF) {
            bytePlace = static_cast<int>(Num15(bitField, kHf4));
        } else if (avrPlc > 0x5DFF) {
            bytePlace = static_cast<int>(Num15(bitField, kHf3));
        } else if (avrPlc > 0x35FF) {
            bytePlace = static_cast<int>(Num15(bitField, kHf2));
        } else if (avrPlc > 0x0DFF) {
            bytePlace = static_cast<int>(Num15(bitField, kHf1));
        } else {
            bytePlace = static_cast<int>(Num15(bitField, kHf0));
        }
        bytePlace &= 0xFF;
        if (stMode) {
            if (bytePlace == 0 && bitField > 0xFFF) {
                bytePlace = 0x100;
            }
            if (--bytePlace == -1) {
                bitField = inp.GetBits();
                inp.AddBits(1);
                if (bitField & 0x8000) {
                    numHuf = stMode = 0;
                    return;
                }
                uint32_t length = (bitField & 0x4000) ? 4 : 3;
                inp.AddBits(1);
                uint32_t distance = Num15(kHf2);
                distance = (distance << 5) | (inp.GetBits() >> 11);
                inp.AddBits(5);
                CopyString15(distance, length);
                return;
            }
        } else if (numHuf++ >= 16 && flagsCnt == 0) {
            stMode = 1;
        }
        avrPlc += static_cast<uint32_t>(bytePlace);
        avrPlc -= avrPlc >> 8;
        nhfb += 16;
        if (nhfb > 0xFF) {
            nhfb = 0x90;
            nlzb >>= 1;
        }
        win[unpPtr++] = static_cast<uint8_t>(chSet[bytePlace] >> 8);
        --destLeft;
        while (true) {
            curByte = chSet[bytePlace];
            newBytePlace = nToPl[curByte++ & 0xFF]++;
            if ((curByte & 0xFF) > 0xA1) {
                CorrHuff(chSet, nToPl);
            } else {
                break;
            }
        }
        chSet[bytePlace] = chSet[newBytePlace];
        chSet[newBytePlace] = static_cast<uint16_t>(curByte);
    }

    bool Unpack15(bool solid) {
        if (!solid) {
            avrPlcB = avrLn1 = avrLn2 = avrLn3 = numHuf = buf60 = 0;
            avrPlc = 0x3500;
            maxDist3 = 0x2001;
            nhfb = nlzb = 0x80;
        }
        flagsCnt = 0;
        flagBuf = 0;
        stMode = 0;
        lCount = 0;
        if (!solid) {
            InitHuff();
            unpPtr = 0;
        } else {
            unpPtr = wrPtr;
        }
        --destLeft;
        if (destLeft >= 0) {
            GetFlagsBuf();
            flagsCnt = 8;
        }
        while (destLeft >= 0) {
            unpPtr &= winMask;
            if (inp.addr > inp.len + 30) {
                break;
            }
            if (((wrPtr - unpPtr) & winMask) < 270 && wrPtr != unpPtr) {
                WriteBuf20();
            }
            if (stMode) {
                HuffDecode();
                continue;
            }
            if (--flagsCnt < 0) {
                GetFlagsBuf();
                flagsCnt = 7;
            }
            if (flagBuf & 0x80) {
                flagBuf <<= 1;
                if (nlzb > nhfb) {
                    LongLZ();
                } else {
                    HuffDecode();
                }
            } else {
                flagBuf <<= 1;
                if (--flagsCnt < 0) {
                    GetFlagsBuf();
                    flagsCnt = 7;
                }
                if (flagBuf & 0x80) {
                    flagBuf <<= 1;
                    if (nlzb > nhfb) {
                        HuffDecode();
                    } else {
                        LongLZ();
                    }
                } else {
                    flagBuf <<= 1;
                    ShortLZ();
                }
            }
        }
        WriteBuf20();
        return true;
    }

    // ---------------------------------------------------------------- 5.0
    bool ReadBlockHeader5() {
        inp.AddBits((8 - inp.bit) & 7);
        uint32_t blockFlags = inp.GetBits() >> 8;
        inp.AddBits(8);
        uint32_t byteCount = ((blockFlags >> 3) & 3) + 1;
        if (byteCount == 4) {
            return false;
        }
        bh.bitSize = (blockFlags & 7) + 1;
        uint32_t savedCheckSum = inp.GetBits() >> 8;
        inp.AddBits(8);
        uint32_t blockSize = 0;
        for (uint32_t i = 0; i < byteCount; i++) {
            blockSize += (inp.GetBits() >> 8) << (i * 8);
            inp.AddBits(8);
        }
        uint8_t checkSum = static_cast<uint8_t>(0x5A ^ blockFlags ^ blockSize ^ (blockSize >> 8) ^ (blockSize >> 16));
        if (checkSum != savedCheckSum) {
            return false;
        }
        bh.blockStart = inp.addr;
        bh.blockSize = blockSize;
        size_t end = bh.blockStart + blockSize;
        readBorder = end > 0 ? end - 1 : 0;
        if (readBorder > inp.len) {
            readBorder = inp.len;
        }
        bh.last = (blockFlags & 0x40) != 0;
        bh.tablePresent = (blockFlags & 0x80) != 0;
        return true;
    }

    bool ReadTables5() {
        if (!bh.tablePresent) {
            return true;
        }
        uint8_t bitLength[kBC];
        for (uint32_t i = 0; i < kBC; i++) {
            uint32_t length = inp.GetBits() >> 12;
            inp.AddBits(4);
            if (length == 15) {
                uint32_t zeroCount = inp.GetBits() >> 12;
                inp.AddBits(4);
                if (zeroCount == 0) {
                    bitLength[i] = 15;
                } else {
                    zeroCount += 2;
                    while (zeroCount-- > 0 && i < kBC) {
                        bitLength[i++] = 0;
                    }
                    i--;
                }
            } else {
                bitLength[i] = static_cast<uint8_t>(length);
            }
        }
        MakeDecodeTables(bitLength, bd, kBC);
        uint8_t table[kHuff50X];
        uint32_t dCodes = extraDist ? kDCX : kDCB;
        const uint32_t tableSize = kNC50 + dCodes + kLDC50 + kRC50;
        for (uint32_t i = 0; i < tableSize;) {
            if (inp.addr > inp.len + 8) {
                return false;
            }
            uint32_t number = DecodeNumber(inp, bd);
            if (number < 16) {
                table[i] = static_cast<uint8_t>(number);
                i++;
            } else if (number < 18) {
                uint32_t n;
                if (number == 16) {
                    n = (inp.GetBits() >> 13) + 3;
                    inp.AddBits(3);
                } else {
                    n = (inp.GetBits() >> 9) + 11;
                    inp.AddBits(7);
                }
                if (i == 0) {
                    return false;
                }
                while (n-- > 0 && i < tableSize) {
                    table[i] = table[i - 1];
                    i++;
                }
            } else {
                uint32_t n;
                if (number == 18) {
                    n = (inp.GetBits() >> 13) + 3;
                    inp.AddBits(3);
                } else {
                    n = (inp.GetBits() >> 9) + 11;
                    inp.AddBits(7);
                }
                while (n-- > 0 && i < tableSize) {
                    table[i++] = 0;
                }
            }
        }
        tablesRead5 = true;
        if (inp.addr > inp.len) {
            return false;
        }
        MakeDecodeTables(&table[0], ld, kNC50);
        MakeDecodeTables(&table[kNC50], dd, dCodes);
        MakeDecodeTables(&table[kNC50 + dCodes], ldd, kLDC50);
        MakeDecodeTables(&table[kNC50 + dCodes + kLDC50], rd, kRC50);
        return true;
    }

    uint32_t ReadFilterData() {
        uint32_t byteCount = (inp.GetBits() >> 14) + 1;
        inp.AddBits(2);
        uint32_t data = 0;
        for (uint32_t i = 0; i < byteCount; i++) {
            data += (inp.GetBits() >> 8) << (i * 8);
            inp.AddBits(8);
        }
        return data;
    }

    bool ReadFilter5(Filter5 &f) {
        f.blockStart = ReadFilterData();
        f.blockLength = ReadFilterData();
        if (f.blockLength > 0x400000) {
            f.blockLength = 0;
        }
        f.type = static_cast<int>(inp.GetBits() >> 13);
        inp.AddBits(3);
        if (f.type == kF5Delta) {
            f.channels = (inp.GetBits() >> 11) + 1;
            inp.AddBits(5);
        }
        return true;
    }

    void AddFilter5(Filter5 f) {
        if (filters5.size() >= kMaxFilters) {
            WriteBuf5();
            if (filters5.size() >= kMaxFilters) {
                filters5.clear();
            }
        }
        f.nextWindow = wrPtr != unpPtr && ((wrPtr - unpPtr) & winMask) <= f.blockStart;
        f.blockStart = static_cast<uint32_t>((f.blockStart + unpPtr) & winMask);
        filters5.push_back(f);
    }

    uint8_t *ApplyFilter5(uint8_t *data, uint32_t dataSize, const Filter5 &f) {
        switch (f.type) {
            case kF5E8:
            case kF5E8E9: {
                uint32_t fileOffset = static_cast<uint32_t>(written);
                const uint32_t fileSize = 0x1000000;
                uint8_t cmp2 = f.type == kF5E8E9 ? 0xE9 : 0xE8;
                uint8_t *d = data;
                for (uint32_t curPos = 0; curPos + 4 < dataSize;) {
                    uint8_t curByte = *(d++);
                    curPos++;
                    if (curByte == 0xE8 || curByte == cmp2) {
                        uint32_t offset = (curPos + fileOffset) % fileSize;
                        uint32_t addr = Get4(d);
                        if (addr & 0x80000000u) {
                            if (((addr + offset) & 0x80000000u) == 0) {
                                Put4(addr + fileSize, d);
                            }
                        } else if ((addr - fileSize) & 0x80000000u) {
                            Put4(addr - offset, d);
                        }
                        d += 4;
                        curPos += 4;
                    }
                }
                return data;
            }
            case kF5Arm: {
                uint32_t fileOffset = static_cast<uint32_t>(written);
                for (uint32_t curPos = 0; curPos + 3 < dataSize; curPos += 4) {
                    uint8_t *d = data + curPos;
                    if (d[3] == 0xEB) {
                        uint32_t offset = d[0] + static_cast<uint32_t>(d[1]) * 0x100 + static_cast<uint32_t>(d[2]) * 0x10000;
                        offset -= (fileOffset + curPos) / 4;
                        d[0] = static_cast<uint8_t>(offset);
                        d[1] = static_cast<uint8_t>(offset >> 8);
                        d[2] = static_cast<uint8_t>(offset >> 16);
                    }
                }
                return data;
            }
            case kF5Delta: {
                uint32_t chans = f.channels;
                uint32_t srcPos = 0;
                filterDst.resize(dataSize);
                uint8_t *dst = filterDst.data();
                for (uint32_t c = 0; c < chans; c++) {
                    uint8_t prev = 0;
                    for (uint32_t destPos = c; destPos < dataSize; destPos += chans) {
                        dst[destPos] = (prev = static_cast<uint8_t>(prev - data[srcPos++]));
                    }
                }
                return dst;
            }
            default:
                return nullptr;
        }
    }

    void WriteBuf5() {
        size_t writtenBorder = wrPtr;
        size_t fullWriteSize = (unpPtr - writtenBorder) & winMask;
        size_t writeSizeLeft = fullWriteSize;
        bool notAll = false;
        for (size_t i = 0; i < filters5.size(); i++) {
            Filter5 &flt = filters5[i];
            if (flt.type == kF5None) {
                continue;
            }
            if (flt.nextWindow) {
                if (((flt.blockStart - wrPtr) & winMask) <= fullWriteSize) {
                    flt.nextWindow = false;
                }
                continue;
            }
            uint32_t blockStart = flt.blockStart;
            uint32_t blockLength = flt.blockLength;
            if (((blockStart - writtenBorder) & winMask) < writeSizeLeft) {
                if (writtenBorder != blockStart) {
                    WriteArea(writtenBorder, blockStart);
                    writtenBorder = blockStart;
                    writeSizeLeft = (unpPtr - writtenBorder) & winMask;
                }
                if (blockLength <= writeSizeLeft) {
                    if (blockLength > 0) {
                        size_t blockEnd = (blockStart + blockLength) & winMask;
                        filterSrc.resize(blockLength);
                        if (blockStart < blockEnd || blockEnd == 0) {
                            std::memcpy(filterSrc.data(), &win[blockStart], blockLength);
                        } else {
                            size_t first = winSize - blockStart;
                            std::memcpy(filterSrc.data(), &win[blockStart], first);
                            std::memcpy(filterSrc.data() + first, &win[0], blockEnd);
                        }
                        uint8_t *outMem = ApplyFilter5(filterSrc.data(), blockLength, flt);
                        flt.type = kF5None;
                        if (outMem != nullptr) {
                            WriteData(outMem, blockLength);
                        } else {
                            written += blockLength;
                        }
                        writtenBorder = blockEnd;
                        writeSizeLeft = (unpPtr - writtenBorder) & winMask;
                    } else {
                        flt.type = kF5None;
                    }
                } else {
                    notAll = true;
                    for (size_t j = i; j < filters5.size(); j++) {
                        if (filters5[j].type != kF5None) {
                            filters5[j].nextWindow = false;
                        }
                    }
                    break;
                }
            }
        }
        size_t keep = 0;
        for (size_t i = 0; i < filters5.size(); i++) {
            if (filters5[i].type != kF5None) {
                filters5[keep++] = filters5[i];
            }
        }
        filters5.resize(keep);
        if (!notAll) {
            WriteArea(writtenBorder, unpPtr);
            wrPtr = unpPtr;
        } else {
            wrPtr = writtenBorder;
        }
        writeBorder = (unpPtr + (winSize < 0x400000 ? winSize : 0x400000)) & winMask;
        if (writeBorder == unpPtr ||
            (wrPtr != unpPtr && ((wrPtr - unpPtr) & winMask) < ((writeBorder - unpPtr) & winMask))) {
            writeBorder = wrPtr;
        }
    }

    uint32_t SlotToLength(uint32_t slot) {
        uint32_t lBits;
        uint32_t length = 2;
        if (slot < 8) {
            lBits = 0;
            length += slot;
        } else {
            lBits = slot / 4 - 1;
            length += (4 | (slot & 3)) << lBits;
        }
        if (lBits > 0) {
            length += inp.GetBits() >> (16 - lBits);
            inp.AddBits(lBits);
        }
        return length;
    }

    bool Unpack5() {
        if (!ReadBlockHeader5() || !ReadTables5() || !tablesRead5) {
            return true;
        }
        uint32_t dCodes = extraDist ? kDCX : kDCB;
        while (true) {
            unpPtr &= winMask;
            if (inp.addr >= readBorder) {
                bool fileDone = false;
                while (inp.addr > bh.blockStart + bh.blockSize - 1 ||
                       (inp.addr == bh.blockStart + bh.blockSize - 1 && inp.bit >= bh.bitSize)) {
                    if (bh.last) {
                        fileDone = true;
                        break;
                    }
                    if (!ReadBlockHeader5() || !ReadTables5()) {
                        WriteBuf5();
                        return true;
                    }
                }
                if (fileDone || inp.addr > inp.len + 32) {
                    break;
                }
            }
            if (((writeBorder - unpPtr) & winMask) < kMaxIncLzMatch && writeBorder != unpPtr) {
                WriteBuf5();
                if (written > destSize) {
                    return true;
                }
            }
            uint32_t mainSlot = DecodeNumber(inp, ld);
            if (mainSlot < 256) {
                win[unpPtr++] = static_cast<uint8_t>(mainSlot);
                continue;
            }
            if (mainSlot >= 262) {
                uint32_t length = SlotToLength(mainSlot - 262);
                uint32_t dBits;
                uint64_t distance = 1;
                uint32_t distSlot = DecodeNumber(inp, dd);
                if (distSlot >= dCodes) {
                    break;
                }
                if (distSlot < 4) {
                    dBits = 0;
                    distance += distSlot;
                } else {
                    dBits = distSlot / 2 - 1;
                    distance += static_cast<uint64_t>(2 | (distSlot & 1)) << dBits;
                }
                if (dBits > 0) {
                    if (dBits >= 4) {
                        if (dBits > 4) {
                            if (dBits > 36) {
                                break;
                            }
                            distance += static_cast<uint64_t>(inp.GetBits32() >> (36 - dBits)) << 4;
                            inp.AddBits(dBits - 4);
                        }
                        uint32_t lowDist = DecodeNumber(inp, ldd);
                        distance += lowDist;
                    } else {
                        distance += inp.GetBits32() >> (32 - dBits);
                        inp.AddBits(dBits);
                    }
                }
                if (distance > 0x100) {
                    length++;
                    if (distance > 0x2000) {
                        length++;
                        if (distance > 0x40000) {
                            length++;
                        }
                    }
                }
                if (distance > winSize) {
                    distance = winSize;
                }
                InsertOldDist(static_cast<uint32_t>(distance));
                lastLength = length;
                CopyString(length, static_cast<size_t>(distance));
                continue;
            }
            if (mainSlot == 256) {
                Filter5 f;
                if (!ReadFilter5(f)) {
                    break;
                }
                AddFilter5(f);
                continue;
            }
            if (mainSlot == 257) {
                if (lastLength != 0) {
                    CopyString(lastLength, oldDist[0]);
                }
                continue;
            }
            if (mainSlot < 262) {
                uint32_t distNum = mainSlot - 258;
                uint32_t distance = oldDist[distNum];
                for (uint32_t i = distNum; i > 0; i--) {
                    oldDist[i] = oldDist[i - 1];
                }
                oldDist[0] = distance;
                uint32_t lengthSlot = DecodeNumber(inp, rd);
                uint32_t length = SlotToLength(lengthSlot);
                lastLength = length;
                CopyString(length, distance);
                continue;
            }
        }
        WriteBuf5();
        return true;
    }
};

RarUnpacker::RarUnpacker() : s_(new State()) {}
RarUnpacker::~RarUnpacker() = default;

bool RarUnpacker::Init(size_t windowSize) {
    try {
        s_->win.assign(windowSize, 0);
    } catch (...) {
        return false;
    }
    s_->winSize = windowSize;
    s_->winMask = windowSize - 1;
    s_->winDirty = false;
    return true;
}

bool RarUnpacker::Unpack(int version, bool solid, const uint8_t *in, size_t inLen, uint64_t destSize,
                         std::vector<uint8_t> &out) {
    State &s = *s_;
    out.clear();
    s.out = &out;
    s.destSize = destSize;
    s.destLeft = static_cast<int64_t>(destSize);
    s.unsupported = false;
    s.InitData(solid);
    s.inp.Reset(in, inLen);
    bool ok;
    switch (version) {
        case 15:
            ok = s.Unpack15(solid);
            break;
        case 20:
        case 26:
            ok = s.Unpack20(solid);
            break;
        case 29:
        case 36:
            ok = s.Unpack29(solid);
            break;
        case 50:
        case 70:
            s.extraDist = version == 70;
            ok = s.Unpack5();
            break;
        default:
            return false;
    }
    s.out = nullptr;
    return ok && !s.unsupported;
}

}  // namespace itb
