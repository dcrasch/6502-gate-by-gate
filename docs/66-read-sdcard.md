# Chapter 66: Read the SD Card

Chapter 1 listed the parts of the board, and one of them was a socket for a microSD card. The reader can bring a card up and read a sector of it. What the card lacked was a way to find things on it: a filesystem, and a command to read a file from it.

This chapter makes the card into a disk. It carries Lee Davison's filesystem for the 6502 ([the filesystem page](https://6502.org/users/mycorner/6502/filesys/index.html)), not FAT, and the monitor of chapter 23 gains two commands that read it:

```
LOAD 0300 /tessel.bin    read a file into the RAM at $0300
DIR                      list a directory; LS is another name for it
```

The program `tessel.bin`, built in chapter 65, is 22,037 bytes. It fits easily in the RAM, and with `LOAD` it runs from the card without burning a new ROM. That is the point of the chapter: the ROM holds the monitor, and the card holds the programs.

The work has four layers. The SD reader talks to the card and hands over sectors. `filesys.s` understands the filesystem in those sectors. The monitor's `LOAD` and `DIR` are the commands you type. And two host tools, `tools/mkfs.py` and `tools/lsfs.py`, make an image and read one back without the board. The circuit is chapter 23's, with four addresses for the card instead of three.

## What you need

- The board, with chapter 23's circuit, and a microSD card. The socket is on the board, and nothing needs wiring.
- The tools of every chapter, and, to run the test benches, Icarus Verilog, which the OSS CAD Suite already holds.
- For the 22,037-byte test load, the program built in chapter 65, at `../65-write-and-run-c-code/build/tessel.bin`.

Any microSD card will do. Only the first 64 kilobytes of it are used, and the filesystem is not FAT, so it is worth keeping one card for this computer.

## What the chapter adds

- One address more on the bus, `$8033`, which chooses the sector that the next read will ask for. Without it the reader could only read sector 0.
- `filesys.s`: the filesystem reader, and the code of `LOAD` and `DIR`.
- `LOAD` and `DIR` in the monitor; `LS` is the other name of `DIR`.
- `tools/mkfs.py`, which builds a card image from host files, and `tools/lsfs.py`, which lists one on the host.
- A copy of chapter 23's BASIC linked for the RAM at `$0300`, so that the card can hold a BASIC as well as a program.
- Test benches that load a real 22,037-byte program, list the card, check every byte, and run the BASIC from the card.

## The four addresses

The card sits on the bus next to the serial link and the keyboard.

| Address | Read | Write |
|---|---|---|
| `$8030` | the next byte of the sector; reading it takes it, and the one after comes up | — |
| `$8031` | the state of the card: bit 7 at 1, a byte waits; bit 6 at 1, the card is busy; bits 1 and 0, the kind of card (0 unknown or none, 1 SDv1, 2 SDv2, 3 SDHCv2) | — |
| `$8032` | — | start reading the selected sector. Any byte does |
| `$8033` | — | select a sector for the next read, 0 to 255. Reset selects sector 0 |

The state at `$8031` is the reader's state byte. Bit 7 at 1 says that the whole sector has arrived and a byte waits at `$8030`. Bit 6 at 1 says that the card is being brought up or read. Bits 1 and 0 say what kind of card it is.

The reader brings the card up on its own as soon as the reset lets go. On the board that takes about a second. The monitor is ready before the card is: `LOAD` waits a few seconds for the sector it asks for, longer than the card usually takes to come up. If none comes, it says `? No card`.

A read is four steps:

1. write the sector number at `$8033`;
2. write anything at `$8032`;
3. wait until bit 7 of `$8031` is 1;
4. read the 512 bytes at `$8030`, one at a time.

Reading `$8030` takes the byte at the tick that ends the cycle, exactly as reading the keyboard's queue does. This is the rule the whole bus has followed since chapter 19. The status byte is not touched by a read.

Why one byte of sector number? Every offset and length in Lee Davison's filesystem is 16 bits, so an image is at most 65,536 bytes, which is 128 sectors of 512 bytes. One byte can name any of them. The card itself may be much larger; we read only the first 128 sectors.

## The filesystem on the card

The filesystem begins at sector 0 of the card. There is no partition table and no FAT: byte 0 of the card is the first byte of the filesystem's root.

A header is

```
flags, length low, length high, name ... 0
```

