//------------------------------------------------------------------------------
// Block       : rv32_hazard_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Keeps the pipeline correct, in two situations:
//   - Stall: the instruction in decode needs the value of a load that is now in
//     execute or memory. It waits until the load is in write-back, and bubbles go
//     into execute.
//   - Flush: the PC does not go to PC + 4, because of a jump, a trap or mret in
//     execute. The two instructions after it were fetched by mistake and are thrown
//     away.
//   All other results come in time through the forwarding unit. A loaded value is
//   not forwarded to the ALU, because memory and ALU in one cycle would make the
//   clock slow. The register file passes it on in write-back (bypass).
//------------------------------------------------------------------------------
module rv32_hazard_unit (
  input  logic        pipe_en,      // 0: a memory is not ready, the whole pipeline stands still
  input  logic        id_valid,     // There is an instruction in decode
  input  logic [4:0]  id_rs1,       // Its first source register
  input  logic [4:0]  id_rs2,       // Its second source register
  input  logic        id_uses_rs1,  // It needs the value of rs1
  input  logic        id_uses_rs2,  // It needs the value of rs2
  input  logic        ex_mem_read,  // The instruction in execute is a load
  input  logic [4:0]  ex_rd,        // Its destination register
  input  logic        mem_mem_read, // The instruction in memory is a load
  input  logic [4:0]  mem_rd,       // Its destination register
  input  logic        ex_redirect,  // Execute sends the PC to another address: jump, trap or mret
  output logic        fetch_en,     // 0: PC, instruction memory and IF/ID keep their value
  output logic        id_flush,     // 1: throw away the fetched instruction
  output logic        ex_bubble     // 1: put an empty instruction into execute
);

  // Logic 1: Which registers does the instruction in decode need?
  // The decoder knows which source fields are real registers. x0 is always 0, so
  // nobody waits for it.
  logic needs_rs1;
  logic needs_rs2;

  assign needs_rs1 = id_valid & id_uses_rs1 & (id_rs1[4:0] != 5'd0);
  assign needs_rs2 = id_valid & id_uses_rs2 & (id_rs2[4:0] != 5'd0);

  // Logic 2: Is the register one that is being loaded?
  // If the instruction in execute overwrites a register that the one in memory is
  // loading, decode waits one cycle although it would not have to. That is rare,
  // and the result is still correct.
  logic rs1_loading;
  logic rs2_loading;

  assign rs1_loading = (ex_mem_read  & (ex_rd[4:0]  == id_rs1[4:0]))
                     | (mem_mem_read & (mem_rd[4:0] == id_rs1[4:0]));
  assign rs2_loading = (ex_mem_read  & (ex_rd[4:0]  == id_rs2[4:0]))
                     | (mem_mem_read & (mem_rd[4:0] == id_rs2[4:0]));

  // Logic 3: Stall
  logic stall;

  assign stall = (needs_rs1 & rs1_loading) | (needs_rs2 & rs2_loading);

  // Logic 4: Outputs
  // A jump is more important than a stall: the waiting instruction is one of the
  // two that are thrown away, and the PC must take the jump target now.
  // pipe_en = 0 is the most important: then nothing moves at all. id_flush and
  // ex_bubble do not need it, because their registers have it as an enable.
  assign fetch_en  = pipe_en & (~stall | ex_redirect);
  assign id_flush  = ex_redirect;
  assign ex_bubble = ~id_valid | stall | ex_redirect;

endmodule
