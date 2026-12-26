// Chapter 66, test bench for the SD card: sdcard.v and its model of a card.
// It selects a sector at $8033, starts the reading of it at $8032, waits for
// the card to come up and for the sector to arrive, and then reads all 512
// bytes and checks them. Without a file of its own the model holds 0, 1, 2 ...
// 255, then again, through all 128 sectors: byte n of the card holds n.
`timescale 1ns/1ns
module sdcard_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg reset = 0;
    reg step  = 1;      // a cycle every tick: the ports act on step

    reg       data_sel   = 0;
    reg       status_sel = 0;
    reg       start_sel  = 0;
    reg       sector_sel = 0;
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

    // Writing $8033: choose the sector for the next read.
    task choose_sector;
        input [7:0] number;
        begin
            @(negedge clk);
            sector_sel = 1'b1; write = 1'b1; data_out = number;
            @(posedge clk);
            @(negedge clk);
            sector_sel = 1'b0; write = 1'b0;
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

    integer errors = 0;

    // A sector: choose it, start it, wait for it. Then read and check its 512
    // bytes. The model's card holds n in byte n, so sector s begins at s*512.
    task check_sector;
        input [7:0] number;
        integer     i;
        integer     polls;
        reg [7:0]   status;
        reg [7:0]   byte_read;
        reg [7:0]   expected;
        begin
            choose_sector(number);
            start_read;
            polls = 0;
            read_reg(2'd1, status);
            while (!status[7] && polls < 5000000) begin
                polls = polls + 1;
                read_reg(2'd1, status);
            end
            $display("sector %0d: after %0d polls, the state is %b, the card type %0d",
                     number, polls, status, status[1:0]);
            if (!status[7]) begin
                $display("FAIL: sdcard, sector %0d never arrived", number);
                errors = errors + 1;
            end else if (status[1:0] !== 2'd3) begin
                $display("FAIL: sdcard, the card type is %0d, not 3 (SDHCv2)",
                         status[1:0]);
                errors = errors + 1;
            end else begin
                for (i = 0; i < 512; i = i + 1) begin
                    read_reg(2'd0, byte_read);
                    expected = (number * 512 + i) & 8'hFF;
                    if (byte_read !== expected) begin
                        if (errors < 6)
                            $display("FAIL: sector %0d byte %0d is %02X, not %02X",
                                     number, i, byte_read, expected);
                        errors = errors + 1;
                    end
                end
            end
        end
    endtask

    initial begin
        reset = 1'b1;
        #40 reset = 1'b0;

        // The first sector, then one in the middle, then the last of the 64
        // kilobytes. Reading the last takes the card to its end.
        check_sector(8'd0);
        check_sector(8'd1);
        check_sector(8'd7);
        check_sector(8'd127);

        if (errors == 0)
            $display("PASS: sdcard selected and read all 512 bytes of sectors 0, 1, 7 and 127");
        else
            $display("FAIL: sdcard, %0d check(s) wrong", errors);
        $finish;
    end

    initial begin
        #500000000;
        $display("FAIL: sdcard, not finished");
        $finish;
    end
endmodule
