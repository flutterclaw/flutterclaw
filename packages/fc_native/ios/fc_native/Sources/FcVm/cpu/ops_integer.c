// Calculating with whole numbers.
#include "ops.h"

#define S64(value) ((int64_t)(value))
#define W(value) ((uint64_t)(int64_t)(int32_t)(value))
#define UW(value) ((uint64_t)(uint32_t)(value))
#define SHIFT (ip->c & 63)

OP(li, A = (uint64_t)IMM)
OP(mv, A = B)
OP(auipc, A = cpu->page_address + (uint64_t)IMM)

OP(addi, A = B + (uint64_t)IMM)
OP(slti, A = S64(B) < IMM)
OP(sltiu, A = B < (uint64_t)IMM)
OP(xori, A = B ^ (uint64_t)IMM)
OP(ori, A = B | (uint64_t)IMM)
OP(andi, A = B & (uint64_t)IMM)
OP(slli, A = B << SHIFT)
OP(srli, A = B >> SHIFT)
OP(srai, A = (uint64_t)(S64(B) >> SHIFT))
OP(addiw, A = W(B + (uint64_t)IMM))
OP(slliw, A = W((uint32_t)B << (ip->c & 31)))
OP(srliw, A = W((uint32_t)B >> (ip->c & 31)))
OP(sraiw, A = W((int32_t)B >> (ip->c & 31)))

OP(add, A = B + C2)
OP(sub, A = B - C2)
OP(sll, A = B << (C2 & 63))
OP(slt, A = S64(B) < S64(C2))
OP(sltu, A = B < C2)
OP(xor, A = B ^ C2)
OP(srl, A = B >> (C2 & 63))
OP(sra, A = (uint64_t)(S64(B) >> (C2 & 63)))
OP(or, A = B | C2)
OP(and, A = B & C2)
OP(addw, A = W(B + C2))
OP(subw, A = W(B - C2))
OP(sllw, A = W((uint32_t)B << (C2 & 31)))
OP(srlw, A = W((uint32_t)B >> (C2 & 31)))
OP(sraw, A = W((int32_t)B >> (C2 & 31)))

static uint64_t divide(int64_t a, int64_t b) {
  if (b == 0) return UINT64_MAX;
  if (a == INT64_MIN && b == -1) return (uint64_t)a;
  return (uint64_t)(a / b);
}

static uint64_t remain(int64_t a, int64_t b) {
  if (b == 0) return (uint64_t)a;
  if (b == -1) return 0;
  return (uint64_t)(a % b);
}

static uint64_t divide_word(int32_t a, int32_t b) {
  if (b == 0) return UINT64_MAX;
  if (a == INT32_MIN && b == -1) return W(a);
  return W(a / b);
}

static uint64_t remain_word(int32_t a, int32_t b) {
  if (b == 0) return W(a);
  if (b == -1) return 0;
  return W(a % b);
}

OP(mul, A = B * C2)
OP(mulh, A = (uint64_t)(((__int128)S64(B) * (__int128)S64(C2)) >> 64))
OP(mulhsu, A = (uint64_t)(((__int128)S64(B) * (__int128)(unsigned __int128)C2) >> 64))
OP(mulhu, A = (uint64_t)(((unsigned __int128)B * C2) >> 64))
OP(div, A = divide(S64(B), S64(C2)))
OP(divu, A = C2 == 0 ? UINT64_MAX : B / C2)
OP(rem, A = remain(S64(B), S64(C2)))
OP(remu, A = C2 == 0 ? B : B % C2)
OP(mulw, A = W((uint32_t)B * (uint32_t)C2))
OP(divw, A = divide_word((int32_t)B, (int32_t)C2))
OP(divuw, A = (uint32_t)C2 == 0 ? UINT64_MAX : W((uint32_t)B / (uint32_t)C2))
OP(remw, A = remain_word((int32_t)B, (int32_t)C2))
OP(remuw, A = (uint32_t)C2 == 0 ? W(B) : W((uint32_t)B % (uint32_t)C2))

// --- Zba, Zbb, Zbs ---

OP(add_uw, A = UW(B) + C2)
OP(sh1add, A = (B << 1) + C2)
OP(sh2add, A = (B << 2) + C2)
OP(sh3add, A = (B << 3) + C2)
OP(sh1add_uw, A = (UW(B) << 1) + C2)
OP(sh2add_uw, A = (UW(B) << 2) + C2)
OP(sh3add_uw, A = (UW(B) << 3) + C2)
OP(slli_uw, A = UW(B) << SHIFT)

OP(andn, A = B & ~C2)
OP(orn, A = B | ~C2)
OP(xnor, A = ~(B ^ C2))
OP(clz, A = B == 0 ? 64 : (uint64_t)__builtin_clzll(B))
OP(ctz, A = B == 0 ? 64 : (uint64_t)__builtin_ctzll(B))
OP(cpop, A = (uint64_t)__builtin_popcountll(B))
OP(clzw, A = (uint32_t)B == 0 ? 32 : (uint64_t)__builtin_clz((uint32_t)B))
OP(ctzw, A = (uint32_t)B == 0 ? 32 : (uint64_t)__builtin_ctz((uint32_t)B))
OP(cpopw, A = (uint64_t)__builtin_popcount((uint32_t)B))
OP(max, A = S64(B) > S64(C2) ? B : C2)
OP(maxu, A = B > C2 ? B : C2)
OP(min, A = S64(B) < S64(C2) ? B : C2)
OP(minu, A = B < C2 ? B : C2)
OP(sext_b, A = (uint64_t)(int64_t)(int8_t)B)
OP(sext_h, A = (uint64_t)(int64_t)(int16_t)B)
OP(zext_h, A = (uint16_t)B)

static uint64_t rotate_right(uint64_t value, unsigned by) {
  by &= 63;
  return by == 0 ? value : value >> by | value << (64 - by);
}

static uint64_t rotate_right_word(uint32_t value, unsigned by) {
  by &= 31;
  return W(by == 0 ? value : value >> by | value << (32 - by));
}

// Each byte that is not zero becomes 255.
static uint64_t combine_bytes(uint64_t value) {
  value |= (value >> 1) & 0x7f7f7f7f7f7f7f7full;
  value |= (value >> 2) & 0x3f3f3f3f3f3f3f3full;
  value |= (value >> 4) & 0x0f0f0f0f0f0f0f0full;
  return (value & 0x0101010101010101ull) * 255;
}

OP(rol, A = rotate_right(B, 0u - (unsigned)C2))
OP(ror, A = rotate_right(B, (unsigned)C2))
OP(rori, A = rotate_right(B, (unsigned)ip->c))
OP(rolw, A = rotate_right_word((uint32_t)B, 0u - (unsigned)C2))
OP(rorw, A = rotate_right_word((uint32_t)B, (unsigned)C2))
OP(roriw, A = rotate_right_word((uint32_t)B, (unsigned)ip->c))
OP(orc_b, A = combine_bytes(B))
OP(rev8, A = __builtin_bswap64(B))

OP(bclr, A = B & ~(1ull << (C2 & 63)))
OP(bext, A = (B >> (C2 & 63)) & 1)
OP(binv, A = B ^ (1ull << (C2 & 63)))
OP(bset, A = B | (1ull << (C2 & 63)))
OP(bclri, A = B & ~(1ull << SHIFT))
OP(bexti, A = (B >> SHIFT) & 1)
OP(binvi, A = B ^ (1ull << SHIFT))
OP(bseti, A = B | (1ull << SHIFT))
