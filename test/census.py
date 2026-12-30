# SPDX-License-Identifier: Apache-2.0
"""The first-X census for the gate-level netlist: after reset, every net of the flattened
design that still carries X or Z, by name, at a few times.  Run with
  GATES=yes DIRECT=0 COCOTB_TEST_MODULES=census make -B   (the harden Makefile's gl target's environment)"""
import os
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import ttlc_asm  # noqa: E402
from test import init_flops  # noqa: E402


def xnets(dut, limit=40):
    out = []
    for h in dut.user_project:
        try:
            v = str(h.value)
        except Exception:
            continue
        if ("x" in v.lower() or "z" in v.lower()) and not h._name.startswith("_"):
            out.append("%s=%s" % (h._name, v if len(v) < 20 else v[:20] + ".."))
    return out[:limit], len(out)


@cocotb.test()
async def census(dut):
    words, _ = ttlc_asm.assemble(open(os.path.join(os.path.dirname(__file__), "io_test_alias.asm")).read())
    for i, b in enumerate(ttlc_asm.image(words)):
        dut.flash.mem[i].value = b
    if os.environ.get("GL_INIT", "1") != "0":
        await init_flops(dut)
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    dut.rst_n.value = 0
    dut.ui_drive.value = 0x80
    dut.uio_drive.value = 0
    dut.chain_in.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    names, n = xnets(dut)
    dut._log.info("after reset, before any clock: %d nets with X/Z: %s", n, " ".join(names))
    for cycles in (2, 20, 100, 400):
        await ClockCycles(dut.clk, cycles)
        names, n = xnets(dut)
        dut._log.info("after %d more cycles: uio_out %s uio_oe %s uo_out %s; %d nets with X/Z: %s",
                      cycles, dut.uio_out.value, dut.uio_oe.value, dut.uo_out.value, n, " ".join(names))
