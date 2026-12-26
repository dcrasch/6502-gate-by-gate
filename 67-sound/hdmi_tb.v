// Chapter 67, test bench for hdmi.v: the whole HDMI stream, decoded back
// the way a monitor would. It covers every pixel of two 640 x 480 frames:
// the video bytes are decoded from TMDS and compared with the test pattern,
// control periods, preambles and guard bands are checked, and each data
// island packet is reassembled from TERC4 symbols. The bench checks every
// BCH parity byte, every InfoFrame byte, N and CTS in the clock packets, and
// recovers the audio samples in order, checking their IEC 60958 parity and
// channel status bits.
`timescale 1ns/1ns
module hdmi_tb;
    localparam [23:0] GCP_HEADER        = 24'h000003;
    localparam [55:0] GCP_SUB           = 56'h00000000000010;
    localparam [23:0] AVI_HEADER        = 24'h0D0282;
    localparam [55:0] AVI_SUB0          = 56'h000001881812BC;
    localparam [23:0] AUDIO_INFO_HEADER = 24'h0A0184;
    localparam [55:0] AUDIO_INFO_SUB0   = 56'h00000000000170;
    localparam [23:0] SPD_HEADER        = 24'h190183;
    localparam [55:0] SPD_SUB0          = 56'h00003230353616;
    localparam [55:0] SPD_SUB1          = 56'h4F2072754F0000;
    localparam [55:0] SPD_SUB2          = 56'h32303536206E77;
    localparam [55:0] SPD_SUB3          = 56'h00000900000000;
    localparam [23:0] ACR_HEADER        = 24'h000001;

    reg clk = 0;
    always #20 clk = ~clk;       // 25.2 MHz is one tick every 40 ns

    wire [9:0] x;
    wire [9:0] y;
    wire hsync, vsync, visible;

    raster scan (
        .clk     (clk),
        .x       (x),
        .y       (y),
        .hsync   (hsync),
        .vsync   (vsync),
        .visible (visible)
    );

    // A picture whose three bytes are easy to predict, the same at a given
    // place in every frame.
    wire [7:0] red   = x[7:0] ^ y[7:0];
    wire [7:0] green = x[7:0] + y[7:0];
    wire [7:0] blue  = x[7:0] - y[7:0];

    // A 48 kHz sample tick, with a sample sequence 0100, 0101, 0102...
    reg [15:0] audio_sample = 16'h0100;
    reg        audio_tick = 0;
    reg [9:0]  sample_div = 0;
    reg [31:0] audio_index = 0;
    always @(negedge clk) begin
        if (sample_div == 10'd524) begin
            sample_div   <= 10'd0;
            audio_tick   <= 1'b1;
            audio_sample <= 16'h0100 + audio_index[15:0];
            audio_index  <= audio_index + 1;
        end else begin
            sample_div <= sample_div + 10'd1;
            audio_tick <= 1'b0;
        end
    end

    wire [9:0] blue_code, green_code, red_code;

    hdmi dut (
        .clk          (clk),
        .x            (x),
        .y            (y),
        .visible      (visible),
        .hsync        (hsync),
        .vsync        (vsync),
        .red          (red),
        .green        (green),
        .blue         (blue),
        .audio_sample (audio_sample),
        .audio_tick   (audio_tick),
        .red_code     (red_code),
        .green_code   (green_code),
        .blue_code    (blue_code)
    );

    // The coordinate and syncs of the pixel whose code is at the outputs:
    // they are the old raster values at each rising edge.
    reg [9:0] ex = 0, ey = 0;
    reg       ehs = 1, evs = 1, evis = 0;
    always @(posedge clk) begin
        ex   <= x;
        ey   <= y;
        ehs  <= hsync;
        evs  <= vsync;
        evis <= visible;
    end

    function [7:0] exp_red;
        input [9:0] px, py;
        begin exp_red = px[7:0] ^ py[7:0]; end
    endfunction
    function [7:0] exp_green;
        input [9:0] px, py;
        begin exp_green = px[7:0] + py[7:0]; end
    endfunction
    function [7:0] exp_blue;
        input [9:0] px, py;
        begin exp_blue = px[7:0] - py[7:0]; end
    endfunction

    // Independent tables and decoders for the test bench. They do not call
    // any function of the circuit.
    function [7:0] decode_tmds;
        input [9:0] code;
        reg [7:0] plain;
        reg [7:0] d;
        integer k;
        begin
            plain = code[9] ? ~code[7:0] : code[7:0];
            d[0] = plain[0];
            for (k = 1; k < 8; k = k + 1)
                d[k] = code[8] ? (plain[k] ^ plain[k - 1])
                               : ~(plain[k] ^ plain[k - 1]);
            decode_tmds = d;
        end
    endfunction

    function [9:0] control_code;
        input [1:0] bits;
        begin
            case (bits)
                2'b00: control_code = 10'b1101010100;
                2'b01: control_code = 10'b0010101011;
                2'b10: control_code = 10'b0101010100;
                2'b11: control_code = 10'b1010101011;
            endcase
        end
    endfunction

    function [3:0] decode_terc4;
        input [9:0] code;
        begin
            case (code)
                10'b1010011100: decode_terc4 = 4'h0;
                10'b1001100011: decode_terc4 = 4'h1;
                10'b1011100100: decode_terc4 = 4'h2;
                10'b1011100010: decode_terc4 = 4'h3;
                10'b0101110001: decode_terc4 = 4'h4;
                10'b0100011110: decode_terc4 = 4'h5;
                10'b0110001110: decode_terc4 = 4'h6;
                10'b0100111100: decode_terc4 = 4'h7;
                10'b1011001100: decode_terc4 = 4'h8;
                10'b0100111001: decode_terc4 = 4'h9;
                10'b0110011100: decode_terc4 = 4'hA;
                10'b1011000110: decode_terc4 = 4'hB;
                10'b1010001110: decode_terc4 = 4'hC;
                10'b1001110001: decode_terc4 = 4'hD;
                10'b0101100011: decode_terc4 = 4'hE;
                10'b1011000011: decode_terc4 = 4'hF;
                default: decode_terc4 = 4'hx;
            endcase
        end
    endfunction

    function [7:0] bch24;
        input [23:0] d;
        integer i;
        reg [7:0] e;
        begin
            e = 0;
            for (i = 0; i < 24; i = i + 1)
                e = (e >> 1) ^ ((e[0] ^ d[i]) ? 8'h83 : 8'h00);
            bch24 = e;
        end
    endfunction

    function [7:0] bch56;
        input [55:0] d;
        integer i;
        reg [7:0] e;
        begin
            e = 0;
            for (i = 0; i < 56; i = i + 1)
                e = (e >> 1) ^ ((e[0] ^ d[i]) ? 8'h83 : 8'h00);
            bch56 = e;
        end
    endfunction

    function exp_c_left;
        input integer frame;
        begin
            exp_c_left = (frame == 2) || (frame == 20) ||
                         (frame == 25) || (frame == 33);
        end
    endfunction

    function exp_c_right;
        input integer frame;
        begin
            exp_c_right = (frame == 2) || (frame == 21) ||
                          (frame == 25) || (frame == 33);
        end
    endfunction

    integer errors = 0;
    task note_error;
        input [8*80-1:0] message;
        begin
            if (errors < 25) $display("wrong at x=%0d y=%0d: %0s", ex, ey, message);
            errors = errors + 1;
        end
    endtask

    // Packet accumulators, filled a character at a time during a slot.
    reg [31:0] hdr_acc;
    reg [63:0] sub_acc0, sub_acc1, sub_acc2, sub_acc3;
    integer iec_frame = 0;
    reg [15:0] next_sample = 16'h0100;
    integer decoded_samples = 0;
    integer audio_packets = 0;
    integer acr_packets = 0;
    integer gcp_packets = 0;
    integer avi_packets = 0;
    integer aif_packets = 0;
    integer spd_packets = 0;
    integer null_packets = 0;
    integer total_packets = 0;
    integer frames_seen = 0;
    reg finished = 0;

    task check_packet;
        begin
            total_packets = total_packets + 1;

            // Every packet has 24 header bits and a byte of parity at
            // 31:24; four subpackets, each 56 bits and a parity byte.
            if (hdr_acc[31:24] !== bch24(hdr_acc[23:0]))
                note_error("header BCH parity is wrong");
            if (sub_acc0[63:56] !== bch56(sub_acc0[55:0])) note_error("subpacket 0 parity is wrong");
            if (sub_acc1[63:56] !== bch56(sub_acc1[55:0])) note_error("subpacket 1 parity is wrong");
            if (sub_acc2[63:56] !== bch56(sub_acc2[55:0])) note_error("subpacket 2 parity is wrong");
            if (sub_acc3[63:56] !== bch56(sub_acc3[55:0])) note_error("subpacket 3 parity is wrong");

            case (hdr_acc[7:0])
                8'h00: begin
                    null_packets = null_packets + 1;
                end

                8'h01: begin : acr_check
                    reg [19:0] cts, n;
                    reg [7:0] b0, b1, b2, b3, b4, b5;
                    acr_packets = acr_packets + 1;
                    if (hdr_acc[23:8] !== 16'h0000)
                        note_error("ACR header bytes are not zero");
                    if (sub_acc0 !== sub_acc1 || sub_acc1 !== sub_acc2 || sub_acc2 !== sub_acc3)
                        note_error("ACR subpackets differ");
                    b0 = sub_acc0[7:0];
                    b1 = sub_acc0[15:8];
                    b2 = sub_acc0[23:16];
                    b3 = sub_acc0[31:24];
                    b4 = sub_acc0[39:32];
                    b5 = sub_acc0[47:40];
                    cts = {b1[3:0], b2, b3};
                    n   = {b4[3:0], b5, sub_acc0[55:48]};
                    if (b0 !== 0 || b1[7:4] !== 0 || b4[7:4] !== 0)
                        note_error("ACR reserved bits are not zero");
                    if (cts !== 20'd25200 || n !== 20'd6144) begin
                        $display("wrong ACR: N=%0d CTS=%0d", n, cts);
                        errors = errors + 1;
                    end
                end

                8'h02: begin : audio_check
                    integer k, frame;
                    reg [55:0] s;
                    reg [7:0] status;
                    reg [15:0] left, right;
                    reg pleft, pright;
                    audio_packets = audio_packets + 1;
                    if (hdr_acc[15:8] !== 8'h0F)
                        note_error("audio header sample_present is not 1111");
                    if (hdr_acc[23:20] !== ((iec_frame == 0) ? 4'b0001 : 4'b0000))
                        note_error("audio header block-start flag is wrong");
                    if (hdr_acc[19:16] !== 4'h0)
                        note_error("audio header flat bits are not zero");
                    for (k = 0; k < 4; k = k + 1) begin
                        case (k)
                            0: s = sub_acc0[55:0];
                            1: s = sub_acc1[55:0];
                            2: s = sub_acc2[55:0];
                            default: s = sub_acc3[55:0];
                        endcase
                        status = s[55:48];
                        left   = s[23:8];
                        right  = s[47:32];
                        frame  = iec_frame + k;
                        if (frame >= 192) frame = frame - 192;
                        if (s[7:0] !== 8'h00 || s[31:24] !== 8'h00)
                            note_error("audio sample low byte is not zero");
                        if (left !== right)
                            note_error("left and right samples differ");
                        if (status[5:4] !== 2'b00 || status[1:0] !== 2'b00)
                            note_error("audio valid/user bits are not zero");
                        if (status[2] !== exp_c_left(frame))
                            note_error("left channel status bit is wrong");
                        if (status[6] !== exp_c_right(frame))
                            note_error("right channel status bit is wrong");
                        pleft  = (^left) ^ status[2];
                        pright = (^right) ^ status[6];
                        if (status[3] !== pleft || status[7] !== pright)
                            note_error("IEC 60958 parity is wrong");
                        if (left !== next_sample) begin
                            $display("wrong sample %0d: got %04h, expected %04h", decoded_samples, left, next_sample);
                            errors = errors + 1;
                        end
                        next_sample = next_sample + 16'd1;
                        decoded_samples = decoded_samples + 1;
                    end
                    iec_frame = iec_frame + 4;
                    if (iec_frame >= 192) iec_frame = iec_frame - 192;
                end

                8'h03: begin
                    gcp_packets = gcp_packets + 1;
                    if (hdr_acc[23:0] !== GCP_HEADER ||
                        sub_acc0[55:0] !== GCP_SUB ||
                        sub_acc1[55:0] !== GCP_SUB ||
                        sub_acc2[55:0] !== GCP_SUB ||
                        sub_acc3[55:0] !== GCP_SUB)
                        note_error("General Control Packet is wrong");
                end

                8'h82: begin
                    avi_packets = avi_packets + 1;
                    if (hdr_acc[23:0] !== AVI_HEADER ||
                        sub_acc0[55:0] !== AVI_SUB0 ||
                        sub_acc1 !== 64'd0 || sub_acc2 !== 64'd0 || sub_acc3 !== 64'd0)
                        note_error("AVI InfoFrame is wrong");
                end

                8'h84: begin
                    aif_packets = aif_packets + 1;
                    if (hdr_acc[23:0] !== AUDIO_INFO_HEADER ||
                        sub_acc0[55:0] !== AUDIO_INFO_SUB0 ||
                        sub_acc1 !== 64'd0 || sub_acc2 !== 64'd0 || sub_acc3 !== 64'd0)
                        note_error("Audio InfoFrame is wrong");
                end

                8'h83: begin
                    spd_packets = spd_packets + 1;
                    if (hdr_acc[23:0] !== SPD_HEADER ||
                        sub_acc0[55:0] !== SPD_SUB0 ||
                        sub_acc1[55:0] !== SPD_SUB1 ||
                        sub_acc2[55:0] !== SPD_SUB2 ||
                        sub_acc3[55:0] !== SPD_SUB3)
                        note_error("SPD InfoFrame is wrong");
                end

                default: begin
                    $display("wrong: unknown packet type %02h", hdr_acc[7:0]);
                    errors = errors + 1;
                end
            endcase
        end
    endtask

    integer ci, slot, k;
    reg [3:0] n0, n1, n2;
    reg next_visible_line;
    reg di_pre, di_gd, di_bd, vid_pre, vid_gd;
    integer video_pixels = 0;
    always @(negedge clk) begin
        if (!finished) begin
            // Geometry of this pixel.
            di_pre = (ex >= 10'd660) && (ex < 10'd668);
            di_gd  = ((ex >= 10'd668) && (ex < 10'd670)) ||
                     ((ex >= 10'd734) && (ex < 10'd736));
            di_bd  = (ex >= 10'd670) && (ex < 10'd734);
            next_visible_line = (ey < 10'd479) || (ey == 10'd524);
            vid_pre = (ex >= 10'd790) && (ex < 10'd798) && next_visible_line;
            vid_gd  = (ex >= 10'd798) && (ex < 10'd800) && next_visible_line;

            if (ex < 10'd640 && ey < 10'd480) begin
                // The picture: decode all three TMDS channels.
                video_pixels = video_pixels + 1;
                if (decode_tmds(blue_code)  !== exp_blue(ex, ey) ||
                    decode_tmds(green_code) !== exp_green(ex, ey) ||
                    decode_tmds(red_code)   !== exp_red(ex, ey)) begin
                    if (errors < 10)
                        $display("wrong pixel at x=%0d y=%0d: got %02h %02h %02h, expected %02h %02h %02h",
                                 ex, ey, decode_tmds(red_code), decode_tmds(green_code), decode_tmds(blue_code),
                                 exp_red(ex, ey), exp_green(ex, ey), exp_blue(ex, ey));
                    errors = errors + 1;
                end
            end else if (di_gd) begin
                n0 = decode_terc4(blue_code);
                if (n0 !== {2'b11, evs, ehs})
                    note_error("leading/trailing data-island guard band is wrong");
                if (green_code !== 10'b0100110011 || red_code !== 10'b0100110011)
                    note_error("guard band on green or red is wrong");
            end else if (di_bd) begin
                n0 = decode_terc4(blue_code);
                n1 = decode_terc4(green_code);
                n2 = decode_terc4(red_code);
                if ((^n0) === 1'bx || (^n1) === 1'bx || (^n2) === 1'bx) begin
                    note_error("a data-island character is not valid TERC4");
                end else begin
                    if (n0[1:0] !== {evs, ehs})
                        note_error("data-island sync bits are wrong");
                    if (n0[3] !== ((ex == 10'd670) ? 1'b0 : 1'b1))
                        note_error("channel 0 bit 3 is wrong");
                    ci = ex - 10'd670;
                    slot = ci / 32;
                    ci = ci % 32;
                    if (ci == 0) begin
                        hdr_acc  = 32'd0;
                        sub_acc0 = 64'd0;
                        sub_acc1 = 64'd0;
                        sub_acc2 = 64'd0;
                        sub_acc3 = 64'd0;
                    end
                    hdr_acc[ci] = n0[2];
                    sub_acc0[2*ci]     = n1[0];
                    sub_acc0[2*ci + 1] = n2[0];
                    sub_acc1[2*ci]     = n1[1];
                    sub_acc1[2*ci + 1] = n2[1];
                    sub_acc2[2*ci]     = n1[2];
                    sub_acc2[2*ci + 1] = n2[2];
                    sub_acc3[2*ci]     = n1[3];
                    sub_acc3[2*ci + 1] = n2[3];
                    if (ci == 31)
                        check_packet;
                end
            end else if (vid_gd) begin
                if (blue_code !== 10'b1011001100 ||
                    green_code !== 10'b0100110011 ||
                    red_code !== 10'b1011001100)
                    note_error("video guard band is wrong");
            end else begin
                // Control period, including the two preambles.
                if (blue_code !== control_code({evs, ehs}))
                    note_error("blue control char is wrong");
                if (green_code !== control_code({1'b0, di_pre || vid_pre}))
                    note_error("green preamble/control char is wrong");
                if (red_code !== control_code({1'b0, di_pre}))
                    note_error("red preamble/control char is wrong");
            end

            if (ex == 10'd799 && ey == 10'd524) begin
                frames_seen = frames_seen + 1;
                if (frames_seen == 2) finished = 1;
            end
        end
    end

    integer checks_wrong;
    initial begin
        wait (finished);
        #10;

        checks_wrong = (errors != 0);
        $display("two frames: %0d video pixels checked, %0d packets (%0d null)",
                 video_pixels, total_packets, null_packets);
        $display("packets: %0d audio, %0d ACR, %0d GCP, %0d AVI, %0d Audio Info, %0d SPD",
                 audio_packets, acr_packets, gcp_packets, avi_packets, aif_packets, spd_packets);
        $display("audio: %0d samples recovered, next expected %04h", decoded_samples, next_sample);

        if (total_packets !== 2 * 525 * 2) begin
            $display("wrong: expected %0d packet slots in two frames", 2 * 525 * 2);
            checks_wrong = 1;
        end
        if (video_pixels !== 2 * 640 * 480) begin
            $display("wrong: expected %0d video pixels in two frames", 2 * 640 * 480);
            checks_wrong = 1;
        end
        if (gcp_packets < 2 || avi_packets < 2 || aif_packets < 2 || spd_packets < 2) begin
            $display("wrong: not one of each control/InfoFrame per frame");
            checks_wrong = 1;
        end
        if (acr_packets < 30) begin
            $display("wrong: too few ACR packets: %0d", acr_packets);
            checks_wrong = 1;
        end
        if (decoded_samples < 1500 || decoded_samples > 1600) begin
            $display("wrong: decoded %0d audio samples in two frames", decoded_samples);
            checks_wrong = 1;
        end

        if (checks_wrong == 0 && errors == 0) begin
            $display("PASS: hdmi, two frames decoded: every pixel, every packet, parity, InfoFrames, ACR and audio in order");
            $finish;
        end else begin
            $display("FAIL: hdmi, %0d error(s)", errors);
            $fatal;
        end
    end

    initial begin
        #100_000_000;
        $display("FAIL: hdmi, still running");
        $fatal;
    end
endmodule
