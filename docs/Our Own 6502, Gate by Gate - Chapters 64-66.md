# Our Own 6502, Gate by Gate
## Chapters 64, 65, 66

Volume 1 of this book, chapters 1 to 23, builds a whole 6502 computer on a Tang Nano 20K: the processor gate by gate, a screen, a keyboard, and the BASIC that Microsoft wrote. These three chapters come after it. Two of them add no gate and no wire at all; the third adds one device, the card the board has carried since the first chapter.

They are three other ways to use the machine we have built. Chapter 64 runs it in software, when no board is at hand. Chapter 65 writes a real program for it in C. Chapter 66 reads a microSD card.

Each chapter explains only what is new. Everything else was explained in volume 1, and the reference is given, chapter by chapter. If you have followed the book so far, nothing here needs a new tool, except a C compiler and, once, an internet connection.

The code is in three folders: `64-emulate-the-6502`, `65-write-and-run-c-code`, and `66-read-sdcard`.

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

# Chapter 65: Write and Run C Code

Every program in this book, so far, has been written in assembly. Chapter 7 taught the assembler, and every program since, from the maze of chapter 23 to the monitor itself, is a file of `lda` and `sta`. This chapter writes a program for our computer in C.

It is not a small program. It is an editor for tessellations, a real one, with a figure you bend and a view that tiles it across the screen. It is a port of "Tessellation for the C64", a program by David Rasch (at `github.com/dcrasch/tc64`), itself a port of "Tessellation for the Palm" of 1998. The original is GPL v2 or later, and so is the port.

Why does it port so easily? Because our screen is almost the C64's. Chapter 17 gave our computer a bitmap of 320 by 200 pixels at `$A000`, and one byte of two colors for each cell of 8 by 8 pixels at `$9C00`, ink in the high nibble and paper in the low. That is the C64's hires bitmap mode, with the same bitmap and the same idea of color memory. The differences are small, and they are exactly what the port changes.

![Figure 65.1. The editor in the emulator of chapter 64: the square, with two of its sides bent](images/editor.png)

The picture above is the editor in the emulator of chapter 64, with a vertex added to the left side of the square and moved, and a second one still held by the cursor. Each side moves with the side it corresponds to, so that the figure still tiles.

## What you need

- The board, wired as in chapter 23, and its ROM. Or, without a board, the emulator of chapter 64.
- cc65, the same toolchain that built the C64 original. Chapter 7 installed it for the assembler `ca65` and the linker `ld65`; this chapter adds its C compiler, `cc65`, and its one-command front end, `cl65`.

The circuit does not change. Chapter 23's board runs the program; chapter 64's emulator runs it in a window. The folder is `65-write-and-run-c-code`.

## What the port changes

The original program is C and assembly for the C64. Almost all of the C stays. Three things change, and the three files that change say so.

- `tessel.c` keeps the whole editor and the whole tessellation. What changes is where it writes its colors, from the C64's `$8400` to our `$9C00`; how it reads its font, from a file it carried to the monitor's own font in the ROM at `$C000` (chapter 18); and how it reads the keyboard, from the C64's own chip to our queue at `$8020` (chapter 21).
- `line.s` keeps the Bresenham lines. One line changes: on the C64 a row of the bitmap is not made of consecutive bytes, so the byte that holds a pixel x is `x & ~7`; with us a row is forty consecutive bytes, so it is `x / 8`. The table of where each row begins is worked out by the assembler, as in chapter 17's `draw.s`.
- `sys.s` is new. It is a keyboard reader in the style of chapter 21, and it is where most of this chapter's new code lives.

## sys.s: the keyboard, and a way back

Chapter 22 gave the monitor a keyboard reader with Shift, AltGr, keys that repeat, and a cursor. `sys.s` is a smaller cousin of it, for a program that wants characters and nothing else.

It gives the C program four routines.

```
getkey()   wait for a key and give its character in A
kbhit()    A is 1 if a new key has arrived, else 0
flush()    forget every key and start afresh
restart()  start the monitor again
```

