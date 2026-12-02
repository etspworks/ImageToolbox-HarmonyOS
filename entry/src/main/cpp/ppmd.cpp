// PPMd variant H (Ppmd7) model + the 7z range coder (Ppmd7z): the 7z PPMD method.
#include "codecs.h"
#include "ppmd7.h"

#include <algorithm>

namespace itb {
namespace {

const unsigned kMaxO = 64;
const unsigned kUnitSize = 12;
const unsigned kMaxFreq = 124;
const unsigned kIntBits = 7;
const unsigned kPeriodBits = 7;
const unsigned kBinScale = 1u << (kIntBits + kPeriodBits);
const unsigned kNumIndexes = 38;
const uint32_t kTop = 1u << 24;

const uint16_t kInitBinEsc[8] = {0x3CDD, 0x1F3F, 0x59BF, 0x48F3, 0x64A1, 0x5ABC, 0x6632, 0x6051};
const uint8_t kExpEscape[16] = {25, 14, 9, 7, 5, 5, 4, 4, 4, 3, 3, 3, 2, 2, 2, 2};

inline unsigned GetMean(unsigned prob) {
    return (prob + (1u << (kPeriodBits - 2))) >> kPeriodBits;
}

}  // namespace

Ppmd7::Ppmd7(uint32_t memSize) {
    unsigned i;
    unsigned k;
    unsigned m;
    for (i = 0, k = 0; i < kNumIndexes; i++) {
        unsigned step = (i >= 12 ? 4 : (i >> 2) + 1);
        do {
            units2Indx_[k++] = static_cast<uint8_t>(i);
        } while (--step);
        indx2Units_[i] = static_cast<uint8_t>(k);
    }
    ns2BSIndx_[0] = (0 << 1);
    ns2BSIndx_[1] = (1 << 1);
    std::memset(ns2BSIndx_ + 2, (2 << 1), 9);
    std::memset(ns2BSIndx_ + 11, (3 << 1), 256 - 11);
    for (i = 0; i < 3; i++) {
        ns2Indx_[i] = static_cast<uint8_t>(i);
    }
    for (m = i, k = 1; i < 256; i++) {
        ns2Indx_[i] = static_cast<uint8_t>(m);
        if (--k == 0) {
            k = (++m) - 2;
        }
    }
    std::memset(hb2Flag_, 0, 0x40);
    std::memset(hb2Flag_ + 0x40, 8, 0x100 - 0x40);
    size_ = memSize;
    alignOffset_ = 4 - (memSize & 3);
    base_.assign(static_cast<size_t>(alignOffset_) + memSize + kUnitSize, 0);
    std::memset(freeList_, 0, sizeof(freeList_));
}

void Ppmd7::InsertNode(uint32_t node, unsigned indx) {
    W32(node, freeList_[indx]);
    freeList_[indx] = node;
}

uint32_t Ppmd7::RemoveNode(unsigned indx) {
    uint32_t node = freeList_[indx];
    freeList_[indx] = R32(node);
    return node;
}

void Ppmd7::SplitBlock(uint32_t ptr, unsigned oldIndx, unsigned newIndx) {
    unsigned nu = indx2Units_[oldIndx] - indx2Units_[newIndx];
    ptr += indx2Units_[newIndx] * kUnitSize;
    unsigned i = units2Indx_[nu - 1];
    if (indx2Units_[i] != nu) {
        unsigned k = indx2Units_[--i];
        InsertNode(ptr + k * kUnitSize, nu - k - 1);
    }
    InsertNode(ptr, i);
}

void Ppmd7::GlueFreeBlocks() {
    // node: Stamp @0, NU @2, Next @4, Prev @8
    uint32_t head = alignOffset_ + size_;
    uint32_t n = head;
    glueCount_ = 255;
    for (unsigned i = 0; i < kNumIndexes; i++) {
        uint16_t nu = indx2Units_[i];
        uint32_t next = freeList_[i];
        freeList_[i] = 0;
        while (next != 0) {
            uint32_t node = next;
            W32(node + 4, n);
            W32(n + 8, next);
            n = next;
            next = R32(node);
            W16(node, 0);
            W16(node + 2, nu);
        }
    }
    W16(head, 1);
    W32(head + 4, n);
    W32(n + 8, head);
    if (loUnit_ != hiUnit_) {
        W16(loUnit_, 1);
    }
    while (n != head) {
        uint32_t node = n;
        uint32_t nu = R16(node + 2);
        for (;;) {
            uint32_t node2 = node + nu * kUnitSize;
            nu += R16(node2 + 2);
            if (R16(node2) != 0 || nu >= 0x10000) {
                break;
            }
            W32(R32(node2 + 8) + 4, R32(node2 + 4));
            W32(R32(node2 + 4) + 8, R32(node2 + 8));
            W16(node + 2, static_cast<uint16_t>(nu));
        }
        n = R32(node + 4);
    }
    for (n = R32(head + 4); n != head;) {
        uint32_t node = n;
        uint32_t next = R32(node + 4);
        unsigned nu = R16(node + 2);
        for (; nu > 128; nu -= 128, node += 128 * kUnitSize) {
            InsertNode(node, kNumIndexes - 1);
        }
        unsigned i = units2Indx_[nu - 1];
        if (indx2Units_[i] != nu) {
            unsigned k = indx2Units_[--i];
            InsertNode(node + k * kUnitSize, nu - k - 1);
        }
        InsertNode(node, i);
        n = next;
    }
}

uint32_t Ppmd7::AllocUnitsRare(unsigned indx) {
    if (glueCount_ == 0) {
        GlueFreeBlocks();
        if (freeList_[indx] != 0) {
            return RemoveNode(indx);
        }
    }
    unsigned i = indx;
    do {
        if (++i == kNumIndexes) {
            uint32_t numBytes = indx2Units_[indx] * kUnitSize;
            glueCount_--;
            if (unitsStart_ - text_ > numBytes) {
                unitsStart_ -= numBytes;
                return unitsStart_;
            }
            return 0;
        }
    } while (freeList_[i] == 0);
    uint32_t r = RemoveNode(i);
    SplitBlock(r, i, indx);
    return r;
}

uint32_t Ppmd7::AllocUnits(unsigned indx) {
    if (freeList_[indx] != 0) {
        return RemoveNode(indx);
    }
    uint32_t numBytes = indx2Units_[indx] * kUnitSize;
    if (numBytes <= hiUnit_ - loUnit_) {
        uint32_t r = loUnit_;
        loUnit_ += numBytes;
        return r;
    }
    return AllocUnitsRare(indx);
}

uint32_t Ppmd7::ShrinkUnits(uint32_t oldPtr, unsigned oldNU, unsigned newNU) {
    unsigned i0 = units2Indx_[oldNU - 1];
    unsigned i1 = units2Indx_[newNU - 1];
    if (i0 == i1) {
        return oldPtr;
    }
    if (freeList_[i1] != 0) {
        uint32_t ptr = RemoveNode(i1);
        std::memmove(&base_[ptr], &base_[oldPtr], newNU * kUnitSize);
        InsertNode(oldPtr, i0);
        return ptr;
    }
    SplitBlock(oldPtr, i0, i1);
    return oldPtr;
}

void Ppmd7::RestartModel() {
    std::memset(freeList_, 0, sizeof(freeList_));
    text_ = alignOffset_;
    hiUnit_ = text_ + size_;
    loUnit_ = unitsStart_ = hiUnit_ - size_ / 8 / kUnitSize * 7 * kUnitSize;
    glueCount_ = 0;
    orderFall_ = maxOrder_;
    runLength_ = initRL_ = -static_cast<int32_t>((maxOrder_ < 12) ? maxOrder_ : 12) - 1;
    prevSuccess_ = 0;
    hiUnit_ -= kUnitSize;
    minContext_ = maxContext_ = hiUnit_;
    SetSuffix(minContext_, 0);
    SetNumStats(minContext_, 256);
    SetSummFreq(minContext_, 256 + 1);
    foundState_ = loUnit_;
    loUnit_ += (256 / 2) * kUnitSize;
    SetStats(minContext_, foundState_);
    for (unsigned i = 0; i < 256; i++) {
        uint32_t s = foundState_ + i * 6;
        SetSym(s, static_cast<uint8_t>(i));
        SetFreq(s, 1);
        SetSuccessor(s, 0);
    }
    for (unsigned i = 0; i < 128; i++) {
        for (unsigned k = 0; k < 8; k++) {
            uint16_t val = static_cast<uint16_t>(kBinScale - kInitBinEsc[k] / (i + 2));
            for (unsigned m = 0; m < 64; m += 8) {
                binSumm_[i][k + m] = val;
            }
        }
    }
    for (unsigned i = 0; i < 25; i++) {
        for (unsigned k = 0; k < 16; k++) {
            See &s = see_[i][k];
            s.shift = kPeriodBits - 4;
            s.summ = static_cast<uint16_t>((5 * i + 10) << s.shift);
            s.count = 4;
        }
    }
}

void Ppmd7::Init(unsigned maxOrder) {
    maxOrder_ = maxOrder;
    RestartModel();
    dummySee_.shift = kPeriodBits;
    dummySee_.summ = 0;
    dummySee_.count = 64;
}

uint32_t Ppmd7::CreateSuccessors(bool skip) {
    uint32_t c = minContext_;
    uint32_t upBranch = Successor(foundState_);
    uint32_t ps[kMaxO];
    unsigned numPs = 0;
    if (!skip) {
        ps[numPs++] = foundState_;
    }
    while (Suffix(c) != 0) {
        c = Suffix(c);
        uint32_t s;
        if (NumStats(c) != 1) {
            for (s = Stats(c); Sym(s) != Sym(foundState_); s += 6) {
            }
        } else {
            s = OneState(c);
        }
        uint32_t successor = Successor(s);
        if (successor != upBranch) {
            c = successor;
            if (numPs == 0) {
                return c;
            }
            break;
        }
        ps[numPs++] = s;
    }
    uint8_t upSym = base_[upBranch];
    uint32_t upSucc = upBranch + 1;
    uint8_t upFreq;
    if (NumStats(c) == 1) {
        upFreq = Freq(OneState(c));
    } else {
        uint32_t s;
        for (s = Stats(c); Sym(s) != upSym; s += 6) {
        }
        uint32_t cf = static_cast<uint32_t>(Freq(s)) - 1;
        uint32_t s0 = static_cast<uint32_t>(SummFreq(c)) - NumStats(c) - cf;
        upFreq = static_cast<uint8_t>(1 + ((2 * cf <= s0) ? (5 * cf > s0 ? 1 : 0) : ((2 * cf + 3 * s0 - 1) / (2 * s0))));
    }
    do {
        uint32_t c1;
        if (hiUnit_ != loUnit_) {
            hiUnit_ -= kUnitSize;
            c1 = hiUnit_;
        } else if (freeList_[0] != 0) {
            c1 = RemoveNode(0);
        } else {
            c1 = AllocUnitsRare(0);
            if (c1 == 0) {
                return 0;
            }
        }
        SetNumStats(c1, 1);
        uint32_t os = OneState(c1);
        SetSym(os, upSym);
        SetFreq(os, upFreq);
        SetSuccessor(os, upSucc);
        SetSuffix(c1, c);
        SetSuccessor(ps[--numPs], c1);
        c = c1;
    } while (numPs != 0);
    return c;
}

void Ppmd7::UpdateModel() {
    uint32_t fSuccessor = Successor(foundState_);
    uint8_t fSym = Sym(foundState_);
    if (Freq(foundState_) < kMaxFreq / 4 && Suffix(minContext_) != 0) {
        uint32_t c = Suffix(minContext_);
        if (NumStats(c) == 1) {
            uint32_t s = OneState(c);
            if (Freq(s) < 32) {
                SetFreq(s, Freq(s) + 1);
            }
        } else {
            uint32_t s = Stats(c);
            if (Sym(s) != fSym) {
                do {
                    s += 6;
                } while (Sym(s) != fSym);
                if (Freq(s) >= Freq(s - 6)) {
                    SwapStates(s, s - 6);
                    s -= 6;
                }
            }
            if (Freq(s) < kMaxFreq - 9) {
                SetFreq(s, Freq(s) + 2);
                SetSummFreq(c, SummFreq(c) + 2);
            }
        }
    }
    if (orderFall_ == 0) {
        minContext_ = maxContext_ = CreateSuccessors(true);
        if (minContext_ == 0) {
            RestartModel();
            return;
        }
        SetSuccessor(foundState_, minContext_);
        return;
    }
    base_[text_++] = fSym;
    uint32_t successor = text_;
    if (text_ >= unitsStart_) {
        RestartModel();
        return;
    }
    if (fSuccessor != 0) {
        if (fSuccessor <= successor) {
            uint32_t cs = CreateSuccessors(false);
            if (cs == 0) {
                RestartModel();
                return;
            }
            fSuccessor = cs;
        }
        if (--orderFall_ == 0) {
            successor = fSuccessor;
            text_ -= (maxContext_ != minContext_) ? 1 : 0;
        }
    } else {
        SetSuccessor(foundState_, successor);
        fSuccessor = minContext_;
    }
    unsigned ns = NumStats(minContext_);
    unsigned s0 = SummFreq(minContext_) - ns - (Freq(foundState_) - 1);
    uint8_t fFreq = Freq(foundState_);
    for (uint32_t c = maxContext_; c != minContext_; c = Suffix(c)) {
        unsigned ns1 = NumStats(c);
        uint32_t cf;
        uint32_t sf;
        if (ns1 != 1) {
            if ((ns1 & 1) == 0) {
                unsigned oldNU = ns1 >> 1;
                unsigned i = units2Indx_[oldNU - 1];
                if (i != units2Indx_[oldNU]) {
                    uint32_t ptr = AllocUnits(i + 1);
                    if (ptr == 0) {
                        RestartModel();
                        return;
                    }
                    uint32_t oldPtr = Stats(c);
                    std::memmove(&base_[ptr], &base_[oldPtr], oldNU * kUnitSize);
                    InsertNode(oldPtr, i);
                    SetStats(c, ptr);
                }
            }
            unsigned sf0 = SummFreq(c);
            SetSummFreq(c, static_cast<uint16_t>(sf0 + (2 * ns1 < ns ? 1 : 0) +
                                                 2 * (((4 * ns1 <= ns) ? 1 : 0) & ((sf0 <= 8 * ns1) ? 1 : 0))));
        } else {
            uint32_t s = AllocUnits(0);
            if (s == 0) {
                RestartModel();
                return;
            }
            CopyState(s, OneState(c));
            SetStats(c, s);
            if (Freq(s) < kMaxFreq / 4 - 1) {
                SetFreq(s, static_cast<uint8_t>(Freq(s) << 1));
            } else {
                SetFreq(s, kMaxFreq - 4);
            }
            SetSummFreq(c, static_cast<uint16_t>(Freq(s) + initEsc_ + (ns > 3 ? 1 : 0)));
        }
        cf = 2 * static_cast<uint32_t>(fFreq) * (SummFreq(c) + 6);
        sf = static_cast<uint32_t>(s0) + SummFreq(c);
        if (cf < 6 * sf) {
            cf = 1 + (cf > sf ? 1 : 0) + (cf >= 4 * sf ? 1 : 0);
            SetSummFreq(c, SummFreq(c) + 3);
        } else {
            cf = 4 + (cf >= 9 * sf ? 1 : 0) + (cf >= 12 * sf ? 1 : 0) + (cf >= 15 * sf ? 1 : 0);
            SetSummFreq(c, static_cast<uint16_t>(SummFreq(c) + cf));
        }
        uint32_t ns2 = Stats(c) + ns1 * 6;
        SetSuccessor(ns2, successor);
        SetSym(ns2, fSym);
        SetFreq(ns2, static_cast<uint8_t>(cf));
        SetNumStats(c, static_cast<uint16_t>(ns1 + 1));
    }
    maxContext_ = minContext_ = fSuccessor;
}

void Ppmd7::Rescale() {
    uint32_t stats = Stats(minContext_);
    uint32_t s = foundState_;
    {
        uint8_t tmp[6];
        std::memcpy(tmp, &base_[s], 6);
        for (; s != stats; s -= 6) {
            CopyState(s, s - 6);
        }
        std::memcpy(&base_[s], tmp, 6);
    }
    unsigned escFreq = SummFreq(minContext_) - Freq(s);
    unsigned adder = orderFall_ != 0 ? 1 : 0;
    SetFreq(s, static_cast<uint8_t>((Freq(s) + 4 + adder) >> 1));
    unsigned sumFreq = Freq(s);
    unsigned i = NumStats(minContext_) - 1;
    do {
        s += 6;
        escFreq -= Freq(s);
        SetFreq(s, static_cast<uint8_t>((Freq(s) + adder) >> 1));
        sumFreq += Freq(s);
        if (Freq(s) > Freq(s - 6)) {
            uint32_t s1 = s;
            uint8_t tmp[6];
            std::memcpy(tmp, &base_[s1], 6);
            do {
                CopyState(s1, s1 - 6);
                s1 -= 6;
            } while (s1 != stats && tmp[1] > Freq(s1 - 6));
            std::memcpy(&base_[s1], tmp, 6);
        }
    } while (--i);
    if (Freq(s) == 0) {
        unsigned numStats = NumStats(minContext_);
        do {
            i++;
            s -= 6;
        } while (Freq(s) == 0);
        escFreq += i;
        SetNumStats(minContext_, static_cast<uint16_t>(NumStats(minContext_) - i));
        if (NumStats(minContext_) == 1) {
            uint8_t tmp[6];
            std::memcpy(tmp, &base_[stats], 6);
            do {
                tmp[1] = static_cast<uint8_t>(tmp[1] - (tmp[1] >> 1));
                escFreq >>= 1;
            } while (escFreq > 1);
            InsertNode(stats, units2Indx_[((numStats + 1) >> 1) - 1]);
            foundState_ = OneState(minContext_);
            std::memcpy(&base_[foundState_], tmp, 6);
            return;
        }
        unsigned n0 = (numStats + 1) >> 1;
        unsigned n1 = (NumStats(minContext_) + 1) >> 1;
        if (n0 != n1) {
            SetStats(minContext_, ShrinkUnits(stats, n0, n1));
        }
    }
    SetSummFreq(minContext_, static_cast<uint16_t>(sumFreq + escFreq - (escFreq >> 1)));
    foundState_ = Stats(minContext_);
}

Ppmd7::See *Ppmd7::MakeEscFreq(unsigned numMasked, uint32_t *escFreq) {
    unsigned ns = NumStats(minContext_);
    unsigned nonMasked = ns - numMasked;
    if (ns != 256) {
        unsigned suffixNs = NumStats(Suffix(minContext_));
        See *see = &see_[ns2Indx_[nonMasked - 1]][0] + (nonMasked < suffixNs - ns ? 1 : 0) +
                   2 * (SummFreq(minContext_) < 11 * ns ? 1 : 0) + 4 * (numMasked > nonMasked ? 1 : 0) + hiBitsFlag_;
        unsigned r = see->summ >> see->shift;
        see->summ = static_cast<uint16_t>(see->summ - r);
        *escFreq = r + (r == 0 ? 1 : 0);
        return see;
    }
    *escFreq = 1;
    return &dummySee_;
}

void Ppmd7::SeeUpdate(See *see) {
    if (see->shift < kPeriodBits && --see->count == 0) {
        see->summ = static_cast<uint16_t>(see->summ << 1);
        see->count = static_cast<uint8_t>(3 << see->shift++);
    }
}

void Ppmd7::NextContext() {
    uint32_t c = Successor(foundState_);
    if (orderFall_ == 0 && c > text_) {
        minContext_ = maxContext_ = c;
    } else {
        UpdateModel();
    }
}

void Ppmd7::Update1() {
    uint32_t s = foundState_;
    SetFreq(s, Freq(s) + 4);
    SetSummFreq(minContext_, SummFreq(minContext_) + 4);
    if (Freq(s) > Freq(s - 6)) {
        SwapStates(s, s - 6);
        foundState_ = s - 6;
        if (Freq(foundState_) > kMaxFreq) {
            Rescale();
        }
    }
    NextContext();
}

void Ppmd7::Update1_0() {
    prevSuccess_ = (2u * Freq(foundState_) > SummFreq(minContext_)) ? 1 : 0;
    runLength_ += static_cast<int32_t>(prevSuccess_);
    SetSummFreq(minContext_, SummFreq(minContext_) + 4);
    SetFreq(foundState_, Freq(foundState_) + 4);
    if (Freq(foundState_) > kMaxFreq) {
        Rescale();
    }
    NextContext();
}

void Ppmd7::UpdateBin() {
    SetFreq(foundState_, static_cast<uint8_t>(Freq(foundState_) + (Freq(foundState_) < 128 ? 1 : 0)));
    prevSuccess_ = 1;
    runLength_++;
    NextContext();
}

void Ppmd7::Update2() {
    SetFreq(foundState_, Freq(foundState_) + 4);
    SetSummFreq(minContext_, SummFreq(minContext_) + 4);
    if (Freq(foundState_) > kMaxFreq) {
        Rescale();
    }
    runLength_ = initRL_;
    UpdateModel();
}

uint16_t *Ppmd7::BinSumm() {
    uint32_t os = OneState(minContext_);
    hiBitsFlag_ = hb2Flag_[Sym(foundState_)];
    unsigned idx = prevSuccess_ + ns2BSIndx_[NumStats(Suffix(minContext_)) - 1] + hiBitsFlag_ +
                   2 * hb2Flag_[Sym(os)] + ((static_cast<uint32_t>(runLength_ >> 26)) & 0x20);
    return &binSumm_[Freq(os) - 1][idx];
}

int Ppmd7::DecodeSymbol(PpmdRangeDecoder &rc) {
    uint8_t charMask[256];
    if (NumStats(minContext_) != 1) {
        uint32_t s = Stats(minContext_);
        uint32_t count = rc.GetThreshold(SummFreq(minContext_));
        uint32_t hiCnt = Freq(s);
        if (count < hiCnt) {
            rc.Decode(0, Freq(s));
            foundState_ = s;
            uint8_t symbol = Sym(s);
            Update1_0();
            return symbol;
        }
        prevSuccess_ = 0;
        unsigned i = NumStats(minContext_) - 1;
        do {
            s += 6;
            if ((hiCnt += Freq(s)) > count) {
                rc.Decode(hiCnt - Freq(s), Freq(s));
                foundState_ = s;
                uint8_t symbol = Sym(s);
                Update1();
                return symbol;
            }
        } while (--i);
        if (count >= SummFreq(minContext_)) {
            return -2;
        }
        hiBitsFlag_ = hb2Flag_[Sym(foundState_)];
        rc.Decode(hiCnt, SummFreq(minContext_) - hiCnt);
        std::memset(charMask, 0xFF, sizeof(charMask));
        charMask[Sym(s)] = 0;
        i = NumStats(minContext_) - 1;
        do {
            s -= 6;
            charMask[Sym(s)] = 0;
        } while (--i);
    } else {
        uint16_t *prob = BinSumm();
        if (rc.DecodeBit(*prob, kBinScale) == 0) {
            *prob = static_cast<uint16_t>(*prob + (1 << kIntBits) - GetMean(*prob));
            foundState_ = OneState(minContext_);
            uint8_t symbol = Sym(foundState_);
            UpdateBin();
            return symbol;
        }
        *prob = static_cast<uint16_t>(*prob - GetMean(*prob));
        initEsc_ = kExpEscape[*prob >> 10];
        std::memset(charMask, 0xFF, sizeof(charMask));
        charMask[Sym(OneState(minContext_))] = 0;
        prevSuccess_ = 0;
    }
    for (;;) {
        uint32_t ps[256];
        unsigned numMasked = NumStats(minContext_);
        do {
            orderFall_++;
            if (Suffix(minContext_) == 0) {
                return -1;
            }
            minContext_ = Suffix(minContext_);
        } while (NumStats(minContext_) == numMasked);
        uint32_t hiCnt = 0;
        uint32_t s = Stats(minContext_);
        unsigned i = 0;
        unsigned num = NumStats(minContext_) - numMasked;
        do {
            if (charMask[Sym(s)] != 0) {
                hiCnt += Freq(s);
                ps[i++] = s;
            }
            s += 6;
        } while (i != num);
        uint32_t freqSum;
        See *see = MakeEscFreq(numMasked, &freqSum);
        freqSum += hiCnt;
        uint32_t count = rc.GetThreshold(freqSum);
        if (count < hiCnt) {
            unsigned k = 0;
            hiCnt = 0;
            while ((hiCnt += Freq(ps[k])) <= count) {
                k++;
            }
            s = ps[k];
            rc.Decode(hiCnt - Freq(s), Freq(s));
            SeeUpdate(see);
            foundState_ = s;
            uint8_t symbol = Sym(s);
            Update2();
            return symbol;
        }
        if (count >= freqSum) {
            return -2;
        }
        rc.Decode(hiCnt, freqSum - hiCnt);
        see->summ = static_cast<uint16_t>(see->summ + freqSum);
        do {
            charMask[Sym(ps[--i])] = 0;
        } while (i != 0);
    }
}

void Ppmd7::EncodeSymbol(PpmdRangeEncoder &rc, int symbol) {
    uint8_t charMask[256];
    if (NumStats(minContext_) != 1) {
        uint32_t s = Stats(minContext_);
        if (Sym(s) == symbol) {
            rc.Encode(0, Freq(s), SummFreq(minContext_));
            foundState_ = s;
            Update1_0();
            return;
        }
        prevSuccess_ = 0;
        uint32_t sum = Freq(s);
        unsigned i = NumStats(minContext_) - 1;
        do {
            s += 6;
            if (Sym(s) == symbol) {
                rc.Encode(sum, Freq(s), SummFreq(minContext_));
                foundState_ = s;
                Update1();
                return;
            }
            sum += Freq(s);
        } while (--i);
        hiBitsFlag_ = hb2Flag_[Sym(foundState_)];
        std::memset(charMask, 0xFF, sizeof(charMask));
        charMask[Sym(s)] = 0;
        i = NumStats(minContext_) - 1;
        do {
            s -= 6;
            charMask[Sym(s)] = 0;
        } while (--i);
        rc.Encode(sum, SummFreq(minContext_) - sum, SummFreq(minContext_));
    } else {
        uint16_t *prob = BinSumm();
        uint32_t s = OneState(minContext_);
        if (Sym(s) == symbol) {
            rc.EncodeBit0(*prob);
            *prob = static_cast<uint16_t>(*prob + (1 << kIntBits) - GetMean(*prob));
            foundState_ = s;
            UpdateBin();
            return;
        }
        rc.EncodeBit1(*prob);
        *prob = static_cast<uint16_t>(*prob - GetMean(*prob));
        initEsc_ = kExpEscape[*prob >> 10];
        std::memset(charMask, 0xFF, sizeof(charMask));
        charMask[Sym(s)] = 0;
        prevSuccess_ = 0;
    }
    for (;;) {
        unsigned numMasked = NumStats(minContext_);
        do {
            orderFall_++;
            if (Suffix(minContext_) == 0) {
                return;  // end marker (symbol -1)
            }
            minContext_ = Suffix(minContext_);
        } while (NumStats(minContext_) == numMasked);
        uint32_t escFreq;
        See *see = MakeEscFreq(numMasked, &escFreq);
        uint32_t s = Stats(minContext_);
        uint32_t sum = 0;
        unsigned i = NumStats(minContext_);
        do {
            int cur = Sym(s);
            if (cur == symbol) {
                uint32_t low = sum;
                uint32_t s1 = s;
                do {
                    sum += (charMask[Sym(s)] != 0) ? Freq(s) : 0;
                    s += 6;
                } while (--i);
                rc.Encode(low, Freq(s1), sum + escFreq);
                SeeUpdate(see);
                foundState_ = s1;
                Update2();
                return;
            }
            sum += (charMask[cur] != 0) ? Freq(s) : 0;
            charMask[cur] = 0;
            s += 6;
        } while (--i);
        rc.Encode(sum, escFreq, sum + escFreq);
        see->summ = static_cast<uint16_t>(see->summ + sum + escFreq);
    }
}

// ---------------------------------------------------------------- the 7z range coder

namespace {

class Ppmd7zDecoder : public PpmdRangeDecoder {
public:
    Ppmd7zDecoder(const uint8_t *d, size_t n) : data_(d), len_(n) {
    }
    bool Init() {
        code_ = 0;
        range_ = 0xFFFFFFFFu;
        if (Next() != 0) {
            return false;
        }
        for (int i = 0; i < 4; i++) {
            code_ = (code_ << 8) | Next();
        }
        return code_ < 0xFFFFFFFFu;
    }
    uint32_t GetThreshold(uint32_t total) override {
        return code_ / (range_ /= total);
    }
    void Decode(uint32_t start, uint32_t size) override {
        code_ -= start * range_;
        range_ *= size;
        Normalize();
    }
    uint32_t DecodeBit(uint32_t size0, uint32_t total) override {
        uint32_t newBound = (range_ / total) * size0;
        uint32_t symbol;
        if (code_ < newBound) {
            symbol = 0;
            range_ = newBound;
        } else {
            symbol = 1;
            code_ -= newBound;
            range_ -= newBound;
        }
        Normalize();
        return symbol;
    }
    bool overrun = false;

private:
    uint8_t Next() {
        if (pos_ < len_) {
            return data_[pos_++];
        }
        overrun = true;
        return 0;
    }
    void Normalize() {
        if (range_ < kTop) {
            code_ = (code_ << 8) | Next();
            range_ <<= 8;
            if (range_ < kTop) {
                code_ = (code_ << 8) | Next();
                range_ <<= 8;
            }
        }
    }
    const uint8_t *data_;
    size_t len_;
    size_t pos_ = 0;
    uint32_t code_ = 0;
    uint32_t range_ = 0;
};

class Ppmd7zEncoder : public PpmdRangeEncoder {
public:
    std::vector<uint8_t> out;
    void Encode(uint32_t start, uint32_t size, uint32_t total) override {
        low_ += start * (range_ /= total);
        range_ *= size;
        while (range_ < kTop) {
            range_ <<= 8;
            ShiftLow();
        }
    }
    void EncodeBit0(uint32_t size0) override {
        range_ = (range_ >> 14) * size0;
        while (range_ < kTop) {
            range_ <<= 8;
            ShiftLow();
        }
    }
    void EncodeBit1(uint32_t size0) override {
        uint32_t newBound = (range_ >> 14) * size0;
        low_ += newBound;
        range_ -= newBound;
        while (range_ < kTop) {
            range_ <<= 8;
            ShiftLow();
        }
    }
    void Flush() {
        for (int i = 0; i < 5; i++) {
            ShiftLow();
        }
    }

private:
    void ShiftLow() {
        if (static_cast<uint32_t>(low_) < 0xFF000000u || static_cast<unsigned>(low_ >> 32) != 0) {
            uint8_t temp = cache_;
            do {
                out.push_back(static_cast<uint8_t>(temp + static_cast<uint8_t>(low_ >> 32)));
                temp = 0xFF;
            } while (--cacheSize_ != 0);
            cache_ = static_cast<uint8_t>(static_cast<uint32_t>(low_) >> 24);
        }
        cacheSize_++;
        low_ = static_cast<uint32_t>(low_) << 8;
    }
    uint64_t low_ = 0;
    uint32_t range_ = 0xFFFFFFFFu;
    uint8_t cache_ = 0;
    uint64_t cacheSize_ = 1;
};

}  // namespace

std::vector<uint8_t> Ppmd7Compress(const uint8_t *data, size_t len, int order, uint32_t memSize) {
    Ppmd7 model(memSize);
    model.Init(static_cast<unsigned>(order));
    Ppmd7zEncoder rc;
    for (size_t i = 0; i < len; i++) {
        model.EncodeSymbol(rc, data[i]);
    }
    rc.Flush();
    return std::move(rc.out);
}

bool Ppmd7Decompress(const uint8_t *data, size_t len, int order, uint32_t memSize, size_t outSize,
                     std::vector<uint8_t> &out) {
    out.clear();
    if (order < 2 || order > 64 || memSize < (1u << 11) || memSize > 0xFFFFFFFFu - 36) {
        return false;
    }
    Ppmd7zDecoder rc(data, len);
    if (!rc.Init()) {
        return false;
    }
    Ppmd7 model(memSize);
    model.Init(static_cast<unsigned>(order));
    out.reserve(outSize);
    for (size_t i = 0; i < outSize; i++) {
        int sym = model.DecodeSymbol(rc);
        if (sym < 0 || rc.overrun) {
            return false;
        }
        out.push_back(static_cast<uint8_t>(sym));
    }
    return true;
}

}  // namespace itb
