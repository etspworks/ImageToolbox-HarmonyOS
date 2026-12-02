// Native message digests (see digests.h): MD2, MD4, SHA-512/224, SHA-512/256, Keccak / SHA3 / SHAKE, BLAKE2b,
// BLAKE2s, BLAKE3, RIPEMD-128/160/256/320, Whirlpool, Skein-256/512/1024 - written from the published specifications,
// with BouncyCastle's default output sizes for the names the Android provider lists. Tiger, DSTU 7564 (Kupyna),
// GOST R 34.11-94 (CryptoPro S-box), GOST R 34.11-2012 (Streebog) and Haraka v2 follow BouncyCastle's digests.
#include "digests.h"

#include <cstring>

namespace itb {
namespace {

inline uint32_t Rol32(uint32_t x, int n) { return (x << n) | (x >> (32 - n)); }
inline uint32_t Ror32(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }
inline uint64_t Rol64(uint64_t x, int n) { return n == 0 ? x : (x << n) | (x >> (64 - n)); }
inline uint64_t Ror64(uint64_t x, int n) { return (x >> n) | (x << (64 - n)); }

uint32_t Le32(const uint8_t *p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

uint64_t Le64(const uint8_t *p) {
    return static_cast<uint64_t>(Le32(p)) | (static_cast<uint64_t>(Le32(p + 4)) << 32);
}

uint64_t Be64(const uint8_t *p) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) {
        v = (v << 8) | p[i];
    }
    return v;
}

void PutLe32(uint8_t *p, uint32_t v) {
    for (int i = 0; i < 4; i++) {
        p[i] = static_cast<uint8_t>(v >> (8 * i));
    }
}

void PutLe64(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) {
        p[i] = static_cast<uint8_t>(v >> (8 * i));
    }
}

void PutBe64(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) {
        p[i] = static_cast<uint8_t>(v >> (56 - 8 * i));
    }
}

// a block buffer for the Merkle-Damgard digests: Block() is called for each full block
class Blocked : public Digest {
public:
    explicit Blocked(size_t blockSize) : bs_(blockSize), buf_(blockSize) {}

    void Update(const uint8_t *data, size_t len) override {
        total_ += len;
        while (len > 0) {
            size_t n = std::min(bs_ - fill_, len);
            std::memcpy(buf_.data() + fill_, data, n);
            fill_ += n;
            data += n;
            len -= n;
            if (fill_ == bs_) {
                Block(buf_.data());
                fill_ = 0;
            }
        }
    }

protected:
    virtual void Block(const uint8_t *b) = 0;
    size_t bs_;
    std::vector<uint8_t> buf_;
    size_t fill_ = 0;
    uint64_t total_ = 0;

    // 0x80, zeros, then the bit length in `lenBytes` bytes (little or big endian, the low 64 bits)
    void Pad(size_t lenBytes, bool bigEndian) {
        uint64_t bits = total_ * 8;
        uint8_t one = 0x80;
        UpdateRaw(&one, 1);
        uint8_t zero = 0;
        while (fill_ != bs_ - lenBytes) {
            UpdateRaw(&zero, 1);
        }
        std::vector<uint8_t> l(lenBytes, 0);
        if (bigEndian) {
            PutBe64(l.data() + lenBytes - 8, bits);
        } else {
            PutLe64(l.data(), bits);
        }
        UpdateRaw(l.data(), lenBytes);
    }

private:
    void UpdateRaw(const uint8_t *d, size_t n) {
        uint64_t t = total_;
        Update(d, n);
        total_ = t;
    }
};

// ------------------------------------------------------------------------------------------ MD2

const uint8_t MD2_S[256] = {
    41, 46, 67, 201, 162, 216, 124, 1, 61, 54, 84, 161, 236, 240, 6, 19, 98, 167, 5, 243, 192, 199, 115, 140, 152, 147,
    43, 217, 188, 76, 130, 202, 30, 155, 87, 60, 253, 212, 224, 22, 103, 66, 111, 24, 138, 23, 229, 18, 190, 78, 196,
    214, 218, 158, 222, 73, 160, 251, 245, 142, 187, 47, 238, 122, 169, 104, 121, 145, 21, 178, 7, 63, 148, 194, 16,
    137, 11, 34, 95, 33, 128, 127, 93, 154, 90, 144, 50, 39, 53, 62, 204, 231, 191, 247, 151, 3, 255, 25, 48, 179, 72,
    165, 181, 209, 215, 94, 146, 42, 172, 86, 170, 198, 79, 184, 56, 210, 150, 164, 125, 182, 118, 252, 107, 226, 156,
    116, 4, 241, 69, 157, 112, 89, 100, 113, 135, 32, 134, 91, 207, 101, 230, 45, 168, 2, 27, 96, 37, 173, 174, 176,
    185, 246, 28, 70, 97, 105, 52, 64, 126, 15, 85, 71, 163, 35, 221, 81, 175, 58, 195, 92, 249, 206, 186, 197, 234,
    38, 44, 83, 13, 110, 133, 40, 132, 9, 211, 223, 205, 244, 65, 129, 77, 82, 106, 220, 55, 200, 108, 193, 171, 250,
    36, 225, 123, 8, 12, 189, 177, 74, 120, 136, 149, 139, 227, 99, 232, 109, 233, 203, 213, 254, 59, 0, 29, 57, 242,
    239, 183, 14, 102, 88, 208, 228, 166, 119, 114, 248, 235, 117, 75, 10, 49, 68, 80, 180, 143, 237, 31, 26, 219, 153,
    141, 51, 159, 17, 131, 20};

class Md2 : public Digest {
public:
    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            buf_[fill_++] = data[i];
            if (fill_ == 16) {
                Block(buf_);
                fill_ = 0;
            }
        }
    }

    std::vector<uint8_t> Final() override {
        uint8_t pad = static_cast<uint8_t>(16 - fill_);
        for (size_t i = fill_; i < 16; i++) {
            buf_[i] = pad;
        }
        Block(buf_);
        uint8_t c[16];
        std::memcpy(c, checksum_, 16);
        Block(c);
        return std::vector<uint8_t>(x_, x_ + 16);
    }

private:
    void Block(const uint8_t *b) {
        uint8_t l = checksum_[15];
        for (int j = 0; j < 16; j++) {
            checksum_[j] ^= MD2_S[b[j] ^ l];
            l = checksum_[j];
        }
        for (int j = 0; j < 16; j++) {
            x_[16 + j] = b[j];
            x_[32 + j] = static_cast<uint8_t>(x_[16 + j] ^ x_[j]);
        }
        uint8_t t = 0;
        for (int j = 0; j < 18; j++) {
            for (int k = 0; k < 48; k++) {
                x_[k] ^= MD2_S[t];
                t = x_[k];
            }
            t = static_cast<uint8_t>(t + j);
        }
    }

    uint8_t x_[48] = {0};
    uint8_t checksum_[16] = {0};
    uint8_t buf_[16] = {0};
    size_t fill_ = 0;
};

// ------------------------------------------------------------------------------------------ MD4

class Md4 : public Blocked {
public:
    Md4() : Blocked(64) {}

    std::vector<uint8_t> Final() override {
        Pad(8, false);
        std::vector<uint8_t> out(16);
        for (int i = 0; i < 4; i++) {
            PutLe32(out.data() + 4 * i, h_[i]);
        }
        return out;
    }

protected:
    void Block(const uint8_t *b) override {
        uint32_t x[16];
        for (int i = 0; i < 16; i++) {
            x[i] = Le32(b + 4 * i);
        }
        uint32_t a = h_[0], bb = h_[1], c = h_[2], d = h_[3];
        auto f = [](uint32_t x1, uint32_t y, uint32_t z) { return (x1 & y) | (~x1 & z); };
        auto g = [](uint32_t x1, uint32_t y, uint32_t z) { return (x1 & y) | (x1 & z) | (y & z); };
        auto h = [](uint32_t x1, uint32_t y, uint32_t z) { return x1 ^ y ^ z; };
        const int s1[4] = {3, 7, 11, 19};
        for (int i = 0; i < 16; i++) {
            uint32_t t = Rol32(a + f(bb, c, d) + x[i], s1[i % 4]);
            a = d; d = c; c = bb; bb = t;
        }
        const int s2[4] = {3, 5, 9, 13};
        const int o2[16] = {0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15};
        for (int i = 0; i < 16; i++) {
            uint32_t t = Rol32(a + g(bb, c, d) + x[o2[i]] + 0x5A827999u, s2[i % 4]);
            a = d; d = c; c = bb; bb = t;
        }
        const int s3[4] = {3, 9, 11, 15};
        const int o3[16] = {0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15};
        for (int i = 0; i < 16; i++) {
            uint32_t t = Rol32(a + h(bb, c, d) + x[o3[i]] + 0x6ED9EBA1u, s3[i % 4]);
            a = d; d = c; c = bb; bb = t;
        }
        h_[0] += a;
        h_[1] += bb;
        h_[2] += c;
        h_[3] += d;
    }

private:
    uint32_t h_[4] = {0x67452301u, 0xEFCDAB89u, 0x98BADCFEu, 0x10325476u};
};

// ------------------------------------------------------------------------------------------ SHA-512/t

const uint64_t K512[80] = {
    0x428a2f98d728ae22ULL, 0x7137449123ef65cdULL, 0xb5c0fbcfec4d3b2fULL, 0xe9b5dba58189dbbcULL, 0x3956c25bf348b538ULL,
    0x59f111f1b605d019ULL, 0x923f82a4af194f9bULL, 0xab1c5ed5da6d8118ULL, 0xd807aa98a3030242ULL, 0x12835b0145706fbeULL,
    0x243185be4ee4b28cULL, 0x550c7dc3d5ffb4e2ULL, 0x72be5d74f27b896fULL, 0x80deb1fe3b1696b1ULL, 0x9bdc06a725c71235ULL,
    0xc19bf174cf692694ULL, 0xe49b69c19ef14ad2ULL, 0xefbe4786384f25e3ULL, 0x0fc19dc68b8cd5b5ULL, 0x240ca1cc77ac9c65ULL,
    0x2de92c6f592b0275ULL, 0x4a7484aa6ea6e483ULL, 0x5cb0a9dcbd41fbd4ULL, 0x76f988da831153b5ULL, 0x983e5152ee66dfabULL,
    0xa831c66d2db43210ULL, 0xb00327c898fb213fULL, 0xbf597fc7beef0ee4ULL, 0xc6e00bf33da88fc2ULL, 0xd5a79147930aa725ULL,
    0x06ca6351e003826fULL, 0x142929670a0e6e70ULL, 0x27b70a8546d22ffcULL, 0x2e1b21385c26c926ULL, 0x4d2c6dfc5ac42aedULL,
    0x53380d139d95b3dfULL, 0x650a73548baf63deULL, 0x766a0abb3c77b2a8ULL, 0x81c2c92e47edaee6ULL, 0x92722c851482353bULL,
    0xa2bfe8a14cf10364ULL, 0xa81a664bbc423001ULL, 0xc24b8b70d0f89791ULL, 0xc76c51a30654be30ULL, 0xd192e819d6ef5218ULL,
    0xd69906245565a910ULL, 0xf40e35855771202aULL, 0x106aa07032bbd1b8ULL, 0x19a4c116b8d2d0c8ULL, 0x1e376c085141ab53ULL,
    0x2748774cdf8eeb99ULL, 0x34b0bcb5e19b48a8ULL, 0x391c0cb3c5c95a63ULL, 0x4ed8aa4ae3418acbULL, 0x5b9cca4f7763e373ULL,
    0x682e6ff3d6b2b8a3ULL, 0x748f82ee5defb2fcULL, 0x78a5636f43172f60ULL, 0x84c87814a1f0ab72ULL, 0x8cc702081a6439ecULL,
    0x90befffa23631e28ULL, 0xa4506cebde82bde9ULL, 0xbef9a3f7b2c67915ULL, 0xc67178f2e372532bULL, 0xca273eceea26619cULL,
    0xd186b8c721c0c207ULL, 0xeada7dd6cde0eb1eULL, 0xf57d4f7fee6ed178ULL, 0x06f067aa72176fbaULL, 0x0a637dc5a2c898a6ULL,
    0x113f9804bef90daeULL, 0x1b710b35131c471bULL, 0x28db77f523047d84ULL, 0x32caab7b40c72493ULL, 0x3c9ebe0a15c9bebcULL,
    0x431d67c49c100d4cULL, 0x4cc5d4becb3e42b6ULL, 0x597f299cfc657e2aULL, 0x5fcb6fab3ad6faecULL, 0x6c44198c4a475817ULL};

const uint64_t SHA512_IV[8] = {0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL,
                               0xa54ff53a5f1d36f1ULL, 0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL,
                               0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL};

class Sha512 : public Blocked {
public:
    Sha512(const uint64_t *iv, size_t outLen) : Blocked(128), out_(outLen) { std::memcpy(h_, iv, sizeof(h_)); }

    std::vector<uint8_t> Final() override {
        Pad(16, true);
        uint8_t full[64];
        for (int i = 0; i < 8; i++) {
            PutBe64(full + 8 * i, h_[i]);
        }
        return std::vector<uint8_t>(full, full + out_);
    }

    void State(uint64_t *out) const { std::memcpy(out, h_, sizeof(h_)); }

protected:
    void Block(const uint8_t *b) override {
        uint64_t w[80];
        for (int i = 0; i < 16; i++) {
            w[i] = Be64(b + 8 * i);
        }
        for (int i = 16; i < 80; i++) {
            uint64_t s0 = Ror64(w[i - 15], 1) ^ Ror64(w[i - 15], 8) ^ (w[i - 15] >> 7);
            uint64_t s1 = Ror64(w[i - 2], 19) ^ Ror64(w[i - 2], 61) ^ (w[i - 2] >> 6);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        uint64_t a = h_[0], bb = h_[1], c = h_[2], d = h_[3], e = h_[4], f = h_[5], g = h_[6], h = h_[7];
        for (int i = 0; i < 80; i++) {
            uint64_t S1 = Ror64(e, 14) ^ Ror64(e, 18) ^ Ror64(e, 41);
            uint64_t ch = (e & f) ^ (~e & g);
            uint64_t t1 = h + S1 + ch + K512[i] + w[i];
            uint64_t S0 = Ror64(a, 28) ^ Ror64(a, 34) ^ Ror64(a, 39);
            uint64_t mj = (a & bb) ^ (a & c) ^ (bb & c);
            uint64_t t2 = S0 + mj;
            h = g; g = f; f = e; e = d + t1; d = c; c = bb; bb = a; a = t1 + t2;
        }
        h_[0] += a; h_[1] += bb; h_[2] += c; h_[3] += d; h_[4] += e; h_[5] += f; h_[6] += g; h_[7] += h;
    }

private:
    uint64_t h_[8];
    size_t out_;
};

// FIPS 180-4 5.3.6: the SHA-512/t IV = SHA-512 with IV ^ a5.. of the ASCII "SHA-512/t"
std::unique_ptr<Digest> Sha512t(int t) {
    uint64_t iv[8];
    for (int i = 0; i < 8; i++) {
        iv[i] = SHA512_IV[i] ^ 0xa5a5a5a5a5a5a5a5ULL;
    }
    Sha512 gen(iv, 64);
    std::string name = "SHA-512/" + std::to_string(t);
    gen.Update(reinterpret_cast<const uint8_t *>(name.data()), name.size());
    std::vector<uint8_t> h = gen.Final();
    uint64_t niv[8];
    for (int i = 0; i < 8; i++) {
        niv[i] = Be64(h.data() + 8 * i);
    }
    return std::make_unique<Sha512>(niv, static_cast<size_t>(t / 8));
}

// ------------------------------------------------------------------------------------------ Keccak

const uint64_t KECCAK_RC[24] = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL, 0x000000000000808bULL,
    0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL, 0x000000000000008aULL, 0x0000000000000088ULL,
    0x0000000080008009ULL, 0x000000008000000aULL, 0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL,
    0x8000000000008003ULL, 0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
    0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL};
const int KECCAK_ROT[25] = {0, 1, 62, 28, 27, 36, 44, 6, 55, 20, 3, 10, 43, 25, 39, 41, 45, 15, 21, 8, 18, 2, 61, 56, 14};

void KeccakF(uint64_t *a) {
    for (int round = 0; round < 24; round++) {
        uint64_t c[5];
        for (int x = 0; x < 5; x++) {
            c[x] = a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20];
        }
        for (int x = 0; x < 5; x++) {
            uint64_t d = c[(x + 4) % 5] ^ Rol64(c[(x + 1) % 5], 1);
            for (int y = 0; y < 25; y += 5) {
                a[y + x] ^= d;
            }
        }
        uint64_t b[25];
        for (int x = 0; x < 5; x++) {
            for (int y = 0; y < 5; y++) {
                b[y + 5 * ((2 * x + 3 * y) % 5)] = Rol64(a[x + 5 * y], KECCAK_ROT[x + 5 * y]);
            }
        }
        for (int x = 0; x < 5; x++) {
            for (int y = 0; y < 25; y += 5) {
                a[y + x] = b[y + x] ^ (~b[y + (x + 1) % 5] & b[y + (x + 2) % 5]);
            }
        }
        a[0] ^= KECCAK_RC[round];
    }
}

class Keccak : public Digest {
public:
    Keccak(size_t rate, size_t outLen, uint8_t domain) : rate_(rate), out_(outLen), domain_(domain) {}

    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            Absorb(data[i]);
        }
    }

    std::vector<uint8_t> Final() override {
        uint8_t *st = reinterpret_cast<uint8_t *>(s_);
        st[pos_] ^= domain_;
        st[rate_ - 1] ^= 0x80;
        KeccakF(s_);
        std::vector<uint8_t> out;
        size_t p = 0;
        while (out.size() < out_) {
            if (p == rate_) {
                KeccakF(s_);
                p = 0;
            }
            out.push_back(st[p++]);
        }
        return out;
    }

private:
    void Absorb(uint8_t b) {
        reinterpret_cast<uint8_t *>(s_)[pos_++] ^= b;
        if (pos_ == rate_) {
            KeccakF(s_);
            pos_ = 0;
        }
    }

    uint64_t s_[25] = {0};
    size_t rate_;
    size_t out_;
    uint8_t domain_;
    size_t pos_ = 0;
};

// ------------------------------------------------------------------------------------------ BLAKE2

const uint8_t BLAKE2_SIGMA[12][16] = {
    {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15}, {14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3},
    {11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4}, {7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8},
    {9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13}, {2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9},
    {12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11}, {13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10},
    {6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5}, {10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0},
    {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15}, {14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3}};

const uint32_t IV256[8] = {0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
                           0x510E527Fu, 0x9B05688Cu, 0x1F83D9ABu, 0x5BE0CD19u};

class Blake2b : public Digest {
public:
    explicit Blake2b(size_t outLen) : out_(outLen) {
        std::memcpy(h_, SHA512_IV, sizeof(h_));
        h_[0] ^= 0x01010000ULL ^ outLen;
    }

    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            if (fill_ == 128) {
                t_ += 128;
                Compress(false);
                fill_ = 0;
            }
            buf_[fill_++] = data[i];
        }
    }

    std::vector<uint8_t> Final() override {
        t_ += fill_;
        std::memset(buf_ + fill_, 0, 128 - fill_);
        Compress(true);
        uint8_t full[64];
        for (int i = 0; i < 8; i++) {
            PutLe64(full + 8 * i, h_[i]);
        }
        return std::vector<uint8_t>(full, full + out_);
    }

private:
    void Compress(bool last) {
        uint64_t m[16];
        for (int i = 0; i < 16; i++) {
            m[i] = Le64(buf_ + 8 * i);
        }
        uint64_t v[16];
        for (int i = 0; i < 8; i++) {
            v[i] = h_[i];
            v[i + 8] = SHA512_IV[i];
        }
        v[12] ^= t_;
        if (last) {
            v[14] = ~v[14];
        }
        auto G = [&](int a, int b, int c, int d, uint64_t x, uint64_t y) {
            v[a] = v[a] + v[b] + x;
            v[d] = Ror64(v[d] ^ v[a], 32);
            v[c] = v[c] + v[d];
            v[b] = Ror64(v[b] ^ v[c], 24);
            v[a] = v[a] + v[b] + y;
            v[d] = Ror64(v[d] ^ v[a], 16);
            v[c] = v[c] + v[d];
            v[b] = Ror64(v[b] ^ v[c], 63);
        };
        for (int r = 0; r < 12; r++) {
            const uint8_t *s = BLAKE2_SIGMA[r];
            G(0, 4, 8, 12, m[s[0]], m[s[1]]);
            G(1, 5, 9, 13, m[s[2]], m[s[3]]);
            G(2, 6, 10, 14, m[s[4]], m[s[5]]);
            G(3, 7, 11, 15, m[s[6]], m[s[7]]);
            G(0, 5, 10, 15, m[s[8]], m[s[9]]);
            G(1, 6, 11, 12, m[s[10]], m[s[11]]);
            G(2, 7, 8, 13, m[s[12]], m[s[13]]);
            G(3, 4, 9, 14, m[s[14]], m[s[15]]);
        }
        for (int i = 0; i < 8; i++) {
            h_[i] ^= v[i] ^ v[i + 8];
        }
    }

    uint64_t h_[8];
    uint8_t buf_[128] = {0};
    size_t fill_ = 0;
    uint64_t t_ = 0;
    size_t out_;
};

class Blake2s : public Digest {
public:
    explicit Blake2s(size_t outLen) : out_(outLen) {
        std::memcpy(h_, IV256, sizeof(h_));
        h_[0] ^= 0x01010000u ^ static_cast<uint32_t>(outLen);
    }

    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            if (fill_ == 64) {
                t_ += 64;
                Compress(false);
                fill_ = 0;
            }
            buf_[fill_++] = data[i];
        }
    }

    std::vector<uint8_t> Final() override {
        t_ += fill_;
        std::memset(buf_ + fill_, 0, 64 - fill_);
        Compress(true);
        uint8_t full[32];
        for (int i = 0; i < 8; i++) {
            PutLe32(full + 4 * i, h_[i]);
        }
        return std::vector<uint8_t>(full, full + out_);
    }

private:
    void Compress(bool last) {
        uint32_t m[16];
        for (int i = 0; i < 16; i++) {
            m[i] = Le32(buf_ + 4 * i);
        }
        uint32_t v[16];
        for (int i = 0; i < 8; i++) {
            v[i] = h_[i];
            v[i + 8] = IV256[i];
        }
        v[12] ^= static_cast<uint32_t>(t_);
        v[13] ^= static_cast<uint32_t>(t_ >> 32);
        if (last) {
            v[14] = ~v[14];
        }
        auto G = [&](int a, int b, int c, int d, uint32_t x, uint32_t y) {
            v[a] = v[a] + v[b] + x;
            v[d] = Ror32(v[d] ^ v[a], 16);
            v[c] = v[c] + v[d];
            v[b] = Ror32(v[b] ^ v[c], 12);
            v[a] = v[a] + v[b] + y;
            v[d] = Ror32(v[d] ^ v[a], 8);
            v[c] = v[c] + v[d];
            v[b] = Ror32(v[b] ^ v[c], 7);
        };
        for (int r = 0; r < 10; r++) {
            const uint8_t *s = BLAKE2_SIGMA[r];
            G(0, 4, 8, 12, m[s[0]], m[s[1]]);
            G(1, 5, 9, 13, m[s[2]], m[s[3]]);
            G(2, 6, 10, 14, m[s[4]], m[s[5]]);
            G(3, 7, 11, 15, m[s[6]], m[s[7]]);
            G(0, 5, 10, 15, m[s[8]], m[s[9]]);
            G(1, 6, 11, 12, m[s[10]], m[s[11]]);
            G(2, 7, 8, 13, m[s[12]], m[s[13]]);
            G(3, 4, 9, 14, m[s[14]], m[s[15]]);
        }
        for (int i = 0; i < 8; i++) {
            h_[i] ^= v[i] ^ v[i + 8];
        }
    }

    uint32_t h_[8];
    uint8_t buf_[64] = {0};
    size_t fill_ = 0;
    uint64_t t_ = 0;
    size_t out_;
};

// ------------------------------------------------------------------------------------------ BLAKE3

const int B3_PERM[16] = {2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8};
const uint32_t B3_CHUNK_START = 1, B3_CHUNK_END = 2, B3_PARENT = 4, B3_ROOT = 8;

void B3Compress(const uint32_t cv[8], const uint32_t blockWords[16], uint64_t counter, uint32_t blockLen,
                uint32_t flags, uint32_t out[16]) {
    uint32_t v[16] = {cv[0], cv[1], cv[2], cv[3], cv[4], cv[5], cv[6], cv[7], IV256[0], IV256[1], IV256[2], IV256[3],
                      static_cast<uint32_t>(counter), static_cast<uint32_t>(counter >> 32), blockLen, flags};
    uint32_t m[16];
    std::memcpy(m, blockWords, sizeof(m));
    auto G = [&](int a, int b, int c, int d, uint32_t x, uint32_t y) {
        v[a] = v[a] + v[b] + x;
        v[d] = Ror32(v[d] ^ v[a], 16);
        v[c] = v[c] + v[d];
        v[b] = Ror32(v[b] ^ v[c], 12);
        v[a] = v[a] + v[b] + y;
        v[d] = Ror32(v[d] ^ v[a], 8);
        v[c] = v[c] + v[d];
        v[b] = Ror32(v[b] ^ v[c], 7);
    };
    for (int r = 0; r < 7; r++) {
        G(0, 4, 8, 12, m[0], m[1]);
        G(1, 5, 9, 13, m[2], m[3]);
        G(2, 6, 10, 14, m[4], m[5]);
        G(3, 7, 11, 15, m[6], m[7]);
        G(0, 5, 10, 15, m[8], m[9]);
        G(1, 6, 11, 12, m[10], m[11]);
        G(2, 7, 8, 13, m[12], m[13]);
        G(3, 4, 9, 14, m[14], m[15]);
        if (r < 6) {
            uint32_t p[16];
            for (int i = 0; i < 16; i++) {
                p[i] = m[B3_PERM[i]];
            }
            std::memcpy(m, p, sizeof(m));
        }
    }
    for (int i = 0; i < 8; i++) {
        out[i] = v[i] ^ v[i + 8];
        out[i + 8] = v[i + 8] ^ cv[i];
    }
}

class Blake3 : public Digest {
public:
    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            if (chunkLen_ == 1024) {
                uint32_t cv[8];
                ChunkCv(cv, false);
                AddChunkCv(cv);
                chunkCounter_++;
                ResetChunk();
            }
            if (blockLen_ == 64) {
                CompressBlock(false);
            }
            block_[blockLen_++] = data[i];
            chunkLen_++;
        }
    }

    std::vector<uint8_t> Final() override {
        // the current chunk's output, then merged with the stacked subtrees right to left
        uint32_t words[16];
        BlockWords(words);
        uint32_t cv[8];
        std::memcpy(cv, cv_, sizeof(cv));
        uint32_t flags = chunkFlags() | B3_CHUNK_END;
        uint32_t outCv[8];
        std::memcpy(outCv, cv, sizeof(outCv));
        uint32_t outWords[16];
        std::memcpy(outWords, words, sizeof(outWords));
        uint32_t outLen = blockLen_;
        uint64_t outCounter = chunkCounter_;
        uint32_t outFlags = flags;
        for (size_t k = stack_.size(); k > 0; k--) {
            uint32_t child[16];
            B3Compress(outCv, outWords, outCounter, outLen, outFlags, child);
            uint32_t parentWords[16];
            std::memcpy(parentWords, stack_[k - 1].data(), 32);
            std::memcpy(parentWords + 8, child, 32);
            std::memcpy(outCv, IV256, 32);
            std::memcpy(outWords, parentWords, sizeof(outWords));
            outLen = 64;
            outCounter = 0;
            outFlags = B3_PARENT;
        }
        uint32_t res[16];
        B3Compress(outCv, outWords, outCounter, outLen, outFlags | B3_ROOT, res);
        std::vector<uint8_t> out(32);
        for (int i = 0; i < 8; i++) {
            PutLe32(out.data() + 4 * i, res[i]);
        }
        return out;
    }

private:
    uint32_t chunkFlags() const { return blocksCompressed_ == 0 ? B3_CHUNK_START : 0; }

    void BlockWords(uint32_t w[16]) {
        uint8_t b[64] = {0};
        std::memcpy(b, block_, blockLen_);
        for (int i = 0; i < 16; i++) {
            w[i] = Le32(b + 4 * i);
        }
    }

    void CompressBlock(bool) {
        uint32_t w[16];
        BlockWords(w);
        uint32_t out[16];
        B3Compress(cv_, w, chunkCounter_, 64, chunkFlags(), out);
        std::memcpy(cv_, out, 32);
        blocksCompressed_++;
        blockLen_ = 0;
    }

    void ChunkCv(uint32_t cv[8], bool) {
        uint32_t w[16];
        BlockWords(w);
        uint32_t out[16];
        B3Compress(cv_, w, chunkCounter_, blockLen_, chunkFlags() | B3_CHUNK_END, out);
        std::memcpy(cv, out, 32);
    }

    void ResetChunk() {
        std::memcpy(cv_, IV256, 32);
        blockLen_ = 0;
        chunkLen_ = 0;
        blocksCompressed_ = 0;
    }

    void AddChunkCv(const uint32_t cvIn[8]) {
        uint32_t cv[8];
        std::memcpy(cv, cvIn, 32);
        uint64_t total = chunkCounter_ + 1;
        while ((total & 1) == 0) {
            uint32_t w[16];
            std::memcpy(w, stack_.back().data(), 32);
            std::memcpy(w + 8, cv, 32);
            stack_.pop_back();
            uint32_t out[16];
            B3Compress(IV256, w, 0, 64, B3_PARENT, out);
            std::memcpy(cv, out, 32);
            total >>= 1;
        }
        std::vector<uint32_t> e(cv, cv + 8);
        stack_.push_back(e);
    }

    uint32_t cv_[8] = {IV256[0], IV256[1], IV256[2], IV256[3], IV256[4], IV256[5], IV256[6], IV256[7]};
    uint8_t block_[64] = {0};
    uint32_t blockLen_ = 0;
    uint32_t chunkLen_ = 0;
    uint32_t blocksCompressed_ = 0;
    uint64_t chunkCounter_ = 0;
    std::vector<std::vector<uint32_t>> stack_;
};

// ------------------------------------------------------------------------------------------ RIPEMD

const int RMD_R[80] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5,
                       2, 14, 11, 8, 3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12, 1, 9, 11, 10, 0, 8, 12, 4,
                       13, 3, 7, 15, 14, 5, 6, 2, 4, 0, 5, 9, 7, 12, 2, 10, 14, 1, 3, 8, 11, 6, 15, 13};
const int RMD_RP[80] = {5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12, 6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8,
                        12, 4, 9, 1, 2, 15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13, 8, 6, 4, 1, 3, 11, 15, 0,
                        5, 12, 2, 13, 9, 7, 10, 14, 12, 15, 10, 4, 1, 5, 8, 7, 6, 2, 13, 14, 0, 3, 9, 11};
const int RMD_S[80] = {11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8, 7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15,
                       9, 11, 7, 13, 12, 11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5, 11, 12, 14, 15, 14,
                       15, 9, 8, 9, 14, 5, 6, 8, 6, 5, 12, 9, 15, 5, 11, 6, 8, 13, 12, 5, 12, 13, 14, 11, 8, 5, 6};
const int RMD_SP[80] = {8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6, 9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12,
                        7, 6, 15, 13, 11, 9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5, 15, 5, 8, 11, 14,
                        14, 6, 14, 6, 9, 12, 9, 12, 5, 15, 8, 8, 5, 12, 9, 12, 5, 14, 6, 8, 13, 6, 5, 15, 13, 11, 11};