Bit 6 of the flags says the payload is a directory. Bit 7 says the entry is deleted, and the reader skips those. The 16-bit length is little endian and counts the bytes of the payload, not the header.

A file's payload begins right after the 0 that ends its name. A directory's payload is a list of 16-bit little-endian offsets, each one the absolute offset of the header of an entry:

```
flags length name0    the directory's own header
  pointer 1          the header of the first entry
  pointer 2          the header of the second entry
  ...
```

The root is the header at offset 0. It is a directory with an empty name, so its name is the single 0 right after its length, and its payload begins at offset 4.

An entry is an absolute pointer, so a directory may point anywhere in the image. A file's payload, though, must be contiguous: its header gives only a start and a length, and `fs_get` reads the bytes in order. `mkfs.py` lays everything out in order anyway, but the reader does not depend on the directory pointers being sorted.

`tools/mkfs.py` lays a card out in that order. For `tessel.bin` alone the first bytes are:

```
$0000  40 02 00 00          root: directory, 2 bytes, empty name
$0004  06 00                its payload: the header at $0006
$0006  00 15 56 74 65 ...   tessel.bin: a file, $5615 bytes
$0014  ...                  the 22,037 bytes themselves
```

`$5615` is 22,037. The name is ten bytes, `tessel.bin`, then its 0, which is why the payload starts at `$0014`.

Two consequences of the format are worth remembering. First, the image is at most 64 kilobytes, because an offset cannot point further. Second, names are kept case for case: `/tessel.bin` and `/TESSEL.BIN` are two different entries, and only one of them exists.

The filesystem has no free list, no timestamps and no cluster chain. An image is built on the host, written to the card as one piece, and only read on the board. There is no writing back.

## Preparing a card

Build the editor of chapter 65 first, then put its binary in an image with `mkfs.py`:

```
cd ../65-write-and-run-c-code
make

cd ../66-read-sdcard
python3 tools/mkfs.py build/fs.img ../65-write-and-run-c-code/build/tessel.bin
```

It prints where each file went:

```
tessel.bin: 22037 bytes, header at $0006
build/fs.img: 22528 bytes, 44 sectors
```

Write the image at the beginning of the card. On Linux, with the card at `/dev/sdX`:

```
sudo dd if=build/fs.img of=/dev/sdX bs=512 conv=notrunc
sync
```

Only the first 44 sectors are written here, and the reader never looks past sector 127. The rest of the card is not used.

`mkfs.py` takes the image to write and any number of host files. Each file lands in the root directory under its host basename, with its case kept. It refuses:

- a name longer than 255 bytes;
- a name that holds `/` or a null byte;
- two files with the same name;
- a file longer than 65,535 bytes;
- an image that would pass 65,536 bytes;
- an empty list of files.

The image is padded with zeros to a whole number of 512-byte sectors, because a card is read in sectors.

`mkfs.py` writes a flat root. The reader and `lsfs.py` understand subdirectories if another tool writes them; the builder itself does not make one. That is enough for a computer whose programs arrive as single binaries.

### Looking at an image without the board

`tools/lsfs.py` reads an image and prints what `DIR` would print:

```
python3 tools/lsfs.py build/fs.img
```

```
tessel.bin 5615
```

A file's line is its name and its length in four hexadecimal digits; a directory's line ends with a slash. It takes an optional path, as `DIR` does:

```
python3 tools/lsfs.py build/fs.img /
```

The tool reads the image with its own parser, so a mistake in `mkfs.py` cannot hide in the same code that reads it back.

### BASIC, too

The card can hold BASIC as well. Chapter 23's BASIC is linked at `$D000` and sits in the ROM, so its `basic.bin` cannot go on the card: `LOAD` writes only the RAM, and this chapter's ROM holds the monitor alone. The folder therefore builds a copy of the BASIC for the RAM at `$0300`, from the same mist64/msbasic sources. `basic.s` is chapter 23's file with one change, and `basic.cfg` links it at `$0300`. The change is the room the BASIC gives a program: it begins above the BASIC itself, at `$2500`, instead of at `$0300`.

With chapter 23 built, its make having fetched the msbasic sources, `make basic` makes the copy and

```
make image
```

makes a card with both files:

