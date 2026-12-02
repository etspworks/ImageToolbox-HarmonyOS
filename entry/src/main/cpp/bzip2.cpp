// BZIP2 compressor and decompressor (format of bzip2 1.0.x).
#include "codecs.h"

#include <algorithm>
#include <cstring>
#include <queue>

namespace itb {
namespace {

struct BzCrc {
    uint32_t table[256];
    BzCrc() {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i << 24;
            for (int k = 0; k < 8; k++) {
                c = (c & 0x80000000u) ? ((c << 1) ^ 0x04C11DB7u) : (c << 1);
            }
            table[i] = c;
        }
    }
};
const BzCrc &CrcT() {
    static BzCrc t;
    return t;
}
inline uint32_t CrcUpdate(uint32_t crc, uint8_t b) {
    return (crc << 8) ^ CrcT().table[(crc >> 24) ^ b];
}

struct BitWriter {
    std::vector<uint8_t> out;
    uint64_t buf = 0;
    int n = 0;
    void Put(uint32_t value, int bits) {
        buf = (buf << bits) | (value & ((bits == 32) ? 0xFFFFFFFFu : ((1u << bits) - 1)));
        n += bits;
        while (n >= 8) {
            out.push_back(static_cast<uint8_t>(buf >> (n - 8)));
            n -= 8;
        }
    }
    void Flush() {
        if (n > 0) {
            out.push_back(static_cast<uint8_t>(buf << (8 - n)));
            n = 0;
        }
    }
};

struct BitReader {
    const uint8_t *d;
    size_t len;
    size_t pos = 0;
    uint64_t buf = 0;
    int n = 0;
    bool bad = false;
    uint32_t Get(int bits) {
        while (n < bits) {
            uint8_t b = 0;
            if (pos < len) {
                b = d[pos++];
            } else {
                bad = true;
            }
            buf = (buf << 8) | b;
            n += 8;
        }
        n -= bits;
        return static_cast<uint32_t>((buf >> n) & ((bits == 32) ? 0xFFFFFFFFull : ((1ull << bits) - 1)));
    }
    void AlignByte() {
        n -= n % 8;
    }
};

// Huffman code lengths limited to maxLen (bzip2's hbMakeCodeLengths approach: halve the weights and retry)
void MakeLengths(const std::vector<uint32_t> &freq, int maxLen, std::vector<uint8_t> &lens) {
    size_t n = freq.size();
    lens.assign(n, 0);
    std::vector<uint64_t> w(n);
    for (size_t i = 0; i < n; i++) {
        w[i] = std::max<uint32_t>(freq[i], 1);
    }
    while (true) {
        // build the Huffman tree
        typedef std::pair<uint64_t, int> Node;
        std::priority_queue<Node, std::vector<Node>, std::greater<Node>> pq;
        std::vector<int> parent(2 * n, -1);
        for (size_t i = 0; i < n; i++) {
            pq.push(Node(w[i], static_cast<int>(i)));
        }
        int next = static_cast<int>(n);
        if (n == 1) {
            lens[0] = 1;
            return;
        }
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
            int d = 0;
            int k = static_cast<int>(i);
            while (parent[k] >= 0) {
                k = parent[k];
                d++;
            }
            lens[i] = static_cast<uint8_t>(d);
            if (d > maxLen) {
                tooLong = true;
            }
        }
        if (!tooLong) {
            return;
        }
        for (size_t i = 0; i < n; i++) {
            w[i] = 1 + (w[i] >> 1);
        }
    }
}

void AssignCodes(const std::vector<uint8_t> &lens, std::vector<uint32_t> &codes) {
    codes.assign(lens.size(), 0);
    int minLen = 32;
    int maxLen = 0;
    for (uint8_t l : lens) {
        minLen = std::min<int>(minLen, l);
        maxLen = std::max<int>(maxLen, l);
    }
    uint32_t vec = 0;
    for (int n = minLen; n <= maxLen; n++) {
        for (size_t i = 0; i < lens.size(); i++) {
            if (lens[i] == n) {
                codes[i] = vec++;
            }
        }
        vec <<= 1;
    }
}

