// Message digests of the BouncyCastle provider the Android app lists in Checksum Tools (HashingType.entries), the ones
// HarmonyOS cryptoFramework lacks. Streaming: create by name, update with chunks, final returns the digest bytes.
#pragma once
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace itb {

class Digest {
public:
    virtual ~Digest() = default;
    virtual void Update(const uint8_t *data, size_t len) = 0;
    virtual std::vector<uint8_t> Final() = 0;
};

// nullptr for an unknown name
std::unique_ptr<Digest> CreateDigest(const std::string &name);

}  // namespace itb
