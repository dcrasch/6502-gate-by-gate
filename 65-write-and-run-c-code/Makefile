# Chapter 25: Tessellation for our computer. The C64 program of ../t64,
# built against our machine's memory instead of the C64's. The program
# draws straight into the bitmap at $A000 and the colors at $9C00; for
# input it reads the keyboard through the queue at $8020, and on Q or
# Escape it starts the monitor again. The circuit stays the one from
# chapter 23: send program and run it from the monitor. Without a board,
# chapter 24's emulator runs it in a window.
#
#   make             make build/tessel.bin, the program for the RAM
#   make run         run it in chapter 24's emulator (it builds the emulator
#                    and chapter 23's ROM if they are missing)
#   make listing     show the listing of the C part (tessel.s)
#   make map         show the linker map
#   make send-tessel send it to the monitor, run it, and show what it says
#   make show-send   print the lines send.py would send, without a board
#   make clean       remove the build folder
#
# The program is compiled with cc65, as the C64 original: cc65 turns
# tessel.c into 6502 that ca65 assembles, and ld65 puts it at $0300 with
# tessel.cfg. line.s and sys.s are assembled alongside it.
BUILD ?= build

# Where cc65 lives: its own bin first, then the path. Download and build
# it once with: git clone https://github.com/cc65/cc65.git && make -C cc65
CC65_DIR ?= /tmp/cc65
CL65     := $(if $(wildcard $(CC65_DIR)/bin/cl65),$(CC65_DIR)/bin/cl65,cl65)
CC65     := $(if $(wildcard $(CC65_DIR)/bin/cc65),$(CC65_DIR)/bin/cc65,cc65)

# The emulator of chapter 24, and the ROM of chapter 23 that it runs.
EMULATOR = ../24-emulate-the-6502
COMPUTER = ../23-running-the-basic-bill-gates-wrote
ROM      = $(COMPUTER)/rom.hex

program: $(BUILD)/tessel.bin

# cc65: compile tessel.c to 6502, assemble it and the two .s files, and
# link the three with tessel.cfg. One command does all three steps.
$(BUILD)/tessel.bin: tessel.c line.s sys.s tessel.cfg
	mkdir -p $(BUILD)
	$(CL65) -t none -C tessel.cfg -o $@ tessel.c line.s sys.s -m $(BUILD)/tessel.map

# The C part, on its own, for the listing.
tessel.s: tessel.c
	$(CC65) -t none -o $@ $<

listing: tessel.s
	cat tessel.s

map: $(BUILD)/tessel.map
	cat $(BUILD)/tessel.map

# The emulator puts the program at $0300 and types 0300R to the monitor.
run: $(BUILD)/tessel.bin
	$(MAKE) -C $(EMULATOR) emu
	test -f $(ROM) || $(MAKE) -C $(COMPUTER) program
	$(EMULATOR)/emu --window --run $< $(ROM)

# Sending, as in chapter 23. --show prints the lines without a board.
send-tessel: $(BUILD)/tessel.bin
	python3 tools/send.py $<

show-send: $(BUILD)/tessel.bin
	python3 tools/send.py $< --show

clean:
	rm -rf $(BUILD) tessel.s

.PHONY: program run listing map send-tessel show-send clean
.PRECIOUS: $(BUILD)/tessel.bin $(BUILD)/tessel.map
