## How it works

TTLC-lite is a programmable logic controller around the MC14500B, Motorola's one-bit
"industrial control unit" of 1977: a processor whose whole state is one result bit, whose
sixteen instructions read or write one bit of an I/O space, and whose programs are the ladder
logic of relays written out as loads, ANDs, ORs and stores. It is the Tiny Tapeout Logic
Controller of Ken's LISA chips cut down to a micro tile: the core, a streaming instruction
fetch from the flash of the Tiny Tapeout QSPI Pmod, one chain of shift registers for 16
outputs and 16 inputs, 32 storage bits, six direct inputs, four direct outputs with readback,
4096 more bits kept in the Pmod's first PSRAM, a byte each, read and written by the fetch
over the same QSPI pins, and a second chip select on `uo[7]` that sends those same
accesses to an external device instead, 2048 inputs and outputs more for an FPGA or a PIO
to decode. On the
**1x2 micro tile** of the 7T projects container
([ttihp27a-um-pettit-7t-projects](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects)):
96.48 x 141.12 um of IHP SG13CMOS5L, two micro tiles high, with `uio[5:0]` for the flash
and `uio[6]` the Pmod's first PSRAM's select,
hardened in Michael Bell's seven-track standard cell library (`sg13cmos5l7t`). 169 flops
and 10789 um2 of cells, 83% of the tile's core.

### The core

The MC14500B (the LISA repository's `mc14500b.v`, unchanged) has a one-bit result register
RR, an input enable IEN and an output enable OEN, and these instructions, one per word:

| opcode | | |
|---|---|---|
| 0 | `NOPO` | no operation; here: scan the chain |
| 1, 2 | `LD`, `LDC` | RR = the bit, RR = its complement (gated by IEN) |
| 3, 4 | `AND`, `ANDC` | RR = RR AND the bit / its complement |
| 5, 6 | `OR`, `ORC` | RR = RR OR the bit / its complement |
| 7 | `XNOR` | RR = RR XNOR the bit |
| 8, 9 | `STO`, `STOC` | the bit = RR / its complement (gated by OEN) |
| A, B | `IEN`, `OEN` | IEN = the bit, OEN = the bit |
| C | `JMP` | call: the next word is the target; the return address goes on the one-deep stack |
| D | `RTN` | return to the word after the call |
| E | `SKZ` | skip the next instruction when RR is 0 (a skipped `JMP` skips its target word too) |
| F | `NOPF` | no operation; here: start the program over at word 0 |

### The program and the fetch

A program is 16-bit words in the flash, `{0, address[7:0], opcode[3:0]}`, big-endian, one
instruction each; a `JMP` takes two words, the second the target's word address. The program
counter is 14 bits (16K words, 32 KB of flash); `tools/ttlc_asm.py` assembles a text program
into an image (symbols for the whole map: `OUT0-15`, `IN0-15`, `S0-31`, `P0-7`, `RR`, `ZERO`,
`ONE`, `D0-3`, `PG`, `XIO`, `M0-2047` and `X0-2047`).

The fetch reads the flash with Fast Read Quad Output (command 0x6B, the address `{base,
pc, 0}`): a command and a 24-bit address on SD0, eight dummy clocks, then a nibble on
SD3..SD0 every SCK, so the flash streams the program word after word while the program runs
straight. One word is in flight; SCK runs only while a word is being assembled and stops,
with CS still low, while the core holds. A `JMP`, a `RTN` or a `NOPF` raises CS and
re-issues the command at the new address. The fetch has no stack of its own beyond the one
return address, no cache and no buffer.

The same fetch reaches the PSRAM. An instruction whose address bit 7 is set names one of
2048 bits, `{word[15:12], address[6:0]}`, kept as a byte (0 or 1) at that address of the
Pmod's first PSRAM (the four high bits of the word, spare before, are the bit's high bits),
on the page the `PG` bit selects (below: `PG` is address bit 11, so the PSRAM holds 4096 bits
in two pages).
When such a word arrives and its instruction reads its bit (`LD`, `LDC`, `AND`, `ANDC`,
`OR`, `ORC`, `XNOR`, `IEN`, `OEN`), the fetch raises the flash's CS, lowers the PSRAM's
(`uio[6]`) and sends Fast Read 0x0B in plain SPI with the shifter it sends the flash's
command with: the command and a 24-bit address on SD0 (`uio[1]`), eight wait clocks, then
the byte on SO (SD1, `uio[2]`); the byte's last bit is the bit, the instruction is issued to
the core with it as its DATA, and the fetch restarts the flash at the PC. A `STO` or `STOC`
executes first; if the core's WRITE strobe is up (not for a store `SKZ` skipped or OEN
disabled) the fetch writes the bit the same way (Write 0x02, the address, the byte), then
restarts the flash. A read instruction costs about 190 clocks instead of 10, a store about
170; the PSRAM's select is low for about 100 clocks at most, which keeps its 8 us limit on
a transaction (tCEM) from a 13 MHz clock up. Nothing of this touches the flash's quad
read: the PSRAM is addressed in SPI mode, as it powers up, and only SD0 and SD1 carry it.

