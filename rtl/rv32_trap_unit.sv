//------------------------------------------------------------------------------
// Block       : rv32_trap_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Looks at the instruction in execute and decides where the PC goes next:
//   - Trap : the instruction can't be executed, or there is an interrupt. The PC goes
//            to the trap handler, and the instruction changes nothing
//   - mret : back from the trap handler
//   - Jump : a taken branch, jal or jalr, decided by the branch unit
//   - Else : PC + 4
//   In the first three cases the two younger instructions are thrown away.
//------------------------------------------------------------------------------
module rv32_trap_unit
  import rv32_pkg::*;
(
  input  logic        irq,        // An interrupt is taken instead of the instruction
  input  logic [3:0]  irq_cause,  // Which one, IRQ_*
  input  logic        illegal,    // Not a valid instruction
  input  logic        ecall,      // ecall
  input  logic        ebreak,     // ebreak
  input  logic        mret,       // Return from the trap handler
  input  logic        mem_read,   // Load
  input  logic        mem_write,  // Store
  input  logic [2:0]  funct3,     // Load and store size
  input  logic        jump_taken, // The instruction jumps
  input  logic [1:0]  addr_low,   // Lowest two bits of alu_result, but earlier in the cycle
  input  logic [31:0] alu_result, // Load or store address, or jump target
  output logic        trap,       // The instruction causes a trap
  output logic [3:0]  cause,      // Reason, CAUSE_* or IRQ_*
  output logic [31:0] tval,       // The wrong address, or 0
  output logic        redirect,   // The PC does not go to PC + 4
  output logic [1:0]  pc_sel      // Next PC, PC_*
);

  // Logic 1: Misaligned addresses
  // Halfwords need an even address and words a multiple of 4. A jump target must be a
  // multiple of 4. Its bit 0 is always cleared, so only bit 1 can be wrong.
  // addr_low comes from its own small adder. Waiting for the whole ALU here would make
  // the clock slow, because a trap decides about the next PC.
  logic half_misaligned;
  logic word_misaligned;
  logic data_misaligned;
  logic load_misaligned;
  logic store_misaligned;
  logic jump_misaligned;

  assign half_misaligned  = (funct3[1:0] == 2'b01) & addr_low[0];
  assign word_misaligned  = (funct3[1:0] == 2'b10) & (addr_low[1:0] != 2'b00);
  assign data_misaligned  = half_misaligned | word_misaligned;
  assign load_misaligned  = mem_read   & data_misaligned;
  assign store_misaligned = mem_write  & data_misaligned;
  assign jump_misaligned  = jump_taken & addr_low[1];

  // Logic 2: Trap and its reason
  // An instruction can have only one reason of its own, so at most one of these signals
  // is 1. CAUSE_JUMP is 0 and needs no line.
  // An interrupt wins over all of them: the instruction is not executed yet, so it can't
  // have done anything wrong. It is tried again after the trap handler.
  logic       trap_no_jump; // Every reason except a misaligned jump
  logic [3:0] own_cause;    // Reason of the instruction itself

  assign trap_no_jump = irq | illegal | ecall | ebreak | load_misaligned | store_misaligned;
  assign trap         = trap_no_jump | jump_misaligned;

  assign own_cause[3:0] = ({4{illegal}}          & CAUSE_ILLEGAL)
                        | ({4{ebreak}}           & CAUSE_EBREAK)
                        | ({4{load_misaligned}}  & CAUSE_LOAD)
                        | ({4{store_misaligned}} & CAUSE_STORE)
                        | ({4{ecall}}            & CAUSE_ECALL);
  assign cause[3:0]     = irq ? irq_cause[3:0] : own_cause[3:0];

  // Logic 3: The wrong address, for the trap handler. 0 for an interrupt
  logic data_or_jump;
  logic tval_bit0;

  assign data_or_jump = (load_misaligned | store_misaligned | jump_misaligned) & ~irq;
  assign tval_bit0    = alu_result[0] & ~jump_taken;
  assign tval[31:0]   = data_or_jump ? {alu_result[31:1], tval_bit0} : 32'd0;

  // Logic 4: Next PC
  // A trap wins over mret and a jump. A jump to a misaligned target is a trap, but
  // redirect does not have to know that: jump_taken is 1 anyway.
  logic mret_taken; // mret is not replaced by an interrupt

  assign mret_taken  = mret & ~irq;
  //   PC_PLUS4 = 00, PC_JUMP = 01, PC_TRAP = 10, PC_MRET = 11
  assign redirect    = trap_no_jump | mret | jump_taken;
  assign pc_sel[1:0] = {trap | mret, mret_taken | (jump_taken & ~trap)};

endmodule
