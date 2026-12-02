// RAR archive reader (RAR 1.5 - 4.x and RAR 5 / 7, single volume): listing, extraction and AES encryption (RAR 3.x
// AES-128 with the SHA-1 key derivation, RAR 5 AES-256 with PBKDF2-HMAC-SHA256), including encrypted headers.
#ifndef ITB_RAR_H
#define ITB_RAR_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace itb {

enum RarStatus {
    kRarOk = 0,
    kRarNeedPassword = 1,
    kRarBadPassword = 2,
    kRarCorrupt = 3,
    kRarUnsupported = 4,
};

enum RarMode {
    kRarList = 0,     // headers only
    kRarExtract = 1,  // every entry with its data
    kRarVerify = 2,   // decode up to the first encrypted file (password check)
};

struct RarEntry {
    std::string name;
    uint64_t size = 0;
    bool isDir = false;
    bool encrypted = false;
    bool hasData = false;
    std::vector<uint8_t> data;
};

struct RarResult {
    int status = kRarOk;
    bool passwordProtected = false;
    bool headersEncrypted = false;
    std::vector<RarEntry> entries;
};

// password: UTF-8 ("" = none)
RarResult RarRead(const uint8_t *data, size_t len, const std::string &password, int mode);

// the result as one buffer for the N-API layer:
// u32 status, u32 flags (1 = password protected, 2 = encrypted headers), u32 count, then per entry
// u8 isDir, u8 encrypted, u8 hasData, u8 0, u32 sizeLow, u32 sizeHigh, u32 nameLen, name (UTF-8), u32 dataLen, data
std::vector<uint8_t> RarSerialize(const RarResult &r);

// DEBUG self-test only (rartest.cpp): a RAR 4 archive holding `data` as dir/test.txt; kind 0 = stored,
// 1 = RAR 2.9 LZ, 2 = RAR 2.0 LZ, 3 = RAR 2.9 PPMd
std::vector<uint8_t> RarTestArchive(int kind, const uint8_t *data, size_t len);

}  // namespace itb

#endif
