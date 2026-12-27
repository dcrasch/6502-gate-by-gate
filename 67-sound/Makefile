# Chapter 67: sound. The circuit is chapter 66's with a sound device at
# $8040 to $8042, a square-wave generator in sound.v, and a true HDMI
# transmitter in hdmi.v that carries the sound over the existing HDMI cable
# in data islands during the blanking intervals. The bootmon65 ROM and the
# read-only FAT32 loader are shared with chapter 66.
#   make program         assemble sdcard.s: build/sdcard.bin, build/sdcard.lst, rom.hex
#   make beep            assemble the square-wave example: build/beep.bin
#   make chiptune        assemble the YM2149 player and tune: build/chiptune.bin
#   make listing         show the listing of the assembler
#   make test            run the test benches (and the legacy filesystem tools' tests)
#   make test-sound      test the sound device: sound.v
#   make test-sound-card load and run BEEP.BIN from a FAT32 card image
#   make test-ym2149     test the JT49 YM2149 wrapper: ym2149.v
#   make test-ym2149-card load and run CHIPTUNE.BIN from a FAT32 card image
#   make test-hdmi       test the HDMI transmitter and its data islands: hdmi.v
#   make test-sdcard     run one of them: alu, rom, ram, serial, queue, computer, sdcard,
#                        frame, modes, arithmetic, branches, stack, interrupts, ports, board
#                        (frame also writes the picture: build/frame.bmp)
#   make test-mkfs       test tools/mkfs.py, the card image builder
#   make test-lsfs       test tools/lsfs.py, the card image lister
#   make test-tessel     load tessel.bin from chapter 65
#   make test-basic      load and run the BASIC from the card (build chapter 23 first)
#   make basic           link chapter 23's BASIC for the RAM at $0300
#   make image           build FAT32 build/fs.img with BASIC, Tessel and both examples
#   make board           build the circuit for the board
#   make flash-board     send it to the board
#   make keep-board      write it into the board's permanent memory instead
BUILD  ?= build
DEVICE  = GW2AR-LV18QN88C8/I7
FAMILY  = GW2A-18C
FREQ    = 25.2
# Router2 is the faster router on Gowin devices (router1, nextpnr's default,
# spends much longer on this design).
ROUTER  ?= router2

