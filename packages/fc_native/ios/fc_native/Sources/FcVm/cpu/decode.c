// Turns an instruction into the function that runs it and what this needs.
#include "ops.h"

#define BITS(value, high, low) (((value) >> (low)) & ((1u << ((high) - (low) + 1)) - 1))

static int32_t sign_extend(uint32_t value, int bits) { return (int32_t)(value << (32 - bits)) >> (32 - bits); }

// Results for x0 go to a place that nobody reads.
static uint8_t target(uint32_t number) { return (uint8_t)(number == 0 ? 32 : number); }

static Op make(uint32_t code, uint32_t a, uint32_t b, int32_t c) {
  return (Op){.code = (uint16_t)code, .a = (uint8_t)a, .b = (uint8_t)b, .c = c};
}

#define ILLEGAL(length) make(OP_CODE(illegal, length), 0, 0, 0)
#define MAKE(name, a, b, c) make(OP_CODE(name, length), a, b, c)

// `offset` is the place of the instruction in its page. A target inside of the page is counted in half words.
static Op make_branch(uint32_t near_code, uint32_t far_code, uint32_t left, uint32_t right, int32_t distance,
                      uint32_t offset, bool is_in_page) {
  const int64_t to = (int64_t)offset + distance;
  if (is_in_page && to >= 0 && to < 4096) return make(near_code, right, left, distance / 2);
  return make(far_code, right, left, distance);
}

static Op make_jump(uint32_t link, int32_t distance, uint32_t offset, bool is_in_page, int length) {
  const int64_t to = (int64_t)offset + distance;
  const bool is_near = is_in_page && to >= 0 && to < 4096;
  if (link == 0) return is_near ? MAKE(j, 0, 0, distance / 2) : MAKE(j_far, 0, 0, distance);
  return is_near ? MAKE(jal, link, 0, distance / 2) : MAKE(jal_far, link, 0, distance);
}

static Op make_addi(uint32_t rd, uint32_t rs1, int32_t value, int length) {
  if (rd == 0) return MAKE(nop, 0, 0, 0);
  if (rs1 == 0) return MAKE(li, rd, 0, value);
  if (value == 0) return MAKE(mv, rd, rs1, 0);
  return MAKE(addi, rd, rs1, value);
}

static Op decode_compressed(uint32_t i, uint32_t offset, bool is_in_page) {
  const int length = 2;
  const uint32_t rd = BITS(i, 11, 7);
  const uint32_t rs2 = BITS(i, 6, 2);
  const uint32_t low = BITS(i, 4, 2) + 8;    // rd' or rs2'
  const uint32_t high = BITS(i, 9, 7) + 8;   // rs1'
  const int32_t imm6 = sign_extend(BITS(i, 12, 12) << 5 | rs2, 6);
  const uint32_t shift = BITS(i, 12, 12) << 5 | rs2;
  const int32_t word = (int32_t)(BITS(i, 12, 10) << 3 | BITS(i, 6, 6) << 2 | BITS(i, 5, 5) << 6);
  const int32_t twin = (int32_t)(BITS(i, 12, 10) << 3 | BITS(i, 6, 5) << 6);
  switch ((i & 3) << 3 | BITS(i, 15, 13)) {
    case 000: {  // c.addi4spn
      const uint32_t value =
          BITS(i, 12, 11) << 4 | BITS(i, 10, 7) << 6 | BITS(i, 6, 6) << 2 | BITS(i, 5, 5) << 3;
      return value == 0 ? ILLEGAL(2) : MAKE(addi, low, 2, (int32_t)value);
    }
    case 001: return MAKE(fld, low, high, twin);
    case 002: return MAKE(lw, low, high, word);
    case 003: return MAKE(ld, low, high, twin);
    case 005: return MAKE(fsd, low, high, twin);
    case 006: return MAKE(sw, low, high, word);
    case 007: return MAKE(sd, low, high, twin);
    case 010: return make_addi(rd, rd, imm6, length);
    case 011: return rd == 0 ? ILLEGAL(2) : MAKE(addiw, rd, rd, imm6);
    case 012: return make_addi(rd, 0, imm6, length);
    case 013:
      if (rd == 2) {  // c.addi16sp
        const int32_t value =
            sign_extend(BITS(i, 12, 12) << 9 | BITS(i, 6, 6) << 4 | BITS(i, 5, 5) << 6 | BITS(i, 4, 3) << 7 |
                            BITS(i, 2, 2) << 5,
                        10);
        return value == 0 ? ILLEGAL(2) : MAKE(addi, 2, 2, value);
      }
      if (imm6 == 0) return ILLEGAL(2);
      return MAKE(li, target(rd), 0, imm6 * 4096);
    case 014:
      switch (BITS(i, 11, 10)) {
        case 0: return MAKE(srli, high, high, (int32_t)shift);
        case 1: return MAKE(srai, high, high, (int32_t)shift);
        case 2: return MAKE(andi, high, high, imm6);
        default: break;
      }
      switch (BITS(i, 12, 12) << 2 | BITS(i, 6, 5)) {
        case 0: return MAKE(sub, high, high, (int32_t)low);
        case 1: return MAKE(xor, high, high, (int32_t)low);
        case 2: return MAKE(or, high, high, (int32_t)low);
        case 3: return MAKE(and, high, high, (int32_t)low);
        case 4: return MAKE(subw, high, high, (int32_t)low);
        case 5: return MAKE(addw, high, high, (int32_t)low);
        default: return ILLEGAL(2);
      }
    case 015: {  // c.j
      const int32_t distance =
          sign_extend(BITS(i, 12, 12) << 11 | BITS(i, 11, 11) << 4 | BITS(i, 10, 9) << 8 | BITS(i, 8, 8) << 10 |
                          BITS(i, 7, 7) << 6 | BITS(i, 6, 6) << 7 | BITS(i, 5, 3) << 1 | BITS(i, 2, 2) << 5,
                      12);
      return make_jump(0, distance, offset, is_in_page, length);
    }
    case 016:
    case 017: {  // c.beqz, c.bnez
      const int32_t distance = sign_extend(BITS(i, 12, 12) << 8 | BITS(i, 11, 10) << 3 | BITS(i, 6, 5) << 6 |
                                               BITS(i, 4, 3) << 1 | BITS(i, 2, 2) << 5,
                                           9);
      const bool is_equal = BITS(i, 15, 13) == 6;
      return make_branch(is_equal ? OP_CODE(beq, 2) : OP_CODE(bne, 2),
                         is_equal ? OP_CODE(beq_far, 2) : OP_CODE(bne_far, 2), high, 0, distance, offset,
                         is_in_page);
    }
    case 020: return rd == 0 ? MAKE(nop, 0, 0, 0) : MAKE(slli, rd, rd, (int32_t)shift);
    case 021:
      return MAKE(fld, rd, 2, (int32_t)(BITS(i, 12, 12) << 5 | BITS(i, 6, 5) << 3 | BITS(i, 4, 2) << 6));
    case 022:
      if (rd == 0) return ILLEGAL(2);
      return MAKE(lw, rd, 2, (int32_t)(BITS(i, 12, 12) << 5 | BITS(i, 6, 4) << 2 | BITS(i, 3, 2) << 6));
    case 023:
      if (rd == 0) return ILLEGAL(2);
      return MAKE(ld, rd, 2, (int32_t)(BITS(i, 12, 12) << 5 | BITS(i, 6, 5) << 3 | BITS(i, 4, 2) << 6));
    case 024:
      if (BITS(i, 12, 12) == 0) {
        if (rs2 != 0) return rd == 0 ? MAKE(nop, 0, 0, 0) : MAKE(mv, rd, rs2, 0);
        return rd == 0 ? ILLEGAL(2) : MAKE(jr, 0, rd, 0);
      }
      if (rs2 != 0) return rd == 0 ? MAKE(nop, 0, 0, 0) : MAKE(add, rd, rd, (int32_t)rs2);
      return rd == 0 ? MAKE(ebreak, 0, 0, 0) : MAKE(jalr, 1, rd, 0);
    case 025: return MAKE(fsd, rs2, 2, (int32_t)(BITS(i, 12, 10) << 3 | BITS(i, 9, 7) << 6));
    case 026: return MAKE(sw, rs2, 2, (int32_t)(BITS(i, 12, 9) << 2 | BITS(i, 8, 7) << 6));
    case 027: return MAKE(sd, rs2, 2, (int32_t)(BITS(i, 12, 10) << 3 | BITS(i, 9, 7) << 6));
    default: return ILLEGAL(2);
  }
}

