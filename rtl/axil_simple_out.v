`timescale 1ns / 1ps

module axil_simple_out #(
    parameter integer AXI_ADDR_WIDTH = 8,
    parameter integer AXI_DATA_WIDTH = 32,
    parameter integer GPIO_OUT_NUM   = 8
)(
    input  wire                      ACLK,
    input  wire                      ARESETN,

    // AXI4-Lite slave (write address)
    input  wire [AXI_ADDR_WIDTH-1:0]  S_AXI_AWADDR,
    input  wire                       S_AXI_AWVALID,
    output wire                       S_AXI_AWREADY,

    // AXI4-Lite slave (write data)
    input  wire [AXI_DATA_WIDTH-1:0]  S_AXI_WDATA,
    input  wire [(AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB, // ignored
    input  wire                       S_AXI_WVALID,
    output wire                       S_AXI_WREADY,

    // AXI4-Lite slave (write response)
    output wire [1:0]                 S_AXI_BRESP,
    output reg                        S_AXI_BVALID,
    input  wire                       S_AXI_BREADY,

    // AXI4-Lite slave (read address)
    input  wire [AXI_ADDR_WIDTH-1:0]  S_AXI_ARADDR,
    input  wire                       S_AXI_ARVALID,
    output wire                       S_AXI_ARREADY,

    // AXI4-Lite slave (read data)
    output wire [AXI_DATA_WIDTH-1:0]  S_AXI_RDATA,
    output wire [1:0]                 S_AXI_RRESP,
    output reg                        S_AXI_RVALID,
    input  wire                       S_AXI_RREADY,

    // GPIO outputs
    output wire                       gpio_out0,
    output wire                       gpio_out1,
    output wire                       gpio_out2,
    output wire                       gpio_out3,
    output wire                       gpio_out4,
    output wire                       gpio_out5,
    output wire                       gpio_out6,
    output wire                       gpio_out7
);

    reg [GPIO_OUT_NUM-1:0] gpio_out;

    assign gpio_out0 = gpio_out[0];
    assign gpio_out1 = gpio_out[1];
    assign gpio_out2 = gpio_out[2];
    assign gpio_out3 = gpio_out[3];
    assign gpio_out4 = gpio_out[4];
    assign gpio_out5 = gpio_out[5];
    assign gpio_out6 = gpio_out[6];
    assign gpio_out7 = gpio_out[7];

    // -----------------------------
    // Fixed OKAY responses
    // -----------------------------
    assign S_AXI_BRESP = 2'b00;
    assign S_AXI_RRESP = 2'b00;

    // -----------------------------
    // Address -> index mapping
    // 0,4,8,... => IO0,IO1,IO2,...
    // (ignore [1:0])
    // With AXI_ADDR_WIDTH=8: idx width = 6 => up to 64 regs addressable
    // -----------------------------
    localparam integer IDX_W = (AXI_ADDR_WIDTH >= 2) ? (AXI_ADDR_WIDTH-2) : 1;

    wire [IDX_W-1:0] aw_idx_in = S_AXI_AWADDR[AXI_ADDR_WIDTH-1:2];
    wire [IDX_W-1:0] ar_idx_in = S_AXI_ARADDR[AXI_ADDR_WIDTH-1:2];

    // -----------------------------
    // Minimal write decouple state
    // -----------------------------
    reg              aw_hold;
    reg              w_hold;
    reg [IDX_W-1:0]  aw_idx;
    reg              w_bit;     // only keep WDATA[0]

    // no write pipelining: block new write while BVALID pending
    assign S_AXI_AWREADY = ARESETN && !S_AXI_BVALID && !aw_hold;
    assign S_AXI_WREADY  = ARESETN && !S_AXI_BVALID && !w_hold;

    // no read pipelining: block new read while RVALID pending
    assign S_AXI_ARREADY = ARESETN && !S_AXI_RVALID;

    // -----------------------------
    // Read data holding (stable while RVALID=1)
    // -----------------------------
    reg r_bit;
    assign S_AXI_RDATA = {{(AXI_DATA_WIDTH-1){1'b0}}, r_bit};

    // -----------------------------
    // Sequential logic
    // -----------------------------
    always @(posedge ACLK) begin
        if (!ARESETN) begin
            gpio_out     <= {GPIO_OUT_NUM{1'b0}};
            aw_hold      <= 1'b0;
            w_hold       <= 1'b0;
            aw_idx       <= {IDX_W{1'b0}};
            w_bit        <= 1'b0;
            r_bit        <= 1'b0;
            S_AXI_BVALID <= 1'b0;
            S_AXI_RVALID <= 1'b0;
        end else begin
            // write response accepted
            if (S_AXI_BVALID && S_AXI_BREADY)
                S_AXI_BVALID <= 1'b0;

            // read data accepted
            if (S_AXI_RVALID && S_AXI_RREADY)
                S_AXI_RVALID <= 1'b0;

            // latch AW (decoupled)
            if (S_AXI_AWREADY && S_AXI_AWVALID) begin
                aw_hold <= 1'b1;
                aw_idx  <= aw_idx_in;
            end

            // latch W (decoupled)
            if (S_AXI_WREADY && S_AXI_WVALID) begin
                w_hold <= 1'b1;
                w_bit  <= S_AXI_WDATA[0];
            end

            // when both arrived, do the write and raise BVALID
            if (aw_hold && w_hold && !S_AXI_BVALID) begin
                if (aw_idx < GPIO_OUT_NUM)
                    gpio_out[aw_idx] <= w_bit; // update one bit only (cheap and clean)

                S_AXI_BVALID <= 1'b1;
                aw_hold      <= 1'b0;
                w_hold       <= 1'b0;
            end

            // read: accept AR, sample the addressed bit, raise RVALID
            if (S_AXI_ARREADY && S_AXI_ARVALID) begin
                if (ar_idx_in < GPIO_OUT_NUM)
                    r_bit <= gpio_out[ar_idx_in];
                else
                    r_bit <= 1'b0;

                S_AXI_RVALID <= 1'b1;
            end
        end
    end

    // keep lint quiet (WSTRB ignored; also lower 2 addr bits ignored by design)
    wire _unused = ^S_AXI_WSTRB ^ ^S_AXI_AWADDR[1:0] ^ ^S_AXI_ARADDR[1:0];

endmodule
