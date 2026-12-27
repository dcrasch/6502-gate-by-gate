// Chapter 66: the SD card, as a device on the bus, like the keyboard of
// chapter 21 or the serial link of chapter 19. The board has a socket for a
// microSD card, wired to six pins of the chip; the reader below talks to it,
// a sector at a time, and this file gives the processor seven addresses:
//
//   $8030  read: the next byte of the sector; reading it takes it, and the
//                one after comes up, as for the keyboard's queue
//   $8031  read: the state of the card: bit 7 at 1, a byte waits to be read;
//                bit 6 at 1, the card is being read; bits 1 and 0, the kind of
//                card: 0 unknown or none, 1 SDv1, 2 SDv2, 3 SDHCv2
//   $8032  write: start reading the selected sector. Any byte does; wait
//                until the busy bit clears before issuing another request.
//   $8033-$8036  write: the four bytes of the sector for the next read, low
//                byte at $8033. Each byte stays set until rewritten; reset
//                clears all four. Reading any of these registers gives zero.
//
// The reader is sd_reader.sv, from the SD card project of WangXuan95 (see the
// README): it brings the card up and, told a sector, hands its 512 bytes out
// one at a time. Here they are gathered into a buffer of 512 bytes, so that
// the processor may read them at its own speed, as the keyboard's bytes wait
// in a queue.

module sdcard #(
    // For the board: 25.2 MHz asks for CLK_DIV = 1, and the card is real.
    // The test benches take CLK_DIV = 0 and SIMULATE = 1, so that a card
    // comes up in a moment of simulation instead of a moment of real time.
    parameter CLK_DIV = 3'd1,
    parameter SIMULATE = 0
) (
    input  wire        clk,             // the pixel clock, 25.2 MHz
    input  wire        reset,           // 1: the processor starts again
    input  wire        step,            // 1: the tick that ends the cycle
    // The processor's door: the address selects and the bus.
    input  wire        data_selected,   // $8030
    input  wire        status_selected, // $8031
    input  wire        start_selected,  // $8032
    input  wire [3:0]  sector_selected, // $8033-$8036, one select per byte
    input  wire        write,           // 1: it is writing
    input  wire [7:0]  data_out,        // what it writes
    output wire [7:0]  data_in,         // what it reads
    // The card's pins, from the board.
    output wire        sd_clk,
    inout  wire        sd_cmd,          // command: out to the card, answer back
    input  wire        sd_dat0,         // data: from the card
    output wire        sd_dat1,         // the three others are held at 1, so
    output wire        sd_dat2,         // that the card answers on DAT0 alone
    output wire        sd_dat3
);
    // Reading $8030 takes the byte, at the tick that ends the cycle: the same
    // rule as the keyboard's queue and the serial link.
    wire take = step & ~write & data_selected;

    // The reader. It begins bringing the card up as soon as the reset lets go.
    // Its clock is the pixel clock; 25.2 MHz asks for CLK_DIV = 1, which makes
    // the card's own clock about 4 MHz. want is 1 while a sector is asked for.
    wire [7:0] out_byte;
    wire       out_valid;       // 1: out_byte holds the next byte of the sector
    wire [8:0] out_address;     // where it belongs, 0 to 511
    wire       read_done;
    wire       card_busy;
    wire [1:0] card_type;
    wire [3:0] card_state;
    reg        want = 0;
    reg [31:0] sector = 0;      // the sector that the next read will ask for

    sd_reader #(.CLK_DIV(CLK_DIV), .SIMULATE(SIMULATE)) reader (
        .rstn      (~reset),
        .clk       (clk),
        .sdclk     (sd_clk),
        .sdcmd     (sd_cmd),
        .sddat0    (sd_dat0),
        .card_stat (card_state),
        .card_type (card_type),
        .rstart    (want),
        .rsector   (sector),   // the selected sector of the card
        .rbusy     (card_busy),
        .rdone     (read_done),
        .outen     (out_valid),
        .outaddr   (out_address),
        .outbyte   (out_byte)
    );

    assign sd_dat1 = 1'b1;
    assign sd_dat2 = 1'b1;
    assign sd_dat3 = 1'b1;

    // The sector, gathered here as it arrives.
    reg [7:0] buffer [0:511];

    always @(posedge clk) begin
        if (out_valid) begin
            buffer[out_address] <= out_byte;
        end
    end

    // Where the processor is in the buffer, and whether the sector has all
    // arrived. The pointer runs to 512, one past the last byte.
    reg [9:0] at      = 0;
    reg       filled  = 0;

    always @(posedge clk) begin
        if (reset) begin
            want   <= 1'b0;
            sector <= 32'd0;
            at     <= 10'd0;
            filled <= 1'b0;
        end else begin
            if (step & write) begin
                if (sector_selected[0]) sector[ 7: 0] <= data_out;
                if (sector_selected[1]) sector[15: 8] <= data_out;
                if (sector_selected[2]) sector[23:16] <= data_out;
                if (sector_selected[3]) sector[31:24] <= data_out;
            end
            if (step & write & start_selected) begin
                want   <= 1'b1;     // the selected sector is asked for
                at     <= 10'd0;
                filled <= 1'b0;
            end else if (read_done) begin
                want   <= 1'b0;     // it has come: ask for no more
                filled <= 1'b1;
            end
            if (take & (at != 10'd512)) begin
                at <= at + 10'd1;
            end
        end
    end

    // A byte waits while the sector has arrived and the pointer has not run
    // past its end. The card is busy from the moment a sector is asked for
    // until it has arrived.
    wire ready = filled & (at != 10'd512);
    wire busy  = want & ~filled;

    assign data_in = data_selected   ? buffer[at[8:0]]              :
                     status_selected ? {ready, busy, 4'b0000, card_type} :
                     8'h00;
endmodule