// cyclic suffix array by prefix doubling with counting sorts
std::vector<int32_t> CyclicSort(const uint8_t *s, int32_t n) {
    std::vector<int32_t> sa(n), rank(n), tmp(n), cnt(std::max<int32_t>(n, 256) + 1);
    std::fill(cnt.begin(), cnt.begin() + 257, 0);
    for (int32_t i = 0; i < n; i++) {
        cnt[s[i] + 1]++;
    }
    for (int i = 1; i <= 256; i++) {
        cnt[i] += cnt[i - 1];
    }
    for (int32_t i = 0; i < n; i++) {
        sa[cnt[s[i]]++] = i;
    }
    for (int32_t i = 0; i < n; i++) {
        rank[i] = s[i];
    }
    int32_t classes = 256;
    // ranks as dense class numbers
    {
        std::vector<int32_t> r(n);
        int32_t c = 0;
        for (int32_t i = 0; i < n; i++) {
            if (i > 0 && s[sa[i]] != s[sa[i - 1]]) {
                c++;
            }
            r[sa[i]] = c;
        }
        rank.swap(r);
        classes = c + 1;
    }
    for (int64_t k = 1; k < n && classes < n; k <<= 1) {
        for (int32_t i = 0; i < n; i++) {
            int64_t j = sa[i] - k;
            tmp[i] = static_cast<int32_t>(((j % n) + n) % n);
        }
        std::fill(cnt.begin(), cnt.begin() + classes + 1, 0);
        for (int32_t i = 0; i < n; i++) {
            cnt[rank[tmp[i]] + 1]++;
        }
        for (int32_t i = 1; i <= classes; i++) {
            cnt[i] += cnt[i - 1];
        }
        for (int32_t i = 0; i < n; i++) {
            sa[cnt[rank[tmp[i]]]++] = tmp[i];
        }
        std::vector<int32_t> nr(n);
        int32_t c = 0;
        nr[sa[0]] = 0;
        for (int32_t i = 1; i < n; i++) {
            int32_t a = sa[i];
            int32_t b = sa[i - 1];
            if (rank[a] != rank[b] || rank[(a + k) % n] != rank[(b + k) % n]) {
                c++;
            }
            nr[a] = c;
        }
        rank.swap(nr);
        classes = c + 1;
    }
    return sa;
}

