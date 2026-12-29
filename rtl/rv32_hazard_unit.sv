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
  input  logic        ex_en,        // 0: execute can't take a new instruction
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
  output logic        id_stall,     // 1: the instruction in decode waits
  output logic        fetch_en,     // 0: instruction memory and IF/ID keep their value
  output logic        id_flush,     // 1: throw away the fetched instruction
  output logic        ex_bubble     // 1: put an empty instruction into execute
);

  // Logic 1: Which registers does the instruction in decode need?
  // The decoder knows which source fields are real registers.
  logic needs_rs1;
  logic needs_rs2;

  assign needs_rs1 = id_valid & id_uses_rs1;
  assign needs_rs2 = id_valid & id_uses_rs2;

  // Logic 2: Is the register one that is being loaded?
  // Nobody waits for x0, because it is always 0. This is checked at the load, not at the
  // instruction in decode: the bits of a new instruction arrive late in the clock cycle.
  // If the instruction in execute overwrites a register that the one in memory is
  // loading, decode waits one cycle although it would not have to. That is rare,
  // and the result is still correct.
  logic ex_loads;
  logic mem_loads;
  logic rs1_loading;
  logic rs2_loading;

  assign ex_loads    = ex_mem_read  & (ex_rd[4:0]  != 5'd0);
  assign mem_loads   = mem_mem_read & (mem_rd[4:0] != 5'd0);
  assign rs1_loading = (ex_loads  & (ex_rd[4:0]  == id_rs1[4:0]))
                     | (mem_loads & (mem_rd[4:0] == id_rs1[4:0]));
  assign rs2_loading = (ex_loads  & (ex_rd[4:0]  == id_rs2[4:0]))
                     | (mem_loads & (mem_rd[4:0] == id_rs2[4:0]));

  // Logic 3: Stall
  assign id_stall = (needs_rs1 & rs1_loading) | (needs_rs2 & rs2_loading);

  // Logic 4: Outputs
  // ex_en = 0 is the most important: execute keeps its instruction, so fetch and decode
  // must wait too. ex_bubble does not need it, because ex_en is the enable of
  // rv32_id_ex_reg.
  // A redirect is more important than a stall: the waiting instruction is one of the two
  // that are thrown away. The PC takes the new address in any case, see Logic 2 of
  // rv32_core.
  // fetch_en does not depend on ex_redirect, which is known late in the clock cycle. If
  // both come together, the instruction memory and IF/ID keep a value that nobody uses.
  assign fetch_en  = ex_en & ~id_stall;
  assign id_flush  = ex_en & ex_redirect;
  assign ex_bubble = ~id_valid | id_stall | ex_redirect;

endmodule