uint32_t RmdF(int j, uint32_t x, uint32_t y, uint32_t z) {
    switch (j / 16) {
        case 0: return x ^ y ^ z;
        case 1: return (x & y) | (~x & z);
        case 2: return (x | ~y) ^ z;
        case 3: return (x & z) | (y & ~z);
        default: return x ^ (y | ~z);
    }
}

// RIPEMD-128 / 256 (4 rounds) and -160 / 320 (5 rounds); the double-width variants keep both lines and swap a word
class Ripemd : public Blocked {
public:
    explicit Ripemd(int bits) : Blocked(64), bits_(bits) {
        const uint32_t iv[5] = {0x67452301u, 0xEFCDAB89u, 0x98BADCFEu, 0x10325476u, 0xC3D2E1F0u};
        const uint32_t iv2[5] = {0x76543210u, 0xFEDCBA98u, 0x89ABCDEFu, 0x01234567u, 0x3C2D1E0Fu};
        for (int i = 0; i < 5; i++) {
            h_[i] = iv[i];
            h_[i + 5] = iv2[i];
        }
        if (bits == 256) {
            // RIPEMD-256's second IV: 76543210 FEDCBA98 89ABCDEF 01234567
            h_[4] = iv2[0];
            h_[5] = iv2[1];
            h_[6] = iv2[2];
            h_[7] = iv2[3];
        }
    }

    std::vector<uint8_t> Final() override {
        Pad(8, false);
        int words = bits_ / 32;
        std::vector<uint8_t> out(bits_ / 8);
        for (int i = 0; i < words; i++) {
            PutLe32(out.data() + 4 * i, h_[i]);
        }
        return out;
    }

protected:
    void Block(const uint8_t *b) override {
        uint32_t x[16];
        for (int i = 0; i < 16; i++) {
            x[i] = Le32(b + 4 * i);
        }
        if (bits_ == 160 || bits_ == 320) {
            Block5(x);
        } else {
            Block4(x);
        }
    }

private:
    void Block5(const uint32_t *x) {
        const uint32_t K[5] = {0, 0x5A827999u, 0x6ED9EBA1u, 0x8F1BBCDCu, 0xA953FD4Eu};
        const uint32_t KP[5] = {0x50A28BE6u, 0x5C4DD124u, 0x6D703EF3u, 0x7A6D76E9u, 0};
        bool wide = bits_ == 320;
        uint32_t a = h_[0], b = h_[1], c = h_[2], d = h_[3], e = h_[4];
        uint32_t ap, bp, cp, dp, ep;
        if (wide) {
            ap = h_[5]; bp = h_[6]; cp = h_[7]; dp = h_[8]; ep = h_[9];
        } else {
            ap = a; bp = b; cp = c; dp = d; ep = e;
        }
        for (int j = 0; j < 80; j++) {
            uint32_t t = Rol32(a + RmdF(j, b, c, d) + x[RMD_R[j]] + K[j / 16], RMD_S[j]) + e;
            a = e; e = d; d = Rol32(c, 10); c = b; b = t;
            t = Rol32(ap + RmdF(79 - j, bp, cp, dp) + x[RMD_RP[j]] + KP[j / 16], RMD_SP[j]) + ep;
            ap = ep; ep = dp; dp = Rol32(cp, 10); cp = bp; bp = t;
            if (wide && j % 16 == 15) {
                switch (j / 16) {
                    case 0: std::swap(b, bp); break;
                    case 1: std::swap(d, dp); break;
                    case 2: std::swap(a, ap); break;
                    case 3: std::swap(c, cp); break;
                    default: std::swap(e, ep); break;
                }
            }
        }
        if (wide) {
            h_[0] += a; h_[1] += b; h_[2] += c; h_[3] += d; h_[4] += e;
            h_[5] += ap; h_[6] += bp; h_[7] += cp; h_[8] += dp; h_[9] += ep;
        } else {
            uint32_t t = h_[1] + c + dp;
            h_[1] = h_[2] + d + ep;
            h_[2] = h_[3] + e + ap;
            h_[3] = h_[4] + a + bp;
            h_[4] = h_[0] + b + cp;
            h_[0] = t;
        }
    }

    void Block4(const uint32_t *x) {
        const uint32_t K[4] = {0, 0x5A827999u, 0x6ED9EBA1u, 0x8F1BBCDCu};
        const uint32_t KP[4] = {0x50A28BE6u, 0x5C4DD124u, 0x6D703EF3u, 0};
        bool wide = bits_ == 256;
        uint32_t a = h_[0], b = h_[1], c = h_[2], d = h_[3];
        uint32_t ap, bp, cp, dp;
        if (wide) {
            ap = h_[4]; bp = h_[5]; cp = h_[6]; dp = h_[7];
        } else {
            ap = a; bp = b; cp = c; dp = d;
        }
        for (int j = 0; j < 64; j++) {
            uint32_t t = Rol32(a + RmdF(j, b, c, d) + x[RMD_R[j]] + K[j / 16], RMD_S[j]);
            a = d; d = c; c = b; b = t;
            t = Rol32(ap + RmdF(63 - j, bp, cp, dp) + x[RMD_RP[j]] + KP[j / 16], RMD_SP[j]);
            ap = dp; dp = cp; cp = bp; bp = t;
            if (wide && j % 16 == 15) {
                switch (j / 16) {
                    case 0: std::swap(a, ap); break;
                    case 1: std::swap(b, bp); break;
                    case 2: std::swap(c, cp); break;
                    default: std::swap(d, dp); break;
                }
            }
        }
        if (wide) {
            h_[0] += a; h_[1] += b; h_[2] += c; h_[3] += d;
            h_[4] += ap; h_[5] += bp; h_[6] += cp; h_[7] += dp;
        } else {
            uint32_t t = h_[1] + c + dp;
            h_[1] = h_[2] + d + ap;
            h_[2] = h_[3] + a + bp;
            h_[3] = h_[0] + b + cp;
            h_[0] = t;
        }
    }

    int bits_;
    uint32_t h_[10];
};

// ------------------------------------------------------------------------------------------ Whirlpool

struct WhirlTables {
    uint8_t sbox[256];
    uint8_t mul[256][16];

    static uint8_t GfMul(uint8_t a, uint8_t b) {
        uint16_t r = 0;
        uint16_t aa = a;
        while (b) {
            if (b & 1) {
                r ^= aa;
            }
            aa <<= 1;
            if (aa & 0x100) {
                aa ^= 0x11D;
            }
            b >>= 1;
        }
        return static_cast<uint8_t>(r);
    }

    WhirlTables() {
        const uint8_t E[16] = {0x1, 0xB, 0x9, 0xC, 0xD, 0x6, 0xF, 0x3, 0xE, 0x8, 0x7, 0x4, 0xA, 0x2, 0x5, 0x0};
        const uint8_t R[16] = {0x7, 0xC, 0xB, 0xD, 0xE, 0x4, 0x9, 0xF, 0x6, 0x3, 0x8, 0xA, 0x2, 0x5, 0x1, 0x0};
        uint8_t Ei[16];
        for (int i = 0; i < 16; i++) {
            Ei[E[i]] = static_cast<uint8_t>(i);
        }
        for (int u = 0; u < 256; u++) {
            uint8_t hi = E[u >> 4];
            uint8_t lo = Ei[u & 15];
            uint8_t r = R[hi ^ lo];
            sbox[u] = static_cast<uint8_t>((E[hi ^ r] << 4) | Ei[lo ^ r]);
        }
        for (int a = 0; a < 256; a++) {
            for (int b = 0; b < 16; b++) {
                mul[a][b] = GfMul(static_cast<uint8_t>(a), static_cast<uint8_t>(b));
            }
        }
    }
};

const WhirlTables &Whirl() {
    static WhirlTables t;
    return t;
}

void WhirlRound(uint8_t s[64], const uint8_t k[64]) {
    const WhirlTables &T = Whirl();
    const uint8_t C[8] = {1, 1, 4, 1, 8, 5, 2, 9};
    uint8_t a[64];
    for (int i = 0; i < 64; i++) {
        a[i] = T.sbox[s[i]];
    }
    uint8_t b[64];
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8; j++) {
            b[8 * i + j] = a[8 * ((i - j + 8) % 8) + j];
        }
    }
    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8; j++) {
            uint8_t v = 0;
            for (int q = 0; q < 8; q++) {
                v ^= T.mul[b[8 * i + q]][C[(j - q + 8) % 8]];
            }
            s[8 * i + j] = static_cast<uint8_t>(v ^ k[8 * i + j]);
        }
    }
}

class Whirlpool : public Blocked {
public:
    Whirlpool() : Blocked(64) {}

    std::vector<uint8_t> Final() override {
        Pad(32, true);
        return std::vector<uint8_t>(h_, h_ + 64);
    }

protected:
    void Block(const uint8_t *m) override {
        const WhirlTables &T = Whirl();
        uint8_t k[64];
        uint8_t s[64];
        std::memcpy(k, h_, 64);
        for (int i = 0; i < 64; i++) {
            s[i] = static_cast<uint8_t>(m[i] ^ k[i]);
        }
        for (int r = 1; r <= 10; r++) {
            uint8_t rc[64] = {0};
            for (int j = 0; j < 8; j++) {
                rc[j] = T.sbox[8 * (r - 1) + j];
            }
            WhirlRound(k, rc);
            WhirlRound(s, k);
        }
        for (int i = 0; i < 64; i++) {
            h_[i] ^= static_cast<uint8_t>(s[i] ^ m[i]);
        }
    }

private:
    uint8_t h_[64] = {0};
};

// ------------------------------------------------------------------------------------------ Skein

const int SK_R256[8][2] = {{14, 16}, {52, 57}, {23, 40}, {5, 37}, {25, 33}, {46, 12}, {58, 22}, {32, 32}};
const int SK_R512[8][4] = {{46, 36, 19, 37}, {33, 27, 14, 42}, {17, 49, 36, 39}, {44, 9, 54, 56},
                           {39, 30, 34, 24}, {13, 50, 10, 17}, {25, 29, 39, 43}, {8, 35, 56, 22}};
const int SK_R1024[8][8] = {{24, 13, 8, 47, 8, 17, 22, 37}, {38, 19, 10, 55, 49, 18, 23, 52},
                            {33, 4, 51, 13, 34, 41, 59, 17}, {5, 20, 48, 41, 47, 28, 16, 25},
                            {41, 9, 37, 31, 12, 47, 44, 30}, {16, 34, 56, 51, 4, 53, 42, 41},
                            {31, 44, 47, 46, 19, 42, 44, 25}, {9, 48, 35, 52, 23, 31, 37, 20}};
const int SK_P4[4] = {0, 3, 2, 1};
const int SK_P8[8] = {2, 1, 4, 7, 6, 5, 0, 3};
const int SK_P16[16] = {0, 9, 2, 13, 6, 11, 4, 15, 10, 7, 12, 3, 14, 5, 8, 1};

void Threefish(int nw, const uint64_t *key, const uint64_t tweak[2], const uint64_t *in, uint64_t *out) {
    uint64_t k[17];
    uint64_t parity = 0x1BD11BDAA9FC1A22ULL;
    for (int i = 0; i < nw; i++) {
        k[i] = key[i];
        parity ^= key[i];
    }
    k[nw] = parity;
    uint64_t t[3] = {tweak[0], tweak[1], tweak[0] ^ tweak[1]};
    int rounds = nw == 16 ? 80 : 72;
    const int *perm = nw == 4 ? SK_P4 : (nw == 8 ? SK_P8 : SK_P16);
    uint64_t v[16];
    for (int i = 0; i < nw; i++) {
        v[i] = in[i];
    }
    auto inject = [&](int s) {
        for (int i = 0; i < nw; i++) {
            v[i] += k[(s + i) % (nw + 1)];
        }
        v[nw - 3] += t[s % 3];
        v[nw - 2] += t[(s + 1) % 3];
        v[nw - 1] += static_cast<uint64_t>(s);
    };
    for (int d = 0; d < rounds; d++) {
        if (d % 4 == 0) {
            inject(d / 4);
        }
        for (int j = 0; j < nw / 2; j++) {
            int r = nw == 4 ? SK_R256[d % 8][j] : (nw == 8 ? SK_R512[d % 8][j] : SK_R1024[d % 8][j]);
            uint64_t x0 = v[2 * j];
            uint64_t x1 = v[2 * j + 1];
            uint64_t y0 = x0 + x1;
            uint64_t y1 = Rol64(x1, r) ^ y0;
            v[2 * j] = y0;
            v[2 * j + 1] = y1;
        }
        uint64_t p[16];
        for (int i = 0; i < nw; i++) {
            p[i] = v[perm[i]];
        }
        for (int i = 0; i < nw; i++) {
            v[i] = p[i];
        }
    }
    inject(rounds / 4);
    for (int i = 0; i < nw; i++) {
        out[i] = v[i];
    }
}

class Skein : public Digest {
public:
    Skein(int stateBits, int outBits) : nw_(stateBits / 64), bb_(stateBits / 8), outBits_(outBits) {
        // the configuration UBI: schema "SHA3", version 1, the output length in bits
        uint8_t cfg[128] = {0};
        cfg[0] = 'S';
        cfg[1] = 'H';
        cfg[2] = 'A';
        cfg[3] = '3';
        cfg[4] = 1;
        PutLe64(cfg + 8, static_cast<uint64_t>(outBits));
        std::memset(g_, 0, sizeof(g_));
        UbiBlock(cfg, 32, true, true, 4);
        pos_ = 0;
        first_ = true;
    }

    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            if (fill_ == bb_) {
                pos_ += bb_;
                ProcessBlock(buf_, bb_, first_, false, 48);
                first_ = false;
                fill_ = 0;
            }
            buf_[fill_++] = data[i];
        }
    }

    std::vector<uint8_t> Final() override {
        pos_ += fill_;
        std::memset(buf_ + fill_, 0, bb_ - fill_);
        ProcessBlock(buf_, bb_, first_, true, 48);
        // output UBI: counter blocks until enough bytes
        std::vector<uint8_t> out;
        size_t need = static_cast<size_t>(outBits_ + 7) / 8;
        uint64_t saved[16];
        std::memcpy(saved, g_, sizeof(saved));
        for (uint64_t ctr = 0; out.size() < need; ctr++) {
            std::memcpy(g_, saved, sizeof(saved));
            uint8_t blk[128] = {0};
            PutLe64(blk, ctr);
            pos_ = 8;
            ProcessBlock(blk, bb_, true, true, 63);
            for (int i = 0; i < nw_ && out.size() < need; i++) {
                uint8_t w[8];
                PutLe64(w, g_[i]);
                for (int b = 0; b < 8 && out.size() < need; b++) {
                    out.push_back(w[b]);
                }
            }
        }
        return out;
    }

private:
    void UbiBlock(const uint8_t *data, size_t len, bool first, bool final, int type) {
        uint8_t blk[128] = {0};
        std::memcpy(blk, data, len);
        pos_ = len;
        ProcessBlock(blk, bb_, first, final, type);
    }

    void ProcessBlock(const uint8_t *blk, size_t, bool first, bool final, int type) {
        uint64_t m[16];
        for (int i = 0; i < nw_; i++) {
            m[i] = Le64(blk + 8 * i);
        }
        uint64_t tweak[2];
        tweak[0] = pos_;
        tweak[1] = (static_cast<uint64_t>(type) << 56) | (first ? (1ULL << 62) : 0) | (final ? (1ULL << 63) : 0);
        uint64_t out[16];
        Threefish(nw_, g_, tweak, m, out);
        for (int i = 0; i < nw_; i++) {
            g_[i] = out[i] ^ m[i];
        }
    }

    int nw_;
    size_t bb_;
    int outBits_;
    uint64_t g_[16];
    uint8_t buf_[128] = {0};
    size_t fill_ = 0;
    uint64_t pos_ = 0;
    bool first_ = true;
};

// ------------------------------------------------------------------------------------------ SHA-1 / interleave

class Sha1 : public Blocked {
public:
    Sha1() : Blocked(64) {}

    std::vector<uint8_t> Final() override {
        Pad(8, true);
        std::vector<uint8_t> out(20);
        for (int i = 0; i < 5; i++) {
            for (int b = 0; b < 4; b++) {
                out[4 * i + b] = static_cast<uint8_t>(h_[i] >> (24 - 8 * b));
            }
        }
        return out;
    }

protected:
    void Block(const uint8_t *p) override {
        uint32_t w[80];
        for (int i = 0; i < 16; i++) {
            w[i] = (static_cast<uint32_t>(p[4 * i]) << 24) | (static_cast<uint32_t>(p[4 * i + 1]) << 16) |
                   (static_cast<uint32_t>(p[4 * i + 2]) << 8) | p[4 * i + 3];
        }
        for (int i = 16; i < 80; i++) {
            w[i] = Rol32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        uint32_t a = h_[0], b = h_[1], c = h_[2], d = h_[3], e = h_[4];
        for (int i = 0; i < 80; i++) {
            uint32_t f, k;
            if (i < 20) {
                f = (b & c) | (~b & d);
                k = 0x5A827999u;
            } else if (i < 40) {
                f = b ^ c ^ d;
                k = 0x6ED9EBA1u;
            } else if (i < 60) {
                f = (b & c) | (b & d) | (c & d);
                k = 0x8F1BBCDCu;
            } else {
                f = b ^ c ^ d;
                k = 0xCA62C1D6u;
            }
            uint32_t t = Rol32(a, 5) + f + e + k + w[i];
            e = d; d = c; c = Rol32(b, 30); b = a; a = t;
        }
        h_[0] += a; h_[1] += b; h_[2] += c; h_[3] += d; h_[4] += e;
    }

private:
    uint32_t h_[5] = {0x67452301u, 0xEFCDAB89u, 0x98BADCFEu, 0x10325476u, 0xC3D2E1F0u};
};

// RFC 2945 SHA_Interleave: leading zero bytes dropped, an odd length drops the first byte, then SHA-1 of the even
// and of the odd bytes, interleaved (40 bytes)
class Sha1Interleave : public Digest {
public:
    void Update(const uint8_t *data, size_t len) override { buf_.insert(buf_.end(), data, data + len); }

    std::vector<uint8_t> Final() override {
        size_t start = 0;
        while (start < buf_.size() && buf_[start] == 0) {
            start++;
        }
        if ((buf_.size() - start) % 2 == 1) {
            start++;
        }
        Sha1 e;
        Sha1 f;
        for (size_t i = start; i + 1 < buf_.size() + 1 && i < buf_.size(); i += 2) {
            e.Update(&buf_[i], 1);
            if (i + 1 < buf_.size()) {
                f.Update(&buf_[i + 1], 1);
            }
        }
        std::vector<uint8_t> g = e.Final();
        std::vector<uint8_t> h = f.Final();
        std::vector<uint8_t> out(40);
        for (int i = 0; i < 20; i++) {
            out[2 * i] = g[i];
            out[2 * i + 1] = h[i];
        }
        return out;
    }

private:
    std::vector<uint8_t> buf_;
};

// ------------------------------------------------------------------------------------------ cSHAKE family

std::vector<uint8_t> LeftEncode(uint64_t x) {
    std::vector<uint8_t> v;
    do {
        v.insert(v.begin(), static_cast<uint8_t>(x & 0xFF));
        x >>= 8;
    } while (x != 0);
    v.insert(v.begin(), static_cast<uint8_t>(v.size()));
    return v;
}

std::vector<uint8_t> RightEncode(uint64_t x) {
    std::vector<uint8_t> v;
    do {
        v.insert(v.begin(), static_cast<uint8_t>(x & 0xFF));
        x >>= 8;
    } while (x != 0);
    v.push_back(static_cast<uint8_t>(v.size()));
    return v;
}

std::vector<uint8_t> EncodeString(const uint8_t *s, size_t len) {
    std::vector<uint8_t> v = LeftEncode(static_cast<uint64_t>(len) * 8);
    v.insert(v.end(), s, s + len);
    return v;
}

// cSHAKE (SP 800-185) with function name N and customization S; plain SHAKE when both are empty
std::unique_ptr<Keccak> CShake(int security, const std::string &n, const std::string &s, size_t outLen) {
    size_t rate = security == 128 ? 168 : 136;
    if (n.empty() && s.empty()) {
        return std::make_unique<Keccak>(rate, outLen, 0x1F);
    }
    auto k = std::make_unique<Keccak>(rate, outLen, 0x04);
    std::vector<uint8_t> pre = LeftEncode(rate);
    std::vector<uint8_t> en = EncodeString(reinterpret_cast<const uint8_t *>(n.data()), n.size());
    std::vector<uint8_t> es = EncodeString(reinterpret_cast<const uint8_t *>(s.data()), s.size());
    pre.insert(pre.end(), en.begin(), en.end());
    pre.insert(pre.end(), es.begin(), es.end());
    while (pre.size() % rate != 0) {
        pre.push_back(0);
    }
    k->Update(pre.data(), pre.size());
    return k;
}

// TupleHash: every update is one tuple element (BouncyCastle's TupleHash.update encodes each call)
class TupleHash : public Digest {
public:
    TupleHash(int security, size_t outLen) : out_(outLen), k_(CShake(security, "TupleHash", "", outLen)) {}

    // the source feeds the digest in 1024-byte reads (ChecksumUtils.updateDigest), each one tuple element
    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            buf_.push_back(data[i]);
            if (buf_.size() == 1024) {
                Element();
            }
        }
    }

    std::vector<uint8_t> Final() override {
        if (!buf_.empty()) {
            Element();
        }
        std::vector<uint8_t> r = RightEncode(static_cast<uint64_t>(out_) * 8);
        k_->Update(r.data(), r.size());
        return k_->Final();
    }

private:
    void Element() {
        std::vector<uint8_t> e = EncodeString(buf_.data(), buf_.size());
        k_->Update(e.data(), e.size());
        buf_.clear();
    }

    size_t out_;
    std::unique_ptr<Keccak> k_;
    std::vector<uint8_t> buf_;
};

// ParallelHash with block size `block` bytes
class ParallelHash : public Digest {
public:
    ParallelHash(int security, size_t outLen, size_t block)
        : security_(security), out_(outLen), block_(block), k_(CShake(security, "ParallelHash", "", outLen)) {
        std::vector<uint8_t> b = LeftEncode(block);
        k_->Update(b.data(), b.size());
    }

    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            buf_.push_back(data[i]);
            if (buf_.size() == block_) {
                Flush();
            }
        }
    }

    std::vector<uint8_t> Final() override {
        if (!buf_.empty()) {
            Flush();
        }
        std::vector<uint8_t> r = RightEncode(count_);
        k_->Update(r.data(), r.size());
        std::vector<uint8_t> l = RightEncode(static_cast<uint64_t>(out_) * 8);
        k_->Update(l.data(), l.size());
        return k_->Final();
    }

private:
    void Flush() {
        auto inner = CShake(security_, "", "", security_ == 128 ? 32 : 64);
        inner->Update(buf_.data(), buf_.size());
        std::vector<uint8_t> z = inner->Final();
        k_->Update(z.data(), z.size());
        buf_.clear();
        count_++;
    }

    int security_;
    size_t out_;
    size_t block_;
    std::unique_ptr<Keccak> k_;
    std::vector<uint8_t> buf_;
    uint64_t count_ = 0;
};

// ------------------------------------------------------------------------------------------ tables
// Tiger S-boxes, DSTU 7564 S-boxes, Streebog round constants and LPS tables, Haraka v2 round constants, the AES
// S-box and the GOST 28147-89 "D-A" S-box, as in BouncyCastle (TigerDigest, DSTU7564Digest, GOST3411_2012Digest,
// HarakaBase, GOST28147Engine)