void WriteBlock(BitWriter &bw, const std::vector<uint8_t> &block, uint32_t blockCrc) {
    int32_t n = static_cast<int32_t>(block.size());
    std::vector<int32_t> sa = CyclicSort(block.data(), n);
    std::vector<uint8_t> last(n);
    int32_t origPtr = 0;
    for (int32_t i = 0; i < n; i++) {
        last[i] = block[(sa[i] + n - 1) % n];
        if (sa[i] == 0) {
            origPtr = i;
        }
    }
    bool inUse[256] = {false};
    for (uint8_t b : block) {
        inUse[b] = true;
    }
    uint8_t unseqToSeq[256];
    int nInUse = 0;
    for (int i = 0; i < 256; i++) {
        if (inUse[i]) {
            unseqToSeq[i] = static_cast<uint8_t>(nInUse++);
        }
    }
    int alphaSize = nInUse + 2;
    int eob = nInUse + 1;
    // MTF + RUNA/RUNB zero runs
    std::vector<uint16_t> mtfv;
    mtfv.reserve(n + 1);
    uint8_t list[256];
    for (int i = 0; i < nInUse; i++) {
        list[i] = static_cast<uint8_t>(i);
    }
    uint32_t zPend = 0;
    auto flushZeros = [&]() {
        if (zPend == 0) {
            return;
        }
        zPend--;
        while (true) {
            mtfv.push_back((zPend & 1) ? 1 : 0);  // RUNB = 1, RUNA = 0
            if (zPend < 2) {
                break;
            }
            zPend = (zPend - 2) / 2;
        }
        zPend = 0;
    };
    for (int32_t i = 0; i < n; i++) {
        uint8_t ll = unseqToSeq[last[i]];
        if (list[0] == ll) {
            zPend++;
            continue;
        }
        flushZeros();
        int j = 1;
        uint8_t tmp = list[0];
        list[0] = ll;
        while (list[j] != ll) {
            uint8_t t2 = list[j];
            list[j] = tmp;
            tmp = t2;
            j++;
        }
        list[j] = tmp;
        mtfv.push_back(static_cast<uint16_t>(j + 1));
    }
    flushZeros();
    mtfv.push_back(static_cast<uint16_t>(eob));
    int nMTF = static_cast<int>(mtfv.size());
    int nGroups = nMTF < 200 ? 2 : (nMTF < 600 ? 3 : (nMTF < 1200 ? 4 : (nMTF < 2400 ? 5 : 6)));
    // initial tables: split the symbol range into nGroups parts of roughly equal frequency
    std::vector<uint32_t> mtfFreq(alphaSize, 0);
    for (uint16_t v : mtfv) {
        mtfFreq[v]++;
    }
    std::vector<std::vector<uint8_t>> len(nGroups, std::vector<uint8_t>(alphaSize, 15));
    {
        int nPart = nGroups;
        int remF = nMTF;
        int gs = 0;
        while (nPart > 0) {
            int tFreq = remF / nPart;
            int ge = gs - 1;
            int aFreq = 0;
            while (aFreq < tFreq && ge < alphaSize - 1) {
                ge++;
                aFreq += mtfFreq[ge];
            }
            if (ge > gs && nPart != nGroups && nPart != 1 && ((nGroups - nPart) % 2 == 1)) {
                aFreq -= mtfFreq[ge];
                ge--;
            }
            for (int v = 0; v < alphaSize; v++) {
                len[nPart - 1][v] = (v >= gs && v <= ge) ? 0 : 15;
            }
            nPart--;
            gs = ge + 1;
            remF -= aFreq;
        }
    }
    int nSelectors = (nMTF + 49) / 50;
    std::vector<uint8_t> selector(nSelectors, 0);
    for (int iter = 0; iter < 4; iter++) {
        std::vector<std::vector<uint32_t>> rfreq(nGroups, std::vector<uint32_t>(alphaSize, 0));
        for (int s = 0; s < nSelectors; s++) {
            int gs = s * 50;
            int ge = std::min(gs + 50, nMTF);
            int best = 0;
            uint32_t bestCost = UINT32_MAX;
            for (int t = 0; t < nGroups; t++) {
                uint32_t cost = 0;
                for (int i = gs; i < ge; i++) {
                    cost += len[t][mtfv[i]];
                }
                if (cost < bestCost) {
                    bestCost = cost;
                    best = t;
                }
            }
            selector[s] = static_cast<uint8_t>(best);
            for (int i = gs; i < ge; i++) {
                rfreq[best][mtfv[i]]++;
            }
        }
        for (int t = 0; t < nGroups; t++) {
            MakeLengths(rfreq[t], 17, len[t]);
        }
    }
    std::vector<std::vector<uint32_t>> code(nGroups);
    for (int t = 0; t < nGroups; t++) {
        AssignCodes(len[t], code[t]);
    }
    // header
    bw.Put(0x314159, 24);
    bw.Put(0x265359, 24);
    bw.Put(blockCrc, 32);
    bw.Put(0, 1);
    bw.Put(static_cast<uint32_t>(origPtr), 24);
    uint32_t inUse16 = 0;
    for (int i = 0; i < 16; i++) {
        for (int j = 0; j < 16; j++) {
            if (inUse[i * 16 + j]) {
                inUse16 |= 1u << (15 - i);
            }
        }
    }
    bw.Put(inUse16, 16);
    for (int i = 0; i < 16; i++) {
        if (inUse16 & (1u << (15 - i))) {
            uint32_t v = 0;
            for (int j = 0; j < 16; j++) {
                if (inUse[i * 16 + j]) {
                    v |= 1u << (15 - j);
                }
            }
            bw.Put(v, 16);
        }
    }
    bw.Put(static_cast<uint32_t>(nGroups), 3);
    bw.Put(static_cast<uint32_t>(nSelectors), 15);
    uint8_t pos[6] = {0, 1, 2, 3, 4, 5};
    for (int s = 0; s < nSelectors; s++) {
        uint8_t v = selector[s];
        int j = 0;
        while (pos[j] != v) {
            j++;
        }
        for (int k = j; k > 0; k--) {
            pos[k] = pos[k - 1];
        }
        pos[0] = v;
        for (int k = 0; k < j; k++) {
            bw.Put(1, 1);
        }
        bw.Put(0, 1);
    }
    for (int t = 0; t < nGroups; t++) {
        int curr = len[t][0];
        bw.Put(static_cast<uint32_t>(curr), 5);
        for (int v = 0; v < alphaSize; v++) {
            while (curr < len[t][v]) {
                bw.Put(2, 2);
                curr++;
            }
            while (curr > len[t][v]) {
                bw.Put(3, 2);
                curr--;
            }
            bw.Put(0, 1);
        }
    }
    for (int s = 0; s < nSelectors; s++) {
        int t = selector[s];
        int gs = s * 50;
        int ge = std::min(gs + 50, nMTF);
        for (int i = gs; i < ge; i++) {
            bw.Put(code[t][mtfv[i]], len[t][mtfv[i]]);
        }
    }
}

}  // namespace

