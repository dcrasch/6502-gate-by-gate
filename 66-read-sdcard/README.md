# Chapter 66: Reading the SD Card

This folder adds an SD card to the computer of chapter 23. The board has a socket for a microSD card, wired to six pins of the chip; a reader in the circuit brings the card up and reads it a sector at a time, and the program of the board, `sdcard.s`, reads the first sector of the card and writes its first ten bytes on the screen:

```
Our Own 6502, Gate by Gate
Chapter 66: Reading the SD Card

First sector: 00 01 02 03 04 05 06 07 08 09
```

## The three addresses

The card sits on the bus like the keyboard and the serial link, at three addresses:

| Address | Read | Write |
|---|---|---|
| `$8030` | the next byte of the sector; reading it takes it, and the one after comes up | — |
| `$8031` | the state of the card: bit 7 at 1, a byte waits; bit 6 at 1, the card is busy; bits 1 and 0, the kind of card (0 unknown or none, 1 SDv1, 2 SDv2, 3 SDHCv2) | — |
| `$8032` | — | start reading sector 0. Any byte does |

The reader brings the card up on its own as soon as the reset lets go; that takes about a second, and while it does the LEDs show the state of the card. Writing `$8032` asks for the first sector; the state's bit 7 then says when its bytes may be read from `$8030`.

## The pins

The six pins of the built-in microSD socket are 80 to 85: `SD_DAT2`, `SD_DAT3`, `SD_CMD`, `SD_CLK`, `SD_DAT0`, `SD_DAT1`. The reader uses `SD_CLK`, `SD_CMD` and `SD_DAT0`, and holds the three others at 1, so that the card answers on `DAT0` alone. Nothing needs wiring: the socket is on the board.

## Preparing a card

Any microSD card works, but the ten bytes the program shows are the first ten of the card's first sector, which for a real card is the master boot record and looks like `FA 33 C0 8E ...`. To see the pattern the test benches use, write `0, 1, 2 ... 255, 0, 1 ...` over the first sector, then again over the rest if you like:

```
head -c 512 /dev/urandom > /dev/null      # or any file of 512 bytes
python3 -c "import sys; sys.stdout.buffer.write(bytes(range(256))*2)" > sector0.bin
sudo dd if=sector0.bin of=/dev/sdX bs=512 count=1 conv=notrunc
```

Then the screen says `First sector: 00 01 02 03 04 05 06 07 08 09`, which is what `sdcard_tb` checks in the simulator.

## Where the SD reader comes from

`sd_reader.sv` and `sdcmd_ctrl.sv` are from WangXuan95's project **FPGA-SDcard-Reader**: https://github.com/WangXuan95/FPGA-SDcard-Reader. They are the two modules that bring an SD card up and read one sector of it; we use them as they are, with only the small changes the book's toolchain needs (yosys does not accept an initializer on an inline `enum`, and does not accept default argument values on a task). The original is GPL-3.0, and this folder carries a copy of that license in `LICENSE-GPL-3.0`; those two files are under it. Everything else in this folder is ours, under the MIT license of the repository (`../LICENSE`).

`sdcard.v` is ours: it wraps `sd_reader.sv` as a device on the bus, gathering the 512 bytes of a sector into a buffer so that the processor may read them at its own speed, as the keyboard's bytes wait in a queue. `sdcard.s` is ours too: the program of the board. `sdcard_model.v` is ours, for the test benches only: it is a model of an SD card, not a card, and it is never given to the tools that build the circuit.

## Test benches

`make test` runs the fifteen test benches. The new ones are `sdcard_tb`, which runs the reader against the model of a card and checks all 512 bytes of the first sector; and the three that run the whole computer, the picture and the board with the card on its pins (`computer_tb`, `frame_tb`, `board_tb`), where the model stands in for a real card and the program's line is checked on the screen and on the serial link.
