# Hardening the TTLC-lite on the 1x2 micro tile

The log of `tt_um_pettit_ttlc_7t`, the TTLC-lite, on the 1x2 tile of the 7T projects container
([ttihp27a-um-pettit-7t-projects](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects)),
continued from that repository's HARDEN.md: the design was sized, written, hardened and
tested there as `ttlc/` (the module `tt_um_pettit_ttlc_lite`) on the night of 2026-12-29/30
and got this repository and its name on 2026-12-30, with its git history. The section below is
that log's, verbatim, so its paths and commands are the container's at the time: `ttlc/src`
is `src/` here, `tall/harden/runs/lN` is `harden/runs/lN` (the run directories and their logs
moved here on 2026-12-30, gitignored; their views carry the old module name, which `make -C
harden gl RUN=runs/lN` renames for the bench), `make -C tall/harden harden DESIGN=../../ttlc
TAG=` is `make -C harden harden TAG=`, `tall/harden/*.json` are `harden/*.json`, and the module
goes by its old name. The tile's geometry, its first design, the player (the other 1x2
design, [ttihp27a-um-pettit-adpcm-player-7t](https://github.com/kdp1965/ttihp27a-um-pettit-adpcm-player-7t))
and the container's own runs are in their own logs. The recipe is `src/config.json` (the
player's: `PL_TARGET_DENSITY_PCT` 80, the ABC area script, the hold margins 0.04 / 0.03, a
one-cluster clock tree, no NDR on the clock) and the tile's `harden/configure.py`.

**l7 is the reference run** (77.9% of the core, clean in 38 router iterations, no slew
violation, hold +0.108 ns, setup +4.16 ns at 20 ns, check OK, gate level 3/3 from two
power-up states); l6 and l4's resume closed the same design too, so for this design the
recipe should carry `DRT_OPT_ITERS` 120 (`harden/drt120.json`) and may carry Metal2's
global-routing reserve at 0.3 (`harden/grt_m2_30.json`). The rename changes the cell's name in
every view, so the first run in this repository re-hardens l7's recipe under
`tt_um_pettit_ttlc_7t` for the container's `macros/`; it continues the numbering below as l8.

## Sizing a TTLC for the 1x2 tile (2026-12-29 night, Ken's idea)

Ken: keep the Micro ADPCM in its slot and put "a version of TTLC from my LISA project" (the
MC14500B-based PLC of ttsky26d-um-lisa-ttlc) on the tall tile, with "a simplified QSPI
interface for opcode fetch and a small internal storage". Measured by Yosys with the 7T
library (plain `synth` + `abc -liberty`, which puts the player at 8531 um2 against the
recipe's 8066: these numbers run about 6% heavy), module by module from the LISA repo's
`src/` and from sizing models in the scratchpad (`ttlc_io_small2.v`: a compact bit-addressed
I/O space; `shift_reg_io_1lane.v`: the chain scanner cut to one 74HC595/165 pair):

| block | 7T cells | flops |
|---|---|---|
| `mc14500b` (the ICU core) | 782 um2 | 14 |
| `ttlc_fetch` as is, the WS2812 DMA tied off (two 48-bit groups, 4-entry stack) | 11081 | 198 |
| `ttlc_io` as is (128 storage bits, the LISA byte view, the PLC bits) | 16346 | 176 |
| `ttlc_io` with 32 storage bits, no LISA view, no PLC bits, the 256-entry map kept | 5672 | 80 |
| a compact map: 16 outputs, 16 inputs, 32 storage bits, 8 direct inputs, RR, 0, 1 | 3312 | 48 |
| the same with 48 outputs and 48 inputs | 5875 | 80 |
| `shift_reg_io` as is (three lanes, 48 + 48) | 3453 | 64 |
| `shift_reg_io` one lane (16 + 16) | 1840 | 32 |
| `lisa_plc` (six timers, four counters) / `lisa_hsc` | 31032 / 5213 | |
| the player's streamer side for comparison (the player less `uadpcm_dec`) | 5800 | 100 |

Ken (the same night): "ICU, streaming fetch plus about 16 in/out and possibly 32 storage
is what I was thinking. Write the sizing RTL for the streaming fetch and synth it." So
`ttlc/sizing/` holds it (NOT tested, written to be synthesized; `synth.sh` runs the Yosys
sizing in the nix shell): `ttlc_sfetch.v`, a streaming fetch - Fast Read Quad Output 0x6B as
the player's, 16-bit words one instruction each ({spare, address[7:0], opcode[3:0]}, a jmp's
target in the word after it), the PC the word address, SCK running only while a word is
being assembled (the clock stops with CS low while the core holds), CS raised and the
command re-issued at a jump, a return or nopf, ttlc_fetch's ISSUE / EXEC contract with the
core, a skipped jmp's target word consumed by the fetch; `ttlc_io_lite.v` (the compact map:
outputs 0x00-0x0F, inputs 0x10-0x1F, 32 storage bits 0x20-0x3F, the 8 direct inputs, RR, 0,
1); `ttlc_scan1.v` (shift_reg_io cut to one lane); `tt_um_pettit_ttlc_lite.v` (the top: the
flash on uio[5:0] as the player's, the chain on uo[2:0] / ui[0], ui[7] run, five storage
bits on uo[7:3]). The first fetch came out at 5227 um2 with 94 flops: a separate restart-PC
register and an inst register copying the word were waste (the word stands still while the
core holds it) - trimmed to:

