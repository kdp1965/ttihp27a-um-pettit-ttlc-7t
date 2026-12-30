# SPDX-License-Identifier: Apache-2.0
"""The TTLC-lite's bench, RTL and gate level (GATES=yes; make DIRECT=0 for the DIRECT_FLOPS=0
variant): the checks are ttlc_bench.py's."""
import cocotb

import ttlc_bench as tb


@cocotb.test()
async def test_io(dut):
    await tb.check_io(dut)


@cocotb.test()
async def test_run_pin(dut):
    await tb.check_run_pin(dut)


@cocotb.test()
async def test_flash_transactions(dut):
    await tb.check_flash_transactions(dut)
