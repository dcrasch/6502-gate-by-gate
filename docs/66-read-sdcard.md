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
