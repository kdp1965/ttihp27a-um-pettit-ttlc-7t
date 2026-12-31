# TTLC-lite: an MC14500B controller on a 1x2 micro tile in the 7T library

[![gds](../../actions/workflows/gds.yaml/badge.svg)](../../actions/workflows/gds.yaml)
[![test](../../actions/workflows/test.yaml/badge.svg)](../../actions/workflows/test.yaml)
[![docs](../../actions/workflows/docs.yaml/badge.svg)](../../actions/workflows/docs.yaml)
[![fpga](../../actions/workflows/fpga.yaml/badge.svg)](../../actions/workflows/fpga.yaml)

This is the Tiny Tapeout Logic Controller from the LISA chips
([ttsky26d-um-lisa-ttlc](https://github.com/kdp1965/ttsky26d-um-lisa-ttlc)) cut down to a
micro tile of a custom shape.  It uses the MC14500B industrial control unit (one bit, sixteen
instructions, the LISA repository's `mc14500b.v` with one fix: `WRITE` followed by `SKZ` no longer
writes), with the program streamed from the flash of the Tiny Tapeout QSPI Pmod one 16-bit word
per instruction, a bit-addressed I/O space of 16 outputs and 16 inputs on one 74HC595 /
74HC165 chain, 32 storage bits, six direct inputs, four direct outputs with readback, 4096
bits more in the Pmod's first PSRAM (a byte each, read and written by the fetch over the
same pins, the program stream restarted after), a second chip select that sends those same
accesses to an external device as 2048 inputs and outputs more, and a one-deep subroutine
stack.

The tile is the **1x2 micro tile** of my 7T project container
([ttihp27a-um-pettit-7t-projects](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects),
a 1x1 Tiny Tapeout tile for ttihp27a built like the shuttle's micro tile container, whose left
column is one slot two micro tiles high and 10 um wider, with the seven uio pins the container's
select leaves free brought to it), hardened in Michael Bell's seven-track cell library
([ihp-cmos5l-7t](https://github.com/MichaelBell/ihp-cmos5l-7t), `sg13cmos5l7t`). The second
7T projects tile holds this controller in the 1x2 slot and the MicroCPU's 7T port
([ttihp27a-um-pettit-microcpu-7t](https://github.com/kdp1965/ttihp27a-um-pettit-microcpu-7t))
in a micro slot, with a third 7T experiment to come.

`docs/info.md` is the datasheet: the instruction word, the fetch, the I/O map, the chain
scan, the pins, how to test it. In short: a program is 16-bit words `{hi[3:0],
address[7:0], opcode[3:0]}`, one MC14500B instruction each, in the flash (`tools/ttlc_asm.py`
assembles it); the fetch reads them with Fast Read Quad Output as the player of the same tile
reads its audio, one word in flight, the clock stopped while the core holds; an address with
bit 7 set is one of the 2048 PSRAM bits `{hi, address[6:0]}`, which the fetch reads (Fast
Read 0x0B, before the instruction issues) or writes (0x02, after a store executes) in plain
SPI with the PSRAM's select on `uio[6]` low, then restarts the flash at the PC; the page bit
`PG` (0x50) is address bit 11 of those accesses, a second page of 2048, and `XIO` (0x51)
sends them out with the select on `uo[7]` low instead, for an external device (an FPGA, a
PIO) to decode as 2048 inputs and outputs of its own; `NOPO` scans
the chain (16 bits out to the 74HC595s, 16 bits in from the 74HC165s), `NOPF` starts the
program over, `JMP` calls and `RTN` returns; `ui[7]` runs it; in reset every flash pin is an
input and the PSRAM's select is high, so the host programs the flash then.

| | |
|---|---|
| `ui[0]` | chain data in (from the 74HC165s) |
| `ui[6:1]` | direct inputs (the map's P1-P6) |
| `ui[7]` | run |
| `uo[0]`, `uo[1]`, `uo[2]` | chain data out (to the 74HC595s), shift clock, latch |
| `uo[6:3]` | direct outputs D0-D3 (their own flops, read back at 0x60-0x63) |
| `uo[7]` | the external I/O device's chip select (the bits X0-X2047 while `XIO` is set) |
| `uio[0]` CS, `uio[1]` SD0, `uio[2]` SD1, `uio[3]` SCK, `uio[4]` SD2, `uio[5]` SD3 | the QSPI flash (SD0, SD1 and SCK the PSRAM's and the external device's SI, SO and SCK too) |
| `uio[6]` | the Pmod's first PSRAM's chip select (the 4096 bits M0-M2047 on two pages) |

## Hardening

`make -C harden harden TAG=` hardens it on the tile (the tile's floorplan template,
`harden/def_template_tall.py`, and the LibreLane configuration, `harden/configure.py`, are the
container's, with the 7T library of `lib/` overlaid on the PDK by `make -C harden pdk`; the
recipe is `src/config.json` with Ken's ABC area script `src/abc_area.abc`; `harden/*.json`
are the overlays of the trials in HARDEN.md), `make -C harden check RUN=` is the container's
gate on the result (pins and power straps where its slot expects them), `make -C harden gl
RUN=` the gate-level bench on the run's netlist, and `make -C harden promote RUN=` publishes
the views in `local_build/`, which the container copies into its `macros/`. The `gds` workflow
hardens the same way on a GitHub runner. The design is 9370 um2 of cells synthesized and
82.7% of the tile's 12934 um2 core after layout (l11, `local_build/`: clean in 6 router
iterations with Metal4 and the 141.12 um tile of branch `tall-v2`; on the 138.18 um tile
without Metal4 the five-flop design without the PSRAM bits sat at the routability limit,
HARDEN.md l4-l8). `docs/layout.png` is l11:

![The TTLC-lite on the 1x2 tile](docs/layout.png)

## The bench

`test/`: cocotb on Icarus, the design with a flash model on its QSPI pins (`flash_model.v`,
with a check of the CS-to-SCK setup the first FPGA run taught) holding `io_test.asm`
assembled and a PSRAM model (`psram_model.v`: 0x02 and 0x0B in SPI mode, the tCEM check) on
`uio[6]` and a second instance of it on `uo[7]` as the external device, the chain modelled
as two 74HC595 and two 74HC165, patterns on the chain's inputs and the direct pins, the
outputs checked after every scan: every instruction class, a subroutine, a skipped and a
taken jump, the PSRAM bits (written, read back, left alone by a disabled and a skipped store;
the models' bytes checked too), the second page, the external bits, the page bits read back,
the run pin, the flash, PSRAM and external transactions. `make` runs the RTL (`DIRECT=0` the variant whose direct outputs are
storage bits, `io_test_alias.asm`; `DIRECT=8` l10's eight direct flops);
`make -C harden gl RUN=runs/<tag>` the hardened netlist with the 7T library's models, every
flop given a random power-up value first (`GL_INIT_SEED`, `init_flops` in `test.py`: a
synchronous reset that ABC folds into a flop's own cone never clears a simulated X, and
this design's fetch counter was the case that showed it; `census.py` lists the nets still X
after reset).

## On the FPGA breakout

`make -C fpga` builds the bitstream for the demo board's iCE40UP5K breakout with the OSS CAD
Suite (24 MHz: the core latches its instruction on the falling clock edge, so nextpnr makes
24.5-26 MHz of it), `make -C fpga upload` copies it to the board's `/bitstreams`;
`python3 tools/ttlc_asm.py test/io_test.asm -o io_test.bin` assembles the test program and
`python3 tools/board_flash.py io_test.bin` programs it into the Pmod's flash through the
board (the design in reset, its uio pins inputs); `python3 tools/board_ttlc.py --clock 24e6`
emulates the chain with two PIO state machines of the board's RP2, runs the program and
checks `io_test.asm`'s truth table on every pattern, the run pin included: PASS at 16 and
24 MHz with the Pmod's first PSRAM holding the bits, 200 passes of the 70-word program in
25.7 ms at 24 MHz (three flash transactions, twelve PSRAM accesses and one scan a pass).
`python3 tools/board_psram.py` checks that PSRAM from the board itself through the
`PSRAM_HOST=1` bitstream. The wrapper drives uio[7], the second PSRAM's select, from
`uo[7]`, so that PSRAM is the external I/O device of the breakout test (left unconnected
the pin came out an output low and selected that PSRAM throughout), and a logic-analyzer
lead on uio[0] breaks the flash's quad stream: probe the other pins (HARDEN.md, l11).