`getkey` reads the frames of the keyboard's module, as chapter 21 explained them: `57 AB 01`, then the eight bytes of the report. The four arrow keys have no character on the monitor's own layout, and the monitor's tables leave them out; here they are wanted, so `sys.s` gives them four codes of its own, `KEY_LEFT`, `KEY_RIGHT`, `KEY_UP` and `KEY_DOWN`, and `tessel.c` moves the cursor with them.

The table that turns a key code into a character is the same US layout the monitor uses in chapter 22, with one difference: the four arrow keys give the program's codes, where the monitor gives none.

```asm
; One byte for each USB key code from 0 to 100, for the key alone: the same
; table as the monitor's US layout, but the four arrows give the program's
; codes, where the monitor gives none.
PLAIN:  .byte 0, 0, 0, 0                        ; 00-03: no key; three errors
        .byte "abcdefghijklmnopqrstuvwxyz"      ; 04-1D: the letters
        ...
        .byte KEY_RIGHT, KEY_LEFT, KEY_DOWN, KEY_UP   ; 4F-52: the four arrows
```

A key held down repeats, as it does for the monitor: the four arrows, the space bar, and the two keys that delete repeat on a C64, and they repeat here. The computer has no clock a program can read, so `sys.s` counts time the only way it can: it counts the turns of a loop while it waits for a key. The loop is written so that one turn is exactly 27 cycles, and 12,600,000 cycles a second divided by 27 gives the number of turns in a second.

```asm
TURNS   = 12600000 / 27 ; 466,666 turns a second
FIRST   = TURNS / 2     ; half a second before a key held down repeats
AGAIN   = TURNS / 20    ; then twenty times a second
```

The program reads the serial link as well as the keyboard, so that the keys typed on the Mac reach it, and it echoes each one back, so that the tool on the Mac knows it was read. This is how `make send-tessel TYPE='...'` can press the program's keys from the Mac, one at a time, each waiting for its echo, since the computer keeps only one byte while it is busy (chapter 19).

`restart()` jumps through the reset vector at `$FFFC`, the same vector the board uses when S1 is pressed (chapter 15). It is how the program leaves and gives the screen back to the monitor.

## line.s: the lines

The line drawing is the original's, in assembly, with the one change we saw: a row of the bitmap is forty consecutive bytes, so the byte of a pixel is `x / 8`. The routine can set a pixel, clear it, or invert it, and it chooses which by patching its own `ora` into an `and` or an `eor` before it starts. Those three opcodes differ only in their low three bits.

```asm
opcodes: .byte $1d,$3d,$5d              ; ora abs,x / and abs,x / eor abs,x
```

That self-modifying code is why the program must run from the RAM and not from the ROM, and it is the same reason the BASIC of chapter 23 keeps its own character reader in the RAM. The addresses of the two hundred rows are worked out by the assembler, with `.repeat`, as chapter 17 did for its own table.

## tessel.c: the program

The C program is the original editor, unchanged in its idea. A figure is two lines, each a chain of vertices; a vertex on one line has a corresponding vertex on the other, found by a rotation, so that when you move one the other follows and the figure keeps the shape that tiles. Pressing Space or Return grabs the vertex under the cursor, or breaks the line there and grabs the new vertex; pressing again drops it. `1`, `2` and `3` choose the square, the square turned ninety degrees, and the triangle. `F` fits the figure to the canvas, `R` resets it, and `Q` or Escape goes back to the monitor.

Any other key shows the tessellation: the program draws the figure, rotated again and again and repeated on a grid, over the whole screen. This is the part that takes the machine a moment, and it is the part that checks, at each row, whether a key has been pressed, so that you can stop it.

What is new in the C, and nowhere else, is small.

```c
#define BITMAP  ((unsigned char *)0xA000)
#define COLORS  ((unsigned char *)0x9C00)
#define FONT    ((unsigned char *)0xC000)
```

