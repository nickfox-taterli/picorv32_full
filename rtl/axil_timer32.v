`timescale 1ns/1ps

module axil_timer32 #(
    parameter integer AXI_ADDR_WIDTH = 8,
    parameter integer AXI_DATA_WIDTH = 32,
    parameter integer CLK_HZ         = 50_000_000   // 默认 50MHz
)(
    input  wire                          ACLK,
    input  wire                          ARESETN,

    // AXI4-Lite slave interface
    input  wire [AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,

    input  wire [AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB, // ignored
    input  wire                          S_AXI_WVALID,
    output wire                          S_AXI_WREADY,

    output wire [1:0]                    S_AXI_BRESP,
    output reg                           S_AXI_BVALID,
    input  wire                          S_AXI_BREADY,

    input  wire [AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,

    output reg  [AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [1:0]                    S_AXI_RRESP,
    output reg                           S_AXI_RVALID,
    input  wire                          S_AXI_RREADY
);

    // ------------------------------------------------------------
    // 1ms tick generator: count ACLK cycles to CLK_HZ/1000
    // ------------------------------------------------------------
    localparam integer DIV_MS = (CLK_HZ / 1000); // 50_000_000 -> 50_000
    // 防呆:DIV_MS 至少为 1
    localparam integer DIV_MS_SAFE = (DIV_MS < 1) ? 1 : DIV_MS;

    // 需要的计数器位宽:ceil(log2(DIV_MS_SAFE))
    function integer clog2;
        input integer value;
        integer i;
        begin
            value = value - 1;
            for (i = 0; value > 0; i = i + 1)
                value = value >> 1;
            clog2 = (i < 1) ? 1 : i;
        end
    endfunction

    localparam integer DIV_W = clog2(DIV_MS_SAFE);

    reg [DIV_W-1:0] div_cnt;
    reg [31:0]      ms_count;

    wire ms_tick = (div_cnt == (DIV_MS_SAFE-1));

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            div_cnt  <= {DIV_W{1'b0}};
            ms_count <= 32'd0;
        end else begin
            if (ms_tick) begin
                div_cnt  <= {DIV_W{1'b0}};
                ms_count <= ms_count + 32'd1;
            end else begin
                div_cnt <= div_cnt + {{(DIV_W-1){1'b0}}, 1'b1};
            end
        end
    end

    // ------------------------------------------------------------
    // AXI4-Lite handshake (single outstanding read + single outstanding write)
    // - Read: ignore ARADDR, always return ms_count
    // - Write: accept + respond OKAY, ignore address/data
    // ------------------------------------------------------------
    reg aw_hold, w_hold; // latch presence only (addr/data ignored)
    // 这里 addr/data 都不用存,纯"吃掉事务"
    // reg [AXI_ADDR_WIDTH-1:0] awaddr_r;
    // reg [AXI_DATA_WIDTH-1:0] wdata_r;

    assign S_AXI_AWREADY = (!aw_hold) && (!S_AXI_BVALID);
    assign S_AXI_WREADY  = (!w_hold)  && (!S_AXI_BVALID);
    assign S_AXI_ARREADY = (!S_AXI_RVALID); // 读也只允许 1 outstanding

    assign S_AXI_BRESP = 2'b00; // OKAY
    assign S_AXI_RRESP = 2'b00; // OKAY

    always @(posedge ACLK) begin
        if (!ARESETN) begin
            aw_hold    <= 1'b0;
            w_hold     <= 1'b0;
            S_AXI_BVALID <= 1'b0;

            S_AXI_RVALID <= 1'b0;
            S_AXI_RDATA  <= {AXI_DATA_WIDTH{1'b0}};
        end else begin
            // ---- write channel latch (addr/data ignored) ----
            if (S_AXI_AWREADY && S_AXI_AWVALID) begin
                aw_hold <= 1'b1;
            end
            if (S_AXI_WREADY && S_AXI_WVALID) begin
                w_hold <= 1'b1;
            end

            // issue write response when both arrived
            if (aw_hold && w_hold && !S_AXI_BVALID) begin
                aw_hold <= 1'b0;
                w_hold  <= 1'b0;
                S_AXI_BVALID <= 1'b1;
            end

            if (S_AXI_BVALID && S_AXI_BREADY) begin
                S_AXI_BVALID <= 1'b0;
            end

            // ---- read channel ----
            if (!S_AXI_RVALID && S_AXI_ARVALID && S_AXI_ARREADY) begin
                // 不管 ARADDR,直接返回毫秒计数
                S_AXI_RDATA  <= ms_count;
                S_AXI_RVALID <= 1'b1;
            end

            if (S_AXI_RVALID && S_AXI_RREADY) begin
                S_AXI_RVALID <= 1'b0;
            end
        end
    end

endmodule