```
basic.bin 212B
tessel.bin 5615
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

`LOADED 212B` is 8,491 bytes. An `A` at `MEMORY SIZE?` makes the BASIC say who wrote it, as it does in chapter 23; a Return lets it find the RAM. A Return at `TERMINAL WIDTH?` keeps the 40 columns of our screen. The RAM it finds runs from `$2500`, above its code, to `$8000`, where the LEDs are, so it reports 23,295 bytes free for a program.

`basic.bin` and `tessel.bin` both load at `$0300`, so only one of them is in the RAM at a time. S1 starts the monitor again.

The copy has to move for the RAM for two reasons. Its `JMP COLD_START` and its calls into the monitor are absolute addresses, so it cannot simply be dropped at another address: the linker must place every label again. And the BASIC scans the RAM from the start of its program's room to find where the RAM ends, so that room cannot be inside the BASIC's own code.

## Booting the monitor

The ROM is still chapter 23's monitor, with its own title and the two new commands. The board starts with:

```
Our Own 6502, Gate by Gate
Chapter 66: Reading the SD Card
LOAD 0300 /tessel.bin reads a file from the card.
0300R runs it.

*
```

The `*` is the prompt. Each line is one command, in the notation of the Apple-1's monitor. The rest of chapter 23's commands are still there: `hhhhR` runs a program, `hhhh` shows a byte, `hhhh.hhhh` shows a block, `hhhh: bytes` stores, and Return repeats the last command.

## LOAD: reading a file and running it

`LOAD` takes a destination address and a path:

```
*LOAD 0300 /tessel.bin
LOADED 5615
*0300R
```

`LOADED 5615` is the length of the file in hexadecimal. `0300R` jumps to `$0300` and runs it. The monitor calls the program as a subroutine, so a program that ends with `RTS` comes back to the prompt. The editor of chapter 65 leaves through the reset vector instead, which starts the monitor again.

The destination may be anywhere in the RAM from `$0200` to `$7FFF`. The monitor's page zero, its stack at `$0100` to `$01FF`, the ROM and the device addresses are refused with `?`.

The command and the hexadecimal digits may be in either case. The path keeps its case: the characters from the first `/` onward are not turned into capitals. `LOAD 0300 /tessel.bin` works; `LOAD 0300 /TESSEL.BIN` says `? Not found`, because the filesystem matches names case for case.

`LOAD` checks the file's length before it copies anything. The destination plus the length must not pass `$8000`, and a file that would is refused with `? Too big`. A file refused for its size therefore leaves the RAM as it was. A card that stops answering in the middle of the copy is another matter: `LOAD` says `? No card` and part of the file may already be in the RAM.

The answers are:

```
LOADED hhhh      the file is in place; hhhh is its length in hexadecimal
?                the command is not well formed
? Not found      no such entry on the card
? No card        the card did not answer in time
? Too big        the file would not fit in the RAM
? Directory      the path names a directory, not a file
? Filesystem     a header is damaged, or a name or payload runs past its end
```

A file of length 0 is allowed: `LOAD 0300 /empty` says `LOADED 0000` and copies nothing.

## DIR and LS: listing a directory

`DIR` lists the root directory. `DIR /tools` lists a subdirectory, and `LS` is another name for the same command:

```
*DIR
prog.bin 0006
tools/
*DIR /tools
hello.bin 0010
```

A file's line ends with its length, four hexadecimal digits, as `LOADED` prints it. A directory's line ends with a slash, so you can see what can be entered. Entries are printed in the order they are stored in the directory; nothing is sorted.

(`/tools` in the example is a directory that the reader understands; `mkfs.py` itself writes only the root. To try a subdirectory you need a card made by another tool, or a hand-built image.)

Without a path, `DIR` lists the root. A path must begin with `/`, and its names keep their case. The answers to a bad command are:

```
?                    DIR without a path that begins with /
? Not found          no such entry, or a file was used where a directory is needed
? Not a directory    the path names a file
? No card            the card did not answer
? Filesystem         a header is damaged
```

`DIR /` is the same as `DIR`: both list the root. `DIR /prog.bin` names a file, so it says `? Not a directory`.

## filesys.s: reading a filesystem

`filesys.s` is the part between the monitor and the card. It uses 33 bytes of page zero, from `$0A` to `$2A`, which the monitor, the keyboard and the console leave alone.

| Name | Address | What it holds |
|---|---|---|
| `FS_POS` | `$0A` | the absolute offset of the next byte, two bytes |
| `FS_LEFT` | `$0C` | bytes still unread in the loaded sector, two bytes |
| `FS_SECTOR` | `$0E` | the sector now loaded |
| `PATHPTR` | `$0F` | where in `LINE` the current path component is, two bytes |
| `DIR_POS` | `$11` | the directory payload's offset, two bytes |
| `DIR_LEFT` | `$13` | bytes left in that payload, two bytes |
| `ENTRY_PTR` | `$15` | the offset of an entry's header, two bytes |
| `ENTRY_FLAGS` | `$17` | its flags byte |
| `ENTRY_LEN` | `$18` | its payload length, two bytes |
| `FOUND_POS` | `$1A` | the file's payload offset, two bytes |
| `FOUND_LEN` | `$1C` | its payload length, two bytes |
| `HCHAR` | `$1E` | a character from a header |
| `DEST` | `$1F` | `LOAD`: where the bytes go, two bytes |
| `FS_SKIP` | `$21` | bytes to pass before the wanted one, two bytes |
| `WAIT` | `$23` | turns to wait for a sector, three bytes |
| `SAVED_LEN` | `$26` | `LOAD`: the length to print, two bytes |
| `SUM_LOW` | `$28` | `LOAD`: the low byte of the end address |
| `GBYTE` | `$2A` | the byte `fs_get` read, while its registers come back |

The reader works at absolute offsets, not at sector numbers and not at a chain of clusters. `fs_seek` turns an offset into a sector and a place within it. `fs_get` reads one byte and moves on. `fs_find` walks the path with those two.

### fs_seek: an offset to a sector

The sector is the offset divided by 512. For a 16-bit offset that is the high byte shifted right once:

```asm
fs_seek:
        txa
        pha
        tya
        pha
        lda FS_POS+1
        lsr a           ; offset / 512: the high byte, halved
        jsr fs_load_sector
        bcs seek_done
        lda #0
        sta FS_LEFT
        lda #2
        sta FS_LEFT+1   ; 512 bytes left to read of the sector
        lda FS_POS
        sta FS_SKIP
        lda FS_POS+1
        and #1
        sta FS_SKIP+1   ; the offset within the sector, 0 to 511
