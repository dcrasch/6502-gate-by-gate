# Chapter 64: a software emulator for the computer of chapter 23. It runs
# chapter 23's ROM, which is built there if it is missing.
#   make          build ./emu
#   make run      run the ROM in the terminal: D000R starts the BASIC
#   make window   the same, in a window: the picture and a USB keyboard
#   make basic    Microsoft's BASIC, in the window: D000R and its two questions are typed for you
#   make maze     chapter 23's maze.s, in the window (F12 is S2: no more waiting between the cells)
#   make clean    remove ./emu
# To run a program for the RAM in the window, as chapter 65 does:
#   ./emu --window --run program.bin $(ROM)
COMPUTER = ../23-running-the-basic-bill-gates-wrote
ROM      = $(COMPUTER)/rom.hex

emu: emu.c sim65/6502.c
	$(CC) -O2 -Wall -Isim65 $$(pkg-config --cflags sdl2) -o $@ emu.c sim65/6502.c $$(pkg-config --libs sdl2)

$(ROM):
	$(MAKE) -C $(COMPUTER) program

run: emu $(ROM)
	./emu $(ROM)

window: emu $(ROM)
	./emu --window $(ROM)

# The monitor is given D000R, then a Return for MEMORY SIZE? and one for
# TERMINAL WIDTH?.
basic: emu $(ROM)
	./emu --window --keys 'D000R\r\r\r' $(ROM)

# A program for the RAM: chapter 23 builds it, the emulator puts it at $$0300
# and types 0300R.
maze: emu $(ROM)
	$(MAKE) -C $(COMPUTER) maze
	./emu --window --run $(COMPUTER)/build/maze.bin $(ROM)

clean:
	rm -f emu

.PHONY: run window basic maze clean
