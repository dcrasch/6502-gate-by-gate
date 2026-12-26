// Chapter 67, test bench for the built-in tune in sound.v: with AUTO_TUNE
// on, the circuit starts playing as soon as reset lets go, without any write
// from the processor. It must begin on E4 (increment $01C2, volume 64), move
// to the next notes after their durations, and stop playing as soon as a
// program writes one of the sound registers.
`timescale 1ns/1ns
module auto_tune_tb;
    localparam PERIOD = 8;

    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 1;
    reg step = 1;
    reg write = 0;
    reg inc_low_sel = 0, inc_high_sel = 0, volume_sel = 0;
    reg [7:0] data_out = 0;
    wire [7:0] data_in;
    wire [15:0] sample;
    wire tick;

    sound #(.PERIOD(PERIOD), .AUTO_TUNE(1)) dut (
        .clk               (clk),
        .reset             (reset),
        .taken_over        (1'b0),
        .step              (step),
        .inc_low_selected  (inc_low_sel),
        .inc_high_selected (inc_high_sel),
        .volume_selected   (volume_sel),
        .write             (write),
        .data_out          (data_out),
        .data_in           (data_in),
        .sample            (sample),
        .tick              (tick)
    );

    integer errors = 0;
    integer ticks = 0;
    integer i;

    task write_volume;
        input [7:0] value;
        begin
            @(negedge clk);
            volume_sel = 1; write = 1; data_out = value;
            @(posedge clk);
            @(negedge clk);
            volume_sel = 0; write = 0;
        end
    endtask

    initial begin
        // In reset, the tune is held at its beginning.
        repeat (3) @(posedge tick);
        #1;
        if (sample !== 16'd0 || dut.note_index !== 4'd0) begin
            $display("wrong: reset did not hold the tune at its start");
            errors = errors + 1;
        end
        @(negedge clk);
        reset = 0;

        // First sample of the first note: E4, volume 64.
        @(posedge tick);
        #1;
        if (dut.effective_increment !== 16'h01C2 || dut.effective_volume !== 8'd64) begin
            $display("wrong: first note increment %04h volume %0d, expected 01C2 and 64",
                     dut.effective_increment, dut.effective_volume);
            errors = errors + 1;
        end
        if (sample !== 16'sd8192 && sample !== -16'sd8192) begin
            $display("wrong: first sample is %0d", $signed(sample));
            errors = errors + 1;
        end

        // The first note lasts 9,960 samples; the second begins at E4 too,
        // and the third is F4 ($01DD).
        ticks = 1;
        while (dut.note_index == 4'd0 && ticks < 20000) begin
            @(posedge tick);
            ticks = ticks + 1;
        end
        if (dut.note_index !== 4'd1) begin
            $display("wrong: did not reach the second note after %0d ticks", ticks);
            errors = errors + 1;
        end
        if (ticks < 9000 || ticks > 11000) begin
            $display("wrong: first note lasted %0d samples, expected about 9960", ticks);
            errors = errors + 1;
        end
        while (dut.note_index == 4'd1 && ticks < 40000) begin
            @(posedge tick);
            ticks = ticks + 1;
        end
        #1;
        if (dut.note_index !== 4'd2 || dut.effective_increment !== 16'h01DD) begin
            $display("wrong: third note is index %0d increment %04h, expected F4",
                     dut.note_index, dut.effective_increment);
            errors = errors + 1;
        end

        // A write to any sound register takes over at once: volume 0 here
        // silences the tune.
        write_volume(8'h00);
        @(negedge clk);
        if (dut.auto_active !== 1'b0) begin
            $display("wrong: a register write did not stop the built-in tune");
            errors = errors + 1;
        end
        for (i = 0; i < 4; i = i + 1) begin
            @(posedge tick);
            #1;
            if (sample !== 16'd0) begin
                $display("wrong: sample %0d after volume 0", $signed(sample));
                errors = errors + 1;
            end
        end

        if (errors == 0) begin
            $display("PASS: tune, starts on reset, plays E4 then F4, and a register write stops it");
            $finish;
        end else begin
            $display("FAIL: tune, %0d error(s)", errors);
            $fatal;
        end
    end

    initial begin
        #5_000_000;
        $display("FAIL: tune, still running");
        $fatal;
    end
endmodule