Three addresses, where the C64 original had a video chip, a keyboard chip, and a file of its own. The font is the monitor's, at the beginning of the ROM; a character is eight bytes, and the code of a letter minus 32 says which eight (chapter 18).

## Build it with cc65

Every program in this book, so far, was assembled by `ca65` and linked by `ld65`, two of the tools of cc65 (chapter 7). This chapter needs the third: `cc65`, the compiler that turns C into the assembly `ca65` eats. It leans on the fourth too, `cl65`, which runs the three of them in a row and is what the Makefile calls.

The name is used both for the whole toolchain and for one program in it, so here is the shelf, once:

| Tool | What it does |
|---|---|
| `cc65` | turns a C file into the 6502 assembly of that file |
| `ca65` | assembles that text into an object file |
| `ld65` | links object files into a binary, at the addresses a configuration file gives |
| `cl65` | runs the three in a row, from the C source to the binary, in one command |

Chapter 7 installed the toolchain for `ca65` and `ld65`; the same install holds the other two, and nothing more is needed. If it is missing, chapter 7 says where to get it: a clone of cc65, built once, is enough.

### Why `-t none`

cc65 knows a shelf of machines: `-t c64`, `-t apple2`, `-t nes`, and a dozen more. A target tells it where a machine keeps its zero page, its stack, its screen, and the routines of its operating system. Our computer is not on that shelf, so we take `-t none`: the compiler still produces 6502 code, but it assumes nothing about where anything lives, and we tell it ourselves, in a linker configuration file of our own. That is why the C64 original builds with `-t c64` and this port with `-t none`: the C is the same, the machine it is aimed at is not.

### Three commands, or one

Taken apart, building the program is three steps, and the two assembly files join at the second:

```
cc65 -t none -o tessel.s tessel.c        # the C, to 6502 assembly
ca65 -o tessel.o tessel.s                # that assembly, to an object file
ca65 -o line.o   line.s
ca65 -o sys.o    sys.s
ld65 -C tessel.cfg -o tessel.bin tessel.o line.o sys.o   # link, at $0300
```

`cl65` is those three tools behind one door, and it assembles the `.s` files too. This is the line in the Makefile:

```
cl65 -t none -C tessel.cfg -o build/tessel.bin tessel.c line.s sys.s -m build/tessel.map
```

`-t none` is the target, `-C tessel.cfg` the configuration that tells the linker where everything goes, `-o` the file to write, and what follows are the sources: the one C file and the two assembly files. `-m build/tessel.map` asks for a map, the list of where every piece of the program landed and how much room is left.

`make` runs that line, and two more targets show what it did:

```
make listing   # tessel.s, the assembly that cc65 wrote for tessel.c
make map       # build/tessel.map, where every piece of the program went
```

The listing is worth a look. It is the C64 program's C turned into `lda`, `sta` and `jsr` by a compiler — the same instructions we have written by hand since chapter 7, only written for us. It is also how to see what a line of C really costs.

### tessel.cfg: where everything goes

A linker configuration file describes the machine to `ld65`. Ours is short, and every line in it is a decision we already made in chapter 23:

```
FEATURES {
    STARTADDRESS: default = $0300;
}
SYMBOLS {
    __STACKSIZE__ :  type = weak, value = $0800;   # 2 K for the C stack
    __STACKSTART__:  type = weak, value = $8000;   # just above the RAM
    __ZPSTART__   :  type = weak, value = $0008;   # past the monitor's own
}
MEMORY {
    ZP:   file = "", define = yes, start = __ZPSTART__, size = $0020;
    MAIN: file = %O, start = %S, size = __STACKSTART__ - __STACKSIZE__ - %S;
}
SEGMENTS {
    ZEROPAGE: load = ZP,   type = zp;
    STARTUP:  load = MAIN, type = ro,  optional = yes;
    LOWCODE:  load = MAIN, type = ro,  optional = yes;
    ONCE:     load = MAIN, type = ro,  optional = yes;
    CODE:     load = MAIN, type = rw;
    RODATA:   load = MAIN, type = rw;
    DATA:     load = MAIN, type = rw;
    BSS:      load = MAIN, type = bss, define = yes;
}
```

Three of those lines are the ones that matter here.

- The zero page begins at `$08`, not at `$00`. The monitor keeps its own eight bytes at the bottom of the page (chapter 20), and the console and the keyboard keep the top of it (chapter 22); C's own zero page lives in between. `file = ""` says those bytes are not in the file: they exist only in the RAM, and the program fills them as it runs.
- The program begins at `$0300`, as every program for the RAM has since chapter 19, and may grow up to `$7800`.
- The C stack is the two kilobytes from `$7800` to `$8000`, just under the end of the RAM, and cc65 fills it downwards from the top. The 6502's own stack is the page at `$0100`, as it has been since chapter 14.

The program ends around `$5F74`, so there is room to spare. The file holds only the program's own bytes — no header, no loading address — because `tools/send.py` sends them to the monitor (chapter 20), which stores them at `$0300` and runs them from there. That, too, is why the program runs from the RAM and not from the ROM: `line.s` patches its own instructions, and a program that changes its own code cannot live in a ROM (we saw why, in the section on the lines).

## Run it

The circuit is chapter 23's, unchanged. Start the monitor on the board, then:

```
make            # build/tessel.bin, the program for the RAM
make send-tessel
```

`make send-tessel` sends the program over the serial link, then runs it from `$0300`, as chapter 20's monitor does for every RAM program. On the board you can do the same by hand, with `3...:` lines and `0300R`.

Without a board, `make run` starts the program in the emulator of chapter 64, in a window. It builds the emulator and chapter 23's ROM if they are missing.

Because the program reads the serial link too, the Mac can press its keys:

```
make send-tessel TYPE='jjjjj'
```

sends those keys once the program runs, one at a time, each waiting for its echo to come back. This is what `--type` does in the emulator's window, but over the wire.

## The keys

| Key | What it does |
|---|---|
| CRSR | move the cursor 1 unit |
| I J K L | move the cursor 4 units |
| SPACE / RETURN | grab a vertex (or break a line) and, on the next press, drop it |
| DEL | remove the last selected vertex |
| 1 2 3 | figure: square, square90, triangle |
| R | reset the figure |
| F | fit the figure |
| Q or ESC | back to the monitor |
| any other key | show the tessellation; any key returns to editing |

## Where we are

We wrote a program for our computer in C, built it with the same toolchain that built the C64 original, and ran it on the board or in the emulator. The circuit did not change: a program for the RAM is a program for the RAM, whether we wrote it by hand in assembly or let a compiler write it for us. The parts of the machine it needed — the bitmap, the colors, the font in the ROM, the keyboard's queue — were all there since chapter 23.

# Chapter 66: Read the SD Card

Chapter 1 listed the parts of the board, and one of them was a socket for a microSD card. Nothing has used it until now. This chapter adds a reader for that card, and a program that reads the first sector of the card and writes its first ten bytes on the screen.

The card sits on the bus like the serial link of chapter 19 and the keyboard of chapter 21: three addresses, and the processor reads and writes bytes there. Everything else is chapter 23's circuit, unchanged. The code is in the folder `66-read-sdcard`.

The card holds its data in sectors of 512 bytes. This chapter reads one of them, the first, and nothing else. Writing to the card, and reading other sectors, is left for later.

## What you need

- The board, with chapter 23's circuit, and a microSD card. The socket is on the board, and nothing needs wiring.
- The tools of every chapter, and, to run the test benches, Icarus Verilog, which the OSS CAD Suite already holds.

## The three addresses

The card sits on the bus at three addresses, next to the serial link and the keyboard.

| Address | Read | Write |
|---|---|---|
| `$8030` | the next byte of the sector; reading it takes it, and the one after comes up | — |
| `$8031` | the state of the card | — |
| `$8032` | — | start reading sector 0; any byte does |

