// Chapter 67: the computer from chapter 66, with a sound device and a YM2149
// chip. Three addresses, $8040 to $8042, set the phase increment and volume
// of a square wave. The YM2149 (JT49) at $8050 and $8051 has its own three
// channels, noise and envelope. Both samples are mixed and sent to the
// board's HDMI transmitter. The rest is chapter 66's.
//
// Chapter 66: the computer from chapter 23, with an SD card reader. The board
// has a socket for a microSD card, and the reader below talks to it; this file
// gives the processor four more addresses, $8030 to $8033, and passes the
// card's pins through. The rest is chapter 23's.
//
// Chapter 21: the computer from chapter 19, with a keyboard. A USB keyboard
// is plugged into a module whose chip, the CH9350, sends what the keyboard
// says on a wire of its own, as the Mac does: a second receiver, and a queue
// where its bytes wait for the processor. The rest is chapter 19's.
//
//   $0000-$7FFF   the RAM: 32,768 bytes
//   $8000         the six LEDs
//   $8010         the serial link: read, the first byte that has arrived;
//                 write, a byte to send
//   $8011         the state of the link: bit 7 at 1, a byte waits to be read;
//                 bit 6 at 1, a byte is still going out
//   $8020         the keyboard: read, the first byte in the queue; reading
//                 takes it
//   $8021         the state of the queue: bit 7 at 1, at least one byte waits
//   $8030         the SD card: read, the next byte of the sector; reading it
//                 takes it
//   $8031         the state of the card: bit 7 at 1, a byte waits to be read;
//                 bit 6 at 1, the card is being read; bits 1 and 0, the kind
//                 of card
//   $8032         the SD card: write, start reading the selected sector
//   $8033         the SD card: write, select a sector for the next read
//   $8040         sound: write/read the low byte of the phase increment
//   $8041         sound: write/read the high byte of the phase increment
//   $8042         sound: write/read the volume (0 is silence)
//   $8050         YM2149: write the number (0 to 15) of its selected register
//   $8051         YM2149: write the selected register, or read it
//   $9C00-$9FFF   the colors: 1,024 bytes. The display shows the first
//                 1,000, one for each cell of 8 x 8 pixels
//   $A000-$BFFF   the bitmap: 8,192 bytes. The display shows the first
//                 8,000, one bit for each pixel
//   $C000-$FFFF   the ROM: 16,384 bytes
//   Elsewhere there is nothing yet.
module computer #(
    // The file that fills the ROM.
    parameter       PROGRAM = "rom.hex",
    // For the board: 25.2 MHz asks for CLK_DIV = 1, and the card is real. The
    // test benches take CLK_DIV = 0 and SIMULATE = 1, so that a card comes up
    // in a moment of simulation instead of a moment of real time.
    parameter [2:0] SD_CLK_DIV = 3'd1,
    parameter       SD_SIMULATE = 0,
    // The YM2149 startup tune plays by default; tests that only want the
    // square-wave sound device can turn it off.
    parameter       YM_BOOT = 1
) (
    input  wire        clk,
    input  wire        reset,       // 1: the processor starts again
    input  wire        step,        // 1: the processor does one cycle at the next tick
    input  wire        irq,         // 1: a device asks for attention (the flag I can refuse it)
    input  wire        nmi,         // from 0 to 1: a device asks, and it cannot be refused
    output reg  [5:0]  leds = 0,    // the last byte stored at $8000: its six low bits
    // The bus comes out of the computer, so that we can watch it.
    output wire [15:0] address,     // which byte the processor wants
    output wire [7:0]  data_in,     // what it reads (in and out are the processor's)
    output wire [7:0]  data_out,    // what it writes
    output wire        write,       // 1: it is writing
    // The display's door into the picture: an address in, a byte out, one
    // tick later.
    input  wire [12:0] bitmap_address,
    output wire [7:0]  bitmap_byte,
    input  wire [9:0]  colors_address,
    output wire [7:0]  colors_byte,
    // Chapter 19: the two wires of the serial link.
    input  wire        rx,          // from the Mac: 1 when nothing comes
    output wire        tx,          // to the Mac
    // Chapter 21: the wire from the keyboard's module.
    input  wire        keyboard,    // 1 when nothing comes
    // Chapter 66: the six wires of the SD card socket.
    output wire        sd_clk,
    inout  wire        sd_cmd,
    input  wire        sd_dat0,
    output wire        sd_dat1,
    output wire        sd_dat2,
    output wire        sd_dat3,
    // Chapter 67: the mixed 48 kHz mono sound sample and its tick, for HDMI.
    output wire [15:0] sound_sample,
    output wire        sound_tick
);
    cpu processor (
        .clk      (clk),
        .reset    (reset),
        .step     (step),
        .irq      (irq),
        .nmi      (nmi),
        .address  (address),
        .data_in  (data_in),
        .data_out (data_out),
        .write    (write)
    );

    // Who is the processor talking to? The address says it.
    wire ram_selected;
    wire rom_selected;
    wire leds_selected;
    wire colors_selected;
    wire bitmap_selected;
    wire serial_selected;
    wire status_selected;
    wire keyboard_selected;
    wire queue_selected;
    wire sd_data_selected;
    wire sd_status_selected;
    wire sd_start_selected;
    wire sd_sector_selected;
    wire sound_inc_low_selected;
    wire sound_inc_high_selected;
    wire sound_volume_selected;
    wire ym_select_selected;
    wire ym_data_selected;
    assign ram_selected    = (address[15] == 1'b0);          // $0000-$7FFF
    assign rom_selected    = (address[15:14] == 2'b11);      // $C000-$FFFF
    assign leds_selected   = (address == 16'h8000);          // one address, all sixteen bits
    assign colors_selected = (address[15:10] == 6'b100111);  // $9C00-$9FFF
    assign bitmap_selected = (address[15:13] == 3'b101);     // $A000-$BFFF
    assign serial_selected = (address == 16'h8010);          // one address each, like the LEDs
    assign status_selected = (address == 16'h8011);
    assign keyboard_selected = (address == 16'h8020);
    assign queue_selected    = (address == 16'h8021);
    assign sd_data_selected   = (address == 16'h8030);       // chapter 66
    assign sd_status_selected = (address == 16'h8031);
    assign sd_start_selected  = (address == 16'h8032);
    assign sd_sector_selected = (address == 16'h8033);
    assign sound_inc_low_selected  = (address == 16'h8040);
    assign sound_inc_high_selected = (address == 16'h8041);
    assign sound_volume_selected   = (address == 16'h8042);
    assign ym_select_selected      = (address == 16'h8050);
    assign ym_data_selected        = (address == 16'h8051);

    // All four memories see the low bits of every address, and all four
    // answer. They do not know whether they were meant.
    wire [7:0] ram_data;
    wire [7:0] rom_data;
    wire [7:0] colors_data;
    wire [7:0] bitmap_data;

    ram the_ram (
        .clk      (clk),
        .address  (address[14:0]),
        .write    (write & ram_selected),   // only what is meant for the RAM
        .data_in  (data_out),
        .data_out (ram_data)
    );

    rom #(.FILE(PROGRAM)) the_rom (
        .clk     (clk),
        .address (address[13:0]),
        .data    (rom_data)
    );

    // The two memories of the picture. The processor's door works like the
    // RAM's; the display's door only reads.
    picture_ram #(.WORDS(1024)) the_colors (
        .clk             (clk),
        .address         ({3'b000, address[9:0]}),    // 10 bits are enough
        .write           (write & colors_selected),
        .data_in         (data_out),
        .data_out        (colors_data),
        .display_address ({3'b000, colors_address}),
        .display_data    (colors_byte)
    );

    picture_ram #(.WORDS(8192)) the_bitmap (
        .clk             (clk),
        .address         (address[12:0]),
        .write           (write & bitmap_selected),
        .data_in         (data_out),
        .data_out        (bitmap_data),
        .display_address (bitmap_address),
        .display_data    (bitmap_byte)
    );

    // The LEDs: a register of six bits that sits on the bus like a cell of
    // memory. A byte written at $8000 lands here, and stays.
    always @(posedge clk) begin
        if (write & leds_selected) begin
            leds <= data_out[5:0];
        end
    end

    // Chapter 19: the serial link. Reading $8010 and writing it do something:
    // a byte goes out, or the byte that waited is taken. A cycle lasts at
    // least two ticks, and the address stays on the bus all the while, so the
    // port acts only at the tick when step is 1: the step that ends the cycle.
    // At that tick the bus still shows the cycle that ends, and the
    // processor takes the byte it reads. Once a cycle, at any speed.
    wire [7:0] received;
    wire       arrived;
    wire       sending;

    receiver from_the_mac (
        .clk     (clk),
        .rx      (rx),
        .data    (received),
        .arrived (arrived)
    );

    transmitter to_the_mac (
        .clk  (clk),
        .send (step & write & serial_selected),     // the processor stores at $8010
        .data (data_out),
        .tx   (tx),
        .busy (sending)
    );

    // The host may send a whole line while the processor is busy printing an
    // answer, so the bytes wait in a queue, as the keyboard's do. Reading
    // $8010 takes the first.
    wire [7:0] first_received;
    wire       waiting;

    queue serial_queue (
        .clk   (clk),
        .reset (reset),
        .put   (arrived),
        .data  (received),
        .take  (step & ~write & serial_selected),   // reading $8010 takes the first byte
        .first (first_received),
        .ready (waiting)
    );

    // Chapter 21: the keyboard. Its module sends at 115,200 bits a second,
    // like the Mac: the same receiver hears it. But it sends eleven bytes at
    // a time, and the processor is sometimes busy for longer than a byte
    // takes to come: while the screen scrolls, 10 milliseconds, more than a
    // hundred bytes could come. So they wait in a queue. Reading $8020 takes
    // the first, at the step that ends the cycle, as for $8010.
    wire [7:0] from_keyboard;
    wire       keyboard_arrived;
    wire [7:0] first_in_line;
    wire       queued;

    receiver from_the_keyboard (
        .clk     (clk),
        .rx      (keyboard),
        .data    (from_keyboard),
        .arrived (keyboard_arrived)
    );

    queue keyboard_queue (
        .clk   (clk),
        .reset (reset),
        .put   (keyboard_arrived),
        .data  (from_keyboard),
        .take  (step & ~write & keyboard_selected),   // the processor reads $8020
        .first (first_in_line),
        .ready (queued)
    );

    // Chapter 66: the SD card. The reader brings the card up on its own as
    // soon as the reset lets go, and waits, holding the first sector of the
    // card in a buffer of its own. Reading $8030 takes the next byte of that
    // buffer; writing $8032 asks for the sector again. The three ports act at
    // the step that ends the cycle, as the keyboard's and the link's do.
    wire [7:0] sd_data;

    sdcard #(.CLK_DIV(SD_CLK_DIV), .SIMULATE(SD_SIMULATE)) the_sdcard (
        .clk             (clk),
        .reset           (reset),
        .step            (step),
        .data_selected   (sd_data_selected),
        .status_selected (sd_status_selected),
        .start_selected  (sd_start_selected),
        .sector_selected (sd_sector_selected),
        .write           (write),
        .data_out        (data_out),
        .data_in         (sd_data),
        .sd_clk          (sd_clk),
        .sd_cmd          (sd_cmd),
        .sd_dat0         (sd_dat0),
        .sd_dat1         (sd_dat1),
        .sd_dat2         (sd_dat2),
        .sd_dat3         (sd_dat3)
    );

    // Chapter 67: the sound device. Its three registers sit on the bus like
    // the LEDs: a byte stored at one of them stays until it is changed, and
    // reading gives it back. The device makes a new sample every 525 ticks;
    // the board's HDMI transmitter turns those samples into audio packets.
    wire [7:0]  sound_data;
    wire [15:0] square_sample;
    wire        square_tick;
    wire [7:0]  ym_data;
    wire        ym_taken_over;

    sound #(.AUTO_TUNE(0)) the_sound (
        .clk               (clk),
        .reset             (reset),
        .taken_over        (ym_taken_over),
        .step              (step),
        .inc_low_selected  (sound_inc_low_selected),
        .inc_high_selected (sound_inc_high_selected),
        .volume_selected   (sound_volume_selected),
        .write             (write),
        .data_out          (data_out),
        .data_in           (sound_data),
        .sample            (square_sample),
        .tick              (square_tick)
    );

    // Chapter 67: the YM2149 example. Its three tone channels, noise and
    // envelope are mixed with the square wave at 48 kHz for HDMI.
    ym2149 #(.BOOT_ENABLE(YM_BOOT)) the_ym2149 (
        .clk             (clk),
        .reset           (reset),
        .step            (step),
        .select_selected (ym_select_selected),
        .data_selected   (ym_data_selected),
        .write           (write),
        .data_out        (data_out),
        .data_in         (ym_data),
        .square_sample   (square_sample),
        .square_tick     (square_tick),
        .audio_sample    (sound_sample),
        .audio_tick      (sound_tick),
        .taken_over      (ym_taken_over)
    );

    // The processor gets the answer of the one it was talking to. The LEDs
    // and the sound's registers can be read back too. Where there is
    // nothing, it reads zero.
    assign data_in = ram_selected      ? ram_data                      :
                     rom_selected      ? rom_data                      :
                     leds_selected     ? {2'b00, leds}                 :
                     serial_selected   ? first_received                :
                     status_selected   ? {waiting, sending, 6'b000000} :
                     keyboard_selected ? first_in_line                 :
                     queue_selected    ? {queued, 7'b0000000}          :
                     (sd_data_selected | sd_status_selected) ? sd_data :
                     (sound_inc_low_selected | sound_inc_high_selected |
                      sound_volume_selected) ? sound_data              :
                     ym_data_selected  ? ym_data                       :
                     colors_selected   ? colors_data                   :
                     bitmap_selected   ? bitmap_data                   : 8'h00;
endmodule