const uint64_t TIGER_T[4][256] = {
    {
        0x02AAB17CF7E90C5EULL, 0xAC424B03E243A8ECULL, 0x72CD5BE30DD5FCD3ULL, 0x6D019B93F6F97F3AULL,
        0xCD9978FFD21F9193ULL, 0x7573A1C9708029E2ULL, 0xB164326B922A83C3ULL, 0x46883EEE04915870ULL,
        0xEAACE3057103ECE6ULL, 0xC54169B808A3535CULL, 0x4CE754918DDEC47CULL, 0x0AA2F4DFDC0DF40CULL,
        0x10B76F18A74DBEFAULL, 0xC6CCB6235AD1AB6AULL, 0x13726121572FE2FFULL, 0x1A488C6F199D921EULL,
        0x4BC9F9F4DA0007CAULL, 0x26F5E6F6E85241C7ULL, 0x859079DBEA5947B6ULL, 0x4F1885C5C99E8C92ULL,
        0xD78E761EA96F864BULL, 0x8E36428C52B5C17DULL, 0x69CF6827373063C1ULL, 0xB607C93D9BB4C56EULL,
        0x7D820E760E76B5EAULL, 0x645C9CC6F07FDC42ULL, 0xBF38A078243342E0ULL, 0x5F6B343C9D2E7D04ULL,
        0xF2C28AEB600B0EC6ULL, 0x6C0ED85F7254BCACULL, 0x71592281A4DB4FE5ULL, 0x1967FA69CE0FED9FULL,
        0xFD5293F8B96545DBULL, 0xC879E9D7F2A7600BULL, 0x860248920193194EULL, 0xA4F9533B2D9CC0B3ULL,
        0x9053836C15957613ULL, 0xDB6DCF8AFC357BF1ULL, 0x18BEEA7A7A370F57ULL, 0x037117CA50B99066ULL,
        0x6AB30A9774424A35ULL, 0xF4E92F02E325249BULL, 0x7739DB07061CCAE1ULL, 0xD8F3B49CECA42A05ULL,
        0xBD56BE3F51382F73ULL, 0x45FAED5843B0BB28ULL, 0x1C813D5C11BF1F83ULL, 0x8AF0E4B6D75FA169ULL,
        0x33EE18A487AD9999ULL, 0x3C26E8EAB1C94410ULL, 0xB510102BC0A822F9ULL, 0x141EEF310CE6123BULL,
        0xFC65B90059DDB154ULL, 0xE0158640C5E0E607ULL, 0x884E079826C3A3CFULL, 0x930D0D9523C535FDULL,
        0x35638D754E9A2B00ULL, 0x4085FCCF40469DD5ULL, 0xC4B17AD28BE23A4CULL, 0xCAB2F0FC6A3E6A2EULL,
        0x2860971A6B943FCDULL, 0x3DDE6EE212E30446ULL, 0x6222F32AE01765AEULL, 0x5D550BB5478308FEULL,
        0xA9EFA98DA0EDA22AULL, 0xC351A71686C40DA7ULL, 0x1105586D9C867C84ULL, 0xDCFFEE85FDA22853ULL,
        0xCCFBD0262C5EEF76ULL, 0xBAF294CB8990D201ULL, 0xE69464F52AFAD975ULL, 0x94B013AFDF133E14ULL,
        0x06A7D1A32823C958ULL, 0x6F95FE5130F61119ULL, 0xD92AB34E462C06C0ULL, 0xED7BDE33887C71D2ULL,
        0x79746D6E6518393EULL, 0x5BA419385D713329ULL, 0x7C1BA6B948A97564ULL, 0x31987C197BFDAC67ULL,
        0xDE6C23C44B053D02ULL, 0x581C49FED002D64DULL, 0xDD474D6338261571ULL, 0xAA4546C3E473D062ULL,
        0x928FCE349455F860ULL, 0x48161BBACAAB94D9ULL, 0x63912430770E6F68ULL, 0x6EC8A5E602C6641CULL,
        0x87282515337DDD2BULL, 0x2CDA6B42034B701BULL, 0xB03D37C181CB096DULL, 0xE108438266C71C6FULL,
        0x2B3180C7EB51B255ULL, 0xDF92B82F96C08BBCULL, 0x5C68C8C0A632F3BAULL, 0x5504CC861C3D0556ULL,
        0xABBFA4E55FB26B8FULL, 0x41848B0AB3BACEB4ULL, 0xB334A273AA445D32ULL, 0xBCA696F0A85AD881ULL,
        0x24F6EC65B528D56CULL, 0x0CE1512E90F4524AULL, 0x4E9DD79D5506D35AULL, 0x258905FAC6CE9779ULL,
        0x2019295B3E109B33ULL, 0xF8A9478B73A054CCULL, 0x2924F2F934417EB0ULL, 0x3993357D536D1BC4ULL,
        0x38A81AC21DB6FF8BULL, 0x47C4FBF17D6016BFULL, 0x1E0FAADD7667E3F5ULL, 0x7ABCFF62938BEB96ULL,
        0xA78DAD948FC179C9ULL, 0x8F1F98B72911E50DULL, 0x61E48EAE27121A91ULL, 0x4D62F7AD31859808ULL,
        0xECEBA345EF5CEAEBULL, 0xF5CEB25EBC9684CEULL, 0xF633E20CB7F76221ULL, 0xA32CDF06AB8293E4ULL,
        0x985A202CA5EE2CA4ULL, 0xCF0B8447CC8A8FB1ULL, 0x9F765244979859A3ULL, 0xA8D516B1A1240017ULL,
        0x0BD7BA3EBB5DC726ULL, 0xE54BCA55B86ADB39ULL, 0x1D7A3AFD6C478063ULL, 0x519EC608E7669EDDULL,
        0x0E5715A2D149AA23ULL, 0x177D4571848FF194ULL, 0xEEB55F3241014C22ULL, 0x0F5E5CA13A6E2EC2ULL,
        0x8029927B75F5C361ULL, 0xAD139FABC3D6E436ULL, 0x0D5DF1A94CCF402FULL, 0x3E8BD948BEA5DFC8ULL,
        0xA5A0D357BD3FF77EULL, 0xA2D12E251F74F645ULL, 0x66FD9E525E81A082ULL, 0x2E0C90CE7F687A49ULL,
        0xC2E8BCBEBA973BC5ULL, 0x000001BCE509745FULL, 0x423777BBE6DAB3D6ULL, 0xD1661C7EAEF06EB5ULL,
        0xA1781F354DAACFD8ULL, 0x2D11284A2B16AFFCULL, 0xF1FC4F67FA891D1FULL, 0x73ECC25DCB920ADAULL,
        0xAE610C22C2A12651ULL, 0x96E0A810D356B78AULL, 0x5A9A381F2FE7870FULL, 0xD5AD62EDE94E5530ULL,
        0xD225E5E8368D1427ULL, 0x65977B70C7AF4631ULL, 0x99F889B2DE39D74FULL, 0x233F30BF54E1D143ULL,
        0x9A9675D3D9A63C97ULL, 0x5470554FF334F9A8ULL, 0x166ACB744A4F5688ULL, 0x70C74CAAB2E4AEADULL,
        0xF0D091646F294D12ULL, 0x57B82A89684031D1ULL, 0xEFD95A5A61BE0B6BULL, 0x2FBD12E969F2F29AULL,
        0x9BD37013FEFF9FE8ULL, 0x3F9B0404D6085A06ULL, 0x4940C1F3166CFE15ULL, 0x09542C4DCDF3DEFBULL,
        0xB4C5218385CD5CE3ULL, 0xC935B7DC4462A641ULL, 0x3417F8A68ED3B63FULL, 0xB80959295B215B40ULL,
        0xF99CDAEF3B8C8572ULL, 0x018C0614F8FCB95DULL, 0x1B14ACCD1A3ACDF3ULL, 0x84D471F200BB732DULL,
        0xC1A3110E95E8DA16ULL, 0x430A7220BF1A82B8ULL, 0xB77E090D39DF210EULL, 0x5EF4BD9F3CD05E9DULL,
        0x9D4FF6DA7E57A444ULL, 0xDA1D60E183D4A5F8ULL, 0xB287C38417998E47ULL, 0xFE3EDC121BB31886ULL,
        0xC7FE3CCC980CCBEFULL, 0xE46FB590189BFD03ULL, 0x3732FD469A4C57DCULL, 0x7EF700A07CF1AD65ULL,
        0x59C64468A31D8859ULL, 0x762FB0B4D45B61F6ULL, 0x155BAED099047718ULL, 0x68755E4C3D50BAA6ULL,
        0xE9214E7F22D8B4DFULL, 0x2ADDBF532EAC95F4ULL, 0x32AE3909B4BD0109ULL, 0x834DF537B08E3450ULL,
        0xFA209DA84220728DULL, 0x9E691D9B9EFE23F7ULL, 0x0446D288C4AE8D7FULL, 0x7B4CC524E169785BULL,
        0x21D87F0135CA1385ULL, 0xCEBB400F137B8AA5ULL, 0x272E2B66580796BEULL, 0x3612264125C2B0DEULL,
        0x057702BDAD1EFBB2ULL, 0xD4BABB8EACF84BE9ULL, 0x91583139641BC67BULL, 0x8BDC2DE08036E024ULL,
        0x603C8156F49F68EDULL, 0xF7D236F7DBEF5111ULL, 0x9727C4598AD21E80ULL, 0xA08A0896670A5FD7ULL,
        0xCB4A8F4309EBA9CBULL, 0x81AF564B0F7036A1ULL, 0xC0B99AA778199ABDULL, 0x959F1EC83FC8E952ULL,
        0x8C505077794A81B9ULL, 0x3ACAAF8F056338F0ULL, 0x07B43F50627A6778ULL, 0x4A44AB49F5ECCC77ULL,
        0x3BC3D6E4B679EE98ULL, 0x9CC0D4D1CF14108CULL, 0x4406C00B206BC8A0ULL, 0x82A18854C8D72D89ULL,
        0x67E366B35C3C432CULL, 0xB923DD61102B37F2ULL, 0x56AB2779D884271DULL, 0xBE83E1B0FF1525AFULL,
        0xFB7C65D4217E49A9ULL, 0x6BDBE0E76D48E7D4ULL, 0x08DF828745D9179EULL, 0x22EA6A9ADD53BD34ULL,
        0xE36E141C5622200AULL, 0x7F805D1B8CB750EEULL, 0xAFE5C7A59F58E837ULL, 0xE27F996A4FB1C23CULL,
        0xD3867DFB0775F0D0ULL, 0xD0E673DE6E88891AULL, 0x123AEB9EAFB86C25ULL, 0x30F1D5D5C145B895ULL,
        0xBB434A2DEE7269E7ULL, 0x78CB67ECF931FA38ULL, 0xF33B0372323BBF9CULL, 0x52D66336FB279C74ULL,
        0x505F33AC0AFB4EAAULL, 0xE8A5CD99A2CCE187ULL, 0x534974801E2D30BBULL, 0x8D2D5711D5876D90ULL,
        0x1F1A412891BC038EULL, 0xD6E2E71D82E56648ULL, 0x74036C3A497732B7ULL, 0x89B67ED96361F5ABULL,
        0xFFED95D8F1EA02A2ULL, 0xE72B3BD61464D43DULL, 0xA6300F170BDC4820ULL, 0xEBC18760ED78A77AULL,
    },
    {
        0xE6A6BE5A05A12138ULL, 0xB5A122A5B4F87C98ULL, 0x563C6089140B6990ULL, 0x4C46CB2E391F5DD5ULL,
        0xD932ADDBC9B79434ULL, 0x08EA70E42015AFF5ULL, 0xD765A6673E478CF1ULL, 0xC4FB757EAB278D99ULL,
        0xDF11C6862D6E0692ULL, 0xDDEB84F10D7F3B16ULL, 0x6F2EF604A665EA04ULL, 0x4A8E0F0FF0E0DFB3ULL,
        0xA5EDEEF83DBCBA51ULL, 0xFC4F0A2A0EA4371EULL, 0xE83E1DA85CB38429ULL, 0xDC8FF882BA1B1CE2ULL,
        0xCD45505E8353E80DULL, 0x18D19A00D4DB0717ULL, 0x34A0CFEDA5F38101ULL, 0x0BE77E518887CAF2ULL,
        0x1E341438B3C45136ULL, 0xE05797F49089CCF9ULL, 0xFFD23F9DF2591D14ULL, 0x543DDA228595C5CDULL,
        0x661F81FD99052A33ULL, 0x8736E641DB0F7B76ULL, 0x15227725418E5307ULL, 0xE25F7F46162EB2FAULL,
        0x48A8B2126C13D9FEULL, 0xAFDC541792E76EEAULL, 0x03D912BFC6D1898FULL, 0x31B1AAFA1B83F51BULL,
        0xF1AC2796E42AB7D9ULL, 0x40A3A7D7FCD2EBACULL, 0x1056136D0AFBBCC5ULL, 0x7889E1DD9A6D0C85ULL,
        0xD33525782A7974AAULL, 0xA7E25D09078AC09BULL, 0xBD4138B3EAC6EDD0ULL, 0x920ABFBE71EB9E70ULL,
        0xA2A5D0F54FC2625CULL, 0xC054E36B0B1290A3ULL, 0xF6DD59FF62FE932BULL, 0x3537354511A8AC7DULL,
        0xCA845E9172FADCD4ULL, 0x84F82B60329D20DCULL, 0x79C62CE1CD672F18ULL, 0x8B09A2ADD124642CULL,
        0xD0C1E96A19D9E726ULL, 0x5A786A9B4BA9500CULL, 0x0E020336634C43F3ULL, 0xC17B474AEB66D822ULL,
        0x6A731AE3EC9BAAC2ULL, 0x8226667AE0840258ULL, 0x67D4567691CAECA5ULL, 0x1D94155C4875ADB5ULL,
        0x6D00FD985B813FDFULL, 0x51286EFCB774CD06ULL, 0x5E8834471FA744AFULL, 0xF72CA0AEE761AE2EULL,
        0xBE40E4CDAEE8E09AULL, 0xE9970BBB5118F665ULL, 0x726E4BEB33DF1964ULL, 0x703B000729199762ULL,
        0x4631D816F5EF30A7ULL, 0xB880B5B51504A6BEULL, 0x641793C37ED84B6CULL, 0x7B21ED77F6E97D96ULL,
        0x776306312EF96B73ULL, 0xAE528948E86FF3F4ULL, 0x53DBD7F286A3F8F8ULL, 0x16CADCE74CFC1063ULL,
        0x005C19BDFA52C6DDULL, 0x68868F5D64D46AD3ULL, 0x3A9D512CCF1E186AULL, 0x367E62C2385660AEULL,
        0xE359E7EA77DCB1D7ULL, 0x526C0773749ABE6EULL, 0x735AE5F9D09F734BULL, 0x493FC7CC8A558BA8ULL,
        0xB0B9C1533041AB45ULL, 0x321958BA470A59BDULL, 0x852DB00B5F46C393ULL, 0x91209B2BD336B0E5ULL,
        0x6E604F7D659EF19FULL, 0xB99A8AE2782CCB24ULL, 0xCCF52AB6C814C4C7ULL, 0x4727D9AFBE11727BULL,
        0x7E950D0C0121B34DULL, 0x756F435670AD471FULL, 0xF5ADD442615A6849ULL, 0x4E87E09980B9957AULL,
        0x2ACFA1DF50AEE355ULL, 0xD898263AFD2FD556ULL, 0xC8F4924DD80C8FD6ULL, 0xCF99CA3D754A173AULL,
        0xFE477BACAF91BF3CULL, 0xED5371F6D690C12DULL, 0x831A5C285E687094ULL, 0xC5D3C90A3708A0A4ULL,
        0x0F7F903717D06580ULL, 0x19F9BB13B8FDF27FULL, 0xB1BD6F1B4D502843ULL, 0x1C761BA38FFF4012ULL,
        0x0D1530C4E2E21F3BULL, 0x8943CE69A7372C8AULL, 0xE5184E11FEB5CE66ULL, 0x618BDB80BD736621ULL,
        0x7D29BAD68B574D0BULL, 0x81BB613E25E6FE5BULL, 0x071C9C10BC07913FULL, 0xC7BEEB7909AC2D97ULL,
        0xC3E58D353BC5D757ULL, 0xEB017892F38F61E8ULL, 0xD4EFFB9C9B1CC21AULL, 0x99727D26F494F7ABULL,
        0xA3E063A2956B3E03ULL, 0x9D4A8B9A4AA09C30ULL, 0x3F6AB7D500090FB4ULL, 0x9CC0F2A057268AC0ULL,
        0x3DEE9D2DEDBF42D1ULL, 0x330F49C87960A972ULL, 0xC6B2720287421B41ULL, 0x0AC59EC07C00369CULL,
        0xEF4EAC49CB353425ULL, 0xF450244EEF0129D8ULL, 0x8ACC46E5CAF4DEB6ULL, 0x2FFEAB63989263F7ULL,
        0x8F7CB9FE5D7A4578ULL, 0x5BD8F7644E634635ULL, 0x427A7315BF2DC900ULL, 0x17D0C4AA2125261CULL,
        0x3992486C93518E50ULL, 0xB4CBFEE0A2D7D4C3ULL, 0x7C75D6202C5DDD8DULL, 0xDBC295D8E35B6C61ULL,
        0x60B369D302032B19ULL, 0xCE42685FDCE44132ULL, 0x06F3DDB9DDF65610ULL, 0x8EA4D21DB5E148F0ULL,
        0x20B0FCE62FCD496FULL, 0x2C1B912358B0EE31ULL, 0xB28317B818F5A308ULL, 0xA89C1E189CA6D2CFULL,
        0x0C6B18576AAADBC8ULL, 0xB65DEAA91299FAE3ULL, 0xFB2B794B7F1027E7ULL, 0x04E4317F443B5BEBULL,
        0x4B852D325939D0A6ULL, 0xD5AE6BEEFB207FFCULL, 0x309682B281C7D374ULL, 0xBAE309A194C3B475ULL,
        0x8CC3F97B13B49F05ULL, 0x98A9422FF8293967ULL, 0x244B16B01076FF7CULL, 0xF8BF571C663D67EEULL,
        0x1F0D6758EEE30DA1ULL, 0xC9B611D97ADEB9B7ULL, 0xB7AFD5887B6C57A2ULL, 0x6290AE846B984FE1ULL,
        0x94DF4CDEACC1A5FDULL, 0x058A5BD1C5483AFFULL, 0x63166CC142BA3C37ULL, 0x8DB8526EB2F76F40ULL,
        0xE10880036F0D6D4EULL, 0x9E0523C9971D311DULL, 0x45EC2824CC7CD691ULL, 0x575B8359E62382C9ULL,
        0xFA9E400DC4889995ULL, 0xD1823ECB45721568ULL, 0xDAFD983B8206082FULL, 0xAA7D29082386A8CBULL,
        0x269FCD4403B87588ULL, 0x1B91F5F728BDD1E0ULL, 0xE4669F39040201F6ULL, 0x7A1D7C218CF04ADEULL,
        0x65623C29D79CE5CEULL, 0x2368449096C00BB1ULL, 0xAB9BF1879DA503BAULL, 0xBC23ECB1A458058EULL,
        0x9A58DF01BB401ECCULL, 0xA070E868A85F143DULL, 0x4FF188307DF2239EULL, 0x14D565B41A641183ULL,
        0xEE13337452701602ULL, 0x950E3DCF3F285E09ULL, 0x59930254B9C80953ULL, 0x3BF299408930DA6DULL,
        0xA955943F53691387ULL, 0xA15EDECAA9CB8784ULL, 0x29142127352BE9A0ULL, 0x76F0371FFF4E7AFBULL,
        0x0239F450274F2228ULL, 0xBB073AF01D5E868BULL, 0xBFC80571C10E96C1ULL, 0xD267088568222E23ULL,
        0x9671A3D48E80B5B0ULL, 0x55B5D38AE193BB81ULL, 0x693AE2D0A18B04B8ULL, 0x5C48B4ECADD5335FULL,
        0xFD743B194916A1CAULL, 0x2577018134BE98C4ULL, 0xE77987E83C54A4ADULL, 0x28E11014DA33E1B9ULL,
        0x270CC59E226AA213ULL, 0x71495F756D1A5F60ULL, 0x9BE853FB60AFEF77ULL, 0xADC786A7F7443DBFULL,
        0x0904456173B29A82ULL, 0x58BC7A66C232BD5EULL, 0xF306558C673AC8B2ULL, 0x41F639C6B6C9772AULL,
        0x216DEFE99FDA35DAULL, 0x11640CC71C7BE615ULL, 0x93C43694565C5527ULL, 0xEA038E6246777839ULL,
        0xF9ABF3CE5A3E2469ULL, 0x741E768D0FD312D2ULL, 0x0144B883CED652C6ULL, 0xC20B5A5BA33F8552ULL,
        0x1AE69633C3435A9DULL, 0x97A28CA4088CFDECULL, 0x8824A43C1E96F420ULL, 0x37612FA66EEEA746ULL,
        0x6B4CB165F9CF0E5AULL, 0x43AA1C06A0ABFB4AULL, 0x7F4DC26FF162796BULL, 0x6CBACC8E54ED9B0FULL,
        0xA6B7FFEFD2BB253EULL, 0x2E25BC95B0A29D4FULL, 0x86D6A58BDEF1388CULL, 0xDED74AC576B6F054ULL,
        0x8030BDBC2B45805DULL, 0x3C81AF70E94D9289ULL, 0x3EFF6DDA9E3100DBULL, 0xB38DC39FDFCC8847ULL,
        0x123885528D17B87EULL, 0xF2DA0ED240B1B642ULL, 0x44CEFADCD54BF9A9ULL, 0x1312200E433C7EE6ULL,
        0x9FFCC84F3A78C748ULL, 0xF0CD1F72248576BBULL, 0xEC6974053638CFE4ULL, 0x2BA7B67C0CEC4E4CULL,
        0xAC2F4DF3E5CE32EDULL, 0xCB33D14326EA4C11ULL, 0xA4E9044CC77E58BCULL, 0x5F513293D934FCEFULL,
        0x5DC9645506E55444ULL, 0x50DE418F317DE40AULL, 0x388CB31A69DDE259ULL, 0x2DB4A83455820A86ULL,
        0x9010A91E84711AE9ULL, 0x4DF7F0B7B1498371ULL, 0xD62A2EABC0977179ULL, 0x22FAC097AA8D5C0EULL,
    },
    {
        0xF49FCC2FF1DAF39BULL, 0x487FD5C66FF29281ULL, 0xE8A30667FCDCA83FULL, 0x2C9B4BE3D2FCCE63ULL,
        0xDA3FF74B93FBBBC2ULL, 0x2FA165D2FE70BA66ULL, 0xA103E279970E93D4ULL, 0xBECDEC77B0E45E71ULL,
        0xCFB41E723985E497ULL, 0xB70AAA025EF75017ULL, 0xD42309F03840B8E0ULL, 0x8EFC1AD035898579ULL,
        0x96C6920BE2B2ABC5ULL, 0x66AF4163375A9172ULL, 0x2174ABDCCA7127FBULL, 0xB33CCEA64A72FF41ULL,
        0xF04A4933083066A5ULL, 0x8D970ACDD7289AF5ULL, 0x8F96E8E031C8C25EULL, 0xF3FEC02276875D47ULL,
        0xEC7BF310056190DDULL, 0xF5ADB0AEBB0F1491ULL, 0x9B50F8850FD58892ULL, 0x4975488358B74DE8ULL,
        0xA3354FF691531C61ULL, 0x0702BBE481D2C6EEULL, 0x89FB24057DEDED98ULL, 0xAC3075138596E902ULL,
        0x1D2D3580172772EDULL, 0xEB738FC28E6BC30DULL, 0x5854EF8F63044326ULL, 0x9E5C52325ADD3BBEULL,
        0x90AA53CF325C4623ULL, 0xC1D24D51349DD067ULL, 0x2051CFEEA69EA624ULL, 0x13220F0A862E7E4FULL,
        0xCE39399404E04864ULL, 0xD9C42CA47086FCB7ULL, 0x685AD2238A03E7CCULL, 0x066484B2AB2FF1DBULL,
        0xFE9D5D70EFBF79ECULL, 0x5B13B9DD9C481854ULL, 0x15F0D475ED1509ADULL, 0x0BEBCD060EC79851ULL,
        0xD58C6791183AB7F8ULL, 0xD1187C5052F3EEE4ULL, 0xC95D1192E54E82FFULL, 0x86EEA14CB9AC6CA2ULL,
        0x3485BEB153677D5DULL, 0xDD191D781F8C492AULL, 0xF60866BAA784EBF9ULL, 0x518F643BA2D08C74ULL,
        0x8852E956E1087C22ULL, 0xA768CB8DC410AE8DULL, 0x38047726BFEC8E1AULL, 0xA67738B4CD3B45AAULL,
        0xAD16691CEC0DDE19ULL, 0xC6D4319380462E07ULL, 0xC5A5876D0BA61938ULL, 0x16B9FA1FA58FD840ULL,
        0x188AB1173CA74F18ULL, 0xABDA2F98C99C021FULL, 0x3E0580AB134AE816ULL, 0x5F3B05B773645ABBULL,
        0x2501A2BE5575F2F6ULL, 0x1B2F74004E7E8BA9ULL, 0x1CD7580371E8D953ULL, 0x7F6ED89562764E30ULL,
        0xB15926FF596F003DULL, 0x9F65293DA8C5D6B9ULL, 0x6ECEF04DD690F84CULL, 0x4782275FFF33AF88ULL,
        0xE41433083F820801ULL, 0xFD0DFE409A1AF9B5ULL, 0x4325A3342CDB396BULL, 0x8AE77E62B301B252ULL,
        0xC36F9E9F6655615AULL, 0x85455A2D92D32C09ULL, 0xF2C7DEA949477485ULL, 0x63CFB4C133A39EBAULL,
        0x83B040CC6EBC5462ULL, 0x3B9454C8FDB326B0ULL, 0x56F56A9E87FFD78CULL, 0x2DC2940D99F42BC6ULL,
        0x98F7DF096B096E2DULL, 0x19A6E01E3AD852BFULL, 0x42A99CCBDBD4B40BULL, 0xA59998AF45E9C559ULL,
        0x366295E807D93186ULL, 0x6B48181BFAA1F773ULL, 0x1FEC57E2157A0A1DULL, 0x4667446AF6201AD5ULL,
        0xE615EBCACFB0F075ULL, 0xB8F31F4F68290778ULL, 0x22713ED6CE22D11EULL, 0x3057C1A72EC3C93BULL,
        0xCB46ACC37C3F1F2FULL, 0xDBB893FD02AAF50EULL, 0x331FD92E600B9FCFULL, 0xA498F96148EA3AD6ULL,
        0xA8D8426E8B6A83EAULL, 0xA089B274B7735CDCULL, 0x87F6B3731E524A11ULL, 0x118808E5CBC96749ULL,
        0x9906E4C7B19BD394ULL, 0xAFED7F7E9B24A20CULL, 0x6509EADEEB3644A7ULL, 0x6C1EF1D3E8EF0EDEULL,
        0xB9C97D43E9798FB4ULL, 0xA2F2D784740C28A3ULL, 0x7B8496476197566FULL, 0x7A5BE3E6B65F069DULL,
        0xF96330ED78BE6F10ULL, 0xEEE60DE77A076A15ULL, 0x2B4BEE4AA08B9BD0ULL, 0x6A56A63EC7B8894EULL,
        0x02121359BA34FEF4ULL, 0x4CBF99F8283703FCULL, 0x398071350CAF30C8ULL, 0xD0A77A89F017687AULL,
        0xF1C1A9EB9E423569ULL, 0x8C7976282DEE8199ULL, 0x5D1737A5DD1F7ABDULL, 0x4F53433C09A9FA80ULL,
        0xFA8B0C53DF7CA1D9ULL, 0x3FD9DCBC886CCB77ULL, 0xC040917CA91B4720ULL, 0x7DD00142F9D1DCDFULL,
        0x8476FC1D4F387B58ULL, 0x23F8E7C5F3316503ULL, 0x032A2244E7E37339ULL, 0x5C87A5D750F5A74BULL,
        0x082B4CC43698992EULL, 0xDF917BECB858F63CULL, 0x3270B8FC5BF86DDAULL, 0x10AE72BB29B5DD76ULL,
        0x576AC94E7700362BULL, 0x1AD112DAC61EFB8FULL, 0x691BC30EC5FAA427ULL, 0xFF246311CC327143ULL,
        0x3142368E30E53206ULL, 0x71380E31E02CA396ULL, 0x958D5C960AAD76F1ULL, 0xF8D6F430C16DA536ULL,
        0xC8FFD13F1BE7E1D2ULL, 0x7578AE66004DDBE1ULL, 0x05833F01067BE646ULL, 0xBB34B5AD3BFE586DULL,
        0x095F34C9A12B97F0ULL, 0x247AB64525D60CA8ULL, 0xDCDBC6F3017477D1ULL, 0x4A2E14D4DECAD24DULL,
        0xBDB5E6D9BE0A1EEBULL, 0x2A7E70F7794301ABULL, 0xDEF42D8A270540FDULL, 0x01078EC0A34C22C1ULL,
        0xE5DE511AF4C16387ULL, 0x7EBB3A52BD9A330AULL, 0x77697857AA7D6435ULL, 0x004E831603AE4C32ULL,
        0xE7A21020AD78E312ULL, 0x9D41A70C6AB420F2ULL, 0x28E06C18EA1141E6ULL, 0xD2B28CBD984F6B28ULL,
        0x26B75F6C446E9D83ULL, 0xBA47568C4D418D7FULL, 0xD80BADBFE6183D8EULL, 0x0E206D7F5F166044ULL,
        0xE258A43911CBCA3EULL, 0x723A1746B21DC0BCULL, 0xC7CAA854F5D7CDD3ULL, 0x7CAC32883D261D9CULL,
        0x7690C26423BA942CULL, 0x17E55524478042B8ULL, 0xE0BE477656A2389FULL, 0x4D289B5E67AB2DA0ULL,
        0x44862B9C8FBBFD31ULL, 0xB47CC8049D141365ULL, 0x822C1B362B91C793ULL, 0x4EB14655FB13DFD8ULL,
        0x1ECBBA0714E2A97BULL, 0x6143459D5CDE5F14ULL, 0x53A8FBF1D5F0AC89ULL, 0x97EA04D81C5E5B00ULL,
        0x622181A8D4FDB3F3ULL, 0xE9BCD341572A1208ULL, 0x1411258643CCE58AULL, 0x9144C5FEA4C6E0A4ULL,
        0x0D33D06565CF620FULL, 0x54A48D489F219CA1ULL, 0xC43E5EAC6D63C821ULL, 0xA9728B3A72770DAFULL,
        0xD7934E7B20DF87EFULL, 0xE35503B61A3E86E5ULL, 0xCAE321FBC819D504ULL, 0x129A50B3AC60BFA6ULL,
        0xCD5E68EA7E9FB6C3ULL, 0xB01C90199483B1C7ULL, 0x3DE93CD5C295376CULL, 0xAED52EDF2AB9AD13ULL,
        0x2E60F512C0A07884ULL, 0xBC3D86A3E36210C9ULL, 0x35269D9B163951CEULL, 0x0C7D6E2AD0CDB5FAULL,
        0x59E86297D87F5733ULL, 0x298EF221898DB0E7ULL, 0x55000029D1A5AA7EULL, 0x8BC08AE1B5061B45ULL,
        0xC2C31C2B6C92703AULL, 0x94CC596BAF25EF42ULL, 0x0A1D73DB22540456ULL, 0x04B6A0F9D9C4179AULL,
        0xEFFDAFA2AE3D3C60ULL, 0xF7C8075BB49496C4ULL, 0x9CC5C7141D1CD4E3ULL, 0x78BD1638218E5534ULL,
        0xB2F11568F850246AULL, 0xEDFABCFA9502BC29ULL, 0x796CE5F2DA23051BULL, 0xAAE128B0DC93537CULL,
        0x3A493DA0EE4B29AEULL, 0xB5DF6B2C416895D7ULL, 0xFCABBD25122D7F37ULL, 0x70810B58105DC4B1ULL,
        0xE10FDD37F7882A90ULL, 0x524DCAB5518A3F5CULL, 0x3C9E85878451255BULL, 0x4029828119BD34E2ULL,
        0x74A05B6F5D3CECCBULL, 0xB610021542E13ECAULL, 0x0FF979D12F59E2ACULL, 0x6037DA27E4F9CC50ULL,
        0x5E92975A0DF1847DULL, 0xD66DE190D3E623FEULL, 0x5032D6B87B568048ULL, 0x9A36B7CE8235216EULL,
        0x80272A7A24F64B4AULL, 0x93EFED8B8C6916F7ULL, 0x37DDBFF44CCE1555ULL, 0x4B95DB5D4B99BD25ULL,
        0x92D3FDA169812FC0ULL, 0xFB1A4A9A90660BB6ULL, 0x730C196946A4B9B2ULL, 0x81E289AA7F49DA68ULL,
        0x64669A0F83B1A05FULL, 0x27B3FF7D9644F48BULL, 0xCC6B615C8DB675B3ULL, 0x674F20B9BCEBBE95ULL,
        0x6F31238275655982ULL, 0x5AE488713E45CF05ULL, 0xBF619F9954C21157ULL, 0xEABAC46040A8EAE9ULL,
        0x454C6FE9F2C0C1CDULL, 0x419CF6496412691CULL, 0xD3DC3BEF265B0F70ULL, 0x6D0E60F5C3578A9EULL,
    },
    {
        0x5B0E608526323C55ULL, 0x1A46C1A9FA1B59F5ULL, 0xA9E245A17C4C8FFAULL, 0x65CA5159DB2955D7ULL,
        0x05DB0A76CE35AFC2ULL, 0x81EAC77EA9113D45ULL, 0x528EF88AB6AC0A0DULL, 0xA09EA253597BE3FFULL,
        0x430DDFB3AC48CD56ULL, 0xC4B3A67AF45CE46FULL, 0x4ECECFD8FBE2D05EULL, 0x3EF56F10B39935F0ULL,
        0x0B22D6829CD619C6ULL, 0x17FD460A74DF2069ULL, 0x6CF8CC8E8510ED40ULL, 0xD6C824BF3A6ECAA7ULL,
        0x61243D581A817049ULL, 0x048BACB6BBC163A2ULL, 0xD9A38AC27D44CC32ULL, 0x7FDDFF5BAAF410ABULL,
        0xAD6D495AA804824BULL, 0xE1A6A74F2D8C9F94ULL, 0xD4F7851235DEE8E3ULL, 0xFD4B7F886540D893ULL,
        0x247C20042AA4BFDAULL, 0x096EA1C517D1327CULL, 0xD56966B4361A6685ULL, 0x277DA5C31221057DULL,
        0x94D59893A43ACFF7ULL, 0x64F0C51CCDC02281ULL, 0x3D33BCC4FF6189DBULL, 0xE005CB184CE66AF1ULL,
        0xFF5CCD1D1DB99BEAULL, 0xB0B854A7FE42980FULL, 0x7BD46A6A718D4B9FULL, 0xD10FA8CC22A5FD8CULL,
        0xD31484952BE4BD31ULL, 0xC7FA975FCB243847ULL, 0x4886ED1E5846C407ULL, 0x28CDDB791EB70B04ULL,
        0xC2B00BE2F573417FULL, 0x5C9590452180F877ULL, 0x7A6BDDFFF370EB00ULL, 0xCE509E38D6D9D6A4ULL,
        0xEBEB0F00647FA702ULL, 0x1DCC06CF76606F06ULL, 0xE4D9F28BA286FF0AULL, 0xD85A305DC918C262ULL,
        0x475B1D8732225F54ULL, 0x2D4FB51668CCB5FEULL, 0xA679B9D9D72BBA20ULL, 0x53841C0D912D43A5ULL,
        0x3B7EAA48BF12A4E8ULL, 0x781E0E47F22F1DDFULL, 0xEFF20CE60AB50973ULL, 0x20D261D19DFFB742ULL,
        0x16A12B03062A2E39ULL, 0x1960EB2239650495ULL, 0x251C16FED50EB8B8ULL, 0x9AC0C330F826016EULL,
        0xED152665953E7671ULL, 0x02D63194A6369570ULL, 0x5074F08394B1C987ULL, 0x70BA598C90B25CE1ULL,
        0x794A15810B9742F6ULL, 0x0D5925E9FCAF8C6CULL, 0x3067716CD868744EULL, 0x910AB077E8D7731BULL,
        0x6A61BBDB5AC42F61ULL, 0x93513EFBF0851567ULL, 0xF494724B9E83E9D5ULL, 0xE887E1985C09648DULL,
        0x34B1D3C675370CFDULL, 0xDC35E433BC0D255DULL, 0xD0AAB84234131BE0ULL, 0x08042A50B48B7EAFULL,
        0x9997C4EE44A3AB35ULL, 0x829A7B49201799D0ULL, 0x263B8307B7C54441ULL, 0x752F95F4FD6A6CA6ULL,
        0x927217402C08C6E5ULL, 0x2A8AB754A795D9EEULL, 0xA442F7552F72943DULL, 0x2C31334E19781208ULL,
        0x4FA98D7CEAEE6291ULL, 0x55C3862F665DB309ULL, 0xBD0610175D53B1F3ULL, 0x46FE6CB840413F27ULL,
        0x3FE03792DF0CFA59ULL, 0xCFE700372EB85E8FULL, 0xA7BE29E7ADBCE118ULL, 0xE544EE5CDE8431DDULL,
        0x8A781B1B41F1873EULL, 0xA5C94C78A0D2F0E7ULL, 0x39412E2877B60728ULL, 0xA1265EF3AFC9A62CULL,
        0xBCC2770C6A2506C5ULL, 0x3AB66DD5DCE1CE12ULL, 0xE65499D04A675B37ULL, 0x7D8F523481BFD216ULL,
        0x0F6F64FCEC15F389ULL, 0x74EFBE618B5B13C8ULL, 0xACDC82B714273E1DULL, 0xDD40BFE003199D17ULL,
        0x37E99257E7E061F8ULL, 0xFA52626904775AAAULL, 0x8BBBF63A463D56F9ULL, 0xF0013F1543A26E64ULL,
        0xA8307E9F879EC898ULL, 0xCC4C27A4150177CCULL, 0x1B432F2CCA1D3348ULL, 0xDE1D1F8F9F6FA013ULL,
        0x606602A047A7DDD6ULL, 0xD237AB64CC1CB2C7ULL, 0x9B938E7225FCD1D3ULL, 0xEC4E03708E0FF476ULL,
        0xFEB2FBDA3D03C12DULL, 0xAE0BCED2EE43889AULL, 0x22CB8923EBFB4F43ULL, 0x69360D013CF7396DULL,
        0x855E3602D2D4E022ULL, 0x073805BAD01F784CULL, 0x33E17A133852F546ULL, 0xDF4874058AC7B638ULL,
        0xBA92B29C678AA14AULL, 0x0CE89FC76CFAADCDULL, 0x5F9D4E0908339E34ULL, 0xF1AFE9291F5923B9ULL,
        0x6E3480F60F4A265FULL, 0xEEBF3A2AB29B841CULL, 0xE21938A88F91B4ADULL, 0x57DFEFF845C6D3C3ULL,
        0x2F006B0BF62CAAF2ULL, 0x62F479EF6F75EE78ULL, 0x11A55AD41C8916A9ULL, 0xF229D29084FED453ULL,
        0x42F1C27B16B000E6ULL, 0x2B1F76749823C074ULL, 0x4B76ECA3C2745360ULL, 0x8C98F463B91691BDULL,
        0x14BCC93CF1ADE66AULL, 0x8885213E6D458397ULL, 0x8E177DF0274D4711ULL, 0xB49B73B5503F2951ULL,
        0x10168168C3F96B6BULL, 0x0E3D963B63CAB0AEULL, 0x8DFC4B5655A1DB14ULL, 0xF789F1356E14DE5CULL,
        0x683E68AF4E51DAC1ULL, 0xC9A84F9D8D4B0FD9ULL, 0x3691E03F52A0F9D1ULL, 0x5ED86E46E1878E80ULL,
        0x3C711A0E99D07150ULL, 0x5A0865B20C4E9310ULL, 0x56FBFC1FE4F0682EULL, 0xEA8D5DE3105EDF9BULL,
        0x71ABFDB12379187AULL, 0x2EB99DE1BEE77B9CULL, 0x21ECC0EA33CF4523ULL, 0x59A4D7521805C7A1ULL,
        0x3896F5EB56AE7C72ULL, 0xAA638F3DB18F75DCULL, 0x9F39358DABE9808EULL, 0xB7DEFA91C00B72ACULL,
        0x6B5541FD62492D92ULL, 0x6DC6DEE8F92E4D5BULL, 0x353F57ABC4BEEA7EULL, 0x735769D6DA5690CEULL,
        0x0A234AA642391484ULL, 0xF6F9508028F80D9DULL, 0xB8E319A27AB3F215ULL, 0x31AD9C1151341A4DULL,
        0x773C22A57BEF5805ULL, 0x45C7561A07968633ULL, 0xF913DA9E249DBE36ULL, 0xDA652D9B78A64C68ULL,
        0x4C27A97F3BC334EFULL, 0x76621220E66B17F4ULL, 0x967743899ACD7D0BULL, 0xF3EE5BCAE0ED6782ULL,
        0x409F753600C879FCULL, 0x06D09A39B5926DB6ULL, 0x6F83AEB0317AC588ULL, 0x01E6CA4A86381F21ULL,
        0x66FF3462D19F3025ULL, 0x72207C24DDFD3BFBULL, 0x4AF6B6D3E2ECE2EBULL, 0x9C994DBEC7EA08DEULL,
        0x49ACE597B09A8BC4ULL, 0xB38C4766CF0797BAULL, 0x131B9373C57C2A75ULL, 0xB1822CCE61931E58ULL,
        0x9D7555B909BA1C0CULL, 0x127FAFDD937D11D2ULL, 0x29DA3BADC66D92E4ULL, 0xA2C1D57154C2ECBCULL,
        0x58C5134D82F6FE24ULL, 0x1C3AE3515B62274FULL, 0xE907C82E01CB8126ULL, 0xF8ED091913E37FCBULL,
        0x3249D8F9C80046C9ULL, 0x80CF9BEDE388FB63ULL, 0x1881539A116CF19EULL, 0x5103F3F76BD52457ULL,
        0x15B7E6F5AE47F7A8ULL, 0xDBD7C6DED47E9CCFULL, 0x44E55C410228BB1AULL, 0xB647D4255EDB4E99ULL,
        0x5D11882BB8AAFC30ULL, 0xF5098BBB29D3212AULL, 0x8FB5EA14E90296B3ULL, 0x677B942157DD025AULL,
        0xFB58E7C0A390ACB5ULL, 0x89D3674C83BD4A01ULL, 0x9E2DA4DF4BF3B93BULL, 0xFCC41E328CAB4829ULL,
        0x03F38C96BA582C52ULL, 0xCAD1BDBD7FD85DB2ULL, 0xBBB442C16082AE83ULL, 0xB95FE86BA5DA9AB0ULL,
        0xB22E04673771A93FULL, 0x845358C9493152D8ULL, 0xBE2A488697B4541EULL, 0x95A2DC2DD38E6966ULL,
        0xC02C11AC923C852BULL, 0x2388B1990DF2A87BULL, 0x7C8008FA1B4F37BEULL, 0x1F70D0C84D54E503ULL,
        0x5490ADEC7ECE57D4ULL, 0x002B3C27D9063A3AULL, 0x7EAEA3848030A2BFULL, 0xC602326DED2003C0ULL,
        0x83A7287D69A94086ULL, 0xC57A5FCB30F57A8AULL, 0xB56844E479EBE779ULL, 0xA373B40F05DCBCE9ULL,
        0xD71A786E88570EE2ULL, 0x879CBACDBDE8F6A0ULL, 0x976AD1BCC164A32FULL, 0xAB21E25E9666D78BULL,
        0x901063AAE5E5C33CULL, 0x9818B34448698D90ULL, 0xE36487AE3E1E8ABBULL, 0xAFBDF931893BDCB4ULL,
        0x6345A0DC5FBBD519ULL, 0x8628FE269B9465CAULL, 0x1E5D01603F9C51ECULL, 0x4DE44006A15049B7ULL,
        0xBF6C70E5F776CBB1ULL, 0x411218F2EF552BEDULL, 0xCB0C0708705A36A3ULL, 0xE74D14754F986044ULL,
        0xCD56D9430EA8280EULL, 0xC12591D7535F5065ULL, 0xC83223F1720AEF96ULL, 0xC3A0396F7363A51FULL,
    },
};

