// Chapter 66, test bench for the real program: the card holds tessel.bin,
// 22,037 bytes of 6502 machine code from chapter 65, linked at $0300. The Mac
// types the one line that loads it, and the test bench compares every byte in
// the RAM with the file.
//
// build/tessel.hex is made from ../65-write-and-run-c-code/build/tessel.bin by
// tools/mkfs.py; the file's payload begins at offset 20: the root header is
// four bytes, its one pointer two, the file's header four, and its name
// "tessel.bin" ten bytes and a 0.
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

    localparam LENGTH = 22037;
    localparam BASE   = 20;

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

    sdcard_model #(.FILE("tessel.hex")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    mac #(.FILE("tessel.txt")) the_mac (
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
    integer errors = 0;

    initial begin
        wait (done);
        #(1_000_000);

        if (!heard_text({"LOAD 0300 /tessel.bin", 8'd13, 8'd10, "LOADED 5615", 8'd13, 8'd10}, 36)) begin
            $display("FAIL: tessel, the monitor did not say LOADED 5615");
            errors = errors + 1;
        end

        for (i = 0; i < LENGTH; i = i + 1)
            if (dut.the_ram.cells[16'h0300 + i] !== card.card[BASE + i]) begin
                if (errors < 10)
                    $display("FAIL: byte %0d is %02X, not %02X",
                             i, dut.the_ram.cells[16'h0300 + i], card.card[BASE + i]);
                errors = errors + 1;
            end

        $display("%0d bytes typed by the Mac, %0d answers late, %0d bytes compared",
                 the_mac.count, the_mac.late, LENGTH);
        if (errors == 0)
            $display("PASS: tessel, all %0d bytes of /tessel.bin are at $0300", LENGTH);
        else
            $display("FAIL: tessel, %0d check(s) wrong", errors);
        $finish;
    end

    initial begin
        #4_000_000_000;
        $display("FAIL: tessel, still loading after 4 seconds of simulation");
        $finish;
    end
endmodule
