# Chapter 67: sound. The circuit is chapter 66's with a sound device at
# $8040 to $8042, a square-wave generator in sound.v, and a true HDMI
# transmitter in hdmi.v that carries the sound over the existing HDMI cable
# in data islands during the blanking intervals. The monitor's title is this
# chapter's, and sound.s is a little tune that can be loaded from the card.
#   make program         assemble sdcard.s: build/sdcard.bin, build/sdcard.lst, rom.hex
#   make sound           assemble sound.s: build/sound.bin
#   make ym2149          assemble ym2149.s and embed the YM tune: build/ym2149.bin
#   make listing         show the listing of the assembler
#   make test            run the test benches (and the filesystem tools' own tests)
#   make test-sound      test the sound device: sound.v
#   make test-auto-tune  test the built-in tune that starts at power-on
#   make test-sound-card load and run sound.bin from a card image
#   make test-ym2149     test the JT49 YM2149 wrapper: ym2149.v
#   make test-ym2149-card load and run ym2149.bin from a card image
#   make test-hdmi       test the HDMI transmitter and its data islands: hdmi.v
#   make test-sdcard     run one of them: alu, rom, ram, serial, queue, computer, sdcard,
#                        frame, modes, arithmetic, branches, stack, interrupts, ports, board
#                        (frame also writes the picture: build/frame.bmp)
#   make test-mkfs       test tools/mkfs.py, the card image builder
#   make test-lsfs       test tools/lsfs.py, the card image lister
#   make test-tessel     load the 22,037-byte tessel.bin from chapter 65
#   make test-basic      load and run the BASIC from the card (build chapter 23 first)
#   make basic           link chapter 23's BASIC for the RAM at $0300
#   make image           build the card with the BASIC, tessel.bin and sound.bin
#   make board           build the circuit for the board
#   make flash-board     send it to the board
#   make keep-board      write it into the board's permanent memory instead
BUILD  ?= build
DEVICE  = GW2AR-LV18QN88C8/I7
FAMILY  = GW2A-18C
FREQ    = 25.2
# nextpnr can parallelize some passes even though synthesis, routing and
# packing must run in order. Set PNR_THREADS=1 for a single-threaded run.
PNR_THREADS ?= 4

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

test: test-mkfs test-lsfs test-alu test-rom test-ram test-serial test-queue test-computer test-sdcard \
      test-sound test-auto-tune test-sound-card test-ym2149 test-ym-boot test-ym2149-card test-hdmi \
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

# sdcard.s takes in the font, the console and the serial link: when one of
# them changes, it is assembled again.
$(BUILD)/sdcard.o: font.s console.s serial.s keyboard.s typing.s layout-us.s filesys.s

# Verilog reads its memories from text files: one byte on each line.
rom.hex: $(BUILD)/sdcard.bin
	python3 tools/hex.py $< $@

# The 30-second YM2149 startup tune, read by ym2149.v.
ym2149_boot.hex: ym2149_boot.bin tools/hex.py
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

test-%: $(BUILD)/%_tb.vvp $(BUILD)/ym2149_boot.hex
	cd $(BUILD) && vvp $*_tb.vvp

# Some test benches read files: the one that fills the ROM, and the palette.
# They run in $(BUILD), so they need a copy there, made again when it changes.
test-rom test-computer test-frame test-board: $(BUILD)/rom.hex
test-frame test-board: $(BUILD)/palette.hex

$(BUILD)/rom.hex: rom.hex
	mkdir -p $(BUILD)
	cp rom.hex $(BUILD)

$(BUILD)/ym2149_boot.hex: ym2149_boot.hex
	mkdir -p $(BUILD)
	cp ym2149_boot.hex $(BUILD)

$(BUILD)/palette.hex: palette.hex
	mkdir -p $(BUILD)
	cp palette.hex $(BUILD)

# Chapter 66: the card for the test benches, and the lines the Mac types.
# /prog.bin writes $2A on the LEDs and returns: A9 2A (LDA #$2A), 8D 00 80
# (STA $8000), 60 (RTS).
$(BUILD)/prog.bin: Makefile
	mkdir -p $(BUILD)
	python3 -c 'open("$(BUILD)/prog.bin", "wb").write(bytes((0xA9, 0x2A, 0x8D, 0x00, 0x80, 0x60)))'

$(BUILD)/card.hex: $(BUILD)/prog.bin tools/mkfs.py
	python3 tools/mkfs.py $(BUILD)/card.img $(BUILD)/prog.bin --hex $@

$(BUILD)/session.txt: Makefile
	mkdir -p $(BUILD)
	printf 'LOAD 0300 /prog.bin\nload 0300 /prog.bin\nLOAD 0300\nLOAD 0300 /PROG.BIN\nLOAD 0300 /missing.bin\nLOAD 0300 /\nDIR\nLS /\nDIR /prog.bin\nDIR /missing\nDIR x\n0300R\n' > $@

$(BUILD)/board.txt: Makefile
	mkdir -p $(BUILD)
	printf 'LOAD 0300 /prog.bin\n0300R\n' > $@

test-computer test-board: $(BUILD)/card.hex $(BUILD)/session.txt $(BUILD)/board.txt

# Chapter 66: the real program from chapter 65, 22,037 bytes at $0300.
TESSEL = ../65-write-and-run-c-code/build/tessel.bin

$(BUILD)/tessel.hex: $(TESSEL) tools/mkfs.py
	python3 tools/mkfs.py $(BUILD)/tessel.img $(TESSEL) --hex $@