const uint8_t KUPYNA_S[4][256] = {
    {
        0xA8, 0x43, 0x5F, 0x06, 0x6B, 0x75, 0x6C, 0x59, 0x71, 0xDF, 0x87, 0x95, 0x17, 0xF0, 0xD8, 0x09,
        0x6D, 0xF3, 0x1D, 0xCB, 0xC9, 0x4D, 0x2C, 0xAF, 0x79, 0xE0, 0x97, 0xFD, 0x6F, 0x4B, 0x45, 0x39,
        0x3E, 0xDD, 0xA3, 0x4F, 0xB4, 0xB6, 0x9A, 0x0E, 0x1F, 0xBF, 0x15, 0xE1, 0x49, 0xD2, 0x93, 0xC6,
        0x92, 0x72, 0x9E, 0x61, 0xD1, 0x63, 0xFA, 0xEE, 0xF4, 0x19, 0xD5, 0xAD, 0x58, 0xA4, 0xBB, 0xA1,
        0xDC, 0xF2, 0x83, 0x37, 0x42, 0xE4, 0x7A, 0x32, 0x9C, 0xCC, 0xAB, 0x4A, 0x8F, 0x6E, 0x04, 0x27,
        0x2E, 0xE7, 0xE2, 0x5A, 0x96, 0x16, 0x23, 0x2B, 0xC2, 0x65, 0x66, 0x0F, 0xBC, 0xA9, 0x47, 0x41,
        0x34, 0x48, 0xFC, 0xB7, 0x6A, 0x88, 0xA5, 0x53, 0x86, 0xF9, 0x5B, 0xDB, 0x38, 0x7B, 0xC3, 0x1E,
        0x22, 0x33, 0x24, 0x28, 0x36, 0xC7, 0xB2, 0x3B, 0x8E, 0x77, 0xBA, 0xF5, 0x14, 0x9F, 0x08, 0x55,
        0x9B, 0x4C, 0xFE, 0x60, 0x5C, 0xDA, 0x18, 0x46, 0xCD, 0x7D, 0x21, 0xB0, 0x3F, 0x1B, 0x89, 0xFF,
        0xEB, 0x84, 0x69, 0x3A, 0x9D, 0xD7, 0xD3, 0x70, 0x67, 0x40, 0xB5, 0xDE, 0x5D, 0x30, 0x91, 0xB1,
        0x78, 0x11, 0x01, 0xE5, 0x00, 0x68, 0x98, 0xA0, 0xC5, 0x02, 0xA6, 0x74, 0x2D, 0x0B, 0xA2, 0x76,
        0xB3, 0xBE, 0xCE, 0xBD, 0xAE, 0xE9, 0x8A, 0x31, 0x1C, 0xEC, 0xF1, 0x99, 0x94, 0xAA, 0xF6, 0x26,
        0x2F, 0xEF, 0xE8, 0x8C, 0x35, 0x03, 0xD4, 0x7F, 0xFB, 0x05, 0xC1, 0x5E, 0x90, 0x20, 0x3D, 0x82,
        0xF7, 0xEA, 0x0A, 0x0D, 0x7E, 0xF8, 0x50, 0x1A, 0xC4, 0x07, 0x57, 0xB8, 0x3C, 0x62, 0xE3, 0xC8,
        0xAC, 0x52, 0x64, 0x10, 0xD0, 0xD9, 0x13, 0x0C, 0x12, 0x29, 0x51, 0xB9, 0xCF, 0xD6, 0x73, 0x8D,
        0x81, 0x54, 0xC0, 0xED, 0x4E, 0x44, 0xA7, 0x2A, 0x85, 0x25, 0xE6, 0xCA, 0x7C, 0x8B, 0x56, 0x80,
    },
    {
        0xCE, 0xBB, 0xEB, 0x92, 0xEA, 0xCB, 0x13, 0xC1, 0xE9, 0x3A, 0xD6, 0xB2, 0xD2, 0x90, 0x17, 0xF8,
        0x42, 0x15, 0x56, 0xB4, 0x65, 0x1C, 0x88, 0x43, 0xC5, 0x5C, 0x36, 0xBA, 0xF5, 0x57, 0x67, 0x8D,
        0x31, 0xF6, 0x64, 0x58, 0x9E, 0xF4, 0x22, 0xAA, 0x75, 0x0F, 0x02, 0xB1, 0xDF, 0x6D, 0x73, 0x4D,
        0x7C, 0x26, 0x2E, 0xF7, 0x08, 0x5D, 0x44, 0x3E, 0x9F, 0x14, 0xC8, 0xAE, 0x54, 0x10, 0xD8, 0xBC,
        0x1A, 0x6B, 0x69, 0xF3, 0xBD, 0x33, 0xAB, 0xFA, 0xD1, 0x9B, 0x68, 0x4E, 0x16, 0x95, 0x91, 0xEE,
        0x4C, 0x63, 0x8E, 0x5B, 0xCC, 0x3C, 0x19, 0xA1, 0x81, 0x49, 0x7B, 0xD9, 0x6F, 0x37, 0x60, 0xCA,
        0xE7, 0x2B, 0x48, 0xFD, 0x96, 0x45, 0xFC, 0x41, 0x12, 0x0D, 0x79, 0xE5, 0x89, 0x8C, 0xE3, 0x20,
        0x30, 0xDC, 0xB7, 0x6C, 0x4A, 0xB5, 0x3F, 0x97, 0xD4, 0x62, 0x2D, 0x06, 0xA4, 0xA5, 0x83, 0x5F,
        0x2A, 0xDA, 0xC9, 0x00, 0x7E, 0xA2, 0x55, 0xBF, 0x11, 0xD5, 0x9C, 0xCF, 0x0E, 0x0A, 0x3D, 0x51,
        0x7D, 0x93, 0x1B, 0xFE, 0xC4, 0x47, 0x09, 0x86, 0x0B, 0x8F, 0x9D, 0x6A, 0x07, 0xB9, 0xB0, 0x98,
        0x18, 0x32, 0x71, 0x4B, 0xEF, 0x3B, 0x70, 0xA0, 0xE4, 0x40, 0xFF, 0xC3, 0xA9, 0xE6, 0x78, 0xF9,
        0x8B, 0x46, 0x80, 0x1E, 0x38, 0xE1, 0xB8, 0xA8, 0xE0, 0x0C, 0x23, 0x76, 0x1D, 0x25, 0x24, 0x05,
        0xF1, 0x6E, 0x94, 0x28, 0x9A, 0x84, 0xE8, 0xA3, 0x4F, 0x77, 0xD3, 0x85, 0xE2, 0x52, 0xF2, 0x82,
        0x50, 0x7A, 0x2F, 0x74, 0x53, 0xB3, 0x61, 0xAF, 0x39, 0x35, 0xDE, 0xCD, 0x1F, 0x99, 0xAC, 0xAD,
        0x72, 0x2C, 0xDD, 0xD0, 0x87, 0xBE, 0x5E, 0xA6, 0xEC, 0x04, 0xC6, 0x03, 0x34, 0xFB, 0xDB, 0x59,
        0xB6, 0xC2, 0x01, 0xF0, 0x5A, 0xED, 0xA7, 0x66, 0x21, 0x7F, 0x8A, 0x27, 0xC7, 0xC0, 0x29, 0xD7,
    },
    {
        0x93, 0xD9, 0x9A, 0xB5, 0x98, 0x22, 0x45, 0xFC, 0xBA, 0x6A, 0xDF, 0x02, 0x9F, 0xDC, 0x51, 0x59,
        0x4A, 0x17, 0x2B, 0xC2, 0x94, 0xF4, 0xBB, 0xA3, 0x62, 0xE4, 0x71, 0xD4, 0xCD, 0x70, 0x16, 0xE1,
        0x49, 0x3C, 0xC0, 0xD8, 0x5C, 0x9B, 0xAD, 0x85, 0x53, 0xA1, 0x7A, 0xC8, 0x2D, 0xE0, 0xD1, 0x72,
        0xA6, 0x2C, 0xC4, 0xE3, 0x76, 0x78, 0xB7, 0xB4, 0x09, 0x3B, 0x0E, 0x41, 0x4C, 0xDE, 0xB2, 0x90,
        0x25, 0xA5, 0xD7, 0x03, 0x11, 0x00, 0xC3, 0x2E, 0x92, 0xEF, 0x4E, 0x12, 0x9D, 0x7D, 0xCB, 0x35,
        0x10, 0xD5, 0x4F, 0x9E, 0x4D, 0xA9, 0x55, 0xC6, 0xD0, 0x7B, 0x18, 0x97, 0xD3, 0x36, 0xE6, 0x48,
        0x56, 0x81, 0x8F, 0x77, 0xCC, 0x9C, 0xB9, 0xE2, 0xAC, 0xB8, 0x2F, 0x15, 0xA4, 0x7C, 0xDA, 0x38,
        0x1E, 0x0B, 0x05, 0xD6, 0x14, 0x6E, 0x6C, 0x7E, 0x66, 0xFD, 0xB1, 0xE5, 0x60, 0xAF, 0x5E, 0x33,
        0x87, 0xC9, 0xF0, 0x5D, 0x6D, 0x3F, 0x88, 0x8D, 0xC7, 0xF7, 0x1D, 0xE9, 0xEC, 0xED, 0x80, 0x29,
        0x27, 0xCF, 0x99, 0xA8, 0x50, 0x0F, 0x37, 0x24, 0x28, 0x30, 0x95, 0xD2, 0x3E, 0x5B, 0x40, 0x83,
        0xB3, 0x69, 0x57, 0x1F, 0x07, 0x1C, 0x8A, 0xBC, 0x20, 0xEB, 0xCE, 0x8E, 0xAB, 0xEE, 0x31, 0xA2,
        0x73, 0xF9, 0xCA, 0x3A, 0x1A, 0xFB, 0x0D, 0xC1, 0xFE, 0xFA, 0xF2, 0x6F, 0xBD, 0x96, 0xDD, 0x43,
        0x52, 0xB6, 0x08, 0xF3, 0xAE, 0xBE, 0x19, 0x89, 0x32, 0x26, 0xB0, 0xEA, 0x4B, 0x64, 0x84, 0x82,
        0x6B, 0xF5, 0x79, 0xBF, 0x01, 0x5F, 0x75, 0x63, 0x1B, 0x23, 0x3D, 0x68, 0x2A, 0x65, 0xE8, 0x91,
        0xF6, 0xFF, 0x13, 0x58, 0xF1, 0x47, 0x0A, 0x7F, 0xC5, 0xA7, 0xE7, 0x61, 0x5A, 0x06, 0x46, 0x44,
        0x42, 0x04, 0xA0, 0xDB, 0x39, 0x86, 0x54, 0xAA, 0x8C, 0x34, 0x21, 0x8B, 0xF8, 0x0C, 0x74, 0x67,
    },
    {
        0x68, 0x8D, 0xCA, 0x4D, 0x73, 0x4B, 0x4E, 0x2A, 0xD4, 0x52, 0x26, 0xB3, 0x54, 0x1E, 0x19, 0x1F,
        0x22, 0x03, 0x46, 0x3D, 0x2D, 0x4A, 0x53, 0x83, 0x13, 0x8A, 0xB7, 0xD5, 0x25, 0x79, 0xF5, 0xBD,
        0x58, 0x2F, 0x0D, 0x02, 0xED, 0x51, 0x9E, 0x11, 0xF2, 0x3E, 0x55, 0x5E, 0xD1, 0x16, 0x3C, 0x66,
        0x70, 0x5D, 0xF3, 0x45, 0x40, 0xCC, 0xE8, 0x94, 0x56, 0x08, 0xCE, 0x1A, 0x3A, 0xD2, 0xE1, 0xDF,
        0xB5, 0x38, 0x6E, 0x0E, 0xE5, 0xF4, 0xF9, 0x86, 0xE9, 0x4F, 0xD6, 0x85, 0x23, 0xCF, 0x32, 0x99,
        0x31, 0x14, 0xAE, 0xEE, 0xC8, 0x48, 0xD3, 0x30, 0xA1, 0x92, 0x41, 0xB1, 0x18, 0xC4, 0x2C, 0x71,
        0x72, 0x44, 0x15, 0xFD, 0x37, 0xBE, 0x5F, 0xAA, 0x9B, 0x88, 0xD8, 0xAB, 0x89, 0x9C, 0xFA, 0x60,
        0xEA, 0xBC, 0x62, 0x0C, 0x24, 0xA6, 0xA8, 0xEC, 0x67, 0x20, 0xDB, 0x7C, 0x28, 0xDD, 0xAC, 0x5B,
        0x34, 0x7E, 0x10, 0xF1, 0x7B, 0x8F, 0x63, 0xA0, 0x05, 0x9A, 0x43, 0x77, 0x21, 0xBF, 0x27, 0x09,
        0xC3, 0x9F, 0xB6, 0xD7, 0x29, 0xC2, 0xEB, 0xC0, 0xA4, 0x8B, 0x8C, 0x1D, 0xFB, 0xFF, 0xC1, 0xB2,
        0x97, 0x2E, 0xF8, 0x65, 0xF6, 0x75, 0x07, 0x04, 0x49, 0x33, 0xE4, 0xD9, 0xB9, 0xD0, 0x42, 0xC7,
        0x6C, 0x90, 0x00, 0x8E, 0x6F, 0x50, 0x01, 0xC5, 0xDA, 0x47, 0x3F, 0xCD, 0x69, 0xA2, 0xE2, 0x7A,
        0xA7, 0xC6, 0x93, 0x0F, 0x0A, 0x06, 0xE6, 0x2B, 0x96, 0xA3, 0x1C, 0xAF, 0x6A, 0x12, 0x84, 0x39,
        0xE7, 0xB0, 0x82, 0xF7, 0xFE, 0x9D, 0x87, 0x5C, 0x81, 0x35, 0xDE, 0xB4, 0xA5, 0xFC, 0x80, 0xEF,
        0xCB, 0xBB, 0x6B, 0x76, 0xBA, 0x5A, 0x7D, 0x78, 0x0B, 0x95, 0xE3, 0xAD, 0x74, 0x98, 0x3B, 0x36,
        0x64, 0x6D, 0xDC, 0xF0, 0x59, 0xA9, 0x4C, 0x17, 0x7F, 0x91, 0xB8, 0xC9, 0x57, 0x1B, 0xE0, 0x61,
    },
};

const uint8_t STREEBOG_C[12][64] = {
    {
        0xB1, 0x08, 0x5B, 0xDA, 0x1E, 0xCA, 0xDA, 0xE9, 0xEB, 0xCB, 0x2F, 0x81, 0xC0, 0x65, 0x7C, 0x1F,
        0x2F, 0x6A, 0x76, 0x43, 0x2E, 0x45, 0xD0, 0x16, 0x71, 0x4E, 0xB8, 0x8D, 0x75, 0x85, 0xC4, 0xFC,
        0x4B, 0x7C, 0xE0, 0x91, 0x92, 0x67, 0x69, 0x01, 0xA2, 0x42, 0x2A, 0x08, 0xA4, 0x60, 0xD3, 0x15,
        0x05, 0x76, 0x74, 0x36, 0xCC, 0x74, 0x4D, 0x23, 0xDD, 0x80, 0x65, 0x59, 0xF2, 0xA6, 0x45, 0x07,
    },
    {
        0x6F, 0xA3, 0xB5, 0x8A, 0xA9, 0x9D, 0x2F, 0x1A, 0x4F, 0xE3, 0x9D, 0x46, 0x0F, 0x70, 0xB5, 0xD7,
        0xF3, 0xFE, 0xEA, 0x72, 0x0A, 0x23, 0x2B, 0x98, 0x61, 0xD5, 0x5E, 0x0F, 0x16, 0xB5, 0x01, 0x31,
        0x9A, 0xB5, 0x17, 0x6B, 0x12, 0xD6, 0x99, 0x58, 0x5C, 0xB5, 0x61, 0xC2, 0xDB, 0x0A, 0xA7, 0xCA,
        0x55, 0xDD, 0xA2, 0x1B, 0xD7, 0xCB, 0xCD, 0x56, 0xE6, 0x79, 0x04, 0x70, 0x21, 0xB1, 0x9B, 0xB7,
    },
    {
        0xF5, 0x74, 0xDC, 0xAC, 0x2B, 0xCE, 0x2F, 0xC7, 0x0A, 0x39, 0xFC, 0x28, 0x6A, 0x3D, 0x84, 0x35,
        0x06, 0xF1, 0x5E, 0x5F, 0x52, 0x9C, 0x1F, 0x8B, 0xF2, 0xEA, 0x75, 0x14, 0xB1, 0x29, 0x7B, 0x7B,
        0xD3, 0xE2, 0x0F, 0xE4, 0x90, 0x35, 0x9E, 0xB1, 0xC1, 0xC9, 0x3A, 0x37, 0x60, 0x62, 0xDB, 0x09,
        0xC2, 0xB6, 0xF4, 0x43, 0x86, 0x7A, 0xDB, 0x31, 0x99, 0x1E, 0x96, 0xF5, 0x0A, 0xBA, 0x0A, 0xB2,
    },
    {
        0xEF, 0x1F, 0xDF, 0xB3, 0xE8, 0x15, 0x66, 0xD2, 0xF9, 0x48, 0xE1, 0xA0, 0x5D, 0x71, 0xE4, 0xDD,
        0x48, 0x8E, 0x85, 0x7E, 0x33, 0x5C, 0x3C, 0x7D, 0x9D, 0x72, 0x1C, 0xAD, 0x68, 0x5E, 0x35, 0x3F,
        0xA9, 0xD7, 0x2C, 0x82, 0xED, 0x03, 0xD6, 0x75, 0xD8, 0xB7, 0x13, 0x33, 0x93, 0x52, 0x03, 0xBE,
        0x34, 0x53, 0xEA, 0xA1, 0x93, 0xE8, 0x37, 0xF1, 0x22, 0x0C, 0xBE, 0xBC, 0x84, 0xE3, 0xD1, 0x2E,
    },
    {
        0x4B, 0xEA, 0x6B, 0xAC, 0xAD, 0x47, 0x47, 0x99, 0x9A, 0x3F, 0x41, 0x0C, 0x6C, 0xA9, 0x23, 0x63,
        0x7F, 0x15, 0x1C, 0x1F, 0x16, 0x86, 0x10, 0x4A, 0x35, 0x9E, 0x35, 0xD7, 0x80, 0x0F, 0xFF, 0xBD,
        0xBF, 0xCD, 0x17, 0x47, 0x25, 0x3A, 0xF5, 0xA3, 0xDF, 0xFF, 0x00, 0xB7, 0x23, 0x27, 0x1A, 0x16,
        0x7A, 0x56, 0xA2, 0x7E, 0xA9, 0xEA, 0x63, 0xF5, 0x60, 0x17, 0x58, 0xFD, 0x7C, 0x6C, 0xFE, 0x57,
    },
    {
        0xAE, 0x4F, 0xAE, 0xAE, 0x1D, 0x3A, 0xD3, 0xD9, 0x6F, 0xA4, 0xC3, 0x3B, 0x7A, 0x30, 0x39, 0xC0,
        0x2D, 0x66, 0xC4, 0xF9, 0x51, 0x42, 0xA4, 0x6C, 0x18, 0x7F, 0x9A, 0xB4, 0x9A, 0xF0, 0x8E, 0xC6,
        0xCF, 0xFA, 0xA6, 0xB7, 0x1C, 0x9A, 0xB7, 0xB4, 0x0A, 0xF2, 0x1F, 0x66, 0xC2, 0xBE, 0xC6, 0xB6,
        0xBF, 0x71, 0xC5, 0x72, 0x36, 0x90, 0x4F, 0x35, 0xFA, 0x68, 0x40, 0x7A, 0x46, 0x64, 0x7D, 0x6E,
    },
    {
        0xF4, 0xC7, 0x0E, 0x16, 0xEE, 0xAA, 0xC5, 0xEC, 0x51, 0xAC, 0x86, 0xFE, 0xBF, 0x24, 0x09, 0x54,
        0x39, 0x9E, 0xC6, 0xC7, 0xE6, 0xBF, 0x87, 0xC9, 0xD3, 0x47, 0x3E, 0x33, 0x19, 0x7A, 0x93, 0xC9,
        0x09, 0x92, 0xAB, 0xC5, 0x2D, 0x82, 0x2C, 0x37, 0x06, 0x47, 0x69, 0x83, 0x28, 0x4A, 0x05, 0x04,
        0x35, 0x17, 0x45, 0x4C, 0xA2, 0x3C, 0x4A, 0xF3, 0x88, 0x86, 0x56, 0x4D, 0x3A, 0x14, 0xD4, 0x93,
    },
    {
        0x9B, 0x1F, 0x5B, 0x42, 0x4D, 0x93, 0xC9, 0xA7, 0x03, 0xE7, 0xAA, 0x02, 0x0C, 0x6E, 0x41, 0x41,
        0x4E, 0xB7, 0xF8, 0x71, 0x9C, 0x36, 0xDE, 0x1E, 0x89, 0xB4, 0x44, 0x3B, 0x4D, 0xDB, 0xC4, 0x9A,
        0xF4, 0x89, 0x2B, 0xCB, 0x92, 0x9B, 0x06, 0x90, 0x69, 0xD1, 0x8D, 0x2B, 0xD1, 0xA5, 0xC4, 0x2F,
        0x36, 0xAC, 0xC2, 0x35, 0x59, 0x51, 0xA8, 0xD9, 0xA4, 0x7F, 0x0D, 0xD4, 0xBF, 0x02, 0xE7, 0x1E,
    },
    {
        0x37, 0x8F, 0x5A, 0x54, 0x16, 0x31, 0x22, 0x9B, 0x94, 0x4C, 0x9A, 0xD8, 0xEC, 0x16, 0x5F, 0xDE,
        0x3A, 0x7D, 0x3A, 0x1B, 0x25, 0x89, 0x42, 0x24, 0x3C, 0xD9, 0x55, 0xB7, 0xE0, 0x0D, 0x09, 0x84,
        0x80, 0x0A, 0x44, 0x0B, 0xDB, 0xB2, 0xCE, 0xB1, 0x7B, 0x2B, 0x8A, 0x9A, 0xA6, 0x07, 0x9C, 0x54,
        0x0E, 0x38, 0xDC, 0x92, 0xCB, 0x1F, 0x2A, 0x60, 0x72, 0x61, 0x44, 0x51, 0x83, 0x23, 0x5A, 0xDB,
    },
    {
        0xAB, 0xBE, 0xDE, 0xA6, 0x80, 0x05, 0x6F, 0x52, 0x38, 0x2A, 0xE5, 0x48, 0xB2, 0xE4, 0xF3, 0xF3,
        0x89, 0x41, 0xE7, 0x1C, 0xFF, 0x8A, 0x78, 0xDB, 0x1F, 0xFF, 0xE1, 0x8A, 0x1B, 0x33, 0x61, 0x03,
        0x9F, 0xE7, 0x67, 0x02, 0xAF, 0x69, 0x33, 0x4B, 0x7A, 0x1E, 0x6C, 0x30, 0x3B, 0x76, 0x52, 0xF4,
        0x36, 0x98, 0xFA, 0xD1, 0x15, 0x3B, 0xB6, 0xC3, 0x74, 0xB4, 0xC7, 0xFB, 0x98, 0x45, 0x9C, 0xED,
    },
    {
        0x7B, 0xCD, 0x9E, 0xD0, 0xEF, 0xC8, 0x89, 0xFB, 0x30, 0x02, 0xC6, 0xCD, 0x63, 0x5A, 0xFE, 0x94,
        0xD8, 0xFA, 0x6B, 0xBB, 0xEB, 0xAB, 0x07, 0x61, 0x20, 0x01, 0x80, 0x21, 0x14, 0x84, 0x66, 0x79,
        0x8A, 0x1D, 0x71, 0xEF, 0xEA, 0x48, 0xB9, 0xCA, 0xEF, 0xBA, 0xCD, 0x1D, 0x7D, 0x47, 0x6E, 0x98,
        0xDE, 0xA2, 0x59, 0x4A, 0xC0, 0x6F, 0xD8, 0x5D, 0x6B, 0xCA, 0xA4, 0xCD, 0x81, 0xF3, 0x2D, 0x1B,
    },
    {
        0x37, 0x8E, 0xE7, 0x67, 0xF1, 0x16, 0x31, 0xBA, 0xD2, 0x13, 0x80, 0xB0, 0x04, 0x49, 0xB1, 0x7A,
        0xCD, 0xA4, 0x3C, 0x32, 0xBC, 0xDF, 0x1D, 0x77, 0xF8, 0x20, 0x12, 0xD4, 0x30, 0x21, 0x9F, 0x9B,
        0x5D, 0x80, 0xEF, 0x9D, 0x18, 0x91, 0xCC, 0x86, 0xE7, 0x1D, 0xA4, 0xAA, 0x88, 0xE1, 0x28, 0x52,
        0xFA, 0xF4, 0x17, 0xD5, 0xD9, 0xB2, 0x1B, 0x99, 0x48, 0xBC, 0x92, 0x4A, 0xF1, 0x1B, 0xD7, 0x20,
    },
};

