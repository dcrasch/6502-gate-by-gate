// Chapter 67: the HDMI transmitter. Chapter 5 sent pixels and control
// codes, which a monitor accepts as DVI. A true HDMI signal also sends
// data islands during the blanking intervals: short TERC4-encoded packets
// that carry audio samples, the audio clock (N and CTS), and InfoFrames.
// The picture and its timing stay exactly as they were.
//
// One 640 x 480 line is 800 pixels. The horizontal sync pulse is low
// from x 656 to x 751. The data island is placed wholly inside that pulse,
// so the sync edges at 656 and 752 stay in ordinary control periods: a
// display that recovers sync from control characters, such as a DVI-only
// monitor or an HDMI-to-DVI adaptor, never loses a sync edge.
//
//   x 0..639      picture
//   x 640..659    control (hsync falls at 656)
//   x 660..667    data-island preamble (8 pixels)
//   x 668..669    leading guard band
//   x 670..733    two packets (2 x 32 pixels)
//   x 734..735    trailing guard band
//   x 736..789    control (hsync rises at 752)
//   x 790..797    video preamble, before a line that has a picture
//   x 798..799    video guard band, before a line that has a picture
//
// Every line carries an island, including the vertical blanking lines.
// The two packet slots are filled in this order: audio clock
// regeneration when due, an audio sample packet when four samples have
// been gathered, the General Control, AVI, Audio and SPD InfoFrames once
// per frame (after the start of vertical sync), and Null packets for the
// rest.
//
// The sample clock is not a second clock. The pixel clock is 25.2 MHz and
// the audio rate is 48 kHz, so the sound device makes one sample every
// 525 pixel clocks, and HDMI carries it with N = 6144, CTS = 25200:
//
//     25,200,000 * 6144 / (128 * 25200) = 48,000
//
// A 16-bit mono sample is put in both channels of an L-PCM audio sample
// packet. Four stereo frames fit in one packet; each frame is an IEC 60958
// subframe with even parity and the consumer channel status bits for
// 48 kHz, 16-bit PCM.
//
// The packet format and the BCH parity follow HDMI 1.4 sections 5.2 and
// 5.3. The schedule and packet construction are modelled on hdl-util/hdmi
// (MIT / Apache 2.0) and machdyne/zeitlos (MIT), rewritten in plain
// Verilog for this computer's fixed 640 x 480 timing.
module hdmi (
    input  wire        clk,         // 25.2 MHz pixel clock
    input  wire [9:0]  x,           // the pixel these inputs describe
    input  wire [9:0]  y,
    input  wire        visible,     // 1: a picture pixel
    input  wire        hsync,       // 0 during the horizontal sync pulse
    input  wire        vsync,       // 0 during the vertical sync pulse
    input  wire [7:0]  red,
    input  wire [7:0]  green,
    input  wire [7:0]  blue,
    input  wire [15:0] audio_sample,// signed 48 kHz sample, mono
    input  wire        audio_tick,  // 1 when audio_sample is new
    output wire [9:0]  red_code,
    output wire [9:0]  green_code,
    output wire [9:0]  blue_code
);
    // Where things go in a line, as above. All of these lie inside the
    // low part of the horizontal sync pulse (656..751), except the video
    // preamble and guard, which come after the sync pulse has ended.
    localparam [9:0] DI_PRE_START   = 10'd660;
    localparam [9:0] DI_PRE_END     = 10'd668;
    localparam [9:0] DI_GUARD_START = 10'd668;
    localparam [9:0] DI_BODY_START  = 10'd670;
    localparam [9:0] DI_BODY_END    = 10'd734;
    localparam [9:0] DI_TRAIL_END   = 10'd736;
    localparam [9:0] VIDEO_PRE_START= 10'd790;
    localparam [9:0] VIDEO_GUARD_START = 10'd798;

    wire di_preamble = (x >= DI_PRE_START) && (x < DI_PRE_END);
    wire di_guard    = ((x >= DI_GUARD_START) && (x < DI_BODY_START)) ||
                       ((x >= DI_BODY_END) && (x < DI_TRAIL_END));
    wire di_body     = (x >= DI_BODY_START) && (x < DI_BODY_END);

    // A video preamble and guard band belong at the end of a line only
    // when the next line has a picture: lines 0..478 are followed by
    // picture, line 524 by line 0; line 479 and the rest of vertical
    // blanking are not.
    wire next_line_video = (y < 10'd479) || (y == 10'd524);
    wire video_preamble  = (x >= VIDEO_PRE_START) && (x < VIDEO_GUARD_START) && next_line_video;
    wire video_guard     = (x >= VIDEO_GUARD_START) && (x < 10'd800) && next_line_video;

    // ---------------------------------------------------------------
    // The two 32-pixel packet slots: when to choose a new packet.
    // The choice is made one pixel before the slot, so the packet's
    // header and body are ready at its first character.
    // ---------------------------------------------------------------
    wire slot_pick = (x == 10'd669) || (x == 10'd701);

    // Frame-level flags start again at the beginning of each frame.
    wire frame_start = (x == 10'd0) && (y == 10'd0);

    // Audio sample FIFO. Samples arrive at 48 kHz; packets take four.
    reg [15:0] fifo [0:15];
    reg [3:0]  wr_ptr = 0;
    reg [3:0]  rd_ptr = 0;
    reg [4:0]  fifo_count = 0;

    wire [3:0] rp0 = rd_ptr;
    wire [3:0] rp1 = rd_ptr + 4'd1;
    wire [3:0] rp2 = rd_ptr + 4'd2;
    wire [3:0] rp3 = rd_ptr + 4'd3;
    wire [15:0] q0 = fifo[rp0];
    wire [15:0] q1 = fifo[rp1];
    wire [15:0] q2 = fifo[rp2];
    wire [15:0] q3 = fifo[rp3];

    // Audio clock regeneration: N = 6144, CTS = 25200 for 48 kHz at
    // 25.2 MHz. One ACR packet every 48 samples (48 * 525 = 25200 pixels).
    reg        acr_due = 0;
    reg [5:0]  acr_sample_count = 0;
    wire       acr_wrap = audio_tick && (acr_sample_count == 6'd47);

    // Position in the 192-frame IEC 60958 channel status block. Every
    // audio sample packet carries four frames, so this steps by four.
    reg [7:0]  frame_counter = 0;

    // Control and InfoFrames: sent once per frame, after the start of
    // vertical sync.
    reg gcp_sent        = 0;
    reg avi_sent        = 0;
    reg audio_info_sent = 0;
    reg spd_sent        = 0;
    wire in_vertical_blank_after_sync = (y >= 10'd490);

    wire want_acr        = acr_due;
    wire want_audio      = (fifo_count >= 5'd4);
    wire want_gcp        = !gcp_sent && in_vertical_blank_after_sync;
    wire want_avi        = !avi_sent && in_vertical_blank_after_sync;
    wire want_audio_info = !audio_info_sent && in_vertical_blank_after_sync;
    wire want_spd        = !spd_sent && in_vertical_blank_after_sync;

    wire select_audio = slot_pick && !want_acr && want_audio;
    wire push_sample  = audio_tick && ((fifo_count < 5'd16) || select_audio);

    // ---------------------------------------------------------------
    // Functions for the packet contents.
    // ---------------------------------------------------------------

    // Channel status bit of frame 0..191. Consumer, PCM, copy permitted
    // (bit 2), sampling frequency 48 kHz (bit 25), 16-bit word length
    // (bit 33), and the channel number (left = 1 at bit 20, right = 2
    // at bit 21).
    function channel_status_left;
        input [7:0] frame;
        begin
            channel_status_left = (frame == 8'd2)  ||
                                  (frame == 8'd20) ||
                                  (frame == 8'd25) ||
                                  (frame == 8'd33);
        end
    endfunction

    function channel_status_right;
        input [7:0] frame;
        begin
            channel_status_right = (frame == 8'd2)  ||
                                   (frame == 8'd21) ||
                                   (frame == 8'd25) ||
                                   (frame == 8'd33);
        end
    endfunction

    // One IEC 60958 stereo subframe, with the same 16-bit sample in both
    // channels. The 24-bit sample words are left-justified.
    function [55:0] audio_sub;
        input [15:0] s;
        input        c_left;
        input        c_right;
        reg   p_left;
        reg   p_right;
        begin
            p_left  = (^s) ^ c_left;
            p_right = (^s) ^ c_right;
            audio_sub = {p_right, c_right, 2'b00,
                         p_left,  c_left,  2'b00,
                         s, 8'h00, s, 8'h00};
        end
    endfunction

    wire [7:0]  f0 = frame_counter;
    wire [7:0]  f1 = frame_counter + 8'd1;
    wire [7:0]  f2 = frame_counter + 8'd2;
    wire [7:0]  f3 = frame_counter + 8'd3;

    wire [3:0]  audio_b_flags = (frame_counter == 8'd0) ? 4'b0001 : 4'b0000;
    wire [23:0] audio_header  = {audio_b_flags, 4'b0000,
                                 4'b0000, 4'b1111,
                                 8'h02};
    wire [55:0] audio_sub0 = audio_sub(q0, channel_status_left(f0), channel_status_right(f0));
    wire [55:0] audio_sub1 = audio_sub(q1, channel_status_left(f1), channel_status_right(f1));
    wire [55:0] audio_sub2 = audio_sub(q2, channel_status_left(f2), channel_status_right(f2));
    wire [55:0] audio_sub3 = audio_sub(q3, channel_status_left(f3), channel_status_right(f3));

    // ACR packet. Each of the four subpackets is the same: byte 0 is
    // zero, then CTS (20 bits) and N (20 bits), low bytes first.
    localparam [19:0] ACR_N   = 20'd6144;
    localparam [19:0] ACR_CTS = 20'd25200;
    localparam [23:0] ACR_HEADER = 24'h000001;
    localparam [55:0] ACR_SUB =
        {ACR_N[7:0], ACR_N[15:8], {4'd0, ACR_N[19:16]},
         ACR_CTS[7:0], ACR_CTS[15:8], {4'd0, ACR_CTS[19:16]},
         8'd0};

    // General Control Packet: clear AV mute (byte 0, bit 4), in all four
    // subpackets. Bytes, as transmitted: 03 00 00 10 ...
    localparam [23:0] GCP_HEADER = 24'h000003;
    localparam [55:0] GCP_SUB    = 56'h00000000000010;

    // AVI InfoFrame: VIC 1 (640 x 480), RGB full range, 4:3, IT content,
    // underscan. Bytes, as transmitted: 82 02 0D BC 12 18 88 01 00 ...
    localparam [23:0] AVI_HEADER = 24'h0D0282;
    localparam [55:0] AVI_SUB0   = 56'h000001881812BC;

    // Audio InfoFrame: two channels; coding, sample size and rate refer
    // to the audio stream (stream header). Bytes: 84 01 0A 70 01 ...
    localparam [23:0] AUDIO_INFO_HEADER = 24'h0A0184;
    localparam [55:0] AUDIO_INFO_SUB0   = 56'h00000000000170;

    // SPD InfoFrame: source name "6502", product "Our Own 6502", device
    // information 9 (PC general). Bytes: 83 01 19 16 ...
    localparam [23:0] SPD_HEADER = 24'h190183;
    localparam [55:0] SPD_SUB0   = 56'h00003230353616;
    localparam [55:0] SPD_SUB1   = 56'h4F2072754F0000;
    localparam [55:0] SPD_SUB2   = 56'h32303536206E77;
    localparam [55:0] SPD_SUB3   = 56'h00000900000000;

    // ---------------------------------------------------------------
    // The packet currently going out in the 32-pixel slot.
    // ---------------------------------------------------------------
    reg [23:0] packet_header = 0;
    reg [55:0] packet_sub0   = 0;
    reg [55:0] packet_sub1   = 0;
    reg [55:0] packet_sub2   = 0;
    reg [55:0] packet_sub3   = 0;

    // Choose a packet, one pixel before each slot.
    always @(posedge clk) begin
        if (frame_start) begin
            gcp_sent        <= 0;
            avi_sent        <= 0;
            audio_info_sent <= 0;
            spd_sent        <= 0;
        end

        if (slot_pick) begin
            if (want_acr) begin
                packet_header <= ACR_HEADER;
                packet_sub0   <= ACR_SUB;
                packet_sub1   <= ACR_SUB;
                packet_sub2   <= ACR_SUB;
                packet_sub3   <= ACR_SUB;
            end else if (want_audio) begin
                packet_header <= audio_header;
                packet_sub0   <= audio_sub0;
                packet_sub1   <= audio_sub1;
                packet_sub2   <= audio_sub2;
                packet_sub3   <= audio_sub3;
            end else if (want_gcp) begin
                packet_header <= GCP_HEADER;
                packet_sub0   <= GCP_SUB;
                packet_sub1   <= GCP_SUB;
                packet_sub2   <= GCP_SUB;
                packet_sub3   <= GCP_SUB;
                gcp_sent      <= 1;
            end else if (want_avi) begin
                packet_header <= AVI_HEADER;
                packet_sub0   <= AVI_SUB0;
                packet_sub1   <= 56'd0;
                packet_sub2   <= 56'd0;
                packet_sub3   <= 56'd0;
                avi_sent      <= 1;
            end else if (want_audio_info) begin
                packet_header <= AUDIO_INFO_HEADER;
                packet_sub0   <= AUDIO_INFO_SUB0;
                packet_sub1   <= 56'd0;
                packet_sub2   <= 56'd0;
                packet_sub3   <= 56'd0;
                audio_info_sent <= 1;
            end else if (want_spd) begin
                packet_header <= SPD_HEADER;
                packet_sub0   <= SPD_SUB0;
                packet_sub1   <= SPD_SUB1;
                packet_sub2   <= SPD_SUB2;
                packet_sub3   <= SPD_SUB3;
                spd_sent      <= 1;
            end else begin
                // Null packet: all zeros, including its (zero) parity.
                packet_header <= 24'd0;
                packet_sub0   <= 56'd0;
                packet_sub1   <= 56'd0;
                packet_sub2   <= 56'd0;
                packet_sub3   <= 56'd0;
            end
        end
    end

    // The sample FIFO, the ACR timer and the IEC 60958 frame counter.
    always @(posedge clk) begin
        if (push_sample) begin
            fifo[wr_ptr] <= audio_sample;
            wr_ptr       <= wr_ptr + 4'd1;
        end
        if (select_audio) begin
            rd_ptr       <= rd_ptr + 4'd4;
            if (frame_counter == 8'd188)
                frame_counter <= 8'd0;
            else
                frame_counter <= frame_counter + 8'd4;
        end
        case ({push_sample, select_audio})
            2'b10:    fifo_count <= fifo_count + 5'd1;
            2'b01:    fifo_count <= fifo_count - 5'd4;
            2'b11:    fifo_count <= fifo_count - 5'd3;
            default:  fifo_count <= fifo_count;
        endcase

        // The ACR packet is due after 48 samples; clear it when sent,
        // unless a new period has begun on the same tick.
        if (acr_wrap) begin
            acr_sample_count <= 6'd0;
            acr_due          <= 1'b1;
        end else begin
            if (audio_tick)
                acr_sample_count <= acr_sample_count + 6'd1;
            if (slot_pick && want_acr)
                acr_due <= 1'b0;
        end
    end

    // ---------------------------------------------------------------
    // Packet serialization, 32 characters per packet.
    // ---------------------------------------------------------------
    wire [9:0] di_offset = x - DI_BODY_START;
    wire [4:0] c = di_offset[4:0];       // character 0..31 in the packet
    wire first_char = (x == DI_BODY_START);

    // Data bits at this character, before parity takes over. For the
    // header one bit per character; for each subpacket two bits per
    // character (even bit on channel 1, odd bit on channel 2).
    wire       hd_data = packet_header[(c < 5'd24) ? c : 5'd0];
    wire [5:0] ceven   = (c < 5'd28) ? {c, 1'b0} : 6'd0;
    wire [5:0] codd    = ceven + 6'd1;
    wire s0a_data = packet_sub0[ceven];
    wire s0b_data = packet_sub0[codd];
    wire s1a_data = packet_sub1[ceven];
    wire s1b_data = packet_sub1[codd];
    wire s2a_data = packet_sub2[ceven];
    wire s2b_data = packet_sub2[codd];
    wire s3a_data = packet_sub3[ceven];
    wire s3b_data = packet_sub3[codd];

    // BCH parity for the header and the four subpackets, from HDMI
    // Figure 5-5: G(x) = 1 + x^6 + x^7 + x^8, LSB first.
    function [7:0] ecc1;
        input [7:0] p;
        input       b;
        begin
            ecc1 = (p >> 1) ^ ((p[0] ^ b) ? 8'h83 : 8'h00);
        end
    endfunction

    reg [7:0] ph = 0;
    reg [7:0] p0 = 0;
    reg [7:0] p1 = 0;
    reg [7:0] p2 = 0;
    reg [7:0] p3 = 0;

    always @(posedge clk) begin
        if (!di_body || (c == 5'd31)) begin
            ph <= 0;
            p0 <= 0;
            p1 <= 0;
            p2 <= 0;
            p3 <= 0;
        end else begin
            ph <= (c < 5'd24) ? ecc1(ph, hd_data) : (ph >> 1);
            p0 <= (c < 5'd28) ? ecc1(ecc1(p0, s0a_data), s0b_data) : (p0 >> 2);
            p1 <= (c < 5'd28) ? ecc1(ecc1(p1, s1a_data), s1b_data) : (p1 >> 2);
            p2 <= (c < 5'd28) ? ecc1(ecc1(p2, s2a_data), s2b_data) : (p2 >> 2);
            p3 <= (c < 5'd28) ? ecc1(ecc1(p3, s3a_data), s3b_data) : (p3 >> 2);
        end
    end

    // Bits that actually go out at this character: data, then parity.
    wire hb = (c < 5'd24) ? hd_data : ph[0];
    wire s0a_out = (c < 5'd28) ? s0a_data : p0[0];
    wire s0b_out = (c < 5'd28) ? s0b_data : p0[1];
    wire s1a_out = (c < 5'd28) ? s1a_data : p1[0];
    wire s1b_out = (c < 5'd28) ? s1b_data : p1[1];
    wire s2a_out = (c < 5'd28) ? s2a_data : p2[0];
    wire s2b_out = (c < 5'd28) ? s2b_data : p2[1];
    wire s3a_out = (c < 5'd28) ? s3a_data : p3[0];
    wire s3b_out = (c < 5'd28) ? s3b_data : p3[1];

    // Data island character inputs, per TMDS channel.
    // Channel 0: syncs, the header bit, and 0 on the island's first
    // character (1 on every other one).
    wire [3:0] di_ch0 = {!first_char, hb, vsync, hsync};
    // Channel 1: the even bits of subpackets 3..0.
    wire [3:0] di_ch1 = {s3a_out, s2a_out, s1a_out, s0a_out};
    // Channel 2: the odd bits of subpackets 3..0.
    wire [3:0] di_ch2 = {s3b_out, s2b_out, s1b_out, s0b_out};

    // Control bits for the three channels. Channel 0 carries the syncs;
    // channels 1 and 2 carry the preamble on CTL0 and CTL2.
    wire [1:0] ctl0 = {vsync, hsync};
    wire [1:0] ctl1 = {1'b0, video_preamble || di_preamble};
    wire [1:0] ctl2 = {1'b0, di_preamble};

    // The five kinds of character period:
    //   0 control, 1 video, 2 video guard, 3 data island, 4 data-island guard.
    wire [2:0] mode = di_guard       ? 3'd4 :
                      di_body        ? 3'd3 :
                      video_guard    ? 3'd2 :
                      visible        ? 3'd1 : 3'd0;

    tmds_channel #(.CN(0)) blue_channel (
        .clk          (clk),
        .video_data   (blue),
        .data_island_data (di_ch0),
        .control_data (ctl0),
        .mode         (mode),
        .code         (blue_code)
    );

    tmds_channel #(.CN(1)) green_channel (
        .clk          (clk),
        .video_data   (green),
        .data_island_data (di_ch1),
        .control_data (ctl1),
        .mode         (mode),
        .code         (green_code)
    );

    tmds_channel #(.CN(2)) red_channel (
        .clk          (clk),
        .video_data   (red),
        .data_island_data (di_ch2),
        .control_data (ctl2),
        .mode         (mode),
        .code         (red_code)
    );
endmodule