### The page bits: a second page, and a second select for external I/O

Two bits of the I/O map steer the PSRAM accesses. `PG` (0x50) is bit 11 of the 24-bit address
the fetch sends: with it clear the 2048 bits `M0-2047` are the PSRAM's bytes 0-2047, with it
set they are bytes 2048-4095, a second page of 2048 bits. `XIO` (0x51) moves the select: while
it is set the same transactions go out with `uo[7]`, the external I/O select, low instead of
`uio[6]`, and the PSRAM sees nothing. An external device on SCK (`uio[3]`), SI (`uio[1]`) and
SO (`uio[2]`) with its select on `uo[7]` then sees, for every instruction that reads an `M`
bit, Fast Read 0x0B, a 24-bit address (`PG` in bit 11, the bit number in bits 10-0), eight
wait clocks and a byte it has to put on SO, whose bit 0 is the input; and for every `STO` or
`STOC` to one, Write 0x02, the address and a byte whose bit 0 is the output. So an FPGA or a
PIO state machine decoding those two commands gives the program 2048 inputs and 2048 outputs
more (4096 with `PG`), read and written with the same instructions as the PSRAM bits: the
assembler's `X0-2047` are the `M` addresses under a name for them. The device must leave SO
floating while its select is high (the line is the PSRAM's SO and the flash's SD1) and have
the input bit ready within the eight wait clocks, 330 ns at 24 MHz. Both page bits clear at
reset, are written by `STO` / `STOC` and read back like any bit, and change only when a
store to them executes, never during an access, so neither select glitches; both selects are
high in reset and between accesses. The cost was the fifth direct output, `D4`: `uo[7]` is the
second select now.

### The I/O map

The instruction's 8-bit address selects one bit:

| address | bit |
|---|---|
| 0x00 - 0x0F | the 16 outputs: the 74HC595 chain, `OUT0-15` |
| 0x10 - 0x1F | the 16 inputs: the 74HC165 chain, `IN0-15` |
| 0x20 - 0x3F | 32 storage bits, `S0-31` |
| 0x40 - 0x47 | the eight `ui` pins as read, `P0-7` (`P0` is the chain's data-in pin, `P7` the run pin) |
| 0x48 | RR |
| 0x49, 0x4A | constant 0, constant 1 (`IEN ONE`, `OEN ONE` enable everything) |
| 0x50 | `PG`, the storage page: address bit 11 of the PSRAM accesses (0: bytes 0-2047, 1: 2048-4095) |
| 0x51 | `XIO`: the PSRAM-range accesses go to the external I/O select `uo[7]` instead of the PSRAM's `uio[6]` |
| 0x60 - 0x63 | the four direct flops `D0-3`, the direct outputs `uo[6:3]`, read back as written |
| 0x80 - 0xFF | a PSRAM bit, `M0-2047` (or `X0-2047`, the same addresses, for the external device): bit `{word[15:12], address[6:0]}`, a byte of the Pmod's first PSRAM, or of the external device while `XIO` is set (above) |

Anything else reads 0. Outputs, storage, the direct outputs and the page bits are cleared by
reset; the PSRAM's bytes are what the PSRAM holds (random at power-up: a program writes a
bit before it reads it).