The state at `$8031` is a byte of bits. Bit 7 at 1 says that a byte waits at `$8030`. Bit 6 at 1 says that the card is busy, being brought up or read. And bits 1 and 0 say what kind of card it is: 0 is unknown or no card, 1 is SDv1, 2 is SDv2, and 3 is SDHCv2.

The reader brings the card up on its own, as soon as the reset lets go. That takes about a second, and while it does, the six LEDs of the board show the state of the card. Writing `$8032` asks for the first sector; then bit 7 of the state says when its bytes may be read from `$8030`.

Reading `$8030` takes the byte, at the tick that ends the cycle, exactly as reading the keyboard's queue does. This is the same rule the whole bus follows since chapter 19.

## The pins

The board's microSD socket is wired to six pins of the chip, numbered 80 to 85.

| Pin | Signal |
|---|---|
| 83 | SD_CLK, the card's clock |
| 82 | SD_CMD, the commands, and the card's answers |
| 84 | SD_DAT0, the data, from the card |
| 80, 81, 85 | SD_DAT2, SD_DAT3, SD_DAT1, held at 1 |

A card can answer on four data lines at once, which is faster. We use one: the reader holds the other three at 1, so that the card answers on DAT0 alone. The three pins we drive are named in `board.cst`; the other three are held high by the circuit. There is nothing to solder and nothing to wire, because the socket is on the board.

## Where the reader comes from

The part that talks to the card is not ours. `sd_reader.sv` and `sdcmd_ctrl.sv` are from WangXuan95's project **FPGA-SDcard-Reader**, on GitHub, where they bring an SD card up and read one sector of it. We use them as they are, with only the small changes our toolchain needs: the tools we use, Yosys and Icarus Verilog, do not accept an initializer on an inline `enum`, nor a default value on a task's argument, nor a `return` inside a function. The two files are GPL-3.0, and the folder carries a copy of that license; everything else in the folder is ours, under the MIT license of the repository.

What the two files do is the hard part of this chapter, and it is the part we did not write. A card is not ready when the power comes on: it must be brought up, with a short conversation of commands. The reader has that conversation, and then reads a sector when it is asked to.

## Bringing a card up

The conversation is the one every SD card expects. On one wire, the command line, the controller sends commands of six bytes and the card answers. Each command is 48 bits: a start bit, six bits of the command's number, thirty-two bits of an argument, seven bits of a checksum, and an end bit. The card's answer comes back on the same wire. The reader sends, in order:

| Command | What it asks |
|---|---|
| CMD0 | go to the idle state |
| CMD8 | are you a newer card? The answer tells the voltage it wants |
| CMD55, then ACMD41 | wake up, and say when you are ready |
| CMD2 | give me your name |
| CMD3 | give me your address |
| CMD7 | select you, with that address |
| CMD16 | set the block length to 512 |
| CMD17 | read one sector, at this address |

The answers to CMD8 and ACMD41 tell the reader what kind of card it has, and the state at `$8031` keeps that number: 1, 2 or 3. The kind matters for one reason. On the older cards, CMD17 is given the byte address of the sector, which is the sector's number times 512; on the newer SDHC cards, it is given the sector's number itself. The reader does that multiplication, or not, according to the kind it found.

A card that does not answer is not waited for ever: every command has a timeout, and the reader gives up and tries again, or reports that there is no card.

## Reading a sector

When CMD17 is answered, the card sends the sector on the data line. It begins with a token byte, `FE`, then the 512 bytes of the sector, then two bytes of checksum. The bits go out most significant first, and the card changes the data line on the falling edge of its own clock, so that the controller reads it on the rising edge. The reader watches for the token, gathers the 512 bytes one at a time, and hands each one out with its place in the sector, 0 to 511.

## sdcard.v: our device

`sd_reader.sv` is not a device on our bus. It is a reader that hands out bytes as they arrive from the card, one at a time, at the card's own speed. Our processor cannot keep up with that: it reads a byte when it wants to, not when the card offers one.

