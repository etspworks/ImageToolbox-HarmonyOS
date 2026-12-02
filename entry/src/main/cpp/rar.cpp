// RAR container parsing (the 1.5 - 4.x block format and the RAR 5 vint format), encryption and the extraction loop
// that feeds the solid stream through one RarUnpacker in archive order.
#include "rar.h"

#include <cstring>
#include <map>
#include <memory>

#include "aes.h"
#include "codecs.h"
#include "kdf.h"
#include "rarunpack.h"

namespace itb {
namespace {

constexpr uint64_t kMaxEntrySize = 1ull << 31;
constexpr uint64_t kMaxDictionary = 128ull << 20;  // the source reads with junrar's 128 MiB dictionary limit

struct FileRec {
    std::string name;
    uint64_t unpSize = 0;
    bool sizeUnknown = false;
    uint64_t packSize = 0;
    size_t dataPos = 0;
    bool isDir = false;
    bool encrypted = false;
    bool solid = false;
    bool split = false;
    int version = 0;
    bool stored = false;
    bool hasCrc = false;
    uint32_t crc = 0;
    uint64_t dict = 0;
    // RAR 3.x
    bool hasSalt = false;
    uint8_t salt[8] = {0};
    // RAR 5
    uint8_t salt5[16] = {0};
    uint8_t iv5[16] = {0};
    int lg2 = 0;
    bool hasCheck = false;
    uint8_t check[12] = {0};
    bool useMac = false;
};

inline uint16_t U16(const uint8_t *p) {
    return static_cast<uint16_t>(p[0] | (p[1] << 8));
}
inline uint32_t U32(const uint8_t *p) {
    return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) | (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

void AppendUtf8(std::string &s, uint32_t cp) {
    if (cp < 0x80) {
        s.push_back(static_cast<char>(cp));
    } else if (cp < 0x800) {
        s.push_back(static_cast<char>(0xC0 | (cp >> 6)));
        s.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
        s.push_back(static_cast<char>(0xE0 | (cp >> 12)));
        s.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        s.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else {
        s.push_back(static_cast<char>(0xF0 | (cp >> 18)));
        s.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        s.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        s.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

// UTF-8 -> code points (false on malformed input)
bool DecodeUtf8(const uint8_t *p, size_t n, std::vector<uint32_t> &cps) {
    cps.clear();
    size_t i = 0;
    while (i < n) {
        uint32_t c = p[i];
        int extra;
        if (c < 0x80) {
            extra = 0;
        } else if ((c & 0xE0) == 0xC0) {
            extra = 1;
            c &= 0x1F;
        } else if ((c & 0xF0) == 0xE0) {
            extra = 2;
            c &= 0x0F;
        } else if ((c & 0xF8) == 0xF0) {
            extra = 3;
            c &= 0x07;
        } else {
            return false;
        }
        if (extra > 0 && i + static_cast<size_t>(extra) >= n) {
            return false;
        }
        for (int k = 1; k <= extra; k++) {
            uint8_t b = p[i + k];
            if ((b & 0xC0) != 0x80) {
                return false;
            }
            c = (c << 6) | (b & 0x3F);
        }
        cps.push_back(c);
        i += 1 + extra;
    }
    return true;
}

std::vector<uint8_t> Utf16le(const std::string &s) {
    std::vector<uint32_t> cps;
    std::vector<uint8_t> out;
    if (!DecodeUtf8(reinterpret_cast<const uint8_t *>(s.data()), s.size(), cps)) {
        for (unsigned char c : s) {
            cps.push_back(c);
        }
    }
    for (uint32_t c : cps) {
        if (c >= 0x10000) {
            c -= 0x10000;
            uint32_t hi = 0xD800 + (c >> 10);
            uint32_t lo = 0xDC00 + (c & 0x3FF);
            out.push_back(static_cast<uint8_t>(hi));
            out.push_back(static_cast<uint8_t>(hi >> 8));
            out.push_back(static_cast<uint8_t>(lo));
            out.push_back(static_cast<uint8_t>(lo >> 8));
        } else {
            out.push_back(static_cast<uint8_t>(c));
            out.push_back(static_cast<uint8_t>(c >> 8));
        }
    }
    return out;
}

std::string Utf16ToUtf8(const std::vector<uint32_t> &w) {
    std::string s;
    for (size_t i = 0; i < w.size(); i++) {
        uint32_t c = w[i];
        if (c >= 0xD800 && c < 0xDC00 && i + 1 < w.size() && w[i + 1] >= 0xDC00 && w[i + 1] < 0xE000) {
            c = 0x10000 + ((c - 0xD800) << 10) + (w[i + 1] - 0xDC00);
            i++;
        }
        AppendUtf8(s, c);
    }
    return s;
}

// names without the Unicode flag: UTF-8 when valid, else one byte per character
std::string BytesName(const uint8_t *p, size_t n) {
    std::vector<uint32_t> cps;
    if (DecodeUtf8(p, n, cps)) {
        return std::string(reinterpret_cast<const char *>(p), n);
    }
    std::string s;
    for (size_t i = 0; i < n; i++) {
        AppendUtf8(s, p[i]);
    }
    return s;
}

// RAR 2.x - 4.x Unicode names: the ASCII name, a zero byte, then the compact UTF-16 encoding
std::string DecodeRar4Name(const uint8_t *name, size_t nameSize) {
    size_t zero = 0;
    while (zero < nameSize && name[zero] != 0) {
        zero++;
    }
    if (zero == nameSize) {
        return BytesName(name, nameSize);
    }
    const uint8_t *enc = name + zero + 1;
    size_t encSize = nameSize - zero - 1;
    const size_t maxDec = 1024;
    std::vector<uint32_t> w;
    size_t encPos = 0;
    size_t decPos = 0;
    uint32_t highByte = encPos < encSize ? enc[encPos++] : 0;
    uint32_t flags = 0;
    uint32_t flagBits = 0;
    while (encPos < encSize && decPos < maxDec) {
        if (flagBits == 0) {
            flags = enc[encPos++];
            flagBits = 8;
        }
        switch (flags >> 6) {
            case 0:
                if (encPos >= encSize) {
                    break;
                }
                w.push_back(enc[encPos++]);
                decPos++;
                break;
            case 1:
                if (encPos >= encSize) {
                    break;
                }
                w.push_back(enc[encPos++] + (highByte << 8));
                decPos++;
                break;
            case 2:
                if (encPos + 1 >= encSize) {
                    break;
                }
                w.push_back(enc[encPos] + (static_cast<uint32_t>(enc[encPos + 1]) << 8));
                encPos += 2;
                decPos++;
                break;
            default: {
                if (encPos >= encSize) {
                    break;
                }
                int length = enc[encPos++];
                if (length & 0x80) {
                    if (encPos >= encSize) {
                        break;
                    }
                    uint8_t correction = enc[encPos++];
                    for (length = (length & 0x7F) + 2; length > 0 && decPos < maxDec; length--, decPos++) {
                        uint32_t c = decPos < zero ? name[decPos] : 0;
                        w.push_back(((c + correction) & 0xFF) + (highByte << 8));
                    }
                } else {
                    for (length += 2; length > 0 && decPos < maxDec && decPos < zero; length--, decPos++) {
                        w.push_back(name[decPos]);
                    }
                }
                break;
            }
        }
        flags = (flags << 2) & 0xFF;
        flagBits -= 2;
    }
    return Utf16ToUtf8(w);
}

std::string Slashes(std::string s) {
    for (char &c : s) {
        if (c == '\\') {
            c = '/';
        }
    }
    return s;
}

bool ReadVint(const uint8_t *p, size_t len, size_t &pos, uint64_t &v) {
    v = 0;
    for (int shift = 0; shift < 64; shift += 7) {
        if (pos >= len) {
            return false;
        }
        uint8_t b = p[pos++];
        v |= static_cast<uint64_t>(b & 0x7F) << shift;
        if (!(b & 0x80)) {
            return true;
        }
    }
    return false;
}

class Reader {
public:
    Reader(const uint8_t *data, size_t len, const std::string &pw, int mode) : d_(data), len_(len), pw_(pw),
                                                                               mode_(mode) {}

    RarResult Run() {
        if (len_ >= 8 && std::memcmp(d_, "Rar!\x1A\x07\x01\x00", 8) == 0) {
            r_.status = ParseRar5();
        } else if (len_ >= 7 && std::memcmp(d_, "Rar!\x1A\x07\x00", 7) == 0) {
            r_.status = ParseRar4();
        } else {
            r_.status = kRarCorrupt;
        }
        if (r_.status == kRarOk) {
            r_.status = Produce();
        }
        return std::move(r_);
    }

private:
    // ------------------------------------------------------------ keys
    const std::vector<uint8_t> &Rar3Key(const uint8_t *salt) {
        std::string k = salt != nullptr ? std::string(reinterpret_cast<const char *>(salt), 8) : std::string("-");
        auto it = rar3Keys_.find(k);
        if (it != rar3Keys_.end()) {
            return it->second;
        }
        if (pwUtf16_.empty()) {
            pwUtf16_ = Utf16le(pw_);
        }
        rar3Keys_[k] = Rar3AesKeyIv(pwUtf16_.data(), pwUtf16_.size(), salt);
        return rar3Keys_[k];
    }

    struct Rar5Key {
        uint8_t key[32];
        uint8_t hashKey[32];
        uint8_t check[8];
    };

    const Rar5Key &Rar5Keys(const uint8_t salt[16], int lg2) {
        std::string k(reinterpret_cast<const char *>(salt), 16);
        k.push_back(static_cast<char>(lg2));
        auto it = rar5Keys_.find(k);
        if (it != rar5Keys_.end()) {
            return it->second;
        }
        Rar5Key key;
        std::string pw = pw_.size() > 127 * 4 ? pw_.substr(0, 127 * 4) : pw_;
        itb::Rar5Keys(reinterpret_cast<const uint8_t *>(pw.data()), pw.size(), salt, lg2, key.key, key.hashKey,
                      key.check);
        rar5Keys_[k] = key;
        return rar5Keys_[k];
    }

    // stored check value: 8 bytes + the first 4 bytes of their SHA-256; false = the password is wrong
    bool Rar5PasswordOk(const Rar5Key &key, const uint8_t check[12]) {
        uint8_t digest[32];
        Sha256 sha;
        sha.Update(check, 8);
        sha.Final(digest);
        if (std::memcmp(digest, check + 8, 4) != 0) {
            return true;  // damaged check value: let the CRC decide
        }
        return std::memcmp(key.check, check, 8) == 0;
    }

    // ------------------------------------------------------------ RAR 1.5 - 4.x
    int ParseRar4() {
        size_t pos = 7;
        bool encHeaders = false;
        while (pos + 7 <= len_) {
            std::vector<uint8_t> hdr;
            size_t span;
            if (encHeaders) {
                if (pos + 8 + 16 > len_) {
                    break;
                }
                const std::vector<uint8_t> &ki = Rar3Key(d_ + pos);
                size_t avail = (len_ - pos - 8) & ~static_cast<size_t>(15);
                uint8_t first[16];
                std::memcpy(first, d_ + pos + 8, 16);
                AesCbcDecryptor(ki.data(), 128, ki.data() + 16).Decrypt(first, 16);
                uint32_t headSize = U16(first + 5);
                size_t full = (headSize + 15) & ~static_cast<size_t>(15);
                if (headSize < 7 || full > avail) {
                    return kRarBadPassword;
                }
                hdr.assign(d_ + pos + 8, d_ + pos + 8 + full);
                AesCbcDecryptor(ki.data(), 128, ki.data() + 16).Decrypt(hdr.data(), full);
                hdr.resize(headSize);
                if ((Crc32(hdr.data() + 2, headSize - 2) & 0xFFFF) != U16(hdr.data())) {
                    return kRarBadPassword;
                }
                span = 8 + full;
            } else {
                uint32_t headSize = U16(d_ + pos + 5);
                if (headSize < 7 || pos + headSize > len_) {
                    return r_.entries.empty() && files_.empty() ? kRarCorrupt : kRarOk;
                }
                hdr.assign(d_ + pos, d_ + pos + headSize);
                span = headSize;
            }
            const uint8_t *h = hdr.data();
            size_t hs = hdr.size();
            uint8_t type = h[2];
            uint16_t flags = U16(h + 3);
            uint64_t dataSize = 0;
            if (type == 0x74 || type == 0x7A) {
                if (hs < 32) {
                    return kRarCorrupt;
                }
                dataSize = U32(h + 7);
                if ((flags & 0x100) && hs >= 40) {
                    dataSize |= static_cast<uint64_t>(U32(h + 32)) << 32;
                }
            } else if ((flags & 0x8000) && hs >= 11) {
                dataSize = U32(h + 7);
            }
            if (type == 0x73) {
                archiveSolid_ = (flags & 0x0008) != 0;
                if (flags & 0x0080) {
                    encHeaders = true;
                    r_.passwordProtected = true;
                    r_.headersEncrypted = true;
                    if (pw_.empty()) {
                        return kRarNeedPassword;
                    }
                }
            } else if (type == 0x74) {
                FileRec f;
                f.packSize = dataSize;
                f.unpSize = U32(h + 11);
                f.crc = U32(h + 16);
                f.hasCrc = true;
                f.version = h[24];
                f.stored = h[25] == 0x30;
                uint32_t nameSize = U16(h + 26);
                size_t off = 32;
                if (flags & 0x100) {
                    if (hs < 40) {
                        return kRarCorrupt;
                    }
                    uint32_t highUnp = U32(h + 36);
                    f.unpSize |= static_cast<uint64_t>(highUnp) << 32;
                    off = 40;
                    f.sizeUnknown = highUnp == 0x7FFFFFFF && U32(h + 11) == 0xFFFFFFFF;
                }
                if (off + nameSize > hs) {
                    return kRarCorrupt;
                }
                f.name = Slashes((flags & 0x200) ? DecodeRar4Name(h + off, nameSize) : BytesName(h + off, nameSize));
                off += nameSize;
                if ((flags & 0x400) && off + 8 <= hs) {
                    f.hasSalt = true;
                    std::memcpy(f.salt, h + off, 8);
                }
                f.isDir = (flags & 0xE0) == 0xE0;
                f.encrypted = (flags & 0x04) != 0;
                f.solid = (flags & 0x10) != 0;
                f.split = (flags & 0x03) != 0;
                f.dict = f.isDir ? 0 : (0x10000ull << ((flags >> 5) & 7));
                f.dataPos = pos + span;
                if (f.encrypted) {
                    r_.passwordProtected = true;
                }
                files_.push_back(f);
            } else if (type == 0x7B) {
                break;
            }
            uint64_t next = pos + span + dataSize;
            if (next > len_ || next <= pos) {
                // a truncated last block: keep what was listed
                break;
            }
            pos = static_cast<size_t>(next);
        }
        return kRarOk;
    }

    // ------------------------------------------------------------ RAR 5
    int ParseRar5() {
        size_t pos = 8;
        bool encHeaders = false;
        uint8_t hdrKey[32] = {0};
        while (pos < len_) {
            std::vector<uint8_t> dec;
            const uint8_t *h;
            size_t total;
            size_t next;
            if (encHeaders) {
                if (pos + 32 > len_) {
                    break;
                }
                uint8_t first[16];
                std::memcpy(first, d_ + pos + 16, 16);
                AesCbcDecryptor(hdrKey, 256, d_ + pos).Decrypt(first, 16);
                size_t vp = 4;
                uint64_t size;
                if (!ReadVint(first, 16, vp, size) || size > (2u << 20)) {
                    return kRarBadPassword;
                }
                total = vp + static_cast<size_t>(size);
                size_t padded = (total + 15) & ~static_cast<size_t>(15);
                if (pos + 16 + padded > len_) {
                    return kRarCorrupt;
                }
                dec.assign(d_ + pos + 16, d_ + pos + 16 + padded);
                AesCbcDecryptor(hdrKey, 256, d_ + pos).Decrypt(dec.data(), padded);
                h = dec.data();
                next = pos + 16 + padded;
            } else {
                if (pos + 5 > len_) {
                    break;
                }
                size_t vp = pos + 4;
                uint64_t size;
                if (!ReadVint(d_, len_, vp, size) || size > (2u << 20)) {
                    return kRarCorrupt;
                }
                total = vp - pos + static_cast<size_t>(size);
                if (pos + total > len_) {
                    return files_.empty() ? kRarCorrupt : kRarOk;
                }
                h = d_ + pos;
                next = pos + total;
            }
            if (Crc32(h + 4, total - 4) != U32(h)) {
                return encHeaders ? kRarBadPassword : kRarCorrupt;
            }
            size_t p = 4;
            uint64_t size;
            uint64_t type;
            uint64_t flags;
            uint64_t extraSize = 0;
            uint64_t dataSize = 0;
            ReadVint(h, total, p, size);
            if (!ReadVint(h, total, p, type) || !ReadVint(h, total, p, flags)) {
                return kRarCorrupt;
            }
            if ((flags & 1) && !ReadVint(h, total, p, extraSize)) {
                return kRarCorrupt;
            }
            if ((flags & 2) && !ReadVint(h, total, p, dataSize)) {
                return kRarCorrupt;
            }
            if (extraSize > total) {
                return kRarCorrupt;
            }
            size_t extraStart = total - static_cast<size_t>(extraSize);
            if (type == 1) {
                uint64_t archFlags = 0;
                ReadVint(h, total, p, archFlags);
                archiveSolid_ = (archFlags & 4) != 0;
            } else if (type == 4) {
                uint64_t ver;
                uint64_t cflags;
                if (!ReadVint(h, total, p, ver) || !ReadVint(h, total, p, cflags) || p + 17 > total) {
                    return kRarCorrupt;
                }
                r_.passwordProtected = true;
                r_.headersEncrypted = true;
                if (ver != 0) {
                    return kRarUnsupported;
                }
                int lg2 = h[p++];
                const uint8_t *salt = h + p;
                p += 16;
                if (pw_.empty()) {
                    return kRarNeedPassword;
                }
                if (lg2 > 24) {
                    return kRarUnsupported;
                }
                const Rar5Key &key = Rar5Keys(salt, lg2);
                if ((cflags & 1) && p + 12 <= total && !Rar5PasswordOk(key, h + p)) {
                    return kRarBadPassword;
                }
                std::memcpy(hdrKey, key.key, 32);
                encHeaders = true;
            } else if (type == 2) {
                FileRec f;
                uint64_t fflags;
                uint64_t unp;
                uint64_t attr;
                if (!ReadVint(h, extraStart, p, fflags) || !ReadVint(h, extraStart, p, unp) ||
                    !ReadVint(h, extraStart, p, attr)) {
                    return kRarCorrupt;
                }
                if (fflags & 2) {
                    p += 4;
                }
                if (fflags & 4) {
                    if (p + 4 > extraStart) {
                        return kRarCorrupt;
                    }
                    f.crc = U32(h + p);
                    f.hasCrc = true;
                    p += 4;
                }
                uint64_t comp;
                uint64_t host;
                uint64_t nameLen;
                if (!ReadVint(h, extraStart, p, comp) || !ReadVint(h, extraStart, p, host) ||
                    !ReadVint(h, extraStart, p, nameLen) || p + nameLen > extraStart) {
                    return kRarCorrupt;
                }
                f.name = Slashes(BytesName(h + p, static_cast<size_t>(nameLen)));
                f.isDir = (fflags & 1) != 0;
                f.sizeUnknown = (fflags & 8) != 0;
                f.unpSize = f.sizeUnknown ? 0 : unp;
                uint32_t cver = static_cast<uint32_t>(comp & 0x3F);
                f.version = cver == 0 ? 50 : (cver == 1 ? 70 : 0);
                f.solid = (comp & 0x40) != 0;
                f.stored = ((comp >> 7) & 7) == 0;
                uint32_t dictBits = static_cast<uint32_t>((comp >> 10) & (cver == 0 ? 0xF : 0x1F));
                f.dict = 0x20000ull << dictBits;
                if (cver == 1) {
                    f.dict += f.dict / 32 * ((comp >> 15) & 0x1F);
                }
                f.split = (flags & 0x18) != 0;
                f.packSize = dataSize;
                f.dataPos = next;
                // extra records
                size_t e = extraStart;
                while (e < total) {
                    uint64_t recSize;
                    if (!ReadVint(h, total, e, recSize) || recSize == 0 || e + recSize > total) {
                        break;
                    }
                    size_t recEnd = e + static_cast<size_t>(recSize);
                    size_t q = e;
                    uint64_t recType;
                    if (ReadVint(h, recEnd, q, recType) && recType == 1) {
                        uint64_t ver;
                        uint64_t cflags;
                        if (ReadVint(h, recEnd, q, ver) && ReadVint(h, recEnd, q, cflags) && q + 33 <= recEnd) {
                            f.encrypted = true;
                            f.lg2 = h[q++];
                            std::memcpy(f.salt5, h + q, 16);
                            q += 16;
                            std::memcpy(f.iv5, h + q, 16);
                            q += 16;
                            if ((cflags & 1) && q + 12 <= recEnd) {
                                f.hasCheck = true;
                                std::memcpy(f.check, h + q, 12);
                            }
                            f.useMac = (cflags & 2) != 0;
                            if (ver != 0) {
                                f.version = 0;
                            }
                        }
                    }
                    e = recEnd;
                }
                if (f.encrypted) {
                    r_.passwordProtected = true;
                }
                files_.push_back(f);
            } else if (type == 5) {
                break;
            }
            uint64_t after = next + dataSize;
            if (after > len_) {
                break;
            }
            pos = static_cast<size_t>(after);
        }
        return kRarOk;
    }

    // ------------------------------------------------------------ extraction
    int Decrypt(const FileRec &f, std::vector<uint8_t> &buf) {
        if (pw_.empty()) {
            return kRarNeedPassword;
        }
        if (f.version >= 50) {
            if (f.lg2 > 24) {
                return kRarUnsupported;
            }
            const Rar5Key &key = Rar5Keys(f.salt5, f.lg2);
            if (f.hasCheck && !Rar5PasswordOk(key, f.check)) {
                return kRarBadPassword;
            }
            AesCbcDecryptor(key.key, 256, f.iv5).Decrypt(buf.data(), buf.size());
            return kRarOk;
        }
        if (f.version < 29) {
            return kRarUnsupported;  // the pre-2.9 ciphers are not read by the source's junrar either
        }
        const std::vector<uint8_t> &ki = Rar3Key(f.hasSalt ? f.salt : nullptr);
        AesCbcDecryptor(ki.data(), 128, ki.data() + 16).Decrypt(buf.data(), buf.size());
        return kRarOk;
    }

    int Produce() {
        size_t window = 4u << 20;
        for (const FileRec &f : files_) {
            if (!f.isDir && !f.stored && f.version >= 50) {
                if (f.dict > kMaxDictionary) {
                    if (mode_ != kRarList) {
                        return kRarUnsupported;
                    }
                    continue;
                }
                while (window < f.dict) {
                    window <<= 1;
                }
            }
        }
        std::unique_ptr<RarUnpacker> unp;
        bool anyUnpacked = false;
        bool stop = false;
        for (const FileRec &f : files_) {
            RarEntry e;
            e.name = f.name;
            e.size = f.sizeUnknown ? 0 : f.unpSize;
            e.isDir = f.isDir;
            e.encrypted = f.encrypted;
            if (mode_ == kRarList || f.isDir || stop) {
                r_.entries.push_back(std::move(e));
                continue;
            }
            if (f.split || f.version == 0) {
                return kRarUnsupported;
            }
            if (f.unpSize > kMaxEntrySize || f.dataPos + f.packSize > len_) {
                return kRarCorrupt;
            }
            std::vector<uint8_t> buf(d_ + f.dataPos, d_ + f.dataPos + f.packSize);
            if (f.encrypted) {
                int st = Decrypt(f, buf);
                if (st != kRarOk) {
                    return st;
                }
            }
            if (f.stored) {
                uint64_t n = f.sizeUnknown ? buf.size() : f.unpSize;
                if (n > buf.size()) {
                    return f.encrypted ? kRarBadPassword : kRarCorrupt;
                }
                e.data.assign(buf.begin(), buf.begin() + static_cast<long>(n));
            } else {
                if (!unp) {
                    unp.reset(new RarUnpacker());
                    if (!unp->Init(window)) {
                        return kRarUnsupported;
                    }
                }
                bool solid = f.solid && anyUnpacked;
                uint64_t dest = f.sizeUnknown ? kMaxEntrySize : f.unpSize;
                if (!unp->Unpack(f.version, solid, buf.data(), buf.size(), dest, e.data)) {
                    return f.encrypted ? kRarBadPassword : kRarUnsupported;
                }
                anyUnpacked = true;
            }
            if (!f.sizeUnknown && e.data.size() != f.unpSize) {
                return f.encrypted ? kRarBadPassword : kRarCorrupt;
            }
            if (f.hasCrc) {
                uint32_t crc = Crc32(e.data.data(), e.data.size());
                if (f.encrypted && f.useMac) {
                    const Rar5Key &key = Rar5Keys(f.salt5, f.lg2);
                    uint8_t raw[4] = {static_cast<uint8_t>(crc), static_cast<uint8_t>(crc >> 8),
                                      static_cast<uint8_t>(crc >> 16), static_cast<uint8_t>(crc >> 24)};
                    uint8_t digest[32];
                    HmacSha256(key.hashKey, 32, raw, 4, digest);
                    crc = 0;
                    for (int i = 0; i < 32; i++) {
                        crc ^= static_cast<uint32_t>(digest[i]) << ((i & 3) * 8);
                    }
                }
                if (crc != f.crc) {
                    return f.encrypted ? kRarBadPassword : kRarCorrupt;
                }
            }
            e.hasData = true;
            r_.entries.push_back(std::move(e));
            if (mode_ == kRarVerify && f.encrypted) {
                stop = true;
            }
        }
        return kRarOk;
    }

    const uint8_t *d_;
    size_t len_;
    std::string pw_;
    int mode_;
    std::vector<uint8_t> pwUtf16_;
    bool archiveSolid_ = false;
    std::vector<FileRec> files_;
    std::map<std::string, std::vector<uint8_t>> rar3Keys_;
    std::map<std::string, Rar5Key> rar5Keys_;
    RarResult r_;
};

void Put32(std::vector<uint8_t> &o, uint32_t v) {
    o.push_back(static_cast<uint8_t>(v));
    o.push_back(static_cast<uint8_t>(v >> 8));
    o.push_back(static_cast<uint8_t>(v >> 16));
    o.push_back(static_cast<uint8_t>(v >> 24));
}

}  // namespace

RarResult RarRead(const uint8_t *data, size_t len, const std::string &password, int mode) {
    try {
        return Reader(data, len, password, mode).Run();
    } catch (...) {
        RarResult r;
        r.status = kRarCorrupt;
        return r;
    }
}

std::vector<uint8_t> RarSerialize(const RarResult &r) {
    std::vector<uint8_t> o;
    size_t total = 12;
    for (const RarEntry &e : r.entries) {
        total += 20 + e.name.size() + e.data.size();
    }
    o.reserve(total);
    Put32(o, static_cast<uint32_t>(r.status));
    Put32(o, (r.passwordProtected ? 1u : 0u) | (r.headersEncrypted ? 2u : 0u));
    Put32(o, static_cast<uint32_t>(r.entries.size()));
    for (const RarEntry &e : r.entries) {
        o.push_back(e.isDir ? 1 : 0);
        o.push_back(e.encrypted ? 1 : 0);
        o.push_back(e.hasData ? 1 : 0);
        o.push_back(0);
        Put32(o, static_cast<uint32_t>(e.size));
        Put32(o, static_cast<uint32_t>(e.size >> 32));
        Put32(o, static_cast<uint32_t>(e.name.size()));
        o.insert(o.end(), e.name.begin(), e.name.end());
        Put32(o, static_cast<uint32_t>(e.data.size()));
        o.insert(o.end(), e.data.begin(), e.data.end());
    }
    return o;
}

}  // namespace itb
