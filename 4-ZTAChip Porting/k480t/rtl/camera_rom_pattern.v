// camera_rom_pattern.v: drop-in replacement for camera_rom (../files/ram.v, the 614400-byte image ROM, ~135
// RAMB36) that generates a test pattern instead: 8 vertical colour bars (16 px wide, repeating every 128 px), moving
// by one bar per frame, with every other ~51-row band at half brightness. No block RAM, a few dozen LUTs.
//
// Same ports, parameters and timing as camera_rom: address = byte index into a 640x480 RGB555 frame (2 bytes per
// pixel), data_out registered on pclk, async active-low reset. The camera block (soc.v, camera.vhd) assembles
// {first byte, second byte} and takes the channels from [14:10], [9:5], [4:0], so the even byte is the high byte
// here (the ROM image is stored the other way round, which garbles its colours).
// Since 640 = 5 * 128, pixel_index[6:0] = x mod 128: the bars need no divider.
module camera_rom (pclk, rst_n, address, data_out);
    parameter WORD_WIDTH = 8;
    parameter RAM_DEPTH = 640*480*2;
    parameter ADDRESS_WIDTH = $clog2(RAM_DEPTH);
    input wire pclk, rst_n;
    input wire [ADDRESS_WIDTH-1:0] address;
    output wire [WORD_WIDTH-1:0] data_out;

    wire [ADDRESS_WIDTH-2:0] pix = address[ADDRESS_WIDTH-1:1];   // pixel index, row-major

    // frame counter: +1 whenever the address wraps from the last byte to 0
    reg       at_end;
    reg [2:0] frame;
    always @(posedge pclk or negedge rst_n) begin
        if (!rst_n) begin
            at_end <= 1'b0;
            frame  <= 3'd0;
        end else begin
            at_end <= (address == RAM_DEPTH - 1);
            if (at_end && address == 0)
                frame <= frame + 3'd1;
        end
    end

    // colour bars (5-bit channels in the order the camera block decodes them: [14:10], [9:5], [4:0])
    wire [2:0] bar = pix[6:4] + frame + {2'b00, at_end && address == 0};   // new frame from its first byte on
    reg  [4:0] c0, c1, c2;
    always @(*) begin
        case (bar)
            3'd0: {c0, c1, c2} = {5'd31, 5'd31, 5'd31};   // white
            3'd1: {c0, c1, c2} = {5'd31, 5'd31, 5'd0 };
            3'd2: {c0, c1, c2} = {5'd0,  5'd31, 5'd31};
            3'd3: {c0, c1, c2} = {5'd0,  5'd31, 5'd0 };
            3'd4: {c0, c1, c2} = {5'd31, 5'd0,  5'd31};
            3'd5: {c0, c1, c2} = {5'd31, 5'd0,  5'd0 };
            3'd6: {c0, c1, c2} = {5'd0,  5'd0,  5'd31};
            default: {c0, c1, c2} = {5'd0, 5'd0, 5'd0}; // black
        endcase
    end
    wire        dim = pix[15];                            // bands of 32768 px (51.2 rows)
    wire [15:0] px  = dim ? {1'b0, c0 >> 1, c1 >> 1, c2 >> 1} : {1'b0, c0, c1, c2};

    reg [WORD_WIDTH-1:0] data_out_reg;
    always @(posedge pclk or negedge rst_n) begin
        if (!rst_n)
            data_out_reg <= 0;
        else
            data_out_reg <= address[0] ? px[7:0] : px[15:8];
    end
    assign data_out = data_out_reg;
endmodule
