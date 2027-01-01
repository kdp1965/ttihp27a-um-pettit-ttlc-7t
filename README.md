# TTLC-lite: an MC14500B controller on a 1x2 micro tile in the 7T library

[![gds](../../actions/workflows/gds.yaml/badge.svg)](../../actions/workflows/gds.yaml)
[![test](../../actions/workflows/test.yaml/badge.svg)](../../actions/workflows/test.yaml)
[![docs](../../actions/workflows/docs.yaml/badge.svg)](../../actions/workflows/docs.yaml)
[![fpga](../../actions/workflows/fpga.yaml/badge.svg)](../../actions/workflows/fpga.yaml)

This repository holds the Tiny Tapeout Logic Controller of the LISA chips
([ttsky26d-um-lisa-ttlc](https://github.com/kdp1965/ttsky26d-um-lisa-ttlc)) cut down to a
micro tile of a custom shape. The controller is the MC14500B industrial control unit, one bit
and sixteen instructions, with its program streamed from the flash of the Tiny Tapeout QSPI
Pmod one 16-bit word per instruction. Its I/O space is bit-addressed and holds 16 outputs
and 16 inputs on one 74HC595 / 74HC165 chain, 32 storage bits, six direct inputs, four direct
outputs with readback, 4096 bits more in the Pmod's first PSRAM, and a second chip select
that sends those same accesses to an external device as 2048 more inputs and outputs per
page. The core is the LISA repository's `mc14500b.v` with one fix: a `STO` or `STOC` that a
taken `SKZ` skips no longer writes.

The design is hardened for the **1x2 micro tile** of my 7T projects container
([ttihp27a-um-pettit-7t-projects](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects)),
a 1x1 Tiny Tapeout tile for ttihp27a built like the shuttle's micro tile container, whose
left column is one slot two micro tiles high and 10 um wider, with the seven bidirectional
pins the container's select leaves free brought to it. Every design on that tile is in
Michael Bell's seven-track cell library
([ihp-cmos5l-7t](https://github.com/MichaelBell/ihp-cmos5l-7t), `sg13cmos5l7t`). The
projects tile holds this controller in the 1x2 slot and the 7T ports of the
[MicroCPU](https://github.com/kdp1965/ttihp27a-um-pettit-microcpu-7t) and the
[Micro Maze](https://github.com/kdp1965/ttihp27a-um-pettit-micro-maze-7t) in its two micro
slots. Nothing here is submitted on its own.

The datasheet, `docs/info.md`, describes the instruction word, the fetch, the I/O map, the
chain scan, the PSRAM and page bits, the pins and how to test the design. `HARDEN.md` is the
log of every harden run.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/block_diagram_dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/block_diagram.png">
  <img alt="TTLC-lite block diagram" src="docs/block_diagram.png" width="780">
</picture>

## What the design does

- A program is a sequence of 16-bit words in the flash, one MC14500B instruction each, which
  `tools/ttlc_asm.py` assembles from text. The fetch reads them with Fast Read Quad Output,
  one word in flight, the serial clock stopped while the core holds.
- An address with bit 7 set names one of 2048 PSRAM bits. The fetch reads it with Fast Read
  0x0B before the instruction issues, or writes it with Write 0x02 after a store executes,
  in plain SPI with the PSRAM's select low, and then restarts the flash at the program
  counter.
- The page bit `PG` (0x50) is address bit 11 of those accesses, a second page of 2048 bits.
  The page bit `XIO` (0x51) sends them out with the select on the external I/O pin instead,
  for an FPGA or a PIO to decode as 2048 inputs and outputs of its own.
- A `NOPO` scans the chain, 16 bits out to the 74HC595s and 16 bits in from the 74HC165s. A
  `NOPF` starts the program over, a `JMP` calls and a `RTN` returns.
- The run input starts and holds the core. In reset every flash pin is an input and both
  chip selects are high, so the host programs the flash then.

| Pin | Function | Notes |
| :------------------------------- | :------------------------------------------------ | :---------------------------------------------------------- |
| `ui[0]` | chain data in | From the 74HC165s |
| `ui[6:1]` | direct inputs | The map's `P1` to `P6` |
| `ui[7]` | run | |
| `uo[2:0]` | chain data out, shift clock, latch | To the 74HC595s |
| `uo[6:3]` | direct outputs `D0` to `D3` | Their own flops, read back at 0x60 to 0x63 |
| `uo[7]` | the external I/O device's chip select | The bits `X0` to `X2047` while `XIO` is set |
| `uio[0]` CS, `uio[1]` SD0, `uio[2]` SD1, `uio[3]` SCK, `uio[4]` SD2, `uio[5]` SD3 | the QSPI flash | SD0, SD1 and SCK are the PSRAM's and the external device's SI, SO and SCK too |
| `uio[6]` | the Pmod's first PSRAM's chip select | The 4096 bits `M0` to `M2047` on two pages |

The two blocks with state of their own, the streaming fetch and the I/O block:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/fetch_diagram_dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/fetch_diagram.png">
  <img alt="The streaming fetch" src="docs/fetch_diagram.png" width="820">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/io_diagram_dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/io_diagram.png">
  <img alt="The I/O block" src="docs/io_diagram.png" width="780">
</picture>

## Hardening

The tile's floorplan template, `harden/def_template_tall.py`, and the LibreLane
configuration, `harden/configure.py`, are the container's. The recipe is `src/config.json`
with the ABC area script `src/abc_area.abc`, and `harden/*.json` are the overlays of the
trials in HARDEN.md. The steps:

1. Running `make -C harden pdk` overlays the 7T library of `lib/` on the PDK.
2. Running `make -C harden harden TAG=<tag> [OVERLAY=<file>]` hardens the design on the tile.
3. The target `make -C harden check RUN=runs/<tag>` is the container's gate on the result: the pins and
   the power straps where its slot expects them, and no Metal4 in the container's stripe
   lanes.
4. Running `make -C harden gl RUN=runs/<tag>` puts the gate-level bench on the run's netlist.
5. Running `make -C harden promote RUN=runs/<tag>` publishes the views in `local_build/`, which
   the container copies into its `macros/`.

The `gds` workflow hardens the same way on a GitHub runner. The published run is l12:

| Measure | Value | Notes |
| :--------------------- | :----------------------- | :------------------------------------------------------------ |
| Cells synthesized | 9503 um2 | |
| Cells after layout | 10789 um2, 83.4% of the core | The core is 12934 um2, 47 seven-track rows of 195 sites |
| Flip-flops | 169 | |
| Router | 7 iterations | Metal4 open outside the container's three stripe lanes |
| Hold slack | +0.123 ns | Fast corner |
| Setup slack | +3.14 ns at 20 ns | Slow corner |

On the earlier 138.18 um tile without Metal4, the five-flop design without the PSRAM bits
sat at the routability limit (HARDEN.md, l4 to l8). The picture `docs/layout.png` is l12:

![The TTLC-lite on the 1x2 tile](docs/layout.png)

## The bench

The cocotb bench in `test/` runs the design on Icarus with a flash model on its QSPI pins
holding the assembled test program, a PSRAM model on the PSRAM's select and a second
instance of it on the external select, and the chain modelled as two 74HC595 and two
74HC165. It drives patterns on the chain's inputs and the direct pins and checks:

- the outputs against the test program's truth table after every scan, through every
  instruction class, a subroutine, a skipped and a taken jump;
- the PSRAM bits, written, read back, and left alone by a disabled and a skipped store, and
  both models' bytes against what the program wrote;
- the second page, the external bits and the page bits read back;
- the run pin, and the flash, PSRAM and external transaction counts.

The command `make` runs the RTL. The variable `DIRECT=0` builds the variant whose direct
outputs are storage bits, with `io_test_alias.asm`, and `DIRECT=8` the one with eight direct
flops. The command `make -C harden gl RUN=runs/<tag>` runs the hardened netlist with the 7T
library's models, every flop given a random power-up value first (`GL_INIT_SEED`, the
`init_flops` coroutine in `test.py`), because a synchronous reset that ABC folds into a flop's
own cone never clears a simulated X; this design's fetch counter was the case that showed it.
The script `test/census.py` lists the nets still X after reset.

## On the FPGA breakout

1. Running `make -C fpga` builds the bitstream for the demo board's iCE40UP5K breakout with
   the OSS CAD Suite, at 24 MHz. The core latches its instruction on the falling clock edge, so
   nextpnr makes 24.5 to 26 MHz of it.
2. Running `make -C fpga upload` copies the bitstream to the board's `/bitstreams`.
3. The command `python3 tools/ttlc_asm.py test/io_test.asm -o io_test.bin` assembles the test
   program, and `python3 tools/board_flash.py io_test.bin` programs it into the Pmod's flash through
   the board, with the design in reset and its flash pins inputs.
4. The command `python3 tools/board_ttlc.py --clock 24e6` emulates the chain with two PIO state machines
   of the board's RP2, runs the program and checks the truth table on every pattern, the run
   pin included.

The result is PASS at 16 and 24 MHz with the Pmod's first PSRAM holding the bits: 200 passes
of the 100-word program in 36.5 ms at 24 MHz, each pass with three to five flash reads,
eighteen PSRAM and external accesses and one scan. The script `tools/board_psram.py` checks
that PSRAM from the board itself through the `PSRAM_HOST=1` bitstream.

**NOTE:** The wrapper drives the second PSRAM's select from the external I/O select, so that
PSRAM is the external device of the breakout test. Left unconnected, the pin came out an
output low and selected that PSRAM throughout. A logic-analyzer lead on the flash's chip
select breaks the flash's quad stream; probe the other pins (HARDEN.md, l11).

## Repository layout

| Path | Contents |
| :------------- | :-------------------------------------------------------------------------------------------------- |
| `src/` | The RTL (`tt_um_pettit_ttlc_7t.v` the top, `ttlc_sfetch.v` the fetch, `ttlc_io_lite.v` the I/O space, `ttlc_scan1.v` the chain scan, `mc14500b.v` the core), the LibreLane configuration, the ABC script and the SDC |
| `docs/` | The datasheet `info.md` and the layout picture |
| `test/` | The bench: `tb.v`, `test.py`, the flash and PSRAM models, the test programs `io_test.asm` and `io_test_alias.asm`, and `census.py` |
| `tools/` | The assembler `ttlc_asm.py`, the board tools `board_flash.py`, `board_ttlc.py` and `board_psram.py`, `tt_tall_tile.py` (which teaches the shuttle's tools the tall tile's size for the docs and the preview render) and `pdk_overlay.py` |
| `fpga/` | The breakout build: the wrapper, the pin file and the Makefile |
| `harden/` | The template, the configure script, the Makefile and the overlays; `runs/` and the logs are gitignored |
| `local_build/` | The published run: `gds/`, `lef/`, `nl/` and `pnl/` |
| `lib/` | The sg13cmos5l7t library as its Build SCL workflow published it |
