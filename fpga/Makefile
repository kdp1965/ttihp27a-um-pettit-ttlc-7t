# The player on the Tiny Tapeout FPGA breakout (iCE40UP5K, FabricFox pinout):
#   make                 build/tt_um_pettit_adpcm_player.bin  (yosys, nextpnr-ice40, icepack: OSS CAD Suite, OSS_CAD=its bin/)
#   make upload          copy it to the board's /bitstreams (mpremote, PORT=/dev/cu.usbmodem...)
# ../tools/board_flash.py writes the flash image through the board, ../tools/board_play.py
# loads the bitstream, sets the clock and lets it play (see ../README.md).
NAME = tt_um_pettit_ttlc_7t
FREQ ?= 24                     # the core latches the instruction at the falling edge: nextpnr makes 24.5-26 MHz of it; 32 fails timing
PORT ?= auto
OSS_CAD ?= $(HOME)/.cache/oss-cad/oss-cad-suite/bin
export PATH := $(OSS_CAD):$(PATH)
B = build
SRC = ../src/$(NAME).v ../src/ttlc_sfetch.v ../src/ttlc_io_lite.v ../src/ttlc_scan1.v ../src/mc14500b.v
all: $(B)/$(NAME).bin
$(B)/$(NAME).bin: tt_fpga_top.v $(SRC) tt_fpga_fabricfoxv2.pcf
	mkdir -p $(B)
	yosys -q -l $(B)/01-synth.log -DSYNTH -p 'read_verilog -sv tt_fpga_top.v $(SRC); synth_ice40 -top tt_fpga_top -json $(B)/$(NAME).json'
	nextpnr-ice40 -q -l $(B)/02-nextpnr.log --pcf-allow-unconstrained --seed 10 --freq $(FREQ) --package sg48 --up5k --asc $(B)/$(NAME).asc --pcf tt_fpga_fabricfoxv2.pcf --json $(B)/$(NAME).json
	icepack $(B)/$(NAME).asc $@
upload: $(B)/$(NAME).bin
	mpremote connect $(PORT) cp $< :/bitstreams/$(NAME).bin
clean:
	rm -rf $(B)
.PHONY: all upload clean