static Op decode_shift_or_bits(uint32_t i, uint32_t rd, uint32_t rs1) {
  const int length = 4;
  const int32_t shift = (int32_t)BITS(i, 25, 20);
  const uint32_t top = BITS(i, 31, 26);
  if (BITS(i, 14, 12) == 1) {
    switch (top) {
      case 0x00: return MAKE(slli, rd, rs1, shift);
      case 0x0a: return MAKE(bseti, rd, rs1, shift);
      case 0x12: return MAKE(bclri, rd, rs1, shift);
      case 0x1a: return MAKE(binvi, rd, rs1, shift);
      case 0x18:
        switch (shift) {
          case 0: return MAKE(clz, rd, rs1, 0);
          case 1: return MAKE(ctz, rd, rs1, 0);
          case 2: return MAKE(cpop, rd, rs1, 0);
          case 4: return MAKE(sext_b, rd, rs1, 0);
          case 5: return MAKE(sext_h, rd, rs1, 0);
          default: return ILLEGAL(4);
        }
      default: return ILLEGAL(4);
    }
  }
  switch (top) {
    case 0x00: return MAKE(srli, rd, rs1, shift);
    case 0x10: return MAKE(srai, rd, rs1, shift);
    case 0x12: return MAKE(bexti, rd, rs1, shift);
    case 0x18: return MAKE(rori, rd, rs1, shift);
    case 0x0a: return shift == 7 ? MAKE(orc_b, rd, rs1, 0) : ILLEGAL(4);
    case 0x1a: return shift == 0x38 ? MAKE(rev8, rd, rs1, 0) : ILLEGAL(4);
    default: return ILLEGAL(4);
  }
}

static Op decode_immediate(uint32_t i, uint32_t rd, uint32_t rs1) {
  const int length = 4;
  const int32_t value = (int32_t)i >> 20;
  switch (BITS(i, 14, 12)) {
    case 0: return rd == 32 ? MAKE(nop, 0, 0, 0) : make_addi(rd, rs1, value, 4);
    case 2: return MAKE(slti, rd, rs1, value);
    case 3: return MAKE(sltiu, rd, rs1, value);
    case 4: return MAKE(xori, rd, rs1, value);
    case 6: return MAKE(ori, rd, rs1, value);
    case 7: return MAKE(andi, rd, rs1, value);
    default: return decode_shift_or_bits(i, rd, rs1);
  }
}

static Op decode_immediate_word(uint32_t i, uint32_t rd, uint32_t rs1) {
  const int length = 4;
  const int32_t shift = (int32_t)BITS(i, 24, 20);
  switch (BITS(i, 31, 25) << 3 | BITS(i, 14, 12)) {
    case 0x000 << 3 | 1: return MAKE(slliw, rd, rs1, shift);
    case 0x000 << 3 | 5: return MAKE(srliw, rd, rs1, shift);
    case 0x020 << 3 | 5: return MAKE(sraiw, rd, rs1, shift);
    case 0x030 << 3 | 5: return MAKE(roriw, rd, rs1, shift);
    case 0x004 << 3 | 1:
    case 0x005 << 3 | 1: return MAKE(slli_uw, rd, rs1, (int32_t)BITS(i, 25, 20));
    case 0x030 << 3 | 1:
      switch (shift) {
        case 0: return MAKE(clzw, rd, rs1, 0);
        case 1: return MAKE(ctzw, rd, rs1, 0);
        case 2: return MAKE(cpopw, rd, rs1, 0);
        default: return ILLEGAL(4);
      }
    default:
      if (BITS(i, 14, 12) == 0) return MAKE(addiw, rd, rs1, (int32_t)i >> 20);
      return ILLEGAL(4);
  }
}

static Op decode_register(uint32_t i, uint32_t rd, uint32_t rs1, int32_t rs2) {
  const int length = 4;
#define R(top, middle, name) \
  case (top) << 3 | (middle): return MAKE(name, rd, rs1, rs2);
  switch (BITS(i, 31, 25) << 3 | BITS(i, 14, 12)) {
    R(0x00, 0, add) R(0x00, 1, sll) R(0x00, 2, slt) R(0x00, 3, sltu)
    R(0x00, 4, xor) R(0x00, 5, srl) R(0x00, 6, or) R(0x00, 7, and)
    R(0x20, 0, sub) R(0x20, 5, sra) R(0x20, 4, xnor) R(0x20, 6, orn) R(0x20, 7, andn)
    R(0x01, 0, mul) R(0x01, 1, mulh) R(0x01, 2, mulhsu) R(0x01, 3, mulhu)
    R(0x01, 4, div) R(0x01, 5, divu) R(0x01, 6, rem) R(0x01, 7, remu)
    R(0x10, 2, sh1add) R(0x10, 4, sh2add) R(0x10, 6, sh3add)
    R(0x05, 4, min) R(0x05, 5, minu) R(0x05, 6, max) R(0x05, 7, maxu)
    R(0x30, 1, rol) R(0x30, 5, ror)
    R(0x24, 1, bclr) R(0x24, 5, bext) R(0x34, 1, binv) R(0x14, 1, bset)
    default: return ILLEGAL(4);
  }
}