const uint64_t STREEBOG_T[8][256] = {
    {
        0xE6F87E5C5B711FD0ULL, 0x258377800924FA16ULL, 0xC849E07E852EA4A8ULL, 0x5B4686A18F06C16AULL,
        0x0B32E9A2D77B416EULL, 0xABDA37A467815C66ULL, 0xF61796A81A686676ULL, 0xF5DC0B706391954BULL,
        0x4862F38DB7E64BF1ULL, 0xFF5C629A68BD85C5ULL, 0xCB827DA6FCD75795ULL, 0x66D36DAF69B9F089ULL,
        0x356C9F74483D83B0ULL, 0x7CBCECB1238C99A1ULL, 0x36A702AC31C4708DULL, 0x9EB6A8D02FBCDFD6ULL,
        0x8B19FA51E5B3AE37ULL, 0x9CCFB5408A127D0BULL, 0xBC0C78B508208F5AULL, 0xE533E3842288ECEDULL,
        0xCEC2C7D377C15FD2ULL, 0xEC7817B6505D0F5EULL, 0xB94CC2C08336871DULL, 0x8C205DB4CB0B04ADULL,
        0x763C855B28A0892FULL, 0x588D1B79F6FF3257ULL, 0x3FECF69E4311933EULL, 0x0FC0D39F803A18C9ULL,
        0xEE010A26F5F3AD83ULL, 0x10EFE8F4411979A6ULL, 0x5DCDA10C7DE93A10ULL, 0x4A1BEE1D1248E92CULL,
        0x53BFF2DB21847339ULL, 0xB4F50CCFA6A23D09ULL, 0x5FB4BC9CD84798CDULL, 0xE88A2D8B071C56F9ULL,
        0x7F7771695A756A9CULL, 0xC5F02E71A0BA1EBCULL, 0xA663F9AB4215E672ULL, 0x2EB19E22DE5FBB78ULL,
        0x0DB9CE0F2594BA14ULL, 0x82520E6397664D84ULL, 0x2F031E6A0208EA98ULL, 0x5C7F2144A1BE6BF0ULL,
        0x7A37CB1CD16362DBULL, 0x83E08E2B4B311C64ULL, 0xCF70479BAB960E32ULL, 0x856BA986B9DEE71EULL,
        0xB5478C877AF56CE9ULL, 0xB8FE42885F61D6FDULL, 0x1BDD0156966238C8ULL, 0x622157923EF8A92EULL,
        0xFC97FF42114476F8ULL, 0x9D7D350856452CEBULL, 0x4C90C9B0E0A71256ULL, 0x2308502DFBCB016CULL,
        0x2D7A03FAA7A64845ULL, 0xF46E8B38BFC6C4ABULL, 0xBDBEF8FDD477DEBAULL, 0x3AAC4CEBC8079B79ULL,
        0xF09CB105E8879D0CULL, 0x27FA6A10AC8A58CBULL, 0x8960E7C1401D0CEAULL, 0x1A6F811E4A356928ULL,
        0x90C4FB0773D196FFULL, 0x43501A2F609D0A9FULL, 0xF7A516E0C63F3796ULL, 0x1CE4A6B3B8DA9252ULL,
        0x1324752C38E08A9BULL, 0xA5A864733BEC154FULL, 0x2BF124575549B33FULL, 0xD766DB15440DC5C7ULL,
        0xA7D179E39E42B792ULL, 0xDADF151A61997FD3ULL, 0x86A0345EC0271423ULL, 0x38D5517B6DA939A4ULL,
        0x6518F077104003B4ULL, 0x02791D90A5AEA2DDULL, 0x88D267899C4A5D0AULL, 0x930F66DF0A2865C2ULL,
        0x4EE9D4204509B08BULL, 0x325538916685292AULL, 0x412907BFC533A842ULL, 0xB27E2B62544DC673ULL,
        0x6C5304456295E007ULL, 0x5AF406E95351908AULL, 0x1F2F3B6BC123616FULL, 0xC37B09DC5255E5C6ULL,
        0x3967D133B1FE6844ULL, 0x298839C7F0E711E2ULL, 0x409B87F71964F9A2ULL, 0xE938ADC3DB4B0719ULL,
        0x0C0B4E47F9C3EBF4ULL, 0x5534D576D36B8843ULL, 0x4610A05AEB8B02D8ULL, 0x20C3CDF58232F251ULL,
        0x6DE1840DBEC2B1E7ULL, 0xA0E8DE06B0FA1D08ULL, 0x7B854B540D34333BULL, 0x42E29A67BCCA5B7FULL,
        0xD8A6088AC437DD0EULL, 0xC63BB3A9D943ED81ULL, 0x21714DBD5E65A3B1ULL, 0x6761EDE7B5EEA169ULL,
        0x2431F7C8D573ABF6ULL, 0xD51FC685E1A3671AULL, 0x5E063CD40410C92DULL, 0x283AB98F2CB04002ULL,
        0x8FEBC06CB2F2F790ULL, 0x17D64F116FA1D33CULL, 0xE07359F1A99EE4AAULL, 0x784ED68C74CDC006ULL,
        0x6E2A19D5C73B42DAULL, 0x8712B4161C7045C3ULL, 0x371582E4ED93216DULL, 0xACE390414939F6FCULL,
        0x7EC5F12186223B7CULL, 0xC0B094042BAC16FBULL, 0xF9D745379A527EBFULL, 0x737C3F2EA3B68168ULL,
        0x33E7B8D9BAD278CAULL, 0xA9A32A34C22FFEBBULL, 0xE48163CCFEDFBD0DULL, 0x8E5940246EA5A670ULL,
        0x51C6EF4B842AD1E4ULL, 0x22BAD065279C508CULL, 0xD91488C218608CEEULL, 0x319EA5491F7CDA17ULL,
        0xD394E128134C9C60ULL, 0x094BF43272D5E3B3ULL, 0x9BF612A5A4AAD791ULL, 0xCCBBDA43D26FFD0FULL,
        0x34DE1F3C946AD250ULL, 0x4F5B5468995EE16BULL, 0xDF9FAF6FEA8F7794ULL, 0x2648EA5870DD092BULL,
        0xBFC7E56D71D97C67ULL, 0xDDE6B2FF4F21D549ULL, 0x3C276B463AE86003ULL, 0x91767B4FAF86C71FULL,
        0x68A13E7835D4B9A0ULL, 0xB68C115F030C9FD4ULL, 0x141DD2C916582001ULL, 0x983D8F7DDD5324ACULL,
        0x64AA703FCC175254ULL, 0xC2C989948E02B426ULL, 0x3E5E76D69F46C2DEULL, 0x50746F03587D8004ULL,
        0x45DB3D829272F1E5ULL, 0x60584A029B560BF3ULL, 0xFBAE58A73FFCDC62ULL, 0xA15A5E4E6CAD4CE8ULL,
        0x4BA96E55CE1FB8CCULL, 0x08F9747AAE82B253ULL, 0xC102144CF7FB471BULL, 0x9F042898F3EB8E36ULL,
        0x068B27ADF2EFFB7AULL, 0xEDCA97FE8C0A5EBEULL, 0x778E0513F4F7D8CFULL, 0x302C2501C32B8BF7ULL,
        0x8D92DDFC175C554DULL, 0xF865C57F46052F5FULL, 0xEAF3301BA2B2F424ULL, 0xAA68B7ECBBD60D86ULL,
        0x998F0F350104754CULL, 0x0000000000000000ULL, 0xF12E314D34D0CCECULL, 0x710522BE061823B5ULL,
        0xAF280D9930C005C1ULL, 0x97FD5CE25D693C65ULL, 0x19A41CC633CC9A15ULL, 0x95844172F8C79EB8ULL,
        0xDC5432B7937684A9ULL, 0x9436C13A2490CF58ULL, 0x802B13F332C8EF59ULL, 0xC442AE397CED4F5CULL,
        0xFA1CD8EFE3AB8D82ULL, 0xF2E5AC954D293FD1ULL, 0x6AD823E8907A1B7DULL, 0x4D2249F83CF043B6ULL,
        0x03CB9DD879F9F33DULL, 0xDE2D2F2736D82674ULL, 0x2A43A41F891EE2DFULL, 0x6F98999D1B6C133AULL,
        0xD4AD46CD3DF436FAULL, 0xBB35DF50269825C0ULL, 0x964FDCAA813E6D85ULL, 0xEB41B0537EE5A5C4ULL,
        0x0540BA758B160847ULL, 0xA41AE43BE7BB44AFULL, 0xE3B8C429D0671797ULL, 0x819993BBEE9FBEB9ULL,
        0xAE9A8DD1EC975421ULL, 0xF3572CDD917E6E31ULL, 0x6393D7DAE2AFF8CEULL, 0x47A2201237DC5338ULL,
        0xA32343DEC903EE35ULL, 0x79FC56C4A89A91E6ULL, 0x01B28048DC5751E0ULL, 0x1296F564E4B7DB7BULL,
        0x75F7188351597A12ULL, 0xDB6D9552BDCE2E33ULL, 0x1E9DBB231D74308FULL, 0x520D7293FDD322D9ULL,
        0xE20A44610C304677ULL, 0xFEEEE2D2B4EAD425ULL, 0xCA30FDEE20800675ULL, 0x61EACA4A47015A13ULL,
        0xE74AFE1487264E30ULL, 0x2CC883B27BF119A5ULL, 0x1664CF59B3F682DCULL, 0xA811AA7C1E78AF5BULL,
        0x1D5626FB648DC3B2ULL, 0xB73E9117DF5BCE34ULL, 0xD05F7CF06AB56F5DULL, 0xFD257F0ACD132718ULL,
        0x574DC8E676C52A9EULL, 0x0739A7E52EB8AA9AULL, 0x5486553E0F3CD9A3ULL, 0x56FF48AEAA927B7EULL,
        0xBE756525AD8E2D87ULL, 0x7D0E6CF9FFDBC841ULL, 0x3B1ECCA31450CA99ULL, 0x6913BE30E983E840ULL,
        0xAD511009956EA71CULL, 0xB1B5B6BA2DB4354EULL, 0x4469BDCA4E25A005ULL, 0x15AF5281CA0F71E1ULL,
        0x744598CB8D0E2BF2ULL, 0x593F9B312AA863B7ULL, 0xEFB38A6E29A4FC63ULL, 0x6B6AA3A04C2D4A9DULL,
        0x3D95EB0EE6BF31E3ULL, 0xA291C3961554BFD5ULL, 0x18169C8EEF9BCBF5ULL, 0x115D68BC9D4E2846ULL,
        0xBA875F18FACF7420ULL, 0xD1EDFCB8B6E23EBDULL, 0xB00736F2F1E364AEULL, 0x84D929CE6589B6FEULL,
        0x70B7A2F6DA4F7255ULL, 0x0E7253D75C6D4929ULL, 0x04F23A3D574159A7ULL, 0x0A8069EA0B2C108EULL,
        0x49D073C56BB11A11ULL, 0x8AAB7A1939E4FFD7ULL, 0xCD095A0B0E38ACEFULL, 0xC9FB60365979F548ULL,
        0x92BDE697D67F3422ULL, 0xC78933E10514BC61ULL, 0xE1C1D9B975C9B54AULL, 0xD2266160CF1BCD80ULL,
        0x9A4492ED78FD8671ULL, 0xB3CCAB2A881A9793ULL, 0x72CEBF667FE1D088ULL, 0xD6D45B5D985A9427ULL,
    },
    {
        0xC811A8058C3F55DEULL, 0x65F5B43196B50619ULL, 0xF74F96B1D6706E43ULL, 0x859D1E8BCB43D336ULL,
        0x5AAB8A85CCFA3D84ULL, 0xF9C7BF99C295FCFDULL, 0xA21FD5A1DE4B630FULL, 0xCDB3EF763B8B456DULL,
        0x803F59F87CF7C385ULL, 0xB27C73BE5F31913CULL, 0x98E3AC6633B04821ULL, 0xBF61674C26B8F818ULL,
        0x0FFBC995C4C130C8ULL, 0xAAA0862010761A98ULL, 0x6057F342210116AAULL, 0xF63C760C0654CC35ULL,
        0x2DDB45CC667D9042ULL, 0xBCF45A964BD40382ULL, 0x68E8A0C3EF3C6F3DULL, 0xA7BD92D269FF73BCULL,
        0x290AE20201ED2287ULL, 0xB7DE34CDE885818FULL, 0xD901EEA7DD61059BULL, 0xD6FA273219A03553ULL,
        0xD56F1AE874CCCEC9ULL, 0xEA31245C2E83F554ULL, 0x7034555DA07BE499ULL, 0xCE26D2AC56E7BEF7ULL,
        0xFD161857A5054E38ULL, 0x6A0E7DA4527436D1ULL, 0x5BD86A381CDE9FF2ULL, 0xCAF7756231770C32ULL,
        0xB09AAED9E279C8D0ULL, 0x5DEF1091C60674DBULL, 0x111046A2515E5045ULL, 0x23536CE4729802FCULL,
        0xC50CBCF7F5B63CFAULL, 0x73A16887CD171F03ULL, 0x7D2941AFD9F28DBDULL, 0x3F5E3EB45A4F3B9DULL,
        0x84EEFE361B677140ULL, 0x3DB8E3D3E7076271ULL, 0x1A3A28F9F20FD248ULL, 0x7EBC7C75B49E7627ULL,
        0x74E5F293C7EB565CULL, 0x18DCF59E4F478BA4ULL, 0x0C6EF44FA9ADCB52ULL, 0xC699812D98DAC760ULL,
        0x788B06DC6E469D0EULL, 0xFC65F8EA7521EC4EULL, 0x30A5F7219E8E0B55ULL, 0x2BEC3F65BCA57B6BULL,
        0xDDD04969BAF1B75EULL, 0x99904CDBE394EA57ULL, 0x14B201D1E6EA40F6ULL, 0xBBB0C08241284ADDULL,
        0x50F20463BF8F1DFFULL, 0xE8D7F93B93CBACB8ULL, 0x4D8CB68E477C86E8ULL, 0xC1DD1B3992268E3FULL,
        0x7C5AA11209D62FCBULL, 0x2F3D98ABDB35C9AEULL, 0x671369562BFD5FF5ULL, 0x15C1E16C36CEE280ULL,
        0x1D7EB2EDF8F39B17ULL, 0xDA94D37DB00DFE01ULL, 0x877BC3EC760B8ADAULL, 0xCB8495DFE153AE44ULL,
        0x05A24773B7B410B3ULL, 0x12857B783C32ABDFULL, 0x8EB770D06812513BULL, 0x536739B9D2E3E665ULL,
        0x584D57E271B26468ULL, 0xD789C78FC9849725ULL, 0xA935BBFA7D1AE102ULL, 0x8B1537A3DFA64188ULL,
        0xD0CD5D9BC378DE7AULL, 0x4AC82C9A4D80CFB7ULL, 0x42777F1B83BDB620ULL, 0x72D2883A1D33BD75ULL,
        0x5E7A2D4BAB6A8F41ULL, 0xF4DAAB6BBB1C95D9ULL, 0x905CFFE7FD8D31B6ULL, 0x83AA6422119B381FULL,
        0xC0AEFB8442022C49ULL, 0xA0F908C663033AE3ULL, 0xA428AF0804938826ULL, 0xADE41C341A8A53C7ULL,
        0xAE7121EE77E6A85DULL, 0xC47F5C4A25929E8CULL, 0xB538E9AA55CDD863ULL, 0x06377AA9DAD8EB29ULL,
        0xA18AE87BB3279895ULL, 0x6EDFDA6A35E48414ULL, 0x6B7D9D19825094A7ULL, 0xD41CFA55A4E86CBFULL,
        0xE5CAEDC9EA42C59CULL, 0xA36C351C0E6FC179ULL, 0x5181E4DE6FABBF89ULL, 0xFFF0C530184D17D4ULL,
        0x9D41EB1584045892ULL, 0x1C0D525028D73961ULL, 0xF178EC180CA8856AULL, 0x9A0571018EF811CDULL,
        0x4091A27C3EF5EFCCULL, 0x19AF15239F6329D2ULL, 0x347450EFF91EB990ULL, 0xE11B4A078DD27759ULL,
        0xB9561DE5FC601331ULL, 0x912F1F5A2DA993C0ULL, 0x1654DCB65BA2191AULL, 0x3E2DDE098A6B99EBULL,
        0x8A66D71E0F82E3FEULL, 0x8C51ADB7D55A08D7ULL, 0x4533E50F8941FF7FULL, 0x02E6DD67BD4859ECULL,
        0xE068AABA5DF6D52FULL, 0xC24826E3FF4A75A5ULL, 0x6C39070D88ACDDF8ULL, 0x6486548C4691A46FULL,
        0xD1BEBD26135C7C0CULL, 0xB30F93038F15334AULL, 0x82D9849FC1BF9A69ULL, 0x9C320BA85420FAE4ULL,
        0xFA528243AFF90767ULL, 0x9ED4D6CFE968A308ULL, 0xB825FD582C44B147ULL, 0x9B7691BC5EDCB3BBULL,
        0xC7EA619048FE6516ULL, 0x1063A61F817AF233ULL, 0x47D538683409A693ULL, 0x63C2CE984C6DED30ULL,
        0x2A9FDFD86C81D91DULL, 0x7B1E3B06032A6694ULL, 0x666089EBFBD9FD83ULL, 0x0A598EE67375207BULL,
        0x07449A140AFC495FULL, 0x2CA8A571B6593234ULL, 0x1F986F8A45BBC2FBULL, 0x381AA4A050B372C2ULL,
        0x5423A3ADD81FAF3AULL, 0x17273C0B8B86BB6CULL, 0xFE83258DC869B5A2ULL, 0x287902BFD1C980F1ULL,
        0xF5A94BD66B3837AFULL, 0x88800A79B2CABA12ULL, 0x55504310083B0D4CULL, 0xDF36940E07B9EEB2ULL,
        0x04D1A7CE6790B2C5ULL, 0x612413FFF125B4DCULL, 0x26F12B97C52C124FULL, 0x86082351A62F28ACULL,
        0xEF93632F9937E5E7ULL, 0x3507B052293A1BE6ULL, 0xE72C30AE570A9C70ULL, 0xD3586041AE1425E0ULL,
        0xDE4574B3D79D4CC4ULL, 0x92BA228040C5685AULL, 0xF00B0CA5DC8C271CULL, 0xBE1287F1F69C5A6EULL,
        0xF39E317FB1E0DC86ULL, 0x495D114020EC342DULL, 0x699B407E3F18CD4BULL, 0xDCA3A9D46AD51528ULL,
        0x0D1D14F279896924ULL, 0x0000000000000000ULL, 0x593EB75FA196C61EULL, 0x2E4E78160B116BD8ULL,
        0x6D4AE7B058887F8EULL, 0xE65FD013872E3E06ULL, 0x7A6DDBBBD30EC4E2ULL, 0xAC97FC89CAAEF1B1ULL,
        0x09CCB33C1E19DBE1ULL, 0x89F3EAC462EE1864ULL, 0x7770CF49AA87ADC6ULL, 0x56C57ECA6557F6D6ULL,
        0x03953DDA6D6CFB9AULL, 0x36928D884456E07CULL, 0x1EEB8F37959F608DULL, 0x31D6179C4EAAA923ULL,
        0x6FAC3AD7E5C02662ULL, 0x43049FA653991456ULL, 0xABD3669DC052B8EEULL, 0xAF02C153A7C20A2BULL,
        0x3CCB036E3723C007ULL, 0x93C9C23D90E1CA2CULL, 0xC33BC65E2F6ED7D3ULL, 0x4CFF56339758249EULL,
        0xB1E94E64325D6AA6ULL, 0x37E16D359472420AULL, 0x79F8E661BE623F78ULL, 0x5214D90402C74413ULL,
        0x482EF1FDF0C8965BULL, 0x13F69BC5EC1609A9ULL, 0x0E88292814E592BEULL, 0x4E198B542A107D72ULL,
        0xCCC00FCBEBAFE71BULL, 0x1B49C844222B703EULL, 0x2564164DA840E9D5ULL, 0x20C6513E1FF4F966ULL,
        0xBAC3203F910CE8ABULL, 0xF2EDD1C261C47EF0ULL, 0x814CB945ACD361F3ULL, 0x95FEB8944A392105ULL,
        0x5C9CF02C1622D6ADULL, 0x971865F3F77178E9ULL, 0xBD87BA2B9BF0A1F4ULL, 0x444005B259655D09ULL,
        0xED75BE48247FBC0BULL, 0x7596122E17CFF42AULL, 0xB44B091785E97A15ULL, 0x966B854E2755DA9FULL,
        0xEEE0839249134791ULL, 0x32432A4623C652B9ULL, 0xA8465B47AD3E4374ULL, 0xF8B45F2412B15E8BULL,
        0x2417F6F078644BA3ULL, 0xFB2162FE7FDDA511ULL, 0x4BBBCC279DA46DC1ULL, 0x0173E0BDD024A276ULL,
        0x22208C59A2BCA08AULL, 0x8FC4906DB836F34DULL, 0xE4B90D743A6667EAULL, 0x7147B5E0705F46EFULL,
        0x2782CB2A1508B039ULL, 0xEC065EF5F45B1E7DULL, 0x21B5B183CFD05B10ULL, 0xDBE733C060295C77ULL,
        0x9FA73672394C017EULL, 0xCF55321186C31C81ULL, 0xD8720E1A0D45A7EDULL, 0x3B8F997A3DDF8958ULL,
        0x3AFC79C7EDFB2B2EULL, 0xE9A4198643EF0ECEULL, 0x5F09CDF67B4E2D37ULL, 0x4F6A6BE9FA34DF04ULL,
        0xB6ADD47038A123F9ULL, 0x8D224D0A057EAAA1ULL, 0xC96248B85C1BF7A8ULL, 0xE3FD9760309A2EB5ULL,
        0x0B2A6E5BA351820DULL, 0xEB42C4E1FEA75722ULL, 0x948D58299A1D8373ULL, 0x7FCF9CC864BAD451ULL,
        0xA55B4FB5D4B72A50ULL, 0x08BF5381CE3D7997ULL, 0x46A6D8D5E42D04E5ULL, 0xD22B80FC7E308796ULL,
        0x57B69E77B57354A0ULL, 0x3969441D8097D0B4ULL, 0x3330CAFBF3E2F0CFULL, 0xE28E77DDE0BE8CC3ULL,
        0x62B12E259C494F46ULL, 0xA6CE726FB9DBD1CAULL, 0x41E242C1EED14DBAULL, 0x76032FF47AA30FB0ULL,
    },
    {
        0x45B268A93ACDE4CCULL, 0xAF7F0BE884549D08ULL, 0x048354B3C1468263ULL, 0x925435C2C80EFED2ULL,
        0xEE4E37F27FDFFBA7ULL, 0x167A33920C60F14DULL, 0xFB123B52EA03E584ULL, 0x4A0CAB53FDBB9007ULL,
        0x9DEAF6380F788A19ULL, 0xCB48EC558F0CB32AULL, 0xB59DC4B2D6FEF7E0ULL, 0xDCDBCA22F4F3ECB6ULL,
        0x11DF5813549A9C40ULL, 0xE33FDEDF568ACED3ULL, 0xA0C1C8124322E9C3ULL, 0x07A56B8158FA6D0DULL,
        0x77279579B1E1F3DDULL, 0xD9B18B74422AC004ULL, 0xB8EC2D9FFFABC294ULL, 0xF4ACF8A82D75914FULL,
        0x7BBF69B1EF2B6878ULL, 0xC4F62FAF487AC7E1ULL, 0x76CE809CC67E5D0CULL, 0x6711D88F92E4C14CULL,
        0x627B99D9243DEDFEULL, 0x234AA5C3DFB68B51ULL, 0x909B1F15262DBF6DULL, 0x4F66EA054B62BCB5ULL,
        0x1AE2CF5A52AA6AE8ULL, 0xBEA053FBD0CE0148ULL, 0xED6808C0E66314C9ULL, 0x43FE16CD15A82710ULL,
        0xCD049231A06970F6ULL, 0xE7BC8A6C97CC4CB0ULL, 0x337CE835FCB3B9C0ULL, 0x65DEF2587CC780F3ULL,
        0x52214EDE4132BB50ULL, 0x95F15E4390F493DFULL, 0x870839625DD2E0F1ULL, 0x41313C1AFB8B66AFULL,
        0x91720AF051B211BCULL, 0x477D427ED4EEA573ULL, 0x2E3B4CEEF6E3BE25ULL, 0x82627834EB0BCC43ULL,
        0x9C03E3DD78E724C8ULL, 0x2877328AD9867DF9ULL, 0x14B51945E243B0F2ULL, 0x574B0F88F7EB97E2ULL,
        0x88B6FA989AA4943AULL, 0x19C4F068CB168586ULL, 0x50EE6409AF11FAEFULL, 0x7DF317D5C04EABA4ULL,
        0x7A567C5498B4C6A9ULL, 0xB6BBFB804F42188EULL, 0x3CC22BCF3BC5CD0BULL, 0xD04336EAAA397713ULL,
        0xF02FAC1BEC33132CULL, 0x2506DBA7F0D3488DULL, 0xD7E65D6BF2C31A1EULL, 0x5EB9B2161FF820F5ULL,
        0x842E0650C46E0F9FULL, 0x716BEB1D9E843001ULL, 0xA933758CAB315ED4ULL, 0x3FE414FDA2792265ULL,
        0x27C9F1701EF00932ULL, 0x73A4C1CA70A771BEULL, 0x94184BA6E76B3D0EULL, 0x40D829FF8C14C87EULL,
        0x0FBEC3FAC77674CBULL, 0x3616A9634A6A9572ULL, 0x8F139119C25EF937ULL, 0xF545ED4D5AEA3F9EULL,
        0xE802499650BA387BULL, 0x6437E7BD0B582E22ULL, 0xE6559F89E053E261ULL, 0x80AD52E305288DFCULL,
        0x6DC55A23E34B9935ULL, 0xDE14E0F51AD0AD09ULL, 0xC6390578A659865EULL, 0x96D7617109487CB1ULL,
        0xE2D6CB3A21156002ULL, 0x01E915E5779FAED1ULL, 0xADB0213F6A77DCB7ULL, 0x9880B76EB9A1A6ABULL,
        0x5D9F8D248644CF9BULL, 0xFD5E4536C5662658ULL, 0xF1C6B9FE9BACBDFDULL, 0xEACD6341BE9979C4ULL,
        0xEFA7221708405576ULL, 0x510771ECD88E543EULL, 0xC2BA51CB671F043DULL, 0x0AD482AC71AF5879ULL,
        0xFE787A045CDAC936ULL, 0xB238AF338E049AEDULL, 0xBD866CC94972EE26ULL, 0x615DA6EBBD810290ULL,
        0x3295FDD08B2C1711ULL, 0xF834046073BF0AEAULL, 0xF3099329758FFC42ULL, 0x1CAEB13E7DCFA934ULL,
        0xBA2307481188832BULL, 0x24EFCE42874CE65CULL, 0x0E57D61FB0E9DA1AULL, 0xB3D1BAD6F99B343CULL,
        0xC0757B1C893C4582ULL, 0x2B510DB8403A9297ULL, 0x5C7698C1F1DB614AULL, 0x3E0D0118D5E68CB4ULL,
        0xD60F488E855CB4CFULL, 0xAE961E0DF3CB33D9ULL, 0x3A8E55AB14A00ED7ULL, 0x42170328623789C1ULL,
        0x838B6DD19C946292ULL, 0x895FEF7DED3B3AEBULL, 0xCFCBB8E64E4A3149ULL, 0x064C7E642F65C3DCULL,
        0x3D2B3E2A4C5A63DAULL, 0x5BD3F340A9210C47ULL, 0xB474D157A1615931ULL, 0xAC5934DA1DE87266ULL,
        0x6EE365117AF7765BULL, 0xC86ED36716B05C44ULL, 0x9BA6885C201D49C5ULL, 0xB905387A88346C45ULL,
        0x131072C4BAB9DDFFULL, 0xBF49461EA751AF99ULL, 0xD52977BC1CE05BA1ULL, 0xB0F785E46027DB52ULL,
        0x546D30BA6E57788CULL, 0x305AD707650F56AEULL, 0xC987C682612FF295ULL, 0xA5AB8944F5FBC571ULL,
        0x7ED528E759F244CAULL, 0x8DDCBBCE2C7DB888ULL, 0xAA154ABE328DB1BAULL, 0x1E619BE993ECE88BULL,
        0x09F2BD9EE813B717ULL, 0x7401AA4B285D1CB3ULL, 0x21858F143195CAEEULL, 0x48C381841398D1B8ULL,
        0xFCB750D3B2F98889ULL, 0x39A86A998D1CE1B9ULL, 0x1F888E0CE473465AULL, 0x7899568376978716ULL,
        0x02CF2AD7EE2341BFULL, 0x85C713B5B3F1A14EULL, 0xFF916FE12B4567E7ULL, 0x7C1A0230B7D10575ULL,
        0x0C98FCC85ECA9BA5ULL, 0xA3E7F720DA9E06ADULL, 0x6A6031A2BBB1F438ULL, 0x973E74947ED7D260ULL,
        0x2CF4663918C0FF9AULL, 0x5F50A7F368678E24ULL, 0x34D983B4A449D4CDULL, 0x68AF1B755592B587ULL,
        0x7F3C3D022E6DEA1BULL, 0xABFC5F5B45121F6BULL, 0x0D71E92D29553574ULL, 0xDFFDF5106D4F03D8ULL,
        0x081BA87B9F8C19C6ULL, 0xDB7EA1A3AC0981BBULL, 0xBBCA12AD66172DFAULL, 0x79704366010829C7ULL,
        0x179326777BFF5F9CULL, 0x0000000000000000ULL, 0xEB2476A4C906D715ULL, 0x724DD42F0738DF6FULL,
        0xB752EE6538DDB65FULL, 0x37FFBC863DF53BA3ULL, 0x8EFA84FCB5C157E6ULL, 0xE9EB5C73272596AAULL,
        0x1B0BDABF2535C439ULL, 0x86E12C872A4D4E20ULL, 0x9969A28BCE3E087AULL, 0xFAFB2EB79D9C4B55ULL,
        0x056A4156B6D92CB2ULL, 0x5A3AE6A5DEBEA296ULL, 0x22A3B026A8292580ULL, 0x53C85B3B36AD1581ULL,
        0xB11E900117B87583ULL, 0xC51F3A4A3FE56930ULL, 0xE019E1EDCF3621BDULL, 0xEC811D2591FCBA18ULL,
        0x445B7D4C4D524A1DULL, 0xA8DA6069DCAEF005ULL, 0x58F5CC72309DE329ULL, 0xD4C062596B7FF570ULL,
        0xCE22AD0339D59F98ULL, 0x591CD99747024DF8ULL, 0x8B90C5AA03187B54ULL, 0xF663D27FC356D0F0ULL,
        0xD8589E9135B56ED5ULL, 0x35309651D3D67A1CULL, 0x12F96721CD26732EULL, 0xD28C1C3D441A36ACULL,
        0x492A946164077F69ULL, 0x2D1D73DC6F5F514BULL, 0x6F0A70F40D68D88AULL, 0x60B4B30ECA1EAC41ULL,
        0xD36509D83385987DULL, 0x0B3D97490630F6A8ULL, 0x9ECCC90A96C46577ULL, 0xA20EE2C5AD01A87CULL,
        0xE49AB55E0E70A3DEULL, 0xA4429CA182646BA0ULL, 0xDA97B446DB962F6AULL, 0xCCED87D4D7F6DE27ULL,
        0x2AB8185D37A53C46ULL, 0x9F25DCEFE15BCBA6ULL, 0xC19C6EF9FEA3EB53ULL, 0xA764A3931BD884CEULL,
        0x2FD2590B817C10F4ULL, 0x56A21A6D80743933ULL, 0xE573A0BB79EF0D0FULL, 0x155C0CA095DC1E23ULL,
        0x6C2C4FC694D437E4ULL, 0x10364DF623053291ULL, 0xDD32DFC7836C4267ULL, 0x03263F3299BCEF6EULL,
        0x66F8CD6AE57B6F9DULL, 0x8C35AE2B5BE21659ULL, 0x31B3C2E21290F87FULL, 0x93BD2027BF915003ULL,
        0x69460E90220D1B56ULL, 0x299E276FAE19D328ULL, 0x63928C3C53A2432FULL, 0x7082FEF8E91B9ED0ULL,
        0xBC6F792C3EED40F7ULL, 0x4C40D537D2DE53DBULL, 0x75E8BFAE5FC2B262ULL, 0x4DA9C0D2A541FD0AULL,
        0x4E8FFFE03CFD1264ULL, 0x2620E495696FA7E3ULL, 0xE1F0F408B8A98F6CULL, 0xD1AA230FDDA6D9C2ULL,
        0xC7D0109DD1C6288FULL, 0x8A79D04F7487D585ULL, 0x4694579BA3710BA2ULL, 0x38417F7CFA834F68ULL,
        0x1D47A4DB0A5007E5ULL, 0x206C9AF1460A643FULL, 0xA128DDF734BD4712ULL, 0x8144470672B7232DULL,
        0xF2E086CC02105293ULL, 0x182DE58DBC892B57ULL, 0xCAA1F9B0F8931DFBULL, 0x6B892447CC2E5AE9ULL,
        0xF9DD11850420A43BULL, 0x4BE5BEB68A243ED6ULL, 0x5584255F19C8D65DULL, 0x3B67404E633FA006ULL,
        0xA68DB6766C472A1FULL, 0xF78AC79AB4C97E21ULL, 0xC353442E1080AAECULL, 0x9A4F9DB95782E714ULL,
    },
    {
        0x05BA7BC82C9B3220ULL, 0x31A54665F8B65E4FULL, 0xB1B651F77547F4D4ULL, 0x8BFA0D857BA46682ULL,
        0x85A96C5AA16A98BBULL, 0x990FAEF908EB79C9ULL, 0xA15E37A247F4A62DULL, 0x76857DCD5D27741EULL,
        0xF8C50B800A1820BCULL, 0xBE65DCB201F7A2B4ULL, 0x666D1B986F9426E7ULL, 0x4CC921BF53C4E648ULL,
        0x95410A0F93D9CA42ULL, 0x20CDCCAA647BA4EFULL, 0x429A4060890A1871ULL, 0x0C4EA4F69B32B38BULL,
        0xCCDA362DDE354CD3ULL, 0x96DC23BC7C5B2FA9ULL, 0xC309BB68AA851AB3ULL, 0xD26131A73648E013ULL,
        0x021DC52941FC4DB2ULL, 0xCD5ADAB7704BE48AULL, 0xA77965D984ED71E6ULL, 0x32386FD61734BBA4ULL,
        0xE82D6DD538AB7245ULL, 0x5C2147EA6177B4B1ULL, 0x5DA1AB70CF091CE8ULL, 0xAC907FCE72B8BDFFULL,
        0x57C85DFD972278A8ULL, 0xA4E44C6A6B6F940DULL, 0x3851995B4F1FDFE4ULL, 0x62578CCAED71BC9EULL,
        0xD9882BB0C01D2C0AULL, 0x917B9D5D113C503BULL, 0xA2C31E11A87643C6ULL, 0xE463C923A399C1CEULL,
        0xF71686C57EA876DCULL, 0x87B4A973E096D509ULL, 0xAF0D567D9D3A5814ULL, 0xB40C2A3F59DCC6F4ULL,
        0x3602F88495D121DDULL, 0xD3E1DD3D9836484AULL, 0xF945E71AA46688E5ULL, 0x7518547EB2A591F5ULL,
        0x9366587450C01D89ULL, 0x9EA81018658C065BULL, 0x4F54080CBC4603A3ULL, 0x2D0384C65137BF3DULL,
        0xDC325078EC861E2AULL, 0xEA30A8FC79573FF7ULL, 0x214D2030CA050CB6ULL, 0x65F0322B8016C30CULL,
        0x69BE96DD1B247087ULL, 0xDB95EE9981E161B8ULL, 0xD1FC1814D9CA05F8ULL, 0x820ED2BBCC0DE729ULL,
        0x63D76050430F14C7ULL, 0x3BCCB0E8A09D3A0FULL, 0x8E40764D573F54A2ULL, 0x39D175C1E16177BDULL,
        0x12F5A37C734F1F4BULL, 0xAB37C12F1FDFC26DULL, 0x5648B167395CD0F1ULL, 0x6C04ED1537BF42A7ULL,
        0xED97161D14304065ULL, 0x7D6C67DAAB72B807ULL, 0xEC17FA87BA4EE83CULL, 0xDFAF79CB0304FBC1ULL,
        0x733F060571BC463EULL, 0x78D61C1287E98A27ULL, 0xD07CF48E77B4ADA1ULL, 0xB9C262536C90DD26ULL,
        0xE2449B5860801605ULL, 0x8FC09AD7F941FCFBULL, 0xFAD8CEA94BE46D0EULL, 0xA343F28B0608EB9FULL,
        0x9B126BD04917347BULL, 0x9A92874AE7699C22ULL, 0x1B017C42C4E69EE0ULL, 0x3A4C5C720EE39256ULL,
        0x4B6E9F5E3EA399DAULL, 0x6BA353F45AD83D35ULL, 0xE7FEE0904C1B2425ULL, 0x22D009832587E95DULL,
        0x842980C00F1430E2ULL, 0xC6B3C0A0861E2893ULL, 0x087433A419D729F2ULL, 0x341F3DADD42D6C6FULL,
        0xEE0A3FAEFBB2A58EULL, 0x4AEE73C490DD3183ULL, 0xAAB72DB5B1A16A34ULL, 0xA92A04065E238FDFULL,
        0x7B4B35A1686B6FCCULL, 0x6A23BF6EF4A6956CULL, 0x191CB96B851AD352ULL, 0x55D598D4D6DE351AULL,
        0xC9604DE5F2AE7EF3ULL, 0x1CA6C2A3A981E172ULL, 0xDE2F9551AD7A5398ULL, 0x3025AAFF56C8F616ULL,
        0x15521D9D1E2860D9ULL, 0x506FE31CFA45073AULL, 0x189C55F12B647B0BULL, 0x0180EC9AAE7EA859ULL,
        0x7CEC8B40050C105EULL, 0x2350E5198BF94104ULL, 0xEF8AD33455CC0DD7ULL, 0x07A7BEE16D677F92ULL,
        0xE5E325B90DE76997ULL, 0x5A061591A26E637AULL, 0xB611EF1618208B46ULL, 0x09F4DF3EB7A981ABULL,
        0x1EBB078AE87DACC0ULL, 0xB791038CB65E231FULL, 0x0FD38D4574B05660ULL, 0x67EDF702C1EA8EBEULL,
        0xBA5F4BE0831238CDULL, 0xE3C477C2CEFEBE5CULL, 0x0DCE486C354C1BD2ULL, 0x8C5DB36416C31910ULL,
        0x26EA9ED1A7627324ULL, 0x039D29B3EF82E5EBULL, 0x9F28FC82CBF2AE02ULL, 0xA8AAE89CF05D2786ULL,
        0x431AACFA2774B028ULL, 0xCF471F9E31B7A938ULL, 0x581BD0B8E3922EC8ULL, 0xBC78199B400BEF06ULL,
        0x90FB71C7BF42F862ULL, 0x1F3BEB1046030499ULL, 0x683E7A47B55AD8DEULL, 0x988F4263A695D190ULL,
        0xD808C72A6E638453ULL, 0x0627527BC319D7CBULL, 0xEBB04466D72997AEULL, 0xE67E0C0AE2658C7CULL,
        0x14D2F107B056C880ULL, 0x7122C32C30400B8CULL, 0x8A7AE11FD5DACEDBULL, 0xA0DEDB38E98A0E74ULL,
        0xAD109354DCC615A6ULL, 0x0BE91A17F655CC19ULL, 0x8DDD5FFEB8BDB149ULL, 0xBFE53028AF890AEDULL,
        0xD65BA6F5B4AD7A6AULL, 0x7956F0882997227EULL, 0x10E8665532B352F9ULL, 0x0E5361DFDACEFE39ULL,
        0xCEC7F3049FC90161ULL, 0xFF62B561677F5F2EULL, 0x975CCF26D22587F0ULL, 0x51EF0F86543BAF63ULL,
        0x2F1E41EF10CBF28FULL, 0x52722635BBB94A88ULL, 0xAE8DBAE73344F04DULL, 0x410769D36688FD9AULL,
        0xB3AB94DE34BBB966ULL, 0x801317928DF1AA9BULL, 0xA564A0F0C5113C54ULL, 0xF131D4BEBDB1A117ULL,
        0x7F71A2F3EA8EF5B5ULL, 0x40878549C8F655C3ULL, 0x7EF14E6944F05DECULL, 0xD44663DCF55137D8ULL,
        0xF2ACFD0D523344FCULL, 0x0000000000000000ULL, 0x5FBC6E598EF5515AULL, 0x16CF342EF1AA8532ULL,
        0xB036BD6DDB395C8DULL, 0x13754FE6DD31B712ULL, 0xBBDFA77A2D6C9094ULL, 0x89E7C8AC3A582B30ULL,
        0x3C6B0E09CDFA459DULL, 0xC4AE0589C7E26521ULL, 0x49735A777F5FD468ULL, 0xCAFD64561D2C9B18ULL,
        0xDA1502032F9FC9E1ULL, 0x8867243694268369ULL, 0x3782141E3BAF8984ULL, 0x9CB5D53124704BE9ULL,
        0xD7DB4A6F1AD3D233ULL, 0xA6F989432A93D9BFULL, 0x9D3539AB8A0EE3B0ULL, 0x53F2CAAF15C7E2D1ULL,
        0x6E19283C76430F15ULL, 0x3DEBE2936384EDC4ULL, 0x5E3C82C3208BF903ULL, 0x33B8834CB94A13FDULL,
        0x6470DEB12E686B55ULL, 0x359FD1377A53C436ULL, 0x61CAA57902F35975ULL, 0x043A975282E59A79ULL,
        0xFD7F70482683129CULL, 0xC52EE913699CCD78ULL, 0x28B9FF0E7DAC8D1DULL, 0x5455744E78A09D43ULL,
        0xCB7D88CCB3523341ULL, 0x44BD121B4A13CFBAULL, 0x4D49CD25FDBA4E11ULL, 0x3E76CB208C06082FULL,
        0x3FF627BA2278A076ULL, 0xC28957F204FBB2EAULL, 0x453DFE81E46D67E3ULL, 0x94C1E6953DA7621BULL,
        0x2C83685CFF491764ULL, 0xF32C1197FC4DECA5ULL, 0x2B24D6BD922E68F6ULL, 0xB22B78449AC5113FULL,
        0x48F3B6EDD1217C31ULL, 0x2E9EAD75BEB55AD6ULL, 0x174FD8B45FD42D6BULL, 0x4ED4E4961238ABFAULL,
        0x92E6B4EEFEBEB5D0ULL, 0x46A0D7320BEF8208ULL, 0x47203BA8A5912A51ULL, 0x24F75BF8E69E3E96ULL,
        0xF0B1382413CF094EULL, 0xFEE259FBC901F777ULL, 0x276A724B091CDB7DULL, 0xBDF8F501EE75475FULL,
        0x599B3C224DEC8691ULL, 0x6D84018F99C1EAFEULL, 0x7498B8E41CDB39ACULL, 0xE0595E71217C5BB7ULL,
        0x2AA43A273C50C0AFULL, 0xF50B43EC3F543B6EULL, 0x838E3E2162734F70ULL, 0xC09492DB4507FF58ULL,
        0x72BFEA9FDFC2EE67ULL, 0x11688ACF9CCDFAA0ULL, 0x1A8190D86A9836B9ULL, 0x7ACBD93BC615C795ULL,
        0xC7332C3A286080CAULL, 0x863445E94EE87D50ULL, 0xF6966A5FD0D6DE85ULL, 0xE9AD814F96D5DA1CULL,
        0x70A22FB69E3EA3D5ULL, 0x0A69F68D582B6440ULL, 0xB8428EC9C2EE757FULL, 0x604A49E3AC8DF12CULL,
        0x5B86F90B0C10CB23ULL, 0xE1D9B2EB8F02F3EEULL, 0x29391394D3D22544ULL, 0xC8E0A17F5CD0D6AAULL,
        0xB58CC6A5F7A26EADULL, 0x8193FB08238F02C2ULL, 0xD5C68F465B2F9F81ULL, 0xFCFF9CD288FDBAC5ULL,
        0x77059157F359DC47ULL, 0x1D262E3907FF492BULL, 0xFB582233E59AC557ULL, 0xDDB2BCE242F8B673ULL,
        0x2577B76248E096CFULL, 0x6F99C4A6D83DA74CULL, 0xC1147E41EB795701ULL, 0xF48BAF76912A9337ULL,
    },
    {
        0x3EF29D249B2C0A19ULL, 0xE9E16322B6F8622FULL, 0x5536994047757F7AULL, 0x9F4D56D5A47B0B33ULL,
        0x822567466AA1174CULL, 0xB8F5057DEB082FB2ULL, 0xCC48C10BF4475F53ULL, 0x373088D4275DEC3AULL,
        0x968F4325180AED10ULL, 0x173D232CF7016151ULL, 0xAE4ED09F946FCC13ULL, 0xFD4B4741C4539873ULL,
        0x1B5B3F0DD9933765ULL, 0x2FFCB0967B644052ULL, 0xE02376D20A89840CULL, 0xA3AE3A70329B18D7ULL,
        0x419CBD2335DE8526ULL, 0xFAFEBF115B7C3199ULL, 0x0397074F85AA9B0DULL, 0xC58AD4FB4836B970ULL,
        0xBEC60BE3FC4104A8ULL, 0x1EFF36DC4B708772ULL, 0x131FDC33ED8453B6ULL, 0x0844E33E341764D3ULL,
        0x0FF11B6EAB38CD39ULL, 0x64351F0A7761B85AULL, 0x3B5694F509CFBA0EULL, 0x30857084B87245D0ULL,
        0x47AFB3BD2297AE3CULL, 0xF2BA5C2F6F6B554AULL, 0x74BDC4761F4F70E1ULL, 0xCFDFC64471EDC45EULL,
        0xE610784C1DC0AF16ULL, 0x7ACA29D63C113F28ULL, 0x2DED411776A859AFULL, 0xAC5F211E99A3D5EEULL,
        0xD484F949A87EF33BULL, 0x3CE36CA596E013E4ULL, 0xD120F0983A9D432CULL, 0x6BC40464DC597563ULL,
        0x69D5F5E5D1956C9EULL, 0x9AE95F043698BB24ULL, 0xC9ECC8DA66A4EF44ULL, 0xD69508C8A5B2EAC6ULL,
        0xC40C2235C0503B80ULL, 0x38C193BA8C652103ULL, 0x1CEEC75D46BC9E8FULL, 0xD331011937515AD1ULL,
        0xD8E2E56886ECA50FULL, 0xB137108D5779C991ULL, 0x709F3B6905CA4206ULL, 0x4FEB50831680CAEFULL,
        0xEC456AF3241BD238ULL, 0x58D673AFE181ABBEULL, 0x242F54E7CAD9BF8CULL, 0x0211F1810DCC19FDULL,
        0x90BC4DBB0F43C60AULL, 0x9518446A9DA0761DULL, 0xA1BFCBF13F57012AULL, 0x2BDE4F8961E172B5ULL,
        0x27B853A84F732481ULL, 0xB0B1E643DF1F4B61ULL, 0x18CC38425C39AC68ULL, 0xD2B7F7D7BF37D821ULL,
        0x3103864A3014C720ULL, 0x14AA246372ABFA5CULL, 0x6E600DB54EBAC574ULL, 0x394765740403A3F3ULL,
        0x09C215F0BC71E623ULL, 0x2A58B947E987F045ULL, 0x7B4CDF18B477BDD8ULL, 0x9709B5EB906C6FE0ULL,
        0x73083C268060D90BULL, 0xFEDC400E41F9037EULL, 0x284948C6E44BE9B8ULL, 0x728ECAE808065BFBULL,
        0x06330E9E17492B1AULL, 0x5950856169E7294EULL, 0xBAE4F4FCE6C4364FULL, 0xCA7BCF95E30E7449ULL,
        0x7D7FD186A33E96C2ULL, 0x52836110D85AD690ULL, 0x4DFAA1021B4CD312ULL, 0x913ABB75872544FAULL,
        0xDD46ECB9140F1518ULL, 0x3D659A6B1E869114ULL, 0xC23F2CABD719109AULL, 0xD713FE062DD46836ULL,
        0xD0A60656B2FBC1DCULL, 0x221C5A79DD909496ULL, 0xEFD26DBCA1B14935ULL, 0x0E77EDA0235E4FC9ULL,
        0xCBFD395B6B68F6B9ULL, 0x0DE0EAEFA6F4D4C4ULL, 0x0422FF1F1A8532E7ULL, 0xF969B85EDED6AA94ULL,
        0x7F6E2007AEF28F3FULL, 0x3AD0623B81A938FEULL, 0x6624EE8B7AADA1A7ULL, 0xB682E8DDC856607BULL,
        0xA78CC56F281E2A30ULL, 0xC79B257A45FAA08DULL, 0x5B4174E0642B30B3ULL, 0x5F638BFF7EAE0254ULL,
        0x4BC9AF9C0C05F808ULL, 0xCE59308AF98B46AEULL, 0x8FC58DA9CC55C388ULL, 0x803496C7676D0EB1ULL,
        0xF33CAAE1E70DD7BAULL, 0xBB6202326EA2B4BFULL, 0xD5020F87201871CBULL, 0x9D5CA754A9B712CEULL,
        0x841669D87DE83C56ULL, 0x8A6184785EB6739FULL, 0x420BBA6CB0741E2BULL, 0xF12D5B60EAC1CE47ULL,
        0x76AC35F71283691CULL, 0x2C6BB7D9FECEDB5FULL, 0xFCCDB18F4C351A83ULL, 0x1F79C012C3160582ULL,
        0xF0ABADAE62A74CB7ULL, 0xE1A5801C82EF06FCULL, 0x67A21845F2CB2357ULL, 0x5114665F5DF04D9DULL,
        0xBF40FD2D74278658ULL, 0xA0393D3FB73183DAULL, 0x05A409D192E3B017ULL, 0xA9FB28CF0B4065F9ULL,
        0x25A9A22942BF3D7CULL, 0xDB75E22703463E02ULL, 0xB326E10C5AB5D06CULL, 0xE7968E8295A62DE6ULL,
        0xB973F3B3636EAD42ULL, 0xDF571D3819C30CE5ULL, 0xEE549B7229D7CBC5ULL, 0x12992AFD65E2D146ULL,
        0xF8EF4E9056B02864ULL, 0xB7041E134030E28BULL, 0xC02EDD2ADAD50967ULL, 0x932B4AF48AE95D07ULL,
        0x6FE6FB7BC6DC4784ULL, 0x239AACB755F61666ULL, 0x401A4BEDBDB807D6ULL, 0x485EA8D389AF6305ULL,
        0xA41BC220ADB4B13DULL, 0x753B32B89729F211ULL, 0x997E584BB3322029ULL, 0x1D683193CEDA1C7FULL,
        0xFF5AB6C0C99F818EULL, 0x16BBD5E27F67E3A1ULL, 0xA59D34EE25D233CDULL, 0x98F8AE853B54A2D9ULL,
        0x6DF70AFACB105E79ULL, 0x795D2E99B9BBA425ULL, 0x8E437B6744334178ULL, 0x0186F6CE886682F0ULL,
        0xEBF092A3BB347BD2ULL, 0xBCD7FA62F18D1D55ULL, 0xADD9D7D011C5571EULL, 0x0BD3E471B1BDFFDEULL,
        0xAA6C2F808EEAFEF4ULL, 0x5EE57D31F6C880A4ULL, 0xF50FA47FF044FCA0ULL, 0x1ADDC9C351F5B595ULL,
        0xEA76646D3352F922ULL, 0x0000000000000000ULL, 0x85909F16F58EBEA6ULL, 0x46294573AAF12CCCULL,
        0x0A5512BF39DB7D2EULL, 0x78DBD85731DD26D5ULL, 0x29CFBE086C2D6B48ULL, 0x218B5D36583A0F9BULL,
        0x152CD2ADFACD78ACULL, 0x83A39188E2C795BCULL, 0xC3B9DA655F7F926AULL, 0x9ECBA01B2C1D89C3ULL,
        0x07B5F8509F2FA9EAULL, 0x7EE8D6C926940DCFULL, 0x36B67E1AAF3B6ECAULL, 0x86079859702425ABULL,
        0xFB7849DFD31AB369ULL, 0x4C7C57CC932A51E2ULL, 0xD96413A60E8A27FFULL, 0x263EA566C715A671ULL,
        0x6C71FC344376DC89ULL, 0x4A4F595284637AF8ULL, 0xDAF314E98B20BCF2ULL, 0x572768C14AB96687ULL,
        0x1088DB7C682EC8BBULL, 0x887075F9537A6A62ULL, 0x2E7A4658F302C2A2ULL, 0x619116DBE582084DULL,
        0xA87DDE018326E709ULL, 0xDCC01A779C6997E8ULL, 0xEDC39C3DAC7D50C8ULL, 0xA60A33A1A078A8C0ULL,
        0xC1A82BE452B38B97ULL, 0x3F746BEA134A88E9ULL, 0xA228CCBEBAFD9A27ULL, 0xABEAD94E068C7C04ULL,
        0xF48952B178227E50ULL, 0x5CF48CB0FB049959ULL, 0x6017E0156DE48ABDULL, 0x4438B4F2A73D3531ULL,
        0x8C528AE649FF5885ULL, 0xB515EF924DFCFB76ULL, 0x0C661C212E925634ULL, 0xB493195CC59A7986ULL,
        0x9CDA519A21D1903EULL, 0x32948105B5BE5C2DULL, 0x194ACE8CD45F2E98ULL, 0x438D4CA238129CDBULL,
        0x9B6FA9CABEFE39D4ULL, 0x81B26009EF0B8C41ULL, 0xDED1EBF691A58E15ULL, 0x4E6DA64D9EE6481FULL,
        0x54B06F8ECF13FD8AULL, 0x49D85E1D01C9E1F5ULL, 0xAFC826511C094EE3ULL, 0xF698A33075EE67ADULL,
        0x5AC7822EEC4DB243ULL, 0x8DD47C28C199DA75ULL, 0x89F68337DB1CE892ULL, 0xCDCE37C57C21DDA3ULL,
        0x530597DE503C5460ULL, 0x6A42F2AA543FF793ULL, 0x5D727A7E73621BA9ULL, 0xE232875307459DF1ULL,
        0x56A19E0FC2DFE477ULL, 0xC61DD3B4CD9C227DULL, 0xE5877F03986A341BULL, 0x949EB2A415C6F4EDULL,
        0x6206119460289340ULL, 0x6380E75AE84E11B0ULL, 0x8BE772B6D6D0F16FULL, 0x50929091D596CF6DULL,
        0xE86795EC3E9EE0DFULL, 0x7CF927482B581432ULL, 0xC86A3E14EEC26DB4ULL, 0x7119CDA78DACC0F6ULL,
        0xE40189CD100CB6EBULL, 0x92ADBC3A028FDFF7ULL, 0xB2A017C2D2D3529CULL, 0x200DABF8D05C8D6BULL,
        0x34A78F9BA2F77737ULL, 0xE3B4719D8F231F01ULL, 0x45BE423C2F5BB7C1ULL, 0xF71E55FEFD88E55DULL,
        0x6853032B59F3EE6EULL, 0x65B3E9C4FF073AAAULL, 0x772AC3399AE5EBECULL, 0x87816E97F842A75BULL,
        0x110E2DB2E0484A4BULL, 0x331277CB3DD8DEDDULL, 0xBD510CAC79EB9FA5ULL, 0x352179552A91F5C7ULL,
    },
    {
        0x8AB0A96846E06A6DULL, 0x43C7E80B4BF0B33AULL, 0x08C9B3546B161EE5ULL, 0x39F1C235EBA990BEULL,
        0xC1BEF2376606C7B2ULL, 0x2C209233614569AAULL, 0xEB01523B6FC3289AULL, 0x946953AB935ACEDDULL,
        0x272838F63E13340EULL, 0x8B0455ECA12BA052ULL, 0x77A1B2C4978FF8A2ULL, 0xA55122CA13E54086ULL,
        0x2276135862D3F1CDULL, 0xDB8DDFDE08B76CFEULL, 0x5D1E12C89E4A178AULL, 0x0E56816B03969867ULL,
        0xEE5F79953303ED59ULL, 0xAFED748BAB78D71DULL, 0x6D929F2DF93E53EEULL, 0xF5D8A8F8BA798C2AULL,
        0xF619B1698E39CF6BULL, 0x95DDAF2F749104E2ULL, 0xEC2A9C80E0886427ULL, 0xCE5C8FD8825B95EAULL,
        0xC4E0D9993AC60271ULL, 0x4699C3A5173076F9ULL, 0x3D1B151F50A29F42ULL, 0x9ED505EA2BC75946ULL,
        0x34665ACFDC7F4B98ULL, 0x61B1FB53292342F7ULL, 0xC721C0080E864130ULL, 0x8693CD1696FD7B74ULL,
        0x872731927136B14BULL, 0xD3446C8A63A1721BULL, 0x669A35E8A6680E4AULL, 0xCAB658F239509A16ULL,
        0xA4E5DE4EF42E8AB9ULL, 0x37A7435EE83F08D9ULL, 0x134E6239E26C7F96ULL, 0x82791A3C2DF67488ULL,
        0x3F6EF00A8329163CULL, 0x8E5A7E42FDEB6591ULL, 0x5CAAEE4C7981DDB5ULL, 0x19F234785AF1E80DULL,
        0x255DDDE3ED98BD70ULL, 0x50898A32A99CCCACULL, 0x28CA4519DA4E6656ULL, 0xAE59880F4CB31D22ULL,
        0x0D9798FA37D6DB26ULL, 0x32F968F0B4FFCD1AULL, 0xA00F09644F258545ULL, 0xFA3AD5175E24DE72ULL,
        0xF46C547C5DB24615ULL, 0x713E80FBFF0F7E20ULL, 0x7843CF2B73D2AAFAULL, 0xBD17EA36AEDF62B4ULL,
        0xFD111BACD16F92CFULL, 0x4ABAA7DBC72D67E0ULL, 0xB3416B5DAD49FAD3ULL, 0xBCA316B24914A88BULL,
        0x15D150068AECF914ULL, 0xE27C1DEBE31EFC40ULL, 0x4FE48C759BEDA223ULL, 0x7EDCFD141B522C78ULL,
        0x4E5070F17C26681CULL, 0xE696CAC15815F3BCULL, 0x35D2A64B3BB481A7ULL, 0x800CFF29FE7DFDF6ULL,
        0x1ED9FAC3D5BAA4B0ULL, 0x6C2663A91EF599D1ULL, 0x03C1199134404341ULL, 0xF7AD4DED69F20554ULL,
        0xCD9D9649B61BD6ABULL, 0xC8C3BDE7EADB1368ULL, 0xD131899FB02AFB65ULL, 0x1D18E352E1FAE7F1ULL,
        0xDA39235AEF7CA6C1ULL, 0xA1BBF5E0A8EE4F7AULL, 0x91377805CF9A0B1EULL, 0x3138716180BF8E5BULL,
        0xD9F83ACBDB3CE580ULL, 0x0275E515D38B897EULL, 0x472D3F21F0FBBCC6ULL, 0x2D946EB7868EA395ULL,
        0xBA3C248D21942E09ULL, 0xE7223645BFDE3983ULL, 0xFF64FEB902E41BB1ULL, 0xC97741630D10D957ULL,
        0xC3CB1722B58D4ECCULL, 0xA27AEC719CAE0C3BULL, 0x99FECB51A48C15FBULL, 0x1465AC826D27332BULL,
        0xE1BD047AD75EBF01ULL, 0x79F733AF941960C5ULL, 0x672EC96C41A3C475ULL, 0xC27FEBA6524684F3ULL,
        0x64EFD0FD75E38734ULL, 0xED9E60040743AE18ULL, 0xFB8E2993B9EF144DULL, 0x38453EB10C625A81ULL,
        0x6978480742355C12ULL, 0x48CF42CE14A6EE9EULL, 0x1CAC1FD606312DCEULL, 0x7B82D6BA4792E9BBULL,
        0x9D141C7B1F871A07ULL, 0x5616B80DC11C4A2EULL, 0xB849C198F21FA777ULL, 0x7CA91801C8D9A506ULL,
        0xB1348E487EC273ADULL, 0x41B20D1E987B3A44ULL, 0x7460AB55A3CFBBE3ULL, 0x84E628034576F20AULL,
        0x1B87D16D897A6173ULL, 0x0FE27DEFE45D5258ULL, 0x83CDE6B8CA3DBEB7ULL, 0x0C23647ED01D1119ULL,
        0x7A362A3EA0592384ULL, 0xB61F40F3F1893F10ULL, 0x75D457D1440471DCULL, 0x4558DA34237035B8ULL,
        0xDCA6116587FC2043ULL, 0x8D9B67D3C9AB26D0ULL, 0x2B0B5C88EE0E2517ULL, 0x6FE77A382AB5DA90ULL,
        0x269CC472D9D8FE31ULL, 0x63C41E46FAA8CB89ULL, 0xB7ABBC771642F52FULL, 0x7D1DE4852F126F39ULL,
        0xA8C6BA3024339BA0ULL, 0x600507D7CEE888C8ULL, 0x8FEE82C61A20AFAEULL, 0x57A2448926D78011ULL,
        0xFCA5E72836A458F0ULL, 0x072BCEBB8F4B4CBDULL, 0x497BBE4AF36D24A1ULL, 0x3CAFE99BB769557DULL,
        0x12FA9EBD05A7B5A9ULL, 0xE8C04BAA5B836BDBULL, 0x4273148FAC3B7905ULL, 0x908384812851C121ULL,
        0xE557D3506C55B0FDULL, 0x72FF996ACB4F3D61ULL, 0x3EDA0C8E64E2DC03ULL, 0xF0868356E6B949E9ULL,
        0x04EAD72ABB0B0FFCULL, 0x17A4B5135967706AULL, 0xE3C8E16F04D5367FULL, 0xF84F30028DAF570CULL,
        0x1846C8FCBD3A2232ULL, 0x5B8120F7F6CA9108ULL, 0xD46FA231ECEA3EA6ULL, 0x334D947453340725ULL,
        0x58403966C28AD249ULL, 0xBED6F3A79A9F21F5ULL, 0x68CCB483A5FE962DULL, 0xD085751B57E1315AULL,
        0xFED0023DE52FD18EULL, 0x4B0E5B5F20E6ADDFULL, 0x1A332DE96EB1AB4CULL, 0xA3CE10F57B65C604ULL,
        0x108F7BA8D62C3CD7ULL, 0xAB07A3A11073D8E1ULL, 0x6B0DAD1291BED56CULL, 0xF2F366433532C097ULL,
        0x2E557726B2CEE0D4ULL, 0x0000000000000000ULL, 0xCB02A476DE9B5029ULL, 0xE4E32FD48B9E7AC2ULL,
        0x734B65EE2C84F75EULL, 0x6E5386BCCD7E10AFULL, 0x01B4FC84E7CBCA3FULL, 0xCFE8735C65905FD5ULL,
        0x3613BFDA0FF4C2E6ULL, 0x113B872C31E7F6E8ULL, 0x2FE18BA255052AEBULL, 0xE974B72EBC48A1E4ULL,
        0x0ABC5641B89D979BULL, 0xB46AA5E62202B66EULL, 0x44EC26B0C4BBFF87ULL, 0xA6903B5B27A503C7ULL,
        0x7F680190FC99E647ULL, 0x97A84A3AA71A8D9CULL, 0xDD12EDE16037EA7CULL, 0xC554251DDD0DC84EULL,
        0x88C54C7D956BE313ULL, 0x4D91696048662B5DULL, 0xB08072CC9909B992ULL, 0xB5DE5962C5C97C51ULL,
        0x81B803AD19B637C9ULL, 0xB2F597D94A8230ECULL, 0x0B08AAC55F565DA4ULL, 0xF1327FD2017283D6ULL,
        0xAD98919E78F35E63ULL, 0x6AB9519676751F53ULL, 0x24E921670A53774FULL, 0xB9FD3D1C15D46D48ULL,
        0x92F66194FBDA485FULL, 0x5A35DC7311015B37ULL, 0xDED3F4705477A93DULL, 0xC00A0EB381CD0D8DULL,
        0xBB88D809C65FE436ULL, 0x16104997BEACBA55ULL, 0x21B70AC95693B28CULL, 0x59F4C5E225411876ULL,
        0xD5DB5EB50B21F499ULL, 0x55D7A19CF55C096FULL, 0xA97246B4C3F8519FULL, 0x8552D487A2BD3835ULL,
        0x54635D181297C350ULL, 0x23C2EFDC85183BF2ULL, 0x9F61F96ECC0C9379ULL, 0x534893A39DDC8FEDULL,
        0x5EDF0B59AA0A54CBULL, 0xAC2C6D1A9F38945CULL, 0xD7AEBBA0D8AA7DE7ULL, 0x2ABFA00C09C5EF28ULL,
        0xD84CC64F3CF72FBFULL, 0x2003F64DB15878B3ULL, 0xA724C7DFC06EC9F8ULL, 0x069F323F68808682ULL,
        0xCC296ACD51D01C94ULL, 0x055E2BAE5CC0C5C3ULL, 0x6270E2C21D6301B6ULL, 0x3B842720382219C0ULL,
        0xD2F0900E846AB824ULL, 0x52FC6F277A1745D2ULL, 0xC6953C8CE94D8B0FULL, 0xE009F8FE3095753EULL,
        0x655B2C7992284D0BULL, 0x984A37D54347DFC4ULL, 0xEAB5AEBF8808E2A5ULL, 0x9A3FD2C090CC56BAULL,
        0x9CA0E0FFF84CD038ULL, 0x4C2595E4AFADE162ULL, 0xDF6708F4B3BC6302ULL, 0xBF620F237D54EBCAULL,
        0x93429D101C118260ULL, 0x097D4FD08CDDD4DAULL, 0x8C2F9B572E60ECEFULL, 0x708A7C7F18C4B41FULL,
        0x3A30DBA4DFE9D3FFULL, 0x4006F19A7FB0F07BULL, 0x5F6BF7DD4DC19EF4ULL, 0x1F6D064732716E8FULL,
        0xF9FBCC866A649D33ULL, 0x308C8DE567744464ULL, 0x8971B0F972A0292CULL, 0xD61A47243F61B7D8ULL,
        0xEFEB8511D4C82766ULL, 0x961CB6BE40D147A3ULL, 0xAAB35F25F7B812DEULL, 0x76154E407044329DULL,
        0x513D76B64E570693ULL, 0xF3479AC7D2F90AA8ULL, 0x9B8B2E4477079C85ULL, 0x297EB99D3D85AC69ULL,
    },
    {
        0x7E37E62DFC7D40C3ULL, 0x776F25A4EE939E5BULL, 0xE045C850DD8FB5ADULL, 0x86ED5BA711FF1952ULL,
        0xE91D0BD9CF616B35ULL, 0x37E0AB256E408FFBULL, 0x9607F6C031025A7AULL, 0x0B02F5E116D23C9DULL,
        0xF3D8486BFB50650CULL, 0x621CFF27C40875F5ULL, 0x7D40CB71FA5FD34AULL, 0x6DAA6616DAA29062ULL,
        0x9F5F354923EC84E2ULL, 0xEC847C3DC507C3B3ULL, 0x025A3668043CE205ULL, 0xA8BF9E6C4DAC0B19ULL,
        0xFA808BE2E9BEBB94ULL, 0xB5B99C5277C74FA3ULL, 0x78D9BC95F0397BCCULL, 0xE332E50CDBAD2624ULL,
        0xC74FCE129332797EULL, 0x1729ECEB2EA709ABULL, 0xC2D6B9F69954D1F8ULL, 0x5D898CBFBAB8551AULL,
        0x859A76FB17DD8ADBULL, 0x1BE85886362F7FB5ULL, 0xF6413F8FF136CD8AULL, 0xD3110FA5BBB7E35CULL,
        0x0A2FEED514CC4D11ULL, 0xE83010EDCD7F1AB9ULL, 0xA1E75DE55F42D581ULL, 0xEEDE4A55C13B21B6ULL,
        0xF2F5535FF94E1480ULL, 0x0CC1B46D1888761EULL, 0xBCE15FDB6529913BULL, 0x2D25E8975A7181C2ULL,
        0x71817F1CE2D7A554ULL, 0x2E52C5CB5C53124BULL, 0xF9F7A6BEEF9C281DULL, 0x9E722E7D21F2F56EULL,
        0xCE170D9B81DCA7E6ULL, 0x0E9B82051CB4941BULL, 0x1E712F623C49D733ULL, 0x21E45CFA42F9F7DCULL,
        0xCB8E7A7F8BBA0F60ULL, 0x8E98831A010FB646ULL, 0x474CCF0D8E895B23ULL, 0xA99285584FB27A95ULL,
        0x8CC2B57205335443ULL, 0x42D5B8E984EFF3A5ULL, 0x012D1B34021E718CULL, 0x57A6626AAE74180BULL,
        0xFF19FC06E3D81312ULL, 0x35BA9D4D6A7C6DFEULL, 0xC9D44C178F86ED65ULL, 0x506523E6A02E5288ULL,
        0x03772D5C06229389ULL, 0x8B01F4FE0B691EC0ULL, 0xF8DABD8AED825991ULL, 0x4C4E3AEC985B67BEULL,
        0xB10DF0827FBF96A9ULL, 0x6A69279AD4F8DAE1ULL, 0xE78689DCD3D5FF2EULL, 0x812E1A2B1FA553D1ULL,
        0xFBAD90D6EBA0CA18ULL, 0x1AC543B234310E39ULL, 0x1604F7DF2CB97827ULL, 0xA6241C6951189F02ULL,
        0x753513CCEAAF7C5EULL, 0x64F2A59FC84C4EFAULL, 0x247D2B1E489F5F5AULL, 0xDB64D718AB474C48ULL,
        0x79F4A7A1F2270A40ULL, 0x1573DA832A9BEBAEULL, 0x3497867968621C72ULL, 0x514838D2A2302304ULL,
        0xF0AF6537FD72F685ULL, 0x1D06023E3A6B44BAULL, 0x678588C3CE6EDD73ULL, 0x66A893F7CC70ACFFULL,
        0xD4D24E29B5EDA9DFULL, 0x3856321470EA6A6CULL, 0x07C3418C0E5A4A83ULL, 0x2BCBB22F5635BACDULL,
        0x04B46CD00878D90AULL, 0x06EE5AB80C443B0FULL, 0x3B211F4876C8F9E5ULL, 0x0958C38912EEDE98ULL,
        0xD14B39CDBF8B0159ULL, 0x397B292072F41BE0ULL, 0x87C0409313E168DEULL, 0xAD26E98847CAA39FULL,
        0x4E140C849C6785BBULL, 0xD5FF551DB7F3D853ULL, 0xA0CA46D15D5CA40DULL, 0xCD6020C787FE346FULL,
        0x84B76DCF15C3FB57ULL, 0xDEFDA0FCA121E4CEULL, 0x4B8D7B6096012D3DULL, 0x9AC642AD298A2C64ULL,
        0x0875D8BD10F0AF14ULL, 0xB357C6EA7B8374ACULL, 0x4D6321D89A451632ULL, 0xEDA96709C719B23FULL,
        0xF76C24BBF328BC06ULL, 0xC662D526912C08F2ULL, 0x3CE25EC47892B366ULL, 0xB978283F6F4F39BDULL,
        0xC08C8F9E9D6833FDULL, 0x4F3917B09E79F437ULL, 0x593DE06FB2C08C10ULL, 0xD6887841B1D14BDAULL,
        0x19B26EEE32139DB0ULL, 0xB494876675D93E2FULL, 0x825937771987C058ULL, 0x90E9AC783D466175ULL,
        0xF1827E03FF6C8709ULL, 0x945DC0A8353EB87FULL, 0x4516F9658AB5B926ULL, 0x3F9573987EB020EFULL,
        0xB855330B6D514831ULL, 0x2AE6A91B542BCB41ULL, 0x6331E413C6160479ULL, 0x408F8E8180D311A0ULL,
        0xEFF35161C325503AULL, 0xD06622F9BD9570D5ULL, 0x8876D9A20D4B8D49ULL, 0xA5533135573A0C8BULL,
        0xE168D364DF91C421ULL, 0xF41B09E7F50A2F8FULL, 0x12B09B0F24C1A12DULL, 0xDA49CC2CA9593DC4ULL,
        0x1F5C34563E57A6BFULL, 0x54D14F36A8568B82ULL, 0xAF7CDFE043F6419AULL, 0xEA6A2685C943F8BCULL,
        0xE5DCBFB4D7E91D2BULL, 0xB27ADDDE799D0520ULL, 0x6B443CAED6E6AB6DULL, 0x7BAE91C9F61BE845ULL,
        0x3EB868AC7CAE5163ULL, 0x11C7B65322E332A4ULL, 0xD23C1491B9A992D0ULL, 0x8FB5982E0311C7CAULL,
        0x70AC6428E0C9D4D8ULL, 0x895BC2960F55FCC5ULL, 0x76423E90EC8DEFD7ULL, 0x6FF0507EDE9E7267ULL,
        0x3DCF45F07A8CC2EAULL, 0x4AA06054941F5CB1ULL, 0x5810FB5BB0DEFD9CULL, 0x5EFEA1E3BC9AC693ULL,
        0x6EDD4B4ADC8003EBULL, 0x741808F8E8B10DD2ULL, 0x145EC1B728859A22ULL, 0x28BC9F7350172944ULL,
        0x270A06424EBDCCD3ULL, 0x972AEDF4331C2BF6ULL, 0x059977E40A66A886ULL, 0x2550302A4A812ED6ULL,
        0xDD8A8DA0A7037747ULL, 0xC515F87A970E9B7BULL, 0x3023EAA9601AC578ULL, 0xB7E3AA3A73FBADA6ULL,
        0x0FB699311EAAE597ULL, 0x0000000000000000ULL, 0x310EF19D6204B4F4ULL, 0x229371A644DB6455ULL,
        0x0DECAF591A960792ULL, 0x5CA4978BB8A62496ULL, 0x1C2B190A38753536ULL, 0x41A295B582CD602CULL,
        0x3279DCC16426277DULL, 0xC1A194AA9F764271ULL, 0x139D803B26DFD0A1ULL, 0xAE51C4D441E83016ULL,
        0xD813FA44AD65DFC1ULL, 0xAC0BF2BC45D4D213ULL, 0x23BE6A9246C515D9ULL, 0x49D74D08923DCF38ULL,
        0x9D05032127D066E7ULL, 0x2F7FDEFF5E4D63C7ULL, 0xA47E2A0155247D07ULL, 0x99B16FF12FA8BFEDULL,
        0x4661D4398C972AAFULL, 0xDFD0BBC8A33F9542ULL, 0xDCA79694A51D06CBULL, 0xB020EBB67DA1E725ULL,
        0xBA0F0563696DAA34ULL, 0xE4F1A480D5F76CA7ULL, 0xC438E34E9510EAF7ULL, 0x939E81243B64F2FCULL,
        0x8DEFAE46072D25CFULL, 0x2C08F3A3586FF04EULL, 0xD7A56375B3CF3A56ULL, 0x20C947CE40E78650ULL,
        0x43F8A3DD86F18229ULL, 0x568B795EAC6A6987ULL, 0x8003011F1DBB225DULL, 0xF53612D3F7145E03ULL,
        0x189F75DA300DEC3CULL, 0x9570DB9C3720C9F3ULL, 0xBB221E576B73DBB8ULL, 0x72F65240E4F536DDULL,
        0x443BE25188ABC8AAULL, 0xE21FFE38D9B357A8ULL, 0xFD43CA6EE7E4F117ULL, 0xCAA3614B89A47EECULL,
        0xFE34E732E1C6629EULL, 0x83742C431B99B1D4ULL, 0xCF3A16AF83C2D66AULL, 0xAAE5A8044990E91CULL,
        0x26271D764CA3BD5FULL, 0x91C4B74C3F5810F9ULL, 0x7C6DD045F841A2C6ULL, 0x7F1AFD19FE63314FULL,
        0xC8F957238D989CE9ULL, 0xA709075D5306EE8EULL, 0x55FC5402AA48FA0EULL, 0x48FA563C9023BEB4ULL,
        0x65DFBEABCA523F76ULL, 0x6C877D22D8BCE1EEULL, 0xCC4D3BF385E045E3ULL, 0xBEBB69B36115733EULL,
        0x10EAAD6720FD4328ULL, 0xB6CEB10E71E5DC2AULL, 0xBDCC44EF6737E0B7ULL, 0x523F158EA412B08DULL,
        0x989C74C52DB6CE61ULL, 0x9BEB59992B945DE8ULL, 0x8A2CEFCA09776F4CULL, 0xA3BD6B8D5B7E3784ULL,
        0xEB473DB1CB5D8930ULL, 0xC3FBA2C29B4AA074ULL, 0x9C28181525CE176BULL, 0x683311F2D0C438E4ULL,
        0x5FD3BAD7BE84B71FULL, 0xFC6ED15AE5FA809BULL, 0x36CDB0116C5EFE77ULL, 0x29918447520958C8ULL,
        0xA29070B959604608ULL, 0x53120EBAA60CC101ULL, 0x3A0C047C74D68869ULL, 0x691E0AC6D2DA4968ULL,
        0x73DB4974E6EB4751ULL, 0x7A838AFDF40599C9ULL, 0x5A4ACD33B4E21F99ULL, 0x6046C94FC03497F0ULL,
        0xE6AB92E8D1CB8EA2ULL, 0x3354C7F5663856F1ULL, 0xD93EE170AF7BAE4DULL, 0x616BD27BC22AE67CULL,
        0x92B39A10397A8370ULL, 0xABC8B3304B8E9890ULL, 0xBF967287630B02B2ULL, 0x5B67D607B6FC6E15ULL,
    },
    {
        0xD031C397CE553FE6ULL, 0x16BA5B01B006B525ULL, 0xA89BADE6296E70C8ULL, 0x6A1F525D77D3435BULL,
        0x6E103570573DFA0BULL, 0x660EFB2A17FC95ABULL, 0x76327A9E97634BF6ULL, 0x4BAD9D6462458BF5ULL,
        0xF1830CAEDBC3F748ULL, 0xC5C8F542669131FFULL, 0x95044A1CDC48B0CBULL, 0x892962DF3CF8B866ULL,
        0xB0B9E208E930C135ULL, 0xA14FB3F0611A767CULL, 0x8D2605F21C160136ULL, 0xD6B71922FECC549EULL,
        0x37089438A5907D8BULL, 0x0B5DA38E5803D49CULL, 0x5A5BCC9CEA6F3CBCULL, 0xEDAE246D3B73FFE5ULL,
        0xD2B87E0FDE22EDCEULL, 0x5E54ABB1CA8185ECULL, 0x1DE7F88FE80561B9ULL, 0xAD5E1A870135A08CULL,
        0x2F2ADBD665CECC76ULL, 0x5780B5A782F58358ULL, 0x3EDC8A2EEDE47B3FULL, 0xC9D95C3506BEE70FULL,
        0x83BE111D6C4E05EEULL, 0xA603B90959367410ULL, 0x103C81B4809FDE5DULL, 0x2C69B6027D0C774AULL,
        0x399080D7D5C87953ULL, 0x09D41E16487406B4ULL, 0xCDD63B1826505E5FULL, 0xF99DC2F49B0298E8ULL,
        0x9CD0540A943CB67FULL, 0xBCA84B7F891F17C5ULL, 0x723D1DB3B78DF2A6ULL, 0x78AA6E71E73B4F2EULL,
        0x1433E699A071670DULL, 0x84F21BE454620782ULL, 0x98DF3327B4D20F2FULL, 0xF049DCE2D3769E5CULL,
        0xDB6C60199656EB7AULL, 0x648746B2078B4783ULL, 0x32CD23598DCBADCFULL, 0x1EA4955BF0C7DA85ULL,
        0xE9A143401B9D46B5ULL, 0xFD92A5D9BBEC21B8ULL, 0xC8138C790E0B8E1BULL, 0x2EE00B9A6D7BA562ULL,
        0xF85712B893B7F1FCULL, 0xEB28FED80BEA949DULL, 0x564A65EB8A40EA4CULL, 0x6C9988E8474A2823ULL,
        0x4535898B121D8F2DULL, 0xABD8C03231ACCBF4ULL, 0xBA2E91CAB9867CBDULL, 0x7960BE3DEF8E263AULL,
        0x0C11A977602FD6F0ULL, 0xCB50E1AD16C93527ULL, 0xEAE22E94035FFD89ULL, 0x2866D12F5DE2CE1AULL,
        0xFF1B1841AB9BF390ULL, 0x9F9339DE8CFE0D43ULL, 0x964727C8C48A0BF7ULL, 0x524502C6AAAE531CULL,
        0x9B9C5EF3AC10B413ULL, 0x4FA2FA4942AB32A5ULL, 0x3F165A62E551122BULL, 0xC74148DA76E6E3D7ULL,
        0x924840E5E464B2A7ULL, 0xD372AE43D69784DAULL, 0x233B72A105E11A86ULL, 0xA48A04914941A638ULL,
        0xB4B68525C9DE7865ULL, 0xDDEABAACA6CF8002ULL, 0x0A9773C250B6BD88ULL, 0xC284FFBB5EBD3393ULL,
        0x8BA0DF472C8F6A4EULL, 0x2AEF6CB74D951C32ULL, 0x427983722A318D41ULL, 0x73F7CDFFBF389BB2ULL,
        0x074C0AF9382C026CULL, 0x8A6A0F0B243A035AULL, 0x6FDAE53C5F88931FULL, 0xC68B98967E538AC3ULL,
        0x44FF59C71AA8E639ULL, 0xE2FCE0CE439E9229ULL, 0xA20CDE2479D8CD40ULL, 0x19E89FA2C8EBD8E9ULL,
        0xF446BBCFF398270CULL, 0x43B3533E2284E455ULL, 0xD82F0DCD8E945046ULL, 0x51066F12B26CE820ULL,
        0xE73957AF6BC5426DULL, 0x081ECE5A40C16FA0ULL, 0x3B193D4FC5BFAB7BULL, 0x7FE66488DF174D42ULL,
        0x0E9814EF705804D8ULL, 0x8137AC857C39D7C6ULL, 0xB1733244E185A821ULL, 0x695C3F896F11F867ULL,
        0xF6CF0657E3EFF524ULL, 0x1AABF276D02963D5ULL, 0x2DA3664E75B91E5EULL, 0x0289BD981077D228ULL,
        0x90C1FD7DF413608FULL, 0x3C5537B6FD93A917ULL, 0xAA12107E3919A2E0ULL, 0x0686DAB530996B78ULL,
        0xDAA6B0559EE3826EULL, 0xC34E2FF756085A87ULL, 0x6D5358A44FFF4137ULL, 0xFC587595B35948ACULL,
        0x7CA5095CC7D5F67EULL, 0xFB147F6C8B754AC0ULL, 0xBFEB26AB91DDACF9ULL, 0x6896EFC567A49173ULL,
        0xCA9A31E11E7C5C33ULL, 0xBBE44186B13315A9ULL, 0x0DDB793B689ABFE4ULL, 0x70B4A02BA7FA208EULL,
        0xE47A3A7B7307F951ULL, 0x8CECD5BE14A36822ULL, 0xEEED49B923B144D9ULL, 0x17708B4DB8B3DC31ULL,
        0x6088219F2765FED3ULL, 0xB3FA8FDCF1F27A09ULL, 0x910B2D31FCA6099BULL, 0x0F52C4A378ED6DCCULL,
        0x50CCBF5EBAD98134ULL, 0x6BD582117F662A4FULL, 0x94CE9A50D4FDD9DFULL, 0x2B25BCFB45207526ULL,
        0x67C42B661F49FCBFULL, 0x492420FC723259DDULL, 0x03436DD418C2BB3CULL, 0x1F6E4517F872B391ULL,
        0xA08563BC69AF1F68ULL, 0xD43EA4BAEEBB86B6ULL, 0x01CAD04C08B56914ULL, 0xAC94CACB0980C998ULL,
        0x54C3D8739A373864ULL, 0x26FEC5C02DBACAC2ULL, 0xDEA9D778BE0D3B3EULL, 0x040F672D20EEB950ULL,
        0xE5B0EA377BB29045ULL, 0xF30AB136CBB42560ULL, 0x62019C0737122CFBULL, 0xE86B930C13282FA1ULL,
        0xCC1CEB542EE5374BULL, 0x538FD28AA21B3A08ULL, 0x1B61223AD89C0AC1ULL, 0x36C24474AD25149FULL,
        0x7A23D3E9F74C9D06ULL, 0xBE21F6E79968C5EDULL, 0xCF5F868036278C77ULL, 0xF705D61BEB5A9C30ULL,
        0x4D2B47D152DCE08DULL, 0x5F9E7BFDC234ECF8ULL, 0x247778583DCD18EAULL, 0x867BA67C4415D5AAULL,
        0x4CE1979D5A698999ULL, 0x0000000000000000ULL, 0xEC64F42133C696F1ULL, 0xB57C5569C16B1171ULL,
        0xC1C7926F467F88AFULL, 0x654D96FE0F3E2E97ULL, 0x15F936D5A8C40E19ULL, 0xB8A72C52A9F1AE95ULL,
        0xA9517DAA21DB19DCULL, 0x58D27104FA18EE94ULL, 0x5918A148F2AD8780ULL, 0x5CDD1629DAF657C4ULL,
        0x8274C15164FB6CFAULL, 0xD1FB13DBC6E056F2ULL, 0x7D6FD910CF609F6AULL, 0xB63F38BDD9A9AA4DULL,
        0x3D9FE7FAF526C003ULL, 0x74BBC706871499DEULL, 0xDF630734B6B8522AULL, 0x3AD3ED03CD0AC26FULL,
        0xFADEAF2083C023D4ULL, 0xC00D42234ECAE1BBULL, 0x8538CBA85CD76E96ULL, 0xC402250E6E2458EBULL,
        0x47BC3413026A5D05ULL, 0xAFD7A71F114272A4ULL, 0x978DF784CC3F62E3ULL, 0xB96DFC1EA144C781ULL,
        0x21B2CF391596C8AEULL, 0x318E4E8D950916F3ULL, 0xCE9556CC3E92E563ULL, 0x385A509BDD7D1047ULL,
        0x358129A0B5E7AFA3ULL, 0xE6F387E363702B79ULL, 0xE0755D5653E94001ULL, 0x7BE903A5FFF9F412ULL,
        0x12B53C2C90E80C75ULL, 0x3307F315857EC4DBULL, 0x8FAFB86A0C61D31EULL, 0xD9E5DD8186213952ULL,
        0x77F8AAD29FD622E2ULL, 0x25BDA814357871FEULL, 0x7571174A8FA1F0CAULL, 0x137FEC60985D6561ULL,
        0x30449EC19DBC7FE7ULL, 0xA540D4DD41F4CF2CULL, 0xDC206AE0AE7AE916ULL, 0x5B911CD0E2DA55A8ULL,
        0xB2305F90F947131DULL, 0x344BF9ECBD52C6B7ULL, 0x5D17C665D2433ED0ULL, 0x18224FEEC05EB1FDULL,
        0x9E59E992844B6457ULL, 0x9A568EBFA4A5DD07ULL, 0xA3C60E68716DA454ULL, 0x7E2CB4C4D7A22456ULL,
        0x87B176304CA0BCBEULL, 0x413AEEA632F3367DULL, 0x9915E36BBC67663BULL, 0x40F03EEA3A465F69ULL,
        0x1C2D28C3E0B008ADULL, 0x4E682A054A1E5BB1ULL, 0x05C5B761285BD044ULL, 0xE1BF8D1A5B5C2915ULL,
        0xF2C0617AC3014C74ULL, 0xB7F5E8F1D11CC359ULL, 0x63CB4C4B3FA745EFULL, 0x9D1A84469C89DF6BULL,
        0xE33630824B2BFB3DULL, 0xD5F474F6E60EEFA2ULL, 0xF58C6B83FB2D4E18ULL, 0x4676E45F0ADF3411ULL,
        0x20781F751D23A1BAULL, 0xBD629B3381AA7ED1ULL, 0xAE1D775319F71BB0ULL, 0xFED1C80DA32E9A84ULL,
        0x5509083F92825170ULL, 0x29AC01635557A70EULL, 0xA7C9694551831D04ULL, 0x8E65682604D4BA0AULL,
        0x11F651F8882AB749ULL, 0xD77DC96EF6793D8AULL, 0xEF2799F52B042DCDULL, 0x48EEF0B07A8730C9ULL,
        0x22F1A2ED0D547392ULL, 0x6142F1D32FD097C7ULL, 0x4A674D286AF0E2E1ULL, 0x80FD7CC9748CBED2ULL,
        0x717E7067AF4F499AULL, 0x938290A9ECD1DBB3ULL, 0x88E3B293344DD172ULL, 0x2734158C250FA3D6ULL,
    },
};