| sizing RTL | 7T cells | flops |
|---|---|---|
| `ttlc_sfetch`, 2-deep stack, 14-bit PC | 4287 um2 | 70 |
| ... 1-deep stack | 3741 | 56 |
| ... 12-bit PC (4K instructions), 2-deep | 4044 | 64 |
| ... 1-deep, 12-bit | 3432 | 52 |
| ... 4-deep, 14-bit (the LISA TTLC's depth) | 5703 | 98 |
| `tt_um_pettit_ttlc_lite` whole (2-deep, 14-bit; ICU, fetch, 16 + 16 + 32, one chain) | 9950 | 164 |

So the TTLC-lite is 9950 um2 by this synthesis, about 9400 with the tall tile's recipe
(the ABC script's 6%): 74% of the 12658 um2 core, p10's utilization to the point, the
regime that routed in 7 iterations; a 1-deep stack makes it 70%. Three chains (48 + 48)
would add 3600 (the scanner's two lanes and the wider map): 104%, out; so are the
two-group fetch (11081 alone) and the timers and counters. The RTL was sizing-grade when
these numbers were taken; the bench, the assembler and the FPGA test below came after.

### The TTLC-lite hardened: l1, l2 (2026-12-29/30 night)

`ttlc/` is a design directory (info.yaml, src/config.json = the player's recipe, the
sizing RTL as the design: `tt_um_pettit_ttlc_lite.v`, `ttlc_sfetch.v`, `ttlc_io_lite.v`,
`ttlc_scan1.v`, the LISA repo's `mc14500b.v` unmodified). Two attempts failed before
the flow ran: the one-lane scanner kept its 3-bit data ports (Yosys: undriven wires), and
the top had `ena` and `uio[7:6]`, which the tall tile's template does not know ("not found
in template layout"): the tall tile's port list is `ui_in, uo_out, uio_in[5:0],
uio_out[5:0], uio_oe[5:0], clk, rst_n`.

| run | RTL | synthesis | after CTS | GRT Metal2 | router |
|---|---|---|---|---|---|
| l1 | 2-deep stack, uo[7:3] = sto[4:0] | 8871 um2 | 10084 um2 = 79.7% | 96.0%, 75 overflow | nothing in 28 min: killed |
| l2 | 1-deep stack, five output flops with readback at 0x60-0x64, the fetch's word and stack without reset | 8505 | 9706 = 76.7% | 96.4%, 108 overflow | nothing in 50+ min |

The same picture as the player's p6/p7: Metal2 (the tile's only vertical layer) at 96%
after global routing and the detailed router producing no iteration at all (an empty log,
one core at 99%). The player routed at 82-85% Metal2 with 74-75% of the core placed; the
TTLC-lite asks 96% at 77%: it wires more per cell. The likely reasons are the bit-addressed
I/O map (seven address bits fanning out to some 50 write enables and a 90-leg read mux),
the two 16-bit buses between the map and the scanner, and the tall tile's shape (pins on
the top and the right, rows 195 sites wide). Ken's instruction for the night: if l2 has
not converged by 02:00, kill it, drop the five output flops (back to uo[7:3] = sto[4:0]),
harden that.

**l2 converged** (01:21): the empty log was OpenROAD's block-buffered output, not a
stalled router; the trail came out whole when the step ended: 1352 2411 2329 1431 1255
1158 994 943 910 709 585 544 436 407 369 307 283 803 350 229 193 141 105 105 95 221 191
130 88 86 86 83 72 176 131 99 65 65 58 56 56 56 56 19 19 15 15 8 8 8 8 8 8 2 1 1 0, 57
iterations in an hour (p10's took 7). Clean: route/magic/LVS/antenna 0, hold +0.114,
setup +4.13 at 20 ns, 18 slew pins at the slow corner (worst 0.89 ns on a 0.8 limit),
check-tall OK; 9706 um2 = 76.7%, wire 26293 um (p10: 20218 at 74.6%: the TTLC wires 30%
more per cell). l1 was most likely converging too when it was killed at 28 minutes.

| run | RTL | synth | placed | GRT Metal2 / overflow | router | wire | slews | result |
|---|---|---|---|---|---|---|---|---|
| l1 | 2-deep, aliases | 8871 | 79.7% | 96.0% / 75 | killed at 28 min (buffered log) | | | |
| l2 | 1-deep, five flops 0x60 | 8505 | 76.7% | 96.4% / 108 | 57 iterations | 26293 | 18 slow | CLEAN, check OK |
| l3 | 1-deep, aliases, CS fix | 8263 | 75.3% | 87.4% / 8 | 15 iterations | 22713 | 0 | CLEAN, check OK |
| s16 | l3 with STORAGE=16, to GRT | 7557 | 71.6% | 80.4% / 0 | | | | a sizing draw |
| l4 | l2 + the CS fix (= the design) | 8639 | 77.7% | 76.1% total / 64 | 64 iterations, 6 left | 25328 | 0 | FAILED: 6 route DRC, 10 LVS |
| l4 resumed | the same placement, `DRT_OPT_ITERS` 120 | 8639 | 77.7% | same | 4 -> 0 at the end (~108 in all) | 25434 | 0 | CLEAN, check OK, GL 3/3 |
| l5 | l4 at density 81 | 8639 | 82.6% (GPL) | 76.1% / 64 | killed: the placement identical to l4's | | | the density lever is dead here |
| l6 | l4 with Metal2's GRT adjustment 0.4 -> 0.3 | 8639 | 77.8% | 69.8% total / 0 (Metal2 84.9% of a 19% larger capacity) | 54 iterations | 25948 | 0 | CLEAN, check OK, GL 3/3 |
| l7 | l4 at density 86 (above the placer's own figure) | 8639 | 77.9% | 96.2% / 54 | 38 iterations | 25902 | 0 | CLEAN, check OK, GL 3/3 |

l3 (started 01:12, before 02:00, since it did not touch l2) is the fallback Ken asked
for plus the CS fix below: it routed in 15 iterations with no slew violation, hold
+0.114, setup +4.35. The five output flops cost 9 percentage points of Metal2 at global
routing and 40 router iterations; the 16-storage draw shows the map's size is the other
lever (80% Metal2, the player's regime). The design stays the five-flop one (Ken's
choice, l2's route proves it closes); `DIRECT_FLOPS=0` and `STORAGE=16` remain as
parameters for sizing (SYNTH_PARAMETERS in an overlay, `make DIRECT=0` in the bench).

**l4 did not close** (03:01): the same logic as l2 plus the CS gate, a different
placement (ABC's &deepsyn gave 8639 um2 against l2's 8505; the placer 82.6% against
81.6%), the router 1262 1874 2149 1164 923 779 703 682 477 469 392 284 251 251 251 171
160 407 204 159 126 111 100 100 79 165 88 88 43 43 43 43 24 (x10) 23 23 23 17 13 (x6)
9 (x6) 6 6 6 and out of iterations at 64 (the late ones 12 minutes each): 6 routing
DRC errors, 10 LVS errors, the flow quit; hold +0.120, setup +4.19, no slew violation
otherwise. l2's draw closed at 57 with the same kind of tail (8 8 8 8 8 8 2 1 1 0): the
five-flop design sits at the routability limit of this tile, where the placement draw
decides. l5 = l4 with `PL_TARGET_DENSITY_PCT` 81 (p11's overlay), the skill's
"another draw", launched 03:05. The six left are three pairs of Metal2 shorts in the
upper right of the core (x 69.6 and 73.5 at y 86, x 79.2 at y 74.7; an output_pins bit,
a clock-tree leaf and two logic nets), the quarter where the tile's 18 pins enter.
In parallel, l4's routing was resumed on its own pre-routing state with
`DRT_OPT_ITERS` 120 (`tall/harden/drt120.json`; `librelane --run-tag l4 --from
OpenROAD.DetailedRouting`, log `harden-l4-resume.log`): the router restarts from
iteration 0 with the same placement, so its first 64 iterations repeat l4's and the
question is whether 56 more close the last six.

l5 was no draw at all: with the placer's own figure (GPL "Utilization" 82.6%) above the
target, 80 and 81 give the same placement to the last digit (synthesis, placement and
global routing identical to l4's), the lesson of the full tile's forty runs repeated;
killed at its router. The levers that do change something on the same netlist: Metal2's
global-routing reserve (`GRT_LAYER_ADJUSTMENTS` has Metal2 at 0.4, the rest 0.3: l6 puts
it at 0.3, `grt_m2_30.json`: the global router may use 17% more Metal2 and lay the guides
differently) and a density target above the placer's figure (l7, 86, `density86.json`:
the placer then has a real target and clusters more).

**l7 is the design's clean run** (03:31): the five output flops with readback, the 1-deep
stack, the CS clock, on a placement the density-86 target changed for real (Metal2 96% and
54 overflow at global routing, worse than l4's on paper); the router 1296 2194 2064 1211
964 778 659 534 497 432 320 228 166 119 86 85 35 35 30 30 23 23 7 7 5 (x8) 4 4 4 4 4 0 in
38 iterations; route/magic/LVS/antenna 0, no slew violation at any corner, hold +0.108,
setup +4.16 at 20 ns, 9856 um2 = 77.9%, wire 25902 um; check-tall OK; the gate-level
bench 3/3 from two power-up states (`make gl RUN=runs/l7 DESIGN=../../ttlc`, seeds 1 and
2). The FPGA bitstream on the demo board is this RTL (`ttlc/fpga/build`, sha256 a105b167,
24 MHz) and passes the board test with the D0/D1 program in the Pmod's flash. Three draws
of one netlist, then: l4 six shorts at 64, l5 = l4, l7 clean in 38 - the dice roll the
skill describes, at this tile's limit. l6 (Metal2 reserve 0.3) and l4's 120-iteration
resume were still routing at 03:35; their rows follow. NOT promoted: the tall slot's
macro is still the player's p10 and local_build c7; the choice between the two designs
is Ken's.

**l4's resume closed too** (03:54): with 120 iterations allowed, the router sat at 6 then
4 for twenty-odd more iterations and cleared the last four in one (route/magic/LVS/antenna
0, no slew violation, hold +0.120, setup +4.19, wire 25434 um; check-tall OK; gate-level
3/3). So the five-flop design closes on two placements of three given enough iterations:
the recipe should carry `DRT_OPT_ITERS` 120 for this design (the late iterations cost
12 minutes each, the run two hours). l7 (38 iterations, 64 allowed) stays the reference
run. `runs/l4/final` now holds the resumed, clean views.

**l6 closed as well** (04:10): Metal2's reserve at 0.3 gave the global router 0 overflow
on l4's placement and the detailed router a 54-iteration trail (1612 ... 5 4 4 4 4 4 2
(x16) 1 1 0): clean, no slew violation, hold +0.108, setup +4.24, check-tall OK,
gate-level 3/3. So the five-flop TTLC-lite is clean on three runs (l7 in 38 iterations,
l6 in 54, l4 resumed in ~108) plus l2 without the CS gate; the open question of the night
is answered: it is the tile's routability limit and the router's iteration budget, not a
design that cannot route. l7 is the reference; the recipe for this design should carry
`DRT_OPT_ITERS` 120 and may carry Metal2 at 0.3.

**Gate level, l3** (`make gl RUN=runs/l3 DESIGN=../../ttlc DIRECT=0`): 3/3 from three
power-up states (GL_INIT_SEED 1, 2 and 0 = all zeros). It failed first, every test, with
the flash seeing X on SD0: `ttlc/test/census.py` (the first-X census: every net of the
flattened netlist still X after reset, by name) showed `i_fetch.cnt[3]` X two cycles after
the reset although the RTL resets it. The netlist computes that bit's next state as
`(cnt3 | A) & !(cnt3 & B)` (an o21ai and a nand2) where the reset forces A = 0 and B = 1:
ABC folded the synchronous reset into the counter's toggle term instead of putting it in
series with the bit, so under reset D = cnt3 & !cnt3 - zero for either real value of
cnt3, `X & !X` = X forever for the X a simulated flop powers up with, and the X spread
through the counter into the command bits. The bench now deposits a pseudo-random value into every
flop of the netlist at time 0 (`init_flops` in test.py, through the 7T models' `reg Q`),
lets the inputs and the values settle a nanosecond before the first clock edge (an edge
in the same timestep as the first input values samples X too), and the flash model
ignores the power-up instant in its CS-setup check. The player's GL run passed without
any of this by the luck of its logic's shape. The pattern is NOT the 7T library's: it is
four-state gate evaluation of a reconvergent `a & !a`, and the PDK library's UDP-based
models give the same X; the 7T models (`always @(posedge CLK) Q <= D;`) are correct and
minimal. The luck is in the mapping: had ABC used the library's mux2 (`S ? A1 : A0`),
Verilog's conditional operator merges equal legs and the bit would have cleared. The
remedy belongs in every gate-level bench (random power-up values, what Verilator's
`--x-initial unique` does), not in the library; an asynchronous reset would route rst_n
to the flop's own pin and clear X by construction (dfrtp_1 is 7.1 um2 more than dfxtp_1,
about the reset gate it removes). The player's bench has the same `init_flops` since
2026-12-30 (`player_bench.py`, before the clock starts): p10's netlist 7/7 from seeds 1,
2 and 0 (`GL_INIT_SEED=N make gl RUN=runs/p10 DESIGN=../../player`), RTL 7/7.

### The TTLC-lite on the FPGA breakout (2026-12-30, 01:10)

Built while l2 routed: `ttlc/tools/ttlc_asm.py` (one instruction a word,
`{0, address[7:0], opcode[3:0]}`, JMP + a target word, symbols OUTn/INn/Sn/Pn/Dn/RR/ZERO/ONE,
`-o` the flash image), `ttlc/test/` (cocotb: the player's flash model, two 74HC595 and
two 74HC165 modelled in `tb.v`, `io_test.asm` exercising every instruction class, the
1-deep stack, a skipped and a taken jump; 3/3 at RTL), `ttlc/fpga/` (the player's build:
24 MHz passes, 32 does not: the core latches the instruction at the falling edge, so the
word-to-RR path has half a cycle), `ttlc/tools/board_ttlc.py` (two PIO state machines on
the demo board emulate the 165s and the 595s on uo[2:0]/ui[0]; the patterns and the truth
table of io_test.asm; `--clock`, `--passes`), and `board_flash.py --project` to program
the Pmod's flash with any design held in reset.

The first board run scanned but returned zeros: the fetch sent 0x6B and the address
correctly (a PIO QSPI analyzer on the uio pins showed it) and the flash never answered.
CS fell at the same clock edge as the first SCK rose; the W25Q128 wants CS low 5 ns
before it (tSLCH) and missed the command. Fixed in `ttlc_sfetch.v` (S_CMD toggles SCK
only once CS is low: one clock more a transaction), and the flash model now counts SCK
edges that coincide with CS falling (`nsetup`, asserted 0 by the bench): the l1/l2 RTL
has the fault; l3 and l4 do not. With the fix: 11 patterns, the run pin, PASS at 16 and
at 24 MHz; 2000 scans in 58 ms at 24 MHz = 29 us a pass of the 36-word program (three
flash transactions and one 16-bit scan a pass). The l3 variant (`DIRECT_FLOPS=0`, its own
program `io_test_alias.asm`) passed the same test on the board at 24 MHz, then the
five-flop design again (l4's RTL). The Pmod's flash holds `io_test.bin` now (the
player's `songs/playme_32.bin` is restorable with `board_flash.py`); the demo board's
2 MB filesystem was full - a copy that fails for space leaves a truncated bitstream, so
the player's bitstream was removed from `/bitstreams` (identical to
`player/fpga/build/tt_um_pettit_adpcm_player.bin`, sha256 checked; `make -C player/fpga
upload` puts it back) and every upload is hash-checked since.


## l8: the macro under the new name (2026-12-30)

- **l8** (`make -C harden harden TAG=l8 OVERLAY=density86.json`: l7's recipe), the first run
  in this repository, 14 minutes. The same netlist under `tt_um_pettit_ttlc_7t` placed and
  routed exactly as l7: the 38-iteration router trail (1399 2194 2064 ... 4 4 0), 1891
  instances, 77.9%, 25902 um of wire, hold +0.108 ns at the fast corner, setup +4.16 ns at
  20 ns at the slow one, the one typical-corner cap note l7 had, every signoff count 0.
  `make check RUN=runs/l8` OK; gate level 3/3 from seeds 1 and 2 (155 flops). PROMOTED to
  `local_build/` (Ken, 2026-12-30: "l8 for ttlc-lite") and copied into the 7T projects
  tile's `macros/` ([ttihp27a-um-pettit-7t-projects](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects):
  the TTLC-lite in its 1x2 slot, the MicroCPU's 7T port and, until the third 7T design, the
  Micro ADPCM's in the micro slots).
- **The bench split** (`test/ttlc_bench.py`, the way the player's was): the program loader, the
  flop initializer, `start`, `scan_done`, `expect` and the three checks (`check_io`,
  `check_run_pin`, `check_flash_transactions`) importable by the container's bench; `test.py`
  is the three tests. The initializer walks into sub-instances (the assembled tile holds the
  TTLC-lite as the instance `tall`), and the container's bench points it at that instance
  alone (`FLOP_ROOT`): the tiles it does not select are held in reset without a clock, and a
  deposit there would stay (the 7T flop model resets on an edge, not a level; the PDK's UDP
  cell re-drives Q only when its own state changes) - the first assembled-tile run showed
  the MicroCPU and the ADPCM starting from the values the TTLC-lite's tests had deposited.
  The flash model now sees SCK only while the tile is out of reset (`tb.v`): the deposit
  moves the pins at once inside the reset, and when CS fell as SCK rose the model's tSLCH
  check counted it (once in 6 standalone runs it had not, by the luck of the values). All
  155 of the TTLC-lite's flops are plain ones (dfxtp/dfxtn: the reset is synchronous), so
  its reset state can only be read after a few clocks in reset - the container's selection
  test does that now.

## l9: the second version of the 1x2 tile (2026-12-30, branch tall-v2)

- **The tile** (the container's HARDEN.md, "The 1x2 tile, second version"): the container's
  select is uio[7] alone, so uio[6] is the tile's seventh uio pin - on the demo board the
  QSPI Pmod's first PSRAM's chip select, which this design drives high at all times, reset
  included (`uio_out[6] = 1, uio_oe[6] = 1`; Ken: "to be sure the PSRAM stays de-selected");
  Metal4 is the tile's but for three lanes over the container's power stripes; one 7T row
  more (96.48 x 141.12 um, 47 rows, the core 12934 um2); the Metal2 stripe pairs at the
  quarter points of the core. `harden/def_template_tall.py` and `harden/configure.py` are
  the container's copies again; the RTL's uio ports are [6:0] (`tb.v`, the FPGA top too:
  `uio_pin[6:0]`, so on the breakout uio[6] is driven high by the design - the host must
  leave it alone).
- **l9** (`make -C harden harden TAG=l9 OVERLAY=density86.json`: l8's recipe, 13 minutes):
  CLEAN in 7 router iterations (614 591 531 7 2 2 0) where l8 needed 38. 1905 instances,
  76.2% of the larger core, 23707 um of wire (l8 25902), hold +0.101 ns at the fast corner,
  setup +3.74 ns at 20 ns at the slow one, every signoff count 0. The global router's usage
  tells why: Metal2 75.6% (l8 96.2%), Metal3 51.6% (66.8%), Metal4 21.7%; 382 Metal4
  segments in the final DEF, none in a lane (`make check RUN=runs/l9` OK, the check now
  includes the lanes). Gate level 3/3 (155 flops). The projects tile's chain on its c8 with
  l9: check OK, LVS match, precheck passed, gate level 6/6. NOT promoted: `local_build/`
  is l8 until Ken's word.

## l10: eight direct flops (2026-12-30, branch tall-v2)

- **The change** (Ken: "since it routes more easily with metal 4 added, let's see if we can
  expand the 5 output flops to 8 to round out the decoding there and give us the 3 extra
  storage flops ... they just won't have any representation on actual outputs"):
  `ttlc_io_lite.v`'s `direct` is 8 bits, selected by address[6:3] = 1100 alone (0x60 -
  0x67; the `!(address[2] && (address[1] || address[0]))` term that cut the range at 0x64
  is gone), D0-4 still the pins uo[7:3], D5-7 storage only; reset clears all eight. The
  assembler knows D0-7; `io_test.asm` stores ui3 into D7 and !ui4 into D5 and reads them
  back onto out13 / out12 (`io_test_alias.asm` does the same through S7 / S6, so the
  DIRECT_FLOPS=0 variant's bench still agrees); the bench's and `board_ttlc.py`'s truth
  table have the two new outputs. RTL 3/3 in both variants.
- **l10** (`make -C harden harden TAG=l10 OVERLAY=density86.json`: l9's recipe, 13
  minutes): clean in 5 router iterations (533 481 499 1 0). 1931 instances (l9 1905: the
  three flops and their muxes), 76.9%, 21470 um of wire (l9 23707: another draw, not a
  trend), hold +0.120 ns at the fast corner, setup +4.60 ns at 20 ns at the slow one, every
  signoff count 0; Metal2 72.5% / Metal3 45.7% / Metal4 14.6% at global routing, 309 Metal4
  segments, none in a lane. 158 flops. `make check RUN=runs/l10` OK; gate level 3/3 from
  seeds 1 and 2. The projects tile's chain on its c8 with l10: its HARDEN.md. NOT
  promoted: `local_build/` is l8 until Ken's word.

## l11: 2048 bits in the PSRAM (2026-12-30, branch tall-v2)

- **The idea** (Ken, on the tile's spare room: "Just adding more storage flops would be easy
  but boring. So I am wondering about using that new CS we have to the PSRAM and if there is
  a way to address some number of 'bits' for write/read in the PSRAM ... Of course this would
  mean stalling the core for the PSRAM access and re-starting the streaming instruction
  flash"; the scope: "With just 16 in / 16 out, direct 2048 bits should be good. If it can
  keep at least 5 of the direct outputs without alias, that would be good too but not
  required"). The instruction word had four spare bits and the I/O address a spare bit 7
  (0x80 aliased 0x00 in l10): address[7] set now names a PSRAM bit, `{word[15:12],
  address[6:0]}` = 2048 of them, a byte (0 or 1) each in the Pmod's first PSRAM, whose
  select is the tall tile's uio[6]. No bank register.
- **The RTL** (`ttlc_sfetch.v`): the command shifter's word is 40 bits and a mux of three
  (the flash's 0x6B at the PC; the PSRAM's Fast Read 0x0B of the byte; its Write 0x02 of the
  byte with the bit, 40 bits), the select a second CS output (`psram_cs_n`, idle high, high
  in reset), two states more (`S_PDATA`: the byte on SD1, its last bit kept in `psram_bit`;
  `S_HOLD`: the select up while the word executes). A word completing in S_DATA whose
  address[7] is set and whose opcode reads its bit (1-7, A, B) is held with `pread` (ready
  low) through a restart + 0x0B + 8 wait clocks + 8 data clocks, then issued; the I/O module
  (`ttlc_io_lite.v`) returns `psram_bit` as DATA for any address[7] and writes nothing there.
  A STO / STOC executes first; at its EXEC, `inst[11] && write` (the core's WRITE strobe, so
  an OEN-disabled or skipped store writes nothing) starts restart + 0x02 + the byte, then the
  flash's command at the PC again. Costs: a read instruction about 190 clocks in place of
  10, a store about 170; the select is low about 100 clocks at most, so tCEM (8 us) holds
  from 13 MHz up. Read instructions SKZ skips still fetch their bit (the core makes the NOPO).
  The five direct output flops stay their own (`DIRECT_FLOPS` is now a count: 5 the design,
  8 l10's, 0 the alias variant); D5-7 went.
- **A bug in the MC14500B core, found by the new test** (`mc14500b.v`, the LISA
  repository's): the WRITE strobe `r_sto1` was `r_run & !r_stall & (inst_in == 8 || 9)` -
  the opcode on the bus, not the instruction register, which the skip turns into a NOPO. A
  `STO` / `STOC` after a taken `SKZ` therefore still wrote, and wrote the don't-care branch of
  DATA_OUT (`1'bx` in simulation: the bench's first run put X into a PSRAM byte and from
  there onto an output; in silicon whatever the synthesizer made of it). The TT07, ttsky26d
  and ttgfboat cores have the same line; their tests only skip a `JMP`. Fixed here with
  `& !r_skip`; the test program has a skipped `STOC` whose bit must stay.
- **The bench**: `psram_model.v` (0x02 and 0x0B in SPI mode, bytes starting as neither 0 nor
  1, the select's setup and tCEM checked, unknown commands counted) on uio[6] beside the flash
  model; `io_test.asm` has eight PSRAM instructions (M5 and M2047 written and read back onto
  out13 / out12 in place of D7 / D5, an `AND M2000`, `IEN M77`, a `STO M9` with OEN off and
  a `STOC M10` SKZ skips, which must leave the bytes; `io_test_alias.asm` the same) and the
  truth table out8-13; `check_io` also compares the model's bytes (the six written, eleven
  untouched); `check_flash_transactions` expects 15 / 17 flash reads a pass (3 / 5 + 12
  restarts) and 6 + 6 PSRAM transactions. The assembler has `M0-M2047` (and D0-4 only).
  RTL 3/3 with DIRECT 5, 0 and 8.
- **l11** (`make -C harden harden TAG=l11 OVERLAY=density86.json`: l10's recipe, 13
  minutes): clean in 6 router iterations (972 862 972 67 8 0). 1877 instances, 1243 cells,
  10693 um2 = 82.7% (l10 9950, 76.9%: +743 um2 for the 40-bit shifter mux, the second CS,
  the two states, the byte capture and the decode, less the three flops), 168 flops (l10
  158), 28050 um of wire (21470), hold +0.126 ns at the fast corner, setup +3.49 ns at 20 ns
  at the slow one, every signoff count 0; global routing Metal2 84.6% / Metal3 61.4% /
  Metal4 26.9% (l10 72.5 / 45.7 / 14.6). `make check RUN=runs/l11` OK; gate level 3/3 from
  seeds 1 and 2 (`GL_INIT_SEED`). The FPGA bitstream: 525 LCs, 25.9 MHz (24 passes).
  PROMOTED to `local_build/` (Ken, 2026-12-30 evening, after the board test below: "Promote
  l11 to local_build and the c8 assembly"); its views are the 7T projects tile's `macros/`
  and that tile's `local_build/` is the c8 assembly with it. `docs/layout.png` was l11 (l12 since).
- **On the breakout, with the real APS6404L** (the afternoon): `board_ttlc.py` PASS at 16
  and 24 MHz, all thirteen patterns with the six PSRAM-sourced outputs, 200 passes of the
  70-word program (twelve PSRAM accesses each) in 38.6 ms at 16 MHz and 25.7 ms at 24 MHz
  (193 / 128 us a pass). The Saleae on the Pmod shows the fetch's transactions as the model
  has them: a write `02 00 00 05 00`, 40 clocks, the select low 5.06 us; a read
  `0b 00 07 ff`, eight wait clocks, the byte on SD1 (`01` for the bit written 1), 48 clocks,
  6.06 us; 12 us from one access to the next (the restart and the flash command between).
  `board_psram.py` (the host's own SPI through the `_host` bitstream) reads the ID
  `0d 5d`, writes and reads back the seven bytes and a 16-byte pattern with 03h and 0Bh:
  PASS. Two afternoons' worth of lessons on the way, neither in the RTL:
  - The FPGA wrapper left `uio[7]` an unconnected `inout`; yosys made it an output driving
    low, so the Pmod's SECOND PSRAM was selected the whole time (the board's GPIO 32 read 0
    whatever it did; the part answered the host's 9Fh traffic on SD1 and the first PSRAM's
    bits read 0). `fpga/tt_fpga_top.v` now drives uio[7] high, the level the chip's container
    select has when this tile is selected.
  - A Saleae lead on uio[0], the flash's CS, breaks the flash's quad stream: whenever a `0`
    nibble is followed by `f` (all four data lines rising together) the W25Q aborts the read
    and floats its outputs; the core reads a stray RTN or NOPF out of the floating nibble and
    the program restarts at word 0, so nothing past `STO OUT15` (00f8, word 15) ever ran.
    `0 -> 7` (three lines) is fine, any position and opcode with `00fX` fails, the committed
    l10 does the same with the lead on, and with the lead off everything passes (the leads
    on SCK, SD0-3 and the two selects are harmless). Diagnosed with a 2 ms reset burst inside
    a timed Logic 2 capture, decoded per flash transaction against the assembled image.
  - `board_ttlc.py`'s pass count now gives up after 2 s (it hung forever on the dead stream).

## The page bits: a second PSRAM page and a second select for external I/O (2026-12-30 evening)

Ken's idea, after the 2048 PSRAM bits: "a page bit to direct the reads/writes to the same SPI
(SCK, MOSI, MISO) but a different CS. Steal one of the fixed outputs. Then an external
device (FPGA, PIO, etc.) could decode that SPI transaction as extended I/O signals. Or a
combination of the two ... two page bits, one for extending storage to 4K, the other for
extending I/O." The fetch already makes a complete SPI transaction of every PSRAM access, so
the design is two flops and the steering of one select:

- `PG` (0x50) is bit 11 of the 24-bit address the fetch sends (the field was zeros): the
  2048 `M` bits live on two pages of the PSRAM, 4096 bytes.
- `XIO` (0x51): while set, the access's select goes out on `uo[7]` and `uio[6]` stays high;
  an external device decoding Fast Read 0x0B (byte on SO, bit 0 the input) and Write 0x02
  (bit 0 the output) gives the program 2048 inputs and outputs more, read and written with
  the same instructions (`X0-X2047` in the assembler, the `M` addresses under another name).
  `PG` applies to those accesses too.
- `uo[7]` was `D4`; the direct flops are `D0-3` on `uo[6:3]` (`DIRECT_FLOPS` 4, 8 or 0).
- Both bits clear at reset, are written and read back like any bit (0x50, 0x51 decode as
  `address[6:1] == 101000`), and change only when a store to them executes, while the flash
  streams and the access select is high: neither select glitches. Both selects are high in
  reset and between accesses.

The RTL: `ttlc_sfetch.v` takes `pg` into `cmd_addr`; `ttlc_io_lite.v` has the two flops and
their decode (`page_sel`), four direct pins; the top steers `psram_cs_n` to `uio[6]` or
`uo[7]` by `xio`. The bench: a second instance of `psram_model.v` (`xdev`, SIZE 4096 for
both) on `uo[7]`, its SO into SD1 when it drives; `io_test.asm` grew from 70 to 100 words
(M5 on page 1 to out3, X5 and X2047 to out4 / out6, `PG = in14` and `XIO = !in14` read back
into out5); `check_io` compares both models' bytes (the PSRAM's seven and the external
device's two written, fifteen and ten untouched) and `uo[7]` high between accesses;
`check_flash_transactions` expects 3 / 5 + 18 flash reads a pass (14 PSRAM, 4 external
accesses) and 7 + 7 / 2 + 2 transactions. RTL 3/3 with `DIRECT` 4, 0 and 8.

**On the breakout, with the second PSRAM as the external device**: `fpga/tt_fpga_top.v` now
drives `uio[7]` (the Pmod's second PSRAM's select) from `uo[7]` instead of high, so the `X`
bits are that PSRAM's bytes; `board_ttlc.py` checks the four direct pins, `uo[7]` high and
the new truth table, and leaves `uio[6]` and `uio[7]` as inputs (it had driven both high from
the RP2 while the design drove `uio[6]`: no harm came of it, but the selects are the
design's). The bitstream is 526 LCs; nextpnr's seed 10 made 23.6 MHz of the half-cycle path
this time, a sweep of 13 seeds 23.6-25.1 (eight pass 24), `SEED ?= 12` in `fpga/Makefile`
(25.1 MHz). `board_flash.py` wants a Python with the `mpremote` module (`~/venvs/tinyvoice`
here; the first run against the old image showed exactly out3-6 missing). PASS at 16 and
24 MHz, all thirteen patterns, 200 passes of the 100-word program (eighteen PSRAM and
external accesses each) in 55.2 ms at 16 MHz and 36.5 ms at 24 MHz (276 / 182 us a pass).

- **l12** (`make -C harden harden TAG=l12 OVERLAY=density86.json`: l11's recipe): clean in 7
  router iterations (776 750 960 151 10 2 0). 1909 instances, 10789 um2 = 83.4% (l11 10693,
  82.7%: +96 um2 for the two page flops, their decode, the address bit and the select steering,
  less `D4`), 169 flops (l11 168), 26895 um of wire (l11 28050), hold +0.123 ns at the fast
  corner, setup +3.14 ns at 20 ns at the slow one, every signoff count 0, LVS clean; global
  routing Metal2 82.3% / Metal3 56.6% / Metal4 24.0% (l11 84.6 / 61.4 / 26.9); synthesis 9503
  um2 (l11 9370). `make check RUN=runs/l12` OK; gate level 3/3 from seeds 1 and 2
  (`GL_INIT_SEED`), 169 flops deposited (l11 168: the two page bits less `D4`). The 7T
  projects tile's `macros/` hold it; its chain on c9's container run (check OK x3, LVS,
  precheck, gate level 6/6 with the external device model added to that bench) passed.
  PROMOTED to `local_build/` (Ken, 2026-12-30 night: "it seems like this tile is now finally
  pretty full. Promote l12 and the c9 assembly to local_build"); `docs/layout.png` is l12.
