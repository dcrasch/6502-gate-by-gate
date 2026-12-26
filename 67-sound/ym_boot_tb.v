// Chapter 67, test bench for the built-in YM2149 startup tune. The 50 Hz
// divider is shortened to 1,000 clocks so the test is quick. It checks that
// the first frame of Great.ym is written to JT49 without the processor, that
// later frames follow, and that the first processor write to $8050 stops the
// built-in tune.
`timescale 1ns/1ns
module ym_boot_tb;
    reg clk = 0;
    always #20 clk = ~clk;

    reg reset = 1;
    reg step = 1;
    reg select_sel = 0;
    reg data_sel = 0;
    reg write = 0;
    reg [7:0] data_out = 0;
    wire [7:0] data_in;
    wire [15:0] audio_sample;
    wire audio_tick, taken_over;

    ym2149 #(.BOOT_DIV(19'd1000)) dut (
        .clk             (clk),
        .reset           (reset),
        .step            (step),
        .select_selected (select_sel),
        .data_selected   (data_sel),
        .write           (write),
        .data_out        (data_out),
        .data_in         (data_in),
        .square_sample   (16'd0),
        .square_tick     (1'b0),
        .audio_sample    (audio_sample),
        .audio_tick      (audio_tick),
        .taken_over      (taken_over)
    );

    integer errors = 0;
    integer waits = 0;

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

    initial begin
        repeat (5) @(posedge clk);
        @(negedge clk);
        reset = 0;

        // Wait for the first tick and the first frame to finish.
        repeat (1100) @(posedge clk);
        if (dut.the_chip.regarray[0]  !== 8'h77 ||
            dut.the_chip.regarray[1]  !== 8'h07 ||
            dut.the_chip.regarray[2]  !== 8'hEE ||
            dut.the_chip.regarray[7]  !== 8'hFE ||
            dut.the_chip.regarray[8]  !== 8'h0E ||
            dut.the_chip.regarray[13] !== 8'h0A) begin
            $display("wrong: built-in tune did not write frame 0 (R0=%02h R7=%02h R8=%02h)",
                     dut.the_chip.regarray[0], dut.the_chip.regarray[7],
                     dut.the_chip.regarray[8]);
            errors = errors + 1;
        end
        if (taken_over !== 1'b0) begin
            $display("wrong: taken_over set before any processor write");
            errors = errors + 1;
        end

        // Frame 3 (after two empty frames) changes channel A's period to $00DE.
        waits = 0;
        while (dut.the_chip.regarray[0] !== 8'hDE && waits < 6000) begin
            @(posedge clk);
            waits = waits + 1;
        end
        repeat (100) @(posedge clk);
        if (dut.the_chip.regarray[0] !== 8'hDE ||
            dut.the_chip.regarray[1] !== 8'h01 ||
            dut.the_chip.regarray[7] !== 8'hF6) begin
            $display("wrong: frame 3 did not arrive (R0=%02h R1=%02h R7=%02h)",
                     dut.the_chip.regarray[0], dut.the_chip.regarray[1],
                     dut.the_chip.regarray[7]);
            errors = errors + 1;
        end

        // A processor write takes over and silences the built-in player.
        write_reg(4'h7, 8'h3F);     // mixer off
        write_reg(4'h0, 8'h55);
        @(negedge clk);
        if (taken_over !== 1'b1 || dut.tune_active !== 1'b0) begin
            $display("wrong: processor write did not stop the built-in tune (taken=%b active=%b)",
                     taken_over, dut.tune_active);
            errors = errors + 1;
        end
        repeat (5000) @(posedge clk);
        if (dut.the_chip.regarray[0] !== 8'h55) begin
            $display("wrong: built-in tune overwrote the processor's R0 after stopping");
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("PASS: YM2149 boot tune, frames 0 and 3 written, processor takes over");
            $finish;
        end else begin
            $display("FAIL: YM2149 boot tune, %0d error(s)", errors);
            $fatal;
        end
    end

    initial begin
        #10_000_000;
        $display("FAIL: YM2149 boot tune, still running");
        $fatal;
    end
endmodule
