# SPDX-License-Identifier: Apache-2.0
"""ttlc_bench.py - the TTLC-lite's checks, for its own bench (test.py, RTL and gate level)
and for the assembled tile's (ttihp27a-um-pettit-7t-projects/test/test.py, gate level).
The testbench holds a flash model on the QSPI pins (flash_model.v, `flash`) that the bench
fills with io_test.asm assembled (io_test_alias.asm for the DIRECT_FLOPS=0 variant,
DIRECT=0), the Pmod's first PSRAM on them too (psram_model.v, `psram`, its select uio[6]),
the external I/O device on uo[7] (`xdev`, a second instance of the PSRAM model), one
74HC595 / 74HC165 pair on the chain pins (`chain_in` the 16 inputs, `q595` the 16 outputs
as latched, `nscan` the scans completed), the direct pins on `ui_drive` (ui[0] is the
chain's) and `uio_drive` for the uio inputs the models do not drive.

  check_io                  every pattern through a whole pass of the program: the chain,
                            the direct pins (uo[7] idle high), the subroutine, the skip, the
                            PSRAM bits (the outputs computed through them, and the model's
                            bytes: the seven written on the two pages, the two the disabled
                            and the skipped stores left, no other touched), the external
                            device's two bits (and no other touched), the page bits read back
  check_run_pin             ui[7] low holds the TTLC (no scan); high releases it
  check_flash_transactions  the reads a pass: 3 + 18 restarts (14 PSRAM, 4 external
                            accesses) with in6 = 0, 5 + 18 with in6 = 1; the PSRAM's 7
                            writes and 7 reads a pass, the external device's 2 and 2; SCK
                            never rose in the instant a select fell, no unknown command,
                            no select held past tCEM
"""
import os
import random
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.handle import HierarchyObject
from cocotb.triggers import ClockCycles, RisingEdge, Timer, with_timeout

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "tools"))
import ttlc_asm  # noqa: E402

PROGRAM = os.path.join(HERE, "io_test.asm" if os.environ.get("DIRECT", "1") != "0" else "io_test_alias.asm")
CLK = 20    # ns


def load(dut, path=PROGRAM):
    """the program assembled into the flash model; the number of words"""
    words, _ = ttlc_asm.assemble(open(path).read())
    img = ttlc_asm.image(words)
    for i, b in enumerate(img):
        dut.flash.mem[i].value = b
    return len(words)


FLOP_ROOT = None    # the assembled tile's bench sets it: a function of dut giving the instance the
                    # gate-level deposit goes into (the tile under test; see init_flops)


def flops(h):
    """the Q of every cell under h: the cells of a flat netlist, and down the hierarchy (the
    assembled tile holds the tiles as sub-instances); a cell's own insides are not entered"""
    for c in h:
        try:
            q = c.Q
        except AttributeError:
            if isinstance(c, HierarchyObject):
                yield from flops(c)
            continue
        yield q


async def init_flops(dut):
    """Gate level: every flop's Q set to a pseudo-random value at time 0 (GL_INIT_SEED, default 1;
    0 = all zeros) in place of the X the netlist powers up with.  Without it the reset never
    takes in the simulation: Yosys/ABC build a reset flop's next state as a function of the
    flop itself (cnt3 ? !B : A), which 4-state logic cannot resolve from X although every real
    value of the flop gives 0 - l3's cnt[3] stayed X forever and poisoned the fetch.  A real
    flop powers up 0 or 1, so a random start is the honest model; two seeds show the reset
    works from different states.  In the assembled tile the deposit goes into the tile under test only (FLOP_ROOT, set
    by the container's bench): a tile held in reset without a clock would keep it, since the
    7T library's flop model resets on an edge and the PDK's UDP cell re-drives Q only when its
    own state changes.  At RTL no handle has a Q pin: nothing happens."""
    seed = int(os.environ.get("GL_INIT_SEED", "1"))
    rnd = random.Random(seed)
    n = 0
    for q in flops(FLOP_ROOT(dut) if FLOP_ROOT else dut.user_project):
        try:
            q.value = rnd.getrandbits(1) if seed else 0
            n += 1
        except Exception:
            pass
    if n:
        await Timer(1, unit="ns")       # the values settle through the logic before the first clock edge
        dut._log.info("gate level: %d flops initialized (seed %d)", n, seed)


