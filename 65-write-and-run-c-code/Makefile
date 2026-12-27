# Chapter 65: Tessellation for our computer. The C64 program of ../t64,
# built against our machine's memory instead of the C64's. The program
# draws straight into the bitmap at $A000 and the colors at $9C00; for
# input it reads the keyboard through the queue at $8020, and on Q or
# Escape it starts the monitor again. The circuit stays the one from
# chapter 23: send program and run it from the monitor. Without a board,
# chapter 64's emulator runs it in a window.
#
#   make             make build/tessel.bin, the program for the RAM
#   make run         run it in chapter 64's emulator (it builds the emulator
#                    and chapter 23's ROM if they are missing)
#   make listing     show the listing of the C part (tessel.s)
#   make map         show the linker map
#   make send-tessel send it to the monitor, run it, and show what it says
#   make send-tessel TYPE='jjjj' send it, run it, then type those keys to it,
#                    as --type does in the emulator of chapter 64
#   make show-send   print the lines send.py would send, without a board
#   make flash       send chapter 23's circuit, its build/board.fs, to the board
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

# Optimize for size without inlining the runtime helpers (-Oi).
CFLAGS ?= -O

# The emulator of chapter 64, and the ROM of chapter 23 that it runs.
EMULATOR = ../64-emulate-the-6502
COMPUTER = ../23-running-the-basic-bill-gates-wrote
ROM      = $(COMPUTER)/rom.hex

# The circuit is chapter 23's, unchanged, so its bitstream is built there:
# `make -C $(COMPUTER) board` writes $(COMPUTER)/build/board.fs. Here we only
# send it to the board.
FS       = $(COMPUTER)/build/board.fs

# Sending to the board needs permission: openFPGALoader takes the USB device,
# and the serial port may need it too. Those commands run under run0. Make it
# empty where it is not needed:  make flash RUN0=
RUN0 ?= run0

program: $(BUILD)/tessel.bin

# cc65: compile tessel.c to 6502, assemble it and the two .s files, and
# link the three with tessel.cfg. One command does all three steps.
$(BUILD)/tessel.bin: tessel.c line.s sys.s tessel.cfg
	mkdir -p $(BUILD)
	$(CL65) $(CFLAGS) -t none -C tessel.cfg -o $@ tessel.c line.s sys.s -m $(BUILD)/tessel.map

# The C part, on its own, for the listing.
tessel.s: tessel.c
	$(CC65) $(CFLAGS) -t none -o $@ $<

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
# TYPE, if given, is typed to the program once it runs: send.py sends the keys
# one at a time, each waiting for its echo (sys.s reads the serial link too).
send-tessel: $(BUILD)/tessel.bin
	$(RUN0) python3 tools/send.py $< $(if $(TYPE),--type '$(TYPE)')

show-send: $(BUILD)/tessel.bin
	python3 tools/send.py $< --show

# The board: send chapter 23's circuit to it. The bitstream is built in
# chapter 23, unchanged:  make -C $(COMPUTER) board
flash:
	@test -f $(FS) || { echo "No $(FS): build it first, in chapter 23:"; \
	                    echo "  make -C $(COMPUTER) board"; exit 1; }
	$(RUN0) openFPGALoader -b tangnano20k $(FS)

clean:
	rm -rf $(BUILD) tessel.s

.PHONY: program run listing map send-tessel show-send flash clean
.PRECIOUS: $(BUILD)/tessel.bin $(BUILD)/tessel.map
