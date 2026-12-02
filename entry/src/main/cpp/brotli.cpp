// Brotli (RFC 7932): an LZ77 encoder writing compressed meta-blocks (one block type and one prefix code per
// category, explicit distances) and a decoder for streams without block switches, context maps or dictionary words.
#include "codecs.h"

#include <algorithm>
#include <cstring>
#include <queue>

namespace itb {
namespace {

const uint32_t INS_BASE[24] = {0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26, 34, 50, 66, 98, 130, 194, 322, 578, 1090,
                               2114, 6210, 22594};
const uint8_t INS_BITS[24] = {0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24};
const uint32_t CPY_BASE[24] = {2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18, 22, 30, 38, 54, 70, 102, 134, 198, 326, 582,
                               1094, 2118};
const uint8_t CPY_BITS[24] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24};
const uint8_t CLC_ORDER[18] = {1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15};
// the fixed code of the code-length-code lengths 0..5 (value written LSB first, bit count)
const uint8_t CLCL_CODE[6] = {0, 7, 3, 2, 1, 15};
const uint8_t CLCL_LEN[6] = {2, 4, 3, 2, 2, 4};
const int WBITS = 22;
const int NUM_DIST = 64;  // 16 + NDIRECT(0) + (48 << NPOSTFIX(0))

struct BitW {
    std::vector<uint8_t> out;
    uint64_t acc = 0;
    int n = 0;
    void Put(uint64_t v, int bits) {
        if (bits == 0) {
            return;
        }
        acc |= (v & ((bits >= 64) ? ~0ull : ((1ull << bits) - 1))) << n;
        n += bits;
        while (n >= 8) {
            out.push_back(static_cast<uint8_t>(acc));
            acc >>= 8;
            n -= 8;
        }
    }
    void Align() {
        if (n > 0) {
            out.push_back(static_cast<uint8_t>(acc));
            acc = 0;
            n = 0;
        }
    }
};

void Lengths(const std::vector<uint32_t> &freq, int maxLen, std::vector<uint8_t> &lens) {
    size_t n = freq.size();
    lens.assign(n, 0);
    std::vector<uint64_t> w(freq.begin(), freq.end());
    size_t used = 0;
    for (uint64_t f : w) {
        used += f > 0 ? 1 : 0;
    }
    if (used < 2) {
        return;
    }
    while (true) {
        typedef std::pair<uint64_t, int> Node;
        std::priority_queue<Node, std::vector<Node>, std::greater<Node>> pq;
        std::vector<int> parent(2 * n, -1);
        for (size_t i = 0; i < n; i++) {
            if (w[i] > 0) {
                pq.push(Node(w[i], static_cast<int>(i)));
            }
        }
        int next = static_cast<int>(n);
        while (pq.size() > 1) {
            Node a = pq.top();
            pq.pop();
            Node b = pq.top();
            pq.pop();
            parent[a.second] = next;
            parent[b.second] = next;
            pq.push(Node(a.first + b.first, next));
            next++;
        }
        bool tooLong = false;
        for (size_t i = 0; i < n; i++) {
            if (w[i] == 0) {
                continue;
            }
            int d = 0;
            int k = static_cast<int>(i);
            while (parent[k] >= 0) {
                k = parent[k];
                d++;
            }
            lens[i] = static_cast<uint8_t>(d);
            tooLong = tooLong || d > maxLen;
        }
        if (!tooLong) {
            return;
        }
        for (size_t i = 0; i < n; i++) {
            if (w[i] > 0) {
                w[i] = 1 + (w[i] >> 1);
            }
        }
    }
}

// canonical codes, bit-reversed so they can be written LSB first
void Codes(const std::vector<uint8_t> &lens, std::vector<uint16_t> &codes) {
    codes.assign(lens.size(), 0);
    uint32_t blCount[16] = {0};
    for (uint8_t l : lens) {
        if (l > 0) {
            blCount[l]++;
        }
    }
    uint32_t nextCode[16] = {0};
    uint32_t code = 0;
    for (int b = 1; b < 16; b++) {
        code = (code + blCount[b - 1]) << 1;
        nextCode[b] = code;
    }
    for (size_t i = 0; i < lens.size(); i++) {
        int l = lens[i];
        if (l == 0) {
            continue;
        }
        uint32_t c = nextCode[l]++;
        uint32_t r = 0;
        for (int k = 0; k < l; k++) {
            r = (r << 1) | ((c >> k) & 1);
        }
        codes[i] = static_cast<uint16_t>(r);
    }
}

int AlphabetBits(int size) {
    int b = 0;
    while ((1 << b) < size) {
        b++;
    }
    return b;
}

// writes the prefix code of `lens` (alphabet size = lens.size())
void WritePrefixCode(BitW &bw, const std::vector<uint8_t> &lens) {
    int alphabet = static_cast<int>(lens.size());
    int used = 0;
    int only = 0;
    for (int i = 0; i < alphabet; i++) {
        if (lens[i] > 0) {
            used++;
            only = i;
        }
    }
    if (used <= 1) {
        bw.Put(1, 2);  // simple prefix code
        bw.Put(0, 2);  // NSYM - 1
        bw.Put(static_cast<uint32_t>(only), AlphabetBits(alphabet));
        return;
    }
    int last = 0;
    for (int i = 0; i < alphabet; i++) {
        if (lens[i] > 0) {
            last = i;
        }
    }
    std::vector<uint32_t> clFreq(18, 0);
    for (int i = 0; i <= last; i++) {
        clFreq[lens[i]]++;
    }
    std::vector<uint8_t> clLens;
    Lengths(clFreq, 5, clLens);
    int clUsed = 0;
    for (uint8_t l : clLens) {
        clUsed += l > 0 ? 1 : 0;
    }
    if (clUsed == 1) {
        for (size_t i = 0; i < clLens.size(); i++) {
            if (clFreq[i] > 0) {
                clLens[i] = 1;
            }
        }
    }
    bw.Put(0, 2);  // HSKIP = 0
    int space = 32;
    for (int k = 0; k < 18; k++) {
        uint8_t l = clLens[CLC_ORDER[k]];
        bw.Put(CLCL_CODE[l], CLCL_LEN[l]);
        if (l != 0) {
            space -= 32 >> l;
            if (clUsed > 1 && space <= 0) {
                break;
            }
        }
    }
    std::vector<uint16_t> clCodes;
    Codes(clLens, clCodes);
    for (int i = 0; i <= last; i++) {
        if (clUsed > 1) {
            bw.Put(clCodes[lens[i]], clLens[lens[i]]);
        }
    }
}

struct Cmd {
    uint32_t insert;
    uint32_t copy;      // 0 = final insert without a copy
    uint32_t distance;
};

void InsertCode(uint32_t v, uint32_t &code) {
    code = 0;
    for (int c = 23; c >= 0; c--) {
        if (v >= INS_BASE[c]) {
            code = static_cast<uint32_t>(c);
            return;
        }
    }
}

void CopyCode(uint32_t v, uint32_t &code) {
    code = 0;
    for (int c = 23; c >= 0; c--) {
        if (v >= CPY_BASE[c]) {
            code = static_cast<uint32_t>(c);
            return;
        }
    }
}

uint32_t CommandSymbol(uint32_t ic, uint32_t cc, bool implicitDistance) {
    uint32_t base;
    if (implicitDistance && ic < 8 && cc < 16) {
        base = cc < 8 ? 0 : 64;
    } else if (ic < 8) {
        base = cc < 8 ? 128 : (cc < 16 ? 192 : 384);
    } else if (ic < 16) {
        base = cc < 8 ? 256 : (cc < 16 ? 320 : 512);
    } else {
        base = cc < 8 ? 448 : (cc < 16 ? 576 : 640);
    }
    return base + ((ic & 7) << 3) + (cc & 7);
}

void DistanceCode(uint32_t d, uint32_t &code, uint32_t &extra, int &bits) {
    uint32_t x = d + 3;
    int nd = 31 - __builtin_clz(x) - 1;
    uint32_t hcode = static_cast<uint32_t>(2 * (nd - 1)) + ((x >> nd) & 1);
    code = 16 + hcode;
    extra = x - ((2 + (hcode & 1)) << nd);
    bits = nd;
}

void WriteMetaBlock(BitW &bw, const uint8_t *data, size_t start, size_t end, const std::vector<Cmd> &cmds,
                    bool isLast) {
    size_t mlen = end - start;
    bw.Put(isLast ? 1 : 0, 1);
    if (isLast) {
        bw.Put(0, 1);  // ISLASTEMPTY
    }
    size_t m1 = mlen - 1;
    int nibbles = 4;
    while (nibbles < 6 && (m1 >> (4 * nibbles)) != 0) {
        nibbles++;
    }
    bw.Put(static_cast<uint32_t>(nibbles - 4), 2);
    bw.Put(m1, 4 * nibbles);
    if (!isLast) {
        bw.Put(0, 1);  // ISUNCOMPRESSED
    }
    bw.Put(0, 1);  // NBLTYPESL = 1
    bw.Put(0, 1);  // NBLTYPESI = 1
    bw.Put(0, 1);  // NBLTYPESD = 1
    bw.Put(0, 2);  // NPOSTFIX
    bw.Put(0, 4);  // NDIRECT
    bw.Put(0, 2);  // context mode LSB6 of the single literal block type
    bw.Put(0, 1);  // NTREESL = 1
    bw.Put(0, 1);  // NTREESD = 1
    std::vector<uint32_t> litFreq(256, 0), cmdFreq(704, 0), distFreq(NUM_DIST, 0);
    std::vector<uint32_t> cmdSym(cmds.size()), distSym(cmds.size()), distExtra(cmds.size());
    std::vector<int> distBits(cmds.size());
    size_t p = start;
    for (size_t i = 0; i < cmds.size(); i++) {
        const Cmd &c = cmds[i];
        uint32_t ic;
        uint32_t cc;
        InsertCode(c.insert, ic);
        CopyCode(c.copy == 0 ? 2 : c.copy, cc);
        bool final = c.copy == 0;
        cmdSym[i] = CommandSymbol(ic, cc, final);
        cmdFreq[cmdSym[i]]++;
        for (uint32_t k = 0; k < c.insert; k++) {
            litFreq[data[p + k]]++;
        }
        p += c.insert + c.copy;
        if (!final) {
            DistanceCode(c.distance, distSym[i], distExtra[i], distBits[i]);
            distFreq[distSym[i]]++;
        }
    }
    std::vector<uint8_t> litLens, cmdLens, distLens;
    Lengths(litFreq, 15, litLens);
    Lengths(cmdFreq, 15, cmdLens);
    Lengths(distFreq, 15, distLens);
    auto fixSingle = [](std::vector<uint32_t> &f, std::vector<uint8_t> &l) {
        // a single used symbol is written as a simple code with a zero-bit code
        int used = 0;
        for (uint32_t x : f) {
            used += x > 0 ? 1 : 0;
        }
        if (used <= 1) {
            for (size_t i = 0; i < f.size(); i++) {
                l[i] = f[i] > 0 ? 1 : 0;
            }
        }
        return used <= 1;
    };
    bool litSingle = fixSingle(litFreq, litLens);
    bool cmdSingle = fixSingle(cmdFreq, cmdLens);
    bool distSingle = fixSingle(distFreq, distLens);
    WritePrefixCode(bw, litLens);
    WritePrefixCode(bw, cmdLens);
    WritePrefixCode(bw, distLens);
    std::vector<uint16_t> litCodes, cmdCodes, distCodes;
    Codes(litLens, litCodes);
    Codes(cmdLens, cmdCodes);
    Codes(distLens, distCodes);
    p = start;
    for (size_t i = 0; i < cmds.size(); i++) {
        const Cmd &c = cmds[i];
        uint32_t ic;
        uint32_t cc;
        InsertCode(c.insert, ic);
        CopyCode(c.copy == 0 ? 2 : c.copy, cc);
        if (!cmdSingle) {
            bw.Put(cmdCodes[cmdSym[i]], cmdLens[cmdSym[i]]);
        }
        bw.Put(c.insert - INS_BASE[ic], INS_BITS[ic]);
        bw.Put((c.copy == 0 ? 2 : c.copy) - CPY_BASE[cc], CPY_BITS[cc]);
        for (uint32_t k = 0; k < c.insert; k++) {
            uint8_t b = data[p + k];
            if (!litSingle) {
                bw.Put(litCodes[b], litLens[b]);
            }
        }
        p += c.insert;
        if (c.copy == 0) {
            break;
        }
        if (!distSingle) {
            bw.Put(distCodes[distSym[i]], distLens[distSym[i]]);
        }
        bw.Put(distExtra[i], distBits[i]);
        p += c.copy;
    }
}

// ---------------------------------------------------------------- decoder

struct BitR {
    const uint8_t *d;
    size_t len;
    size_t bit = 0;
    bool bad = false;
    uint32_t Get(int n) {
        uint32_t v = 0;
        for (int i = 0; i < n; i++) {
            size_t b = bit + i;
            if ((b >> 3) >= len) {
                bad = true;
                continue;
            }
            v |= static_cast<uint32_t>((d[b >> 3] >> (b & 7)) & 1) << i;
        }
        bit += n;
        return v;
    }
    void Align() {
        bit = (bit + 7) & ~static_cast<size_t>(7);
    }
};

struct Huff {
    // decoding by canonical code: per length the first code and the symbols in order
    int maxLen = 0;
    int single = -1;
    std::vector<int> count;
    std::vector<int> symbols;
    bool Build(const std::vector<uint8_t> &lens) {
        count.assign(16, 0);
        symbols.clear();
        maxLen = 0;
        for (uint8_t l : lens) {
            if (l > 0) {
                count[l]++;
                maxLen = std::max<int>(maxLen, l);
            }
        }
        for (int l = 1; l <= maxLen; l++) {
            for (size_t i = 0; i < lens.size(); i++) {
                if (lens[i] == l) {
                    symbols.push_back(static_cast<int>(i));
                }
            }
        }
        return !symbols.empty();
    }
    int Read(BitR &br) const {
        if (single >= 0) {
            return single;
        }
        int code = 0;
        int first = 0;
        int index = 0;
        for (int l = 1; l <= maxLen; l++) {
            code |= static_cast<int>(br.Get(1));
            int c = count[l];
            if (code - c < first) {
                return symbols[index + (code - first)];
            }
            index += c;
            first += c;
            first <<= 1;
            code <<= 1;
        }
        br.bad = true;
        return 0;
    }
};

bool ReadPrefixCode(BitR &br, int alphabet, Huff &h) {
    uint32_t hskip = br.Get(2);
    std::vector<uint8_t> lens(alphabet, 0);
    h.single = -1;
    if (hskip == 1) {
        int nsym = static_cast<int>(br.Get(2)) + 1;
        int bits = AlphabetBits(alphabet);
        std::vector<int> syms(nsym);
        for (int i = 0; i < nsym; i++) {
            syms[i] = static_cast<int>(br.Get(bits));
            if (syms[i] >= alphabet) {
                return false;
            }
        }
        if (nsym == 1) {
            h.single = syms[0];
            return true;
        }
        if (nsym == 2) {
            lens[syms[0]] = 1;
            lens[syms[1]] = 1;
        } else if (nsym == 3) {
            lens[syms[0]] = 1;
            lens[syms[1]] = 2;
            lens[syms[2]] = 2;
        } else {
            if (br.Get(1) == 0) {
                for (int i = 0; i < 4; i++) {
                    lens[syms[i]] = 2;
                }
            } else {
                lens[syms[0]] = 1;
                lens[syms[1]] = 2;
                lens[syms[2]] = 3;
                lens[syms[3]] = 3;
            }
        }
        return h.Build(lens);
    }
    // complex code: code length code lengths
    std::vector<uint8_t> clLens(18, 0);
    int space = 32;
    int numCodes = 0;
    for (int k = static_cast<int>(hskip); k < 18; k++) {
        // peek up to 4 bits through the fixed code
        uint32_t v;
        uint32_t b0 = br.Get(1);
        uint32_t b1 = br.Get(1);
        uint32_t two = b0 | (b1 << 1);
        if (two == 0) {
            v = 0;
        } else if (two == 1) {
            v = 4;
        } else if (two == 2) {
            v = 3;
        } else {
            uint32_t b2 = br.Get(1);
            if (b2 == 0) {
                v = 2;
            } else {
                uint32_t b3 = br.Get(1);
                v = b3 ? 5 : 1;
            }
        }
        clLens[CLC_ORDER[k]] = static_cast<uint8_t>(v);
        if (v != 0) {
            space -= 32 >> v;
            numCodes++;
            if (space <= 0) {
                break;
            }
        }
    }
    if (!(numCodes == 1 || space == 0)) {
        return false;
    }
    Huff cl;
    if (numCodes == 1) {
        for (int i = 0; i < 18; i++) {
            if (clLens[i] != 0) {
                cl.single = i;
            }
        }
    } else if (!cl.Build(clLens)) {
        return false;
    }
    int symbol = 0;
    int prevLen = 8;
    int repeat = 0;
    int repeatLen = 0;
    int sspace = 32768;
    while (symbol < alphabet && sspace > 0) {
        int c = cl.Read(br);
        if (br.bad) {
            return false;
        }
        if (c < 16) {
            repeat = 0;
            lens[symbol++] = static_cast<uint8_t>(c);
            if (c != 0) {
                prevLen = c;
                sspace -= 32768 >> c;
            }
        } else {
            int extraBits = c == 16 ? 2 : 3;
            int newLen = c == 16 ? prevLen : 0;
            if (repeatLen != newLen) {
                repeat = 0;
                repeatLen = newLen;
            }
            int oldRepeat = repeat;
            if (repeat > 0) {
                repeat -= 2;
                repeat <<= extraBits;
            }
            repeat += static_cast<int>(br.Get(extraBits)) + 3;
            int delta = repeat - oldRepeat;
            if (symbol + delta > alphabet) {
                return false;
            }
            for (int i = 0; i < delta; i++) {
                lens[symbol++] = static_cast<uint8_t>(repeatLen);
            }
            if (repeatLen != 0) {
                sspace -= delta * (32768 >> repeatLen);
            }
        }
    }
    if (sspace != 0) {
        return false;
    }
    return h.Build(lens);
}

}  // namespace

