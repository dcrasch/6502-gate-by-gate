# Chapter 66: reading the SD card. The circuit is the one from chapter 23, with
# its keyboard and its monitor's console, and three addresses more: $8030 to
# $8032, where the SD card reader of sdcard.v sits. The program of the board,
# sdcard.s, reads the first sector of the card and writes its first ten bytes on
# the screen.
#   make program         assemble sdcard.s: build/sdcard.bin, build/sdcard.lst, rom.hex
#   make listing         show the listing of the assembler
#   make test            run the fifteen test benches
#   make test-sdcard     run one of them: alu, rom, ram, serial, queue, computer, sdcard,
#                        frame, modes, arithmetic, branches, stack, interrupts, ports, board
#                        (frame also writes the picture: build/frame.bmp)
#   make board           build the circuit for the board
#   make flash-board     send it to the board
#   make keep-board      write it into the board's permanent memory instead
BUILD  ?= build
DEVICE  = GW2AR-LV18QN88C8/I7
FAMILY  = GW2A-18C
FREQ    = 25.2

# The building blocks of the computer. Test benches and circuits pick what they need.
# wildcard keeps only the files that are already there, so you can build as you follow along.
BLOCKS  = $(wildcard timer.v rom.v ram.v picture_ram.v alu.v cpu.v receiver.v transmitter.v queue.v computer.v)
# The building blocks of the picture, from chapters 4 to 6.
PICTURE = raster.v display.v palette.v
# The names of the ALU's operations. alu.v, cpu.v and the test bench of the
# ALU include this file: it is not given to the tools as a file of its own.
NAMES   = alu_operations.vh

# Chapter 66: the SD card reader. sd_reader.sv and sdcmd_ctrl.sv are
# SystemVerilog, from the SD card project of WangXuan95 (see the README), and
# keep their names; sdcard.v is ours. sdcard_model.v is a card for the test
# benches only: it is never given to the tools that build the circuit.
SD      = sdcard.v sd_reader.sv sdcmd_ctrl.sv
CARD    = sdcard_model.v

test: test-alu test-rom test-ram test-serial test-queue test-computer test-sdcard test-frame \
      test-modes test-arithmetic test-branches test-stack test-interrupts test-ports test-board

board: %: $(BUILD)/%.fs

program: rom.hex

# The assembler turns the text of the program into an object file, and writes
# a listing: the text again, with its addresses and its bytes.
$(BUILD)/%.o: %.s
	mkdir -p $(BUILD)
	ca65 -l $(BUILD)/$*.lst -o $@ $<

# The linker puts the program at its place in the memory described by
# memory.cfg, and writes the 16,384 bytes of the ROM. It takes every object
# file the program needs: most need only their own.
$(BUILD)/%.bin: $(BUILD)/%.o memory.cfg
	ld65 -C memory.cfg -o $@ $(filter %.o,$^)

# sdcard.s takes in the font, the console and the serial link: when one of
# them changes, it is assembled again.
$(BUILD)/sdcard.o: font.s console.s serial.s

# Verilog reads its memories from text files: one byte on each line.
rom.hex: $(BUILD)/sdcard.bin
	python3 tools/hex.py $< $@

listing: $(BUILD)/sdcard.o
	cat $(BUILD)/sdcard.lst

# Simulation: iverilog compiles a test bench, vvp runs it.
# The waveform (.vcd) lands in $(BUILD), next to the compiled test bench.
# A test bench is compiled again when $(NAMES) changes, but iverilog only
# receives the .v and .sv files: that is what the filter is for. The SystemVerilog
# of the SD reader asks for -g2012.
$(BUILD)/%_tb.vvp: %_tb.v $(BLOCKS) $(NAMES) $(SD) $(CARD)
	mkdir -p $(BUILD)
	iverilog -g2012 -s $*_tb -o $@ $(filter %.v %.sv,$^)

# The test benches that use the picture and the board need more: the picture,
# the board itself, and the files from chapter 5 that end at the pins.
$(BUILD)/frame_tb.vvp: $(PICTURE)
$(BUILD)/board_tb.vvp: board.v $(PICTURE) tmds.v serializer.v pll.v