static Op decode_register_word(uint32_t i, uint32_t rd, uint32_t rs1, int32_t rs2) {
  const int length = 4;
  switch (BITS(i, 31, 25) << 3 | BITS(i, 14, 12)) {
    R(0x00, 0, addw) R(0x00, 1, sllw) R(0x00, 5, srlw) R(0x20, 0, subw) R(0x20, 5, sraw)
    R(0x01, 0, mulw) R(0x01, 4, divw) R(0x01, 5, divuw) R(0x01, 6, remw) R(0x01, 7, remuw)
    R(0x04, 0, add_uw) R(0x10, 2, sh1add_uw) R(0x10, 4, sh2add_uw) R(0x10, 6, sh3add_uw)
    R(0x30, 1, rolw) R(0x30, 5, rorw)
    case 0x04 << 3 | 4: return rs2 == 0 ? MAKE(zext_h, rd, rs1, 0) : ILLEGAL(4);
    default: return ILLEGAL(4);
  }
}

static Op decode_atomic(uint32_t i, uint32_t rd, uint32_t rs1, uint32_t rs2) {
  const int length = 4;
  const uint32_t size = BITS(i, 14, 12);
  if (size != 2 && size != 3) return ILLEGAL(4);
  const uint32_t kind = BITS(i, 31, 27);
  const int32_t c = (int32_t)(rs2 | (size == 3) << 8 | kind << 16);
  switch (kind) {
    case 0x02: return rs2 == 0 ? MAKE(lr, rd, rs1, c) : ILLEGAL(4);
    case 0x03: return MAKE(sc, rd, rs1, c);
    case 0x00: case 0x01: case 0x04: case 0x08: case 0x0c: case 0x10: case 0x14: case 0x18: case 0x1c:
      return MAKE(amo, rd, rs1, c);
    default: return ILLEGAL(4);
  }
}

static Op decode_system(uint32_t i, uint32_t rd, uint32_t rs1) {
  const int length = 4;
  const uint32_t middle = BITS(i, 14, 12);
  if (middle == 0) {
    if (i == 0x00000073) return MAKE(ecall, 0, 0, 0);
    if (i == 0x00100073) return MAKE(ebreak, 0, 0, 0);
    if (i == 0x10200073) return MAKE(sret, 0, 0, 0);
    if (i == 0x10500073) return MAKE(wfi, 0, 0, 0);
    if (BITS(i, 31, 25) == 0x09 && rd == 32) return MAKE(sfence, 0, rs1, 0);
    return ILLEGAL(4);
  }
  if (middle == 4) return ILLEGAL(4);
  const uint32_t number = BITS(i, 31, 20);
  if (number == 0xc01 && middle == 2 && rs1 == 0) return MAKE(time, rd, 0, 0);
  return MAKE(csr, rd, rs1, (int32_t)(number | middle << 16));
}