async def start(dut, run=1):
    """the program loaded, the inputs set, the flops initialized, the clock started, the reset released"""
    n = load(dut)
    dut._log.info("program: %d words", n)
    dut.rst_n.value = 0                 # the inputs first and a moment to settle: a clock edge in the same
    dut.ui_drive.value = run << 7       # timestep as the first input values samples X at gate level
    dut.uio_drive.value = 0
    dut.chain_in.value = 0
    await init_flops(dut)
    await Timer(1, unit="ns")
    cocotb.start_soon(Clock(dut.clk, CLK, unit="ns").start())    # each test's tasks end with it: a clock per test
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def scan_done(dut, timeout_us=200):
    """wait for the end of the next scan (the latch pulse after the 16 shifts: its outputs are out)"""
    n = int(dut.nscan.value)

    async def wait():
        while int(dut.nscan.value) == n:
            await RisingEdge(dut.clk)
    await with_timeout(wait(), timeout_us, "us")
    await ClockCycles(dut.clk, 2)


def expect(chain_in, ui):
    """what io_test.asm computes from the 16 chain inputs and the direct pins: the 16 outputs and uo[6:3]"""
    i = lambda b: (chain_in >> b) & 1
    u = lambda b: (ui >> b) & 1
    out = ((i(0) & i(1)) | ((i(2) | i(3)) << 1) | ((1 ^ i(4) ^ i(5)) << 2) | (i(6) << 7)
           | (i(12) << 3) | (i(13) << 4) | (i(14) << 5) | ((1 ^ i(13)) << 6)
           | (i(11) << 8) | ((i(9) & i(10)) << 9) | (i(8) << 10) | (i(7) << 11)
           | ((1 ^ u(4)) << 12) | (u(3) << 13) | (u(1) << 14) | (i(15) << 15))
    direct = u(1) | ((1 ^ u(2)) << 1)
    return out, direct


# the PSRAM bytes io_test.asm writes (bit n -> its value from the inputs), after a pass: page 0,
# and bit 5 of page 1 (byte 2048 + 5)
PSRAM_BITS = {5: lambda i, u: u(3), 2047: lambda i, u: 1 ^ u(4), 2000: lambda i, u: i(9), 77: lambda i, u: i(11),
              9: lambda i, u: i(7), 10: lambda i, u: i(8), 2048 + 5: lambda i, u: i(12)}
PSRAM_UNTOUCHED = (0, 4, 6, 8, 11, 76, 78, 128, 1999, 2001, 2046, 2048, 2048 + 4, 2048 + 6, 4095)
# the external device's bytes (the XIO accesses)
XDEV_BITS = {5: lambda i, u: i(13), 2047: lambda i, u: 1 ^ i(13)}
XDEV_UNTOUCHED = (0, 4, 6, 9, 10, 77, 2000, 2046, 2048 + 5, 4095)


def psram_init(n):
    """the model's byte n before anything wrote it"""
    return (n * 7 + 3) & 0xFF


def check_psram_bytes(dut, chain_in, ui):
    """the models' memories after a pass: the PSRAM's seven bits as written (the disabled and the
    skipped stores left M9 and M10 as the first stores wrote them; M5 on both pages), the
    external device's two, the bytes around them untouched"""
    i = lambda b: (chain_in >> b) & 1
    u = lambda b: (ui >> b) & 1
    for model, name, bits, untouched in ((dut.psram, "PSRAM", PSRAM_BITS, PSRAM_UNTOUCHED),
                                         (dut.xdev, "external", XDEV_BITS, XDEV_UNTOUCHED)):
        for n, f in bits.items():
            got = int(model.mem[n].value)
            assert got == f(i, u), "chain_in %04x ui %02x: %s byte %d is %02x, expected %d" % (chain_in, ui, name, n, got, f(i, u))
        for n in untouched:
            got = int(model.mem[n].value)
            assert got == psram_init(n), "%s byte %d written: %02x" % (name, n, got)