```

The low nine bits of the offset are the low byte of `FS_POS` together with bit 0 of its high byte, which is exactly what `FS_SKIP` is given. Then a loop reads `FS_SKIP` bytes from `$8030` and throws them away. `FS_LEFT` counts down as it does, so it knows how much of the sector is left for `fs_get`.

`fs_seek` asks for the sector every time, even when it is the one already in the buffer. It could compare the new sector number with `FS_SECTOR` and keep what is there, but the simpler rule is easier to trust. A `LOAD` pays for one seek and then reads a whole file; a `DIR` pays for a few more, and a 64-kilobyte image is small enough that it does not matter.

`fs_seek` saves X and Y on the stack and restores them, because its callers use Y to walk a name. So does `fs_get`. On the 6502 this is a common way to keep a small routine's registers to itself.

### fs_get: one byte, and the next sector

`fs_get` reads the byte at `FS_POS` and steps on. If `FS_LEFT` has reached 0, the current sector is finished, so it adds one to `FS_SECTOR` and asks for the next one:

```asm
fs_get:
        txa
        pha
        tya
        pha
        lda FS_LEFT
        ora FS_LEFT+1
        bne get_have
        inc FS_SECTOR
        lda FS_SECTOR
        jsr fs_load_sector
        bcs get_done
        lda #0
        sta FS_LEFT
        lda #2
        sta FS_LEFT+1
get_have:
        lda SD_DATA
        sta GBYTE
        inc FS_POS
        ...
```

The byte is put in `GBYTE` while the counters and the flags move, and comes back in A at the end; `inc FS_POS` would otherwise destroy it. If the card does not answer, carry is set and A is not the byte.

`fs_load_sector` is the routine that talks to the hardware. It writes the sector number to `$8033`, writes to `$8032`, and polls bit 7 of `$8031`. It tries a fixed number of times, 64 times 65,536 turns of a loop. On the board that is a few seconds; a card that never answers ends with carry set, which becomes `? No card`.

### fs_find: a path through the directory

`fs_find` takes the path at `PATHPTR`, which begins with `/` and ends at the Return in `LINE`. It first reads the root header at offset 0 and checks three things: it must be a directory, it must not be deleted, and its name must be empty. It remembers the root's payload position and length, and starts walking the path one component at a time.

For each component it looks through the directory's payload. Each entry begins with a 16-bit pointer; `fs_find` reads the pointer, seeks to the header, and reads the flags and length. A deleted entry is passed. Then it compares the header's name with the path, one character at a time:

```asm
comp_char:
        jsr fs_get
        sta HCHAR
        lda (PATHPTR),y
        cmp #'/'
        beq comp_end
        cmp #13
        beq comp_end
        cmp HCHAR
        bne find_component      ; another name
        iny
        jmp comp_char
