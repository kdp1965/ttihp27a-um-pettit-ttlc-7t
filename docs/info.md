## How it works

TTLC-lite is a programmable logic controller built around the MC14500B, Motorola's one-bit
industrial control unit of 1977. The processor's whole state is one result bit, each of its
sixteen instructions reads or writes one bit of an I/O space, and its programs are the ladder
logic of relays written out as loads, ANDs, ORs and stores. This design is the Tiny Tapeout
Logic Controller of the LISA chips cut down to fit the 1x2 micro tile of the
[7T projects tile](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects), a slot two
micro tiles high, 96.48 x 141.12 um of IHP sg13cmos5l, hardened in Michael Bell's seven-track
standard cell library (`sg13cmos5l7t`). The hardened design has 169 flip-flops and 10789 um2
of cells, 83% of the slot's core.

A micro tile has no room for a program memory, so the program lives in the flash of the Tiny
Tapeout QSPI Pmod and streams from it one instruction word at a time. The same serial port
reaches the Pmod's PSRAM, which holds the controller's large bit store, and a second chip
select sends the same transactions to an external device instead, which turns that store
into thousands of inputs and outputs that an FPGA or a PIO state machine can decode.

The design consists of:

- The MC14500B core, with its one-bit result register, its input and output enables and
  a one-deep subroutine stack.
- A streaming instruction fetch that reads the program from the QSPI flash as 16-bit words,
  one instruction each, with no cache and no buffer.
- One chain of shift registers, two 74HC595 and two 74HC165, that gives the program 16
  outputs and 16 inputs on four pins.
- 32 storage bits, six direct inputs and four registered direct outputs that read back.
- 4096 more bits in the Pmod's first PSRAM, a byte each, on two pages of 2048.
- A second chip select that sends the PSRAM transactions to an external I/O device, for
  2048 more inputs and 2048 more outputs per page.

![TTLC-lite block diagram](block_diagram.png)

### The core and the instruction word

The MC14500B core is the LISA repository's `mc14500b.v` with one fix: a `STO` or `STOC` that
a taken `SKZ` skips no longer writes (the write strobe looked at the opcode on the bus instead
of the instruction register, which the skip turns into a `NOPO`). It holds the result
register RR, the input enable IEN and the output enable OEN, and executes one instruction per
word:

| Opcode | Mnemonic | Operation | Notes |
| :---------------- | :--------------------- | :---------------------------------------- | :------------------------------------------------ |
| 0 | `NOPO` | no operation | Here it scans the chain |
| 1, 2 | `LD`, `LDC` | RR = the bit, RR = its complement | Gated by IEN |
| 3, 4 | `AND`, `ANDC` | RR = RR AND the bit, or its complement | |
| 5, 6 | `OR`, `ORC` | RR = RR OR the bit, or its complement | |
| 7 | `XNOR` | RR = RR XNOR the bit | |
| 8, 9 | `STO`, `STOC` | the bit = RR, or its complement | Gated by OEN |
| A, B | `IEN`, `OEN` | IEN = the bit, OEN = the bit | |
| C | `JMP` | call | The next word is the target; the return address goes on the one-deep stack |
| D | `RTN` | return | To the word after the call |
| E | `SKZ` | skip the next instruction when RR is 0 | A skipped `JMP` skips its target word too |
| F | `NOPF` | no operation | Here it starts the program over at word 0 |

A program is a sequence of 16-bit words in the flash, big-endian, one instruction each. A
`JMP` takes two words, the second being the target's word address. The program counter is 14
bits wide, which addresses 16K words, or 32 KB of flash.

| Bits | Field | Notes |
| :--------- | :------------------------------ | :---------------------------------------------------------------- |
| 15:12 | spare | For a PSRAM bit, the upper four bits of the bit number; zero otherwise |
| 11:4 | address | The bit of the I/O space the instruction works on; bit 7 set names a PSRAM bit |
| 3:0 | opcode | The table above |

The assembler `tools/ttlc_asm.py` turns a text program into a flash image and knows a symbol
for every bit of the map: `OUT0` to `OUT15`, `IN0` to `IN15`, `S0` to `S31`, `P0` to `P7`,
`RR`, `ZERO`, `ONE`, `D0` to `D3`, `PG`, `XIO`, `M0` to `M2047` and `X0` to `X2047`.

### The fetch

The fetch reads the flash with Fast Read Quad Output, command 0x6B. It sends the command and
a 24-bit byte address, formed from a fixed base, the program counter and a zero bit, on the
first data line, waits eight dummy clocks, and then takes one nibble on the four data lines
per serial clock. The flash streams the program word after word while the program runs
straight, with one word in flight. The serial clock runs only while a word is being assembled
and stops, with the chip select still low, while the core holds. A `JMP`, a `RTN` or a
`NOPF` raises the chip select and re-issues the command at the new address.

