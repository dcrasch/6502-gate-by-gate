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
// At power-on (and after reset) the device plays the chapter's tune by
// itself, built into the circuit so it is present in board.fs and needs
// nothing from the SD card. It is the same "Ode to Joy" as sound.s. The
// first write of any of the three registers by a program takes over from
// the built-in tune; after the tune ends on its own, the output is silent
// until a program writes the registers.
module sound #(
    // One sample every 525 ticks of the pixel clock, as above. The test
    // bench asks for a shorter period so that it can hear more samples.
    parameter PERIOD = 525,
    // 0: start silent, for tests of the bus registers alone.
    parameter AUTO_TUNE = 1
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        taken_over,      // 1: another sound device (YM2149) is in use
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

    // ---------------------------------------------------------------
    // The built-in tune: E4 E4 F4 G4 G4 F4 E4 D4 C4 C4 D4 E4 E4 D4 D4.
    // Increments as in sound.s; durations are in 48 kHz samples (one
    // CPU delay sweep of sound.s is about 26 ms, or 1,245 samples).
    // ---------------------------------------------------------------
    localparam [3:0] LAST_NOTE = 4'd14;

    function [15:0] tune_increment;
        input [3:0] n;
        begin
            case (n)
                4'd0:  tune_increment = 16'h01C2;   // E4
                4'd1:  tune_increment = 16'h01C2;
                4'd2:  tune_increment = 16'h01DD;   // F4
                4'd3:  tune_increment = 16'h0217;   // G4
                4'd4:  tune_increment = 16'h0217;
                4'd5:  tune_increment = 16'h01DD;   // F4
                4'd6:  tune_increment = 16'h01C2;   // E4
                4'd7:  tune_increment = 16'h0191;   // D4
                4'd8:  tune_increment = 16'h0165;   // C4
                4'd9:  tune_increment = 16'h0165;
                4'd10: tune_increment = 16'h0191;   // D4
                4'd11: tune_increment = 16'h01C2;   // E4
                4'd12: tune_increment = 16'h01C2;
                4'd13: tune_increment = 16'h0191;   // D4
                4'd14: tune_increment = 16'h0191;
                default: tune_increment = 16'h0000;
            endcase
        end
    endfunction

    function [15:0] tune_duration;
        input [3:0] n;
        begin
            case (n)
                4'd12: tune_duration = 16'd14940;   // 12 sweeps
                4'd13: tune_duration = 16'd4980;    // 4 sweeps
                4'd14: tune_duration = 16'd14940;   // 12 sweeps
                default: tune_duration = 16'd9960;  // 8 sweeps
            endcase
        end
    endfunction

    reg        auto_active = (AUTO_TUNE != 0);
    reg [3:0]  note_index  = 4'd0;
    reg [15:0] remaining   = 16'd9960;

    wire use_auto = (AUTO_TUNE != 0) && auto_active;
    wire [7:0]  effective_volume = use_auto ? 8'd64 : volume;
    wire [15:0] effective_increment =
        use_auto ? tune_increment(note_index) : {inc_high, inc_low};

    wire [15:0] next_phase;
    assign next_phase = phase + effective_increment;

    // +32640 at volume 255; the opposite sign, -32640, is its pair.
    wire signed [15:0] level;
    assign level = $signed({1'b0, effective_volume, 7'b0000000});

    wire any_write = step & write &
                     (inc_low_selected | inc_high_selected | volume_selected);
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
            if (AUTO_TUNE != 0) begin
                auto_active <= 1'b1;
                note_index  <= 4'd0;
                remaining   <= 16'd9960;
            end else begin
                auto_active <= 1'b0;
                note_index  <= 4'd0;
                remaining   <= 16'd0;
            end
        end else begin
            if (any_write) begin
                auto_active <= 1'b0;        // a program takes over from the tune
                if (inc_low_selected)  inc_low  <= data_out;
                if (inc_high_selected) inc_high <= data_out;
                if (volume_selected)   volume   <= data_out;
            end
            if (taken_over)
                auto_active <= 1'b0;        // the YM2149 has taken over

            if (sample_tick) begin
                phase <= next_phase;
                if (next_phase[15] && (effective_volume != 0) &&
                    (effective_increment != 0))
                    sample <= level;
                else if (!next_phase[15] && (effective_volume != 0) &&
                         (effective_increment != 0))
                    sample <= -level;
                else
                    sample <= 16'd0;

                // Step through the built-in tune one sample at a time.
                if (use_auto) begin
                    if (remaining <= 16'd1) begin
                        if (note_index == LAST_NOTE) begin
                            auto_active <= 1'b0;
                            remaining   <= 16'd0;
                        end else begin
                            note_index <= note_index + 4'd1;
                            remaining  <= tune_duration(note_index + 4'd1);
                        end
                    end else begin
                        remaining <= remaining - 16'd1;
                    end
                end
            end
        end
    end

    assign data_in = inc_low_selected  ? inc_low  :
                     inc_high_selected ? inc_high :
                     volume_selected   ? volume   : 8'h00;
endmodule
