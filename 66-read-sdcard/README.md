# Chapter 66: Reading the SD Card

This folder adds an SD card to the computer of chapter 23, and two commands to
its monitor: `LOAD`, which reads a file from the card into the RAM, and `DIR`
(also `LS`), which lists a directory. The card holds Lee Davison's filesystem
for the 6502 (https://6502.org/users/mycorner/6502/filesys/), not FAT: the
filesystem begins at sector 0 of the card, and `tools/mkfs.py` builds an image
of it from host files. `tools/lsfs.py` lists an image on the host.

The board starts the chapter 23 monitor:

```
Our Own 6502, Gate by Gate
Chapter 66: Reading the SD Card
LOAD 0300 /tessel.bin reads a file from the card.
0300R runs it.

*
```

Type the two lines and the program from chapter 65 runs:

```
*LOAD 0300 /tessel.bin
LOADED 5615
*0300R
```

`LOADED 5615` is the length of the file in hexadecimal: 22,037 bytes.

## The four addresses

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

The second makes a card with both programs. `mkfs.py` prints:

```
basic.bin: 8491 bytes, header at $0008
tessel.bin: 22037 bytes, header at $2140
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

`basic.bin` and `tessel.bin` both load at `$0300`, so only one of them is in
the RAM at a time. S1 starts the monitor again.

## The pins

The six pins of the built-in microSD socket are 80 to 85: `SD_DAT2`, `SD_DAT3`,
`SD_CMD`, `SD_CLK`, `SD_DAT0`, `SD_DAT1`. The reader uses `SD_CLK`, `SD_CMD`
and `SD_DAT0`, and holds the three others at 1, so that the card answers on
`DAT0` alone. Nothing needs wiring: the socket is on the board.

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

## Test benches

`make test` runs the fifteen test benches and the two tools' tests;
`make test-mkfs` and `make test-lsfs` run only the tools' tests, and
`make test-tessel` loads the program from chapter 65. `tools/test_mkfs.py` and
`tools/test_lsfs.py` read the images with their own parsers, so that a mistake
in the builder cannot hide in its own reader. The new test benches are:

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