std::vector<uint8_t> BrotliCompress(const uint8_t *data, size_t len, int level) {
    BitW bw;
    // WBITS 22: '1' then (WBITS - 17) in 3 bits
    bw.Put(1, 1);
    bw.Put(WBITS - 17, 3);
    if (len == 0) {
        bw.Put(1, 1);  // ISLAST
        bw.Put(1, 1);  // ISLASTEMPTY
        bw.Align();
        return std::move(bw.out);
    }
    size_t maxDistance = (static_cast<size_t>(1) << WBITS) - 16;
    const int hashBits = 17;
    std::vector<int32_t> head(static_cast<size_t>(1) << hashBits, -1);
    std::vector<int32_t> prev(len, -1);
    uint32_t depth = level <= 3 ? 4 : (level <= 6 ? 32 : 128);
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
    const size_t kMeta = 1u << 20;
    for (size_t mstart = 0; mstart < len; mstart += kMeta) {
        size_t mend = std::min(len, mstart + kMeta);
        std::vector<Cmd> cmds;
        size_t anchor = mstart;
        size_t pos = mstart;
        while (pos + 4 <= mend) {
            insertUpTo(pos);
            int32_t cand = head[hashAt(pos)];
            size_t bestLen = 0;
            size_t bestDist = 0;
            uint32_t chain = depth;
            while (cand >= 0 && chain-- > 0) {
                size_t c = static_cast<size_t>(cand);
                size_t d = pos - c;
                if (d > maxDistance) {
                    break;
                }
                size_t l = 0;
                size_t maxL = std::min<size_t>(mend - pos, 1u << 24);
                while (l < maxL && data[c + l] == data[pos + l]) {
                    l++;
                }
                if (l > bestLen) {
                    bestLen = l;
                    bestDist = d;
                }
                cand = prev[c];
            }
            if (bestLen >= 4) {
                Cmd c;
                c.insert = static_cast<uint32_t>(pos - anchor);
                c.copy = static_cast<uint32_t>(bestLen);
                c.distance = static_cast<uint32_t>(bestDist);
                cmds.push_back(c);
                pos += bestLen;
                anchor = pos;
            } else {
                pos++;
            }
        }
        if (anchor < mend) {
            Cmd c;
            c.insert = static_cast<uint32_t>(mend - anchor);
            c.copy = 0;
            c.distance = 0;
            cmds.push_back(c);
        }
        bool isLast = mend == len;
        BitW trial;
        trial.n = 0;
        WriteMetaBlock(bw, data, mstart, mend, cmds, isLast);
    }
    bw.Align();
    return std::move(bw.out);
}