So `sdcard.v` is ours. It wraps the reader and gives the processor the three addresses. It puts the reader's bytes into a buffer of 512, each at its own place, as they arrive:

```verilog
always @(posedge clk) begin
    if (out_valid) begin
        buffer[out_address] <= out_byte;
    end
end
```

and it keeps a pointer, `at`, where the processor is in that buffer. Reading `$8030` takes the byte at the pointer and moves it on. The state's bit 7 is 1 when the whole sector has arrived and the pointer has not run past its end; bit 6 is 1 from the moment a sector is asked for until it has come.

This is the same idea as the keyboard's queue of chapter 21: the device gathers what comes at its own speed, and the processor takes it at the processor's speed.

```verilog
wire ready = filled & (at != 10'd512);
wire busy  = want & ~filled;
```

For now the sector is fixed at 0, the first sector of the card. Reading other sectors, and writing them, is the next step.

## sdcard.s: the program

The program of the board is ours, and short. It clears the screen, writes its title, asks for the first sector by writing `$8032`, and then waits. While it waits it copies the state of the card to the LEDs, so that you can watch the card come up, and it counts, so that a card that never answers does not leave it waiting for ever.

```asm
read:   lda #0
        sta SD_START    ; read the first sector of the card
        ...
wait:   lda SD_STATE
        sta LEDS        ; the state of the card, on the LEDs
        bmi have        ; bit 7 at 1: the sector has come
        jsr tick        ; one off the count
        bcc wait
        jmp no_card
```

When the sector has come, the program reads the first ten bytes from `$8030`, one at a time, and writes each as two hexadecimal digits. Then it copies the low two bits of the state to the LEDs, which is the kind of card, and stops, waiting for the reset. A card that did not answer gets a line of its own: `No card answers.`

Everything the program writes goes to the screen and to the Mac, on the serial link of chapter 19, as every program since chapter 20 has done.

## Preparing a card

Any microSD card works. But the ten bytes the program shows are the first ten of the card's first sector, and on a real card that is the master boot record, which begins `FA 33 C0 8E` and not a pattern. To see the pattern the test benches use, write the numbers 0, 1, 2 and on to 255 over the first sector, then again.

```
python3 -c "import sys; sys.stdout.buffer.write(bytes(range(256))*2)" > sector0.bin
sudo dd if=sector0.bin of=/dev/sdX bs=512 count=1 conv=notrunc
```

Then the screen says:

```
First sector: 00 01 02 03 04 05 06 07 08 09
```

![Figure 66.1. The screen of the board after it has read the first sector](images/66-1-first-sector.png)

The picture above is that screen, drawn with the monitor's own font: the title, and the first ten bytes of the card as ten pairs of hexadecimal digits, `00` to `09`. The line is longer than the forty columns of the screen, so its last two digits, `09`, go on to the next row — the console wraps, as it has since chapter 18.

## The test benches

There are fifteen test benches, and four of them are new. `sdcard_tb` runs the reader against a model of a card, and checks all 512 bytes of the first sector. The model, `sdcard_model.v`, is ours, and it is not a card: it is only as much of one as the reader asks for. It answers the commands that bring a card up, and it sends back a first sector that holds 0, 1, 2 and on to 255. It is never given to the tools that build the circuit.

The other three are the test benches of the whole computer, of the picture, and of the board, with the model of the card on the card's pins in place of a real card. They check that the card came up and that its kind is on the LEDs, that the program read the ten bytes with ten reads of `$8030` and asked for the sector once with one write at `$8032`, that the Mac heard exactly the text the program writes, and that the screen shows it, cell by cell, with the font of the ROM.

```
make test
make test-sdcard
```

## Where we are

We gave our computer a card. The card is a device on the bus, like the serial link and the keyboard before it: three addresses, and a rule that reading takes the byte. The hard part, the conversation that brings an SD card up, came from someone else's project, and we wrapped it so that our processor can read a sector at its own speed. The program read the first sector and wrote ten of its bytes on the screen.

The card is one sector wide for now. Reading other sectors, and writing them, comes next.