std::vector<uint8_t> Bzip2Compress(const uint8_t *data, size_t len, int level) {
    level = std::max(1, std::min(9, level));
    BitWriter bw;
    bw.Put('B', 8);
    bw.Put('Z', 8);
    bw.Put('h', 8);
    bw.Put(static_cast<uint32_t>('0' + level), 8);
    size_t blockMax = static_cast<size_t>(level) * 100000 - 19;
    uint32_t combined = 0;
    size_t i = 0;
    std::vector<uint8_t> block;
    while (i < len) {
        block.clear();
        uint32_t crc = 0xFFFFFFFFu;
        // RLE1: runs of 4..255 equal bytes become 4 bytes and a count
        while (i < len && block.size() + 5 <= blockMax) {
            uint8_t b = data[i];
            size_t run = 1;
            while (i + run < len && data[i + run] == b && run < 255) {
                run++;
            }
            for (size_t k = 0; k < run; k++) {
                crc = CrcUpdate(crc, b);
            }
            if (run >= 4) {
                block.push_back(b);
                block.push_back(b);
                block.push_back(b);
                block.push_back(b);
                block.push_back(static_cast<uint8_t>(run - 4));
            } else {
                for (size_t k = 0; k < run; k++) {
                    block.push_back(b);
                }
            }
            i += run;
        }
        crc = ~crc;
        combined = ((combined << 1) | (combined >> 31)) ^ crc;
        WriteBlock(bw, block, crc);
    }
    bw.Put(0x177245, 24);
    bw.Put(0x385090, 24);
    bw.Put(combined, 32);
    bw.Flush();
    return std::move(bw.out);
}

