// Archive key derivations that need many hash rounds: 7zAES (SHA-256, 2^n rounds) and RAR 3.x (SHA-1, 0x40000 rounds
// with the IV taken from the intermediate digests).
#include "kdf.h"

#include <cstring>

namespace itb {
namespace {

inline uint32_t Ror(uint32_t x, int n) {
    return (x >> n) | (x << (32 - n));
}
inline uint32_t Rol(uint32_t x, int n) {
    return (x << n) | (x >> (32 - n));
}

const uint32_t K256[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

}  // namespace

Sha256::Sha256() {
    static const uint32_t init[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
                                     0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    std::memcpy(h, init, sizeof(h));
}

void Sha256::Block(const uint8_t *p) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = (static_cast<uint32_t>(p[4 * i]) << 24) | (static_cast<uint32_t>(p[4 * i + 1]) << 16) |
               (static_cast<uint32_t>(p[4 * i + 2]) << 8) | p[4 * i + 3];
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = Ror(w[i - 15], 7) ^ Ror(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = Ror(w[i - 2], 17) ^ Ror(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int i = 0; i < 64; i++) {
        uint32_t S1 = Ror(e, 6) ^ Ror(e, 11) ^ Ror(e, 25);
        uint32_t ch = (e & f) ^ (~e & g);
        uint32_t t1 = hh + S1 + ch + K256[i] + w[i];
        uint32_t S0 = Ror(a, 2) ^ Ror(a, 13) ^ Ror(a, 22);
        uint32_t mj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + mj;
        hh = g;
        g = f;
        f = e;
        e = d + t1;
        d = c;
        c = b;
        b = a;
        a = t1 + t2;
    }
    h[0] += a;
    h[1] += b;
    h[2] += c;
    h[3] += d;
    h[4] += e;
    h[5] += f;
    h[6] += g;
    h[7] += hh;
}

void Sha256::Update(const uint8_t *data, size_t len) {
    total += len;
    while (len > 0) {
        size_t n = std::min<size_t>(64 - used, len);
        std::memcpy(buf + used, data, n);
        used += n;
        data += n;
        len -= n;
        if (used == 64) {
            Block(buf);
            used = 0;
        }
    }
}

void Sha256::Final(uint8_t out[32]) {
    uint64_t bits = total * 8;
    uint8_t pad = 0x80;
    Update(&pad, 1);
    uint8_t zero = 0;
    while (used != 56) {
        Update(&zero, 1);
    }
    uint8_t len[8];
    for (int i = 0; i < 8; i++) {
        len[i] = static_cast<uint8_t>(bits >> (56 - 8 * i));
    }
    Update(len, 8);
    for (int i = 0; i < 8; i++) {
        out[4 * i] = static_cast<uint8_t>(h[i] >> 24);
        out[4 * i + 1] = static_cast<uint8_t>(h[i] >> 16);
        out[4 * i + 2] = static_cast<uint8_t>(h[i] >> 8);
        out[4 * i + 3] = static_cast<uint8_t>(h[i]);
    }
}

Sha1::Sha1() {
    h[0] = 0x67452301;
    h[1] = 0xEFCDAB89;
    h[2] = 0x98BADCFE;
    h[3] = 0x10325476;
    h[4] = 0xC3D2E1F0;
}

void Sha1::Block(uint8_t *p, bool handsOff) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++) {
        w[i] = (static_cast<uint32_t>(p[4 * i]) << 24) | (static_cast<uint32_t>(p[4 * i + 1]) << 16) |
               (static_cast<uint32_t>(p[4 * i + 2]) << 8) | p[4 * i + 3];
    }
    for (int i = 16; i < 80; i++) {
        w[i] = Rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    if (!handsOff) {
        // RAR 3.x's SHA-1 wrote the expanded words 0..15 back into the caller's buffer (kept for compatibility)
        for (int i = 0; i < 16; i++) {
            uint32_t v = w[i + 64];
            p[4 * i] = static_cast<uint8_t>(v);
            p[4 * i + 1] = static_cast<uint8_t>(v >> 8);
            p[4 * i + 2] = static_cast<uint8_t>(v >> 16);
            p[4 * i + 3] = static_cast<uint8_t>(v >> 24);
        }
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f;
        uint32_t k;
        if (i < 20) {
            f = (b & c) | (~b & d);
            k = 0x5A827999;
        } else if (i < 40) {
            f = b ^ c ^ d;
            k = 0x6ED9EBA1;
        } else if (i < 60) {
            f = (b & c) | (b & d) | (c & d);
            k = 0x8F1BBCDC;
        } else {
            f = b ^ c ^ d;
            k = 0xCA62C1D6;
        }
        uint32_t t = Rol(a, 5) + f + e + k + w[i];
        e = d;
        d = c;
        c = Rol(b, 30);
        b = a;
        a = t;
    }
    h[0] += a;
    h[1] += b;
    h[2] += c;
    h[3] += d;
    h[4] += e;
}

void Sha1::Update(uint8_t *data, size_t len, bool handsOff) {
    total += len;
    size_t i = 0;
    // whole blocks straight from the caller's buffer (so RAR's write-back reaches it), the rest via buf
    if (used + len >= 64) {
        size_t first = 64 - used;
        std::memcpy(buf + used, data, first);
        Block(buf, true);
        i = first;
        for (; i + 64 <= len; i += 64) {
            Block(data + i, handsOff);
        }
        used = 0;
    }
    std::memcpy(buf + used, data + i, len - i);
    used += len - i;
}

void Sha1::Final(uint8_t out[20]) {
    uint64_t bits = total * 8;
    uint8_t pad[72] = {0x80};
    size_t padLen = (used < 56) ? (56 - used) : (120 - used);
    for (int i = 0; i < 8; i++) {
        pad[padLen + i] = static_cast<uint8_t>(bits >> (56 - 8 * i));
    }
    uint64_t savedTotal = total;
    Update(pad, padLen + 8, true);
    total = savedTotal;
    for (int i = 0; i < 5; i++) {
        out[4 * i] = static_cast<uint8_t>(h[i] >> 24);
        out[4 * i + 1] = static_cast<uint8_t>(h[i] >> 16);
        out[4 * i + 2] = static_cast<uint8_t>(h[i] >> 8);
        out[4 * i + 3] = static_cast<uint8_t>(h[i]);
    }
}

std::vector<uint8_t> SevenZipAesKey(const uint8_t *pw, size_t pwLen, const uint8_t *salt, size_t saltLen,
                                    int numCyclesPower) {
    std::vector<uint8_t> key(32, 0);
    if (numCyclesPower == 0x3F) {
        size_t pos = 0;
        for (size_t i = 0; i < saltLen && pos < 32; i++) {
            key[pos++] = salt[i];
        }
        for (size_t i = 0; i < pwLen && pos < 32; i++) {
            key[pos++] = pw[i];
        }
        return key;
    }
    Sha256 sha;
    uint8_t counter[8] = {0};
    uint64_t rounds = 1ull << numCyclesPower;
    for (uint64_t r = 0; r < rounds; r++) {
        sha.Update(salt, saltLen);
        sha.Update(pw, pwLen);
        sha.Update(counter, 8);
        for (int i = 0; i < 8; i++) {
            if (++counter[i] != 0) {
                break;
            }
        }
    }
    sha.Final(key.data());
    return key;
}

std::vector<uint8_t> Rar3AesKeyIv(const uint8_t *pwUtf16, size_t pwLen, const uint8_t *salt) {
    const int kRounds = 0x40000;
    // salt == nullptr: an archive written without a salt
    size_t saltLen = salt != nullptr ? 8 : 0;
    std::vector<uint8_t> raw(pwLen + saltLen + 3);
    if (pwLen > 0) {
        std::memcpy(raw.data(), pwUtf16, pwLen);
    }
    if (saltLen > 0) {
        std::memcpy(raw.data() + pwLen, salt, saltLen);
    }
    size_t rawLen = pwLen + saltLen;
    Sha1 sha;
    uint8_t iv[16];
    for (int i = 0; i < kRounds; i++) {
        // password + salt go through the write-back variant, the round counter through the plain one
        sha.Update(raw.data(), rawLen, false);
        uint8_t num[3] = {static_cast<uint8_t>(i), static_cast<uint8_t>(i >> 8), static_cast<uint8_t>(i >> 16)};
        sha.Update(num, 3, true);
        if (i % (kRounds / 16) == 0) {
            Sha1 copy = sha;
            uint8_t d[20];
            copy.Final(d);
            iv[i / (kRounds / 16)] = d[19];
        }
    }
    uint8_t digest[20];
    sha.Final(digest);
    std::vector<uint8_t> out(32);
    // the key is the first 16 digest bytes, taken as little-endian 32-bit words
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            out[i * 4 + j] = digest[i * 4 + 3 - j];
        }
    }
    std::memcpy(out.data() + 16, iv, 16);
    return out;
}