**NOTE:** The W25Q128 flash wants its chip select low one clock before the first serial clock
edge. The fetch provides that clock, and the bench's flash model checks it on every
transaction, because the first FPGA run violated it.

![The streaming fetch](fetch_diagram.png)

### The I/O space

The 8-bit address of an instruction selects one bit:

| Address | Bit | Notes |
| :--------------- | :------------------------------------- | :------------------------------------------------------- |
| 0x00 - 0x0F | `OUT0` to `OUT15`, the 74HC595 chain | Presented at the end of the next scan |
| 0x10 - 0x1F | `IN0` to `IN15`, the 74HC165 chain | Captured by the last scan |
| 0x20 - 0x3F | `S0` to `S31`, storage | Cleared by reset |
| 0x40 - 0x47 | `P0` to `P7`, the input pins as read | `P0` is the chain input pin, `P7` the run pin |
| 0x48 | `RR`, the result register | |
| 0x49, 0x4A | constant 0, constant 1 | `IEN ONE` and `OEN ONE` enable all inputs and outputs |
| 0x50 | `PG`, the PSRAM page | Address bit 11 of every PSRAM access: 0 selects bytes 0 to 2047, 1 selects 2048 to 4095 |
| 0x51 | `XIO`, the external I/O steer | While set, PSRAM accesses go out on the external select instead of the PSRAM's |
| 0x60 - 0x63 | `D0` to `D3`, the direct output flops | Read back as written |
| 0x80 - 0xFF | `M0` to `M2047`, a PSRAM bit | One byte of the PSRAM per bit; `X0` to `X2047` are the same addresses named for the external device |

Any other address reads 0. The outputs, the storage bits, the direct outputs and the page bits
are cleared by reset. The PSRAM's bytes are whatever the PSRAM holds.

![The I/O block](io_diagram.png)

### The chain scan

The 16 outputs and 16 inputs live in two 74HC595 and two 74HC165 shift registers on three
output pins and one input pin, wired as one lane of the LISA TTLC's chain board. A `NOPO`
instruction runs one scan:

1. A pulse on the latch pin loads the 74HC165s with the inputs.
2. Sixteen shift clocks move the output bits out on the chain data-out pin and the input bits
   in on the chain data-in pin.
3. A second latch pulse moves the 74HC595s' new bits to their outputs.

The core holds while the scan runs, so a program's loop is compute, `NOPO`, `NOPF`: every pass
sees the inputs of its own scan and presents its outputs at the end of it. On the FPGA
breakout at 24 MHz, one pass of the 100-word test program, with three to five flash reads,
eighteen PSRAM and external accesses and one scan, takes 182 us; at 16 MHz it takes 276 us.

### The PSRAM bits and the page bits

An instruction whose address bit 7 is set names one of 2048 bits kept in the Pmod's first
PSRAM, one byte each holding 0 or 1. The bit number is the word's spare field followed by
the low seven address bits, and the page bit `PG` selects which of two pages of 2048 bytes
holds it, so the PSRAM holds 4096 bits in all. The fetch makes the access with the same
single-line shifter it sends the flash's command with, and it uses the PSRAM in the SPI mode
it powers up in, on the first two data lines only, so the flash's quad read is untouched.

When a word that reads its bit arrives (`LD`, `LDC`, `AND`, `ANDC`, `OR`, `ORC`, `XNOR`,
`IEN` or `OEN`), the fetch raises the flash's chip select, lowers the PSRAM's, and sends Fast
Read 0x0B: the command and a 24-bit address, eight wait clocks, then the byte comes back on
the PSRAM's data-out line. The byte's last bit is the bit. The instruction is issued to the
core with it as its data, and the fetch restarts the flash at the program counter. A `STO` or
`STOC` executes first; if the core's write strobe is raised, which it is not for a store that
`SKZ` skipped or OEN disabled, the fetch writes the bit the same way with Write 0x02 and then
restarts the flash. A read of a PSRAM bit costs about 190 clocks instead of 10, and a store
about 170.

The second page bit, `XIO`, moves the select. While it is set, the same transactions go out
with the external I/O select low instead of the PSRAM's, and the PSRAM sees nothing. An
external device on the serial clock, the data-in and the data-out lines with its select on
that pin then sees Fast Read 0x0B for every read of an `M` bit and Write 0x02 for every store
to one, each with the 24-bit address (`PG` in bit 11, the bit number in bits 10 to 0). An
FPGA or a PIO state machine that decodes those two commands gives the program 2048 inputs and
2048 outputs more per page, read and written with the same instructions as the PSRAM bits.
The assembler's `X0` to `X2047` are the `M` addresses under a name for that use. The cost of
the second select was the fifth direct output.