const uint8_t HARAKA_RC[40][16] = {
    {0x9D, 0x7B, 0x81, 0x75, 0xF0, 0xFE, 0xC5, 0xB2, 0x0A, 0xC0, 0x20, 0xE6, 0x4C, 0x70, 0x84, 0x06},
    {0x17, 0xF7, 0x08, 0x2F, 0xA4, 0x6B, 0x0F, 0x64, 0x6B, 0xA0, 0xF3, 0x88, 0xE1, 0xB4, 0x66, 0x8B},
    {0x14, 0x91, 0x02, 0x9F, 0x60, 0x9D, 0x02, 0xCF, 0x98, 0x84, 0xF2, 0x53, 0x2D, 0xDE, 0x02, 0x34},
    {0x79, 0x4F, 0x5B, 0xFD, 0xAF, 0xBC, 0xF3, 0xBB, 0x08, 0x4F, 0x7B, 0x2E, 0xE6, 0xEA, 0xD6, 0x0E},
    {0x44, 0x70, 0x39, 0xBE, 0x1C, 0xCD, 0xEE, 0x79, 0x8B, 0x44, 0x72, 0x48, 0xCB, 0xB0, 0xCF, 0xCB},
    {0x7B, 0x05, 0x8A, 0x2B, 0xED, 0x35, 0x53, 0x8D, 0xB7, 0x32, 0x90, 0x6E, 0xEE, 0xCD, 0xEA, 0x7E},
    {0x1B, 0xEF, 0x4F, 0xDA, 0x61, 0x27, 0x41, 0xE2, 0xD0, 0x7C, 0x2E, 0x5E, 0x43, 0x8F, 0xC2, 0x67},
    {0x3B, 0x0B, 0xC7, 0x1F, 0xE2, 0xFD, 0x5F, 0x67, 0x07, 0xCC, 0xCA, 0xAF, 0xB0, 0xD9, 0x24, 0x29},
    {0xEE, 0x65, 0xD4, 0xB9, 0xCA, 0x8F, 0xDB, 0xEC, 0xE9, 0x7F, 0x86, 0xE6, 0xF1, 0x63, 0x4D, 0xAB},
    {0x33, 0x7E, 0x03, 0xAD, 0x4F, 0x40, 0x2A, 0x5B, 0x64, 0xCD, 0xB7, 0xD4, 0x84, 0xBF, 0x30, 0x1C},
    {0x00, 0x98, 0xF6, 0x8D, 0x2E, 0x8B, 0x02, 0x69, 0xBF, 0x23, 0x17, 0x94, 0xB9, 0x0B, 0xCC, 0xB2},
    {0x8A, 0x2D, 0x9D, 0x5C, 0xC8, 0x9E, 0xAA, 0x4A, 0x72, 0x55, 0x6F, 0xDE, 0xA6, 0x78, 0x04, 0xFA},
    {0xD4, 0x9F, 0x12, 0x29, 0x2E, 0x4F, 0xFA, 0x0E, 0x12, 0x2A, 0x77, 0x6B, 0x2B, 0x9F, 0xB4, 0xDF},
    {0xEE, 0x12, 0x6A, 0xBB, 0xAE, 0x11, 0xD6, 0x32, 0x36, 0xA2, 0x49, 0xF4, 0x44, 0x03, 0xA1, 0x1E},
    {0xA6, 0xEC, 0xA8, 0x9C, 0xC9, 0x00, 0x96, 0x5F, 0x84, 0x00, 0x05, 0x4B, 0x88, 0x49, 0x04, 0xAF},
    {0xEC, 0x93, 0xE5, 0x27, 0xE3, 0xC7, 0xA2, 0x78, 0x4F, 0x9C, 0x19, 0x9D, 0xD8, 0x5E, 0x02, 0x21},
    {0x73, 0x01, 0xD4, 0x82, 0xCD, 0x2E, 0x28, 0xB9, 0xB7, 0xC9, 0x59, 0xA7, 0xF8, 0xAA, 0x3A, 0xBF},
    {0x6B, 0x7D, 0x30, 0x10, 0xD9, 0xEF, 0xF2, 0x37, 0x17, 0xB0, 0x86, 0x61, 0x0D, 0x70, 0x60, 0x62},
    {0xC6, 0x9A, 0xFC, 0xF6, 0x53, 0x91, 0xC2, 0x81, 0x43, 0x04, 0x30, 0x21, 0xC2, 0x45, 0xCA, 0x5A},
    {0x3A, 0x94, 0xD1, 0x36, 0xE8, 0x92, 0xAF, 0x2C, 0xBB, 0x68, 0x6B, 0x22, 0x3C, 0x97, 0x23, 0x92},
    {0xB4, 0x71, 0x10, 0xE5, 0x58, 0xB9, 0xBA, 0x6C, 0xEB, 0x86, 0x58, 0x22, 0x38, 0x92, 0xBF, 0xD3},
    {0x8D, 0x12, 0xE1, 0x24, 0xDD, 0xFD, 0x3D, 0x93, 0x77, 0xC6, 0xF0, 0xAE, 0xE5, 0x3C, 0x86, 0xDB},
    {0xB1, 0x12, 0x22, 0xCB, 0xE3, 0x8D, 0xE4, 0x83, 0x9C, 0xA0, 0xEB, 0xFF, 0x68, 0x62, 0x60, 0xBB},
    {0x7D, 0xF7, 0x2B, 0xC7, 0x4E, 0x1A, 0xB9, 0x2D, 0x9C, 0xD1, 0xE4, 0xE2, 0xDC, 0xD3, 0x4B, 0x73},
    {0x4E, 0x92, 0xB3, 0x2C, 0xC4, 0x15, 0x14, 0x4B, 0x43, 0x1B, 0x30, 0x61, 0xC3, 0x47, 0xBB, 0x43},
    {0x99, 0x68, 0xEB, 0x16, 0xDD, 0x31, 0xB2, 0x03, 0xF6, 0xEF, 0x07, 0xE7, 0xA8, 0x75, 0xA7, 0xDB},
    {0x2C, 0x47, 0xCA, 0x7E, 0x02, 0x23, 0x5E, 0x8E, 0x77, 0x59, 0x75, 0x3C, 0x4B, 0x61, 0xF3, 0x6D},
    {0xF9, 0x17, 0x86, 0xB8, 0xB9, 0xE5, 0x1B, 0x6D, 0x77, 0x7D, 0xDE, 0xD6, 0x17, 0x5A, 0xA7, 0xCD},
    {0x5D, 0xEE, 0x46, 0xA9, 0x9D, 0x06, 0x6C, 0x9D, 0xAA, 0xE9, 0xA8, 0x6B, 0xF0, 0x43, 0x6B, 0xEC},
    {0xC1, 0x27, 0xF3, 0x3B, 0x59, 0x11, 0x53, 0xA2, 0x2B, 0x33, 0x57, 0xF9, 0x50, 0x69, 0x1E, 0xCB},
    {0xD9, 0xD0, 0x0E, 0x60, 0x53, 0x03, 0xED, 0xE4, 0x9C, 0x61, 0xDA, 0x00, 0x75, 0x0C, 0xEE, 0x2C},
    {0x50, 0xA3, 0xA4, 0x63, 0xBC, 0xBA, 0xBB, 0x80, 0xAB, 0x0C, 0xE9, 0x96, 0xA1, 0xA5, 0xB1, 0xF0},
    {0x39, 0xCA, 0x8D, 0x93, 0x30, 0xDE, 0x0D, 0xAB, 0x88, 0x29, 0x96, 0x5E, 0x02, 0xB1, 0x3D, 0xAE},
    {0x42, 0xB4, 0x75, 0x2E, 0xA8, 0xF3, 0x14, 0x88, 0x0B, 0xA4, 0x54, 0xD5, 0x38, 0x8F, 0xBB, 0x17},
    {0xF6, 0x16, 0x0A, 0x36, 0x79, 0xB7, 0xB6, 0xAE, 0xD7, 0x7F, 0x42, 0x5F, 0x5B, 0x8A, 0xBB, 0x34},
    {0xDE, 0xAF, 0xBA, 0xFF, 0x18, 0x59, 0xCE, 0x43, 0x38, 0x54, 0xE5, 0xCB, 0x41, 0x52, 0xF6, 0x26},
    {0x78, 0xC9, 0x9E, 0x83, 0xF7, 0x9C, 0xCA, 0xA2, 0x6A, 0x02, 0xF3, 0xB9, 0x54, 0x9A, 0xE9, 0x4C},
    {0x35, 0x12, 0x90, 0x22, 0x28, 0x6E, 0xC0, 0x40, 0xBE, 0xF7, 0xDF, 0x1B, 0x1A, 0xA5, 0x51, 0xAE},
    {0xCF, 0x59, 0xA6, 0x48, 0x0F, 0xBC, 0x73, 0xC1, 0x2B, 0xD2, 0x7E, 0xBA, 0x3C, 0x61, 0xC1, 0xA0},
    {0xA1, 0x9D, 0xC5, 0xE9, 0xFD, 0xBD, 0xD6, 0x4A, 0x88, 0x82, 0x28, 0x02, 0x03, 0xCC, 0x6A, 0x75},
};

