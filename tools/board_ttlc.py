#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""board_ttlc.py [PORT] [--clock HZ] [--program PROGRAM.asm] [--passes N]
The TTLC-lite on the Tiny Tapeout FPGA breakout, its program in the QSPI Pmod's flash
(board_flash.py IMAGE --project tt_um_pettit_ttlc_7t; ttlc_asm.py makes the image).
Loads /bitstreams/tt_um_pettit_ttlc_7t.bin (fpga/ `make upload`), emulates the chain of two
74HC165 (16 inputs) and two 74HC595 (16 outputs) on the design's chain pins with two PIO
state machines, clocks the design (16 MHz by default; the bitstream passes 24), releases the
reset and runs test/io_test.asm's checks: every pattern on the chain's inputs and the direct
inputs ui[6:1], the chain's outputs and the direct outputs uo[6:3] compared with the program's
truth table (out8-13 go through bits in the Pmod's first PSRAM, out3 through its second page,
out4 and out6 through the external I/O device on uo[7], which on the breakout is the Pmod's
second PSRAM: the bitstream ties its select to uo[7]), uo[7] high between accesses, the run
pin, then prints PASS or FAIL.  --program names the assembled program (the
truth table is io_test.asm's; another program gets its outputs printed, not checked).
Needs mpremote.  PORT defaults to the first /dev/cu.usbmodem*.
"""
import glob
import subprocess
import sys

BOARD = r'''
import time, rp2
from machine import Pin
from ttboard.boot.demoboard_detect import DemoboardDetect
from ttboard.demoboard import DemoBoard
from ttboard.mode import RPMode
DemoboardDetect.probe()
tt = DemoBoard()
tt.shuttle.tt_um_pettit_ttlc_7t.enable()
tt.mode = RPMode.ASIC_RP_CONTROL
tt.reset_project(True)
tt.clock_project_stop()
tt.uio_oe_pico.value = 0                                   # the QSPI pins are the design's
Pin(tt.pins.uio6.gpio_num, Pin.IN); Pin(tt.pins.uio7.gpio_num, Pin.IN)   # the PSRAMs' selects are the design's (uio[6]) and the bitstream's (uio[7] = uo[7])
UI = tt.pins.ui_in0.gpio_num                               # ui[0] chain data in, ui[7:1] direct
UO = tt.pins.uo_out0.gpio_num                              # uo[0] chain data out, uo[1] shift clock, uo[2] latch
rp2.PIO(1).gpio_base(16)                                   # the design's pins are GPIO 17..40 (RP2350)

# Two 74HC165 on the design's chain: the latch low pulse loads the pattern and presents its
# bit 15; every rising edge of the shift clock presents the next.  The scanner pulses the latch
# again after the 16 clocks (the 595s' output latch): that pulse is let go by (a real 165 would
# reload the same pattern there).  The pattern comes from the TX FIFO when there is one, else
# the last one (pull noblock copies X).
@rp2.asm_pio(out_init=rp2.PIO.OUT_LOW, out_shiftdir=rp2.PIO.SHIFT_LEFT)
def _hc165():
    wrap_target()
    wait(0, pin, 2)          # latch low: load
    pull(noblock)
    mov(x, osr)
    out(pins, 1)             # bit 15 (the pattern is sent in the high half of the word)
    set(y, 14)
    wait(1, pin, 2)
    label("bit")
    wait(1, pin, 1)          # the design samples at this edge
    wait(0, pin, 1)
    out(pins, 1)
    jmp(y_dec, "bit")
    wait(0, pin, 2)          # the output latch pulse
    wait(1, pin, 2)
    wrap()

# Two 74HC595: a bit per rising edge of the shift clock, the word out when the latch pulses
# after the 16th; the word goes to the RX FIFO when there is room (the design scans faster
# than the host reads: the host drains and takes a fresh one)
@rp2.asm_pio(in_shiftdir=rp2.PIO.SHIFT_LEFT)
def _hc595():
    wrap_target()
    wait(0, pin, 2)          # the input-load pulse
    wait(1, pin, 2)
    set(y, 15)
    label("bit")
    wait(1, pin, 1)
    in_(pins, 1)
    wait(0, pin, 1)
    jmp(y_dec, "bit")
    wait(0, pin, 2)          # the output latch pulse: the 595s show the word
    wait(1, pin, 2)
    push(noblock)
    wrap()

Pin(UI, Pin.OUT, value=0)
sm_in = rp2.StateMachine(4, _hc165, freq=100_000_000, out_base=Pin(UI), in_base=Pin(UO))
sm_out = rp2.StateMachine(5, _hc595, freq=100_000_000, in_base=Pin(UO))
direct_in = [Pin(UI + i, Pin.OUT, value=0) for i in range(1, 8)]      # ui[1..7]; ui[7] = run
direct_out = [Pin(UO + i, Pin.IN) for i in range(3, 8)]                # uo[3..6] the direct flops, uo[7] the external device's select

def set_pattern(chain_in, ui):
    sm_in.put(chain_in << 16)
    for i in range(1, 7):
        direct_in[i - 1].value((ui >> i) & 1)

def run(on):
    direct_in[6].value(1 if on else 0)

def drain():
    n = 0
    while sm_out.rx_fifo():
        sm_out.get(); n += 1
    return n

def fresh_word(timeout_ms=200):
    """a word from a scan that started after now"""
    drain()
    t0 = time.ticks_ms()
    while not sm_out.rx_fifo():
        if time.ticks_diff(time.ticks_ms(), t0) > timeout_ms:
            return None
    return sm_out.get()

def direct():
    v = 0
    for i in range(4):
        v |= direct_out[i]() << i
    return v

def xsel_high():
    return direct_out[4]() == 1

def expect(chain_in, ui):
    i = lambda b: (chain_in >> b) & 1
    u = lambda b: (ui >> b) & 1
    out = ((i(0) & i(1)) | ((i(2) | i(3)) << 1) | ((1 ^ i(4) ^ i(5)) << 2) | (i(6) << 7)
           | (i(12) << 3) | (i(13) << 4) | (i(14) << 5) | ((1 ^ i(13)) << 6)
           | (i(11) << 8) | ((i(9) & i(10)) << 9) | (i(8) << 10) | (i(7) << 11)
           | ((1 ^ u(4)) << 12) | (u(3) << 13) | (u(1) << 14) | (i(15) << 15))
    return out, u(1) | ((1 ^ u(2)) << 1)

set_pattern(0, 0)
sm_in.active(1); sm_out.active(1)
run(1)
tt.clock_project_PWM(%(clock)d)
time.sleep_ms(5)
tt.reset_project(False)
time.sleep_ms(50)
w = fresh_word()
print("first scan: %%s" %% ("none in 200 ms" if w is None else "outputs %%04x direct %%02x" %% (w, direct())))
check = %(check)d
patterns = [(0x0000, 0x00), (0xFFFF, 0x7E), (0x0003, 0x02), (0x0004, 0x04), (0x0010, 0x00), (0x0030, 0x00),
            (0x0040, 0x00), (0x8000, 0x02), (0x5555, 0x2A), (0xAAAA, 0x54), (0x1234, 0x00), (0x0E80, 0x08),
            (0x0180, 0x10)]
fails = 0
for chain_in, ui in patterns:
    set_pattern(chain_in, ui)
    time.sleep_ms(20)                 # scans at this clock take well under a millisecond
    w = fresh_word()
    d = direct()
    xs = xsel_high()
    if w is None:
        print("chain_in %%04x ui %%02x: NO SCAN" %% (chain_in, ui)); fails += 1; continue
    if check:
        eo, ed = expect(chain_in, ui)
        ok = w == eo and d == ed and xs
        fails += 0 if ok else 1
        print("chain_in %%04x ui %%02x -> outputs %%04x direct %%02x %%s" %% (chain_in, ui, w, d,
              "ok" if ok else "FAIL (expected %%04x / %%02x%%s)" %% (eo, ed, "" if xs else ", uo[7] low")))
    else:
        print("chain_in %%04x ui %%02x -> outputs %%04x direct %%02x" %% (chain_in, ui, w, d))
# the run pin: low stops the scans
run(0)
time.sleep_ms(20)
drain()
time.sleep_ms(20)
stopped = sm_out.rx_fifo() == 0
print("run low: %%s" %% ("no scans" if stopped else "SCANS WENT ON"))
fails += 0 if stopped else 1
run(1)
time.sleep_ms(20)
going = fresh_word() is not None
print("run high: %%s" %% ("scanning" if going else "NO SCAN"))
fails += 0 if going else 1
passes = 0
if %(passes)d:
    drain()
    t0 = time.ticks_us()
    while passes < %(passes)d and time.ticks_diff(time.ticks_us(), t0) < 2000000:
        if sm_out.rx_fifo():
            sm_out.get(); passes += 1
    if passes < %(passes)d:
        print("only %%d scans in 2 s" %% passes); fails += 1
    else:
        print("%%d scans in %%d us" %% (passes, time.ticks_diff(time.ticks_us(), t0)))
print("PASS" if fails == 0 else "FAIL %%d" %% fails)
'''


def main():
    args = sys.argv[1:]
    clock, check, passes = 16_000_000, 1, 0
    if "--clock" in args:
        i = args.index("--clock"); clock = int(float(args[i + 1])); del args[i:i + 2]
    if "--program" in args:
        i = args.index("--program"); check = 1 if args[i + 1].endswith("io_test.asm") else 0; del args[i:i + 2]
    if "--passes" in args:
        i = args.index("--passes"); passes = int(args[i + 1]); del args[i:i + 2]
    port = args[0] if args else (glob.glob("/dev/cu.usbmodem*") or [None])[0]
    if not port:
        sys.exit("no /dev/cu.usbmodem* port")
    script = BOARD % {"clock": clock, "check": check, "passes": passes}
    r = subprocess.run(["mpremote", "connect", port, "exec", script], capture_output=True, text=True)
    out = r.stdout + r.stderr
    print("\n".join(l for l in out.splitlines() if not l.startswith("BOOT:")))
    sys.exit(0 if "PASS" in out.splitlines()[-1:] or out.rstrip().endswith("PASS") else 1)


if __name__ == "__main__":
    main()
