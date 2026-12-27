// Chapter 66, test bench for the real program: the card holds tessel.bin,
// 6502 machine code from chapter 65, linked at $0300. The Mac
// types the one line that loads it, and the test bench compares every byte in
// the RAM with the file.
//
// build/tessel.img is a FAT32 volume; tessel-source.bin is the original file
// used for the byte-for-byte comparison.
`timescale 1ns/1ns
module tessel_tb;
    reg         clk   = 0;
    wire        step;
    wire [5:0]  leds;
    wire [15:0] address;
    wire [7:0]  data_in;
    wire [7:0]  data_out;
    wire        write;
    wire        rx;
    wire        tx;
    reg         go    = 1;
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
        .sd_dat3        (sd_dat3)
    );

    sdcard_model #(.BINARY_FILE("tessel.img")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    mac #(.FILE("tessel.txt"), .PROMPT(".")) the_mac (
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

    // Does the Mac hear this text?
    function heard_text;
        input [8 * 40 - 1:0] wanted;
        input integer size;
        integer p, q, same;
        begin
            heard_text = 0;
            for (p = 0; p + size <= the_mac.count && !heard_text; p = p + 1) begin
                same = 1;
                for (q = 0; q < size; q = q + 1)
                    if (the_mac.heard[p + q] !== wanted[8 * (size - 1 - q) +: 8]) same = 0;
                if (same) heard_text = 1;
            end
        end
    endfunction

    integer i;
    integer source, expected;
    integer errors = 0;

    initial begin
        wait (done);
        #(1_000_000);

        if (!heard_text({"l 01 0300", 8'd13, 8'd10}, 11) || the_mac.late || the_mac.broken) begin
            $display("FAIL: tessel, load command did not complete");
            errors = errors + 1;
        end

        source = $fopen("tessel-source.bin", "rb");
        if (!source) $fatal(1, "missing tessel-source.bin");
        i = 0;
        expected = $fgetc(source);
        while (expected >= 0 && i < 16'h7B00) begin
            if (dut.the_ram.cells[16'h0300 + i] !== expected[7:0]) begin
                if (errors < 10)
                    $display("FAIL: byte %0d is %02X, not %02X",
                             i, dut.the_ram.cells[16'h0300 + i], expected[7:0]);
                errors = errors + 1;
            end
            i = i + 1;
            expected = $fgetc(source);
        end
        if (i == 0 || expected >= 0) errors = errors + 1;
        $fclose(source);

        $display("%0d bytes typed by the Mac, %0d answers late, %0d bytes compared",
                 the_mac.count, the_mac.late, i);
        if (errors == 0)
            $display("PASS: tessel, all %0d bytes of tessel.bin are at $0300", i);
        else
            $fatal(1, "tessel, %0d check(s) wrong", errors);
        $finish;
    end

    initial begin
        #4_000_000_000;
        $fatal(1, "tessel still loading after 4 seconds of simulation");
    end
endmodule
