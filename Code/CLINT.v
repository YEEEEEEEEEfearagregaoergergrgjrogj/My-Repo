`timescale 1ns / 1ps
//-----------------------------------------------------------------
// CLINT: machine timer + software interrupt, AXI4-Lite slave (block design
// module_ref, behind axi_interconnect_0; base 0x0200_0000 in MMIO.bd).
// SiFive register layout, 32-bit word accesses (the CPU bridge always sends
// wstrb=4'hf, but strobes are honoured anyway):
//   0x0000 msip          bit 0 -> msip_o
//   0x4000 mtimecmp lo   0x4004 mtimecmp hi
//   0xBFF8 mtime lo      0xBFFC mtime hi
// mtime counts s_axi_aclk cycles. mtimecmp resets to all ones (no interrupt).
// mtip_o is registered from the next-state values: the 64-bit compare stays out
// of the CPU's paths, yet mtip drops on the same edge a mtimecmp write lands
// (before the write's B response), so a handler's mret never sees it stale.
// Unmapped offsets read 0 and ignore writes; every response is OKAY.
//-----------------------------------------------------------------
module CLINT (
    input  wire        s_axi_aclk,
    input  wire        s_axi_aresetn,

    input  wire [15:0] s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output wire        s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [ 3:0] s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output wire        s_axi_wready,
    output wire [ 1:0] s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,

    input  wire [15:0] s_axi_araddr,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output wire [ 1:0] s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,

    output reg         mtip_o,
    output wire        msip_o
);

localparam [15:0] A_MSIP    = 16'h0000;
localparam [15:0] A_MTCMP_L = 16'h4000;
localparam [15:0] A_MTCMP_H = 16'h4004;
localparam [15:0] A_MTIME_L = 16'hBFF8;
localparam [15:0] A_MTIME_H = 16'hBFFC;

reg [63:0] mtime, mtimecmp;
reg        msip;

// ---- write channel: AW and W may arrive in either order; one write at a time ----
reg        aw_got, w_got;
reg [15:0] aw_addr;
reg [31:0] w_data;
reg [ 3:0] w_strb;

assign s_axi_awready = ~aw_got & ~s_axi_bvalid;
assign s_axi_wready  = ~w_got  & ~s_axi_bvalid;
assign s_axi_bresp   = 2'b00;

wire aw_fire = s_axi_awvalid & s_axi_awready;
wire w_fire  = s_axi_wvalid  & s_axi_wready;
wire have_aw = aw_got | aw_fire;
wire have_w  = w_got  | w_fire;
wire do_wr   = have_aw & have_w & ~s_axi_bvalid;
wire [15:0] wr_addr = aw_got ? aw_addr : s_axi_awaddr;
wire [31:0] wr_data = w_got  ? w_data  : s_axi_wdata;
wire [ 3:0] wr_strb = w_got  ? w_strb  : s_axi_wstrb;
wire [15:0] wr_word = {wr_addr[15:2], 2'b00};

function [31:0] merge(input [31:0] old, input [31:0] new_, input [3:0] strb);
    integer i;
    begin
        for (i = 0; i < 4; i = i + 1)
            merge[i*8 +: 8] = strb[i] ? new_[i*8 +: 8] : old[i*8 +: 8];
    end
endfunction

always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
    if (!s_axi_aresetn) begin
        aw_got <= 1'b0; w_got <= 1'b0; s_axi_bvalid <= 1'b0;
        aw_addr <= 16'd0; w_data <= 32'd0; w_strb <= 4'd0;
    end else begin
        if (aw_fire & ~do_wr) begin aw_got <= 1'b1; aw_addr <= s_axi_awaddr; end
        if (w_fire  & ~do_wr) begin w_got  <= 1'b1; w_data <= s_axi_wdata; w_strb <= s_axi_wstrb; end
        if (do_wr) begin
            aw_got <= 1'b0; w_got <= 1'b0; s_axi_bvalid <= 1'b1;
        end else if (s_axi_bvalid & s_axi_bready)
            s_axi_bvalid <= 1'b0;
    end
end

// ---- registers ----
reg [63:0] mtime_n, mtimecmp_n;
reg        msip_n;
always @(*) begin
    mtime_n    = mtime + 64'd1;
    mtimecmp_n = mtimecmp;
    msip_n     = msip;
    if (do_wr) begin
        case (wr_word)
            A_MSIP:    if (wr_strb[0]) msip_n = wr_data[0];
            A_MTCMP_L: mtimecmp_n[31:0]  = merge(mtimecmp[31:0],  wr_data, wr_strb);
            A_MTCMP_H: mtimecmp_n[63:32] = merge(mtimecmp[63:32], wr_data, wr_strb);
            A_MTIME_L: mtime_n[31:0]     = merge(mtime[31:0],     wr_data, wr_strb);
            A_MTIME_H: mtime_n[63:32]    = merge(mtime[63:32],    wr_data, wr_strb);
            default: ;
        endcase
    end
end

always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
    if (!s_axi_aresetn) begin
        mtime    <= 64'd0;
        mtimecmp <= {64{1'b1}};
        msip     <= 1'b0;
    end else begin
        mtime    <= mtime_n;
        mtimecmp <= mtimecmp_n;
        msip     <= msip_n;
    end
end

// ---- read channel ----
assign s_axi_arready = ~s_axi_rvalid;
assign s_axi_rresp   = 2'b00;
wire [15:0] rd_word = {s_axi_araddr[15:2], 2'b00};

always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
    if (!s_axi_aresetn) begin
        s_axi_rvalid <= 1'b0;
        s_axi_rdata  <= 32'd0;
    end else if (s_axi_arvalid & s_axi_arready) begin
        s_axi_rvalid <= 1'b1;
        case (rd_word)
            A_MSIP:    s_axi_rdata <= {31'd0, msip};
            A_MTCMP_L: s_axi_rdata <= mtimecmp[31:0];
            A_MTCMP_H: s_axi_rdata <= mtimecmp[63:32];
            A_MTIME_L: s_axi_rdata <= mtime[31:0];
            A_MTIME_H: s_axi_rdata <= mtime[63:32];
            default:   s_axi_rdata <= 32'd0;
        endcase
    end else if (s_axi_rvalid & s_axi_rready)
        s_axi_rvalid <= 1'b0;
end

// ---- interrupt lines ----
always @(posedge s_axi_aclk or negedge s_axi_aresetn) begin
    if (!s_axi_aresetn) mtip_o <= 1'b0;
    else                mtip_o <= (mtime_n >= mtimecmp_n);
end
assign msip_o = msip;

endmodule