```

The comparison stops at a `/` or at the Return. `comp_end` then requires that the header's name has also ended, at its 0. If it has not, the header's name is longer than the path's component, so the entry is not a match. This is how `/tools` does not match `/tools-old`.

When the component matches and the path goes on, the entry must be a directory. `fs_find` sets `DIR_POS` to the directory's payload, `DIR_LEFT` to its length, and moves `PATHPTR` past the slash. Then the same loop looks at the next component. There is no recursion and no stack of directories: the path pointer simply walks forward through `LINE`.

When the path ends, the entry must be a file. `fs_find` puts its payload position and length in `FOUND_POS` and `FOUND_LEN` and returns with carry clear. If the last entry is a directory instead, it returns carry set with `ERR_DIR`, and puts the directory's payload in `FOUND_POS` and `FOUND_LEN` as well. That last part is what `DIR` uses.

The errors are numbered:

```
ERR_NONE      0
ERR_NOTFOUND  1
ERR_NOCARD    2
ERR_FS        3
ERR_DIR       4
```

`LOAD` treats `ERR_DIR` as the mistake it is ("you asked for a file"), while `DIR` treats it as success ("here is the directory"). The same walk serves both commands, which is why the two commands share so much code.

Names are matched case for case by comparing bytes. The monitor has already uppercased everything before the first slash, and keeps the case after it, so the path in `LINE` is exactly what the user typed where it matters.

## LOAD: the code

`load_cmd` is reached from the monitor's `do` after the letters `LOAD`. It reads a number for the destination with the monitor's own `number`, requires a `/`, and checks the address:

```asm
load_cmd:
        jsr number
        ldx DIGITS
        LONG_BEQ load_syntax
        cmp #'/'
        LONG_BNE load_syntax
        ; The destination must be RAM: $0200 to $7FFF.
        lda VALUE
        sta DEST
        lda VALUE+1
        sta DEST+1
        lda DEST+1
        cmp #2
        bcc load_syntax
        cmp #$80
        bcs load_syntax
```

Then `PATHPTR` is pointed at the slash in `LINE`, and `fs_find` finds the file. The length is checked before anything is copied:

```asm
        lda DEST
        clc
        adc FOUND_LEN
        sta SUM_LOW
        lda DEST+1
        adc FOUND_LEN+1
        bcs load_too_big
        cmp #$80
        bcc load_room
        bne load_too_big
        lda SUM_LOW
        bne load_too_big
```

The 16-bit addition gives the address one past the last byte. If the high byte is below `$80`, the file fits. If it is `$80`, the file fits only when the low byte is 0: that is a file that ends exactly at `$8000`, with its last byte at `$7FFF`. A carry out of the addition is always too big.

The copy is a simple loop. `FOUND_POS` is put in `FS_POS`, `fs_seek` loads the first sector, and then `fs_get` is called once per byte. `FOUND_LEN` is counted down to 0:

```asm
load_copy:
        lda FOUND_LEN
        ora FOUND_LEN+1
        beq load_finished
        jsr fs_get
        bcs load_nocard
        sta (DEST),y
        inc DEST
        bne load_dest
        inc DEST+1
load_dest:
        lda FOUND_LEN
        bne load_len_low
        dec FOUND_LEN+1
load_len_low:
        dec FOUND_LEN
        jmp load_copy
```

The indirect store uses Y, which stays 0, and `DEST` is stepped as a 16-bit pointer. At the end `say` writes `LOADED `, and the two bytes of `SAVED_LEN` are printed as four hexadecimal digits, high byte first, then `newline`.

The copy loop never calls `fs_seek` again: `fs_get` loads the next sector when it crosses a 512-byte boundary. That is the reason `FS_LEFT` and `FS_SECTOR` exist. The file may cross any number of sectors with no extra work from `LOAD`.

## DIR: the code

The monitor's dispatcher tries `L` for `LOAD` and `LS`, and `D` for `DIR`. `D` is a hexadecimal digit, so `check_dir` is careful: if the next two letters are not `IR`, it falls back to reading a number, and a line such as `DAD` is still a valid hexadecimal number.

```asm
do:     ldy #0
        jsr spaces
        lda LINE,y
        jsr toupper
        cmp #'L'
        beq check_load
        cmp #'D'
        beq check_dir