const uint8_t AES_SBOX[256] = {
    0x63, 0x7C, 0x77, 0x7B, 0xF2, 0x6B, 0x6F, 0xC5, 0x30, 0x01, 0x67, 0x2B, 0xFE, 0xD7, 0xAB, 0x76,
    0xCA, 0x82, 0xC9, 0x7D, 0xFA, 0x59, 0x47, 0xF0, 0xAD, 0xD4, 0xA2, 0xAF, 0x9C, 0xA4, 0x72, 0xC0,
    0xB7, 0xFD, 0x93, 0x26, 0x36, 0x3F, 0xF7, 0xCC, 0x34, 0xA5, 0xE5, 0xF1, 0x71, 0xD8, 0x31, 0x15,
    0x04, 0xC7, 0x23, 0xC3, 0x18, 0x96, 0x05, 0x9A, 0x07, 0x12, 0x80, 0xE2, 0xEB, 0x27, 0xB2, 0x75,
    0x09, 0x83, 0x2C, 0x1A, 0x1B, 0x6E, 0x5A, 0xA0, 0x52, 0x3B, 0xD6, 0xB3, 0x29, 0xE3, 0x2F, 0x84,
    0x53, 0xD1, 0x00, 0xED, 0x20, 0xFC, 0xB1, 0x5B, 0x6A, 0xCB, 0xBE, 0x39, 0x4A, 0x4C, 0x58, 0xCF,
    0xD0, 0xEF, 0xAA, 0xFB, 0x43, 0x4D, 0x33, 0x85, 0x45, 0xF9, 0x02, 0x7F, 0x50, 0x3C, 0x9F, 0xA8,
    0x51, 0xA3, 0x40, 0x8F, 0x92, 0x9D, 0x38, 0xF5, 0xBC, 0xB6, 0xDA, 0x21, 0x10, 0xFF, 0xF3, 0xD2,
    0xCD, 0x0C, 0x13, 0xEC, 0x5F, 0x97, 0x44, 0x17, 0xC4, 0xA7, 0x7E, 0x3D, 0x64, 0x5D, 0x19, 0x73,
    0x60, 0x81, 0x4F, 0xDC, 0x22, 0x2A, 0x90, 0x88, 0x46, 0xEE, 0xB8, 0x14, 0xDE, 0x5E, 0x0B, 0xDB,
    0xE0, 0x32, 0x3A, 0x0A, 0x49, 0x06, 0x24, 0x5C, 0xC2, 0xD3, 0xAC, 0x62, 0x91, 0x95, 0xE4, 0x79,
    0xE7, 0xC8, 0x37, 0x6D, 0x8D, 0xD5, 0x4E, 0xA9, 0x6C, 0x56, 0xF4, 0xEA, 0x65, 0x7A, 0xAE, 0x08,
    0xBA, 0x78, 0x25, 0x2E, 0x1C, 0xA6, 0xB4, 0xC6, 0xE8, 0xDD, 0x74, 0x1F, 0x4B, 0xBD, 0x8B, 0x8A,
    0x70, 0x3E, 0xB5, 0x66, 0x48, 0x03, 0xF6, 0x0E, 0x61, 0x35, 0x57, 0xB9, 0x86, 0xC1, 0x1D, 0x9E,
    0xE1, 0xF8, 0x98, 0x11, 0x69, 0xD9, 0x8E, 0x94, 0x9B, 0x1E, 0x87, 0xE9, 0xCE, 0x55, 0x28, 0xDF,
    0x8C, 0xA1, 0x89, 0x0D, 0xBF, 0xE6, 0x42, 0x68, 0x41, 0x99, 0x2D, 0x0F, 0xB0, 0x54, 0xBB, 0x16,
};

