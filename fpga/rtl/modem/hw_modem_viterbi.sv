// A terminated, hard-decision Viterbi decoder for one frame.
// For each coded pair, update two destination states at a time. Save one
// predecessor bit per state, then trace backward from the known zero state.
module hw_modem_viterbi (
    input wire clk, rst, start,
    input wire pair_valid,
    output wire pair_ready,
    input wire [1:0] pair,
    output wire bit_valid,
    output wire [11:0] bit_index,
    output wire decoded_bit
);
    import hw_modem_format::*;
    localparam [2:0] IDLE=0, GET_PAIR=1, LOOKUP=2, UPDATE=3, SAVE=4, TRACE_READ=5, TRACE_BIT=6;
    localparam [12:0] UNREACHABLE = 13'h1fff;
    reg [2:0] state;
    reg active_bank;
    reg [12:0] metric [0:1][0:63];
    reg [4:0] group_index, update_index;
    reg [12:0] even_metric, odd_metric;
    reg [1:0] distance;
    reg [11:0] step;
    reg [1:0] received;
    reg [63:0] decision_row, trace_row;
    (* ram_style = "block" *) reg [63:0] decisions [0:FEC_STEPS-1];
    reg [5:0] trace_state;
    integer i;

    // The two predecessors differ only in the oldest history bit. Their
    // expected parity pairs are complements because both masks use that bit.
    wire [1:0] mismatch = received ^ parity_pair({1'b0, group_index, 1'b0});
    wire [1:0] opposite = 2'd2 - distance;

    function automatic [12:0] add_cost(input [12:0] base, input [1:0] cost);
        add_cost = base == UNREACHABLE ? UNREACHABLE : base + {11'b0, cost};
    endfunction

    wire [12:0] low_even = add_cost(even_metric, distance);
    wire [12:0] low_odd = add_cost(odd_metric, opposite);
    // Both masks also use the newest bit, so setting it flips both parities.
    wire [12:0] high_even = add_cost(even_metric, opposite);
    wire [12:0] high_odd = add_cost(odd_metric, distance);
    wire low_from_odd = low_odd < low_even;
    wire high_from_odd = high_odd < high_even;

    assign pair_ready = state == GET_PAIR;
    assign bit_valid = state == TRACE_BIT;
    assign bit_index = step;
    assign decoded_bit = trace_state[5];

    always @(posedge clk) begin
        if (state == SAVE) decisions[step] <= decision_row;
        if (state == TRACE_READ) trace_row <= decisions[step];
    end

    // Register the lookup before scoring. After the first lookup, read the
    // next group while writing the current one into the other metric bank.
    always @(posedge clk) if (state == LOOKUP || (state == UPDATE && update_index != 31)) begin
        even_metric <= metric[active_bank][{group_index, 1'b0}];
        odd_metric <= metric[active_bank][{group_index, 1'b1}];
        distance <= {1'b0, mismatch[0]} + {1'b0, mismatch[1]};
        update_index <= group_index;
    end

    always @(posedge clk) begin
        if (rst) state <= IDLE;
        else case (state)
            IDLE: if (start) begin
                metric[0][0] <= 0;
                for (i = 1; i < 64; i = i + 1) metric[0][i] <= UNREACHABLE;
                active_bank <= 0;
                step <= 0;
                state <= GET_PAIR;
            end
            GET_PAIR: if (pair_valid) begin
                received <= pair;
                group_index <= 0;
                state <= LOOKUP;
            end
            LOOKUP: begin
                group_index <= group_index + 1'b1;
                state <= UPDATE;
            end
            UPDATE: begin
                metric[!active_bank][{1'b0, update_index}] <= low_from_odd ? low_odd : low_even;
                metric[!active_bank][{1'b1, update_index}] <= high_from_odd ? high_odd : high_even;
                decision_row[{1'b0, update_index}] <= low_from_odd;
                decision_row[{1'b1, update_index}] <= high_from_odd;
                group_index <= group_index + 1'b1;
                if (update_index == 31) state <= SAVE;
            end
            SAVE: begin
                if (step == FEC_STEPS - 1) begin
                    trace_state <= 0;
                    state <= TRACE_READ;
                end else begin
                    active_bank <= !active_bank;
                    step <= step + 1'b1;
                    state <= GET_PAIR;
                end
            end
            TRACE_READ: state <= TRACE_BIT;
            TRACE_BIT: begin
                trace_state <= {trace_state[4:0], trace_row[trace_state]};
                step <= step - 1'b1;
                state <= step == 0 ? IDLE : TRACE_READ;
            end
            default: state <= IDLE;
        endcase
    end
endmodule
