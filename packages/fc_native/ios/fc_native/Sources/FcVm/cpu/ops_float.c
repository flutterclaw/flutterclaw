// Calculating with floating point numbers.
//
// Once the flag "inexact" is set, which happens with the first division or decimal fraction of nearly every program, the
// processor of the host gives the same results for ordinary numbers and nothing else can change. The rest, such as other
// kinds of rounding, very small numbers and those that are not numbers, is calculated by TinyEMU's software.
#include <math.h>

#include "../tinyemu/softfp.h"
#include "ops.h"

#define BOX 0xffffffff00000000ull
#define NAN_S 0x7fc00000u
#define NAN_D 0x7ff8000000000000ull

static inline double as_double(uint64_t bits) {
  double value;
  memcpy(&value, &bits, 8);
  return value;
}

static inline uint64_t double_bits(double value) {
  uint64_t bits;
  memcpy(&bits, &value, 8);
  return bits;
}

static inline float as_float(uint64_t bits) {
  const uint32_t low = (uint32_t)bits;
  float value;
  memcpy(&value, &low, 4);
  return value;
}

static inline uint32_t float_bits(float value) {
  uint32_t bits;
  memcpy(&bits, &value, 4);
  return bits;
}

// A register that does not hold a small number in the agreed form counts as "not a number".
static inline uint32_t unbox(uint64_t bits) { return bits >= BOX ? (uint32_t)bits : NAN_S; }

// Neither zero, nor very small, nor infinite, nor "not a number".
static inline bool is_normal_d(uint64_t bits) { return ((bits >> 52 & 0x7ff) + 1) % 2048 > 1; }
static inline bool is_normal_s(uint32_t bits) { return ((bits >> 23 & 0xff) + 1) % 256 > 1; }

// Also not next to the smallest ones, where the last step of rounding decides on "underflow".
static inline bool is_plain_d(uint64_t bits) { return (bits >> 52 & 0x7ff) - 2 < 0x7fd; }
static inline bool is_plain_s(uint32_t bits) { return (bits >> 23 & 0xff) - 2 < 0xfd; }

#define FA cpu->f[ip->a]
#define FB cpu->f[ip->b]
#define FC cpu->f[(uint8_t)ip->c & 31]
#define FD cpu->f[ip->c >> 8 & 31]
#define MODE (ip->c >> 16 & 7)

static __attribute__((noinline)) void use_float(OP_PARAMETERS) {
  if (cpu->fs == 0) TRAP(CAUSE_ILLEGAL, 0);
  cpu->fs = 3;
  DISPATCH();
}

#define NEEDS_FLOAT() \
  if (unlikely(cpu->fs != 3)) RUN(use_float)

#define SOFTLY(name, calculation)                                                 \
  static __attribute__((noinline)) void name##_softly(OP_PARAMETERS) {            \
    const int mode = MODE == 7 ? cpu->frm : MODE;                                 \
    if (mode > 4) TRAP(CAUSE_ILLEGAL, 0);                                         \
    uint32_t *const flags = &cpu->fflags;                                         \
    FA = (calculation);                                                           \
    cpu_update_fp(cpu);                                                           \
    ip += 2;                                                                      \
    DISPATCH();                                                                   \
  }

#define FLOAT(name, ...)                                           \
  void fcvm_op_##name##_4(OP_PARAMETERS) { __VA_ARGS__; NEXT(4); } \
  void fcvm_op_##name##_2(OP_PARAMETERS) { RUN(fcvm_op_illegal_2); }