```

`check_load` accepts either `LOAD` or `LS`; `check_dir` accepts `DIR`. Both then jump to their command routine with Y past the last letter.

`dir_cmd` skips spaces. With no path it uses the path `/` followed by a Return and calls `fs_find`. With a path it checks for `/`, points `PATHPTR` at it, and calls `fs_find`. The result is read backwards from `LOAD`'s:

```asm
dir_find:
        jsr fs_find
        bcs dir_error
        jmp dir_notdir      ; a file, not a directory
dir_error:
        cmp #ERR_DIR
        beq dir_list
        cmp #ERR_NOTFOUND
        beq dir_notfound
        cmp #ERR_NOCARD
        beq dir_nocard
```

Carry clear means the path named a file, which is `? Not a directory`. Carry set with `ERR_DIR` means it named a directory, and `FOUND_POS` and `FOUND_LEN` hold its payload.

`dir_list` walks that payload two bytes at a time. For each pointer it seeks to the header, reads the flags and length, skips a deleted entry, and then writes the name with `put`, one character at a time, until the header's 0. A directory gets a `/`; a file gets a space and four hexadecimal digits from `ENTRY_LEN+1` and `ENTRY_LEN`, high byte first:

```asm
dir_name_done:
        lda ENTRY_FLAGS
        and #$40
        beq dir_file
        lda #'/'
        jsr put
        jmp dir_line_end
dir_file:
        lda #' '
        jsr put
        lda ENTRY_LEN+1
        jsr hex
        lda ENTRY_LEN
        jsr hex
dir_line_end:
        jsr newline
        jmp dir_next
```

The listing is not sorted. It is the order in the directory payload, which for `mkfs.py` is the order of the files on its command line. Deleted entries are left out. A directory whose payload has an odd length is reported as `? Filesystem`, because every entry is a 16-bit pointer.

## The card as a device: sdcard.v

`sd_reader.sv` hands out the bytes of a sector as they arrive from the card, at the card's speed. The processor cannot keep up with that: it reads a byte when it wants to, not when the card offers one.

`sdcard.v` is ours. It wraps the reader and gives the processor the four addresses. It puts the reader's bytes into a buffer of 512, each at its own place, as they arrive:

```verilog
always @(posedge clk) begin
    if (out_valid) begin
        buffer[out_address] <= out_byte;
    end
