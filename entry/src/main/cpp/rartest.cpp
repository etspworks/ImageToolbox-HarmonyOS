// Test archives for the DEBUG self-test (ArchiveSelfTest.ets): no RAR writer exists on either platform, so these
// RAR 4 files are produced by hand-built streams - stored, RAR 2.9 LZ (fixed Huffman tables, literals + distance-1
// matches, end-of-file marker), RAR 2.0 LZ (same idea, ends by size) and RAR 2.9 PPMd (the var.H model with RAR's
// carry-less range coder, escape-coded end marker).
#include "rar.h"

#include <cstring>

#include "codecs.h"
#include "ppmd7.h"

namespace itb {
namespace {

struct BitWriter {
    std::vector<uint8_t> b;
    uint32_t acc = 0;
    int n = 0;
    void Put(uint32_t v, int bits) {
        for (int i = bits - 1; i >= 0; i--) {
            acc = (acc << 1) | ((v >> i) & 1);
            if (++n == 8) {
                b.push_back(static_cast<uint8_t>(acc));
                acc = 0;
                n = 0;
            }
        }
    }
    void Flush() {
        while (n != 0) {
            Put(0, 1);
        }
    }
};

// canonical codes (shorter first, then by symbol) - the order RAR's decoder assigns them in
void Canonical(const uint8_t *lens, size_t count, std::vector<uint32_t> &codes) {
    codes.assign(count, 0);
    uint32_t blCount[17] = {0};
    for (size_t i = 0; i < count; i++) {
        blCount[lens[i]]++;
    }
    blCount[0] = 0;
    uint32_t next[17] = {0};
    uint32_t code = 0;
    for (int bits = 1; bits <= 16; bits++) {
        code = (code + blCount[bits - 1]) << 1;
        next[bits] = code;
    }
    for (size_t i = 0; i < count; i++) {
        if (lens[i] != 0) {
            codes[i] = next[lens[i]]++;
        }
    }
}

// the bit-length table coder shared by both formats: values 0, 1, 8 and 9, two bits each
void PutLengths(BitWriter &w, const uint8_t *table, size_t count, int bdCount) {
    for (int i = 0; i < bdCount; i++) {
        w.Put((i == 0 || i == 1 || i == 8 || i == 9) ? 2 : 0, 4);
    }
    for (size_t i = 0; i < count; i++) {
        uint32_t v = table[i] == 0 ? 0 : (table[i] == 1 ? 1 : (table[i] == 8 ? 2 : 3));
        w.Put(v, 2);
    }
}

std::vector<uint8_t> Lz(const uint8_t *data, size_t len, bool v29) {
    BitWriter w;
    w.Put(0, 1);  // LZ block (2.9) / not audio (2.0)
    w.Put(0, 1);  // fresh tables
    const size_t nc = v29 ? 299 : 298;
    const size_t dc = v29 ? 60 : 48;
    const size_t total = v29 ? 299 + 60 + 17 + 28 : 298 + 48 + 28;
    std::vector<uint8_t> table(total, 0);
    for (int i = 0; i < 254; i++) {
        table[i] = 8;
    }
    const uint32_t matchSym = v29 ? 271 : 270;
    const uint32_t extraSym = v29 ? 256 : 268;  // 2.9: end of block; 2.0: an unused short match, completes the code
    table[254] = 9;
    table[255] = 9;
    table[extraSym] = 9;
    table[matchSym] = 9;
    table[nc] = 1;  // distance slot 0
    PutLengths(w, table.data(), total, v29 ? 20 : 19);
    std::vector<uint32_t> ld;
    Canonical(table.data(), nc, ld);
    (void)dc;
    size_t i = 0;
    while (i < len) {
        if (i >= 1 && i + 3 <= len && data[i] == data[i - 1] && data[i + 1] == data[i - 1] &&
            data[i + 2] == data[i - 1]) {
            w.Put(ld[matchSym], 9);
            w.Put(0, 1);  // distance slot 0 -> distance 1, length 3
            i += 3;
            continue;
        }
        w.Put(ld[data[i]], table[data[i]]);
        i++;
    }
    if (v29) {
        w.Put(ld[256], 9);
        w.Put(0, 2);  // new file, keep the tables
    }
    w.Flush();
    for (int k = 0; k < 8; k++) {
        w.b.push_back(0);
    }
    return w.b;
}

class RarRangeEncoder : public PpmdRangeEncoder {
public:
    std::vector<uint8_t> out;
    void Encode(uint32_t start, uint32_t size, uint32_t total) override {
        range_ /= total;
        low_ += start * range_;
        range_ *= size;
        Normalize();
    }
    void EncodeBit0(uint32_t size0) override {
        range_ >>= 14;
        range_ *= size0;
        Normalize();
    }
    void EncodeBit1(uint32_t size0) override {
        range_ >>= 14;
        low_ += size0 * range_;
        range_ *= ((1u << 14) - size0);
        Normalize();
    }
    void Flush() {
        for (int i = 0; i < 4; i++) {
            out.push_back(static_cast<uint8_t>(low_ >> 24));
            low_ <<= 8;
        }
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
            out.push_back(static_cast<uint8_t>(low_ >> 24));
            low_ <<= 8;
            range_ <<= 8;
        }
    }
    uint32_t low_ = 0;
    uint32_t range_ = 0xFFFFFFFFu;
};

std::vector<uint8_t> Ppm(const uint8_t *data, size_t len) {
    std::vector<uint8_t> out;
    out.push_back(0x80 | 0x20 | 5);  // PPM block, reset, order 6
    out.push_back(1);                // (1 + 1) MiB
    Ppmd7 model(2u << 20);
    model.Init(6);
    RarRangeEncoder rc;
    const int esc = 2;
    for (size_t i = 0; i < len; i++) {
        model.EncodeSymbol(rc, data[i]);
        if (data[i] == esc) {
            model.EncodeSymbol(rc, 1);
        }
    }
    model.EncodeSymbol(rc, esc);
    model.EncodeSymbol(rc, 2);  // end of file
    rc.Flush();
    out.insert(out.end(), rc.out.begin(), rc.out.end());
    for (int k = 0; k < 8; k++) {
        out.push_back(0);
    }
    return out;
}

void Put16(std::vector<uint8_t> &o, uint32_t v) {
    o.push_back(static_cast<uint8_t>(v));
    o.push_back(static_cast<uint8_t>(v >> 8));
}
void Put32(std::vector<uint8_t> &o, uint32_t v) {
    Put16(o, v & 0xFFFF);
    Put16(o, v >> 16);
}
void SealHeader(std::vector<uint8_t> &h) {
    uint32_t crc = Crc32(h.data() + 2, h.size() - 2) & 0xFFFF;
    h[0] = static_cast<uint8_t>(crc);
    h[1] = static_cast<uint8_t>(crc >> 8);
}

}  // namespace

