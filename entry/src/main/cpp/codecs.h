// Archive codecs written for HarmonyOS (the system ships only zlib): LZMA / LZMA2 with the .lzma, .lz (lzip) and
// .xz containers, LZ4 frames, BZIP2, ZSTD, Brotli and PPMd (7z variant H). Each returns false on malformed input.
#ifndef ITB_CODECS_H
#define ITB_CODECS_H

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace itb {

uint32_t Crc32(const uint8_t *data, size_t len, uint32_t crc = 0);
uint64_t Crc64(const uint8_t *data, size_t len, uint64_t crc = 0);

// LZMA properties as in the LZMA SDK (lc, lp, pb, dictionary size)
struct LzmaProps {
    int lc = 3;
    int lp = 0;
    int pb = 2;
    uint32_t dictSize = 1u << 23;
};

// presets of the 1 / 6 / 9 compression levels (dictionary, search depth, nice length)
LzmaProps LzmaPropsForLevel(int level);

// raw LZMA stream (no header); endMarker appends the end-of-stream marker
std::vector<uint8_t> LzmaEncodeRaw(const uint8_t *data, size_t len, const LzmaProps &props, int level,
                                   bool endMarker);
// raw LZMA2 chunk stream (ends with the 0x00 end marker)
std::vector<uint8_t> Lzma2EncodeRaw(const uint8_t *data, size_t len, const LzmaProps &props, int level);
// the LZMA2 dictionary-size property byte
uint8_t Lzma2DictProp(uint32_t dictSize);

// raw LZMA decode: outSize = (size_t)-1 means "until the end marker"
bool LzmaDecodeRaw(const uint8_t *in, size_t inLen, const LzmaProps &props, size_t outSize,
                   std::vector<uint8_t> &out, size_t *consumed = nullptr);
bool Lzma2DecodeRaw(const uint8_t *in, size_t inLen, uint32_t dictSize, std::vector<uint8_t> &out,
                    size_t *consumed = nullptr);

// containers
std::vector<uint8_t> LzmaAloneCompress(const uint8_t *data, size_t len, int level);
bool LzmaAloneDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);
std::vector<uint8_t> LzipCompress(const uint8_t *data, size_t len, int level);
bool LzipDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);
std::vector<uint8_t> XzCompress(const uint8_t *data, size_t len, int level);
bool XzDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);

// LZ4 frame format (block-independent 4 MiB blocks, content checksum)
std::vector<uint8_t> Lz4FrameCompress(const uint8_t *data, size_t len, int level);
bool Lz4FrameDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);

// BZIP2 (.bz2 stream); level = block size in 100k units (1..9)
std::vector<uint8_t> Bzip2Compress(const uint8_t *data, size_t len, int level);
bool Bzip2Decompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);

// ZSTD frame
std::vector<uint8_t> ZstdCompress(const uint8_t *data, size_t len, int level);
bool ZstdDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);

// Brotli stream
std::vector<uint8_t> BrotliCompress(const uint8_t *data, size_t len, int level);
bool BrotliDecompress(const uint8_t *data, size_t len, std::vector<uint8_t> &out);

// PPMd variant H as used by 7z (order, memory size in bytes)
std::vector<uint8_t> Ppmd7Compress(const uint8_t *data, size_t len, int order, uint32_t memSize);
bool Ppmd7Decompress(const uint8_t *data, size_t len, int order, uint32_t memSize, size_t outSize,
                     std::vector<uint8_t> &out);

// dispatcher used by the N-API layer: op = "xz", "unxz", "lzma", "unlzma", "lzip", "unlzip", "lz4", "unlz4",
// "bzip2", "unbzip2", "zstd", "unzstd", "brotli", "unbrotli"
bool RunCodec(const std::string &op, const uint8_t *data, size_t len, int level, std::vector<uint8_t> &out);
// 7z coder decode: method = "lzma1" (5 property bytes), "lzma2" (1), "bzip2", "ppmd" (order + memory size)
bool RunCoderDecode(const std::string &method, const uint8_t *props, size_t propsLen, const uint8_t *data,
                    size_t len, size_t outSize, std::vector<uint8_t> &out);

}  // namespace itb

#endif
