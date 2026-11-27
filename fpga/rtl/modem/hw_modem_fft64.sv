// One unscaled 64-point radix-2 FFT or IFFT, in natural input/output order.
// Read, multiply and write each butterfly in separate cycles for timing.
module hw_modem_fft64 (
    input wire clk, rst, inverse,
    input wire in_valid,
    output wire in_ready,
    input wire signed [15:0] in_i, in_q,
    output wire out_valid,
    input wire out_ready,
    output wire [5:0] out_index,
    output wire signed [31:0] out_i, out_q
);
    localparam [2:0] LOAD=0, READ_PAIR=1, MULTIPLY=2, WRITE_PAIR=3, READ_OUT=4, SEND=5;
    reg [2:0] state, stage;
    reg [5:0] index, base, offset;
    reg direction;
    (* ram_style="block" *) reg signed [31:0] i_mem [0:63], q_mem [0:63];
    reg [35:0] twiddles [0:31];
    initial $readmemh("hw_modem_twiddles.mem", twiddles);

    wire [5:0] half_span = 6'd1 << stage;
    wire [6:0] span = {half_span, 1'b0};
    wire [5:0] address_a = base + offset;
    wire [5:0] address_b = address_a + half_span;
    wire [4:0] twiddle_index = offset[4:0] << (5-stage);
    wire [5:0] reversed = {index[0],index[1],index[2],index[3],index[4],index[5]};
    reg signed [31:0] a_i, a_q, b_i, b_q;
    reg signed [17:0] tw_i, tw_q;
    reg signed [49:0] ii, qq, iq, qi;
    wire signed [50:0] rotated_i = ($signed({ii[49],ii}) - $signed({qq[49],qq}) + 51'sd32768) >>> 16;
    wire signed [50:0] rotated_q = ($signed({iq[49],iq}) + $signed({qi[49],qi}) + 51'sd32768) >>> 16;

    assign in_ready = state == LOAD;
    assign out_valid = state == SEND;
    assign out_index = index;
    assign out_i = a_i;
    assign out_q = a_q;

    wire loading = state == LOAD && in_valid;
    wire port_a_enable = loading || state == READ_PAIR || state == WRITE_PAIR || state == READ_OUT;
    wire port_b_enable = state == READ_PAIR || state == WRITE_PAIR;
    wire [5:0] port_a_address = state == LOAD ? reversed : state == READ_OUT ? index : address_a;
    wire signed [31:0] port_a_i = loading ? {{16{in_i[15]}},in_i} : a_i + rotated_i[31:0];
    wire signed [31:0] port_a_q = loading ? {{16{in_q[15]}},in_q} : a_q + rotated_q[31:0];

    always @(posedge clk) if (port_a_enable) begin
        if (loading || state == WRITE_PAIR) begin
            i_mem[port_a_address] <= port_a_i;
            q_mem[port_a_address] <= port_a_q;
        end
        a_i <= i_mem[port_a_address];
        a_q <= q_mem[port_a_address];
    end
    always @(posedge clk) if (port_b_enable) begin
        if (state == WRITE_PAIR) begin
            i_mem[address_b] <= a_i - rotated_i[31:0];
            q_mem[address_b] <= a_q - rotated_q[31:0];
        end
        b_i <= i_mem[address_b];
        b_q <= q_mem[address_b];
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= LOAD;
            index <= 0;
        end else case (state)
            LOAD: if (in_valid) begin
                index <= index + 1'b1;
                if (index == 0) direction <= inverse;
                if (index == 63) begin
                    stage <= 0;
                    base <= 0;
                    offset <= 0;
                    state <= READ_PAIR;
                end
            end
            READ_PAIR: begin
                tw_i <= $signed(twiddles[twiddle_index][35:18]);
                tw_q <= direction ? -$signed(twiddles[twiddle_index][17:0]) :
                                      $signed(twiddles[twiddle_index][17:0]);
                state <= MULTIPLY;
            end
            MULTIPLY: begin
                ii <= b_i * tw_i; qq <= b_q * tw_q;
                iq <= b_i * tw_q; qi <= b_q * tw_i;
                state <= WRITE_PAIR;
            end
            WRITE_PAIR: begin
                state <= READ_PAIR;
                offset <= offset + 1'b1;
                if (offset + 1'b1 == half_span) begin
                    offset <= 0;
                    base <= base + span[5:0];
                    if ({1'b0,base} + span == 64) begin
                        base <= 0;
                        stage <= stage + 1'b1;
                        if (stage == 5) state <= READ_OUT;
                    end
                end
            end
            READ_OUT: state <= SEND;
            SEND: if (out_ready) begin
                index <= index + 1'b1;
                state <= index == 63 ? LOAD : READ_OUT;
            end
            default: state <= LOAD;
        endcase
    end
endmodule
