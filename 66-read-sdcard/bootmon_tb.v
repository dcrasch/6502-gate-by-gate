// End-to-end bootmon65 monitor and FAT32 test using a real FAT32 disk image.
// The same test runs on a superfloppy and on an MBR partition at LBA 2048.
`timescale 1ns/1ns
module bootmon_tb;
    parameter IMAGE = "fat-test.img";
    reg clk = 0;
    wire step, rx, tx, done;
    wire [5:0] leds;
    wire [15:0] address;
    wire [7:0] data_in, data_out;
    wire write;
    wire sd_clk, sd_cmd, sd_dat0, sd_dat1, sd_dat2, sd_dat3;
    wire sdcmd_drive, sdcmd_out;
    assign sd_cmd = sdcmd_drive ? sdcmd_out : 1'bz;

    timer #(.PERIOD(2)) step_timer (.clk(clk), .pulse(step));
    computer #(.SD_CLK_DIV(3'd0), .SD_SIMULATE(1)) dut (
        .clk(clk), .reset(1'b0), .step(step), .irq(1'b0), .nmi(1'b0),
        .leds(leds), .address(address), .data_in(data_in), .data_out(data_out),
        .write(write), .bitmap_address(13'd0), .bitmap_byte(),
        .colors_address(10'd0), .colors_byte(), .rx(rx), .tx(tx),
        .keyboard(1'b1), .sd_clk(sd_clk), .sd_cmd(sd_cmd),
        .sd_dat0(sd_dat0), .sd_dat1(sd_dat1), .sd_dat2(sd_dat2), .sd_dat3(sd_dat3)
    );
    sdcard_model #(.BINARY_FILE(IMAGE)) card (
        .sdclk(sd_clk), .sdcmd_in(sd_cmd), .sdcmd_drive(sdcmd_drive),
        .sdcmd_out(sdcmd_out), .sd_dat0(sd_dat0)
    );
    mac #(.FILE("bootmon.txt"), .PROMPT(".")) the_mac (
        .go(1'b1), .tx(tx), .rx(rx), .done(done)
    );
    always #20 clk = ~clk;

    integer n;
    initial begin
        for (n = 0; n < 32768; n = n + 1) dut.the_ram.cells[n] = 0;
        for (n = 0; n < 8192; n = n + 1) dut.the_bitmap.cells[n] = 0;
        for (n = 0; n < 1024; n = n + 1) dut.the_colors.cells[n] = 0;
    end

    function integer contains;
        input integer first, last;
        input [8*64-1:0] text;
        input integer length;
        integer i, j, same;
        begin
            contains = 0;
            for (i = first; i + length <= last; i = i + 1) begin
                same = 1;
                for (j = 0; j < length; j = j + 1)
                    if (the_mac.heard[i+j] !== text[8*(length-1-j) +: 8]) same = 0;
                if (same) contains = 1;
            end
        end
    endfunction

    integer f, b, i, errors;
    initial begin
        wait(done);
        #1000000;
        $display("bootmon output (%0s):", IMAGE);
        for (i = 0; i < the_mac.count; i = i + 1) $write("%c", the_mac.heard[i]);
        $display("");
        errors = 0;
        if (the_mac.lines != 12 || the_mac.late || the_mac.broken) begin
            $display("FAIL: serial session: %0d lines, %0d late, %0d broken", the_mac.lines, the_mac.late, the_mac.broken);
            errors = errors + 1;
        end
        if (!contains(the_mac.typed_at[0], the_mac.ready_at[0], "PROG", 4)) begin
            $display("FAIL: directory listing did not include PROG");
            errors = errors + 1;
        end
        if (contains(the_mac.typed_at[1], the_mac.ready_at[1], "?", 1)) begin
            $display("FAIL: loading first file reported an error");
            errors = errors + 1;
        end
        if (!contains(the_mac.typed_at[3], the_mac.ready_at[3], "?", 1) ||
            !contains(the_mac.typed_at[4], the_mac.ready_at[4], "?", 1)) begin
            $display("FAIL: oversized/missing file was not rejected");
            errors = errors + 1;
        end
        if (!contains(the_mac.typed_at[5], the_mac.ready_at[5], "LOADED 0000", 11)) begin
            $display("FAIL: empty file did not load as zero bytes");
            errors = errors + 1;
        end
        if (!contains(the_mac.typed_at[8], the_mac.ready_at[8], ": 0A00 55 AA", 12) ||
            !contains(the_mac.typed_at[10], the_mac.ready_at[10], ": 0A00 FF FF", 12) ||
            !contains(the_mac.typed_at[11], the_mac.ready_at[11], "pc", 2)) begin
            $display("FAIL: monitor store/dump/clear/register commands");
            errors = errors + 1;
        end
        f = $fopen("fat-prog.bin", "rb");
        if (!f) $fatal(1, "missing expected program");
        for (i = 0; i < 1506; i = i + 1) begin
            b = $fgetc(f);
            if (dut.the_ram.cells[16'h0300+i] !== b[7:0]) begin
                if (errors < 10) $display("FAIL: byte %0d: got %02x expected %02x", i, dut.the_ram.cells[16'h0300+i], b[7:0]);
                errors = errors + 1;
            end
        end
        $fclose(f);
        if (leds !== 6'h2a) begin
            $display("FAIL: loaded program did not run; LEDs = %h", leds);
            errors = errors + 1;
        end
        if (errors) $fatal(1, "bootmon: %0d failure(s)", errors);
        $display("PASS: bootmon, FAT32 list/load, rejection and execution (%0s)", IMAGE);
        $finish;
    end
    initial begin
        #4000000000;
        $fatal(1, "bootmon timed out after %0d lines", the_mac.lines);
    end
endmodule