static Op decode_float(uint32_t i, uint32_t rd, uint32_t rs1, uint32_t rs2) {
  const int length = 4;
  const uint32_t mode = BITS(i, 14, 12);
  // Everything that is seldom is taken apart when it runs.
  const Op rest = MAKE(float_rest, 0, 0, (int32_t)i);
  const int32_t c = (int32_t)(rs2 | mode << 16);
  // The quick forms are for "nearest" as in the instruction or as set, which they check themselves.
  const bool is_quick = mode == 0 || mode == 7;
  const bool is_cut = mode == 1;
  switch (BITS(i, 31, 25)) {
    case 0x01: return is_quick ? MAKE(fadd_d, rd, rs1, c) : rest;
    case 0x05: return is_quick ? MAKE(fsub_d, rd, rs1, c) : rest;
    case 0x09: return is_quick ? MAKE(fmul_d, rd, rs1, c) : rest;
    case 0x0d: return is_quick ? MAKE(fdiv_d, rd, rs1, c) : rest;
    case 0x2d: return is_quick && rs2 == 0 ? MAKE(fsqrt_d, rd, rs1, c) : rest;
    case 0x00: return is_quick ? MAKE(fadd_s, rd, rs1, c) : rest;
    case 0x04: return is_quick ? MAKE(fsub_s, rd, rs1, c) : rest;
    case 0x08: return is_quick ? MAKE(fmul_s, rd, rs1, c) : rest;
    case 0x0c: return is_quick ? MAKE(fdiv_s, rd, rs1, c) : rest;
    case 0x2c: return is_quick && rs2 == 0 ? MAKE(fsqrt_s, rd, rs1, c) : rest;
    case 0x51:
      return mode == 0 ? MAKE(fle_d, target(rd), rs1, c) : mode == 1 ? MAKE(flt_d, target(rd), rs1, c)
           : mode == 2 ? MAKE(feq_d, target(rd), rs1, c) : ILLEGAL(4);
    case 0x50:
      return mode == 0 ? MAKE(fle_s, target(rd), rs1, c) : mode == 1 ? MAKE(flt_s, target(rd), rs1, c)
           : mode == 2 ? MAKE(feq_s, target(rd), rs1, c) : ILLEGAL(4);
    case 0x11:
      return mode == 0 ? MAKE(fsgnj_d, rd, rs1, c) : mode == 1 ? MAKE(fsgnjn_d, rd, rs1, c)
           : mode == 2 ? MAKE(fsgnjx_d, rd, rs1, c) : ILLEGAL(4);
    case 0x71: return mode == 0 && rs2 == 0 ? MAKE(fmv_x_d, target(rd), rs1, 0) : rest;
    case 0x79: return mode == 0 && rs2 == 0 ? MAKE(fmv_d_x, rd, rs1, 0) : rest;
    case 0x70: return mode == 0 && rs2 == 0 ? MAKE(fmv_x_w, target(rd), rs1, 0) : rest;
    case 0x78: return mode == 0 && rs2 == 0 ? MAKE(fmv_w_x, rd, rs1, 0) : rest;
    case 0x69:
      // Always exact, but a kind of rounding that does not exist is an error all the same.
      return rs2 == 0 && mode < 5 ? MAKE(fcvt_d_w, rd, rs1, 0) : rs2 == 2 && is_quick ? MAKE(fcvt_d_l, rd, rs1, c) : rest;
    case 0x61:
      return is_cut && rs2 == 0   ? MAKE(fcvt_w_d, target(rd), rs1, c)
             : is_cut && rs2 == 2 ? MAKE(fcvt_l_d, target(rd), rs1, c)
                                  : rest;
    case 0x21: return rs2 == 0 && mode < 5 ? MAKE(fcvt_d_s, rd, rs1, c) : rest;
    case 0x20: return rs2 == 1 && is_quick ? MAKE(fcvt_s_d, rd, rs1, c) : rest;
    default: return rest;
  }
}

static Op decode_fused(uint32_t i, uint32_t rd, uint32_t rs1, uint32_t rs2) {
  const int length = 4;
  const uint32_t mode = BITS(i, 14, 12);
  const uint32_t format = BITS(i, 26, 25);
  if (format > 1 || mode == 5 || mode == 6) return ILLEGAL(4);
  if (mode != 0 && mode != 7) return MAKE(float_rest, 0, 0, (int32_t)i);
  const int32_t c = (int32_t)(rs2 | BITS(i, 31, 27) << 8 | mode << 16);
  switch (BITS(i, 6, 2) << 1 | format) {
    case 0x10 << 1: return MAKE(fmadd_s, rd, rs1, c);
    case 0x10 << 1 | 1: return MAKE(fmadd_d, rd, rs1, c);
    case 0x11 << 1: return MAKE(fmsub_s, rd, rs1, c);
    case 0x11 << 1 | 1: return MAKE(fmsub_d, rd, rs1, c);
    case 0x12 << 1: return MAKE(fnmsub_s, rd, rs1, c);
    case 0x12 << 1 | 1: return MAKE(fnmsub_d, rd, rs1, c);
    case 0x13 << 1: return MAKE(fnmadd_s, rd, rs1, c);
    default: return MAKE(fnmadd_d, rd, rs1, c);
  }
}

