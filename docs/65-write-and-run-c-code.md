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
