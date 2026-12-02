// AES-128/256 CBC decryption for the RAR reader (RAR 3.x uses AES-128, RAR 5 AES-256).
#ifndef ITB_AES_H
#define ITB_AES_H

#include <cstddef>
#include <cstdint>

namespace itb {

class AesCbcDecryptor {
public:
    // keyBits: 128 or 256
    AesCbcDecryptor(const uint8_t *key, int keyBits, const uint8_t iv[16]);
    // decrypts len bytes in place (len is rounded down to whole 16-byte blocks)
    void Decrypt(uint8_t *data, size_t len);

private:
    void DecryptBlock(uint8_t b[16]) const;
    uint8_t rk_[240];
    int rounds_;
    uint8_t iv_[16];
};

}  // namespace itb

#endif
