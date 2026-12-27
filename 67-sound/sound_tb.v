// Chapter 67, test bench for sound.v: the three registers, the 48 kHz tick
// (shortened here to PERIOD = 8 clocks so that simulation stays quick), the
// phase accumulator, and the square wave.
`timescale 1ns/1ns
module sound_tb;
    localparam PERIOD = 8;

    reg        clk = 0;
    reg        reset = 0;
    reg        step = 1;
    reg        write = 0;
    reg        inc_low_sel = 0;
    reg        inc_high_sel = 0;
    reg        volume_sel = 0;
    reg  [7:0] data_out = 0;
    wire [7:0] data_in;
    wire [15:0] sample;
    wire       tick;

    sound #(.PERIOD(PERIOD)) dut (
        .clk               (clk),
        .reset             (reset),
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

    always #5 clk = ~clk;

    integer errors = 0;
    integer clocks = 0;
    always @(posedge clk) clocks = clocks + 1;

    task write_low;
        input [7:0] value;
        begin
            @(negedge clk);
            inc_low_sel = 1; write = 1; data_out = value;
            @(posedge clk);
            @(negedge clk);
            inc_low_sel = 0; write = 0;
        end
    endtask

    task write_high;
        input [7:0] value;
        begin
            @(negedge clk);
            inc_high_sel = 1; write = 1; data_out = value;
            @(posedge clk);
            @(negedge clk);
            inc_high_sel = 0; write = 0;
        end
    endtask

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

    task read_all;
        begin
            @(negedge clk);
            inc_low_sel = 1; #1;
            if (data_in !== dut.inc_low) begin
                $display("wrong: readback low %h, expected %h", data_in, dut.inc_low);
                errors = errors + 1;
            end
            inc_low_sel = 0; inc_high_sel = 1; #1;
            if (data_in !== dut.inc_high) begin
                $display("wrong: readback high %h, expected %h", data_in, dut.inc_high);
                errors = errors + 1;
            end
            inc_high_sel = 0; volume_sel = 1; #1;
            if (data_in !== dut.volume) begin
                $display("wrong: readback volume %h, expected %h", data_in, dut.volume);
                errors = errors + 1;
            end
            volume_sel = 0;
        end
    endtask

    integer i;
    integer t0, t1;
    reg signed [15:0] samples [0:7];

    initial begin
        // Cold start without pressing reset: ticks carry only silence.
        repeat (8) begin
            @(posedge tick); #1;
            if (sample !== 16'd0)
                $fatal(1, "wrong: sample %h at power-on", sample);
        end

        write_low(8'h00);        // increment = $4000, 12 kHz
        write_high(8'h40);
        write_volume(8'h40);     // level = 64 * 128 = 8192

        read_all;

        // Ten ticks later: two consecutive intervals must be PERIOD clocks,
        // and eight consecutive samples form a square wave of +/-8192 whose
        // half period is two samples (sample[i+2] = -sample[i]).
        @(posedge tick); t0 = clocks;
        @(posedge tick); t1 = clocks;
        if (t1 - t0 !== PERIOD) begin
            $display("wrong: ticks were %0d clocks apart, expected %0d", t1 - t0, PERIOD);
            errors = errors + 1;
        end
        @(posedge tick);
        t0 = clocks;
        @(posedge tick);
        if (clocks - t0 !== PERIOD) begin
            $display("wrong: later ticks were %0d clocks apart, expected %0d", clocks - t0, PERIOD);
            errors = errors + 1;
        end
        #1;
        samples[0] = sample;
        for (i = 1; i < 8; i = i + 1) begin
            @(posedge tick);
            #1;
            samples[i] = sample;
        end
        for (i = 0; i < 8; i = i + 1) begin
            if (samples[i] !== 16'sd8192 && samples[i] !== -16'sd8192) begin
                $display("wrong: sample %0d is %0d, expected +/-8192", i, samples[i]);
                errors = errors + 1;
            end
            if (i >= 2 && samples[i] !== -samples[i - 2]) begin
                $display("wrong: sample %0d is %0d, expected %0d", i, samples[i], -samples[i - 2]);
                errors = errors + 1;
            end
        end

        // Volume 0 makes the next sample zero.
        write_volume(8'h00);
        @(posedge tick);
        #1;
        if (sample !== 16'd0) begin
            $display("wrong: volume 0 gave sample %0d", $signed(sample));
            errors = errors + 1;
        end

        // Increment 0 with volume back up is silence too.
        write_volume(8'h40);
        write_low(8'h00);
        write_high(8'h00);
        @(posedge tick); #1;
        if (sample !== 16'd0) begin
            $display("wrong: increment 0 gave sample %0d", $signed(sample));
            errors = errors + 1;
        end

        // Reset clears the registers and stops the sound.
        @(negedge clk);
        reset = 1;
        @(posedge clk);
        @(negedge clk);
        read_all;
        if (dut.inc_low !== 0 || dut.inc_high !== 0 || dut.volume !== 0) begin
            $display("wrong: reset did not clear the registers");
            errors = errors + 1;
        end
        // Even during reset, the sample tick keeps running.
        repeat (3) begin
            @(posedge tick); #1;
            if (sample !== 16'd0)
                $fatal(1, "wrong: sample %h during reset", sample);
        end

        if (errors == 0) begin
            $display("PASS: sound, registers read back, one sample every %0d clocks, square wave +/%0d", PERIOD, 8192);
            $finish;
        end else begin
            $display("FAIL: sound, %0d error(s)", errors);
            $fatal;
        end
    end

    initial begin
        #100000;
        $display("FAIL: sound, still running");
        $fatal;
    end
endmodule
