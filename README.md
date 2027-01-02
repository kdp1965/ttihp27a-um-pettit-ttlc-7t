# TTLC: A 1-bit PLC in a tall micro tile

[![gds](../../actions/workflows/gds.yaml/badge.svg)](../../actions/workflows/gds.yaml)
[![test](../../actions/workflows/test.yaml/badge.svg)](../../actions/workflows/test.yaml)
[![docs](../../actions/workflows/docs.yaml/badge.svg)](../../actions/workflows/docs.yaml)
[![fpga](../../actions/workflows/fpga.yaml/badge.svg)](../../actions/workflows/fpga.yaml)

TTLC (Tiny Tapeout Logic Controller) is a small programmable logic controller. It reads
inputs, evaluates a logic program, drives outputs and repeats. The processor is a Verilog version
of the Motorola MC14500B, a 1-bit CPU from 1977 with sixteen instructions.

- Runs programs of up to 16K words from the flash on the Tiny Tapeout QSPI Pmod
- 16 inputs and 16 outputs through external 74HC165 and 74HC595 shift registers
- 6 direct inputs and 4 direct outputs
- 32 storage bits on the chip and 4096 more in the Pmod's PSRAM
- An optional SPI port for 4096 more inputs and 4096 more outputs
- 50 MHz clock, 200 ns for most instructions

**[Read the datasheet](docs/info.md)** for the instruction set, bit addresses, pinout, wiring and
how to run the chip.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/block_diagram_dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/block_diagram.png">
  <img alt="TTLC block diagram" src="docs/block_diagram.png" width="780">
</picture>

## Example

A motor start/stop latch. START turns the motor on, and it stays on until STOP is pressed.

```
        NOPO               ; scan the shift registers: outputs out, inputs in
        LD   IN0           ; START button
        OR   OUT0          ; ...or already running
        ANDC IN1           ; ...and STOP not pressed
        STO  OUT0          ; motor output
        NOPF               ; start again from the top
```

Assemble it into a flash image with `python3 tools/ttlc_asm.py motor.asm -o motor.bin`.

## Simulate it

The test bench needs Icarus Verilog and the Python packages in `test/requirements.txt`. It runs a
test program against models of the flash, the PSRAM, an external I/O device and the shift
registers.

```
pip install -r test/requirements.txt
cd test
make
```

## Run it on an FPGA

The design runs on the iCE40UP5K FPGA breakout for the Tiny Tapeout demo board and passes its
tests there at 24 MHz. The build needs the
[OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build), with `OSS_CAD` set to its `bin`
directory. The board tools need `mpremote`. With the QSPI Pmod plugged in:

```
make -C fpga OSS_CAD=/path/to/oss-cad-suite/bin upload
python3 tools/ttlc_asm.py test/io_test.asm -o io_test.bin
python3 tools/board_flash.py io_test.bin
python3 tools/board_ttlc.py --clock 24e6
```

The last command uses the demo board's microcontroller in place of the shift registers, checks
every output and prints PASS or FAIL.

**NOTE:** Do not attach a logic analyzer to the flash chip select (`uio[0]`). On the breakout, the
extra load corrupted the instruction stream.

## Harden it

TTLC is not submitted to the shuttle by itself. It fills the 96.48 x 141.12 um left slot of
the custom [7T projects tile](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects), a 1x1 Tiny
Tapeout tile that holds three designs. It is built for IHP's sg13cmos5l process with Michael
Bell's compact [7-track cell library](https://github.com/MichaelBell/ihp-cmos5l-7t).

The build needs a LibreLane 3.1.0rc1 checkout and the PDK. The comments in
[`harden/Makefile`](harden/Makefile) explain the setup.

```
make -C harden pdk                                      # add the 7-track library to the PDK
make -C harden harden TAG=t1 OVERLAY=density86.json     # place and route
make -C harden check RUN=runs/t1                        # check the fit in the shared tile
make -C harden gl RUN=runs/t1                           # gate-level simulation
```

Results for the published layout, in `local_build/`:

| Measure | Value |
| :--- | :--- |
| Cell area | 10789 um2, 83.4% of the core |
| Flip-flops | 169 |
| Setup slack at 50 MHz | +3.14 ns, slow corner |
| Hold slack | +0.123 ns, fast corner |

[`HARDEN.md`](HARDEN.md) is the full log of layout experiments.

<img alt="TTLC layout" src="docs/layout.png" width="480">

## Repository layout

| Path | Contents |
| :--- | :--- |
| `src/tt_um_pettit_ttlc_7t.v` | Top level |
| `src/mc14500b.v` | The 1-bit processor |
| `src/ttlc_sfetch.v` | Instruction fetch, PSRAM and external I/O access |
| `src/ttlc_io_lite.v` | Bit address decoding, storage and direct I/O |
| `src/ttlc_scan1.v` | Shift-register chain scan |
| `docs/` | Datasheet and diagrams |
| `test/` | Test bench, device models and test programs |
| `tools/` | Assembler and demo board tools |
| `fpga/` | FPGA breakout build |
| `harden/`, `lib/` | Layout scripts and the 7-track cell library |
| `local_build/` | Published layout (GDS, LEF and netlists) |

## Background

TTLC is a reduced version of the controller in the
[LISA TTLC](https://github.com/kdp1965/ttsky26d-um-lisa-ttlc) chips.

Licensed under the terms in [LICENSE](LICENSE).
