// SHA-256 / SHA-1 and the archive key derivations built on them.
#ifndef ITB_KDF_H
#define ITB_KDF_H

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace itb {

class Sha256 {
public:
    Sha256();
    void Update(const uint8_t *data, size_t len);
    void Final(uint8_t out[32]);

private:
    void Block(const uint8_t *p);
    uint32_t h[8];
    uint8_t buf[64];
    size_t used = 0;
    uint64_t total = 0;
};

class Sha1 {
public:
    Sha1();
    // handsOff = false reproduces RAR 3.x: whole blocks taken from `data` get the expanded words written back
    void Update(uint8_t *data, size_t len, bool handsOff);
    void Final(uint8_t out[20]);

private:
    void Block(uint8_t *p, bool handsOff);
    uint32_t h[5];
    uint8_t buf[64];
    size_t used = 0;
    uint64_t total = 0;
};

// 7zAES: SHA-256 over 2^numCyclesPower rounds of salt + password (UTF-16LE) + 64-bit counter
std::vector<uint8_t> SevenZipAesKey(const uint8_t *pw, size_t pwLen, const uint8_t *salt, size_t saltLen,
                                    int numCyclesPower);
// RAR 3.x: AES-128 key (16 bytes) followed by the IV (16 bytes)
std::vector<uint8_t> Rar3AesKeyIv(const uint8_t *pwUtf16, size_t pwLen, const uint8_t *salt);

void HmacSha256(const uint8_t *key, size_t keyLen, const uint8_t *data, size_t len, uint8_t out[32]);
// RAR 5: PBKDF2-HMAC-SHA256 with 2^lg2Count rounds -> AES-256 key, the MAC key (+16 rounds) and the folded
// password check value (+32 rounds)
void Rar5Keys(const uint8_t *pwUtf8, size_t pwLen, const uint8_t salt[16], int lg2Count, uint8_t key[32],
              uint8_t hashKey[32], uint8_t pswCheck[8]);

}  // namespace itb

#endif
