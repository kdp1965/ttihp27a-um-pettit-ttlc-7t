# SPDX-License-Identifier: Apache-2.0
"""The TTLC-lite's bench: io_test.asm in the flash model, the chain and the direct pins
driven with patterns, the outputs checked after every scan.  make (RTL), make GATES=yes."""
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer, with_timeout

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import ttlc_asm  # noqa: E402


PROGRAM = "io_test.asm" if os.environ.get("DIRECT", "1") != "0" else "io_test_alias.asm"


def load(dut, path):
    words, _ = ttlc_asm.assemble(open(path).read())
    img = ttlc_asm.image(words)
    for i, b in enumerate(img):
        dut.flash.mem[i].value = b
    return len(words)


async def init_flops(dut):
    """Gate level: every flop's Q set to a pseudo-random value at time 0 (GL_INIT_SEED, default 1;
    0 = all zeros) in place of the X the netlist powers up with.  Without it the reset never
    takes in the simulation: Yosys/ABC build a reset flop's next state as a function of the
    flop itself (cnt3 ? !B : A), which 4-state logic cannot resolve from X although every real
    value of the flop gives 0 - l3's cnt[3] stayed X forever and poisoned the fetch.  A real
    flop powers up 0 or 1, so a random start is the honest model; two seeds show the reset
    works from different states.  At RTL the sub-blocks have no Q pin: nothing happens."""
    import random
    seed = int(os.environ.get("GL_INIT_SEED", "1"))
    rnd = random.Random(seed)
    n = 0
    for h in dut.user_project:
        try:
            q = h.Q
        except AttributeError:
            continue
        try:
            q.value = rnd.getrandbits(1) if seed else 0
            n += 1
        except Exception:
            pass
    if n:
        await Timer(1, unit="ns")       # the values settle through the logic before the first clock edge
        dut._log.info("gate level: %d flops initialized (seed %d)", n, seed)


async def start(dut, run=1):
    dut.rst_n.value = 0                 # the inputs first and a moment to settle: a clock edge in the same
    dut.ui_drive.value = run << 7       # timestep as the first input values samples X at gate level
    dut.uio_drive.value = 0
    dut.chain_in.value = 0
    await init_flops(dut)
    await Timer(1, unit="ns")
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())    # each test's tasks end with it: a clock per test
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
    i = lambda b: (chain_in >> b) & 1
    u = lambda b: (ui >> b) & 1
    out = (i(0) & i(1)) | ((i(2) | i(3)) << 1) | ((1 ^ i(4) ^ i(5)) << 2) | (i(6) << 7) | (u(1) << 14) | (i(15) << 15)
    direct = u(1) | ((1 ^ u(2)) << 1)
    return out, direct


@cocotb.test()
async def test_io(dut):
    """every pattern through a whole pass of the program: the chain, the direct pins, the subroutine, the skip"""
    n = load(dut, os.path.join(os.path.dirname(__file__), PROGRAM))
    dut._log.info("program: %d words", n)
    await start(dut)
    patterns = [(0x0000, 0x00), (0xFFFF, 0x7F), (0x0003, 0x02), (0x0004, 0x04), (0x0010, 0x00), (0x0030, 0x00),
                (0x0040, 0x00), (0x8000, 0x02), (0x5555, 0x2A), (0xAAAA, 0x55), (0x1234, 0x01)]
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
        got_direct = (int(dut.uo_out.value) >> 3) & 0x1F
        assert got_out == out, "chain_in %04x ui %02x: outputs %04x, expected %04x" % (chain_in, ui, got_out, out)
        assert got_direct == direct, "chain_in %04x ui %02x: direct %02x, expected %02x" % (chain_in, ui, got_direct, direct)
        dut._log.info("chain_in %04x ui %02x -> outputs %04x direct %02x ok", chain_in, ui, got_out, got_direct)


@cocotb.test()
async def test_run_pin(dut):
    """ui[7] low holds the TTLC: no scan; high releases it"""
    load(dut, os.path.join(os.path.dirname(__file__), PROGRAM))
    await start(dut, run=0)
    n = int(dut.nscan.value)
    await ClockCycles(dut.clk, 3000)
    assert int(dut.nscan.value) == n, "a scan ran with run low"
    dut.ui_drive.value = 0x80
    await scan_done(dut)
    dut._log.info("released: scan %d", int(dut.nscan.value))


@cocotb.test()
async def test_flash_transactions(dut):
    """a pass is one read from 0 plus one per taken jump and return (three with in6 = 0, four with in6 = 1)"""
    load(dut, os.path.join(os.path.dirname(__file__), PROGRAM))
    await start(dut)
    dut.chain_in.value = 0x0000
    await scan_done(dut)
    await scan_done(dut)
    n0 = int(dut.flash.ncmd.value)
    await scan_done(dut)
    per_pass = int(dut.flash.ncmd.value) - n0
    dut._log.info("reads per pass with in6 = 0: %d", per_pass)
    assert per_pass == 3, "expected 3 flash reads a pass (restart, jmp sub, rtn), got %d" % per_pass
    dut.chain_in.value = 0x0040
    await scan_done(dut)
    await scan_done(dut)
    n0 = int(dut.flash.ncmd.value)
    await scan_done(dut)
    per_pass = int(dut.flash.ncmd.value) - n0
    dut._log.info("reads per pass with in6 = 1: %d", per_pass)
    assert per_pass == 5, "expected 5 flash reads a pass (restart, jmp sub, rtn, jmp set7, jmp back), got %d" % per_pass
    assert int(dut.flash.nsetup.value) == 0, "SCK rose as CS fell %d times" % int(dut.flash.nsetup.value)
