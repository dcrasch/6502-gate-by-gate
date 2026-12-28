// Exercise the bootmon65 XMODEM commands through the real UART.
`timescale 1ns/1ns
module xmodem_tb;
    localparam BIT = 8746;
    localparam SOH = 8'h01, EOT = 8'h04, ACK = 8'h06, NAK = 8'h15, CAN = 8'h18;
    reg clk = 0, rx = 1;
    wire step, tx;
    always #20 clk = ~clk;
    timer #(.PERIOD(2)) step_timer (.clk(clk), .pulse(step));
    computer #(.SD_SIMULATE(1)) dut (
        .clk(clk), .reset(1'b0), .step(step), .irq(1'b0), .nmi(1'b0),
        .bitmap_address(13'd0), .colors_address(10'd0), .rx(rx), .tx(tx),
        .keyboard(1'b1), .sd_dat0(1'b1)
    );

    task send_byte(input [7:0] data);
        integer i;
        begin
            rx = 0;
            #(BIT);
            for (i = 0; i < 8; i = i + 1) begin
                rx = data[i];
                #(BIT);
            end
            rx = 1;
            #(BIT);
        end
    endtask

    reg [7:0] heard [0:2047];
    reg [7:0] data;
    integer count = 0, next_byte = 0, bit_index;
    initial forever begin
        @(negedge tx);
        #(BIT / 2);
        if (tx !== 0) $fatal(1, "bad start bit");
        for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
            #(BIT);
            data[bit_index] = tx;
        end
        #(BIT);
        if (tx !== 1) $fatal(1, "bad stop bit");
        heard[count] = data;
        count = count + 1;
    end

    task expect_byte(input [7:0] value);
        begin
            wait (count > next_byte);
            if (heard[next_byte] !== value)
                $fatal(1, "byte %0d: expected %02x, got %02x", next_byte, value, heard[next_byte]);
            next_byte = next_byte + 1;
        end
    endtask

    task command(input [8*16-1:0] text, input integer length);
        integer i;
        reg [7:0] ch;
        begin
            for (i = length - 1; i >= 0; i = i - 1) begin
                ch = text[8*i +: 8];
                send_byte(ch);
                expect_byte(ch);
            end
            send_byte(13);
            expect_byte(13);
            expect_byte(10);
        end
    endtask

    task packet(input [7:0] number, input [7:0] seed, input bit corrupt);
        integer i;
        reg [7:0] byte_value, checksum;
        begin
            send_byte(SOH);
            send_byte(number);
            send_byte(~number);
            checksum = 0;
            for (i = 0; i < 128; i = i + 1) begin
                byte_value = seed + i;
                send_byte(byte_value);
                checksum = checksum + byte_value;
            end
            send_byte(checksum ^ {7'b0, corrupt});
        end
    endtask

    task check_packet(input [7:0] number, input [7:0] seed, input integer used);
        integer i;
        reg [7:0] byte_value, checksum;
        begin
            expect_byte(SOH);
            expect_byte(number);
            expect_byte(~number);
            checksum = 0;
            for (i = 0; i < 128; i = i + 1) begin
                byte_value = (i < used) ? seed + i : 8'h1a;
                expect_byte(byte_value);
                checksum = checksum + byte_value;
            end
            expect_byte(checksum);
        end
    endtask

    task error_prompt;
        begin
            expect_byte("?");
            expect_byte(13);
            expect_byte(10);
            expect_byte(".");
        end
    endtask

    initial begin
        dut.the_ram.cells[16'h03f0] = 8'h55;
        dut.the_ram.cells[16'h7e00] = 8'h55;
        // Wait for the reset banner and the prompt at the start of a line.
        wait (count >= 2 && heard[count-2] == 10 && heard[count-1] == ".");
        next_byte = count;
        command("U 03F0", 6);
        expect_byte(NAK);
        packet(1, 8'h90, 1);
        expect_byte(NAK);
        if (dut.the_ram.cells[16'h03f0] !== 8'h55) $fatal(1, "bad packet was written");
        packet(1, 8'h90, 0);
        expect_byte(ACK);
        packet(1, 8'hc0, 0);
        expect_byte(ACK);
        packet(2, 8'h20, 0);
        expect_byte(ACK);
        send_byte(EOT);
        expect_byte(ACK);
        expect_byte("0");
        expect_byte("2");
        expect_byte(13);
        expect_byte(10);
        expect_byte(".");

        command("d 03F0 0472", 11);
        send_byte(NAK);
        check_packet(1, 8'h90, 128);
        send_byte(NAK);
        check_packet(1, 8'h90, 128);
        send_byte(ACK);
        check_packet(2, 8'h20, 3);
        send_byte(ACK);
        expect_byte(EOT);
        send_byte(NAK);
        expect_byte(EOT);
        send_byte(ACK);
        expect_byte(".");

        command("u 7D81", 6);
        error_prompt();
        command("u 7D80", 6);
        expect_byte(NAK);
        packet(1, 8'h30, 0);
        expect_byte(ACK);
        packet(2, 8'h60, 0);
        expect_byte(CAN);
        expect_byte(CAN);
        error_prompt();
        if (dut.the_ram.cells[16'h7dff] !== 8'haf || dut.the_ram.cells[16'h7e00] !== 8'h55)
            $fatal(1, "upload exceeded RAM bounds");
        command("d 0500 0400", 11);
        error_prompt();
        command("d 0300 0300", 11);
        send_byte(CAN);
        error_prompt();
        $display("PASS: XMODEM UART upload, download, retry, padding, bounds and cancellation");
        $finish;
    end

    initial begin
        #500000000;
        $fatal(1, "XMODEM test timed out after receiving %0d bytes (expected offset %0d)", count, next_byte);
    end
endmodule
