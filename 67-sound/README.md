# Chapter 67: Sound

This folder adds sound to the computer of chapter 66. It keeps the SD card
reader and its two monitor commands, `LOAD` and `DIR` (also `LS`), and gives
the processor three more addresses, `$8040` to `$8042`, for a square-wave
sound device. The sound goes out over the existing HDMI cable in the blanking
intervals of the picture, as HDMI audio packets: there is no extra pin, wire,
DAC or speaker connector.

The card holds Lee Davison's filesystem for the 6502
(https://6502.org/users/mycorner/6502/filesys/), not FAT; `tools/mkfs.py`
builds an image from host files and `tools/lsfs.py` lists one on the host.
This chapter's card also carries `/sound.bin`, a short tune built from
`sound.s`.

The board starts the monitor:

```
Our Own 6502, Gate by Gate
Chapter 67: Sound
LOAD 0300 /sound.bin plays a tune over HDMI.
0300R runs it.

*
```

Type the two lines and the tune plays over the monitor's speakers:

```
*LOAD 0300 /sound.bin
LOADED 0076
*0300R
```

`LOADED 0076` is the length of the file in hexadecimal: 118 bytes. The monitor
makes the same sound if you write the registers from a program of your own,
or from BASIC with `POKE`. The program from chapter 65 still loads and runs
with `LOAD 0300 /tessel.bin`: it is the same card system underneath.

## The three sound addresses

The sound device sits on the bus like the LEDs, the keyboard and the SD card:

| Address | Read | Write |
|---|---|---|
| `$8040` | the low byte of the phase increment | set the low byte |
| `$8041` | the high byte of the phase increment | set the high byte |
| `$8042` | the volume, 0 to 255 | set the volume; 0 is silence |

The device counts a 16-bit phase up 48,000 times a second and makes its top
bit a square wave. The frequency is

```
frequency = increment * 48000 / 65536 Hz
```

so the increment for a note is `round(frequency * 65536 / 48000)`. For middle
C, 261.63 Hz, that is `$0165`; for E4, 329.63 Hz, `$01C2`. The resolution is
0.7324 Hz. Each sample is `+volume * 128` or `-volume * 128` as a signed
16-bit number, and both left and right HDMI channels carry it. Reset stops the
sound and clears the three registers. Writing an increment of 0 also silences
it, even if the volume is not 0.

The sample rate comes from the pixel clock, not a second clock: 25,200,000
divided by 48,000 is exactly 525 pixel clocks, so `sound.v` produces one
sample every 525 ticks. The board's HDMI transmitter picks the samples up and
sends them as audio packets.

The tune is also built into `sound.v`, so it is part of `board.fs` and starts
by itself as soon as the board comes out of reset: it does not need the SD
card or a program to start it. Any write to `$8040`–`$8042` from a program
takes over from the built-in tune immediately; when the built-in tune ends on
its own, the output goes silent until a program writes the registers. Loading
and running `/sound.bin` from the card plays the same tune again under the
processor's control.

## Sound over HDMI

Chapter 5's TMDS encoders send pixels and control characters, which is a DVI
signal: monitors accept it, but it carries no sound. A true HDMI signal uses
the blanking interval after each line to send *data islands*: packets encoded
in TERC4 instead of ordinary TMDS, with BCH parity. The picture and its timing
do not change.

The horizontal sync pulse is low from pixel 656 to 751. The data island sits
wholly inside that low pulse, so both sync edges stay in ordinary control
periods; a DVI-only monitor or an HDMI-to-DVI adaptor never loses a sync edge:

| Pixels | What it is |
|---|---|
| 0–639 | picture |
| 640–659 | control (hsync falls at 656) |
| 660–667 | data-island preamble (8 pixels) |
| 668–669 | leading guard band |
| 670–733 | two packets, each 32 pixels: 4 bytes of header (with BCH) and 4 × 7 bytes of body (with BCH) |
| 734–735 | trailing guard band |
| 736–789 | control (hsync rises at 752) |
| 790–797 | video preamble, before a line with a picture |
| 798–799 | video guard band, before a line with a picture |

Every line sends an island, including lines in the vertical blanking. The
two packet slots are filled in this order:

1. **Audio clock regeneration** when due: N = 6144 and CTS = 25200 tell the
   display to rebuild the 48 kHz sample clock from the 25.2 MHz TMDS clock
   (`25,200,000 × 6144 / (128 × 25200) = 48,000`). One is sent every 48
   samples, or 25,200 pixel clocks.
2. **Audio sample packet** when four samples have arrived: four 16-bit mono
   frames, both channels the same, wrapped in IEC 60958 subframes with even
   parity and the consumer channel status bits for 48 kHz, 16-bit PCM. The
   header's B flag marks the first frame of each 192-frame channel status
   block.
3. **General Control Packet** (clear AV mute), **AVI InfoFrame**, **Audio
   InfoFrame** and **SPD InfoFrame** once per frame, after vertical sync
   begins, so the display knows the picture is 640 × 480 (VIC 1), RGB full
   range, 4:3, underscan, with two PCM channels. The SPD names the source
   "6502" / "Our Own 6502".
4. **Null packets** in any slot that has none of the above.

`hdmi.v` builds the packets and schedules them from the pixel coordinates;
`tmds.v` extends chapter 5's encoder with the guard bands and the TERC4 table.
`board.v` passes the pixel's place and the sound sample to `hdmi.v`, and the
three 10-bit codes go through the same serializers and HDMI pins as before.
No pin, wire or clock is added. A DVI-only display may ignore the islands or
refuse the signal; an HDMI monitor or television with speakers plays the
sound.

## The four addresses of the SD card

The card sits on the bus like the keyboard and the serial link, at four
addresses:

| Address | Read | Write |
|---|---|---|
| `$8030` | the next byte of the sector; reading it takes it, and the one after comes up | — |
| `$8031` | the state of the card: bit 7 at 1, a byte waits; bit 6 at 1, the card is busy; bits 1 and 0, the kind of card (0 unknown or none, 1 SDv1, 2 SDv2, 3 SDHCv2) | — |
| `$8032` | — | start reading the selected sector. Any byte does |
| `$8033` | — | select a sector for the next read, 0 to 255. Reset selects sector 0 |

The reader brings the card up on its own as soon as the reset lets go; on the
board that takes about a second. `LOAD` waits a few seconds for a sector and
then says `? No card` if none comes. A read is: write the sector number at
`$8033`, write anything at `$8032`, wait for bit 7 of `$8031`, then read the
512 bytes at `$8030`, one at a time.

Our filesystem images are at most 64 kilobytes, 128 sectors, because every
offset and length in Lee Davison's filesystem is 16 bits. One byte of sector
number is therefore enough.

## The filesystem

The format is Lee Davison's; `filesys.s` reads it and `tools/mkfs.py` writes it.
A header is

```
flags, length low, length high, name ... 0
```

Bit 6 of the flags says the payload is a directory, bit 7 says the entry is
deleted, and the 16-bit little-endian length counts the bytes of the payload.
A directory's payload is a list of 16-bit absolute offsets of the headers of its
entries; a file's payload begins right after the name's 0.

The root is the header at offset 0. It is a directory with an empty name, so its
payload begins at offset 4, and the files `mkfs.py` writes have their headers
and payloads after it.

`LOAD` reads the path from the first `/` to the Return and matches names case
for case: `/tessel.bin` is not `/TESSEL.BIN`. The command itself and the
hexadecimal address may be in either case. Paths may name directories, as in
`/tools/hello.bin`, though `mkfs.py` puts every file in the root.

`LOAD` checks the length before it copies anything. A file that would end past
`$8000` is refused, so that check never copies a partial file. The answers are

```
LOADED hhhh      the file is in place; hhhh its length in hexadecimal
?                the LOAD command is not well formed
? Not found      no such entry on the card
? No card        the card did not answer
? Too big        the file would not fit in the RAM
? Directory      the path names a directory
? Filesystem     a header is damaged, or a directory runs past its length
```

The destination must be in RAM, `$0200` to `$7FFF`; `LOAD` refuses the monitor's
page zero and its stack, and the device addresses, and says `?` for them. The
rest of the monitor is chapter 23's: `hhhhR` runs a program, `hhhh` shows a
byte, `hhhh.hhhh` a block, `hhhh: bytes` stores, and Return repeats.

## Listing a directory

`DIR` lists the root directory; `DIR /tools` lists another, and `LS` is another
name for the same command. A file's line ends with its length in hexadecimal,
and a directory's with a slash:

```
*DIR
prog.bin 0006
tools/
*DIR /tools
hello.bin 0010
```

Without a path `DIR` lists the root. A path must begin with `/`, and its names
keep their case: `DIR /TOOLS` is not `DIR /tools`. The answers to a bad command
are `?` (no slash after `DIR`), `? Not found` (no such entry) and
`? Not a directory` (the path names a file). `? No card` and `? Filesystem`
mean the same as they do for `LOAD`. A subdirectory has to be made by
something other than `mkfs.py`; the reader understands one, but the builder
writes only the root.

## Making an image

`tools/mkfs.py` takes the image to write and the host files to put in its root
directory, each under its basename:

```
python3 tools/mkfs.py build/fs.img prog.bin ../65-write-and-run-c-code/build/tessel.bin
```

It prints the length and header offset of each file. It refuses names longer
than 255 bytes, names that contain `/` or a null byte, two files with the same
name, a file longer than 65,535 bytes, and an image that would pass 65,536 bytes.
The image is padded with zeros to a whole number of 512-byte sectors.

`--hex FILE` also writes the image as the 64 KiB text memory that the SD card
model (`sdcard_model.v`) reads in the test benches: one byte on each line.

`tools/lsfs.py` reads an image back and prints what `DIR` would:

```
python3 tools/lsfs.py build/fs.img
python3 tools/lsfs.py build/fs.img /tools
```

It prints a file's length in four hexadecimal digits and a directory's name
with a slash, as the monitor does, and it names the first mistake in the image
if one is found.

### A real card

The image goes at the beginning of the card; it is not a FAT filesystem, so a
card made this way should be one you keep for this computer. On Linux, with the
card at `/dev/sdX`:

```
python3 tools/mkfs.py build/fs.img build/prog.bin
sudo dd if=build/fs.img of=/dev/sdX bs=512 conv=notrunc
sync
```

Only the first 128 sectors need to be written, but the filesystem reads nothing
beyond them, so the rest of the card may hold anything. To put several files on
the card, list them all in one `mkfs.py` command; the root is built in that one
step.

## The tune on the card

`sound.s` is a tiny 6502 program linked at `$0300` by `sound.cfg`. It plays
the opening of "Ode to Joy" by storing three bytes per note into the sound
registers: increment low, increment high, and volume 64. After each note it
waits about 26 ms per sweep in a simple delay loop. At the end it writes 0 to
the volume and returns with `RTS` to the monitor.

```
make sound
```

builds `build/sound.bin` (118 bytes). `make image` puts it on the card with
the BASIC and `tessel.bin`. On the board:

```
*LOAD 0300 /sound.bin
LOADED 0076
*0300R
```

The tune plays for a few seconds over HDMI and the `*` prompt returns.
Because the sound device uses only three RAM addresses, the BASIC can also
play tones with `POKE 32832,lo: POKE 32833,hi: POKE 32834,volume`.

## BASIC from the card

Chapter 23's BASIC is linked at `$D000` and lives in the ROM, so its
`basic.bin` cannot be loaded by `LOAD`, which writes only the RAM at
`$0200`-`$7FFF`; this chapter's ROM holds the monitor alone. The folder builds
a copy of the BASIC for the RAM at `$0300` instead, from the same
mist64/msbasic sources: `basic.s` is chapter 23's file with one change, and
`basic.cfg` links it at `$0300`. The change is the room the BASIC gives a
program: it begins above the BASIC itself, at `$2500`, instead of at `$0300`.

Build chapter 23 first (its make fetches the msbasic sources), then:

```
make basic
make image
```

The second makes a card with the BASIC (and, when its dependencies are
built, `tessel.bin` and `sound.bin`). `mkfs.py` prints:

```
basic.bin: 8491 bytes, header at $000A
tessel.bin: 22037 bytes, header at $2142
sound.bin: 118 bytes, header at $7765
build/fs.img: 30720 bytes, 60 sectors
```

On the board:

```
*LOAD 0300 /basic.bin
LOADED 212B
*0300R

MEMORY SIZE?
TERMINAL WIDTH?

 23295 BYTES FREE

COPYRIGHT 1977 BY MICROSOFT CO.

OK
PRINT 2+2
 4

OK
```

`LOADED 212B` is 8,491 bytes, a little over a fifth of what `tessel.bin`
takes. At `MEMORY SIZE?`, `A` makes the BASIC say who wrote it, as in chapter
23, and a Return lets it find the RAM; a Return at `TERMINAL WIDTH?` keeps the
40 columns of our screen. The RAM it finds runs from `$2500`, above its code,
to `$8000`, where the LEDs are, so it reports 23,295 bytes free.

`basic.bin`, `tessel.bin` and `sound.bin` all load at `$0300`, so only one of
them is in the RAM at a time. S1 starts the monitor again.

## The pins

The six pins of the built-in microSD socket are 80 to 85: `SD_DAT2`, `SD_DAT3`,
`SD_CMD`, `SD_CLK`, `SD_DAT0`, `SD_DAT1`. The reader uses `SD_CLK`, `SD_CMD`
and `SD_DAT0`, and holds the three others at 1, so that the card answers on
`DAT0` alone. Nothing needs wiring: the socket is on the board.

Chapter 67 adds no pins. Sound travels over the same four differential pairs
of the HDMI socket as the picture (`tmds_clk_p/n` and `tmds_d_p/n[2:0]`,
pins 33 to 40). The only thing on the other end of those pins is the HDMI
cable.

## Where the SD reader comes from

`sd_reader.sv` and `sdcmd_ctrl.sv` are from WangXuan95's project
**FPGA-SDcard-Reader**: https://github.com/WangXuan95/FPGA-SDcard-Reader. They
are the two modules that bring an SD card up and read one sector of it; we use
them as they are, with only the small changes the book's toolchain needs (yosys
does not accept an initializer on an inline `enum`, and does not accept default
argument values on a task). The original is GPL-3.0, and this folder carries a
copy of that license in `LICENSE-GPL-3.0`; those two files are under it.
Everything else in this folder is ours, under the MIT license of the repository
(`../LICENSE`).

