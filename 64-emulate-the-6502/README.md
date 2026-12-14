# Chapter 64: Emulate the 6502

This folder is an emulator for the computer of chapter 23, in software: not
our gates, but the same memory map, so the same `rom.hex` runs, with its
monitor and Microsoft's BASIC. It is one file, `emu.c`. The 6502 itself is
the core of sim65, from cc65, unchanged, in `sim65/` (see `sim65/LICENSE`);
`emu.c` gives it the memory, the serial link, the picture and the keyboard.

![The maze of chapter 23, drawn in the emulator's window](maze.png)

This is `make maze`: chapter 23's `maze.s`, a program for the RAM, after it
has drawn its first maze in the emulator's window.

## Run it

You need a C compiler, `make`, `pkg-config` and SDL2. Chapter 23's ROM is
built there if it is missing (see its README: it fetches the BASIC once).

```
make          # build ./emu
make run      # the ROM in the terminal: D000R starts the BASIC
make window   # the same, in a window: the picture and a USB keyboard
make basic    # the BASIC in the window: D000R and its two questions are typed for you
make maze     # chapter 23's maze.s, in the window
make clean    # remove ./emu
```

To run any program for the RAM in the window, as chapter 65 does:

```
./emu --window --run program.bin ../23-running-the-basic-bill-gates-wrote/rom.hex
```

## The memory map

```
$0000-$7FFF   RAM
$8000         the six LEDs (kept, and read back)
$8010         the serial link: read, the key typed; write, to the terminal
$8011         bit 7 at 1: a key waits. Bit 6 is always 0: sending takes no time
$8020/$8021   the keyboard's module: with --window, the keys of the window,
              as frames of the CH9350; without, never anything
$9C00-$BFFF   the picture: with --window, shown; without, only kept
$C000-$FFFF   ROM, from rom.hex
```

## The options

```
emu [--window] [--run program.bin] [--keys text] [rom.hex]
```

- `--window` opens a window: the picture, at the board's speed (12.6 million
  cycles a second), and a USB keyboard. The terminal stays the serial link.
- `--run program.bin` puts a program for the RAM at `$0300`, and types
  `0300R` to the monitor.
- `--keys text` types this text to the monitor at the start, over the serial
  link; `\r` in it is Return. `--keys 'D000R\r\r\r'` starts the BASIC and
  answers its two questions.

For tests: `--frames N` leaves after N pictures, `--shot file.bmp` writes the
last one, `--type text` presses those keys in the window (`<` and `>` are the
arrows left and right), each held down for `--hold N` pictures.

## The keys

In the window, F12 is button S2 (NMI) and F11 is button S1 (reset); close the
window to leave. In the maze, S2 means no more waiting between the cells.

In the terminal:

```
Ctrl-C   button S2 (NMI): stops a BASIC program
Ctrl-R   button S1: reset
Ctrl-X   leave
```

## The screenshot

The picture above was made without a screen, with the options for tests:

```
SDL_VIDEODRIVER=dummy ./emu --window --frames 260 --shot maze.bmp \
    --run ../23-running-the-basic-bill-gates-wrote/build/maze.bin \
    ../23-running-the-basic-bill-gates-wrote/rom.hex
```

`maze.png` is that picture, 320 by 240, at twice its size.