Op cpu_decode(uint32_t i, uint32_t offset, bool is_in_page) {
  if ((i & 3) != 3) return decode_compressed(i & 0xffff, offset, is_in_page);
  const int length = 4;
  const uint32_t rd_number = BITS(i, 11, 7);
  const uint32_t rd = target(rd_number);
  const uint32_t rs1 = BITS(i, 19, 15);
  const uint32_t rs2 = BITS(i, 24, 20);
  const uint32_t middle = BITS(i, 14, 12);
  const int32_t value = (int32_t)i >> 20;
  const int32_t store = (int32_t)(i & 0xfe000000) >> 20 | (int32_t)rd_number;
  switch (BITS(i, 6, 2)) {
    case 0x00:
      switch (middle) {
        case 0: return MAKE(lb, rd, rs1, value);
        case 1: return MAKE(lh, rd, rs1, value);
        case 2: return MAKE(lw, rd, rs1, value);
        case 3: return MAKE(ld, rd, rs1, value);
        case 4: return MAKE(lbu, rd, rs1, value);
        case 5: return MAKE(lhu, rd, rs1, value);
        case 6: return MAKE(lwu, rd, rs1, value);
        default: return ILLEGAL(4);
      }
    case 0x01: return middle == 2   ? MAKE(flw, rd_number, rs1, value)
                      : middle == 3 ? MAKE(fld, rd_number, rs1, value)
                                    : ILLEGAL(4);
    case 0x03:
      if (middle == 0) return MAKE(nop, 0, 0, 0);
      if (middle == 1) return MAKE(fence_i, 0, 0, 0);
      if (middle == 2 && value == 4 && rd_number == 0) return MAKE(cbo_zero, 0, rs1, 0);
      return ILLEGAL(4);
    case 0x04: return decode_immediate(i, rd, rs1);
    case 0x05: return MAKE(auipc, rd, 0, (int32_t)((i & 0xfffff000) + offset));
    case 0x06: return decode_immediate_word(i, rd, rs1);
    case 0x08:
      switch (middle) {
        case 0: return MAKE(sb, rs2, rs1, store);
        case 1: return MAKE(sh, rs2, rs1, store);
        case 2: return MAKE(sw, rs2, rs1, store);
        case 3: return MAKE(sd, rs2, rs1, store);
        default: return ILLEGAL(4);
      }
    case 0x09: return middle == 2   ? MAKE(fsw, rs2, rs1, store)
                      : middle == 3 ? MAKE(fsd, rs2, rs1, store)
                                    : ILLEGAL(4);
    case 0x0b: return decode_atomic(i, rd, rs1, rs2);
    case 0x0c: return decode_register(i, rd, rs1, (int32_t)rs2);
    case 0x0d: return MAKE(li, rd, 0, (int32_t)(i & 0xfffff000));
    case 0x0e: return decode_register_word(i, rd, rs1, (int32_t)rs2);
    case 0x10:
    case 0x11:
    case 0x12:
    case 0x13: return decode_fused(i, rd_number, rs1, rs2);
    case 0x14: return decode_float(i, rd_number, rs1, rs2);
    case 0x18: {
      const int32_t distance = sign_extend(
          BITS(i, 31, 31) << 12 | BITS(i, 30, 25) << 5 | BITS(i, 11, 8) << 1 | BITS(i, 7, 7) << 11, 13);
#define BRANCH(name) \
  return make_branch(OP_CODE(name, 4), OP_CODE(name##_far, 4), rs1, rs2, distance, offset, is_in_page)
      switch (middle) {
        case 0: BRANCH(beq);
        case 1: BRANCH(bne);
        case 4: BRANCH(blt);
        case 5: BRANCH(bge);
        case 6: BRANCH(bltu);
        case 7: BRANCH(bgeu);
        default: return ILLEGAL(4);
      }
    }
    case 0x19:
      if (middle != 0) return ILLEGAL(4);
      return rd_number == 0 ? MAKE(jr, 0, rs1, value) : MAKE(jalr, rd, rs1, value);
    case 0x1b: {
      const int32_t distance = sign_extend(
          BITS(i, 31, 31) << 20 | BITS(i, 30, 21) << 1 | BITS(i, 20, 20) << 11 | BITS(i, 19, 12) << 12, 21);
      return make_jump(rd_number, distance, offset, is_in_page, 4);
    }
    case 0x1c: return decode_system(i, rd, rs1);
    default: return ILLEGAL(4);
  }
}
