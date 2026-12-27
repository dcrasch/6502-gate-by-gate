# Chapter 65: Tessellation for Gate by Gate

<https://github.com/dcrasch/tc64/> is the repository of a C64 program,
"Tessellation for the C64", a port of
"Tessellation for the Palm" (c) David Rasch 1998-2003, GPL v2 or later.
This folder is that program, ported to our computer.

![The editor in the emulator of chapter 64: the square, with two of its sides bent](editor.png)

This is the editor, in the emulator of chapter 64: the square, with a vertex
added to its left side and moved, and a second one, on its top side, still
grabbed by the cursor. Each side moves with the side it corresponds to, so
that the figure still tiles.

The port is small because our display works like the C64's hires bitmap
mode: a bitmap of 320 by 200 pixels at `$A000` and, for every cell of 8 by 8
pixels, a byte of two colors at `$9C00` (ink in the high nibble, paper in the
low). The C64 original draws into the very same bitmap, but its color memory
is at `$8400`, its pixels are interleaved, and it talks to a VIC and a CIA
that our computer does not have. So:

- `tessel.c` keeps the whole editor and the tessellation; what changed is
  where it writes (colors at `$9C00`), how it reads its font (the monitor's
  font in the ROM, at `$C000`), and how it reads the keyboard (through the
  queue at `$8020`, see `sys.s`).
- `line.s` draws Bresenham lines. Here a row of the bitmap is 40 consecutive
  bytes, so the byte of the pixel x is `x / 8`, not the C64's `x & ~7`.
  The assembler works out where each row begins, as in chapter 17's `draw.s`.
  A small `__fastcall__` adapter connects the C call to the drawing routine.
- `sys.s` is new: a keyboard reader in the style of chapter 21, with the
  four arrow keys that the monitor's layout leaves out, and a way back to
  the monitor. It reads the serial link too, so keys typed on the Mac reach
  the program, and echoes each one, so that the tool knows it was read.

## Run it

The circuit is chapter 23's, unchanged. Start the monitor on the board and:

```
make            # build/tessel.bin, the program for the RAM
make send-tessel
```

Without a board, `make run` starts it in the emulator of chapter 64
(`../64-emulate-the-6502`), in a window: it builds the emulator, and chapter
23's ROM, if they are missing.

`make send-tessel` sends the program over the serial link, then runs it from
`$0300`, as chapter 20's monitor does for every RAM program. On the board,
do the same by hand: load the bytes with `3...:` lines and `0300R`.

The program reads the serial link as well as the keyboard (`sys.s`), so the
Mac can press its keys: with `make send-tessel TYPE='jjjjj'`, the tool sends
those keys to the program once it runs, one at a time, each waiting for its
echo to come back. This is what `--type` does in the emulator's window, but
over the wire; `<` and `>` are the left and right arrows.

## The keys

```
CRSR        move the cursor 1 unit     I J K L  move 4 units
SPACE/RET   grab a vertex (or break a line) and, on the next press, drop
DEL         remove the last selected vertex
1 2 3       figure: square, square90, triangle
R           reset   F  fit     Q or ESC  back to the monitor
any other key  show the tessellation; any key returns to editing
```

The arrow keys are `KEY_LEFT` and friends in `sys.s`. Held down, the arrows,
the space bar and the two delete keys repeat, as the cursor keys, SPACE and
INST/DEL do on a C64: after half a second, then twenty times a second.

## Build it

The program is built with cc65, the same toolchain that built the C64
original, but against `-t none` instead of `-t c64`, and linked with
`tessel.cfg` into the RAM at `$0300`. Nothing is kept in the file but the
program's own bytes, and its place is `$0300` to about `$5F74`; the rest up to
`$7800` is free, and the C stack uses `$7800` to `$7FFF`.

## Calling the line routine from C

In `tessel.c`, the line routine is declared like this:

```c
void __fastcall__ line(int x0, int y0, int x1, int y1);
```

`__fastcall__` is a cc65 calling convention: the rightmost argument goes in
registers instead of on the C stack. Here each `int` is 16 bits, so `y1`
arrives with its low byte in `A` and its high byte in `X`. The other three
arguments are still on the C stack. At entry, the zero-page pointer `sp`
points to `x1`; `y0` is at `sp + 2` and `x0` at `sp + 4`. This is separate
from the 6502 hardware stack, where `JSR` puts the return address.

In `line.s`, `_line` stores `y1` and copies the six stack bytes into the
coordinate variables that Bresenham already uses. It calls cc65's `incsp6`
to drop those bytes, then falls straight into `_aline`. The drawing routine's
`RTS` returns to the C caller. The drawing mode is shared separately through
`lmode` (set, clear, or XOR). Passing `y1` in registers saves a stack push at
each call; the adapter leaves the drawing algorithm unchanged.

## The screenshot

The picture above was made without a screen, with the emulator's options for
tests: `--type` presses the keys, each held down for `--hold` pictures.

```
SDL_VIDEODRIVER=dummy ../64-emulate-the-6502/emu --window --frames 900 \
    --type 'jjjjjjjjjj lllii lllllliiiiiiii kkkjj' --hold 6 --shot editor.bmp \
    --run build/tessel.bin ../23-running-the-basic-bill-gates-wrote/rom.hex
```

`editor.png` is that picture, 320 by 240, at twice its size.