$(BUILD)/tessel.txt: Makefile
	mkdir -p $(BUILD)
	printf 'LOAD 0300 /tessel.bin\n' > $@

test-tessel: $(BUILD)/tessel_tb.vvp $(BUILD)/tessel.hex $(BUILD)/tessel.txt $(BUILD)/rom.hex $(BUILD)/ym2149_boot.hex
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

# Chapter 67: the tune, linked for the RAM at $0300 like the BASIC.
$(BUILD)/sound.o: sound.s
	mkdir -p $(BUILD)
	ca65 -l $(BUILD)/sound.lst -o $@ $<

$(BUILD)/sound.bin: $(BUILD)/sound.o sound.cfg
	ld65 -C sound.cfg -o $@ $(BUILD)/sound.o

sound: $(BUILD)/sound.bin

# Chapter 67: the YM2149 example, linked at $0280 with its tune data.
$(BUILD)/ym2149.o: ym2149.s ym2149_data.bin
	mkdir -p $(BUILD)
	ca65 -l $(BUILD)/ym2149.lst -o $@ $<

$(BUILD)/ym2149.bin: $(BUILD)/ym2149.o ym2149.cfg
	ld65 -C ym2149.cfg -o $@ $(BUILD)/ym2149.o

ym2149: $(BUILD)/ym2149.bin

$(BUILD)/ym2149.hex: $(BUILD)/ym2149.bin tools/mkfs.py
	python3 tools/mkfs.py $(BUILD)/ym2149.img $(BUILD)/ym2149.bin --hex $@

$(BUILD)/ym2149.txt: Makefile
	mkdir -p $(BUILD)
	printf 'LOAD 0280 /ym2149.bin\n0280R\n' > $@

test-ym2149-card: $(BUILD)/ym2149_card_tb.vvp $(BUILD)/ym2149.hex $(BUILD)/ym2149.txt $(BUILD)/rom.hex $(BUILD)/ym2149_boot.hex
	cd $(BUILD) && vvp ym2149_card_tb.vvp

$(BUILD)/sound.hex: $(BUILD)/sound.bin tools/mkfs.py
	python3 tools/mkfs.py $(BUILD)/sound.img $(BUILD)/sound.bin --hex $@

$(BUILD)/sound.txt: Makefile
	mkdir -p $(BUILD)
	printf 'LOAD 0300 /sound.bin\n0300R\n' > $@

test-auto-tune: $(BUILD)/auto_tune_tb.vvp
	cd $(BUILD) && vvp auto_tune_tb.vvp

test-ym-boot: $(BUILD)/ym_boot_tb.vvp $(BUILD)/ym2149_boot.hex
	cd $(BUILD) && vvp ym_boot_tb.vvp

test-sound-card: $(BUILD)/sound_card_tb.vvp $(BUILD)/sound.hex $(BUILD)/sound.txt $(BUILD)/rom.hex $(BUILD)/ym2149_boot.hex
	cd $(BUILD) && vvp sound_card_tb.vvp

# The card with the programs: the BASIC, chapter 65's tessel.bin, and the
# little tune of this chapter.
FSFILES = $(BUILD)/basic.bin $(TESSEL) $(BUILD)/sound.bin $(BUILD)/ym2149.bin

$(BUILD)/fs.img: $(FSFILES) tools/mkfs.py
	python3 tools/mkfs.py $@ $(FSFILES)

$(BUILD)/fs.hex: $(BUILD)/fs.img $(FSFILES) tools/mkfs.py
	python3 tools/mkfs.py $(BUILD)/fs.img $(FSFILES) --hex $@

# Two short names: make basic, the BASIC alone; make image, the card with it,
# chapter 65's tessel.bin and this chapter's tune.
basic: $(BUILD)/basic.bin
image: $(BUILD)/fs.img

$(BUILD)/basic.txt: Makefile
	mkdir -p $(BUILD)
	printf 'LOAD 0300 /basic.bin\n0300R\nA\n\n\nPRINT 2+2\n' > $@

test-basic: $(BUILD)/basic_tb.vvp $(BUILD)/fs.hex $(BUILD)/basic.txt $(BUILD)/rom.hex $(BUILD)/ym2149_boot.hex
	cd $(BUILD) && vvp basic_tb.vvp

# The test benches that listen to a Mac need it, and the files it reads.
$(BUILD)/computer_tb.vvp $(BUILD)/board_tb.vvp $(BUILD)/tessel_tb.vvp $(BUILD)/basic_tb.vvp \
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
$(BUILD)/%.json: %.v $(BLOCKS) $(PICTURE) $(HDMI) serializer.v pll.v $(NAMES) $(SD) rom.hex palette.hex ym2149_boot.hex
	mkdir -p $(BUILD)
	yosys -q -p "read_verilog -sv $(filter %.v %.sv,$^); synth_gowin -top top -json $@"

$(BUILD)/%_pnr.json: $(BUILD)/%.json %.cst
	nextpnr-himbaechel --json $< --write $@ --device $(DEVICE) \
		--vopt family=$(FAMILY) --vopt cst=$*.cst --freq $(FREQ) --threads $(PNR_THREADS)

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

.PHONY: test test-mkfs test-tessel test-basic basic sound ym2149 image board program listing clean
.PRECIOUS: $(BUILD)/%_tb.vvp $(BUILD)/%.json $(BUILD)/%_pnr.json $(BUILD)/%.o $(BUILD)/%.bin