**NOTE:** The external device must leave its data-out line floating while its select is high,
because the line is also the PSRAM's data-out and the flash's second data line. It must have
the input bit ready within the eight wait clocks of a read, 330 ns at 24 MHz.

**NOTE:** The PSRAM's select is low for about 100 clocks at most per access, which keeps the
APS6404L's 8 us limit on one transaction (tCEM) from a 13 MHz clock up. The PSRAM also wants
150 us after power-up before its first access.

**NOTE:** The PSRAM's bytes are random at power-up. A program writes a PSRAM bit before it
reads it. Both page bits are clear at reset, are written by `STO` and `STOC` and read back like
any bit, and change only when a store to them executes, never during an access, so neither
select glitches. Both selects are high in reset and between accesses.

### Pins

The bidirectional pins carry the QSPI port of the flash, and the PSRAM and the external I/O
device share its serial clock and its first two data lines. The dedicated inputs and outputs
carry the chain, the direct bits, the run control and the external select. In reset every
flash pin is an input, so a host can program the flash while the design is held in reset, and
both chip selects are driven high, so neither the PSRAM nor the external device answers the
host. In the container the tile is selected with `uio_in[7]` high, which also holds the QSPI
Pmod's second PSRAM chip select high.

| Pin | Direction | Function | Notes |
| :------------- | :------------------- | :------------------------------------- | :--------------------------------------------- |
| `ui[0]` | input | chain data in | From the last 74HC165 |
| `ui[6:1]` | input | direct inputs `P1` to `P6` | Read at addresses 0x41 to 0x46 |
| `ui[7]` | input | run | Low holds the core, and no scan starts |
| `uo[2:0]` | output | chain data out, shift clock, latch | To the first 74HC595 |
| `uo[6:3]` | output | direct outputs `D0` to `D3` | Addresses 0x60 to 0x63 |
| `uo[7]` | output | external I/O chip select | High except during an access with `XIO` set |
| `uio[0]` | output | flash chip select | QSPI Pmod CS0 |
| `uio[1]` | output, then input | SD0; the PSRAM's and the external device's SI | An output during a command and address, an input while data returns |
| `uio[2]` | input | SD1; the PSRAM's and the external device's SO | |
| `uio[3]` | output | serial clock | Shared by the flash, the PSRAM and the external device |
| `uio[4]`, `uio[5]` | input | SD2, SD3 | The flash's quad read only |
| `uio[6]` | output | PSRAM chip select | High except during an access with `XIO` clear |

## How to test

To run a program on the demo board:

1. Assemble it with `python3 tools/ttlc_asm.py prog.asm -o prog.bin`. The `-l` option writes
   a listing.
2. Plug the QSPI Pmod into the bidirectional port and program the flash with
   `python3 tools/board_flash.py prog.bin [PORT]`. The script holds the design in reset with
   its clock stopped, where its flash pins are inputs, and two PIO state machines of the
   board's RP2 drive the Pmod as plain SPI. It needs a Python with the `mpremote` module.
3. Wire the chain, two 74HC595 followed by two 74HC165, to the three chain pins and the chain
   input pin, or let the board stand in for it as described below.
4. Clock the design at up to 50 MHz, the hardened target, raise the run input and release the
   reset. The program streams from word 0, and the outputs follow the inputs at every `NOPO`.

