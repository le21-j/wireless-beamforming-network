// Accept 256 payload bytes and emit one 7,200-sample waveform.
// The IFFT pauses between symbols. Stage the waveform before DAC playback.
module hw_modem_tx (
    input wire clk, rst,
    input wire byte_valid,
    output wire byte_ready,
    input wire [7:0] in_byte,
    output wire sample_valid,
    input wire sample_ready,
    output wire signed [15:0] out_i, out_q,
    output wire sample_last
);
    import hw_modem_format::*;
    localparam [2:0] LOAD=0, CODE_SEND=1, CODE_GET=2, MAP=3, COLLECT=4, SEND=5;
    reg [2:0] state;
    reg [7:0] byte_index;
    reg [7:0] payload [0:PAYLOAD_BYTES-1];
    reg [31:0] crc;
    reg [11:0] step;
    reg [4:0] pair_index;
    reg [47:0] coded;
    reg [6:0] symbol_index, sample_index;
    reg [5:0] bin;
    reg signed [15:0] time_i [0:63], time_q [0:63];
    wire encoder_ready, pair_valid, fft_ready, fft_valid;
    wire [1:0] pair;
    wire [5:0] fft_index;
    wire signed [31:0] fft_i, fft_q;

    // Input order is payload MSB first, complemented CRC MSB first, then tail.
    wire encoder_bit = step < PAYLOAD_BYTES*8 ? payload[step[10:3]][3'd7-step[2:0]] :
                       step < FRAME_BYTES*8 && !crc[31-step[4:0]];
    wire encoder_valid = state == CODE_SEND && step < FEC_STEPS;
    hw_modem_conv encoder (
        .clk(clk), .rst(rst),
        .in_valid(encoder_valid), .in_bit(encoder_bit),
        .in_ready(encoder_ready), .out_valid(pair_valid), .out_pair(pair),
        .out_ready(state == CODE_GET)
    );

    wire training = symbol_index < 3;
    wire occupied = active_bin(bin) && (symbol_index != 0 || bin[1:0] == 0);
    wire negative = training ? TRAINING_SIGNS[bin] : !pilot_bin(bin) && coded[data_index(bin)];
    wire signed [15:0] mapped_i = !occupied ? 16'sd0 : negative ? -LEVEL : LEVEL;
    hw_modem_fft64 transform (
        .clk(clk), .rst(rst), .inverse(1'b1),
        .in_valid(state == MAP), .in_ready(fft_ready), .in_i(mapped_i), .in_q(16'sd0),
        .out_valid(fft_valid), .out_ready(state == COLLECT),
        .out_index(fft_index), .out_i(fft_i), .out_q(fft_q)
    );

    // Send the last 16 transform samples first to form the cyclic prefix.
    wire [5:0] time_index = sample_index[5:0] - 6'd16;
    assign byte_ready = state == LOAD;
    assign sample_valid = state == SEND;
    assign sample_last = sample_valid && symbol_index == SYMBOLS-1 && sample_index == 79;
    assign out_i = time_i[time_index];
    assign out_q = time_q[time_index];

    always @(posedge clk) begin
        if (rst) begin
            state <= LOAD;
            byte_index <= 0;
            crc <= 32'hffffffff;
        end else case (state)
            LOAD: if (byte_valid) begin
                payload[byte_index] <= in_byte;
                crc <= crc_byte(crc, in_byte);
                byte_index <= byte_index + 1'b1;
                if (byte_index == PAYLOAD_BYTES-1) begin
                    step <= 0;
                    symbol_index <= 0;
                    bin <= 0;
                    state <= MAP;
                end
            end
            CODE_SEND: begin
                // The last symbol starts with zeros in the four mapper pad bits.
                if (step == FEC_STEPS) state <= MAP;
                else if (encoder_ready) state <= CODE_GET;
            end
            CODE_GET: if (pair_valid) begin
                coded[2*pair_index +: 2] <= {pair[0],pair[1]};
                step <= step + 1'b1;
                pair_index <= pair_index + 1'b1;
                state <= pair_index == 23 ? MAP : CODE_SEND;
            end
            MAP: if (fft_ready) begin
                bin <= bin + 1'b1;
                if (bin == 63) state <= COLLECT;
            end
            COLLECT: if (fft_valid) begin
                // At most 52 bins at magnitude 512 fit in signed 16-bit I/Q.
                time_i[fft_index] <= fft_i[15:0];
                time_q[fft_index] <= fft_q[15:0];
                if (fft_index == 63) begin
                    sample_index <= 0;
                    state <= SEND;
                end
            end
            SEND: if (sample_ready) begin
                sample_index <= sample_index + 1'b1;
                if (sample_index == 79) begin
                    symbol_index <= symbol_index + 1'b1;
                    coded <= 0;
                    pair_index <= 0;
                    if (sample_last) begin
                        crc <= 32'hffffffff;
                        state <= LOAD;
                    end else state <= symbol_index < 2 ? MAP : CODE_SEND;
                end
            end
            default: state <= LOAD;
        endcase
    end
endmodule
