// Chapter 66, for the test benches: a model of an SD card. It answers the
// commands that bring a card up (CMD0, CMD8, CMD55, ACMD41, CMD2, CMD3, CMD7,
// CMD16) and CMD17, the reading of one sector, whose 512 bytes it sends back.
// The first 128 sectors, 64 kilobytes, can be filled from a text file: one
// byte on each line, two hexadecimal digits, as rom.hex is. The default
// pattern is 0, 1, 2 ... 255, 0, 1 ... . Without a file, higher sectors are
// generated on the fly, with their 32-bit sector number in the first four
// bytes (low first) and the same pattern in the rest. BINARY_FILE reads from
// a raw disk image, with sector 0 at the start of the file.
//
// It is not a card: it is only as much of one as sd_reader.sv asks for. The
// card sends and receives most significant bit first, changes the line on the
// falling edge of the card's clock, and is read on the rising edge.

module sdcard_model #(
    parameter FILE = "",        // hex, fills the first 128 sectors
    parameter BINARY_FILE = ""  // raw disk image, instead of FILE/pattern
) (
    input  wire sdclk,
    input  wire sdcmd_in,       // the command line, as the card sees it
    output reg  sdcmd_drive = 0,    // 1: the card is driving the line
    output reg  sdcmd_out   = 1,    // what it drives
    output reg  sd_dat0     = 1     // the data line: 1 while nothing comes
);
    // The small card image, or just one sector from a raw binary image.
    reg [7:0] card [0:65535];
    reg [7:0] binary_sector [0:511];
    integer image;
    integer n;
    initial begin
        if (BINARY_FILE != "") begin
            if (FILE != "") $fatal(1, "sdcard_model: set either FILE or BINARY_FILE, not both");
            image = $fopen(BINARY_FILE, "rb");
            if (image == 0) $fatal(1, "sdcard_model: cannot open image '%s'", BINARY_FILE);
        end else begin
            for (n = 0; n < 65536; n = n + 1) card[n] = n[7:0];
            if (FILE != "") $readmemh(FILE, card);
        end
    end

    task load_binary_sector;
        input [31:0] lba;
        reg [40:0] offset;
        integer i;
        integer value;
        begin
            // $fseek takes a signed 32-bit displacement in Icarus. Seek in
            // positive chunks so even the largest 32-bit LBA is reachable.
            offset = {lba, 9'd0};
            if ($fseek(image, 0, 0) != 0)
                $fatal(1, "sdcard_model: cannot rewind '%s' for LBA %08x", BINARY_FILE, lba);
            while (offset > 41'h7ffffe00) begin
                if ($fseek(image, 32'h7ffffe00, 1) != 0)
                    $fatal(1, "sdcard_model: cannot seek '%s' to LBA %08x", BINARY_FILE, lba);
                offset = offset - 41'h7ffffe00;
            end
            if ($fseek(image, offset[31:0], 1) != 0)
                $fatal(1, "sdcard_model: cannot seek '%s' to LBA %08x", BINARY_FILE, lba);
            for (i = 0; i < 512; i = i + 1) begin
                value = $fgetc(image);
                if (value < 0)
                    $fatal(1, "sdcard_model: '%s': LBA %08x missing or short (byte %0d)",
                           BINARY_FILE, lba, i);
                binary_sector[i] = value[7:0];
            end
        end
    endtask
    // The sector named by the last CMD17. The card is an SDHC card here, so
    // the command's argument is the sector number itself.
    reg [31:0] sector_index = 0;

    // Answering: the card drives the line for 48 bits, the start bit (0)
    // first. sd_reader reads the 39 that follow it. These are declared here,
    // before the receiving logic, which must know when the card is driving.
    reg [47:0] answer        = 0;
    reg        want_answer   = 0;
    reg        answer_active = 0;
    reg [5:0]  answer_count  = 0;

    // Receiving a command: 48 bits on the line, the start bit (0) first, the
    // command's own six bits at 45 down to 40, its argument at 39 down to 8.
    reg        rx_state   = 1'b0;
    reg [5:0]  rx_count   = 0;
    reg [47:0] rx_frame   = 0;
    reg [5:0]  command    = 0;
    reg [31:0] argument   = 0;
    reg        got_command = 0;

    wire [47:0] rx_next = {rx_frame[46:0], sdcmd_in};

    always @(posedge sdclk) begin
        got_command <= 1'b0;
        if (rx_state == 1'b0) begin
            // The card must not take its own answer for a command: it listens
            // only while it is not driving the line.
            if (!sdcmd_drive && !answer_active && sdcmd_in === 1'b0) begin
                rx_state <= 1'b1;
                rx_count <= 6'd1;
                rx_frame <= 48'd0;
            end
        end else begin
            rx_frame <= rx_next;
            rx_count <= rx_count + 6'd1;
            if (rx_count == 6'd47) begin        // the last of the 48 bits
                rx_state    <= 1'b0;
                command     <= rx_next[45:40];
                argument    <= rx_next[39:8];
                got_command <= 1'b1;
            end
        end
    end

    // Answering: the card drives the line for 48 bits, the start bit (0)
    // first. sd_reader reads the 39 that follow it.
    always @(negedge sdclk) begin
        if (want_answer) begin
            sdcmd_drive   <= 1'b1;
            sdcmd_out     <= answer[47];        // the start bit
            answer_count  <= 6'd1;
            answer_active <= 1'b1;
            want_answer   <= 1'b0;
        end else if (answer_active) begin
            sdcmd_out    <= answer[47 - answer_count];
            answer_count <= answer_count + 6'd1;
            if (answer_count == 6'd47) begin    // the last of the 48 bits
                answer_active <= 1'b0;
                sdcmd_drive   <= 1'b0;          // the line is the controller's
            end
        end
    end

    // Sending a sector: the token FE, then the 512 bytes, then two bytes of
    // CRC. Bits go out most significant first, as a card sends them.
    reg        data_active  = 0;
    reg        data_pending = 0;
    reg [12:0] data_at      = 0;

    function databit;
        input [12:0] i;
        reg [7:0] b;
        reg [2:0] k;
        reg [8:0] at;
        begin
            if (i < 13'd8) begin
                b = 8'hFE; k = i[2:0];
            end else if (i < 13'd4104) begin
                at = (i - 13'd8) >> 3;
                if (BINARY_FILE != "")
                    b = binary_sector[at];
                else if (sector_index < 32'd128)
                    b = card[{sector_index[6:0], at}];
                else if (at < 9'd4)
                    b = sector_index[8*at +: 8];
                else
                    b = at[7:0];
                k = (i - 13'd8) & 3'b111;
            end else begin
                b = 8'hFF; k = i[2:0];
            end
            databit = b[3'd7 - k];
        end
    endfunction

    always @(negedge sdclk) begin
        if (data_pending) begin
            data_active  <= 1'b1;
            data_at      <= 13'd0;
            sd_dat0      <= databit(13'd0);
            data_pending <= 1'b0;
        end else if (data_active) begin
            data_at <= data_at + 13'd1;
            sd_dat0 <= databit(data_at + 13'd1);
            if (data_at == 13'd4118) data_active <= 1'b0;   // 4,119 bits
        end
    end

    // What to answer, once a command has come. CMD0 is not answered: the
    // reader's own timeout is what it expects. After CMD17's answer, a moment
    // later, the sector follows.
    reg [7:0] quiet = 0;

    always @(posedge sdclk) begin
        if (got_command) begin
            case (command)
                6'd0:  ;        // no answer
                6'd8:  answer <= {1'b0, 1'b0, command, 32'h000001AA, 7'h7F, 1'b1};
                6'd41: answer <= {1'b0, 1'b0, command, 32'hC0FF8000, 7'h7F, 1'b1};
                6'd3:  answer <= {1'b0, 1'b0, command, 32'h00010000, 7'h7F, 1'b1};
                default: answer <= {1'b0, 1'b0, command, 32'h0, 7'h7F, 1'b1};
            endcase
            if (command != 6'd0) want_answer <= 1'b1;
            if (command == 6'd17) begin
                if (BINARY_FILE != "") load_binary_sector(argument);
                else if (FILE != "" && argument >= 32'd128)
                    $fatal(1, "sdcard_model: LBA %08x is outside the 128-sector hex image '%s'", argument, FILE);
                sector_index <= argument;
                quiet <= 8'd70;
            end
        end
        if (quiet != 0) begin
            quiet <= quiet - 8'd1;
            if (quiet == 8'd1) data_pending <= 1'b1;
        end
    end
endmodule
