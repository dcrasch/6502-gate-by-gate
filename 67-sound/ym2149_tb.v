// Chapter 67, test bench for the YM2149 example (ym2149.v and the JT49
// core inside it). It writes the quick-start chord from ym2149-rs: channel A
// at 440 Hz (period 284 = $011C), tone A enabled, volume 15. The bench checks
// register read-back, the tone's period in the JT49 output, and that the
// mixed 48 kHz output for HDMI goes through both signs.
`timescale 1ns/1ns
module ym2149_tb;
    reg clk = 0;
    always #20 clk = ~clk;      // 25.2 MHz

    reg reset = 1;
    reg step = 1;
    reg select_sel = 0;
    reg data_sel = 0;
    reg write = 0;
    reg [7:0] data_out = 0;
    wire [7:0] data_in;
    wire [15:0] square_sample;
    wire square_tick;
    wire [15:0] audio_sample;
    wire audio_tick;
    wire taken_over;

    sound #(.PERIOD(525), .AUTO_TUNE(0)) snd (
        .clk               (clk),
        .reset             (reset),
        .taken_over        (1'b0),
        .step              (step),
        .inc_low_selected  (1'b0),
        .inc_high_selected (1'b0),
        .volume_selected   (1'b0),
        .write             (1'b0),
        .data_out          (8'd0),
        .data_in           (),
        .sample            (square_sample),
        .tick              (square_tick)
    );

    ym2149 dut (
        .clk             (clk),
        .reset           (reset),
        .step            (step),
        .select_selected (select_sel),
        .data_selected   (data_sel),
        .write           (write),
        .data_out        (data_out),
        .data_in         (data_in),
        .square_sample   (square_sample),
        .square_tick     (square_tick),
        .audio_sample    (audio_sample),
        .audio_tick      (audio_tick),
        .taken_over      (taken_over)
    );

    integer errors = 0;

    // Write using both addresses properly.
    task write_reg;
        input [3:0] regno;
        input [7:0] value;
        begin
            @(negedge clk);
            select_sel = 1; write = 1; data_out = {4'd0, regno};
            @(posedge clk);
            @(negedge clk);
            select_sel = 0; data_sel = 1; data_out = value;
            @(posedge clk);
            @(negedge clk);
            data_sel = 0; write = 0;
        end
    endtask

    task read_reg;
        input  [3:0] regno;
        output [7:0] value;
        begin
            @(negedge clk);
            select_sel = 1; write = 1; data_out = {4'd0, regno};
            @(posedge clk);
            @(negedge clk);
            select_sel = 0; write = 0; data_sel = 1;
            @(posedge clk);
            #1 value = data_in;
            @(negedge clk);
            data_sel = 0;
        end
    endtask

    integer clocks = 0;
    always @(posedge clk) clocks = clocks + 1;

    integer last_sound = 0;
    integer change_at;
    integer half_period;
    integer i;
    reg signed [15:0] sample_now;
    reg saw_pos = 0, saw_neg = 0;
    reg [7:0] rd;

    initial begin
        repeat (10) @(posedge clk);
        if (taken_over !== 1'b0) begin
            $display("wrong: taken_over is set before any write");
            errors = errors + 1;
        end
        @(negedge clk);
        reset = 0;
        repeat (20) @(posedge clk);

        // A4 = 440 Hz at 2 MHz: period = 2,000,000 / (16 * 440) = 284 = $011C.
        write_reg(4'h0, 8'h1C);
        write_reg(4'h1, 8'h01);
        write_reg(4'h7, 8'h3E);     // tone A on, everything else off
        write_reg(4'h8, 8'h0F);     // channel A volume 15

        if (taken_over !== 1'b1) begin
            $display("wrong: taken_over is not set after YM register writes");
            errors = errors + 1;
        end

        read_reg(4'h0, rd);
        if (rd !== 8'h1C) begin
            $display("wrong: read back R0 = %02h, expected 1C", rd);
            errors = errors + 1;
        end
        read_reg(4'h7, rd);
        if (rd !== 8'h3E) begin
            $display("wrong: read back R7 = %02h, expected 3E", rd);
            errors = errors + 1;
        end

        // Measure a half period of the JT49 channel output. The YM2149
        // clock is 2 MHz, cen16 is /8, so a half period is period*8*12.6
        // pixel clocks ~ 28,627; allow a little jitter from 5 pulses/63.
        while (dut.ym_sound === last_sound) @(posedge clk);
        last_sound = dut.ym_sound;
        change_at = clocks;
        while (dut.ym_sound === last_sound) @(posedge clk);
        half_period = clocks - change_at;
        $display("YM2149 channel A half period: %0d pixel clocks (expected about 28627)",
                 half_period);
        if (half_period < 28000 || half_period > 29300) begin
            $display("wrong: half period %0d out of range", half_period);
            errors = errors + 1;
        end

        // The 48 kHz mixed output (square wave is silent here) must swing
        // through both positive and negative values.
        for (i = 0; i < 600; i = i + 1) begin
            @(posedge audio_tick);
            #1 sample_now = audio_sample;
            if (sample_now > 0) saw_pos = 1;
            if (sample_now < 0) saw_neg = 1;
        end
        if (!saw_pos || !saw_neg) begin
            $display("wrong: mixed audio did not swing both ways (pos %0d neg %0d)",
                     saw_pos, saw_neg);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("PASS: YM2149, registers read back, 440 Hz tone period %0d clocks, audio both signs",
                     half_period);
            $finish;
        end else begin
            $display("FAIL: YM2149, %0d error(s)", errors);
            $fatal;
        end
    end

    initial begin
        #100_000_000;
        $display("FAIL: YM2149, still running");
        $fatal;
    end
endmodule
