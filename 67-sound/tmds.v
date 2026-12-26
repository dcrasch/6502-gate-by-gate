// Chapter 67: the TMDS channel encoder. Chapter 5's encoder turned an
// 8-bit color into ten bits. A true HDMI signal also needs three other
// kinds of character, so this file extends it with a mode:
//
//   0  control: two control bits become one of four special 10-bit codes
//   1  video: eight bits of color become ten bits, balanced over time
//   2  video guard band: the fixed code that precedes the picture
//   3  data island: four bits become ten using TERC4
//   4  data island guard band: fixed on channels 1 and 2; on channel 0,
//      one of the four TERC4 codes chosen by the syncs
//
// CN is the channel number: 0 is blue (and carries the syncs), 1 is
// green, and 2 is red. The video path is chapter 5's algorithm unchanged;
// the guard bands and TERC4 table are from HDMI 1.4 sections 5.2 and 5.4.
module tmds_channel #(
    parameter CN = 0
) (
    input  wire       clk,               // the pixel clock
    input  wire [7:0] video_data,        // one color of the pixel
    input  wire [3:0] data_island_data,  // four TERC4 bits
    input  wire [1:0] control_data,      // two control bits
    input  wire [2:0] mode,
    output reg  [9:0] code = 0           // the ten bits to send, bit 0 first
);
    // -----------------------------------------------------------------
    // Video: chapter 5's algorithm, kept exact.
    // -----------------------------------------------------------------

    // Step 1: make the signal change as seldom as possible.
    wire [3:0] ones;
    assign ones = video_data[0] + video_data[1] + video_data[2] + video_data[3]
                + video_data[4] + video_data[5] + video_data[6] + video_data[7];

    wire use_xnor;
    assign use_xnor = (ones > 4) | ((ones == 4) & ~video_data[0]);

    wire [8:0] chained;
    assign chained[0] = video_data[0];
    assign chained[1] = chained[0] ^ video_data[1] ^ use_xnor;
    assign chained[2] = chained[1] ^ video_data[2] ^ use_xnor;
    assign chained[3] = chained[2] ^ video_data[3] ^ use_xnor;
    assign chained[4] = chained[3] ^ video_data[4] ^ use_xnor;
    assign chained[5] = chained[4] ^ video_data[5] ^ use_xnor;
    assign chained[6] = chained[5] ^ video_data[6] ^ use_xnor;
    assign chained[7] = chained[6] ^ video_data[7] ^ use_xnor;
    assign chained[8] = ~use_xnor;

    // Step 2: send as many 1s as 0s, over time.
    wire [3:0] chained_ones;
    assign chained_ones = chained[0] + chained[1] + chained[2] + chained[3]
                        + chained[4] + chained[5] + chained[6] + chained[7];

    wire signed [4:0] excess;
    assign excess = {1'b0, chained_ones, 1'b0} - 5'sd8;

    reg signed [4:0] balance = 0;

    wire invert;
    assign invert = ((balance == 0) | (excess == 0)) ? ~chained[8]
                                                     : ((balance > 0) == (excess > 0));

    wire signed [4:0] sent;
    assign sent = (invert ? -excess : excess)
                + (invert     ? 5'sd1 : -5'sd1)
                + (chained[8] ? 5'sd1 : -5'sd1);

    // -----------------------------------------------------------------
    // The other character kinds.
    // -----------------------------------------------------------------

    reg [9:0] control_code;
    always @(*) begin
        case (control_data)
            2'b00: control_code = 10'b1101010100;
            2'b01: control_code = 10'b0010101011;
            2'b10: control_code = 10'b0101010100;
            2'b11: control_code = 10'b1010101011;
        endcase
    end

    reg [9:0] terc4_code;
    always @(*) begin
        case (data_island_data)
            4'b0000: terc4_code = 10'b1010011100;
            4'b0001: terc4_code = 10'b1001100011;
            4'b0010: terc4_code = 10'b1011100100;
            4'b0011: terc4_code = 10'b1011100010;
            4'b0100: terc4_code = 10'b0101110001;
            4'b0101: terc4_code = 10'b0100011110;
            4'b0110: terc4_code = 10'b0110001110;
            4'b0111: terc4_code = 10'b0100111100;
            4'b1000: terc4_code = 10'b1011001100;
            4'b1001: terc4_code = 10'b0100111001;
            4'b1010: terc4_code = 10'b0110011100;
            4'b1011: terc4_code = 10'b1011000110;
            4'b1100: terc4_code = 10'b1010001110;
            4'b1101: terc4_code = 10'b1001110001;
            4'b1110: terc4_code = 10'b0101100011;
            4'b1111: terc4_code = 10'b1011000011;
        endcase
    end

    wire [9:0] video_guard_code;
    assign video_guard_code = (CN == 0 || CN == 2) ? 10'b1011001100
                                                   : 10'b0100110011;

    wire [9:0] data_guard_code;
    assign data_guard_code = (CN == 1 || CN == 2) ? 10'b0100110011 :
                             (control_data == 2'b00) ? 10'b1010001110 :
                             (control_data == 2'b01) ? 10'b1001110001 :
                             (control_data == 2'b10) ? 10'b0101100011 :
                                                       10'b1011000011;

    always @(posedge clk) begin
        case (mode)
            3'd0: begin
                code    <= control_code;
                balance <= 0;
            end
            3'd1: begin
                code    <= {invert, chained[8], invert ? ~chained[7:0] : chained[7:0]};
                balance <= balance + sent;
            end
            3'd2: begin
                code    <= video_guard_code;
                balance <= 0;
            end
            3'd3: begin
                code    <= terc4_code;
                balance <= 0;
            end
            3'd4: begin
                code    <= data_guard_code;
                balance <= 0;
            end
            default: begin
                code    <= control_code;
                balance <= 0;
            end
        endcase
    end
endmodule
