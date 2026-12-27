// Chapter 67, test bench for board.v: what goes onto the board, pins and all.
// The PLL, the serializers and the pairs of pins are parts of the chip that
// the simulator does not know. The test bench gives it four stand-ins, at the
// end of this file, as in chapters 17 to 20. The rest is board.v as it is:
// one cycle of the processor every two ticks of the pixel clock, the six pins
// of the LEDs upside down (an LED is lit when its pin is LOW), button S2 on
// NMI, button S1 the reset, the two pins of the serial link, where the Mac
// types and listens, and the six pins of the SD card socket, where a model of
// a card answers (sdcard_model.v).
//
// The Mac types build/board.txt: it loads the first FAT32 file and runs it.
// The program writes $2A at $8000, so the LEDs show it. The test bench checks
// the text on pin 69, the LEDs, that no step is late, and that S1 starts the
// monitor again and sends the title again.
`timescale 1ns/1ns
module board_tb;
    reg        clk  = 0;
    reg        btn1 = 0;
    reg        btn2 = 0;
    wire       uart_tx;
    wire [5:0] led;
    wire       tmds_clk_p;
    wire       tmds_clk_n;
    wire [2:0] tmds_d_p;
    wire [2:0] tmds_d_n;

    // The SD card's pins, and a model of a card on them.
    wire sd_clk;
    wire sd_cmd;
    wire sd_dat0;
    wire sd_dat1;
    wire sd_dat2;
    wire sd_dat3;
    wire sdcmd_drive;
    wire sdcmd_out;
    assign sd_cmd = sdcmd_drive ? sdcmd_out : 1'bz;

    // The Mac: it types, and it listens on pin 69.
    reg  go = 1;
    wire done;
    wire mac_rx;

    mac #(.FILE("board.txt"), .PROMPT(".")) the_mac (
        .go   (go),
        .tx   (uart_tx),
        .rx   (mac_rx),
        .done (done)
    );

    top dut (
        .clk         (clk),
        .btn1        (btn1),
        .btn2        (btn2),
        .uart_rx     (mac_rx),      // from the Mac, on pin 70
        .uart_tx     (uart_tx),
        .keyboard_rx (1'b1),        // pin 42, the keyboard's wire, at rest
        .sd_clk      (sd_clk),
        .sd_cmd      (sd_cmd),
        .sd_dat0     (sd_dat0),
        .sd_dat1     (sd_dat1),
        .sd_dat2     (sd_dat2),
        .sd_dat3     (sd_dat3),
        .led         (led),
        .tmds_clk_p  (tmds_clk_p),
        .tmds_clk_n  (tmds_clk_n),
        .tmds_d_p    (tmds_d_p),
        .tmds_d_n    (tmds_d_n)
    );

    // A card comes up in a moment of simulation, not a second of real time:
    // the board keeps CLK_DIV = 1 and SIMULATE = 0.
    defparam dut.our_computer.SD_CLK_DIV = 3'd0;
    defparam dut.our_computer.SD_SIMULATE = 1;

    sdcard_model #(.BINARY_FILE("fat-test.img")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    // One tick (rising edge) every 40 ns, as for the pixel clock.
    always #20 clk = ~clk;

    // In the chip the memories start at zero; in the simulator they start unknown.
    integer n;
    initial begin
        for (n = 0; n < 32768; n = n + 1) dut.our_computer.the_ram.cells[n] = 8'h00;
        for (n = 0; n < 8192; n = n + 1) dut.our_computer.the_bitmap.cells[n] = 8'h00;
        for (n = 0; n < 1024; n = n + 1) dut.our_computer.the_colors.cells[n] = 8'h00;
    end

    // What the test bench watches, inside the board: the pixel clock, the
    // steps of the timer, and the bus of the computer.
    wire        pixel_clk;
    wire [15:0] address;
    wire        write;
    assign pixel_clk = dut.pixel_clk;
    assign address   = dut.our_computer.address;
    assign write     = dut.our_computer.write;

    integer ticks     = 0;
    integer last_step = 0;
    integer gaps      = 0;      // steps that did not come two ticks after the one before
    integer painted   = 0;      // writes at $9C00, the first cell of the colors
    integer errors    = 0;

    always @(posedge pixel_clk) begin
        ticks = ticks + 1;
        if (dut.step) begin
            if (last_step != 0 && ticks - last_step != 2) gaps = gaps + 1;
            last_step = ticks;
        end
    end

    always @(negedge pixel_clk) begin
        if (dut.step && ~dut.reset && address == 16'h9C00 && write)
            painted = painted + 1;
    end

    // Does the Mac hear this text, anywhere from a place in heard on?
    function heard_text;
        input integer from;
        input [8 * 40 - 1:0] wanted;
        input integer size;
        integer p, q, same;
        begin
            heard_text = 0;
            for (p = from; p + size <= the_mac.count && !heard_text; p = p + 1) begin
                same = 1;
                for (q = 0; q < size; q = q + 1)
                    if (the_mac.heard[p + q] !== wanted[8 * (size - 1 - q) +: 8]) same = 0;
                if (same) heard_text = 1;
            end
        end
    endfunction

    integer j, checks_wrong;
    integer painted_before;
    integer heard_before;

    initial begin
        wait (done);
        #(1_000_000);

        checks_wrong = 0;
        j = heard_text(0, {"Our Own 6502, Gate by Gate", 8'd13, 8'd10}, 28);
        $display("tick %8d: the title is on pin 69: %0s", ticks, j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;

        j = heard_text(0, {"l 01 0300", 8'd13, 8'd10}, 11);
        $display("the load command was echoed: %0s", j ? "yes" : "NO");
        if (!j || dut.our_computer.the_ram.cells[16'h0300] !== 8'hA9 ||
            dut.our_computer.the_ram.cells[16'h0301] !== 8'h2A ||
            dut.our_computer.the_ram.cells[16'h0305] !== 8'h00)
            checks_wrong = checks_wrong + 1;

        $display("the LEDs show %b on their pins ($2A, upside down)", led);
        if (led !== ~6'h2A) checks_wrong = checks_wrong + 1;

        $display("%0d lines typed, %0d answers late; %0d bytes heard, %0d without their stop bit",
                 the_mac.lines, the_mac.late, the_mac.count, the_mac.broken);
        if (the_mac.late != 0 || the_mac.broken != 0) checks_wrong = checks_wrong + 1;

        // S1 held: everything freezes. Let go: the monitor starts again.
        #(100 * 40);
        btn1 = 1;
        $display("tick %8d: S1 held", ticks);
        #(2000 * 40);
        painted_before = painted;
        heard_before = the_mac.count;
        btn1 = 0;
        $display("tick %8d: S1 let go", ticks);

        wait (the_mac.count >= heard_before + 28 || ticks > 19_500_000);
        #(2000 * 40);
        j = heard_text(heard_before, {"Our Own 6502, Gate by Gate", 8'd13, 8'd10}, 28);
        $display("tick %8d: after S1 the Mac heard %0d bytes, and the title again: %0s",
                 ticks, the_mac.count - heard_before, j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        if (painted == painted_before) begin
            $display("wrong: after S1 the colors are not painted again");
            checks_wrong = checks_wrong + 1;
        end
        if (gaps != 0) begin
            $display("wrong: %0d steps did not come two ticks after the one before", gaps);
            checks_wrong = checks_wrong + 1;
        end

        if (checks_wrong == 0) begin
            $display("PASS: board, one cycle every two ticks of the pixel clock; the SD card on its six pins; the program loaded from it; every byte to the Mac through pin 69; S1 starts everything again");
            $finish;
        end else begin
            $display("FAIL: board, %0d check(s) wrong", checks_wrong);
            $fatal;
        end
    end

    // A limit, as in every test bench of a processor.
    initial begin
        #(20_000_000 * 40);
        $display("FAIL: board, still running after 20 million ticks");
        $fatal;
    end
endmodule

// The stand-ins for the parts of the chip that the simulator does not know.
// They keep the names and the pins of the real ones, so that board.v, pll.v
// and serializer.v are used as they are.

// The PLL: no multiplication; its output is its input, and it says it is
// locked after ten ticks.
module rPLL (CLKOUT, CLKOUTP, CLKOUTD, CLKOUTD3, LOCK, CLKIN, CLKFB, FBDSEL, IDSEL, ODSEL, DUTYDA, PSDA, FDLY,
             RESET, RESET_P);
    parameter FCLKIN    = "27";
    parameter IDIV_SEL  = 0;
    parameter FBDIV_SEL = 0;
    parameter ODIV_SEL  = 8;
    input  CLKIN, CLKFB, RESET, RESET_P;
    input  [5:0] FBDSEL, IDSEL, ODSEL;
    input  [3:0] DUTYDA, PSDA, FDLY;
    output CLKOUT, CLKOUTP, CLKOUTD, CLKOUTD3;
    output reg LOCK = 0;
    integer count = 0;
    always @(posedge CLKIN) begin
        if (count < 10) count = count + 1;
        else LOCK <= 1;
    end
    assign CLKOUT   = CLKIN;
    assign CLKOUTP  = 1'b0;
    assign CLKOUTD  = 1'b0;
    assign CLKOUTD3 = 1'b0;
endmodule

// The divider: no division; its output is its input, once RESETN is 1.
module CLKDIV (CLKOUT, HCLKIN, RESETN, CALIB);
    parameter DIV_MODE = "2";
    input  HCLKIN, RESETN, CALIB;
    output CLKOUT;
    assign CLKOUT = HCLKIN & RESETN;
endmodule

// The serializer: it sends nothing.
module OSER10 (D9, D8, D7, D6, D5, D4, D3, D2, D1, D0, FCLK, PCLK, RESET, Q);
    input  D9, D8, D7, D6, D5, D4, D3, D2, D1, D0, FCLK, PCLK, RESET;
    output Q;
    assign Q = 1'b0;
endmodule

// A pair of pins: the signal, and its opposite.
module TLVDS_OBUF (I, O, OB);
    input  I;
    output O, OB;
    assign O  = I;
    assign OB = ~I;
endmodule
