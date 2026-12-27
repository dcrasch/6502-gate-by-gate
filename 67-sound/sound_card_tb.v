// Chapter 67: load BEEP.BIN (directory index 01) from the FAT test image and
// run it at $0300. The output must be silent before playback, the first tone
// must be 440 Hz ($0259) at volume 64 with both square-wave polarities, and
// the program must mute all three sound registers and return to the monitor.
`timescale 1ns/1ns
module sound_card_tb;
    reg         clk = 0;
    wire        step;
    wire [5:0]  leds;
    wire [15:0] address;
    wire [7:0]  data_in;
    wire [7:0]  data_out;
    wire        write;
    wire        rx;
    wire        tx;
    wire [15:0] sound_sample;
    wire        sound_tick;
    reg         go = 1;
    wire        done;

    timer #(.PERIOD(2)) step_timer (
        .clk   (clk),
        .pulse (step)
    );

    wire sd_clk;
    wire sd_cmd;
    wire sd_dat0;
    wire sd_dat1;
    wire sd_dat2;
    wire sd_dat3;
    wire sdcmd_drive;
    wire sdcmd_out;
    assign sd_cmd = sdcmd_drive ? sdcmd_out : 1'bz;

    computer #(.SD_CLK_DIV(3'd0), .SD_SIMULATE(1)) dut (
        .clk            (clk),
        .reset          (1'b0),
        .step           (step),
        .irq            (1'b0),
        .nmi            (1'b0),
        .leds           (leds),
        .address        (address),
        .data_in        (data_in),
        .data_out       (data_out),
        .write          (write),
        .bitmap_address (13'd0),
        .bitmap_byte    (),
        .colors_address (10'd0),
        .colors_byte    (),
        .rx             (rx),
        .tx             (tx),
        .keyboard       (1'b1),
        .sd_clk         (sd_clk),
        .sd_cmd         (sd_cmd),
        .sd_dat0        (sd_dat0),
        .sd_dat1        (sd_dat1),
        .sd_dat2        (sd_dat2),
        .sd_dat3        (sd_dat3),
        .sound_sample   (sound_sample),
        .sound_tick     (sound_tick)
    );

    sdcard_model #(.BINARY_FILE("sound-test.img")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    mac #(.FILE("beep.txt"), .PROMPT(".")) the_mac (
        .go   (go),
        .tx   (tx),
        .rx   (rx),
        .done (done)
    );

    always #20 clk = ~clk;

    integer n;
    initial begin
        for (n = 0; n < 32768; n = n + 1) dut.the_ram.cells[n] = 8'h00;
        for (n = 0; n < 8192; n = n + 1) dut.the_bitmap.cells[n] = 8'h00;
        for (n = 0; n < 1024; n = n + 1) dut.the_colors.cells[n] = 8'h00;
    end

    reg wrote_low = 0, wrote_high = 0, wrote_vol = 0;
    reg [7:0] low_seen = 0, high_seen = 0, vol_seen = 0;
    reg playback_started = 0, saw_mute = 0;
    reg low_cleared = 0, high_cleared = 0;
    always @(negedge clk) begin
        if (step && write) begin
            if (address == 16'h8040) begin
                if (!wrote_low) begin low_seen = data_out; wrote_low = 1; end
                if (playback_started && data_out == 0) low_cleared = 1;
            end
            if (address == 16'h8041) begin
                if (!wrote_high) begin high_seen = data_out; wrote_high = 1; end
                if (playback_started && data_out == 0) high_cleared = 1;
            end
            if (address == 16'h8042) begin
                if (!wrote_vol) begin vol_seen = data_out; wrote_vol = 1; end
                if (data_out != 0) playback_started = 1;
                else if (playback_started) saw_mute = 1;
            end
        end
    end

    integer silent_ticks = 0;
    reg silence_error = 0;
    integer errors = 0;
    always @(posedge sound_tick) begin
        #1;
        if (!playback_started) begin
            silent_ticks = silent_ticks + 1;
            if (sound_sample !== 0 && !silence_error) begin
                $display("wrong: output was %04h before the beep started", sound_sample);
                silence_error = 1;
                errors = errors + 1;
            end
        end
    end

    integer ticks_seen = 0;
    reg saw_pos = 0, saw_neg = 0;
    integer i;
    initial begin
        wait (wrote_low && wrote_high && wrote_vol);
        @(negedge clk);
        if (low_seen !== 8'h59 || high_seen !== 8'h02) begin
            $display("wrong: beep increment is %02h %02h, expected 02 59", high_seen, low_seen);
            errors = errors + 1;
        end
        if (vol_seen !== 8'h40) begin
            $display("wrong: beep volume is %02h, expected 40", vol_seen);
            errors = errors + 1;
        end
        if (silent_ticks == 0) begin
            $display("wrong: no silent sample interval preceded playback");
            errors = errors + 1;
        end

        // At 440 Hz, 200 samples cover almost two complete square waves.
        for (i = 0; i < 200; i = i + 1) begin
            @(posedge sound_tick);
            #1;
            ticks_seen = ticks_seen + 1;
            if (sound_sample !== 0) begin
                if (sound_sample[15] == 1'b0) saw_pos = 1;
                else saw_neg = 1;
            end
        end
        if (!saw_pos || !saw_neg) begin
            $display("wrong: the square wave did not swing through both signs (pos %0d neg %0d)",
                     saw_pos, saw_neg);
            errors = errors + 1;
        end

        // The Mac's "g 0300" command finishes only after the program's RTS
        // returns and the monitor prints its next '.' prompt.
        wait (done);
        if (!saw_mute || !low_cleared || !high_cleared) begin
            $display("wrong: return without full mute (volume %0d, high %0d, low %0d)",
                     saw_mute, high_cleared, low_cleared);
            errors = errors + 1;
        end
        if (the_mac.lines != 2 || the_mac.late || the_mac.broken) begin
            $display("wrong: serial session did not load, run and return cleanly");
            errors = errors + 1;
        end
        repeat (2) @(posedge sound_tick);
        #1;
        if (sound_sample !== 0) begin
            $display("wrong: output is %04h after the beep returned", sound_sample);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("PASS: beep, silent startup, 440 Hz both signs, full mute and RTS (%0d silent ticks)",
                     silent_ticks);
            $finish;
        end else begin
            $fatal(1, "FAIL: beep on the card, %0d error(s)", errors);
        end
    end

    initial begin
        #2_000_000_000;
        $fatal(1, "FAIL: beep on the card, still waiting");
    end
endmodule