`sdcard.v` is ours: it wraps `sd_reader.sv` as a device on the bus, gathering
the 512 bytes of a sector into a buffer so that the processor may read them at
its own speed, as the keyboard's bytes wait in a queue. `filesys.s` and the
`LOAD` command in `sdcard.s` are ours too. `sdcard_model.v` is ours, for the
test benches only: it is a model of an SD card, not a card, and it is never
given to the tools that build the circuit.

## Where the HDMI audio comes from

The packet types, TERC4 table, guard-band codes and BCH generator are from the
HDMI 1.4 specification. The scheduling approach and the fixed InfoFrame byte
values were guided by two open-source HDMI transmitters:
[hdl-util/hdmi](https://github.com/hdl-util/hdmi) (MIT / Apache 2.0) and
[machdyne/zeitlos](https://github.com/machdyne/zeitlos) (MIT). The code in
`hdmi.v` and `tmds.v` is our own plain-Verilog rewrite for this computer's
fixed 640 × 480 timing and single pixel clock.

## Test benches

`make test` runs the nineteen test benches and the two tools' tests;
`make test-mkfs` and `make test-lsfs` run only the tools' tests, and
`make test-tessel` loads the program from chapter 65. `tools/test_mkfs.py` and
`tools/test_lsfs.py` read the images with their own parsers, so that a mistake
in the builder cannot hide in its own reader. The test benches are:

- `sound_tb` writes and reads the three sound registers, checks the shortened
  48 kHz tick, and checks the phase accumulator's square wave and silence at
  volume 0 or increment 0.
- `auto_tune_tb` checks the built-in tune: it begins on reset without a
  processor write, advances from E4 to F4 after the right durations, and is
  stopped when a program writes a register.
- `sound_card_tb` puts `sound.bin` on a card, has the Mac load and run it,
  checks the first note's increment (E4) and volume, and listens for both
  signs of the square wave.
- `hdmi_tb` decodes two complete frames from `hdmi.v` as a monitor would:
  every video pixel, control code, preamble and guard band, every one of the
  2,100 packet slots, BCH parity, the General Control, AVI/Audio/SPD
  InfoFrames, ACR N and CTS, and every audio sample in order with its IEC
  60958 parity and channel status.
- `sdcard_tb` selects sectors 0, 1, 7 and 127, reads all 512 bytes of each, and
  checks them against the model's pattern.
- `computer_tb` runs the monitor and the card together. The Mac types the LOAD
  command twice, once in small letters, then a LOAD without a path, the same
  name in capitals (which the filesystem does not know), a missing name, a
  directory, `DIR` and `LS`, a directory's name that is a file and one that is
  not there, a `DIR` without a slash, and finally runs the program. It checks
  the bytes at `$0300`, the LEDs, and that nothing else in the RAM changed.
- `frame_tb` takes one full frame from the display after the monitor's prompt
  and checks every pixel against the two memories of the picture.
- `board_tb` does the same through `board.v` and the six SD pins, and checks
  that S1 starts the monitor again.

`make test-tessel` is separate, because it needs the program built in chapter
65. It makes a card from `../65-write-and-run-c-code/build/tessel.bin`, types
`LOAD 0300 /tessel.bin`, and compares all 22,037 bytes in the RAM with the file.

`make test-basic` is separate too, because it needs chapter 23's msbasic
sources. It makes the card with both files, loads `basic.bin`, starts it,
answers `MEMORY SIZE?` and `TERMINAL WIDTH?`, and checks that the BASIC says
23,295 bytes are free and that `PRINT 2+2` gives 4. The Mac waits for silence
rather than for the monitor's `*` after each line, because the BASIC's
questions end in `? `.

## Where we are

The computer now has a voice. Three memory-mapped registers feed a square-wave
oscillator whose 48 kHz sample stream is packetized and carried in HDMI data
islands, with no extra hardware on the board. The tune is built into the
bitstream and starts on power-on, so flashing `board.fs` is enough to hear it;
the SD card still holds `sound.bin` for playing the tune again.

The sound device is one monophonic square wave, not samples or multiple
voices; the next natural steps would be envelope control, more waveforms or
channels, and playing PCM files from the card.
