/* verilator lint_off UNUSEDSIGNAL */
`include "riscv_defs.v"

//-----------------------------------------------------------------
// Machine-mode CSR file + trap state (M-mode only, no U/S, no deleg).
// Lives in EX: reads, writes and trap/mret updates all happen there, and an
// instruction leaving EX can no longer fault, so EX is the commit point.
// Unknown CSRs read 0 and ignore writes (no illegal-instruction trap).
//-----------------------------------------------------------------
module CSR (
    input                       clk,
    input                       rst_n,
    input  [11:0]               csr_rd_addr_i,

    output [31:0]               csr_rd_data_o,

    // Zicsr write: op 01=rw 10=rs 11=rc, applied to csr_rd_addr_i
    input                       csr_wr_en_i,
    input  [1:0]                csr_wr_op_i,
    input  [31:0]               csr_wr_operand_i,

    // trap entry (exception or interrupt) and mret, from EX
    input                       trap_take_i,
    input  [31:0]               trap_cause_i,
    input  [31:0]               trap_pc_i,
    input                       mret_i,

    // interrupt lines, level sensitive
    input                       irq_msip_i,
    input                       irq_mtip_i,
    input                       irq_meip_i,

    input                       is_fpu_done_i,
    input  [4:0]                fpu_flags_i,

    output [31:0]               mtvec_o,
    output [31:0]               mepc_o,
    // live (not registered) so a csrc mstatus.MIE masks the very next instruction
    output                      irq_pending_o,
    output [31:0]               irq_cause_o
);

localparam [31:0] MISA_VAL = `MISA_RV32 | `MISA_RVI | `MISA_RVM | `MISA_RVF;
localparam [31:0] MIE_BITS = (1 << `IRQ_M_SOFT) | (1 << `IRQ_M_TIMER) | (1 << `IRQ_M_EXT);

reg [63:0] mcycle;
reg        mstatus_mie, mstatus_mpie;
reg [31:0] mie_q, mip_q, mtvec_q, mscratch_q, mepc_q, mcause_q;


reg [2:0]  frm_q;     // Rounding Mode
reg [4:0]  fflags_q;  // Exception Flags

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        mcycle <= 64'd0;
    else
        mcycle <= mcycle + 64'd1;
end

// mstatus: MIE/MPIE writable, MPP hardwired to M, everything else reads 0
// wire [31:0] mstatus_w = {19'b0, 2'b11, 3'b0, mstatus_mpie, 3'b0, mstatus_mie, 3'b0};
wire [31:0] mstatus_w = {17'b0, 2'b11, 2'b11, 3'b0, mstatus_mpie, 3'b0, mstatus_mie, 3'b0};

reg [31:0] csr_rd_data;
always @(*) begin
    case (csr_rd_addr_i)
        `CSR_MSTATUS:  csr_rd_data = mstatus_w;
        `CSR_MISA:     csr_rd_data = MISA_VAL;
        `CSR_MIE:      csr_rd_data = mie_q;
        `CSR_MTVEC:    csr_rd_data = mtvec_q;
        `CSR_MSCRATCH: csr_rd_data = mscratch_q;
        `CSR_MEPC:     csr_rd_data = mepc_q;
        `CSR_MCAUSE:   csr_rd_data = mcause_q;
        `CSR_MIP:      csr_rd_data = mip_q;
        `CSR_MCYCLE:   csr_rd_data = mcycle[31:0];
        `CSR_MCYCLEH:  csr_rd_data = mcycle[63:32];
        // Floating Point
        `CSR_FFLAGS:    csr_rd_data = {27'b0, fflags_q};
        `CSR_FRM:       csr_rd_data = {29'b0, frm_q};
        `CSR_FCSR:      csr_rd_data = {24'b0, frm_q, fflags_q};
        default:       csr_rd_data = 32'd0;      // mtval, mhartid, mvendorid, ... read 0
    endcase
end
assign csr_rd_data_o = csr_rd_data;

reg [31:0] csr_wr_data;
always @(*) begin
    case (csr_wr_op_i)
        2'b10:   csr_wr_data = csr_rd_data |  csr_wr_operand_i;
        2'b11:   csr_wr_data = csr_rd_data & ~csr_wr_operand_i;
        default: csr_wr_data = csr_wr_operand_i;
    endcase
end

wire wr = csr_wr_en_i & ~trap_take_i & ~mret_i;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        mstatus_mie  <= 1'b0;
        mstatus_mpie <= 1'b0;
        mie_q        <= 32'd0;
        mtvec_q      <= 32'd0;
        mscratch_q   <= 32'd0;
        mepc_q       <= 32'd0;
        mcause_q     <= 32'd0;
        frm_q        <= 3'd0; // FPU Reset
        fflags_q     <= 5'd0; // FPU Reset
    end else if (trap_take_i) begin
        mepc_q       <= {trap_pc_i[31:2], 2'b00};
        mcause_q     <= trap_cause_i;
        mstatus_mpie <= mstatus_mie;
        mstatus_mie  <= 1'b0;
    end else if (mret_i) begin
        mstatus_mie  <= mstatus_mpie;
        mstatus_mpie <= 1'b1;
        
    end else begin

        if (wr && (csr_rd_addr_i == `CSR_FFLAGS)) begin
            fflags_q <= csr_wr_data[4:0] | (is_fpu_done_i ? fpu_flags_i : 5'b0);
        end else if (wr && (csr_rd_addr_i == `CSR_FCSR)) begin
            fflags_q <= csr_wr_data[4:0] | (is_fpu_done_i ? fpu_flags_i : 5'b0);
            frm_q    <= csr_wr_data[7:5];
        end else if (is_fpu_done_i) begin
            fflags_q <= fflags_q | fpu_flags_i; 
        end
        

        if (wr && (csr_rd_addr_i == `CSR_FRM)) begin
            frm_q <= csr_wr_data[2:0];
        end

        if (wr) begin
            case (csr_rd_addr_i)
                `CSR_MSTATUS: begin
                    mstatus_mie  <= csr_wr_data[3];
                    mstatus_mpie <= csr_wr_data[7];
                end
                `CSR_MIE:      mie_q      <= csr_wr_data & MIE_BITS;
                `CSR_MTVEC:    mtvec_q    <= {csr_wr_data[31:2], 2'b00};   // direct mode only
                `CSR_MSCRATCH: mscratch_q <= csr_wr_data;
                `CSR_MEPC:     mepc_q     <= {csr_wr_data[31:2], 2'b00};
                `CSR_MCAUSE:   mcause_q   <= csr_wr_data & `CSR_MCAUSE_MASK;
                default: ;
            endcase
        end
    end
end

// mip is read-only, sampled one cycle late (source latency does not matter)
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) mip_q <= 32'd0;
    else        mip_q <= ({31'b0, irq_msip_i} << `IRQ_M_SOFT) |
                         ({31'b0, irq_mtip_i} << `IRQ_M_TIMER) |
                         ({31'b0, irq_meip_i} << `IRQ_M_EXT);
end

wire [31:0] irq_active = mip_q & mie_q;
assign irq_pending_o = mstatus_mie & (|irq_active);
// Priority per the privileged spec: MEI > MSI > MTI
assign irq_cause_o = irq_active[`IRQ_M_EXT]  ? (`MCAUSE_INTERRUPT | `IRQ_M_EXT)  :
                     irq_active[`IRQ_M_SOFT] ? (`MCAUSE_INTERRUPT | `IRQ_M_SOFT) :
                                               (`MCAUSE_INTERRUPT | `IRQ_M_TIMER);

assign mtvec_o = mtvec_q;
assign mepc_o  = mepc_q;

endmodule