namespace {

// HMAC-SHA256 with the padded key states prepared once (PBKDF2 runs tens of thousands of rounds)
class Hmac256 {
public:
    Hmac256(const uint8_t *key, size_t keyLen) {
        uint8_t k[64] = {0};
        if (keyLen > 64) {
            Sha256 s;
            s.Update(key, keyLen);
            s.Final(k);
        } else if (keyLen > 0) {
            std::memcpy(k, key, keyLen);
        }
        uint8_t pad[64];
        for (int i = 0; i < 64; i++) {
            pad[i] = static_cast<uint8_t>(k[i] ^ 0x36);
        }
        inner_.Update(pad, 64);
        for (int i = 0; i < 64; i++) {
            pad[i] = static_cast<uint8_t>(k[i] ^ 0x5C);
        }
        outer_.Update(pad, 64);
    }
    void Mac(const uint8_t *data, size_t len, uint8_t out[32]) const {
        Sha256 in = inner_;
        in.Update(data, len);
        uint8_t d[32];
        in.Final(d);
        Sha256 o = outer_;
        o.Update(d, 32);
        o.Final(out);
    }

private:
    Sha256 inner_;
    Sha256 outer_;
};

}  // namespace

void HmacSha256(const uint8_t *key, size_t keyLen, const uint8_t *data, size_t len, uint8_t out[32]) {
    Hmac256(key, keyLen).Mac(data, len, out);
}