The test program, `test/io_test.asm`, takes the chain's inputs and the direct inputs to the
outputs through every instruction class, a subroutine, a skipped and a taken jump, the PSRAM
bits (written and read back in the first bank and at the last bit, as an `AND` operand, as
`IEN`'s source, and left alone by a store OEN disables and one `SKZ` skips), `M5` on the
second page, two bits of the external device, and the page bits read back. Its truth table,
with `in` the chain inputs, `ui` the direct inputs, `out` the chain outputs and `D` the direct
outputs:

| Output | Value | Through | Notes |
| :----------- | :--------------------- | :---------------------------- | :--------------------------------------- |
| `out0` | `in0` AND `in1` | `LD`, `AND`, `STO` | |
| `out1` | `in2` OR `in3` | `OR` | |
| `out2` | `in4` XNOR `in5` | `XNOR` | In the subroutine |
| `out3` | `in12` | `M5` on page 1 | `PG` set around the store and the load |
| `out4` | `in13` | `X5` | The external device, `XIO` set |
| `out5` | `in14` | `PG` read back, with NOT `XIO` | |
| `out6` | NOT `in13` | `X2047` | The external device's last bit |
| `out7` | `in6` | `SKZ` and `JMP` | The skipped or taken jump |
| `out8` | `in11` | `IEN` from `M77` | |
| `out9` | `in9` AND `in10` | `AND M2000` | |
| `out10` | `in8` | `M10` | The skipped `STOC` left it |
| `out11` | `in7` | `M9` | The `STO` with OEN off left it |
| `out12` | NOT `ui4` | `M2047` | |
| `out13` | `ui3` | `M5` | |
| `out14` | `D0` | `D0` read back | |
| `out15` | `in15` | `S0` | |
| `D0` | `ui1` | `STO D0` | |
| `D1` | NOT `ui2` | `STOC D1` | |

On the demo board, `python3 tools/board_ttlc.py [PORT] --clock HZ [--passes N]` emulates the
chain of two 74HC165 and two 74HC595 on the design's chain pins with two PIO state machines,
runs the design, checks the truth table above on every pattern and the run pin, checks that
the external select stays high between accesses, and prints PASS or FAIL. With the
`--program` option it prints the outputs of another program instead of checking them.

### On the FPGA breakout

The same design runs on the Tiny Tapeout demo board's iCE40UP5K breakout at 24 MHz. The core
latches its instruction on the falling clock edge, a half-cycle path that nextpnr makes 24.5
to 26 MHz of.

1. Build the bitstream with `make -C fpga`, with the OSS CAD Suite on the path. The `fpga`
   workflow builds it too.
2. Copy it to the board's `/bitstreams` with `make -C fpga upload`.
3. Program the flash and run the test with the two board tools above, with `--clock 24e6`.

The result on the breakout is PASS at 16 and 24 MHz with the Pmod's first PSRAM holding the
bits and its second PSRAM standing in for the external device: 200 passes of the test program
take 55.2 ms at 16 MHz and 36.5 ms at 24 MHz. The tool `tools/board_psram.py` drives the
first PSRAM from the board itself (ID, bytes, 03h and 0Bh reads) through the bitstream that
`make -C fpga PSRAM_HOST=1` builds, which leaves the PSRAM's select an input in reset.

**NOTE:** The breakout wrapper drives the second PSRAM's select from the external I/O select
and never leaves it unconnected. An unconnected pin came out as an output low and selected
that PSRAM throughout.

**NOTE:** A logic-analyzer lead on the flash's chip select makes the flash abort its quad
stream when all four data lines rise together. Probe the other pins only.

### The bench

The cocotb bench in `test/` runs the design on Icarus with models of everything on its pins:

- A flash model (`flash_model.v`) holding the assembled test program. It answers 0x6B only,
  a nibble per falling clock edge, logs the transactions and checks the chip-select setup.
- A PSRAM model (`psram_model.v`) that answers Write 0x02 and Fast Read 0x0B in SPI mode,
  starts with bytes that are neither 0 nor 1, logs the transactions, and checks the select's
  setup and that it is never held past tCEM.
- A second instance of that model on the external select, as the external device.
- The chain modelled as two 74HC595 and two 74HC165, with patterns on the chain's inputs and
  the direct pins.

The outputs are compared with the truth table after every scan, both models' bytes with what
the program wrote and nothing else, and the flash, PSRAM and external transactions are
counted. The command `make` runs the RTL (`DIRECT=0` builds the variant whose direct outputs
are storage bits with `io_test_alias.asm`, `DIRECT=8` the one with eight direct flops), and
`make -C harden gl RUN=runs/<tag>` runs the hardened netlist with the 7T library's models.
Every flop gets a random power-up value first (`GL_INIT_SEED`), because a synchronous reset
that ABC folds into a flop's own cone never clears a simulated X; `test/census.py` lists
what is still X after reset.

## External hardware

- The [Tiny Tapeout QSPI Pmod](https://github.com/mole99/qspi-pmod) on the bidirectional
  port. Its W25Q128 flash holds the program, and its first PSRAM, an APS6404L, holds the
  4096 bits.
- A chain of two 74HC595 for the outputs and two 74HC165 for the inputs on the chain pins:
  the LISA TTLC's chain board, one lane, or any such registers with the latch pin shared.
  The 74HC165s load while the latch is low, and the 74HC595s update on its rising edge.
- Switches on the direct inputs and LEDs on the direct outputs, and a switch on the run
  input.
- Optionally an external I/O device on the external select, the serial clock and the first
  two data lines: anything that answers Write 0x02 and Fast Read 0x0B as a PSRAM does, with
  the bit in bit 0 of the byte. An FPGA, a PIO state machine, or a third APS6404L for 4096
  bits more.
