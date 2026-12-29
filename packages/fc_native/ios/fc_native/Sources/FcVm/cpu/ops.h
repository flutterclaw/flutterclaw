// The small functions that instructions run as. Each ends by jumping to that of the next instruction.
//
// A name in the lists gives op_name_2 and op_name_4, for an instruction of two and of four bytes.
#ifndef FCVM_OPS_H
#define FCVM_OPS_H

#include <string.h>

#include "cpu.h"

// clang-format off
#define OPS_FLOW(X) \
  X(decode) X(lookup) X(split) X(illegal) X(nop) \
  X(j) X(j_far) X(jal) X(jal_far) X(jr) X(jalr) \
  X(beq) X(bne) X(blt) X(bge) X(bltu) X(bgeu) \
  X(beq_far) X(bne_far) X(blt_far) X(bge_far) X(bltu_far) X(bgeu_far) \
  X(ecall) X(ebreak) X(sret) X(wfi) X(fence_i) X(sfence) X(csr) X(time) X(cbo_zero)

#define OPS_INTEGER(X) \
  X(li) X(mv) X(auipc) \
  X(addi) X(slti) X(sltiu) X(xori) X(ori) X(andi) X(slli) X(srli) X(srai) \
  X(addiw) X(slliw) X(srliw) X(sraiw) \
  X(add) X(sub) X(sll) X(slt) X(sltu) X(xor) X(srl) X(sra) X(or) X(and) \
  X(addw) X(subw) X(sllw) X(srlw) X(sraw) \
  X(mul) X(mulh) X(mulhsu) X(mulhu) X(div) X(divu) X(rem) X(remu) \
  X(mulw) X(divw) X(divuw) X(remw) X(remuw) \
  X(add_uw) X(sh1add) X(sh2add) X(sh3add) X(sh1add_uw) X(sh2add_uw) X(sh3add_uw) X(slli_uw) \
  X(andn) X(orn) X(xnor) X(clz) X(ctz) X(cpop) X(clzw) X(ctzw) X(cpopw) \
  X(max) X(maxu) X(min) X(minu) X(sext_b) X(sext_h) X(zext_h) \
  X(rol) X(ror) X(rori) X(rolw) X(rorw) X(roriw) X(orc_b) X(rev8) \
  X(bclr) X(bext) X(binv) X(bset) X(bclri) X(bexti) X(binvi) X(bseti)

#define OPS_MEMORY(X) \
  X(lb) X(lh) X(lw) X(ld) X(lbu) X(lhu) X(lwu) X(sb) X(sh) X(sw) X(sd) \
  X(flw) X(fld) X(fsw) X(fsd) X(lr) X(sc) X(amo)

#define OPS_FLOAT(X) \
  X(fadd_d) X(fsub_d) X(fmul_d) X(fdiv_d) X(fsqrt_d) X(fmadd_d) X(fmsub_d) X(fnmsub_d) X(fnmadd_d) \
  X(fadd_s) X(fsub_s) X(fmul_s) X(fdiv_s) X(fsqrt_s) X(fmadd_s) X(fmsub_s) X(fnmsub_s) X(fnmadd_s) \
  X(feq_d) X(flt_d) X(fle_d) X(feq_s) X(flt_s) X(fle_s) \
  X(fsgnj_d) X(fsgnjn_d) X(fsgnjx_d) X(fmv_x_d) X(fmv_d_x) X(fmv_x_w) X(fmv_w_x) \
  X(fcvt_d_w) X(fcvt_d_l) X(fcvt_w_d) X(fcvt_l_d) X(fcvt_d_s) X(fcvt_s_d) X(float_rest)

#define OPS_ALL(X) OPS_FLOW(X) OPS_INTEGER(X) OPS_MEMORY(X) OPS_FLOAT(X)
// clang-format on

enum {
#define X(name) OP_##name,
  OPS_ALL(X)
#undef X
      OP_COUNT
};

// The code of an instruction of two bytes is even, that of four bytes the next one. A place of zeros is `decode`.
#define OP_CODE(name, length) ((uint16_t)(OP_##name * 2 + ((length) == 4)))
#define OP_CODE_LOOKUP OP_CODE(lookup, 2)

#define OP_PARAMETERS Cpu *cpu, const Op *ip, int64_t budget, const struct OpEntry *table, Tlb *tlb
typedef struct OpEntry {
  void (*run)(Cpu *cpu, const Op *ip, int64_t budget, const struct OpEntry *table, Tlb *tlb);
} OpEntry;

#define X(name) void fcvm_op_##name##_2(OP_PARAMETERS); void fcvm_op_##name##_4(OP_PARAMETERS);
OPS_ALL(X)
#undef X

// Ends of functions that several files use.
void fcvm_op_trap(OP_PARAMETERS);        // With trap_cause and trap_value.
void fcvm_op_goto(OP_PARAMETERS);        // To cpu->pc.
void fcvm_op_pause(OP_PARAMETERS);       // Back to the loop. `ip` is where to go on.

#define TAIL __attribute__((musttail)) return
#define RUN(op) TAIL(op)(cpu, ip, budget, table, tlb)
#define DISPATCH() TAIL table[ip->code].run(cpu, ip, budget, table, tlb)
#define NEXT(length)     \
  do {                   \
    ip += (length) / 2;  \
    DISPATCH();          \
  } while (0)

#define A cpu->x[ip->a]
#define B cpu->x[ip->b]
#define C2 cpu->x[(uint8_t)ip->c]
#define IMM ((int64_t)ip->c)

// The address of the instruction itself.
static inline uint64_t op_address(const Cpu *cpu, const Op *ip) {
  return cpu->page_address + (((uintptr_t)ip - (uintptr_t)cpu->page_ops) >> 2);
}

#define TRAP(cause, value)     \
  do {                         \
    cpu->trap_cause = (cause); \
    cpu->trap_value = (value); \
    RUN(fcvm_op_trap);         \
  } while (0)

// An instruction in its two lengths.
#define OP(name, ...)                                \
  void fcvm_op_##name##_2(OP_PARAMETERS) {           \
    enum { LENGTH = 2 };                             \
    __VA_ARGS__;                                     \
    NEXT(2);                                         \
  }                                                  \
  void fcvm_op_##name##_4(OP_PARAMETERS) {           \
    enum { LENGTH = 4 };                             \
    __VA_ARGS__;                                     \
    NEXT(4);                                         \
  }

#endif
