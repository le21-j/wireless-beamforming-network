// One input bit produces a pair in {171, 133} order with the newest bit
// at the top of the history register. Six zero inputs return it to zero.
module hw_modem_conv (
    input wire clk, rst,
    input wire in_valid, in_bit,
    output wire in_ready,
    output wire out_valid,
    output wire [1:0] out_pair,
    input wire out_ready
);
    `ifdef CAPSTONE_AMD_CONV
    wire [7:0] ip_pair;
    hw_modem_amd_conv encoder (
        .aclk(clk), .aresetn(!rst),
        .s_axis_data_tdata({7'b0, in_bit}), .s_axis_data_tvalid(in_valid),
        .s_axis_data_tready(in_ready), .m_axis_data_tdata(ip_pair),
        .m_axis_data_tvalid(out_valid), .m_axis_data_tready(out_ready)
    );
    // The IP puts generator 0 in bit 0. Our pair puts it in bit 1.
    assign out_pair = {ip_pair[0], ip_pair[1]};
    `else
    import hw_modem_format::*;
    reg [5:0] history;
    reg valid;
    reg [1:0] pair;
    assign in_ready = !valid || out_ready;
    assign out_valid = valid;
    assign out_pair = pair;

    always @(posedge clk) begin
        if (rst) begin
            history <= 0;
            valid <= 0;
        end else if (in_ready) begin
            valid <= in_valid;
            if (in_valid) begin
                pair <= parity_pair({in_bit, history});
                history <= {in_bit, history[5:1]};
            end
        end
    end
    `endif
endmodule
