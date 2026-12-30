# Harden tt_um_pettit_ttlc_7t, the TTLC-lite (an MC14500B PLC from the QSPI Pmod's flash), on the 1x2 micro tile of the 7T projects container
# (ttihp27a-um-pettit-7t-projects: 96.48 x 138.18 um, 46 seven-track rows of 195 sites, the six
# uio pins on its top edge; harden/def_template_tall.py and configure.py here are that tile's,
# the same files as the container's tall/harden) on IHP sg13cmos5l with Michael Bell's
# seven-track standard cell library (sg13cmos5l7t, ../lib) in place of the PDK's cells, on
# this machine with LibreLane.
#
#   make pdk                    ../pdk: the ciel PDK by symlinks + the 7T library from ../lib (tools/pdk_overlay.py)
#   make harden TAG=t1 [OVERLAY=trial.json] [TO=OpenROAD.GlobalRouting]    (log: harden-<TAG>.log here)
#   make synth  TAG=s1          synthesis only: runs/s1/*-yosys-synthesis/reports/stat.rpt
#   make status RUN=runs/t1 ; make clean
#   make check RUN=runs/t1      the container's check of the run: pins and power straps where its 1x2 slot
#                               expects them (CONTAINER= the container's repository, a sibling directory)
#   make gl RUN=runs/t1         the gate-level bench (../test) on the run's netlist, with the library's models
#                               (GL_INIT_SEED=N picks the flops' power-up values, test/)
#   make promote RUN=runs/t1    ../local_build/{gds,lef,nl,pnl}: the views the container takes into its macros/
#
# LibreLane and the tools come from the dev shell of a LibreLane checkout (LIBRELANE,
# 3.1.0rc1, the version the library was verified against).  The PDK is the one ciel
# installed under PDK_ROOT, read through the overlay with --manual-pdk: LibreLane would
# otherwise fetch the PDK itself and know only its own libraries.  The gds workflow runs
# the same targets on a GitHub runner, in the shell of ../flake.nix (the same LibreLane,
# from the FOSSi cache).  Results: runs/<tag>/final/.
LIBRELANE ?= $(HOME)/projects/tiny_tapeout/librelane-3.1.0rc1
export PDK_ROOT ?= $(HOME)/projects/fossi
PDK = ihp-sg13cmos5l
SCL = sg13cmos5l7t
OVERLAY_PDK = $(abspath ../pdk)
DESIGN ?= ..
TOP = $(shell sed -n 's/^ *top_module: *"\{0,1\}\([^"]*\)"\{0,1\}.*/\1/p' $(DESIGN)/info.yaml)
PYTHON ?= python3
TAG ?= $(shell date +%Y%m%d-%H%M%S)
TO ?=
OVERLAY ?=
CONF = --design=$(abspath $(DESIGN)) $(if $(OVERLAY),--overlay=$(OVERLAY),)
FLOW = librelane --manual-pdk --pdk-root $(OVERLAY_PDK) --pdk $(PDK) --scl $(SCL) --hide-progress-bar --run-tag $(TAG)

ifeq ($(IN_NIX_SHELL),)
NIX_RUN = nix-shell $(LIBRELANE)/shell.nix --run
else
NIX_RUN = sh -c
endif

# The overlay the flows read; built when missing (make pdk rebuilds it after a change in ../lib)
OVERLAY_OK = $(OVERLAY_PDK)/$(PDK)/libs.tech/librelane/$(SCL)/config.tcl

pdk:
	$(PYTHON) ../tools/pdk_overlay.py --pdk-root $(PDK_ROOT)

$(OVERLAY_OK):
	$(MAKE) pdk

harden: $(OVERLAY_OK)
	$(NIX_RUN) "python3 configure.py $(CONF) && $(FLOW) $(if $(TO),--to $(TO),) config_merged.json" 2>&1 | tee harden-$(TAG).log

synth: $(OVERLAY_OK)
	$(NIX_RUN) "python3 configure.py $(CONF) && $(FLOW) --to Yosys.Synthesis config_merged.json" 2>&1 | tee harden-$(TAG).log

RUN ?=
status:
	python3 status.py $(RUN)

clean:
	rm -rf runs config_merged.json tt_block_tall_pgvdd_7t.def chk

.PHONY: pdk harden synth status clean

# The gate-level bench (../test, cocotb from COCOTB) on a run's netlist with the
# library's Verilog models (the overlay's PDK_ROOT)
COCOTB ?= $(HOME)/venvs/cocotb/bin
# (a run hardened under the module's old name, before 2026-12-30: the netlist's module is renamed TOP)
gl:
	@test -n "$(wildcard $(RUN)/final/nl/*.nl.v)" || (echo "no final netlist in '$(RUN)'"; exit 1)
	sed 's/^module  *[A-Za-z_][A-Za-z0-9_]*/module $(TOP)/' $(wildcard $(RUN)/final/nl/*.nl.v) > $(DESIGN)/test/gate_level_netlist.v
	cd $(DESIGN)/test && PATH=$(COCOTB):$$PATH PDK_ROOT=$(OVERLAY_PDK) PDK=$(PDK) SCL=$(SCL) GATES=yes $(MAKE) -B

# The container's check of a run: the pins and the power straps where its harden/tall_container.py
# expects them (the way the shuttle's check_micro_tile checks a micro tile); in the nix
# shell like the precheck, whose git the tools' gitpython needs
TT_VENV ?= $(HOME)/projects/tiny_tapeout/ttihp27a/ttihp27a-um-pettit-flying-prisms/.venv-tt
CONTAINER ?= $(abspath ../../ttihp27a-um-pettit-7t-projects)
TT_PDK_ROOT = $(or $(shell ls -d $(PDK_ROOT)/ciel/ihp-sg13/versions/*/ 2>/dev/null | head -1),$(PDK_ROOT))
TT_ENV = export PDK_ROOT=$(TT_PDK_ROOT) PDK=$(PDK) PATH=\$$PATH:$(TT_VENV)/bin;
RUN_TOP = $(basename $(notdir $(wildcard $(RUN)/final/gds/*.gds)))
check:
	rm -rf chk && mkdir chk && cp $(RUN)/final/gds/*.gds $(RUN)/final/lef/*.lef chk/
	$(NIX_RUN) "$(TT_ENV) $(TT_VENV)/bin/python $(CONTAINER)/harden/tall_container.py check-tall chk $(RUN_TOP)" 2>&1 | tee check-$(notdir $(RUN)).log

.PHONY: gl check

# The views the container takes (its macros/, SOURCES.md) and the gds workflow publishes
promote:
	@test -f $(RUN)/final/gds/$(TOP).gds || (echo "no final GDS in '$(RUN)'"; exit 1)
	mkdir -p ../local_build/gds ../local_build/lef ../local_build/nl ../local_build/pnl
	cp $(RUN)/final/gds/$(TOP).gds ../local_build/gds/ && cp $(RUN)/final/lef/$(TOP).lef ../local_build/lef/
	cp $(RUN)/final/nl/$(TOP).nl.v ../local_build/nl/ && cp $(RUN)/final/pnl/$(TOP).pnl.v ../local_build/pnl/
	echo "$(notdir $(RUN)) $(shell date +%Y-%m-%d) $(shell git rev-parse --short HEAD)" > ../local_build/RUN

.PHONY: promote
