// Decode a known-start, frequency-corrected capture of 7,200 samples.
// The source must respect sample_ready. Publish bytes only after CRC succeeds.
module hw_modem_rx (
    input wire clk, rst,
    input wire sample_valid,
    output wire sample_ready,
    input wire signed [15:0] in_i, in_q,
    output wire byte_valid,
    input wire byte_ready,
    output wire [7:0] out_byte,
    output wire byte_last,
    output wire result_valid,
    input wire result_ready,
    output reg crc_ok
);
    import hw_modem_format::*;
    localparam [2:0] CAPTURE=0, BINS=1, PAIRS=2, TRACE=3, VERIFY=4, CHECK=5, DELIVER=6, RESULT=7;
    reg [2:0] state;
    reg [6:0] sample_index, symbol_index;
    reg [4:0] pair_index;
    reg [11:0] step;
    reg [47:0] coded;
    reg signed [32:0] channel_i [0:63], channel_q [0:63];
    reg signed [64:0] product_i, product_q;
    reg [5:0] product_bin;
    reg product_valid;
    reg [7:0] frame [0:FRAME_BYTES-1];
    reg [7:0] trace_byte;
    reg [8:0] byte_index;
    reg [31:0] crc;

    wire fft_ready, fft_valid;
    wire [5:0] fft_index;
    wire signed [31:0] fft_i, fft_q;
    wire skip_sample = symbol_index == 0 || sample_index < 16;
    assign sample_ready = state == CAPTURE && (skip_sample || fft_ready);
    hw_modem_fft64 transform (
        .clk(clk), .rst(rst), .inverse(1'b0),
        .in_valid(state == CAPTURE && sample_valid && !skip_sample), .in_ready(fft_ready),
        .in_i(in_i), .in_q(in_q), .out_valid(fft_valid), .out_ready(state == BINS),
        .out_index(fft_index), .out_i(fft_i), .out_q(fft_q)
    );

    wire pair_ready, trace_valid, decoded_bit;
    wire [11:0] bit_index;
    wire start = sample_valid && sample_ready && symbol_index == 0 && sample_index == 0;
    hw_modem_viterbi decoder (
        .clk(clk), .rst(rst), .start(start), .pair_valid(state == PAIRS), .pair_ready(pair_ready),
        .pair({coded[2*pair_index],coded[2*pair_index+1]}),
        .bit_valid(trace_valid), .bit_index(bit_index), .decoded_bit(decoded_bit)
    );

    wire signed [65:0] dot = {product_i[64],product_i} + {product_q[64],product_q};
    wire [7:0] reconstructed = {decoded_bit,trace_byte[7:1]};
    wire valid_crc = ~crc == {frame[256],frame[257],frame[258],frame[259]};
    assign byte_valid = state == DELIVER;
    assign byte_last = byte_valid && byte_index == PAYLOAD_BYTES-1;
    assign out_byte = frame[byte_index];
    assign result_valid = state == RESULT;

    always @(posedge clk) begin
        if (rst) begin
            state <= CAPTURE;
            sample_index <= 0;
            symbol_index <= 0;
            step <= 0;
            product_valid <= 0;
            crc_ok <= 0;
        end else case (state)
            CAPTURE: if (sample_valid && sample_ready) begin
                sample_index <= sample_index + 1'b1;
                if (sample_index == 79) begin
                    sample_index <= 0;
                    product_valid <= 0;
                    if (symbol_index == 0) symbol_index <= 1;
                    else state <= BINS;
                end
            end
            BINS: if (symbol_index <= 2) begin
                if (fft_valid) begin
                    // Both training symbols use the same signs. Keeping the sum
                    // doubles the decision magnitude and leaves its sign intact.
                    channel_i[fft_index] <= symbol_index == 1 ? $signed(fft_i) : channel_i[fft_index] + fft_i;
                    channel_q[fft_index] <= symbol_index == 1 ? $signed(fft_q) : channel_q[fft_index] + fft_q;
                    if (fft_index == 63) begin
                        symbol_index <= symbol_index + 1'b1;
                        state <= CAPTURE;
                    end
                end
            end else begin
                // Multiply by the conjugate channel. The known training sign
                // restores the BPSK sign without a complex division.
                product_valid <= fft_valid;
                if (fft_valid) begin
                    product_bin <= fft_index;
                    product_i <= fft_i * channel_i[fft_index];
                    product_q <= fft_q * channel_q[fft_index];
                end
                if (product_valid) begin
                    if (active_bin(product_bin) && !pilot_bin(product_bin))
                        coded[data_index(product_bin)] <= dot[65] ^ TRAINING_SIGNS[product_bin];
                    if (product_bin == 63) begin
                        pair_index <= 0;
                        state <= PAIRS;
                    end
                end
            end
            PAIRS: if (pair_ready) begin
                step <= step + 1'b1;
                pair_index <= pair_index + 1'b1;
                if (step == FEC_STEPS-1) state <= TRACE;
                else if (pair_index == 23) begin
                    symbol_index <= symbol_index + 1'b1;
                    state <= CAPTURE;
                end
            end
            TRACE: if (trace_valid && bit_index < FRAME_BYTES*8) begin
                trace_byte <= reconstructed;
                if (bit_index[2:0] == 0) frame[bit_index[11:3]] <= reconstructed;
                if (bit_index == 0) begin
                    crc <= 32'hffffffff;
                    byte_index <= 0;
                    state <= VERIFY;
                end
            end
            VERIFY: begin
                crc <= crc_byte(crc, frame[byte_index]);
                byte_index <= byte_index + 1'b1;
                if (byte_index == PAYLOAD_BYTES-1) state <= CHECK;
            end
            CHECK: begin
                byte_index <= 0;
                crc_ok <= valid_crc;
                state <= valid_crc ? DELIVER : RESULT;
            end
            DELIVER: if (byte_ready) begin
                byte_index <= byte_index + 1'b1;
                if (byte_last) state <= RESULT;
            end
            RESULT: if (result_ready) begin
                sample_index <= 0;
                symbol_index <= 0;
                step <= 0;
                state <= CAPTURE;
            end
            default: state <= CAPTURE;
        endcase
    end
endmodule