### The chain scan

The 16 outputs and 16 inputs live in two 74HC595 and two 74HC165 shift registers on three
output pins and one input pin, as on the LISA TTLC's chain board (one of its three lanes).
`NOPO` runs a scan: a pulse on the latch pin loads the 74HC165s with the inputs, 16 shift
clocks move the output bits out on `uo[0]` and the input bits in on `ui[0]`, and a second
latch pulse moves the 74HC595s' new bits to their outputs. The core holds while the scan
runs, so a program's loop is "compute, `NOPO`, `NOPF`": every pass sees the inputs of its own
scan and presents its outputs at the end of it. On the FPGA breakout at 24 MHz the 70-word
test program runs a pass (three flash transactions, twelve PSRAM accesses and one scan) in
128 us; without PSRAM accesses a pass is about 30 us.

### Pins

| pin | function |
|---|---|
| `ui[0]` | chain data in (from the last 74HC165) |
| `ui[6:1]` | direct inputs, `P1-6` |
| `ui[7]` | run: low holds the core (and no scan starts) |
| `uo[0]`, `uo[1]`, `uo[2]` | chain data out (to the first 74HC595), shift clock, latch |
| `uo[6:3]` | direct outputs `D0-3` |
| `uo[7]` | the external I/O device's chip select: high but during the fetch's accesses with `XIO` set |
| `uio[0]` CS, `uio[1]` SD0, `uio[3]` SCK | outputs to the flash and the PSRAM (SD0 an input after a command) |
| `uio[2]`, `uio[4]`, `uio[5]` | SD1, SD2, SD3: inputs (SD1 is the PSRAM's SO too) |
| `uio[6]` | the Pmod's first PSRAM's chip select: an output, high but during the fetch's accesses to it |

In reset the flash's uio pins are inputs, so a host can program the flash while the design
is held in reset; `uio[6]` and `uo[7]` are driven high then, so neither the PSRAM nor the
external device answers the host. In the container the tile is selected with `uio_in[7]`
high, which also holds the QSPI Pmod's second PSRAM chip select high.

## How to test

Assemble a program and put it in the Pmod's flash, plug the QSPI Pmod into the bidirectional
port and the chain into `uo[2:0]` / `ui[0]`, clock the design (50 MHz is the hardened
target), release the reset with `ui[7]` high: the program streams from word 0 and the outputs
follow the inputs at every `NOPO`.

`test/io_test.asm` is the test program: the chain's inputs and the direct inputs to the
outputs through every instruction class, a subroutine, a skipped and a taken jump, the
PSRAM bits (written and read back in the first bank and the last bit, an `AND` operand,
`IEN`'s source, a store `OEN` disables and one `SKZ` skips, which must leave their bits),
`M5` on the second page, two bits of the external device, and the page bits read back:

```
out0 = in0 & in1    out1 = in2 | in3    out2 = in4 xnor in5    out7 = in6
out3 = in12 (M5 on page 1)    out4 = in13 (X5)    out5 = in14 (PG read back, with !XIO)    out6 = !in13 (X2047)
out8 = in11 (IEN from M77)    out9 = in9 & in10 (AND M2000)
out10 = in8 (M10, the skipped STOC left it)    out11 = in7 (M9, the disabled STO left it)
out12 = !ui4 (through M2047)    out13 = ui3 (through M5)
out14 = D0 (read back)    out15 = in15 (through S0)    D0 = ui1    D1 = !ui2
```

`python3 tools/ttlc_asm.py test/io_test.asm -o io_test.bin` assembles it (`-l` writes a
listing). On the demo board, `python3 tools/board_flash.py io_test.bin [PORT]` programs the
image through the board: the design is held in reset (its uio pins are inputs then) with its
clock stopped, and two PIO state machines of the board's RP2 drive the Pmod as plain SPI.
`python3 tools/board_ttlc.py [PORT] --clock HZ [--passes N]` then emulates the chain of two
74HC165 and two 74HC595 on the design's chain pins with two PIO state machines, runs the
design and checks `io_test.asm`'s truth table on every pattern and the run pin (and that
`uo[7]` is high between accesses), and prints PASS or FAIL. With another program
(`--program`) it prints the outputs instead of checking them. On the FPGA breakout the
Pmod's second PSRAM stands in for the external device: the bitstream ties its select,
`uio[7]`, to `uo[7]`, so the `X` bits are that PSRAM's bytes.

### On the FPGA breakout, before the chip exists

The same design runs on the Tiny Tapeout demo board's iCE40UP5K breakout at 24 MHz (the core
latches its instruction on the falling clock edge, a half-cycle path that nextpnr makes
24.5-26 MHz of): `make -C fpga` builds the bitstream with the OSS CAD Suite (the `fpga`
workflow builds it too), `make -C fpga upload` copies it to the board's `/bitstreams`, and
the two board tools take `--clock 24e6`. Result: PASS at 16 and 24 MHz with the Pmod's
first PSRAM holding the bits, 200 passes of the test program in 25.7 ms at 24 MHz.
`tools/board_psram.py` drives that PSRAM from the board itself (ID, bytes, 03h and 0Bh
reads) through the bitstream `make -C fpga PSRAM_HOST=1` builds, which leaves uio[6] an
input in reset. Two things about the breakout: the wrapper drives uio[7] (the second
PSRAM's select) from `uo[7]`, never leaving it unconnected (an unconnected pin came out as
an output low and selected that PSRAM throughout); and a logic-analyzer lead on uio[0], the
flash's CS, makes the flash abort its quad stream when all four data lines rise together, so
probe the other pins only.

