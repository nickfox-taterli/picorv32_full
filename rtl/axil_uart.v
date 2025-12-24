`timescale 1ns / 1ps

module axil_uart #(
    parameter integer AXI_ADDR_WIDTH = 8,
    parameter integer AXI_DATA_WIDTH = 32,
    parameter integer CLK_FREQ       = 100_000_000,
    parameter integer BAUD_RATE       = 115200
)(
    // AXI4-Lite clock/reset
    input  wire                      ACLK,
    input  wire                      ARESETN,   // active-low

    // AXI4-Lite write address
    input  wire [AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire                      S_AXI_AWVALID,
    output wire                      S_AXI_AWREADY,

    // AXI4-Lite write data
    input  wire [AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB, // ignored
    input  wire                      S_AXI_WVALID,
    output wire                      S_AXI_WREADY,

    // AXI4-Lite write response
    output wire [1:0]                S_AXI_BRESP,
    output reg                       S_AXI_BVALID,
    input  wire                      S_AXI_BREADY,

    // AXI4-Lite read address
    input  wire [AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire                      S_AXI_ARVALID,
    output wire                      S_AXI_ARREADY,

    // AXI4-Lite read data
    output reg  [AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0]                S_AXI_RRESP,
    output reg                       S_AXI_RVALID,
    input  wire                      S_AXI_RREADY,

    // UART
    (* X_INTERFACE_INFO = "xilinx.com:interface:uart:1.0 UART RXD" *)
    input  wire                      rxd_i,
    (* X_INTERFACE_INFO = "xilinx.com:interface:uart:1.0 UART TXD" *)
    output wire                      txd_o
);

    // ------------------------------------------------------------
    // Reset: async assert, sync deassert (active-high internal rst)
    // ------------------------------------------------------------
    reg rst_ff1, rst_ff2;
    always @(posedge ACLK) begin
        if (!ARESETN) begin
            rst_ff1 <= 1'b1;
            rst_ff2 <= 1'b1;
        end else begin
            rst_ff1 <= 1'b0;
            rst_ff2 <= rst_ff1;
        end
    end
    wire rst = rst_ff2; // active-high reset inside

    // ------------------------------------------------------------
    // Instantiate your UART core
    // ------------------------------------------------------------
    reg        uart_wr_pulse;
    reg  [7:0] uart_tx_data;
    wire       uart_tx_busy;

    reg        uart_rd_pulse;
    wire [7:0] uart_rx_data;
    wire       uart_rx_ready;

    uart #(
        .CLK_FREQ (CLK_FREQ),
        .BAUD_RATE(BAUD_RATE)
    ) u_uart (
        .clk_i     (ACLK),
        .rst_i     (rst),

        .wr_i      (uart_wr_pulse),
        .data_i    (uart_tx_data),
        .tx_busy_o (uart_tx_busy),

        .rd_i      (uart_rd_pulse),
        .data_o    (uart_rx_data),
        .rx_ready_o(uart_rx_ready),

        .rxd_i     (rxd_i),
        .txd_o     (txd_o)
    );

    // ------------------------------------------------------------
    // AXI write channel: capture AW and W, then fire uart_wr_pulse
    // ------------------------------------------------------------
    reg [AXI_ADDR_WIDTH-1:0] awaddr_hold;
    reg                      aw_hold;

    reg [7:0]                wdata_hold;
    reg                      w_hold;

    // ready when we haven't captured that channel yet,
    // and we are not holding an outstanding write response.
    assign S_AXI_AWREADY = (!rst) && (!aw_hold) && (!S_AXI_BVALID);
    assign S_AXI_WREADY  = (!rst) && (!w_hold)  && (!S_AXI_BVALID);

    wire aw_hs = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_hs  = S_AXI_WVALID  && S_AXI_WREADY;

    assign S_AXI_BRESP = 2'b00; // OKAY

    // ------------------------------------------------------------
    // AXI read channel: accept AR when no pending RVALID, return snapshot
    // ------------------------------------------------------------
    assign S_AXI_ARREADY = (!rst) && (!S_AXI_RVALID);
    wire ar_hs = S_AXI_ARVALID && S_AXI_ARREADY;

    assign S_AXI_RRESP = 2'b00; // OKAY

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always @(posedge ACLK) begin
        if (rst) begin
            awaddr_hold   <= {AXI_ADDR_WIDTH{1'b0}};
            aw_hold       <= 1'b0;
            wdata_hold    <= 8'h00;
            w_hold        <= 1'b0;

            S_AXI_BVALID  <= 1'b0;

            S_AXI_RDATA   <= {AXI_DATA_WIDTH{1'b0}};
            S_AXI_RVALID  <= 1'b0;

            uart_wr_pulse <= 1'b0;
            uart_tx_data  <= 8'h00;

            uart_rd_pulse <= 1'b0;
        end else begin
            // default pulses low
            uart_wr_pulse <= 1'b0;
            uart_rd_pulse <= 1'b0;

            // -------------------------
            // Capture AW
            // -------------------------
            if (aw_hs) begin
                awaddr_hold <= S_AXI_AWADDR; // address ignored logically, but captured
                aw_hold     <= 1'b1;
            end

            // -------------------------
            // Capture W
            // -------------------------
            if (w_hs) begin
                wdata_hold <= S_AXI_WDATA[7:0];
                w_hold     <= 1'b1;
            end

            // -------------------------
            // When both captured and TX not busy, start send and raise BVALID
            // (This is where we "backpressure" writes: if busy, we just wait.)
            // -------------------------
            if (aw_hold && w_hold && !uart_tx_busy && !S_AXI_BVALID) begin
                uart_tx_data  <= wdata_hold;
                uart_wr_pulse <= 1'b1;     // 1-cycle pulse
                S_AXI_BVALID  <= 1'b1;

                // consume captured write transaction
                aw_hold <= 1'b0;
                w_hold  <= 1'b0;
            end

            // -------------------------
            // Write response handshake
            // -------------------------
            if (S_AXI_BVALID && S_AXI_BREADY) begin
                S_AXI_BVALID <= 1'b0;
            end

            // -------------------------
            // Read address handshake -> snapshot data + valid flag into RDATA, raise RVALID
            // bit9: 0 = valid, 1 = invalid
            // After a read that found data valid, pulse uart_rd_pulse to consume.
            // -------------------------
            if (ar_hs) begin
                // Compose RDATA (others are 0)
                S_AXI_RDATA <= {AXI_DATA_WIDTH{1'b0}};
                S_AXI_RDATA[7:0] <= uart_rx_ready ? uart_rx_data : 8'h00;
                S_AXI_RDATA[9]   <= uart_rx_ready ? 1'b0 : 1'b1;

                S_AXI_RVALID <= 1'b1;

                // "read consumes": only ack UART when data was valid
                if (uart_rx_ready) begin
                    uart_rd_pulse <= 1'b1;
                end
            end

            // -------------------------
            // Read data handshake
            // -------------------------
            if (S_AXI_RVALID && S_AXI_RREADY) begin
                S_AXI_RVALID <= 1'b0;
            end
        end
    end

endmodule
