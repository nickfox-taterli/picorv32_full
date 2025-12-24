`timescale 1ns / 1ps

module axil_bram_slave #(
    parameter integer ADDR_WIDTH = 16,
    parameter integer DATA_WIDTH = 32,
    parameter integer MEM_BYTES  = 4096  // total bytes
)(
    input  wire                     ACLK,
    input  wire                     ARESETN,

    // AXI4-Lite Slave
    input  wire [ADDR_WIDTH-1:0]     S_AWADDR,
    input  wire [2:0]                S_AWPROT,
    input  wire                      S_AWVALID,
    output wire                      S_AWREADY,

    input  wire [DATA_WIDTH-1:0]     S_WDATA,
    input  wire [(DATA_WIDTH/8)-1:0] S_WSTRB,
    input  wire                      S_WVALID,
    output wire                      S_WREADY,

    output reg  [1:0]                S_BRESP,
    output reg                       S_BVALID,
    input  wire                      S_BREADY,

    input  wire [ADDR_WIDTH-1:0]     S_ARADDR,
    input  wire [2:0]                S_ARPROT,
    input  wire                      S_ARVALID,
    output wire                      S_ARREADY,

    output reg  [DATA_WIDTH-1:0]     S_RDATA,
    output reg  [1:0]                S_RRESP,
    output reg                       S_RVALID,
    input  wire                      S_RREADY
);

    // -------- helpers --------
    function integer clog2;
        input integer v;
        integer i;
        begin
            v = v - 1;
            for (i = 0; v > 0; i = i + 1)
                v = v >> 1;
            clog2 = i;
        end
    endfunction

    localparam integer STRB_W   = DATA_WIDTH/8;
    localparam integer ADDR_LSB = clog2(STRB_W); // byte addr -> word index
    localparam integer WORDS    = (MEM_BYTES + STRB_W - 1) / STRB_W;
    localparam integer WORD_AW  = clog2(WORDS);

    // memory array (word addressed)
    reg [DATA_WIDTH-1:0] mem [0:WORDS-1];

    // -------- write channel holding regs --------
    reg                   aw_hold;
    reg [ADDR_WIDTH-1:0]  awaddr_hold;

    reg                   w_hold;
    reg [DATA_WIDTH-1:0]  wdata_hold;
    reg [STRB_W-1:0]      wstrb_hold;

    assign S_AWREADY = ARESETN && (!aw_hold) && (!S_BVALID); // accept one AW when not holding & no B pending
    assign S_WREADY  = ARESETN && (!w_hold)  && (!S_BVALID); // accept one W  when not holding & no B pending

    wire aw_fire = S_AWVALID && S_AWREADY;
    wire w_fire  = S_WVALID  && S_WREADY;

    // when both present and no response pending -> do write
    wire do_write = aw_hold && w_hold && (!S_BVALID);

    // -------- read channel --------
    // accept AR only when no R pending
    assign S_ARREADY = ARESETN && (!S_RVALID);

    wire ar_fire = S_ARVALID && S_ARREADY;

    integer b;
    reg [WORD_AW-1:0] w_index;
    reg [WORD_AW-1:0] r_index;

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            aw_hold  <= 1'b0;
            w_hold   <= 1'b0;
            S_BVALID <= 1'b0;
            S_BRESP  <= 2'b00;

            S_RVALID <= 1'b0;
            S_RRESP  <= 2'b00;
            S_RDATA  <= {DATA_WIDTH{1'b0}};
        end else begin
            // -------- latch AW/W --------
            if (aw_fire) begin
                aw_hold     <= 1'b1;
                awaddr_hold <= S_AWADDR;
            end
            if (w_fire) begin
                w_hold     <= 1'b1;
                wdata_hold <= S_WDATA;
                wstrb_hold <= S_WSTRB;
            end

            // -------- perform write --------
            if (do_write) begin
                w_index = awaddr_hold[ADDR_LSB +: WORD_AW];

                // byte write
                for (b = 0; b < STRB_W; b = b + 1) begin
                    if (wstrb_hold[b]) begin
                        mem[w_index][8*b +: 8] <= wdata_hold[8*b +: 8];
                    end
                end

                // response
                S_BVALID <= 1'b1;
                S_BRESP  <= 2'b00; // OKAY

                // clear holding
                aw_hold <= 1'b0;
                w_hold  <= 1'b0;
            end

            // -------- B handshake --------
            if (S_BVALID && S_BREADY) begin
                S_BVALID <= 1'b0;
            end

            // -------- read --------
            if (ar_fire) begin
                r_index = S_ARADDR[ADDR_LSB +: WORD_AW];
                S_RDATA <= mem[r_index];
                S_RRESP <= 2'b00; // OKAY
                S_RVALID <= 1'b1;
            end

            if (S_RVALID && S_RREADY) begin
                S_RVALID <= 1'b0;
            end
        end
    end

endmodule
