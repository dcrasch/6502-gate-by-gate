// Chapter 66, test bench for the whole computer: the monitor, the SD card
// reader, and a model of a card holding a filesystem (sdcard_model.v) built by
// tools/mkfs.py. The Mac of chapter 23 types build/session.txt, one key at a
// time, and listens.
//
// The card holds /prog.bin, six bytes of a program at $0300: A9 2A (LDA #$2A),
// 8D 00 80 (STA $8000), 60 (RTS). The session loads it twice, the second time
// with the command in small letters, tries a LOAD without a path, tries the
// same name in capitals, which the filesystem does not know, tries a name that
// is not there, tries a directory, and then runs the program.
//
// The test bench checks:
//   - every line the monitor echoes, and every answer, came back on the link;
//   - the command may be in either case, and is typed back in capitals;
//   - the path keeps its case: /prog.bin loads, /PROG.BIN does not;
//   - the answers are LOADED 0006 twice, ? once, ? Not found (twice) and
//     ? Directory;
//   - DIR and LS list the root, and a file is not a directory;
//   - the six bytes are at $0300, and nowhere else changed;
//   - 0300R runs them: the LEDs show $2A;
//   - read cell by cell, the screen shows all that the Mac heard.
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
    reg         go    = 1;      // the Mac may begin: it waits for the first prompt
    wire        done;

    timer #(.PERIOD(2)) step_timer (
        .clk   (clk),
        .pulse (step)
    );

    // The card's pins, and the model of a card on them.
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

    sdcard_model #(.FILE("card.hex")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    mac the_mac (
        .go   (go),
        .tx   (tx),
        .rx   (rx),
        .done (done)
    );

    // One tick every 40 ns, as for the pixel clock: the Mac's bits are timed
    // in nanoseconds. The Mac sends and hears at 230,400 bits a second.
    always #20 clk = ~clk;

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

    // The test bench's screen, as in chapters 18 to 23: a code for each cell.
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
            end else if (code == 8) begin
                if (col > 0) col = col - 1;
                else if (row > 0) begin row = row - 1; col = 39; end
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

    // Does the Mac hear this text, anywhere from a place in heard on? The
    // answer is where it begins, plus one; zero means it is not there.
    function integer heard_text;
        input integer from;
        input [8 * 40 - 1:0] wanted;    // the text, at the right, zeros on its left
        input integer size;
        integer p, q, same;
        begin
            heard_text = 0;
            for (p = from; p + size <= the_mac.count && heard_text == 0; p = p + 1) begin
                same = 1;
                for (q = 0; q < size; q = q + 1)
                    if (the_mac.heard[p + q] !== wanted[8 * (size - 1 - q) +: 8]) same = 0;
                if (same) heard_text = p + 1;
            end
        end
    endfunction

    localparam LIMIT = 20_000_000;

    integer cycle = 0;
    integer errors = 0;
    integer k, j, checks_wrong;
    integer stray_writes = 0;
    integer first_stray = -1;
    reg     finished = 0;

    always @(posedge clk) begin
        if (step && !finished) begin
            cycle = cycle + 1;
            if (write) begin
                // The monitor writes its page zero, the stack, its line, the
                // program's RAM, the LEDs, the serial link, the colors and the
                // bitmap. Nothing else is memory.
                if (!((address <= 16'h002A) ||
                      (address >= 16'h00E0 && address <= 16'h00FF) ||
                      (address >= 16'h0100 && address <= 16'h01FF) ||
                      (address >= 16'h0200 && address <= 16'h027F) ||
                      (address >= 16'h0300 && address <= 16'h7FFF) ||
                      address == 16'h8000 || address == 16'h8010 ||
                      address == 16'h8032 || address == 16'h8033 ||
                      address[15:10] == 6'b100111 ||
                      address[15:13] == 3'b101)) begin
                    if (first_stray < 0) first_stray = address;
                    stray_writes = stray_writes + 1;
                end
            end
        end
    end

    initial begin
        wait (done);
        #(1_000_000);       // a millisecond: no cursor yet
        finished = 1;

        $display("what the Mac heard, from the start (%0d bytes):", the_mac.count);
        $write("    |");
        for (k = 0; k < the_mac.count; k = k + 1) begin
            if (the_mac.heard[k] == 10) $write("\n    |");
            else if (the_mac.heard[k] != 13) $write("%c", the_mac.heard[k]);
        end
        $display("");

        checks_wrong = 0;
        j = heard_text(0, {"Our Own 6502, Gate by Gate", 8'd13, 8'd10}, 28);
        $display("the title is on the link: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"LOAD 0300 /prog.bin", 8'd13, 8'd10, "LOADED 0006", 8'd13, 8'd10}, 34);
        $display("the monitor loads /prog.bin and says LOADED 0006, the path in small letters as typed: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        k = heard_text(j + 33, {"LOAD 0300 /prog.bin", 8'd13, 8'd10, "LOADED 0006", 8'd13, 8'd10}, 34);
        $display("the command in small letters is accepted, and typed back in capitals: %0s", k ? "yes" : "NO");
        if (!k) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"LOAD 0300", 8'd13, 8'd10, "?", 8'd13, 8'd10}, 14);
        $display("a LOAD without a path is a mistake: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"LOAD 0300 /PROG.BIN", 8'd13, 8'd10, "? Not found", 8'd13, 8'd10}, 34);
        $display("the same name in capitals is not found, and is echoed in capitals: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"LOAD 0300 /missing.bin", 8'd13, 8'd10, "? Not found", 8'd13, 8'd10}, 37);
        $display("a name that is not there says ? Not found: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"LOAD 0300 /", 8'd13, 8'd10, "? Directory", 8'd13, 8'd10}, 26);
        $display("the root, a directory, says ? Directory: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"DIR", 8'd13, 8'd10, "prog.bin 0006", 8'd13, 8'd10}, 20);
        $display("DIR with no path lists the root: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"LS /", 8'd13, 8'd10, "prog.bin 0006", 8'd13, 8'd10}, 21);
        $display("LS, the other name, lists it too: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"DIR /prog.bin", 8'd13, 8'd10, "? Not a directory", 8'd13, 8'd10}, 34);
        $display("DIR on a file says ? Not a directory: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"DIR /missing", 8'd13, 8'd10, "? Not found", 8'd13, 8'd10}, 27);
        $display("DIR on a name that is not there says ? Not found: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"DIR X", 8'd13, 8'd10, "?", 8'd13, 8'd10}, 10);
        $display("DIR without a slash is a mistake: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;
        j = heard_text(0, {"0300R", 8'd13, 8'd10}, 7) && heard_text(0, "*", 1);
        $display("0300R runs the program and the prompt comes back: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;

        if (dut.the_ram.cells[16'h0300] !== 8'hA9 ||
            dut.the_ram.cells[16'h0301] !== 8'h2A ||
            dut.the_ram.cells[16'h0302] !== 8'h8D ||
            dut.the_ram.cells[16'h0303] !== 8'h00 ||
            dut.the_ram.cells[16'h0304] !== 8'h80 ||
            dut.the_ram.cells[16'h0305] !== 8'h60) begin
            $display("wrong: the six bytes of /prog.bin are not at $0300");
            checks_wrong = checks_wrong + 1;
        end
        j = 1;
        for (k = 16'h0306; k < 16'h8000; k = k + 1)
            if (dut.the_ram.cells[k] !== 8'h00) j = 0;
        $display("the RAM after the program's six bytes is still zero: %0s", j ? "yes" : "NO");
        if (!j) checks_wrong = checks_wrong + 1;

        $display("after 0300R, the LEDs show %0d ($2A in six bits)", leds);
        if (leds !== 6'h2A) checks_wrong = checks_wrong + 1;

        for (k = 0; k < 1000; k = k + 1) screen[k] = 32;
        col = 0;
        row = 0;
        for (k = 0; k < the_mac.count; k = k + 1) put(the_mac.heard[k]);
        $display("cycle %8d: the screen at the end:", cycle);
        read_screen;
        $display("    %0d cells of 1,000 differ from the screen expected from what the Mac heard", wrong_cells);

        $display("%0d lines typed, %0d answers late; %0d bytes heard, %0d without their stop bit; %0d writes where nothing should be written",
                 the_mac.lines, the_mac.late, the_mac.count, the_mac.broken, stray_writes);
        if (first_stray >= 0) $display("    the first at $%h", first_stray[15:0]);
        if (checks_wrong != 0 || wrong_cells != 0 || the_mac.late != 0 ||
            the_mac.broken != 0 || stray_writes != 0)
            errors = errors + 1;

        if (errors == 0)
            $display("PASS: computer, the monitor loaded /prog.bin, listed the card with DIR and LS, kept the case of names, refused a directory, and ran the program");
        else
            $display("FAIL: computer, %0d check(s) wrong", errors);
        $finish;
    end

    initial begin
        wait (cycle == LIMIT);
        $display("FAIL: computer, not finished after %0d cycles (the Mac had typed %0d lines); it heard:",
                 LIMIT, the_mac.lines);
        $write("    |");
        for (k = 0; k < the_mac.count; k = k + 1) begin
            if (the_mac.heard[k] == 10) $write("\n    |");
            else if (the_mac.heard[k] != 13) $write("%c", the_mac.heard[k]);
        end
        $display("");
        $finish;
    end
endmodule