async def check_io(dut):
    """every pattern through a whole pass of the program: the chain, the direct pins, the subroutine, the skip"""
    await start(dut)
    patterns = [(0x0000, 0x00), (0xFFFF, 0x7F), (0x0003, 0x02), (0x0004, 0x04), (0x0010, 0x00), (0x0030, 0x00),
                (0x0040, 0x00), (0x8000, 0x02), (0x5555, 0x2A), (0xAAAA, 0x55), (0x1234, 0x01), (0x0E80, 0x08),
                (0x0180, 0x10)]
    # the first scan (the program's first pass) sees the first pattern loaded at the start pulse;
    # a pattern's full effect is out after the NEXT pass: load it, let two scans go by, check
    await scan_done(dut)
    for chain_in, ui in patterns:
        dut.chain_in.value = chain_in
        dut.ui_drive.value = 0x80 | ui
        await scan_done(dut)             # the scan that loads this pattern into the 165s
        await scan_done(dut)             # the pass that computed from it, its outputs latched
        out, direct = expect(chain_in, ui)
        got_out = int(dut.q595.value)
        got_direct = (int(dut.uo_out.value) >> 3) & 0x0F
        assert got_out == out, "chain_in %04x ui %02x: outputs %04x, expected %04x" % (chain_in, ui, got_out, out)
        assert got_direct == direct, "chain_in %04x ui %02x: direct %02x, expected %02x" % (chain_in, ui, got_direct, direct)
        assert (int(dut.uo_out.value) >> 7) & 1 == 1, "uo[7], the external device's select, is low between accesses"
        check_psram_bytes(dut, chain_in, ui)
        dut._log.info("chain_in %04x ui %02x -> outputs %04x direct %02x ok", chain_in, ui, got_out, got_direct)


async def check_run_pin(dut):
    """ui[7] low holds the TTLC: no scan; high releases it"""
    await start(dut, run=0)
    n = int(dut.nscan.value)
    await ClockCycles(dut.clk, 3000)
    assert int(dut.nscan.value) == n, "a scan ran with run low"
    dut.ui_drive.value = 0x80
    await scan_done(dut)
    dut._log.info("released: scan %d", int(dut.nscan.value))


PSRAM_WRITES, PSRAM_READS = 7, 7     # io_test.asm's PSRAM accesses a pass (the disabled and the skipped stores are none; M5 on page 1)
XDEV_WRITES, XDEV_READS = 2, 2       # ... the external device's (X5, X2047)


async def check_flash_transactions(dut):
    """a pass is one read from 0 plus one per taken jump and return (three with in6 = 0, five with
    in6 = 1) plus one per PSRAM or external access (the stream restarts after it); the PSRAM
    sees the program's seven writes and seven reads, the external device two and two"""
    await start(dut)
    for chain_in, jumps, what in ((0x0000, 3, "restart, jmp sub, rtn"), (0x0040, 5, "restart, jmp sub, rtn, jmp set7, jmp back")):
        dut.chain_in.value = chain_in
        await scan_done(dut)
        await scan_done(dut)
        n0 = int(dut.flash.ncmd.value)
        w0, r0 = int(dut.psram.nwrite.value), int(dut.psram.nread.value)
        xw0, xr0 = int(dut.xdev.nwrite.value), int(dut.xdev.nread.value)
        await scan_done(dut)
        per_pass = int(dut.flash.ncmd.value) - n0
        writes, reads = int(dut.psram.nwrite.value) - w0, int(dut.psram.nread.value) - r0
        xwrites, xreads = int(dut.xdev.nwrite.value) - xw0, int(dut.xdev.nread.value) - xr0
        dut._log.info("in6 = %d: %d flash reads, %d PSRAM writes, %d PSRAM reads, %d external writes, %d external reads a pass",
                      chain_in >> 6, per_pass, writes, reads, xwrites, xreads)
        accesses = PSRAM_WRITES + PSRAM_READS + XDEV_WRITES + XDEV_READS
        want = jumps + accesses
        assert per_pass == want, "expected %d flash reads a pass (%s, %d PSRAM and external accesses), got %d" % (want, what, accesses, per_pass)
        assert (writes, reads) == (PSRAM_WRITES, PSRAM_READS), "expected %d PSRAM writes and %d reads a pass, got %d and %d" % (PSRAM_WRITES, PSRAM_READS, writes, reads)
        assert (xwrites, xreads) == (XDEV_WRITES, XDEV_READS), "expected %d external writes and %d reads a pass, got %d and %d" % (XDEV_WRITES, XDEV_READS, xwrites, xreads)
    assert int(dut.flash.nsetup.value) == 0, "SCK rose as the flash's CS fell %d times" % int(dut.flash.nsetup.value)
    for model, name in ((dut.psram, "PSRAM"), (dut.xdev, "external device")):
        assert int(model.nsetup.value) == 0, "SCK rose as the %s's select fell %d times" % (name, int(model.nsetup.value))
        assert int(model.nbad.value) == 0, "%d commands the %s does not know" % (int(model.nbad.value), name)
        assert int(model.ncem.value) == 0, "the %s's select held past tCEM %d times" % (name, int(model.ncem.value))