test-%: $(BUILD)/%_tb.vvp
	cd $(BUILD) && vvp $*_tb.vvp

# Some test benches read files: the one that fills the ROM, and the palette.
# They run in $(BUILD), so they need a copy there, made again when it changes.
test-rom test-computer test-frame test-board: $(BUILD)/rom.hex
test-frame test-board: $(BUILD)/palette.hex

$(BUILD)/rom.hex: rom.hex
	mkdir -p $(BUILD)
	cp rom.hex $(BUILD)

$(BUILD)/palette.hex: palette.hex
	mkdir -p $(BUILD)
	cp palette.hex $(BUILD)

# Six more run programs of their own, modes.s, arithmetic.s, branches.s,
# stack.s, interrupts.s and ports.s. Nothing else needs those programs, so
# their bytes are written straight into $(BUILD).
test-modes: $(BUILD)/modes.hex
test-arithmetic: $(BUILD)/arithmetic.hex
test-branches: $(BUILD)/branches.hex
test-stack: $(BUILD)/stack.hex
test-interrupts: $(BUILD)/interrupts.hex
test-ports: $(BUILD)/ports.hex

# The programs from chapters 10 to 14 have no vectors: vectors.s gives them
# theirs, which point at $C000, where they have always begun.
$(BUILD)/modes.bin $(BUILD)/arithmetic.bin $(BUILD)/branches.bin $(BUILD)/stack.bin $(BUILD)/ports.bin: $(BUILD)/vectors.o

# modes.s tests a flaw of the 6502 on purpose, with JMP ($03FF). Recent
# versions of ca65 refuse that jump unless we relax their checks.
$(BUILD)/modes.o: modes.s
	mkdir -p $(BUILD)
	ca65 --relax-checks -l $(BUILD)/modes.lst -o $@ $<

$(BUILD)/modes.hex: $(BUILD)/modes.bin
	python3 tools/hex.py $< $@

$(BUILD)/arithmetic.hex: $(BUILD)/arithmetic.bin
	python3 tools/hex.py $< $@

$(BUILD)/branches.hex: $(BUILD)/branches.bin
	python3 tools/hex.py $< $@

$(BUILD)/stack.hex: $(BUILD)/stack.bin
	python3 tools/hex.py $< $@

$(BUILD)/interrupts.hex: $(BUILD)/interrupts.bin
	python3 tools/hex.py $< $@

$(BUILD)/ports.hex: $(BUILD)/ports.bin
	python3 tools/hex.py $< $@

# The board: the same four tools as in chapter 1. Yosys reads rom.hex and
# palette.hex while it builds the memories, so a new program means a new circuit.
# The SystemVerilog of the SD reader asks for read_verilog -sv.
# nextpnr is told the clock of the circuit: 25.2 MHz now, the pixel clock.
$(BUILD)/%.json: %.v $(BLOCKS) $(PICTURE) tmds.v serializer.v pll.v $(NAMES) $(SD) rom.hex palette.hex
	mkdir -p $(BUILD)
	yosys -q -p "read_verilog -sv $(filter %.v %.sv,$^); synth_gowin -top top -json $@"

$(BUILD)/%_pnr.json: $(BUILD)/%.json %.cst
	nextpnr-himbaechel --json $< --write $@ --device $(DEVICE) \
		--vopt family=$(FAMILY) --vopt cst=$*.cst --freq $(FREQ)

$(BUILD)/%.fs: $(BUILD)/%_pnr.json
	gowin_pack -d $(FAMILY) -o $@ $<

flash-%: $(BUILD)/%.fs
	openFPGALoader -b tangnano20k $<

# The same, into the board's permanent memory: the circuit will still be
# there when the board is unplugged and plugged in again.
keep-%: $(BUILD)/%.fs
	openFPGALoader -b tangnano20k -f $<

clean:
	rm -rf $(BUILD)

.PHONY: test board program listing clean
.PRECIOUS: $(BUILD)/%_tb.vvp $(BUILD)/%.json $(BUILD)/%_pnr.json $(BUILD)/%.o $(BUILD)/%.bin