### The bench

`test/`: cocotb on Icarus, the design with a flash model on its QSPI pins (`flash_model.v`:
0x6B only, a nibble a falling SCK edge, a log of the transactions, and a check that CS falls
a clock before the first SCK, the W25Q128's setup time, which the first FPGA run violated)
holding the assembled `io_test.asm`, a PSRAM model beside it (`psram_model.v`: Write 0x02
and Fast Read 0x0B in SPI mode, the bytes starting as neither 0 nor 1, a log of the
transactions, the same setup check on its select and a check that it is never held past
tCEM), a second instance of that model on `uo[7]` as the external device, the chain modelled
as two 74HC595 and two 74HC165, patterns on the chain's inputs and the direct pins, the
outputs compared with the truth table after every scan and both models' bytes with what the
program wrote (none it did not touch), the run pin, the flash, PSRAM and external
transactions counted. `make` runs the RTL;
`make -C harden gl RUN=runs/<tag>` the hardened netlist with the 7T library's models, every
flop given a random power-up value first (`GL_INIT_SEED`: a synchronous reset that ABC
folds into a flop's own cone never clears a simulated X; `census.py` lists what is still X
after reset).

## External hardware

The [Tiny Tapeout QSPI Pmod](https://github.com/mole99/qspi-pmod) on the bidirectional port
(its W25Q128 flash holds the program, its first PSRAM, an APS6404L on `uio[6]`, the 4096
bits; the PSRAM wants 150 us after power-up before its first access and comes up in SPI
mode, which is how the design addresses it). A chain of two 74HC595 (outputs) and two 74HC165
(inputs) on `uo[2:0]` and `ui[0]`: the LISA TTLC's chain board, one lane, or any such
registers with the latch pin shared (the 165s load while it is low, the 595s update on its
rising edge). Switches on `ui[6:1]` and LEDs on `uo[6:3]` for the direct bits, a switch on
`ui[7]` to run. Optionally an external I/O device on `uo[7]`, `uio[3]`, `uio[1]` and
`uio[2]`: anything that answers Write 0x02 and Fast Read 0x0B as a PSRAM does, the bit in
bit 0 of the byte (an FPGA, a PIO state machine, or a third APS6404L for 4096 bits more).
