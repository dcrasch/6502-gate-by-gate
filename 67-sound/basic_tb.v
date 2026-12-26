// Chapter 66, test bench for the BASIC from the card: the card holds
// basic.bin, chapter 23's Microsoft BASIC linked for the RAM at $0300, and
// tessel.bin. The Mac loads the BASIC and starts it, then answers the two
// questions the BASIC asks at the start: A at MEMORY SIZE?, which makes it
// say who wrote it, and a Return at each question, which takes the memory it
// finds and the width of our screen. Then it asks the BASIC for 2+2.
//
// build/fs.hex is made from build/fs.img, which tools/mkfs.py builds from
// build/basic.bin and chapter 65's tessel.bin.
`timescale 1ns/1ns
module basic_tb;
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

    // The BASIC's program's room starts at $2500; the memory it finds ends at
    // $8000, where the LEDs are, so it has $8000 - $2501 bytes to give.
    localparam BYTES_FREE = 16'h8000 - 16'h2501;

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

    sdcard_model #(.FILE("fs.hex")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    // BLIND: the BASIC's questions end in "? ", not in the monitor's "*".
    mac #(.FILE("basic.txt"), .BLIND(1), .QUIET(50_000_000)) the_mac (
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

    reg [8 * 40 - 1:0] wanted;
    integer errors = 0;
    integer j;

    initial begin
        wait (done);
        #(1_000_000);

        j = heard_text({"LOAD 0300 /basic.bin", 8'd13, 8'd10, "LOADED 212B", 8'd13, 8'd10}, 35);
        $display("the card holds /basic.bin, and LOAD says LOADED 212B: %0s", j ? "yes" : "NO");
        if (!j) errors = errors + 1;

        j = heard_text("MEMORY SIZE? ", 13);
        $display("the BASIC starts and asks MEMORY SIZE?: %0s", j ? "yes" : "NO");
        if (!j) errors = errors + 1;

        j = heard_text("WRITTEN BY WEILAND & GATES", 26);
        $display("A at MEMORY SIZE? makes it say who wrote it: %0s", j ? "yes" : "NO");
        if (!j) errors = errors + 1;

        $sformat(wanted, " %0d BYTES FREE", BYTES_FREE);
        j = heard_text(wanted, 17);
        $display("it finds the RAM above its code, and says %0d BYTES FREE: %0s",
                 BYTES_FREE, j ? "yes" : "NO");
        if (!j) errors = errors + 1;

        j = heard_text({"PRINT 2+2", 8'd13, 8'd10, " 4 ", 8'd13, 8'd10}, 16);
        $display("PRINT 2+2 gives 4: %0s", j ? "yes" : "NO");
        if (!j) errors = errors + 1;

        $display("%0d bytes typed by the Mac, %0d answers late, %0d bytes heard",
                 the_mac.count, the_mac.late, the_mac.count);
        if (errors == 0)
            $display("PASS: basic, the card's BASIC loaded, found the RAM and answered PRINT 2+2");
        else begin
            $display("FAIL: basic, %0d check(s) wrong; the Mac heard:", errors);
            for (j = 0; j < the_mac.count && j < 400; j = j + 1)
                if (the_mac.heard[j] == 13) $write("<CR>");
                else if (the_mac.heard[j] == 10) $write("<LF>");
                else $write("%c", the_mac.heard[j]);
            $write("\n");
        end
        $finish;
    end

    initial begin
        #8_000_000_000;
        $display("FAIL: basic, still running after 8 seconds of simulation");
        $finish;
    end
endmodule
