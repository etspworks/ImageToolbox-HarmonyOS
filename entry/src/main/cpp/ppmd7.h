// PPMd variant H model (Dmitry Shkarin's PPMd var.H as in the LZMA SDK's Ppmd7.c): the model works on a byte arena
// with 32-bit offsets; the range coder is supplied by the caller (7z or RAR flavour).
#ifndef ITB_PPMD7_H
#define ITB_PPMD7_H

#include <cstdint>
#include <cstring>
#include <vector>

namespace itb {

class PpmdRangeDecoder {
public:
    virtual ~PpmdRangeDecoder() = default;
    virtual uint32_t GetThreshold(uint32_t total) = 0;
    virtual void Decode(uint32_t start, uint32_t size) = 0;
    virtual uint32_t DecodeBit(uint32_t size0, uint32_t total) = 0;
};

class PpmdRangeEncoder {
public:
    virtual ~PpmdRangeEncoder() = default;
    virtual void Encode(uint32_t start, uint32_t size, uint32_t total) = 0;
    virtual void EncodeBit0(uint32_t size0) = 0;
    virtual void EncodeBit1(uint32_t size0) = 0;
};

class Ppmd7 {
public:
    explicit Ppmd7(uint32_t memSize);
    void Init(unsigned maxOrder);
    // -1 = end marker, -2 = data error
    int DecodeSymbol(PpmdRangeDecoder &rc);
    void EncodeSymbol(PpmdRangeEncoder &rc, int symbol);

private:
    struct See {
        uint16_t summ;
        uint8_t shift;
        uint8_t count;
    };

    // arena access
    inline uint16_t R16(uint32_t o) const {
        uint16_t v;
        std::memcpy(&v, &base_[o], 2);
        return v;
    }
    inline uint32_t R32(uint32_t o) const {
        uint32_t v;
        std::memcpy(&v, &base_[o], 4);
        return v;
    }
    inline void W16(uint32_t o, uint16_t v) {
        std::memcpy(&base_[o], &v, 2);
    }
    inline void W32(uint32_t o, uint32_t v) {
        std::memcpy(&base_[o], &v, 4);
    }
    // context: NumStats @0, SummFreq @2, Stats @4, Suffix @8; its OneState lives at +2
    inline uint16_t NumStats(uint32_t c) const {
        return R16(c);
    }
    inline void SetNumStats(uint32_t c, uint16_t v) {
        W16(c, v);
    }
    inline uint16_t SummFreq(uint32_t c) const {
        return R16(c + 2);
    }
    inline void SetSummFreq(uint32_t c, uint16_t v) {
        W16(c + 2, v);
    }
    inline uint32_t Stats(uint32_t c) const {
        return R32(c + 4);
    }
    inline void SetStats(uint32_t c, uint32_t v) {
        W32(c + 4, v);
    }
    inline uint32_t Suffix(uint32_t c) const {
        return R32(c + 8);
    }
    inline void SetSuffix(uint32_t c, uint32_t v) {
        W32(c + 8, v);
    }
    inline uint32_t OneState(uint32_t c) const {
        return c + 2;
    }
    // state: Symbol @0, Freq @1, SuccessorLow @2, SuccessorHigh @4 (6 bytes)
    inline uint8_t Sym(uint32_t s) const {
        return base_[s];
    }
    inline void SetSym(uint32_t s, uint8_t v) {
        base_[s] = v;
    }
    inline uint8_t Freq(uint32_t s) const {
        return base_[s + 1];
    }
    inline void SetFreq(uint32_t s, uint8_t v) {
        base_[s + 1] = v;
    }
    inline uint32_t Successor(uint32_t s) const {
        return static_cast<uint32_t>(R16(s + 2)) | (static_cast<uint32_t>(R16(s + 4)) << 16);
    }
    inline void SetSuccessor(uint32_t s, uint32_t v) {
        W16(s + 2, static_cast<uint16_t>(v & 0xFFFF));
        W16(s + 4, static_cast<uint16_t>(v >> 16));
    }
    inline void CopyState(uint32_t dst, uint32_t src) {
        std::memmove(&base_[dst], &base_[src], 6);
    }
    inline void SwapStates(uint32_t a, uint32_t b) {
        uint8_t t[6];
        std::memcpy(t, &base_[a], 6);
        std::memmove(&base_[a], &base_[b], 6);
        std::memcpy(&base_[b], t, 6);
    }

    void InsertNode(uint32_t node, unsigned indx);
    uint32_t RemoveNode(unsigned indx);
    void SplitBlock(uint32_t ptr, unsigned oldIndx, unsigned newIndx);
    void GlueFreeBlocks();
    uint32_t AllocUnitsRare(unsigned indx);
    uint32_t AllocUnits(unsigned indx);
    uint32_t ShrinkUnits(uint32_t oldPtr, unsigned oldNU, unsigned newNU);
    void RestartModel();
    uint32_t CreateSuccessors(bool skip);
    void UpdateModel();
    void Rescale();
    See *MakeEscFreq(unsigned numMasked, uint32_t *escFreq);
    void NextContext();
    void Update1();
    void Update1_0();
    void UpdateBin();
    void Update2();
    uint16_t *BinSumm();
    static void SeeUpdate(See *see);

    std::vector<uint8_t> base_;
    uint32_t size_;
    uint32_t alignOffset_;
    uint32_t minContext_ = 0;
    uint32_t maxContext_ = 0;
    uint32_t foundState_ = 0;
    unsigned orderFall_ = 0;
    unsigned initEsc_ = 0;
    unsigned prevSuccess_ = 0;
    unsigned maxOrder_ = 0;
    unsigned hiBitsFlag_ = 0;
    int32_t runLength_ = 0;
    int32_t initRL_ = 0;
    uint32_t glueCount_ = 0;
    uint32_t loUnit_ = 0;
    uint32_t hiUnit_ = 0;
    uint32_t text_ = 0;
    uint32_t unitsStart_ = 0;
    uint8_t indx2Units_[38];
    uint8_t units2Indx_[128];
    uint32_t freeList_[38];
    uint8_t ns2Indx_[256];
    uint8_t ns2BSIndx_[256];
    uint8_t hb2Flag_[256];
    See dummySee_;
    See see_[25][16];
    uint16_t binSumm_[128][64];
};

}  // namespace itb

#endif