bool Bzip2Decompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out) {
    out.clear();
    BitReader br;
    br.d = data;
    br.len = len;
    bool any = false;
    while (br.pos + 4 <= len || br.n >= 32) {
        if (br.Get(8) != 'B' || br.Get(8) != 'Z' || br.Get(8) != 'h') {
            return any;
        }
        int level = static_cast<int>(br.Get(8)) - '0';
        if (level < 1 || level > 9) {
            return false;
        }
        size_t blockMax = static_cast<size_t>(level) * 100000;
        uint32_t combined = 0;
        while (true) {
            uint32_t m1 = br.Get(24);
            uint32_t m2 = br.Get(24);
            if (m1 == 0x177245 && m2 == 0x385090) {
                uint32_t c = br.Get(32);
                if (c != combined) {
                    return false;
                }
                br.AlignByte();
                break;
            }
            if (m1 != 0x314159 || m2 != 0x265359 || br.bad) {
                return false;
            }
            uint32_t blockCrc = br.Get(32);
            if (br.Get(1) != 0) {
                return false;  // randomized blocks (bzip2 0.9.0) are not supported
            }
            uint32_t origPtr = br.Get(24);
            uint32_t inUse16 = br.Get(16);
            uint8_t seqToUnseq[256];
            int nInUse = 0;
            for (int i = 0; i < 16; i++) {
                if (inUse16 & (1u << (15 - i))) {
                    uint32_t v = br.Get(16);
                    for (int j = 0; j < 16; j++) {
                        if (v & (1u << (15 - j))) {
                            seqToUnseq[nInUse++] = static_cast<uint8_t>(i * 16 + j);
                        }
                    }
                }
            }
            if (nInUse == 0) {
                return false;
            }
            int alphaSize = nInUse + 2;
            int nGroups = static_cast<int>(br.Get(3));
            int nSelectors = static_cast<int>(br.Get(15));
            if (nGroups < 2 || nGroups > 6 || nSelectors < 1) {
                return false;
            }
            std::vector<uint8_t> selectors(nSelectors);
            uint8_t pos[6] = {0, 1, 2, 3, 4, 5};
            for (int s = 0; s < nSelectors; s++) {
                int j = 0;
                while (br.Get(1) == 1) {
                    j++;
                    if (j >= nGroups) {
                        return false;
                    }
                }
                uint8_t v = pos[j];
                for (int k = j; k > 0; k--) {
                    pos[k] = pos[k - 1];
                }
                pos[0] = v;
                selectors[s] = v;
            }
            std::vector<std::vector<uint8_t>> lens(nGroups, std::vector<uint8_t>(alphaSize));
            for (int t = 0; t < nGroups; t++) {
                int curr = static_cast<int>(br.Get(5));
                for (int v = 0; v < alphaSize; v++) {
                    while (true) {
                        if (curr < 1 || curr > 20 || br.bad) {
                            return false;
                        }
                        if (br.Get(1) == 0) {
                            break;
                        }
                        curr += br.Get(1) == 0 ? 1 : -1;
                    }
                    lens[t][v] = static_cast<uint8_t>(curr);
                }
            }
            // canonical decoding tables
            struct Table {
                int minLen;
                int maxLen;
                int32_t limit[22];
                int32_t base[22];
                std::vector<int> perm;
            };
            std::vector<Table> tables(nGroups);
            for (int t = 0; t < nGroups; t++) {
                Table &tb = tables[t];
                tb.minLen = 32;
                tb.maxLen = 0;
                for (int v = 0; v < alphaSize; v++) {
                    tb.minLen = std::min<int>(tb.minLen, lens[t][v]);
                    tb.maxLen = std::max<int>(tb.maxLen, lens[t][v]);
                }
                for (int l = tb.minLen; l <= tb.maxLen; l++) {
                    for (int v = 0; v < alphaSize; v++) {
                        if (lens[t][v] == l) {
                            tb.perm.push_back(v);
                        }
                    }
                }
                int32_t code = 0;
                int idx = 0;
                for (int l = tb.minLen; l <= tb.maxLen; l++) {
                    int count = 0;
                    for (int v = 0; v < alphaSize; v++) {
                        if (lens[t][v] == l) {
                            count++;
                        }
                    }
                    tb.base[l] = idx - code;
                    code += count;
                    idx += count;
                    tb.limit[l] = code - 1;
                    code <<= 1;
                }
            }
            // symbols -> MTF/RLE2 decode
            std::vector<uint8_t> ll;
            ll.reserve(blockMax);
            uint8_t list[256];
            for (int i = 0; i < 256; i++) {
                list[i] = static_cast<uint8_t>(i);
            }
            int eob = nInUse + 1;
            int groupLeft = 0;
            int groupNo = -1;
            uint32_t runLen = 0;
            uint32_t runWeight = 1;
            while (true) {
                if (groupLeft == 0) {
                    groupNo++;
                    if (groupNo >= nSelectors) {
                        return false;
                    }
                    groupLeft = 50;
                }
                groupLeft--;
                Table &tb = tables[selectors[groupNo]];
                int l = tb.minLen;
                int32_t v = static_cast<int32_t>(br.Get(l));
                while (l <= tb.maxLen && v > tb.limit[l]) {
                    l++;
                    v = (v << 1) | static_cast<int32_t>(br.Get(1));
                }
                if (l > tb.maxLen || br.bad) {
                    return false;
                }
                int sym = tb.perm[tb.base[l] + v];
                if (sym == 0 || sym == 1) {
                    runLen += (sym == 0 ? 1 : 2) * runWeight;
                    runWeight <<= 1;
                    if (runLen > blockMax) {
                        return false;
                    }
                    continue;
                }
                if (runLen > 0) {
                    if (ll.size() + runLen > blockMax) {
                        return false;
                    }
                    ll.insert(ll.end(), runLen, seqToUnseq[list[0]]);
                    runLen = 0;
                    runWeight = 1;
                }
                if (sym == eob) {
                    break;
                }
                int j = sym - 1;
                uint8_t v8 = list[j];
                for (int k = j; k > 0; k--) {
                    list[k] = list[k - 1];
                }
                list[0] = v8;
                if (ll.size() >= blockMax) {
                    return false;
                }
                ll.push_back(seqToUnseq[v8]);
            }
            size_t n = ll.size();
            if (origPtr >= n) {
                return false;
            }
            // inverse BWT
            uint32_t cftab[257] = {0};
            for (uint8_t b : ll) {
                cftab[b + 1]++;
            }
            for (int i = 1; i <= 256; i++) {
                cftab[i] += cftab[i - 1];
            }
            std::vector<uint32_t> tt(n);
            for (size_t i = 0; i < n; i++) {
                tt[cftab[ll[i]]++] = static_cast<uint32_t>(i);
            }
            uint32_t tPos = tt[origPtr];
            // undo RLE1 while walking
            uint32_t crc = 0xFFFFFFFFu;
            int runCount = 0;
            int lastByte = -1;
            for (size_t k = 0; k < n; k++) {
                uint8_t ch = ll[tPos];
                tPos = tt[tPos];
                if (runCount == 4) {
                    for (int r = 0; r < ch; r++) {
                        out.push_back(static_cast<uint8_t>(lastByte));
                        crc = CrcUpdate(crc, static_cast<uint8_t>(lastByte));
                    }
                    runCount = 0;
                    lastByte = -1;
                    continue;
                }
                if (ch == lastByte) {
                    runCount++;
                } else {
                    runCount = 1;
                    lastByte = ch;
                }
                out.push_back(ch);
                crc = CrcUpdate(crc, ch);
            }
            crc = ~crc;
            if (crc != blockCrc) {
                return false;
            }
            combined = ((combined << 1) | (combined >> 31)) ^ crc;
        }
        any = true;
        if (br.pos >= len && br.n < 8) {
            break;
        }
    }
    return any;
}

}  // namespace itb
