# Chapter 64: Emulate the 6502

This chapter adds no gate and no wire. It is a program for your own computer, written in C, that is the machine of chapter 23. Not our gates: the same memory map, so that the same `rom.hex` runs, with its monitor and with the BASIC that Bill Gates wrote.

There are two reasons to want that. The first is the obvious one: without a board, you can still run the ROM of chapter 23, look at its monitor, and type at its BASIC. The second is the reason the next chapter exists: a program written for our computer can be tried in the emulator, in a window, before it ever reaches the board. Chapter 65 does exactly that.

The whole emulator is one file, `emu.c`. The 6502 itself is not ours here. It is the core of sim65, from cc65, unchanged, in the `sim65/` folder. sim65 is the simulator that ships with cc65, the toolchain we have used since chapter 7. What `emu.c` writes is everything around that core: the memory, the serial link, the picture, and the keyboard.

## What you need

- A C compiler, `make`, `pkg-config`, and SDL2. No board, and no FPGA tools.
- Chapter 23's ROM. It is built in chapter 23's folder if it is missing, and building it needs cc65 and, once, an internet connection, since `make` fetches Microsoft's BASIC there.

That is all. The folder is `64-emulate-the-6502`.

## The same memory map

The emulator is not a new machine. It is chapter 23's machine, at the same addresses, so that the same program runs on both without a change. Here is the map, next to the chapter that gave each part its address.

| Address | What it is | Where it comes from |
|---|---|---|
| `$0000-$7FFF` | the RAM: 32,768 bytes | chapters 8 and 23 |
| `$8000` | the six LEDs | chapter 10 |
| `$8010` | the serial link: read a byte, write a byte | chapter 19 |
| `$8011` | bit 7: a key waits; bit 6: a byte is going out | chapter 19 |
| `$8020` | the keyboard: read the first byte of the queue | chapter 21 |
| `$8021` | bit 7: at least one byte waits | chapter 21 |
| `$9C00-$9FFF` | the colors, one byte for each cell of 8 by 8 pixels | chapters 6 and 17 |
| `$A000-$BFFF` | the bitmap, one bit for each pixel | chapters 6 and 17 |
| `$C000-$FFFF` | the ROM, from `rom.hex` | chapters 8 and 23 |

There are two differences, both for the emulator's convenience. The board keeps one byte of what you type and loses the rest, as chapter 19 found; the emulator keeps four thousand, so that a whole file pasted into the terminal loses nothing. And without a window the picture is only kept, not shown: the emulator writes the bytes to the same memory the board uses, and nothing looks at them.

The code that reads and writes the memory is one pair of functions, `MemReadByte` and `MemWriteByte`, and they decode the address exactly as `computer.v` of chapter 23 does. A byte stored at `$8000` comes back masked to six bits, so the LEDs are read back just as they are on the board, where 85 comes back as 21 (chapter 23 met that when the BASIC looked for the end of the memory). A write to `$8010` goes to the terminal; a read of it takes a key. And a read of `$8011` says whether a key waits.

```c
uint8_t MemReadByte (uint16_t Addr)
{
    if (Addr < 0x8000 || Addr >= 0x9C00) {
        return Mem[Addr];       /* RAM, picture, ROM */
    }
    switch (Addr) {
        case 0x8000:
            return Mem[Addr];               /* the LEDs, read back */
        case 0x8010:                        /* the serial link */
            if (Count > 0) { ... }          /* a key typed: give it */
            return 0;
        case 0x8011:
            return Count > 0 ? 0x80 : 0x00; /* bit 7: a key waits */
        ...
    }
}
```

## The processor, borrowed

The core of sim65 runs one instruction with `ExecuteInsn()`, and asks the memory for its bytes through the two functions above. It expects a few names to exist around it: `Mem`, `Peripherals`, the trace hooks, and `ParaVirtHooks`. `emu.c` gives it those, empty.

Everything the core does with them is the 6502 we built in chapters 8 to 16: the same opcodes, the same addressing modes, the same flags, the same interrupts. Nothing in this chapter re-explains the processor, because the processor is not new. Only its surroundings are.

## The window

With `--window`, the emulator opens a window, shows the picture, and turns the keys of your keyboard into the reports of a USB keyboard. The window draws what `display.v` of chapter 17 does: a bit for each pixel of the bitmap, and, for each cell of 8 by 8 pixels, the two colors of the color byte, ink in the high nibble and paper in the low. The picture is 320 by 200, with twenty rows of border above and below, and the border is light blue, the color the board shows.

The window runs at the board's speed. One frame is a sixtieth of a second, and the processor does 12,600,000 cycles in a second, so the emulator runs 210,000 cycles, draws, waits for the rest of the frame, and begins again.

```c
#define CYCLES  (12600000 / 60) /* the board's cycles in a sixtieth of a second */
...
while (Done < CYCLES) {
    Done += ExecuteInsn ();
}
```

## The keyboard

The window's keys become the frames of the CH9350, the module of chapter 21, so that the same keyboard code of chapter 22 reads them. SDL, the library that opens the window, gives each key the same code that a USB keyboard sends; the emulator keeps the eight bytes of the report, and wraps them, with `57 AB 01`, into the queue at `$8020` that chapter 21 put on the bus.

```c
static const uint8_t Header[3] = { 0x57, 0xAB, 0x01 };
...
Queue[QIn++] = Header[I];
Queue[QIn++] = Report[I];
```

F11 is button S1, the reset, and F12 is S2, the interrupt, as in chapters 15 and 20. Closing the window leaves.

## The terminal

Without a window, the serial link of chapter 19 is your terminal. What the computer sends, you read; what you type, the computer reads. Three keys are special, and they are the two buttons and the way out.

```
Ctrl-C   button S2 (NMI): stops a BASIC program
Ctrl-R   button S1: reset
Ctrl-X   leave
```

The emulator is careful not to burn your computer's processor. When the program waits for a key, the emulator waits with it, and only looks again when something arrives. The board cannot do that, because it has nothing else to do: a program on the board spins. The emulator sleeps.

## Run it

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

`--run` puts the program at `$0300` and types `0300R` to the monitor, which is exactly what chapter 20's monitor expects for a program in the RAM. `--keys` types a text to the monitor at the start, with `\r` for Return; `--keys 'D000R\r\r\r'` starts the BASIC and answers its two questions. The rest of the options are for the test benches: `--frames N` leaves after N pictures, `--shot file.bmp` writes the last one, and `--type text` presses keys in the window, each held down for `--hold N` pictures, with `<` and `>` for the two arrows.

![Figure 64.1. The maze of chapter 23, drawn in the emulator's window](images/maze.png)

The picture above is `make maze`: chapter 23's `maze.s`, a program for the RAM, after it has drawn its first maze in the emulator's window. It was made without a screen, with the options for tests, so that a script can take it.

## Where we are

We have a second machine that is not a second machine: the computer of chapter 23, in software, at the same addresses, so that the same ROM and the same programs run. We will use it in the next chapter, when we write a program in C and want to see it before it goes to the board.
