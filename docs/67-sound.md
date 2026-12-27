# Chapter 67: Sound

Chapter 66 gave the computer a card full of programs. This chapter gives it a
voice. Three addresses on the bus drive a square-wave oscillator, and a YM2149
sound chip at two more addresses gives it three tone channels, noise and
envelopes. The sample stream travels to the monitor or television over the
HDMI cable that is already there, inside the blanking intervals of the
picture. The board starts silent; the sound examples are programs on the SD
card, not tunes built into the bitstream.

Nothing is added to the board: no wire, no pin, no DAC, no separate audio
connector. The four differential pairs of the HDMI socket carry both picture
and sound. The monitor at the other end of the cable does the rest.

The code is in [`67-sound/`](../67-sound/). `make image` there builds
`build/fs.img` with BASIC, Tessel, a square-wave beep, and a YM2149 chiptune.
Use bootmon65 to list the FAT32 root. For the unmodified image, the beep is
entry `03` and the chiptune is `04`:

```text
.l
01 BASIC   BIN
02 TESSEL  BIN
03 BEEP    BIN
04 CHIPTUNEBIN
.l 03 0300
.g 0300
```

To hear the chiptune instead, type `l 04 0300`, then `g 0300`.

## What the chapter adds

- `sound.v`: a square-wave sound device on the bus at `$8040` to `$8042`.
- `ym2149.v` and `jt49/`: a YM2149 on the bus at `$8050` and `$8051`,
  wrapping Jose Tejada's JT49 core.
- `beep.s` and `chiptune.s`: the 6502 programs for the card. `sound.cfg`
  links both at `$0300`; the chiptune uses a compressed register stream from
  `examples/Great.ym`.
- `hdmi.v`: a true HDMI transmitter that adds data islands, InfoFrames and
  audio packets to the DVI signal of chapters 5 to 66.
- `tmds.v`: chapter 5's TMDS encoder extended with video guard bands,
  data-island guard bands and TERC4.
- `sound_tb`, `ym2149_tb`, `ym2149_card_tb`, `sound_card_tb` and `hdmi_tb`:
  test benches for the devices, the players and the whole HDMI stream.

The monitor's title changes to `Chapter 67: Sound`; everything else from
chapter 66 stays.

## The three sound addresses

| Address | Read | Write |
|---|---|---|
| `$8040` | phase increment low byte | set it |
| `$8041` | phase increment high byte | set it |
| `$8042` | volume, 0 to 255 | set it; 0 is silence |

The phase is 16 bits wide and is advanced 48,000 times a second. Its top bit
makes a square wave, so with a phase increment `inc` the frequency is

```
f = inc * 48000 / 65536 Hz
```

and the increment for a frequency `f` is `round(f * 65536 / 48000)`. The step
between notes is 0.7324 Hz, which is fine for a simple beeper and for a tune.
Some useful values:

| Note | Frequency | Increment |
|---|---|---|
| C4 | 261.63 Hz | `$0165` |
| D4 | 293.66 Hz | `$0191` |
| E4 | 329.63 Hz | `$01C2` |
| F4 | 349.23 Hz | `$01DD` |
| G4 | 392.00 Hz | `$0217` |

Each sample is a signed 16-bit number: `+volume*128` when bit 15 of the phase
is 1, `-volume*128` when it is 0. Volume 0 or an increment of 0 gives silence.
Reset clears all three registers.

BASIC can play notes too: `POKE 32832,lo: POKE 32833,hi: POKE 32834,vol`
writes `$8040`, `$8041` and `$8042`.

### Why 48,000 samples a second?

The pixel clock is 25.2 MHz. Divide it by 48,000 and the answer is exactly
525:

```
25,200,000 / 48,000 = 525
```

One tick of the pixel clock every 525 makes the sample clock. There is no
second clock, no clock-domain crossing and no PLL to change: `sound.v` counts
pixel clocks, and the HDMI transmitter consumes the samples on the same
clock. The sample rate is exact to the crystal.

## The YM2149 and JT49

The YM2149 (the AY-3-8910 family) has three 12-bit-period square-wave
channels, a 17-bit noise generator and a single envelope generator. The chip
is Jose Tejada's JT49 Verilog core, kept unmodified in `jt49/` (GPL-3.0; the
license text is `LICENSE-GPL-3.0`):

- https://github.com/jotego/jt49

`ym2149.v` exposes it at `$8050` (choose a register 0–15) and `$8051` (write
it; read it back). JT49 needs a non-permanent clock enable, so the wrapper
makes a 2 MHz enable from the 25.2 MHz pixel clock with 5 pulses in every 63
ticks: `25,200,000 × 5 / 63 = 2,000,000`. That is the Atari ST clock the
YM2149 datasheet and ym2149-rs use, giving `f = 2,000,000 / (16 × period)`;
period 284 is A4, 440 Hz. JT49's 10-bit unsigned output is sampled at 48 kHz,
DC-filtered, scaled to 16 bits and mixed with the square-wave device before
the HDMI packets.

