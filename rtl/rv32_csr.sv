//------------------------------------------------------------------------------
// Block       : rv32_csr
// Type        : Sequential write, combinational read
// Instantiates: dff
// Description :
//   The special registers of the CPU (control and status registers, CSRs) for
//   machine mode. A CSR instruction reads the old value and writes a new one in
//   execute:
//     csrrw, csrrwi: new value = operand
//     csrrs, csrrsi: new value = old value with the operand bits set to 1
//     csrrc, csrrci: new value = old value with the operand bits set to 0
//   The decoder has already checked that the CSR exists and may be written.
//   At a trap, the CPU itself writes mepc, mcause, mtval and mstatus.
//   The interrupt inputs appear in mip. An interrupt is requested when its bit is 1 in
//   mip and in mie, and mstatus.MIE = 1.
//------------------------------------------------------------------------------
module rv32_csr
  import rv32_pkg::*;
(
  input  logic         clk,          // Clock
  input  logic         rst_n,        // Active-low asynchronous reset
  input  logic         en,           // 0: the pipeline stands still, write nothing
  input  logic         csr,          // The instruction in execute is a CSR instruction
  input  logic [11:0]  addr,         // CSR address, instr[31:20]
  input  logic [2:0]   funct3,       // Which of the six instructions
  input  logic [4:0]   rs1,          // Register number, or the constant of csrrwi, csrrsi, csrrci
  input  logic [31:0]  rs1_value,    // Newest value of rs1
  input  logic         instr_done,   // A valid instruction leaves execute, for minstret
  input  logic         irq_external, // Interrupt inputs. Each one must stay 1 until the trap
  input  logic         irq_timer,    // handler has dealt with it. They must be synchronous
  input  logic         irq_software, // to clk
  output logic         irq_waiting,  // An interrupt is waiting that is enabled in mie
  output logic         irq_request,  // And mstatus.MIE = 1, so it must be taken
  output logic [3:0]   irq_cause,    // Which one, IRQ_*
  input  logic         irq,          // It is taken instead of the instruction in execute
  input  logic         trap,         // The instruction in execute causes a trap, or irq = 1
  input  logic         mret,         // The instruction in execute is mret
  input  logic [31:0]  trap_pc,      // Its address, for mepc
  input  logic [3:0]   trap_cause,   // Reason, for mcause
  input  logic [31:0]  trap_tval,    // Wrong address or 0, for mtval
  output logic [31:0]  mtvec_pc,     // Address of the trap handler
  output logic [31:0]  mepc_pc,      // Address to go back to
  output logic [31:0]  read_data     // Old value of the CSR
);

  // Logic 1: Which CSR?
  // The CSRs that are not in this list are always 0: mstatush, the ID registers and the
  // counters 3 to 31.
  logic sel_mstatus;
  logic sel_misa;
  logic sel_mie;
  logic sel_mtvec;
  logic sel_mscratch;
  logic sel_mepc;
  logic sel_mcause;
  logic sel_mtval;
  logic sel_mip;
  logic sel_mcycle;
  logic sel_mcycleh;
  logic sel_minstret;
  logic sel_minstreth;

  assign sel_mstatus   = addr[11:0] == CSR_MSTATUS;
  assign sel_misa      = addr[11:0] == CSR_MISA;
  assign sel_mie       = addr[11:0] == CSR_MIE;
  assign sel_mtvec     = addr[11:0] == CSR_MTVEC;
  assign sel_mscratch  = addr[11:0] == CSR_MSCRATCH;
  assign sel_mepc      = addr[11:0] == CSR_MEPC;
  assign sel_mcause    = addr[11:0] == CSR_MCAUSE;
  assign sel_mtval     = addr[11:0] == CSR_MTVAL;
  assign sel_mip       = addr[11:0] == CSR_MIP;
  assign sel_mcycle    = addr[11:0] == CSR_MCYCLE;
  assign sel_mcycleh   = addr[11:0] == CSR_MCYCLEH;
  assign sel_minstret  = addr[11:0] == CSR_MINSTRET;
  assign sel_minstreth = addr[11:0] == CSR_MINSTRETH;

  // Logic 2: New value
  // funct3[2] = 1: the operand is the 5-bit constant, which is in the rs1 field.
  // funct3[1:0] selects write, set or clear. Set and clear with rs1 = 0 only read.
  logic [31:0] operand;
  logic [31:0] new_value;
  logic        write;

  assign operand[31:0] = funct3[2] ? {27'd0, rs1[4:0]} : rs1_value[31:0];

  always @(*) begin
    casez (funct3[1:0])
      2'b01:   new_value[31:0] = operand[31:0];                    // csrrw, csrrwi
      2'b10:   new_value[31:0] = read_data[31:0] | operand[31:0];  // csrrs, csrrsi
      2'b11:   new_value[31:0] = read_data[31:0] & ~operand[31:0]; // csrrc, csrrci
      default: new_value[31:0] = 32'bx;
    endcase
  end

  // An instruction that causes a trap by itself is never a CSR instruction, because an
  // illegal CSR access has csr = 0. But an interrupt can replace any instruction, so
  // write and take_mret need ~irq.
  logic take_trap; // The trap happens at this clock edge
  logic take_mret;

  assign take_trap = trap & en;
  assign take_mret = mret & en & ~irq;

  assign write = csr & en & ~irq & ((funct3[1:0] == 2'b01) | (rs1[4:0] != 5'd0));

  // Logic 3: Interrupt enables
  // mstatus: bit 3 (MIE) enables all interrupts, bit 7 (MPIE) keeps its old value
  //   during a trap. Bits 12:11 (MPP) are always 11: there is only machine mode.
  //   Trap: MPIE = MIE, MIE = 0, so the trap handler is not interrupted.
  //   mret: MIE = MPIE, MPIE = 1.
  // mie: one enable each for the external, timer and software interrupt.
  logic       wr_mstatus;
  logic [1:0] mstatus_hw; // Written by the CPU, at a trap or mret
  logic [1:0] mstatus_d;
  logic       mstatus_mpie;
  logic       mstatus_mie;
  logic       wr_mie;
  logic [2:0] mie_d;
  logic       mie_meie;
  logic       mie_mtie;
  logic       mie_msie;

  assign wr_mstatus      = (write & sel_mstatus) | take_trap | take_mret;
  assign mstatus_hw[1:0] = trap ? {mstatus_mie, 1'b0} : {1'b1, mstatus_mpie};
  assign mstatus_d[1:0]  = (trap | mret) ? mstatus_hw[1:0] : {new_value[7], new_value[3]};
  assign wr_mie         = write & sel_mie;
  assign mie_d[2:0]     = {new_value[11], new_value[7], new_value[3]};

  logic [1:0] mstatus_q;
  logic [2:0] mie_q;

  dff # (
    .FLOP_WIDTH  ( 2    ),
    .RESET_VALUE ( 2'd0 )
  ) u_mstatus (
    .clk   ( clk            ),
    .rst_n ( rst_n          ),
    .en    ( wr_mstatus     ),
    .d     ( mstatus_d[1:0] ),
    .q     ( mstatus_q[1:0] )
  );

  dff # (
    .FLOP_WIDTH  ( 3    ),
    .RESET_VALUE ( 3'd0 )
  ) u_mie (
    .clk   ( clk        ),
    .rst_n ( rst_n      ),
    .en    ( wr_mie     ),
    .d     ( mie_d[2:0] ),
    .q     ( mie_q[2:0] )
  );

  assign {mstatus_mpie, mstatus_mie}    = mstatus_q[1:0];
  assign {mie_meie, mie_mtie, mie_msie} = mie_q[2:0];

  // Logic 4: Interrupts
  // mip shows the three inputs. A program can only read it. The inputs go through one
  // flop first, so that they can't make a long path.
  // If several interrupts are waiting, the order is external, software, timer.
  logic [2:0] mip_d;
  logic [2:0] mip_q;
  logic       mip_meip;
  logic       mip_mtip;
  logic       mip_msip;
  logic       external_waiting;
  logic       timer_waiting;
  logic       software_waiting;
  logic [3:0] internal_cause;

  assign mip_d[2:0] = {irq_external, irq_timer, irq_software};

  dff # (
    .FLOP_WIDTH  ( 3    ),
    .RESET_VALUE ( 3'd0 )
  ) u_mip (
    .clk   ( clk        ),
    .rst_n ( rst_n      ),
    .en    ( 1'b1       ),
    .d     ( mip_d[2:0] ),
    .q     ( mip_q[2:0] )
  );

  assign {mip_meip, mip_mtip, mip_msip} = mip_q[2:0];

  assign external_waiting = mip_meip & mie_meie;
  assign timer_waiting    = mip_mtip & mie_mtie;
  assign software_waiting = mip_msip & mie_msie;

  assign irq_waiting         = external_waiting | timer_waiting | software_waiting;
  assign irq_request         = irq_waiting & mstatus_mie;
  assign internal_cause[3:0] = software_waiting ? IRQ_SOFTWARE : IRQ_TIMER;
  assign irq_cause[3:0]      = external_waiting ? IRQ_EXTERNAL : internal_cause[3:0];

  // Logic 5: Trap registers
  // Addresses of instructions are multiples of 4, so mtvec and mepc do not store
  // bits 1:0. They read as 0.
  // A trap writes mepc, mcause and mtval. Bit 31 of mcause is 1 for an interrupt.
  logic        wr_mtvec;
  logic        wr_mscratch;
  logic        wr_mepc;
  logic        wr_mcause;
  logic        wr_mtval;
  logic [31:2] mtvec;
  logic [31:0] mscratch;
  logic [31:2] mepc;
  logic [31:0] mcause;
  logic [31:0] mtval;

  assign wr_mtvec    = write & sel_mtvec;
  assign wr_mscratch = write & sel_mscratch;
  assign wr_mepc     = (write & sel_mepc)   | take_trap;
  assign wr_mcause   = (write & sel_mcause) | take_trap;
  assign wr_mtval    = (write & sel_mtval)  | take_trap;

  logic [31:2] mepc_d;
  logic [31:0] mcause_d;
  logic [31:0] mtval_d;

  assign mepc_d[31:2]   = trap ? trap_pc[31:2]                 : new_value[31:2];
  assign mcause_d[31:0] = trap ? {irq, 27'd0, trap_cause[3:0]} : new_value[31:0];
  assign mtval_d[31:0]  = trap ? trap_tval[31:0]               : new_value[31:0];

  dff # (
    .FLOP_WIDTH  ( 30    ),
    .RESET_VALUE ( 30'd0 )
  ) u_mtvec (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( wr_mtvec        ),
    .d     ( new_value[31:2] ),
    .q     ( mtvec[31:2]     )
  );

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_mscratch (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( wr_mscratch     ),
    .d     ( new_value[31:0] ),
    .q     ( mscratch[31:0]  )
  );

  dff # (
    .FLOP_WIDTH  ( 30    ),
    .RESET_VALUE ( 30'd0 )
  ) u_mepc (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( wr_mepc         ),
    .d     ( mepc_d[31:2]    ),
    .q     ( mepc[31:2]      )
  );

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_mcause (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( wr_mcause       ),
    .d     ( mcause_d[31:0]  ),
    .q     ( mcause[31:0]    )
  );

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_mtval (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( wr_mtval        ),
    .d     ( mtval_d[31:0]   ),
    .q     ( mtval[31:0]     )
  );

  assign mtvec_pc[31:0] = {mtvec[31:2], 2'b00};
  assign mepc_pc[31:0]  = {mepc[31:2], 2'b00};

  // Logic 6: Counters
  // mcycle counts clock cycles, also while the pipeline stands still. minstret
  // counts finished instructions. Both have 64 bits, in two CSRs of 32 bits.
  // minstret already counts in execute, because every instruction that leaves execute
  // without a trap will finish. So a program always reads the exact number of instructions
  // before the read.
  // A write is more important than counting. An instruction that writes one half of
  // minstret does not count itself in the other half either.
  logic [63:0] mcycle;
  logic [63:0] mcycle_plus1;
  logic [63:0] mcycle_d;
  logic [63:0] minstret;
  logic [63:0] minstret_plus1;
  logic        minstret_write; // One of the two halves is written
  logic [63:0] minstret_count; // The new value, if nothing is written
  logic [63:0] minstret_d;

  assign mcycle_plus1[63:0]   = mcycle[63:0]   + 64'd1;
  assign minstret_plus1[63:0] = minstret[63:0] + 64'd1;

  assign minstret_write       = write & (sel_minstret | sel_minstreth);
  assign minstret_count[63:0] = minstret_write ? minstret[63:0] : minstret_plus1[63:0];

  assign mcycle_d[63:32]   = (write & sel_mcycleh)   ? new_value[31:0] : mcycle_plus1[63:32];
  assign mcycle_d[31:0]    = (write & sel_mcycle)    ? new_value[31:0] : mcycle_plus1[31:0];
  assign minstret_d[63:32] = (write & sel_minstreth) ? new_value[31:0] : minstret_count[63:32];
  assign minstret_d[31:0]  = (write & sel_minstret)  ? new_value[31:0] : minstret_count[31:0];

  dff # (
    .FLOP_WIDTH  ( 64    ),
    .RESET_VALUE ( 64'd0 )
  ) u_mcycle (
    .clk   ( clk            ),
    .rst_n ( rst_n          ),
    .en    ( 1'b1           ),
    .d     ( mcycle_d[63:0] ),
    .q     ( mcycle[63:0]   )
  );

  dff # (
    .FLOP_WIDTH  ( 64    ),
    .RESET_VALUE ( 64'd0 )
  ) u_minstret (
    .clk   ( clk              ),
    .rst_n ( rst_n            ),
    .en    ( instr_done       ),
    .d     ( minstret_d[63:0] ),
    .q     ( minstret[63:0]   )
  );

  // Logic 7: Read
  // At most one sel_ is 1, so its value goes through, and all others are 0. If none
  // is 1, the result is 0.
  assign read_data[31:0] =
      ({32{sel_mstatus}}   & {19'd0, 2'b11, 3'd0, mstatus_mpie, 3'd0, mstatus_mie, 3'd0})
    | ({32{sel_misa}}      & MISA_VALUE)
    | ({32{sel_mie}}       & {20'd0, mie_meie, 3'd0, mie_mtie, 3'd0, mie_msie, 3'd0})
    | ({32{sel_mtvec}}     & mtvec_pc[31:0])
    | ({32{sel_mscratch}}  & mscratch[31:0])
    | ({32{sel_mepc}}      & mepc_pc[31:0])
    | ({32{sel_mcause}}    & mcause[31:0])
    | ({32{sel_mtval}}     & mtval[31:0])
    | ({32{sel_mip}}       & {20'd0, mip_meip, 3'd0, mip_mtip, 3'd0, mip_msip, 3'd0})
    | ({32{sel_mcycle}}    & mcycle[31:0])
    | ({32{sel_mcycleh}}   & mcycle[63:32])
    | ({32{sel_minstret}}  & minstret[31:0])
    | ({32{sel_minstreth}} & minstret[63:32]);

endmodule
