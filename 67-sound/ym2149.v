// Chapter 67: the YM2149 sound chip example. It uses Jose Tejada's JT49
// Verilog clone of the YM2149, in jt49/, and gives the 6502 two addresses:
//
//   $8050  write: choose one of the 16 YM2149 registers (0 to 15)
//   $8051  write: put a byte into the chosen register
//          read:  read it back
//
// The wrapper presents a small 2 MHz clock enable to JT49, made from the
// 25.2 MHz pixel clock by generating 5 pulses in every 63 ticks:
//
//     25,200,000 * 5 / 63 = 2,000,000 Hz
//
// JT49 uses that enable as the YM2149's clock, so its tone frequency is
// 2,000,000 / (16 * period), matching the Atari ST clock the YM2149 data
// sheets and the ym2149-rs examples assume.
//
// JT49's sound output is a 10-bit unsigned sum of its three channels. We
// sample it when sound.v makes its 48 kHz sample, remove the DC level with
// a slow one-pole filter, scale it to 16 bits, and add it to the square-wave
// sound from sound.v. Both go through the same HDMI packets.
//
// The board's startup tune is built into this wrapper as a small hardware
// player: a 50 Hz counter reads the compressed register stream in
// ym2149_boot.hex (made from examples/ym/Great.ym) and writes JT49's
// registers directly, 30 seconds of music, starting as soon as reset lets
// go. The first write from the processor to $8050 or $8051 stops the
// built-in player, so a program can take over the YM2149.
module ym2149 #(
    parameter       BOOT_FILE   = "ym2149_boot.hex",
    parameter       BOOT_BYTES  = 7447,
    parameter       BOOT_ENABLE = 1,
    parameter [18:0] BOOT_DIV  = 19'd503999
) (
    input  wire        clk,             // 25.2 MHz pixel clock
    input  wire        reset,           // active high, the board's S1 button
    input  wire        step,            // 1: the tick that ends a cycle
    input  wire        select_selected, // $8050
    input  wire        data_selected,   // $8051
    input  wire        write,
    input  wire [7:0]  data_out,
    output wire [7:0]  data_in,
    // The existing square-wave device: its sample, its 48 kHz tick, and
    // the output that goes to HDMI.
    input  wire [15:0] square_sample,
    input  wire        square_tick,
    output reg  [15:0] audio_sample = 0,
    output reg         audio_tick = 0,
    // 1 after the processor has written a YM2149 register.
    output wire        taken_over
);
    reg [3:0] selected_register = 0;
    reg       used = 0;
    reg [3:0] power_up = 0;

    wire cpu_ym_select = step & write & select_selected;
    wire cpu_ym_write  = step & write & data_selected;
    wire cpu_ym_any    = cpu_ym_select | cpu_ym_write;

    // A short power-on reset for JT49, even when S1 has not been pressed.
    wire ym_rst_n = ~reset & (&power_up);

    always @(posedge clk) begin
        if (reset) begin
            selected_register <= 4'd0;
            used <= 1'b0;
            power_up <= 4'd0;
        end else begin
            if (power_up != 4'hF)
                power_up <= power_up + 4'd1;
            if (cpu_ym_select) begin
                selected_register <= data_out[3:0];
                used <= 1'b1;
            end
            if (cpu_ym_write) begin
                used <= 1'b1;
            end
        end
    end

    assign taken_over = used;

    // ---------------------------------------------------------------
    // Built-in YM2149 startup tune.
    // The stream is: register (0..13), value, ..., $FF ends a frame, and
    // $FE ends the tune. 50 Hz at the 25.2 MHz pixel clock is 504,000 ticks.
    // ---------------------------------------------------------------
    reg [7:0] boot_rom [0:BOOT_BYTES-1];
    initial begin
        $readmemh(BOOT_FILE, boot_rom);
    end

    localparam [2:0] TUNE_WAIT     = 3'd0;
    localparam [2:0] TUNE_WAIT_REG = 3'd1;
    localparam [2:0] TUNE_GET_REG  = 3'd2;
    localparam [2:0] TUNE_WAIT_VAL = 3'd3;
    localparam [2:0] TUNE_GET_VAL  = 3'd4;
    localparam [2:0] TUNE_WRITE    = 3'd5;

    reg        tune_active = (BOOT_ENABLE != 0);
    reg [2:0]  tune_state  = TUNE_WAIT;
    reg [18:0] tune_div    = 0;
    reg [15:0] tune_ptr    = 0;
    reg [15:0] tune_addr   = 0;
    reg [7:0]  tune_byte   = 0;
    reg [3:0]  auto_reg    = 0;
    reg [7:0]  auto_val    = 0;
    reg        auto_wr     = 0;

    // Synchronous ROM read: tune_byte is the byte at tune_addr, one cycle
    // after tune_addr changes.
    always @(posedge clk) begin
        tune_byte <= boot_rom[tune_addr];
    end

    always @(posedge clk) begin
        if (reset) begin
            tune_active <= (BOOT_ENABLE != 0);
            tune_state  <= TUNE_WAIT;
            tune_div    <= 0;
            tune_ptr    <= 0;
            tune_addr   <= 0;
            auto_reg    <= 0;
            auto_val    <= 0;
            auto_wr     <= 0;
        end else begin
            if (tune_div == BOOT_DIV)
                tune_div <= 0;
            else
                tune_div <= tune_div + 19'd1;

            if (cpu_ym_any) begin
                // The processor has taken the chip: stop the startup tune.
                tune_active <= 1'b0;
                tune_state  <= TUNE_WAIT;
                auto_wr     <= 1'b0;
            end else if (BOOT_ENABLE != 0 && tune_active) begin
                case (tune_state)
                    TUNE_WAIT: begin
                        if (tune_div == BOOT_DIV) begin
                            tune_addr  <= tune_ptr;
                            tune_state <= TUNE_WAIT_REG;
                        end
                    end
                    TUNE_WAIT_REG: begin
                        tune_state <= TUNE_GET_REG;
                    end
                    TUNE_GET_REG: begin
                        if (tune_byte == 8'hFE) begin
                            tune_active <= 1'b0;
                            tune_state  <= TUNE_WAIT;
                        end else if (tune_byte == 8'hFF) begin
                            tune_ptr   <= tune_ptr + 16'd1;
                            tune_state <= TUNE_WAIT;
                        end else begin
                            auto_reg   <= tune_byte[3:0];
                            tune_addr  <= tune_ptr + 16'd1;
                            tune_state <= TUNE_WAIT_VAL;
                        end
                    end
                    TUNE_WAIT_VAL: begin
                        tune_state <= TUNE_GET_VAL;
                    end
                    TUNE_GET_VAL: begin
                        auto_val   <= tune_byte;
                        tune_ptr   <= tune_ptr + 16'd2;
                        auto_wr    <= 1'b1;
                        tune_state <= TUNE_WRITE;
                    end
                    TUNE_WRITE: begin
                        auto_wr    <= 1'b0;
                        tune_addr  <= tune_ptr;
                        tune_state <= TUNE_WAIT_REG;
                    end
                    default: tune_state <= TUNE_WAIT;
                endcase
            end
        end
    end

    // 5 clock-enable pulses in each 63 pixel-clock ticks: 2.000 MHz.
    reg [5:0] phase = 0;
    always @(posedge clk) begin
        if (phase == 6'd62)
            phase <= 6'd0;
        else
            phase <= phase + 6'd1;
    end
    wire ym_clk_en = (phase == 6'd0)  || (phase == 6'd13) ||
                     (phase == 6'd25) || (phase == 6'd38) ||
                     (phase == 6'd50);

    // A processor write goes straight to JT49; otherwise the built-in
    // tune's auto_wr pulse writes the register it fetched from ROM.
    wire       chip_write = cpu_ym_write | auto_wr;
    wire [3:0] chip_addr  = (auto_wr && !cpu_ym_write) ? auto_reg
                                                      : selected_register;
    wire [7:0] chip_din   = cpu_ym_write ? data_out : auto_val;

    wire [9:0] ym_sound;
    wire [7:0] ym_dout;
    wire [7:0] channel_a, channel_b, channel_c;
    wire       ym_sample_tick;

    jt49 the_chip (
        .rst_n       (ym_rst_n),
        .clk         (clk),
        .clk_en      (ym_clk_en),
        .addr        (chip_addr),
        .cs_n        (~chip_write),
        .wr_n        (~chip_write),
        .din         (chip_din),
        .sel         (1'b1),
        .dout        (ym_dout),
        .sound       (ym_sound),
        .A           (channel_a),
        .B           (channel_b),
        .C           (channel_c),
        .sample      (ym_sample_tick),
        .IOA_in      (8'd0),
        .IOA_out     (),
        .IOA_oe      (),
        .IOB_in      (8'd0),
        .IOB_out     (),
        .IOB_oe      ()
    );

    assign data_in = data_selected ? ym_dout : 8'h00;

    // Sample the YM2149 output at 48 kHz, remove its DC component, and mix
    // it with the square-wave sound. ym_sound is 0..765, so x - dc stays
    // within +/-1023; after << 5 it fits a signed 16-bit sample.
    reg signed [17:0] dc_level = 0;
    wire signed [17:0] ym_now = $signed({8'd0, ym_sound});
    wire signed [17:0] ym_ac  = ym_now - dc_level;
    wire signed [17:0] ym_scaled18 = ym_ac <<< 5;
    wire signed [15:0] ym_scaled = ym_scaled18[15:0];

    wire signed [16:0] mixed =
        $signed({square_sample[15], square_sample}) +
        $signed({ym_scaled[15], ym_scaled});
    wire signed [15:0] clipped =
        (mixed > 17'sd32767) ? 16'sh7FFF :
        (mixed < -17'sd32768) ? 16'sh8000 : mixed[15:0];

    always @(posedge clk) begin
        audio_tick <= 1'b0;
        if (square_tick) begin
            audio_tick <= 1'b1;
            if (reset) begin
                dc_level     <= 18'sd0;
                audio_sample <= 16'd0;
            end else begin
                dc_level     <= dc_level + ((ym_now - dc_level) >>> 7);
                audio_sample <= clipped;
            end
        end
    end
endmodule
