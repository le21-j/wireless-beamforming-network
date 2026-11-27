package hw_modem_format;
    localparam PAYLOAD_BYTES = 256, FRAME_BYTES = 260, FEC_STEPS = 2086;
    localparam SYMBOLS = 90, SAMPLES_PER_SYMBOL = 80, FRAME_SAMPLES = 7200;
    localparam signed [15:0] LEVEL = 16'sd512;
    localparam [63:0] TRAINING_SIGNS = 64'hd9ac793b2c5e760d;

    function automatic [31:0] crc_byte(input [31:0] crc, input [7:0] data);
        reg [31:0] next_crc;
        integer bit_index;
        begin
            next_crc = crc ^ {24'b0, data};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                next_crc = (next_crc >> 1) ^ (next_crc[0] ? 32'hedb88320 : 32'b0);
            crc_byte = next_crc;
        end
    endfunction

    function automatic [1:0] parity_pair(input [6:0] history);
        parity_pair = {^(history & 7'o171), ^(history & 7'o133)};
    endfunction

    function automatic active_bin(input [5:0] bin);
        active_bin = (bin >= 1 && bin <= 26) || bin >= 38;
    endfunction

    function automatic pilot_bin(input [5:0] bin);
        pilot_bin = bin == 45 || bin == 58 || bin == 6 || bin == 19;
    endfunction

    // Walk the negative data bins first, then the positive ones.
    function automatic [5:0] data_index(input [5:0] bin);
        integer k, offset;
        begin
            k = $signed(bin);
            offset = k + 26;
            if (k > -19) offset = offset - 1;
            if (k > -6) offset = offset - 1;
            if (k > 0) offset = offset - 1;
            if (k > 6) offset = offset - 1;
            if (k > 19) offset = offset - 1;
            data_index = offset[5:0];
        end
    endfunction
endpackage