// The inputs do not matter when the result is an ordinary number: nothing but "inexact" can have happened. A zero is
// exact in a sum, and in a product when one of the two is zero.
#define TWO(name, bits_t, take, as, bits_of, is_plain, box, sign, soft, is_zero_exact)                    \
  SOFTLY(name, (box) | soft(take(FB), take(FC), mode, flags))                                             \
  FLOAT(name, {                                                                                           \
    NEEDS_FLOAT();                                                                                        \
    const bits_t left = take(FB), right = take(FC);                                                       \
    const bits_t result = bits_of(as(left) sign as(right));                                               \
    if (unlikely(!cpu->is_fp_quick || !(is_plain(result) || (result << 1 == 0 && (is_zero_exact))))) \
      RUN(name##_softly);                                                                                 \
    FA = (box) | result;                                                                                  \
  })
#define SAME(bits) (bits)
#define HAS_ZERO (left << 1 == 0 || right << 1 == 0)
#define TWO_D(name, sign, soft, is_zero_exact) \
  TWO(name, uint64_t, SAME, as_double, double_bits, is_plain_d, 0, sign, soft, is_zero_exact)
#define TWO_S(name, sign, soft, is_zero_exact) \
  TWO(name, uint32_t, unbox, as_float, float_bits, is_plain_s, BOX, sign, soft, is_zero_exact)

TWO_D(fadd_d, +, add_sf64, true)
TWO_D(fsub_d, -, sub_sf64, true)
TWO_D(fmul_d, *, mul_sf64, HAS_ZERO)
TWO_D(fdiv_d, /, div_sf64, false)
TWO_S(fadd_s, +, add_sf32, true)
TWO_S(fsub_s, -, sub_sf32, true)
TWO_S(fmul_s, *, mul_sf32, HAS_ZERO)
TWO_S(fdiv_s, /, div_sf32, false)

SOFTLY(fsqrt_d, sqrt_sf64(FB, mode, flags))
FLOAT(fsqrt_d, {
  NEEDS_FLOAT();
  const uint64_t value = FB;
  if (unlikely(!cpu->is_fp_quick || !is_normal_d(value) || value >> 63 != 0)) RUN(fsqrt_d_softly);
  FA = double_bits(__builtin_sqrt(as_double(value)));
})
SOFTLY(fsqrt_s, BOX | sqrt_sf32(unbox(FB), mode, flags))
FLOAT(fsqrt_s, {
  NEEDS_FLOAT();
  const uint32_t value = unbox(FB);
  if (unlikely(!cpu->is_fp_quick || !is_normal_s(value) || value >> 31 != 0)) RUN(fsqrt_s_softly);
  FA = BOX | float_bits(__builtin_sqrtf(as_float(value)));
})

#define THREE_D(name, flip_product, flip_sum)                                                 \
  SOFTLY(name, fma_sf64(FB ^ (flip_product), FC, FD ^ (flip_sum), mode, flags))               \
  static __attribute__((noinline)) void name##_quickly(OP_PARAMETERS) {                       \
    const uint64_t first = FB ^ (flip_product), second = FC, third = FD ^ (flip_sum);         \
    const uint64_t result = double_bits(fma(as_double(first), as_double(second), as_double(third))); \
    if (!is_plain_d(result)) RUN(name##_softly);                                              \
    FA = result;                                                                              \
    NEXT(4);                                                                                  \
  }                                                                                           \
  void fcvm_op_##name##_4(OP_PARAMETERS) {                                                    \
    NEEDS_FLOAT();                                                                            \
    if (cpu->is_fp_quick) RUN(name##_quickly);                                                \
    RUN(name##_softly);                                                                       \
  }                                                                                           \
  void fcvm_op_##name##_2(OP_PARAMETERS) { RUN(fcvm_op_illegal_2); }

#define THREE_S(name, flip_product, flip_sum)                                                 \
  SOFTLY(name, BOX | fma_sf32(unbox(FB) ^ (flip_product), unbox(FC), unbox(FD) ^ (flip_sum), mode, flags)) \
  static __attribute__((noinline)) void name##_quickly(OP_PARAMETERS) {                       \
    const uint32_t first = unbox(FB) ^ (flip_product), second = unbox(FC), third = unbox(FD) ^ (flip_sum); \
    const uint32_t result = float_bits(fmaf(as_float(first), as_float(second), as_float(third))); \
    if (!is_plain_s(result)) RUN(name##_softly);                                              \
    FA = BOX | result;                                                                        \
    NEXT(4);                                                                                  \
  }                                                                                           \
  void fcvm_op_##name##_4(OP_PARAMETERS) {                                                    \
    NEEDS_FLOAT();                                                                            \
    if (cpu->is_fp_quick) RUN(name##_quickly);                                                \
    RUN(name##_softly);                                                                       \
  }                                                                                           \
  void fcvm_op_##name##_2(OP_PARAMETERS) { RUN(fcvm_op_illegal_2); }

#define SIGN_D (1ull << 63)
#define SIGN_S (1u << 31)
THREE_D(fmadd_d, 0, 0)
THREE_D(fmsub_d, 0, SIGN_D)
THREE_D(fnmsub_d, SIGN_D, 0)
THREE_D(fnmadd_d, SIGN_D, SIGN_D)
THREE_S(fmadd_s, 0, 0)
THREE_S(fmsub_s, 0, SIGN_S)
THREE_S(fnmsub_s, SIGN_S, 0)
THREE_S(fnmadd_s, SIGN_S, SIGN_S)

// --- Comparing, signs and moving ---

#define COMPARE(name, take, value_t, as, sign, soft)                        \
  static __attribute__((noinline)) void name##_softly(OP_PARAMETERS) {      \
    A = (uint64_t)soft(take(FB), take(FC), &cpu->fflags);                   \
    cpu_update_fp(cpu);                                                     \
    NEXT(4);                                                                \
  }                                                                         \
  FLOAT(name, {                                                             \
    NEEDS_FLOAT();                                                          \
    const value_t left = as(take(FB)), right = as(take(FC));                \
    if (unlikely(left != left || right != right)) RUN(name##_softly);       \
    A = left sign right;                                                    \
  })
COMPARE(feq_d, SAME, double, as_double, ==, eq_quiet_sf64)
COMPARE(flt_d, SAME, double, as_double, <, lt_sf64)
COMPARE(fle_d, SAME, double, as_double, <=, le_sf64)
COMPARE(feq_s, unbox, float, as_float, ==, eq_quiet_sf32)
COMPARE(flt_s, unbox, float, as_float, <, lt_sf32)
COMPARE(fle_s, unbox, float, as_float, <=, le_sf32)

FLOAT(fsgnj_d, NEEDS_FLOAT(); FA = (FB & ~SIGN_D) | (FC & SIGN_D))
FLOAT(fsgnjn_d, NEEDS_FLOAT(); FA = (FB & ~SIGN_D) | (~FC & SIGN_D))
FLOAT(fsgnjx_d, NEEDS_FLOAT(); FA = FB ^ (FC & SIGN_D))
FLOAT(fmv_x_d, NEEDS_FLOAT(); A = FB)
FLOAT(fmv_d_x, NEEDS_FLOAT(); FA = B)
FLOAT(fmv_x_w, NEEDS_FLOAT(); A = (uint64_t)(int64_t)(int32_t)FB)
FLOAT(fmv_w_x, NEEDS_FLOAT(); FA = BOX | (uint32_t)B)

// --- Converting ---

FLOAT(fcvt_d_w, NEEDS_FLOAT(); FA = double_bits((double)(int32_t)B))

SOFTLY(fcvt_d_l, cvt_i64_sf64((int64_t)B, mode, flags))
FLOAT(fcvt_d_l, {
  NEEDS_FLOAT();
  if (unlikely(!cpu->is_fp_quick)) RUN(fcvt_d_l_softly);
  FA = double_bits((double)(int64_t)B);
})

static __attribute__((noinline)) void cut_softly(OP_PARAMETERS) {
  if (ip->code == OP_CODE(fcvt_w_d, 4)) {
    A = (uint64_t)(int64_t)cvt_sf64_i32(FB, RM_RTZ, &cpu->fflags);
  } else {
    A = (uint64_t)cvt_sf64_i64(FB, RM_RTZ, &cpu->fflags);
  }
  cpu_update_fp(cpu);
  NEXT(4);
}
// "Inexact" may already be set even when the kernel chose another way to round.
FLOAT(fcvt_w_d, {
  NEEDS_FLOAT();
  const double value = as_double(FB);
  if (unlikely((cpu->fflags & 1) == 0 || !(value > -2147483649.0 && value < 2147483648.0))) RUN(cut_softly);
  A = (uint64_t)(int64_t)(int32_t)value;
})
FLOAT(fcvt_l_d, {
  NEEDS_FLOAT();
  const double value = as_double(FB);
  if (unlikely((cpu->fflags & 1) == 0 || !(value > -9.2e18 && value < 9.2e18))) RUN(cut_softly);
  A = (uint64_t)(int64_t)value;
})

static __attribute__((noinline)) void widen_softly(OP_PARAMETERS) {
  FA = cvt_sf32_sf64(unbox(FB), &cpu->fflags);
  cpu_update_fp(cpu);
  NEXT(4);
}
FLOAT(fcvt_d_s, {
  NEEDS_FLOAT();
  const uint32_t value = unbox(FB);
  if (unlikely(!is_normal_s(value))) RUN(widen_softly);
  FA = double_bits((double)as_float(value));
})
SOFTLY(fcvt_s_d, BOX | cvt_sf64_sf32(FB, mode, flags))
FLOAT(fcvt_s_d, {
  NEEDS_FLOAT();
  const uint32_t result = float_bits((float)as_double(FB));
  if (unlikely(!cpu->is_fp_quick || !is_plain_s(result))) RUN(fcvt_s_d_softly);
  FA = BOX | result;
})

// --- The rest, taken apart here. Returns false for an instruction that does not exist. ---

static bool run_rest(Cpu *cpu, uint32_t i) {
  const uint32_t rd = i >> 7 & 31, rs2 = i >> 20 & 31, kind = i >> 25 & 127, field = i >> 12 & 7;
  const int mode = field == 7 ? cpu->frm : (int)field;
  const uint64_t left = cpu->f[i >> 15 & 31], right = cpu->f[rs2], number = cpu->x[i >> 15 & 31];
  const uint32_t left_s = unbox(left), right_s = unbox(right);
  uint32_t *const flags = &cpu->fflags;
  uint64_t *const to_float = &cpu->f[rd];
  uint64_t *const to_number = &cpu->x[rd == 0 ? 32 : rd];
  if ((i & 127) != 0x53) {
    // The four fused forms with a rounding mode of their own.
    if (mode > 4) return false;
    const uint64_t third = cpu->f[i >> 27];
    const uint32_t form = i >> 2 & 3;  // madd, msub, nmsub, nmadd
    const bool flips_product = form >= 2, flips_sum = form == 1 || form == 3;
    if ((kind & 3) == 1) {
      *to_float = fma_sf64(left ^ (flips_product ? SIGN_D : 0), right, third ^ (flips_sum ? SIGN_D : 0), mode, flags);
    } else {
      *to_float = BOX | fma_sf32(left_s ^ (flips_product ? SIGN_S : 0), right_s,
                                 unbox(third) ^ (flips_sum ? SIGN_S : 0), mode, flags);
    }
    return true;
  }
  switch (kind) {
    // These have no kind of rounding in their field.
    case 0x10:
      if (field > 2) return false;
      *to_float = BOX | (field == 0   ? (left_s & ~SIGN_S) | (right_s & SIGN_S)
                         : field == 1 ? (left_s & ~SIGN_S) | (~right_s & SIGN_S)
                                      : left_s ^ (right_s & SIGN_S));
      return true;
    case 0x14:
      if (field > 1) return false;
      *to_float = BOX | (field == 0 ? min_sf32(left_s, right_s, flags, FMINMAX_IEEE754_201X)
                                    : max_sf32(left_s, right_s, flags, FMINMAX_IEEE754_201X));
      return true;
    case 0x15:
      if (field > 1) return false;
      *to_float = field == 0 ? min_sf64(left, right, flags, FMINMAX_IEEE754_201X)
                             : max_sf64(left, right, flags, FMINMAX_IEEE754_201X);
      return true;
    case 0x70:
      if (rs2 != 0 || field != 1) return false;
      *to_number = fclass_sf32(left_s);
      return true;
    case 0x71:
      if (rs2 != 0 || field != 1) return false;
      *to_number = fclass_sf64(left);
      return true;
    default: break;
  }
  if (mode > 4) return false;
  switch (kind) {
    case 0x01: *to_float = add_sf64(left, right, mode, flags); return true;
    case 0x05: *to_float = sub_sf64(left, right, mode, flags); return true;
    case 0x09: *to_float = mul_sf64(left, right, mode, flags); return true;
    case 0x0d: *to_float = div_sf64(left, right, mode, flags); return true;
    case 0x2d:
      if (rs2 != 0) return false;
      *to_float = sqrt_sf64(left, mode, flags);
      return true;
    case 0x00: *to_float = BOX | add_sf32(left_s, right_s, mode, flags); return true;
    case 0x04: *to_float = BOX | sub_sf32(left_s, right_s, mode, flags); return true;
    case 0x08: *to_float = BOX | mul_sf32(left_s, right_s, mode, flags); return true;
    case 0x0c: *to_float = BOX | div_sf32(left_s, right_s, mode, flags); return true;
    case 0x2c:
      if (rs2 != 0) return false;
      *to_float = BOX | sqrt_sf32(left_s, mode, flags);
      return true;
    case 0x20:
      if (rs2 != 1) return false;
      *to_float = BOX | cvt_sf64_sf32(left, mode, flags);
      return true;
    case 0x21:
      if (rs2 != 0) return false;
      *to_float = cvt_sf32_sf64(left_s, flags);
      return true;
    case 0x60:
      switch (rs2) {
        case 0: *to_number = (uint64_t)(int64_t)cvt_sf32_i32(left_s, mode, flags); return true;
        case 1: *to_number = (uint64_t)(int64_t)(int32_t)cvt_sf32_u32(left_s, mode, flags); return true;
        case 2: *to_number = (uint64_t)cvt_sf32_i64(left_s, mode, flags); return true;
        case 3: *to_number = cvt_sf32_u64(left_s, mode, flags); return true;
        default: return false;
      }
    case 0x61:
      switch (rs2) {
        case 0: *to_number = (uint64_t)(int64_t)cvt_sf64_i32(left, mode, flags); return true;
        case 1: *to_number = (uint64_t)(int64_t)(int32_t)cvt_sf64_u32(left, mode, flags); return true;
        case 2: *to_number = (uint64_t)cvt_sf64_i64(left, mode, flags); return true;
        case 3: *to_number = cvt_sf64_u64(left, mode, flags); return true;
        default: return false;
      }
    case 0x68:
      switch (rs2) {
        case 0: *to_float = BOX | cvt_i32_sf32((int32_t)number, mode, flags); return true;
        case 1: *to_float = BOX | cvt_u32_sf32((uint32_t)number, mode, flags); return true;
        case 2: *to_float = BOX | cvt_i64_sf32((int64_t)number, mode, flags); return true;
        case 3: *to_float = BOX | cvt_u64_sf32(number, mode, flags); return true;
        default: return false;
      }
    case 0x69:
      switch (rs2) {
        case 0: *to_float = cvt_i32_sf64((int32_t)number, mode, flags); return true;
        case 1: *to_float = cvt_u32_sf64((uint32_t)number, mode, flags); return true;
        case 2: *to_float = cvt_i64_sf64((int64_t)number, mode, flags); return true;
        case 3: *to_float = cvt_u64_sf64(number, mode, flags); return true;
        default: return false;
      }
    default: return false;
  }
}

static __attribute__((noinline)) void take_apart(OP_PARAMETERS) {
  if (!run_rest(cpu, (uint32_t)ip->c)) TRAP(CAUSE_ILLEGAL, 0);
  cpu_update_fp(cpu);
  NEXT(4);
}
FLOAT(float_rest, NEEDS_FLOAT(); RUN(take_apart))
