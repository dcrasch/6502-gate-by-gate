// Chapter 67, on the board: the machine from chapter 66, with a sound
// device and HDMI audio. The board's HDMI socket carries the picture and,
// in the blanking intervals of the same three TMDS pairs, the audio. There
// is no separate audio pin or wire: the monitor or television at the other
// end of the HDMI cable makes the sound. Everything else is chapter 66's.
//
// Chapter 66, on the board: the machine from chapter 23, with an SD card
// reader. The board has a socket for a microSD card, wired to pins 80 to 85;
// the reader talks to it on three of them, and holds the other three at 1.
//
// Chapter 21, on the board: the machine from chapter 19, with a USB keyboard.
// The keyboard is plugged into a module, the KAmod USB HID Extender of
// Kamami, whose chip, the CH9350, sends what the keyboard says on its pin
// TXD. That wire comes to pin 42 of the board. The module takes its power from
// the board: its GND and 5VOUT go to the board's GND and 5V. The rest is
// chapter 19's: the serial link to the Mac on pins 70 and 69, the computer and
// its picture, one clock, 25.2 MHz, the processor at 12.6 million cycles a
// second. Hold button S1 to start again: it is the reset. Button S2 is NMI.
module top (
    input  wire       clk,          // the board's 27 MHz clock
    input  wire       btn1,
    input  wire       btn2,
    input  wire       uart_rx,      // chapter 19: the serial link, from the Mac...
    output wire       uart_tx,      // ...and to the Mac
    input  wire       keyboard_rx,  // chapter 21: from the keyboard's module
    // Chapter 66: the microSD socket.
    output wire       sd_clk,
    inout  wire       sd_cmd,
    input  wire       sd_dat0,
    output wire       sd_dat1,
    output wire       sd_dat2,
    output wire       sd_dat3,
    output wire [5:0] led,
    output wire       tmds_clk_p,   // the four pairs of wires of the HDMI socket:
    output wire       tmds_clk_n,   // one for the pixel clock...
    output wire [2:0] tmds_d_p,     // ...and one for each color: blue, green, red
    output wire [2:0] tmds_d_n
);
    // The clocks, from chapter 5. Everything below ticks with pixel_clk.
    wire pixel_clk;
    wire fast_clk;
    wire locked;

    pll clocks (
        .clk       (clk),
        .pixel_clk (pixel_clk),
        .fast_clk  (fast_clk),
        .locked    (locked)
    );

    // How many ticks of the clock for one cycle of the processor. 2 is the
    // fastest the bus allows: 12.6 million cycles a second at 25.2 MHz.
    parameter PERIOD = 2;

    wire step;

    timer #(.PERIOD(PERIOD)) step_timer (
        .clk   (pixel_clk),
        .pulse (step)
    );

    // A button changes whenever a finger decides. One flip-flop makes it
    // change on a tick, like everything else in the circuit. S2 goes through
    // one too, to NMI. So does the wire from the Mac, which changes when the
    // Mac decides, and the wire from the keyboard's module; both rest at 1.
    reg reset   = 0;
    reg pressed = 0;
    reg line    = 1;
    reg keys    = 1;

    always @(posedge pixel_clk) begin
        reset   <= btn1;
        pressed <= btn2;
        line    <= uart_rx;
        keys    <= keyboard_rx;
    end

    // The computer, and the display's door into its picture.
    wire [5:0]  leds;
    wire [12:0] bitmap_address;
    wire [7:0]  bitmap_byte;
    wire [9:0]  colors_address;
    wire [7:0]  colors_byte;
    wire [15:0] sound_sample;
    wire        sound_tick;

    computer our_computer (
        .clk            (pixel_clk),
        .reset          (reset),
        .step           (step),
        .irq            (1'b0),         // nothing asks for IRQ on this board
        .nmi            (pressed),
        .leds           (leds),
        // On the board nobody watches the bus.
        .address        (),
        .data_in        (),
        .data_out       (),
        .write          (),
        .bitmap_address (bitmap_address),
        .bitmap_byte    (bitmap_byte),
        .colors_address (colors_address),
        .colors_byte    (colors_byte),
        .rx             (line),
        .tx             (uart_tx),
        .keyboard       (keys),
        .sd_clk         (sd_clk),
        .sd_cmd         (sd_cmd),
        .sd_dat0        (sd_dat0),
        .sd_dat1        (sd_dat1),
        .sd_dat2        (sd_dat2),
        .sd_dat3        (sd_dat3),
        .sound_sample   (sound_sample),
        .sound_tick     (sound_tick)
    );

    // On this board an LED lights up when its pin is LOW, so we invert them.
    assign led = ~leds;

    // The picture, from chapter 6: where the raster is, and which color goes
    // there. The display asks the computer for the two bytes.
    wire [9:0] x;
    wire [9:0] y;
    wire       hsync;
    wire       vsync;
    wire       visible;

    raster scan (
        .clk     (pixel_clk),
        .x       (x),
        .y       (y),
        .hsync   (hsync),
        .vsync   (vsync),
        .visible (visible)
    );

    wire [7:0] red;
    wire [7:0] green;
    wire [7:0] blue;
    wire       hsync_delayed;
    wire       vsync_delayed;
    wire       visible_delayed;

    display picture (
        .clk             (pixel_clk),
        .x               (x),
        .y               (y),
        .visible         (visible),
        .hsync           (hsync),
        .vsync           (vsync),
        .bitmap_address  (bitmap_address),
        .bitmap_byte     (bitmap_byte),
        .colors_address  (colors_address),
        .colors_byte     (colors_byte),
        .red             (red),
        .green           (green),
        .blue            (blue),
        .visible_delayed (visible_delayed),
        .hsync_delayed   (hsync_delayed),
        .vsync_delayed   (vsync_delayed)
    );

    // Chapter 67: the display's output is one pixel behind the raster, so
    // keep the pixel's place for the HDMI transmitter too. It turns the
    // colors into TMDS characters and puts audio data islands in the
    // blanking intervals. From here to the end: three serializers and four
    // pairs of pins, as in chapter 5.
    reg [9:0] shown_x = 0;
    reg [9:0] shown_y = 0;
    always @(posedge pixel_clk) begin
        shown_x <= x;
        shown_y <= y;
    end

    wire [9:0] blue_code;
    wire [9:0] green_code;
    wire [9:0] red_code;

    hdmi hdmi_transmitter (
        .clk          (pixel_clk),
        .x            (shown_x),
        .y            (shown_y),
        .visible      (visible_delayed),
        .hsync        (hsync_delayed),
        .vsync        (vsync_delayed),
        .red          (red),
        .green        (green),
        .blue         (blue),
        .audio_sample (sound_sample),
        .audio_tick   (sound_tick),
        .red_code     (red_code),
        .green_code   (green_code),
        .blue_code    (blue_code)
    );

    wire [2:0] serial;

    serializer blue_serializer (
        .pixel_clk (pixel_clk),
        .fast_clk  (fast_clk),
        .reset     (~locked),
        .code      (blue_code),
        .serial    (serial[0])
    );

    serializer green_serializer (
        .pixel_clk (pixel_clk),
        .fast_clk  (fast_clk),
        .reset     (~locked),
        .code      (green_code),
        .serial    (serial[1])
    );

    serializer red_serializer (
        .pixel_clk (pixel_clk),
        .fast_clk  (fast_clk),
        .reset     (~locked),
        .code      (red_code),
        .serial    (serial[2])
    );

    TLVDS_OBUF blue_pair  (.I(serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    TLVDS_OBUF green_pair (.I(serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    TLVDS_OBUF red_pair   (.I(serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
    TLVDS_OBUF clock_pair (.I(pixel_clk), .O(tmds_clk_p),  .OB(tmds_clk_n));
endmodule
