# Chapter 67: Sound

Chapter 67 adds a square-wave sound device and a YM2149 to the
[chapter 66 computer](../66-read-sdcard/README.md). Both devices start silent
and are controlled by programs. There is no tune in the FPGA bitstream or
monitor ROM. The two devices are mixed and sent as 48 kHz PCM audio over the
existing HDMI cable; no extra connector or wiring is needed.

## Build the card and run the examples

Build chapter 23 first to fetch the Microsoft BASIC sources, and chapter 65
to build `tessel.bin`. In this directory, run:

```sh
make image
mdir -i build/fs.img ::
```

`make image` needs `mkfs.fat` (dosfstools), `mcopy` (mtools), and `bsdtar`
(libarchive, to unpack the YM source). It builds a 40 MiB FAT32 image with
these four entries:

```text
.l
01 BASIC   BIN
02 TESSEL  BIN
03 BEEP    BIN
04 CHIPTUNEBIN
```

With the chapter 67 bitstream loaded, prepare a microSD card using the
[chapter 66 instructions](../66-read-sdcard/README.md#preparing-a-card),
then use `l` to confirm the indices on your card. At the `.` prompt, type
these commands to load and run the beep:

```text
l 03 0300
g 0300
```

For the chiptune:

```text
l 04 0300
g 0300
```

All four programs load and start at `$0300`. The beep plays a short 440 Hz
tone; the chiptune plays about 100 seconds of `Great.ym` from
[ym2149-rs](https://github.com/slippyex/ym2149-rs/tree/main/examples). Both
mute their sound device and return to the monitor when finished. S1 resets
the machine and stops playback. `make beep` and `make chiptune` build the
individual examples without building the card. To run BASIC instead, use
`l 01 0300` and `g 0300`.

The board continues to read the microSD socket in native SD mode. The
monitor accepts read-only FAT32 volumes, directly on the card or in a
supported MBR partition. Old Lee Davison filesystem images are not compatible
with this monitor. See chapter 66 for the monitor command reference and the
SD registers at `$8030`–`$8036`. The shared monitor also supports [XMODEM
upload and download](../66-read-sdcard/README.md#serial-file-transfers) without
an SD card. The ROM uses the standard ANSI US USB HID keyboard layout in
`layout-us.s`.

## The square-wave device

| Address | Read | Write |
|---|---|---|
| `$8040` | Phase increment low byte | Set it |
| `$8041` | Phase increment high byte | Set it |
| `$8042` | Volume, 0 to 255 | Set it; 0 is silence |

`sound.v` advances a 16-bit phase 48,000 times a second and uses its top bit
to select `+volume × 128` or `−volume × 128`. Volume or increment zero
produces silence. The increment is `round(frequency × 65536 / 48000)`;
`beep.s` uses `$0259` for 440 Hz. BASIC can write these three registers with
`POKE 32832,lo: POKE 32833,hi: POKE 32834,volume`.

One audio sample is produced every 525 ticks of the 25.2 MHz pixel clock.
Reset clears the sound registers without stopping the HDMI audio clock.

## The YM2149

`ym2149.v` wraps [Jose Tejada's JT49 core](https://github.com/jotego/jt49):

| Address | Read | Write |
|---|---|---|
| `$8050` | — | Select a YM2149 register, 0 to 15 |
| `$8051` | Read the selected register | Write it |

The YM2149 provides three tone channels, noise and an envelope generator.
The wrapper generates 5 clock-enable pulses per 63 pixel clocks, yielding a
2 MHz chip clock. A tone's frequency is `2,000,000 / (16 × period)`. The
wrapper samples the output at 48 kHz, removes the DC component, and mixes it
with the beeper before sending it to HDMI.

`tools/ym2149_regs.py` converts `examples/Great.ym` into 50 Hz frames. Each
frame contains changed `(register, value)` pairs, ending in `$FF`.
`chiptune.s` writes the registers through the bus and waits about 20 ms per
frame. Only the loadable `CHIPTUNE.BIN` contains the tune data. `sound.cfg`
links both examples below the monitor's sector buffer at `$7E00`.

## HDMI and board pins

`hdmi.v` sends audio packets and InfoFrames in data islands during horizontal
blanking. `tmds.v` provides the TERC4 encoder and guard bands. Audio and video
use the existing four TMDS pairs, and the microSD pins are unchanged from
chapter 66. Use an HDMI monitor or TV with audio; a DVI-only display may ignore
the audio or fail to accept the signal. The
[chapter text](../docs/67-sound.md#sound-over-hdmi) describes packet timing.

## Building and testing

`make program` assembles the monitor ROM; `make board` builds `build/board.fs`.
`make flash-board` sends that bitstream to the connected Tang Nano 20K.
`make keep-board` writes it to flash so it persists after power-off.
For `make board`, synthesis, place-and-route, and packing run in order.
nextpnr uses router2, which is faster than the default router1 on this
design; override it with `make board ROUTER=router1` if needed.

`make -j4 test` runs the CPU, peripherals, FAT32 monitor, board and HDMI
simulations. `make test-sound` and `make test-ym2149` check the sound registers,
timing and startup silence. `make test-sound-card` and `make test-ym2149-card`
load and launch the two examples through bootmon65. `make test-basic` and
`make test-tessel` additionally exercise programs built from earlier chapters.
`tools/mkfs.py` and `tools/lsfs.py` are retained only for legacy images.

## Sources and licenses

- `jt49/` is Jose Tejada's unmodified YM2149 core (GPL-3.0).
- `sd_reader.sv` and `sdcmd_ctrl.sv` are from WangXuan95's
  [FPGA-SDcard-Reader](https://github.com/WangXuan95/FPGA-SDcard-Reader), with
  small toolchain compatibility changes (GPL-3.0; see `LICENSE-GPL-3.0`).
- `examples/Great.ym` comes from the ym2149-rs examples directory.
- HDMI packet and coding details follow HDMI 1.4. The scheduling and fixed
  InfoFrames were guided by [hdl-util/hdmi](https://github.com/hdl-util/hdmi)
  (MIT / Apache 2.0) and [machdyne/zeitlos](https://github.com/machdyne/zeitlos)
  (MIT).
- bootmon65 and the FAT32 reader are shared with chapter 66; see
  [their license](../66-read-sdcard/bootmon65/LICENSE). The remaining chapter
  code is under the repository's [MIT license](../LICENSE).
