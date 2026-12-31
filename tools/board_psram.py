#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""board_psram.py [PORT] [--cs 6|7] [--project NAME] - the QSPI Pmod's PSRAM from the demo board,
as plain SPI: the way the TTLC-lite's fetch addresses it, checked without the design.

With the project's bitstream loaded and held in reset (its flash pins are inputs then) and its
clock stopped, a PIO state machine drives the Pmod (uio1 SI, uio2 SO, uio3 SCK, the select on
uio6 = the first PSRAM, the TTLC-lite's, by default: the design drives that select high in reset,
so this wants the breakout bitstream built with PSRAM_HOST=1, which leaves uio6 an input in
reset, under the name tt_um_pettit_ttlc_7t_host; --cs 7 is the second PSRAM, whose select pin
reads low on Ken's breakout whatever drives it).  Reads the ID (9Fh: MF 0D,
KGD 5D), writes the bytes 0 / 1 at the addresses io_test.asm's bits have (02h), reads them back
with Read (03h, no wait) and with Fast Read (0Bh, eight wait clocks, the fetch's command), then
a 16-byte pattern the same way, every transaction under tCEM (one PIO program holds the select
for the bus time alone).  Needs mpremote.
"""
import glob
import sys
import time

from mpremote.transport_serial import SerialTransport

BOARD = r'''
import time, rp2, binascii, array
from machine import Pin
from ttboard.boot.demoboard_detect import DemoboardDetect
from ttboard.demoboard import DemoBoard
DemoboardDetect.probe()
tt = DemoBoard()
getattr(tt.shuttle, %(project)r).enable()
tt.reset_project(True)
tt.clock_project_stop()
U = tt.pins.uio0.gpio_num
CS = %(cs)d

# One state machine does a whole transaction with the select on its set pin, so the select
# is low for the bus time alone (tCEM is 8 us; a Python-driven select was low for 150 us):
# the tx byte count - 1, the bytes (MSB first, a byte a word), the rx byte count (0: none).
# The read bits are sampled three cycles after SCK falls: the PIO's input synchronizer is
# two cycles deep, and sampling the cycle after the edge read every bit but a byte's first
# one stale (the ID came back 06 2F for 0D 5D).
@rp2.asm_pio(out_init=rp2.PIO.OUT_LOW, set_init=rp2.PIO.OUT_HIGH, sideset_init=rp2.PIO.OUT_LOW,
             out_shiftdir=rp2.PIO.SHIFT_LEFT, in_shiftdir=rp2.PIO.SHIFT_LEFT)
def _spi():
    pull()
    mov(x, osr)
    set(pins, 0)
    label("txb")
    pull()
    set(y, 7)
    label("tbit")
    out(pins, 1).side(0)
    jmp(y_dec, "tbit").side(1)
    jmp(x_dec, "txb").side(0)
    pull()
    mov(x, osr)
    label("rxb")
    jmp(not_x, "end")
    set(y, 7)
    label("rbit")
    in_(pins, 1).side(1)
    jmp(y_dec, "rbit").side(0) [3]          # SO through the input synchronizer (2 cycles) before the next sample
    push()
    jmp(x_dec, "rxb")
    label("end")
    set(pins, 1).side(0)

Pin(U + 0, Pin.OUT, value=1)                                       # the flash out of it
for i in (4, 5, 6, 7):
    if i != CS:
        Pin(U + i, Pin.OUT, value=1)                               # WP, HOLD, the other PSRAM
sel = Pin(U + CS, Pin.OUT, value=1)
si = Pin(U + 1, Pin.OUT, value=1); sck = Pin(U + 3, Pin.OUT, value=0); so = Pin(U + 2, Pin.IN)
# 32 MHz state machine: SCK 16 MHz
sm = rp2.StateMachine(4, _spi, freq=32_000_000, out_base=si, in_base=so, set_base=sel, sideset_base=sck)
sm.active(1)

def _x(head, rd=None, wr=None):
    """one transaction: its words assembled first and put in one call, so the state machine
    never waits on Python with the select low (a put per word left it low 10-20 us: past
    tCEM, and the part answered the ID but no read or write of the array)"""
    t0 = time.ticks_us()
    data = head + (wr if wr is not None else b"")
    words = array.array("I", [len(data) - 1] + [b << 24 for b in data] + [len(rd) if rd is not None else 0])
    sm.put(words)
    if rd is not None:
        sm.get(rd)
    for _ in range(1000):                                          # the state machine idle: the select is up
        if sm.tx_fifo() == 0:
            break
    time.sleep_us(20)
    return time.ticks_diff(time.ticks_us(), t0)

def _a(op, a):
    return bytes((op, (a >> 16) & 255, (a >> 8) & 255, a & 255))

time.sleep_ms(1)                                                   # 150 us after power for the PSRAM
b = bytearray(8)
us = _x(b'\x9f\x00\x00\x00', b)
print("ID %%s (MF %%02x KGD %%02x; %%d us)" %% (binascii.hexlify(b).decode(), b[0], b[1], us))
fails = 0
for n, v in ((5, 1), (9, 0), (10, 1), (77, 0), (2000, 1), (2047, 0), (2046, 1)):
    us = _x(_a(2, n), wr=bytes((v,)))
    r3 = bytearray(1); _x(_a(3, n), r3)
    rb = bytearray(1); _x(_a(0x0B, n) + b'\x00', rb)
    ok = r3[0] == v and rb[0] == v
    fails += 0 if ok else 1
    print("byte %%4d <- %%d: 03h reads %%02x, 0Bh reads %%02x %%s (write %%d us)" %% (n, v, r3[0], rb[0], "ok" if ok else "FAIL", us))
pat = bytes((i * 37 + 11) & 255 for i in range(16))
us = _x(_a(2, 0x100), wr=pat)
r3 = bytearray(16); _x(_a(3, 0x100), r3)
rb = bytearray(16); us2 = _x(_a(0x0B, 0x100) + b'\x00', rb)
ok = bytes(r3) == pat and bytes(rb) == pat
fails += 0 if ok else 1
print("16 bytes at 0x100: 03h %%s, 0Bh %%s %%s (write %%d us, read %%d us)" %% (binascii.hexlify(r3).decode(), binascii.hexlify(rb).decode(), "ok" if ok else "FAIL", us, us2))
sm.active(0)
for i in range(8):
    Pin(U + i, Pin.IN)
print("PASS" if fails == 0 else "FAIL %%d" %% fails)
print("DONE")
'''


def main():
    args = sys.argv[1:]
    project, cs = "tt_um_pettit_ttlc_7t_host", 6
    if "--project" in args:
        i = args.index("--project"); project = args[i + 1]; del args[i:i + 2]
    if "--cs" in args:
        i = args.index("--cs"); cs = int(args[i + 1]); del args[i:i + 2]
    port = args[0] if args else (glob.glob("/dev/cu.usbmodem*") or [None])[0]
    if not port:
        sys.exit("no /dev/cu.usbmodem* port")
    t = SerialTransport(port, baudrate=115200)
    t.enter_raw_repl()
    t.exec_raw_no_follow(BOARD % {"project": project, "cs": cs})
    ser = t.serial
    line, t0, ok = b"", time.time(), False
    try:
        while True:
            c = ser.read(1)
            if not c:
                if time.time() - t0 > 60:
                    print("timeout", flush=True)
                    break
                continue
            if c != b"\n":
                line += c
                continue
            text, line = line.strip(), b""
            if text == b"DONE":
                break
            if b"Traceback" in text or b"Error" in text:
                print(text.decode(errors="replace"), flush=True)
                print(ser.read(2000).decode(errors="replace"), flush=True)
                break
            if text and not text.startswith(b"BOOT"):
                print(text.decode(errors="replace"), flush=True)
                if text == b"PASS":
                    ok = True
    finally:
        try:
            t.exit_raw_repl()
        except Exception:
            pass
        t.close()
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
