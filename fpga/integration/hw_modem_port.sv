// ARM packet/IQ port. I and Q occupy the low and high 16 bits, as in Pluto DMA.
// Each successful data access transfers one item. Poll STATUS before accessing
// a data port. Unavailable items return SLVERR without advancing the codec.
module hw_modem_port (
    input wire aclk, aresetn,
    input wire [7:0] s_axi_lite_awaddr, input wire s_axi_lite_awvalid, output wire s_axi_lite_awready,
    input wire [31:0] s_axi_lite_wdata, input wire [3:0] s_axi_lite_wstrb,
    input wire s_axi_lite_wvalid, output wire s_axi_lite_wready,
    output reg [1:0] s_axi_lite_bresp, output reg s_axi_lite_bvalid, input wire s_axi_lite_bready,
    input wire [7:0] s_axi_lite_araddr, input wire s_axi_lite_arvalid, output wire s_axi_lite_arready,
    output reg [31:0] s_axi_lite_rdata, output reg [1:0] s_axi_lite_rresp,
    output reg s_axi_lite_rvalid, input wire s_axi_lite_rready
);
    localparam ID=0, RESET=4, STATUS=8, TX_BYTE=12, TX_IQ=16, RX_IQ=20, RX_BYTE=24;
    reg have_addr, have_data, hold_reset;
    reg [7:0] addr;
    reg [31:0] data;
    reg [3:0] strobes;
    assign s_axi_lite_awready = !have_addr && !s_axi_lite_bvalid;
    assign s_axi_lite_wready = !have_data && !s_axi_lite_bvalid;
    assign s_axi_lite_arready = !s_axi_lite_rvalid;
    wire write_fire = have_addr && have_data;
    wire read_fire = s_axi_lite_arready && s_axi_lite_arvalid;
    wire rst = !aresetn || hold_reset;
    wire push = write_fire && strobes==15 && !rst;
    wire pop = read_fire && !rst;
    wire tx_in, tx_out, rx_in, rx_out, result, crc;
    wire signed [15:0] i, q;
    wire [7:0] octet;
    hw_modem_tx tx (.clk(aclk), .rst(rst), .byte_valid(push && addr==TX_BYTE),
        .byte_ready(tx_in), .in_byte(data[7:0]), .sample_valid(tx_out),
        .sample_ready(pop && s_axi_lite_araddr==TX_IQ), .out_i(i), .out_q(q), .sample_last());
    hw_modem_rx rx (.clk(aclk), .rst(rst), .sample_valid(push && addr==RX_IQ),
        .sample_ready(rx_in), .in_i(data[15:0]), .in_q(data[31:16]),
        .byte_valid(rx_out), .byte_ready(pop && s_axi_lite_araddr==RX_BYTE),
        .out_byte(octet), .byte_last(), .result_valid(result), .result_ready(1'b0), .crc_ok(crc));
    always @(posedge aclk) begin
        if (!aresetn) begin
            have_addr<=0; have_data<=0; hold_reset<=1;
            s_axi_lite_bvalid<=0; s_axi_lite_rvalid<=0;
            s_axi_lite_bresp<=0; s_axi_lite_rresp<=0; s_axi_lite_rdata<=0;
        end else begin
            if (s_axi_lite_awvalid && s_axi_lite_awready) begin addr<=s_axi_lite_awaddr; have_addr<=1; end
            if (s_axi_lite_wvalid && s_axi_lite_wready) begin
                data<=s_axi_lite_wdata; strobes<=s_axi_lite_wstrb; have_data<=1;
            end
            if (s_axi_lite_bready) s_axi_lite_bvalid<=0;
            if (write_fire) begin
                have_addr<=0; have_data<=0; s_axi_lite_bvalid<=1; s_axi_lite_bresp<=0;
                if (addr==RESET && strobes==15 && data<=1) hold_reset<=data[0];
                else if (!(push && ((addr==TX_BYTE && tx_in) || (addr==RX_IQ && rx_in))))
                    s_axi_lite_bresp<=2;
            end
            if (s_axi_lite_rready) s_axi_lite_rvalid<=0;
            if (read_fire) begin
                s_axi_lite_rvalid<=1; s_axi_lite_rresp<=0; s_axi_lite_rdata<=0;
                case (s_axi_lite_araddr)
                    ID: s_axi_lite_rdata<=32'h4d315246; // M1RF
                    RESET: s_axi_lite_rdata<=hold_reset;
                    STATUS: s_axi_lite_rdata<=hold_reset ? 0 : {26'd0,crc,result,rx_out,rx_in,tx_out,tx_in};
                    TX_IQ: if (pop && tx_out) s_axi_lite_rdata<={q,i}; else s_axi_lite_rresp<=2;
                    RX_BYTE: if (pop && rx_out) s_axi_lite_rdata<=octet; else s_axi_lite_rresp<=2;
                    default: s_axi_lite_rresp<=2;
                endcase
            end
        end
    end
endmodule