The chiptune data comes from `examples/Great.ym`, copied from the
[ym2149-rs examples directory](https://github.com/slippyex/ym2149-rs/tree/main/examples).
At build time, `tools/ym2149_regs.py` turns the first 5,000 frames into a
compact stream. Each frame lists changed registers as `(register, value)`
pairs, ended by `$FF`.

The card's `CHIPTUNE.BIN` combines the player and that data. The 6502 writes
each frame to `$8050`/`$8051`, then delays about 252,000 CPU cycles
(12.6 MHz / 50 = 252,000). It all fits between `$0300` and the FAT32 sector
buffer at `$7E00`. After about 100 seconds, the program mutes the YM2149 and
returns to the monitor.

## Sound over HDMI

Chapter 5's output is a DVI signal: it sends TMDS video bytes in the picture
and control codes during blanking. DVI monitors accept it, but it has no room
for sound. HDMI uses the blanking intervals for **data islands**, short
packets encoded in TERC4 instead of TMDS. A DVI-only monitor may ignore them;
an HDMI sink decodes them into audio.

One line of our 640 × 480 mode is 800 pixels. The horizontal sync pulse is
low from 656 to 751. A data island of two 32-pixel packets fits wholly inside
that low pulse, so the sync edges at 656 and 752 stay in ordinary control
periods and a display that recovers sync from control characters loses no
edge:

| x | use |
|---|---|
| 0–639 | picture |
| 640–659 | control (hsync falls at 656) |
| 660–667 | data-island preamble (8 pixels) |
| 668–669 | leading guard band |
| 670–733 | two packets × 32 pixels |
| 734–735 | trailing guard band |
| 736–789 | control (hsync rises at 752) |
| 790–797 | video preamble, if the next line has picture |
| 798–799 | video guard band, if the next line has picture |

The island is sent on every line, including vertical blanking. Each packet is
32 TMDS characters. Channel 0 (blue) carries HSYNC and VSYNC in bits 1:0, one
header bit in bit 2, and a 0 on the island's first character and 1 afterwards
in bit 3. Channels 1 and 2 carry four bits each: two bits per subpacket. The
packet header is 3 bytes plus a BCH parity byte; its 32 bits are sent one bit
per character on channel 0. The body is four subpackets, each 7 bytes plus a
BCH parity byte, sent two bits per character on channels 1 and 2. BCH uses
the HDMI polynomial `G(x) = 1 + x^6 + x^7 + x^8`, LSB first.

The two slots of an island are chosen in this order:

1. **Audio clock regeneration** when due. The packet carries N = 6144 and
   CTS = 25200. The display rebuilds the audio clock as
   `f_pixel × N / (128 × CTS)`, which is `25.2 MHz × 6144 / (128 × 25200) =
   48 kHz`. A new packet is sent every 48 samples, 25,200 pixel clocks.
2. **Audio sample packet** when four samples wait in the FIFO. It carries up
   to four stereo frames; we fill all four with the same mono sample on left
   and right. Each frame is 24-bit left-justified (the 16-bit sample in the
   top bits, zeros below), with IEC 60958 valid/user bits 0, even parity and
   consumer channel status: PCM, 48 kHz, 16-bit, copy permitted, block start
   marked by the header's B flag every 192 frames.
3. **General Control Packet** clearing AV mute, and the **InfoFrames**, once
   per frame after the start of vertical sync: AVI (VIC 1, 640 × 480, RGB
   full range, 4:3, IT content, underscan), Audio (two channels, stream
   header), and SPD ("6502", "Our Own 6502", PC general). The AVI InfoFrame
   also helps a television show 640 × 480 as 4:3 at full range and without
   overscan.
4. **Null packets** in unused slots.

The fixed InfoFrame bytes were computed and checked in the test bench. The
AVI body is `82 02 0D BC 12 18 88 01 00 ...`; Audio InfoFrame is
`84 01 0A 70 01 ...`; SPD is `83 01 19 16 ...`.

## A beep on the card

`beep.s` sets the phase increment for 440 Hz and raises the volume. After a
short delay it writes 0 to the volume and returns to the monitor. It shows
how to drive the square-wave device directly from a 6502 program.

## Test benches

`make test` runs the computer and FAT32 monitor tests as well as the sound
and HDMI tests:

- `sound_tb`: registers, read-back, the tick period (shortened to 8 clocks
  for simulation), the phase accumulator and square wave, and silence.
- `ym2149_tb`: startup silence, register read/write through `$8050`/`$8051`,
  a measured 440 Hz half-period of 28,626 pixel clocks in JT49, and the mixed
  audio output going through both signs.
- `ym2149_card_tb`: loads `CHIPTUNE.BIN` at `$0300` through bootmon65, checks
  the first YM2149 frame, and sees JT49 start toggling.
- `sound_card_tb`: loads `BEEP.BIN` at `$0300` through bootmon65, hears both
  signs of the wave, and checks that the beep mutes and returns.
- `hdmi_tb`: decodes two complete 640 × 480 frames from `hdmi.v`: all video
  pixels, control periods, preambles and guard bands; every packet of the
  2,100 slots; every BCH parity byte; General Control, AVI, Audio and SPD
  bytes; ACR N and CTS; and every recovered audio sample in order with its
  IEC 60958 parity and channel status.

`make board` fits the Tang Nano 20K: the build uses 36 of its 46 BSRAM blocks
and meets timing for the 25.2 MHz pixel clock.

## Where we are

The computer has a voice now, and no wire was added to the board. The square
wave is there for beeps, and the JT49 YM2149 gives it three tone channels,
noise and envelopes. The SD card holds an example for each device; the
bitstream holds neither tune.
