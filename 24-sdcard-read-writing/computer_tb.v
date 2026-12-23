// Chapter 24, test bench for the whole computer, with sdcard.s in the ROM, a
// model of an SD card on the card's pins (sdcard_model.v), and the Mac of
// chapter 19 listening on the serial link. Nobody types on the keyboard here.
//
// The card's first sector holds 0, 1, 2 ... 255, then again; sdcard.s brings
// the card up, reads the first ten bytes of that sector, and writes them on
// the screen, two hexadecimal digits each. The test bench checks:
//   - the card was brought up, and its kind is 3 (SDHCv2), on the LEDs;
//   - the program read the ten bytes, one read of $8030 for each, and asked
//     for the sector once, with one write at $8032;
//   - the Mac heard exactly the text the program writes;
//   - read cell by cell as an eye would, the screen shows that text, with the
//     font of the ROM, as the console writes it.
`timescale 1ns/1ns
module computer_tb;
    reg         clk   = 0;
    wire        step;
    wire [5:0]  leds;
    wire [15:0] address;
    wire [7:0]  data_in;
    wire [7:0]  data_out;
    wire        write;
    wire        rx;
    wire        tx;

    timer #(.PERIOD(2)) step_timer (
        .clk   (clk),
        .pulse (step)
    );

    // The card's pins, and the model of a card on them. The model drives the
    // command line only while it answers; the rest of the time the computer
    // does, as on the board.
    wire sd_clk;
    wire sd_cmd;
    wire sd_dat0;
    wire sd_dat1;
    wire sd_dat2;
    wire sd_dat3;
    wire sdcmd_drive;
    wire sdcmd_out;
    assign sd_cmd = sdcmd_drive ? sdcmd_out : 1'bz;

    // CLK_DIV = 0 and SIMULATE = 1: the card comes up in a moment of
    // simulation instead of a second of real time.
    computer #(.SD_CLK_DIV(3'd0), .SD_SIMULATE(1)) dut (
        .clk            (clk),
        .reset          (1'b0),
        .step           (step),
        .irq            (1'b0),     // nothing asks for IRQ
        .nmi            (1'b0),     // nobody presses S2
        .leds           (leds),
        .address        (address),
        .data_in        (data_in),
        .data_out       (data_out),
        .write          (write),
        .bitmap_address (13'd0),    // no display in this test bench
        .bitmap_byte    (),
        .colors_address (10'd0),
        .colors_byte    (),
        .rx             (rx),
        .tx             (tx),
        .keyboard       (1'b1),     // the keyboard's wire, at rest
        .sd_clk         (sd_clk),
        .sd_cmd         (sd_cmd),
        .sd_dat0        (sd_dat0),
        .sd_dat1        (sd_dat1),
        .sd_dat2        (sd_dat2),
        .sd_dat3        (sd_dat3)
    );

    sdcard_model card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    // One tick every 40 ns, as for the pixel clock: the Mac's bits are timed
    // in nanoseconds. The Mac only listens: the program sends it what it
    // writes on the screen.
    always #20 clk = ~clk;

    localparam BIT = 8760;      // 219 ticks of the 40 ns clock for one bit, as the transmitter
    reg [7:0] heard [0:8191];
    integer   count  = 0;
    integer   broken = 0;
    reg [7:0] byte_heard;
    integer   k;

    initial begin
        forever begin
            @(negedge tx);
            #(BIT / 2);
            if (tx == 0) begin
                for (k = 0; k < 8; k = k + 1) begin
                    #(BIT);
                    byte_heard[k] = tx;
                end
                #(BIT);
                if (tx !== 1) broken = broken + 1;
                heard[count] = byte_heard;
                count = count + 1;
            end
        end
    end

    // In the chip the memories start at zero; in the simulator they start
    // unknown. The test bench does what the chip does.
    integer n;
    initial begin
        for (n = 0; n < 32768; n = n + 1) dut.the_ram.cells[n] = 8'h00;
        for (n = 0; n < 8192; n = n + 1) dut.the_bitmap.cells[n] = 8'h00;
        for (n = 0; n < 1024; n = n + 1) dut.the_colors.cells[n] = 8'h00;
    end

    // The font begins the ROM: the letter for the code C is at cell 8 x (C - 32).
    function [7:0] font;
        input integer code;
        input integer line;
        font = dut.the_rom.cells[8 * (code - 32) + line];
    endfunction

    // The test bench's screen, as in chapters 18 to 20: a code for each cell.
    reg [7:0] screen [0:999];
    integer   col = 0;
    integer   row = 0;

    task down;
        integer j;
        begin
            if (row < 24) begin
                row = row + 1;
            end else begin
                for (j = 0; j < 960; j = j + 1) screen[j] = screen[j + 40];
                for (j = 960; j < 1000; j = j + 1) screen[j] = 32;
            end
        end
    endtask

    task put;
        input integer code;
        begin
            if (code == 13) begin
                col = 0;
            end else if (code == 10) begin
                down;
            end else if (code >= 32 && code <= 126) begin
                screen[row * 40 + col] = code;
                col = col + 1;
                if (col == 40) begin
                    col = 0;
                    down;
                end
            end
        end
    endtask

    // Read the bitmap cell by cell: each cell must hold the letter of the
    // test bench's screen. Write what is there: a ? if no letter of the font.
    integer wrong_cells;
    task read_screen;
        integer r, c, line, code, found;
        reg     same;
        begin
            wrong_cells = 0;
            for (r = 0; r < 25; r = r + 1) begin
                $write("    |");
                for (c = 0; c < 40; c = c + 1) begin
                    same = 1;
                    for (line = 0; line < 8; line = line + 1)
                        if (dut.the_bitmap.cells[r * 320 + line * 40 + c] !== font(screen[r * 40 + c], line)) same = 0;
                    if (!same) wrong_cells = wrong_cells + 1;
                    found = 0;
                    for (code = 32; code < 127 && found == 0; code = code + 1) begin
                        same = 1;
                        for (line = 0; line < 8; line = line + 1)
                            if (dut.the_bitmap.cells[r * 320 + line * 40 + c] !== font(code, line)) same = 0;
                        if (same) found = code;
                    end
                    $write("%c", found ? found : "?");
                end
                $display("|");
            end
        end
    endtask

    // The text the program writes: the title, then the first ten bytes of the
    // card's first sector, two hexadecimal digits each, a space between.
    reg [7:0] text [0:127];
    integer   length = 0;
    task put_text;
        input [8 * 40 - 1:0] words;
        integer j;
        begin
            for (j = 39; j >= 0; j = j - 1)
                if (words[8 * j +: 8] != 0) begin
                    text[length] = words[8 * j +: 8];
                    length = length + 1;
                end
        end
    endtask

    // Counters on the bus: how the program used the card's three addresses.
    integer reads_data  = 0;    // reads of $8030: one for each byte taken
    integer writes_start = 0;   // writes at $8032: one, asking for the sector
    integer cycle       = 0;
    integer errors      = 0;

    always @(posedge clk) begin
        if (step) begin
            cycle = cycle + 1;
            if (!write && address == 16'h8030) reads_data = reads_data + 1;
            if (write && address == 16'h8032) writes_start = writes_start + 1;
        end
    end

    localparam LIMIT = 2_000_000;

    integer checks_wrong;
    integer j;
    initial begin
        // What the program should write, byte for byte.
        put_text("Our Own 6502, Gate by Gate");
        text[length] = 13; length = length + 1;
        text[length] = 10; length = length + 1;
        put_text("Chapter 24: Reading the SD Card");
        text[length] = 13; length = length + 1;
        text[length] = 10; length = length + 1;
        text[length] = 13; length = length + 1;
        text[length] = 10; length = length + 1;
        put_text("First sector: ");
        put_text("00 01 02 03 04 05 06 07 08 09");
        text[length] = 13; length = length + 1;
        text[length] = 10; length = length + 1;

        // Wait until the Mac has heard the whole text, or the limit.
        wait (count >= length || cycle == LIMIT);
        #(1000);        // the last letter reaches the screen a moment later
        $display("cycle %8d: the Mac heard %0d bytes, %0d expected", cycle, count, length);

        checks_wrong = 0;
        if (count != length) begin
            $display("wrong: the Mac heard %0d bytes, expected %0d", count, length);
            checks_wrong = checks_wrong + 1;
        end
        j = 0;
        for (k = 0; k < length && k < count; k = k + 1)
            if (heard[k] !== text[k]) j = j + 1;
        $display("the Mac heard the text the program writes: %0s", j ? "NO" : "yes");
        if (j) checks_wrong = checks_wrong + 1;
        if (broken != 0) begin
            $display("wrong: the Mac heard %0d bytes without their stop bit", broken);
            checks_wrong = checks_wrong + 1;
        end

        $display("reads of $8030: %0d (one for each of the ten bytes); writes at $8032: %0d",
                 reads_data, writes_start);
        if (reads_data != 10 || writes_start != 1) checks_wrong = checks_wrong + 1;

        $display("the LEDs show %0d, the kind of card (3 is SDHCv2)", leds);
        if (leds !== 3) checks_wrong = checks_wrong + 1;

        // The screen, cell by cell.
        for (k = 0; k < 1000; k = k + 1) screen[k] = 32;
        col = 0;
        row = 0;
        for (k = 0; k < length; k = k + 1) put(text[k]);
        $display("cycle %8d: the screen at the end:", cycle);
        read_screen;
        $display("    %0d cells of 1,000 differ from the screen expected from the text", wrong_cells);

        if (checks_wrong != 0 || wrong_cells != 0)
            errors = errors + 1;
        if (errors == 0)
            $display("PASS: computer, the SD card came up, sdcard.s read the first ten bytes of its first sector, and the screen shows them");
        else
            $display("FAIL: computer, %0d check(s) wrong", errors);
        $finish;
    end

    initial begin
        wait (cycle == LIMIT && count < length);
        $display("FAIL: computer, not finished after %0d cycles; the Mac heard %0d bytes:", LIMIT, count);
        $write("    |");
        for (k = 0; k < count; k = k + 1) begin
            if (heard[k] == 10) $write("\n    |");
            else if (heard[k] != 13) $write("%c", heard[k]);
        end
        $display("");
        $finish;
    end
endmodule