// GOST28147Engine.getSBox("D-A") (CryptoPro), the S-box GOST3411Digest() uses
const uint8_t GOST28147_SBOX_DA[128] = {
    0x0A, 0x04, 0x05, 0x06, 0x08, 0x01, 0x03, 0x07, 0x0D, 0x0C, 0x0E, 0x00, 0x09, 0x02, 0x0B, 0x0F,
    0x05, 0x0F, 0x04, 0x00, 0x02, 0x0D, 0x0B, 0x09, 0x01, 0x07, 0x06, 0x03, 0x0C, 0x0E, 0x0A, 0x08,
    0x07, 0x0F, 0x0C, 0x0E, 0x09, 0x04, 0x01, 0x00, 0x03, 0x0B, 0x05, 0x02, 0x06, 0x0A, 0x08, 0x0D,
    0x04, 0x0A, 0x07, 0x0C, 0x00, 0x0F, 0x02, 0x08, 0x0E, 0x01, 0x06, 0x05, 0x0D, 0x0B, 0x09, 0x03,
    0x07, 0x06, 0x04, 0x0B, 0x09, 0x0C, 0x02, 0x0A, 0x01, 0x08, 0x00, 0x0E, 0x0F, 0x0D, 0x03, 0x05,
    0x07, 0x06, 0x02, 0x04, 0x0D, 0x09, 0x0F, 0x00, 0x0A, 0x01, 0x05, 0x0B, 0x08, 0x0E, 0x0C, 0x03,
    0x0D, 0x0E, 0x04, 0x01, 0x07, 0x00, 0x05, 0x0A, 0x03, 0x0C, 0x08, 0x0F, 0x06, 0x02, 0x09, 0x0B,
    0x01, 0x03, 0x0A, 0x09, 0x05, 0x0B, 0x04, 0x0F, 0x08, 0x06, 0x07, 0x0E, 0x0D, 0x00, 0x02, 0x0C,
};

// ------------------------------------------------------------------------------------------ Tiger

// TigerDigest: Tiger (not Tiger2) - 0x01 padding, little-endian words and length, 24-byte output
class Tiger : public Blocked {
public:
    Tiger() : Blocked(64) {}

    std::vector<uint8_t> Final() override {
        uint64_t bits = total_ * 8;
        uint8_t one = 0x01;
        Update(&one, 1);
        uint8_t zero = 0;
        while (fill_ != 56) {
            Update(&zero, 1);
        }
        uint8_t l[8];
        PutLe64(l, bits);
        Update(l, 8);
        std::vector<uint8_t> out(24);
        PutLe64(out.data(), a_);
        PutLe64(out.data() + 8, b_);
        PutLe64(out.data() + 16, c_);
        return out;
    }

protected:
    void Block(const uint8_t *blk) override {
        uint64_t x[8];
        for (int i = 0; i < 8; i++) {
            x[i] = Le64(blk + 8 * i);
        }
        uint64_t aa = a_, bb = b_, cc = c_;
        Pass(a_, b_, c_, x, 5);
        Schedule(x);
        Pass(c_, a_, b_, x, 7);
        Schedule(x);
        Pass(b_, c_, a_, x, 9);
        a_ ^= aa;
        b_ -= bb;
        c_ += cc;
    }

private:
    uint64_t a_ = 0x0123456789ABCDEFULL, b_ = 0xFEDCBA9876543210ULL, c_ = 0xF096A5B4C3B2E187ULL;

    static void Round(uint64_t &a, uint64_t &b, uint64_t &c, uint64_t x, uint64_t mul) {
        const uint64_t (*t)[256] = TIGER_T;
        c ^= x;
        a -= t[0][c & 0xff] ^ t[1][(c >> 16) & 0xff] ^ t[2][(c >> 32) & 0xff] ^ t[3][(c >> 48) & 0xff];
        b += t[3][(c >> 8) & 0xff] ^ t[2][(c >> 24) & 0xff] ^ t[1][(c >> 40) & 0xff] ^ t[0][(c >> 56) & 0xff];
        b *= mul;
    }

    static void Pass(uint64_t &a, uint64_t &b, uint64_t &c, const uint64_t *x, uint64_t mul) {
        Round(a, b, c, x[0], mul);
        Round(b, c, a, x[1], mul);
        Round(c, a, b, x[2], mul);
        Round(a, b, c, x[3], mul);
        Round(b, c, a, x[4], mul);
        Round(c, a, b, x[5], mul);
        Round(a, b, c, x[6], mul);
        Round(b, c, a, x[7], mul);
    }

    static void Schedule(uint64_t *x) {
        x[0] -= x[7] ^ 0xA5A5A5A5A5A5A5A5ULL;
        x[1] ^= x[0];
        x[2] += x[1];
        x[3] -= x[2] ^ ((~x[1]) << 19);
        x[4] ^= x[3];
        x[5] += x[4];
        x[6] -= x[5] ^ ((~x[4]) >> 23);
        x[7] ^= x[6];
        x[0] += x[7];
        x[1] -= x[0] ^ ((~x[7]) << 19);
        x[2] ^= x[1];
        x[3] += x[2];
        x[4] -= x[3] ^ ((~x[2]) >> 23);
        x[5] ^= x[4];
        x[6] += x[5];
        x[7] -= x[6] ^ 0x0123456789ABCDEFULL;
    }
};

// ------------------------------------------------------------------------------------------ DSTU 7564 (Kupyna)

// DSTU7564Digest(256 / 384 / 512): 512-bit state for 256, 1024-bit state for 384 and 512
class Kupyna : public Blocked {
public:
    explicit Kupyna(size_t outBytes)
        : Blocked(outBytes > 32 ? 128 : 64), out_(outBytes), cols_(outBytes > 32 ? 16 : 8),
          rounds_(outBytes > 32 ? 14 : 10), state_(cols_, 0) {
        state_[0] = bs_;
    }

    std::vector<uint8_t> Final() override {
        // 0x80, zeros, then the 96-bit little-endian bit length
        uint64_t bits = total_ * 8;
        uint8_t one = 0x80;
        Raw(&one, 1);
        uint8_t zero = 0;
        while (fill_ != bs_ - 12) {
            Raw(&zero, 1);
        }
        uint8_t l[12] = {0};
        PutLe64(l, bits);
        PutLe32(l + 8, static_cast<uint32_t>(total_ >> 61));
        Raw(l, 12);
        std::vector<uint64_t> t(state_);
        P(t.data());
        for (int i = 0; i < cols_; i++) {
            state_[i] ^= t[i];
        }
        std::vector<uint8_t> out(out_);
        int need = static_cast<int>(out_ / 8);
        for (int i = 0; i < need; i++) {
            PutLe64(out.data() + 8 * i, state_[cols_ - need + i]);
        }
        return out;
    }

protected:
    void Block(const uint8_t *b) override {
        std::vector<uint64_t> t1(cols_), t2(cols_);
        for (int i = 0; i < cols_; i++) {
            uint64_t w = Le64(b + 8 * i);
            t1[i] = state_[i] ^ w;
            t2[i] = w;
        }
        P(t1.data());
        Q(t2.data());
        for (int i = 0; i < cols_; i++) {
            state_[i] ^= t1[i] ^ t2[i];
        }
    }

private:
    size_t out_;
    int cols_;
    int rounds_;
    std::vector<uint64_t> state_;

    void Raw(const uint8_t *d, size_t n) {
        uint64_t t = total_;
        Update(d, n);
        total_ = t;
    }

    void P(uint64_t *s) const {
        for (int r = 0; r < rounds_; r++) {
            uint64_t rc = static_cast<uint64_t>(r);
            for (int c = 0; c < cols_; c++) {
                s[c] ^= rc;
                rc += 0x10;
            }
            Round(s);
        }
    }

    void Q(uint64_t *s) const {
        for (int r = 0; r < rounds_; r++) {
            uint64_t rc = (static_cast<uint64_t>(((cols_ - 1) << 4) ^ r) << 56) | 0x00F0F0F0F0F0F0F3ULL;
            for (int c = 0; c < cols_; c++) {
                s[c] += rc;
                rc -= 0x1000000000000000ULL;
            }
            Round(s);
        }
    }

    // ShiftBytes (row i moves right by i columns, row 7 by 11 in the 1024-bit state), SubBytes, MixColumns
    void Round(uint64_t *s) const {
        uint64_t t[16];
        for (int c = 0; c < cols_; c++) {
            uint64_t v = 0;
            for (int row = 0; row < 8; row++) {
                int shift = (row == 7 && cols_ == 16) ? 11 : row;
                uint64_t src = s[(c - shift + cols_) % cols_];
                uint8_t byte = KUPYNA_S[row & 3][(src >> (8 * row)) & 0xff];
                v |= static_cast<uint64_t>(byte) << (8 * row);
            }
            t[c] = v;
        }
        for (int c = 0; c < cols_; c++) {
            s[c] = MixColumn(t[c]);
        }
    }

    static uint64_t Rot(int n, uint64_t x) { return (x >> n) | (x << (64 - n)); }

    static uint64_t MixColumn(uint64_t c) {
        uint64_t x1 = ((c & 0x7F7F7F7F7F7F7F7FULL) << 1) ^ (((c & 0x8080808080808080ULL) >> 7) * 0x1DULL);
        uint64_t u = Rot(8, c) ^ c;
        u ^= Rot(16, u);
        u ^= Rot(48, c);
        uint64_t v = u ^ c ^ x1;
        v = ((v & 0x3F3F3F3F3F3F3F3FULL) << 2) ^ (((v & 0x8080808080808080ULL) >> 6) * 0x1DULL) ^
            (((v & 0x4040404040404040ULL) >> 6) * 0x1DULL);
        return u ^ Rot(32, v) ^ Rot(40, x1) ^ Rot(48, x1);
    }
};

// ------------------------------------------------------------------------------------------ GOST R 34.11-94

// GOST3411Digest(): GOST R 34.11-94 with GOST 28147-89 in the CryptoPro ("D-A") S-box, BouncyCastle's default
class Gost94 : public Digest {
public:
    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            buf_[fill_++] = data[i];
            if (fill_ == 32) {
                Sum(buf_);
                Process(buf_);
                fill_ = 0;
            }
        }
        count_ += len;
    }

    std::vector<uint8_t> Final() override {
        uint8_t l[32] = {0};
        PutLe64(l, count_ * 8);
        if (fill_ != 0) {
            std::memset(buf_ + fill_, 0, 32 - fill_);
            Sum(buf_);
            Process(buf_);
        }
        Process(l);
        Process(sum_);
        return std::vector<uint8_t>(h_, h_ + 32);
    }

private:
    uint8_t h_[32] = {0};
    uint8_t sum_[32] = {0};
    uint8_t buf_[32] = {0};
    size_t fill_ = 0;
    uint64_t count_ = 0;

    void Sum(const uint8_t *in) {
        int carry = 0;
        for (int i = 0; i < 32; i++) {
            int s = sum_[i] + in[i] + carry;
            sum_[i] = static_cast<uint8_t>(s);
            carry = s >> 8;
        }
    }

    static uint32_t Step(uint32_t n1, uint32_t key) {
        uint32_t cm = key + n1;
        uint32_t om = 0;
        for (int i = 0; i < 8; i++) {
            om |= static_cast<uint32_t>(GOST28147_SBOX_DA[16 * i + ((cm >> (4 * i)) & 0xF)]) << (4 * i);
        }
        return Rol32(om, 11);
    }

    // GOST 28147-89 ECB encryption of one 8-byte block
    static void Encrypt(const uint8_t *key, const uint8_t *in, uint8_t *out) {
        uint32_t k[8];
        for (int i = 0; i < 8; i++) {
            k[i] = Le32(key + 4 * i);
        }
        uint32_t n1 = Le32(in), n2 = Le32(in + 4);
        for (int r = 0; r < 31; r++) {
            int j = r < 24 ? r % 8 : 7 - (r - 24);
            uint32_t t = n1;
            n1 = n2 ^ Step(n1, k[j]);
            n2 = t;
        }
        n2 ^= Step(n1, k[0]);
        PutLe32(out, n1);
        PutLe32(out + 4, n2);
    }

    static void P(const uint8_t *in, uint8_t *k) {
        for (int i = 0; i < 8; i++) {
            k[4 * i] = in[i];
            k[4 * i + 1] = in[8 + i];
            k[4 * i + 2] = in[16 + i];
            k[4 * i + 3] = in[24 + i];
        }
    }

    // A(x) = (x0 ^ x1) || x3 || x2 || x1, in place
    static void A(uint8_t *in) {
        uint8_t a[8];
        for (int j = 0; j < 8; j++) {
            a[j] = in[j] ^ in[j + 8];
        }
        std::memmove(in, in + 8, 24);
        std::memcpy(in + 24, a, 8);
    }

    // psi: the 16-bit words n16..n1 become n1^n2^n3^n4^n13^n16 || n16 .. n2
    static void Fw(uint8_t *s) {
        uint16_t w[16];
        for (int i = 0; i < 16; i++) {
            w[i] = static_cast<uint16_t>(s[2 * i] | (s[2 * i + 1] << 8));
        }
        uint16_t top = w[0] ^ w[1] ^ w[2] ^ w[3] ^ w[12] ^ w[15];
        for (int i = 0; i < 15; i++) {
            w[i] = w[i + 1];
        }
        w[15] = top;
        for (int i = 0; i < 16; i++) {
            s[2 * i] = static_cast<uint8_t>(w[i]);
            s[2 * i + 1] = static_cast<uint8_t>(w[i] >> 8);
        }
    }

    void Process(const uint8_t *m) {
        static const uint8_t C3[32] = {0x00, 0xFF, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0xFF, 0xFF, 0x00, 0xFF, 0x00, 0xFF,
                                       0x00, 0xFF, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0xFF, 0x00, 0x00, 0xFF, 0xFF, 0x00,
                                       0x00, 0x00, 0xFF, 0xFF, 0x00, 0xFF};
        uint8_t u[32], v[32], w[32], k[32], s[32];
        std::memcpy(u, h_, 32);
        std::memcpy(v, m, 32);
        for (int j = 0; j < 32; j++) {
            w[j] = u[j] ^ v[j];
        }
        P(w, k);
        Encrypt(k, h_, s);
        for (int i = 1; i < 4; i++) {
            A(u);
            if (i == 2) {
                for (int j = 0; j < 32; j++) {
                    u[j] ^= C3[j];
                }
            }
            A(v);
            A(v);
            for (int j = 0; j < 32; j++) {
                w[j] = u[j] ^ v[j];
            }
            P(w, k);
            Encrypt(k, h_ + 8 * i, s + 8 * i);
        }
        for (int n = 0; n < 12; n++) {
            Fw(s);
        }
        for (int n = 0; n < 32; n++) {
            s[n] ^= m[n];
        }
        Fw(s);
        for (int n = 0; n < 32; n++) {
            s[n] ^= h_[n];
        }
        for (int n = 0; n < 61; n++) {
            Fw(s);
        }
        std::memcpy(h_, s, 32);
    }
};

// ------------------------------------------------------------------------------------------ GOST R 34.11-2012

// GOST3411_2012_256Digest / _512Digest (Streebog), written on BouncyCastle's reversed (big-endian) byte order
class Streebog : public Digest {
public:
    explicit Streebog(size_t outBytes) : out_(outBytes) {
        std::memset(h_, outBytes == 32 ? 0x01 : 0x00, 64);
    }

    void Update(const uint8_t *data, size_t len) override {
        for (size_t i = 0; i < len; i++) {
            block_[--off_] = data[i];
            if (off_ == 0) {
                Compress(h_, n_, block_);
                AddNum(n_, 512);
                AddMod(sigma_, block_);
                off_ = 64;
            }
        }
    }

    std::vector<uint8_t> Final() override {
        int lenM = 64 - off_;
        uint8_t m[64] = {0};
        m[63 - lenM] = 1;
        std::memcpy(m + 64 - lenM, block_ + off_, lenM);
        Compress(h_, n_, m);
        AddNum(n_, lenM * 8);
        AddMod(sigma_, m);
        static const uint8_t zero[64] = {0};
        Compress(h_, zero, n_);
        Compress(h_, zero, sigma_);
        uint8_t r[64];
        for (int i = 0; i < 64; i++) {
            r[63 - i] = h_[i];
        }
        return std::vector<uint8_t>(r + (out_ == 32 ? 32 : 0), r + 64);
    }

private:
    size_t out_;
    uint8_t h_[64];
    uint8_t n_[64] = {0};
    uint8_t sigma_[64] = {0};
    uint8_t block_[64] = {0};
    int off_ = 64;

    static void Xor(uint8_t *a, const uint8_t *b) {
        for (int i = 0; i < 64; i++) {
            a[i] ^= b[i];
        }
    }

    // LPS
    static void F(uint8_t *v) {
        uint64_t res[8];
        for (int i = 0; i < 8; i++) {
            uint64_t r = 0;
            for (int j = 0; j < 8; j++) {
                r ^= STREEBOG_T[j][v[8 * (7 - j) + i]];
            }
            res[i] = r;
        }
        for (int i = 0; i < 8; i++) {
            PutLe64(v + 8 * i, res[i]);
        }
    }

    static void E(uint8_t *k, const uint8_t *m) {
        uint8_t ki[64];
        std::memcpy(ki, k, 64);
        Xor(k, m);
        F(k);
        for (int i = 0; i < 11; i++) {
            Xor(ki, STREEBOG_C[i]);
            F(ki);
            Xor(k, ki);
            F(k);
        }
        Xor(ki, STREEBOG_C[11]);
        F(ki);
        Xor(k, ki);
    }

    static void Compress(uint8_t *h, const uint8_t *n, const uint8_t *m) {
        uint8_t tmp[64];
        std::memcpy(tmp, h, 64);
        Xor(h, n);
        F(h);
        E(h, m);
        Xor(h, tmp);
        Xor(h, m);
    }

    static void AddNum(uint8_t *a, int num) {
        int c = a[63] + (num & 0xFF);
        a[63] = static_cast<uint8_t>(c);
        c = a[62] + ((num >> 8) & 0xFF) + (c >> 8);
        a[62] = static_cast<uint8_t>(c);
        for (int i = 61; i >= 0 && c > 0xFF; --i) {
            c = a[i] + (c >> 8);
            a[i] = static_cast<uint8_t>(c);
        }
    }

    static void AddMod(uint8_t *a, const uint8_t *b) {
        int c = 0;
        for (int i = 63; i >= 0; --i) {
            c = a[i] + b[i] + (c >> 8);
            a[i] = static_cast<uint8_t>(c);
        }
    }
};

// ------------------------------------------------------------------------------------------ Haraka v2

// Haraka256Digest / Haraka512Digest: fixed-input-length functions. As in BouncyCastle, only exactly 32 (Haraka-256)
// or 64 (Haraka-512) input bytes give a digest; any other length gives none (BouncyCastle throws "input must be
// exactly 32 bytes"), and Final() returns an empty result
class Haraka : public Digest {
public:
    explicit Haraka(size_t inBytes) : in_(inBytes) {}

    void Update(const uint8_t *data, size_t len) override {
        if (buf_.size() + len > in_) {
            over_ = true;
            return;
        }
        buf_.insert(buf_.end(), data, data + len);
    }

    std::vector<uint8_t> Final() override {
        if (over_ || buf_.size() != in_) {
            return {};
        }
        return in_ == 32 ? H256() : H512();
    }

private:
    size_t in_;
    std::vector<uint8_t> buf_;
    bool over_ = false;

    static uint8_t MulX(uint8_t p) { return static_cast<uint8_t>((p << 1) ^ ((p >> 7) * 0x1B)); }

    static void AesEnc(uint8_t *s, const uint8_t *rk) {
        static const int SR[16] = {0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11};
        uint8_t t[16];
        for (int i = 0; i < 16; i++) {
            t[i] = AES_SBOX[s[SR[i]]];
        }
        for (int i = 0; i < 4; i++) {
            const uint8_t *c = t + 4 * i;
            s[4 * i] = MulX(c[0]) ^ MulX(c[1]) ^ c[1] ^ c[2] ^ c[3];
            s[4 * i + 1] = c[0] ^ MulX(c[1]) ^ MulX(c[2]) ^ c[2] ^ c[3];
            s[4 * i + 2] = c[0] ^ c[1] ^ MulX(c[2]) ^ MulX(c[3]) ^ c[3];
            s[4 * i + 3] = MulX(c[0]) ^ c[0] ^ c[1] ^ c[2] ^ MulX(c[3]);
        }
        for (int i = 0; i < 16; i++) {
            s[i] ^= rk[i];
        }
    }

    std::vector<uint8_t> H256() const {
        uint8_t s[2][16], t[2][16];
        std::memcpy(s[0], buf_.data(), 16);
        std::memcpy(s[1], buf_.data() + 16, 16);
        for (int r = 0; r < 5; r++) {
            for (int k = 0; k < 2; k++) {
                AesEnc(s[0], HARAKA_RC[4 * r + 2 * k]);
                AesEnc(s[1], HARAKA_RC[4 * r + 2 * k + 1]);
            }
            // mix256
            std::memcpy(t[0], s[0], 4);
            std::memcpy(t[0] + 4, s[1], 4);
            std::memcpy(t[0] + 8, s[0] + 4, 4);
            std::memcpy(t[0] + 12, s[1] + 4, 4);
            std::memcpy(t[1], s[0] + 8, 4);
            std::memcpy(t[1] + 4, s[1] + 8, 4);
            std::memcpy(t[1] + 8, s[0] + 12, 4);
            std::memcpy(t[1] + 12, s[1] + 12, 4);
            std::memcpy(s, t, sizeof(t));
        }
        std::vector<uint8_t> out(32);
        for (int i = 0; i < 32; i++) {
            out[i] = s[i / 16][i % 16] ^ buf_[i];
        }
        return out;
    }

    std::vector<uint8_t> H512() const {
        uint8_t s[4][16], t[4][16];
        for (int i = 0; i < 4; i++) {
            std::memcpy(s[i], buf_.data() + 16 * i, 16);
        }
        // mix512: (destination block, source block, source offset) for each 4-byte column
        static const int MIX[16][2] = {{0, 12}, {2, 12}, {1, 12}, {3, 12}, {2, 0}, {0, 0}, {3, 0}, {1, 0},
                                       {2, 4},  {0, 4},  {3, 4},  {1, 4},  {0, 8}, {2, 8}, {1, 8}, {3, 8}};
        for (int r = 0; r < 5; r++) {
            for (int k = 0; k < 2; k++) {
                for (int i = 0; i < 4; i++) {
                    AesEnc(s[i], HARAKA_RC[8 * r + 4 * k + i]);
                }
            }
            for (int i = 0; i < 16; i++) {
                std::memcpy(t[i / 4] + 4 * (i % 4), s[MIX[i][0]] + MIX[i][1], 4);
            }
            std::memcpy(s, t, sizeof(t));
        }
        for (int i = 0; i < 64; i++) {
            s[i / 16][i % 16] ^= buf_[i];
        }
        std::vector<uint8_t> out(32);
        std::memcpy(out.data(), s[0] + 8, 8);
        std::memcpy(out.data() + 8, s[1] + 8, 8);
        std::memcpy(out.data() + 16, s[2], 8);
        std::memcpy(out.data() + 24, s[3], 8);
        return out;
    }
};

}  // namespace

std::unique_ptr<Digest> CreateDigest(const std::string &name) {
    if (name == "TIGER") return std::make_unique<Tiger>();
    if (name == "DSTU7564-256") return std::make_unique<Kupyna>(32);
    if (name == "DSTU7564-384") return std::make_unique<Kupyna>(48);
    if (name == "DSTU7564-512") return std::make_unique<Kupyna>(64);
    if (name == "GOST3411") return std::make_unique<Gost94>();
    if (name == "GOST3411-2012-256") return std::make_unique<Streebog>(32);
    if (name == "GOST3411-2012-512") return std::make_unique<Streebog>(64);
    if (name == "HARAKA-256") return std::make_unique<Haraka>(32);
    if (name == "HARAKA-512") return std::make_unique<Haraka>(64);
    if (name == "SHA1-INTERLEAVE") return std::make_unique<Sha1Interleave>();
    if (name == "TUPLEHASH128-256") return std::make_unique<TupleHash>(128, 32);
    if (name == "TUPLEHASH256-512") return std::make_unique<TupleHash>(256, 64);
    if (name.rfind("PARALLELHASH128-256", 0) == 0 || name.rfind("PARALLELHASH256-512", 0) == 0) {
        // an optional "#<block>" suffix (self-test); BouncyCastle's provider default otherwise
        size_t hash = name.find('#');
        size_t block = hash != std::string::npos ? static_cast<size_t>(std::stoul(name.substr(hash + 1))) : 128;
        bool is128 = name.rfind("PARALLELHASH128", 0) == 0;
        return std::make_unique<ParallelHash>(is128 ? 128 : 256, is128 ? 32 : 64, block);
    }
    if (name == "MD2") return std::make_unique<Md2>();
    if (name == "MD4") return std::make_unique<Md4>();
    if (name == "SHA-512/224") return Sha512t(224);
    if (name == "SHA-512/256") return Sha512t(256);
    if (name == "KECCAK-224") return std::make_unique<Keccak>(144, 28, 0x01);
    if (name == "KECCAK-256") return std::make_unique<Keccak>(136, 32, 0x01);
    if (name == "KECCAK-288") return std::make_unique<Keccak>(128, 36, 0x01);
    if (name == "KECCAK-384") return std::make_unique<Keccak>(104, 48, 0x01);
    if (name == "KECCAK-512") return std::make_unique<Keccak>(72, 64, 0x01);
    if (name == "SHA3-224") return std::make_unique<Keccak>(144, 28, 0x06);
    if (name == "SHA3-256") return std::make_unique<Keccak>(136, 32, 0x06);
    if (name == "SHA3-384") return std::make_unique<Keccak>(104, 48, 0x06);
    if (name == "SHA3-512") return std::make_unique<Keccak>(72, 64, 0x06);
    if (name == "SHAKE128" || name == "SHAKE128-256") return std::make_unique<Keccak>(168, 32, 0x1F);
    if (name == "SHAKE256" || name == "SHAKE256-512") return std::make_unique<Keccak>(136, 64, 0x1F);
    if (name.rfind("BLAKE2B-", 0) == 0) return std::make_unique<Blake2b>(std::stoi(name.substr(8)) / 8);
    if (name.rfind("BLAKE2S-", 0) == 0) return std::make_unique<Blake2s>(std::stoi(name.substr(8)) / 8);
    if (name == "BLAKE3-256") return std::make_unique<Blake3>();
    if (name == "RIPEMD128") return std::make_unique<Ripemd>(128);
    if (name == "RIPEMD160") return std::make_unique<Ripemd>(160);
    if (name == "RIPEMD256") return std::make_unique<Ripemd>(256);
    if (name == "RIPEMD320") return std::make_unique<Ripemd>(320);
    if (name == "WHIRLPOOL") return std::make_unique<Whirlpool>();
    if (name.rfind("SKEIN-", 0) == 0) {
        size_t dash = name.find('-', 6);
        if (dash != std::string::npos) {
            int state = std::stoi(name.substr(6, dash - 6));
            int out = std::stoi(name.substr(dash + 1));
            if (state == 256 || state == 512 || state == 1024) {
                return std::make_unique<Skein>(state, out);
            }
        }
    }
    return nullptr;
}

}  // namespace itb