end
```

A pointer, `at`, says where the processor is in that buffer. Reading `$8030` takes the byte and moves the pointer on. The state's bit 7 is 1 when the whole sector has arrived and the pointer has not run past the end; bit 6 is 1 from the moment a sector is asked for until it has come:

```verilog
wire ready = filled & (at != 10'd512);
wire busy  = want & ~filled;
```

This is the same idea as the keyboard's queue of chapter 21: the device gathers what comes at its own speed, and the processor takes it at the processor's speed.

The new part is the sector number. Writing `$8033` stores it, and the next read asks the reader for that sector:

```verilog
if (step & write & sector_selected) begin
    sector <= data_out; // for the next read
end
if (step & write & start_selected) begin
    want   <= 1'b1;     // the selected sector is asked for
    at     <= 10'd0;
    filled <= 1'b0;
end
```

and the reader is given `{24'd0, sector}` as its 32-bit sector number. The reset sets the sector to 0, which is where the filesystem's root is, so a program that does not choose a sector reads the root.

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

## Reading a sector

When CMD17 is answered, the card sends the sector on the data line. It begins with a token byte, `FE`, then the 512 bytes of the sector, then two bytes of checksum. The bits go out most significant first, and the card changes the data line on the falling edge of its own clock, so that the controller reads it on the rising edge. The reader watches for the token, gathers the 512 bytes one at a time, and hands each one out with its place in the sector, 0 to 511. Our buffer puts each byte at that place, so the processor reads them in order.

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

The part that talks to the card is not ours. `sd_reader.sv` and `sdcmd_ctrl.sv` are from WangXuan95's project **FPGA-SDcard-Reader**, on GitHub, where they bring an SD card up and read one sector of it. We use them as they are, with only the small changes our toolchain needs: Yosys and Icarus Verilog do not accept an initializer on an inline `enum`, nor a default value on a task's argument, nor a `return` inside a function. The two files are GPL-3.0, and the folder carries a copy of that license; everything else in the folder is ours, under the MIT license of the repository.

What the two files do is the hard part of the lower layer, and it is the part we did not write. A card is not ready when the power comes on: it must be brought up, with a short conversation of commands. The reader has that conversation, and then reads a sector when it is asked to.

## The card's model, and the test benches

The test benches cannot read a real card, so `sdcard_model.v` is a card for them. It answers the commands that bring a card up, and it answers CMD17 by sending back a sector from a 64-kilobyte memory. Its `FILE` parameter fills that memory from a text file with one byte on each line, which is what `mkfs.py --hex` writes. Without a file it sends a pattern: 0, 1, 2 and on to 255, twice. It is never given to the tools that build the circuit.

`sdcard_tb` selects sectors 0, 1, 7 and 127 through `$8033`, reads all 512 bytes of each, and checks them against the model's memory. This is where the sector selection is tested on its own.

`computer_tb` runs the whole computer: the monitor, the card model, and the Mac of chapter 23. The card holds `prog.bin`, six bytes that write `$2A` to the LEDs and return. The Mac types the LOAD command twice, once in small letters; a LOAD without a path; the same name in capitals, which the filesystem does not know; a missing name; a directory; `DIR` and `LS`; a path that names a file; a path that names nothing; a `DIR` without a slash; and finally `0300R`. The bench checks the six bytes at `$0300`, the LEDs, the screen cell by cell, and that nothing else in the RAM changed.

`tessel_tb` is the real load. It builds a card from chapter 65's `tessel.bin`, types `LOAD 0300 /tessel.bin`, and compares all 22,037 bytes in the RAM with the file. It is separate from `make test`, because it needs a program that chapter 65 builds:

```
make test-tessel
```

`basic_tb` is the BASIC's load. Its card holds both files. The Mac loads `basic.bin`, starts it, answers the BASIC's two questions, and asks for 2+2; the bench checks that the BASIC reports 23,295 bytes free and that the answer is 4. It too is separate, because it needs chapter 23's msbasic sources:

```
make test-basic
```

The Mac has a `BLIND` mode for this bench. The BASIC's questions end in `? `, not in the monitor's `*`, so after each line the Mac waits for silence instead of for a prompt.

`frame_tb` takes a full frame from the display after the monitor's prompt and checks every pixel against the two memories of the picture. `board_tb` runs the load through `board.v` and the six SD pins, checks that the program loaded, checks every byte the Mac hears through pin 69, and checks that S1 starts the monitor again.

The two host tools have their own tests. `tools/test_mkfs.py` builds images and reads them with a second, independent parser. `tools/test_lsfs.py` builds images by hand, in the format, so the lister is checked against the format rather than against another reader. `make test-mkfs` and `make test-lsfs` run them alone; `make test` runs them with the fifteen test benches.

One test-bench bug is worth remembering, because it looked like a monitor bug. The Mac waits for the monitor's prompt before typing the next line. The ready test had been written for chapter 23, which also ran Microsoft's BASIC: it accepted a question mark and a space as the BASIC's `MEMORY SIZE?` prompt. The monitor's own error messages begin with `? `, so after `? Not found` the Mac thought the computer was ready and typed on before the monitor had printed its `*`. Waiting for the `*` alone fixed it. The monitor was right all along. `BLIND`, which `basic_tb` turns on, is the one place where a `? ` prompt is expected: there the Mac types into the BASIC, not into the monitor.

## Where we are

We gave our computer a disk. The card is a device on the bus, like the serial link and the keyboard before it: four addresses, and a rule that reading takes the byte. On top of that sits a real filesystem, small enough to fit in 16-bit offsets, and `filesys.s` walks it with an offset, a count, and no recursion. The monitor can now load a 22,037-byte program from the card and run it, and it can list what is on the card.

The filesystem is read-only. It has no free list and no way to write a file back, and `mkfs.py` builds a flat root rather than a tree. Writing the card, making directories on the board, and a way to add files without rebuilding the whole image are the natural next steps. For now, the card is a shelf of programs: build them on the host, put them in an image, and `LOAD` the one you want.
