// Chapter 67, test bench for the YM2149 example on the card: ym2149.bin is
// loaded at $0280 by the monitor and run. It must take over from the square
// sound, select YM2149 register 0 and write the first frame of the
// ym2149-rs example (register 0 = $77, register 1 = $07, ...), and the JT49
// output must start toggling.
`timescale 1ns/1ns
module ym2149_card_tb;
    reg         clk = 0;
    wire        step;
    wire [5:0]  leds;
    wire [15:0] address;
    wire [7:0]  data_in;
    wire [7:0]  data_out;
    wire        write;
    wire        rx;
    wire        tx;
    wire        go = 1;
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
        .sd_dat3        (sd_dat3),
        .sound_sample   (),
        .sound_tick     ()
    );

    sdcard_model #(.FILE("ym2149.hex")) card (
        .sdclk      (sd_clk),
        .sdcmd_in   (sd_cmd),
        .sdcmd_drive(sdcmd_drive),
        .sdcmd_out  (sdcmd_out),
        .sd_dat0    (sd_dat0)
    );

    mac #(.FILE("ym2149.txt")) the_mac (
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

    // First frame of Great.ym: changed registers only.
    reg [3:0] exp_reg [0:8];
    reg [7:0] exp_val [0:8];
    integer errors = 0;
    integer writes_seen = 0;
    reg [3:0] selected = 0;
    initial begin
        exp_reg[0]=4'd0;  exp_val[0]=8'h77;
        exp_reg[1]=4'd1;  exp_val[1]=8'h07;
        exp_reg[2]=4'd2;  exp_val[2]=8'hEE;
        exp_reg[3]=4'd3;  exp_val[3]=8'h0E;
        exp_reg[4]=4'd4;  exp_val[4]=8'hEE;
        exp_reg[5]=4'd5;  exp_val[5]=8'h0E;
        exp_reg[6]=4'd7;  exp_val[6]=8'hFE;
        exp_reg[7]=4'd8;  exp_val[7]=8'h0E;
        exp_reg[8]=4'd13; exp_val[8]=8'h0A;
    end

    reg frame0_done = 0;
    always @(negedge clk) begin
        if (step && write) begin
            if (address == 16'h8050)
                selected = data_out[3:0];
            if (address == 16'h8051) begin
                if (writes_seen < 9) begin
                    if (selected !== exp_reg[writes_seen] ||
                        data_out !== exp_val[writes_seen]) begin
                        $display("wrong frame 0 write %0d: R%0d=%02h, expected R%0d=%02h",
                                 writes_seen, selected, data_out,
                                 exp_reg[writes_seen], exp_val[writes_seen]);
                        errors = errors + 1;
                    end
                end
                writes_seen = writes_seen + 1;
                if (writes_seen == 9) frame0_done = 1;
            end
        end
    end

    integer i;
    initial begin
        wait (frame0_done);
        if (errors == 0)
            $display("the first frame of Great.ym was written to the YM2149");
        if (dut.the_ym2149.taken_over !== 1'b1) begin
            $display("wrong: YM2149 did not take over from the square sound");
            errors = errors + 1;
        end
        if (dut.the_sound.auto_active !== 1'b0) begin
            $display("wrong: built-in tune was not stopped");
            errors = errors + 1;
        end

        // The tone starts toggling after the chip has counted its period.
        i = 0;
        while (dut.the_ym2149.ym_sound == 0 && i < 1_000_000) begin
            @(posedge clk);
            i = i + 1;
        end
        if (dut.the_ym2149.ym_sound == 0) begin
            $display("wrong: JT49 output never left zero");
            errors = errors + 1;
        end else begin
            $display("JT49 output started after %0d pixel clocks", i);
        end

        if (errors == 0) begin
            $display("PASS: YM2149 on the card, loaded at $0280, first frame written, JT49 toggling");
            $finish;
        end else begin
            $display("FAIL: YM2149 on the card, %0d error(s)", errors);
            $fatal;
        end
    end

    initial begin
        #2_000_000_000;
        $display("FAIL: YM2149 on the card, still waiting");
        $fatal;
    end
endmodule
