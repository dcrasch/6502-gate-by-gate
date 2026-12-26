// Chapter 66, for the test benches: a model of an SD card. It answers the
// commands that bring a card up (CMD0, CMD8, CMD55, ACMD41, CMD2, CMD3, CMD7,
// CMD16) and CMD17, the reading of one sector, whose 512 bytes it sends back.
// The card holds 128 sectors, 64 kilobytes, in a memory image filled from a
// text file: one byte on each line, two hexadecimal digits, as rom.hex is.
// Without a file of its own it holds 0, 1, 2 ... 255, 0, 1 ... so that a
// reader can check what it read.
//
// It is not a card: it is only as much of one as sd_reader.sv asks for. The
// card sends and receives most significant bit first, changes the line on the
// falling edge of the card's clock, and is read on the rising edge.

module sdcard_model #(
    parameter FILE = ""         // empty: only the pattern below
) (
    input  wire sdclk,
    input  wire sdcmd_in,       // the command line, as the card sees it
    output reg  sdcmd_drive = 0,    // 1: the card is driving the line
    output reg  sdcmd_out   = 1,    // what it drives
    output reg  sd_dat0     = 1     // the data line: 1 while nothing comes
);
    // The whole card: 128 sectors of 512 bytes. Its file has one byte on each
    // line; a short file leaves the rest as the pattern set here.
    reg [7:0] card [0:65535];
    integer n;
    initial begin
        for (n = 0; n < 65536; n = n + 1) card[n] = n[7:0];
        if (FILE != "") $readmemh(FILE, card);
    end
    // The sector named by the last CMD17. The card is an SDHC card here, so
    // the command's argument is the sector number itself.
    reg [6:0] sector_index = 0;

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
                b = card[{sector_index, at}];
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
                sector_index <= argument[6:0];
                quiet <= 8'd70;
            end
        end
        if (quiet != 0) begin
            quiet <= quiet - 8'd1;
            if (quiet == 8'd1) data_pending <= 1'b1;
        end
    end
endmodule
