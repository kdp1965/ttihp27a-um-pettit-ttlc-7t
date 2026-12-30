#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""board_flash.py IMAGE.bin [PORT] [--project NAME] - write a flash image (flash_image.py) into the
QSPI Pmod's flash through a Tiny Tapeout demo board, with the player's bitstream (or --project's:
any design whose QSPI pins are inputs in reset) loaded on the FPGA breakout and held in reset
(fpga/ `make upload` first).

The project's clock is stopped meanwhile (the SDK clocks a freshly enabled design at 100 Hz by
default).  The RP2 drives the Pmod as plain SPI from two PIO state machines (uio0 CS, uio1 MOSI, uio2
MISO, uio3 SCK, uio4/uio5 = the flash's WP and HOLD held high, uio6/uio7 = the PSRAMs' CS held
high), the way the Micro ADPCM's web player does: reads the JEDEC id, sets the QE bit if it
is clear (Fast Read Quad Output needs it), erases ahead (64 KB blocks, 4 KB sectors at the
end), programs 256-byte pages, reads every block back, and lets the pins go.  The image
streams from this computer in 16 KiB blocks on the board's request (the board prints R,
this script answers with a 2-byte length and the bytes).

Needs mpremote.  PORT defaults to the first /dev/cu.usbmodem*.
"""
import glob
import struct
import sys
import time

from mpremote.transport_serial import SerialTransport

BOARD = r'''
import sys, time, micropython, rp2, select, binascii
from machine import Pin
from ttboard.boot.demoboard_detect import DemoboardDetect
from ttboard.demoboard import DemoBoard
DemoboardDetect.probe()
tt = DemoBoard()
getattr(tt.shuttle, %(project)r).enable()
tt.reset_project(True)                   # in reset the design's QSPI pins are inputs
tt.clock_project_stop()                  # the SDK's default 100 Hz clock would reach the PWM pin
U = tt.pins.uio0.gpio_num
BLOCK = 16384
bufs = [bytearray(BLOCK), bytearray(BLOCK)]
mvs = [memoryview(b) for b in bufs]
hdr = memoryview(bytearray(2))          # a memoryview: a bytearray's slice is a copy, readinto would fill the copy
inp = sys.stdin.buffer
poll = select.poll()
poll.register(sys.stdin, select.POLLIN)

# SPI out: a byte per word (put(buf, 24)), MSB first, the clock on the side-set; the
# instructions that can wait carry no side-set
@rp2.asm_pio(out_init=rp2.PIO.OUT_LOW, sideset_init=rp2.PIO.OUT_LOW, out_shiftdir=rp2.PIO.SHIFT_LEFT)
def _spi_tx():
    pull()
    set(x, 7)
    label("bit")
    out(pins, 1).side(0)
    jmp(x_dec, "bit").side(1)
    nop().side(0)

# SPI in: the byte count - 1 is written first
@rp2.asm_pio(sideset_init=rp2.PIO.OUT_LOW, in_shiftdir=rp2.PIO.SHIFT_LEFT)
def _spi_rx():
    pull()
    mov(x, osr)
    label("byte")
    set(y, 7)
    label("bit")
    in_(pins, 1).side(1)
    jmp(y_dec, "bit").side(0)
    push()
    jmp(x_dec, "byte")

cs = tx = rx = None

def _x(head, rd=None, wr=None):
    cs(0)
    tx.put(head, 24)
    if wr is not None:
        tx.put(wr, 24)
    while tx.tx_fifo():
        pass
    time.sleep_us(6)                     # the byte in the shifter
    if rd is not None:
        rx.put(len(rd) - 1)
        rx.get(rd)
    cs(1)

def _a(op, a):
    return bytes((op, (a >> 16) & 255, (a >> 8) & 255, a & 255))

def _busy():
    b = bytearray(1)
    while True:
        _x(b'\x05', b)
        if not b[0] & 1:
            return

def _recv(mv, n):
    k = 0
    while k < n:
        k += inp.readinto(mv[k:n])

def _req(mv):
    sys.stdout.write("R\n")
    if not poll.poll(4000):
        raise OSError("host timeout")
    _recv(hdr, 2)
    n = hdr[0] | hdr[1] << 8
    if n:
        _recv(mv, n)
    return n

def init():
    global cs, tx, rx
    cs = Pin(U + 0, Pin.OUT, value=1)
    Pin(U + 6, Pin.OUT, value=1); Pin(U + 7, Pin.OUT, value=1)       # the PSRAMs out of it
    Pin(U + 4, Pin.OUT, value=1); Pin(U + 5, Pin.OUT, value=1)       # WP, HOLD
    mosi = Pin(U + 1, Pin.OUT, value=1)
    sck = Pin(U + 3, Pin.OUT, value=0)
    cs(0)                                # leave a continuous read mode, if any (FFh)
    for _ in range(16):
        sck(1); sck(0)
    cs(1)
    Pin(U + 2, Pin.IN)
    tx = rp2.StateMachine(4, _spi_tx, freq=16_000_000, out_base=Pin(U + 1), sideset_base=Pin(U + 3))
    rx = rp2.StateMachine(5, _spi_rx, freq=16_000_000, in_base=Pin(U + 2), sideset_base=Pin(U + 3))
    tx.active(1); rx.active(1)
    b = bytearray(3)
    _x(b'\x9f', b)
    print("ID " + binascii.hexlify(b).decode())
    if b[0] in (0, 255) or not 16 <= b[2] <= 25:
        raise OSError("no flash answers on the uio pins")
    s2 = bytearray(1)
    _x(b'\x35', s2)
    if not s2[0] & 2:
        _x(b'\x06'); _x(bytes((0x31, s2[0] | 2))); _busy()
        _x(b'\x35', s2)
    print("QE %%d" %% ((s2[0] >> 1) & 1))
    if not s2[0] & 2:
        raise OSError("the QE bit would not set")
    return 1 << b[2]

def release():
    if tx: tx.active(0)
    if rx: rx.active(0)
    for i in range(8):
        Pin(U + i, Pin.IN)

def program(n):
    size = init()
    if n > size:
        raise OSError("image %%d bytes, flash %%d" %% (n, size))
    a = 0
    end = (n + 4095) & ~4095
    erased = 0
    bad = 0
    t0 = time.ticks_ms()
    micropython.kbd_intr(-1)
    try:
        while a < n:
            k = _req(mvs[0])
            if not k:
                break
            while erased < a + k:
                if erased & 0xFFFF == 0 and end - erased >= 0x10000:
                    op, sz = 0xD8, 0x10000
                else:
                    op, sz = 0x20, 0x1000
                _x(b'\x06'); _x(_a(op, erased)); _busy()
                erased += sz
            for o in range(0, k, 256):
                _x(b'\x06')
                _x(_a(2, a + o), wr=mvs[0][o:o + 256])
                _busy()
            _x(_a(3, a), mvs[1][:k])
            if bufs[0][:k] != bufs[1][:k]:
                bad += 1
                print("BAD block at %%d" %% a)
            a += k
            if a %% (16 * BLOCK) == 0 or a >= n:
                print("P %%d %%d" %% (a, time.ticks_diff(time.ticks_ms(), t0)))
    finally:
        micropython.kbd_intr(3)
    head = bytearray(16)
    _x(_a(3, 0), head)
    release()
    print("HEAD " + binascii.hexlify(head).decode())
    print("V %%d %%d" %% (bad, a))
    print("DONE")
'''


def main():
    args = sys.argv[1:]
    project = "tt_um_pettit_ttlc_7t"
    if "--project" in args:
        i = args.index("--project")
        project = args[i + 1]
        del args[i:i + 2]
    if not args:
        sys.exit(__doc__)
    path = args[0]
    port = args[1] if len(args) > 1 else (glob.glob("/dev/cu.usbmodem*") or [None])[0]
    if not port:
        sys.exit("no /dev/cu.usbmodem* port")
    img = open(path, "rb").read()
    print("%s: %d bytes -> %s" % (path, len(img), port), flush=True)
    t = SerialTransport(port, baudrate=115200)
    t.enter_raw_repl()
    t.exec_raw_no_follow(BOARD % {"project": project} + "\nprogram(%d)\n" % len(img))
    ser = t.serial
    sent, line, t0, ok = 0, b"", time.time(), True
    try:
        while True:
            c = ser.read(1)
            if not c:
                if time.time() - t0 > 600:
                    print("timeout", flush=True)
                    break
                continue
            if c != b"\n":
                line += c
                continue
            text, line = line.strip(), b""
            if text == b"R":
                n = min(16384, len(img) - sent)
                ser.write(struct.pack("<H", n) + img[sent:sent + n])
                sent += n
            elif text.startswith(b"P "):
                _, done, ms = text.split()
                print("  %5.1f%%  %d bytes in %.1f s" % (100.0 * int(done) / len(img), int(done), int(ms) / 1000.0), flush=True)
            elif text.startswith(b"ID ") or text.startswith(b"QE ") or text.startswith(b"BAD"):
                print("  " + text.decode(), flush=True)
            elif text.startswith(b"HEAD "):
                head = bytes.fromhex(text.split()[1].decode())
                print("  the flash's first bytes: %s%s" % (head.hex(), "" if head == img[:16] else "  NOT THE IMAGE'S"), flush=True)
                ok = head == img[:16]
            elif text.startswith(b"V "):
                bad, done = int(text.split()[1]), int(text.split()[2])
                print("verified: %s, %d of %d bytes written" % ("every block reads back" if bad == 0 else "%d BAD blocks" % bad, done, len(img)), flush=True)
                ok = ok and bad == 0 and done == len(img)
            elif text == b"DONE":
                print("done in %.1f s" % (time.time() - t0), flush=True)
                break
            elif b"Traceback" in text or b"Error" in text:
                print(text.decode(errors="replace"), flush=True)
                print(ser.read(2000).decode(errors="replace"), flush=True)
                break
            elif text and not text.startswith(b"BOOT"):
                print("  " + text.decode(errors="replace"), flush=True)
    finally:
        try:
            t.exit_raw_repl()
        except Exception:
            pass
        t.close()
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
