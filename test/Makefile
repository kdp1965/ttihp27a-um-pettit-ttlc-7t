# Makefile
# See https://docs.cocotb.org/en/stable/quickstart.html for more info

# defaults
SIM ?= icarus
FST ?= -fst # Use more efficient FST format
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
DIRECT ?= 5
PROJECT_SOURCES = tt_um_pettit_ttlc_7t.v ttlc_sfetch.v ttlc_io_lite.v ttlc_scan1.v mc14500b.v

ifneq ($(GATES),yes)

# RTL simulation:
# the DIRECT_FLOPS=0 variant (make DIRECT=0) compiles apart
SIM_BUILD				= sim_build/rtl$(if $(filter 0,$(DIRECT)),-alias,)
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

else

# Gate level simulation:
SIM_BUILD				= sim_build/gl$(if $(filter 0,$(DIRECT)),-alias,)
COMPILE_ARGS    += -DGL_TEST
COMPILE_ARGS    += -DFUNCTIONAL
COMPILE_ARGS    += -DSIM
# Cell models: the I/O cells of the PDK in $(PDK) and the standard cell library $(SCL)
# (sg13cmos5l7t, Michael Bell's seven-track library, in the pdk/ overlay: make -C harden pdk,
# PDK_ROOT = that overlay; the PDK's own library is sg13cmos5l_stdcell)
PDK ?= ihp-sg13cmos5l
SCL ?= sg13cmos5l7t
PDK_CELL_PREFIX = $(patsubst ihp-%,%,$(PDK))
PDK_LIBS_REF = $(PDK_ROOT)/$(PDK)/libs.ref
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_io/verilog/$(PDK_CELL_PREFIX)_io.v
VERILOG_SOURCES += $(wildcard $(PDK_LIBS_REF)/$(SCL)/verilog/*_udp.v)
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(SCL)/verilog/$(SCL).v

# this gets copied in by the GDS action workflow
VERILOG_SOURCES += $(PWD)/gate_level_netlist.v

endif

# Allow sharing configuration between design and testbench via `include`:
COMPILE_ARGS 		+= -I$(SRC_DIR)
COMPILE_ARGS    += -DDIRECT_FLOPS=$(DIRECT)
export DIRECT

# Include the testbench sources:
VERILOG_SOURCES += $(PWD)/flash_model.v $(PWD)/psram_model.v $(PWD)/tb.v
TOPLEVEL = tb

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES = test

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim
