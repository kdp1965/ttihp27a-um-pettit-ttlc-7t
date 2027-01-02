## How it works

TTLC-lite is a small programmable logic controller (PLC). It reads inputs, evaluates a logic
program, drives outputs and repeats. The processor is a Verilog version of the Motorola
MC14500B, a 1-bit CPU from 1977 with sixteen instructions. Each instruction works on a single
bit, and the running result is kept in a 1-bit accumulator called the Result Register (RR).

The program is stored in the flash chip of the Tiny Tapeout QSPI Pmod, and the controller reads
it one instruction at a time. Everything a program can read or write is a numbered bit:

| Resource | Size | Notes |
| :--- | :--- | :--- |
| Chain outputs and inputs | 16 + 16 | External 74HC595 and 74HC165 shift registers on four pins |
| Direct inputs | 6 | `ui[6:1]` |
| Direct outputs | 4 | `uo[6:3]` |
| On-chip storage | 32 bits | Cleared by reset |
| PSRAM storage | 4096 bits | In the QSPI Pmod's first PSRAM chip |
| External I/O | 4096 in + 4096 out | Optional SPI device, such as an FPGA, with its own chip select |
| Program | 16K words | 32 KB of flash, one or two words per instruction |

![TTLC-lite block diagram](block_diagram.png)

### A first program

This program is a motor start/stop latch. A press of START turns the motor on, and it stays on
until STOP is pressed.

```
        NOPO               ; scan: send OUT0 to the chain, read IN0 and IN1
        LD   IN0           ; RR = START button
        OR   OUT0          ; ...or the motor is already running
        ANDC IN1           ; ...and the STOP button is not pressed
        STO  OUT0          ; motor output, sent by the next scan
        STO  D0            ; same value on pin uo[3], immediately
        NOPF               ; start again from the top
```

Two instructions that do nothing on the original MC14500B control the loop here. `NOPO` runs an
I/O scan, which exchanges all 32 chain bits with the shift registers. `NOPF` restarts the
program at word 0. At 50 MHz this loop repeats every 5.7 us.

**NOTE:** The chain inputs read 0 until the first scan. Put a `NOPO` at the top of the program so
that the first pass uses real input values.

### Instructions

In this table, `bit` is the bit the instruction addresses.

| Code | Mnemonic | Operation | Notes |
| :--- | :--- | :--- | :--- |
| 0 | `NOPO` | Scan the I/O chain | The program waits for the scan to finish |
| 1 | `LD` | RR = bit | |
| 2 | `LDC` | RR = NOT bit | |
| 3 | `AND` | RR = RR AND bit | |
| 4 | `ANDC` | RR = RR AND NOT bit | |
| 5 | `OR` | RR = RR OR bit | |
| 6 | `ORC` | RR = RR OR NOT bit | |
| 7 | `XNOR` | RR = NOT (RR XOR bit) | 1 when the two are equal |
| 8 | `STO` | bit = RR | |
| 9 | `STOC` | bit = NOT RR | |
| A | `IEN` | Input enable = bit | While 0, instructions 1 to 7 see every bit as 0 |
| B | `OEN` | Output enable = bit | While 0, `STO` and `STOC` write nothing |
| C | `JMP` | Jump to a word address | Also saves a return address, so it serves as a call |
| D | `RTN` | Return | Continues after the most recent `JMP` |
| E | `SKZ` | Skip the next instruction if RR = 0 | Skips both words of a `JMP` |
| F | `NOPF` | Restart the program at word 0 | Stored bits keep their values |

Reset clears RR and sets both enables to 1. `IEN ONE` and `OEN ONE` turn the enables back on
after a program has turned them off.

**NOTE:** Only one return address is saved. A `JMP` inside a subroutine replaces it, so
subroutines cannot be nested.

### Bit addresses

The assembler accepts the names in this table, so most programs never use a numeric address.

| Address | Name | Access | Notes |
| :--- | :--- | :--- | :--- |
| 0x00 - 0x0F | `OUT0` - `OUT15` | Read/write | Chain outputs; the pins change at the next scan |
| 0x10 - 0x1F | `IN0` - `IN15` | Read | Chain inputs, as captured by the last scan |
| 0x20 - 0x3F | `S0` - `S31` | Read/write | On-chip storage |
| 0x40 - 0x47 | `P0` - `P7` | Read | The `ui` pins, read live; `P1` to `P6` are the direct inputs |
| 0x48 | `RR` | Read | The Result Register |
| 0x49, 0x4A | `ZERO`, `ONE` | Read | Constants |
| 0x50 | `PG` | Read/write | Page select for the `M` and `X` bits |
| 0x51 | `XIO` | Read/write | 0 = PSRAM, 1 = external I/O device |
| 0x60 - 0x63 | `D0` - `D3` | Read/write | Direct outputs; the pins change immediately |
| 0x80 - 0xFF | `M0` - `M2047`, `X0` - `X2047` | Read/write | PSRAM or external I/O bits, described below |

All other addresses read 0. Reset clears every writable bit on the chip, but not the PSRAM.

### Instruction format

Each instruction is one 16-bit word, stored high byte first. The program starts at flash
address 0.

| Bits | Field | Notes |
| :--- | :--- | :--- |
| 15:12 | Bank | Upper four bits of an `M` or `X` bit number, otherwise 0 |
| 11:4 | Address | From the table above |
| 3:0 | Instruction code | |

As an example, `STO OUT3` is 0x0038: address 0x03, code 8. An `M` or `X` bit number is split into
a bank of 128 bits and an offset within it, and the address field is 0x80 plus the offset. Bit
200 is bank 1, offset 72 (0x48), so `LD M200` is 0x1C81.

A `JMP` takes two words, 0x000C followed by the target word address.

### PSRAM bits

The names `M0` to `M2047` refer to bits in the Pmod's first PSRAM and work with every instruction
that takes a bit. The page bit `PG` selects between two sets of 2048, for 4096 in total. Each bit
occupies one PSRAM byte, which holds 0 or 1.

**NOTE:** PSRAM contents are random at power-up, so write each bit before reading it. The PSRAM
also needs 150 us after power-up before its first access, and a clock of at least 13 MHz to stay
within its 8 us limit on a single transaction.

### External I/O

Setting the `XIO` bit sends the same accesses to an external device instead of the PSRAM. The
device uses the same clock and data pins but has its own chip select, `uo[7]`. Loads read the
device's inputs and stores write its outputs. The names `X0` to `X2047` are the same addresses as
`M0` to `M2047`, and using them makes the intent clear. The `XIO` bit alone decides where an
access goes. This example copies chain input 13 to external output 5:

```
        LD   ONE
        STO  XIO           ; select the external device
        LD   IN13          ; on-chip bits are still available
        STO  X5            ; write external output 5
        LD   ZERO
        STO  XIO           ; back to the PSRAM
```

The device must act as an SPI mode 0 slave that understands two commands:

| Access | Bytes sent by the chip | Response |
| :--- | :--- | :--- |
| Read | 0x0B, 24-bit address, 8 wait clocks | One byte; only its last bit, bit 0, is used |
| Write | 0x02, 24-bit address, data byte 0x00 or 0x01 | None |

Address bits 10:0 are the bit number, bit 11 is `PG`, and the rest are 0. The serial clock runs at
half the system clock.

**NOTE:** The device must release its data output whenever `uo[7]` is high, because the flash and
PSRAM drive the same wire.

**NOTE:** A load skipped by `SKZ` still performs its serial read, although the result is ignored.
Avoid external inputs that change state when they are read. A skipped store sends nothing.

### The I/O chain

Each scan runs in three steps:

1. The latch pin pulses low, and the 74HC165s capture the 16 inputs.
2. Sixteen shift clocks, at 1/8 of the system clock, move the outputs out and the inputs in. Bit
   15 goes first in both directions.
3. The latch pulses low again, and the 74HC595 outputs change on its rising edge.

The outputs therefore all change together, and the inputs stay constant between scans.

### Speed

These are the costs in system clocks, measured in simulation. At 50 MHz, 10 clocks is 200 ns.

| Instruction | Clocks | Notes |
| :--- | :--- | :--- |
| Any on-chip bit, `SKZ` | 10 | |
| `JMP` taken | 100 | The flash read restarts at the new address |
| `RTN`, `NOPF` | 92 | The same restart |
| `NOPO` | 143 | One complete scan |
| Load from an `M` or `X` bit | 190 | The flash read is interrupted and restarted |
| Store to an `M` or `X` bit | 174 | The same interruption |

Keep frequently used values in `S0` to `S31`, and use the PSRAM for bulk storage.

### Inside the fetch unit

The fetch unit owns the serial pins. It reads the flash with the Fast Read Quad Output command
(0x6B), which needs one address and then streams consecutive words, four bits per serial clock.
When the processor is waiting, the serial clock stops with the flash still selected, and the
stream resumes where it left off. A jump, a return, a restart or an `M`/`X` access ends the
stream, and the fetch unit then sends a new read command.

![The streaming fetch unit](fetch_diagram.png)

The I/O block decodes the address and connects the processor to the selected bit.

![The I/O block](io_diagram.png)

### Pins

| Pin | Direction | Function | Notes |
| :--- | :--- | :--- | :--- |
| `ui[0]` | Input | Chain data in | From the 74HC165s |
| `ui[6:1]` | Input | Direct inputs | `P1` to `P6` |
| `ui[7]` | Input | Run | High runs the program; low pauses it before the next instruction |
| `uo[0]` | Output | Chain data out | To the 74HC595s |
| `uo[1]` | Output | Chain shift clock | Shared by all four chain chips |
| `uo[2]` | Output | Chain latch | Shared by all four chain chips |
| `uo[6:3]` | Output | Direct outputs | `D0` to `D3`, with `D0` on `uo[3]` |
| `uo[7]` | Output | External I/O chip select | Active low |
| `uio[0]` | Output | Flash chip select | Active low |
| `uio[1]` | In/out | SD0 | Serial data from the chip; also flash data in |
| `uio[2]` | Input | SD1 | Serial data to the chip, from all three devices |
| `uio[3]` | Output | SCK | Serial clock for all three devices |
| `uio[4]`, `uio[5]` | Input | SD2, SD3 | Flash only |
| `uio[6]` | Output | PSRAM chip select | Active low |
| `uio[7]` | Input | Design select | Belongs to the shared tile; high selects TTLC-lite |

During reset the flash pins are inputs, so the demo board can program the flash. Both other chip
selects are held high.

## How to test

TTLC-lite is one of three designs on a shared tile, the
[7T projects tile](https://github.com/kdp1965/ttihp27a-um-pettit-7t-projects). Pin `uio[7]` must
be high to select it. Run the commands below from the
[TTLC-lite repository](https://github.com/kdp1965/ttihp27a-um-pettit-ttlc-7t). The flash tool
needs the Python package `mpremote`.

1. Save the motor program above as `motor.asm` and assemble it:
   `python3 tools/ttlc_asm.py motor.asm -o motor.bin`
2. Plug the QSPI Pmod into the bidirectional port and write the program to its flash:
   `python3 tools/board_flash.py motor.bin --project tt_um_pettit_7t_projects`
3. Wire the chain as described under External hardware.
4. With `rst_n` low, drive `uio[7]` high and start the clock, 50 MHz at most.
5. Set `ui[7]` (run) high, then release `rst_n`.
6. Set `IN0` high briefly. `OUT0` and `uo[3]` go high and stay high.
7. Set `IN1` high. Both go low.

To try the chip without a chain, use direct pins only. This program copies the AND of `ui[1]` and
`ui[2]` to `uo[3]`:

```
        LD   P1
        AND  P2
        STO  D0
        NOPF
```

The repository also has a self-checking test program, `test/io_test.asm`, a simulation test bench
and an FPGA build.

## External hardware

- **[QSPI Pmod](https://github.com/mole99/qspi-pmod)**, required. Its flash holds the program, and
  its first PSRAM holds the `M` bits.
- **Shift-register chain**, for the `OUT` and `IN` bits: two 74HC595 and two 74HC165, powered at
  3.3 V and wired as below.
- **Switches and LEDs**, optional, on the direct inputs and outputs.
- **External I/O device**, optional, as described under External I/O. A PSRAM chip such as the
  APS6404L also works and adds another 4096 storage bits.

| Chip | Serial connection | Bits | Notes |
| :--- | :--- | :--- | :--- |
| 74HC595 #1 | SER from `uo[0]` | QA - QH = `OUT0` - `OUT7` | |
| 74HC595 #2 | SER from QH' of #1 | QA - QH = `OUT8` - `OUT15` | |
| 74HC165 #1 | QH to `ui[0]` | A - H = `IN8` - `IN15` | SER from QH of #2 |
| 74HC165 #2 | QH to SER of #1 | A - H = `IN0` - `IN7` | Tie SER low |

Connect `uo[1]` to SRCLK on both 74HC595s and CLK on both 74HC165s. Connect `uo[2]` to RCLK on
both 74HC595s and SH/LD on both 74HC165s. Tie OE low and SRCLR high on the 74HC595s, and CLK INH
low on the 74HC165s.