// kind 0 = stored, 1 = RAR 2.9 LZ, 2 = RAR 2.0 LZ, 3 = RAR 2.9 PPMd
std::vector<uint8_t> RarTestArchive(int kind, const uint8_t *data, size_t len) {
    std::vector<uint8_t> packed;
    int ver = 29;
    uint8_t method = 0x33;
    if (kind == 0) {
        packed.assign(data, data + len);
        method = 0x30;
    } else if (kind == 1) {
        packed = Lz(data, len, true);
    } else if (kind == 2) {
        packed = Lz(data, len, false);
        ver = 20;
    } else {
        packed = Ppm(data, len);
    }
    std::vector<uint8_t> o = {0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00};
    std::vector<uint8_t> mh = {0, 0, 0x73};
    Put16(mh, 0);
    Put16(mh, 13);
    Put16(mh, 0);
    Put32(mh, 0);
    SealHeader(mh);
    o.insert(o.end(), mh.begin(), mh.end());
    const char *name = "dir\\test.txt";
    uint32_t nameLen = static_cast<uint32_t>(std::strlen(name));
    std::vector<uint8_t> fh = {0, 0, 0x74};
    Put16(fh, 0x8000);
    Put16(fh, 32 + nameLen);
    Put32(fh, static_cast<uint32_t>(packed.size()));
    Put32(fh, static_cast<uint32_t>(len));
    fh.push_back(2);
    Put32(fh, Crc32(data, len));
    Put32(fh, 0);
    fh.push_back(static_cast<uint8_t>(ver));
    fh.push_back(method);
    Put16(fh, nameLen);
    Put32(fh, 0x20);
    fh.insert(fh.end(), name, name + nameLen);
    SealHeader(fh);
    o.insert(o.end(), fh.begin(), fh.end());
    o.insert(o.end(), packed.begin(), packed.end());
    std::vector<uint8_t> eh = {0, 0, 0x7B};
    Put16(eh, 0x4000);
    Put16(eh, 7);
    SealHeader(eh);
    o.insert(o.end(), eh.begin(), eh.end());
    return o;
}

}  // namespace itb
