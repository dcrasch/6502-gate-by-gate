// Chapter 66, test bench for the SD card: sdcard.v and its model of a card.
// It selects sectors at $8033-$8036 and requests each one at $8032. It
// checks the CMD17 address and all 512 bytes, including for sectors with
// the same low byte and different high bytes.
`timescale 1ns/1ns
module sdcard_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 0;
    reg step  = 1;      // a cycle every tick: the ports act on step

    reg       data_sel   = 0;
    reg       status_sel = 0;
    reg       start_sel  = 0;
    reg [3:0] sector_sel = 0;
    reg       write      = 0;
    reg [7:0] data_out   = 0;
    wire [7:0] data_in;

    wire sd_clk;
    wire sd_cmd;
    wire sd_dat0;
    wire sd_dat1;
    wire sd_dat2;
    wire sd_dat3;

    sdcard #(.CLK_DIV(3'd0), .SIMULATE(1)) dut (
        .clk            (clk),
        .reset          (reset),
        .step           (step),
        .data_selected  (data_sel),
        .status_selected(status_sel),
        .start_selected (start_sel),
        .sector_selected(sector_sel),
        .write          (write),
        .data_out       (data_out),
        .data_in        (data_in),
        .sd_clk         (sd_clk),
        .sd_cmd         (sd_cmd),
        .sd_dat0        (sd_dat0),
        .sd_dat1        (sd_dat1),
        .sd_dat2        (sd_dat2),
        .sd_dat3        (sd_dat3)
    );

    wire sdcmd_drive;
    wire sdcmd_out;
    assign sd_cmd = sdcmd_drive ? sdcmd_out : 1'bz;

    sdcard_model card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    // Reading $8030 or $8031: hold the address for one cycle, take the byte.
    task read_reg;
        input  [1:0] which;
        output [7:0] value;
        begin
            @(negedge clk);
            data_sel   = (which == 2'd0);
            status_sel = (which == 2'd1);
            write      = 1'b0;
            #1 value = data_in;
            @(posedge clk);
            @(negedge clk);
            data_sel = 1'b0; status_sel = 1'b0;
        end
    endtask

    integer errors = 0;

    // The four selector ports are write-only and act at the end of a cycle.
    task sector_access;
        input [1:0] which;
        input [7:0] byte_out;
        input       do_write;
        input       do_step;
        begin
            @(negedge clk);
            sector_sel = 4'b0001 << which;
            write = do_write;
            step = do_step;
            data_out = byte_out;
            #1;
            if (!do_write && data_in !== 8'h00) begin
                $display("FAIL: selector port %0d returned %02x instead of zero", which, data_in);
                errors = errors + 1;
            end
            @(negedge clk);
            sector_sel = 4'b0000;
            write = 1'b0;
            step = 1'b1;
        end
    endtask

    task choose_sector;
        input [31:0] number;
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1)
                sector_access(i[1:0], number[8*i +: 8], 1'b1, 1'b1);
        end
    endtask

    // Writing $8032: start reading the chosen sector.
    task start_read;
        begin
            @(negedge clk);
            start_sel = 1'b1; write = 1'b1; data_out = 8'h00;
            @(posedge clk);
            @(negedge clk);
            start_sel = 1'b0; write = 1'b0;
        end
    endtask

    // Request the currently selected sector. Check the address sent on the
    // SD bus as well as every byte returned through the CPU's data port.
    task check_sector;
        input [31:0] number;
        integer     i;
        integer     polls;
        reg [7:0]   status;
        reg [7:0]   byte_read;
        reg [7:0]   expected;
        begin
            start_read;
            polls = 0;
            read_reg(2'd1, status);
            if (status[7:6] !== 2'b01) begin
                $display("FAIL: sector %08x did not enter busy state (status %02x)", number, status);
                errors = errors + 1;
            end
            while (status[7] !== 1'b1 && polls < 100000) begin
                polls = polls + 1;
                read_reg(2'd1, status);
            end
            if (status !== 8'h83) begin
                $display("FAIL: sector %08x did not become ready as SDHCv2 (status %02x)", number, status);
                errors = errors + 1;
            end else begin
                if (card.sector_index !== number) begin
                    $display("FAIL: CMD17 requested %08x instead of %08x", card.sector_index, number);
                    errors = errors + 1;
                end
                for (i = 0; i < 512; i = i + 1) begin
                    read_reg(2'd0, byte_read);
                    expected = (number >= 32'd128 && i < 4) ? number[8*i +: 8] : i[7:0];
                    if (byte_read !== expected) begin
                        if (errors < 6)
                            $display("FAIL: sector %08x byte %0d is %02x, not %02x",
                                     number, i, byte_read, expected);
                        errors = errors + 1;
                    end
                end
                read_reg(2'd1, status);
                if (status !== 8'h03) begin
                    $display("FAIL: sector %08x still ready after 512 reads (status %02x)", number, status);
                    errors = errors + 1;
                end
            end
        end
    endtask

    initial begin
        reset = 1'b1;
        #40 reset = 1'b0;

        check_sector(32'd0);
        sector_access(2'd0, 8'h07, 1'b1, 1'b1); // the old $8033-only API
        check_sector(32'h00000007);
        sector_access(2'd1, 8'h01, 1'b1, 1'b1);
        check_sector(32'h00000107);

        choose_sector(32'h89ab0107);
        sector_access(2'd3, 8'h00, 1'b1, 1'b0); // an unfinished write is ignored
        sector_access(2'd2, 8'h00, 1'b0, 1'b1); // a read cannot change selection
        check_sector(32'h89ab0107);
        sector_access(2'd0, 8'hff, 1'b1, 1'b1); // $8033 leaves high bytes alone
        check_sector(32'h89ab01ff);
        choose_sector(32'hffffffff);
        check_sector(32'hffffffff);

        // Reset clears all four bytes without the CPU having to rewrite them.
        reset = 1'b1;
        #40 reset = 1'b0;
        check_sector(32'd0);

        if (errors != 0) $fatal(1, "sdcard, %0d check(s) wrong", errors);
        $display("PASS: sdcard read every byte at low and high 32-bit sector addresses, including after reset");
        $finish;
    end

    initial begin
        #500000000;
        $fatal(1, "sdcard, not finished");
    end
endmodule