bool BrotliDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    out.clear();
    BitR br;
    br.d = data;
    br.len = len;
    int wbits = 16;
    if (br.Get(1) == 1) {
        uint32_t n = br.Get(3);
        if (n != 0) {
            wbits = 17 + static_cast<int>(n);
        } else {
            uint32_t m = br.Get(3);
            if (m == 1) {
                return false;  // large window brotli is not supported
            }
            wbits = m == 0 ? 17 : static_cast<int>(8 + m);
        }
    }
    size_t maxBackward = (static_cast<size_t>(1) << wbits) - 16;
    uint32_t distRing[4] = {16, 15, 11, 4};
    int ringIdx = 0;
    while (true) {
        uint32_t isLast = br.Get(1);
        if (isLast && br.Get(1)) {
            break;  // ISLASTEMPTY
        }
        uint32_t mn = br.Get(2);
        if (mn == 3) {
            // metadata block
            if (br.Get(1) != 0) {
                return false;
            }
            uint32_t skipBytes = br.Get(2);
            uint32_t skipLen = 0;
            for (uint32_t i = 0; i < skipBytes; i++) {
                skipLen |= br.Get(8) << (8 * i);
            }
            if (skipBytes > 0) {
                skipLen++;
            }
            br.Align();
            br.bit += static_cast<size_t>(skipLen) * 8;
            if (isLast) {
                break;
            }
            continue;
        }
        int nibbles = static_cast<int>(mn) + 4;
        size_t mlen = br.Get(4 * nibbles) + 1;
        if (!isLast && br.Get(1)) {
            // uncompressed
            br.Align();
            size_t byte = br.bit >> 3;
            if (byte + mlen > len) {
                return false;
            }
            out.insert(out.end(), data + byte, data + byte + mlen);
            br.bit += mlen * 8;
            continue;
        }
        auto readVarLen8 = [&]() -> uint32_t {
            if (br.Get(1) == 0) {
                return 0;
            }
            uint32_t n = br.Get(3);
            if (n == 0) {
                return 1;
            }
            return (1u << n) + br.Get(static_cast<int>(n));
        };
        if (readVarLen8() != 0 || readVarLen8() != 0 || readVarLen8() != 0) {
            return false;  // block switching is not supported
        }
        uint32_t npostfix = br.Get(2);
        uint32_t ndirect = br.Get(4) << npostfix;
        br.Get(2);  // context mode
        if (readVarLen8() != 0 || readVarLen8() != 0) {
            return false;  // context maps are not supported
        }
        int distAlphabet = static_cast<int>(16 + ndirect + (48u << npostfix));
        Huff litH;
        Huff cmdH;
        Huff distH;
        if (!ReadPrefixCode(br, 256, litH) || !ReadPrefixCode(br, 704, cmdH) ||
            !ReadPrefixCode(br, distAlphabet, distH)) {
            return false;
        }
        size_t remaining = mlen;
        while (remaining > 0) {
            if (br.bad) {
                return false;
            }
            int cmd = cmdH.Read(br);
            int cell = cmd >> 6;
            static const int insBase[11] = {0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16};
            static const int cpyBase[11] = {0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16};
            int ic = insBase[cell] + ((cmd >> 3) & 7);
            int cc = cpyBase[cell] + (cmd & 7);
            bool implicit = cell < 2;
            uint32_t insert = INS_BASE[ic] + br.Get(INS_BITS[ic]);
            uint32_t copy = CPY_BASE[cc] + br.Get(CPY_BITS[cc]);
            for (uint32_t k = 0; k < insert; k++) {
                if (remaining == 0) {
                    return false;
                }
                out.push_back(static_cast<uint8_t>(litH.Read(br)));
                remaining--;
            }
            if (remaining == 0) {
                break;
            }
            uint32_t distance;
            int dcode = implicit ? 0 : distH.Read(br);
            if (dcode < 16) {
                static const int idx[16] = {0, 1, 2, 3, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1};
                static const int off[16] = {0, 0, 0, 0, -1, 1, -2, 2, -3, 3, -1, 1, -2, 2, -3, 3};
                int64_t dv = static_cast<int64_t>(distRing[(ringIdx - 1 - idx[dcode]) & 3]) + off[dcode];
                if (dv <= 0) {
                    return false;
                }
                distance = static_cast<uint32_t>(dv);
            } else if (static_cast<uint32_t>(dcode) < 16 + ndirect) {
                distance = static_cast<uint32_t>(dcode - 15);
            } else {
                uint32_t h = static_cast<uint32_t>(dcode) - ndirect - 16;
                uint32_t postMask = (1u << npostfix) - 1;
                uint32_t hcode = h >> npostfix;
                uint32_t lcode = h & postMask;
                int ndistbits = static_cast<int>(1 + (hcode >> 1));
                uint32_t offset = ((2 + (hcode & 1)) << ndistbits) - 4;
                distance = ((offset + br.Get(ndistbits)) << npostfix) + lcode + ndirect + 1;
            }
            size_t maxDist = std::min(maxBackward, out.size());
            if (distance > maxDist || copy > remaining) {
                return false;  // dictionary references are not supported
            }
            if (dcode != 0) {
                distRing[ringIdx & 3] = distance;
                ringIdx++;
            }
            size_t from = out.size() - distance;
            for (uint32_t k = 0; k < copy; k++) {
                out.push_back(out[from + k]);
            }
            remaining -= copy;
        }
        if (isLast) {
            break;
        }
    }
    return !br.bad;
}

}  // namespace itb