# The building blocks of the computer. Test benches and circuits pick what they need.
# wildcard keeps only the files that are already there, so you can build as you follow along.
BLOCKS  = $(wildcard timer.v rom.v ram.v picture_ram.v alu.v cpu.v receiver.v transmitter.v queue.v computer.v sound.v ym2149.v jt49/*.v)
# The building blocks of the picture, from chapters 4 to 6.
PICTURE = raster.v display.v palette.v
# Chapter 67: the HDMI transmitter and its three TMDS channel encoders.
HDMI    = hdmi.v tmds.v
# The names of the ALU's operations. alu.v, cpu.v and the test bench of the
# ALU include this file: it is not given to the tools as a file of its own.
NAMES   = alu_operations.vh

# Chapter 66: the SD card reader. sd_reader.sv and sdcmd_ctrl.sv are
# SystemVerilog, from the SD card project of WangXuan95 (see the README), and
# keep their names; sdcard.v is ours. sdcard_model.v is a card for the test
# benches only: it is never given to the tools that build the circuit.
SD      = sdcard.v sd_reader.sv sdcmd_ctrl.sv
CARD    = sdcard_model.v
CH66    = ../66-read-sdcard
FAT_FIXTURE = $(CH66)/tools/make_fat_fixture.py

test: test-mkfs test-lsfs test-alu test-rom test-ram test-serial test-queue test-computer test-sdcard \
      test-sound test-sound-card test-ym2149 test-ym2149-card test-hdmi \
      test-frame test-modes test-arithmetic test-branches test-stack test-interrupts test-ports test-board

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

# sdcard.s takes in chapter 66's ROM, including its console and keyboard.
$(BUILD)/sdcard.o: $(addprefix $(CH66)/,sdcard.s font.s console.s serial.s keyboard.s typing.s layout-us.s) \
                  $(wildcard $(CH66)/bootmon65/*.s)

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
$(BUILD)/hdmi_tb.vvp: $(HDMI) raster.v
$(BUILD)/board_tb.vvp: board.v $(PICTURE) $(HDMI) serializer.v pll.v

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

# Exercise the shared monitor using chapter 67's computer and ROM.
$(BUILD)/fat-test.img $(BUILD)/fat-prog.bin &: $(FAT_FIXTURE)
	mkdir -p $(BUILD)
	python3 $< $(BUILD)/fat-test.img $(BUILD)/fat-prog.bin

$(BUILD)/bootmon_tb.vvp: $(CH66)/bootmon_tb.v $(BLOCKS) $(NAMES) $(SD) $(CARD) mac.v
	mkdir -p $(BUILD)
	iverilog -g2012 -s bootmon_tb -o $@ $(filter %.v %.sv,$^)

$(BUILD)/bootmon.txt $(BUILD)/board.txt: $(BUILD)/%.txt: $(CH66)/Makefile
	$(MAKE) -C $(CH66) BUILD=$(abspath $(BUILD)) $(abspath $@)

test-computer: $(BUILD)/bootmon_tb.vvp $(BUILD)/bootmon.txt $(BUILD)/fat-test.img $(BUILD)/fat-prog.bin
	cd $(BUILD) && vvp bootmon_tb.vvp

test-board: $(BUILD)/fat-test.img $(BUILD)/board.txt

# The real program from chapter 65, linked at $0300.
TESSEL = ../65-write-and-run-c-code/build/tessel.bin

$(BUILD)/tessel.img $(BUILD)/tessel-source.bin &: $(TESSEL) Makefile
	mkdir -p $(BUILD)
	truncate -s 0 $(BUILD)/tessel.img
	truncate -s 40M $(BUILD)/tessel.img
	mkfs.fat -F 32 -s 1 $(BUILD)/tessel.img
	mcopy -i $(BUILD)/tessel.img $(TESSEL) ::TESSEL.BIN
	cp $(TESSEL) $(BUILD)/tessel-source.bin

$(BUILD)/tessel.txt: Makefile
	mkdir -p $(BUILD)
	printf 'l 01 0300\n' > $@

test-tessel: $(BUILD)/tessel_tb.vvp $(BUILD)/tessel.img $(BUILD)/tessel-source.bin $(BUILD)/tessel.txt $(BUILD)/rom.hex
	cd $(BUILD) && vvp tessel_tb.vvp

# Chapter 66: chapter 23's BASIC, linked for the RAM at $0300 (basic.cfg) so
# that the card can hold it too. Its source is build/msbasic, which chapter
# 23's make fetches; build chapter 23 first.
MSBASIC = ../23-running-the-basic-bill-gates-wrote/build/msbasic

$(BUILD)/basic.o: basic.s $(MSBASIC)/msbasic.s
	mkdir -p $(BUILD)
	ca65 -I $(MSBASIC) -l $(BUILD)/basic.lst -o $@ $<

$(BUILD)/basic.bin: $(BUILD)/basic.o basic.cfg
	ld65 -C basic.cfg -m $(BUILD)/basic.map -o $@ $(BUILD)/basic.o

# Both examples are linked for $0300-$7DFF. Keep the first 5,000 frames of
# Great.ym so the player and the data fit below the monitor's sector buffer.
$(BUILD)/chiptune_data.bin: examples/Great.ym tools/ym2149_regs.py Makefile
	mkdir -p $(BUILD)
	python3 tools/ym2149_regs.py $< --frames 5000 --output $@

$(BUILD)/chiptune.o: chiptune.s $(BUILD)/chiptune_data.bin
	ca65 --bin-include-dir $(BUILD) -l $(BUILD)/chiptune.lst -o $@ $<

$(BUILD)/beep.bin $(BUILD)/chiptune.bin: $(BUILD)/%.bin: $(BUILD)/%.o sound.cfg
	ld65 -C sound.cfg -o $@ $<

beep: $(BUILD)/beep.bin
chiptune: $(BUILD)/chiptune.bin

# Keep BASIC and Tessel first, then the two examples. The standalone test
# image lets the sound tests run without building earlier chapters' programs.
EXAMPLES = $(BUILD)/beep.bin $(BUILD)/chiptune.bin
$(BUILD)/fs.img: $(BUILD)/basic.bin $(TESSEL) $(EXAMPLES) Makefile
$(BUILD)/sound-test.img: $(EXAMPLES) Makefile
$(BUILD)/fs.img $(BUILD)/sound-test.img:
	truncate -s 0 $@
	truncate -s 40M $@
	mkfs.fat -F 32 -s 1 $@
	mcopy -i $@ $(filter %.bin,$^) ::

$(BUILD)/beep.txt $(BUILD)/chiptune.txt: Makefile
	mkdir -p $(BUILD)
	printf 'l %s 0300\ng 0300\n' $(if $(filter beep,$(basename $(notdir $@))),01,02) > $@

test-sound-card: $(BUILD)/sound_card_tb.vvp $(BUILD)/sound-test.img $(BUILD)/beep.txt $(BUILD)/rom.hex
	cd $(BUILD) && vvp sound_card_tb.vvp

test-ym2149-card: $(BUILD)/ym2149_card_tb.vvp $(BUILD)/sound-test.img $(BUILD)/chiptune.txt $(BUILD)/rom.hex
	cd $(BUILD) && vvp ym2149_card_tb.vvp

basic: $(BUILD)/basic.bin
image: $(BUILD)/fs.img

$(BUILD)/basic.txt: Makefile
	mkdir -p $(BUILD)
	printf 'l 01 0300\ng 0300\nA\n\n\nPRINT 2+2\n' > $@

test-basic: $(BUILD)/basic_tb.vvp $(BUILD)/fs.img $(BUILD)/basic.txt $(BUILD)/rom.hex
	cd $(BUILD) && vvp basic_tb.vvp

# The test benches that listen to a Mac need it, and the files it reads.
$(BUILD)/board_tb.vvp $(BUILD)/tessel_tb.vvp $(BUILD)/basic_tb.vvp \
$(BUILD)/sound_card_tb.vvp $(BUILD)/ym2149_card_tb.vvp: mac.v

test-mkfs: tools/test_mkfs.py tools/mkfs.py
	python3 tools/test_mkfs.py

test-lsfs: tools/test_lsfs.py tools/lsfs.py tools/mkfs.py
	python3 tools/test_lsfs.py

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
$(BUILD)/%.json: %.v $(BLOCKS) $(PICTURE) $(HDMI) serializer.v pll.v $(NAMES) $(SD) rom.hex palette.hex
	mkdir -p $(BUILD)
	yosys -q -p "read_verilog -sv $(filter %.v %.sv,$^); synth_gowin -top top -json $@"

$(BUILD)/%_pnr.json: $(BUILD)/%.json %.cst
	nextpnr-himbaechel --json $< --write $@ --device $(DEVICE) \
		--vopt family=$(FAMILY) --vopt cst=$*.cst --freq $(FREQ) --router $(ROUTER)

$(BUILD)/%.fs: $(BUILD)/%_pnr.json
	gowin_pack -d $(FAMILY) -o $@ $<

flash-%: $(BUILD)/%.fs
	openFPGALoader -b tangnano20k $<

# The same, into the board's permanent memory: the circuit will still be
# there when the board is unplugged and plugged in again.
keep-board: $(BUILD)/board.fs
	openFPGALoader -b tangnano20k -f $<

clean:
	rm -rf $(BUILD)

.DELETE_ON_ERROR:
.PHONY: test test-mkfs test-lsfs test-computer test-tessel test-basic test-sound-card test-ym2149-card \
        basic beep chiptune image board keep-board program listing clean
.PRECIOUS: $(BUILD)/%_tb.vvp $(BUILD)/%.json $(BUILD)/%_pnr.json $(BUILD)/%.o $(BUILD)/%.bin
