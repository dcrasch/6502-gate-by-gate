// Chapter 67: the sound device. A byte stored at $8040 or $8041 sets the
// low and high bytes of a 16-bit phase increment; one stored at $8042 sets
// the volume. The phase counts up 48,000 times a second, and its top bit is
// a square wave: one edge up, one edge down.
//
// A sample is ready every 525 ticks of the 25.2 MHz pixel clock:
//
//     25,200,000 / 48,000 = 525
//
// so the sample clock is exact, with no second clock or PLL. Each sample is
// a signed 16-bit number, +volume*128 or -volume*128, and both HDMI channels
// carry it. With volume 0, or an increment of 0, the sample is 0.
//
// The frequency is increment * 48,000 / 65,536 hertz: 0 to 48,000 Hz in
// steps of 0.7324 Hz.
//
//   $8040  write: phase increment, low byte     read: the byte back
//   $8041  write: phase increment, high byte    read: the byte back
//   $8042  write: volume, 0 to 255              read: the byte back
//
// At power-on and after reset, all three registers are zero: silence.
module sound #(
    // One sample every 525 ticks of the pixel clock, as above. The test
    // bench asks for a shorter period so that it can hear more samples.
    parameter PERIOD = 525
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        step,            // 1: the tick that ends a cycle
    input  wire        inc_low_selected,   // $8040
    input  wire        inc_high_selected,  // $8041
    input  wire        volume_selected,    // $8042
    input  wire        write,
    input  wire [7:0]  data_out,
    output wire [7:0]  data_in,
    output reg  [15:0] sample = 0,      // signed, two's complement
    output reg         tick = 0         // 1 for one tick, when sample is new
);
    reg [7:0]  inc_low  = 0;
    reg [7:0]  inc_high = 0;
    reg [7:0]  volume   = 0;
    reg [15:0] phase    = 0;
    reg [15:0] counter  = 0;

    wire [15:0] increment = {inc_high, inc_low};

    wire [15:0] next_phase;
    assign next_phase = phase + increment;

    // +32640 at volume 255; the opposite sign, -32640, is its pair.
    wire signed [15:0] level;
    assign level = $signed({1'b0, volume, 7'b0000000});

    wire sample_tick = (counter == PERIOD - 1);

    // The sound keeps ticking while the processor is held in reset: the
    // samples are 0, so HDMI keeps carrying a quiet audio stream.
    always @(posedge clk) begin
        tick <= 0;

        if (sample_tick) begin
            counter <= 0;
            tick    <= 1;
        end else begin
            counter <= counter + 1;
        end

        if (reset) begin
            inc_low    <= 0;
            inc_high   <= 0;
            volume     <= 0;
            phase      <= 0;
            sample     <= 0;
        end else begin
            if (step && write) begin
                if (inc_low_selected)  inc_low  <= data_out;
                if (inc_high_selected) inc_high <= data_out;
                if (volume_selected)   volume   <= data_out;
            end

            if (sample_tick) begin
                phase <= next_phase;
                if (next_phase[15] && (volume != 0) &&
                    (increment != 0))
                    sample <= level;
                else if (!next_phase[15] && (volume != 0) &&
                         (increment != 0))
                    sample <= -level;
                else
                    sample <= 16'd0;
            end
        end
    end

    assign data_in = inc_low_selected  ? inc_low  :
                     inc_high_selected ? inc_high :
                     volume_selected   ? volume   : 8'h00;
endmodule
