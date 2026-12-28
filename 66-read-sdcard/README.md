# Chapter 66: bootmon65 and the SD card

This chapter uses a port of [bootmon65](https://github.com/tius/bootmon65)'s
monitor and its tinylib65 FAT32 reader. The processor is our NMOS 6502, not the
65C02 used by tiny65; the monitor uses the existing keyboard, screen and serial
console. The FPGA continues to initialize and read the built-in microSD socket
in native SD mode. **This is read-only:** neither the SD controller nor the
FAT32 code writes files or sectors.

## Using the monitor

The prompt is `.`. Commands and hexadecimal numbers can be entered in either
case. The SD command follows bootmon65: list the root, then load an entry by its
one-based hexadecimal index at an address in RAM.

```text
.l
01 BASIC   BIN
02 TESSEL  BIN
.l 01 0300
LOADED 212B
.g 0300
```

`l` shows short 8.3 names (eleven padded characters); long-name, deleted,
hidden, system and volume-label entries do not get indices. Directories are
marked with `/`, but only the root can be listed and directories cannot be
loaded. The index is assigned on each listing; do not rely on it remaining the
same after the card is changed. A file must fit in `$0300`–`$7DFF`; `$7E00`–
`$7FFF` is the filesystem's 512-byte sector buffer. A size or address error is
reported before copying starts, but an I/O error partway through a load can
leave a partial file in RAM. `g` starts at an address, and a program that ends
with RTS returns to the monitor.

Other commands (all numbers are hexadecimal):

| Command | Function |
| --- | --- |
| `?` | Show help |
| `m [start [end]]` | Display memory, defaulting to 64 bytes |
| `: start byte ...` | Store bytes |
| `c start end [byte]` | Fill an inclusive memory range, defaulting to zero |
| `g [address]` | Run or resume code |
| `r [pc flags a x y sp]` | Show or edit saved registers; flags are binary |
| `v [irq brk nmi mon]` | Show or edit monitor hooks |
| `i [address]` | Show instruction bytes |
| `e [0\|1]` | Read or set serial input echo |
| `u start` | Upload a binary from the host into RAM over XMODEM |
| `d start end` | Download an inclusive RAM range to the host over XMODEM |

Escape cancels the input line; Backspace or Delete erases the preceding
character. Left and Right move within the line, and Up and Down jump to its
start and end; printable characters are inserted at the cursor. The layout is
ANSI US.
S1 resets the computer and S2 increments the `FAST` byte at `$00`. The font at `$C000`
and the existing console/serial jump table at `$C2F8`–`$C307` remain available
to programs from earlier chapters.

## Serial file transfers

Use a terminal with **128-byte XMODEM checksum** support, at 115200 baud,
8 data bits, no parity, 1 stop bit, and no flow control. XMODEM-CRC and
XMODEM-1K are not supported.

- To upload, enter `u 0300`, then use the terminal's XMODEM **Send** action.
  The monitor reports the number of received blocks in hexadecimal. For a
  program linked at `$0300`, enter `g 0300` to run it.
- To download, enter `d 0300 03FF`, then use the terminal's XMODEM **Receive**
  action. The end address is inclusive.

Both commands use RAM at `$0300`–`$7DFF` and leave the SD card alone. XMODEM
transfers whole blocks: uploads store the sender's padding, and downloads pad
with `$1A` rather than reading past the requested end. A failed upload can leave
previously accepted blocks in RAM. If the host does not respond, the monitor
returns to its prompt after about 30 seconds.

### Upload from a Linux shell

For example, to upload chapter 67's `chiptune.bin` from your home directory,
use `sx` from the `lrzsz` package. Leave bootmon65 at its `.` prompt and close
any serial terminal first so it doesn't consume the XMODEM replies. Replace
`/dev/ttyUSB1` if your board uses a different serial device.

```sh
(
  exec 3<>/dev/ttyUSB1
  stty 115200 raw -echo cs8 -parenb -cstopb -crtscts -ixon -ixoff <&3
  printf 'u 0300\r' >&3
  sx -X "$HOME/chiptune.bin" <&3 >&3
)
```

After the transfer succeeds, reopen the serial terminal and enter `g 0300`
on the chapter 67 board to play the chiptune.

## Preparing a card

Use a FAT32 volume with 512-byte sectors, either directly on the card (a
superfloppy) or in a primary MBR partition of type `0B` or `0C`. The reader
supports one or two FATs and follows cluster chains; it does not support GPT,
FAT12/16, exFAT, long names, subdirectory navigation, or writes. `make image`
builds a 40 MiB superfloppy image containing the RAM-linked BASIC and chapter
65's `tessel.bin`. It needs `mkfs.fat` (dosfstools) and `mcopy` (mtools), and
the chapter 23 BASIC sources and chapter 65 program must already be built.

```sh
make basic
make image
mdir -i build/fs.img ::
```

For a physical card, format it as FAT32 and copy files to it using your host
OS; use 8.3 names if you want the names displayed as expected. Alternatively,
**after confirming the device name**, writing the whole image below destroys
the card's existing contents and partition table:

```sh
sudo dd if=build/fs.img of=/dev/sdX bs=4M conv=fsync
```

The old Lee Davison filesystem images are not FAT32 and cannot be read by this
monitor. `tools/mkfs.py`, `tools/lsfs.py` and their tests remain for inspecting
or creating those legacy images; they do not prepare cards for bootmon65.

## SD device registers

The FPGA reader buffers an entire sector before the CPU consumes it. Sector
numbers are now 32 bits so normal FAT32 partitions beyond sector 255 work.

| Address | Read | Write |
| --- | --- | --- |
| `$8030` | Next buffered byte; a read consumes it | — |
| `$8031` | Bit 7: byte ready; bit 6: busy; bits 1:0: card type | — |
| `$8032` | — | Request the selected sector |
| `$8033`–`$8036` | Zero | Sector number, low byte first |

Reset clears all four sector bytes. Write the sector number, request the read,
wait for bit 7 of `$8031`, then read 512 bytes from `$8030`. The controller is
still the native-SD reader, not bootmon65's software SPI implementation.

## Building and testing

`make program` assembles the ROM with ca65/ld65; `make board` builds the FPGA
bitstream. `make test` runs the CPU, peripheral, display, board, legacy image
tool and monitor/FAT32 simulations. The monitor tests create real FAT32 volumes
using dosfstools and mtools, including an MBR partition beginning at LBA 2048.
`make test-tessel` and `make test-basic` exercise the larger programs when their
dependencies have been built. `make test-fat32` additionally runs FAT32 edge-case
unit tests and requires the Python package `py65`. The SD card model uses a
binary image in these simulations; it is not part of the synthesized board.

## Sources and licenses

`bootmon65/monitor.s` is adapted from Matthias Waldorf's bootmon65, and
`bootmon65/fat32.s` from its pinned tinylib65 FAT32 code. Their MIT license and
copyright notice are in `bootmon65/LICENSE` and the source files. The original
SPI implementation was not used: this board has a different SD interface.

`sd_reader.sv` and `sdcmd_ctrl.sv` are from WangXuan95's
[FPGA-SDcard-Reader](https://github.com/WangXuan95/FPGA-SDcard-Reader), with
small toolchain compatibility changes, and are GPL-3.0; see
`LICENSE-GPL-3.0`. `sdcard.v` adapts that reader to the CPU bus. The remaining
chapter code is under the repository's MIT license.
