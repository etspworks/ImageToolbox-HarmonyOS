// RAR decompression: the 1.5, 2.0 (with multimedia/audio blocks), 2.9 (LZ + PPMd + the RarVM standard filters) and
// 5.0 / 7.0 formats, kept as one state machine so solid archives can continue from the previous file.
#ifndef ITB_RARUNPACK_H
#define ITB_RARUNPACK_H

#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

namespace itb {

class RarUnpacker {
public:
    RarUnpacker();
    ~RarUnpacker();
    // windowSize: a power of two, at least the archive's dictionary size
    bool Init(size_t windowSize);
    // version: 15, 20, 26, 29, 36 (RAR 1.5 - 4.x), 50 or 70 (RAR 5 / 7); returns false on unsupported data
    // (the caller checks the CRC for damaged data)
    bool Unpack(int version, bool solid, const uint8_t *in, size_t inLen, uint64_t destSize,
                std::vector<uint8_t> &out);

private:
    struct State;
    std::unique_ptr<State> s_;
};

}  // namespace itb

#endif