void Rar5Keys(const uint8_t *pwUtf8, size_t pwLen, const uint8_t salt[16], int lg2Count, uint8_t key[32],
              uint8_t hashKey[32], uint8_t pswCheck[8]) {
    Hmac256 h(pwUtf8, pwLen);
    uint8_t saltData[20];
    std::memcpy(saltData, salt, 16);
    saltData[16] = 0;
    saltData[17] = 0;
    saltData[18] = 0;
    saltData[19] = 1;
    uint8_t u1[32];
    h.Mac(saltData, 20, u1);
    uint8_t fn[32];
    std::memcpy(fn, u1, 32);
    uint32_t counts[3] = {(1u << lg2Count) - 1, 16, 16};
    uint8_t values[3][32];
    for (int i = 0; i < 3; i++) {
        for (uint32_t j = 0; j < counts[i]; j++) {
            uint8_t u2[32];
            h.Mac(u1, 32, u2);
            std::memcpy(u1, u2, 32);
            for (int k = 0; k < 32; k++) {
                fn[k] ^= u1[k];
            }
        }
        std::memcpy(values[i], fn, 32);
    }
    std::memcpy(key, values[0], 32);
    std::memcpy(hashKey, values[1], 32);
    std::memset(pswCheck, 0, 8);
    for (int i = 0; i < 32; i++) {
        pswCheck[i % 8] ^= values[2][i];
    }
}

}  // namespace itb
