// Byte-oriented AES (FIPS-197) decryption with CBC chaining.
#include "aes.h"

#include <cstring>

namespace itb {
namespace {

struct AesTables {
    uint8_t sbox[256];
    uint8_t inv[256];
    AesTables() {
        // multiplicative inverses via the generator 3, then the affine transform
        uint8_t pow[256];
        uint8_t log[256];
        uint8_t x = 1;
        for (int i = 0; i < 255; i++) {
            pow[i] = x;
            log[x] = static_cast<uint8_t>(i);
            uint8_t x2 = static_cast<uint8_t>((x << 1) ^ ((x & 0x80) ? 0x1B : 0));
            x = static_cast<uint8_t>(x ^ x2);
        }
        for (int i = 0; i < 256; i++) {
            uint8_t v = i == 0 ? 0 : pow[(255 - log[i]) % 255];
            uint8_t s = v;
            for (int k = 1; k <= 4; k++) {
                s ^= static_cast<uint8_t>((v << k) | (v >> (8 - k)));
            }
            s ^= 0x63;
            sbox[i] = s;
            inv[s] = static_cast<uint8_t>(i);
        }
    }
};

const AesTables &Tables() {
    static const AesTables t;
    return t;
}

inline uint8_t Xt(uint8_t a) {
    return static_cast<uint8_t>((a << 1) ^ ((a & 0x80) ? 0x1B : 0));
}

inline uint8_t Mul(uint8_t a, uint8_t b) {
    uint8_t r = 0;
    while (b) {
        if (b & 1) {
            r ^= a;
        }
        a = Xt(a);
        b >>= 1;
    }
    return r;
}

}  // namespace

AesCbcDecryptor::AesCbcDecryptor(const uint8_t *key, int keyBits, const uint8_t iv[16]) {
    const AesTables &t = Tables();
    int nk = keyBits / 32;
    rounds_ = nk + 6;
    int total = 4 * (rounds_ + 1);
    std::memcpy(rk_, key, static_cast<size_t>(nk) * 4);
    uint8_t rcon = 1;
    for (int i = nk; i < total; i++) {
        uint8_t tmp[4];
        std::memcpy(tmp, &rk_[(i - 1) * 4], 4);
        if (i % nk == 0) {
            uint8_t a = tmp[0];
            tmp[0] = static_cast<uint8_t>(t.sbox[tmp[1]] ^ rcon);
            tmp[1] = t.sbox[tmp[2]];
            tmp[2] = t.sbox[tmp[3]];
            tmp[3] = t.sbox[a];
            rcon = Xt(rcon);
        } else if (nk > 6 && i % nk == 4) {
            for (int k = 0; k < 4; k++) {
                tmp[k] = t.sbox[tmp[k]];
            }
        }
        for (int k = 0; k < 4; k++) {
            rk_[i * 4 + k] = static_cast<uint8_t>(rk_[(i - nk) * 4 + k] ^ tmp[k]);
        }
    }
    std::memcpy(iv_, iv, 16);
}

void AesCbcDecryptor::DecryptBlock(uint8_t b[16]) const {
    const AesTables &t = Tables();
    for (int k = 0; k < 16; k++) {
        b[k] ^= rk_[rounds_ * 16 + k];
    }
    for (int round = rounds_ - 1; round >= 0; round--) {
        // InvShiftRows + InvSubBytes (state is column-major: b[c*4 + r])
        uint8_t s[16];
        for (int c = 0; c < 4; c++) {
            for (int r = 0; r < 4; r++) {
                s[((c + r) % 4) * 4 + r] = t.inv[b[c * 4 + r]];
            }
        }
        for (int k = 0; k < 16; k++) {
            s[k] ^= rk_[round * 16 + k];
        }
        if (round > 0) {
            for (int c = 0; c < 4; c++) {
                uint8_t a0 = s[c * 4], a1 = s[c * 4 + 1], a2 = s[c * 4 + 2], a3 = s[c * 4 + 3];
                b[c * 4] = Mul(a0, 14) ^ Mul(a1, 11) ^ Mul(a2, 13) ^ Mul(a3, 9);
                b[c * 4 + 1] = Mul(a0, 9) ^ Mul(a1, 14) ^ Mul(a2, 11) ^ Mul(a3, 13);
                b[c * 4 + 2] = Mul(a0, 13) ^ Mul(a1, 9) ^ Mul(a2, 14) ^ Mul(a3, 11);
                b[c * 4 + 3] = Mul(a0, 11) ^ Mul(a1, 13) ^ Mul(a2, 9) ^ Mul(a3, 14);
            }
        } else {
            std::memcpy(b, s, 16);
        }
    }
}

void AesCbcDecryptor::Decrypt(uint8_t *data, size_t len) {
    for (size_t off = 0; off + 16 <= len; off += 16) {
        uint8_t c[16];
        std::memcpy(c, data + off, 16);
        DecryptBlock(data + off);
        for (int k = 0; k < 16; k++) {
            data[off + k] ^= iv_[k];
        }
        std::memcpy(iv_, c, 16);
    }
}

}  // namespace itb
